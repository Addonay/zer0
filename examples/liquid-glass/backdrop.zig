//! The picture behind the glass: folded ribbons of dark metal in a studio,
//! worked out point by point.
const std = @import("std");
const fx = @import("../shaders/effects.zig");

const Vec3 = fx.Vec3;
const splat3 = fx.splat3;

/// Soft enough to be shown at twice its size.
pub const width = 520;
pub const height = 380;

pub const Pixels = [width * height * 4]u8;

pub fn paint(pixels: *Pixels) void {
    for (0..height) |y| for (0..width) |x| {
        const u = (@as(f32, @floatFromInt(x)) + 0.5) / width;
        const v = (@as(f32, @floatFromInt(y)) + 0.5) / height;
        // A little noise keeps the dark from showing steps.
        const grain = (fx.hash(.{ u * 917, v * 613 }) - 0.5) / 128;
        const color: [3]f32 = colorAt(u, v) + splat3(grain);
        const pixel = pixels[(y * width + x) * 4 ..][0..4];
        for (pixel[0..3], 0..) |*part, i| {
            part.* = @intFromFloat(@round(fx.clamp(color[i], 0, 1) * 255));
        }
        pixel[3] = 255;
    };
}

/// A band that is round like a bent sheet, and throws a shadow.
const Ribbon = struct {
    /// Half of its width, where the picture is 1 wide.
    half: f32,
    /// The side that the light is on: 1 or -1.
    lit: f32,
    /// How bright its edge and its middle are.
    edge: f32,
    middle: f32,
    shadow: f32 = 0.7,

    /// Over `below`, at a distance from the line in its middle.
    fn over(self: Ribbon, below: Vec3, distance: f32) Vec3 {
        const outside = @abs(distance) - self.half;
        const side: f32 = if (distance * self.lit < 0) 1 else 0.45;
        const dark = @exp(-@max(0, outside) / 0.09) * self.shadow * side;
        const t = fx.clamp(distance / self.half * self.lit, -1, 1);
        const round = @sqrt(@max(0, 1 - 0.72 * t * t));
        const ridge = 0.58 * bump(3.6 * (t - 0.72)) + 0.48 * bump(11 * (t - 0.96)) +
            0.14 * bump(9 * (t + 0.92));
        const shade = 0.02 + self.edge * ridge +
            self.middle * round * (0.28 + 0.72 * fx.smoothstep(-0.75, 0.92, t));
        const metal = fx.vec3(0.985, 0.995, 1.015) * splat3(shade);
        const inside = 1 - fx.smoothstep(-0.0045, 0.0045, outside);
        return fx.mix3(below * splat3(1 - dark), metal, inside);
    }

    fn bump(x: f32) f32 {
        return @exp(-x * x);
    }
};

fn colorAt(u: f32, v: f32) Vec3 {
    const low = fx.vec3(0.020, 0.022, 0.026);
    const high = fx.vec3(0.044, 0.047, 0.053);
    var color = fx.mix3(low, high, 0.65 * fx.smoothstep(0.95, 0.05, v));

    // Fins at the far right.
    color = (Ribbon{ .half = 0.082, .lit = -1, .edge = 0.22, .middle = 0.09 })
        .over(color, u - 0.94 + 0.09 * @sin(v * 2.5 - 0.2));
    color = (Ribbon{ .half = 0.068, .lit = -1, .edge = 0.48, .middle = 0.15 })
        .over(color, u - 0.86 + 0.08 * @sin(v * 2.7 + 0.3));

    // A dull sweep at the upper left.
    color = (Ribbon{ .half = 0.14, .lit = 1, .edge = 0.2, .middle = 0.08 })
        .over(color, v - 0.16 - 0.22 * @sin((u - 0.06) * 2.4) + 0.11 * u);

    // The silver crest at the top.
    const crest = fx.smoothstep(0.1, 0.34, u) * fx.smoothstep(1.06, 0.84, u);
    color = (Ribbon{
        .half = 0.108,
        .lit = -1,
        .edge = 0.9 * crest + 0.12,
        .middle = 0.24 * crest + 0.04,
    }).over(color, v + 0.09 - 0.42 * u * u - 0.04 * u);

    // The bright one from corner to corner.
    const span = fx.smoothstep(0.22, 0.44, u) * fx.smoothstep(0.92, 0.7, u);
    color = (Ribbon{
        .half = 0.084,
        .lit = -1,
        .edge = 0.88 * span + 0.06,
        .middle = 0.28 * span + 0.04,
    }).over(color, v - 0.68 + 0.74 * (u - 0.54) + 0.09 * @sin(4 * (u - 0.54) + 0.25));

    // The lip that curves below.
    const arc = fx.smoothstep(0.34, 0.66, v) * fx.smoothstep(0.76, 0.46, u);
    color = (Ribbon{
        .half = 0.072,
        .lit = 1,
        .edge = 0.88 * arc + 0.08,
        .middle = 0.26 * arc + 0.04,
    }).over(color, fx.length2(.{ u - 0.46, (v - 0.25) * 1.18 }) - 0.62);

    // Dark curls in two corners, in front of it all.
    color = (Ribbon{ .half = 0.16, .lit = 1, .edge = 0.15, .middle = 0.04 })
        .over(color, 0.82 * u + 0.62 * v - 0.24);
    color = (Ribbon{ .half = 0.15, .lit = -1, .edge = 0.13, .middle = 0.04 })
        .over(color, 0.75 * (1 - u) + 0.85 * (1 - v) - 0.22);

    const corner = fx.squared(u - 0.5) + fx.squared(v - 0.5);
    return color * splat3(1 - 0.36 * corner);
}
