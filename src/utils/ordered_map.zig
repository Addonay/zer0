//! A hash map that iterates in insertion order. Removed entries leave
//! tombstones that compact when they outnumber live entries.
const std = @import("std");

pub fn OrderedMap(comptime K: type, comptime V: type) type {
    return struct {
        allocator: std.mem.Allocator,
        index: std.AutoHashMap(K, usize),
        entries: std.ArrayList(Entry) = .empty,
        live: usize = 0,

        const Self = @This();
        const Entry = struct { key: K, value: V, live: bool = true };

        pub const Item = struct { key: K, value: *V };

        pub const Iterator = struct {
            map: *Self,
            position: usize = 0,

            pub fn next(self: *Iterator) ?Item {
                while (self.position < self.map.entries.items.len) {
                    const position = self.position;
                    self.position += 1;
                    const entry = &self.map.entries.items[position];
                    if (entry.live) return .{ .key = entry.key, .value = &entry.value };
                }
                return null;
            }
        };

        pub fn init(allocator: std.mem.Allocator) Self {
            return .{ .allocator = allocator, .index = std.AutoHashMap(K, usize).init(allocator) };
        }

        pub fn deinit(self: *Self) void {
            self.index.deinit();
            self.entries.deinit(self.allocator);
            self.* = undefined;
        }

        pub fn count(self: *const Self) usize {
            return self.live;
        }

        pub fn contains(self: *Self, key: K) bool {
            return self.index.contains(key);
        }

        pub fn get(self: *Self, key: K) ?*V {
            const position = self.index.get(key) orelse return null;
            return &self.entries.items[position].value;
        }

        pub fn getConst(self: *const Self, key: K) ?*const V {
            const position = self.index.get(key) orelse return null;
            return &self.entries.items[position].value;
        }

        /// Insert or update. Updating keeps the original position.
        pub fn put(self: *Self, key: K, value: V) !void {
            if (self.index.get(key)) |position| {
                self.entries.items[position].value = value;
                return;
            }
            try self.entries.append(self.allocator, .{ .key = key, .value = value });
            errdefer _ = self.entries.pop();
            try self.index.put(key, self.entries.items.len - 1);
            self.live += 1;
        }

        pub fn fetchRemove(self: *Self, key: K) ?V {
            const removed = self.index.fetchRemove(key) orelse return null;
            const entry = &self.entries.items[removed.value];
            entry.live = false;
            self.live -= 1;
            const value = entry.value;
            if (self.live * 2 < self.entries.items.len) self.compact();
            return value;
        }

        fn compact(self: *Self) void {
            var write: usize = 0;
            for (self.entries.items) |entry| {
                if (!entry.live) continue;
                self.entries.items[write] = entry;
                self.index.putAssumeCapacity(entry.key, write);
                write += 1;
            }
            self.entries.shrinkRetainingCapacity(write);
        }

        pub fn clearRetainingCapacity(self: *Self) void {
            self.index.clearRetainingCapacity();
            self.entries.clearRetainingCapacity();
            self.live = 0;
        }

        pub fn iterator(self: *Self) Iterator {
            return .{ .map = self };
        }
    };
}

test "ordered map preserves insertion order" {
    var map = OrderedMap(u32, []const u8).init(std.testing.allocator);
    defer map.deinit();
    try map.put(10, "a");
    try map.put(20, "b");
    try map.put(30, "c");
    try map.put(20, "updated");
    try std.testing.expectEqual(@as(usize, 3), map.count());
    try std.testing.expectEqualStrings("updated", map.get(20).?.*);

    const order = [_]u32{ 10, 20, 30 };
    var it = map.iterator();
    for (order) |key| {
        try std.testing.expectEqual(key, it.next().?.key);
    }
    try std.testing.expect(it.next() == null);

    try std.testing.expectEqualStrings("updated", map.fetchRemove(20).?);
    try std.testing.expect(map.get(20) == null);
    var it2 = map.iterator();
    try std.testing.expectEqual(@as(u32, 10), it2.next().?.key);
    try std.testing.expectEqual(@as(u32, 30), it2.next().?.key);
    try std.testing.expect(it2.next() == null);

    map.clearRetainingCapacity();
    try std.testing.expectEqual(@as(usize, 0), map.count());
}
