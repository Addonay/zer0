//! Central reactive runtime graph owning nodes, dependency edges, revisions,
//! phase guards, iterative push-and-check evaluation, cycle detection, and
//! deferred work queues.
const std = @import("std");
const core = @import("../core/root.zig");
const utils = @import("../utils/root.zig");
const ids = @import("ids.zig");
const errors = @import("errors.zig");
const phase_mod = @import("phase.zig");
const equality = @import("equality.zig");
const stats_mod = @import("stats.zig");
const edges_mod = @import("edges.zig");
const value_store = @import("value_store.zig");
const tx_mod = @import("tx.zig");

pub const ComputeFn = *const fn (graph: *Graph, node: ids.NodeId, ctx: ?*anyopaque, reads: *ReadCollector, out_box: *?value_store.Box) anyerror!void;
pub const EffectFn = *const fn (graph: *Graph, node: ids.NodeId, ctx: ?*anyopaque, reads: *ReadCollector) anyerror!?CleanupFn;
pub const CleanupFn = *const fn (ctx: ?*anyopaque) void;
pub const DestroyCtxFn = *const fn (allocator: std.mem.Allocator, ctx: *anyopaque) void;
pub const BindingApplyFn = *const fn (graph: *Graph, binding: ids.NodeId, ctx: ?*anyopaque, reads: *ReadCollector) anyerror!void;
pub const ExternalRefreshFn = *const fn (graph: *Graph, node: ids.NodeId, ctx: *anyopaque) anyerror!bool;

/// Deduplicated read collector used during memo, effect, and binding evaluation.
/// Replaces the live dependency set only after evaluation succeeds.
pub const ReadCollector = struct {
    allocator: std.mem.Allocator,
    entries: std.ArrayList(ids.ReadEntry) = .empty,
    /// Optional lookup map activated once a single evaluation reads many deps.
    large_index: ?std.AutoHashMap(u32, usize) = null,

    pub fn init(allocator: std.mem.Allocator) ReadCollector {
        return .{ .allocator = allocator };
    }

    pub fn deinit(self: *ReadCollector) void {
        self.entries.deinit(self.allocator);
        if (self.large_index) |*map| map.deinit();
        self.* = undefined;
    }

    pub fn clearRetainingCapacity(self: *ReadCollector) void {
        self.entries.clearRetainingCapacity();
        if (self.large_index) |*map| map.clearRetainingCapacity();
    }

    pub fn record(self: *ReadCollector, producer: ids.NodeId, observed_rev: u64) !void {
        if (self.large_index) |*map| {
            if (map.get(producer.slot)) |idx| {
                self.entries.items[idx].observed_rev = observed_rev;
                return;
            }
            const idx = self.entries.items.len;
            try self.entries.append(self.allocator, .{ .producer = producer, .observed_rev = observed_rev });
            errdefer _ = self.entries.pop();
            try map.put(producer.slot, idx);
            return;
        }
        // Fast linear deduplication for typical small read sets.
        for (self.entries.items) |*existing| {
            if (existing.producer.eql(producer)) {
                existing.observed_rev = observed_rev;
                return;
            }
        }
        try self.entries.append(self.allocator, .{ .producer = producer, .observed_rev = observed_rev });
        if (self.entries.items.len >= 16) {
            var map = std.AutoHashMap(u32, usize).init(self.allocator);
            errdefer map.deinit();
            try map.ensureTotalCapacity(@intCast(self.entries.items.len * 2));
            for (self.entries.items, 0..) |item, i| {
                map.putAssumeCapacity(item.producer.slot, i);
            }
            self.large_index = map;
        }
    }

    pub fn items(self: *const ReadCollector) []const ids.ReadEntry {
        return self.entries.items;
    }
};

pub const NodeRecord = struct {
    kind: ids.NodeKind,
    state: ids.NodeState = .dirty,
    generation: u32 = 1,
    /// Monotonic revision of this node's currently stored value.
    value_rev: u64 = 0,
    /// Global commit wave when this node was last enqueued (prevents dup waves).
    queued_wave: u64 = 0,
    /// Whether `value` holds a live initialized `Box`.
    has_value: bool = false,
    value: value_store.Box = undefined,
    /// Owner scope (invalid if root-owned / unowned).
    owner_scope: ids.ScopeId = ids.ScopeId.invalid(),
    /// Optional equality policy stored before first memo value is created.
    pending_policy: ?equality.ErasedPolicy = null,
    /// Type-erased callback context and optional destructor.
    ctx: ?*anyopaque = null,
    destroy_ctx: ?DestroyCtxFn = null,
    compute_fn: ?ComputeFn = null,
    effect_fn: ?EffectFn = null,
    cleanup_fn: ?CleanupFn = null,
    binding_fn: ?BindingApplyFn = null,
    external_refresh_fn: ?ExternalRefreshFn = null,
    /// Dirty classification emitted when this node changes (bindings/memos).
    dirty_mask: core.flags.DirtySet = .empty,
    /// Target phase for bindings.
    target_phase: phase_mod.Phase = .paint,
    /// Last committed external store stamp.
    external_stamp: ids.Stamp = .{},
    /// Whether this node is allowed to receive updates while hidden.
    suspended: bool = false,
    /// Next free slot index when vacant.
    next_free: u32 = invalid_slot,

    pub const invalid_slot: u32 = std.math.maxInt(u32);

    pub fn releaseOwned(self: *NodeRecord, allocator: std.mem.Allocator) void {
        if (self.cleanup_fn) |cleanup| {
            self.cleanup_fn = null;
            cleanup(self.ctx);
        }
        if (self.has_value) {
            self.value.deinit(allocator);
            self.has_value = false;
        }
        if (self.destroy_ctx) |destroy| {
            if (self.ctx) |ptr| destroy(allocator, ptr);
        }
        self.ctx = null;
        self.destroy_ctx = null;
        self.compute_fn = null;
        self.effect_fn = null;
        self.binding_fn = null;
        self.external_refresh_fn = null;
    }
};

