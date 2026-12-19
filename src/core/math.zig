//! Scalar math for layout, motion and rendering.
const std = @import("std");

pub const pi: f64 = std.math.pi;
pub const tau: f64 = std.math.tau;

pub fn sq(x: anytype) @TypeOf(x * x) {
    return x * x;
}

/// Clamp to [0, 1].
pub fn saturate(x: anytype) @TypeOf(x) {
    return std.math.clamp(x, 0, 1);
}

pub fn lerp(a: anytype, b: @TypeOf(a), t: @TypeOf(a)) @TypeOf(a) {
    return a + (b - a) * t;
}

pub fn invLerp(a: anytype, b: @TypeOf(a), value: @TypeOf(a)) @TypeOf(a) {
    if (a == b) return 0;
    return (value - a) / (b - a);
}

pub fn remap(in_min: f32, in_max: f32, out_min: f32, out_max: f32, value: f32) f32 {
    return out_min + (out_max - out_min) * invLerp(in_min, in_max, value);
}

pub fn remapClamped(in_min: f32, in_max: f32, out_min: f32, out_max: f32, value: f32) f32 {
    return out_min + (out_max - out_min) * saturate(invLerp(in_min, in_max, value));
}

pub fn smoothstep(edge0: f32, edge1: f32, x: f32) f32 {
    if (edge0 == edge1) return if (x < edge0) 0 else 1;
    const t = saturate((x - edge0) / (edge1 - edge0));
    return t * t * (3 - 2 * t);
}

pub fn smootherstep(edge0: f32, edge1: f32, x: f32) f32 {
    if (edge0 == edge1) return if (x < edge0) 0 else 1;
    const t = saturate((x - edge0) / (edge1 - edge0));
    return t * t * t * (t * (t * 6 - 15) + 10);
}

/// Frame-rate independent exponential approach. `rate` is a decay constant
/// in inverse seconds, not a per-frame fraction.
pub fn expDecay(current: f32, target: f32, rate: f32, dt: f32) f32 {
    return target + (current - target) * @exp(-rate * dt);
}

/// Move at most `max_delta` towards `target`. Signed integers and floats only.
pub fn approach(current: anytype, target: @TypeOf(current), max_delta: @TypeOf(current)) @TypeOf(current) {
    const T = @TypeOf(current);
    comptime {
        const info = @typeInfo(T);
        if (info == .int and info.int.signedness == .unsigned) @compileError("approach needs a signed or float type");
    }
    const delta = target - current;
    if (@abs(delta) <= max_delta) return target;
    return current + (if (delta < 0) -max_delta else max_delta);
}

/// Euclidean remainder with a nonnegative result for a positive modulus.
pub fn wrap(value: anytype, modulus: @TypeOf(value)) @TypeOf(value) {
    if (modulus == 0) return 0;
    return @mod(value, modulus);
}

/// Triangle wave in [0, length] with period 2 * length.
pub fn pingPong(value: anytype, length: @TypeOf(value)) @TypeOf(value) {
    if (length == 0) return 0;
    const t = wrap(value, length * 2);
    return if (t < length) t else length * 2 - t;
}

pub fn fract(x: f32) f32 {
    return x - @floor(x);
}

pub fn sign(x: anytype) @TypeOf(x) {
    const T = @TypeOf(x);
    if (@typeInfo(T) == .int and @typeInfo(T).int.signedness == .unsigned) {
        return if (x == 0) 0 else 1;
    }
    return if (x > 0) 1 else if (x < 0) -1 else 0;
}

/// Round half to even, the tie rule recommended for layout.
pub fn roundEven(x: f32) f32 {
    const lower = @floor(x);
    const frac = x - lower;
    if (frac < 0.5) return lower;
    if (frac > 0.5) return lower + 1;
    return if (@mod(lower, 2) == 0) lower else lower + 1;
}

/// Nearest multiple of `step`. For integers this truncates towards zero.
pub fn snap(value: anytype, step: @TypeOf(value)) @TypeOf(value) {
    if (step == 0) return value;
    if (@typeInfo(@TypeOf(value)) == .float) return @round(value / step) * step;
    return @divTrunc(value, step) * step;
}

pub fn pow2Ceil(n: usize) usize {
    if (n <= 1) return 1;
    return std.math.ceilPowerOfTwoAssert(usize, n);
}

pub fn degToRad(degrees: f32) f32 {
    return degrees * @as(f32, @floatCast(pi / 180));
}

pub fn radToDeg(radians: f32) f32 {
    return radians * @as(f32, @floatCast(180 / pi));
}

/// Normalize an angle to [-pi, pi).
pub fn wrapPi(radians: f32) f32 {
    const two_pi: f32 = @floatCast(tau);
    const half_pi: f32 = @floatCast(pi);
    var angle = @mod(radians + half_pi, two_pi);
    if (angle < 0) angle += two_pi;
    return angle - half_pi;
}

