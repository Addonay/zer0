//! Exact f64 analytic spring solver implementing every branch and edge case in
//! spec/18-springs.md:
//! - Underdamped (`d > 0`), critical (`d == 0`), overdamped (`d < 0` using
//!   `E1 = exp(-w^2*t/(a+b))` and `E2 = exp(-(a+b)*t)` to avoid cancellation).
//! - Series expansion in `d*t^2` near the critical point for smooth C-infinity
//!   transitions with zero catastrophic cancellation.
//! - Simultaneous update of position and velocity from prior values.
//! - Opt-in linear moving-target ramp solver.
//! - Backward timestamp discard with diagnostic counter.
//! - Turning-point-safe settlement checking position and velocity together.
//! - Explicit lifetime cutoff for undamped oscillators.
const std = @import("std");
const errors = @import("errors.zig");
const tolerances = @import("tolerances.zig");
const spring_params = @import("spring_params.zig");

pub const Sample = struct {
    position: f64,
    velocity: f64,
    settled: bool,
    lifetime_expired: bool = false,
};

pub const Basis = struct {
    c: f64,
    s: f64,
};

/// Compute decayed basis values `(C, S)` from spec/18-springs.md for elapsed
/// time `t >= 0`, angular frequency `w > 0`, and decay rate `a >= 0`.
pub fn computeBasis(w: f64, a: f64, t: f64) Basis {
    if (t == 0) return .{ .c = 1.0, .s = 0.0 };
    const env = @exp(-a * t);
    const d = w * w - a * a;
    const z = d * t * t;

    // Near the critical point `d*t^2 -> 0`, evaluate cos(sqrt(d)*t) and
    // sin(sqrt(d)*t)/sqrt(d) via alternating power series in `z = d*t^2`:
    //   cos(sqrt(z))       = 1 - z/2! + z^2/4! - z^3/6! + z^4/8!
    //   sin(sqrt(z))/sqrt(d) = t * (1 - z/3! + z^2/5! - z^3/7! + z^4/9!)
    // Exact for both positive and negative d without branch cancellation!
    if (@abs(z) <= 1.0e-3) {
        const z2 = z * z;
        const z3 = z2 * z;
        const z4 = z3 * z;
        const cos_term = 1.0 - z / 2.0 + z2 / 24.0 - z3 / 720.0 + z4 / 40320.0;
        const sinc_term = 1.0 - z / 6.0 + z2 / 120.0 - z3 / 5040.0 + z4 / 362880.0;
        return .{
            .c = env * cos_term,
            .s = env * t * sinc_term,
        };
    }

    if (d > 0) {
        const b = @sqrt(d);
        const bt = b * t;
        return .{
            .c = env * @cos(bt),
            .s = env * (@sin(bt) / b),
        };
    }

    // Overdamped branch (d < 0): avoid exp(+bt) overflow via E1, E2 from spec/18.
    const b = @sqrt(-d);
    const sum = a + b;
    const e1 = @exp(-(w * w * t) / sum);
    const e2 = @exp(-sum * t);
    return .{
        .c = 0.5 * (e1 + e2),
        .s = (e1 - e2) / (2.0 * b),
    };
}

/// Evaluate constant-target analytic solution after elapsed time `dt >= 0`.
pub fn evalConstant(
    x: f64,
    v: f64,
    target: f64,
    params: spring_params.SpringParams,
    dt: f64,
) struct { position: f64, velocity: f64 } {
    if (dt <= 0) return .{ .position = x, .velocity = v };
    const w = params.omega();
    const a = params.decay();
    const y = x - target;
    const basis = computeBasis(w, a, dt);
    const x_next = target + basis.c * y + basis.s * (v + a * y);
    const v_next = basis.c * v - basis.s * (w * w * y + a * v);
    return .{ .position = x_next, .velocity = v_next };
}

/// Evaluate a target moving linearly at constant velocity `target_vel` (ramp).
/// Shifts into the co-moving frame per spec/18-springs.md:
///   y_rel = x - g + c*u/k,  v_rel = v - u
pub fn evalRamp(
    x: f64,
    v: f64,
    target: f64,
    target_vel: f64,
    params: spring_params.SpringParams,
    dt: f64,
) struct { position: f64, velocity: f64, target: f64 } {
    if (dt <= 0) return .{ .position = x, .velocity = v, .target = target };
    const lag = (params.damping * target_vel) / params.stiffness;
    const x_rel = (x - target) + lag;
    const v_rel = v - target_vel;
    const solved = evalConstant(x_rel, v_rel, 0.0, params, dt);
    const next_target = target + target_vel * dt;
    return .{
        .position = next_target - lag + solved.position,
        .velocity = target_vel + solved.velocity,
        .target = next_target,
    };
}

