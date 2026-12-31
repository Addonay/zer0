//! Logical geometry in zer0's coordinate space. Units are points (Dp).
//! Rectangles are half-open: a point on the right or bottom edge is outside.
const std = @import("std");
const vec = @import("vec.zig");

/// A place in logical pixels, from the top left.
pub const Point = vec.Vec2f;

/// Width and height in logical pixels.
pub const Size = struct {
    width: f32,
    height: f32,

    pub const zero: Size = .{ .width = 0, .height = 0 };

    pub fn init(width: f32, height: f32) Size {
        return .{ .width = width, .height = height };
    }

    pub fn valid(s: Size) bool {
        return s.width >= 0 and s.height >= 0 and std.math.isFinite(s.width) and std.math.isFinite(s.height);
    }

    pub fn isEmpty(s: Size) bool {
        return s.width <= 0 or s.height <= 0;
    }

    pub fn area(s: Size) f32 {
        return s.width * s.height;
    }

    pub fn add(a: Size, b: Size) Size {
        return .{ .width = a.width + b.width, .height = a.height + b.height };
    }

    pub fn sub(a: Size, b: Size) Size {
        return .{ .width = a.width - b.width, .height = a.height - b.height };
    }

    pub fn scale(s: Size, factor: f32) Size {
        return .{ .width = s.width * factor, .height = s.height * factor };
    }

    pub fn aspectRatio(s: Size) f32 {
        if (s.height == 0) return 0;
        return s.width / s.height;
    }

    pub fn toPoint(s: Size) Point {
        return .{ .x = s.width, .y = s.height };
    }

    pub fn eql(a: Size, b: Size) bool {
        return a.width == b.width and a.height == b.height;
    }
};

/// Inset distances. Positive values shrink a rectangle.
pub const Insets = struct {
    top: f32 = 0,
    right: f32 = 0,
    bottom: f32 = 0,
    left: f32 = 0,

    pub const zero: Insets = .{};

    pub fn all(value: f32) Insets {
        return .{ .top = value, .right = value, .bottom = value, .left = value };
    }

    pub fn symmetric(horizontal_amount: f32, vertical_amount: f32) Insets {
        return .{ .top = vertical_amount, .right = horizontal_amount, .bottom = vertical_amount, .left = horizontal_amount };
    }

    pub fn axes(x: f32, y: f32) Insets {
        return symmetric(x, y);
    }

    pub fn horizontal(i: Insets) f32 {
        return i.left + i.right;
    }

    pub fn vertical(i: Insets) f32 {
        return i.top + i.bottom;
    }

    pub fn add(a: Insets, b: Insets) Insets {
        return .{
            .top = a.top + b.top,
            .right = a.right + b.right,
            .bottom = a.bottom + b.bottom,
            .left = a.left + b.left,
        };
    }

    pub fn scale(i: Insets, factor: f32) Insets {
        return .{
            .top = i.top * factor,
            .right = i.right * factor,
            .bottom = i.bottom * factor,
            .left = i.left * factor,
        };
    }

    pub fn eql(a: Insets, b: Insets) bool {
        return a.top == b.top and a.right == b.right and a.bottom == b.bottom and a.left == b.left;
    }
};

/// Absolute edges of a rectangle, measured from the origin.
pub const Edges = struct {
    left: f32 = 0,
    top: f32 = 0,
    right: f32 = 0,
    bottom: f32 = 0,

    pub fn width(e: Edges) f32 {
        return e.right - e.left;
    }

    pub fn height(e: Edges) f32 {
        return e.bottom - e.top;
    }

    pub fn size(e: Edges) Size {
        return .{ .width = e.width(), .height = e.height() };
    }
};