pub fn approxEqAbs(a: f32, b: f32, tolerance: f32) bool {
    return std.math.approxEqAbs(f32, a, b, tolerance);
}

pub fn approxEqRel(a: f32, b: f32, tolerance: f32) bool {
    return std.math.approxEqRel(f32, a, b, tolerance);
}

fn orderedBits(x: f32) i64 {
    const bits: i32 = @bitCast(x);
    return if (bits < 0) @as(i64, std.math.minInt(i32)) - bits else bits;
}

/// Compare floats by distance in representable values.
pub fn approxEqUlps(a: f32, b: f32, max_ulps: u32) bool {
    if (std.math.isNan(a) or std.math.isNan(b)) return false;
    if (a == b) return true;
    const diff = @abs(orderedBits(a) - orderedBits(b));
    return diff <= max_ulps;
}

pub fn nextUp(x: f32) f32 {
    return std.math.nextAfter(f32, x, std.math.inf(f32));
}

pub fn nextDown(x: f32) f32 {
    return std.math.nextAfter(f32, x, -std.math.inf(f32));
}

test "interpolation and easing endpoints" {
    try std.testing.expectEqual(@as(f32, 5), lerp(@as(f32, 0), 10, 0.5));
    try std.testing.expectEqual(@as(f32, 0.25), invLerp(@as(f32, 0), 10, 2.5));
    try std.testing.expectEqual(@as(f32, 0), invLerp(@as(f32, 3), 3, 7));
    try std.testing.expectEqual(@as(f32, 0), smoothstep(0, 1, -1));
    try std.testing.expectEqual(@as(f32, 1), smoothstep(0, 1, 2));
    try std.testing.expectEqual(@as(f32, 0.5), smoothstep(0, 1, 0.5));
    try std.testing.expectEqual(@as(f32, 0.5), smootherstep(0, 1, 0.5));
    try std.testing.expect(@abs(remap(0, 10, 100, 200, 5) - 150) < 1e-6);
}

test "wrapping and ping pong handle negatives" {
    try std.testing.expectEqual(@as(i32, 1), wrap(@as(i32, -5), 3));
    try std.testing.expectEqual(@as(i32, 2), wrap(@as(i32, 5), 3));
    try std.testing.expectEqual(@as(f32, 0.5), wrap(@as(f32, -1.5), 2));
    try std.testing.expectEqual(@as(f32, 2), pingPong(@as(f32, 2), 4));
    try std.testing.expectEqual(@as(f32, 2), pingPong(@as(f32, 6), 4));
    try std.testing.expectEqual(@as(f32, 0), pingPong(@as(f32, 0), 4));
    try std.testing.expectEqual(@as(f32, 4), pingPong(@as(f32, 4), 4));
    try std.testing.expectEqual(@as(f32, 0), pingPong(@as(f32, 8), 4));
}

test "approach never overshoots" {
    try std.testing.expectEqual(@as(f32, 1), approach(@as(f32, 0.8), 1, 0.5));
    try std.testing.expect(@abs(approach(@as(f32, 0.8), 1, 0.1) - 0.9) < 1e-6);
    try std.testing.expectEqual(@as(i32, 2), approach(@as(i32, 4), -1, 2));
    try std.testing.expectEqual(@as(i32, -1), approach(@as(i32, -3), -1, 2));
}

test "rounding and snapping" {
    try std.testing.expectEqual(@as(f32, 2), roundEven(1.5));
    try std.testing.expectEqual(@as(f32, 2), roundEven(2.5));
    try std.testing.expectEqual(@as(f32, -2), roundEven(-1.5));
    try std.testing.expectEqual(@as(f32, -2), roundEven(-2.5));
    try std.testing.expectEqual(@as(f32, 0.75), fract(1.75));
    try std.testing.expectEqual(@as(f32, 10), snap(@as(f32, 12), 5));
    try std.testing.expectEqual(@as(i32, 15), snap(@as(i32, 17), 5));
    try std.testing.expectEqual(@as(usize, 16), pow2Ceil(9));
    try std.testing.expectEqual(@as(usize, 1), pow2Ceil(0));
}

test "exponential decay is stable across step sizes" {
    const a = expDecay(1, 0, 10, 0.1);
    var b: f32 = 1;
    var i: usize = 0;
    while (i < 10) : (i += 1) b = expDecay(b, 0, 10, 0.01);
    try std.testing.expect(@abs(a - b) < 1e-4);
}

test "ulp comparison separates nearby floats" {
    try std.testing.expect(approxEqUlps(1.0, 1.0 + std.math.floatEps(f32), 2));
    try std.testing.expect(!approxEqUlps(1.0, 2.0, 2));
    try std.testing.expect(!approxEqUlps(std.math.nan(f32), std.math.nan(f32), 2));
    try std.testing.expect(approxEqUlps(0.0, -0.0, 1));
    try std.testing.expectEqual(@as(f32, 1), nextDown(nextUp(1)));
    try std.testing.expect(@abs(wrapPi(@as(f32, @floatCast(tau)))) < 1e-5);
}
