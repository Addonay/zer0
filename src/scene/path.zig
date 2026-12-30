//! Vector path commands (`move`, `line`, `quad`, `cubic`, `close`), error-
//! bounded de Casteljau flattening in device pixels, degenerate segment
//! culling, dash subdivision, miter limit check, nonzero/even-odd fill tests,
//! and tolerance-class cache keying (spec/15-rendering.md).
const std = @import("std");
const errors = @import("errors.zig");

pub const FillRule = enum(u8) { nonzero, even_odd };
pub const LineCap = enum(u8) { butt, round, square };
pub const LineJoin = enum(u8) { miter, round, bevel };

pub const Pt = struct {
    x: f32,
    y: f32,
};

/// How a `path_stroke` op is outlined. The width is the op's `border_width`.
/// `dash` lengths alternate on and off, starting with on; borrowed like the
/// path through frame preparation.
pub const StrokeStyle = struct {
    cap: LineCap = .butt,
    join: LineJoin = .miter,
    miter_limit: f32 = 4,
    dash: []const f32 = &.{},
    dash_offset: f32 = 0,
};

pub const Command = union(enum) {
    move_to: Pt,
    line_to: Pt,
    quad_to: struct { c: Pt, p: Pt },
    cubic_to: struct { c1: Pt, c2: Pt, p: Pt },
    close,
};

pub const ToleranceClass = enum(u8) {
    coarse = 0, // 0.5 px
    standard = 1, // 0.25 px
    fine = 2, // 0.1 px

    pub fn errorPx(self: ToleranceClass) f32 {
        return switch (self) {
            .coarse => 0.5,
            .standard => 0.25,
            .fine => 0.1,
        };
    }
};

pub const Path2D = struct {
    allocator: std.mem.Allocator,
    commands: std.ArrayList(Command) = .empty,
    fill_rule: FillRule = .nonzero,

    pub fn init(allocator: std.mem.Allocator) Path2D {
        return .{ .allocator = allocator };
    }

    pub fn deinit(self: *Path2D) void {
        self.commands.deinit(self.allocator);
        self.* = undefined;
    }

    pub fn moveTo(self: *Path2D, x: f32, y: f32) !void {
        try self.commands.append(self.allocator, .{ .move_to = .{ .x = x, .y = y } });
    }
    pub fn lineTo(self: *Path2D, x: f32, y: f32) !void {
        try self.commands.append(self.allocator, .{ .line_to = .{ .x = x, .y = y } });
    }
    pub fn quadTo(self: *Path2D, cx: f32, cy: f32, x: f32, y: f32) !void {
        try self.commands.append(self.allocator, .{ .quad_to = .{ .c = .{ .x = cx, .y = cy }, .p = .{ .x = x, .y = y } } });
    }
    pub fn cubicTo(self: *Path2D, c1x: f32, c1y: f32, c2x: f32, c2y: f32, x: f32, y: f32) !void {
        try self.commands.append(self.allocator, .{ .cubic_to = .{
            .c1 = .{ .x = c1x, .y = c1y },
            .c2 = .{ .x = c2x, .y = c2y },
            .p = .{ .x = x, .y = y },
        } });
    }
    pub fn close(self: *Path2D) !void {
        try self.commands.append(self.allocator, .close);
    }

    /// Flatten into polyline vertices with bounded subdivision depth and device-pixel
    /// error tolerance (`spec/15-rendering.md`).
    pub fn flatten(
        self: *const Path2D,
        allocator: std.mem.Allocator,
        tol: ToleranceClass,
        scale: f32,
        out_points: *std.ArrayList(Pt),
        out_contours: *std.ArrayList(usize),
    ) errors.Error!void {
        out_points.clearRetainingCapacity();
        out_contours.clearRetainingCapacity();
        const eff_tol = @max(0.01, tol.errorPx() / @max(scale, 0.1));
        const max_depth: u8 = 10;

        var curr: Pt = .{ .x = 0, .y = 0 };
        var contour_start: Pt = .{ .x = 0, .y = 0 };
        var has_contour = false;

        for (self.commands.items) |cmd| {
            switch (cmd) {
                .move_to => |p| {
                    try out_contours.append(allocator, out_points.items.len);
                    try out_points.append(allocator, p);
                    curr = p;
                    contour_start = p;
                    has_contour = true;
                },
                .line_to => |p| {
                    if (!has_contour) {
                        try out_contours.append(allocator, out_points.items.len);
                        try out_points.append(allocator, curr);
                        contour_start = curr;
                        has_contour = true;
                    }
                    if (!isDegenerate(curr, p)) {
                        try out_points.append(allocator, p);
                        curr = p;
                    }
                },
                .quad_to => |q| {
                    if (!has_contour) {
                        try out_contours.append(allocator, out_points.items.len);
                        try out_points.append(allocator, curr);
                        contour_start = curr;
                        has_contour = true;
                    }
                    try flattenQuad(allocator, out_points, curr, q.c, q.p, eff_tol, max_depth);
                    curr = q.p;
                },
                .cubic_to => |c| {
                    if (!has_contour) {
                        try out_contours.append(allocator, out_points.items.len);
                        try out_points.append(allocator, curr);
                        contour_start = curr;
                        has_contour = true;
                    }
                    try flattenCubic(allocator, out_points, curr, c.c1, c.c2, c.p, eff_tol, max_depth);
                    curr = c.p;
                },
                .close => {
                    if (has_contour and !isDegenerate(curr, contour_start)) {
                        try out_points.append(allocator, contour_start);
                    }
                    curr = contour_start;
                    has_contour = false;
                },
            }
        }
    }
};

