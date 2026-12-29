//! A single-stroke vector font for the titles of zer0's fallback Wayland
//! window frame, so zer0.os can draw a title without FreeType.
//!
//! Every glyph is a few centrelines on a grid where the cap height is 10
//! units, the x-height 7 and the baseline 0 (y up). The renderer strokes them
//! as capsules, so one outline serves every size and scale. Glyphs are written
//! in a tiny path language and compiled to segment lists at comptime:
//!
//!   M x y              move the pen
//!   L x y              line to
//!   A cx cy rx ry a b  elliptical arc from angle a to b (degrees, counter-
//!                      clockwise when b > a), joined to the pen by a line
//!   a cx cy rx ry a b  the same arc starting a new stroke
//!
//! Coverage: printable ASCII, Latin-1 letters with their accents, dashes,
//! curly quotes and the ellipsis. Anything else draws as a hollow box.
const std = @import("std");

/// One stroke segment: x0, y0, x1, y1 in font units.
pub const Seg = [4]f32;

pub const Glyph = struct {
    advance: f32,
    segs: []const Seg,
};

pub const cap_height = 10;
/// Extra space after every glyph, in units.
pub const tracking = 0.35;

const Builder = struct {
    segs: []const Seg = &.{},
    pen: ?[2]f32 = null,

    fn line(b: *Builder, to: [2]f32) void {
        if (b.pen) |p| b.segs = b.segs ++ &[_]Seg{.{ p[0], p[1], to[0], to[1] }};
        b.pen = to;
    }
};

fn num(it: *std.mem.TokenIterator(u8, .scalar)) f32 {
    return std.fmt.parseFloat(f32, it.next().?) catch unreachable;
}

/// Compile a path, offset by (dx, dy), onto `base`.
fn compileOnto(comptime base: []const Seg, comptime path: []const u8, comptime dx: f32, comptime dy: f32) []const Seg {
    comptime {
        @setEvalBranchQuota(200_000);
        var b: Builder = .{ .segs = base };
        var it = std.mem.tokenizeScalar(u8, path, ' ');
        while (it.next()) |cmd| switch (cmd[0]) {
            'M' => b.pen = .{ num(&it) + dx, num(&it) + dy },
            'L' => b.line(.{ num(&it) + dx, num(&it) + dy }),
            'A', 'a' => {
                const cx = num(&it) + dx;
                const cy = num(&it) + dy;
                const rx = num(&it);
                const ry = num(&it);
                const a0 = num(&it);
                const a1 = num(&it);
                const steps: usize = @max(2, @as(usize, @intFromFloat(@ceil(@abs(a1 - a0) / 12.0))));
                if (cmd[0] == 'a') b.pen = null;
                for (0..steps + 1) |i| {
                    const t = std.math.degreesToRadians(a0 + (a1 - a0) * @as(f32, @floatFromInt(i)) / @as(f32, @floatFromInt(steps)));
                    const p: [2]f32 = .{ cx + rx * @cos(t), cy + ry * @sin(t) };
                    if (i == 0 and b.pen != null and @abs(b.pen.?[0] - p[0]) + @abs(b.pen.?[1] - p[1]) < 0.01) continue;
                    if (i == 0 and b.pen == null) b.pen = p else b.line(p);
                }
            },
            else => unreachable,
        };
        const out = b.segs[0..b.segs.len].*;
        return &out;
    }
}

fn g(comptime advance: f32, comptime path: []const u8) Glyph {
    return .{ .advance = advance, .segs = compileOnto(&.{}, path, 0, 0) };
}

