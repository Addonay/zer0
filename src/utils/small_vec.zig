//! Vectors with inline storage for short sequences.
const std = @import("std");

/// A fixed-capacity vector that never allocates.
pub fn InlineVec(comptime T: type, comptime inline_capacity: usize) type {
    return struct {
        storage: [inline_capacity]T = undefined,
        len: usize = 0,

        const Self = @This();
        pub const Error = error{Full};

        pub fn clear(self: *Self) void {
            self.len = 0;
        }

        pub fn items(self: *Self) []T {
            return self.storage[0..self.len];
        }

        pub fn itemsConst(self: *const Self) []const T {
            return self.storage[0..self.len];
        }

        pub fn isFull(self: *const Self) bool {
            return self.len == inline_capacity;
        }

        pub fn isEmpty(self: *const Self) bool {
            return self.len == 0;
        }

        pub fn append(self: *Self, value: T) Error!void {
            if (self.len == inline_capacity) return error.Full;
            self.storage[self.len] = value;
            self.len += 1;
        }

        pub fn appendAssumeCapacity(self: *Self, value: T) void {
            std.debug.assert(self.len < inline_capacity);
            self.storage[self.len] = value;
            self.len += 1;
        }

        pub fn appendSlice(self: *Self, values: []const T) Error!void {
            if (values.len > inline_capacity - self.len) return error.Full;
            @memcpy(self.storage[self.len..][0..values.len], values);
            self.len += values.len;
        }

        pub fn pop(self: *Self) ?T {
            if (self.len == 0) return null;
            self.len -= 1;
            return self.storage[self.len];
        }

        pub fn get(self: *Self, index: usize) T {
            std.debug.assert(index < self.len);
            return self.storage[index];
        }

        pub fn swapRemove(self: *Self, index: usize) T {
            std.debug.assert(index < self.len);
            const value = self.storage[index];
            self.len -= 1;
            if (index != self.len) self.storage[index] = self.storage[self.len];
            return value;
        }

        pub fn orderedRemove(self: *Self, index: usize) T {
            std.debug.assert(index < self.len);
            const value = self.storage[index];
            std.mem.copyForwards(T, self.storage[index .. self.len - 1], self.storage[index + 1 .. self.len]);
            self.len -= 1;
            return value;
        }
    };
}

/// A vector that starts inline and spills to the allocator when it outgrows
/// its inline capacity.
pub fn SmallVec(comptime T: type, comptime inline_capacity: usize) type {
    return struct {
        allocator: std.mem.Allocator,
        inline_buffer: [inline_capacity]T = undefined,
        heap: []T = &.{},
        len: usize = 0,

        const Self = @This();

        pub fn init(allocator: std.mem.Allocator) Self {
            return .{ .allocator = allocator };
        }

        pub fn deinit(self: *Self) void {
            if (self.heap.len != 0) self.allocator.free(self.heap);
            self.* = undefined;
        }

        fn storage(self: *Self) []T {
            return if (self.heap.len != 0) self.heap else &self.inline_buffer;
        }

        fn storageConst(self: *const Self) []const T {
            return if (self.heap.len != 0) self.heap else &self.inline_buffer;
        }

        pub fn items(self: *Self) []T {
            return self.storage()[0..self.len];
        }

        pub fn itemsConst(self: *const Self) []const T {
            return self.storageConst()[0..self.len];
        }

        pub fn capacity(self: *const Self) usize {
            return if (self.heap.len != 0) self.heap.len else inline_capacity;
        }

        pub fn clear(self: *Self) void {
            self.len = 0;
        }

        fn ensureUnusedCapacity(self: *Self, additional: usize) !void {
            const needed = self.len + additional;
            if (needed <= self.capacity()) return;
            const new_capacity = @max(inline_capacity * 2, needed);
            if (self.heap.len == 0) {
                const memory = try self.allocator.alloc(T, new_capacity);
                @memcpy(memory[0..self.len], self.inline_buffer[0..self.len]);
                self.heap = memory;
            } else {
                self.heap = try self.allocator.realloc(self.heap, new_capacity);
            }
        }

        pub fn append(self: *Self, value: T) !void {
            try self.ensureUnusedCapacity(1);
            self.storage()[self.len] = value;
            self.len += 1;
        }

        pub fn appendSlice(self: *Self, values: []const T) !void {
            try self.ensureUnusedCapacity(values.len);
            @memcpy(self.storage()[self.len..][0..values.len], values);
            self.len += values.len;
        }

        pub fn pop(self: *Self) ?T {
            if (self.len == 0) return null;
            self.len -= 1;
            return self.storage()[self.len];
        }

        pub fn get(self: *Self, index: usize) T {
            std.debug.assert(index < self.len);
            return self.storage()[index];
        }

        pub fn swapRemove(self: *Self, index: usize) T {
            std.debug.assert(index < self.len);
            const buffer = self.storage();
            const value = buffer[index];
            self.len -= 1;
            if (index != self.len) buffer[index] = buffer[self.len];
            return value;
        }

        pub fn orderedRemove(self: *Self, index: usize) T {
            std.debug.assert(index < self.len);
            const buffer = self.storage();
            const value = buffer[index];
            std.mem.copyForwards(T, buffer[index .. self.len - 1], buffer[index + 1 .. self.len]);
            self.len -= 1;
            return value;
        }

        /// Transfer ownership of the contents to the caller.
        pub fn toOwnedSlice(self: *Self) ![]T {
            const result = if (self.heap.len != 0)
                try self.allocator.realloc(self.heap, self.len)
            else
                try self.allocator.dupe(T, self.inline_buffer[0..self.len]);
            self.heap = &.{};
            self.len = 0;
            return result;
        }
    };
}

test "inline vector stays in place" {
    var v = InlineVec(u32, 4){};
    try v.appendSlice(&.{ 1, 2, 3 });
    try std.testing.expectEqual(@as(usize, 3), v.len);
    try std.testing.expectError(error.Full, v.appendSlice(&.{ 4, 5 }));
    try v.append(4);
    try std.testing.expect(v.isFull());
    try std.testing.expectEqual(@as(u32, 4), v.pop().?);
    try std.testing.expectEqual(@as(u32, 2), v.swapRemove(1));
    try std.testing.expectEqualSlices(u32, &.{ 1, 3 }, v.items());
    try std.testing.expectEqual(@as(u32, 1), v.orderedRemove(0));
    try std.testing.expectEqualSlices(u32, &.{3}, v.items());
}

test "small vector spills and returns to inline" {
    var v = SmallVec(u16, 2).init(std.testing.allocator);
    defer v.deinit();
    try v.append(10);
    try v.append(20);
    try std.testing.expectEqual(@as(usize, 2), v.capacity());
    try v.append(30);
    try std.testing.expectEqual(@as(usize, 4), v.capacity());
    try std.testing.expectEqualSlices(u16, &.{ 10, 20, 30 }, v.items());
    v.clear();
    try v.append(40);
    try std.testing.expectEqualSlices(u16, &.{40}, v.items());
    const owned = try v.toOwnedSlice();
    defer std.testing.allocator.free(owned);
    try std.testing.expectEqualSlices(u16, &.{40}, owned);
}