fn isDegenerate(a: Pt, b: Pt) bool {
    const dx = b.x - a.x;
    const dy = b.y - a.y;
    return (dx * dx + dy * dy) <= 1e-8;
}

fn pointToLineDistSq(p: Pt, a: Pt, b: Pt) f32 {
    const abx = b.x - a.x;
    const aby = b.y - a.y;
    const apx = p.x - a.x;
    const apy = p.y - a.y;
    const len_sq = abx * abx + aby * aby;
    if (len_sq <= 1e-10) return apx * apx + apy * apy;
    const cross = apx * aby - apy * abx;
    return (cross * cross) / len_sq;
}

fn midPt(a: Pt, b: Pt) Pt {
    return .{ .x = 0.5 * (a.x + b.x), .y = 0.5 * (a.y + b.y) };
}

fn flattenQuad(
    allocator: std.mem.Allocator,
    out: *std.ArrayList(Pt),
    p0: Pt,
    p1: Pt,
    p2: Pt,
    tol: f32,
    depth: u8,
) !void {
    if (depth == 0 or pointToLineDistSq(p1, p0, p2) <= tol * tol) {
        if (!isDegenerate(p0, p2)) try out.append(allocator, p2);
        return;
    }
    const p01 = midPt(p0, p1);
    const p12 = midPt(p1, p2);
    const p012 = midPt(p01, p12);
    try flattenQuad(allocator, out, p0, p01, p012, tol, depth - 1);
    try flattenQuad(allocator, out, p012, p12, p2, tol, depth - 1);
}

fn flattenCubic(
    allocator: std.mem.Allocator,
    out: *std.ArrayList(Pt),
    p0: Pt,
    p1: Pt,
    p2: Pt,
    p3: Pt,
    tol: f32,
    depth: u8,
) !void {
    const d1 = pointToLineDistSq(p1, p0, p3);
    const d2 = pointToLineDistSq(p2, p0, p3);
    if (depth == 0 or @max(d1, d2) <= tol * tol) {
        if (!isDegenerate(p0, p3)) try out.append(allocator, p3);
        return;
    }
    const p01 = midPt(p0, p1);
    const p12 = midPt(p1, p2);
    const p23 = midPt(p2, p3);
    const p012 = midPt(p01, p12);
    const p123 = midPt(p12, p23);
    const p0123 = midPt(p012, p123);
    try flattenCubic(allocator, out, p0, p01, p012, p0123, tol, depth - 1);
    try flattenCubic(allocator, out, p0123, p123, p23, p3, tol, depth - 1);
}

