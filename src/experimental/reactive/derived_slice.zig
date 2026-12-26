//! Incremental derived list projection (`DerivedList(T, U)`) consuming
//! `ListCell(T)` edit ranges so unchanged elements are never remapped.
const std = @import("std");
const list_signal = @import("../../reactive/list_signal.zig");

pub fn DerivedList(comptime T: type, comptime U: type) type {
    return struct {
        source: *list_signal.ListCell(T),
        mapped: std.ArrayList(U) = .empty,
        applied_rev: u64 = 0,
        map_calls: usize = 0,
        map_fn: *const fn (T) U,

        const Self = @This();

        pub fn init(source: *list_signal.ListCell(T), comptime map_fn: fn (T) U) !Self {
            var self: Self = .{
                .source = source,
                .map_fn = map_fn,
            };
            try self.rebuildFull();
            return self;
        }

        pub fn deinit(self: *Self) void {
            self.mapped.deinit(self.source.graph.allocator);
            self.* = undefined;
        }

        pub fn items(self: *const Self) []const U {
            return self.mapped.items;
        }

        pub fn rebuildFull(self: *Self) !void {
            self.mapped.clearRetainingCapacity();
            try self.mapped.ensureTotalCapacity(self.source.graph.allocator, self.source.items().len);
            for (self.source.items()) |item| {
                self.mapped.appendAssumeCapacity(self.map_fn(item));
                self.map_calls += 1;
            }
            self.applied_rev = self.source.list_rev;
        }

        /// Apply pending edit deltas incrementally; falls back to full rebuild
        /// if a `.reset` edit is seen.
        pub fn sync(self: *Self) !usize {
            if (self.applied_rev == self.source.list_rev) return 0;
            const alloc = self.source.graph.allocator;
            const edits = self.source.pendingEdits();
            if (edits.len == 0) {
                try self.rebuildFull();
                return self.mapped.items.len;
            }
            var applied: usize = 0;
            for (edits) |edit| {
                if (edit.revision <= self.applied_rev) continue;
                switch (edit.kind) {
                    .reset => {
                        try self.rebuildFull();
                        return self.mapped.items.len;
                    },
                    .insert => {
                        var k: usize = 0;
                        while (k < edit.count) : (k += 1) {
                            const src_idx = edit.index + k;
                            if (src_idx >= self.source.items().len or src_idx > self.mapped.items.len) {
                                try self.rebuildFull();
                                return self.mapped.items.len;
                            }
                            try self.mapped.insert(alloc, src_idx, self.map_fn(self.source.items()[src_idx]));
                            self.map_calls += 1;
                            applied += 1;
                        }
                    },
                    .remove => {
                        var k: usize = 0;
                        while (k < edit.count) : (k += 1) {
                            if (edit.index >= self.mapped.items.len) {
                                try self.rebuildFull();
                                return self.mapped.items.len;
                            }
                            _ = self.mapped.orderedRemove(edit.index);
                            applied += 1;
                        }
                    },
                    .replace => {
                        var k: usize = 0;
                        while (k < edit.count) : (k += 1) {
                            const src_idx = edit.index + k;
                            if (src_idx >= self.source.items().len or src_idx >= self.mapped.items.len) {
                                try self.rebuildFull();
                                return self.mapped.items.len;
                            }
                            self.mapped.items[src_idx] = self.map_fn(self.source.items()[src_idx]);
                            self.map_calls += 1;
                            applied += 1;
                        }
                    },
                    .move => {
                        if (edit.index >= self.mapped.items.len or edit.to_index >= self.mapped.items.len) {
                            try self.rebuildFull();
                            return self.mapped.items.len;
                        }
                        const moved = self.mapped.orderedRemove(edit.index);
                        try self.mapped.insert(alloc, edit.to_index, moved);
                        applied += 1;
                    },
                }
            }
            self.applied_rev = self.source.list_rev;
            return applied;
        }
    };
}

test "derived list updates incrementally without remapping unchanged items" {
    const graph_mod = @import("../../reactive/graph.zig");
    var g = graph_mod.Graph.init(std.testing.allocator);
    defer g.deinit();

    var src = try list_signal.ListCell(i32).init(&g);
    defer src.deinit();
    try src.append(1);
    try src.append(2);
    try src.append(3);
    src.clearEdits();

    const timesTen = struct {
        fn map(x: i32) i32 {
            return x * 10;
        }
    }.map;
    var proj = try DerivedList(i32, i32).init(&src, timesTen);
    defer proj.deinit();
    try std.testing.expectEqual(@as(usize, 3), proj.map_calls);

    // Moving does zero remappings!
    try src.moveItem(2, 0);
    _ = try proj.sync();
    try std.testing.expectEqualSlices(i32, &.{ 30, 10, 20 }, proj.items());
    try std.testing.expectEqual(@as(usize, 3), proj.map_calls);

    // Replacing one item invokes `map_fn` exactly once.
    try src.setAt(1, 9);
    _ = try proj.sync();
    try std.testing.expectEqualSlices(i32, &.{ 30, 90, 20 }, proj.items());
    try std.testing.expectEqual(@as(usize, 4), proj.map_calls);
}
