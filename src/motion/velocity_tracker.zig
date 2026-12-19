//! Timestamped gesture velocity estimator (spec/27-physics.md).
//! Uses ordinary-least-squares linear regression over recent timestamped samples.
//! Never estimates velocity from event count, rejects duplicate/backward
//! timestamps, resets cleanly after a pause gap, and caps implausible spikes.
const std = @import("std");

pub const Sample = struct {
    time_s: f64,
    value: f64,
};

pub const VelocityTracker = struct {
    pub const capacity: usize = 20;

    samples: [capacity]Sample = @splat(.{ .time_s = 0, .value = 0 }),
    head: usize = 0,
    count: usize = 0,
    horizon_s: f64 = 0.12,
    pause_reset_s: f64 = 0.08,
    max_velocity: f64 = 12_000.0,
    duplicate_timestamps_rejected: u64 = 0,
    backward_timestamps_rejected: u64 = 0,
    discontinuity_caps: u64 = 0,

    pub fn reset(self: *VelocityTracker) void {
        self.head = 0;
        self.count = 0;
    }

    pub fn addSample(self: *VelocityTracker, time_s: f64, value: f64) void {
        if (!std.math.isFinite(time_s) or !std.math.isFinite(value)) return;
        if (self.count > 0) {
            const prev_sample = self.latest().?;
            const dt = time_s - prev_sample.time_s;
            if (dt == 0) {
                self.duplicate_timestamps_rejected += 1;
                return;
            }
            if (dt < 0) {
                self.backward_timestamps_rejected += 1;
                return;
            }
            if (dt > self.pause_reset_s) {
                self.reset();
            }
        }
        self.samples[self.head] = .{ .time_s = time_s, .value = value };
        self.head = (self.head + 1) % capacity;
        if (self.count < capacity) self.count += 1;
    }

    pub fn latest(self: *const VelocityTracker) ?Sample {
        if (self.count == 0) return null;
        const idx = (self.head + capacity - 1) % capacity;
        return self.samples[idx];
    }

    fn getOldestToNewest(self: *const VelocityTracker, i: usize) Sample {
        const start = (self.head + capacity - self.count) % capacity;
        return self.samples[(start + i) % capacity];
    }

    /// Estimate velocity at release time using OLS fit over samples within `horizon_s`.
    pub fn estimate(self: *VelocityTracker) f64 {
        if (self.count < 2) return 0;
        const newest = self.latest().?;
        const cutoff = newest.time_s - self.horizon_s;

        // Gather mean over recent window shifted relative to newest.time_s for numerical accuracy.
        var n: f64 = 0;
        var sum_t: f64 = 0;
        var sum_x: f64 = 0;
        var first_recent: usize = self.count;
        for (0..self.count) |i| {
            const s = self.getOldestToNewest(i);
            if (s.time_s < cutoff) continue;
            if (first_recent == self.count) first_recent = i;
            const dt = s.time_s - newest.time_s;
            sum_t += dt;
            sum_x += s.value;
            n += 1.0;
        }
        if (n < 2.0) return 0;
        const mean_t = sum_t / n;
        const mean_x = sum_x / n;
        var num: f64 = 0;
        var den: f64 = 0;
        for (first_recent..self.count) |i| {
            const s = self.getOldestToNewest(i);
            const dt = (s.time_s - newest.time_s) - mean_t;
            const dx = s.value - mean_x;
            num += dt * dx;
            den += dt * dt;
        }
        if (den <= 1e-12) return 0;
        const v = num / den;
        if (!std.math.isFinite(v)) return 0;
        if (@abs(v) > self.max_velocity) {
            self.discontinuity_caps += 1;
            return std.math.copysign(self.max_velocity, v);
        }
        return v;
    }
};

test "velocity tracker fits linear rate, rejects duplicates, resets on pause, and caps spikes" {
    var vt: VelocityTracker = .{ .max_velocity = 5000 };
    var t: f64 = 0;
    for (0..8) |_| {
        vt.addSample(t, 400.0 * t);
        t += 0.016;
    }
    try std.testing.expectApproxEqAbs(@as(f64, 400.0), vt.estimate(), 1e-6);

    // Duplicate & backward timestamps are rejected.
    vt.addSample(t - 0.016, 9999.0);
    vt.addSample(t - 0.05, 0.0);
    try std.testing.expectEqual(@as(u64, 1), vt.duplicate_timestamps_rejected);
    try std.testing.expectEqual(@as(u64, 1), vt.backward_timestamps_rejected);

    // Pause resets history cleanly.
    vt.addSample(t + 0.5, 50.0);
    try std.testing.expectEqual(@as(f64, 0.0), vt.estimate());

    // Implausible discontinuity gets capped and logged.
    vt.addSample(t + 0.501, 500.0);
    const capped = vt.estimate();
    try std.testing.expectEqual(@as(f64, 5000.0), capped);
    try std.testing.expectEqual(@as(u64, 1), vt.discontinuity_caps);
}
