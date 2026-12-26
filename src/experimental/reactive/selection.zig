//! Reactive selection manager (`SelectionState(Id)`) supporting single, multi,
//! and range modes, anchor/cursor tracking, Shift-extend across ordered item
//! lists, Ctrl-toggle, and safe pruning of deleted IDs without teleporting.
const std = @import("std");
const graph_mod = @import("../../reactive/graph.zig");
const cell_mod = @import("../../reactive/cell.zig");
const tx_mod = @import("../../reactive/tx.zig");

pub const Mode = enum {
    single,
    multi,
};

pub fn SelectionState(comptime Id: type) type {
    return struct {
        graph: *graph_mod.Graph,
        mode: Mode,
        selected: std.AutoHashMap(Id, void),
        anchor: ?Id = null,
        cursor: ?Id = null,
        version_cell: cell_mod.Cell(u64),
        count_cell: cell_mod.Cell(usize),
        primary_cell: cell_mod.Cell(?Id),
        sel_rev: u64 = 1,

        const Self = @This();

        pub fn init(graph: *graph_mod.Graph, mode: Mode) !Self {
            const version_cell = try cell_mod.Cell(u64).create(graph, 1);
            errdefer graph.disposeNode(version_cell.nodeId());
            const count_cell = try cell_mod.Cell(usize).create(graph, 0);
            errdefer graph.disposeNode(count_cell.nodeId());
            const primary_cell = try cell_mod.Cell(?Id).create(graph, null);
            return .{
                .graph = graph,
                .mode = mode,
                .selected = std.AutoHashMap(Id, void).init(graph.allocator),
                .version_cell = version_cell,
                .count_cell = count_cell,
                .primary_cell = primary_cell,
            };
        }

        pub fn deinit(self: *Self) void {
            self.selected.deinit();
            self.graph.disposeNode(self.version_cell.nodeId());
            self.graph.disposeNode(self.count_cell.nodeId());
            self.graph.disposeNode(self.primary_cell.nodeId());
            self.* = undefined;
        }

        pub fn isSelected(self: *const Self, id: Id) bool {
            return self.selected.contains(id);
        }

        pub fn count(self: *const Self) usize {
            return self.selected.count();
        }

        pub fn primary(self: *const Self) ?Id {
            return self.cursor;
        }

        pub fn countCell(self: *const Self) cell_mod.Read(usize) {
            return self.count_cell.readOnly();
        }

        pub fn primaryCell(self: *const Self) cell_mod.Read(?Id) {
            return self.primary_cell.readOnly();
        }

        pub fn versionCell(self: *const Self) cell_mod.Read(u64) {
            return self.version_cell.readOnly();
        }

        pub fn selectOnly(self: *Self, id: Id) !void {
            self.selected.clearRetainingCapacity();
            try self.selected.put(id, {});
            self.anchor = id;
            self.cursor = id;
            try self.publish();
        }

        pub fn toggle(self: *Self, id: Id) !void {
            if (self.mode == .single) {
                if (self.selected.contains(id)) {
                    try self.clear();
                } else {
                    try self.selectOnly(id);
                }
                return;
            }
            if (self.selected.remove(id)) {
                if (self.cursor != null and std.meta.eql(self.cursor.?, id)) {
                    self.cursor = self.firstRemaining();
                }
            } else {
                try self.selected.put(id, {});
                self.anchor = id;
                self.cursor = id;
            }
            try self.publish();
        }

        /// Extend selection from `anchor` to `target` along `ordered_ids` (Shift+Click).
        pub fn selectRange(self: *Self, ordered_ids: []const Id, target: Id, additive: bool) !void {
            if (self.mode == .single) {
                try self.selectOnly(target);
                return;
            }
            const start_id = self.anchor orelse target;
            var start_idx: ?usize = null;
            var end_idx: ?usize = null;
            for (ordered_ids, 0..) |item, i| {
                if (std.meta.eql(item, start_id)) start_idx = i;
                if (std.meta.eql(item, target)) end_idx = i;
            }
            if (start_idx == null or end_idx == null) {
                try self.selectOnly(target);
                return;
            }
            if (!additive) self.selected.clearRetainingCapacity();
            const lo = @min(start_idx.?, end_idx.?);
            const hi = @max(start_idx.?, end_idx.?);
            for (ordered_ids[lo .. hi + 1]) |item| {
                try self.selected.put(item, {});
            }
            self.cursor = target;
            try self.publish();
        }

        pub fn selectAll(self: *Self, ordered_ids: []const Id) !void {
            if (self.mode == .single) {
                if (ordered_ids.len > 0) try self.selectOnly(ordered_ids[0]);
                return;
            }
            self.selected.clearRetainingCapacity();
            for (ordered_ids) |item| {
                try self.selected.put(item, {});
            }
            if (ordered_ids.len > 0) {
                if (self.anchor == null) self.anchor = ordered_ids[0];
                self.cursor = ordered_ids[ordered_ids.len - 1];
            }
            try self.publish();
        }

        pub fn clear(self: *Self) !void {
            if (self.selected.count() == 0 and self.anchor == null and self.cursor == null) return;
            self.selected.clearRetainingCapacity();
            self.anchor = null;
            self.cursor = null;
            try self.publish();
        }

        /// Prune removed item IDs after a list update without teleporting cursor
        /// onto an unrelated row. Returns how many stale selections were removed.
        pub fn pruneMissing(self: *Self, live_ids: []const Id) !usize {
            var live_set = std.AutoHashMap(Id, void).init(self.graph.allocator);
            defer live_set.deinit();
            for (live_ids) |id| try live_set.put(id, {});

            var stale: std.ArrayList(Id) = .empty;
            defer stale.deinit(self.graph.allocator);
            var it = self.selected.keyIterator();
            while (it.next()) |key_ptr| {
                if (!live_set.contains(key_ptr.*)) try stale.append(self.graph.allocator, key_ptr.*);
            }
            for (stale.items) |id| _ = self.selected.remove(id);

            var changed = stale.items.len > 0;
            if (self.anchor) |a| {
                if (!live_set.contains(a)) {
                    self.anchor = null;
                    changed = true;
                }
            }
            if (self.cursor) |c| {
                if (!live_set.contains(c)) {
                    self.cursor = null;
                    changed = true;
                }
            }
            if (changed) try self.publish();
            return stale.items.len;
        }

        fn firstRemaining(self: *const Self) ?Id {
            var it = self.selected.keyIterator();
            return if (it.next()) |k| k.* else null;
        }

        fn publish(self: *Self) !void {
            self.sel_rev +%= 1;
            if (self.sel_rev == 0) self.sel_rev = 1;
            var tx = try tx_mod.Tx.begin(self.graph);
            defer tx.deinit();
            try tx.set(self.version_cell, self.sel_rev);
            try tx.set(self.count_cell, self.selected.count());
            try tx.set(self.primary_cell, self.cursor);
            _ = try tx.commit();
        }
    };
}

