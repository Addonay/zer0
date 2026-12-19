//! Two-dimensional vectors used by geometry, layout and input.
const std = @import("std");

pub fn Vec2(comptime T: type) type {
    return struct {
        x: T,
        y: T,

        const Self = @This();

        pub const zero: Self = .{ .x = 0, .y = 0 };

        pub fn init(x: T, y: T) Self {
            return .{ .x = x, .y = y };
        }

        pub fn splat(value: T) Self {
            return .{ .x = value, .y = value };
        }

        pub fn add(a: Self, b: Self) Self {
            return .{ .x = a.x + b.x, .y = a.y + b.y };
        }

        pub fn sub(a: Self, b: Self) Self {
            return .{ .x = a.x - b.x, .y = a.y - b.y };
        }

        pub fn mul(a: Self, b: Self) Self {
            return .{ .x = a.x * b.x, .y = a.y * b.y };
        }

        pub fn scale(v: Self, factor: T) Self {
            return .{ .x = v.x * factor, .y = v.y * factor };
        }

        pub fn neg(v: Self) Self {
            return .{ .x = -v.x, .y = -v.y };
        }

        pub fn dot(a: Self, b: Self) T {
            return a.x * b.x + a.y * b.y;
        }

        pub fn lengthSquared(v: Self) T {
            return v.dot(v);
        }

        /// Only valid for floating-point vectors.
        pub fn length(v: Self) T {
            comptime std.debug.assert(@typeInfo(T) == .float);
            return @sqrt(v.lengthSquared());
        }

        /// Only valid for floating-point vectors.
        pub fn distance(a: Self, b: Self) T {
            return a.sub(b).length();
        }

        /// Returns zero for a zero-length vector instead of NaN.
        pub fn normalize(v: Self) Self {
            const len = v.length();
            if (len == 0) return zero;
            return v.scale(1 / len);
        }

        pub fn lerp(a: Self, b: Self, t: T) Self {
            return .{ .x = a.x + (b.x - a.x) * t, .y = a.y + (b.y - a.y) * t };
        }

        pub fn min(a: Self, b: Self) Self {
            return .{ .x = @min(a.x, b.x), .y = @min(a.y, b.y) };
        }

        pub fn max(a: Self, b: Self) Self {
            return .{ .x = @max(a.x, b.x), .y = @max(a.y, b.y) };
        }

        pub fn clamp(v: Self, lo: Self, hi: Self) Self {
            return v.max(lo).min(hi);
        }

        pub fn abs(v: Self) Self {
            return .{ .x = @abs(v.x), .y = @abs(v.y) };
        }

        pub fn floor(v: Self) Self {
            return .{ .x = @floor(v.x), .y = @floor(v.y) };
        }

        pub fn ceil(v: Self) Self {
            return .{ .x = @ceil(v.x), .y = @ceil(v.y) };
        }

        pub fn round(v: Self) Self {
            return .{ .x = @round(v.x), .y = @round(v.y) };
        }

        pub fn eql(a: Self, b: Self) bool {
            return a.x == b.x and a.y == b.y;
        }

        pub fn isValid(v: Self) bool {
            return std.math.isFinite(v.x) and std.math.isFinite(v.y);
        }

        pub fn cast(v: Self, comptime U: type) Vec2(U) {
            return .{ .x = castScalar(T, U, v.x), .y = castScalar(T, U, v.y) };
        }
    };
}

fn castScalar(comptime From: type, comptime To: type, value: From) To {
    if (From == To) return value;
    return switch (@typeInfo(From)) {
        .int => switch (@typeInfo(To)) {
            .int => @intCast(value),
            .float => @floatFromInt(value),
            else => @compileError("unsupported vector cast"),
        },
        .float => switch (@typeInfo(To)) {
            .int => @intFromFloat(value),
            .float => @floatCast(value),
            else => @compileError("unsupported vector cast"),
        },
        else => @compileError("unsupported vector scalar"),
    };
}

pub const Vec2f = Vec2(f32);
pub const Vec2d = Vec2(f64);
pub const Vec2i = Vec2(i32);
pub const Vec2u = Vec2(u32);

test "vector arithmetic" {
    const a = Vec2f.init(3, 4);
    try std.testing.expectEqual(@as(f32, 5), a.length());
    try std.testing.expect(a.normalize().eql(Vec2f.init(0.6, 0.8)));
    try std.testing.expect(Vec2f.zero.normalize().eql(Vec2f.zero));
    try std.testing.expectEqual(@as(f32, 11), a.dot(Vec2f.init(1, 2)));
    try std.testing.expectEqual(@as(f32, 3), Vec2f.init(1, 5).min(Vec2f.init(2, 3)).y);
    try std.testing.expect(Vec2f.init(0.5, 1.5).round().eql(Vec2f.init(1, 2)));
    try std.testing.expect(!Vec2f.init(std.math.nan(f32), 0).isValid());
}

test "vector casting preserves values" {
    const i = Vec2i.init(-2, 7);
    const f = i.cast(f32);
    try std.testing.expect(f.eql(Vec2f.init(-2, 7)));
    try std.testing.expect(f.cast(i32).eql(i));
    try std.testing.expect(Vec2u.init(1, 2).cast(f64).eql(Vec2d.init(1, 2)));
}
