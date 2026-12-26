//! Failure-atomic staging journal matching spec/53-internals.md.
//! Records newly created reactive nodes and deferred releases during staged
//! build/reconciliation. On failure, rolls back acquired nodes in reverse order
//! without invoking live effects; on commit, transfers ownership and drains
//! deferred releases in safe order.
const std = @import("std");
const ids = @import("../../reactive/ids.zig");
const graph_mod = @import("../../reactive/graph.zig");

pub const Journal = struct {
    graph: *graph_mod.Graph,
    acquired_nodes: std.ArrayList(ids.NodeId) = .empty,
    deferred_releases: std.ArrayList(ids.NodeId) = .empty,
    committed: bool = false,

    pub fn init(graph: *graph_mod.Graph) Journal {
        return .{ .graph = graph };
    }

    pub fn deinit(self: *Journal) void {
        if (!self.committed) {
            self.rollback();
        }
        self.acquired_nodes.deinit(self.graph.allocator);
        self.deferred_releases.deinit(self.graph.allocator);
        self.* = undefined;
    }

    /// Track a newly created node so rollback disposes it if staging fails.
    pub fn recordAcquired(self: *Journal, node: ids.NodeId) !void {
        try self.acquired_nodes.append(self.graph.allocator, node);
    }

    /// Schedule an existing node to be disposed only after staging commits.
    pub fn recordRelease(self: *Journal, node: ids.NodeId) !void {
        try self.deferred_releases.append(self.graph.allocator, node);
    }

    /// Roll back every acquired node in reverse creation order.
    pub fn rollback(self: *Journal) void {
        var i = self.acquired_nodes.items.len;
        while (i > 0) {
            i -= 1;
            self.graph.disposeNode(self.acquired_nodes.items[i]);
        }
        self.acquired_nodes.clearRetainingCapacity();
        // Keep deferred releases untouched since the swap never occurred.
        self.deferred_releases.clearRetainingCapacity();
        self.committed = false;
    }

    /// Commit staged ownership and dispose superseded nodes.
    pub fn commit(self: *Journal) void {
        self.committed = true;
        self.acquired_nodes.clearRetainingCapacity();
        for (self.deferred_releases.items) |old_node| {
            self.graph.disposeNode(old_node);
        }
        self.deferred_releases.clearRetainingCapacity();
    }
};

test "journal rolls back acquired nodes and keeps deferred releases alive" {
    const equality = @import("../../reactive/equality.zig");
    var g = graph_mod.Graph.init(std.testing.allocator);
    defer g.deinit();

    const old_id = ids.toNodeId(try g.createCell(i64, 1, equality.defaultPolicy(i64)));

    {
        var j = Journal.init(&g);
        defer j.deinit();
        const staged = ids.toNodeId(try g.createCell(i64, 2, equality.defaultPolicy(i64)));
        try j.recordAcquired(staged);
        try j.recordRelease(old_id);
        // Simulate failure: leaving scope without `commit()` rolls back.
    }
    try std.testing.expect(g.isAlive(old_id));
    try std.testing.expectEqual(@as(usize, 1), g.live_nodes);

    // Now commit successfully: old node is released, staged node survives.
    var staged_keep: ids.NodeId = undefined;
    {
        var j = Journal.init(&g);
        defer j.deinit();
        staged_keep = ids.toNodeId(try g.createCell(i64, 3, equality.defaultPolicy(i64)));
        try j.recordAcquired(staged_keep);
        try j.recordRelease(old_id);
        j.commit();
    }
    try std.testing.expect(!g.isAlive(old_id));
    try std.testing.expect(g.isAlive(staged_keep));
    try std.testing.expectEqual(@as(usize, 1), g.live_nodes);
    g.verifyInvariants();
}
