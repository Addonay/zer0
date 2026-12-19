//! Reactive sequence signal (`ListCell(T)`) tracking a monotonic revision plus
//! precise `ListEdit` ranges computed either directly or via `core.diff`,
//! avoiding expensive whole-list equality checks (spec/40-reactivity.md).
const std = @import("std");
const utils = @import("../utils/root.zig");
const graph_mod = @import("graph.zig");
const cell_mod = @import("cell.zig");
const tx_mod = @import("tx.zig");

pub const ListEditKind = enum {
    insert,
    remove,
    replace,
    move,
    reset,
};

pub const ListEdit = struct {
    kind: ListEditKind,
    index: usize = 0,
    to_index: usize = 0,
    count: usize = 0,
    revision: u64 = 0,
};

/// Reactive owned list that records structured edit deltas alongside a
/// `Cell(u64)` revision trigger so downstream views subscribe cheaply.
pub fn ListCell(comptime T: type) type {
    return struct {
        graph: *graph_mod.Graph,
        items_buf: std.ArrayList(T) = .empty,
        edits: std.ArrayList(ListEdit) = .empty,
        rev_cell: cell_mod.Cell(u64),
        list_rev: u64 = 1,

        const Self = @This();

        pub fn init(graph: *graph_mod.Graph) !Self {
            return .{
                .graph = graph,
                .rev_cell = try cell_mod.Cell(u64).create(graph, 1),
            };
        }

        pub fn deinit(self: *Self) void {
            self.items_buf.deinit(self.graph.allocator);
            self.edits.deinit(self.graph.allocator);
            self.graph.disposeNode(self.rev_cell.nodeId());
            self.* = undefined;
        }

        pub fn len(self: *const Self) usize {
            return self.items_buf.items.len;
        }

        pub fn items(self: *const Self) []const T {
            return self.items_buf.items;
        }

        pub fn revisionCell(self: *const Self) cell_mod.Read(u64) {
            return self.rev_cell.readOnly();
        }

        pub fn pendingEdits(self: *const Self) []const ListEdit {
            return self.edits.items;
        }

        pub fn clearEdits(self: *Self) void {
            self.edits.clearRetainingCapacity();
        }

        fn bumpSignal(self: *Self, edit: ListEdit) !void {
            self.list_rev +%= 1;
            if (self.list_rev == 0) self.list_rev = 1;
            var stamped = edit;
            stamped.revision = self.list_rev;
            try self.edits.append(self.graph.allocator, stamped);
            var tx = try tx_mod.Tx.begin(self.graph);
            defer tx.deinit();
            try tx.set(self.rev_cell, self.list_rev);
            _ = try tx.commit();
        }

        pub fn append(self: *Self, value: T) !void {
            const idx = self.items_buf.items.len;
            try self.items_buf.append(self.graph.allocator, value);
            errdefer _ = self.items_buf.pop();
            try self.bumpSignal(.{ .kind = .insert, .index = idx, .count = 1 });
        }

        pub fn insertAt(self: *Self, index: usize, value: T) !void {
            std.debug.assert(index <= self.items_buf.items.len);
            try self.items_buf.insert(self.graph.allocator, index, value);
            errdefer _ = self.items_buf.orderedRemove(index);
            try self.bumpSignal(.{ .kind = .insert, .index = index, .count = 1 });
        }

        pub fn removeAt(self: *Self, index: usize) !T {
            const removed = self.items_buf.orderedRemove(index);
            errdefer self.items_buf.insert(self.graph.allocator, index, removed) catch {};
            try self.bumpSignal(.{ .kind = .remove, .index = index, .count = 1 });
            return removed;
        }

        pub fn setAt(self: *Self, index: usize, value: T) !void {
            if (std.meta.eql(self.items_buf.items[index], value)) return;
            const prev = self.items_buf.items[index];
            self.items_buf.items[index] = value;
            errdefer self.items_buf.items[index] = prev;
            try self.bumpSignal(.{ .kind = .replace, .index = index, .count = 1 });
        }

        pub fn moveItem(self: *Self, from_index: usize, to_index: usize) !void {
            if (from_index == to_index) return;
            const value = self.items_buf.orderedRemove(from_index);
            try self.items_buf.insert(self.graph.allocator, to_index, value);
            try self.bumpSignal(.{ .kind = .move, .index = from_index, .to_index = to_index, .count = 1 });
        }

        /// Replace contents by computing precise `core.diff` ranges against the
        /// previous slice. Suppresses signal publication when identical.
        pub fn replaceAllDiffed(self: *Self, next: []const T) !usize {
            var d = try utils.diff.diffDefault(T, self.graph.allocator, self.items_buf.items, next);
            defer d.deinit();
            if (d.isIdentical()) return 0;

            const hunks = try d.collectRanges(self.graph.allocator);
            defer self.graph.allocator.free(hunks);

            self.items_buf.clearRetainingCapacity();
            try self.items_buf.appendSlice(self.graph.allocator, next);

            self.list_rev +%= 1;
            if (self.list_rev == 0) self.list_rev = 1;
            for (hunks) |h| {
                if (h.removedCount() > 0) {
                    try self.edits.append(self.graph.allocator, .{
                        .kind = .remove,
                        .index = h.new_start,
                        .count = h.removedCount(),
                        .revision = self.list_rev,
                    });
                }
                if (h.insertedCount() > 0) {
                    try self.edits.append(self.graph.allocator, .{
                        .kind = .insert,
                        .index = h.new_start,
                        .count = h.insertedCount(),
                        .revision = self.list_rev,
                    });
                }
            }
            var tx = try tx_mod.Tx.begin(self.graph);
            defer tx.deinit();
            try tx.set(self.rev_cell, self.list_rev);
            _ = try tx.commit();
            return hunks.len;
        }
    };
}

test "list cell publishes precise edit ranges and suppresses identical diffs" {
    var g = graph_mod.Graph.init(std.testing.allocator);
    defer g.deinit();

    var list = try ListCell(u32).init(&g);
    defer list.deinit();

    try list.append(10);
    try list.append(20);
    try list.append(30);
    try list.moveItem(2, 0);
    try std.testing.expectEqualSlices(u32, &.{ 30, 10, 20 }, list.items());
    try std.testing.expectEqual(@as(usize, 4), list.pendingEdits().len);
    list.clearEdits();

    // Identical replacement emits zero edits and keeps revision unchanged.
    const rev_before = list.list_rev;
    try std.testing.expectEqual(@as(usize, 0), try list.replaceAllDiffed(&.{ 30, 10, 20 }));
    try std.testing.expectEqual(rev_before, list.list_rev);

    // Diffed replacement emits minimal hunks.
    try std.testing.expectEqual(@as(usize, 1), try list.replaceAllDiffed(&.{ 30, 99, 20 }));
    try std.testing.expectEqualSlices(u32, &.{ 30, 99, 20 }, list.items());
    try std.testing.expect(list.pendingEdits().len >= 1);
}