/// Evaluate whether `(x, y)` lies inside a flattened closed polygon using nonzero
/// winding or even-odd parity rules (handling holes and self-intersections).
pub fn pointInContours(points: []const Pt, contours: []const usize, x: f32, y: f32, rule: FillRule) bool {
    var winding: i32 = 0;
    for (contours, 0..) |start, ci| {
        const end = if (ci + 1 < contours.len) contours[ci + 1] else points.len;
        if (end <= start + 1) continue;
        var i = start;
        while (i + 1 < end) : (i += 1) {
            const a = points[i];
            const b = points[i + 1];
            if (a.y <= y) {
                if (b.y > y and isLeft(a, b, x, y) > 0) winding += 1;
            } else {
                if (b.y <= y and isLeft(a, b, x, y) < 0) winding -= 1;
            }
        }
    }
    return switch (rule) {
        .nonzero => winding != 0,
        .even_odd => (@abs(winding) & 1) == 1,
    };
}

fn isLeft(a: Pt, b: Pt, x: f32, y: f32) f32 {
    return (b.x - a.x) * (y - a.y) - (x - a.x) * (b.y - a.y);
}

/// True when a stroke miter join exceeds `miter_limit` and should fall back to bevel.
pub fn shouldBevelMiter(sin_half_angle: f32, miter_limit: f32) bool {
    if (sin_half_angle <= 1e-5) return true;
    return (1.0 / sin_half_angle) > @max(miter_limit, 1.0);
}

/// Outline a stroke of `width` along flattened `points`/`contours` (a contour
/// whose last point equals its first is closed) as polygons for a nonzero
/// fill. Every polygon is wound the same way, so overlaps add up rather than
/// cancel: segment bodies, joins and caps are emitted separately and the
/// fill unions them. `tolerance` is the largest error allowed on round
/// joins and caps, in the points' own units.
pub fn strokeToPolygons(
    allocator: std.mem.Allocator,
    points: []const Pt,
    contours: []const usize,
    width: f32,
    style: StrokeStyle,
    tolerance: f32,
    out_points: *std.ArrayList(Pt),
    out_contours: *std.ArrayList(usize),
) !void {
    out_points.clearRetainingCapacity();
    out_contours.clearRetainingCapacity();
    if (!(width > 0) or !std.math.isFinite(width)) return;
    var st: Stroker = .{
        .allocator = allocator,
        .hw = width * 0.5,
        .style = style,
        .round_steps = roundSteps(width * 0.5, tolerance),
        .out_points = out_points,
        .out_contours = out_contours,
    };
    var dashed: std.ArrayList(Pt) = .empty;
    defer dashed.deinit(allocator);
    for (contours, 0..) |begin, ci| {
        const end = if (ci + 1 < contours.len) contours[ci + 1] else points.len;
        if (end <= begin) continue;
        const pts = points[begin..end];
        const closed = pts.len > 2 and isDegenerate(pts[0], pts[pts.len - 1]);
        if (dashOn(style.dash)) {
            // A closed contour already ends on its first point, so dashing
            // runs the closing segment too; the dashes themselves are open.
            try st.dashed(pts, &dashed);
        } else {
            try st.polyline(pts, closed);
        }
    }
}

fn dashOn(dash: []const f32) bool {
    if (dash.len == 0) return false;
    var total: f32 = 0;
    for (dash) |d| {
        if (!(d >= 0) or !std.math.isFinite(d)) return false;
        total += d;
    }
    return total > 1e-4;
}

fn roundSteps(radius: f32, tolerance: f32) usize {
    // Sagitta of a chord: r * (1 - cos(pi / n)) <= tol.
    const tol = @max(tolerance, 1e-3);
    if (radius <= tol) return 8;
    const half_angle = std.math.acos(std.math.clamp(1 - tol / radius, -1, 1));
    const n: usize = @intFromFloat(@ceil(std.math.pi / @max(half_angle, 1e-3)));
    return std.math.clamp(n, 8, 128);
}