/// Per-corner radii (`tl`, `tr`, `br`, `bl`), clockwise from top-left.
pub const CornerRadii = struct {
    tl: f32 = 0,
    tr: f32 = 0,
    br: f32 = 0,
    bl: f32 = 0,

    pub const zero: CornerRadii = .{};

    pub fn uniform(r: f32) CornerRadii {
        const c = @max(0.0, r);
        return .{ .tl = c, .tr = c, .br = c, .bl = c };
    }

    pub fn isZero(self: CornerRadii) bool {
        return self.tl <= 0 and self.tr <= 0 and self.br <= 0 and self.bl <= 0;
    }

    pub fn maxRadius(self: CornerRadii) f32 {
        return @max(@max(self.tl, self.tr), @max(self.br, self.bl));
    }

    pub fn eql(a: CornerRadii, b: CornerRadii) bool {
        return a.tl == b.tl and a.tr == b.tr and a.br == b.br and a.bl == b.bl;
    }
};

/// Corner radii, clockwise from the top left.
pub const Corners = struct {
    top_left: f32 = 0,
    top_right: f32 = 0,
    bottom_right: f32 = 0,
    bottom_left: f32 = 0,

    pub const zero: Corners = .{};

    pub fn all(value: f32) Corners {
        return .{
            .top_left = value,
            .top_right = value,
            .bottom_right = value,
            .bottom_left = value,
        };
    }

    pub fn maxRadius(c: Corners) f32 {
        return @max(@max(c.top_left, c.top_right), @max(c.bottom_right, c.bottom_left));
    }

    /// Clamp radii so adjacent corners cannot overlap on either axis.
    pub fn clampToSize(c: Corners, size: Size) Corners {
        const scale = @min(@min(@as(f32, 1), @as(f32, size.width) / 2 / @max(c.maxRadius(), 0.0001)), @as(f32, size.height) / 2 / @max(c.maxRadius(), 0.0001));
        return .{
            .top_left = c.top_left * scale,
            .top_right = c.top_right * scale,
            .bottom_right = c.bottom_right * scale,
            .bottom_left = c.bottom_left * scale,
        };
    }
};

