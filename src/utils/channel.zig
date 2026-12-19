//! Bounded single-producer single-consumer queue.
const std = @import("std");
const math = @import("../core/math.zig");

pub fn Spsc(comptime T: type) type {
    return struct {
        allocator: std.mem.Allocator,
        buffer: []T,
        mask: usize,
        head: std.atomic.Value(u64) = .init(0),
        tail: std.atomic.Value(u64) = .init(0),

        const Self = @This();

        pub fn init(allocator: std.mem.Allocator, requested_capacity: usize) !Self {
            const slots = if (requested_capacity <= 1) 1 else math.pow2Ceil(requested_capacity);
            const buffer = try allocator.alloc(T, slots);
            return .{ .allocator = allocator, .buffer = buffer, .mask = slots - 1 };
        }

        /// Does not destroy queued elements. The caller drains first.
        pub fn deinit(self: *Self) void {
            self.allocator.free(self.buffer);
            self.* = undefined;
        }

        pub fn capacity(self: *const Self) usize {
            return self.buffer.len;
        }

        pub fn len(self: *const Self) usize {
            return @intCast(self.tail.load(.acquire) - self.head.load(.acquire));
        }

        pub fn isEmpty(self: *const Self) bool {
            return self.len() == 0;
        }

        pub fn isFull(self: *const Self) bool {
            return self.len() >= self.capacity();
        }

        /// Producer side. Returns false when the queue is full.
        pub fn tryPush(self: *Self, value: T) bool {
            const tail = self.tail.load(.monotonic);
            const head = self.head.load(.acquire);
            if (tail - head >= self.buffer.len) return false;
            self.buffer[@intCast(tail & self.mask)] = value;
            self.tail.store(tail + 1, .release);
            return true;
        }

        /// Consumer side. Returns null when the queue is empty.
        pub fn tryPop(self: *Self) ?T {
            const head = self.head.load(.monotonic);
            if (head == self.tail.load(.acquire)) return null;
            const value = self.buffer[@intCast(head & self.mask)];
            self.head.store(head + 1, .release);
            return value;
        }

        pub fn peek(self: *const Self) ?T {
            const head = self.head.load(.acquire);
            if (head == self.tail.load(.acquire)) return null;
            return self.buffer[@intCast(head & self.mask)];
        }
    };
}

test "spsc preserves order and bounds capacity" {
    var queue = try Spsc(u32).init(std.testing.allocator, 3);
    defer queue.deinit();
    try std.testing.expectEqual(@as(usize, 4), queue.capacity());
    try std.testing.expect(queue.isEmpty());
    for (0..4) |i| try std.testing.expect(queue.tryPush(@intCast(i)));
    try std.testing.expect(queue.isFull());
    try std.testing.expect(!queue.tryPush(99));
    try std.testing.expectEqual(@as(?u32, 0), queue.peek());
    for (0..4) |i| try std.testing.expectEqual(@as(?u32, @intCast(i)), queue.tryPop());
    try std.testing.expectEqual(@as(?u32, null), queue.tryPop());
    try std.testing.expect(queue.tryPush(7));
    try std.testing.expectEqual(@as(?u32, 7), queue.tryPop());
}