const Stroker = struct {
    allocator: std.mem.Allocator,
    hw: f32,
    style: StrokeStyle,
    round_steps: usize,
    out_points: *std.ArrayList(Pt),
    out_contours: *std.ArrayList(usize),

    /// Add `poly` as a closed contour, reversed if needed so it winds
    /// positively like every other piece.
    fn polygon(self: *Stroker, poly: []const Pt) !void {
        if (poly.len < 3) return;
        var area: f32 = 0;
        for (poly, 0..) |a, i| {
            const b = poly[(i + 1) % poly.len];
            area += a.x * b.y - b.x * a.y;
        }
        if (@abs(area) < 1e-9) return;
        try self.out_contours.append(self.allocator, self.out_points.items.len);
        if (area > 0) {
            try self.out_points.appendSlice(self.allocator, poly);
        } else {
            var i = poly.len;
            while (i > 0) {
                i -= 1;
                try self.out_points.append(self.allocator, poly[i]);
            }
        }
        try self.out_points.append(self.allocator, poly[if (area > 0) 0 else poly.len - 1]);
    }

    fn circle(self: *Stroker, c: Pt) !void {
        var buf: [128]Pt = undefined;
        const n = self.round_steps;
        for (0..n) |i| {
            const t = @as(f32, @floatFromInt(i)) / @as(f32, @floatFromInt(n)) * std.math.tau;
            buf[i] = .{ .x = c.x + @cos(t) * self.hw, .y = c.y + @sin(t) * self.hw };
        }
        try self.polygon(buf[0..n]);
    }

    fn polyline(self: *Stroker, raw: []const Pt, closed: bool) !void {
        // Drop repeated points; directions need real segments.
        var pts_buf: std.ArrayList(Pt) = .empty;
        defer pts_buf.deinit(self.allocator);
        for (raw) |p| {
            if (pts_buf.items.len > 0 and isDegenerate(pts_buf.items[pts_buf.items.len - 1], p)) continue;
            try pts_buf.append(self.allocator, p);
        }
        var pts = pts_buf.items;
        if (closed and pts.len > 1 and isDegenerate(pts[0], pts[pts.len - 1])) pts = pts[0 .. pts.len - 1];
        if (pts.len == 0) return;
        if (pts.len == 1) {
            // A zero-length stroke shows only as its caps.
            const p = pts[0];
            switch (self.style.cap) {
                .butt => {},
                .round => try self.circle(p),
                .square => try self.polygon(&.{
                    .{ .x = p.x - self.hw, .y = p.y - self.hw }, .{ .x = p.x + self.hw, .y = p.y - self.hw },
                    .{ .x = p.x + self.hw, .y = p.y + self.hw }, .{ .x = p.x - self.hw, .y = p.y + self.hw },
                }),
            }
            return;
        }
        const seg_count = if (closed) pts.len else pts.len - 1;
        for (0..seg_count) |i| {
            var a = pts[i];
            var b = pts[(i + 1) % pts.len];
            const d = unit(a, b);
            if (!closed and self.style.cap == .square) {
                if (i == 0) a = .{ .x = a.x - d.x * self.hw, .y = a.y - d.y * self.hw };
                if (i == seg_count - 1) b = .{ .x = b.x + d.x * self.hw, .y = b.y + d.y * self.hw };
            }
            const n = Pt{ .x = -d.y * self.hw, .y = d.x * self.hw };
            try self.polygon(&.{
                .{ .x = a.x + n.x, .y = a.y + n.y }, .{ .x = b.x + n.x, .y = b.y + n.y },
                .{ .x = b.x - n.x, .y = b.y - n.y }, .{ .x = a.x - n.x, .y = a.y - n.y },
            });
        }
        // Joins at every inner vertex, and at the seam of a closed contour.
        const first_join: usize = if (closed) 0 else 1;
        const last_join: usize = if (closed) pts.len else pts.len - 1;
        var j = first_join;
        while (j < last_join) : (j += 1) {
            const prev = pts[(j + pts.len - 1) % pts.len];
            const p = pts[j];
            const next = pts[(j + 1) % pts.len];
            try self.join(prev, p, next);
        }
        if (!closed and self.style.cap == .round) {
            try self.circle(pts[0]);
            try self.circle(pts[pts.len - 1]);
        }
    }

    fn join(self: *Stroker, prev: Pt, p: Pt, next: Pt) !void {
        const d0 = unit(prev, p);
        const d1 = unit(p, next);
        const cross = d0.x * d1.y - d0.y * d1.x;
        const dot = d0.x * d1.x + d0.y * d1.y;
        if (@abs(cross) < 1e-6 and dot > 0) return;
        if (self.style.join == .round) return self.circle(p);
        // The outer side of the turn is opposite the way it bends.
        const s: f32 = if (cross > 0) -1 else 1;
        const n0 = Pt{ .x = -d0.y * s, .y = d0.x * s };
        const n1 = Pt{ .x = -d1.y * s, .y = d1.x * s };
        const o0 = Pt{ .x = p.x + n0.x * self.hw, .y = p.y + n0.y * self.hw };
        const o1 = Pt{ .x = p.x + n1.x * self.hw, .y = p.y + n1.y * self.hw };
        if (self.style.join == .miter) {
            const bx = n0.x + n1.x;
            const by = n0.y + n1.y;
            const bl = @sqrt(bx * bx + by * by);
            if (bl > 1e-6) {
                const cos_half = (bx * n0.x + by * n0.y) / bl;
                if (!shouldBevelMiter(cos_half, self.style.miter_limit)) {
                    const reach = self.hw / cos_half;
                    const m = Pt{ .x = p.x + bx / bl * reach, .y = p.y + by / bl * reach };
                    return self.polygon(&.{ p, o0, m, o1 });
                }
            }
        }
        try self.polygon(&.{ p, o0, o1 });
    }

    /// Cut the polyline into its "on" pieces and stroke each as an open line.
    fn dashed(self: *Stroker, pts: []const Pt, scratch: *std.ArrayList(Pt)) !void {
        const dash = self.style.dash;
        var total: f32 = 0;
        for (dash) |d| total += d;
        // An odd count repeats, as in SVG, so on and off keep alternating.
        const period = if (dash.len % 2 == 1) total * 2 else total;
        var phase = @mod(self.style.dash_offset, period);
        var idx: usize = 0;
        while (phase >= dashAt(dash, idx)) {
            phase -= dashAt(dash, idx);
            idx += 1;
        }
        var left = dashAt(dash, idx) - phase;
        var on = idx % 2 == 0;
        scratch.clearRetainingCapacity();
        if (on) try scratch.append(self.allocator, pts[0]);
        var i: usize = 0;
        while (i + 1 < pts.len) : (i += 1) {
            var a = pts[i];
            const b = pts[i + 1];
            var seg = dist(a, b);
            while (seg > left) {
                const t = left / seg;
                const cut = Pt{ .x = a.x + (b.x - a.x) * t, .y = a.y + (b.y - a.y) * t };
                if (on) {
                    try scratch.append(self.allocator, cut);
                    try self.polyline(scratch.items, false);
                    scratch.clearRetainingCapacity();
                } else {
                    try scratch.append(self.allocator, cut);
                }
                on = !on;
                seg -= left;
                a = cut;
                idx += 1;
                left = dashAt(dash, idx);
            }
            left -= seg;
            if (on) try scratch.append(self.allocator, b);
        }
        if (on and scratch.items.len > 1) try self.polyline(scratch.items, false);
    }
};

