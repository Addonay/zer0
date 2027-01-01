//! Colors in floating point, byte form, sRGB and linear light.
const std = @import("std");

/// A colour in sRGB, each part 0 to 1, alpha not multiplied in.
pub const Rgba = struct {
    r: f32,
    g: f32,
    b: f32,
    a: f32 = 1,

    pub const transparent: Rgba = .{ .r = 0, .g = 0, .b = 0, .a = 0 };
    pub const black: Rgba = .{ .r = 0, .g = 0, .b = 0, .a = 1 };
    pub const white: Rgba = .{ .r = 1, .g = 1, .b = 1, .a = 1 };

    pub fn init(r: f32, g: f32, b: f32, a: f32) Rgba {
        return .{ .r = r, .g = g, .b = b, .a = a };
    }

    pub fn fromBytes(r: u8, g: u8, b: u8, a: u8) Rgba {
        return .{
            .r = @as(f32, @floatFromInt(r)) / 255,
            .g = @as(f32, @floatFromInt(g)) / 255,
            .b = @as(f32, @floatFromInt(b)) / 255,
            .a = @as(f32, @floatFromInt(a)) / 255,
        };
    }

    /// Construct from `0xRRGGBBAA` packed sRGB hex.
    pub fn fromHex(rgba: u32) Rgba {
        return fromBytes(
            @truncate(rgba >> 24),
            @truncate(rgba >> 16),
            @truncate(rgba >> 8),
            @truncate(rgba),
        );
    }

    /// Construct from `0xRRGGBB` sRGB hex and alpha in `0..1`.
    pub fn rgbHex(rgb: u24, opacity: f32) Rgba {
        return .{
            .r = @as(f32, @floatFromInt(@as(u8, @truncate(rgb >> 16)))) / 255,
            .g = @as(f32, @floatFromInt(@as(u8, @truncate(rgb >> 8)))) / 255,
            .b = @as(f32, @floatFromInt(@as(u8, @truncate(rgb)))) / 255,
            .a = opacity,
        };
    }

    /// An opaque colour from `0xRRGGBB`.
    pub fn hex(rgb: u24) Rgba {
        return rgbHex(rgb, 1);
    }

    /// Read "#rgb", "#rrggbb" or "#rrggbbaa", with or without the "#".
    pub fn parseHex(text: []const u8) ?Rgba {
        const t = std.mem.trim(u8, text, " ");
        const s = if (std.mem.startsWith(u8, t, "#")) t[1..] else t;
        for (s) |ch| if (!std.ascii.isHex(ch)) return null;
        const v = std.fmt.parseInt(u32, s, 16) catch return null;
        return switch (s.len) {
            3 => fromBytes(@intCast((v >> 8 & 15) * 17), @intCast((v >> 4 & 15) * 17), @intCast((v & 15) * 17), 255),
            6 => fromBytes(@intCast(v >> 16), @intCast(v >> 8 & 255), @intCast(v & 255), 255),
            8 => fromBytes(@intCast(v >> 24), @intCast(v >> 16 & 255), @intCast(v >> 8 & 255), @intCast(v & 255)),
            else => null,
        };
    }

    pub fn toBytes(self: Rgba) [4]u8 {
        const c = self.clamp();
        return .{ toByte(c.r), toByte(c.g), toByte(c.b), toByte(c.a) };
    }

    fn toByte(value: f32) u8 {
        return @intFromFloat(@round(value * 255));
    }

    pub fn clamp(self: Rgba) Rgba {
        return .{
            .r = std.math.clamp(self.r, 0, 1),
            .g = std.math.clamp(self.g, 0, 1),
            .b = std.math.clamp(self.b, 0, 1),
            .a = std.math.clamp(self.a, 0, 1),
        };
    }

    pub fn eql(a: Rgba, b: Rgba) bool {
        return a.r == b.r and a.g == b.g and a.b == b.b and a.a == b.a;
    }

    /// Between two colours, 0 to 1.
    pub fn lerp(a: Rgba, b: Rgba, t: f32) Rgba {
        return .{
            .r = a.r + (b.r - a.r) * t,
            .g = a.g + (b.g - a.g) * t,
            .b = a.b + (b.b - a.b) * t,
            .a = a.a + (b.a - a.a) * t,
        };
    }

    /// Component-wise product, useful for tinting.
    pub fn multiply(a: Rgba, b: Rgba) Rgba {
        return .{ .r = a.r * b.r, .g = a.g * b.g, .b = a.b * b.b, .a = a.a * b.a };
    }

    /// The same colour, more or less see-through.
    pub fn withAlpha(self: Rgba, value: f32) Rgba {
        return .{ .r = self.r, .g = self.g, .b = self.b, .a = value };
    }

    /// Short for `withAlpha`: `ink.alpha(0.4)`.
    pub const alpha = withAlpha;
};

