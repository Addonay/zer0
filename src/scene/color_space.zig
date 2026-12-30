//! Color space conversions, premultiplied alpha math, Porter-Duff/CSS blend
//! modes, SDR tone mapping, and deterministic low-contrast dithering
//! (spec/15-rendering.md, spec/45-render-plan.md).
const std = @import("std");

pub const Encoding = enum(u8) {
    srgb,
    linear,
    display_p3,
    hdr_linear_extended,
};

/// Linear premultiplied RGBA working color.
pub const LinearPremul = struct {
    r: f32 = 0,
    g: f32 = 0,
    b: f32 = 0,
    a: f32 = 0,

    pub const transparent: LinearPremul = .{ .r = 0, .g = 0, .b = 0, .a = 0 };
    pub const black_opaque: LinearPremul = .{ .r = 0, .g = 0, .b = 0, .a = 1 };
    pub const white_opaque: LinearPremul = .{ .r = 1, .g = 1, .b = 1, .a = 1 };

    pub fn fromSrgbHex(rgb_hex: u32, alpha: f32) LinearPremul {
        const sr: f32 = @as(f32, @floatFromInt((rgb_hex >> 16) & 0xff)) / 255.0;
        const sg: f32 = @as(f32, @floatFromInt((rgb_hex >> 8) & 0xff)) / 255.0;
        const sb: f32 = @as(f32, @floatFromInt(rgb_hex & 0xff)) / 255.0;
        return fromSrgb(sr, sg, sb, alpha);
    }

    pub fn fromSrgb(sr: f32, sg: f32, sb: f32, a: f32) LinearPremul {
        const ca = std.math.clamp(a, 0.0, 1.0);
        return .{
            .r = srgbToLinear(sr) * ca,
            .g = srgbToLinear(sg) * ca,
            .b = srgbToLinear(sb) * ca,
            .a = ca,
        };
    }

    pub fn fromLinearStraight(r: f32, g: f32, b: f32, a: f32) LinearPremul {
        const ca = std.math.clamp(a, 0.0, 1.0);
        return .{ .r = r * ca, .g = g * ca, .b = b * ca, .a = ca };
    }

    pub fn scaleAlpha(self: LinearPremul, factor: f32) LinearPremul {
        const f = std.math.clamp(factor, 0.0, 1.0);
        return .{ .r = self.r * f, .g = self.g * f, .b = self.b * f, .a = self.a * f };
    }

    /// Guarded unpremultiplication returning transparent black at zero alpha.
    pub fn toStraight(self: LinearPremul) [4]f32 {
        if (self.a <= 1e-6) return .{ 0, 0, 0, 0 };
        const inv = 1.0 / self.a;
        return .{ self.r * inv, self.g * inv, self.b * inv, self.a };
    }

    /// Encode once at the surface boundary from linear premultiplied to sRGB straight.
    pub fn toSrgbStraight(self: LinearPremul) [4]f32 {
        const st = self.toStraight();
        return .{ linearToSrgb(st[0]), linearToSrgb(st[1]), linearToSrgb(st[2]), st[3] };
    }

    /// Convert to 8-bit sRGB with optional deterministic triangular dither.
    pub fn toSrgbBytesDithered(self: LinearPremul, x: u32, y: u32, seed: u32) [4]u8 {
        const s = self.toSrgbStraight();
        const d = if (seed == 0) 0.0 else ditherNoise(x, y, seed) / 255.0;
        return .{
            quantizeU8(s[0] + d),
            quantizeU8(s[1] + d),
            quantizeU8(s[2] + d),
            quantizeU8(s[3]),
        };
    }

    /// ACES-lite filmic tone-map down to SDR `[0, 1]` relative to `reference_white`.
    pub fn toneMapSdr(self: LinearPremul, reference_white: f32) LinearPremul {
        const rw = @max(reference_white, 1e-4);
        const st = self.toStraight();
        return fromLinearStraight(
            reinhard(st[0] / rw),
            reinhard(st[1] / rw),
            reinhard(st[2] / rw),
            st[3],
        );
    }
};

fn reinhard(v: f32) f32 {
    const x = @max(0.0, v);
    return x / (1.0 + x);
}

fn quantizeU8(v: f32) u8 {
    return @intFromFloat(@round(std.math.clamp(v, 0.0, 1.0) * 255.0));
}

fn ditherNoise(x: u32, y: u32, seed: u32) f32 {
    var h: u32 = x *% 374761393 +% y *% 668265263 +% seed *% 2246822519;
    h = (h ^ (h >> 13)) *% 1274126177;
    h = h ^ (h >> 16);
    const n1 = @as(f32, @floatFromInt(h & 0xffff)) / 65535.0;
    const n2 = @as(f32, @floatFromInt((h >> 16) & 0xffff)) / 65535.0;
    return (n1 + n2 - 1.0) * 0.5;
}

/// The last results of a conversion. A page has a few dozen colours, converted
/// for every node in every frame, and `pow` is slow. The answers are the ones
/// `convert` gives.
fn Memo(comptime convert: fn (f32) f32) type {
    return struct {
        const Entry = struct { key: u32, value: f32 };
        const zero: Entry = .{ .key = 0, .value = convert(0) };
        threadlocal var entries: [256]Entry = @splat(zero);

        fn get(c: f32) f32 {
            if (@inComptime()) return convert(c);
            const key: u32 = @bitCast(c);
            const e = &entries[(key *% 0x9E3779B1) >> 24];
            if (e.key != key) e.* = .{ .key = key, .value = convert(c) };
            return e.value;
        }
    };
}

