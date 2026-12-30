//! High-level `Compositor` orchestrating `SceneSnapshot`, `DamageTracker`,
//! `batcher`, `RasterCache`, `RenderGraph`, `LeaseProtocol`, `PresenterMachine`,
//! and `HitHistory` into a deterministic frame compilation & present pipeline.
const std = @import("std");
const ids = @import("ids.zig");
const errors = @import("errors.zig");
const geometry = @import("geometry.zig");
const snapshot_mod = @import("snapshot.zig");
const patch_mod = @import("patch.zig");
const batcher = @import("batcher.zig");
const damage_mod = @import("damage.zig");
const raster_cache = @import("raster_cache.zig");
const render_graph = @import("render_graph.zig");
const resource_pool = @import("resource_pool.zig");
const lease_protocol = @import("lease_protocol.zig");
const presenter = @import("presenter.zig");
const picking = @import("picking.zig");

pub const CompositorFrame = struct {
    stats: errors.FrameStats,
    damage: damage_mod.DamagePlan,
    completion_serial: ?ids.CompletionSerial,
};

pub const Compositor = struct {
    allocator: std.mem.Allocator,
    active_snapshot: ?snapshot_mod.SceneSnapshot = null,
    damage: damage_mod.DamageTracker,
    cache: raster_cache.RasterCache,
    lease: lease_protocol.LeaseProtocol,
    presenter_fsm: presenter.PresenterMachine,
    hit_history: picking.HitHistory,
    effects_buf: std.ArrayList(presenter.Effect) = .empty,
    next_seq: u64 = 1,
    disable_aliasing_oracle: bool = false,

    pub fn init(allocator: std.mem.Allocator, cache_budget_bytes: usize) !Compositor {
        return .{
            .allocator = allocator,
            .damage = damage_mod.DamageTracker.init(allocator),
            .cache = raster_cache.RasterCache.init(allocator, cache_budget_bytes),
            .lease = lease_protocol.LeaseProtocol.init(allocator),
            .presenter_fsm = presenter.PresenterMachine.init(allocator),
            .hit_history = try picking.HitHistory.init(allocator, 32),
        };
    }

    pub fn deinit(self: *Compositor) void {
        self.effects_buf.deinit(self.allocator);
        self.hit_history.deinit();
        self.presenter_fsm.deinit();
        self.lease.deinit();
        self.cache.deinit();
        self.damage.deinit();
        if (self.active_snapshot) |*s| s.deinit();
        self.* = undefined;
    }

    pub fn attach(self: *Compositor) !void {
        self.effects_buf.clearRetainingCapacity();
        try self.presenter_fsm.handle(.attach, &self.effects_buf);
    }

    pub fn installSnapshot(self: *Compositor, snap: snapshot_mod.SceneSnapshot) !void {
        if (self.active_snapshot) |*old| old.deinit();
        self.active_snapshot = snap;
        self.damage.force_full_redraw = true;
        self.effects_buf.clearRetainingCapacity();
        try self.presenter_fsm.handle(.{ .snapshot = .{
            .version = snap.version,
            .snapshot_id = snap.snapshot_id,
        } }, &self.effects_buf);
    }

    pub fn applyPatch(self: *Compositor, patch: *const patch_mod.ScenePatch) errors.Error!void {
        const snap = if (self.active_snapshot) |*s| s else return error.PatchGap;
        try patch.applyTo(snap);
        self.effects_buf.clearRetainingCapacity();
        try self.presenter_fsm.handle(.{ .patch = .{
            .base_version = patch.base_version,
            .dest_version = patch.dest_version,
            .valid_targets = true,
        } }, &self.effects_buf);
    }

    /// Compile batches + render graph truthfully without fabricating swapchain
    /// acquire readiness. Only mints a submission serial when `acquire_result`
    /// is explicitly supplied as `.ready` by a real backend/caller.
    pub fn compileAndSubmitFrame(
        self: *Compositor,
        acquire_result: ?lease_protocol.AcquireStatus,
        submit_time_ns: u64,
        predicted_visible_ns: u64,
    ) errors.Error!CompositorFrame {
        const snap = if (self.active_snapshot) |*s| s else return error.NodeNotFound;
        const ext = snap.physicalExtent();
        const vp_px = geometry.Rect.init(0, 0, @floatFromInt(ext.width), @floatFromInt(ext.height));
        const dmg = self.damage.resolve(vp_px);
        defer self.damage.clear();

        var batch_res = try batcher.batchOps(self.allocator, snap.paint.ops.items, 0, snap.viewport_logical);
        defer batch_res.deinit(self.allocator);

        var rg = render_graph.RenderGraph.init(self.allocator);
        defer rg.deinit();
        const work = try rg.createResource("color_work", .{
            .width = ext.width,
            .height = ext.height,
            .format = .rgba16_float,
        }, .linear, false);
        const swap = try rg.createResource("swap", .{
            .width = ext.width,
            .height = ext.height,
            .format = .rgba8_srgb,
            .is_swapchain = true,
        }, .srgb, false);
        const p_main = try rg.addPass("main", .clear, .store);
        _ = try rg.writeAttachment(p_main, work);
        const p_present = try rg.addPass("present", .clear, .store);
        try rg.readSampled(p_present, work);
        _ = try rg.writeAttachment(p_present, swap);
        rg.markPresent(p_present);

        var plan = try rg.compile(self.disable_aliasing_oracle);
        defer plan.deinit();

        var serial: ?ids.CompletionSerial = null;
        if (acquire_result) |acq| {
            if (self.lease.beginEncoding()) {
                self.lease.onAcquire(acq);
                if (acq == .ready) {
                    serial = self.lease.submit();
                    if (serial) |ser| {
                        const seq = self.next_seq;
                        self.next_seq += 1;
                        self.hit_history.recordSubmit(.{
                            .sequence = seq,
                            .snapshot_id = snap.snapshot_id,
                            .surface_epoch = self.presenter_fsm.surface_epoch,
                            .submit_time_ns = submit_time_ns,
                            .predicted_visible_ns = predicted_visible_ns,
                        });
                        self.effects_buf.clearRetainingCapacity();
                        try self.presenter_fsm.handle(.{ .submit = .{
                            .serial = ser,
                            .snapshot_id = snap.snapshot_id,
                            .more_work = false,
                        } }, &self.effects_buf);
                    }
                }
            }
        }

        _ = resource_pool.PixelFormat.rgba16_float;
        return .{
            .stats = .{
                .draws_submitted = snap.paint.ops.items.len,
                .draws_culled_scissor = batch_res.culled_scissor,
                .batches_emitted = batch_res.batches.items.len,
                .batch_breaks = batch_res.batch_breaks,
                .backdrop_breaks = batch_res.backdrop_breaks,
                .passes_declared = rg.passes.items.len,
                .passes_culled = plan.culled_passes,
                .transient_bytes_allocated = plan.total_physical_bytes,
                .peak_concurrent_bytes = plan.peak_concurrent_bytes,
                .aliasing_reuses = plan.aliasing_reuses,
                .pixels_recomputed = dmg.pixels_recomputed,
                .pixels_presented = dmg.pixels_presented,
                .cache_hits = self.cache.hits,
                .cache_misses = self.cache.misses,
                .cache_promotions = self.cache.promotions,
                .cache_evictions = self.cache.evictions,
            },
            .damage = dmg,
            .completion_serial = serial,
        };
    }
};