pub const Rgba8 = struct {
    r: u8,
    g: u8,
    b: u8,
    a: u8 = 255,

    pub fn toFloat(self: Rgba8) Rgba {
        return Rgba.fromBytes(self.r, self.g, self.b, self.a);
    }

    pub fn fromFloat(color: Rgba) Rgba8 {
        const bytes = color.toBytes();
        return .{ .r = bytes[0], .g = bytes[1], .b = bytes[2], .a = bytes[3] };
    }
};

/// sRGB transfer function, decoding one channel to linear light.
pub fn srgbToLinear(channel: f32) f32 {
    const c = std.math.clamp(channel, 0, 1);
    if (c <= 0.04045) return c / 12.92;
    return std.math.pow(f32, (c + 0.055) / 1.055, 2.4);
}

/// Linear light to sRGB.
pub fn linearToSrgb(channel: f32) f32 {
    const c = std.math.clamp(channel, 0, 1);
    if (c <= 0.0031308) return c * 12.92;
    return 1.055 * std.math.pow(f32, c, 1.0 / 2.4) - 0.055;
}

pub fn toLinear(color: Rgba) Rgba {
    return .{
        .r = srgbToLinear(color.r),
        .g = srgbToLinear(color.g),
        .b = srgbToLinear(color.b),
        .a = color.a,
    };
}

pub fn toSrgb(color: Rgba) Rgba {
    return .{
        .r = linearToSrgb(color.r),
        .g = linearToSrgb(color.g),
        .b = linearToSrgb(color.b),
        .a = color.a,
    };
}

/// Relative luminance in linear light, as used by WCAG contrast.
pub fn luminance(color: Rgba) f32 {
    const linear = toLinear(color);
    return 0.2126 * linear.r + 0.7152 * linear.g + 0.0722 * linear.b;
}

/// WCAG contrast, 1 to 21. Text wants at least 4.5.
pub fn contrastRatio(a: Rgba, b: Rgba) f32 {
    const la = luminance(a);
    const lb = luminance(b);
    const lighter = @max(la, lb);
    const darker = @min(la, lb);
    return (lighter + 0.05) / (darker + 0.05);
}

/// Straight alpha to premultiplied.
pub fn premultiply(color: Rgba) Rgba {
    return .{ .r = color.r * color.a, .g = color.g * color.a, .b = color.b * color.a, .a = color.a };
}

/// Premultiplied to straight. Fully transparent colors return zero.
pub fn unpremultiply(color: Rgba) Rgba {
    if (color.a == 0) return Rgba.transparent;
    return .{ .r = color.r / color.a, .g = color.g / color.a, .b = color.b / color.a, .a = color.a };
}

/// Source-over compositing of straight alpha colors.
pub fn blendOver(dst: Rgba, src: Rgba) Rgba {
    const out_a = src.a + dst.a * (1 - src.a);
    if (out_a == 0) return Rgba.transparent;
    const term = dst.a * (1 - src.a);
    return .{
        .r = (src.r * src.a + dst.r * term) / out_a,
        .g = (src.g * src.a + dst.g * term) / out_a,
        .b = (src.b * src.a + dst.b * term) / out_a,
        .a = out_a,
    };
}

pub const Hsv = struct { h: f32, s: f32, v: f32 };