/// Stateful scalar analytic spring carrying parameters, target, optional ramp
/// velocity, timestamp tracking, lifetime, and settlement tolerance.
pub const AnalyticSpring = struct {
    position: f64 = 0,
    velocity: f64 = 0,
    target: f64 = 0,
    target_velocity: f64 = 0, // Nonzero only when ramp mode is opted in.
    params: spring_params.SpringParams,
    tolerance: tolerances.Tolerance = tolerances.Tolerance.unit,
    elapsed_s: f64 = 0,
    last_time_s: ?f64 = null,
    settled: bool = true,
    lifetime_expired: bool = false,
    backward_timestamps: u64 = 0,

    pub fn init(initial: f64, target: f64, params: spring_params.SpringParams, tol: tolerances.Tolerance) errors.Error!AnalyticSpring {
        if (!std.math.isFinite(initial) or !std.math.isFinite(target)) return error.NonFiniteInput;
        try params.validate();
        if (!tol.isValid()) return error.InvalidParameters;
        return .{
            .position = initial,
            .velocity = 0,
            .target = target,
            .params = params,
            .tolerance = tol,
            .settled = tol.isSettled(initial, target, 0),
        };
    }

    /// Mechanical energy `E = 0.5*m*v^2 + 0.5*k*(x-g)^2` (monotonically decreases for damping > 0).
    pub fn energy(self: AnalyticSpring) f64 {
        const y = self.position - self.target;
        return 0.5 * self.params.mass * self.velocity * self.velocity +
            0.5 * self.params.stiffness * y * y;
    }

    /// Advance by elapsed delta `dt >= 0` in seconds.
    pub fn advanceDt(self: *AnalyticSpring, dt: f64) errors.Error!Sample {
        if (!std.math.isFinite(dt)) return error.NonFiniteInput;
        if (dt < 0) {
            self.backward_timestamps += 1;
            return self.sample();
        }
        if (self.settled or self.lifetime_expired or dt == 0) {
            return self.sample();
        }

        var step = dt;
        var hit_lifetime = false;
        if (self.params.lifetime_s) |lt| {
            if (self.elapsed_s + step >= lt) {
                step = @max(0.0, lt - self.elapsed_s);
                hit_lifetime = true;
            }
        }

        if (self.target_velocity != 0) {
            const r = evalRamp(self.position, self.velocity, self.target, self.target_velocity, self.params, step);
            self.position = r.position;
            self.velocity = r.velocity;
            self.target = r.target;
        } else {
            const r = evalConstant(self.position, self.velocity, self.target, self.params, step);
            self.position = r.position;
            self.velocity = r.velocity;
        }
        self.elapsed_s += step;

        if (!std.math.isFinite(self.position) or !std.math.isFinite(self.velocity)) {
            self.position = self.target;
            self.velocity = 0;
            self.settled = true;
            return error.NonFiniteInput;
        }

        if (hit_lifetime) {
            self.lifetime_expired = true;
            self.position = self.target;
            self.velocity = 0;
            self.settled = true;
            return self.sample();
        }

        if (self.target_velocity == 0 and self.tolerance.isSettled(self.position, self.target, self.velocity)) {
            self.position = self.target;
            self.velocity = 0;
            self.settled = true;
        }
        return self.sample();
    }

    /// Advance to absolute timestamp `time_s`, discarding backward timestamps.
    pub fn advanceTo(self: *AnalyticSpring, time_s: f64) errors.Error!Sample {
        if (!std.math.isFinite(time_s)) return error.NonFiniteInput;
        if (self.last_time_s) |prev| {
            if (time_s < prev) {
                self.backward_timestamps += 1;
                return self.sample();
            }
            const dt = time_s - prev;
            self.last_time_s = time_s;
            return self.advanceDt(dt);
        }
        self.last_time_s = time_s;
        return self.sample();
    }

    /// Sample state at `time_s` without mutating stored solution.
    pub fn peekAt(self: AnalyticSpring, time_s: f64) errors.Error!Sample {
        if (!std.math.isFinite(time_s)) return error.NonFiniteInput;
        const dt = if (self.last_time_s) |prev| @max(0.0, time_s - prev) else 0.0;
        if (self.settled or dt == 0) return self.sample();
        if (self.target_velocity != 0) {
            const r = evalRamp(self.position, self.velocity, self.target, self.target_velocity, self.params, dt);
            return .{ .position = r.position, .velocity = r.velocity, .settled = false };
        }
        const r = evalConstant(self.position, self.velocity, self.target, self.params, dt);
        return .{
            .position = r.position,
            .velocity = r.velocity,
            .settled = self.tolerance.isSettled(r.position, self.target, r.velocity),
        };
    }

    /// Velocity-preserving retarget: samples old solution at current time `at_time_s`
    /// (if provided), preserves exact `(x, v)`, and replaces target `g`.
    pub fn retarget(self: *AnalyticSpring, new_target: f64, at_time_s: ?f64) errors.Error!void {
        if (!std.math.isFinite(new_target)) return error.NonFiniteInput;
        if (at_time_s) |t| _ = try self.advanceTo(t);
        self.target = new_target;
        self.target_velocity = 0;
        self.elapsed_s = 0;
        self.lifetime_expired = false;
        self.settled = self.tolerance.isSettled(self.position, new_target, self.velocity);
    }

    /// Enable linear moving-target ramp at speed `u`.
    pub fn setRamp(self: *AnalyticSpring, new_target: f64, target_vel: f64) errors.Error!void {
        if (!std.math.isFinite(new_target) or !std.math.isFinite(target_vel)) return error.NonFiniteInput;
        self.target = new_target;
        self.target_velocity = target_vel;
        self.elapsed_s = 0;
        self.lifetime_expired = false;
        self.settled = false;
    }

    /// Inject velocity impulse (e.g. gesture release handoff).
    pub fn setVelocity(self: *AnalyticSpring, velocity: f64) errors.Error!void {
        if (!std.math.isFinite(velocity)) return error.NonFiniteInput;
        self.velocity = velocity;
        self.settled = self.tolerance.isSettled(self.position, self.target, self.velocity);
    }

    /// Force snap to target immediately (e.g. reduced motion or `finish()`).
    pub fn snapToTarget(self: *AnalyticSpring) void {
        self.position = self.target;
        self.velocity = 0;
        self.target_velocity = 0;
        self.settled = true;
    }

    pub fn sample(self: AnalyticSpring) Sample {
        return .{
            .position = self.position,
            .velocity = self.velocity,
            .settled = self.settled,
            .lifetime_expired = self.lifetime_expired,
        };
    }
};