test "compositor drives snapshot, batching, render graph, lease submit, and hit history end to end" {
    var comp = try Compositor.init(std.testing.allocator, 4 * 1024 * 1024);
    defer comp.deinit();
    try comp.attach();

    var snap = try snapshot_mod.SceneSnapshot.init(
        std.testing.allocator,
        @fromBackingInt(@intCast(1)),
        .{ .device = 1, .surface = 1, .scene = 1, .sequence = 0 },
        geometry.Rect.init(0, 0, 800, 600),
        1.0,
    );
    try snap.paint.emitSolidRect(
        snap.transforms.root_id,
        snap.clips.root_id,
        snap.effects.root_id,
        geometry.Rect.init(10, 10, 100, 50),
        @import("color_space.zig").LinearPremul.white_opaque,
        ids.MountId.init(1, 1),
    );
    try comp.installSnapshot(snap);

    // Without an acquire result, no fake serial or live pin is minted.
    const dry_frame = try comp.compileAndSubmitFrame(null, 500, 15_000);
    try std.testing.expect(dry_frame.completion_serial == null);
    try std.testing.expectEqual(@as(usize, 0), comp.presenter_fsm.livePinCount());

    const frame = try comp.compileAndSubmitFrame(.ready, 1_000, 16_000);
    try std.testing.expect(frame.completion_serial != null);
    try std.testing.expectEqual(@as(u64, 1), frame.stats.batches_emitted);
    try std.testing.expectEqual(@as(usize, 1), comp.presenter_fsm.livePinCount());

    comp.effects_buf.clearRetainingCapacity();
    try comp.presenter_fsm.handle(.{ .completion = .{
        .device_epoch = 1,
        .serial = frame.completion_serial.?,
    } }, &comp.effects_buf);
    try std.testing.expectEqual(@as(usize, 0), comp.presenter_fsm.livePinCount());
}
