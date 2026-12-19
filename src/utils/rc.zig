//! Reference-counted heap boxes with atomic counts.
const std = @import("std");
const atomic = @import("atomic.zig");

/// Shared ownership of one heap value. The last release runs `T.deinit`
/// when the type publicly declares it, then frees the box.
pub fn Rc(comptime T: type) type {
    return struct {
        storage: *Storage,

        const Self = @This();
        const Storage = struct {
            refs: atomic.RefCount = .init(),
            allocator: std.mem.Allocator,
            value: T,
        };

        pub fn init(allocator: std.mem.Allocator, value: T) !Self {
            const storage = try allocator.create(Storage);
            storage.* = .{ .allocator = allocator, .value = value };
            return .{ .storage = storage };
        }

        pub fn retain(self: Self) Self {
            self.storage.refs.retain();
            return self;
        }

        pub fn release(self: Self) void {
            if (!self.storage.refs.release()) return;
            const allocator = self.storage.allocator;
            if (comptime @hasDecl(T, "deinit")) self.storage.value.deinit();
            allocator.destroy(self.storage);
        }

        pub fn get(self: Self) *T {
            return &self.storage.value;
        }

        pub fn getConst(self: Self) *const T {
            return &self.storage.value;
        }

        pub fn count(self: Self) u32 {
            return self.storage.refs.current();
        }

        pub fn eql(a: Self, b: Self) bool {
            return a.storage == b.storage;
        }
    };
}

test "rc releases exactly once" {
    const Payload = struct {
        allocator: std.mem.Allocator,
        bytes: []u8,
        drops: *usize,

        pub fn deinit(self: *@This()) void {
            self.allocator.free(self.bytes);
            self.drops.* += 1;
        }
    };
    var drops: usize = 0;
    const first = try Rc(Payload).init(std.testing.allocator, .{
        .allocator = std.testing.allocator,
        .bytes = try std.testing.allocator.dupe(u8, "payload"),
        .drops = &drops,
    });
    const second = first.retain();
    try std.testing.expect(first.eql(second));
    try std.testing.expectEqual(@as(u32, 2), first.count());
    try std.testing.expectEqualStrings("payload", second.get().bytes);
    first.release();
    try std.testing.expectEqual(@as(usize, 0), drops);
    try std.testing.expectEqual(@as(u32, 1), second.count());
    second.release();
    try std.testing.expectEqual(@as(usize, 1), drops);
}
