//! A fixed-capacity LIFO stack over caller-provided storage.
const std = @import("std");

pub fn Stack(comptime T: type) type {
    return struct {
        buffer: []T,
        len: usize = 0,

        const Self = @This();
        pub const Error = error{Full};

        pub fn init(buffer: []T) Self {
            return .{ .buffer = buffer };
        }

        pub fn capacity(self: *const Self) usize {
            return self.buffer.len;
        }

        pub fn count(self: *const Self) usize {
            return self.len;
        }

        pub fn isEmpty(self: *const Self) bool {
            return self.len == 0;
        }

        pub fn isFull(self: *const Self) bool {
            return self.len == self.buffer.len;
        }

        pub fn push(self: *Self, value: T) Error!void {
            if (self.len == self.buffer.len) return error.Full;
            self.buffer[self.len] = value;
            self.len += 1;
        }

        pub fn pop(self: *Self) ?T {
            if (self.len == 0) return null;
            self.len -= 1;
            return self.buffer[self.len];
        }

        pub fn peek(self: *const Self) ?T {
            if (self.len == 0) return null;
            return self.buffer[self.len - 1];
        }

        pub fn peekMut(self: *Self) ?*T {
            if (self.len == 0) return null;
            return &self.buffer[self.len - 1];
        }

        pub fn items(self: *Self) []T {
            return self.buffer[0..self.len];
        }

        pub fn clear(self: *Self) void {
            self.len = 0;
        }
    };
}

test "stack is last in first out" {
    var storage: [3]u32 = undefined;
    var stack = Stack(u32).init(&storage);
    try stack.push(1);
    try stack.push(2);
    try stack.push(3);
    try std.testing.expectError(error.Full, stack.push(4));
    try std.testing.expectEqual(@as(?u32, 3), stack.peek());
    try std.testing.expectEqual(@as(?u32, 3), stack.pop());
    try std.testing.expectEqual(@as(?u32, 2), stack.pop());
    stack.peekMut().?.* = 9;
    try std.testing.expectEqual(@as(?u32, 9), stack.pop());
    try std.testing.expectEqual(@as(?u32, null), stack.pop());
    try std.testing.expect(stack.isEmpty());
}
