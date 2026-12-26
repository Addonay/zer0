//! FLIP layout-transition transform calculator (spec/19-motion.md,
//! spec/47-motion-api.md): maps a mount's final layout box back to its previous
//! presentation box via `(tx, ty, sx, sy)` animating cleanly to identity,
//! supports interruption sampling, separate text-layer scale protection, and
//! live-reflow / reduced-cadence / guide-only divider modes.
const std = @import("std");
const core = @import("../../core/root.zig");
const errors = @import("../../motion/errors.zig");
const tolerances = @import("../../motion/tolerances.zig");
const spring_params = @import("../../motion/spring_params.zig");
const spring_solver = @import("../../motion/spring_solver.zig");

pub const ReflowMode = enum(u8) {
    /// Reflow siblings on every frame.
    live_reflow,
    /// Visual divider follows pointer at display rate; reflow runs at lower cadence.
    reduced_cadence,
    /// Move only a guide line until drag release.
    guide_only,
};

pub const FlipDelta = struct {
    tx: f64,
    ty: f64,
    scale_x: f64,
    scale_y: f64,
    prefer_separate_text_layer: bool,

    pub const identity: FlipDelta = .{
        .tx = 0,
        .ty = 0,
        .scale_x = 1,
        .scale_y = 1,
        .prefer_separate_text_layer = false,
    };

    /// Compute transform mapping `final_rect` visually back onto `prev_rect`.
    pub fn fromBoxes(prev_rect: core.geometry.Rect, final_rect: core.geometry.Rect) FlipDelta {
        const fw = @max(final_rect.size.width, 1e-4);
        const fh = @max(final_rect.size.height, 1e-4);
        const sx: f64 = prev_rect.size.width / fw;
        const sy: f64 = prev_rect.size.height / fh;
        const anisotropic = @abs(sx - sy) > 0.05 or @abs(sx - 1.0) > 0.15 or @abs(sy - 1.0) > 0.15;
        return .{
            .tx = prev_rect.origin.x - final_rect.origin.x,
            .ty = prev_rect.origin.y - final_rect.origin.y,
            .scale_x = sx,
            .scale_y = sy,
            .prefer_separate_text_layer = anisotropic,
        };
    }

    pub fn applyToRect(self: FlipDelta, final_rect: core.geometry.Rect) core.geometry.Rect {
        return core.geometry.Rect.init(
            final_rect.origin.x + @as(f32, @floatCast(self.tx)),
            final_rect.origin.y + @as(f32, @floatCast(self.ty)),
            final_rect.size.width * @as(f32, @floatCast(self.scale_x)),
            final_rect.size.height * @as(f32, @floatCast(self.scale_y)),
        );
    }
};

pub const LayoutAnimator = struct {
    tx: spring_solver.AnalyticSpring,
    ty: spring_solver.AnalyticSpring,
    sx: spring_solver.AnalyticSpring,
    sy: spring_solver.AnalyticSpring,
    final_rect: core.geometry.Rect = core.geometry.Rect.zero,
    prefer_separate_text_layer: bool = false,

    pub fn init(params: spring_params.SpringParams) errors.Error!LayoutAnimator {
        return .{
            .tx = try spring_solver.AnalyticSpring.init(0, 0, params, tolerances.Tolerance.pixels),
            .ty = try spring_solver.AnalyticSpring.init(0, 0, params, tolerances.Tolerance.pixels),
            .sx = try spring_solver.AnalyticSpring.init(1, 1, params, tolerances.Tolerance.scale),
            .sy = try spring_solver.AnalyticSpring.init(1, 1, params, tolerances.Tolerance.scale),
        };
    }

    pub fn currentPresentationRect(self: LayoutAnimator) core.geometry.Rect {
        return self.currentDelta().applyToRect(self.final_rect);
    }

    pub fn currentDelta(self: LayoutAnimator) FlipDelta {
        return .{
            .tx = self.tx.position,
            .ty = self.ty.position,
            .scale_x = self.sx.position,
            .scale_y = self.sy.position,
            .prefer_separate_text_layer = self.prefer_separate_text_layer,
        };
    }

    /// Retarget cleanly toward `next_final`, sampling the currently displayed
    /// presentation box first so interruptions never jump (`spec/19-motion.md`).
    pub fn triggerLayout(self: *LayoutAnimator, prev_visual: core.geometry.Rect, next_final: core.geometry.Rect) errors.Error!void {
        const delta = FlipDelta.fromBoxes(prev_visual, next_final);
        self.final_rect = next_final;
        self.prefer_separate_text_layer = delta.prefer_separate_text_layer;
        self.tx.position = delta.tx;
        self.ty.position = delta.ty;
        self.sx.position = delta.scale_x;
        self.sy.position = delta.scale_y;
        try self.tx.retarget(0.0, null);
        try self.ty.retarget(0.0, null);
        try self.sx.retarget(1.0, null);
        try self.sy.retarget(1.0, null);
    }

    pub fn interruptToLayout(self: *LayoutAnimator, next_final: core.geometry.Rect) errors.Error!void {
        const displayed = self.currentPresentationRect();
        try self.triggerLayout(displayed, next_final);
    }

    pub fn advanceDt(self: *LayoutAnimator, dt_s: f64) errors.Error!bool {
        var active = false;
        if (!(try self.tx.advanceDt(dt_s)).settled) active = true;
        if (!(try self.ty.advanceDt(dt_s)).settled) active = true;
        if (!(try self.sx.advanceDt(dt_s)).settled) active = true;
        if (!(try self.sy.advanceDt(dt_s)).settled) active = true;
        return active;
    }

    pub fn isSettled(self: LayoutAnimator) bool {
        return self.tx.settled and self.ty.settled and self.sx.settled and self.sy.settled;
    }
};

