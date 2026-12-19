//! Bezier curves for motion paths and shape outlines.
const std = @import("std");
const vec = @import("vec.zig");
const geo = @import("geometry.zig");

pub const Point = vec.Vec2f;

pub fn quadratic(p0: Point, p1: Point, p2: Point, t: f32) Point {
    const u = 1 - t;
    return p0.scale(u * u)
        .add(p1.scale(2 * u * t))
        .add(p2.scale(t * t));
}

pub fn cubic(p0: Point, p1: Point, p2: Point, p3: Point, t: f32) Point {
    const u = 1 - t;
    return p0.scale(u * u * u)
        .add(p1.scale(3 * u * u * t))
        .add(p2.scale(3 * u * t * t))
        .add(p3.scale(t * t * t));
}

pub fn quadraticDerivative(p0: Point, p1: Point, p2: Point, t: f32) Point {
    const u = 1 - t;
    return p1.sub(p0).scale(2 * u).add(p2.sub(p1).scale(2 * t));
}

pub fn cubicDerivative(p0: Point, p1: Point, p2: Point, p3: Point, t: f32) Point {
    const u = 1 - t;
    return p1.sub(p0).scale(3 * u * u)
        .add(p2.sub(p1).scale(6 * u * t))
        .add(p3.sub(p2).scale(3 * t * t));
}

/// de Casteljau split at `t`. Both halves are exact sub-curves.
pub fn splitCubic(p0: Point, p1: Point, p2: Point, p3: Point, t: f32) struct { left: [4]Point, right: [4]Point } {
    const a = p0.lerp(p1, t);
    const b = p1.lerp(p2, t);
    const c = p2.lerp(p3, t);
    const d = a.lerp(b, t);
    const e = b.lerp(c, t);
    const f = d.lerp(e, t);
    return .{
        .left = .{ p0, a, d, f },
        .right = .{ f, e, c, p3 },
    };
}

fn quadraticRoots(a: f32, b: f32, c: f32, out: *[2]f32) usize {
    if (@abs(a) < 1e-6) {
        if (@abs(b) < 1e-6) return 0;
        out[0] = -c / b;
        return 1;
    }
    const discriminant = b * b - 4 * a * c;
    if (discriminant < 0) return 0;
    const root = @sqrt(discriminant);
    out[0] = (-b + root) / (2 * a);
    out[1] = (-b - root) / (2 * a);
    return 2;
}

/// Tight axis-aligned bounds of a cubic curve.
pub fn cubicBounds(p0: Point, p1: Point, p2: Point, p3: Point) geo.Rect {
    var min = p0.min(p3);
    var max = p0.max(p3);

    const candidates = [_]f32{ p1.x, p2.x, p1.y, p2.y };
    _ = candidates;

    // Per axis: derivative coefficients of 3*(p3 - 3p2 + 3p1 - p0)t^2 + ...
    inline for (.{ .x, .y }) |axis| {
        const v0 = @field(p0, @tagName(axis));
        const v1 = @field(p1, @tagName(axis));
        const v2 = @field(p2, @tagName(axis));
        const v3 = @field(p3, @tagName(axis));
        const a = 3 * (v3 - 3 * v2 + 3 * v1 - v0);
        const b = 6 * (v2 - 2 * v1 + v0);
        const c = 3 * (v1 - v0);
        var roots: [2]f32 = undefined;
        const count = quadraticRoots(a, b, c, &roots);
        var i: usize = 0;
        while (i < count) : (i += 1) {
            const t = roots[i];
            if (t <= 0 or t >= 1) continue;
            const point = cubic(p0, p1, p2, p3, t);
            min = min.min(point);
            max = max.max(point);
        }
    }
    return .{ .origin = min, .size = .{ .width = max.x - min.x, .height = max.y - min.y } };
}

/// Approximate length by sampling chords.
pub fn cubicLength(p0: Point, p1: Point, p2: Point, p3: Point, segments: usize) f32 {
    std.debug.assert(segments > 0);
    var total: f32 = 0;
    var previous = p0;
    var i: usize = 1;
    while (i <= segments) : (i += 1) {
        const point = cubic(p0, p1, p2, p3, @as(f32, @floatFromInt(i)) / @as(f32, @floatFromInt(segments)));
        total += point.distance(previous);
        previous = point;
    }
    return total;
}

test "endpoints and midpoint" {
    const p0 = Point.init(0, 0);
    const p1 = Point.init(10, 20);
    const p2 = Point.init(30, -10);
    const p3 = Point.init(40, 10);
    try std.testing.expect(quadratic(p0, p1, p3, 0).eql(p0));
    try std.testing.expect(quadratic(p0, p1, p3, 1).eql(p3));
    try std.testing.expect(cubic(p0, p1, p2, p3, 0).eql(p0));
    try std.testing.expect(cubic(p0, p1, p2, p3, 1).eql(p3));
    const mid = cubic(p0, p1, p2, p3, 0.5);
    try std.testing.expect(@abs(mid.x - 20) < 1e-4);
}

test "split halves reproduce the original curve" {
    const p0 = Point.init(0, 0);
    const p1 = Point.init(4, 8);
    const p2 = Point.init(12, -4);
    const p3 = Point.init(16, 2);
    const parts = splitCubic(p0, p1, p2, p3, 0.3);
    const left_at = cubic(p0, p1, p2, p3, 0.15);
    const mapped_left = cubic(parts.left[0], parts.left[1], parts.left[2], parts.left[3], 0.5);
    try std.testing.expect(@abs(left_at.x - mapped_left.x) < 1e-4 and @abs(left_at.y - mapped_left.y) < 1e-4);
    const right_at = cubic(p0, p1, p2, p3, 0.65);
    const mapped_right = cubic(parts.right[0], parts.right[1], parts.right[2], parts.right[3], 0.5);
    try std.testing.expect(@abs(right_at.x - mapped_right.x) < 1e-4 and @abs(right_at.y - mapped_right.y) < 1e-4);
}

test "bounds contain sampled points and length is positive" {
    const p0 = Point.init(0, 0);
    const p1 = Point.init(10, 30);
    const p2 = Point.init(30, -30);
    const p3 = Point.init(40, 0);
    const bounds = cubicBounds(p0, p1, p2, p3);
    var i: usize = 0;
    while (i <= 20) : (i += 1) {
        const point = cubic(p0, p1, p2, p3, @as(f32, @floatFromInt(i)) / 20);
        try std.testing.expect(bounds.inset(.{ .top = -1e-3, .right = -1e-3, .bottom = -1e-3, .left = -1e-3 }).contains(point));
    }
    try std.testing.expect(cubicLength(p0, p1, p2, p3, 32) > 40);
}
