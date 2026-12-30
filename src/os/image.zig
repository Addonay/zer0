//! Pixels an application hands to the system: window icons and cursors.
//! Backends turn them into the packed ARGB both X11 and Wayland use.
const std = @import("std");

/// Straight-alpha RGBA, 8 bits per channel, top row first, no row padding.
pub const Image = struct {
    width: u32,
    height: u32,
    rgba: []const u8,

    /// Side limit; larger icons and cursors are a mistake, not a feature.
    pub const max_side = 1024;

    pub fn check(self: Image) error{InvalidImage}!void {
        if (self.width == 0 or self.height == 0 or self.width > max_side or self.height > max_side) return error.InvalidImage;
        if (self.rgba.len != @as(usize, self.width) * self.height * 4) return error.InvalidImage;
    }

    pub fn dupe(self: Image, gpa: std.mem.Allocator) !Image {
        return .{ .width = self.width, .height = self.height, .rgba = try gpa.dupe(u8, self.rgba) };
    }

    pub fn deinit(self: Image, gpa: std.mem.Allocator) void {
        gpa.free(self.rgba);
    }

    /// Straight-alpha 0xAARRGGBB of one pixel.
    pub fn argb(self: Image, i: usize) u32 {
        const p = self.rgba[i * 4 ..][0..4];
        return @as(u32, p[3]) << 24 | @as(u32, p[0]) << 16 | @as(u32, p[1]) << 8 | p[2];
    }

    /// Premultiplied 0xAARRGGBB, resampled to `width`x`height` by area
    /// averaging: smooth when shrinking, crisp when growing.
    pub fn premultiplied(self: Image, gpa: std.mem.Allocator, width: u32, height: u32) ![]u32 {
        const out = try gpa.alloc(u32, @as(usize, width) * height);
        const sx = ratio(self.width, width);
        const sy = ratio(self.height, height);
        for (0..height) |y| for (0..width) |x| {
            const span_x: Span = .init(x, sx, self.width);
            const span_y: Span = .init(y, sy, self.height);
            var sum: [4]f32 = @splat(0);
            var total: f32 = 0;
            for (span_y.first..span_y.last) |py| for (span_x.first..span_x.last) |px| {
                const weight = span_y.weight(py) * span_x.weight(px);
                const p = self.rgba[(py * self.width + px) * 4 ..][0..4];
                const a = @as(f32, @floatFromInt(p[3])) * weight;
                for (0..3) |c| sum[c] += @as(f32, @floatFromInt(p[c])) * a / 255;
                sum[3] += a;
                total += weight;
            };
            var v: [4]u32 = undefined;
            for (&v, sum) |*d, s| d.* = @intFromFloat(@round(std.math.clamp(s / total, 0, 255)));
            out[y * width + x] = v[3] << 24 | v[0] << 16 | v[1] << 8 | v[2];
        };
        return out;
    }

    fn ratio(from: u32, to: u32) f32 {
        return @as(f32, @floatFromInt(from)) / @as(f32, @floatFromInt(to));
    }

    /// The source pixels one destination pixel covers along an axis.
    const Span = struct {
        lo: f32,
        hi: f32,
        first: usize,
        last: usize,

        fn init(i: usize, scale: f32, len: u32) Span {
            const lo = @as(f32, @floatFromInt(i)) * scale;
            const hi = lo + scale;
            const first: usize = @min(len - 1, @as(usize, @intFromFloat(lo + 0.001)));
            const last: usize = @min(len, @as(usize, @intFromFloat(@ceil(hi - 0.001))));
            return .{ .lo = lo, .hi = hi, .first = first, .last = @max(first + 1, last) };
        }

        fn weight(self: Span, p: usize) f32 {
            const a: f32 = @floatFromInt(p);
            return @max(0.001, @min(a + 1, self.hi) - @max(a, self.lo));
        }
    };
};

/// A pointer image. `scale` is its pixels per logical point: pass 2 for a
/// 48-pixel image meant to look 24 points large. zer0.os resamples it to the
/// window's scale.
pub const CursorImage = struct {
    image: Image,
    /// The pixel that points.
    hot_x: u32 = 0,
    hot_y: u32 = 0,
    scale: f32 = 1,

    pub fn check(self: CursorImage) error{InvalidImage}!void {
        try self.image.check();
        if (self.hot_x >= self.image.width or self.hot_y >= self.image.height) return error.InvalidImage;
        if (!(self.scale > 0 and self.scale <= 16)) return error.InvalidImage;
    }

    /// Premultiplied pixels at `scale` device pixels per point, with both
    /// sides a multiple of `step`.
    pub fn render(self: CursorImage, gpa: std.mem.Allocator, scale: f32, step: u32) !Rendered {
        const k = scale / self.scale;
        const w = side(self.image.width, k, step);
        const h = side(self.image.height, k, step);
        return .{
            .pixels = try self.image.premultiplied(gpa, w, h),
            .width = w,
            .height = h,
            .hot_x = @min(w - 1, @as(u32, @intFromFloat(@as(f32, @floatFromInt(self.hot_x)) * k))),
            .hot_y = @min(h - 1, @as(u32, @intFromFloat(@as(f32, @floatFromInt(self.hot_y)) * k))),
        };
    }

    fn side(n: u32, k: f32, step: u32) u32 {
        const v: u32 = @intFromFloat(@round(@as(f32, @floatFromInt(n)) * k));
        return std.mem.alignForward(u32, @max(1, v), step);
    }

    pub const Rendered = struct { pixels: []u32, width: u32, height: u32, hot_x: u32, hot_y: u32 };
};

test "images are checked, premultiplied and resampled" {
    const gpa = std.testing.allocator;
    const px = [_]u8{ 255, 0, 0, 255, 0, 255, 0, 128, 0, 0, 255, 0, 255, 255, 255, 255 };
    const img: Image = .{ .width = 2, .height = 2, .rgba = &px };
    try img.check();
    try std.testing.expectError(error.InvalidImage, (Image{ .width = 3, .height = 2, .rgba = &px }).check());
    try std.testing.expectEqual(@as(u32, 0x8000ff00), img.argb(1));
    const same = try img.premultiplied(gpa, 2, 2);
    defer gpa.free(same);
    try std.testing.expectEqualSlices(u32, &.{ 0xffff0000, 0x80008000, 0x00000000, 0xffffffff }, same);
    const big = try img.premultiplied(gpa, 4, 4);
    defer gpa.free(big);
    try std.testing.expectEqual(@as(u32, 0xffff0000), big[5]);
    try std.testing.expectEqual(@as(u32, 0xffffffff), big[15]);
    const one = try img.premultiplied(gpa, 1, 1);
    defer gpa.free(one);
    try std.testing.expectEqual(@as(u32, 0xa0), one[0] >> 24);
}

test "cursor images follow the window scale" {
    const gpa = std.testing.allocator;
    const px: [16 * 16 * 4]u8 = @splat(255);
    const cur: CursorImage = .{ .image = .{ .width = 16, .height = 16, .rgba = &px }, .hot_x = 8, .hot_y = 4 };
    try cur.check();
    const r = try cur.render(gpa, 1.5, 2);
    defer gpa.free(r.pixels);
    try std.testing.expectEqual(@as(u32, 24), r.width);
    try std.testing.expectEqual(@as(u32, 12), r.hot_x);
    try std.testing.expectEqual(@as(u32, 6), r.hot_y);
    try std.testing.expectError(error.InvalidImage, (CursorImage{ .image = cur.image, .hot_x = 16 }).check());
}
