//! Grid layout: the track templates `View.grid` takes, the placement of a
//! child in a grid, and their encoding.
//!
//! A template is a list of variable length, so it cannot be a property (a
//! property is at most 32 bytes). It travels the way rich text does: encoded
//! into bytes on the staged node, interned in the tree's text store, and
//! decoded by the layout bridge into track lists that zafi reads (spec/08,
//! spec/48: "grid with bounded min/ideal/max tracks and spans").
const std = @import("std");
const zafi = @import("zafi");

/// One bound of a track.
pub const Size = union(enum) {
    px: f32,
    /// A fraction of the grid's inner size: 0.5 is half.
    percent: f32,
    /// A share of the room left over, like CSS `fr`. Only meaningful as a maximum.
    fr: f32,
    auto,
    min_content,
    max_content,
    /// As large as the content wants, but no larger than this many pixels.
    /// Only meaningful as a maximum.
    fit_content: f32,

    fn eql(a: Size, b: Size) bool {
        if (std.meta.activeTag(a) != std.meta.activeTag(b)) return false;
        return switch (a) {
            .px => |v| v == b.px,
            .percent => |v| v == b.percent,
            .fr => |v| v == b.fr,
            .fit_content => |v| v == b.fit_content,
            else => true,
        };
    }
};

/// The size of one column or row: between `min` and `max`.
pub const Track = struct {
    min: Size = .auto,
    max: Size = .auto,

    pub const auto: Track = .{};
    pub const min_content: Track = .{ .min = .min_content, .max = .min_content };
    pub const max_content: Track = .{ .min = .max_content, .max = .max_content };

    pub fn px(v: f32) Track {
        return .{ .min = .{ .px = v }, .max = .{ .px = v } };
    }

    pub fn percent(v: f32) Track {
        return .{ .min = .{ .percent = v }, .max = .{ .percent = v } };
    }

    /// A share of the free room. Like CSS, the minimum is `auto`, so a track
    /// never gets narrower than its content; use `minmax(.{ .px = 0 }, .{ .fr = 1 })`
    /// for tracks that may.
    pub fn fr(v: f32) Track {
        return .{ .min = .auto, .max = .{ .fr = v } };
    }

    pub fn minmax(min: Size, max: Size) Track {
        return .{ .min = min, .max = max };
    }

    /// The content's width, but at most `limit` pixels.
    pub fn fitContent(limit: f32) Track {
        return .{ .min = .auto, .max = .{ .fit_content = limit } };
    }

    pub fn eql(a: Track, b: Track) bool {
        return a.min.eql(b.min) and a.max.eql(b.max);
    }
};

/// How often a `repeat` template repeats.
pub const Repeat = union(enum) {
    count: u16,
    /// As many as fit, keeping empty ones.
    auto_fill,
    /// As many as fit; empty ones collapse so the others share their room.
    auto_fit,
};

/// The columns or the rows of a grid.
pub const Template = union(enum) {
    /// No explicit tracks: children make rows (or columns) of `auto_rows` size.
    none,
    /// That many equal columns (or rows) that share the room: `1fr` each,
    /// allowed to shrink below their content.
    count: u16,
    /// These tracks, in order.
    tracks: []const Track,
    /// `tracks` repeated, like CSS `repeat(auto-fill, minmax(160px, 1fr))`.
    repeat: struct { times: Repeat, tracks: []const Track },

    /// Equal columns that share the room.
    pub fn equal(n: u16) Template {
        return .{ .count = n };
    }

    /// `tracks` repeated as often as they fit. With
    /// `&.{ .minmax(.{ .px = 160 }, .{ .fr = 1 }) }` it is the usual card gallery.
    pub fn autoFill(tracks: []const Track) Template {
        return .{ .repeat = .{ .times = .auto_fill, .tracks = tracks } };
    }
};

/// The order children fill a grid in when they are not placed.
pub const Flow = enum(u8) { row, column, row_dense, column_dense };

/// Where children sit inside their cell along the row.
pub const ItemAlign = enum(u8) { stretch, start, center, end };

/// Everything about a grid that is not a plain container option.
pub const Spec = struct {
    columns: Template = .none,
    rows: Template = .none,
    /// Size of the columns and rows made for children past the template.
    auto_columns: []const Track = &.{},
    auto_rows: []const Track = &.{},
    flow: Flow = .row,
    /// Space between columns, and between rows. Null takes `gap`.
    column_gap: ?f32 = null,
    row_gap: ?f32 = null,
    gap: f32 = 0,
    /// Where children sit horizontally inside their cell.
    justify_items: ItemAlign = .stretch,
};

