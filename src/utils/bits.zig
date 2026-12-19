//! Dense bit sets used for dirty masks, visibility and sparse flags.
const std = @import("std");

pub const Word = u64;
pub const word_bits: usize = @bitSizeOf(Word);
pub const Shift = std.math.Log2Int(Word);

pub fn wordsFor(bit_count: usize) usize {
    return (bit_count + word_bits - 1) / word_bits;
}

/// Mask of the valid bits in the last word.
pub fn tailMask(bit_count: usize) Word {
    const rem = bit_count % word_bits;
    if (rem == 0) return std.math.maxInt(Word);
    return (@as(Word, 1) << @as(Shift, @intCast(rem))) - 1;
}

pub fn popCount(w: Word) u32 {
    return @intCast(@popCount(w));
}

/// A bit set with a compile-time capacity and no allocator.
pub fn BitSet(comptime capacity: usize) type {
    const word_count = wordsFor(capacity);
    return struct {
        words: [word_count]Word = @splat(0),

        const Self = @This();

        pub fn set(self: *Self, index: usize) void {
            std.debug.assert(index < capacity);
            self.words[index / word_bits] |= bit(index);
        }

        pub fn clear(self: *Self, index: usize) void {
            std.debug.assert(index < capacity);
            self.words[index / word_bits] &= ~bit(index);
        }

        pub fn toggle(self: *Self, index: usize) void {
            std.debug.assert(index < capacity);
            self.words[index / word_bits] ^= bit(index);
        }

        pub fn isSet(self: *const Self, index: usize) bool {
            std.debug.assert(index < capacity);
            return self.words[index / word_bits] & bit(index) != 0;
        }

        pub fn clearAll(self: *Self) void {
            self.words = @splat(0);
        }

        pub fn count(self: *const Self) usize {
            var total: usize = 0;
            for (self.words, 0..) |w, i| {
                const masked = if (i + 1 == word_count) w & tailMask(capacity) else w;
                total += popCount(masked);
            }
            return total;
        }

        pub fn isEmpty(self: *const Self) bool {
            for (self.words) |w| if (w != 0) return false;
            return true;
        }

        pub fn firstSet(self: *const Self) ?usize {
            for (self.words, 0..) |w, i| {
                if (w != 0) return i * word_bits + @as(usize, @ctz(w));
            }
            return null;
        }

        pub fn eql(a: *const Self, b: *const Self) bool {
            return std.mem.eql(Word, &a.words, &b.words);
        }

        pub fn iterator(self: *const Self) Iterator {
            return .{ .words = &self.words };
        }
    };
}

fn bit(index: usize) Word {
    return @as(Word, 1) << @as(Shift, @intCast(index % word_bits));
}

/// A heap-allocated bit set for sizes only known at runtime.
pub const Dynamic = struct {
    allocator: std.mem.Allocator,
    words: []Word,
    bit_len: usize,

    pub fn init(allocator: std.mem.Allocator, bit_len: usize) !Dynamic {
        const words = try allocator.alloc(Word, wordsFor(bit_len));
        @memset(words, 0);
        return .{ .allocator = allocator, .words = words, .bit_len = bit_len };
    }

    pub fn deinit(self: *Dynamic) void {
        self.allocator.free(self.words);
        self.words = &.{};
        self.bit_len = 0;
    }

    pub fn resize(self: *Dynamic, bit_len: usize) !void {
        const old_len = self.bit_len;
        const words = try self.allocator.realloc(self.words, wordsFor(bit_len));
        if (wordsFor(bit_len) > wordsFor(old_len)) {
            @memset(words[wordsFor(old_len)..], 0);
        }
        self.words = words;
        self.bit_len = bit_len;
        self.maskTail();
    }

    fn maskTail(self: *Dynamic) void {
        if (self.words.len == 0) return;
        self.words[self.words.len - 1] &= tailMask(self.bit_len);
    }

    pub fn set(self: *Dynamic, index: usize) void {
        std.debug.assert(index < self.bit_len);
        self.words[index / word_bits] |= bit(index);
    }

    pub fn clear(self: *Dynamic, index: usize) void {
        std.debug.assert(index < self.bit_len);
        self.words[index / word_bits] &= ~bit(index);
    }

    pub fn toggle(self: *Dynamic, index: usize) void {
        std.debug.assert(index < self.bit_len);
        self.words[index / word_bits] ^= bit(index);
    }

    pub fn isSet(self: *const Dynamic, index: usize) bool {
        std.debug.assert(index < self.bit_len);
        return self.words[index / word_bits] & bit(index) != 0;
    }

    pub fn clearAll(self: *Dynamic) void {
        @memset(self.words, 0);
    }

    pub fn count(self: *const Dynamic) usize {
        var total: usize = 0;
        for (self.words, 0..) |w, i| {
            const masked = if (i + 1 == self.words.len) w & tailMask(self.bit_len) else w;
            total += popCount(masked);
        }
        return total;
    }

    pub fn isEmpty(self: *const Dynamic) bool {
        for (self.words) |w| if (w != 0) return false;
        return true;
    }

    pub fn firstSet(self: *const Dynamic) ?usize {
        for (self.words, 0..) |w, i| {
            if (w != 0) return i * word_bits + @as(usize, @ctz(w));
        }
        return null;
    }

    pub fn iterator(self: *const Dynamic) Iterator {
        return .{ .words = self.words };
    }
};

/// Walks set bits in ascending order.
pub const Iterator = struct {
    words: []const Word,
    word_index: usize = 0,
    pending: Word = 0,

    pub fn next(self: *Iterator) ?usize {
        while (self.pending == 0) {
            if (self.word_index >= self.words.len) return null;
            self.pending = self.words[self.word_index];
            self.word_index += 1;
        }
        const offset = @as(usize, @ctz(self.pending));
        self.pending &= self.pending - 1;
        return (self.word_index - 1) * word_bits + offset;
    }
};

test "fixed bit set operations" {
    var set = BitSet(70){};
    try std.testing.expect(set.isEmpty());
    set.set(0);
    set.set(63);
    set.set(64);
    set.set(69);
    try std.testing.expectEqual(@as(usize, 4), set.count());
    try std.testing.expect(set.isSet(64) and !set.isSet(65));
    try std.testing.expectEqual(@as(?usize, 0), set.firstSet());
    var expected: usize = 0;
    var it = set.iterator();
    var seen: [4]usize = undefined;
    var n: usize = 0;
    while (it.next()) |index| : (n += 1) {
        seen[n] = index;
        expected += index;
    }
    try std.testing.expectEqual(@as(usize, 0 + 63 + 64 + 69), expected);
    try std.testing.expectEqualSlices(usize, &.{ 0, 63, 64, 69 }, &seen);
    set.clear(63);
    try std.testing.expectEqual(@as(usize, 3), set.count());
    set.toggle(63);
    try std.testing.expect(set.isSet(63));
    set.clearAll();
    try std.testing.expect(set.isEmpty());
}

test "dynamic bit set grows and masks the tail" {
    var set = try Dynamic.init(std.testing.allocator, 5);
    defer set.deinit();
    set.set(4);
    try std.testing.expectEqual(@as(usize, 1), set.count());
    try set.resize(130);
    try std.testing.expect(set.isSet(4));
    set.set(129);
    try std.testing.expectEqual(@as(usize, 2), set.count());
    try set.resize(10);
    try std.testing.expectEqual(@as(usize, 1), set.count());
    try std.testing.expectEqual(@as(?usize, 4), set.firstSet());
}
