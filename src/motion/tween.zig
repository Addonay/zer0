//! Deterministic timed tween supporting delays, repeat/yoyo, side-effect-free
//! seek, zero-duration immediate completion, analytic velocity estimation, and
//! reduced-motion collapse.
const std = @import("std");
const errors = @import("errors.zig");
const easing = @import("easing.zig");

pub const Sample = struct {
    position: f64,
    velocity: f64,
    progress: f64, // [0, 1] inside current cycle
    finished: bool,
    in_delay: bool,
    cycle: u32,
};

pub const Tween = struct {
    from: f64,
    to: f64,
    duration_s: f64,
    delay_s: f64 = 0,
    ease: easing.EasingSpec = easing.EasingSpec.out_cubic,
    repeat_count: u32 = 1, // 0 = infinite (requires explicit cancel/lifetime)
    yoyo: bool = false,
    elapsed_s: f64 = 0,
    finished: bool = false,

    pub fn init(from: f64, to: f64, duration_s: f64, ease: easing.EasingSpec) errors.Error!Tween {
        if (!std.math.isFinite(from) or !std.math.isFinite(to) or !std.math.isFinite(duration_s)) {
            return error.NonFiniteInput;
        }
        if (duration_s < 0) return error.InvalidDuration;
        return .{
            .from = from,
            .to = to,
            .duration_s = duration_s,
            .ease = ease,
            .finished = duration_s == 0,
        };
    }

    pub fn isInfinite(self: Tween) bool {
        return self.repeat_count == 0;
    }

    pub fn totalDuration(self: Tween) f64 {
        if (self.repeat_count == 0) return std.math.inf(f64);
        return self.delay_s + self.duration_s * @as(f64, @floatFromInt(self.repeat_count));
    }

    pub fn sampleAt(self: Tween, time_s: f64) Sample {
        if (time_s < self.delay_s) {
            return .{
                .position = self.from,
                .velocity = 0,
                .progress = 0,
                .finished = false,
                .in_delay = true,
                .cycle = 0,
            };
        }
        if (self.duration_s == 0) {
            return .{
                .position = self.to,
                .velocity = 0,
                .progress = 1.0,
                .finished = true,
                .in_delay = false,
                .cycle = 0,
            };
        }

        const active = time_s - self.delay_s;
        if (self.repeat_count != 0) {
            const total_active = self.duration_s * @as(f64, @floatFromInt(self.repeat_count));
            if (active >= total_active) {
                const last_rev = self.yoyo and (self.repeat_count % 2 == 0);
                return .{
                    .position = if (last_rev) self.from else self.to,
                    .velocity = 0,
                    .progress = 1.0,
                    .finished = true,
                    .in_delay = false,
                    .cycle = self.repeat_count - 1,
                };
            }
        }

        const cycle_f = @floor(active / self.duration_s);
        const cycle: u32 = @intFromFloat(@min(cycle_f, @as(f64, @floatFromInt(std.math.maxInt(u32)))));
        const raw_u = (active - cycle_f * self.duration_s) / self.duration_s;
        const rev = self.yoyo and (cycle % 2 == 1);
        const u = if (rev) 1.0 - raw_u else raw_u;
        const eased = self.ease.eval(u);
        const span = self.to - self.from;
        const dir_sign: f64 = if (rev) -1.0 else 1.0;
        const vel = dir_sign * span * self.ease.derivative(u) / self.duration_s;

        return .{
            .position = self.from + span * eased,
            .velocity = vel,
            .progress = u,
            .finished = false,
            .in_delay = false,
            .cycle = cycle,
        };
    }

    pub fn advanceDt(self: *Tween, dt: f64) errors.Error!Sample {
        if (!std.math.isFinite(dt)) return error.NonFiniteInput;
        if (dt < 0) return self.sample();
        if (self.finished) return self.sample();
        self.elapsed_s += dt;
        const s = self.sampleAt(self.elapsed_s);
        if (s.finished) self.finished = true;
        return s;
    }

    pub fn seek(self: *Tween, time_s: f64) Sample {
        if (std.math.isFinite(time_s)) self.elapsed_s = @max(0.0, time_s);
        const s = self.sampleAt(self.elapsed_s);
        self.finished = s.finished;
        return s;
    }

    pub fn sample(self: Tween) Sample {
        return self.sampleAt(self.elapsed_s);
    }

    pub fn finish(self: *Tween) Sample {
        self.finished = true;
        if (self.repeat_count != 0) self.elapsed_s = self.totalDuration();
        return self.sample();
    }
};

test "tween handles delay, yoyo repeats, zero-duration snap, and seek" {
    var tw = try Tween.init(10, 110, 0.5, easing.EasingSpec.linear);
    tw.delay_s = 0.1;
    tw.repeat_count = 2;
    tw.yoyo = true;

    const d = try tw.advanceDt(0.05);
    try std.testing.expect(d.in_delay);
    try std.testing.expectEqual(@as(f64, 10), d.position);

    const mid1 = try tw.advanceDt(0.3); // active = 0.25 -> u = 0.5
    try std.testing.expectApproxEqAbs(@as(f64, 60), mid1.position, 1e-9);
    try std.testing.expectApproxEqAbs(@as(f64, 200), mid1.velocity, 1e-3);

    const mid2 = tw.seek(0.1 + 0.75); // second cycle reversed -> 60 going down
    try std.testing.expectApproxEqAbs(@as(f64, 60), mid2.position, 1e-9);
    try std.testing.expectApproxEqAbs(@as(f64, -200), mid2.velocity, 1e-3);

    const end = try tw.advanceDt(1.0);
    try std.testing.expect(end.finished);
    try std.testing.expectApproxEqAbs(@as(f64, 10), end.position, 1e-9);

    const z = try Tween.init(0, 1, 0, easing.EasingSpec.linear);
    try std.testing.expect(z.finished);
    try std.testing.expectEqual(@as(f64, 1), z.sample().position);
}
