//! The visual side of a multi-line editor (spec/49-text-engine.md): where
//! each visual line starts and ends in the text, where the caret can stop on
//! it, and the moves that need geometry (Up and Down keeping a goal column,
//! Home and End per visual line, PageUp and PageDown, hits from a point,
//! selection rectangles per line).
//!
//! The text itself and every edit stay in `text_field.TextField`; this file
//! never mutates text. A `Layout` is rebuilt from the shaped buffer after the
//! text or the width changes, so it always describes exactly what is drawn.
//!
//! Offsets are UTF-8 byte offsets into the text the layout was built from.
//! A byte offset where a line is soft-wrapped has two places on screen: the
//! end of the upper line and the start of the lower one. `Affinity` says
//! which (`upstream` is the end of the upper line).
const std = @import("std");
const cozmic = @import("cozmic");
const text_field = @import("text_field.zig");

pub const Affinity = text_field.Affinity;

pub const Caret = struct {
    offset: usize,
    affinity: Affinity = .downstream,
};

/// A place the caret can stand on a line, at a grapheme boundary.
pub const Stop = struct {
    /// Bytes after the line's start, so lines can move without touching this.
    offset: u32,
    x: f32,
};

pub const Line = struct {
    /// Byte range in the text. `end` excludes the hard break that ends it.
    start: usize,
    end: usize,
    top: f32,
    height: f32,
    /// Widest point of the line's glyphs.
    width: f32,
    stops_start: u32,
    stops_len: u32,
    /// Ends at a hard break or the end of the text, not at a soft wrap.
    hard: bool,
};

pub const Rect = struct {
    x: f32,
    y: f32,
    width: f32,
    height: f32,
};