/// Where a child goes in its grid. Lines count from 1 at the start edge;
/// negative numbers count from the end edge (-1 is the last line).
pub const Place = struct {
    column: ?i16 = null,
    row: ?i16 = null,
    column_span: u16 = 1,
    row_span: u16 = 1,

    pub fn isDefault(self: Place) bool {
        return self.column == null and self.row == null and self.column_span <= 1 and self.row_span <= 1;
    }

    /// As a property value: column, column span, row, row span. 0 is "auto".
    pub fn toRaw(self: Place) [4]f32 {
        return .{
            @floatFromInt(self.column orelse 0),
            @floatFromInt(@max(self.column_span, 1)),
            @floatFromInt(self.row orelse 0),
            @floatFromInt(@max(self.row_span, 1)),
        };
    }

    pub fn fromRaw(raw: [4]f32) Place {
        const c: i16 = @intFromFloat(raw[0]);
        const r: i16 = @intFromFloat(raw[2]);
        return .{
            .column = if (c == 0) null else c,
            .column_span = @intFromFloat(@max(raw[1], 1)),
            .row = if (r == 0) null else r,
            .row_span = @intFromFloat(@max(raw[3], 1)),
        };
    }

    fn line(start: ?i16, span: u16) zafi.Line(zafi.GridPlacement) {
        if (start) |s| return .{ .start = .{ .line = s }, .end = if (span > 1) .{ .span = span } else .auto };
        return .{ .start = if (span > 1) .{ .span = span } else .auto, .end = .auto };
    }

    pub fn columnLine(self: Place) zafi.Line(zafi.GridPlacement) {
        return line(self.column, self.column_span);
    }

    pub fn rowLine(self: Place) zafi.Line(zafi.GridPlacement) {
        return line(self.row, self.row_span);
    }
};

// ---- encoding ----
//
// version u8 = 1
// columns, rows: template
// auto_columns, auto_rows: u16 count, tracks
// flow u8, justify_items u8, column_gap f32, row_gap f32
//
// template: kind u8 (0 none, 1 count, 2 tracks, 3 repeat)
//   count: u16
//   tracks: u16 count, tracks
//   repeat: kind u8 (0 count, 1 auto_fill, 2 auto_fit), u16 n, u16 count, tracks
// track: min size, max size; size: kind u8, value f32

const version: u8 = 1;

pub const EncodeError = error{TooManyTracks};

/// The bytes for `spec`, written into `out`. 1 KiB fits about 100 tracks.
pub fn encode(spec: Spec, out: []u8) EncodeError![]const u8 {
    var w: Writer = .{ .buf = out };
    try w.byte(version);
    try encodeTemplate(&w, spec.columns);
    try encodeTemplate(&w, spec.rows);
    try encodeTracks(&w, spec.auto_columns);
    try encodeTracks(&w, spec.auto_rows);
    try w.byte(@intFromEnum(spec.flow));
    try w.byte(@intFromEnum(spec.justify_items));
    try w.float(spec.column_gap orelse spec.gap);
    try w.float(spec.row_gap orelse spec.gap);
    return out[0..w.len];
}

const Writer = struct {
    buf: []u8,
    len: usize = 0,

    fn byte(self: *Writer, b: u8) EncodeError!void {
        if (self.len >= self.buf.len) return error.TooManyTracks;
        self.buf[self.len] = b;
        self.len += 1;
    }

    fn short(self: *Writer, v: u16) EncodeError!void {
        try self.byte(@truncate(v));
        try self.byte(@truncate(v >> 8));
    }

    fn float(self: *Writer, v: f32) EncodeError!void {
        const bits: u32 = @bitCast(v);
        inline for (0..4) |i| try self.byte(@truncate(bits >> (i * 8)));
    }
};

fn encodeSize(w: *Writer, s: Size) EncodeError!void {
    try w.byte(@intFromEnum(std.meta.activeTag(s)));
    try w.float(switch (s) {
        .px => |v| v,
        .percent => |v| v,
        .fr => |v| v,
        .fit_content => |v| v,
        else => 0,
    });
}

fn encodeTracks(w: *Writer, tracks: []const Track) EncodeError!void {
    if (tracks.len > std.math.maxInt(u16)) return error.TooManyTracks;
    try w.short(@intCast(tracks.len));
    for (tracks) |t| {
        try encodeSize(w, t.min);
        try encodeSize(w, t.max);
    }
}

fn encodeTemplate(w: *Writer, t: Template) EncodeError!void {
    switch (t) {
        .none => try w.byte(0),
        .count => |n| {
            try w.byte(1);
            try w.short(n);
        },
        .tracks => |tracks| {
            try w.byte(2);
            try encodeTracks(w, tracks);
        },
        .repeat => |r| {
            try w.byte(3);
            switch (r.times) {
                .count => |n| {
                    try w.byte(0);
                    try w.short(n);
                },
                .auto_fill => {
                    try w.byte(1);
                    try w.short(0);
                },
                .auto_fit => {
                    try w.byte(2);
                    try w.short(0);
                },
            }
            try encodeTracks(w, r.tracks);
        },
    }
}

