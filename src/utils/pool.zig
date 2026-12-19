//! A stable-address object pool backed by a free list.
const std = @import("std");

pub fn Pool(comptime T: type) type {
    return struct {
        allocator: std.mem.Allocator,
        entries: []Entry = &.{},
        free_head: u32 = none,
        live: usize = 0,

        const Self = @This();
        const Entry = struct { value: T, next_free: u32 = none };
        pub const none = std.math.maxInt(u32);

        pub fn init(allocator: std.mem.Allocator) Self {
            return .{ .allocator = allocator };
        }

        pub fn deinit(self: *Self) void {
            self.allocator.free(self.entries);
            self.* = undefined;
        }

        pub fn count(self: *const Self) usize {
            return self.live;
        }

        fn grow(self: *Self) !void {
            const old_len = self.entries.len;
            const new_len = if (old_len == 0) 8 else old_len * 2;
            self.entries = try self.allocator.realloc(self.entries, new_len);
            var i = new_len;
            while (i > old_len) {
                i -= 1;
                self.entries[i] = .{ .value = undefined, .next_free = self.free_head };
                self.free_head = @intCast(i);
            }
        }

        /// Allocate one slot. The returned pointer stays valid until the item
        /// is destroyed and the slot is reused.
        pub fn create(self: *Self) !*T {
            if (self.free_head == none) try self.grow();
            const index = self.free_head;
            self.free_head = self.entries[index].next_free;
            self.entries[index].next_free = none;
            self.live += 1;
            return &self.entries[index].value;
        }

        fn indexOf(self: *const Self, item: *const T) u32 {
            std.debug.assert(self.entries.len > 0);
            const offset = @intFromPtr(item) - @intFromPtr(self.entries.ptr);
            return @intCast(offset / @sizeOf(Entry));
        }

        /// Release a pointer previously returned by `create`. The caller must
        /// have already deinitialized any owned fields of `item`.
        pub fn destroy(self: *Self, item: *T) void {
            const index = self.indexOf(item);
            std.debug.assert(self.entries[index].next_free == none);
            self.entries[index].next_free = self.free_head;
            self.free_head = index;
            self.live -= 1;
        }

        /// Release and return the value by copy so the caller can clean it up.
        pub fn remove(self: *Self, item: *T) T {
            const value = item.*;
            self.destroy(item);
            return value;
        }
    };
}

test "pool reuses slots and keeps addresses stable" {
    const Item = struct { value: u32, alive: bool = true };
    var pool = Pool(Item).init(std.testing.allocator);
    defer pool.deinit();

    const a = try pool.create();
    a.* = .{ .value = 1 };
    const b = try pool.create();
    b.* = .{ .value = 2 };
    const a_addr = @intFromPtr(a);
    try std.testing.expectEqual(@as(usize, 2), pool.count());

    _ = pool.remove(b);
    const c = try pool.create();
    try std.testing.expectEqual(@intFromPtr(b), @intFromPtr(c));
    try std.testing.expectEqual(a_addr, @intFromPtr(a));
    try std.testing.expectEqual(@as(u32, 1), a.value);

    pool.destroy(c);
    pool.destroy(a);
    try std.testing.expectEqual(@as(usize, 0), pool.count());
}

test "pool grows past its initial block" {
    var pool = Pool(u64).init(std.testing.allocator);
    defer pool.deinit();
    var pointers: [40]*u64 = undefined;
    for (&pointers, 0..) |*ptr, i| {
        ptr.* = try pool.create();
        ptr.*.* = i;
    }
    for (pointers, 0..) |ptr, i| try std.testing.expectEqual(@as(u64, @intCast(i)), ptr.*);
    for (pointers) |ptr| pool.destroy(ptr);
    try std.testing.expectEqual(@as(usize, 0), pool.count());
}
