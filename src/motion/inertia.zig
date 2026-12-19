//! Exponential decay kinetic scroll solver using `expm1` for small arguments
//! and exact boundary-crossing handoff into a boundary spring in the same step
//! (spec/27-physics.md).
const std = @import("std");
const errors = @import("errors.zig");
const tolerances = @import("tolerances.zig");
const spring_params = @import("spring_params.zig");
const spring_solver = @import("spring_solver.zig");

pub const InertiaSample = struct {
    position: f64,
    velocity: f64,
    settled: bool,
    crossed_bound: bool = false,
};

/// Compute exact decay velocity and displacement over `dt >= 0` for friction `r > 0`:
///   v(t) = v0 * exp(-r*t)
///   dx   = v0 * (1 - exp(-r*t)) / r = -v0 * expm1(-r*t) / r
pub fn evalDecay(position: f64, velocity: f64, friction_per_s: f64, dt: f64) struct { position: f64, velocity: f64 } {
    if (dt <= 0 or friction_per_s <= 0) return .{ .position = position, .velocity = velocity };
    const u = -friction_per_s * dt;
    const dx = -velocity * std.math.expm1(u) / friction_per_s;
    const v_next = velocity * @exp(u);
    return .{ .position = position + dx, .velocity = v_next };
}

/// Projected resting coordinate as `t -> infinity`: `x0 + v0 / r`.
pub fn projectEndpoint(position: f64, velocity: f64, friction_per_s: f64) f64 {
    if (friction_per_s <= 0 or !std.math.isFinite(velocity)) return position;
    return position + velocity / friction_per_s;
}

/// Solve for the exact crossing time `t* in [0, dt]` where `x0 + v0*(1-exp(-rt))/r == bound`.
/// Returns `null` if the trajectory does not reach `bound` within `dt`.
pub fn crossingTime(position: f64, velocity: f64, friction_per_s: f64, bound: f64, dt: f64) ?f64 {
    if (friction_per_s <= 0 or velocity == 0) return null;
    const dist = bound - position;
    if (dist * velocity <= 0) return null; // Moving away from boundary.
    const ratio = (dist * friction_per_s) / velocity;
    if (ratio >= 1.0) return null; // Asymptotic projection stops before bound.
    const t_hit = -std.math.log1p(-ratio) / friction_per_s;
    if (t_hit >= 0 and t_hit <= dt and std.math.isFinite(t_hit)) return t_hit;
    return null;
}

pub const InertiaState = struct {
    position: f64 = 0,
    velocity: f64 = 0,
    friction_per_s: f64 = 5.5,
    min_bound: f64 = 0,
    max_bound: f64 = 1000,
    bounce_spring: spring_params.SpringParams,
    boundary_active: bool = false,
    boundary_target: f64 = 0,
    settled: bool = true,
    settle_velocity: f64 = 4.0,

    pub fn launch(
        position: f64,
        velocity: f64,
        friction_per_s: f64,
        min_bound: f64,
        max_bound: f64,
        bounce_spring: spring_params.SpringParams,
    ) errors.Error!InertiaState {
        if (!std.math.isFinite(position) or !std.math.isFinite(velocity) or !std.math.isFinite(friction_per_s)) {
            return error.NonFiniteInput;
        }
        if (friction_per_s <= 0 or min_bound > max_bound) return error.InvalidParameters;
        try bounce_spring.validate();
        const outside = position < min_bound or position > max_bound;
        const b_target = std.math.clamp(position, min_bound, max_bound);
        return .{
            .position = position,
            .velocity = velocity,
            .friction_per_s = friction_per_s,
            .min_bound = min_bound,
            .max_bound = max_bound,
            .bounce_spring = bounce_spring,
            .boundary_active = outside,
            .boundary_target = b_target,
            .settled = !outside and @abs(velocity) <= 4.0,
        };
    }

    pub fn advanceDt(self: *InertiaState, dt: f64) errors.Error!InertiaSample {
        if (!std.math.isFinite(dt)) return error.NonFiniteInput;
        if (dt <= 0 or self.settled) {
            return .{ .position = self.position, .velocity = self.velocity, .settled = self.settled };
        }

        if (self.boundary_active) {
            const solved = spring_solver.evalConstant(self.position, self.velocity, self.boundary_target, self.bounce_spring, dt);
            self.position = solved.position;
            self.velocity = solved.velocity;
            if (tolerances.Tolerance.pixels.isSettled(self.position, self.boundary_target, self.velocity)) {
                self.position = self.boundary_target;
                self.velocity = 0;
                self.boundary_active = false;
                self.settled = true;
            }
            return .{ .position = self.position, .velocity = self.velocity, .settled = self.settled };
        }

        // Check whether trajectory crosses either bound within `dt`.
        const hit_min = if (self.velocity < 0) crossingTime(self.position, self.velocity, self.friction_per_s, self.min_bound, dt) else null;
        const hit_max = if (self.velocity > 0) crossingTime(self.position, self.velocity, self.friction_per_s, self.max_bound, dt) else null;
        const hit_opt: ?struct { t: f64, bound: f64 } = if (hit_min) |t|
            .{ .t = t, .bound = self.min_bound }
        else if (hit_max) |t|
            .{ .t = t, .bound = self.max_bound }
        else
            null;

        if (hit_opt) |hit| {
            // Advance decay to exact crossing time, then integrate boundary spring for residual dt.
            const at_edge = evalDecay(self.position, self.velocity, self.friction_per_s, hit.t);
            const rem = @max(0.0, dt - hit.t);
            const after = spring_solver.evalConstant(hit.bound, at_edge.velocity, hit.bound, self.bounce_spring, rem);
            self.position = after.position;
            self.velocity = after.velocity;
            self.boundary_active = true;
            self.boundary_target = hit.bound;
            return .{
                .position = self.position,
                .velocity = self.velocity,
                .settled = false,
                .crossed_bound = true,
            };
        }

        const next = evalDecay(self.position, self.velocity, self.friction_per_s, dt);
        self.position = next.position;
        self.velocity = next.velocity;
        if (@abs(self.velocity) <= self.settle_velocity) {
            self.velocity = 0;
            self.settled = true;
        }
        return .{ .position = self.position, .velocity = self.velocity, .settled = self.settled };
    }
};

test "inertia uses expm1 accurately and hands off mid-step into boundary spring" {
    // Tiny argument matches linear v0*dt without cancellation.
    const tiny = evalDecay(0.0, 100.0, 1e-8, 1e-4);
    try std.testing.expectApproxEqAbs(@as(f64, 0.01), tiny.position, 1e-10);

    const end = projectEndpoint(100.0, 550.0, 5.5);
    try std.testing.expectApproxEqAbs(@as(f64, 200.0), end, 1e-9);

    const bounce = try spring_params.SpringParams.response(0.32, 0.0);
    var st = try InertiaState.launch(95.0, 1000.0, 4.0, 0.0, 100.0, bounce);
    const step = try st.advanceDt(0.016);
    try std.testing.expect(step.crossed_bound);
    try std.testing.expect(st.boundary_active);
    try std.testing.expect(st.position > 100.0); // Integrated past boundary smoothly within same frame.

    for (0..180) |_| _ = try st.advanceDt(1.0 / 60.0);
    try std.testing.expect(st.settled);
    try std.testing.expectEqual(@as(f64, 100.0), st.position);
}
