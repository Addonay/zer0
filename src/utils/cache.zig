//! A pinned LRU cache that owns its values through a destroy callback.
const std = @import("std");
const lru_mod = @import("lru.zig");

pub fn Cache(comptime Key: type, comptime Value: type) type {
    return struct {
        allocator: std.mem.Allocator,
        order: lru_mod.Lru(Key),
        entries: std.AutoHashMap(Key, Entry),
        capacity: usize,
        destroy: *const fn (std.mem.Allocator, *Value) void,

        const Self = @This();
        const Entry = struct { value: Value, pins: u32 = 0 };

        pub fn init(
            allocator: std.mem.Allocator,
            capacity: usize,
            comptime destroy: fn (std.mem.Allocator, *Value) void,
        ) Self {
            return .{
                .allocator = allocator,
                .order = lru_mod.Lru(Key).init(allocator),
                .entries = std.AutoHashMap(Key, Entry).init(allocator),
                .capacity = capacity,
                .destroy = destroy,
            };
        }

        pub fn deinit(self: *Self) void {
            var it = self.entries.valueIterator();
            while (it.next()) |entry| self.destroy(self.allocator, &entry.value);
            self.entries.deinit();
            self.order.deinit();
            self.* = undefined;
        }

        pub fn count(self: *const Self) usize {
            return self.order.count();
        }

        pub fn contains(self: *const Self, key: Key) bool {
            return self.entries.contains(key);
        }

        /// Look up without pinning. Touches the entry.
        pub fn get(self: *Self, key: Key) ?*Value {
            const entry = self.entries.getPtr(key) orelse return null;
            _ = self.order.touch(key);
            return &entry.value;
        }

        /// Look up without touching or pinning.
        pub fn peek(self: *Self, key: Key) ?*Value {
            const entry = self.entries.getPtr(key) orelse return null;
            return &entry.value;
        }

        /// Look up and pin. A pinned entry is never evicted until released.
        pub fn acquire(self: *Self, key: Key) ?*Value {
            const entry = self.entries.getPtr(key) orelse return null;
            entry.pins += 1;
            _ = self.order.touch(key);
            return &entry.value;
        }

        pub fn release(self: *Self, key: Key) void {
            const entry = self.entries.getPtr(key) orelse return;
            std.debug.assert(entry.pins > 0);
            entry.pins -= 1;
        }

        pub fn pins(self: *Self, key: Key) u32 {
            const entry = self.entries.getPtr(key) orelse return 0;
            return entry.pins;
        }

        fn evictOne(self: *Self) bool {
            const key = self.order.oldest() orelse return false;
            const entry = self.entries.getPtr(key) orelse return false;
            if (entry.pins > 0) return false;
            _ = self.order.remove(key);
            const removed = self.entries.fetchRemove(key).?;
            var value = removed.value.value;
            self.destroy(self.allocator, &value);
            return true;
        }

        /// Insert or replace. Replacing destroys the previous value. Evicts
        /// unpinned entries while over capacity.
        pub fn put(self: *Self, key: Key, value: Value) !void {
            if (self.entries.getPtr(key)) |entry| {
                self.destroy(self.allocator, &entry.value);
                entry.value = value;
                _ = self.order.touch(key);
                return;
            }
            while (self.order.count() >= self.capacity) {
                if (!self.evictOne()) break;
            }
            try self.order.put(key);
            errdefer _ = self.order.remove(key);
            try self.entries.put(key, .{ .value = value });
        }

        /// Remove an entry and destroy its value. Pinned entries stay.
        pub fn remove(self: *Self, key: Key) bool {
            const entry = self.entries.getPtr(key) orelse return false;
            if (entry.pins > 0) return false;
            _ = self.order.remove(key);
            const removed = self.entries.fetchRemove(key).?;
            var value = removed.value.value;
            self.destroy(self.allocator, &value);
            return true;
        }

        /// Remove an entry, transferring the value to the caller.
        pub fn take(self: *Self, key: Key) ?Value {
            const entry = self.entries.getPtr(key) orelse return null;
            if (entry.pins > 0) return null;
            _ = self.order.remove(key);
            const removed = self.entries.fetchRemove(key).?;
            return removed.value.value;
        }

        /// Evict unpinned entries until the capacity is respected again.
        pub fn trim(self: *Self) void {
            while (self.order.count() > self.capacity) {
                if (!self.evictOne()) break;
            }
        }
    };
}

fn destroyBytes(allocator: std.mem.Allocator, value: *[]u8) void {
    allocator.free(value.*);
}

test "cache evicts the oldest unpinned entry" {
    var cache = Cache(u32, []u8).init(std.testing.allocator, 2, destroyBytes);
    defer cache.deinit();

    try cache.put(1, try std.testing.allocator.dupe(u8, "one"));
    try cache.put(2, try std.testing.allocator.dupe(u8, "two"));
    try std.testing.expectEqualStrings("one", cache.get(1).?.*);

    const pinned = cache.acquire(1).?;
    try std.testing.expectEqual(@as(u32, 1), cache.pins(1));
    try cache.put(3, try std.testing.allocator.dupe(u8, "three"));
    try std.testing.expect(!cache.contains(2));
    try std.testing.expect(cache.contains(1) and cache.contains(3));
    try std.testing.expectEqualStrings("one", pinned.*);
    cache.release(1);

    const taken = cache.take(3).?;
    std.testing.allocator.free(taken);
    try std.testing.expect(cache.get(3) == null);
}

test "cache reports capacity pressure when everything is pinned" {
    var cache = Cache(u8, u32).init(std.testing.allocator, 1, struct {
        fn destroy(allocator: std.mem.Allocator, value: *u32) void {
            _ = allocator;
            _ = value;
        }
    }.destroy);
    defer cache.deinit();
    try cache.put(1, 10);
    _ = cache.acquire(1).?;
    try cache.put(2, 20);
    try std.testing.expectEqual(@as(usize, 2), cache.count());
    cache.release(1);
    cache.trim();
    try std.testing.expectEqual(@as(usize, 1), cache.count());
    try std.testing.expect(cache.contains(2));
}
