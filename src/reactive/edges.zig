//! Dependency graph edge storage using an inline two-edge representation that
//! spills to a size-classed pooled slab for larger fan-in/fan-out sets, with
//! O(1) swap-remove reverse links matching spec/40-reactivity.md.
const std = @import("std");
const ids = @import("ids.zig");

pub const invalid_edge: u32 = std.math.maxInt(u32);
pub const inline_cap: usize = 2;

/// Single directed dependency edge from `dep` (producer) to `sub` (consumer).
pub const Edge = struct {
    dep: ids.NodeRef,
    sub: ids.NodeRef,
    observed_rev: u64,
    /// Index of this edge ID inside `dep`'s subscriber list.
    dep_pos: u32,
    /// Index of this edge ID inside `sub`'s dependency list.
    sub_pos: u32,
    alive: bool = false,
};

/// Pooled slab of `u32` edge-ID arrays organized by power-of-two capacity
/// classes so branch flips reuse freed chunks with zero steady-state leakage.
pub const EdgeSlab = struct {
    allocator: std.mem.Allocator,
    words: std.ArrayList(u32) = .empty,
    /// Free-list heads indexed by size class (class 0 => 4, class 1 => 8, ...).
    free_lists: [max_classes]u32 = @splat(invalid_edge),

    const min_cap: usize = 4;
    const min_shift: u5 = 2; // 1 << 2 == 4
    const max_classes: usize = 24;

    pub fn init(allocator: std.mem.Allocator) EdgeSlab {
        return .{ .allocator = allocator };
    }

    pub fn deinit(self: *EdgeSlab) void {
        self.words.deinit(self.allocator);
        self.* = undefined;
    }

    fn classFor(cap: usize) usize {
        std.debug.assert(cap >= min_cap);
        const shift: usize = std.math.log2_int_ceil(usize, cap);
        const cls = shift - min_shift;
        std.debug.assert(cls < max_classes);
        return cls;
    }

    fn capForClass(cls: usize) usize {
        return @as(usize, 1) << @intCast(cls + min_shift);
    }

    pub fn alloc(self: *EdgeSlab, needed: usize) !struct { start: u32, cap: u32 } {
        const target = @max(needed, min_cap);
        const cls = classFor(target);
        const cap = capForClass(cls);
        if (self.free_lists[cls] != invalid_edge) {
            const start = self.free_lists[cls];
            self.free_lists[cls] = self.words.items[start];
            return .{ .start = start, .cap = @intCast(cap) };
        }
        const start: u32 = @intCast(self.words.items.len);
        try self.words.resize(self.allocator, self.words.items.len + cap);
        return .{ .start = start, .cap = @intCast(cap) };
    }

    pub fn free(self: *EdgeSlab, start: u32, cap: u32) void {
        const cls = classFor(cap);
        self.words.items[start] = self.free_lists[cls];
        self.free_lists[cls] = start;
    }

    pub fn slice(self: *const EdgeSlab, start: u32, len: u32) []const u32 {
        return self.words.items[start..][0..len];
    }

    pub fn sliceMut(self: *EdgeSlab, start: u32, len: u32) []u32 {
        return self.words.items[start..][0..len];
    }
};