/// Printable ASCII, 0x20 through 0x7e.
const ascii_src = [95]struct { f32, []const u8 }{
    .{ 3.2, "" }, // space
    .{ 3, "M 1.5 10 L 1.5 3 M 1.5 0.1 L 1.5 0.2" },
    .{ 4.2, "M 1.2 10 L 1.2 7.4 M 3 10 L 3 7.4" },
    .{ 8.4, "M 3 0 L 4 10 M 5.6 0 L 6.6 10 M 1 3.3 L 7.4 3.3 M 1.3 6.7 L 7.7 6.7" },
    .{ 7.5, "a 3.75 6.9 2.5 2.1 25 270 A 3.75 2.7 2.7 2.1 90 -155 M 3.75 10.4 L 3.75 -0.8" },
    .{ 10, "a 2.6 7.7 1.6 2 0 360 a 7.4 2.3 1.6 2 0 360 M 8.2 10 L 1.8 0" },
    .{ 9, "M 8.3 0 L 2.8 6.3 A 4 8.2 1.55 1.8 225 -45 L 1.6 2.8 A 3.6 2.4 2 2.4 160 330 L 8.2 4.4" },
    .{ 2.4, "M 1.2 10 L 1.2 7.4" },
    .{ 4.2, "a 5.6 3.5 3.8 7.2 125 235" },
    .{ 4.2, "a -1.4 3.5 3.8 7.2 55 -55" },
    .{ 6, "M 3 10 L 3 5 M 0.9 8.9 L 5.1 6.1 M 5.1 8.9 L 0.9 6.1" },
    .{ 7, "M 3.5 1.5 L 3.5 6.5 M 1 4 L 6 4" },
    .{ 2.6, "M 1.5 0.4 L 0.8 -1.8" },
    .{ 5, "M 1 3.8 L 4 3.8" },
    .{ 2.6, "M 1.3 0.1 L 1.3 0.2" },
    .{ 5, "M 4.3 10.5 L 0.7 -1.5" },
    .{ 7.5, "a 3.75 5 2.75 5 0 360" }, // 0
    .{ 7.5, "M 1.8 8 L 4.2 10 L 4.2 0" },
    .{ 7.5, "a 3.75 7.3 2.6 2.7 155 -40 L 1.1 0 L 6.5 0" },
    .{ 7.5, "a 3.6 7.6 2.5 2.4 150 -90 A 3.6 2.6 2.8 2.6 90 -150" },
    .{ 7.5, "M 5.2 0 L 5.2 10 L 0.8 3 L 6.8 3" },
    .{ 7.5, "M 6.2 10 L 1.9 10 L 1.8 5.65 A 3.6 3.2 2.8 3.2 130 -150" },
    .{ 7.5, "a 3.75 3.2 2.75 3.2 0 360 M 1 3.2 A 5.6 3.2 4.6 6.8 180 75" },
    .{ 7.5, "M 1 10 L 6.5 10 L 2.6 0" },
    .{ 7.5, "a 3.75 7.6 2.4 2.4 0 360 a 3.75 2.6 2.75 2.6 0 360" },
    .{ 7.5, "a 3.75 6.8 2.75 3.2 0 360 M 6.5 6.8 A 1.9 6.8 4.6 6.8 0 -105" },
    .{ 2.6, "M 1.3 0.1 L 1.3 0.2 M 1.3 6.6 L 1.3 6.7" },
    .{ 2.6, "M 1.3 6.6 L 1.3 6.7 M 1.5 0.4 L 0.8 -1.8" },
    .{ 7, "M 6 7 L 1 4 L 6 1" },
    .{ 7, "M 1 5.3 L 6 5.3 M 1 2.7 L 6 2.7" },
    .{ 7, "M 1 7 L 6 4 L 1 1" },
    .{ 7, "a 3.5 7.4 2.5 2.6 155 -60 L 3.5 3.8 L 3.5 2.8 M 3.5 0.1 L 3.5 0.2" },
    .{ 11, "a 5.5 3.8 1.9 2.1 0 360 M 7.4 5.9 L 7.4 2.6 A 8.5 2.6 1.1 1.2 180 360 A 5.5 3.8 4.1 4.8 0 290" },
    .{ 9, "M 0.8 0 L 4.5 10 L 8.2 0 M 2.1 3.4 L 6.9 3.4" }, // A
    .{ 8.5, "M 1 0 L 1 10 L 4.5 10 A 4.5 7.6 2.4 2.4 90 -90 L 1 5.2 M 4.5 5.2 L 5 5.2 A 5 2.6 2.6 2.6 90 -90 L 1 0" },
    .{ 9, "a 5 5 4 5 45 315" },
    .{ 9, "M 1 0 L 1 10 L 3.5 10 A 3.5 5 4.5 5 90 -90 L 1 0" },
    .{ 7.5, "M 6.5 10 L 1 10 L 1 0 L 6.5 0 M 1 5.2 L 5.6 5.2" },
    .{ 7, "M 6.5 10 L 1 10 L 1 0 M 1 5.2 L 5.6 5.2" },
    .{ 9.5, "a 5 5 4 5 45 360 L 5.6 5" },
    .{ 9, "M 1 0 L 1 10 M 8 0 L 8 10 M 1 5.2 L 8 5.2" },
    .{ 3, "M 1.5 0 L 1.5 10" },
    .{ 6.5, "M 5 10 L 5 2.5 A 3 2.5 2 2.5 0 -180" },
    .{ 8, "M 1 0 L 1 10 M 7.5 10 L 1 3.5 M 3.3 5.8 L 7.5 0" },
    .{ 7, "M 1 10 L 1 0 L 6.5 0" },
    .{ 11, "M 1 0 L 1 10 L 5.5 2 L 10 10 L 10 0" },
    .{ 9, "M 1 0 L 1 10 L 8 0 L 8 10" },
    .{ 10, "a 5 5 4 5 0 360" },
    .{ 8, "M 1 0 L 1 10 L 4.6 10 A 4.6 7.3 2.7 2.7 90 -90 L 1 4.6" },
    .{ 10, "a 5 5 4 5 0 360 M 6 2.2 L 9 -0.5" },
    .{ 8, "M 1 0 L 1 10 L 4.6 10 A 4.6 7.4 2.6 2.6 90 -90 L 1 4.8 M 4.2 4.8 L 7.5 0" },
    .{ 8, "a 4 7.5 2.9 2.5 25 270 A 4 2.5 3.1 2.5 90 -155" },
    .{ 8, "M 0.5 10 L 7.5 10 M 4 10 L 4 0" },
    .{ 9, "M 1 10 L 1 3.5 A 4.5 3.5 3.5 3.5 180 360 L 8 10" },
    .{ 9, "M 0.7 10 L 4.5 0 L 8.3 10" },
    .{ 12.5, "M 0.7 10 L 3.4 0 L 6.25 8.5 L 9.1 0 L 11.8 10" },
    .{ 8.5, "M 1 10 L 7.5 0 M 7.5 10 L 1 0" },
    .{ 8.5, "M 0.8 10 L 4.25 5 L 7.7 10 M 4.25 5 L 4.25 0" },
    .{ 8, "M 1 10 L 7 10 L 1 0 L 7 0" },
    .{ 4, "M 3.4 10 L 1.2 10 L 1.2 -2.4 L 3.4 -2.4" },
    .{ 5, "M 0.7 10.5 L 4.3 -1.5" },
    .{ 4, "M 0.6 10 L 2.8 10 L 2.8 -2.4 L 0.6 -2.4" },
    .{ 6, "M 1 6 L 3 10 L 5 6" },
    .{ 7, "M 0.5 -1.2 L 6.5 -1.2" },
    .{ 3.5, "M 1 10 L 2.4 8.4" },
    .{ 7.5, "a 3.6 3.5 2.6 3.5 0 360 M 6.2 7 L 6.2 0" }, // a
    .{ 7.5, "M 1 10 L 1 0 a 3.6 3.5 2.6 3.5 0 360" },
    .{ 6.5, "a 3.6 3.5 2.6 3.5 40 320" },
    .{ 7.5, "a 3.6 3.5 2.6 3.5 0 360 M 6.2 10 L 6.2 0" },
    .{ 7, "M 1 3.5 L 6.2 3.5 A 3.6 3.5 2.6 3.5 0 315" },
    .{ 4.5, "a 3.6 8 1.4 2 60 180 L 2.2 0 M 0.6 7 L 4.2 7" },
    .{ 7.5, "a 3.6 3.5 2.6 3.5 0 360 M 6.2 7 L 6.2 -0.8 A 3.6 -0.8 2.6 2.2 0 -160" },
    .{ 7.5, "M 1 10 L 1 0 a 3.6 4.2 2.6 2.8 180 0 L 6.2 0" },
    .{ 3, "M 1.5 7 L 1.5 0 M 1.5 9.6 L 1.5 9.7" },
    .{ 4, "M 2.5 7 L 2.5 -1.5 A 1 -1.5 1.5 1.5 0 -130 M 2.5 9.6 L 2.5 9.7" },
    .{ 7, "M 1 10 L 1 0 M 6 7 L 1 2.4 M 2.9 4.1 L 6.3 0" },
    .{ 3, "M 1.5 10 L 1.5 0" },
    .{ 11, "M 1 7 L 1 0 a 3.3 4.4 2.3 2.6 180 0 L 5.6 0 a 7.9 4.4 2.3 2.6 180 0 L 10.2 0" },
    .{ 7.5, "M 1 7 L 1 0 a 3.6 4.2 2.6 2.8 180 0 L 6.2 0" },
    .{ 7.5, "a 3.7 3.5 2.7 3.5 0 360" },
    .{ 7.5, "M 1 7 L 1 -3 a 3.6 3.5 2.6 3.5 0 360" },
    .{ 7.5, "a 3.6 3.5 2.6 3.5 0 360 M 6.2 7 L 6.2 -3" },
    .{ 5, "M 1 7 L 1 0 a 3.6 4.4 2.6 2.6 180 75" },
    .{ 6.5, "a 3.2 5.25 2.1 1.75 20 270 A 3.2 1.75 2.3 1.75 90 -155" },
    .{ 4.5, "M 2 9.3 L 2 1.2 A 3.2 1.2 1.2 1.2 180 300 M 0.4 7 L 4 7" },
    .{ 7.5, "M 1 7 L 1 2.8 A 3.6 2.8 2.6 2.8 180 360 M 6.2 7 L 6.2 0" },
    .{ 7, "M 0.7 7 L 3.5 0 L 6.3 7" },
    .{ 10.5, "M 0.7 7 L 2.9 0 L 5.25 6 L 7.6 0 L 9.8 7" },
    .{ 6.5, "M 1 7 L 5.5 0 M 5.5 7 L 1 0" },
    .{ 7, "M 0.7 7 L 3.6 0.2 M 6.3 7 L 2.3 -3" },
    .{ 6.5, "M 1 7 L 5.5 7 L 1 0 L 5.5 0" },
    .{ 4.5, "M 3.8 10 A 3.8 8.8 1.2 1.2 90 180 L 2.6 5.2 L 1.3 3.9 L 2.6 2.6 L 2.6 -1.2 A 3.8 -1.2 1.2 1.2 180 270" },
    .{ 3, "M 1.5 10.5 L 1.5 -2.5" },
    .{ 4.5, "M 0.7 10 A 0.7 8.8 1.2 1.2 90 0 L 1.9 5.2 L 3.2 3.9 L 1.9 2.6 L 1.9 -1.2 A 0.7 -1.2 1.2 1.2 0 -90" },
    .{ 7.2, "a 2.3 3.6 1.3 0.9 180 0 A 4.9 3.6 1.3 0.9 180 360" },
};

