//! Scene geometry primitives: proportionally normalized rounded-rect radii,
//! planar projective 4x4 homography with positive-`w` clipping & ill-conditioned
//! inverse rejection, and conservative `InkBounds` (spec/13, spec/15, spec/17).
const std = @import("std");
const core = @import("../core/root.zig");

pub const Rect = core.geometry.Rect;
pub const Point = core.geometry.Point;

/// Per-corner border radii normalized proportionally when adjacent sums exceed
/// width or height (spec/15-rendering.md).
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

    pub fn normalizeFor(self: CornerRadii, width: f32, height: f32) CornerRadii {
        const w = @max(0.0, width);
        const h = @max(0.0, height);
        const tl = @max(0.0, self.tl);
        const tr = @max(0.0, self.tr);
        const br = @max(0.0, self.br);
        const bl = @max(0.0, self.bl);

        var scale: f32 = 1.0;
        inline for (.{
            .{ tl + tr, w },
            .{ br + bl, w },
            .{ tl + bl, h },
            .{ tr + br, h },
        }) |pair| {
            if (pair[0] > 0) scale = @min(scale, pair[1] / pair[0]);
        }
        return .{
            .tl = tl * scale,
            .tr = tr * scale,
            .br = br * scale,
            .bl = bl * scale,
        };
    }

    pub fn isZero(self: CornerRadii) bool {
        return self.tl <= 0 and self.tr <= 0 and self.br <= 0 and self.bl <= 0;
    }

    pub fn maxRadius(self: CornerRadii) f32 {
        return @max(@max(self.tl, self.tr), @max(self.br, self.bl));
    }
};

pub const RoundedRect = struct {
    rect: Rect,
    radii: CornerRadii = .zero,
    /// True requests continuous squircle corner family rather than circular arcs.
    continuous_corners: bool = false,

    pub fn normalized(self: RoundedRect) RoundedRect {
        return .{
            .rect = self.rect,
            .radii = self.radii.normalizeFor(self.rect.size.width, self.rect.size.height),
            .continuous_corners = self.continuous_corners,
        };
    }

    pub fn containsPoint(self: RoundedRect, p: Point) bool {
        if (!self.rect.contains(p)) return false;
        const n = self.normalized();
        if (n.radii.isZero()) return true;
        const rx = n.rect.origin.x;
        const ry = n.rect.origin.y;
        const rw = n.rect.size.width;
        const rh = n.rect.size.height;

        // Check each corner quadrant against its circular (or squircle) arc.
        if (p.x < rx + n.radii.tl and p.y < ry + n.radii.tl) {
            return insideCorner(rx + n.radii.tl - p.x, ry + n.radii.tl - p.y, n.radii.tl);
        }
        if (p.x > rx + rw - n.radii.tr and p.y < ry + n.radii.tr) {
            return insideCorner(p.x - (rx + rw - n.radii.tr), ry + n.radii.tr - p.y, n.radii.tr);
        }
        if (p.x > rx + rw - n.radii.br and p.y > ry + rh - n.radii.br) {
            return insideCorner(p.x - (rx + rw - n.radii.br), p.y - (ry + rh - n.radii.br), n.radii.br);
        }
        if (p.x < rx + n.radii.bl and p.y > ry + rh - n.radii.bl) {
            return insideCorner(rx + n.radii.bl - p.x, p.y - (ry + rh - n.radii.bl), n.radii.bl);
        }
        return true;
    }

    fn insideCorner(dx: f32, dy: f32, r: f32) bool {
        return dx * dx + dy * dy <= r * r;
    }
};

/// Conservative ink bounds tracking unknown bounds so fine damage is safely
/// disabled whenever ink extent cannot be proven (`spec/13-scene.md`).
pub const InkBounds = struct {
    rect: Rect = Rect.zero,
    unknown: bool = false,

    pub const unknown_bounds: InkBounds = .{ .unknown = true };

    pub fn fromRect(r: Rect) InkBounds {
        return .{ .rect = r, .unknown = false };
    }

    /// Expand by `ceil(3 * sigma * scale)` physical pixels for Gaussian blur halos.
    pub fn blurHaloPx(sigma_logical: f64, scale: f64) f32 {
        if (!std.math.isFinite(sigma_logical) or sigma_logical <= 0 or scale <= 0) return 0;
        return @floatCast(@ceil(3.0 * sigma_logical * scale));
    }

    pub fn expand(self: InkBounds, margin: f32) InkBounds {
        if (self.unknown) return self;
        const m = @max(0.0, margin);
        return .{ .rect = self.rect.inset(core.geometry.Insets.all(-m)), .unknown = false };
    }

    pub fn unionWith(a: InkBounds, b: InkBounds) InkBounds {
        if (a.unknown or b.unknown) return unknown_bounds;
        if (a.rect.size.width <= 0 or a.rect.size.height <= 0) return b;
        if (b.rect.size.width <= 0 or b.rect.size.height <= 0) return a;
        const x0 = @min(a.rect.origin.x, b.rect.origin.x);
        const y0 = @min(a.rect.origin.y, b.rect.origin.y);
        const x1 = @max(a.rect.right(), b.rect.right());
        const y1 = @max(a.rect.bottom(), b.rect.bottom());
        return .{ .rect = Rect.init(x0, y0, x1 - x0, y1 - y0), .unknown = false };
    }
};

