//! Scoped ownership tree for reactive cells, memos, effects, bindings,
//! cleanup hooks, and keyed `remember` state slots. No positional hook indices
//! (spec/39-authoring.md, spec/40-reactivity.md).
const std = @import("std");
const core = @import("../core/root.zig");
const ids = @import("ids.zig");
const equality = @import("equality.zig");
const phase_mod = @import("phase.zig");
const graph_mod = @import("graph.zig");
const reads_mod = @import("reads.zig");
const cell_mod = @import("cell.zig");
const memo_mod = @import("memo.zig");

const OwnedCleanup = struct {
    ctx: *anyopaque,
    run_fn: *const fn (*anyopaque) void,
    destroy_fn: ?*const fn (std.mem.Allocator, *anyopaque) void,
};

const RememberEntry = struct {
    key: ids.Key,
    /// Owned copy when `key == .text`.
    owned_name: ?[]u8 = null,
    type_id: ids.TypeId,
    cell_id: ids.CellId,
};

const ScopeRecord = struct {
    generation: u32 = 1,
    alive: bool = true,
    parent: ids.ScopeId = ids.ScopeId.invalid(),
    key: ids.Key = .none,
    owned_key_name: ?[]u8 = null,
    children: std.ArrayList(ids.ScopeId) = .empty,
    nodes: std.ArrayList(ids.NodeId) = .empty,
    remembered: std.ArrayList(RememberEntry) = .empty,
    cleanups: std.ArrayList(OwnedCleanup) = .empty,
    next_free: u32 = invalid_slot,

    const invalid_slot: u32 = std.math.maxInt(u32);
};