/// Inline-2 edge list that spills cleanly to `EdgeSlab` once `len > 2`.
pub const EdgeList = struct {
    len: u32 = 0,
    cap: u32 = inline_cap,
    storage: union {
        inline_ids: [inline_cap]u32,
        slab_start: u32,
    } = .{ .inline_ids = .{ invalid_edge, invalid_edge } },

    pub fn isInline(self: *const EdgeList) bool {
        return self.cap <= inline_cap;
    }

    pub fn items(self: *const EdgeList, slab: *const EdgeSlab) []const u32 {
        if (self.isInline()) return self.storage.inline_ids[0..self.len];
        return slab.slice(self.storage.slab_start, self.len);
    }

    pub fn itemsMut(self: *EdgeList, slab: *EdgeSlab) []u32 {
        if (self.isInline()) return self.storage.inline_ids[0..self.len];
        return slab.sliceMut(self.storage.slab_start, self.len);
    }

    pub fn push(self: *EdgeList, slab: *EdgeSlab, edge_id: u32) !u32 {
        if (self.len < self.cap) {
            const pos = self.len;
            if (self.isInline()) {
                self.storage.inline_ids[pos] = edge_id;
            } else {
                slab.words.items[self.storage.slab_start + pos] = edge_id;
            }
            self.len += 1;
            return pos;
        }
        const next_cap: usize = @as(usize, self.cap) * 2;
        const block = try slab.alloc(next_cap);
        const dst = slab.words.items[block.start..][0..self.len];
        if (self.isInline()) {
            @memcpy(dst, self.storage.inline_ids[0..self.len]);
        } else {
            const src = slab.words.items[self.storage.slab_start..][0..self.len];
            @memcpy(dst, src);
            slab.free(self.storage.slab_start, self.cap);
        }
        self.storage = .{ .slab_start = block.start };
        self.cap = block.cap;
        const pos = self.len;
        slab.words.items[block.start + pos] = edge_id;
        self.len += 1;
        return pos;
    }

    /// Remove the edge at `pos` via swap-remove. Returns the moved edge ID if
    /// another edge took its place, or `null` when removing the tail element.
    pub fn swapRemove(self: *EdgeList, slab: *EdgeSlab, pos: u32) ?u32 {
        std.debug.assert(pos < self.len);
        const last = self.len - 1;
        var moved: ?u32 = null;
        if (pos != last) {
            const buf = self.itemsMut(slab);
            buf[pos] = buf[last];
            moved = buf[pos];
        }
        self.len = last;
        // Shrink back to inline when empty so freed slab chunks return immediately.
        if (self.len == 0 and !self.isInline()) {
            slab.free(self.storage.slab_start, self.cap);
            self.cap = inline_cap;
            self.storage = .{ .inline_ids = .{ invalid_edge, invalid_edge } };
        }
        return moved;
    }

    pub fn release(self: *EdgeList, slab: *EdgeSlab) void {
        if (!self.isInline()) {
            slab.free(self.storage.slab_start, self.cap);
        }
        self.* = .{};
    }
};

/// Per-node dependency and subscriber lists.
pub const NodeEdges = struct {
    deps: EdgeList = .{},
    subs: EdgeList = .{},
};