/// Column-major 4x4 matrix supporting 2D affine and planar projective perspective
/// transforms with positive-`w` clipping and ill-conditioned inverse checks.
pub const Mat4 = struct {
    m: [16]f64,

    pub const identity: Mat4 = .{ .m = .{
        1, 0, 0, 0,
        0, 1, 0, 0,
        0, 0, 1, 0,
        0, 0, 0, 1,
    } };

    pub const min_w_threshold: f64 = 1.0e-4;

    pub fn translation(tx: f64, ty: f64, tz: f64) Mat4 {
        var out = identity;
        out.m[12] = tx;
        out.m[13] = ty;
        out.m[14] = tz;
        return out;
    }

    pub fn scaling(sx: f64, sy: f64, sz: f64) Mat4 {
        var out = identity;
        out.m[0] = sx;
        out.m[5] = sy;
        out.m[10] = sz;
        return out;
    }

    pub fn rotationZ(rad: f64) Mat4 {
        const c = @cos(rad);
        const s = @sin(rad);
        var out = identity;
        out.m[0] = c;
        out.m[1] = s;
        out.m[4] = -s;
        out.m[5] = c;
        return out;
    }

    /// Rotation about the x axis: positive turns the top edge away from
    /// the viewer once a `perspective` is applied.
    pub fn rotationX(rad: f64) Mat4 {
        const c = @cos(rad);
        const s = @sin(rad);
        var out = identity;
        out.m[5] = c;
        out.m[6] = s;
        out.m[9] = -s;
        out.m[10] = c;
        return out;
    }

    /// Rotation about the y axis: positive turns the right edge away from
    /// the viewer once a `perspective` is applied.
    pub fn rotationY(rad: f64) Mat4 {
        const c = @cos(rad);
        const s = @sin(rad);
        var out = identity;
        out.m[0] = c;
        out.m[2] = -s;
        out.m[8] = s;
        out.m[10] = c;
        return out;
    }

    pub fn perspective(depth_d: f64) Mat4 {
        var out = identity;
        if (depth_d > 1e-4) out.m[11] = -1.0 / depth_d;
        return out;
    }

    /// Whether it only moves: the identity but for `m[12..15]`.
    pub fn isTranslation(self: Mat4) bool {
        const keep: @Vector(12, f64) = .{ 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0 };
        const head: @Vector(12, f64) = self.m[0..12].*;
        return @reduce(.And, head == keep) and self.m[15] == 1;
    }

    /// `mul(self, translation(tx, ty, tz))`, without the rest of the product.
    pub fn translated(self: Mat4, tx: f64, ty: f64, tz: f64) Mat4 {
        var out = self;
        inline for (0..4) |row| {
            out.m[12 + row] = self.m[row] * tx + self.m[4 + row] * ty + self.m[8 + row] * tz + self.m[12 + row];
        }
        return out;
    }

    pub fn mul(a: Mat4, b: Mat4) Mat4 {
        var out: [16]f64 = @splat(0);
        for (0..4) |col| {
            for (0..4) |row| {
                var sum: f64 = 0;
                for (0..4) |k| {
                    sum += a.m[k * 4 + row] * b.m[col * 4 + k];
                }
                out[col * 4 + row] = sum;
            }
        }
        return .{ .m = out };
    }

    /// Project a 2D point on the `z = 0` plane; returns `null` if behind `min_w_threshold`.
    pub fn projectPoint2D(self: Mat4, x: f64, y: f64) ?struct { x: f64, y: f64, w: f64 } {
        const px = self.m[0] * x + self.m[4] * y + self.m[12];
        const py = self.m[1] * x + self.m[5] * y + self.m[13];
        const pw = self.m[3] * x + self.m[7] * y + self.m[15];
        if (!std.math.isFinite(pw) or pw <= min_w_threshold) return null;
        return .{ .x = px / pw, .y = py / pw, .w = pw };
    }

    /// Extract the 3x3 planar homography on `z = 0` and invert it if well-conditioned.
    pub fn inverseHomography2D(self: Mat4) ?[9]f64 {
        // Columns (x, y, 1) -> (x', y', w')
        const h00 = self.m[0];
        const h10 = self.m[1];
        const h20 = self.m[3];
        const h01 = self.m[4];
        const h11 = self.m[5];
        const h21 = self.m[7];
        const h02 = self.m[12];
        const h12 = self.m[13];
        const h22 = self.m[15];

        const c00 = h11 * h22 - h12 * h21;
        const c01 = -(h10 * h22 - h12 * h20);
        const c02 = h10 * h21 - h11 * h20;
        const det = h00 * c00 + h01 * c01 + h02 * c02;
        if (!std.math.isFinite(det) or @abs(det) <= 1.0e-8) return null;
        const inv = 1.0 / det;
        return .{
            c00 * inv,
            -(h01 * h22 - h02 * h21) * inv,
            (h01 * h12 - h02 * h11) * inv,
            c01 * inv,
            (h00 * h22 - h02 * h20) * inv,
            -(h00 * h12 - h02 * h10) * inv,
            c02 * inv,
            -(h00 * h21 - h01 * h20) * inv,
            (h00 * h11 - h01 * h10) * inv,
        };
    }

    pub fn isAxisAligned2D(self: Mat4) bool {
        return @abs(self.m[1]) <= 1e-6 and @abs(self.m[4]) <= 1e-6 and
            @abs(self.m[3]) <= 1e-9 and @abs(self.m[7]) <= 1e-9 and
            @abs(self.m[15] - 1.0) <= 1e-6;
    }

    pub fn mapRectBounds(self: Mat4, r: Rect) ?Rect {
        const corners = [_][2]f64{
            .{ r.origin.x, r.origin.y },
            .{ r.right(), r.origin.y },
            .{ r.right(), r.bottom() },
            .{ r.origin.x, r.bottom() },
        };
        var min_x = std.math.inf(f64);
        var min_y = std.math.inf(f64);
        var max_x = -std.math.inf(f64);
        var max_y = -std.math.inf(f64);
        var visible_any = false;
        for (corners) |c| {
            const p = self.projectPoint2D(c[0], c[1]) orelse continue;
            visible_any = true;
            min_x = @min(min_x, p.x);
            min_y = @min(min_y, p.y);
            max_x = @max(max_x, p.x);
            max_y = @max(max_y, p.y);
        }
        if (!visible_any) return null;
        return Rect.init(@floatCast(min_x), @floatCast(min_y), @floatCast(max_x - min_x), @floatCast(max_y - min_y));
    }
};

