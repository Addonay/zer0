//! Scroll-linked progress drivers (spec/47-motion-api.md "Derived presentation
//! value"): maps scroll position + viewport/element bounds across `cover`,
//! `contain`, `entry`, and `exit` ranges into eased parallax, opacity, and
//! smoothed scrub progress with reduced-motion parallax suppression.
const std = @import("std");
const easing = @import("../../motion/easing.zig");
const tolerances = @import("../../motion/tolerances.zig");
const reduced_motion = @import("../../motion/reduced_motion.zig");
const spring_params = @import("../../motion/spring_params.zig");
const spring_solver = @import("../../motion/spring_solver.zig");

pub const ViewRangeKind = enum(u8) {
    /// 0 when element top enters viewport bottom; 1 when element bottom leaves viewport top.
    cover,
    /// 0 when element fits inside bottom; 1 when top leaves viewport top.
    contain,
    /// 0 when top enters viewport bottom; 1 when bottom enters viewport bottom.
    entry,
    /// 0 when top reaches viewport top; 1 when bottom leaves viewport top.
    exit,
};

pub const ScrollRange = struct {
    start: f64,
    end: f64,

    pub fn fromView(
        kind: ViewRangeKind,
        elem_top: f64,
        elem_height: f64,
        viewport_height: f64,
    ) ScrollRange {
        return switch (kind) {
            .cover => .{
                .start = elem_top - viewport_height,
                .end = elem_top + elem_height,
            },
            .contain => .{
                .start = elem_top + elem_height - viewport_height,
                .end = elem_top,
            },
            .entry => .{
                .start = elem_top - viewport_height,
                .end = elem_top + elem_height - viewport_height,
            },
            .exit => .{
                .start = elem_top,
                .end = elem_top + elem_height,
            },
        };
    }

    pub fn progress(self: ScrollRange, scroll_y: f64) f64 {
        const span = self.end - self.start;
        if (!std.math.isFinite(span) or span == 0) return if (scroll_y >= self.start) 1.0 else 0.0;
        return std.math.clamp((scroll_y - self.start) / span, 0.0, 1.0);
    }
};

pub const ScrollMapping = struct {
    range: ScrollRange,
    out_from: f64,
    out_to: f64,
    ease: easing.EasingSpec = easing.EasingSpec.linear,
    is_parallax: bool = false,

    pub fn eval(self: ScrollMapping, scroll_y: f64, prefs: reduced_motion.MotionPreferences) f64 {
        if (prefs.reduce_motion and self.is_parallax) {
            return 0.5 * (self.out_from + self.out_to);
        }
        const p = self.range.progress(scroll_y);
        return self.out_from + (self.out_to - self.out_from) * self.ease.eval(p);
    }
};

/// Optional spring-smoothed scroll progress follower ("scrubbing lag").
pub const SmoothScrubber = struct {
    range: ScrollRange,
    spring: spring_solver.AnalyticSpring,

    pub fn init(range: ScrollRange, initial_scroll_y: f64, params: spring_params.SpringParams) !SmoothScrubber {
        const p0 = range.progress(initial_scroll_y);
        return .{
            .range = range,
            .spring = try spring_solver.AnalyticSpring.init(p0, p0, params, tolerances.Tolerance.unit),
        };
    }

    pub fn setScroll(self: *SmoothScrubber, scroll_y: f64) !void {
        try self.spring.retarget(self.range.progress(scroll_y), null);
    }

    pub fn advanceDt(self: *SmoothScrubber, dt_s: f64) !bool {
        const s = try self.spring.advanceDt(dt_s);
        return !s.settled;
    }

    pub fn value(self: SmoothScrubber) f64 {
        return std.math.clamp(self.spring.position, 0.0, 1.0);
    }
};

test "scroll drivers compute cover/entry/exit ranges, flatten parallax under reduced motion, and smooth scrub" {
    const cover = ScrollRange.fromView(.cover, 1000, 200, 600);
    try std.testing.expectApproxEqAbs(@as(f64, 0.0), cover.progress(400), 1e-12);
    try std.testing.expectApproxEqAbs(@as(f64, 0.5), cover.progress(800), 1e-12);
    try std.testing.expectApproxEqAbs(@as(f64, 1.0), cover.progress(1200), 1e-12);

    const map: ScrollMapping = .{ .range = cover, .out_from = -40, .out_to = 40, .is_parallax = true };
    try std.testing.expectApproxEqAbs(@as(f64, -40.0), map.eval(400, .{}), 1e-9);
    try std.testing.expectApproxEqAbs(@as(f64, 0.0), map.eval(400, .{ .reduce_motion = true }), 1e-9);

    const sp = try spring_params.SpringParams.response(0.25, 0.0);
    var scrub = try SmoothScrubber.init(cover, 400, sp);
    try scrub.setScroll(1200);
    _ = try scrub.advanceDt(0.05);
    try std.testing.expect(scrub.value() > 0.0 and scrub.value() < 1.0);
    for (0..180) |_| _ = try scrub.advanceDt(1.0 / 60.0);
    try std.testing.expectApproxEqAbs(@as(f64, 1.0), scrub.value(), 1e-3);
}
