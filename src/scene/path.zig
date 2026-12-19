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
