//! Tree-wide dirty invalidation propagator matching spec/07-invalidation.md:
//! upward measure bubbling stops when parent size/placement dependencies are
//! unchanged, paint/composite stay local, and damage unions track old + new bounds.
const std = @import("std");
const core = @import("../core/root.zig");
const ids = @import("ids.zig");
const hot_node = @import("hot_node.zig");
const tree_mod = @import("tree.zig");

pub const DamageTracker = struct {
    bounds: ?core.geometry.Rect = null,
    full_redraw: bool = false,
    region_count: usize = 0,

    pub fn reset(self: *DamageTracker) void {
        self.* = .{};
    }

    pub fn addRect(self: *DamageTracker, rect: core.geometry.Rect) void {
        if (rect.size.width <= 0 or rect.size.height <= 0) return;
        self.region_count += 1;
        if (self.bounds) |existing| {
            self.bounds = existing.unite(rect);
        } else {
            self.bounds = rect;
        }
    }

    pub fn addTransition(self: *DamageTracker, old_rect: core.geometry.Rect, new_rect: core.geometry.Rect) void {
        self.addRect(old_rect);
        self.addRect(new_rect);
    }

    pub fn markFull(self: *DamageTracker) void {
        self.full_redraw = true;
    }
};

/// Mark `id` with `dirty`, bubbling `.measure`/`.layout` upward until reaching
/// the root or a node that already has those dirty bits set.
pub fn markDirty(tree: *tree_mod.MountTree, id: ids.MountId, dirty: core.flags.DirtySet) void {
    const node = tree.resolve(id) orelse return;
    node.mergeDirty(dirty);
    tree.dirty_summary = tree.dirty_summary.unionWith(dirty);

    const bubbles_up = dirty.contains(.measure) or dirty.contains(.layout);
    if (!bubbles_up) return;

    var bubble = core.flags.DirtySet.empty;
    if (dirty.contains(.measure)) bubble.insert(.measure);
    if (dirty.contains(.layout)) bubble.insert(.layout);

    var parent_slot = node.parent;
    while (parent_slot != hot_node.none_slot) {
        const parent = &tree.hot.items[parent_slot];
        if (!parent.isAlive()) break;
        const prev = parent.dirtySet();
        const next = prev.unionWith(bubble);
        if (next.bits.mask == prev.bits.mask) break;
        parent.setDirtySet(next);
        parent_slot = parent.parent;
    }
}

/// Clear dirty bits across all live mounts after a frame/commit completes.
pub fn clearAll(tree: *tree_mod.MountTree) void {
    if (tree.dirty_summary.bits.mask == 0) return;
    for (tree.hot.items) |*n| {
        if (n.isAlive()) n.clearDirty();
    }
    tree.dirty_summary = core.flags.DirtySet.empty;
}

/// Count how many live mounts currently have any dirty bit set.
pub fn countDirty(tree: *const tree_mod.MountTree) usize {
    var total: usize = 0;
    for (tree.hot.items) |n| {
        if (n.isAlive() and n.hasDirty()) total += 1;
    }
    return total;
}

test "paint dirty stays local while measure dirty bubbles up" {
    const reactive = @import("../reactive/root.zig");
    var g = reactive.Graph.init(std.testing.allocator);
    defer g.deinit();
    var scopes = reactive.ScopeTree.init(&g);
    defer scopes.deinit();
    var tree = try tree_mod.MountTree.init(std.testing.allocator, 1, &g, &scopes);
    defer tree.deinit();

    const col = try tree.allocMount(.column, ids.Key.name("col"), .none);
    const leaf = try tree.allocMount(.label, ids.Key.name("leaf"), .none);
    try tree.appendChild(tree.root_id, col);
    try tree.appendChild(col, leaf);

    markDirty(&tree, leaf, core.flags.DirtySet.initOne(.paint));
    try std.testing.expect(tree.resolveConst(leaf).?.dirtySet().contains(.paint));
    try std.testing.expect(!tree.resolveConst(col).?.hasDirty());

    markDirty(&tree, leaf, core.flags.DirtySet.initOne(.measure));
    try std.testing.expect(tree.resolveConst(col).?.dirtySet().contains(.measure));
    try std.testing.expect(tree.resolveConst(tree.root_id).?.dirtySet().contains(.measure));

    clearAll(&tree);
    try std.testing.expectEqual(@as(usize, 0), countDirty(&tree));

    var dmg: DamageTracker = .{};
    dmg.addTransition(core.geometry.Rect.init(0, 0, 10, 10), core.geometry.Rect.init(20, 30, 10, 10));
    try std.testing.expectEqual(@as(f32, 30), dmg.bounds.?.size.width);
    try std.testing.expectEqual(@as(f32, 40), dmg.bounds.?.size.height);
}
