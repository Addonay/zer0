//! Fixed-point numbers for deterministic layout and animation arithmetic.
const std = @import("std");

/// A binary fixed-point number with `frac_bits` fractional bits stored in
/// `Int`. Operations round toward zero on division and use a double-width
/// intermediate for multiplication.
pub fn Fixed(comptime Int: type, comptime frac_bits: comptime_int) type {
    const info = @typeInfo(Int);
    comptime {
        if (info != .int) @compileError("Fixed needs an integer backing type");
        if (frac_bits <= 0 or frac_bits >= info.int.bits) @compileError("fraction bits must fit inside the backing type");
    }
    const Wide = @Int(info.int.signedness, info.int.bits * 2);
    const Shift = std.math.Log2Int(Int);
    const WideShift = std.math.Log2Int(Wide);

    return struct {
        raw: Int = 0,

        const Self = @This();

        pub const Backing = Int;
        pub const fraction_bits = frac_bits;
        pub const one: Self = .{ .raw = @as(Int, 1) << @as(Shift, @intCast(frac_bits)) };
        pub const zero: Self = .{};
        pub const half: Self = .{ .raw = one.raw >> 1 };

        pub fn fromInt(value: Int) Self {
            return .{ .raw = value * one.raw };
        }

        /// Rounds to the nearest representable value.
        pub fn fromFloat(value: f32) Self {
            const scaled = @as(f64, value) * @as(f64, @floatFromInt(one.raw));
            return .{ .raw = @intFromFloat(@round(scaled)) };
        }

        pub fn toFloat(self: Self) f32 {
            return @as(f32, @floatFromInt(self.raw)) / @as(f32, @floatFromInt(one.raw));
        }

        pub fn add(a: Self, b: Self) Self {
            return .{ .raw = a.raw + b.raw };
        }

        pub fn sub(a: Self, b: Self) Self {
            return .{ .raw = a.raw - b.raw };
        }

        pub fn neg(a: Self) Self {
            return .{ .raw = -a.raw };
        }

        pub fn mul(a: Self, b: Self) Self {
            const wide = @as(Wide, a.raw) * b.raw;
            return .{ .raw = @intCast(wide >> @as(WideShift, @intCast(frac_bits))) };
        }

        pub fn div(a: Self, b: Self) Self {
            std.debug.assert(b.raw != 0);
            const wide = @as(Wide, a.raw) << @as(WideShift, @intCast(frac_bits));
            return .{ .raw = @intCast(@divTrunc(wide, b.raw)) };
        }

        pub fn lerp(a: Self, b: Self, t: Self) Self {
            return a.add(b.sub(a).mul(t));
        }

        pub fn floor(self: Self) Int {
            return @divFloor(self.raw, one.raw);
        }

        /// Nearest integer, halves away from zero.
        pub fn round(self: Self) Int {
            const biased = if (self.raw < 0) self.raw - half.raw else self.raw + half.raw;
            return @divTrunc(biased, one.raw);
        }

        /// Fractional part in [0, 1).
        pub fn fract(self: Self) Self {
            return self.sub(fromInt(self.floor()));
        }

        pub fn min(a: Self, b: Self) Self {
            return if (a.raw <= b.raw) a else b;
        }

        pub fn max(a: Self, b: Self) Self {
            return if (a.raw >= b.raw) a else b;
        }

        pub fn clamp(x: Self, lo: Self, hi: Self) Self {
            return x.max(lo).min(hi);
        }

        pub fn eql(a: Self, b: Self) bool {
            return a.raw == b.raw;
        }

        pub fn lessThan(a: Self, b: Self) bool {
            return a.raw < b.raw;
        }
    };
}

pub const Q16_16 = Fixed(i32, 16);
pub const Q32_32 = Fixed(i64, 32);

test "fixed point arithmetic" {
    const F = Q16_16;
    const a = F.fromFloat(1.5);
    const b = F.fromFloat(2.25);
    try std.testing.expect(@abs(a.add(b).toFloat() - 3.75) < 1e-4);
    try std.testing.expect(@abs(a.mul(b).toFloat() - 3.375) < 1e-4);
    try std.testing.expect(@abs(b.div(a).toFloat() - 1.5) < 1e-4);
    try std.testing.expectEqual(@as(i32, -2), F.fromFloat(-1.75).floor());
    try std.testing.expectEqual(@as(i32, -2), F.fromFloat(-1.5).round());
    try std.testing.expectEqual(@as(i32, 2), F.fromFloat(1.5).round());
    try std.testing.expect(@abs(F.fromFloat(-1.25).fract().toFloat() - 0.75) < 1e-4);
    try std.testing.expectEqual(@as(i32, 3), F.fromInt(3).round());
    try std.testing.expect(F.fromInt(2).lessThan(F.fromInt(3)));
    try std.testing.expect(F.half.add(F.half).eql(F.one));
}

test "wide fixed point keeps precision" {
    const F = Q32_32;
    const value = F.fromFloat(12345.678);
    try std.testing.expect(@abs(value.toFloat() - 12345.678) < 1e-3);
    const squared = value.mul(F.fromInt(2));
    try std.testing.expect(@abs(squared.toFloat() - 24691.356) < 1e-2);
}
