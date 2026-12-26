//! Typed animated property values, 2D affine transform decomposition
//! (translate, rotate, scale, skew), shortest-arc rotation, and singular
//! transform crossfade fallback signaling (spec/19-motion.md).
const std = @import("std");
const core = @import("../../core/root.zig");
const spring_nd = @import("../../motion/spring_nd.zig");

pub const Transform2D = struct {
    tx: f64 = 0,
    ty: f64 = 0,
    scale_x: f64 = 1,
    scale_y: f64 = 1,
    rotation_rad: f64 = 0,
    skew_x: f64 = 0,

    pub const identity: Transform2D = .{};

    pub fn lerp(a: Transform2D, b: Transform2D, t: f64) Transform2D {
        return .{
            .tx = a.tx + (b.tx - a.tx) * t,
            .ty = a.ty + (b.ty - a.ty) * t,
            .scale_x = a.scale_x + (b.scale_x - a.scale_x) * t,
            .scale_y = a.scale_y + (b.scale_y - a.scale_y) * t,
            .rotation_rad = a.rotation_rad + spring_nd.shortestAngleDelta(a.rotation_rad, b.rotation_rad) * t,
            .skew_x = a.skew_x + (b.skew_x - a.skew_x) * t,
        };
    }

    pub fn toMatrix(self: Transform2D) [6]f64 {
        const c = @cos(self.rotation_rad);
        const s = @sin(self.rotation_rad);
        const sh = @tan(self.skew_x);
        const m00 = c * self.scale_x;
        const m10 = s * self.scale_x;
        const m01 = (c * sh - s) * self.scale_y;
        const m11 = (s * sh + c) * self.scale_y;
        return .{ m00, m10, m01, m11, self.tx, self.ty };
    }

    /// Decompose a 2D affine matrix `(a, b, c, d, tx, ty)`.
    /// Returns `null` when singular (`|det| <= 1e-8`) so callers fall back to crossfade.
    pub fn fromMatrix(m: [6]f64) ?Transform2D {
        const a = m[0];
        const b = m[1];
        const c = m[2];
        const d = m[3];
        const det = a * d - b * c;
        if (!std.math.isFinite(det) or @abs(det) <= 1.0e-8) return null;

        const sx = @sqrt(a * a + b * b);
        if (sx <= 1.0e-8) return null;
        const rot = std.math.atan2(b, a);
        const ux = a / sx;
        const uy = b / sx;
        const shear = ux * c + uy * d;
        const sy = det / sx;
        return .{
            .tx = m[4],
            .ty = m[5],
            .scale_x = sx,
            .scale_y = sy,
            .rotation_rad = rot,
            .skew_x = std.math.atan2(shear, sy),
        };
    }
};

pub const InterpResult = struct {
    value: Value,
    needs_crossfade: bool = false,
};

pub const Value = union(enum) {
    scalar: f64,
    vec2: [2]f64,
    vec3: [3]f64,
    vec4: [4]f64,
    angle: f64,
    color: core.color.Rgba,
    rect: core.geometry.Rect,
    transform: Transform2D,

    pub fn lerp(a: Value, b: Value, t: f64) InterpResult {
        if (@as(std.meta.Tag(Value), a) != @as(std.meta.Tag(Value), b)) {
            return .{ .value = if (t < 0.5) a else b, .needs_crossfade = true };
        }
        return switch (a) {
            .scalar => |va| .{ .value = .{ .scalar = va + (b.scalar - va) * t } },
            .vec2 => |va| .{ .value = .{ .vec2 = .{
                va[0] + (b.vec2[0] - va[0]) * t,
                va[1] + (b.vec2[1] - va[1]) * t,
            } } },
            .vec3 => |va| .{ .value = .{ .vec3 = .{
                va[0] + (b.vec3[0] - va[0]) * t,
                va[1] + (b.vec3[1] - va[1]) * t,
                va[2] + (b.vec3[2] - va[2]) * t,
            } } },
            .vec4 => |va| .{ .value = .{ .vec4 = .{
                va[0] + (b.vec4[0] - va[0]) * t,
                va[1] + (b.vec4[1] - va[1]) * t,
                va[2] + (b.vec4[2] - va[2]) * t,
                va[3] + (b.vec4[3] - va[3]) * t,
            } } },
            .angle => |va| .{ .value = .{ .angle = va + spring_nd.shortestAngleDelta(va, b.angle) * t } },
            .color => |ca| blk: {
                const cb = b.color;
                const ft: f32 = @floatCast(t);
                break :blk .{ .value = .{ .color = .{
                    .r = ca.r + (cb.r - ca.r) * ft,
                    .g = ca.g + (cb.g - ca.g) * ft,
                    .b = ca.b + (cb.b - ca.b) * ft,
                    .a = ca.a + (cb.a - ca.a) * ft,
                } } };
            },
            .rect => |ra| blk: {
                const rb = b.rect;
                const ft: f32 = @floatCast(t);
                break :blk .{ .value = .{ .rect = core.geometry.Rect.init(
                    ra.origin.x + (rb.origin.x - ra.origin.x) * ft,
                    ra.origin.y + (rb.origin.y - ra.origin.y) * ft,
                    ra.size.width + (rb.size.width - ra.size.width) * ft,
                    ra.size.height + (rb.size.height - ra.size.height) * ft,
                ) } };
            },
            .transform => |ta| .{ .value = .{ .transform = Transform2D.lerp(ta, b.transform, t) } },
        };
    }

    pub fn asScalar(self: Value) ?f64 {
        return switch (self) {
            .scalar => |v| v,
            .angle => |v| v,
            else => null,
        };
    }
};

test "Transform2D round-trips decomposition and rejects singular matrices" {
    const orig: Transform2D = .{
        .tx = 42,
        .ty = -18,
        .scale_x = 1.5,
        .scale_y = 0.75,
        .rotation_rad = 0.6,
        .skew_x = 0.1,
    };
    const m = orig.toMatrix();
    const dec = Transform2D.fromMatrix(m).?;
    try std.testing.expectApproxEqAbs(orig.tx, dec.tx, 1e-9);
    try std.testing.expectApproxEqAbs(orig.ty, dec.ty, 1e-9);
    try std.testing.expectApproxEqAbs(orig.scale_x, dec.scale_x, 1e-9);
    try std.testing.expectApproxEqAbs(orig.scale_y, dec.scale_y, 1e-9);
    try std.testing.expectApproxEqAbs(orig.rotation_rad, dec.rotation_rad, 1e-9);
    try std.testing.expectApproxEqAbs(orig.skew_x, dec.skew_x, 1e-9);

    try std.testing.expect(Transform2D.fromMatrix(.{ 0, 0, 0, 0, 5, 5 }) == null);

    // Mismatched Value tags signal crossfade fallback cleanly.
    const mismatch = Value.lerp(.{ .scalar = 1 }, .{ .vec2 = .{ 0, 0 } }, 0.3);
    try std.testing.expect(mismatch.needs_crossfade);
}
