//! Easing specifications wrapping `core.easing` and `core.bezier`, plus the
//! velocity-preserving C1 cubic Hermite segment used when transitioning from a
//! spring into a bounded tween (spec/47-motion-api.md).
const std = @import("std");
const core = @import("../core/root.zig");
const errors = @import("errors.zig");

pub const EasingKind = enum(u8) {
    linear,
    in_quad,
    out_quad,
    in_out_quad,
    in_cubic,
    out_cubic,
    in_out_cubic,
    in_quart,
    out_quart,
    in_out_quart,
    in_expo,
    out_expo,
    in_out_expo,
    in_sine,
    out_sine,
    in_out_sine,
    bezier,
    steps,
};

pub const StepPosition = enum(u8) { start, end };

pub const EasingSpec = union(enum) {
    named: EasingKind,
    bezier: core.easing.CubicBezier,
    steps: struct { count: u32, pos: StepPosition = .end },

    pub const linear: EasingSpec = .{ .named = .linear };
    pub const in_cubic: EasingSpec = .{ .named = .in_cubic };
    pub const out_cubic: EasingSpec = .{ .named = .out_cubic };
    pub const in_out_cubic: EasingSpec = .{ .named = .in_out_cubic };

    pub fn eval(self: EasingSpec, t: f64) f64 {
        const u = std.math.clamp(t, 0.0, 1.0);
        return switch (self) {
            .named => |curve| switch (curve) {
                .linear => u,
                .in_quad => u * u,
                .out_quad => 1.0 - (1.0 - u) * (1.0 - u),
                .in_out_quad => if (u < 0.5) 2.0 * u * u else 1.0 - 2.0 * (1.0 - u) * (1.0 - u),
                .in_cubic => u * u * u,
                .out_cubic => 1.0 - (1.0 - u) * (1.0 - u) * (1.0 - u),
                .in_out_cubic => if (u < 0.5) 4.0 * u * u * u else 1.0 - 4.0 * (1.0 - u) * (1.0 - u) * (1.0 - u),
                .in_quart => u * u * u * u,
                .out_quart => 1.0 - std.math.pow(f64, 1.0 - u, 4.0),
                .in_out_quart => if (u < 0.5) 8.0 * u * u * u * u else 1.0 - 8.0 * std.math.pow(f64, 1.0 - u, 4.0),
                .in_expo => if (u == 0.0) 0.0 else std.math.pow(f64, 2.0, 10.0 * (u - 1.0)),
                .out_expo => if (u == 1.0) 1.0 else 1.0 - std.math.pow(f64, 2.0, -10.0 * u),
                .in_out_expo => if (u == 0.0 or u == 1.0) u else if (u < 0.5) 0.5 * std.math.pow(f64, 2.0, 20.0 * u - 10.0) else 1.0 - 0.5 * std.math.pow(f64, 2.0, -20.0 * u + 10.0),
                .in_sine => 1.0 - @cos(u * std.math.pi * 0.5),
                .out_sine => @sin(u * std.math.pi * 0.5),
                .in_out_sine => -(@cos(std.math.pi * u) - 1.0) * 0.5,
                .bezier => core.easing.CubicBezier.standard.sample(@floatCast(u)),
                .steps => u,
            },
            .bezier => |b| b.sample(@floatCast(u)),
            .steps => |st| blk: {
                if (st.count == 0) break :blk u;
                const n: f64 = @floatFromInt(st.count);
                if (u >= 1.0) break :blk 1.0;
                const scaled = u * n;
                const step_idx = if (st.pos == .start) @ceil(scaled) else @floor(scaled);
                break :blk std.math.clamp(step_idx / n, 0.0, 1.0);
            },
        };
    }

    /// Numerical derivative `de/dt` using central difference on `[0, 1]`.
    pub fn derivative(self: EasingSpec, t: f64) f64 {
        const eps = 1.0e-5;
        const lo = @max(0.0, t - eps);
        const hi = @min(1.0, t + eps);
        if (hi <= lo) return 0;
        return (self.eval(hi) - self.eval(lo)) / (hi - lo);
    }
};

