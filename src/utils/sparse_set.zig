//! A sparse set: O(1) insert, lookup and removal with dense iteration.
const std = @import("std");

pub fn SparseSet(comptime T: type) type {
    return struct {
        allocator: std.mem.Allocator,
        sparse: []u32 = &.{},
        dense: []T = &.{},
        keys: []u32 = &.{},
        len: usize = 0,

        const Self = @This();
        pub const empty_index = std.math.maxInt(u32);

        pub const Entry = struct { key: u32, value: *T };

        pub fn init(allocator: std.mem.Allocator) Self {
            return .{ .allocator = allocator };
        }

        pub fn deinit(self: *Self) void {
            self.allocator.free(self.sparse);
            self.allocator.free(self.dense);
            self.allocator.free(self.keys);
            self.* = undefined;
        }

        pub fn count(self: *const Self) usize {
            return self.len;
        }

        pub fn keyAt(self: *const Self, index: usize) u32 {
            std.debug.assert(index < self.len);
            return self.keys[index];
        }

        pub fn at(self: *Self, index: usize) *T {
            std.debug.assert(index < self.len);
            return &self.dense[index];
        }

        pub fn contains(self: *const Self, key: u32) bool {
            return key < self.sparse.len and self.sparse[key] != empty_index;
        }

        pub fn get(self: *Self, key: u32) ?*T {
            if (!self.contains(key)) return null;
            return &self.dense[self.sparse[key]];
        }

        fn ensureSparse(self: *Self, min_len: usize) !void {
            if (self.sparse.len >= min_len) return;
            const new_len = @max(min_len, @max(self.sparse.len * 2, 64));
            const old_len = self.sparse.len;
            const memory = try self.allocator.realloc(self.sparse, new_len);
            @memset(memory[old_len..], empty_index);
            self.sparse = memory;
        }

        fn reserve(self: *Self, needed: usize) !void {
            const capacity = self.dense.len;
            if (needed <= capacity) return;
            const new_capacity = @max(needed, if (capacity == 0) 16 else capacity * 2);
            const new_dense = try self.allocator.alloc(T, new_capacity);
            errdefer self.allocator.free(new_dense);
            const new_keys = try self.allocator.alloc(u32, new_capacity);
            errdefer self.allocator.free(new_keys);
            @memcpy(new_dense[0..self.len], self.dense[0..self.len]);
            @memcpy(new_keys[0..self.len], self.keys[0..self.len]);
            if (capacity != 0) {
                self.allocator.free(self.dense);
                self.allocator.free(self.keys);
            }
            self.dense = new_dense;
            self.keys = new_keys;
        }

        /// Insert or replace. Returns the previous value when the key existed.
        pub fn insert(self: *Self, key: u32, value: T) !?T {
            try self.ensureSparse(@as(usize, key) + 1);
            const existing = self.sparse[key];
            if (existing != empty_index) {
                const old = self.dense[existing];
                self.dense[existing] = value;
                return old;
            }
            try self.reserve(self.len + 1);
            self.sparse[key] = @intCast(self.len);
            self.dense[self.len] = value;
            self.keys[self.len] = key;
            self.len += 1;
            return null;
        }

        pub fn remove(self: *Self, key: u32) ?T {
            if (!self.contains(key)) return null;
            const index = self.sparse[key];
            const value = self.dense[index];
            const last = self.len - 1;
            if (index != last) {
                self.dense[index] = self.dense[last];
                self.keys[index] = self.keys[last];
                self.sparse[self.keys[index]] = index;
            }
            self.sparse[key] = empty_index;
            self.len = last;
            return value;
        }

        pub fn clearRetainingCapacity(self: *Self) void {
            for (self.keys[0..self.len]) |key| self.sparse[key] = empty_index;
            self.len = 0;
        }

        pub const Iterator = struct {
            set: *Self,
            index: usize = 0,

            pub fn next(it: *Iterator) ?Entry {
                if (it.index >= it.set.len) return null;
                const index = it.index;
                it.index += 1;
                return .{ .key = it.set.keys[index], .value = &it.set.dense[index] };
            }
        };

        pub fn iterator(self: *Self) Iterator {
            return .{ .set = self };
        }
    };
}

test "sparse set inserts, replaces and removes" {
    var set = SparseSet(u32).init(std.testing.allocator);
    defer set.deinit();

    try std.testing.expectEqual(@as(?u32, null), try set.insert(7, 70));
    try std.testing.expectEqual(@as(?u32, 70), try set.insert(7, 71));
    _ = try set.insert(3, 30);
    _ = try set.insert(1000, 1);
    try std.testing.expectEqual(@as(usize, 3), set.count());
    try std.testing.expectEqual(@as(u32, 71), set.get(7).?.*);
    try std.testing.expect(set.get(8) == null);

    var sum: u32 = 0;
    var it = set.iterator();
    while (it.next()) |entry| sum += entry.value.*;
    try std.testing.expectEqual(@as(u32, 102), sum);

    try std.testing.expectEqual(@as(?u32, 30), set.remove(3));
    try std.testing.expectEqual(@as(?u32, null), set.remove(3));
    try std.testing.expectEqual(@as(usize, 2), set.count());
    try std.testing.expectEqual(@as(u32, 1), set.get(1000).?.*);

    set.clearRetainingCapacity();
    try std.testing.expectEqual(@as(usize, 0), set.count());
    try std.testing.expect(!set.contains(7));
}