/// Reduced-cadence reflow scheduler measuring maximum lag between pointer input
/// and the corresponding layout pass (`spec/47-motion-api.md`).
pub const CadenceLimiter = struct {
    mode: ReflowMode = .live_reflow,
    min_interval_s: f64 = 1.0 / 30.0,
    last_reflow_s: f64 = -1.0,
    pending_since_s: ?f64 = null,
    max_lag_s: f64 = 0.0,
    reflow_count: u64 = 0,

    pub fn shouldReflow(self: *CadenceLimiter, now_s: f64, is_release: bool, in_text_edit: bool) bool {
        // Never silently lower precision during text editing (spec/47-motion-api.md).
        if (in_text_edit or is_release or self.mode == .live_reflow) {
            self.recordReflow(now_s);
            return true;
        }
        if (self.mode == .guide_only) {
            if (self.pending_since_s == null) self.pending_since_s = now_s;
            return false;
        }
        if (self.last_reflow_s < 0 or (now_s - self.last_reflow_s) >= self.min_interval_s) {
            self.recordReflow(now_s);
            return true;
        }
        if (self.pending_since_s == null) self.pending_since_s = now_s;
        return false;
    }

    fn recordReflow(self: *CadenceLimiter, now_s: f64) void {
        if (self.pending_since_s) |ps| {
            self.max_lag_s = @max(self.max_lag_s, now_s - ps);
            self.pending_since_s = null;
        }
        self.last_reflow_s = now_s;
        self.reflow_count += 1;
    }
};

test "FLIP layout animator preserves displayed box across mid-flight interruption" {
    const p = try spring_params.SpringParams.physical(1.0, 320.0, 28.0);
    var anim = try LayoutAnimator.init(p);
    const r0 = core.geometry.Rect.init(10, 20, 100, 40);
    const r1 = core.geometry.Rect.init(210, 120, 200, 60);
    try anim.triggerLayout(r0, r1);
    try std.testing.expect(anim.prefer_separate_text_layer);

    const start_box = anim.currentPresentationRect();
    try std.testing.expectApproxEqAbs(r0.origin.x, start_box.origin.x, 1e-3);
    try std.testing.expectApproxEqAbs(r0.size.width, start_box.size.width, 1e-3);

    _ = try anim.advanceDt(0.08);
    const mid = anim.currentPresentationRect();
    const r2 = core.geometry.Rect.init(50, 300, 150, 50);
    try anim.interruptToLayout(r2);
    const after = anim.currentPresentationRect();
    try std.testing.expectApproxEqAbs(mid.origin.x, after.origin.x, 1e-3);
    try std.testing.expectApproxEqAbs(mid.size.width, after.size.width, 1e-3);

    var lim: CadenceLimiter = .{ .mode = .reduced_cadence, .min_interval_s = 0.05 };
    try std.testing.expect(lim.shouldReflow(0.0, false, false));
    try std.testing.expect(!lim.shouldReflow(0.02, false, false));
    try std.testing.expect(lim.shouldReflow(0.02, false, true)); // text edit overrides throttling
    try std.testing.expect(lim.max_lag_s >= 0.0);
}
