//! Multi-dimensional analytic springs (`Spring2D`, `Spring3D`, `Spring4D`,
//! `SpringColor` with non-destructive alpha clamping, and `SpringTransform`
//! with shortest-arc angle unwrapping).
const std = @import("std");
const core = @import("../core/root.zig");
const errors = @import("errors.zig");
const tolerances = @import("tolerances.zig");
const spring_params = @import("spring_params.zig");
const spring_solver = @import("spring_solver.zig");

pub fn SpringVec(comptime N: usize) type {
    return struct {
        const Self = @This();
        axes: [N]spring_solver.AnalyticSpring,

        pub fn init(initial: [N]f64, target: [N]f64, params: spring_params.SpringParams, tol: tolerances.Tolerance) errors.Error!Self {
            var axes: [N]spring_solver.AnalyticSpring = undefined;
            inline for (0..N) |i| {
                axes[i] = try spring_solver.AnalyticSpring.init(initial[i], target[i], params, tol);
            }
            return .{ .axes = axes };
        }

        pub fn advanceDt(self: *Self, dt: f64) errors.Error!bool {
            var any_active = false;
            inline for (0..N) |i| {
                const s = try self.axes[i].advanceDt(dt);
                if (!s.settled) any_active = true;
            }
            return any_active;
        }

        pub fn retarget(self: *Self, target: [N]f64) errors.Error!void {
            inline for (0..N) |i| try self.axes[i].retarget(target[i], null);
        }

        pub fn setVelocity(self: *Self, vel: [N]f64) errors.Error!void {
            inline for (0..N) |i| try self.axes[i].setVelocity(vel[i]);
        }

        pub fn position(self: Self) [N]f64 {
            var out: [N]f64 = undefined;
            inline for (0..N) |i| out[i] = self.axes[i].position;
            return out;
        }

        pub fn velocity(self: Self) [N]f64 {
            var out: [N]f64 = undefined;
            inline for (0..N) |i| out[i] = self.axes[i].velocity;
            return out;
        }

        pub fn isSettled(self: Self) bool {
            inline for (0..N) |i| {
                if (!self.axes[i].settled) return false;
            }
            return true;
        }

        pub fn snapToTarget(self: *Self) void {
            inline for (0..N) |i| self.axes[i].snapToTarget();
        }
    };
}

pub const Spring2D = SpringVec(2);
pub const Spring3D = SpringVec(3);
pub const Spring4D = SpringVec(4);

/// Linear RGBA spring storing unconstrained oscillator state while clamping
/// rendered channel values to `[0, 1]` and reporting clamping diagnostics.
pub const SpringColor = struct {
    vec: Spring4D,
    alpha_clamps: u64 = 0,

    pub fn init(initial: core.color.Rgba, target: core.color.Rgba, params: spring_params.SpringParams) errors.Error!SpringColor {
        return .{
            .vec = try Spring4D.init(
                .{ initial.r, initial.g, initial.b, initial.a },
                .{ target.r, target.g, target.b, target.a },
                params,
                tolerances.Tolerance.color,
            ),
        };
    }

    pub fn retarget(self: *SpringColor, target: core.color.Rgba) errors.Error!void {
        try self.vec.retarget(.{ target.r, target.g, target.b, target.a });
    }

    pub fn advanceDt(self: *SpringColor, dt: f64) errors.Error!bool {
        const active = try self.vec.advanceDt(dt);
        const a_raw = self.vec.axes[3].position;
        if (a_raw < 0.0 or a_raw > 1.0) self.alpha_clamps += 1;
        return active;
    }

    pub fn rendered(self: SpringColor) core.color.Rgba {
        const p = self.vec.position();
        return .{
            .r = @floatCast(std.math.clamp(p[0], 0.0, 1.0)),
            .g = @floatCast(std.math.clamp(p[1], 0.0, 1.0)),
            .b = @floatCast(std.math.clamp(p[2], 0.0, 1.0)),
            .a = @floatCast(std.math.clamp(p[3], 0.0, 1.0)),
        };
    }
};

