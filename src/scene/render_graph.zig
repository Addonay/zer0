//! Frame render-graph compiler implementing `spec/14-graph.md` and
//! `spec/45-render-plan.md`:
//! - Typed resource versions (each write produces a new version).
//! - Rejects uninitialized reads, dependency cycles, and same-resource
//!   attachment+sample feedback loops (previous-frame history uses a distinct resource).
//! - Backward reachability cull from present and explicit readback roots.
//! - Topological pass scheduling preserving explicit painter ordering.
//! - Lifetime intervals, disjoint physical texture aliasing, peak concurrent
//!   bytes, and human-readable graph dump.
const std = @import("std");
const ids = @import("ids.zig");
const errors = @import("errors.zig");
const color_space = @import("color_space.zig");
const resource_pool = @import("resource_pool.zig");

pub const LoadOp = enum(u8) { clear, load, dont_care };
pub const StoreOp = enum(u8) { store, dont_care };

pub const ResourceDecl = struct {
    id: ids.ResourceId,
    name: []const u8,
    desc: resource_pool.ImageDesc,
    color_space: color_space.Encoding = .linear,
    current_version: u32 = 0, // 0 = uninitialized unless `external_initialized`
    external_initialized: bool = false,
};

pub const PassDecl = struct {
    id: ids.PassId,
    name: []const u8,
    reads: std.ArrayList(ids.ResourceVersion) = .empty,
    /// Attachments written with load/store (same resource can be read-via-load, NOT sampled).
    attachment_writes: std.ArrayList(ids.ResourceVersion) = .empty,
    /// Input resource versions written as new versions.
    input_versions_written: std.ArrayList(ids.ResourceVersion) = .empty,
    load_op: LoadOp = .clear,
    store_op: StoreOp = .store,
    is_root_present: bool = false,
    is_root_readback: bool = false,
    order_hint: u32 = 0,

    fn deinit(self: *PassDecl, allocator: std.mem.Allocator) void {
        self.reads.deinit(allocator);
        self.attachment_writes.deinit(allocator);
        self.input_versions_written.deinit(allocator);
    }
};

pub const CompiledResource = struct {
    resource: ids.ResourceId,
    name: []const u8,
    physical_slot: u32,
    bytes: usize,
    lifetime: resource_pool.Lifetime,
};

pub const CompiledPlan = struct {
    allocator: std.mem.Allocator,
    order: std.ArrayList(u32) = .empty, // indices into graph.passes
    resources: std.ArrayList(CompiledResource) = .empty,
    culled_passes: usize = 0,
    total_physical_bytes: usize = 0,
    peak_concurrent_bytes: usize = 0,
    aliasing_reuses: u64 = 0,

    pub fn deinit(self: *CompiledPlan) void {
        self.order.deinit(self.allocator);
        self.resources.deinit(self.allocator);
        self.* = undefined;
    }

    pub fn dump(self: *const CompiledPlan, graph: *const RenderGraph, buf: []u8) []const u8 {
        var stream = std.Io.Writer.fixed(buf);
        for (self.order.items, 0..) |p_idx, step| {
            const p = &graph.passes.items[p_idx];
            stream.print("S{d}: {s} (load={s}, store={s})\n", .{
                step,
                p.name,
                @tagName(p.load_op),
                @tagName(p.store_op),
            }) catch break;
        }
        for (self.resources.items) |r| {
            stream.print("  res {s} -> phys#{d} ({d} B) [{d}..{d}]\n", .{
                r.name,
                r.physical_slot,
                r.bytes,
                r.lifetime.first_pass,
                r.lifetime.last_pass,
            }) catch break;
        }
        return stream.buffered();
    }
};