const Reader = struct {
    buf: []const u8,
    pos: usize = 0,

    fn byte(self: *Reader) error{Corrupt}!u8 {
        if (self.pos >= self.buf.len) return error.Corrupt;
        defer self.pos += 1;
        return self.buf[self.pos];
    }

    fn short(self: *Reader) error{Corrupt}!u16 {
        const lo = try self.byte();
        const hi = try self.byte();
        return @as(u16, lo) | (@as(u16, hi) << 8);
    }

    fn float(self: *Reader) error{Corrupt}!f32 {
        var bits: u32 = 0;
        inline for (0..4) |i| bits |= @as(u32, try self.byte()) << (i * 8);
        return @bitCast(bits);
    }

    fn size(self: *Reader) error{Corrupt}!Size {
        const tag = try self.byte();
        const v = try self.float();
        return switch (tag) {
            0 => .{ .px = v },
            1 => .{ .percent = v },
            2 => .{ .fr = v },
            3 => .auto,
            4 => .min_content,
            5 => .max_content,
            6 => .{ .fit_content = v },
            else => error.Corrupt,
        };
    }
};

/// A decoded grid, its track lists owned by the caller's allocator, in the
/// form zafi's style takes.
pub const Decoded = struct {
    columns: []zafi.GridTemplateComponent = &.{},
    rows: []zafi.GridTemplateComponent = &.{},
    auto_columns: []zafi.TrackSizingFunction = &.{},
    auto_rows: []zafi.TrackSizingFunction = &.{},
    /// Track lists inside `repeat` components, freed with the rest.
    repeated: [2][]zafi.TrackSizingFunction = .{ &.{}, &.{} },
    flow: Flow = .row,
    justify_items: ItemAlign = .stretch,
    column_gap: f32 = 0,
    row_gap: f32 = 0,

    pub fn deinit(self: *Decoded, allocator: std.mem.Allocator) void {
        allocator.free(self.columns);
        allocator.free(self.rows);
        allocator.free(self.auto_columns);
        allocator.free(self.auto_rows);
        for (self.repeated) |r| allocator.free(r);
        self.* = .{};
    }

    /// Put the grid into `style`. The slices stay owned by `self`, which must
    /// outlive the style's use (zafi copies the style, not its arrays).
    pub fn apply(self: *const Decoded, style: *zafi.Style) void {
        style.display = .grid;
        style.grid_template_columns = self.columns;
        style.grid_template_rows = self.rows;
        style.grid_auto_columns = self.auto_columns;
        style.grid_auto_rows = self.auto_rows;
        style.grid_auto_flow = switch (self.flow) {
            .row => .row,
            .column => .column,
            .row_dense => .row_dense,
            .column_dense => .column_dense,
        };
        style.justify_items = switch (self.justify_items) {
            .stretch => .STRETCH,
            .start => .START,
            .center => .CENTER,
            .end => .END,
        };
        style.gap = .{
            .width = zafi.LengthPercentage.length(self.column_gap),
            .height = zafi.LengthPercentage.length(self.row_gap),
        };
    }
};

fn minOf(s: Size) zafi.MinTrackSizingFunction {
    const Min = zafi.MinTrackSizingFunction;
    return switch (s) {
        .px => |v| Min.length(v),
        .percent => |v| Min.percent(v),
        // A share or a content limit says nothing about the least size.
        .fr, .fit_content, .auto => Min.auto,
        .min_content => Min.min_content,
        .max_content => Min.max_content,
    };
}

fn maxOf(s: Size) zafi.MaxTrackSizingFunction {
    const Max = zafi.MaxTrackSizingFunction;
    return switch (s) {
        .px => |v| Max.length(v),
        .percent => |v| Max.percent(v),
        .fr => |v| Max.fr(v),
        .auto => Max.auto,
        .min_content => Max.min_content,
        .max_content => Max.max_content,
        .fit_content => |v| Max.fit_content_length(v),
    };
}

pub fn trackToZafi(t: Track) zafi.TrackSizingFunction {
    return .{ .min = minOf(t.min), .max = maxOf(t.max) };
}

fn readTracks(r: *Reader, allocator: std.mem.Allocator) ![]zafi.TrackSizingFunction {
    const n = try r.short();
    const out = try allocator.alloc(zafi.TrackSizingFunction, n);
    errdefer allocator.free(out);
    for (out) |*t| {
        const min = try r.size();
        const max = try r.size();
        t.* = trackToZafi(.{ .min = min, .max = max });
    }
    return out;
}