pub const Layout = struct {
    lines: std.ArrayList(Line) = .empty,
    stops: std.ArrayList(Stop) = .empty,
    /// Total height of all lines, and the widest line.
    height: f32 = 0,
    width: f32 = 0,
    /// Height of an empty line, used before anything is shaped.
    line_height: f32 = 20,

    pub fn deinit(self: *Layout, allocator: std.mem.Allocator) void {
        self.lines.deinit(allocator);
        self.stops.deinit(allocator);
        self.* = undefined;
    }

    pub fn clear(self: *Layout) void {
        self.lines.clearRetainingCapacity();
        self.stops.clearRetainingCapacity();
        self.height = 0;
        self.width = 0;
    }

    pub const LineSpec = struct {
        start: usize,
        end: usize,
        top: f32,
        height: f32,
        width: f32 = 0,
        hard: bool,
    };

    /// Add the next line. Stops must be in offset order and cover the whole
    /// line, from its start (0) to its end.
    pub fn appendLine(self: *Layout, allocator: std.mem.Allocator, spec: LineSpec, line_stops: []const Stop) !void {
        try self.stops.ensureUnusedCapacity(allocator, line_stops.len);
        try self.lines.ensureUnusedCapacity(allocator, 1);
        const first: u32 = @intCast(self.stops.items.len);
        self.stops.appendSliceAssumeCapacity(line_stops);
        var widest = spec.width;
        for (line_stops) |s| widest = @max(widest, s.x);
        self.lines.appendAssumeCapacity(.{
            .start = spec.start,
            .end = spec.end,
            .top = spec.top,
            .height = spec.height,
            .width = widest,
            .stops_start = first,
            .stops_len = @intCast(line_stops.len),
            .hard = spec.hard,
        });
        self.height = @max(self.height, spec.top + spec.height);
        self.width = @max(self.width, widest);
    }

    pub fn stopsOf(self: *const Layout, line: Line) []const Stop {
        return self.stops.items[line.stops_start..][0..line.stops_len];
    }

    pub fn textEnd(self: *const Layout) usize {
        if (self.lines.items.len == 0) return 0;
        return self.lines.items[self.lines.items.len - 1].end;
    }

    /// The visual line the caret stands on.
    pub fn lineIndexOf(self: *const Layout, caret: Caret) usize {
        const lines = self.lines.items;
        if (lines.len == 0) return 0;
        // Binary search for the last line starting at or before the offset.
        var lo: usize = 0;
        var hi: usize = lines.len;
        while (hi - lo > 1) {
            const mid = lo + (hi - lo) / 2;
            if (lines[mid].start <= caret.offset) lo = mid else hi = mid;
        }
        // Several lines may start at the same offset only when they are
        // empty, which cannot happen for soft wraps; take the last.
        const i = lo;
        if (caret.affinity == .upstream and i > 0 and lines[i].start == caret.offset and
            !lines[i - 1].hard and lines[i - 1].end == caret.offset)
        {
            return i - 1;
        }
        return i;
    }

    /// The horizontal position of the caret on its line.
    pub fn caretX(self: *const Layout, caret: Caret) f32 {
        if (self.lines.items.len == 0) return 0;
        const line = self.lines.items[self.lineIndexOf(caret)];
        return xInLine(self.stopsOf(line), caret.offset -| line.start);
    }

    /// Caret rectangle, one unit wide, in layout coordinates.
    pub fn caretRect(self: *const Layout, caret: Caret) Rect {
        if (self.lines.items.len == 0) return .{ .x = 0, .y = 0, .width = 1, .height = self.line_height };
        const line = self.lines.items[self.lineIndexOf(caret)];
        return .{ .x = xInLine(self.stopsOf(line), caret.offset -| line.start), .y = line.top, .width = 1, .height = line.height };
    }

    /// The caret nearest to `x` on line `index`.
    pub fn caretInLine(self: *const Layout, index: usize, x: f32) Caret {
        if (self.lines.items.len == 0) return .{ .offset = 0 };
        const line = self.lines.items[@min(index, self.lines.items.len - 1)];
        const line_stops = self.stopsOf(line);
        var best: usize = line.start;
        var best_d = std.math.inf(f32);
        for (line_stops) |s| {
            const d = @abs(s.x - x);
            if (d < best_d) {
                best_d = d;
                best = line.start + s.offset;
            }
        }
        return self.caretAtLineOffset(line, best);
    }

    fn caretAtLineOffset(self: *const Layout, line: Line, offset: usize) Caret {
        _ = self;
        // The end of a soft-wrapped line is drawn where the line ends, not at
        // the start of the next one.
        const affinity: Affinity = if (offset == line.end and !line.hard and line.end > line.start) .upstream else .downstream;
        return .{ .offset = offset, .affinity = affinity };
    }

    /// The line under `y`, clamped to the first and last line.
    pub fn lineAtY(self: *const Layout, y: f32) usize {
        const lines = self.lines.items;
        if (lines.len == 0) return 0;
        if (y < lines[0].top) return 0;
        // The last line that starts at or above `y`.
        var lo: usize = 0;
        var hi: usize = lines.len;
        while (hi - lo > 1) {
            const mid = lo + (hi - lo) / 2;
            if (lines[mid].top <= y) lo = mid else hi = mid;
        }
        return lo;
    }

    /// The caret for a point in layout coordinates.
    pub fn hit(self: *const Layout, x: f32, y: f32) Caret {
        return self.caretInLine(self.lineAtY(y), x);
    }

    /// Move `lines` visual lines up (negative) or down, aiming for `goal_x`.
    /// Past the first line the caret goes to the start of the text, past the
    /// last to its end, as in most editors.
    pub fn moveVertical(self: *const Layout, caret: Caret, goal_x: f32, lines: isize) Caret {
        const count = self.lines.items.len;
        if (count == 0) return .{ .offset = 0 };
        const here: isize = @intCast(self.lineIndexOf(caret));
        const target = here + lines;
        if (target < 0) return .{ .offset = self.lines.items[0].start };
        if (target >= @as(isize, @intCast(count))) {
            const last = self.lines.items[count - 1];
            return .{ .offset = last.end };
        }
        return self.caretInLine(@intCast(target), goal_x);
    }

    /// Move by a page of `page_height`, keeping `goal_x`.
    pub fn movePage(self: *const Layout, caret: Caret, goal_x: f32, page_height: f32, down: bool) Caret {
        if (self.lines.items.len == 0) return .{ .offset = 0 };
        const here = self.lines.items[self.lineIndexOf(caret)];
        const step = @max(page_height, here.height);
        const y = if (down) here.top + here.height * 0.5 + step else here.top + here.height * 0.5 - step;
        if (y < 0) return .{ .offset = self.lines.items[0].start };
        if (y >= self.height) return .{ .offset = self.textEnd() };
        return self.caretInLine(self.lineAtY(y), goal_x);
    }

    /// Start of the visual line the caret is on.
    pub fn lineStart(self: *const Layout, caret: Caret) Caret {
        if (self.lines.items.len == 0) return .{ .offset = 0 };
        return .{ .offset = self.lines.items[self.lineIndexOf(caret)].start };
    }

    /// End of the visual line the caret is on; at a soft wrap the caret
    /// stays drawn on this line.
    pub fn lineEnd(self: *const Layout, caret: Caret) Caret {
        if (self.lines.items.len == 0) return .{ .offset = 0 };
        const line = self.lines.items[self.lineIndexOf(caret)];
        return self.caretAtLineOffset(line, line.end);
    }

    /// Byte range of the hard line (paragraph) around `offset`.
    pub fn paragraphAt(self: *const Layout, offset: usize) struct { start: usize, end: usize } {
        const lines = self.lines.items;
        if (lines.len == 0) return .{ .start = 0, .end = 0 };
        var i = self.lineIndexOf(.{ .offset = offset });
        var first = i;
        while (first > 0 and !lines[first - 1].hard) first -= 1;
        while (i + 1 < lines.len and !lines[i].hard) i += 1;
        return .{ .start = lines[first].start, .end = lines[i].end };
    }

    /// Selection rectangles, one per visual line the range touches. A range
    /// that runs on past a hard break shows a little of the break selected.
    pub fn selectionRects(self: *const Layout, allocator: std.mem.Allocator, start: usize, end: usize, out: *std.ArrayList(Rect)) !void {
        return self.visibleSelectionRects(allocator, start, end, .{ 0, std.math.inf(f32) }, out);
    }

    /// `selectionRects` for the lines between two heights only.
    pub fn visibleSelectionRects(self: *const Layout, allocator: std.mem.Allocator, start: usize, end: usize, visible: [2]f32, out: *std.ArrayList(Rect)) !void {
        if (end <= start or self.lines.items.len == 0) return;
        const from = @max(self.lineAtY(visible[0]), self.lineIndexOf(.{ .offset = start }) -| 1);
        for (self.lines.items[from..], from..) |line, i| {
            if (line.top > visible[1]) break;
            if (line.end < start) continue;
            if (line.start > end or (line.start == end and end > start)) break;
            const line_stops = self.stopsOf(line);
            const a = @max(start, line.start);
            const b = @min(end, line.end);
            var x0 = xInLine(line_stops, a - line.start);
            var x1 = xInLine(line_stops, b -| line.start);
            if (x1 < x0) std.mem.swap(f32, &x0, &x1);
            const runs_on = end > line.end and i + 1 < self.lines.items.len;
            if (runs_on and line.hard) x1 += line.height * 0.3;
            if (x1 - x0 <= 0 and !runs_on) continue;
            try out.append(allocator, .{ .x = x0, .y = line.top, .width = x1 - x0, .height = line.height });
        }
    }

    /// Build the layout from a shaped cozmic buffer of `text`.
    pub fn fromBuffer(self: *Layout, allocator: std.mem.Allocator, buffer: *const cozmic.Buffer, text: []const u8, line_height: f32) !void {
        self.clear();
        errdefer self.clear();
        self.line_height = line_height;
        try self.lines.ensureTotalCapacity(allocator, buffer.lines.items.len);
        try self.stops.ensureTotalCapacity(allocator, text.len + buffer.lines.items.len);
        var start: usize = 0;
        for (buffer.lines.items) |*line| {
            if (!try self.appendHardLine(allocator, line, start)) break;
            start += line.textSlice().len + line.ending.asStr().len;
        }
        // Lines cozmic did not lay out (nothing shaped yet) still need a
        // place for the caret.
        if (self.lines.items.len == 0) {
            try self.appendLine(allocator, .{ .start = 0, .end = 0, .top = 0, .height = line_height, .hard = true }, &.{.{ .offset = 0, .x = 0 }});
        }
        self.settle(0);
    }

    /// Follow an edit that turned hard lines `[first, old_end)` of the buffer
    /// this was built from into `[first, new_end)`, leaving the others alone.
    /// The result is what `fromBuffer` gives.
    pub fn replaceLines(self: *Layout, allocator: std.mem.Allocator, buffer: *const cozmic.Buffer, first: usize, old_end: usize, new_end: usize) !void {
        const lines = self.lines.items;
        // The visual lines of the hard lines that go.
        var hard: usize = 0;
        var a: usize = 0;
        while (a < lines.len and hard < first) : (a += 1) hard += @intFromBool(lines[a].hard);
        var b = a;
        while (b < lines.len and hard < old_end) : (b += 1) hard += @intFromBool(lines[b].hard);
        if (first == old_end and first == new_end) return;

        var start: usize = 0;
        for (buffer.lines.items[0..first]) |*l| start += l.textSlice().len + l.ending.asStr().len;
        var fresh: Layout = .{ .line_height = self.line_height };
        defer fresh.deinit(allocator);
        for (buffer.lines.items[first..new_end]) |*line| {
            _ = try fresh.appendHardLine(allocator, line, start);
            start += line.textSlice().len + line.ending.asStr().len;
        }

        const stops_a: u32 = if (a < lines.len) lines[a].stops_start else @intCast(self.stops.items.len);
        const stops_b: u32 = if (b < lines.len) lines[b].stops_start else @intCast(self.stops.items.len);
        const old_start = if (b < lines.len) lines[b].start else start;
        const new_stops: u32 = @intCast(fresh.stops.items.len);
        try self.lines.ensureUnusedCapacity(allocator, fresh.lines.items.len);
        try self.stops.ensureUnusedCapacity(allocator, new_stops);
        for (fresh.lines.items) |*l| l.stops_start += stops_a;
        self.stops.replaceRangeAssumeCapacity(stops_a, stops_b - stops_a, fresh.stops.items);
        self.lines.replaceRangeAssumeCapacity(a, b - a, fresh.lines.items);
        for (self.lines.items[a + fresh.lines.items.len ..]) |*l| {
            l.start = l.start - old_start + start;
            l.end = l.end - old_start + start;
            l.stops_start = l.stops_start - stops_b + stops_a + new_stops;
        }
        self.settle(a);
    }

    /// Stack the lines from `from` on, and measure the whole.
    fn settle(self: *Layout, from: usize) void {
        var top: f32 = if (from > 0) self.lines.items[from - 1].top + self.lines.items[from - 1].height else 0;
        for (self.lines.items[from..]) |*l| {
            l.top = top;
            top += l.height;
        }
        self.height = top;
        self.width = 0;
        for (self.lines.items) |l| self.width = @max(self.width, l.width);
    }

    /// Add the visual lines of one hard line that starts at byte `base`.
    /// `settle` places them. False when the line has no layout.
    fn appendHardLine(self: *Layout, allocator: std.mem.Allocator, line: *const cozmic.BufferLine, base: usize) !bool {
        const rows = line.layoutOpt() orelse return false;
        const text = line.textSlice();
        // The first character start after the last stop.
        var characters = cozmic.unicode.graphemeIndices(text);
        var ahead: usize = 0;
        var from: usize = 0;
        for (rows, 0..) |*row, i| {
            const glyphs = row.glyphs.items;
            const last = i + 1 == rows.len;
            var to = from;
            for (glyphs) |g| to = @max(to, @min(g.end, text.len));
            if (last) to = text.len;
            const first_stop: u32 = @intCast(self.stops.items.len);
            var widest = row.w;
            var off = from;
            var near: usize = 0;
            while (true) {
                const x = glyphCaretX(glyphs, off, &near);
                widest = @max(widest, x);
                try self.stops.append(allocator, .{ .offset = @intCast(off - from), .x = x });
                if (off >= to) break;
                while (ahead <= off) ahead = characters.next() orelse text.len;
                off = @min(to, ahead);
            }
            const lh = row.line_height_opt orelse 0;
            try self.lines.append(allocator, .{
                .start = base + from,
                .end = base + to,
                .top = 0,
                .height = if (lh > 0) lh else self.line_height,
                .width = widest,
                .stops_start = first_stop,
                .stops_len = @intCast(self.stops.items.len - first_stop),
                .hard = last,
            });
            from = to;
        }
        return true;
    }
};

