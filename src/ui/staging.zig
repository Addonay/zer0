//! Failure-atomic commit journal for UI reconciliation (spec/53-internals.md).
//! Records newly allocated mounts and deferred unmounts during staging; if any
//! allocation or validation fails, rolls back every staged mount in reverse
//! order without touching the live tree or its subscriptions.
const std = @import("std");
const ids = @import("ids.zig");
const tree_mod = @import("tree.zig");

pub const CommitJournal = struct {
    tree: *tree_mod.MountTree,
    acquired_mounts: std.ArrayList(ids.MountId) = .empty,
    deferred_unmounts: std.ArrayList(ids.MountId) = .empty,
    committed: bool = false,

    pub fn init(tree: *tree_mod.MountTree) CommitJournal {
        return .{ .tree = tree };
    }

    pub fn deinit(self: *CommitJournal) void {
        if (!self.committed) {
            self.rollback();
        }
        self.acquired_mounts.deinit(self.tree.allocator);
        self.deferred_unmounts.deinit(self.tree.allocator);
        self.* = undefined;
    }

    pub fn recordMount(self: *CommitJournal, id: ids.MountId) !void {
        try self.acquired_mounts.append(self.tree.allocator, id);
    }

    pub fn recordUnmount(self: *CommitJournal, id: ids.MountId) !void {
        try self.deferred_unmounts.append(self.tree.allocator, id);
    }

    /// Undo every newly created mount in reverse order, leaving old tree intact.
    pub fn rollback(self: *CommitJournal) void {
        var i = self.acquired_mounts.items.len;
        while (i > 0) {
            i -= 1;
            _ = self.tree.disposeSubtree(self.acquired_mounts.items[i]);
        }
        self.acquired_mounts.clearRetainingCapacity();
        self.deferred_unmounts.clearRetainingCapacity();
        self.committed = false;
    }

    /// Commit staged topology and dispose superseded mounts.
    pub fn commit(self: *CommitJournal) usize {
        self.committed = true;
        self.acquired_mounts.clearRetainingCapacity();
        var disposed: usize = 0;
        for (self.deferred_unmounts.items) |old_id| {
            disposed += self.tree.disposeSubtree(old_id);
        }
        self.deferred_unmounts.clearRetainingCapacity();
        return disposed;
    }
};

test "commit journal rolls back staged mounts on error and disposes deferred on commit" {
    const reactive = @import("../reactive/root.zig");
    var g = reactive.Graph.init(std.testing.allocator);
    defer g.deinit();
    var scopes = reactive.ScopeTree.init(&g);
    defer scopes.deinit();
    var tree = try tree_mod.MountTree.init(std.testing.allocator, 1, &g, &scopes);
    defer tree.deinit();

    const old_child = try tree.allocMount(.label, ids.Key.name("old"), .none);
    try tree.appendChild(tree.root_id, old_child);
    const live_before = tree.live_count;

    // Simulate staging failure: leaving block without `commit()` rolls back.
    {
        var j = CommitJournal.init(&tree);
        defer j.deinit();
        const staged = try tree.allocMount(.button, ids.Key.name("new"), .none);
        try j.recordMount(staged);
        try j.recordUnmount(old_child);
    }
    try std.testing.expectEqual(live_before, tree.live_count);
    try std.testing.expect(tree.isAlive(old_child));
    tree.verifyInvariants();

    // Commit disposes old_child cleanly.
    var keep: ids.MountId = undefined;
    {
        var j = CommitJournal.init(&tree);
        defer j.deinit();
        keep = try tree.allocMount(.button, ids.Key.name("new"), .none);
        try j.recordMount(keep);
        try j.recordUnmount(old_child);
        try tree.appendChild(tree.root_id, keep);
        try std.testing.expectEqual(@as(usize, 1), j.commit());
    }
    try std.testing.expect(!tree.isAlive(old_child));
    try std.testing.expect(tree.isAlive(keep));
    tree.verifyInvariants();
}
