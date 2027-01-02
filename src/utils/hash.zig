//! Small hashing helpers used for keys, fingerprints and hash sets.
const std = @import("std");

pub const default_seed: u64 = 0x9e3779b97f4a7c15;

/// FNV-1a over bytes, 32 bit.
pub fn fnv1a32(bytes: []const u8) u32 {
    var h: u32 = 2166136261;
    for (bytes) |b| {
        h ^= b;
        h *%= 16777619;
    }
    return h;
}

/// FNV-1a over bytes, 64 bit.
pub fn fnv1a64(bytes: []const u8) u64 {
    var h: u64 = 14695981039346656037;
    for (bytes) |b| {
        h ^= b;
        h *%= 1099511628211;
    }
    return h;
}

/// The standard library's seeded byte hash.
pub fn wyhash(data: []const u8, seed: u64) u64 {
    return std.hash.Wyhash.hash(seed, data);
}

/// Order-sensitive mixing of two values.
pub fn combine(seed: u64, value: u64) u64 {
    return mix64(seed ^ mix64(value +% 0x9e3779b97f4a7c15));
}

/// SplitMix64 finalizer. Cheap avalanche for small integers.
pub fn mix64(x: u64) u64 {
    var z = x +% 0x9e3779b97f4a7c15;
    z = (z ^ (z >> 30)) *% 0xbf58476d1ce4e5b9;
    z = (z ^ (z >> 27)) *% 0x94d049bb133111eb;
    return z ^ (z >> 31);
}

/// Hash any integer or enum value into 64 bits.
pub fn int(value: anytype) u64 {
    const T = @TypeOf(value);
    const raw: u64 = switch (@typeInfo(T)) {
        .int => |info| if (info.signedness == .signed)
            @bitCast(@as(i64, value))
        else
            @as(u64, value),
        .comptime_int => @intCast(value),
        .@"enum" => return int(@backingInt(value)),
        else => @compileError("cannot hash " ++ @typeName(T) ++ " as an integer"),
    };
    return mix64(raw);
}

/// A hash map context for keys that are hashes already: they are used as
/// they are, with no second hash.
pub const Premixed = struct {
    pub fn hash(_: Premixed, key: u64) u64 {
        return key;
    }
    pub fn eql(_: Premixed, a: u64, b: u64) bool {
        return a == b;
    }
};

/// Incremental hasher for composite keys.
pub const Hasher = struct {
    state: u64,

    pub fn init(seed: u64) Hasher {
        return .{ .state = seed };
    }

    pub fn write(self: *Hasher, data: []const u8) void {
        self.state = combine(self.state, std.hash.Wyhash.hash(self.state, data));
    }

    pub fn writeInt(self: *Hasher, value: anytype) void {
        self.state = combine(self.state, int(value));
    }

    pub fn final(self: Hasher) u64 {
        return mix64(self.state);
    }
};

test "known FNV-1a vectors" {
    try std.testing.expectEqual(@as(u32, 0x811c9dc5), fnv1a32(""));
    try std.testing.expectEqual(@as(u64, 0xcbf29ce484222325), fnv1a64(""));
    try std.testing.expectEqual(@as(u64, 0xaf63dc4c8601ec8c), fnv1a64("a"));
    try std.testing.expectEqual(@as(u32, 0xe40c292c), fnv1a32("a"));
}

test "combine is order sensitive and int hashing is stable" {
    try std.testing.expect(combine(1, 2) != combine(2, 1));
    try std.testing.expectEqual(int(@as(u32, 7)), int(@as(u64, 7)));
    try std.testing.expectEqual(int(@as(i32, -1)), int(@as(i64, -1)));
    const E = enum(u8) { a = 1, b = 2 };
    try std.testing.expectEqual(int(@as(u8, 2)), int(E.b));
}

test "incremental hasher tracks writes" {
    var a = Hasher.init(default_seed);
    a.write("hello");
    a.writeInt(42);
    var b = Hasher.init(default_seed);
    b.write("hello");
    b.writeInt(42);
    var c = Hasher.init(default_seed);
    c.write("hello");
    c.writeInt(43);
    try std.testing.expectEqual(a.final(), b.final());
    try std.testing.expect(a.final() != c.final());
}