pub fn toHsv(color: Rgba) Hsv {
    const max = @max(color.r, @max(color.g, color.b));
    const min = @min(color.r, @min(color.g, color.b));
    const delta = max - min;
    var h: f32 = 0;
    if (delta != 0) {
        if (max == color.r) {
            h = @mod((color.g - color.b) / delta, 6);
        } else if (max == color.g) {
            h = (color.b - color.r) / delta + 2;
        } else {
            h = (color.r - color.g) / delta + 4;
        }
        h /= 6;
    }
    return .{ .h = h, .s = if (max == 0) 0 else delta / max, .v = max };
}

pub fn fromHsv(hsv: Hsv, alpha: f32) Rgba {
    const h = @mod(hsv.h, 1) * 6;
    const sector: u32 = @intFromFloat(@floor(h));
    const f = h - @floor(h);
    const p = hsv.v * (1 - hsv.s);
    const q = hsv.v * (1 - hsv.s * f);
    const t = hsv.v * (1 - hsv.s * (1 - f));
    return switch (sector % 6) {
        0 => .{ .r = hsv.v, .g = t, .b = p, .a = alpha },
        1 => .{ .r = q, .g = hsv.v, .b = p, .a = alpha },
        2 => .{ .r = p, .g = hsv.v, .b = t, .a = alpha },
        3 => .{ .r = p, .g = q, .b = hsv.v, .a = alpha },
        4 => .{ .r = t, .g = p, .b = hsv.v, .a = alpha },
        else => .{ .r = hsv.v, .g = p, .b = q, .a = alpha },
    };
}

test "byte and float round trips" {
    const color = Rgba.fromBytes(10, 20, 30, 40);
    try std.testing.expectEqual([4]u8{ 10, 20, 30, 40 }, color.toBytes());
    try std.testing.expect(color.clamp().eql(color));
    const over = Rgba.init(2, -1, 0.5, 3).clamp();
    try std.testing.expect(over.eql(Rgba.init(1, 0, 0.5, 1)));
}

test "srgb transfer is invertible" {
    for ([_]f32{ 0, 0.02, 0.5, 1 }) |value| {
        try std.testing.expect(@abs(linearToSrgb(srgbToLinear(value)) - value) < 1e-4);
    }
    try std.testing.expectEqual(@as(f32, 0), srgbToLinear(0));
    try std.testing.expect(@abs(srgbToLinear(1) - 1) < 1e-6);
}

test "luminance and contrast" {
    try std.testing.expect(@abs(luminance(Rgba.white) - 1) < 1e-4);
    try std.testing.expect(@abs(luminance(Rgba.black)) < 1e-6);
    const ratio = contrastRatio(Rgba.white, Rgba.black);
    try std.testing.expect(@abs(ratio - 21) < 1e-3);
    try std.testing.expect(@abs(contrastRatio(Rgba.black, Rgba.white) - ratio) < 1e-6);
}

test "premultiplication and blending" {
    const half = Rgba.init(0.4, 0.2, 0.1, 0.5);
    const round = unpremultiply(premultiply(half));
    try std.testing.expect(@abs(round.r - half.r) < 1e-5 and @abs(round.a - half.a) < 1e-5);

    const solid = blendOver(Rgba.black, Rgba.white);
    try std.testing.expect(solid.eql(Rgba.white));
    const translucent = blendOver(Rgba.black, Rgba.init(1, 1, 1, 0.5));
    try std.testing.expect(@abs(translucent.r - 0.5) < 1e-5);
    try std.testing.expect(blendOver(Rgba.transparent, Rgba.transparent).eql(Rgba.transparent));
}

test "hsv conversion round trips" {
    for ([_]Rgba{ Rgba.init(1, 0, 0, 1), Rgba.init(0.2, 0.8, 0.4, 1), Rgba.init(0.1, 0.1, 0.1, 1), Rgba.white }) |color| {
        const back = fromHsv(toHsv(color), color.a);
        try std.testing.expect(@abs(back.r - color.r) < 1e-5 and @abs(back.g - color.g) < 1e-5 and @abs(back.b - color.b) < 1e-5);
    }
}