/// Owns the tree of `ScopeId` lifetimes bound to a single `Graph`.
pub const ScopeTree = struct {
    graph: *graph_mod.Graph,
    scopes: std.ArrayList(ScopeRecord) = .empty,
    free_head: u32 = ScopeRecord.invalid_slot,
    live_scopes: usize = 0,

    pub fn init(graph: *graph_mod.Graph) ScopeTree {
        return .{ .graph = graph };
    }

    pub fn deinit(self: *ScopeTree) void {
        // Dispose roots from the top down so cleanups run before backing arrays vanish.
        self.resetForHmr();
        // Release remaining list buffers for recycled/retired records.
        for (self.scopes.items) |*rec| {
            rec.children.deinit(self.graph.allocator);
            rec.nodes.deinit(self.graph.allocator);
            rec.remembered.deinit(self.graph.allocator);
            rec.cleanups.deinit(self.graph.allocator);
        }
        self.scopes.deinit(self.graph.allocator);
        self.* = undefined;
    }

    /// Dispose every live scope (running cleanups while guest code is still mapped)
    /// while preserving backing arrays for reuse across HMR swaps.
    pub fn resetForHmr(self: *ScopeTree) void {
        var i: usize = 0;
        while (i < self.scopes.items.len) : (i += 1) {
            const rec = &self.scopes.items[i];
            if (rec.alive and !rec.parent.isValid()) {
                self.disposeScope(ids.ScopeId.init(@intCast(i), rec.generation));
            }
        }
    }

    pub fn resolve(self: *ScopeTree, id: ids.ScopeId) ?*ScopeRecord {
        if (!id.isValid() or id.slot >= self.scopes.items.len) return null;
        const rec = &self.scopes.items[id.slot];
        if (!rec.alive or rec.generation != id.generation) return null;
        return rec;
    }

    pub fn resolveConst(self: *const ScopeTree, id: ids.ScopeId) ?*const ScopeRecord {
        if (!id.isValid() or id.slot >= self.scopes.items.len) return null;
        const rec = &self.scopes.items[id.slot];
        if (!rec.alive or rec.generation != id.generation) return null;
        return rec;
    }

    pub fn isAlive(self: *const ScopeTree, id: ids.ScopeId) bool {
        return self.resolveConst(id) != null;
    }

    pub fn createRoot(self: *ScopeTree) !Scope {
        const id = try self.allocScope(ids.ScopeId.invalid(), .none);
        return .{ .tree = self, .id = id };
    }

    fn allocScope(self: *ScopeTree, parent: ids.ScopeId, key: ids.Key) !ids.ScopeId {
        var owned_name: ?[]u8 = null;
        var stored_key = key;
        if (key == .text) {
            owned_name = try self.graph.allocator.dupe(u8, key.text.bytes);
            stored_key = ids.Key.name(owned_name.?);
        }
        errdefer if (owned_name) |n| self.graph.allocator.free(n);

        var slot: u32 = undefined;
        var generation: u32 = 1;
        if (self.free_head != ScopeRecord.invalid_slot) {
            slot = self.free_head;
            const rec = &self.scopes.items[slot];
            self.free_head = rec.next_free;
            generation = rec.generation;
            rec.alive = true;
            rec.parent = parent;
            rec.key = stored_key;
            rec.owned_key_name = owned_name;
            rec.children.clearRetainingCapacity();
            rec.nodes.clearRetainingCapacity();
            rec.remembered.clearRetainingCapacity();
            rec.cleanups.clearRetainingCapacity();
            rec.next_free = ScopeRecord.invalid_slot;
        } else {
            if (self.scopes.items.len >= ids.ScopeId.invalid_slot) return error.OutOfMemory;
            slot = @intCast(self.scopes.items.len);
            try self.scopes.append(self.graph.allocator, .{
                .generation = 1,
                .alive = true,
                .parent = parent,
                .key = stored_key,
                .owned_key_name = owned_name,
            });
        }
        const id = ids.ScopeId.init(slot, generation);
        if (parent.isValid()) {
            const p = self.resolve(parent) orelse {
                self.releaseScopeSlot(slot);
                return error.InvalidScope;
            };
            p.children.append(self.graph.allocator, id) catch |err| {
                self.releaseScopeSlot(slot);
                return err;
            };
        }
        self.live_scopes += 1;
        return id;
    }

    fn releaseScopeSlot(self: *ScopeTree, slot: u32) void {
        const rec = &self.scopes.items[slot];
        rec.alive = false;
        if (rec.owned_key_name) |n| {
            self.graph.allocator.free(n);
            rec.owned_key_name = null;
        }
        rec.key = .none;
        if (rec.generation == std.math.maxInt(u32)) {
            rec.next_free = ScopeRecord.invalid_slot;
        } else {
            rec.generation += 1;
            rec.next_free = self.free_head;
            self.free_head = slot;
        }
    }

    /// Run `run_fn(ctx)` when scope `id` is disposed, then `destroy_fn` on
    /// `ctx`, for owners whose context lives on the heap.
    pub fn addCleanup(
        self: *ScopeTree,
        id: ids.ScopeId,
        ctx: *anyopaque,
        run_fn: *const fn (*anyopaque) void,
        destroy_fn: ?*const fn (std.mem.Allocator, *anyopaque) void,
    ) !void {
        const rec = self.resolve(id) orelse return error.InvalidScope;
        try rec.cleanups.append(self.graph.allocator, .{ .ctx = ctx, .run_fn = run_fn, .destroy_fn = destroy_fn });
    }

    /// Dispose a scope and all descendants iteratively (children first, LIFO
    /// cleanups, then owned reactive nodes), severing every subscription.
    pub fn disposeScope(self: *ScopeTree, root_id: ids.ScopeId) void {
        const root = self.resolve(root_id) orelse return;
        // Detach from parent's child list if any.
        if (root.parent.isValid()) {
            if (self.resolve(root.parent)) |parent_rec| {
                for (parent_rec.children.items, 0..) |child_id, i| {
                    if (child_id.eql(root_id)) {
                        _ = parent_rec.children.orderedRemove(i);
                        break;
                    }
                }
            }
        }

        // Gather subtree in post-order using explicit stacks.
        var visit: std.ArrayList(ids.ScopeId) = .empty;
        defer visit.deinit(self.graph.allocator);
        var order: std.ArrayList(ids.ScopeId) = .empty;
        defer order.deinit(self.graph.allocator);

        visit.append(self.graph.allocator, root_id) catch return;
        while (visit.pop()) |curr_id| {
            const rec = self.resolve(curr_id) orelse continue;
            order.append(self.graph.allocator, curr_id) catch break;
            for (rec.children.items) |child_id| {
                visit.append(self.graph.allocator, child_id) catch break;
            }
        }

        // Dispose deepest children first.
        var idx = order.items.len;
        while (idx > 0) {
            idx -= 1;
            const id = order.items[idx];
            const rec = self.resolve(id) orelse continue;

            // Copy out owned cleanups and nodes before invalidating generation.
            var cleanup_i = rec.cleanups.items.len;
            while (cleanup_i > 0) {
                cleanup_i -= 1;
                const entry = rec.cleanups.items[cleanup_i];
                const g = phase_mod.Guard.enter(&self.graph.phase, .cleanup);
                entry.run_fn(entry.ctx);
                g.exit();
                if (entry.destroy_fn) |destroy| destroy(self.graph.allocator, entry.ctx);
            }
            rec.cleanups.clearRetainingCapacity();

            for (rec.remembered.items) |rem| {
                if (rem.owned_name) |n| self.graph.allocator.free(n);
            }
            rec.remembered.clearRetainingCapacity();

            for (rec.nodes.items) |node_id| {
                self.graph.disposeNode(node_id);
            }
            rec.nodes.clearRetainingCapacity();
            rec.children.clearRetainingCapacity();

            self.releaseScopeSlot(id.slot);
            self.live_scopes -= 1;
            self.graph.trace.record(.{
                .kind = .scope_dispose,
                .revision = self.graph.revision,
                .node = ids.NodeId.init(id.slot, id.generation),
            });
        }
    }
};

