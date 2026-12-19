//! Deterministic pseudo-random generators for tests, sampling and effects.
const std = @import("std");

/// SplitMix64. Small state, good avalanche, used to seed other generators.
pub const SplitMix64 = struct {
    state: u64,

    pub fn init(seed: u64) SplitMix64 {
        return .{ .state = seed };
    }

    pub fn next(self: *SplitMix64) u64 {
        self.state +%= 0x9e3779b97f4a7c15;
        var z = self.state;
        z = (z ^ (z >> 30)) *% 0xbf58476d1ce4e5b9;
        z = (z ^ (z >> 27)) *% 0x94d049bb133111eb;
        return z ^ (z >> 31);
    }

    /// Uniform in [0, bound) using Lemire's method. `bound` must be nonzero.
    pub fn lessThan(self: *SplitMix64, bound: u64) u64 {
        std.debug.assert(bound > 0);
        var product = @as(u128, self.next()) * bound;
        var low: u64 = @truncate(product);
        if (low < bound) {
            const threshold = (0 -% bound) % bound;
            while (low < threshold) {
                product = @as(u128, self.next()) * bound;
                low = @truncate(product);
            }
        }
        return @intCast(product >> 64);
    }

    pub fn rangeLessThan(self: *SplitMix64, comptime T: type, bound: T) T {
        return @intCast(self.lessThan(@intCast(bound)));
    }

    pub fn intRangeInclusive(self: *SplitMix64, comptime T: type, min: T, max: T) T {
        std.debug.assert(max >= min);
        const span: u64 = @intCast(max - min);
        if (span == std.math.maxInt(u64)) {
            const U = @Int(.unsigned, @bitSizeOf(T));
            return @bitCast(@as(U, @truncate(self.next())));
        }
        return min + @as(T, @intCast(self.lessThan(span + 1)));
    }

    /// Uniform in [0, 1).
    pub fn float(self: *SplitMix64) f64 {
        return @as(f64, @floatFromInt(self.next() >> 11)) * (1.0 / 9007199254740992.0);
    }

    pub fn float32(self: *SplitMix64) f32 {
        return @floatCast(self.float());
    }

    /// Fill bytes from successive draws. Byte order is the machine's.
    pub fn fill(self: *SplitMix64, buffer: []u8) void {
        var i: usize = 0;
        while (i + 8 <= buffer.len) : (i += 8) {
            const word = self.next();
            @memcpy(buffer[i..][0..8], std.mem.asBytes(&word));
        }
        if (i < buffer.len) {
            const word = self.next();
            const bytes = std.mem.asBytes(&word);
            @memcpy(buffer[i..], bytes[0 .. buffer.len - i]);
        }
    }
};

/// xoshiro256**. Four words of state, fast and high quality.
pub const Xoshiro256 = struct {
    state: [4]u64,

    pub fn init(seed: u64) Xoshiro256 {
        var seeder = SplitMix64.init(seed);
        var state: [4]u64 = undefined;
        for (&state) |*word| word.* = seeder.next();
        return .{ .state = state };
    }

    pub fn next(self: *Xoshiro256) u64 {
        const result = std.math.rotl(u64, self.state[1] *% 5, 7) *% 9;
        const t = self.state[1] << 17;
        self.state[2] ^= self.state[0];
        self.state[3] ^= self.state[1];
        self.state[1] ^= self.state[2];
        self.state[0] ^= self.state[3];
        self.state[2] ^= t;
        self.state[3] = std.math.rotl(u64, self.state[3], 45);
        return result;
    }

    pub fn lessThan(self: *Xoshiro256, bound: u64) u64 {
        std.debug.assert(bound > 0);
        var product = @as(u128, self.next()) * bound;
        var low: u64 = @truncate(product);
        if (low < bound) {
            const threshold = (0 -% bound) % bound;
            while (low < threshold) {
                product = @as(u128, self.next()) * bound;
                low = @truncate(product);
            }
        }
        return @intCast(product >> 64);
    }

    pub fn float(self: *Xoshiro256) f64 {
        return @as(f64, @floatFromInt(self.next() >> 11)) * (1.0 / 9007199254740992.0);
    }
};

test "splitmix is deterministic and bounded" {
    var a = SplitMix64.init(42);
    var b = SplitMix64.init(42);
    var c = SplitMix64.init(43);
    try std.testing.expectEqual(a.next(), b.next());
    try std.testing.expect(a.next() != c.next());

    var gen = SplitMix64.init(7);
    var i: usize = 0;
    while (i < 1000) : (i += 1) {
        const value = gen.lessThan(10);
        try std.testing.expect(value < 10);
        const ranged = gen.intRangeInclusive(i32, -5, 5);
        try std.testing.expect(ranged >= -5 and ranged <= 5);
        const unit = gen.float();
        try std.testing.expect(unit >= 0 and unit < 1);
    }
}

test "xoshiro repeats for equal seeds and fills bytes" {
    var a = Xoshiro256.init(1);
    var b = Xoshiro256.init(1);
    try std.testing.expectEqual(a.next(), b.next());
    var bytes_a: [37]u8 = undefined;
    var bytes_b: [37]u8 = undefined;
    var gen_a = SplitMix64.init(9);
    var gen_b = SplitMix64.init(9);
    gen_a.fill(&bytes_a);
    gen_b.fill(&bytes_b);
    try std.testing.expectEqualSlices(u8, &bytes_a, &bytes_b);
}