fn dashAt(dash: []const f32, i: usize) f32 {
    return dash[i % dash.len];
}

fn dist(a: Pt, b: Pt) f32 {
    const dx = b.x - a.x;
    const dy = b.y - a.y;
    return @sqrt(dx * dx + dy * dy);
}

fn unit(a: Pt, b: Pt) Pt {
    const l = @max(dist(a, b), 1e-12);
    return .{ .x = (b.x - a.x) / l, .y = (b.y - a.y) / l };
}

test "strokes outline bodies, joins and caps that union under nonzero" {
    const a = std.testing.allocator;
    var pts: std.ArrayList(Pt) = .empty;
    defer pts.deinit(a);
    var ctrs: std.ArrayList(usize) = .empty;
    defer ctrs.deinit(a);
    // An L: (0,0) -> (100,0) -> (100,100), width 10.
    const line = [_]Pt{ .{ .x = 0, .y = 0 }, .{ .x = 100, .y = 0 }, .{ .x = 100, .y = 100 } };
    const start = [_]usize{0};
    try strokeToPolygons(a, &line, &start, 10, .{ .join = .miter }, 0.25, &pts, &ctrs);
    const inside = struct {
        fn f(p: []const Pt, c: []const usize, x: f32, y: f32) bool {
            return pointInContours(p, c, x, y, .nonzero);
        }
    }.f;
    try std.testing.expect(inside(pts.items, ctrs.items, 50, 0));
    try std.testing.expect(inside(pts.items, ctrs.items, 50, 4.5));
    try std.testing.expect(!inside(pts.items, ctrs.items, 50, 5.5));
    try std.testing.expect(inside(pts.items, ctrs.items, 100, 50));
    // Miter fills the outer corner; butt caps end flush.
    try std.testing.expect(inside(pts.items, ctrs.items, 104, -4));
    try std.testing.expect(!inside(pts.items, ctrs.items, -1, 0));
    try std.testing.expect(!inside(pts.items, ctrs.items, 100, 101));

    // Bevel cuts the corner; round caps reach past the ends.
    try strokeToPolygons(a, &line, &start, 10, .{ .join = .bevel, .cap = .round }, 0.25, &pts, &ctrs);
    try std.testing.expect(!inside(pts.items, ctrs.items, 104.5, -4.5));
    try std.testing.expect(inside(pts.items, ctrs.items, -4, 0));
    try std.testing.expect(inside(pts.items, ctrs.items, 100, 104));
    // Square caps reach past the ends too, with corners.
    try strokeToPolygons(a, &line, &start, 10, .{ .cap = .square }, 0.25, &pts, &ctrs);
    try std.testing.expect(inside(pts.items, ctrs.items, -4, -4));
}