/// Wrap delta angle into `(-pi, pi]` for shortest-arc rotation.
pub fn shortestAngleDelta(from_rad: f64, to_rad: f64) f64 {
    var delta = @mod(to_rad - from_rad, std.math.tau);
    if (delta > std.math.pi) delta -= std.math.tau;
    return delta;
}

/// Decomposed 2D transform spring preserving independent translation, scale,
/// and shortest-arc rotation (spec/19-motion.md).
pub const SpringTransform = struct {
    tx: spring_solver.AnalyticSpring,
    ty: spring_solver.AnalyticSpring,
    sx: spring_solver.AnalyticSpring,
    sy: spring_solver.AnalyticSpring,
    rotation: spring_solver.AnalyticSpring,

    pub fn init(params: spring_params.SpringParams) errors.Error!SpringTransform {
        return .{
            .tx = try spring_solver.AnalyticSpring.init(0, 0, params, tolerances.Tolerance.pixels),
            .ty = try spring_solver.AnalyticSpring.init(0, 0, params, tolerances.Tolerance.pixels),
            .sx = try spring_solver.AnalyticSpring.init(1, 1, params, tolerances.Tolerance.scale),
            .sy = try spring_solver.AnalyticSpring.init(1, 1, params, tolerances.Tolerance.scale),
            .rotation = try spring_solver.AnalyticSpring.init(0, 0, params, tolerances.Tolerance.radians),
        };
    }

    pub fn retarget(self: *SpringTransform, tx: f64, ty: f64, sx: f64, sy: f64, rot_rad: f64) errors.Error!void {
        try self.tx.retarget(tx, null);
        try self.ty.retarget(ty, null);
        try self.sx.retarget(sx, null);
        try self.sy.retarget(sy, null);
        const target_rot = self.rotation.position + shortestAngleDelta(self.rotation.position, rot_rad);
        try self.rotation.retarget(target_rot, null);
    }

    pub fn advanceDt(self: *SpringTransform, dt: f64) errors.Error!bool {
        var active = false;
        if (!(try self.tx.advanceDt(dt)).settled) active = true;
        if (!(try self.ty.advanceDt(dt)).settled) active = true;
        if (!(try self.sx.advanceDt(dt)).settled) active = true;
        if (!(try self.sy.advanceDt(dt)).settled) active = true;
        if (!(try self.rotation.advanceDt(dt)).settled) active = true;
        return active;
    }

    pub fn isSettled(self: SpringTransform) bool {
        return self.tx.settled and self.ty.settled and self.sx.settled and self.sy.settled and self.rotation.settled;
    }
};

test "Spring2D, SpringColor, and SpringTransform animate cleanly with shortest-arc rotation" {
    const p = try spring_params.SpringParams.response(0.25, 0.3);
    var v2 = try Spring2D.init(.{ 0, 0 }, .{ 100, -50 }, p, tolerances.Tolerance.pixels);
    for (0..120) |_| _ = try v2.advanceDt(1.0 / 60.0);
    try std.testing.expect(v2.isSettled());
    try std.testing.expectEqual(@as(f64, 100), v2.position()[0]);

    var col = try SpringColor.init(core.color.Rgba.black, core.color.Rgba.white, p);
    for (0..120) |_| _ = try col.advanceDt(1.0 / 60.0);
    try std.testing.expectApproxEqAbs(@as(f32, 1.0), col.rendered().r, 0.01);

    var tr = try SpringTransform.init(p);
    tr.rotation.position = std.math.tau - 0.1;
    try tr.retarget(10, 20, 1.5, 1.5, 0.1);
    // Should rotate +0.2 rad forward, not -6.08 rad backward!
    try std.testing.expectApproxEqAbs(@as(f64, 0.2), tr.rotation.target - tr.rotation.position, 1e-9);
}