const ascii: [95]Glyph = blk: {
    var out: [95]Glyph = undefined;
    for (ascii_src, 0..) |src, i| out[i] = g(src[0], src[1]);
    break :blk out;
};

pub const tofu = g(7, "M 1 0 L 1 9 L 6 9 L 6 0 L 1 0");
const dotless_i = g(3, "M 1.5 7 L 1.5 0");

const Accent = enum { grave, acute, circumflex, tilde, diaeresis, ring, cedilla, slash };

/// Accent strokes around (0, 0) = top centre of the letter; the cedilla
/// and slash use the baseline instead.
fn accentPath(a: Accent, upper: bool) []const u8 {
    return switch (a) {
        .grave => "M -1 1.8 L 0.7 0.2",
        .acute => "M -0.7 0.2 L 1 1.8",
        .circumflex => "M -1.6 0.3 L 0 1.9 L 1.6 0.3",
        .tilde => "M -1.8 0.5 L -0.9 1.5 L 0.9 0.5 L 1.8 1.5",
        .diaeresis => "M -1.3 1 L -1.3 1.05 M 1.3 1 L 1.3 1.05",
        .ring => "a 0 1.2 0.9 0.9 0 360",
        .cedilla => "M 0 0 L 0.6 -1.3 L -0.6 -2.4",
        .slash => if (upper) "M -3.3 -0.6 L 3.3 10.6" else "M -2.8 -0.5 L 2.8 7.5",
    };
}

