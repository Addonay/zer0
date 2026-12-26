//! Stateful presence/visibility transition controller handling enter/leave
//! curves, mid-flight reversal with velocity preservation or Hermite handoff,
//! non-destructive alpha clamping, and reduced-motion changes mid-flight
//! (spec/19-motion.md, spec/47-motion-api.md).
const std = @import("std");
const ids = @import("../../motion/ids.zig");
const errors = @import("../../motion/errors.zig");
const spring_params = @import("../../motion/spring_params.zig");
const easing = @import("../../motion/easing.zig");
const track_mod = @import("../../motion/track.zig");
const reduced_motion = @import("../../motion/reduced_motion.zig");

pub const Presence = enum(u8) {
    hidden,
    entering,
    shown,
    leaving,
};

pub const CurveSpec = union(enum) {
    spring: spring_params.SpringParams,
    tween: struct { duration_s: f64, ease: easing.EasingSpec },
};

pub const TransitionConfig = struct {
    enter: CurveSpec,
    leave: CurveSpec,
    hidden_value: f64 = 0.0,
    shown_value: f64 = 1.0,
    on_reverse: track_mod.ReversePolicy = .preserve_velocity,
    reduce_motion: reduced_motion.ReduceMode = .instant,
};

pub const TransitionController = struct {
    presence: Presence = .hidden,
    config: TransitionConfig,
    track: track_mod.Track,
    logical_open: bool = false,
    completion_count: u64 = 0,
    last_pref_rev: u64 = 0,
    hermite_handoffs: u64 = 0,

    pub fn init(id: ids.TrackId, key: ids.TrackKey, cfg: TransitionConfig) TransitionController {
        var tr = track_mod.Track.initDerived(id, key, cfg.hidden_value);
        tr.driver = .{ .hold = cfg.hidden_value };
        tr.target = cfg.hidden_value;
        tr.reduce_mode = cfg.reduce_motion;
        tr.finished = true;
        tr.cause = .settled;
        return .{
            .presence = .hidden,
            .config = cfg,
            .track = tr,
        };
    }

    pub fn isMounted(self: *const TransitionController) bool {
        return self.presence != .hidden;
    }

    pub fn renderedValue(self: *const TransitionController) f64 {
        return self.track.last_rendered;
    }

    pub fn setTarget(
        self: *TransitionController,
        open: bool,
        prefs: reduced_motion.MotionPreferences,
    ) errors.Error!void {
        if (open == self.logical_open and self.presence != .hidden and self.presence != .shown) return;
        if (open == self.logical_open and ((open and self.presence == .shown) or (!open and self.presence == .hidden))) return;

        const was_active = !self.track.finished;
        const from_pos = self.track.last_raw;
        const from_vel = self.track.last_velocity;
        const dest = if (open) self.config.shown_value else self.config.hidden_value;
        const curve = if (open) self.config.enter else self.config.leave;

        self.logical_open = open;
        self.last_pref_rev = prefs.revision;
        self.presence = if (open) .entering else .leaving;

        const rm = prefs.resolve(self.track.key.channel, self.config.reduce_motion, false);
        switch (rm.action) {
            .instant_snap, .suppress_loop => {
                self.track.target = dest;
                self.track.finishWith(.reduced_motion);
                self.finishPresence();
                return;
            },
            .short_fade => {
                self.track = try track_mod.Track.initTween(
                    self.track.id,
                    self.track.key,
                    self.track.last_rendered,
                    dest,
                    rm.max_duration_s,
                    easing.EasingSpec.out_cubic,
                );
                self.track.reduce_mode = self.config.reduce_motion;
                return;
            },
            .normal => {},
        }

        switch (curve) {
            .spring => |sp| {
                self.track = try track_mod.Track.initSpring(self.track.id, self.track.key, from_pos, dest, sp);
                self.track.reduce_mode = self.config.reduce_motion;
                if (was_active and self.config.on_reverse == .preserve_velocity) {
                    try self.track.driver.spring.setVelocity(from_vel);
                    self.track.last_velocity = from_vel;
                }
            },
            .tween => |tw| {
                if (was_active and self.config.on_reverse == .hermite_to_tween and @abs(from_vel) > 1e-4) {
                    self.track = try track_mod.Track.initHermite(
                        self.track.id,
                        self.track.key,
                        from_pos,
                        from_vel,
                        dest,
                        0.0,
                        @max(tw.duration_s, 1e-4),
                    );
                    self.track.reduce_mode = self.config.reduce_motion;
                    self.hermite_handoffs += 1;
                } else {
                    self.track = try track_mod.Track.initTween(
                        self.track.id,
                        self.track.key,
                        from_pos,
                        dest,
                        tw.duration_s,
                        tw.ease,
                    );
                    self.track.reduce_mode = self.config.reduce_motion;
                }
            },
        }
        if (self.track.finished) self.finishPresence();
    }

    pub fn advanceDt(
        self: *TransitionController,
        dt_s: f64,
        prefs: reduced_motion.MotionPreferences,
    ) errors.Error!bool {
        if (self.presence == .hidden or self.presence == .shown) return false;
        if (prefs.revision != self.last_pref_rev) {
            self.last_pref_rev = prefs.revision;
            self.track.applyReducedMotion(prefs);
            if (self.track.finished) {
                self.finishPresence();
                return false;
            }
        }
        const active = try self.track.advanceDt(dt_s);
        if (!active) {
            self.finishPresence();
            return false;
        }
        return true;
    }

    fn finishPresence(self: *TransitionController) void {
        self.presence = if (self.logical_open) .shown else .hidden;
        self.completion_count += 1;
    }
};

test "transition handles spring-to-tween hermite handoff and mid-flight reduced motion change" {
    const enter_spring = try spring_params.SpringParams.physical(1.0, 320.0, 28.0);
    var tc = TransitionController.init(
        ids.TrackId.init(1, 1),
        ids.TrackKey.init(ids.MountId.init(1, 1), .opacity, 0),
        .{
            .enter = .{ .spring = enter_spring },
            .leave = .{ .tween = .{ .duration_s = 0.14, .ease = easing.EasingSpec.in_cubic } },
            .on_reverse = .hermite_to_tween,
            .reduce_motion = .instant,
        },
    );
    var prefs: reduced_motion.MotionPreferences = .{};
    try tc.setTarget(true, prefs);
    _ = try tc.advanceDt(0.05, prefs);
    try std.testing.expectEqual(Presence.entering, tc.presence);

    // Mid-flight reversal from spring to tween uses Hermite segment preserving velocity.
    try tc.setTarget(false, prefs);
    try std.testing.expectEqual(@as(u64, 1), tc.hermite_handoffs);
    try std.testing.expectEqual(Presence.leaving, tc.presence);

    // Switching reduced motion mid-flight resolves logical completion cleanly once.
    _ = prefs.setReduceMotion(true);
    try std.testing.expect(!(try tc.advanceDt(0.016, prefs)));
    try std.testing.expectEqual(Presence.hidden, tc.presence);
    try std.testing.expectEqual(@as(u64, 1), tc.completion_count);
}