/// Complete directed bipartite edge store with O(1) connect/disconnect and
/// symmetric invariant checking.
pub const EdgeStore = struct {
    allocator: std.mem.Allocator,
    edges: std.ArrayList(Edge) = .empty,
    free_edges: std.ArrayList(u32) = .empty,
    nodes: std.ArrayList(NodeEdges) = .empty,
    slab: EdgeSlab,
    live_count: usize = 0,

    pub fn init(allocator: std.mem.Allocator) EdgeStore {
        return .{
            .allocator = allocator,
            .slab = EdgeSlab.init(allocator),
        };
    }

    pub fn deinit(self: *EdgeStore) void {
        self.edges.deinit(self.allocator);
        self.free_edges.deinit(self.allocator);
        self.nodes.deinit(self.allocator);
        self.slab.deinit();
        self.* = undefined;
    }

    pub fn ensureNodeSlot(self: *EdgeStore, slot: u32) !void {
        const needed = @as(usize, slot) + 1;
        if (self.nodes.items.len >= needed) return;
        const old = self.nodes.items.len;
        try self.nodes.resize(self.allocator, needed);
        for (self.nodes.items[old..]) |*entry| entry.* = .{};
    }

    pub fn depsOf(self: *const EdgeStore, slot: u32) []const u32 {
        if (slot >= self.nodes.items.len) return &.{};
        return self.nodes.items[slot].deps.items(&self.slab);
    }

    pub fn subsOf(self: *const EdgeStore, slot: u32) []const u32 {
        if (slot >= self.nodes.items.len) return &.{};
        return self.nodes.items[slot].subs.items(&self.slab);
    }

    pub fn edgeAt(self: *const EdgeStore, edge_id: u32) *const Edge {
        return &self.edges.items[edge_id];
    }

    pub fn edgeAtMut(self: *EdgeStore, edge_id: u32) *Edge {
        return &self.edges.items[edge_id];
    }

    /// Look up an existing edge from `dep` to `sub` without allocating.
    pub fn findEdge(self: *const EdgeStore, dep: ids.NodeRef, sub: ids.NodeRef) ?u32 {
        if (sub.slot >= self.nodes.items.len) return null;
        for (self.depsOf(sub.slot)) |edge_id| {
            const e = self.edges.items[edge_id];
            if (e.alive and e.dep.eql(dep) and e.sub.eql(sub)) return edge_id;
        }
        return null;
    }

    /// Connect `dep` -> `sub` recording `observed_rev`. Updates `observed_rev`
    /// if the edge already exists (deduplicating repeated reads).
    pub fn connect(self: *EdgeStore, dep: ids.NodeRef, sub: ids.NodeRef, observed_rev: u64) !struct { id: u32, created: bool } {
        if (self.findEdge(dep, sub)) |existing| {
            self.edges.items[existing].observed_rev = observed_rev;
            return .{ .id = existing, .created = false };
        }
        try self.ensureNodeSlot(dep.slot);
        try self.ensureNodeSlot(sub.slot);

        const reused = self.free_edges.items.len > 0;
        const edge_id: u32 = if (reused)
            self.free_edges.pop().?
        else blk: {
            const id: u32 = @intCast(self.edges.items.len);
            try self.edges.append(self.allocator, .{
                .dep = dep,
                .sub = sub,
                .observed_rev = observed_rev,
                .dep_pos = 0,
                .sub_pos = 0,
                .alive = false,
            });
            break :blk id;
        };
        errdefer {
            if (reused) {
                self.free_edges.appendAssumeCapacity(edge_id);
            } else {
                _ = self.edges.pop();
            }
        }

        const dep_pos = try self.nodes.items[dep.slot].subs.push(&self.slab, edge_id);
        errdefer _ = self.nodes.items[dep.slot].subs.swapRemove(&self.slab, dep_pos);

        const sub_pos = try self.nodes.items[sub.slot].deps.push(&self.slab, edge_id);

        self.edges.items[edge_id] = .{
            .dep = dep,
            .sub = sub,
            .observed_rev = observed_rev,
            .dep_pos = dep_pos,
            .sub_pos = sub_pos,
            .alive = true,
        };
        self.live_count += 1;
        return .{ .id = edge_id, .created = true };
    }

    /// Disconnect a single edge by ID in O(1) time.
    pub fn disconnect(self: *EdgeStore, edge_id: u32) void {
        const edge = self.edges.items[edge_id];
        if (!edge.alive) return;

        if (self.nodes.items[edge.dep.slot].subs.swapRemove(&self.slab, edge.dep_pos)) |moved_id| {
            self.edges.items[moved_id].dep_pos = edge.dep_pos;
        }
        if (self.nodes.items[edge.sub.slot].deps.swapRemove(&self.slab, edge.sub_pos)) |moved_id| {
            self.edges.items[moved_id].sub_pos = edge.sub_pos;
        }

        self.edges.items[edge_id].alive = false;
        self.free_edges.append(self.allocator, edge_id) catch {
            // Leaving an unreachable dead slot never corrupts live edges;
            // memory is still reclaimed cleanly on `deinit`.
        };
        self.live_count -= 1;
    }

    /// Disconnect all incoming dependencies of `sub_slot`. Returns removed count.
    pub fn clearDeps(self: *EdgeStore, sub_slot: u32) usize {
        if (sub_slot >= self.nodes.items.len) return 0;
        var removed: usize = 0;
        while (self.nodes.items[sub_slot].deps.len > 0) {
            const list = self.nodes.items[sub_slot].deps.items(&self.slab);
            self.disconnect(list[list.len - 1]);
            removed += 1;
        }
        return removed;
    }

    /// Disconnect all outgoing subscribers of `dep_slot`. Returns removed count.
    pub fn clearSubs(self: *EdgeStore, dep_slot: u32) usize {
        if (dep_slot >= self.nodes.items.len) return 0;
        var removed: usize = 0;
        while (self.nodes.items[dep_slot].subs.len > 0) {
            const list = self.nodes.items[dep_slot].subs.items(&self.slab);
            self.disconnect(list[list.len - 1]);
            removed += 1;
        }
        return removed;
    }

    /// Release all edges touching `slot` and reclaim its inline/slab storage.
    pub fn disposeNode(self: *EdgeStore, slot: u32) usize {
        if (slot >= self.nodes.items.len) return 0;
        const removed = self.clearDeps(slot) + self.clearSubs(slot);
        self.nodes.items[slot].deps.release(&self.slab);
        self.nodes.items[slot].subs.release(&self.slab);
        return removed;
    }

    /// Verify forward/reverse edge symmetry, reverse positions, and live count.
    pub fn verifyInvariants(self: *const EdgeStore) void {
        var counted_alive: usize = 0;
        var dep_refs: usize = 0;
        var sub_refs: usize = 0;

        for (self.edges.items, 0..) |edge, i| {
            if (!edge.alive) continue;
            counted_alive += 1;
            const dep_list = self.subsOf(edge.dep.slot);
            const sub_list = self.depsOf(edge.sub.slot);
            std.debug.assert(edge.dep_pos < dep_list.len);
            std.debug.assert(dep_list[edge.dep_pos] == i);
            std.debug.assert(edge.sub_pos < sub_list.len);
            std.debug.assert(sub_list[edge.sub_pos] == i);
        }
        for (self.nodes.items) |node| {
            dep_refs += node.deps.items(&self.slab).len;
            sub_refs += node.subs.items(&self.slab).len;
        }
        std.debug.assert(counted_alive == self.live_count);
        std.debug.assert(dep_refs == self.live_count);
        std.debug.assert(sub_refs == self.live_count);
    }
};