test "selection supports multi range, toggle, and non-teleporting prune" {
    var g = graph_mod.Graph.init(std.testing.allocator);
    defer g.deinit();

    var sel = try SelectionState(u32).init(&g, .multi);
    defer sel.deinit();

    const rows = [_]u32{ 10, 20, 30, 40, 50 };
    try sel.selectOnly(20);
    try sel.selectRange(&rows, 40, false);
    try std.testing.expectEqual(@as(usize, 3), sel.count());
    try std.testing.expect(sel.isSelected(20));
    try std.testing.expect(sel.isSelected(30));
    try std.testing.expect(sel.isSelected(40));
    try std.testing.expectEqual(@as(?u32, 40), sel.primary());

    try sel.toggle(30);
    try std.testing.expectEqual(@as(usize, 2), sel.count());
    try std.testing.expect(!sel.isSelected(30));

    // Prune rows missing 40: cursor becomes null instead of jumping to 10!
    const pruned = try sel.pruneMissing(&.{ 10, 20, 50 });
    try std.testing.expectEqual(@as(usize, 1), pruned);
    try std.testing.expectEqual(@as(usize, 1), sel.count());
    try std.testing.expect(sel.isSelected(20));
    try std.testing.expectEqual(@as(?u32, null), sel.primary());
}
