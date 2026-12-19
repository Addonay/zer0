//! A binary heap with a caller-provided ordering.
const std = @import("std");

pub fn Heap(comptime T: type) type {
    return struct {
        allocator: std.mem.Allocator,
        items: []T = &.{},
        len: usize = 0,
        less: *const fn (T, T) bool,

        const Self = @This();

        pub fn init(allocator: std.mem.Allocator, less: *const fn (T, T) bool) Self {
            return .{ .allocator = allocator, .less = less };
        }

        pub fn deinit(self: *Self) void {
            self.allocator.free(self.items);
            self.* = undefined;
        }

        pub fn count(self: *const Self) usize {
            return self.len;
        }

        pub fn isEmpty(self: *const Self) bool {
            return self.len == 0;
        }

        pub fn peek(self: *const Self) ?T {
            if (self.len == 0) return null;
            return self.items[0];
        }

        pub fn clearRetainingCapacity(self: *Self) void {
            self.len = 0;
        }

        fn ensureCapacity(self: *Self) !void {
            if (self.len < self.items.len) return;
            const new_capacity = if (self.items.len == 0) 8 else self.items.len * 2;
            self.items = try self.allocator.realloc(self.items, new_capacity);
        }

        pub fn push(self: *Self, value: T) !void {
            try self.ensureCapacity();
            self.items[self.len] = value;
            self.len += 1;
            var index = self.len - 1;
            while (index > 0) {
                const parent = (index - 1) / 2;
                if (!self.less(self.items[index], self.items[parent])) break;
                std.mem.swap(T, &self.items[index], &self.items[parent]);
                index = parent;
            }
        }

        pub fn pop(self: *Self) ?T {
            if (self.len == 0) return null;
            const top = self.items[0];
            self.len -= 1;
            if (self.len > 0) {
                self.items[0] = self.items[self.len];
                self.siftDown(0);
            }
            return top;
        }

        fn siftDown(self: *Self, start: usize) void {
            var index = start;
            while (true) {
                const left = index * 2 + 1;
                if (left >= self.len) break;
                var smallest = left;
                const right = left + 1;
                if (right < self.len and self.less(self.items[right], self.items[left])) smallest = right;
                if (!self.less(self.items[smallest], self.items[index])) break;
                std.mem.swap(T, &self.items[index], &self.items[smallest]);
                index = smallest;
            }
        }
    };
}

/// A min-heap for types with `<`.
pub fn MinHeap(comptime T: type) type {
    return Heap(T);
}

pub fn minIntHeap(comptime T: type, allocator: std.mem.Allocator) MinHeap(T) {
    const less = struct {
        fn call(a: T, b: T) bool {
            return a < b;
        }
    }.call;
    return .init(allocator, less);
}

test "min heap pops in order" {
    var heap = minIntHeap(u32, std.testing.allocator);
    defer heap.deinit();
    for ([_]u32{ 5, 1, 9, 3, 3, 0 }) |value| try heap.push(value);
    try std.testing.expectEqual(@as(usize, 6), heap.count());
    try std.testing.expectEqual(@as(?u32, 0), heap.peek());
    const expected = [_]u32{ 0, 1, 3, 3, 5, 9 };
    for (expected) |value| try std.testing.expectEqual(@as(?u32, value), heap.pop());
    try std.testing.expectEqual(@as(?u32, null), heap.pop());
    try std.testing.expect(heap.isEmpty());
}

test "max heap uses a reversed comparison" {
    const less = struct {
        fn call(a: i32, b: i32) bool {
            return a > b;
        }
    }.call;
    var heap = Heap(i32).init(std.testing.allocator, less);
    defer heap.deinit();
    for ([_]i32{ -3, 7, 2 }) |value| try heap.push(value);
    try std.testing.expectEqual(@as(?i32, 7), heap.pop());
    try std.testing.expectEqual(@as(?i32, 2), heap.pop());
    try std.testing.expectEqual(@as(?i32, -3), heap.pop());
}