/// A place and a size. The right and bottom edges are not part of it.
pub const Rect = struct {
    origin: Point,
    size: Size,

    pub const zero: Rect = .{ .origin = .{ .x = 0, .y = 0 }, .size = .{ .width = 0, .height = 0 } };

    pub fn init(x: f32, y: f32, width: f32, height: f32) Rect {
        return .{ .origin = .{ .x = x, .y = y }, .size = .{ .width = width, .height = height } };
    }

    pub fn fromSize(size: Size) Rect {
        return .{ .origin = .{ .x = 0, .y = 0 }, .size = size };
    }

    pub fn fromEdges(e: Edges) Rect {
        return .{
            .origin = .{ .x = e.left, .y = e.top },
            .size = .{ .width = e.width(), .height = e.height() },
        };
    }

    pub fn left(r: Rect) f32 {
        return r.origin.x;
    }

    pub fn top(r: Rect) f32 {
        return r.origin.y;
    }

    pub fn right(r: Rect) f32 {
        return r.origin.x + r.size.width;
    }

    pub fn bottom(r: Rect) f32 {
        return r.origin.y + r.size.height;
    }

    pub fn center(r: Rect) Point {
        return .{ .x = r.origin.x + r.size.width / 2, .y = r.origin.y + r.size.height / 2 };
    }

    pub fn edges(r: Rect) Edges {
        return .{ .left = r.left(), .top = r.top(), .right = r.right(), .bottom = r.bottom() };
    }

    pub fn area(r: Rect) f32 {
        return r.size.area();
    }

    pub fn isEmpty(r: Rect) bool {
        return r.size.isEmpty();
    }

    pub fn valid(r: Rect) bool {
        return r.size.valid() and r.origin.isValid();
    }

    pub fn contains(r: Rect, p: Point) bool {
        return p.x >= r.origin.x and p.x < r.origin.x + r.size.width and
            p.y >= r.origin.y and p.y < r.origin.y + r.size.height;
    }

    pub fn containsRect(r: Rect, other: Rect) bool {
        return other.left() >= r.left() and other.right() <= r.right() and
            other.top() >= r.top() and other.bottom() <= r.bottom();
    }

    pub fn overlaps(a: Rect, b: Rect) bool {
        return a.left() < b.right() and b.left() < a.right() and
            a.top() < b.bottom() and b.top() < a.bottom();
    }

    pub fn normalized(r: Rect, p: Point) ?Point {
        if (!r.contains(p)) return null;
        return .{ .x = 2 * (p.x - r.origin.x) / r.size.width - 1, .y = 2 * (p.y - r.origin.y) / r.size.height - 1 };
    }

    /// Snap opposite edges independently to preserve shared boundaries.
    pub fn pixels(r: Rect, scale: Point) Rect {
        const x = @round(r.origin.x * scale.x);
        const y = @round(r.origin.y * scale.y);
        return .{ .origin = .{ .x = x, .y = y }, .size = .{
            .width = @round((r.origin.x + r.size.width) * scale.x) - x,
            .height = @round((r.origin.y + r.size.height) * scale.y) - y,
        } };
    }

    pub fn inset(r: Rect, i: Insets) Rect {
        return .{
            .origin = .{ .x = r.origin.x + i.left, .y = r.origin.y + i.top },
            .size = .{
                .width = @max(0, r.size.width - i.horizontal()),
                .height = @max(0, r.size.height - i.vertical()),
            },
        };
    }

    pub fn outset(r: Rect, i: Insets) Rect {
        return .{
            .origin = .{ .x = r.origin.x - i.left, .y = r.origin.y - i.top },
            .size = .{
                .width = r.size.width + i.horizontal(),
                .height = r.size.height + i.vertical(),
            },
        };
    }

    pub fn translate(r: Rect, delta: Point) Rect {
        return .{ .origin = r.origin.add(delta), .size = r.size };
    }

    pub fn movedTo(r: Rect, origin: Point) Rect {
        return .{ .origin = origin, .size = r.size };
    }

    pub fn intersect(a: Rect, b: Rect) ?Rect {
        const x0 = @max(a.left(), b.left());
        const y0 = @max(a.top(), b.top());
        const x1 = @min(a.right(), b.right());
        const y1 = @min(a.bottom(), b.bottom());
        if (x1 <= x0 or y1 <= y0) return null;
        return .{ .origin = .{ .x = x0, .y = y0 }, .size = .{ .width = x1 - x0, .height = y1 - y0 } };
    }

    pub fn unite(a: Rect, b: Rect) Rect {
        if (a.isEmpty()) return b;
        if (b.isEmpty()) return a;
        const x0 = @min(a.left(), b.left());
        const y0 = @min(a.top(), b.top());
        const x1 = @max(a.right(), b.right());
        const y1 = @max(a.bottom(), b.bottom());
        return .{ .origin = .{ .x = x0, .y = y0 }, .size = .{ .width = x1 - x0, .height = y1 - y0 } };
    }

    pub fn expandToInclude(r: Rect, p: Point) Rect {
        return r.unite(.{ .origin = p, .size = .zero });
    }

    pub fn clampTo(r: Rect, bounds: Rect) Rect {
        const clipped = r.intersect(bounds) orelse Rect.zero;
        return clipped;
    }

    pub fn eql(a: Rect, b: Rect) bool {
        return a.origin.eql(b.origin) and a.size.eql(b.size);
    }
};

