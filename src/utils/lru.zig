//! Least-recently-used ordering with O(1) touch, insert and remove.
const std = @import("std");

pub fn Lru(comptime Key: type) type {
    return struct {
        allocator: std.mem.Allocator,
        index: std.AutoHashMap(Key, u32),
        nodes: std.ArrayList(Node) = .empty,
        head: ?u32 = null,
        tail: ?u32 = null,
        free_head: ?u32 = null,
        len: usize = 0,

        const Self = @This();

        const Node = struct {
            key: Key = undefined,
            prev: ?u32 = null,
            next: ?u32 = null,
        };

        pub const Iterator = struct {
            lru: *const Self,
            cursor: ?u32,

            /// Oldest to newest.
            pub fn next(self: *Iterator) ?Key {
                const index = self.cursor orelse return null;
                const node = self.lru.nodes.items[index];
                self.cursor = node.prev;
                return node.key;
            }
        };

        pub fn init(allocator: std.mem.Allocator) Self {
            return .{ .allocator = allocator, .index = std.AutoHashMap(Key, u32).init(allocator) };
        }

        pub fn deinit(self: *Self) void {
            self.index.deinit();
            self.nodes.deinit(self.allocator);
            self.* = undefined;
        }

        pub fn count(self: *const Self) usize {
            return self.len;
        }

        pub fn contains(self: *const Self, key: Key) bool {
            return self.index.contains(key);
        }

        pub fn newest(self: *const Self) ?Key {
            const index = self.head orelse return null;
            return self.nodes.items[index].key;
        }

        pub fn oldest(self: *const Self) ?Key {
            const index = self.tail orelse return null;
            return self.nodes.items[index].key;
        }

        fn unlink(self: *Self, index: u32) void {
            const node = &self.nodes.items[index];
            if (node.prev) |prev| self.nodes.items[prev].next = node.next else self.head = node.next;
            if (node.next) |next| self.nodes.items[next].prev = node.prev else self.tail = node.prev;
            node.prev = null;
            node.next = null;
        }

        fn linkFront(self: *Self, index: u32) void {
            const node = &self.nodes.items[index];
            node.prev = null;
            node.next = self.head;
            if (self.head) |head| self.nodes.items[head].prev = index else self.tail = index;
            self.head = index;
        }

        fn acquireNode(self: *Self) !u32 {
            if (self.free_head) |index| {
                self.free_head = self.nodes.items[index].next;
                return index;
            }
            const index: u32 = @intCast(self.nodes.items.len);
            try self.nodes.append(self.allocator, .{});
            return index;
        }

        fn releaseNode(self: *Self, index: u32) void {
            self.nodes.items[index].next = self.free_head;
            self.free_head = index;
        }

        /// Mark a key as most recently used. Returns false if absent.
        pub fn touch(self: *Self, key: Key) bool {
            const index = self.index.get(key) orelse return false;
            self.unlink(index);
            self.linkFront(index);
            return true;
        }

        /// Insert a new key as most recently used, or touch an existing one.
        pub fn put(self: *Self, key: Key) !void {
            if (self.index.get(key)) |index| {
                self.unlink(index);
                self.linkFront(index);
                return;
            }
            const index = try self.acquireNode();
            errdefer self.releaseNode(index);
            self.nodes.items[index] = .{ .key = key };
            try self.index.put(key, index);
            self.linkFront(index);
            self.len += 1;
        }

        pub fn remove(self: *Self, key: Key) bool {
            const index = self.index.get(key) orelse return false;
            _ = self.index.remove(key);
            self.unlink(index);
            self.releaseNode(index);
            self.len -= 1;
            return true;
        }

        /// Remove and return the least recently used key.
        pub fn evict(self: *Self) ?Key {
            const index = self.tail orelse return null;
            const key = self.nodes.items[index].key;
            _ = self.remove(key);
            return key;
        }

        /// Oldest to newest.
        pub fn iterator(self: *const Self) Iterator {
            return .{ .lru = self, .cursor = self.tail };
        }

        pub fn clearRetainingCapacity(self: *Self) void {
            self.index.clearRetainingCapacity();
            self.nodes.clearRetainingCapacity();
            self.head = null;
            self.tail = null;
            self.free_head = null;
            self.len = 0;
        }
    };
}

test "lru orders by recency" {
    var lru = Lru(u32).init(std.testing.allocator);
    defer lru.deinit();
    try lru.put(1);
    try lru.put(2);
    try lru.put(3);
    try std.testing.expectEqual(@as(?u32, 1), lru.oldest());
    try std.testing.expectEqual(@as(?u32, 3), lru.newest());
    try std.testing.expect(lru.touch(1));
    try std.testing.expectEqual(@as(?u32, 2), lru.oldest());
    try lru.put(2);
    try std.testing.expectEqual(@as(?u32, 3), lru.oldest());

    var it = lru.iterator();
    try std.testing.expectEqual(@as(?u32, 3), it.next());
    try std.testing.expectEqual(@as(?u32, 1), it.next());
    try std.testing.expectEqual(@as(?u32, 2), it.next());
    try std.testing.expectEqual(@as(?u32, null), it.next());

    try std.testing.expectEqual(@as(?u32, 3), lru.evict());
    try std.testing.expectEqual(@as(usize, 2), lru.count());
    try std.testing.expect(lru.remove(1));
    try std.testing.expect(!lru.remove(1));
    try std.testing.expectEqual(@as(?u32, 2), lru.oldest());
    try std.testing.expectEqual(@as(?u32, 2), lru.evict());
    try std.testing.expectEqual(@as(?u32, null), lru.evict());

    try lru.put(9);
    lru.clearRetainingCapacity();
    try std.testing.expectEqual(@as(?u32, null), lru.oldest());
}