fn accented(comptime base: u8, comptime a: Accent) Glyph {
    const upper = std.ascii.isUpper(base);
    const b = if (base == 'i') dotless_i else ascii[base - 0x20];
    const cx = b.advance / 2;
    const on_baseline = a == .cedilla or a == .slash;
    const top: f32 = if (on_baseline) 0 else if (upper) 10.9 else 7.9;
    return .{ .advance = b.advance, .segs = compileOnto(b.segs, accentPath(a, upper), cx, top) };
}

/// U+00C0 through U+00FF; null where the box stands in.
const latin1: [64]?Glyph = blk: {
    const vowels = [_]struct { u8, []const Accent }{
        .{ 'A', &.{ .grave, .acute, .circumflex, .tilde, .diaeresis, .ring } },
        .{ 'E', &.{ .grave, .acute, .circumflex, .diaeresis } },
        .{ 'I', &.{ .grave, .acute, .circumflex, .diaeresis } },
        .{ 'O', &.{ .grave, .acute, .circumflex, .tilde, .diaeresis } },
        .{ 'U', &.{ .grave, .acute, .circumflex, .diaeresis } },
    };
    const starts = [_]u8{ 0x00, 0x08, 0x0c, 0x12, 0x19 };
    var out: [64]?Glyph = @splat(null);
    for (vowels, starts) |v, s| for (v[1], 0..) |a, k| {
        out[s + k] = accented(v[0], a);
        out[s + k + 0x20] = accented(std.ascii.toLower(v[0]), a);
    };
    out[0x07] = accented('C', .cedilla);
    out[0x27] = accented('c', .cedilla);
    out[0x10] = ascii['D' - 0x20];
    out[0x11] = accented('N', .tilde);
    out[0x31] = accented('n', .tilde);
    out[0x17] = g(7, "M 1.5 1.5 L 5.5 5.5 M 5.5 1.5 L 1.5 5.5");
    out[0x37] = g(7, "M 1 4 L 6 4 M 3.5 6.3 L 3.5 6.4 M 3.5 1.6 L 3.5 1.7");
    out[0x18] = accented('O', .slash);
    out[0x38] = accented('o', .slash);
    out[0x1d] = accented('Y', .acute);
    out[0x3d] = accented('y', .acute);
    out[0x3f] = accented('y', .diaeresis);
    out[0x1f] = g(7.5, "M 1 0 L 1 7.6 A 3.4 7.6 2.4 2.4 180 -40 L 4 5.4 A 3.9 2.8 2.6 2.6 70 -130");
    break :blk out;
};