/// A 2D affine transform.
/// Applied as `x' = a*x + c*y + tx`, `y' = b*x + d*y + ty`.
pub const Transform2D = struct {
    a: f32 = 1,
    b: f32 = 0,
    c: f32 = 0,
    d: f32 = 1,
    tx: f32 = 0,
    ty: f32 = 0,

    pub const identity: Transform2D = .{};

    pub fn translate(x: f32, y: f32) Transform2D {
        return .{ .tx = x, .ty = y };
    }

    pub fn scale(sx: f32, sy: f32) Transform2D {
        return .{ .a = sx, .d = sy };
    }

    pub fn rotate(radians: f32) Transform2D {
        const cos = @cos(radians);
        const sin = @sin(radians);
        return .{ .a = cos, .b = sin, .c = -sin, .d = cos };
    }

    /// Returns a transform equivalent to applying `rhs` first, then `lhs`.
    pub fn multiply(lhs: Transform2D, rhs: Transform2D) Transform2D {
        return .{
            .a = lhs.a * rhs.a + lhs.c * rhs.b,
            .b = lhs.b * rhs.a + lhs.d * rhs.b,
            .c = lhs.a * rhs.c + lhs.c * rhs.d,
            .d = lhs.b * rhs.c + lhs.d * rhs.d,
            .tx = lhs.a * rhs.tx + lhs.c * rhs.ty + lhs.tx,
            .ty = lhs.b * rhs.tx + lhs.d * rhs.ty + lhs.ty,
        };
    }

    pub fn apply(t: Transform2D, p: Point) Point {
        return .{
            .x = t.a * p.x + t.c * p.y + t.tx,
            .y = t.b * p.x + t.d * p.y + t.ty,
        };
    }

    pub fn determinant(t: Transform2D) f32 {
        return t.a * t.d - t.b * t.c;
    }

    pub fn inverse(t: Transform2D) ?Transform2D {
        const det = t.determinant();
        if (det == 0 or !std.math.isFinite(det)) return null;
        const inv = 1 / det;
        return .{
            .a = t.d * inv,
            .b = -t.b * inv,
            .c = -t.c * inv,
            .d = t.a * inv,
            .tx = (t.c * t.ty - t.d * t.tx) * inv,
            .ty = (t.b * t.tx - t.a * t.ty) * inv,
        };
    }

    /// Axis-aligned bounds of the transformed rectangle.
    pub fn applyToRect(t: Transform2D, r: Rect) Rect {
        const p0 = t.apply(.{ .x = r.left(), .y = r.top() });
        const p1 = t.apply(.{ .x = r.right(), .y = r.top() });
        const p2 = t.apply(.{ .x = r.right(), .y = r.bottom() });
        const p3 = t.apply(.{ .x = r.left(), .y = r.bottom() });
        const min = p0.min(p1).min(p2).min(p3);
        const max = p0.max(p1).max(p2).max(p3);
        return .{ .origin = min, .size = .{ .width = max.x - min.x, .height = max.y - min.y } };
    }

    pub fn eql(x: Transform2D, y: Transform2D) bool {
        return x.a == y.a and x.b == y.b and x.c == y.c and x.d == y.d and x.tx == y.tx and x.ty == y.ty;
    }
};

test "adjacent hit regions and fractional backing scale" {
    const a: Rect = .{ .origin = .{ .x = 0, .y = 0 }, .size = .{ .width = 5.3, .height = 9 } };
    var b = a;
    b.origin.x = a.size.width;
    try std.testing.expect(!a.contains(b.origin) and b.contains(b.origin));
    const scale: Point = .{ .x = 1.25, .y = 1.5 };
    try std.testing.expectEqual(a.pixels(scale).size.width, b.pixels(scale).origin.x);
}

test "rect edges, intersection and insets" {
    const outer = Rect.init(0, 0, 100, 50);
    const inner = outer.inset(Insets.all(10));
    try std.testing.expect(inner.eql(Rect.init(10, 10, 80, 30)));
    const overlap = inner.intersect(Rect.init(50, 0, 100, 100)) orelse unreachable;
    try std.testing.expect(overlap.eql(Rect.init(50, 10, 40, 30)));
    try std.testing.expect(inner.unite(Rect.init(0, 0, 10, 10)).contains(inner.center()));
    try std.testing.expect(!outer.contains(.{ .x = outer.right(), .y = 1 }));
}

test "transform composition matches sequential application" {
    const t = Transform2D.translate(10, -2).multiply(Transform2D.rotate(@as(f32, std.math.pi) / 2));
    const p = t.apply(.{ .x = 1, .y = 0 });
    const s = Transform2D.translate(10, -2).apply(Transform2D.rotate(@as(f32, std.math.pi) / 2).apply(.{ .x = 1, .y = 0 }));
    try std.testing.expect(@abs(p.x - s.x) < 1e-5 and @abs(p.y - s.y) < 1e-5);
    const back = t.inverse().?.apply(p);
    try std.testing.expect(@abs(back.x - 1) < 1e-5 and @abs(back.y) < 1e-5);
}