pub const LocalPoint2D = struct { x: f64, y: f64 };

pub fn unprojectWithHomography(inv_h: [9]f64, screen_x: f64, screen_y: f64) ?LocalPoint2D {
    const lx = inv_h[0] * screen_x + inv_h[1] * screen_y + inv_h[2];
    const ly = inv_h[3] * screen_x + inv_h[4] * screen_y + inv_h[5];
    const lw = inv_h[6] * screen_x + inv_h[7] * screen_y + inv_h[8];
    if (!std.math.isFinite(lw) or @abs(lw) <= Mat4.min_w_threshold) return null;
    return .{ .x = lx / lw, .y = ly / lw };
}

test "radii normalize proportionally, blur halo uses ceil(3*sigma*scale), and Mat4 inverts homography" {
    const rad = (CornerRadii{ .tl = 80, .tr = 80, .br = 80, .bl = 80 }).normalizeFor(100, 60);
    // Constrained by height 60 / 160 = 0.375 -> 30.
    try std.testing.expectApproxEqAbs(@as(f32, 30), rad.tl, 1e-4);
    try std.testing.expectApproxEqAbs(@as(f32, 48), InkBounds.blurHaloPx(8.0, 2.0), 1e-6);

    const t = Mat4.mul(Mat4.translation(40, 20, 0), Mat4.rotationZ(0.3));
    const proj = t.projectPoint2D(15, 25).?;
    const inv = t.inverseHomography2D().?;
    const back = unprojectWithHomography(inv, proj.x, proj.y).?;
    try std.testing.expectApproxEqAbs(@as(f64, 15), back.x, 1e-9);
    try std.testing.expectApproxEqAbs(@as(f64, 25), back.y, 1e-9);

    // Tilted with perspective: the far edge shrinks, and the inverse
    // homography still finds the local point a screen point came from.
    const tilt = Mat4.translation(100, 100, 0).mul(Mat4.perspective(400)).mul(Mat4.rotationY(0.6));
    const near = tilt.projectPoint2D(-50, 40).?;
    const far = tilt.projectPoint2D(50, 40).?;
    try std.testing.expect(near.w < 1 and far.w > 1);
    try std.testing.expect(@abs(far.y - 100) < @abs(near.y - 100));
    const tinv = tilt.inverseHomography2D().?;
    const tback = unprojectWithHomography(tinv, far.x, far.y).?;
    try std.testing.expectApproxEqAbs(@as(f64, 50), tback.x, 1e-9);
    try std.testing.expectApproxEqAbs(@as(f64, 40), tback.y, 1e-9);
    const top = Mat4.perspective(400).mul(Mat4.rotationX(0.6)).projectPoint2D(0, -50).?;
    try std.testing.expect(top.w > 1);

    // Singular matrix rejects inverse.
    try std.testing.expect(Mat4.scaling(0, 1, 1).inverseHomography2D() == null);
}

test "translated is the product with a translation" {
    const a = Mat4.mul(Mat4.translation(3, -4, 2), Mat4.scaling(2, 0.5, 1));
    const want = Mat4.mul(a, Mat4.translation(7, 9, -1));
    const got = a.translated(7, 9, -1);
    for (want.m, got.m) |w, g| try std.testing.expectApproxEqAbs(w, g, 1e-12);
    try std.testing.expect(Mat4.translation(1, 2, 3).isTranslation());
    try std.testing.expect(!Mat4.scaling(2, 1, 1).isTranslation());
}