test "dashes split a stroke into on pieces, honouring the offset" {
    const a = std.testing.allocator;
    var pts: std.ArrayList(Pt) = .empty;
    defer pts.deinit(a);
    var ctrs: std.ArrayList(usize) = .empty;
    defer ctrs.deinit(a);
    const line = [_]Pt{ .{ .x = 0, .y = 0 }, .{ .x = 100, .y = 0 } };
    const start = [_]usize{0};
    try strokeToPolygons(a, &line, &start, 4, .{ .dash = &.{ 10, 5 } }, 0.25, &pts, &ctrs);
    // 0-10 on, 10-15 off, 15-25 on ... seven dashes in 100.
    try std.testing.expectEqual(@as(usize, 7), ctrs.items.len);
    try std.testing.expect(pointInContours(pts.items, ctrs.items, 5, 0, .nonzero));
    try std.testing.expect(!pointInContours(pts.items, ctrs.items, 12, 0, .nonzero));
    try std.testing.expect(pointInContours(pts.items, ctrs.items, 20, 0, .nonzero));
    try strokeToPolygons(a, &line, &start, 4, .{ .dash = &.{ 10, 5 }, .dash_offset = 5 }, 0.25, &pts, &ctrs);
    try std.testing.expect(pointInContours(pts.items, ctrs.items, 2, 0, .nonzero));
    try std.testing.expect(!pointInContours(pts.items, ctrs.items, 7, 0, .nonzero));
    // A closed square keeps its corner joins.
    const sq = [_]Pt{ .{ .x = 0, .y = 0 }, .{ .x = 50, .y = 0 }, .{ .x = 50, .y = 50 }, .{ .x = 0, .y = 50 }, .{ .x = 0, .y = 0 } };
    try strokeToPolygons(a, &sq, &start, 6, .{}, 0.25, &pts, &ctrs);
    try std.testing.expect(pointInContours(pts.items, ctrs.items, -2.5, -2.5, .nonzero));
    try std.testing.expect(!pointInContours(pts.items, ctrs.items, 25, 25, .nonzero));
}

test "path flattening bounds curve error and distinguishes nonzero vs even-odd holes" {
    var p = Path2D.init(std.testing.allocator);
    defer p.deinit();
    // Outer square CCW
    try p.moveTo(0, 0);
    try p.lineTo(100, 0);
    try p.lineTo(100, 100);
    try p.lineTo(0, 100);
    try p.close();
    // Inner square same winding (hole under even-odd, filled under nonzero)
    try p.moveTo(25, 25);
    try p.lineTo(75, 25);
    try p.lineTo(75, 75);
    try p.lineTo(25, 75);
    try p.close();

    var pts: std.ArrayList(Pt) = .empty;
    defer pts.deinit(std.testing.allocator);
    var ctrs: std.ArrayList(usize) = .empty;
    defer ctrs.deinit(std.testing.allocator);
    try p.flatten(std.testing.allocator, .standard, 1.0, &pts, &ctrs);

    try std.testing.expect(pointInContours(pts.items, ctrs.items, 50, 50, .nonzero));
    try std.testing.expect(!pointInContours(pts.items, ctrs.items, 50, 50, .even_odd));
    try std.testing.expect(pointInContours(pts.items, ctrs.items, 10, 50, .even_odd));
    try std.testing.expect(shouldBevelMiter(0.1, 4.0));
}
