//! Easing curves for motion. All functions map [0, 1] to [0, 1] (some
//! overshoot by design) and are pure.
const std = @import("std");

pub fn linear(t: f32) f32 {
    return t;
}

pub fn quadIn(t: f32) f32 {
    return t * t;
}

pub fn quadOut(t: f32) f32 {
    const u = 1 - t;
    return 1 - u * u;
}

pub fn quadInOut(t: f32) f32 {
    return if (t < 0.5) 2 * t * t else 1 - 2 * (1 - t) * (1 - t);
}

pub fn cubicIn(t: f32) f32 {
    return t * t * t;
}

pub fn cubicOut(t: f32) f32 {
    const u = 1 - t;
    return 1 - u * u * u;
}

pub fn cubicInOut(t: f32) f32 {
    return if (t < 0.5) 4 * t * t * t else 1 - 4 * (1 - t) * (1 - t) * (1 - t);
}

pub fn quartIn(t: f32) f32 {
    return t * t * t * t;
}

pub fn quartOut(t: f32) f32 {
    const u = 1 - t;
    return 1 - u * u * u * u;
}

pub fn quintIn(t: f32) f32 {
    return t * t * t * t * t;
}

pub fn quintOut(t: f32) f32 {
    const u = 1 - t;
    return 1 - u * u * u * u * u;
}

pub fn sineIn(t: f32) f32 {
    return 1 - @cos(t * std.math.pi / 2);
}

pub fn sineOut(t: f32) f32 {
    return @sin(t * std.math.pi / 2);
}

pub fn sineInOut(t: f32) f32 {
    return -(@cos(std.math.pi * t) - 1) / 2;
}

pub fn expoIn(t: f32) f32 {
    if (t == 0) return 0;
    return std.math.pow(f32, 2, 10 * (t - 1));
}

pub fn expoOut(t: f32) f32 {
    if (t == 1) return 1;
    return 1 - std.math.pow(f32, 2, -10 * t);
}

pub fn circIn(t: f32) f32 {
    return 1 - @sqrt(1 - t * t);
}

pub fn circOut(t: f32) f32 {
    const u = 1 - t;
    return @sqrt(1 - u * u);
}

pub fn backIn(t: f32) f32 {
    const c = 1.70158;
    return t * t * ((c + 1) * t - c);
}

pub fn backOut(t: f32) f32 {
    const c = 1.70158;
    const u = t - 1;
    return 1 + (c + 1) * u * u * u + c * u * u;
}

pub fn elasticOut(t: f32) f32 {
    if (t == 0 or t == 1) return t;
    const c: f32 = @floatCast(2.0 * std.math.pi / 3.0);
    return std.math.pow(f32, 2, -10 * t) * @sin((t * 10 - 0.75) * c) + 1;
}

pub fn bounceOut(t: f32) f32 {
    const n: f32 = 7.5625;
    const d: f32 = 2.75;
    if (t < 1 / d) return n * t * t;
    if (t < 2 / d) {
        const u = t - 1.5 / d;
        return n * u * u + 0.75;
    }
    if (t < 2.5 / d) {
        const u = t - 2.25 / d;
        return n * u * u + 0.9375;
    }
    const u = t - 2.625 / d;
    return n * u * u + 0.984375;
}

/// A CSS-style cubic Bezier with endpoints (0,0) and (1,1).
pub const CubicBezier = struct {
    x1: f32,
    y1: f32,
    x2: f32,
    y2: f32,

    pub fn init(x1: f32, y1: f32, x2: f32, y2: f32) CubicBezier {
        return .{ .x1 = x1, .y1 = y1, .x2 = x2, .y2 = y2 };
    }

    pub const standard: CubicBezier = .{ .x1 = 0.25, .y1 = 0.1, .x2 = 0.25, .y2 = 1 };
    pub const decelerate: CubicBezier = .{ .x1 = 0, .y1 = 0, .x2 = 0.2, .y2 = 1 };
    pub const accelerate: CubicBezier = .{ .x1 = 0.4, .y1 = 0, .x2 = 1, .y2 = 1 };
    pub const emphatic: CubicBezier = .{ .x1 = 0.2, .y1 = 0, .x2 = 0, .y2 = 1 };

    fn coordinate(a1: f32, a2: f32, u: f32) f32 {
        const v = 1 - u;
        return 3 * v * v * u * a1 + 3 * v * u * u * a2 + u * u * u;
    }

    fn derivative(a1: f32, a2: f32, u: f32) f32 {
        const v = 1 - u;
        return 3 * v * v * a1 + 6 * v * u * (a2 - a1) + 3 * u * u * (1 - a2);
    }

    /// Evaluate at horizontal progress `x`.
    pub fn sample(self: CubicBezier, x: f32) f32 {
        const target = std.math.clamp(x, 0, 1);
        var u = target;
        var i: usize = 0;
        while (i < 8) : (i += 1) {
            const delta = coordinate(self.x1, self.x2, u) - target;
            if (@abs(delta) < 1e-6) return coordinate(self.y1, self.y2, u);
            const slope = derivative(self.x1, self.x2, u);
            if (@abs(slope) < 1e-6) break;
            u = std.math.clamp(u - delta / slope, 0, 1);
        }
        var lo: f32 = 0;
        var hi: f32 = 1;
        u = std.math.clamp(u, 0, 1);
        i = 0;
        while (i < 24) : (i += 1) {
            const x_at = coordinate(self.x1, self.x2, u);
            if (@abs(x_at - target) < 1e-6) break;
            if (x_at < target) lo = u else hi = u;
            u = (lo + hi) / 2;
        }
        return coordinate(self.y1, self.y2, u);
    }
};

test "easing endpoints" {
    const functions = [_]*const fn (f32) f32{
        linear,    quadIn,   quadOut, quadInOut, cubicIn, cubicOut, cubicInOut,
        quartIn,   quartOut, quintIn, quintOut,  sineIn,  sineOut,  sineInOut,
        expoIn,    expoOut,  circIn,  circOut,   backIn,  backOut,  elasticOut,
        bounceOut,
    };
    for (functions) |function| {
        try std.testing.expect(@abs(function(0)) < 1e-5);
        try std.testing.expect(@abs(function(1) - 1) < 1e-5);
    }
}

test "bezier easing matches endpoints and midpoints" {
    const curve = CubicBezier.init(0.25, 0.1, 0.25, 1);
    try std.testing.expect(@abs(curve.sample(0)) < 1e-5);
    try std.testing.expect(@abs(curve.sample(1) - 1) < 1e-5);
    var previous: f32 = -1;
    var x: f32 = 0;
    while (x <= 1) : (x += 0.05) {
        const y = curve.sample(x);
        try std.testing.expect(y >= previous - 1e-4);
        previous = y;
    }
    try std.testing.expect(@abs(CubicBezier.standard.sample(0.5) - 0.5) < 0.35);
}