/// The x of `offset`, counted from the line's start, interpolating inside a grapheme.
fn xInLine(line_stops: []const Stop, offset: usize) f32 {
    if (line_stops.len == 0) return 0;
    if (offset <= line_stops[0].offset) return line_stops[0].x;
    for (line_stops[1..], 1..) |s, i| {
        if (offset == s.offset) return s.x;
        if (offset < s.offset) {
            const p = line_stops[i - 1];
            const span: f32 = @floatFromInt(s.offset - p.offset);
            const frac: f32 = @as(f32, @floatFromInt(offset - p.offset)) / span;
            return p.x + (s.x - p.x) * frac;
        }
    }
    return line_stops[line_stops.len - 1].x;
}

/// The x of byte `rel` (relative to the hard line) among a visual line's
/// glyphs, taking right-to-left ones into account and splitting ligatures
/// evenly. `near` is where the last call found its glyph: callers go through
/// the text in order, so the next one is usually there or right after it.
fn glyphCaretX(glyphs: []const cozmic.LayoutGlyph, rel: usize, near: *usize) f32 {
    for (0..glyphs.len) |n| {
        const i = if (near.* + n < glyphs.len) near.* + n else near.* + n - glyphs.len;
        const g = &glyphs[i];
        if (g.start <= rel and rel < g.end) {
            near.* = i;
            const span: f32 = @floatFromInt(g.end - g.start);
            const frac: f32 = @as(f32, @floatFromInt(rel - g.start)) / span;
            return if (g.level % 2 == 1) g.x + g.w * (1 - frac) else g.x + g.w * frac;
        }
    }
    // The end of the run: after the logically last glyph.
    var found = false;
    var x: f32 = 0;
    for (glyphs) |g| {
        if (g.end != rel) continue;
        const edge = if (g.level % 2 == 1) g.x else g.x + g.w;
        x = if (found) @max(x, edge) else edge;
        found = true;
    }
    if (found) return x;
    if (glyphs.len == 0) return 0;
    // An offset before every glyph (a wrapped line's start).
    var min_x: f32 = std.math.inf(f32);
    for (glyphs) |g| min_x = @min(min_x, g.x);
    return min_x;
}

