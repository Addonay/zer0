//! Keyed virtualized list mount adapter uniting `virtual_list.FenwickHeights`,
//! `virtual_list.RowPool`, `scroll_view.ScrollState`, and `MountTree`
//! (spec/09-lists.md). Ensures bounded row mounts even for 1,000,000 rows,
//! resets recycled mount state, and pins focused editor slots.
const std = @import("std");
const ids = @import("ids.zig");
const tree_mod = @import("tree.zig");
const virtual_list = @import("virtual_list.zig");

pub const RealizedRow = struct {
    item_key: u64,
    index: usize,
    mount: ids.MountId,
    local_y: f32,
    height: f32,
    slot_index: usize,
};

pub const ListAdapter = struct {
    allocator: std.mem.Allocator,
    container: ids.MountId,
    heights: virtual_list.FenwickHeights,
    pool: virtual_list.RowPool,
    overscan: usize = 2,
    focused_key: ?u64 = null,
    realized: std.ArrayList(RealizedRow) = .empty,

    pub fn init(allocator: std.mem.Allocator, container: ids.MountId, max_slots: usize, overscan: usize) ListAdapter {
        return .{
            .allocator = allocator,
            .container = container,
            .heights = virtual_list.FenwickHeights.init(allocator),
            .pool = virtual_list.RowPool.init(allocator, max_slots),
            .overscan = overscan,
        };
    }

    pub fn deinit(self: *ListAdapter) void {
        self.heights.deinit();
        self.pool.deinit();
        self.realized.deinit(self.allocator);
        self.* = undefined;
    }

    /// Reconcile visible mounts inside `tree` for the current scroll viewport.
    pub fn syncViewport(
        self: *ListAdapter,
        tree: *tree_mod.MountTree,
        item_keys: []const u64,
        scroll_offset: f64,
        viewport_height: f64,
    ) ![]const RealizedRow {
        const range = self.heights.visibleRange(scroll_offset, viewport_height, self.overscan);

        // Release slots that scrolled out of range (unless pinned by focus).
        for (self.pool.slots.items, 0..) |*slot, sidx| {
            const bound = slot.bound_key orelse continue;
            slot.pinned = (self.focused_key != null and self.focused_key.? == bound);
            var in_range = false;
            for (range.start..range.end) |i| {
                if (i < item_keys.len and item_keys[i] == bound) {
                    in_range = true;
                    break;
                }
            }
            if (!in_range and !slot.pinned) {
                if (slot.mount.isValid() and tree.isAlive(slot.mount)) {
                    if (tree.getProps(slot.mount)) |np| {
                        np.composition_active = false;
                        np.composition_caret = 0;
                    }
                }
                self.pool.release(sidx);
            }
        }

        self.realized.clearRetainingCapacity();
        for (range.start..range.end) |i| {
            if (i >= item_keys.len) break;
            const key = item_keys[i];
            const sidx = self.pool.acquireForKey(key) catch break;
            var slot = &self.pool.slots.items[sidx];
            if (!slot.mount.isValid() or !tree.isAlive(slot.mount)) {
                slot.mount = try tree.allocMount(.option_row, ids.Key.item(key), .none);
                try tree.appendChild(self.container, slot.mount);
            }
            const local_y = self.heights.localOffsetF32(i, scroll_offset);
            const h: f32 = @floatCast(self.heights.heights.items[i]);
            if (tree.resolve(slot.mount)) |hn| {
                hn.rect.origin.y = local_y;
                hn.rect.size.height = h;
            }
            try self.realized.append(self.allocator, .{
                .item_key = key,
                .index = i,
                .mount = slot.mount,
                .local_y = local_y,
                .height = h,
                .slot_index = sidx,
            });
        }
        return self.realized.items;
    }
};

test "list adapter bounds realized mounts, pins focused editor, and clears recycled composition" {
    const reactive = @import("../reactive/root.zig");
    var g = reactive.Graph.init(std.testing.allocator);
    defer g.deinit();
    var scopes = reactive.ScopeTree.init(&g);
    defer scopes.deinit();
    var tree = try tree_mod.MountTree.init(std.testing.allocator, 1, &g, &scopes);
    defer tree.deinit();

    const list_m = try tree.allocMount(.virtual_list, ids.Key.name("rows"), .none);
    try tree.appendChild(tree.root_id, list_m);

    var keys: [200]u64 = undefined;
    for (&keys, 0..) |*k, i| k.* = @intCast(i + 1000);

    var adapter = ListAdapter.init(std.testing.allocator, list_m, 16, 1);
    defer adapter.deinit();
    try adapter.heights.buildUniform(keys.len, 24.0);

    const view1 = try adapter.syncViewport(&tree, &keys, 0, 120);
    try std.testing.expect(view1.len <= 8);
    // Focus row 0 with active composition and mark row 1 with composition too.
    const row0_mount = view1[0].mount;
    const row1_mount = view1[1].mount;
    tree.getProps(row0_mount).?.composition_active = true;
    tree.getProps(row1_mount).?.composition_active = true;
    adapter.focused_key = keys[0];

    // Scroll far away: row 0 stays pinned, row 1 is cleared and recycled.
    const view2 = try adapter.syncViewport(&tree, &keys, 2400, 120);
    try std.testing.expect(view2.len > 0);
    try std.testing.expect(tree.getPropsConst(row0_mount).?.composition_active);
    try std.testing.expect(!tree.getPropsConst(row1_mount).?.composition_active);
    try std.testing.expect(adapter.pool.slots.items.len <= 16);
}