const EvalFrame = struct {
    node: ids.NodeId,
    dep_cursor: usize = 0,
    checked_deps: bool = false,
};

/// Single-threaded reactive runtime graph. All allocations use `allocator`.
pub const Graph = struct {
    allocator: std.mem.Allocator,
    nodes: std.ArrayList(NodeRecord) = .empty,
    free_head: u32 = NodeRecord.invalid_slot,
    live_nodes: usize = 0,
    edges: edges_mod.EdgeStore,
    revision: u64 = 1,
    wave: u64 = 1,
    phase: phase_mod.Phase = .idle,
    active_scope: ids.ScopeId = ids.ScopeId.invalid(),
    stats: stats_mod.Stats = .{},
    diagnostic: errors.Diagnostic = .{},
    trace: stats_mod.TraceRing(256) = .{},
    /// Explicit iterative evaluation stack (supports 10,000+ deep memo chains).
    eval_stack: std.ArrayList(EvalFrame) = .empty,
    /// Active evaluation chain used for exact cycle path reporting across
    /// both iterative checks and re-entrant reads inside `compute_fn`.
    eval_chain: std.ArrayList(ids.NodeId) = .empty,
    /// Reusable stack for push invalidation (avoids OS recursion).
    push_stack: std.ArrayList(ids.NodeId) = .empty,
    /// Pending effects and bindings queued during the latest commit wave.
    pending_effects: std.ArrayList(ids.NodeId) = .empty,
    pending_bindings: std.ArrayList(ids.NodeId) = .empty,
    /// Registered external store nodes checked at transaction/prepare boundaries.
    externals: std.ArrayList(ids.NodeId) = .empty,
    /// Optional dirty invalidations accumulated for the host presenter.
    dirty_summary: core.flags.DirtySet = .empty,
    /// Cold debug names stored outside hot records (spec/53-internals.md).
    debug_names: utils.dense_map.SecondaryMap(ids.NodeId, []u8),
    /// Per-turn retry limit for external store churn.
    max_retries: u32 = 8,
    /// When true, all cell mutations are rejected (useful for snapshot verification).
    frozen: bool = false,
    /// Optional error handler invoked when an effect or binding fails during flush.
    on_error: ?*const fn (?*anyopaque, ids.NodeId, anyerror) void = null,
    on_error_ctx: ?*anyopaque = null,
    /// The transaction an app hook runs inside. While set and the phase is
    /// `.transaction`, `Cell.set` stages into it, `Cell.get` reads through it
    /// and `Tx.begin` opens a nested transaction that merges into it, so one
    /// hook publishes once or not at all.
    ambient: ?*tx_mod.Tx = null,

    /// An empty graph. The runtime makes one for an app; tests make their own.
    pub fn init(allocator: std.mem.Allocator) Graph {
        return .{
            .allocator = allocator,
            .edges = edges_mod.EdgeStore.init(allocator),
            .debug_names = utils.dense_map.SecondaryMap(ids.NodeId, []u8).init(allocator),
        };
    }

    /// Frees every node in it. Cells and memos made in it are then dead.
    pub fn deinit(self: *Graph) void {
        // First run cleanups for all live effects before releasing boxes/contexts.
        const saved_phase = self.phase;
        self.phase = .cleanup;
        for (self.nodes.items) |*node| {
            if (node.state != .disposed and node.cleanup_fn != null) {
                const cleanup = node.cleanup_fn.?;
                node.cleanup_fn = null;
                cleanup(node.ctx);
                self.stats.effect_cleanups += 1;
            }
        }
        self.phase = saved_phase;

        for (self.nodes.items) |*node| {
            if (node.state != .disposed) {
                node.releaseOwned(self.allocator);
                node.state = .disposed;
            }
        }
        for (self.debug_names.entries.items) |*entry| {
            if (entry.generation != 0) self.allocator.free(entry.value);
        }
        self.debug_names.deinit();
        self.edges.deinit();
        self.nodes.deinit(self.allocator);
        self.eval_stack.deinit(self.allocator);
        self.eval_chain.deinit(self.allocator);
        self.push_stack.deinit(self.allocator);
        self.pending_effects.deinit(self.allocator);
        self.pending_bindings.deinit(self.allocator);
        self.externals.deinit(self.allocator);
        self.* = undefined;
    }

    /// Goes up with every published change.
    pub fn currentRevision(self: *const Graph) u64 {
        return self.revision;
    }

    pub fn bumpRevision(self: *Graph) u64 {
        self.revision +%= 1;
        if (self.revision == 0) self.revision = 1;
        return self.revision;
    }

    pub fn nextWave(self: *Graph) u64 {
        self.wave +%= 1;
        if (self.wave == 0) self.wave = 1;
        return self.wave;
    }

    pub fn resolveNode(self: *Graph, id: ids.NodeId) ?*NodeRecord {
        if (!id.isValid() or id.slot >= self.nodes.items.len) return null;
        const rec = &self.nodes.items[id.slot];
        if (rec.state == .disposed or rec.generation != id.generation) return null;
        return rec;
    }

    pub fn resolveNodeConst(self: *const Graph, id: ids.NodeId) ?*const NodeRecord {
        if (!id.isValid() or id.slot >= self.nodes.items.len) return null;
        const rec = &self.nodes.items[id.slot];
        if (rec.state == .disposed or rec.generation != id.generation) return null;
        return rec;
    }

    /// Whether the node still exists.
    pub fn isAlive(self: *const Graph, id: ids.NodeId) bool {
        return self.resolveNodeConst(id) != null;
    }

    /// A name for the inspector and error messages. Copied.
    pub fn setDebugName(self: *Graph, id: ids.NodeId, name: []const u8) !void {
        if (!self.isAlive(id)) return error.StaleHandle;
        const owned = try self.allocator.dupe(u8, name);
        errdefer self.allocator.free(owned);
        if (try self.debug_names.insert(id, owned)) |old| {
            self.allocator.free(old);
        }
    }

    /// The name from `setDebugName`.
    pub fn getDebugName(self: *const Graph, id: ids.NodeId) ?[]const u8 {
        const ptr = self.debug_names.getConst(id) orelse return null;
        return ptr.*;
    }

    pub fn allocNode(self: *Graph, kind: ids.NodeKind, initial_state: ids.NodeState) !ids.NodeId {
        var slot: u32 = undefined;
        var generation: u32 = 1;
        if (self.free_head != NodeRecord.invalid_slot) {
            slot = self.free_head;
            const rec = &self.nodes.items[slot];
            self.free_head = rec.next_free;
            generation = rec.generation;
            rec.* = .{
                .kind = kind,
                .state = initial_state,
                .generation = generation,
                .owner_scope = self.active_scope,
            };
        } else {
            if (self.nodes.items.len >= ids.NodeId.invalid_slot) return error.OutOfMemory;
            slot = @intCast(self.nodes.items.len);
            try self.nodes.append(self.allocator, .{
                .kind = kind,
                .state = initial_state,
                .generation = 1,
                .owner_scope = self.active_scope,
            });
        }
        errdefer self.recycleUnlinkedSlot(slot);
        try self.edges.ensureNodeSlot(slot);
        self.live_nodes += 1;
        self.stats.observeNodes(self.live_nodes);
        return ids.NodeId.init(slot, generation);
    }

    fn recycleUnlinkedSlot(self: *Graph, slot: u32) void {
        const rec = &self.nodes.items[slot];
        rec.state = .disposed;
        if (rec.generation == std.math.maxInt(u32)) {
            // Retire slot rather than wrapping generation.
            rec.next_free = NodeRecord.invalid_slot;
        } else {
            rec.generation += 1;
            rec.next_free = self.free_head;
            self.free_head = slot;
        }
    }

    /// Logically dispose a node: invalidate its generation before running cleanup,
    /// disconnect every edge, release owned values, and return slot to free list.
    pub fn disposeNode(self: *Graph, id: ids.NodeId) void {
        if (!id.isValid() or id.slot >= self.nodes.items.len) return;
        const rec = &self.nodes.items[id.slot];
        if (rec.state == .disposed or rec.generation != id.generation) return;

        // Invalidate generation immediately so re-entrant cleanup sees stale handle.
        const cleanup_fn = rec.cleanup_fn;
        const cleanup_ctx = rec.ctx;
        rec.cleanup_fn = null;
        rec.state = .disposed;
        const old_gen = rec.generation;
        if (old_gen == std.math.maxInt(u32)) {
            rec.next_free = NodeRecord.invalid_slot;
        } else {
            rec.generation = old_gen + 1;
            rec.next_free = self.free_head;
            self.free_head = id.slot;
        }

        const removed_edges = self.edges.disposeNode(id.slot);
        self.stats.edges_removed += removed_edges;
        self.live_nodes -= 1;

        if (self.debug_names.remove(id)) |name| {
            self.allocator.free(name);
        }

        if (cleanup_fn) |cleanup| {
            const g = phase_mod.Guard.enter(&self.phase, .cleanup);
            defer g.exit();
            cleanup(cleanup_ctx);
            self.stats.effect_cleanups += 1;
            self.trace.record(.{ .kind = .effect_cleanup, .revision = self.revision, .node = id });
        }

        if (rec.has_value) {
            rec.value.deinit(self.allocator);
            rec.has_value = false;
        }
        if (rec.destroy_ctx) |destroy| {
            if (rec.ctx) |ptr| destroy(self.allocator, ptr);
        }
        rec.ctx = null;
        rec.destroy_ctx = null;
        rec.compute_fn = null;
        rec.effect_fn = null;
        rec.binding_fn = null;
        rec.external_refresh_fn = null;
    }

    pub fn createCell(
        self: *Graph,
        comptime T: type,
        initial: T,
        policy: equality.ErasedPolicy,
    ) !ids.CellId {
        var box = try value_store.Box.init(T, self.allocator, initial, policy);
        errdefer box.deinit(self.allocator);
        if (!box.policy.isValid(box.rawConstPtr())) {
            self.diagnostic.clear();
            self.diagnostic.kind = .non_finite_value;
            return error.NonFiniteValue;
        }
        const id = try self.allocNode(.cell, .clean);
        const rec = &self.nodes.items[id.slot];
        rec.has_value = true;
        rec.value = box;
        rec.value_rev = 1;
        return ids.castNodeId(ids.CellId, id);
    }

    pub fn createMemo(
        self: *Graph,
        comptime T: type,
        ctx: ?*anyopaque,
        destroy_ctx: ?DestroyCtxFn,
        compute_fn: ComputeFn,
        policy: equality.ErasedPolicy,
    ) !ids.MemoId {
        _ = T;
        const id = try self.allocNode(.memo, .dirty);
        const rec = &self.nodes.items[id.slot];
        rec.ctx = ctx;
        rec.destroy_ctx = destroy_ctx;
        rec.compute_fn = compute_fn;
        rec.pending_policy = policy;
        rec.value_rev = 0;
        return ids.castNodeId(ids.MemoId, id);
    }

    pub fn createEffect(
        self: *Graph,
        ctx: ?*anyopaque,
        destroy_ctx: ?DestroyCtxFn,
        effect_fn: EffectFn,
    ) !ids.EffectId {
        const id = try self.allocNode(.effect, .dirty);
        const rec = &self.nodes.items[id.slot];
        rec.ctx = ctx;
        rec.destroy_ctx = destroy_ctx;
        rec.effect_fn = effect_fn;
        return ids.castNodeId(ids.EffectId, id);
    }

    pub fn createBinding(
        self: *Graph,
        ctx: ?*anyopaque,
        destroy_ctx: ?DestroyCtxFn,
        apply_fn: BindingApplyFn,
        target_phase: phase_mod.Phase,
        dirty_mask: core.flags.DirtySet,
    ) !ids.BindingId {
        const id = try self.allocNode(.binding, .dirty);
        const rec = &self.nodes.items[id.slot];
        rec.ctx = ctx;
        rec.destroy_ctx = destroy_ctx;
        rec.binding_fn = apply_fn;
        rec.target_phase = target_phase;
        rec.dirty_mask = dirty_mask;
        return ids.castNodeId(ids.BindingId, id);
    }

    /// Guarded untracked read check.
    pub fn ensureCanRead(self: *Graph) errors.Error!void {
        if (!self.phase.canReadGraph()) {
            self.diagnostic.clear();
            self.diagnostic.kind = .graph_access_in_equality;
            self.diagnostic.phase = self.phase;
            self.diagnostic.setMessage("equality comparator attempted to read reactive graph", .{});
            return error.GraphAccessInEquality;
        }
    }

    /// Guarded cell write check.
    pub fn ensureCanWriteCell(self: *Graph, target: ids.NodeId) errors.Error!void {
        if (self.frozen) {
            self.diagnostic.recordWriteDuringBuild(self.active_scope, target, self.phase);
            self.diagnostic.setMessage("reactive graph is frozen; cell writes are disabled", .{});
            return error.WriteDuringBuild;
        }
        if (self.phase == .equality) {
            self.diagnostic.clear();
            self.diagnostic.kind = .graph_access_in_equality;
            self.diagnostic.phase = self.phase;
            self.diagnostic.node = target;
            return error.GraphAccessInEquality;
        }
        if (!self.phase.canWriteCell()) {
            self.diagnostic.recordWriteDuringBuild(self.active_scope, target, self.phase);
            return error.WriteDuringBuild;
        }
    }

    /// Mark direct subscribers of a changed node as `.dirty` and transitive
    /// downstream nodes as `.check`, enqueueing effects/bindings at most once
    /// per wave using an explicit stack (no OS recursion).
    pub fn propagateChanged(self: *Graph, root: ids.NodeId, wave_id: u64) !void {
        self.push_stack.clearRetainingCapacity();

        const root_subs = self.edges.subsOf(root.slot);
        for (root_subs) |edge_id| {
            const edge = self.edges.edgeAt(edge_id);
            if (!edge.alive) continue;
            const sub_id = edge.sub.toId();
            const sub = self.resolveNode(sub_id) orelse continue;
            if (sub.state == .evaluating) continue;
            const was_clean = sub.state == .clean;
            sub.state = .dirty;
            self.dirty_summary = self.dirty_summary.unionWith(sub.dirty_mask);
            try self.enqueueIfScheduled(sub_id, sub, wave_id);
            if (was_clean) {
                try self.push_stack.append(self.allocator, sub_id);
            }
        }

        while (self.push_stack.pop()) |curr| {
            const subs = self.edges.subsOf(curr.slot);
            for (subs) |edge_id| {
                const edge = self.edges.edgeAt(edge_id);
                if (!edge.alive) continue;
                const sub_id = edge.sub.toId();
                const sub = self.resolveNode(sub_id) orelse continue;
                if (sub.state == .evaluating) continue;
                if (sub.state == .clean) {
                    sub.state = .check;
                    try self.enqueueIfScheduled(sub_id, sub, wave_id);
                    try self.push_stack.append(self.allocator, sub_id);
                } else {
                    try self.enqueueIfScheduled(sub_id, sub, wave_id);
                }
            }
        }
    }

    fn enqueueIfScheduled(self: *Graph, id: ids.NodeId, rec: *NodeRecord, wave_id: u64) !void {
        if (rec.suspended) return;
        if (rec.queued_wave == wave_id) {
            self.stats.diamond_dedups += 1;
            return;
        }
        switch (rec.kind) {
            .effect => {
                rec.queued_wave = wave_id;
                try self.pending_effects.append(self.allocator, id);
            },
            .binding => {
                rec.queued_wave = wave_id;
                try self.pending_bindings.append(self.allocator, id);
            },
            else => {
                rec.queued_wave = wave_id;
            },
        }
    }

    /// Replace `consumer`'s dependency edges with `staged_reads` atomically.
    /// Always called after a successful evaluation even if the computed value
    /// compared equal to the previous cached value (spec/40-reactivity.md).
    pub fn commitReadSet(self: *Graph, consumer: ids.NodeId, staged: []const ids.ReadEntry) !void {
        const sub_ref = ids.NodeRef.fromId(consumer);
        // Disconnect edges that are no longer present in `staged`.
        var idx: usize = 0;
        while (idx < self.edges.depsOf(consumer.slot).len) {
            const edge_id = self.edges.depsOf(consumer.slot)[idx];
            const edge = self.edges.edgeAt(edge_id);
            var keep = false;
            for (staged) |entry| {
                if (edge.dep.eql(ids.NodeRef.fromId(entry.producer))) {
                    keep = true;
                    break;
                }
            }
            if (keep) {
                idx += 1;
            } else {
                self.edges.disconnect(edge_id);
                self.stats.edges_removed += 1;
            }
        }
        // Connect new edges and refresh observed revisions on kept edges.
        for (staged) |entry| {
            if (!self.isAlive(entry.producer)) continue;
            const res = try self.edges.connect(ids.NodeRef.fromId(entry.producer), sub_ref, entry.observed_rev);
            if (res.created) self.stats.edges_added += 1;
        }
        self.stats.observeEdges(self.edges.live_count);
    }

    /// Check whether `node` is currently on `eval_chain` and record cycle path.
    fn checkCycle(self: *Graph, target: ids.NodeId) bool {
        for (self.eval_chain.items, 0..) |active, idx| {
            if (active.eql(target)) {
                var path_buf: [errors.Diagnostic.max_cycle_depth]ids.NodeId = undefined;
                const remaining = self.eval_chain.items.len - idx;
                const take = @min(remaining, errors.Diagnostic.max_cycle_depth - 1);
                @memcpy(path_buf[0..take], self.eval_chain.items[idx..][0..take]);
                path_buf[take] = target;
                self.diagnostic.recordCycle(path_buf[0 .. take + 1], self.phase);
                self.stats.cycles_detected += 1;
                self.trace.record(.{ .kind = .cycle_detected, .revision = self.revision, .node = target });
                return true;
            }
        }
        return false;
    }

    /// Iteratively validate and recompute `target` if `.check` or `.dirty`.
    /// Safe for 10,000+ deep memo chains and catches cycles across dynamic reads.
    pub fn ensureCurrent(self: *Graph, target: ids.NodeId) anyerror!void {
        try self.ensureCanRead();
        const initial = self.resolveNode(target) orelse return error.StaleHandle;
        if (initial.state == .evaluating) {
            _ = self.checkCycle(target);
            return error.CycleDetected;
        }
        if (initial.state == .clean or initial.kind == .cell or initial.kind == .external) {
            return;
        }

        const stack_base = self.eval_stack.items.len;
        const chain_base = self.eval_chain.items.len;
        errdefer {
            while (self.eval_stack.items.len > stack_base) {
                const frame = self.eval_stack.pop().?;
                if (self.resolveNode(frame.node)) |rec| {
                    if (rec.state == .evaluating) rec.state = .dirty;
                }
            }
            self.eval_chain.shrinkRetainingCapacity(chain_base);
        }

        try self.eval_stack.append(self.allocator, .{ .node = target });
        try self.eval_chain.append(self.allocator, target);

        while (self.eval_stack.items.len > stack_base) {
            const top_idx = self.eval_stack.items.len - 1;
            const node_id = self.eval_stack.items[top_idx].node;
            const rec = self.resolveNode(node_id) orelse return error.StaleHandle;

            if (rec.kind == .cell or rec.kind == .external or rec.state == .clean) {
                _ = self.eval_stack.pop();
                _ = self.eval_chain.pop();
                continue;
            }

            if (rec.state == .check and !self.eval_stack.items[top_idx].checked_deps) {
                const deps = self.edges.depsOf(node_id.slot);
                const cursor = self.eval_stack.items[top_idx].dep_cursor;
                if (cursor < deps.len) {
                    const edge = self.edges.edgeAt(deps[cursor]);
                    self.eval_stack.items[top_idx].dep_cursor = cursor + 1;
                    const dep_id = edge.dep.toId();
                    const dep_rec = self.resolveNode(dep_id) orelse {
                        // A producer was disposed; force recomputation.
                        rec.state = .dirty;
                        continue;
                    };
                    if (dep_rec.state == .evaluating) {
                        _ = self.checkCycle(dep_id);
                        return error.CycleDetected;
                    }
                    if (dep_rec.state == .check or dep_rec.state == .dirty) {
                        try self.eval_stack.append(self.allocator, .{ .node = dep_id });
                        try self.eval_chain.append(self.allocator, dep_id);
                        continue;
                    }
                    // Producer is clean; compare observed revision.
                    if (dep_rec.value_rev != edge.observed_rev) {
                        rec.state = .dirty;
                    }
                    continue;
                }
                // Finished checking every dependency.
                self.eval_stack.items[top_idx].checked_deps = true;
                // Re-check every observed revision in case an earlier sibling
                // was invalidated or a producer bumped while checking later siblings.
                if (rec.state == .check) {
                    var any_changed = false;
                    for (deps) |edge_id| {
                        const edge = self.edges.edgeAt(edge_id);
                        const dep_rec = self.resolveNodeConst(edge.dep.toId()) orelse {
                            any_changed = true;
                            break;
                        };
                        if (dep_rec.value_rev != edge.observed_rev) {
                            any_changed = true;
                            break;
                        }
                    }
                    if (!any_changed and rec.has_value) {
                        rec.state = .clean;
                        self.stats.memo_skipped += 1;
                        self.trace.record(.{ .kind = .memo_clean_skip, .revision = self.revision, .node = node_id });
                        _ = self.eval_stack.pop();
                        _ = self.eval_chain.pop();
                        continue;
                    }
                    rec.state = .dirty;
                }
            }

            if (rec.kind == .memo) {
                try self.evaluateMemo(node_id);
                _ = self.eval_stack.pop();
                _ = self.eval_chain.pop();
                continue;
            }

            // Effects and bindings are flushed explicitly by `flushEffects` / `flushBindings`.
            _ = self.eval_stack.pop();
            _ = self.eval_chain.pop();
        }
    }

    fn evaluateMemo(self: *Graph, node_id: ids.NodeId) anyerror!void {
        const rec_before = self.resolveNode(node_id) orelse return error.StaleHandle;
        const compute_fn = rec_before.compute_fn orelse return error.StaleHandle;
        const ctx = rec_before.ctx;
        rec_before.state = .evaluating;
        errdefer {
            if (self.resolveNode(node_id)) |r| {
                if (r.state == .evaluating) r.state = .dirty;
            }
        }

        var collector = ReadCollector.init(self.allocator);
        defer collector.deinit();

        var candidate_box: ?value_store.Box = null;
        defer {
            if (candidate_box) |*b| b.deinit(self.allocator);
        }

        const guard = phase_mod.Guard.enter(&self.phase, .prepare);
        defer guard.exit();

        try compute_fn(self, node_id, ctx, &collector, &candidate_box);
        self.stats.memo_evals += 1;

        var new_box = candidate_box orelse return error.StaleHandle;
        candidate_box = null;
        var moved_into_rec = false;
        errdefer if (!moved_into_rec) new_box.deinit(self.allocator);

        const rec = self.resolveNode(node_id) orelse return error.StaleHandle;
        var changed = false;
        if (!rec.has_value) {
            if (!new_box.policy.isValid(new_box.rawConstPtr())) return error.NonFiniteValue;
            rec.value = new_box;
            rec.has_value = true;
            moved_into_rec = true;
            rec.value_rev += 1;
            if (rec.value_rev == 0) rec.value_rev = 1;
            rec.pending_policy = null;
            // Commit read set before propagating.
            try self.commitReadSet(node_id, collector.items());
            rec.state = .clean;
            self.trace.record(.{ .kind = .memo_eval, .revision = self.revision, .node = node_id, .aux = rec.value_rev });
            return;
        }

        // Compare under the equality phase guard so comparators cannot read graph.
        {
            const eq_guard = phase_mod.Guard.enter(&self.phase, .equality);
            defer eq_guard.exit();
            self.stats.eq_calls += 1;
            changed = try rec.value.swapIfChanged(&new_box);
        }
        // Destroy the losing value (old value if changed, new value if equal).
        new_box.deinit(self.allocator);

        // Spec 40: ALWAYS publish the new dependency set even if result compared equal.
        try self.commitReadSet(node_id, collector.items());
        rec.state = .clean;

        if (changed) {
            rec.value_rev += 1;
            if (rec.value_rev == 0) rec.value_rev = 1;
            // Direct subscribers must recompute; mark them `.dirty` immediately.
            for (self.edges.subsOf(node_id.slot)) |edge_id| {
                const edge = self.edges.edgeAt(edge_id);
                if (!edge.alive) continue;
                if (self.resolveNode(edge.sub.toId())) |sub| {
                    if (sub.state == .check or sub.state == .clean) {
                        sub.state = .dirty;
                    }
                    if (sub.kind == .effect or sub.kind == .binding) {
                        self.dirty_summary = self.dirty_summary.unionWith(sub.dirty_mask);
                    }
                }
            }
            self.trace.record(.{ .kind = .memo_eval, .revision = self.revision, .node = node_id, .aux = rec.value_rev });
        } else {
            self.stats.memo_unchanged += 1;
            self.trace.record(.{ .kind = .memo_unchanged, .revision = self.revision, .node = node_id, .aux = rec.value_rev });
        }
    }

    /// Run an effect node if `.dirty` or if any dependency revision moved while `.check`.
    pub fn runEffectIfNeeded(self: *Graph, effect_id: ids.NodeId) anyerror!bool {
        const rec_check = self.resolveNode(effect_id) orelse return false;
        if (rec_check.kind != .effect or rec_check.suspended) return false;

        if (rec_check.state == .clean) return false;
        if (rec_check.state == .check) {
            var changed = false;
            const deps = self.edges.depsOf(effect_id.slot);
            for (deps) |edge_id| {
                const edge = self.edges.edgeAt(edge_id);
                const dep_id = edge.dep.toId();
                const dep = self.resolveNode(dep_id) orelse {
                    changed = true;
                    break;
                };
                if (dep.state == .check or dep.state == .dirty) {
                    try self.ensureCurrent(dep_id);
                }
                const dep_after = self.resolveNodeConst(dep_id) orelse {
                    changed = true;
                    break;
                };
                if (dep_after.value_rev != edge.observed_rev) {
                    changed = true;
                    break;
                }
            }
            const rec_now = self.resolveNode(effect_id) orelse return false;
            if (!changed) {
                rec_now.state = .clean;
                return false;
            }
            rec_now.state = .dirty;
        }

        const rec_run = self.resolveNode(effect_id) orelse return false;
        const effect_fn = rec_run.effect_fn orelse return false;
        const prev_cleanup = rec_run.cleanup_fn;
        const ctx = rec_run.ctx;
        rec_run.cleanup_fn = null;

        // Clean up the superseded registration before entering the new effect.
        if (prev_cleanup) |cleanup| {
            const cg = phase_mod.Guard.enter(&self.phase, .cleanup);
            defer cg.exit();
            cleanup(ctx);
            self.stats.effect_cleanups += 1;
            self.trace.record(.{ .kind = .effect_cleanup, .revision = self.revision, .node = effect_id });
        }

        if (!self.isAlive(effect_id)) return false;

        var collector = ReadCollector.init(self.allocator);
        defer collector.deinit();

        const eg = phase_mod.Guard.enter(&self.phase, .effect);
        defer eg.exit();

        const next_cleanup = try effect_fn(self, effect_id, ctx, &collector);
        if (self.resolveNode(effect_id)) |after| {
            after.cleanup_fn = next_cleanup;
            try self.commitReadSet(effect_id, collector.items());
            after.state = .clean;
            after.value_rev += 1;
            self.stats.effect_runs += 1;
            self.trace.record(.{ .kind = .effect_run, .revision = self.revision, .node = effect_id });
            return true;
        } else if (next_cleanup) |cleanup| {
            cleanup(ctx);
            self.stats.effect_cleanups += 1;
        }
        return false;
    }

    /// Queue an effect to run on the next flush, as a new one must: nothing
    /// it reads has changed yet, so no commit would queue it.
    pub fn scheduleEffect(self: *Graph, id: ids.EffectId) !void {
        const nid = ids.toNodeId(id);
        const rec = self.resolveNode(nid) orelse return error.StaleHandle;
        if (rec.kind != .effect) return error.TypeMismatch;
        rec.state = .dirty;
        for (self.pending_effects.items) |p| if (p.eql(nid)) return;
        try self.pending_effects.append(self.allocator, nid);
    }

    /// Flush all queued effects from the latest commit wave.
    pub fn flushEffects(self: *Graph) anyerror!usize {
        var ran: usize = 0;
        var batch: std.ArrayList(ids.NodeId) = .empty;
        defer batch.deinit(self.allocator);
        try batch.appendSlice(self.allocator, self.pending_effects.items);
        self.pending_effects.clearRetainingCapacity();

        for (batch.items) |id| {
            if (!self.isAlive(id)) continue;
            if (try self.runEffectIfNeeded(id)) ran += 1;
        }
        return ran;
    }

    /// Flush all queued bindings whose producer revisions moved.
    pub fn flushBindings(self: *Graph) anyerror!usize {
        var ran: usize = 0;
        var batch: std.ArrayList(ids.NodeId) = .empty;
        defer batch.deinit(self.allocator);
        try batch.appendSlice(self.allocator, self.pending_bindings.items);
        self.pending_bindings.clearRetainingCapacity();

        for (batch.items) |id| {
            const rec = self.resolveNode(id) orelse continue;
            if (rec.kind != .binding or rec.suspended or rec.state == .clean) continue;

            if (rec.state == .check) {
                var changed = false;
                for (self.edges.depsOf(id.slot)) |edge_id| {
                    const edge = self.edges.edgeAt(edge_id);
                    const dep_id = edge.dep.toId();
                    try self.ensureCurrent(dep_id);
                    const dep_after = self.resolveNodeConst(dep_id) orelse {
                        changed = true;
                        break;
                    };
                    if (dep_after.value_rev != edge.observed_rev) {
                        changed = true;
                        break;
                    }
                }
                const rec_after = self.resolveNode(id) orelse continue;
                if (!changed) {
                    rec_after.state = .clean;
                    continue;
                }
                rec_after.state = .dirty;
            }

            const rec_run = self.resolveNode(id) orelse continue;
            const apply_fn = rec_run.binding_fn orelse continue;
            const ctx = rec_run.ctx;
            var collector = ReadCollector.init(self.allocator);
            defer collector.deinit();

            const bg = phase_mod.Guard.enter(&self.phase, rec_run.target_phase);
            defer bg.exit();
            try apply_fn(self, id, ctx, &collector);
            if (self.resolveNode(id)) |after| {
                try self.commitReadSet(id, collector.items());
                after.state = .clean;
                self.dirty_summary = self.dirty_summary.unionWith(after.dirty_mask);
                ran += 1;
            }
        }
        return ran;
    }

    pub fn takeDirtySummary(self: *Graph) core.flags.DirtySet {
        const out = self.dirty_summary;
        self.dirty_summary = .empty;
        return out;
    }

    /// Freeze/unfreeze all cell mutations on this graph.
    pub fn freeze(self: *Graph) void {
        self.frozen = true;
    }

    pub fn unfreeze(self: *Graph) void {
        self.frozen = false;
    }

    pub fn isFrozen(self: *const Graph) bool {
        return self.frozen;
    }

    pub fn hasDirtyWork(self: *const Graph) bool {
        return self.pending_effects.items.len > 0 or self.pending_bindings.items.len > 0;
    }

    pub fn countByKind(self: *const Graph, kind: ids.NodeKind) usize {
        var total: usize = 0;
        for (self.nodes.items) |rec| {
            if (rec.state != .disposed and rec.kind == kind) total += 1;
        }
        return total;
    }

    /// Dispose every live node owned by `scope_id` without disposing the scope itself.
    pub fn disposeByScope(self: *Graph, scope_id: ids.ScopeId) usize {
        if (!scope_id.isValid()) return 0;
        var doomed: std.ArrayList(ids.NodeId) = .empty;
        defer doomed.deinit(self.allocator);
        for (self.nodes.items, 0..) |rec, slot| {
            if (rec.state != .disposed and rec.owner_scope.eql(scope_id)) {
                doomed.append(self.allocator, ids.NodeId.init(@intCast(slot), rec.generation)) catch break;
            }
        }
        for (doomed.items) |nid| {
            self.disposeNode(nid);
        }
        return doomed.items.len;
    }

    pub fn setErrorHandler(
        self: *Graph,
        ctx: ?*anyopaque,
        handler: ?*const fn (?*anyopaque, ids.NodeId, anyerror) void,
    ) void {
        self.on_error_ctx = ctx;
        self.on_error = handler;
    }

    /// Flush queued effects, forwarding individual failures to `on_error` when installed.
    pub fn flushEffectsGuarded(self: *Graph) usize {
        var ran: usize = 0;
        var batch: std.ArrayList(ids.NodeId) = .empty;
        defer batch.deinit(self.allocator);
        batch.appendSlice(self.allocator, self.pending_effects.items) catch return 0;
        self.pending_effects.clearRetainingCapacity();

        for (batch.items) |id| {
            if (!self.isAlive(id)) continue;
            const did_run = self.runEffectIfNeeded(id) catch |err| {
                if (self.on_error) |handler| handler(self.on_error_ctx, id, err);
                continue;
            };
            if (did_run) ran += 1;
        }
        return ran;
    }

    /// Safely dispose every live node & edge in this graph while keeping its
    /// backing allocations reusable (invoked during HMR before unloading the
    /// previous guest `.so` so all guest destructors run while mapped).
    pub fn resetForHmr(self: *Graph) void {
        self.pending_effects.clearRetainingCapacity();
        self.pending_bindings.clearRetainingCapacity();
        self.eval_stack.clearRetainingCapacity();
        self.eval_chain.clearRetainingCapacity();
        self.push_stack.clearRetainingCapacity();
        self.externals.clearRetainingCapacity();
        for (self.nodes.items, 0..) |rec, slot| {
            if (rec.state != .disposed) {
                self.disposeNode(ids.NodeId.init(@intCast(slot), rec.generation));
            }
        }
        self.dirty_summary = .empty;
        self.phase = .idle;
        self.active_scope = ids.ScopeId.invalid();
        self.on_error = null;
        self.on_error_ctx = null;
    }

    /// Check graph-wide structural invariants (for tests and debug builds).
    pub fn verifyInvariants(self: *const Graph) void {
        self.edges.verifyInvariants();
        var counted_live: usize = 0;
        for (self.nodes.items) |rec| {
            if (rec.state == .disposed) continue;
            counted_live += 1;
            std.debug.assert(rec.state != .evaluating);
        }
        std.debug.assert(counted_live == self.live_nodes);
    }
};

test "graph node allocation, disposal, and debug names reuse slots safely" {
    var g = Graph.init(std.testing.allocator);
    defer g.deinit();

    const a = try g.createCell(i64, 10, equality.defaultPolicy(i64));
    try g.setDebugName(ids.toNodeId(a), "counter");
    try std.testing.expectEqualStrings("counter", g.getDebugName(ids.toNodeId(a)).?);

    g.disposeNode(ids.toNodeId(a));
    try std.testing.expect(!g.isAlive(ids.toNodeId(a)));
    try std.testing.expect(g.getDebugName(ids.toNodeId(a)) == null);

    const b = try g.createCell(i64, 20, equality.defaultPolicy(i64));
    try std.testing.expectEqual(a.slot, b.slot);
    try std.testing.expect(a.generation != b.generation);
    g.verifyInvariants();
}
