//! Styled runs inside one paragraph (`View.richText`) and the font settings
//! of a label (OpenType features, variable axes), carried from the view to
//! the renderer.
//!
//! The paragraph's plain text is the node's ordinary label text, so
//! measuring, accessibility and selection see it as they see any label. The
//! styling goes alongside as one compact byte string in the mount tree's
//! text store (`NodeProps.rich_text`): retained, deduplicated and released
//! with the node like every other string. This file writes and reads it.
const std = @import("std");
const core = @import("../core/root.zig");

/// One run of a paragraph. Unset fields take the paragraph's style.
pub const Span = struct {
    /// The words of this run.
    text: []const u8,
    /// What this run changes from the paragraph. Null keeps it.
    weight: ?u16 = null,
    /// Slanted or upright.
    italic: ?bool = null,
    /// Its own colour.
    color: ?core.color.Rgba = null,
    /// In logical pixels.
    size: ?f32 = null,
    /// Another font.
    family: ?[]const u8 = null,
    /// A line under it.
    underline: bool = false,
    /// A line through it.
    strike: bool = false,
    /// Makes the run a link. Activating it sends the paragraph's `link`
    /// action with this text as its payload.
    link: ?[]const u8 = null,
};

/// An OpenType feature, such as `.{ .tag = "tnum".* }` for tabular figures.
pub const Feature = struct {
    tag: [4]u8,
    value: u32 = 1,
};

/// A variable-font axis, such as `.{ .tag = "wght".*, .value = 560 }`.
/// `wght`, `ital` and `slnt` reach the font; see `renderer.text_system.Variation`.
pub const Variation = struct {
    tag: [4]u8,
    value: f32,
};

const magic: u8 = 0xA7;

const Flags = packed struct(u8) {
    weight: bool = false,
    italic_set: bool = false,
    italic: bool = false,
    color: bool = false,
    size: bool = false,
    underline: bool = false,
    strike: bool = false,
    link: bool = false,
};

/// Append the encoding of `spans`, `features` and `variations` to `out`.
pub fn encode(allocator: std.mem.Allocator, out: *std.ArrayList(u8), spans: []const Span, features: []const Feature, variations: []const Variation) !void {
    const w = struct {
        fn int(a: std.mem.Allocator, o: *std.ArrayList(u8), comptime T: type, v: T) !void {
            var b: [@sizeOf(T)]u8 = undefined;
            std.mem.writeInt(T, &b, v, .little);
            try o.appendSlice(a, &b);
        }
        fn float(a: std.mem.Allocator, o: *std.ArrayList(u8), v: f32) !void {
            try int(a, o, u32, @bitCast(v));
        }
    };
    try out.append(allocator, magic);
    try w.int(allocator, out, u16, @intCast(spans.len));
    try w.int(allocator, out, u16, @intCast(features.len));
    try w.int(allocator, out, u16, @intCast(variations.len));
    for (features) |f| {
        try out.appendSlice(allocator, &f.tag);
        try w.int(allocator, out, u32, f.value);
    }
    for (variations) |v| {
        try out.appendSlice(allocator, &v.tag);
        try w.float(allocator, out, v.value);
    }
    for (spans) |s| {
        const flags: Flags = .{
            .weight = s.weight != null,
            .italic_set = s.italic != null,
            .italic = s.italic orelse false,
            .color = s.color != null,
            .size = s.size != null,
            .underline = s.underline,
            .strike = s.strike,
            .link = s.link != null,
        };
        try w.int(allocator, out, u32, @intCast(s.text.len));
        try out.append(allocator, @bitCast(flags));
        if (s.weight) |v| try w.int(allocator, out, u16, v);
        if (s.color) |c| {
            for ([_]f32{ c.r, c.g, c.b, c.a }) |ch| try w.float(allocator, out, ch);
        }
        if (s.size) |v| try w.float(allocator, out, v);
        const fam = s.family orelse "";
        try w.int(allocator, out, u16, @intCast(fam.len));
        try out.appendSlice(allocator, fam);
        if (s.link) |l| {
            try w.int(allocator, out, u16, @intCast(l.len));
            try out.appendSlice(allocator, l);
        }
    }
}

/// A decoded span: its byte range in the paragraph instead of the text.
pub const Run = struct {
    start: usize,
    end: usize,
    weight: ?u16 = null,
    italic: ?bool = null,
    color: ?core.color.Rgba = null,
    size: ?f32 = null,
    family: ?[]const u8 = null,
    underline: bool = false,
    strike: bool = false,
    link: ?[]const u8 = null,
};