// ---- tests ----

/// A monospace layout for tests: each byte is one column `adv` wide, lines
/// wrap at spaces (or anywhere in a too-long word) after `cols` columns.
/// Graphemes are approximated by UTF-8 code points.
pub fn layoutMonospace(allocator: std.mem.Allocator, out: *Layout, text: []const u8, cols: usize, adv: f32, line_height: f32) !void {
    out.clear();
    out.line_height = line_height;
    var stops: std.ArrayList(Stop) = .empty;
    defer stops.deinit(allocator);
    var top: f32 = 0;
    var para_start: usize = 0;
    while (true) {
        const para_end = std.mem.indexOfScalarPos(u8, text, para_start, '\n') orelse text.len;
        var start = para_start;
        while (true) {
            // Find the wrap point: up to `cols` code points.
            var end = start;
            var n: usize = 0;
            var last_space: ?usize = null;
            while (end < para_end and n < cols) {
                if (text[end] == ' ') last_space = end + 1;
                end += std.unicode.utf8ByteSequenceLength(text[end]) catch 1;
                n += 1;
            }
            if (end < para_end) {
                // Keep a trailing space on the upper line.
                if (text[end] == ' ') {
                    end += 1;
                } else if (last_space) |s| end = s;
            }
            stops.clearRetainingCapacity();
            var o = start;
            var col: f32 = 0;
            while (true) {
                try stops.append(allocator, .{ .offset = @intCast(o - start), .x = col * adv });
                if (o >= end) break;
                o += std.unicode.utf8ByteSequenceLength(text[o]) catch 1;
                col += 1;
            }
            const hard = end >= para_end;
            try out.appendLine(allocator, .{ .start = start, .end = end, .top = top, .height = line_height, .hard = hard }, stops.items);
            top += line_height;
            if (hard) break;
            start = end;
        }
        if (para_end >= text.len) break;
        para_start = para_end + 1;
    }
}