/// Velocity-aware cubic Hermite segment over duration `D > 0` satisfying:
///   p(0) = x0, p'(0) = v0, p(D) = x1, p'(D) = v1
/// Used when handing off from a spring with live velocity into a fixed-duration
/// tween without a C1 discontinuity (spec/47-motion-api.md).
pub const HermiteSegment = struct {
    x0: f64,
    v0: f64,
    x1: f64,
    v1: f64,
    duration_s: f64,
    clamped_range: ?struct { min: f64, max: f64 } = null,

    pub fn init(x0: f64, v0: f64, x1: f64, v1: f64, duration_s: f64) errors.Error!HermiteSegment {
        if (!std.math.isFinite(x0) or !std.math.isFinite(v0) or
            !std.math.isFinite(x1) or !std.math.isFinite(v1) or
            !std.math.isFinite(duration_s))
        {
            return error.NonFiniteInput;
        }
        if (duration_s <= 0) return error.InvalidDuration;
        return .{
            .x0 = x0,
            .v0 = v0,
            .x1 = x1,
            .v1 = v1,
            .duration_s = duration_s,
        };
    }

    pub const Sample = struct {
        position: f64,
        velocity: f64,
        was_clamped: bool = false,
        finished: bool = false,
    };

    pub fn sample(self: HermiteSegment, elapsed_s: f64) Sample {
        if (elapsed_s <= 0) {
            return self.applyClamp(self.x0, self.v0, false);
        }
        if (elapsed_s >= self.duration_s) {
            return self.applyClamp(self.x1, self.v1, true);
        }
        const d = self.duration_s;
        const t = elapsed_s / d;
        const t2 = t * t;
        const t3 = t2 * t;

        const h00 = 2.0 * t3 - 3.0 * t2 + 1.0;
        const h10 = t3 - 2.0 * t2 + t;
        const h01 = -2.0 * t3 + 3.0 * t2;
        const h11 = t3 - t2;
        const pos = h00 * self.x0 + h10 * d * self.v0 + h01 * self.x1 + h11 * d * self.v1;

        const dh00 = (6.0 * t2 - 6.0 * t) / d;
        const dh10 = 3.0 * t2 - 4.0 * t + 1.0;
        const dh01 = (-6.0 * t2 + 6.0 * t) / d;
        const dh11 = 3.0 * t2 - 2.0 * t;
        const vel = dh00 * self.x0 + dh10 * self.v0 + dh01 * self.x1 + dh11 * self.v1;

        return self.applyClamp(pos, vel, false);
    }

    fn applyClamp(self: HermiteSegment, pos: f64, vel: f64, finished: bool) Sample {
        if (self.clamped_range) |r| {
            const c = std.math.clamp(pos, r.min, r.max);
            return .{
                .position = c,
                .velocity = vel,
                .was_clamped = (c != pos),
                .finished = finished,
            };
        }
        return .{ .position = pos, .velocity = vel, .finished = finished };
    }

    /// Detect whether the Hermite curve overshoots `[min, max]` due to a high
    /// outgoing velocity (e.g. bounded opacity channel diagnostic).
    pub fn overshootsRange(self: HermiteSegment, lo: f64, hi: f64, samples: usize) bool {
        const steps = @max(samples, 8);
        for (0..steps + 1) |i| {
            const t = self.duration_s * (@as(f64, @floatFromInt(i)) / @as(f64, @floatFromInt(steps)));
            const p = self.sample(t).position;
            if (p < lo - 1e-9 or p > hi + 1e-9) return true;
        }
        return false;
    }
};

test "hermite segment preserves endpoint position and velocity and detects alpha overshoot" {
    const seg = try HermiteSegment.init(0.5, 8.0, 1.0, 0.0, 0.25);
    const s0 = seg.sample(0.0);
    const s1 = seg.sample(0.25);
    try std.testing.expectApproxEqAbs(@as(f64, 0.5), s0.position, 1e-12);
    try std.testing.expectApproxEqAbs(@as(f64, 8.0), s0.velocity, 1e-12);
    try std.testing.expectApproxEqAbs(@as(f64, 1.0), s1.position, 1e-12);
    try std.testing.expectApproxEqAbs(@as(f64, 0.0), s1.velocity, 1e-12);
    try std.testing.expect(s1.finished);
    // High outgoing velocity toward alpha=1.0 necessarily overshoots [0, 1].
    try std.testing.expect(seg.overshootsRange(0.0, 1.0, 32));

    var bounded = seg;
    bounded.clamped_range = .{ .min = 0.0, .max = 1.0 };
    const mid = bounded.sample(0.18);
    try std.testing.expect(mid.was_clamped);
    try std.testing.expectEqual(@as(f64, 1.0), mid.position);

    const step_e = EasingSpec{ .steps = .{ .count = 4, .pos = .end } };
    try std.testing.expectEqual(@as(f64, 0.25), step_e.eval(0.3));
}