/// Reads what `encode` wrote. Malformed input reads as no runs and no
/// settings rather than failing, since it only ever comes from `encode`.
pub const Reader = struct {
    bytes: []const u8,
    span_count: usize = 0,
    feature_count: usize = 0,
    variation_count: usize = 0,
    pos: usize = 0,
    text_pos: usize = 0,
    spans_read: usize = 0,

    pub fn init(bytes: []const u8) Reader {
        if (bytes.len < 7 or bytes[0] != magic) return .{ .bytes = "" };
        var r: Reader = .{
            .bytes = bytes,
            .span_count = std.mem.readInt(u16, bytes[1..3], .little),
            .feature_count = std.mem.readInt(u16, bytes[3..5], .little),
            .variation_count = std.mem.readInt(u16, bytes[5..7], .little),
            .pos = 7,
        };
        const settings = r.feature_count * 8 + r.variation_count * 8;
        if (r.pos + settings > bytes.len) return .{ .bytes = "" };
        r.pos += settings;
        return r;
    }

    pub fn feature(self: *const Reader, i: usize) Feature {
        const at = 7 + i * 8;
        return .{ .tag = self.bytes[at..][0..4].*, .value = std.mem.readInt(u32, self.bytes[at + 4 ..][0..4], .little) };
    }

    pub fn variation(self: *const Reader, i: usize) Variation {
        const at = 7 + self.feature_count * 8 + i * 8;
        return .{ .tag = self.bytes[at..][0..4].*, .value = @bitCast(std.mem.readInt(u32, self.bytes[at + 4 ..][0..4], .little)) };
    }

    fn take(self: *Reader, n: usize) ?[]const u8 {
        if (self.pos + n > self.bytes.len) return null;
        defer self.pos += n;
        return self.bytes[self.pos..][0..n];
    }

    fn int(self: *Reader, comptime T: type) ?T {
        const b = self.take(@sizeOf(T)) orelse return null;
        return std.mem.readInt(T, b[0..@sizeOf(T)], .little);
    }

    fn float(self: *Reader) ?f32 {
        return @bitCast(self.int(u32) orelse return null);
    }

    pub fn next(self: *Reader) ?Run {
        if (self.spans_read >= self.span_count) return null;
        const len = self.int(u32) orelse return null;
        const flags: Flags = @bitCast((self.take(1) orelse return null)[0]);
        var run: Run = .{ .start = self.text_pos, .end = self.text_pos + len, .underline = flags.underline, .strike = flags.strike };
        if (flags.weight) run.weight = self.int(u16) orelse return null;
        if (flags.italic_set) run.italic = flags.italic;
        if (flags.color) run.color = .{ .r = self.float() orelse return null, .g = self.float() orelse return null, .b = self.float() orelse return null, .a = self.float() orelse return null };
        if (flags.size) run.size = self.float() orelse return null;
        const fam_len = self.int(u16) orelse return null;
        const fam = self.take(fam_len) orelse return null;
        if (fam.len > 0) run.family = fam;
        if (flags.link) run.link = self.take(self.int(u16) orelse return null) orelse return null;
        self.text_pos += len;
        self.spans_read += 1;
        return run;
    }
};

/// The link run whose 1-based position is `tag` (the renderer's glyph tag).
pub fn linkOfTag(bytes: []const u8, tag: usize) ?[]const u8 {
    if (tag == 0) return null;
    var r = Reader.init(bytes);
    var i: usize = 1;
    while (r.next()) |run| : (i += 1) {
        if (i == tag) return run.link;
    }
    return null;
}

test "spans and font settings survive the round trip" {
    const a = std.testing.allocator;
    var out: std.ArrayList(u8) = .empty;
    defer out.deinit(a);
    const spans = [_]Span{
        .{ .text = "Read " },
        .{ .text = "the guide", .weight = 700, .italic = true, .color = .{ .r = 1, .g = 0, .b = 0.5 }, .size = 18, .family = "Serif", .underline = true, .link = "https://example.org/guide" },
        .{ .text = " now", .strike = true, .italic = false },
    };
    try encode(a, &out, &spans, &.{.{ .tag = "tnum".* }}, &.{.{ .tag = "wght".*, .value = 560 }});
    var r = Reader.init(out.items);
    try std.testing.expectEqual(3, r.span_count);
    try std.testing.expectEqualStrings("tnum", &r.feature(0).tag);
    try std.testing.expectEqual(560, r.variation(0).value);
    const first = r.next().?;
    try std.testing.expectEqual(0, first.start);
    try std.testing.expectEqual(5, first.end);
    try std.testing.expect(first.link == null and first.weight == null);
    const second = r.next().?;
    try std.testing.expectEqual(5, second.start);
    try std.testing.expectEqual(14, second.end);
    try std.testing.expectEqual(700, second.weight.?);
    try std.testing.expect(second.italic.? and second.underline and !second.strike);
    try std.testing.expectEqual(0.5, second.color.?.b);
    try std.testing.expectEqual(18, second.size.?);
    try std.testing.expectEqualStrings("Serif", second.family.?);
    try std.testing.expectEqualStrings("https://example.org/guide", second.link.?);
    const third = r.next().?;
    try std.testing.expect(third.strike and !third.italic.?);
    try std.testing.expect(r.next() == null);
    try std.testing.expectEqualStrings("https://example.org/guide", linkOfTag(out.items, 2).?);
    try std.testing.expect(linkOfTag(out.items, 1) == null);
    try std.testing.expect(linkOfTag(out.items, 0) == null);

    // Truncated or foreign bytes read as nothing.
    var short = Reader.init(out.items[0..3]);
    try std.testing.expect(short.next() == null);
    var cut = Reader.init(out.items[0 .. out.items.len - 3]);
    _ = cut.next();
    _ = cut.next();
    try std.testing.expect(cut.next() == null);
}