test "edge store handles inline, spilled slab, deduplication and cleanup" {
    var store = EdgeStore.init(std.testing.allocator);
    defer store.deinit();

    const sub = ids.NodeRef{ .slot = 0, .generation = 1 };
    for (1..12) |i| {
        const dep = ids.NodeRef{ .slot = @intCast(i), .generation = 1 };
        const first = try store.connect(dep, sub, i * 10);
        try std.testing.expect(first.created);
        // Repeating the same edge updates observed_rev without duplicating.
        const second = try store.connect(dep, sub, i * 10 + 1);
        try std.testing.expect(!second.created);
        try std.testing.expectEqual(@as(u64, i * 10 + 1), store.edgeAt(second.id).observed_rev);
    }

    try std.testing.expectEqual(@as(usize, 11), store.live_count);
    try std.testing.expectEqual(@as(usize, 11), store.depsOf(0).len);
    store.verifyInvariants();

    // Disconnect middle edge, check swap-remove keeps reverse links valid.
    const mid = store.findEdge(.{ .slot = 5, .generation = 1 }, sub).?;
    store.disconnect(mid);
    try std.testing.expectEqual(@as(usize, 10), store.live_count);
    store.verifyInvariants();

    // Releasing consumer clears all remaining edges and reuses slab storage.
    _ = store.disposeNode(0);
    try std.testing.expectEqual(@as(usize, 0), store.live_count);
    store.verifyInvariants();
}

test "edge store branch flip does not leak edges or slab words" {
    var store = EdgeStore.init(std.testing.allocator);
    defer store.deinit();

    const consumer = ids.NodeRef{ .slot = 0, .generation = 1 };
    for (0..64) |_| {
        for (1..9) |d| {
            _ = try store.connect(.{ .slot = @intCast(d), .generation = 1 }, consumer, 1);
        }
        try std.testing.expectEqual(@as(usize, 8), store.live_count);
        _ = store.clearDeps(0);
        try std.testing.expectEqual(@as(usize, 0), store.live_count);
    }
    store.verifyInvariants();
    // Free-list reuse keeps slab growth bounded across repeated flips.
    try std.testing.expect(store.slab.words.items.len <= 16);
}
