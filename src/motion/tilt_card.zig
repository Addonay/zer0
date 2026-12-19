//! Illustrated 3D tilt-card physics (spec/17-effects.md):
//! Keeps a stationary interaction container separate from the tilted visual
//! child so hover never induces geometric feedback oscillation. Drives yaw,
//! pitch, and glare UV with bounded analytic springs, computes parallax layer
//! bleed margins, respects reduced motion, and stops requesting frames once a
//! stationary pointer settles.
const std = @import("std");
const core = @import("../core/root.zig");
const errors = @import("errors.zig");
const tolerances = @import("tolerances.zig");
const reduced_motion = @import("reduced_motion.zig");
const spring_params = @import("spring_params.zig");
const spring_solver = @import("spring_solver.zig");
const spring_presets = @import("spring_presets.zig");

pub const TiltSample = struct {
    yaw_rad: f64,
    pitch_rad: f64,
    glare_u: f64, // [0, 1]
    glare_v: f64, // [0, 1]
    foil_phase: f64, // [-1, 1]
    needs_frame: bool,
};

pub const LayerParallax = struct {
    offset_x: f64,
    offset_y: f64,
    required_bleed_px: f64,
};

pub const TiltCard = struct {
    /// Stationary container bounds used strictly for pointer normalization.
    hit_bounds: core.geometry.Rect,
    max_tilt_rad: f64 = 0.22, // ~12.6 deg
    yaw: spring_solver.AnalyticSpring,
    pitch: spring_solver.AnalyticSpring,
    glare_u: spring_solver.AnalyticSpring,
    glare_v: spring_solver.AnalyticSpring,
    hovered: bool = false,

    pub fn init(hit_bounds: core.geometry.Rect, params: ?spring_params.SpringParams) errors.Error!TiltCard {
        const p = params orelse spring_presets.snappy;
        return .{
            .hit_bounds = hit_bounds,
            .yaw = try spring_solver.AnalyticSpring.init(0, 0, p, tolerances.Tolerance.radians),
            .pitch = try spring_solver.AnalyticSpring.init(0, 0, p, tolerances.Tolerance.radians),
            .glare_u = try spring_solver.AnalyticSpring.init(0.5, 0.5, p, tolerances.Tolerance.unit),
            .glare_v = try spring_solver.AnalyticSpring.init(0.5, 0.5, p, tolerances.Tolerance.unit),
        };
    }

    /// Update pointer position against the *stationary* `hit_bounds`.
    pub fn onPointerMove(
        self: *TiltCard,
        pointer: core.geometry.Point,
        prefs: reduced_motion.MotionPreferences,
    ) errors.Error!void {
        self.hovered = self.hit_bounds.contains(pointer);
        if (!self.hovered or prefs.reduce_motion) {
            try self.resetTarget(prefs);
            return;
        }
        const w = @max(self.hit_bounds.size.width, 1.0);
        const h = @max(self.hit_bounds.size.height, 1.0);
        const nx = std.math.clamp((pointer.x - self.hit_bounds.origin.x) / w, 0.0, 1.0);
        const ny = std.math.clamp((pointer.y - self.hit_bounds.origin.y) / h, 0.0, 1.0);
        const dx = nx * 2.0 - 1.0;
        const dy = ny * 2.0 - 1.0;
        try self.yaw.retarget(dx * self.max_tilt_rad, null);
        try self.pitch.retarget(-dy * self.max_tilt_rad, null);
        try self.glare_u.retarget(nx, null);
        try self.glare_v.retarget(ny, null);
    }

    pub fn onPointerLeave(self: *TiltCard, prefs: reduced_motion.MotionPreferences) errors.Error!void {
        self.hovered = false;
        try self.resetTarget(prefs);
    }

    fn resetTarget(self: *TiltCard, prefs: reduced_motion.MotionPreferences) errors.Error!void {
        try self.yaw.retarget(0.0, null);
        try self.pitch.retarget(0.0, null);
        try self.glare_u.retarget(0.5, null);
        try self.glare_v.retarget(0.5, null);
        if (prefs.reduce_motion) {
            self.yaw.snapToTarget();
            self.pitch.snapToTarget();
            self.glare_u.snapToTarget();
            self.glare_v.snapToTarget();
        }
    }

    pub fn advanceDt(self: *TiltCard, dt_s: f64) errors.Error!TiltSample {
        var active = false;
        if (!(try self.yaw.advanceDt(dt_s)).settled) active = true;
        if (!(try self.pitch.advanceDt(dt_s)).settled) active = true;
        if (!(try self.glare_u.advanceDt(dt_s)).settled) active = true;
        if (!(try self.glare_v.advanceDt(dt_s)).settled) active = true;
        return .{
            .yaw_rad = self.yaw.position,
            .pitch_rad = self.pitch.position,
            .glare_u = std.math.clamp(self.glare_u.position, 0.0, 1.0),
            .glare_v = std.math.clamp(self.glare_v.position, 0.0, 1.0),
            .foil_phase = if (self.max_tilt_rad > 0) std.math.clamp((self.yaw.position - self.pitch.position) / (2.0 * self.max_tilt_rad), -1.0, 1.0) else 0,
            .needs_frame = active,
        };
    }

    /// Compute parallax shift and minimum bleed margin for an art layer at `depth_px`.
    pub fn layerParallax(self: TiltCard, depth_px: f64) LayerParallax {
        const bleed = @abs(depth_px) * @sin(self.max_tilt_rad);
        return .{
            .offset_x = depth_px * @sin(self.yaw.position),
            .offset_y = -depth_px * @sin(self.pitch.position),
            .required_bleed_px = bleed,
        };
    }
};

test "tilt card separates stationary hit bounds, computes bleed margin, and settles to zero wakes" {
    var card = try TiltCard.init(core.geometry.Rect.init(100, 100, 300, 420), null);
    const prefs: reduced_motion.MotionPreferences = .{};
    try card.onPointerMove(core.geometry.Point.init(400, 100), prefs);
    // Point on right boundary is outside half-open rect `[100, 400)`.
    try std.testing.expect(!card.hovered);

    try card.onPointerMove(core.geometry.Point.init(390, 110), prefs);
    try std.testing.expect(card.hovered);

    var sample: TiltSample = undefined;
    for (0..180) |_| sample = try card.advanceDt(1.0 / 60.0);
    try std.testing.expect(!sample.needs_frame); // Stationary pointer stops waking!
    try std.testing.expect(sample.yaw_rad > 0.1);
    const lp = card.layerParallax(24.0);
    try std.testing.expect(@abs(lp.offset_x) <= lp.required_bleed_px + 1e-3);

    try card.onPointerLeave(.{ .reduce_motion = true });
    const flat = try card.advanceDt(0.016);
    try std.testing.expectEqual(@as(f64, 0.0), flat.yaw_rad);
    try std.testing.expect(!flat.needs_frame);
}