/// Lightweight ownership handle passed to component `init`/builder functions.
pub const Scope = struct {
    tree: *ScopeTree,
    id: ids.ScopeId,

    pub fn graph(self: Scope) *graph_mod.Graph {
        return self.tree.graph;
    }

    pub fn isAlive(self: Scope) bool {
        return self.tree.isAlive(self.id);
    }

    pub fn dispose(self: Scope) void {
        self.tree.disposeScope(self.id);
    }

    /// Create or retrieve a keyed child scope under this parent.
    pub fn child(self: Scope, key: ids.Key) !Scope {
        const rec = self.tree.resolve(self.id) orelse return error.InvalidScope;
        if (key != .none) {
            for (rec.children.items) |existing_id| {
                const existing = self.tree.resolveConst(existing_id) orelse continue;
                if (existing.key.eql(key)) {
                    return .{ .tree = self.tree, .id = existing_id };
                }
            }
        }
        const child_id = try self.tree.allocScope(self.id, key);
        return .{ .tree = self.tree, .id = child_id };
    }

    fn trackNode(self: Scope, node_id: ids.NodeId) !void {
        const rec = self.tree.resolve(self.id) orelse {
            self.tree.graph.disposeNode(node_id);
            return error.InvalidScope;
        };
        rec.nodes.append(self.tree.graph.allocator, node_id) catch |err| {
            self.tree.graph.disposeNode(node_id);
            return err;
        };
        if (self.tree.graph.resolveNode(node_id)) |node_rec| {
            node_rec.owner_scope = self.id;
        }
    }

    /// Allocate a model `Cell(T)` owned by this scope.
    pub fn cell(self: Scope, comptime T: type, initial: T) !cell_mod.Cell(T) {
        if (!self.isAlive()) return error.InvalidScope;
        const c = try cell_mod.Cell(T).create(self.tree.graph, initial);
        try self.trackNode(c.nodeId());
        return c;
    }

    /// `cell` with an explicit equality policy.
    pub fn cellWithPolicy(self: Scope, comptime T: type, initial: T, policy: equality.ErasedPolicy) !cell_mod.Cell(T) {
        if (!self.isAlive()) return error.InvalidScope;
        const c = try cell_mod.Cell(T).createWithPolicy(self.tree.graph, initial, policy);
        try self.trackNode(c.nodeId());
        return c;
    }

    /// Allocate a derived `Memo(T)` owned by this scope.
    pub fn memo(
        self: Scope,
        comptime T: type,
        ctx: anytype,
        comptime compute_fn: fn (*reads_mod.Reads, @TypeOf(ctx)) anyerror!T,
    ) !memo_mod.Memo(T) {
        return self.memoWithPolicy(T, ctx, compute_fn, equality.defaultPolicy(T));
    }

    pub fn memoWithPolicy(
        self: Scope,
        comptime T: type,
        ctx: anytype,
        comptime compute_fn: fn (*reads_mod.Reads, @TypeOf(ctx)) anyerror!T,
        policy: equality.ErasedPolicy,
    ) !memo_mod.Memo(T) {
        if (!self.isAlive()) return error.InvalidScope;
        const m = try memo_mod.Memo(T).createWithPolicy(self.tree.graph, ctx, compute_fn, policy);
        try self.trackNode(m.nodeId());
        return m;
    }

    /// Look up or initialize a keyed state slot under this scope.
    /// Requesting an existing key with another type returns `error.TypeMismatch`.
    pub fn remember(
        self: Scope,
        key: ids.Key,
        comptime T: type,
        initial: T,
    ) !cell_mod.Cell(T) {
        const Box = struct {
            val: T,
            fn make(s: @This()) !T {
                return s.val;
            }
        };
        return self.rememberWith(key, T, Box{ .val = initial }, Box.make);
    }

    /// Look up or lazily initialize a keyed state slot via `factory(ctx)`.
    pub fn rememberWith(
        self: Scope,
        key: ids.Key,
        comptime T: type,
        ctx: anytype,
        comptime factory: fn (@TypeOf(ctx)) anyerror!T,
    ) !cell_mod.Cell(T) {
        const rec = self.tree.resolve(self.id) orelse return error.InvalidScope;
        const wanted = ids.TypeId.of(T);
        for (rec.remembered.items) |entry| {
            if (entry.key.eql(key)) {
                if (!entry.type_id.eql(wanted)) {
                    var have_buf: [32]u8 = undefined;
                    const have_str = std.fmt.bufPrint(&have_buf, "type#0x{x}", .{entry.type_id.hash_lo}) catch "type";
                    self.tree.graph.diagnostic.recordTypeMismatch(
                        self.id,
                        have_str,
                        @typeName(T),
                    );
                    return error.TypeMismatch;
                }
                return .{ .id = entry.cell_id, .graph = self.tree.graph };
            }
        }

        const initial = try factory(ctx);
        const owned_name: ?[]u8 = if (key == .text)
            try self.tree.graph.allocator.dupe(u8, key.text.bytes)
        else
            null;
        errdefer if (owned_name) |n| self.tree.graph.allocator.free(n);
        const stored_key = if (owned_name) |n| ids.Key.name(n) else key;

        const c = try self.cell(T, initial);
        // Re-resolve in case `nodes` or anything resized (scopes array itself didn't move).
        const rec_after = self.tree.resolve(self.id) orelse return error.InvalidScope;
        try rec_after.remembered.append(self.tree.graph.allocator, .{
            .key = stored_key,
            .owned_name = owned_name,
            .type_id = wanted,
            .cell_id = c.id,
        });
        return c;
    }

    /// Register a post-commit reactive effect owned by this scope.
    pub fn effect(
        self: Scope,
        ctx: anytype,
        comptime run_fn: fn (*reads_mod.Reads, @TypeOf(ctx)) anyerror!?graph_mod.CleanupFn,
    ) !ids.EffectId {
        if (!self.isAlive()) return error.InvalidScope;
        const Ctx = @TypeOf(ctx);
        const payload = try self.tree.graph.allocator.create(Ctx);
        payload.* = ctx;
        errdefer self.tree.graph.allocator.destroy(payload);

        const id = try self.tree.graph.createEffect(
            @ptrCast(payload),
            struct {
                fn destroy(allocator: std.mem.Allocator, raw: *anyopaque) void {
                    const typed: *Ctx = @ptrCast(@alignCast(raw));
                    allocator.destroy(typed);
                }
            }.destroy,
            struct {
                fn call(
                    g: *graph_mod.Graph,
                    _: ids.NodeId,
                    raw_ctx: ?*anyopaque,
                    collector: *graph_mod.ReadCollector,
                ) anyerror!?graph_mod.CleanupFn {
                    const typed: *Ctx = @ptrCast(@alignCast(raw_ctx.?));
                    var r = reads_mod.Reads.init(g, collector);
                    return run_fn(&r, typed.*);
                }
            }.call,
        );
        try self.trackNode(ids.toNodeId(id));
        // A new effect runs once at the next flush, then whenever what it read changes.
        try self.tree.graph.scheduleEffect(id);
        return id;
    }

    /// Register a post-commit reactive effect with mutable owned state `ctx`.
    pub fn effectMut(
        self: Scope,
        ctx: anytype,
        comptime run_fn: fn (*reads_mod.Reads, *@TypeOf(ctx)) anyerror!?graph_mod.CleanupFn,
    ) !ids.EffectId {
        if (!self.isAlive()) return error.InvalidScope;
        const Ctx = @TypeOf(ctx);
        const payload = try self.tree.graph.allocator.create(Ctx);
        payload.* = ctx;
        errdefer self.tree.graph.allocator.destroy(payload);

        const id = try self.tree.graph.createEffect(
            @ptrCast(payload),
            struct {
                fn destroy(allocator: std.mem.Allocator, raw: *anyopaque) void {
                    const typed: *Ctx = @ptrCast(@alignCast(raw));
                    allocator.destroy(typed);
                }
            }.destroy,
            struct {
                fn call(
                    g: *graph_mod.Graph,
                    _: ids.NodeId,
                    raw_ctx: ?*anyopaque,
                    collector: *graph_mod.ReadCollector,
                ) anyerror!?graph_mod.CleanupFn {
                    const typed: *Ctx = @ptrCast(@alignCast(raw_ctx.?));
                    var r = reads_mod.Reads.init(g, collector);
                    return run_fn(&r, typed);
                }
            }.call,
        );
        try self.trackNode(ids.toNodeId(id));
        // A new effect runs once at the next flush, then whenever what it read changes.
        try self.tree.graph.scheduleEffect(id);
        return id;
    }

    /// Register a binding node owned by this scope.
    pub fn binding(
        self: Scope,
        ctx: anytype,
        comptime apply_fn: fn (*reads_mod.Reads, @TypeOf(ctx)) anyerror!void,
        target_phase: phase_mod.Phase,
        dirty_mask: core.flags.DirtySet,
    ) !ids.BindingId {
        if (!self.isAlive()) return error.InvalidScope;
        const Ctx = @TypeOf(ctx);
        const payload = try self.tree.graph.allocator.create(Ctx);
        payload.* = ctx;
        errdefer self.tree.graph.allocator.destroy(payload);

        const id = try self.tree.graph.createBinding(
            @ptrCast(payload),
            struct {
                fn destroy(allocator: std.mem.Allocator, raw: *anyopaque) void {
                    const typed: *Ctx = @ptrCast(@alignCast(raw));
                    allocator.destroy(typed);
                }
            }.destroy,
            struct {
                fn call(
                    g: *graph_mod.Graph,
                    _: ids.NodeId,
                    raw_ctx: ?*anyopaque,
                    collector: *graph_mod.ReadCollector,
                ) anyerror!void {
                    const typed: *Ctx = @ptrCast(@alignCast(raw_ctx.?));
                    var r = reads_mod.Reads.init(g, collector);
                    return apply_fn(&r, typed.*);
                }
            }.call,
            target_phase,
            dirty_mask,
        );
        try self.trackNode(ids.toNodeId(id));
        return id;
    }

    /// Register an arbitrary cleanup callback invoked in LIFO order on disposal.
    pub fn onCleanup(self: Scope, context: anytype, comptime function: anytype) !void {
        const rec = self.tree.resolve(self.id) orelse return error.InvalidScope;
        const Context = @TypeOf(context);
        comptime {
            if (@typeInfo(Context) != .pointer) @compileError("onCleanup context must be a pointer");
        }
        try rec.cleanups.append(self.tree.graph.allocator, .{
            .ctx = @ptrCast(@constCast(context)),
            .run_fn = struct {
                fn run(ptr: *anyopaque) void {
                    const typed: Context = @ptrCast(@alignCast(ptr));
                    function(typed);
                }
            }.run,
            .destroy_fn = null,
        });
    }

    pub fn parent(self: Scope) ?Scope {
        const rec = self.tree.resolveConst(self.id) orelse return null;
        if (!rec.parent.isValid()) return null;
        return .{ .tree = self.tree, .id = rec.parent };
    }

    pub fn depth(self: Scope) usize {
        var d: usize = 0;
        var curr = self.parent();
        while (curr) |p| : (curr = p.parent()) {
            d += 1;
        }
        return d;
    }

    pub fn childCount(self: Scope) usize {
        const rec = self.tree.resolveConst(self.id) orelse return 0;
        return rec.children.items.len;
    }

    /// Dispose every child scope while keeping this scope and its own slots alive.
    pub fn disposeChildren(self: Scope) void {
        const rec = self.tree.resolve(self.id) orelse return;
        var kids: std.ArrayList(ids.ScopeId) = .empty;
        defer kids.deinit(self.tree.graph.allocator);
        kids.appendSlice(self.tree.graph.allocator, rec.children.items) catch return;
        for (kids.items) |kid_id| {
            self.tree.disposeScope(kid_id);
        }
    }

    /// Keyed memo helper: looks up/stores a memo handle under `key` inside this scope.
    pub fn rememberComputed(
        self: Scope,
        key: ids.Key,
        comptime T: type,
        ctx: anytype,
        comptime compute_fn: fn (*reads_mod.Reads, @TypeOf(ctx)) anyerror!T,
    ) !memo_mod.Memo(T) {
        const CellHandle = try self.rememberWith(
            key,
            ids.MemoId,
            struct {
                scope: Scope,
                c: @TypeOf(ctx),
                fn create(s: @This()) !ids.MemoId {
                    const m = try s.scope.memo(T, s.c, compute_fn);
                    return m.id;
                }
            }{ .scope = self, .c = ctx },
            struct {
                fn make(s: anytype) !ids.MemoId {
                    return s.create();
                }
            }.make,
        );
        return .{ .id = try CellHandle.peek(self.tree.graph), .graph = self.tree.graph };
    }
};

