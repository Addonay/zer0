//! Explicit error set and diagnostic counters for the motion engine.
const std = @import("std");

pub const Error = error{
    NonFiniteInput,
    InvalidParameters,
    InvalidDuration,
    InvalidRange,
    UndampedRequiresLifetime,
    CycleDetected,
    UnboundedPredecessor,
    StaleHandle,
    DuplicateKey,
    NodeNotFound,
    SingularTransform,
    EmptySamples,
    OutOfMemory,
};

/// Non-fatal runtime diagnostics surfaced to inspectors and tests.
pub const Diagnostics = struct {
    backward_timestamps: u64 = 0,
    alpha_clamps: u64 = 0,
    dropped_sim_time_s: f64 = 0,
    nan_quarantines: u64 = 0,
    velocity_discontinuity_caps: u64 = 0,
    duplicate_timestamps_rejected: u64 = 0,
    stale_events_dropped: u64 = 0,
    crossfade_fallbacks: u64 = 0,
    stalled_frames: u64 = 0,

    pub fn merge(self: *Diagnostics, other: Diagnostics) void {
        self.backward_timestamps += other.backward_timestamps;
        self.alpha_clamps += other.alpha_clamps;
        self.dropped_sim_time_s += other.dropped_sim_time_s;
        self.nan_quarantines += other.nan_quarantines;
        self.velocity_discontinuity_caps += other.velocity_discontinuity_caps;
        self.duplicate_timestamps_rejected += other.duplicate_timestamps_rejected;
        self.stale_events_dropped += other.stale_events_dropped;
        self.crossfade_fallbacks += other.crossfade_fallbacks;
        self.stalled_frames += other.stalled_frames;
    }

    pub fn totalAnomalies(self: Diagnostics) u64 {
        return self.backward_timestamps +
            self.alpha_clamps +
            self.nan_quarantines +
            self.velocity_discontinuity_caps +
            self.duplicate_timestamps_rejected +
            self.stale_events_dropped +
            self.crossfade_fallbacks +
            self.stalled_frames;
    }
};

test "diagnostics merge and count anomalies" {
    var a: Diagnostics = .{ .backward_timestamps = 2, .alpha_clamps = 1 };
    const b: Diagnostics = .{ .nan_quarantines = 3, .dropped_sim_time_s = 0.25 };
    a.merge(b);
    try std.testing.expectEqual(@as(u64, 6), a.totalAnomalies());
    try std.testing.expectApproxEqAbs(@as(f64, 0.25), a.dropped_sim_time_s, 1e-9);
}