fn readTemplate(r: *Reader, allocator: std.mem.Allocator, repeated: *[]zafi.TrackSizingFunction) ![]zafi.GridTemplateComponent {
    switch (try r.byte()) {
        0 => return &.{},
        1 => {
            const n = try r.short();
            const out = try allocator.alloc(zafi.GridTemplateComponent, n);
            // Equal shares that may shrink below their content, so `count`
            // columns are always the same width.
            for (out) |*c| c.* = .{ .single = trackToZafi(.minmax(.{ .px = 0 }, .{ .fr = 1 })) };
            return out;
        },
        2 => {
            const tracks = try readTracks(r, allocator);
            defer allocator.free(tracks);
            const out = try allocator.alloc(zafi.GridTemplateComponent, tracks.len);
            for (out, tracks) |*c, t| c.* = .{ .single = t };
            return out;
        },
        3 => {
            const kind = try r.byte();
            const n = try r.short();
            const tracks = try readTracks(r, allocator);
            errdefer allocator.free(tracks);
            const out = try allocator.alloc(zafi.GridTemplateComponent, 1);
            out[0] = .{ .repeat = .{
                .count = switch (kind) {
                    0 => .{ .count = @max(n, 1) },
                    1 => .auto_fill,
                    2 => .auto_fit,
                    else => return error.Corrupt,
                },
                .tracks = tracks,
            } };
            repeated.* = tracks;
            return out;
        },
        else => return error.Corrupt,
    }
}

/// Decode what `encode` wrote. Every slice in the result is allocated with
/// `allocator`; free it with `Decoded.deinit`.
pub fn decode(bytes: []const u8, allocator: std.mem.Allocator) !Decoded {
    var r: Reader = .{ .buf = bytes };
    if (try r.byte() != version) return error.Corrupt;
    var d: Decoded = .{};
    errdefer d.deinit(allocator);
    d.columns = try readTemplate(&r, allocator, &d.repeated[0]);
    d.rows = try readTemplate(&r, allocator, &d.repeated[1]);
    d.auto_columns = try readTracks(&r, allocator);
    d.auto_rows = try readTracks(&r, allocator);
    d.flow = std.enums.fromInt(Flow, try r.byte()) orelse return error.Corrupt;
    d.justify_items = std.enums.fromInt(ItemAlign, try r.byte()) orelse return error.Corrupt;
    d.column_gap = try r.float();
    d.row_gap = try r.float();
    return d;
}

test "a grid spec survives encoding" {
    const a = std.testing.allocator;
    var buf: [256]u8 = undefined;
    const bytes = try encode(.{
        .columns = .{ .tracks = &.{ .px(120), .fr(1), .minmax(.{ .px = 80 }, .{ .fr = 2 }), .fitContent(200) } },
        .rows = .{ .repeat = .{ .times = .auto_fill, .tracks = &.{.minmax(.{ .px = 40 }, .auto)} } },
        .auto_rows = &.{.px(30)},
        .flow = .column_dense,
        .gap = 8,
        .row_gap = 4,
        .justify_items = .center,
    }, &buf);
    var d = try decode(bytes, a);
    defer d.deinit(a);
    try std.testing.expectEqual(@as(usize, 4), d.columns.len);
    try std.testing.expectEqual(@as(usize, 1), d.rows.len);
    try std.testing.expect(d.rows[0] == .repeat);
    try std.testing.expect(d.rows[0].repeat.count == .auto_fill);
    try std.testing.expectEqual(@as(usize, 1), d.auto_rows.len);
    try std.testing.expectEqual(@as(usize, 0), d.auto_columns.len);
    try std.testing.expectEqual(Flow.column_dense, d.flow);
    try std.testing.expectEqual(@as(f32, 8), d.column_gap);
    try std.testing.expectEqual(@as(f32, 4), d.row_gap);
    try std.testing.expectEqual(ItemAlign.center, d.justify_items);
    try std.testing.expect(std.meta.eql(d.columns[0].single, trackToZafi(.px(120))));
}

test "a grid spec that does not fit is refused, and bad bytes do not decode" {
    var tiny: [4]u8 = undefined;
    try std.testing.expectError(error.TooManyTracks, encode(.{ .columns = .{ .count = 3 } }, &tiny));
    try std.testing.expectError(error.Corrupt, decode(&.{ 9, 0 }, std.testing.allocator));
    try std.testing.expectError(error.Corrupt, decode(&.{ 1, 7 }, std.testing.allocator));
}

test "placement round-trips through a property value" {
    const p: Place = .{ .column = 2, .row = -1, .column_span = 3 };
    const back = Place.fromRaw(p.toRaw());
    try std.testing.expectEqual(p, back);
    try std.testing.expect((Place{}).isDefault());
    try std.testing.expect(back.columnLine().start.line == 2);
    try std.testing.expect(back.columnLine().end.span == 3);
}