test "scope remembers keyed values without hooks and detects type mismatches" {
    var g = graph_mod.Graph.init(std.testing.allocator);
    defer g.deinit();
    var scopes = ScopeTree.init(&g);
    defer scopes.deinit();

    const root = try scopes.createRoot();
    const expanded = try root.remember(ids.Key.name("expanded"), bool, false);
    const same = try root.remember(ids.Key.name("expanded"), bool, true);
    try std.testing.expect(expanded.id.eql(same.id));
    try std.testing.expectEqual(false, try same.peek(&g));

    try std.testing.expectError(
        error.TypeMismatch,
        root.remember(ids.Key.name("expanded"), u32, 0),
    );
    try std.testing.expectEqual(@import("errors.zig").DiagnosticKind.type_mismatch, g.diagnostic.kind);
}

test "disposing parent scope cascades LIFO cleanups and severs edges" {
    var g = graph_mod.Graph.init(std.testing.allocator);
    defer g.deinit();
    var scopes = ScopeTree.init(&g);
    defer scopes.deinit();

    var log: [4]u8 = undefined;
    var len: usize = 0;
    const Rec = struct {
        buf: *[4]u8,
        len: *usize,
        tag: u8,
        fn run(self: *@This()) void {
            self.buf[self.len.*] = self.tag;
            self.len.* += 1;
        }
    };
    var r1 = Rec{ .buf = &log, .len = &len, .tag = '1' };
    var r2 = Rec{ .buf = &log, .len = &len, .tag = '2' };

    const root = try scopes.createRoot();
    const child = try root.child(ids.Key.name("details"));
    const c = try child.cell(i64, 5);
    try root.onCleanup(&r1, Rec.run);
    try child.onCleanup(&r2, Rec.run);

    root.dispose();
    try std.testing.expect(!root.isAlive());
    try std.testing.expect(!child.isAlive());
    try std.testing.expect(!g.isAlive(c.nodeId()));
    try std.testing.expectEqualStrings("21", log[0..len]);
    try std.testing.expectEqual(@as(usize, 0), g.live_nodes);
    g.verifyInvariants();
}
