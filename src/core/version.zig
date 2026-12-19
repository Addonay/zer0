//! Monotonic versions and generations for invalidation and handle safety.
const std = @import("std");

/// A monotonic revision that never returns to zero after wrapping.
pub const Version = struct {
    value: u64 = 0,

    pub fn current(self: Version) u64 {
        return self.value;
    }

    pub fn bump(self: *Version) u64 {
        self.value +%= 1;
        if (self.value == 0) self.value = 1;
        return self.value;
    }

    pub fn isNewerThan(self: Version, other: Version) bool {
        return self.value > other.value;
    }

    pub fn eql(a: Version, b: Version) bool {
        return a.value == b.value;
    }
};

/// A slot generation. A generation at `retired` is never reused.
pub const Generation = struct {
    value: u32 = 1,

    pub const retired = std.math.maxInt(u32);

    pub fn bump(self: *Generation) u32 {
        if (self.value == retired) return retired;
        self.value += 1;
        return self.value;
    }

    pub fn isRetired(self: Generation) bool {
        return self.value == retired;
    }
};

/// A version paired with the generation of the owner that produced it.
/// Stale owners cannot be confused with newer ones even after a version wrap.
pub const Stamp = struct {
    version: u64 = 0,
    generation: u32 = 1,

    pub fn eql(a: Stamp, b: Stamp) bool {
        return a.version == b.version and a.generation == b.generation;
    }

    pub fn isNewerThan(self: Stamp, other: Stamp) bool {
        if (self.generation != other.generation) return self.generation > other.generation;
        return self.version > other.version;
    }

    pub fn bump(self: *Stamp) void {
        self.version +%= 1;
        if (self.version == 0) self.version = 1;
    }
};

test "versions wrap without becoming zero" {
    var v: Version = .{ .value = std.math.maxInt(u64) };
    try std.testing.expectEqual(@as(u64, 1), v.bump());
    try std.testing.expect(v.isNewerThan(.{ .value = 0 }));
    var g: Generation = .{ .value = std.math.maxInt(u32) - 1 };
    try std.testing.expectEqual(std.math.maxInt(u32), g.bump());
    try std.testing.expect(g.isRetired());
    try std.testing.expectEqual(std.math.maxInt(u32), g.bump());
}

test "stamps compare generation before version" {
    const old_owner: Stamp = .{ .version = 100, .generation = 1 };
    const new_owner: Stamp = .{ .version = 1, .generation = 2 };
    try std.testing.expect(new_owner.isNewerThan(old_owner));
    try std.testing.expect(!old_owner.isNewerThan(new_owner));
    var s: Stamp = .{};
    s.bump();
    try std.testing.expectEqual(@as(u64, 1), s.version);
}