test "lines, soft wraps and affinity" {
    const a = std.testing.allocator;
    var lay: Layout = .{};
    defer lay.deinit(a);
    // "hello world" wraps after "hello " at five columns; "x" is its own paragraph.
    try layoutMonospace(a, &lay, "hello world\nx", 6, 10, 20);
    try std.testing.expectEqual(3, lay.lines.items.len);
    try std.testing.expectEqual(6, lay.lines.items[0].end);
    try std.testing.expect(!lay.lines.items[0].hard);
    try std.testing.expectEqual(6, lay.lines.items[1].start);
    try std.testing.expectEqual(12, lay.lines.items[2].start);

    // Offset 6 is both the end of line 0 and the start of line 1.
    try std.testing.expectEqual(0, lay.lineIndexOf(.{ .offset = 6, .affinity = .upstream }));
    try std.testing.expectEqual(1, lay.lineIndexOf(.{ .offset = 6, .affinity = .downstream }));
    try std.testing.expectEqual(60, lay.caretX(.{ .offset = 6, .affinity = .upstream }));
    try std.testing.expectEqual(0, lay.caretX(.{ .offset = 6, .affinity = .downstream }));

    // End on a wrapped line stays on it; Home goes to its start.
    const e = lay.lineEnd(.{ .offset = 2 });
    try std.testing.expectEqual(6, e.offset);
    try std.testing.expectEqual(Affinity.upstream, e.affinity);
    try std.testing.expectEqual(0, lay.lineIndexOf(e));
    try std.testing.expectEqual(6, lay.lineStart(.{ .offset = 9 }).offset);
    // End on the last line of a paragraph is its hard end.
    const e2 = lay.lineEnd(.{ .offset = 8 });
    try std.testing.expectEqual(11, e2.offset);
    try std.testing.expectEqual(Affinity.downstream, e2.affinity);

    // A hit at the right of the first line lands upstream.
    const h = lay.hit(100, 5);
    try std.testing.expectEqual(6, h.offset);
    try std.testing.expectEqual(Affinity.upstream, h.affinity);
    try std.testing.expectEqual(12, lay.hit(3, 45).offset);
    try std.testing.expectEqual(13, lay.hit(30, 500).offset);
}