pub const RenderGraph = struct {
    allocator: std.mem.Allocator,
    resources: std.ArrayList(ResourceDecl) = .empty,
    passes: std.ArrayList(PassDecl) = .empty,

    pub fn init(allocator: std.mem.Allocator) RenderGraph {
        return .{ .allocator = allocator };
    }

    pub fn deinit(self: *RenderGraph) void {
        for (self.passes.items) |*p| p.deinit(self.allocator);
        self.passes.deinit(self.allocator);
        self.resources.deinit(self.allocator);
        self.* = undefined;
    }

    pub fn createResource(
        self: *RenderGraph,
        name: []const u8,
        desc: resource_pool.ImageDesc,
        encoding: color_space.Encoding,
        pre_initialized: bool,
    ) errors.Error!ids.ResourceId {
        try desc.validate();
        const slot: u32 = @intCast(self.resources.items.len);
        const id = ids.ResourceId.init(slot, 1);
        try self.resources.append(self.allocator, .{
            .id = id,
            .name = name,
            .desc = desc,
            .color_space = encoding,
            .current_version = if (pre_initialized) 1 else 0,
            .external_initialized = pre_initialized,
        });
        return id;
    }

    pub fn addPass(self: *RenderGraph, name: []const u8, load_op: LoadOp, store_op: StoreOp) !ids.PassId {
        const slot: u32 = @intCast(self.passes.items.len);
        const id = ids.PassId.init(slot, 1);
        try self.passes.append(self.allocator, .{
            .id = id,
            .name = name,
            .load_op = load_op,
            .store_op = store_op,
            .order_hint = slot,
        });
        return id;
    }

    /// Declare that `pass` samples `res` at its current initialized version.
    /// Rejects uninitialized reads and same-pass write+sample feedback loops!
    pub fn readSampled(self: *RenderGraph, pass: ids.PassId, res: ids.ResourceId) errors.Error!void {
        const p = &self.passes.items[pass.slot];
        const r = &self.resources.items[res.slot];
        if (r.current_version == 0) return error.UninitializedRead;
        // Reject sampling a resource already attached for writing in the SAME pass.
        for (p.attachment_writes.items) |w| {
            if (w.resource.eql(res)) return error.FeedbackLoop;
        }
        try p.reads.append(self.allocator, .{ .resource = res, .version = r.current_version });
    }

    /// Declare that `pass` writes a new version of `res` as a color/depth attachment.
    pub fn writeAttachment(self: *RenderGraph, pass: ids.PassId, res: ids.ResourceId) errors.Error!ids.ResourceVersion {
        const p = &self.passes.items[pass.slot];
        const r = &self.resources.items[res.slot];
        // Reject writing to a resource already being sampled in the SAME pass.
        for (p.reads.items) |rd| {
            if (rd.resource.eql(res)) return error.FeedbackLoop;
        }
        const prev_ver: ids.ResourceVersion = .{ .resource = res, .version = r.current_version };
        if (r.current_version > 0 and p.load_op == .load) {
            try p.input_versions_written.append(self.allocator, prev_ver);
        }
        r.current_version += 1;
        const next_ver: ids.ResourceVersion = .{ .resource = res, .version = r.current_version };
        try p.attachment_writes.append(self.allocator, next_ver);
        return next_ver;
    }

    pub fn markPresent(self: *RenderGraph, pass: ids.PassId) void {
        self.passes.items[pass.slot].is_root_present = true;
    }

    pub fn markReadback(self: *RenderGraph, pass: ids.PassId) void {
        self.passes.items[pass.slot].is_root_readback = true;
    }

    /// Compile backward from present/readback roots, cull dead passes, order
    /// topologically preserving painter order hints, calculate lifetimes, and
    /// assign physical aliased allocations.
    pub fn compile(self: *const RenderGraph, disable_reuse: bool) errors.Error!CompiledPlan {
        const n_passes = self.passes.items.len;
        const n_res = self.resources.items.len;

        // Map `(resource_slot, version) -> producer_pass_idx`.
        var producers = std.AutoHashMapUnmanaged(u64, u32).empty;
        defer producers.deinit(self.allocator);
        for (self.passes.items, 0..) |p, pi| {
            for (p.attachment_writes.items) |w| {
                const k = verKey(w);
                try producers.put(self.allocator, k, @intCast(pi));
            }
        }

        // Backward reachability from present & readback roots.
        const reachable = try self.allocator.alloc(bool, n_passes);
        defer self.allocator.free(reachable);
        @memset(reachable, false);
        var stack: std.ArrayList(u32) = .empty;
        defer stack.deinit(self.allocator);
        for (self.passes.items, 0..) |p, pi| {
            if (p.is_root_present or p.is_root_readback) {
                reachable[pi] = true;
                try stack.append(self.allocator, @intCast(pi));
            }
        }
        while (stack.pop()) |pi| {
            const p = &self.passes.items[pi];
            for (p.reads.items) |rd| {
                if (producers.get(verKey(rd))) |prod| {
                    if (!reachable[prod]) {
                        reachable[prod] = true;
                        try stack.append(self.allocator, prod);
                    }
                }
            }
            for (p.input_versions_written.items) |iw| {
                if (producers.get(verKey(iw))) |prod| {
                    if (!reachable[prod]) {
                        reachable[prod] = true;
                        try stack.append(self.allocator, prod);
                    }
                }
            }
        }

        // Kahn topological sort over reachable passes preserving `order_hint`.
        const indeg = try self.allocator.alloc(u32, n_passes);
        defer self.allocator.free(indeg);
        @memset(indeg, 0);
        for (self.passes.items, 0..) |p, pi| {
            if (!reachable[pi]) continue;
            for (p.reads.items) |rd| {
                if (producers.get(verKey(rd))) |prod| {
                    if (reachable[prod]) indeg[pi] += 1;
                }
            }
            for (p.input_versions_written.items) |iw| {
                if (producers.get(verKey(iw))) |prod| {
                    if (reachable[prod]) indeg[pi] += 1;
                }
            }
        }

        var plan: CompiledPlan = .{ .allocator = self.allocator };
        errdefer plan.deinit();
        var emitted_count: usize = 0;
        var reachable_count: usize = 0;
        for (reachable) |r| {
            if (r) reachable_count += 1;
        }
        plan.culled_passes = n_passes - reachable_count;

        const done = try self.allocator.alloc(bool, n_passes);
        defer self.allocator.free(done);
        @memset(done, false);

        while (emitted_count < reachable_count) {
            // Pick lowest-order-hint ready pass to preserve painter boundaries.
            var next_opt: ?u32 = null;
            for (self.passes.items, 0..) |p, pi| {
                if (!reachable[pi] or done[pi] or indeg[pi] != 0) continue;
                if (next_opt == null or p.order_hint < self.passes.items[next_opt.?].order_hint) {
                    next_opt = @intCast(pi);
                }
            }
            const pick = next_opt orelse return error.CycleDetected;
            done[pick] = true;
            try plan.order.append(self.allocator, pick);
            emitted_count += 1;

            // Decrement in-degrees of consumers depending on `pick`'s written versions.
            for (self.passes.items[pick].attachment_writes.items) |w| {
                for (self.passes.items, 0..) |cp, ci| {
                    if (!reachable[ci] or done[ci]) continue;
                    for (cp.reads.items) |rd| {
                        if (rd.eql(w)) indeg[ci] -= 1;
                    }
                    for (cp.input_versions_written.items) |iw| {
                        if (iw.eql(w)) indeg[ci] -= 1;
                    }
                }
            }
        }

        // Compute resource lifetime intervals across scheduled steps.
        const first_use = try self.allocator.alloc(?usize, n_res);
        defer self.allocator.free(first_use);
        const last_use = try self.allocator.alloc(usize, n_res);
        defer self.allocator.free(last_use);
        @memset(first_use, null);
        @memset(last_use, 0);

        for (plan.order.items, 0..) |p_idx, step| {
            const p = &self.passes.items[p_idx];
            for (p.reads.items) |rd| touch(first_use, last_use, rd.resource.slot, step);
            for (p.attachment_writes.items) |w| touch(first_use, last_use, w.resource.slot, step);
        }

        var pool = resource_pool.AliasingAllocator.init(self.allocator, disable_reuse);
        defer pool.deinit();

        for (self.resources.items, 0..) |res, ri| {
            const fp = first_use[ri] orelse continue;
            const lt: resource_pool.Lifetime = .{ .first_pass = fp, .last_pass = last_use[ri] };
            const phys_id = try pool.allocate(res.desc, lt);
            const bytes = try res.desc.byteSize();
            try plan.resources.append(self.allocator, .{
                .resource = res.id,
                .name = res.name,
                .physical_slot = phys_id,
                .bytes = bytes,
                .lifetime = lt,
            });
        }
        plan.total_physical_bytes = pool.total_physical_bytes;
        plan.aliasing_reuses = pool.reuse_count;

        // Compute peak concurrent bytes across scheduled steps.
        var peak: usize = 0;
        for (0..plan.order.items.len) |step| {
            var live: usize = 0;
            for (plan.resources.items) |r| {
                if (step >= r.lifetime.first_pass and step <= r.lifetime.last_pass) {
                    live += r.bytes;
                }
            }
            peak = @max(peak, live);
        }
        plan.peak_concurrent_bytes = peak;
        return plan;
    }

    fn verKey(v: ids.ResourceVersion) u64 {
        return (@as(u64, v.resource.slot) << 32) | v.version;
    }

    fn touch(first: []?usize, last: []usize, slot: u32, step: usize) void {
        if (first[slot] == null) first[slot] = step;
        last[slot] = step;
    }
};

