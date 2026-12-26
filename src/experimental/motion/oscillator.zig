//! Harmonic and periodic motion generators (sine, triangle, breath, damped
//! pulse, wobble) driven by `PhaseClock`, honoring reduced-motion suppression.
const std = @import("std");
const clock = @import("../../motion/clock.zig");
const reduced_motion = @import("../../motion/reduced_motion.zig");

pub const Waveform = enum(u8) {
    sine,
    triangle,
    breath,
    pulse,
    wobble,
};

pub const Oscillator = struct {
    waveform: Waveform = .sine,
    amplitude: f64 = 1.0,
    center: f64 = 0.0,
    phase_offset: f64 = 0.0,
    clock: clock.PhaseClock = .{ .period_s = 1.0 },
    is_decorative: bool = true,

    pub fn evalPhase(waveform: Waveform, normalized_phase: f64) f64 {
        const p = @mod(normalized_phase, 1.0);
        return switch (waveform) {
            .sine => @sin(p * std.math.tau),
            .triangle => if (p < 0.25)
                4.0 * p
            else if (p < 0.75)
                2.0 - 4.0 * p
            else
                4.0 * p - 4.0,
            // Asymmetric inhale/exhale curve in [0, 1].
            .breath => blk: {
                const s = 0.5 - 0.5 * @cos(p * std.math.tau);
                break :blk s * s * (3.0 - 2.0 * s);
            },
            // Sharp attack, smooth exponential decay in [0, 1].
            .pulse => @exp(-6.0 * p) * @sin(std.math.pi * std.math.clamp(p * 4.0, 0.0, 1.0)),
            // Decaying damped sinusoid wobble over a single cycle.
            .wobble => @exp(-4.0 * p) * @sin(p * std.math.tau * 3.0),
        };
    }

    pub fn sample(self: Oscillator, prefs: reduced_motion.MotionPreferences) f64 {
        if (prefs.reduce_motion and self.is_decorative) return self.center;
        return self.center + self.amplitude * evalPhase(self.waveform, self.clock.phase + self.phase_offset);
    }

    pub fn advanceDt(self: *Oscillator, dt_s: f64, prefs: reduced_motion.MotionPreferences) f64 {
        self.clock.setPaused(.reduced_motion, prefs.reduce_motion and self.is_decorative);
        _ = self.clock.advanceDt(dt_s);
        return self.sample(prefs);
    }
};

test "oscillator waveforms stay bounded and pause under reduced motion" {
    var osc: Oscillator = .{ .waveform = .breath, .amplitude = 10, .center = 2 };
    for (0..100) |i| {
        const v = Oscillator.evalPhase(.breath, @as(f64, @floatFromInt(i)) / 100.0);
        try std.testing.expect(v >= -1e-9 and v <= 1.0 + 1e-9);
    }
    try std.testing.expectApproxEqAbs(@as(f64, 1.0), Oscillator.evalPhase(.triangle, 0.25), 1e-9);
    try std.testing.expectApproxEqAbs(@as(f64, -1.0), Oscillator.evalPhase(.triangle, 0.75), 1e-9);

    const v_rm = osc.advanceDt(0.3, .{ .reduce_motion = true });
    try std.testing.expectEqual(@as(f64, 2.0), v_rm);
    try std.testing.expectEqual(@as(f64, 0.0), osc.clock.phase);
}
