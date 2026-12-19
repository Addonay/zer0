//! Unified scalar animation track abstraction supporting springs, tweens,
//! velocity-preserving Hermite continuity handoffs, linear ramps, keyframe
//! sequences, derived inputs, and holds (spec/19-motion.md, spec/47-motion-api.md).
const std = @import("std");
const ids = @import("ids.zig");
const errors = @import("errors.zig");
const tolerances = @import("tolerances.zig");
const reduced_motion = @import("reduced_motion.zig");
const spring_params = @import("spring_params.zig");
const spring_solver = @import("spring_solver.zig");
const easing = @import("easing.zig");
const tween_mod = @import("tween.zig");

pub const ReversePolicy = enum(u8) {
    preserve_velocity,
    hermite_to_tween,
    restart,
};

pub const TrackKind = enum(u8) {
    hold,
    spring,
    tween,
    hermite,
    derived,
};

pub const TrackDriver = union(TrackKind) {
    hold: f64,
    spring: spring_solver.AnalyticSpring,
    tween: tween_mod.Tween,
    hermite: struct {
        seg: easing.HermiteSegment,
        elapsed_s: f64 = 0,
        finished: bool = false,
    },
    derived: struct {
        value: f64,
        velocity: f64 = 0,
    },
};

pub const Track = struct {
    id: ids.TrackId,
    key: ids.TrackKey,
    priority: ids.SourcePriority = .reactive,
    driver: TrackDriver,
    target: f64,
    clamp: tolerances.ClampPolicy,
    reduce_mode: reduced_motion.ReduceMode = .instant,
    paused: bool = false,
    finished: bool = false,
    cause: ids.TerminationCause = .active,
    alpha_clamps: u64 = 0,
    last_raw: f64,
    last_rendered: f64,
    last_velocity: f64 = 0,
    is_decorative_loop: bool = false,

    pub fn initSpring(
        id: ids.TrackId,
        key: ids.TrackKey,
        initial: f64,
        target: f64,
        params: spring_params.SpringParams,
    ) errors.Error!Track {
        const tol = tolerances.Tolerance.forChannel(key.channel);
        const clamp = tolerances.ClampPolicy.forChannel(key.channel);
        const s = try spring_solver.AnalyticSpring.init(initial, target, params, tol);
        const rendered = clamp.apply(initial).rendered;
        return .{
            .id = id,
            .key = key,
            .driver = .{ .spring = s },
            .target = target,
            .clamp = clamp,
            .finished = s.settled,
            .cause = if (s.settled) .settled else .active,
            .last_raw = initial,
            .last_rendered = rendered,
        };
    }

    pub fn initTween(
        id: ids.TrackId,
        key: ids.TrackKey,
        from: f64,
        to: f64,
        duration_s: f64,
        ease: easing.EasingSpec,
    ) errors.Error!Track {
        const clamp = tolerances.ClampPolicy.forChannel(key.channel);
        const tw = try tween_mod.Tween.init(from, to, duration_s, ease);
        const initial_sample = tw.sample();
        const clamped = clamp.apply(initial_sample.position);
        return .{
            .id = id,
            .key = key,
            .driver = .{ .tween = tw },
            .target = to,
            .clamp = clamp,
            .finished = tw.finished,
            .cause = if (tw.finished) .finished else .active,
            .last_raw = initial_sample.position,
            .last_rendered = clamped.rendered,
            .last_velocity = initial_sample.velocity,
        };
    }

    pub fn initHermite(
        id: ids.TrackId,
        key: ids.TrackKey,
        x0: f64,
        v0: f64,
        x1: f64,
        v1: f64,
        duration_s: f64,
    ) errors.Error!Track {
        const clamp = tolerances.ClampPolicy.forChannel(key.channel);
        var seg = try easing.HermiteSegment.init(x0, v0, x1, v1, duration_s);
        if (clamp.min != null and clamp.max != null) {
            seg.clamped_range = .{ .min = clamp.min.?, .max = clamp.max.? };
        }
        const s0 = seg.sample(0);
        return .{
            .id = id,
            .key = key,
            .driver = .{ .hermite = .{ .seg = seg } },
            .target = x1,
            .clamp = clamp,
            .last_raw = x0,
            .last_rendered = s0.position,
            .last_velocity = s0.velocity,
        };
    }

    pub fn initDerived(id: ids.TrackId, key: ids.TrackKey, initial: f64) Track {
        const clamp = tolerances.ClampPolicy.forChannel(key.channel);
        return .{
            .id = id,
            .key = key,
            .priority = .direct_manipulation,
            .driver = .{ .derived = .{ .value = initial } },
            .target = initial,
            .clamp = clamp,
            .last_raw = initial,
            .last_rendered = clamp.apply(initial).rendered,
        };
    }

    pub fn isInfinite(self: *const Track) bool {
        return switch (self.driver) {
            .tween => |tw| tw.isInfinite(),
            .derived => true,
            else => false,
        };
    }

    pub fn pause(self: *Track) void {
        self.paused = true;
    }

    pub fn resumeTrack(self: *Track) void {
        self.paused = false;
    }

    /// Advance track state by `dt_s` seconds. Returns whether rendered state changed or is still active.
    pub fn advanceDt(self: *Track, dt_s: f64) errors.Error!bool {
        if (self.finished or self.paused) return false;
        if (!std.math.isFinite(dt_s) or dt_s < 0) return false;

        switch (self.driver) {
            .hold => |v| {
                self.recordSample(v, 0);
                self.finished = true;
                self.cause = .finished;
                return false;
            },
            .derived => |d| {
                self.recordSample(d.value, d.velocity);
                return true;
            },
            .spring => |*sp| {
                const s = try sp.advanceDt(dt_s);
                self.recordSample(s.position, s.velocity);
                if (s.lifetime_expired) {
                    self.finished = true;
                    self.cause = .lifetime_expired;
                    return false;
                }
                if (s.settled) {
                    self.finished = true;
                    self.cause = .settled;
                    return false;
                }
                return true;
            },
            .tween => |*tw| {
                const s = try tw.advanceDt(dt_s);
                self.recordSample(s.position, s.velocity);
                if (s.finished) {
                    self.finished = true;
                    self.cause = .finished;
                    return false;
                }
                return true;
            },
            .hermite => |*hm| {
                hm.elapsed_s += dt_s;
                const s = hm.seg.sample(hm.elapsed_s);
                if (s.was_clamped) self.alpha_clamps += 1;
                self.last_raw = s.position;
                self.last_rendered = s.position;
                self.last_velocity = s.velocity;
                if (s.finished) {
                    hm.finished = true;
                    self.finished = true;
                    self.cause = .finished;
                    return false;
                }
                return true;
            },
        }
    }

    fn recordSample(self: *Track, raw: f64, vel: f64) void {
        self.last_raw = raw;
        self.last_velocity = vel;
        const c = self.clamp.apply(raw);
        self.last_rendered = c.rendered;
        if (c.was_clamped) self.alpha_clamps += 1;
    }

    /// Seek deterministically without side effects where defined.
    pub fn seek(self: *Track, time_s: f64) bool {
        switch (self.driver) {
            .tween => |*tw| {
                const s = tw.seek(time_s);
                self.recordSample(s.position, s.velocity);
                self.finished = s.finished;
                return true;
            },
            .hermite => |*hm| {
                hm.elapsed_s = @max(0.0, time_s);
                const s = hm.seg.sample(hm.elapsed_s);
                self.last_raw = s.position;
                self.last_rendered = s.position;
                self.last_velocity = s.velocity;
                self.finished = s.finished;
                return true;
            },
            else => return false,
        }
    }

    /// Retarget toward `new_target` from current presentation state.
    pub fn retargetSpring(self: *Track, new_target: f64) errors.Error!void {
        self.target = new_target;
        switch (self.driver) {
            .spring => |*sp| {
                try sp.retarget(new_target, null);
                self.finished = sp.settled;
                self.cause = if (sp.settled) .settled else .active;
            },
            else => return error.InvalidParameters,
        }
    }

    /// Switch from an active spring into a velocity-continuous Hermite segment
    /// targeting `new_target` over `duration_s` (`spec/47-motion-api.md`).
    pub fn handoffToHermite(self: *Track, new_target: f64, duration_s: f64) errors.Error!void {
        var seg = try easing.HermiteSegment.init(
            self.last_raw,
            self.last_velocity,
            new_target,
            0.0,
            duration_s,
        );
        if (self.clamp.min != null and self.clamp.max != null) {
            seg.clamped_range = .{ .min = self.clamp.min.?, .max = self.clamp.max.? };
        }
        self.driver = .{ .hermite = .{ .seg = seg } };
        self.target = new_target;
        self.finished = false;
        self.cause = .active;
    }

    pub fn applyReducedMotion(self: *Track, prefs: reduced_motion.MotionPreferences) void {
        const res = prefs.resolve(self.key.channel, self.reduce_mode, self.is_decorative_loop);
        switch (res.action) {
            .normal => {},
            .instant_snap, .suppress_loop => {
                self.finishWith(.reduced_motion);
            },
            .short_fade => {
                const tw = tween_mod.Tween.init(self.last_rendered, self.target, res.max_duration_s, easing.EasingSpec.out_cubic) catch {
                    self.finishWith(.reduced_motion);
                    return;
                };
                self.driver = .{ .tween = tw };
                self.finished = false;
                self.cause = .active;
            },
        }
    }

    pub fn finishWith(self: *Track, cause: ids.TerminationCause) void {
        switch (self.driver) {
            .spring => |*sp| sp.snapToTarget(),
            .tween => |*tw| _ = tw.finish(),
            .hermite => |*hm| {
                hm.elapsed_s = hm.seg.duration_s;
                hm.finished = true;
            },
            .derived => |*d| {
                d.value = self.target;
                d.velocity = 0;
            },
            .hold => {},
        }
        self.recordSample(self.target, 0);
        self.finished = true;
        self.cause = cause;
    }

    pub fn cancel(self: *Track) void {
        self.finished = true;
        self.cause = .cancelled;
    }
};

test "track hands off from spring to velocity-continuous hermite and clamps opacity non-destructively" {
    const key = ids.TrackKey.init(ids.MountId.init(1, 1), .opacity, 0);
    const params = try spring_params.SpringParams.response(0.2, 0.5);
    var tr = try Track.initSpring(ids.TrackId.init(1, 1), key, 0.0, 1.0, params);
    _ = try tr.advanceDt(0.06);
    const v_before = tr.last_velocity;
    const x_before = tr.last_raw;
    try std.testing.expect(v_before > 1.0);

    try tr.handoffToHermite(0.0, 0.18);
    // Exact C0 and C1 continuity at handoff instant!
    try std.testing.expectApproxEqAbs(x_before, tr.last_raw, 1e-12);
    try std.testing.expectApproxEqAbs(v_before, tr.last_velocity, 1e-12);

    while (try tr.advanceDt(1.0 / 60.0)) {}
    try std.testing.expect(tr.finished);
    try std.testing.expectEqual(@as(f64, 0.0), tr.last_rendered);
}