test "analytic spring matches spec/18 golden case and multi-step invariance" {
    const p = try spring_params.SpringParams.physical(1.0, 100.0, 20.0);
    var single = try AnalyticSpring.init(0.0, 1.0, p, tolerances.Tolerance.unit);
    const s1 = try single.advanceDt(0.1);
    const expected_x = 1.0 - 2.0 / @exp(1.0);
    const expected_v = 10.0 / @exp(1.0);
    try std.testing.expectApproxEqAbs(expected_x, s1.position, 1e-12);
    try std.testing.expectApproxEqAbs(expected_v, s1.velocity, 1e-12);

    var stepped = try AnalyticSpring.init(0.0, 1.0, p, tolerances.Tolerance.unit);
    for (0..10) |_| _ = try stepped.advanceDt(0.01);
    try std.testing.expectApproxEqAbs(s1.position, stepped.position, 1e-11);
    try std.testing.expectApproxEqAbs(s1.velocity, stepped.velocity, 1e-11);
}

test "analytic spring handles underdamped, overdamped, near-critical, undamped lifetime, and ramp" {
    // Near-critical sweep around zeta = 1.0
    const zetas = [_]f64{ 0.995, 0.999, 0.9999, 1.0, 1.0001, 1.001, 1.005 };
    var prev_x: ?f64 = null;
    for (zetas) |z| {
        const p = try spring_params.SpringParams.physical(1.0, 100.0, 20.0 * z);
        var s = try AnalyticSpring.init(0.0, 1.0, p, tolerances.Tolerance.unit);
        const r = try s.advanceDt(0.2);
        try std.testing.expect(std.math.isFinite(r.position));
        if (prev_x) |px| {
            // Smooth monotonic decrease in position with damping around critical.
            try std.testing.expect(@abs(r.position - px) < 0.01);
        }
        prev_x = r.position;
    }

    // Overdamped large dt stays finite (no exp(+bt) overflow) and matches slow pole decay (tau ≈ 8s).
    const over = try spring_params.SpringParams.physical(1.0, 25.0, 200.0);
    var os = try AnalyticSpring.init(0.0, 100.0, over, tolerances.Tolerance.pixels);
    const mid_over = try os.advanceDt(10.0);
    try std.testing.expect(mid_over.position > 70.0 and mid_over.position < 73.0 and !mid_over.settled);
    const o_res = try os.advanceDt(100.0);
    try std.testing.expectApproxEqAbs(@as(f64, 100.0), o_res.position, 0.05);
    try std.testing.expect(o_res.settled);

    // Undamped oscillator stops strictly at its explicit lifetime.
    const und = try spring_params.SpringParams.physicalWithLifetime(1.0, 100.0, 0.0, 0.5);
    var us = try AnalyticSpring.init(0.0, 1.0, und, tolerances.Tolerance.unit);
    _ = try us.advanceDt(0.25);
    try std.testing.expect(!us.lifetime_expired);
    _ = try us.advanceDt(0.5);
    try std.testing.expect(us.lifetime_expired);
    try std.testing.expect(us.settled);

    // Moving-target ramp reaches steady-state lag c*u/k and speed u.
    const ramp_p = try spring_params.SpringParams.physical(1.0, 100.0, 20.0);
    var rs = try AnalyticSpring.init(0.0, 0.0, ramp_p, tolerances.Tolerance.unit);
    try rs.setRamp(0.0, 50.0);
    _ = try rs.advanceDt(3.0);
    const expected_lag = (20.0 * 50.0) / 100.0;
    try std.testing.expectApproxEqAbs(rs.target - expected_lag, rs.position, 1e-4);
    try std.testing.expectApproxEqAbs(@as(f64, 50.0), rs.velocity, 1e-4);
}
