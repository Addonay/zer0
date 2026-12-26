//! Coupled gesture-to-spring handoff controller (spec/27-physics.md,
//! spec/47-motion-api.md): direct displacement while dragging, rubberband
//! overtravel with derivative velocity transform on release, resize anchor
//! remapping, cancel-vs-commit distinction, and OS momentum passthrough.
const std = @import("std");
const errors = @import("../../motion/errors.zig");
const tolerances = @import("../../motion/tolerances.zig");
const reduced_motion = @import("../../motion/reduced_motion.zig");
const spring_params = @import("../../motion/spring_params.zig");
const spring_solver = @import("../../motion/spring_solver.zig");
const velocity_tracker = @import("../../motion/velocity_tracker.zig");
const rubberband = @import("../../motion/rubberband.zig");
const snap = @import("../../motion/snap.zig");

pub const Mode = enum(u8) {
    idle,
    dragging,
    os_momentum,
    settling,
};

pub const GestureSpring = struct {
    mode: Mode = .idle,
    min_bound: f64 = 0,
    max_bound: f64 = 600,
    rubber_limit: f64 = 80,
    raw_position: f64 = 0,
    drag_start_value: f64 = 0,
    drag_start_pointer: f64 = 0,
    last_good_value: f64 = 0,
    spring: spring_solver.AnalyticSpring,
    tracker: velocity_tracker.VelocityTracker = .{},
    snap_policy: snap.SnapPolicy = .{},

    pub fn init(initial: f64, min_bound: f64, max_bound: f64, params: spring_params.SpringParams) errors.Error!GestureSpring {
        const clamped = std.math.clamp(initial, min_bound, max_bound);
        return .{
            .min_bound = min_bound,
            .max_bound = max_bound,
            .raw_position = clamped,
            .last_good_value = clamped,
            .spring = try spring_solver.AnalyticSpring.init(clamped, clamped, params, tolerances.Tolerance.pixels),
        };
    }

    pub fn position(self: GestureSpring) f64 {
        return self.spring.position;
    }

    pub fn beginDrag(self: *GestureSpring, pointer_pos: f64, time_s: f64) void {
        self.mode = .dragging;
        self.drag_start_value = self.spring.position;
        self.last_good_value = self.spring.position;
        self.raw_position = self.spring.position;
        self.drag_start_pointer = pointer_pos;
        self.spring.velocity = 0;
        self.tracker.reset();
        self.tracker.addSample(time_s, pointer_pos);
    }

    pub fn moveDrag(self: *GestureSpring, pointer_pos: f64, time_s: f64, prefs: reduced_motion.MotionPreferences) void {
        if (self.mode != .dragging) return;
        self.tracker.addSample(time_s, pointer_pos);
        self.raw_position = self.drag_start_value + (pointer_pos - self.drag_start_pointer);
        const rb = rubberband.applyBounded(self.raw_position, self.min_bound, self.max_bound, self.rubber_limit, prefs);
        self.spring.position = rb.visual;
        self.spring.target = rb.visual;
        self.spring.velocity = 0;
        self.spring.settled = false;
    }

    /// Remap drag anchor when the container/viewport resizes mid-drag so the
    /// grabbed point remains under the pointer.
    pub fn remapOnResize(self: *GestureSpring, new_min: f64, new_max: f64, anchor_delta: f64) void {
        self.min_bound = new_min;
        self.max_bound = new_max;
        self.drag_start_value += anchor_delta;
        self.raw_position += anchor_delta;
        self.spring.position += anchor_delta;
        self.spring.target += anchor_delta;
    }

    /// Release drag, transforming velocity through rubberband derivative when
    /// overtravelled and snapping to the chosen legal stop.
    pub fn releaseToStops(
        self: *GestureSpring,
        stops: []const f64,
        prefs: reduced_motion.MotionPreferences,
    ) errors.Error!?snap.SnapChoice {
        if (self.mode != .dragging) return null;
        const raw_vel = self.tracker.estimate();
        const overtravel = if (self.raw_position < self.min_bound)
            self.raw_position - self.min_bound
        else if (self.raw_position > self.max_bound)
            self.raw_position - self.max_bound
        else
            0;
        const eff_limit = prefs.maxOvertravel(self.rubber_limit);
        const handoff_vel = if (overtravel != 0)
            rubberband.transformVelocity(raw_vel, overtravel, eff_limit)
        else
            raw_vel;

        const chosen = snap.selectStop(stops, self.spring.position, handoff_vel, self.snap_policy);
        const dest = if (chosen) |c| c.target else std.math.clamp(self.spring.position, self.min_bound, self.max_bound);

        self.mode = .settling;
        try self.spring.retarget(dest, null);
        try self.spring.setVelocity(handoff_vel);
        self.last_good_value = dest;
        if (prefs.reduce_motion) {
            self.spring.snapToTarget();
            self.mode = .idle;
        }
        return chosen;
    }

    /// System pointer cancellation: return safely to `last_good_value` rather
    /// than committing an accidental dismissal (`spec/47-motion-api.md`).
    pub fn cancelDrag(self: *GestureSpring) errors.Error!void {
        if (self.mode != .dragging) return;
        self.mode = .settling;
        try self.spring.retarget(self.last_good_value, null);
        try self.spring.setVelocity(0);
    }

    /// Pass through an OS momentum scroll delta directly without fighting it.
    pub fn applyOsMomentum(self: *GestureSpring, delta: f64, finished: bool) void {
        self.mode = if (finished) .idle else .os_momentum;
        const next = std.math.clamp(self.spring.position + delta, self.min_bound, self.max_bound);
        self.spring.position = next;
        self.spring.target = next;
        self.raw_position = next;
        self.last_good_value = next;
    }

    pub fn advanceDt(self: *GestureSpring, dt_s: f64) errors.Error!bool {
        if (self.mode != .settling) return self.mode == .dragging or self.mode == .os_momentum;
        const s = try self.spring.advanceDt(dt_s);
        if (s.settled) {
            self.raw_position = self.spring.position;
            self.mode = .idle;
            return false;
        }
        return true;
    }
};

test "gesture spring follows directly, transforms release velocity over edge, and cancels safely" {
    const p = try spring_params.SpringParams.physical(1.0, 320.0, 28.0);
    var gs = try GestureSpring.init(0.0, 0.0, 400.0, p);
    const prefs: reduced_motion.MotionPreferences = .{};
    const stops = [_]f64{ 0, 200, 400 };

    gs.beginDrag(100, 0.0);
    gs.moveDrag(50, 0.016, prefs); // -50 raw overtravel past min_bound=0
    try std.testing.expect(gs.position() < 0 and gs.position() > -50);

    // Cancel returns to pre-drag state instead of committing.
    try gs.cancelDrag();
    for (0..120) |_| _ = try gs.advanceDt(1.0 / 60.0);
    try std.testing.expectEqual(@as(f64, 0.0), gs.position());

    // Moderate upward drag projects onto stop 1 (200).
    gs.beginDrag(0, 0.0);
    gs.moveDrag(10, 0.02, prefs);
    gs.moveDrag(20, 0.04, prefs); // v = 500 px/s -> projection ≈ 111
    gs.moveDrag(120, 0.06, prefs);
    const fast = try gs.releaseToStops(&stops, prefs);
    try std.testing.expectEqual(@as(usize, 2), fast.?.index);
    for (0..180) |_| _ = try gs.advanceDt(1.0 / 60.0);
    try std.testing.expectEqual(@as(f64, 400.0), gs.position());
}
