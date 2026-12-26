//! Headless hierarchical tree-view model projecting an arbitrary tree into a
//! flat virtualizable list of visible rows with expand/collapse state, keyboard
//! arrow navigation (`Left`/`Right` follow WAI-ARIA TreeView semantics), and
//! stable identity retention across rebuilds.
const std = @import("std");

pub const NodeId = u64;

pub const TreeNode = struct {
    id: NodeId,
    parent: ?NodeId = null,
    has_children: bool = false,
    depth: u16 = 0,
};

pub const VisibleRow = struct {
    id: NodeId,
    depth: u16,
    has_children: bool,
    expanded: bool,
};

pub const TreeViewModel = struct {
    allocator: std.mem.Allocator,
    nodes: std.ArrayList(TreeNode) = .empty,
    expanded: std.AutoHashMapUnmanaged(NodeId, void) = .empty,
    visible: std.ArrayList(VisibleRow) = .empty,
    selected_id: ?NodeId = null,

    pub fn init(allocator: std.mem.Allocator) TreeViewModel {
        return .{ .allocator = allocator };
    }

    pub fn deinit(self: *TreeViewModel) void {
        self.nodes.deinit(self.allocator);
        self.expanded.deinit(self.allocator);
        self.visible.deinit(self.allocator);
        self.* = undefined;
    }

    pub fn setNodes(self: *TreeViewModel, nodes: []const TreeNode) !void {
        self.nodes.clearRetainingCapacity();
        try self.nodes.appendSlice(self.allocator, nodes);
        try self.rebuildVisible();
    }

    pub fn isExpanded(self: *const TreeViewModel, id: NodeId) bool {
        return self.expanded.contains(id);
    }

    pub fn setExpanded(self: *TreeViewModel, id: NodeId, open: bool) !void {
        if (open) {
            try self.expanded.put(self.allocator, id, {});
        } else {
            _ = self.expanded.remove(id);
        }
        try self.rebuildVisible();
    }

    pub fn toggleExpanded(self: *TreeViewModel, id: NodeId) !bool {
        const next = !self.isExpanded(id);
        try self.setExpanded(id, next);
        return next;
    }

    pub fn expandAncestorsOf(self: *TreeViewModel, target: NodeId) !void {
        var curr = self.parentOf(target);
        var guard: usize = 0;
        while (curr != null and guard < 256) : (guard += 1) {
            try self.expanded.put(self.allocator, curr.?, {});
            curr = self.parentOf(curr.?);
        }
        try self.rebuildVisible();
    }

    fn parentOf(self: *const TreeViewModel, id: NodeId) ?NodeId {
        for (self.nodes.items) |n| {
            if (n.id == id) return n.parent;
        }
        return null;
    }

    fn visibleIndexOf(self: *const TreeViewModel, id: NodeId) ?usize {
        for (self.visible.items, 0..) |row, i| {
            if (row.id == id) return i;
        }
        return null;
    }

    /// Project `nodes` (expected in pre-order) into visible flattened rows.
    pub fn rebuildVisible(self: *TreeViewModel) !void {
        self.visible.clearRetainingCapacity();
        var collapsed_depth: ?u16 = null;
        for (self.nodes.items) |n| {
            if (collapsed_depth) |cd| {
                if (n.depth > cd) continue;
                collapsed_depth = null;
            }
            const exp = n.has_children and self.isExpanded(n.id);
            try self.visible.append(self.allocator, .{
                .id = n.id,
                .depth = n.depth,
                .has_children = n.has_children,
                .expanded = exp,
            });
            if (n.has_children and !exp) {
                collapsed_depth = n.depth;
            }
        }
    }

    pub fn moveDown(self: *TreeViewModel) ?NodeId {
        if (self.visible.items.len == 0) return null;
        if (self.selected_id) |sid| {
            if (self.visibleIndexOf(sid)) |idx| {
                const next = @min(idx + 1, self.visible.items.len - 1);
                self.selected_id = self.visible.items[next].id;
                return self.selected_id;
            }
        }
        self.selected_id = self.visible.items[0].id;
        return self.selected_id;
    }

    pub fn moveUp(self: *TreeViewModel) ?NodeId {
        if (self.visible.items.len == 0) return null;
        if (self.selected_id) |sid| {
            if (self.visibleIndexOf(sid)) |idx| {
                const prev = if (idx > 0) idx - 1 else 0;
                self.selected_id = self.visible.items[prev].id;
                return self.selected_id;
            }
        }
        self.selected_id = self.visible.items[0].id;
        return self.selected_id;
    }

    /// WAI-ARIA `ArrowRight`: expand collapsed branch; if already open, move to first child.
    pub fn onRight(self: *TreeViewModel) !?NodeId {
        const sid = self.selected_id orelse return null;
        const idx = self.visibleIndexOf(sid) orelse return null;
        const row = self.visible.items[idx];
        if (!row.has_children) return sid;
        if (!row.expanded) {
            try self.setExpanded(sid, true);
            return sid;
        }
        if (idx + 1 < self.visible.items.len and self.visible.items[idx + 1].depth > row.depth) {
            self.selected_id = self.visible.items[idx + 1].id;
        }
        return self.selected_id;
    }

    /// WAI-ARIA `ArrowLeft`: collapse expanded branch; otherwise move focus to parent.
    pub fn onLeft(self: *TreeViewModel) !?NodeId {
        const sid = self.selected_id orelse return null;
        const idx = self.visibleIndexOf(sid) orelse return null;
        const row = self.visible.items[idx];
        if (row.has_children and row.expanded) {
            try self.setExpanded(sid, false);
            return sid;
        }
        if (self.parentOf(sid)) |pid| {
            self.selected_id = pid;
        }
        return self.selected_id;
    }
};

test "tree view projects collapsed branches and follows ARIA left/right navigation" {
    var tv = TreeViewModel.init(std.testing.allocator);
    defer tv.deinit();

    const sample = [_]TreeNode{
        .{ .id = 1, .parent = null, .has_children = true, .depth = 0 },
        .{ .id = 2, .parent = 1, .has_children = true, .depth = 1 },
        .{ .id = 3, .parent = 2, .has_children = false, .depth = 2 },
        .{ .id = 4, .parent = null, .has_children = false, .depth = 0 },
    };
    try tv.setNodes(&sample);
    try std.testing.expectEqual(@as(usize, 2), tv.visible.items.len);

    tv.selected_id = 1;
    _ = try tv.onRight(); // Expand node 1
    try std.testing.expectEqual(@as(usize, 3), tv.visible.items.len);
    _ = try tv.onRight(); // Step into child 2
    try std.testing.expectEqual(@as(?NodeId, 2), tv.selected_id);
    _ = try tv.onRight(); // Expand 2
    _ = try tv.onRight(); // Step into 3
    try std.testing.expectEqual(@as(?NodeId, 3), tv.selected_id);
    _ = try tv.onLeft(); // Back to parent 2
    try std.testing.expectEqual(@as(?NodeId, 2), tv.selected_id);
    _ = try tv.onLeft(); // Collapse 2
    try std.testing.expect(!tv.isExpanded(2));
}
