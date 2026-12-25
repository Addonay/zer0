//! Live structural reactivity scheduler tying `StagedTree.reads` and scoped
//! `v.scope(...)` subtrees into `reactive.Graph` dependency edges so mutating
//! any `Cell` or `Memo` read via `v.read(...)` schedules a targeted rebuild
//! automatically — with equal-value suppression, transaction coalescing,
//! dynamic branch replacement, OOM rollback safety, and stale-scope disposal.
const std = @import("std");
const reactive = @import("../reactive/root.zig");
const ui = @import("../ui/root.zig");

pub const BuildScope = struct {
    id: u64,
    anchor: ui.ids.MountId,
    binding_id: reactive.ids.BindingId,
    reads: std.ArrayList(reactive.ids.ReadEntry) = .empty,
    dirty: bool = false,
    is_root: bool = false,
    ctx: ?*anyopaque = null,
    build_fn: ?ui.descriptor.ScopeBuildFn = null,
    build_runs: u64 = 0,
    commits: u64 = 0,
    failed_commits: u64 = 0,
};

const ScopeSignal = struct {
    scheduler: *StructuralScheduler,
    scope_id: u64,
};

/// Heap-owned per-runtime scheduler (address remains stable inside `UiRuntime`).
pub const StructuralScheduler = struct {
    allocator: std.mem.Allocator,
    scopes: std.ArrayList(BuildScope) = .empty,
    next_scope_id: u64 = 1,
    any_dirty: bool = false,

    pub fn init(allocator: std.mem.Allocator) StructuralScheduler {
        return .{ .allocator = allocator };
    }

    pub fn deinit(self: *StructuralScheduler, graph: *reactive.Graph) void {
        for (self.scopes.items) |*sc| {
            graph.disposeNode(reactive.ids.toNodeId(sc.binding_id));
            sc.reads.deinit(self.allocator);
        }
        self.scopes.deinit(self.allocator);
        self.* = undefined;
    }

    /// Dispose all build-scope bindings and clear guest callback pointers while
    /// retaining backing storage for HMR swaps.
    pub fn resetForHmr(self: *StructuralScheduler, graph: *reactive.Graph) void {
        for (self.scopes.items) |*sc| {
            graph.disposeNode(reactive.ids.toNodeId(sc.binding_id));
            sc.reads.deinit(self.allocator);
        }
        self.scopes.clearRetainingCapacity();
        self.next_scope_id = 1;
        self.any_dirty = false;
    }

    fn findScopeMut(self: *StructuralScheduler, scope_id: u64) ?*BuildScope {
        for (self.scopes.items) |*sc| {
            if (sc.id == scope_id) return sc;
        }
        return null;
    }

    pub fn findByAnchor(self: *const StructuralScheduler, anchor: ui.ids.MountId) ?*const BuildScope {
        for (self.scopes.items) |*sc| {
            if (sc.anchor.eql(anchor)) return sc;
        }
        return null;
    }

    pub fn findByAnchorMut(self: *StructuralScheduler, anchor: ui.ids.MountId) ?*BuildScope {
        for (self.scopes.items) |*sc| {
            if (sc.anchor.eql(anchor)) return sc;
        }
        return null;
    }

    pub fn rootScopeMut(self: *StructuralScheduler) ?*BuildScope {
        for (self.scopes.items) |*sc| {
            if (sc.is_root) return sc;
        }
        return null;
    }

    pub fn hasDirty(self: *const StructuralScheduler) bool {
        if (self.any_dirty) return true;
        for (self.scopes.items) |sc| {
            if (sc.dirty) return true;
        }
        return false;
    }

    pub fn recomputeAnyDirty(self: *StructuralScheduler) void {
        self.any_dirty = false;
        for (self.scopes.items) |sc| {
            if (sc.dirty) {
                self.any_dirty = true;
                return;
            }
        }
    }

    fn onScopeInvalidated(
        _: *reactive.Graph,
        _: reactive.ids.NodeId,
        raw: ?*anyopaque,
        collector: *reactive.graph.ReadCollector,
    ) anyerror!void {
        const sig: *ScopeSignal = @ptrCast(@alignCast(raw.?));
        const sc = sig.scheduler.findScopeMut(sig.scope_id) orelse return;
        sc.dirty = true;
        sig.scheduler.any_dirty = true;
        // Preserve existing subscriptions until the actual rebuild succeeds so a
        // deferred or failed rebuild never silently drops dependencies.
        for (sc.reads.items) |entry| {
            try collector.record(entry.producer, entry.observed_rev);
        }
    }

    fn destroySignal(alloc: std.mem.Allocator, raw: *anyopaque) void {
        alloc.destroy(@as(*ScopeSignal, @ptrCast(@alignCast(raw))));
    }

    pub fn ensureScope(
        self: *StructuralScheduler,
        graph: *reactive.Graph,
        anchor: ui.ids.MountId,
        is_root: bool,
        ctx: ?*anyopaque,
        build_fn: ?ui.descriptor.ScopeBuildFn,
    ) !*BuildScope {
        if (self.findByAnchorMut(anchor)) |existing| {
            existing.is_root = is_root;
            existing.ctx = ctx;
            existing.build_fn = build_fn;
            return existing;
        }

        const sid = if (is_root) 0 else blk: {
            const id = self.next_scope_id;
            self.next_scope_id += 1;
            break :blk id;
        };

        const sig = try graph.allocator.create(ScopeSignal);
        sig.* = .{ .scheduler = self, .scope_id = sid };
        var sig_owned = true;
        errdefer if (sig_owned) graph.allocator.destroy(sig);

        const bid = try graph.createBinding(
            sig,
            destroySignal,
            onScopeInvalidated,
            .layout,
            .{},
        );
        // Ownership transferred to `graph`'s binding node (`destroySignal` frees it).
        sig_owned = false;
        errdefer graph.disposeNode(reactive.ids.toNodeId(bid));

        try self.scopes.append(self.allocator, .{
            .id = sid,
            .anchor = anchor,
            .binding_id = bid,
            .is_root = is_root,
            .ctx = ctx,
            .build_fn = build_fn,
        });
        return &self.scopes.items[self.scopes.items.len - 1];
    }

    /// Dispose and pop scopes appended past `prev_len` (transactional rollback on
    /// partial scope registration failure).
    pub fn rollbackAppended(self: *StructuralScheduler, prev_len: usize, graph: *reactive.Graph) void {
        while (self.scopes.items.len > prev_len) {
            var sc = self.scopes.pop().?;
            graph.disposeNode(reactive.ids.toNodeId(sc.binding_id));
            sc.reads.deinit(self.allocator);
        }
        self.recomputeAnyDirty();
    }

    /// Atomically replace `scope`'s stored read list and graph dependency edges
    /// ONLY after its rebuild and reconcile commit succeeded.
    pub fn commitReads(
        self: *StructuralScheduler,
        graph: *reactive.Graph,
        scope: *BuildScope,
        next_reads: []const reactive.ids.ReadEntry,
    ) !void {
        var copy: std.ArrayList(reactive.ids.ReadEntry) = .empty;
        errdefer copy.deinit(self.allocator);
        try copy.appendSlice(self.allocator, next_reads);

        try graph.commitReadSet(reactive.ids.toNodeId(scope.binding_id), copy.items);
        if (graph.resolveNode(reactive.ids.toNodeId(scope.binding_id))) |rec| {
            rec.state = .clean;
        }
        scope.reads.deinit(self.allocator);
        scope.reads = copy;
        scope.dirty = false;
        self.recomputeAnyDirty();
    }

    /// Dispose non-root scopes whose anchor mount is no longer alive (zero stale
    /// reactive observers left behind after unmount or branch replacement).
    pub fn pruneDead(self: *StructuralScheduler, tree: *const ui.tree.MountTree, graph: *reactive.Graph) usize {
        var removed: usize = 0;
        var i: usize = 0;
        while (i < self.scopes.items.len) {
            const sc = &self.scopes.items[i];
            if (!sc.is_root and !tree.isAlive(sc.anchor)) {
                graph.disposeNode(reactive.ids.toNodeId(sc.binding_id));
                sc.reads.deinit(self.allocator);
                _ = self.scopes.orderedRemove(i);
                removed += 1;
                continue;
            }
            i += 1;
        }
        if (removed > 0) self.recomputeAnyDirty();
        return removed;
    }
};
