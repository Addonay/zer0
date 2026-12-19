//! Continuous phase clocks with pause-reason bitsets, wall-vs-active time
//! separation, period wrap, height-change anchor preservation, and backward
//! timestamp diagnostics (spec/18-springs.md, spec/46-membership.md).
const std = @import("std");
const errors = @import("errors.zig");

pub const PauseReason = enum(u8) {
    hover = 0,
    keyboard = 1,
    occlusion = 2,
    explicit = 3,
    reduced_motion = 4,
    suspended = 5,
};

pub const PauseMask = std.enums.EnumSet(PauseReason);

pub const PhaseClock = struct {
    wall_time_s: f64 = 0,
    active_time_s: f64 = 0,
    rate: f64 = 1.0,
    period_s: f64 = 1.0,
    phase: f64 = 0.0, // [0, 1)
    pauses: PauseMask = .empty,
    has_wall_sample: bool = false,
    backward_timestamps: u64 = 0,
    max_dt_s: f64 = 0.25, // Guard against unbounded catch-up spikes on resume.

    pub fn init(period_s: f64) errors.Error!PhaseClock {
        if (!std.math.isFinite(period_s) or period_s <= 0) return error.InvalidDuration;
        return .{ .period_s = period_s };
    }

    pub fn isPaused(self: PhaseClock) bool {
        return self.pauses.count() > 0;
    }

    pub fn setPaused(self: *PhaseClock, reason: PauseReason, paused: bool) void {
        if (paused) {
            self.pauses.insert(reason);
        } else {
            self.pauses.remove(reason);
        }
    }

    pub fn setRate(self: *PhaseClock, rate: f64) errors.Error!void {
        if (!std.math.isFinite(rate) or rate < 0) return error.InvalidParameters;
        self.rate = rate;
    }

    /// Preserve continuous normalized phase when a container's period/height changes
    /// (spec/46-membership.md).
    pub fn setPeriodPreservingPhase(self: *PhaseClock, next_period_s: f64) errors.Error!void {
        if (!std.math.isFinite(next_period_s) or next_period_s <= 0) return error.InvalidDuration;
        self.period_s = next_period_s;
    }

    /// Advance using an explicit delta in seconds; rejects negative/nonfinite inputs.
    pub fn advanceDt(self: *PhaseClock, raw_dt_s: f64) f64 {
        if (!std.math.isFinite(raw_dt_s)) return 0;
        if (raw_dt_s < 0) {
            self.backward_timestamps += 1;
            return 0;
        }
        const dt = @min(raw_dt_s, self.max_dt_s);
        self.wall_time_s += dt;
        if (self.isPaused() or self.rate == 0) return 0;
        const active_dt = dt * self.rate;
        self.active_time_s += active_dt;
        self.phase = @mod(self.phase + active_dt / self.period_s, 1.0);
        return active_dt;
    }

    /// Advance to an absolute wall timestamp in seconds, discarding backward stamps.
    pub fn advanceTo(self: *PhaseClock, wall_now_s: f64) f64 {
        if (!std.math.isFinite(wall_now_s)) return 0;
        if (!self.has_wall_sample) {
            self.has_wall_sample = true;
            self.wall_time_s = wall_now_s;
            return 0;
        }
        if (wall_now_s < self.wall_time_s) {
            self.backward_timestamps += 1;
            return 0;
        }
        const dt = wall_now_s - self.wall_time_s;
        return self.advanceDt(dt);
    }

    /// Resync wall clock after window suspension without causing a jump.
    pub fn resyncWall(self: *PhaseClock, wall_now_s: f64) void {
        if (!std.math.isFinite(wall_now_s)) return;
        self.has_wall_sample = true;
        self.wall_time_s = wall_now_s;
    }

    pub fn phaseRadians(self: PhaseClock) f64 {
        return self.phase * std.math.tau;
    }
};

/// Monotonic timeline clock supporting pause, playback rate, and side-effect-free seek.
pub const LocalClock = struct {
    elapsed_s: f64 = 0,
    rate: f64 = 1.0,
    paused: bool = false,
    started: bool = false,
    last_wall_s: f64 = 0,
    has_wall: bool = false,
    backward_timestamps: u64 = 0,

    pub fn start(self: *LocalClock, wall_s: f64) void {
        self.started = true;
        self.paused = false;
        self.elapsed_s = 0;
        self.last_wall_s = wall_s;
        self.has_wall = true;
    }

    pub fn reset(self: *LocalClock) void {
        self.elapsed_s = 0;
        self.started = false;
        self.paused = false;
        self.has_wall = false;
    }

    pub fn advanceDt(self: *LocalClock, dt_s: f64) f64 {
        if (!self.started or self.paused or !std.math.isFinite(dt_s)) return 0;
        if (dt_s < 0) {
            self.backward_timestamps += 1;
            return 0;
        }
        const step = dt_s * self.rate;
        self.elapsed_s += step;
        return step;
    }

    pub fn advanceTo(self: *LocalClock, wall_s: f64) f64 {
        if (!self.started or !std.math.isFinite(wall_s)) return 0;
        if (!self.has_wall) {
            self.has_wall = true;
            self.last_wall_s = wall_s;
            return 0;
        }
        if (wall_s < self.last_wall_s) {
            self.backward_timestamps += 1;
            return 0;
        }
        const dt = wall_s - self.last_wall_s;
        self.last_wall_s = wall_s;
        return self.advanceDt(dt);
    }

    pub fn seek(self: *LocalClock, target_elapsed_s: f64) void {
        if (!std.math.isFinite(target_elapsed_s)) return;
        self.elapsed_s = @max(0.0, target_elapsed_s);
    }
};

test "phase clock separates pause reasons, preserves phase across period resize, and rejects backward time" {
    var clk = try PhaseClock.init(4.0);
    try std.testing.expectApproxEqAbs(@as(f64, 0.0), clk.advanceTo(10.0), 1e-12);
    // Pause stack requires clearing BOTH reasons before resuming.
    clk.setPaused(.hover, true);
    clk.setPaused(.occlusion, true);
    try std.testing.expectEqual(@as(f64, 0.0), clk.advanceDt(0.2));
    clk.setPaused(.hover, false);
    try std.testing.expect(clk.isPaused());
    clk.setPaused(.occlusion, false);
    try std.testing.expect(!clk.isPaused());

    _ = clk.advanceDt(0.2);
    _ = clk.advanceDt(0.2);
    _ = clk.advanceDt(0.2);
    _ = clk.advanceDt(0.2);
    _ = clk.advanceDt(0.2); // 1.0s of 4.0s period => phase = 0.25
    try std.testing.expectApproxEqAbs(@as(f64, 0.25), clk.phase, 1e-9);

    try clk.setPeriodPreservingPhase(10.0);
    try std.testing.expectApproxEqAbs(@as(f64, 0.25), clk.phase, 1e-9);

    // Backward wall timestamp increments diagnostic and does not rewind phase.
    try std.testing.expectEqual(@as(f64, 0.0), clk.advanceTo(1.0));
    try std.testing.expectEqual(@as(u64, 1), clk.backward_timestamps);
    try std.testing.expectApproxEqAbs(@as(f64, 0.25), clk.phase, 1e-9);
}
