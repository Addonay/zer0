//! Insertion-ordered string-keyed hash maps. Supports both borrowed keys
//! (`OrderedStringMap`) and owned key copies (`OwnedOrderedStringMap`).
//! Updating an existing key preserves its original iteration position.
const std = @import("std");

/// String-keyed ordered map that borrows key slices from the caller.
pub fn OrderedStringMap(comptime V: type) type {
    return struct {
        allocator: std.mem.Allocator,
        index: std.StringHashMap(usize),
        entries: std.ArrayList(Entry) = .empty,
        live: usize = 0,

        const Self = @This();
        const Entry = struct { key: []const u8, value: V, live: bool = true };

        pub const Item = struct { key: []const u8, value: *V };

        pub const ConstItem = struct { key: []const u8, value: *const V };

        pub const Iterator = struct {
            map: *Self,
            position: usize = 0,

            pub fn next(self: *Iterator) ?Item {
                while (self.position < self.map.entries.items.len) {
                    const pos = self.position;
                    self.position += 1;
                    const entry = &self.map.entries.items[pos];
                    if (entry.live) return .{ .key = entry.key, .value = &entry.value };
                }
                return null;
            }
        };

        pub const ConstIterator = struct {
            map: *const Self,
            position: usize = 0,

            pub fn next(self: *ConstIterator) ?ConstItem {
                while (self.position < self.map.entries.items.len) {
                    const pos = self.position;
                    self.position += 1;
                    const entry = &self.map.entries.items[pos];
                    if (entry.live) return .{ .key = entry.key, .value = &entry.value };
                }
                return null;
            }
        };

        pub fn init(allocator: std.mem.Allocator) Self {
            return .{
                .allocator = allocator,
                .index = std.StringHashMap(usize).init(allocator),
            };
        }

        pub fn deinit(self: *Self) void {
            self.index.deinit();
            self.entries.deinit(self.allocator);
            self.* = undefined;
        }

        pub fn count(self: *const Self) usize {
            return self.live;
        }

        pub fn isEmpty(self: *const Self) bool {
            return self.live == 0;
        }

        pub fn contains(self: *const Self, key: []const u8) bool {
            return self.index.contains(key);
        }

        pub fn get(self: *Self, key: []const u8) ?*V {
            const pos = self.index.get(key) orelse return null;
            return &self.entries.items[pos].value;
        }

        pub fn getConst(self: *const Self, key: []const u8) ?*const V {
            const pos = self.index.get(key) orelse return null;
            return &self.entries.items[pos].value;
        }

        pub fn getValue(self: *const Self, key: []const u8) ?V {
            const pos = self.index.get(key) orelse return null;
            return self.entries.items[pos].value;
        }

        /// Insert or replace `key`. Existing keys keep their position.
        pub fn put(self: *Self, key: []const u8, value: V) !void {
            if (self.index.get(key)) |pos| {
                self.entries.items[pos].value = value;
                return;
            }
            try self.entries.append(self.allocator, .{ .key = key, .value = value });
            errdefer _ = self.entries.pop();
            try self.index.put(key, self.entries.items.len - 1);
            self.live += 1;
        }

        pub fn fetchRemove(self: *Self, key: []const u8) ?V {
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

        pub fn constIterator(self: *const Self) ConstIterator {
            return .{ .map = self };
        }
    };
}

/// String-keyed ordered map that owns heap-allocated copies of every key.
/// Safe when keys originate from transient stack or scratch buffers.
pub fn OwnedOrderedStringMap(comptime V: type) type {
    return struct {
        allocator: std.mem.Allocator,
        index: std.StringHashMap(usize),
        entries: std.ArrayList(Entry) = .empty,
        live: usize = 0,

        const Self = @This();
        const Entry = struct { key: []u8, value: V, live: bool = true };

        pub const Item = struct { key: []const u8, value: *V };

        pub const Iterator = struct {
            map: *Self,
            position: usize = 0,

            pub fn next(self: *Iterator) ?Item {
                while (self.position < self.map.entries.items.len) {
                    const pos = self.position;
                    self.position += 1;
                    const entry = &self.map.entries.items[pos];
                    if (entry.live) return .{ .key = entry.key, .value = &entry.value };
                }
                return null;
            }
        };

        pub fn init(allocator: std.mem.Allocator) Self {
            return .{
                .allocator = allocator,
                .index = std.StringHashMap(usize).init(allocator),
            };
        }

        pub fn deinit(self: *Self) void {
            for (self.entries.items) |entry| {
                if (entry.live) self.allocator.free(entry.key);
            }
            self.index.deinit();
            self.entries.deinit(self.allocator);
            self.* = undefined;
        }

        pub fn count(self: *const Self) usize {
            return self.live;
        }

        pub fn contains(self: *const Self, key: []const u8) bool {
            return self.index.contains(key);
        }

        pub fn get(self: *Self, key: []const u8) ?*V {
            const pos = self.index.get(key) orelse return null;
            return &self.entries.items[pos].value;
        }

        pub fn getConst(self: *const Self, key: []const u8) ?*const V {
            const pos = self.index.get(key) orelse return null;
            return &self.entries.items[pos].value;
        }

        /// Insert a copied key or replace an existing key's value in place.
        pub fn put(self: *Self, key: []const u8, value: V) !void {
            if (self.index.get(key)) |pos| {
                self.entries.items[pos].value = value;
                return;
            }
            const owned_key = try self.allocator.dupe(u8, key);
            errdefer self.allocator.free(owned_key);
            try self.entries.append(self.allocator, .{ .key = owned_key, .value = value });
            errdefer _ = self.entries.pop();
            try self.index.put(owned_key, self.entries.items.len - 1);
            self.live += 1;
        }

        pub fn fetchRemove(self: *Self, key: []const u8) ?V {
            const removed = self.index.fetchRemove(key) orelse return null;
            const entry = &self.entries.items[removed.value];
            const value = entry.value;
            self.allocator.free(entry.key);
            entry.key = &.{};
            entry.live = false;
            self.live -= 1;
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
            for (self.entries.items) |entry| {
                if (entry.live) self.allocator.free(entry.key);
            }
            self.index.clearRetainingCapacity();
            self.entries.clearRetainingCapacity();
            self.live = 0;
        }

        pub fn iterator(self: *Self) Iterator {
            return .{ .map = self };
        }
    };
}

test "ordered string map preserves order and compacts" {
    var map = OrderedStringMap(u32).init(std.testing.allocator);
    defer map.deinit();

    try map.put("alpha", 1);
    try map.put("beta", 2);
    try map.put("gamma", 3);
    try map.put("beta", 20);
    try std.testing.expectEqual(@as(usize, 3), map.count());
    try std.testing.expectEqual(@as(?u32, 20), map.getValue("beta"));

    var it = map.constIterator();
    try std.testing.expectEqualStrings("alpha", it.next().?.key);
    try std.testing.expectEqualStrings("beta", it.next().?.key);
    try std.testing.expectEqualStrings("gamma", it.next().?.key);
    try std.testing.expect(it.next() == null);

    try std.testing.expectEqual(@as(?u32, 1), map.fetchRemove("alpha"));
}

test "ordered string map removes and survives compaction" {
    var map = OrderedStringMap(u32).init(std.testing.allocator);
    defer map.deinit();

    try map.put("a", 1);
    try map.put("b", 2);
    try map.put("c", 3);
    try map.put("d", 4);
    try std.testing.expectEqual(@as(?u32, 1), map.fetchRemove("a"));
    try std.testing.expectEqual(@as(?u32, 2), map.fetchRemove("b"));
    try std.testing.expectEqual(@as(?u32, 3), map.fetchRemove("c"));
    try std.testing.expectEqual(@as(usize, 1), map.count());
    try std.testing.expectEqual(@as(?u32, 4), map.getValue("d"));
    try map.put("e", 5);
    var it = map.iterator();
    try std.testing.expectEqualStrings("d", it.next().?.key);
    try std.testing.expectEqualStrings("e", it.next().?.key);
    try std.testing.expect(it.next() == null);
}

test "owned ordered string map copies keys from transient buffers" {
    var map = OwnedOrderedStringMap(u32).init(std.testing.allocator);
    defer map.deinit();

    var scratch: [8]u8 = undefined;
    @memcpy(scratch[0..3], "one");
    try map.put(scratch[0..3], 1);
    @memcpy(scratch[0..3], "two");
    try map.put(scratch[0..3], 2);
    @memset(&scratch, 'z');

    try std.testing.expectEqual(@as(u32, 1), map.get("one").?.*);
    try std.testing.expectEqual(@as(u32, 2), map.get("two").?.*);
    try std.testing.expectEqual(@as(?u32, 1), map.fetchRemove("one"));
    try std.testing.expect(map.get("one") == null);
    try std.testing.expectEqual(@as(u32, 2), map.get("two").?.*);

    map.clearRetainingCapacity();
    try std.testing.expectEqual(@as(usize, 0), map.count());
}