const extras = [_]struct { u21, Glyph }{
    .{ 0x00a0, ascii[0] },
    .{ 0x2013, g(7, "M 0.8 3.8 L 6.2 3.8") },
    .{ 0x2014, g(12, "M 0.8 3.8 L 11.2 3.8") },
    .{ 0x2018, g(2.6, "M 1.6 7.8 L 1.1 10") },
    .{ 0x2019, g(2.6, "M 1.5 10 L 1 7.8") },
    .{ 0x201c, g(4.4, "M 1.6 7.8 L 1.1 10 M 3.4 7.8 L 2.9 10") },
    .{ 0x201d, g(4.4, "M 1.5 10 L 1 7.8 M 3.3 10 L 2.8 7.8") },
    .{ 0x2026, g(8, "M 1.3 0.1 L 1.3 0.2 M 4 0.1 L 4 0.2 M 6.7 0.1 L 6.7 0.2") },
};

pub const ellipsis = extras[extras.len - 1][1];

pub fn lookup(cp: u21) *const Glyph {
    if (cp >= 0x20 and cp < 0x7f) return &ascii[cp - 0x20];
    if (cp >= 0xc0 and cp <= 0xff) if (latin1[cp - 0xc0]) |*gl| return gl;
    for (&extras) |*e| if (e[0] == cp) return &e[1];
    return &tofu;
}