pub fn srgbToLinear(c: f32) f32 {
    return Memo(srgbToLinearExact).get(c);
}

pub fn linearToSrgb(c: f32) f32 {
    return Memo(linearToSrgbExact).get(c);
}

fn srgbToLinearExact(c: f32) f32 {
    const x = std.math.clamp(c, 0.0, 1.0);
    if (x <= 0.04045) return x / 12.92;
    return std.math.pow(f32, (x + 0.055) / 1.055, 2.4);
}

fn linearToSrgbExact(c: f32) f32 {
    const x = std.math.clamp(c, 0.0, 1.0);
    if (x <= 0.0031308) return x * 12.92;
    return 1.055 * std.math.pow(f32, x, 1.0 / 2.4) - 0.055;
}

test "remembered conversions are the exact ones" {
    for (0..3) |_| for (0..2000) |i| {
        const c = @as(f32, @floatFromInt(i)) / 1500.0 - 0.1;
        try std.testing.expectEqual(srgbToLinearExact(c), srgbToLinear(c));
        try std.testing.expectEqual(linearToSrgbExact(c), linearToSrgb(c));
    };
}

pub const BlendMode = enum(u8) {
    source_over,
    source_in,
    source_atop,
    destination_in,
    plus_lighter,
    multiply,
    screen,
    overlay,
    darken,
    lighten,

    /// Whether this blend mode requires sampling the existing destination as a texture.
    pub fn readsBackdrop(self: BlendMode) bool {
        return switch (self) {
            .multiply, .screen, .overlay, .darken, .lighten => true,
            else => false,
        };
    }

    pub fn isPorterDuffAttachment(self: BlendMode) bool {
        return !self.readsBackdrop();
    }
};

/// Exact premultiplied W3C Compositing Level 1 blend evaluation.
pub fn blend(mode: BlendMode, src: LinearPremul, dst: LinearPremul) LinearPremul {
    return switch (mode) {
        .source_over => .{
            .r = src.r + dst.r * (1.0 - src.a),
            .g = src.g + dst.g * (1.0 - src.a),
            .b = src.b + dst.b * (1.0 - src.a),
            .a = src.a + dst.a * (1.0 - src.a),
        },
        .source_in => .{
            .r = src.r * dst.a,
            .g = src.g * dst.a,
            .b = src.b * dst.a,
            .a = src.a * dst.a,
        },
        .source_atop => .{
            .r = src.r * dst.a + dst.r * (1.0 - src.a),
            .g = src.g * dst.a + dst.g * (1.0 - src.a),
            .b = src.b * dst.a + dst.b * (1.0 - src.a),
            .a = dst.a,
        },
        .destination_in => .{
            .r = dst.r * src.a,
            .g = dst.g * src.a,
            .b = dst.b * src.a,
            .a = dst.a * src.a,
        },
        .plus_lighter => .{
            .r = @min(1.0, src.r + dst.r),
            .g = @min(1.0, src.g + dst.g),
            .b = @min(1.0, src.b + dst.b),
            .a = @min(1.0, src.a + dst.a),
        },
        .multiply, .screen, .overlay, .darken, .lighten => blk: {
            const ss = src.toStraight();
            const ds = dst.toStraight();
            const cr = blendChannel(mode, ss[0], ds[0]);
            const cg = blendChannel(mode, ss[1], ds[1]);
            const cb = blendChannel(mode, ss[2], ds[2]);
            const out_a = src.a + dst.a * (1.0 - src.a);
            break :blk .{
                .r = src.r * (1.0 - dst.a) + dst.r * (1.0 - src.a) + src.a * dst.a * cr,
                .g = src.g * (1.0 - dst.a) + dst.g * (1.0 - src.a) + src.a * dst.a * cg,
                .b = src.b * (1.0 - dst.a) + dst.b * (1.0 - src.a) + src.a * dst.a * cb,
                .a = out_a,
            };
        },
    };
}

fn blendChannel(mode: BlendMode, cs: f32, cd: f32) f32 {
    return switch (mode) {
        .multiply => cs * cd,
        .screen => cs + cd - cs * cd,
        .darken => @min(cs, cd),
        .lighten => @max(cs, cd),
        .overlay => if (cd <= 0.5) 2.0 * cs * cd else 1.0 - 2.0 * (1.0 - cs) * (1.0 - cd),
        else => cs,
    };
}

test "color space round-trips sRGB, guards zero-alpha unpremul, and blends source-over correctly" {
    const hex = LinearPremul.fromSrgbHex(0x8040ff, 1.0);
    const back = hex.toSrgbStraight();
    try std.testing.expectApproxEqAbs(@as(f32, 0x80) / 255.0, back[0], 1e-4);
    try std.testing.expectApproxEqAbs(@as(f32, 0x40) / 255.0, back[1], 1e-4);
    try std.testing.expectApproxEqAbs(@as(f32, 1.0), back[2], 1e-4);

    // Zero alpha unpremul never produces NaN/Inf.
    const z = LinearPremul.transparent.toStraight();
    try std.testing.expectEqual(@as(f32, 0), z[0]);

    // Source-over of 0.5 red onto black = 0.5 linear red.
    const red_half = LinearPremul.fromLinearStraight(1, 0, 0, 0.5);
    const comp = blend(.source_over, red_half, LinearPremul.black_opaque);
    try std.testing.expectApproxEqAbs(@as(f32, 0.5), comp.r, 1e-6);
    try std.testing.expectApproxEqAbs(@as(f32, 1.0), comp.a, 1e-6);
    try std.testing.expect(BlendMode.multiply.readsBackdrop());
    try std.testing.expect(!BlendMode.source_over.readsBackdrop());
}
