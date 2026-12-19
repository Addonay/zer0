//! Spring parameterization supporting both physical `(mass, stiffness, damping)`
//! and perceptual `(response, bounce)` forms with inspector conversion helpers
//! (spec/18-springs.md, spec/47-motion-api.md).
const std = @import("std");
const core = @import("../core/root.zig");
const errors = @import("errors.zig");

pub const Regime = enum(u8) {
    undamped,
    underdamped,
    critical,
    overdamped,
};

pub const SpringParams = struct {
    mass: f64,
    stiffness: f64,
    damping: f64,
    /// Optional explicit lifetime required when `damping == 0` (undamped oscillator).
    lifetime_s: ?f64 = null,

    pub fn physical(mass: f64, stiffness: f64, damping: f64) errors.Error!SpringParams {
        if (!std.math.isFinite(mass) or !std.math.isFinite(stiffness) or !std.math.isFinite(damping)) {
            return error.NonFiniteInput;
        }
        if (mass <= 0 or stiffness <= 0 or damping < 0) return error.InvalidParameters;
        return .{ .mass = mass, .stiffness = stiffness, .damping = damping };
    }

    pub fn physicalWithLifetime(mass: f64, stiffness: f64, damping: f64, lifetime_s: f64) errors.Error!SpringParams {
        var p = try physical(mass, stiffness, damping);
        if (!std.math.isFinite(lifetime_s) or lifetime_s <= 0) return error.InvalidDuration;
        p.lifetime_s = lifetime_s;
        return p;
    }

    /// Perceptual constructor per spec/47-motion-api.md:
    ///   omega = 2*pi / response_seconds
    ///   zeta  = 1 - bounce          (bounce >= 0)
    ///   zeta  = 1 / (1 + bounce)    (bounce < 0)
    ///   mass  = 1, stiffness = omega^2, damping = 2 * zeta * omega
    /// Requires finite positive `response_s` and `bounce` in `(-1, 1)`.
    /// Note: `response_s` is perceptual stiffness scale, NOT a hard completion deadline.
    pub fn response(response_s: f64, bounce: f64) errors.Error!SpringParams {
        if (!std.math.isFinite(response_s) or !std.math.isFinite(bounce)) {
            return error.NonFiniteInput;
        }
        if (response_s <= 0 or bounce <= -1.0 or bounce >= 1.0) {
            return error.InvalidParameters;
        }
        const w = std.math.tau / response_s;
        const zeta = if (bounce >= 0) 1.0 - bounce else 1.0 / (1.0 + bounce);
        return .{
            .mass = 1.0,
            .stiffness = w * w,
            .damping = 2.0 * zeta * w,
        };
    }

    pub fn responseDuration(dur: core.time.Duration, bounce: f64) errors.Error!SpringParams {
        return response(dur.toSeconds(), bounce);
    }

    pub fn validate(self: SpringParams) errors.Error!void {
        if (!std.math.isFinite(self.mass) or !std.math.isFinite(self.stiffness) or !std.math.isFinite(self.damping)) {
            return error.NonFiniteInput;
        }
        if (self.mass <= 0 or self.stiffness <= 0 or self.damping < 0) return error.InvalidParameters;
        if (self.damping == 0) {
            const lt = self.lifetime_s orelse return error.UndampedRequiresLifetime;
            if (!std.math.isFinite(lt) or lt <= 0) return error.InvalidDuration;
        }
        if (self.lifetime_s) |lt| {
            if (!std.math.isFinite(lt) or lt <= 0) return error.InvalidDuration;
        }
    }

    /// Angular frequency `w = sqrt(k / m)`.
    pub fn omega(self: SpringParams) f64 {
        return @sqrt(self.stiffness / self.mass);
    }

    /// Decay rate `a = c / (2 * m)`.
    pub fn decay(self: SpringParams) f64 {
        return self.damping / (2.0 * self.mass);
    }

    /// Damping ratio `zeta = a / w`.
    pub fn dampingRatio(self: SpringParams) f64 {
        return self.decay() / self.omega();
    }

    /// Discriminant `d = w^2 - a^2`.
    pub fn discriminant(self: SpringParams) f64 {
        const w = self.omega();
        const a = self.decay();
        return w * w - a * a;
    }

    pub fn regime(self: SpringParams) Regime {
        if (self.damping == 0) return .undamped;
        const z = self.dampingRatio();
        if (@abs(z - 1.0) <= 1e-6) return .critical;
        return if (z < 1.0) .underdamped else .overdamped;
    }

    /// Convert physical form back to perceptual `(response_s, bounce)` for inspector display.
    pub fn toPerceptual(self: SpringParams) struct { response_s: f64, bounce: f64 } {
        const w = self.omega();
        const z = self.dampingRatio();
        const bounce = if (z <= 1.0)
            1.0 - z
        else
            (1.0 / z) - 1.0;
        return .{ .response_s = std.math.tau / w, .bounce = bounce };
    }

    /// Estimated 99% settling time for inspector budgeting (not a hard deadline).
    pub fn estimatedSettleSeconds(self: SpringParams) f64 {
        if (self.damping == 0) return self.lifetime_s orelse std.math.inf(f64);
        const w = self.omega();
        const z = self.dampingRatio();
        if (z < 1.0) return 4.6 / (z * w);
        if (@abs(z - 1.0) <= 1e-6) return 6.64 / w;
        const slow_rate = w * (z - @sqrt(z * z - 1.0));
        return 4.6 / slow_rate;
    }
};

test "spring params convert cleanly between perceptual and physical representations" {
    const p = try SpringParams.response(0.35, 0.25);
    try p.validate();
    try std.testing.expectEqual(Regime.underdamped, p.regime());
    const insp = p.toPerceptual();
    try std.testing.expectApproxEqAbs(@as(f64, 0.35), insp.response_s, 1e-9);
    try std.testing.expectApproxEqAbs(@as(f64, 0.25), insp.bounce, 1e-9);

    const over = try SpringParams.response(0.4, -0.5);
    try std.testing.expectEqual(Regime.overdamped, over.regime());
    const over_insp = over.toPerceptual();
    try std.testing.expectApproxEqAbs(@as(f64, -0.5), over_insp.bounce, 1e-9);

    try std.testing.expectError(error.InvalidParameters, SpringParams.response(0.2, 1.0));
    try std.testing.expectError(error.InvalidParameters, SpringParams.response(0.2, -1.0));
    try std.testing.expectError(error.InvalidParameters, SpringParams.response(0.0, 0.0));
    try std.testing.expectError(error.NonFiniteInput, SpringParams.physical(std.math.nan(f64), 100, 10));

    const undamped = try SpringParams.physical(1.0, 100.0, 0.0);
    try std.testing.expectError(error.UndampedRequiresLifetime, undamped.validate());
    const bounded = try SpringParams.physicalWithLifetime(1.0, 100.0, 0.0, 2.0);
    try bounded.validate();
}