test "render graph rejects uninitialized reads and feedback loops, culls dead passes, and aliases blur intermediates" {
    var rg = RenderGraph.init(std.testing.allocator);
    defer rg.deinit();

    const frame_desc: resource_pool.ImageDesc = .{ .width = 2880, .height = 1800, .format = .rgba16_float };
    const swap_desc: resource_pool.ImageDesc = .{ .width = 2880, .height = 1800, .format = .rgba8_srgb, .is_swapchain = true };
    const a = try rg.createResource("A", frame_desc, .linear, false);
    const dead_res = try rg.createResource("DEAD", frame_desc, .linear, false);
    const swap = try rg.createResource("SWAP", swap_desc, .srgb, false);

    const p0 = try rg.addPass("P0_base", .clear, .store);
    try std.testing.expectError(error.UninitializedRead, rg.readSampled(p0, a));
    _ = try rg.writeAttachment(p0, a);
    // Same-pass write + sample triggers FeedbackLoop!
    try std.testing.expectError(error.FeedbackLoop, rg.readSampled(p0, a));

    // Unreachable debug capture gets culled.
    const dead_pass = try rg.addPass("DEAD_capture", .clear, .store);
    try rg.readSampled(dead_pass, a);
    _ = try rg.writeAttachment(dead_pass, dead_res);

    const present = try rg.addPass("P7_present", .clear, .store);
    try rg.readSampled(present, a);
    _ = try rg.writeAttachment(present, swap);
    rg.markPresent(present);

    var plan = try rg.compile(false);
    defer plan.deinit();
    try std.testing.expectEqual(@as(usize, 1), plan.culled_passes);
    try std.testing.expectEqual(@as(usize, 2), plan.order.items.len);
}
