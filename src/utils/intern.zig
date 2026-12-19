//! String interning. Interned strings live as long as the interner and can be
//! compared by symbol.
const std = @import("std");

pub const Symbol = struct {
    index: u32,

    pub fn eql(a: Symbol, b: Symbol) bool {
        return a.index == b.index;
    }
};

pub const Interner = struct {
    arena: std.heap.ArenaAllocator,
    map: std.StringHashMap(u32),
    strings: std.ArrayList([]const u8) = .empty,

    pub fn init(backing: std.mem.Allocator) Interner {
        return .{
            .arena = std.heap.ArenaAllocator.init(backing),
            .map = std.StringHashMap(u32).init(backing),
        };
    }

    pub fn deinit(self: *Interner) void {
        self.map.deinit();
        self.strings.deinit(self.arena.allocator());
        self.arena.deinit();
        self.* = undefined;
    }

    pub fn intern(self: *Interner, bytes: []const u8) !Symbol {
        const gop = try self.map.getOrPut(bytes);
        if (gop.found_existing) return .{ .index = gop.value_ptr.* };

        errdefer _ = self.map.remove(bytes);
        const copy = try self.arena.allocator().dupe(u8, bytes);
        gop.key_ptr.* = copy;
        const index: u32 = @intCast(self.strings.items.len);
        try self.strings.append(self.arena.allocator(), copy);
        gop.value_ptr.* = index;
        return .{ .index = index };
    }

    pub fn resolve(self: *const Interner, symbol: Symbol) []const u8 {
        return self.strings.items[symbol.index];
    }

    pub fn count(self: *const Interner) usize {
        return self.strings.items.len;
    }
};

test "interning deduplicates and resolves" {
    var interner = Interner.init(std.testing.allocator);
    defer interner.deinit();

    var first_buffer: [8]u8 = undefined;
    @memcpy(first_buffer[0..5], "hello");
    const a = try interner.intern(first_buffer[0..5]);
    var second_buffer: [8]u8 = undefined;
    @memcpy(second_buffer[0..5], "hello");
    const b = try interner.intern(second_buffer[0..5]);
    const c = try interner.intern("world");

    try std.testing.expect(a.eql(b));
    try std.testing.expect(!a.eql(c));
    try std.testing.expectEqual(@as(usize, 2), interner.count());
    try std.testing.expectEqualStrings("hello", interner.resolve(a));
    try std.testing.expectEqualStrings("world", interner.resolve(c));
    // The interned copy does not alias the caller's buffer.
    @memset(&second_buffer, 'x');
    try std.testing.expectEqualStrings("hello", interner.resolve(b));
}