test "vertical moves keep the goal column and clamp at the ends" {
    const a = std.testing.allocator;
    var lay: Layout = .{};
    defer lay.deinit(a);
    try layoutMonospace(a, &lay, "abcdef\nab\nabcdef", 80, 10, 20);
    var c: Caret = .{ .offset = 5 };
    const goal = lay.caretX(c);
    c = lay.moveVertical(c, goal, 1);
    try std.testing.expectEqual(9, c.offset); // end of the short line
    c = lay.moveVertical(c, goal, 1);
    try std.testing.expectEqual(15, c.offset); // column 5 again
    c = lay.moveVertical(c, goal, 1);
    try std.testing.expectEqual(16, c.offset); // past the last line: text end
    c = lay.moveVertical(.{ .offset = 3 }, 30, -1);
    try std.testing.expectEqual(0, c.offset); // past the first line: text start

    try std.testing.expectEqual(14, lay.movePage(.{ .offset = 4 }, 40, 40, true).offset);
    try std.testing.expectEqual(16, lay.movePage(.{ .offset = 4 }, 40, 400, true).offset);
    try std.testing.expectEqual(0, lay.movePage(.{ .offset = 14 }, 40, 400, false).offset);
}

test "selection rectangles are per line and show a selected break" {
    const a = std.testing.allocator;
    var lay: Layout = .{};
    defer lay.deinit(a);
    try layoutMonospace(a, &lay, "abc\ndef\ngh", 80, 10, 20);
    var rects: std.ArrayList(Rect) = .empty;
    defer rects.deinit(a);
    try lay.selectionRects(a, 1, 9, &rects);
    try std.testing.expectEqual(3, rects.items.len);
    try std.testing.expectEqual(10, rects.items[0].x);
    try std.testing.expectEqual(26, rects.items[0].width); // two columns and a bit of the break
    try std.testing.expectEqual(20, rects.items[1].y);
    try std.testing.expectEqual(36, rects.items[1].width);
    try std.testing.expectEqual(10, rects.items[2].width);
    rects.clearRetainingCapacity();
    try lay.selectionRects(a, 4, 7, &rects);
    try std.testing.expectEqual(1, rects.items.len);
    const p = lay.paragraphAt(5);
    try std.testing.expectEqual(4, p.start);
    try std.testing.expectEqual(7, p.end);
}

test "multi-byte text: stops sit on character boundaries" {
    const a = std.testing.allocator;
    var lay: Layout = .{};
    defer lay.deinit(a);
    try layoutMonospace(a, &lay, "日本語\nzé", 80, 10, 20);
    try std.testing.expectEqual(9, lay.lines.items[0].end);
    try std.testing.expectEqual(4, lay.stopsOf(lay.lines.items[0]).len);
    try std.testing.expectEqual(3, lay.hit(14, 5).offset);
    try std.testing.expectEqual(20, lay.caretX(.{ .offset = 6 }));
    const down = lay.moveVertical(.{ .offset = 3 }, 10, 1);
    try std.testing.expectEqual(11, down.offset);
    try std.testing.expectEqual(13, lay.lineEnd(down).offset);
}
