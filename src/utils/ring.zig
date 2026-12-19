//! A fixed-capacity ring buffer.
const std = @import("std");

pub fn Ring(comptime T: type) type {
    return struct {
        allocator: std.mem.Allocator,
        buffer: []T = &.{},
        head: usize = 0,
        len: usize = 0,

        const Self = @This();
        pub const Error = error{Full};

        pub fn init(allocator: std.mem.Allocator, slot_count: usize) !Self {
            const buffer = try allocator.alloc(T, slot_count);
            return .{ .allocator = allocator, .buffer = buffer };
        }

        pub fn deinit(self: *Self) void {
            self.allocator.free(self.buffer);
            self.* = undefined;
        }

        pub fn capacity(self: *const Self) usize {
            return self.buffer.len;
        }

        pub fn isEmpty(self: *const Self) bool {
            return self.len == 0;
        }

        pub fn isFull(self: *const Self) bool {
            return self.len == self.buffer.len;
        }

        pub fn at(self: *const Self, index: usize) T {
            std.debug.assert(index < self.len);
            return self.buffer[(self.head + index) % self.buffer.len];
        }

        pub fn front(self: *const Self) ?T {
            if (self.len == 0) return null;
            return self.buffer[self.head];
        }

        pub fn back(self: *const Self) ?T {
            if (self.len == 0) return null;
            return self.buffer[(self.head + self.len - 1) % self.buffer.len];
        }

        /// Push, evicting the oldest element when full. Returns the evicted
        /// element, or null when there was room.
        pub fn push(self: *Self, value: T) ?T {
            if (self.buffer.len == 0) return value;
            if (self.len == self.buffer.len) {
                const evicted = self.buffer[self.head];
                self.buffer[self.head] = value;
                self.head = (self.head + 1) % self.buffer.len;
                return evicted;
            }
            self.buffer[(self.head + self.len) % self.buffer.len] = value;
            self.len += 1;
            return null;
        }

        /// Push, failing when full.
        pub fn pushBack(self: *Self, value: T) Error!void {
            if (self.isFull()) return error.Full;
            _ = self.push(value);
        }

        pub fn popFront(self: *Self) ?T {
            if (self.len == 0) return null;
            const value = self.buffer[self.head];
            self.head = (self.head + 1) % self.buffer.len;
            self.len -= 1;
            return value;
        }

        pub fn popBack(self: *Self) ?T {
            if (self.len == 0) return null;
            self.len -= 1;
            return self.buffer[(self.head + self.len) % self.buffer.len];
        }

        pub fn clearRetainingCapacity(self: *Self) void {
            self.head = 0;
            self.len = 0;
        }

        pub const Iterator = struct {
            ring: *const Self,
            index: usize = 0,

            pub fn next(it: *Iterator) ?T {
                if (it.index >= it.ring.len) return null;
                defer it.index += 1;
                return it.ring.at(it.index);
            }
        };

        pub fn iterator(self: *const Self) Iterator {
            return .{ .ring = self };
        }
    };
}

test "ring wraps, evicts and iterates in order" {
    var ring = try Ring(u32).init(std.testing.allocator, 3);
    defer ring.deinit();
    try ring.pushBack(1);
    try ring.pushBack(2);
    try ring.pushBack(3);
    try std.testing.expectError(error.Full, ring.pushBack(4));
    try std.testing.expectEqual(@as(?u32, 1), ring.push(4));
    try std.testing.expectEqual(@as(?u32, 2), ring.front());
    try std.testing.expectEqual(@as(?u32, 4), ring.back());
    try std.testing.expectEqual(@as(u32, 2), ring.popFront().?);

    var it = ring.iterator();
    try std.testing.expectEqual(@as(?u32, 3), it.next());
    try std.testing.expectEqual(@as(?u32, 4), it.next());
    try std.testing.expectEqual(@as(?u32, null), it.next());

    try std.testing.expectEqual(@as(u32, 4), ring.popBack().?);
    ring.clearRetainingCapacity();
    try std.testing.expect(ring.isEmpty());
}

test "zero-capacity ring accepts nothing" {
    var ring = try Ring(u8).init(std.testing.allocator, 0);
    defer ring.deinit();
    try std.testing.expectEqual(@as(?u8, 7), ring.push(7));
    try std.testing.expectError(error.Full, ring.pushBack(7));
    try std.testing.expectEqual(@as(?u8, null), ring.popFront());
}
