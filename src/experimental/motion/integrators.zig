//! Alternative numerical ODE integrators (semi-implicit Euler, velocity Verlet,
//! RK4, implicit backward Euler for stiff springs, and step-doubling adaptive
//! RK4) for coupled physics systems and accuracy cross-checks against the exact
//! analytic spring solver (spec/18-springs.md, spec/27-physics.md).
const std = @import("std");
const errors = @import("../../motion/errors.zig");
const spring_params = @import("../../motion/spring_params.zig");
const spring_solver = @import("../../motion/spring_solver.zig");

pub const PhaseState = struct {
    x: f64,
    v: f64,
};

pub const IntegratorKind = enum(u8) {
    semi_implicit_euler,
    velocity_verlet,
    rk4,
    backward_euler,
};

fn accel(x: f64, v: f64, target: f64, params: spring_params.SpringParams) f64 {
    return (-params.stiffness * (x - target) - params.damping * v) / params.mass;
}

/// Semi-implicit (symplectic) Euler step — first-order, energy-bounded for small dt.
pub fn stepSemiImplicitEuler(st: PhaseState, target: f64, params: spring_params.SpringParams, dt: f64) PhaseState {
    const a = accel(st.x, st.v, target, params);
    const v_next = st.v + a * dt;
    const x_next = st.x + v_next * dt;
    return .{ .x = x_next, .v = v_next };
}

/// Velocity Verlet step — second-order symplectic, handling velocity-dependent damping.
pub fn stepVelocityVerlet(st: PhaseState, target: f64, params: spring_params.SpringParams, dt: f64) PhaseState {
    const a0 = accel(st.x, st.v, target, params);
    const x_next = st.x + st.v * dt + 0.5 * a0 * dt * dt;
    // Predictor velocity for damping term at t + dt.
    const v_pred = st.v + a0 * dt;
    const a1 = accel(x_next, v_pred, target, params);
    const v_next = st.v + 0.5 * (a0 + a1) * dt;
    return .{ .x = x_next, .v = v_next };
}

/// Classical fourth-order Runge-Kutta (RK4) step.
pub fn stepRk4(st: PhaseState, target: f64, params: spring_params.SpringParams, dt: f64) PhaseState {
    const k1x = st.v;
    const k1v = accel(st.x, st.v, target, params);

    const k2x = st.v + 0.5 * dt * k1v;
    const k2v = accel(st.x + 0.5 * dt * k1x, k2x, target, params);

    const k3x = st.v + 0.5 * dt * k2v;
    const k3v = accel(st.x + 0.5 * dt * k2x, k3x, target, params);

    const k4x = st.v + dt * k3v;
    const k4v = accel(st.x + dt * k3x, k4x, target, params);

    const w = dt / 6.0;
    return .{
        .x = st.x + w * (k1x + 2.0 * k2x + 2.0 * k3x + k4x),
        .v = st.v + w * (k1v + 2.0 * k2v + 2.0 * k3v + k4v),
    };
}

/// Unconditionally stable implicit backward Euler step solving the 2x2 linear
/// damped-spring system analytically:
///   (I - h*J) * [x_next, v_next] = [x, v + h*(k/m)*g]
pub fn stepBackwardEuler(st: PhaseState, target: f64, params: spring_params.SpringParams, dt: f64) PhaseState {
    const k_m = params.stiffness / params.mass;
    const c_m = params.damping / params.mass;
    const det = 1.0 + dt * c_m + dt * dt * k_m;
    const rhs_x = st.x;
    const rhs_v = st.v + dt * k_m * target;
    const x_next = ((1.0 + dt * c_m) * rhs_x + dt * rhs_v) / det;
    const v_next = (-dt * k_m * (rhs_x - target) + st.v) / det;
    return .{ .x = x_next, .v = v_next };
}

pub fn step(kind: IntegratorKind, st: PhaseState, target: f64, params: spring_params.SpringParams, dt: f64) PhaseState {
    return switch (kind) {
        .semi_implicit_euler => stepSemiImplicitEuler(st, target, params, dt),
        .velocity_verlet => stepVelocityVerlet(st, target, params, dt),
        .rk4 => stepRk4(st, target, params, dt),
        .backward_euler => stepBackwardEuler(st, target, params, dt),
    };
}