/// Decodes UTF-8, turning each invalid byte into U+FFFD.
pub const Iterator = struct {
    bytes: []const u8,
    i: usize = 0,

    pub fn next(it: *Iterator) ?u21 {
        if (it.i >= it.bytes.len) return null;
        const len = std.unicode.utf8ByteSequenceLength(it.bytes[it.i]) catch 0;
        if (len > 0 and it.i + len <= it.bytes.len) {
            if (std.unicode.utf8Decode(it.bytes[it.i..][0..len])) |cp| {
                it.i += len;
                return cp;
            } else |_| {}
        }
        it.i += 1;
        return 0xfffd;
    }
};

/// Width of `text` in font units, tracking included.
pub fn measure(text: []const u8) f32 {
    var w: f32 = 0;
    var it: Iterator = .{ .bytes = text };
    while (it.next()) |cp| w += lookup(cp).advance + tracking;
    return w;
}

test "every glyph compiles inside its box" {
    for (ascii, 0..) |gl, i| {
        if (i == 0) {
            try std.testing.expectEqual(@as(usize, 0), gl.segs.len);
            continue;
        }
        try std.testing.expect(gl.segs.len > 0);
        for (gl.segs) |s| for ([_]f32{ s[0], s[2] }) |x| {
            try std.testing.expect(x > -2 and x < gl.advance + 1);
        };
        for (gl.segs) |s| for ([_]f32{ s[1], s[3] }) |y| {
            try std.testing.expect(y > -3.5 and y < 11);
        };
    }
    // Arcs join without gaps: an 'o' is one closed loop.
    const o = lookup('o');
    for (o.segs[1..], o.segs[0 .. o.segs.len - 1]) |s, prev| {
        try std.testing.expectApproxEqAbs(prev[2], s[0], 1e-4);
        try std.testing.expectApproxEqAbs(prev[3], s[1], 1e-4);
    }
}

test "lookup covers ASCII, Latin-1 accents and falls back to a box" {
    try std.testing.expect(lookup('A') != lookup('B'));
    const e_acute = lookup(0xe9);
    try std.testing.expect(e_acute.segs.len > lookup('e').segs.len);
    // The accent sits above the x-height.
    const last = e_acute.segs[e_acute.segs.len - 1];
    try std.testing.expect(last[1] > 7 and last[3] > 7);
    try std.testing.expectEqual(&tofu, lookup(0x4e2d));
    try std.testing.expectEqual(&tofu, lookup(0xe6));
    try std.testing.expectEqual(@as(f32, 12), lookup(0x2014).advance);
}

test "utf-8 iteration survives invalid bytes" {
    var it: Iterator = .{ .bytes = "a\xffé" };
    try std.testing.expectEqual(@as(u21, 'a'), it.next().?);
    try std.testing.expectEqual(@as(u21, 0xfffd), it.next().?);
    try std.testing.expectEqual(@as(u21, 0xe9), it.next().?);
    try std.testing.expect(it.next() == null);
    try std.testing.expectApproxEqAbs(@as(f32, 7.5 + 3.2 + 2 * tracking), measure("a "), 1e-4);
}