/// Conservative stability upper bound `dt_max` for explicit integrators.
pub fn explicitStabilityLimit(params: spring_params.SpringParams) f64 {
    const w = params.omega();
    if (w <= 0) return std.math.inf(f64);
    const z = params.dampingRatio();
    // Account for damping tightening the explicit spectral radius.
    const factor = if (z < 1.0) 1.0 else (1.0 / (z + @sqrt(z * z - 1.0)));
    return (1.5 / w) * factor;
}

/// Adaptive RK4 using step-doubling error control over `[0, total_dt]`.
pub fn integrateAdaptiveRk4(
    initial: PhaseState,
    target: f64,
    params: spring_params.SpringParams,
    total_dt: f64,
    abs_tol: f64,
    max_substeps: usize,
) errors.Error!struct { state: PhaseState, substeps: usize, max_err: f64 } {
    if (!std.math.isFinite(total_dt) or total_dt < 0) return error.InvalidDuration;
    if (!std.math.isFinite(abs_tol) or abs_tol <= 0) return error.InvalidParameters;
    try params.validate();
    if (total_dt == 0) return .{ .state = initial, .substeps = 0, .max_err = 0 };

    var st = initial;
    var remaining = total_dt;
    var h = @min(total_dt, explicitStabilityLimit(params) * 0.5);
    var used: usize = 0;
    var worst_err: f64 = 0;

    while (remaining > 1e-12 and used < max_substeps) {
        h = @min(h, remaining);
        const full = stepRk4(st, target, params, h);
        const mid = stepRk4(st, target, params, 0.5 * h);
        const double = stepRk4(mid, target, params, 0.5 * h);
        const err = @max(@abs(double.x - full.x), @abs(double.v - full.v) * 0.05);

        if (err <= abs_tol or h <= remaining * 1e-4) {
            // Richardson extrapolation adds 5th-order accuracy for free.
            st = .{
                .x = double.x + (double.x - full.x) / 15.0,
                .v = double.v + (double.v - full.v) / 15.0,
            };
            remaining -= h;
            used += 1;
            worst_err = @max(worst_err, err);
            const scale = if (err > 0) std.math.clamp(0.9 * std.math.pow(f64, abs_tol / err, 0.2), 0.5, 2.5) else 2.0;
            h *= scale;
        } else {
            const scale = std.math.clamp(0.9 * std.math.pow(f64, abs_tol / err, 0.25), 0.1, 0.5);
            h *= scale;
        }
    }
    return .{ .state = st, .substeps = used, .max_err = worst_err };
}

test "RK4 and adaptive RK4 closely track exact analytic spring while backward Euler stays stable on stiff springs" {
    const p = try spring_params.SpringParams.physical(1.0, 100.0, 20.0);
    const exact = spring_solver.evalConstant(0.0, 0.0, 1.0, p, 0.1);

    var rk: PhaseState = .{ .x = 0.0, .v = 0.0 };
    for (0..10) |_| rk = stepRk4(rk, 1.0, p, 0.01);
    try std.testing.expectApproxEqAbs(exact.position, rk.x, 2e-6);
    try std.testing.expectApproxEqAbs(exact.velocity, rk.v, 2e-5);

    var vv: PhaseState = .{ .x = 0.0, .v = 0.0 };
    for (0..100) |_| vv = stepVelocityVerlet(vv, 1.0, p, 0.001);
    try std.testing.expectApproxEqAbs(exact.position, vv.x, 1e-4);

    const adap = try integrateAdaptiveRk4(.{ .x = 0, .v = 0 }, 1.0, p, 0.5, 1e-7, 256);
    const exact_half = spring_solver.evalConstant(0.0, 0.0, 1.0, p, 0.5);
    try std.testing.expectApproxEqAbs(exact_half.position, adap.state.x, 1e-6);

    // Very stiff spring blows up explicit Euler at dt=0.1 but backward Euler converges stably.
    const stiff = try spring_params.SpringParams.physical(1.0, 10_000.0, 200.0);
    var be: PhaseState = .{ .x = 0, .v = 0 };
    for (0..50) |_| be = stepBackwardEuler(be, 1.0, stiff, 0.1);
    try std.testing.expect(std.math.isFinite(be.x));
    try std.testing.expectApproxEqAbs(@as(f64, 1.0), be.x, 0.02);
}
