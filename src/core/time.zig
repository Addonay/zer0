//! Monotonic time, durations and frame pacing. Nothing here reads a wall
//! clock directly, so tests can advance time explicitly.
const std = @import("std");

pub const ns_per_us = std.time.ns_per_us;
pub const ns_per_ms = std.time.ns_per_ms;
pub const ns_per_s = std.time.ns_per_s;

fn addSat(a: i64, b: i64) i64 {
    const result, const overflow = @addWithOverflow(a, b);
    if (overflow == 0) return result;
    return if (b > 0) std.math.maxInt(i64) else std.math.minInt(i64);
}

fn mulSat(a: i64, b: i64) i64 {
    const result, const overflow = @mulWithOverflow(a, b);
    if (overflow == 0) return result;
    return if ((a > 0) == (b > 0)) std.math.maxInt(i64) else std.math.minInt(i64);
}

pub const Duration = struct {
    ns: i64 = 0,

    pub const zero: Duration = .{};
    pub const max_value: Duration = .{ .ns = std.math.maxInt(i64) };

    pub fn fromNs(value: i64) Duration {
        return .{ .ns = value };
    }

    pub fn fromUs(value: i64) Duration {
        return fromNs(mulSat(value, ns_per_us));
    }

    pub fn fromMs(value: i64) Duration {
        return fromNs(mulSat(value, ns_per_ms));
    }

    pub fn fromSecs(value: i64) Duration {
        return fromNs(mulSat(value, ns_per_s));
    }

    pub fn fromFloatSeconds(seconds: f64) Duration {
        if (!std.math.isFinite(seconds)) return if (seconds > 0) max_value else .{ .ns = std.math.minInt(i64) };
        const scaled = seconds * @as(f64, @floatFromInt(ns_per_s));
        const clamped = std.math.clamp(scaled, @as(f64, @floatFromInt(std.math.minInt(i64))), @as(f64, @floatFromInt(std.math.maxInt(i64))));
        return fromNs(@intFromFloat(clamped));
    }

    pub fn asFloatSeconds(d: Duration) f64 {
        return @as(f64, @floatFromInt(d.ns)) / @as(f64, @floatFromInt(ns_per_s));
    }

    pub fn asMs(d: Duration) i64 {
        return @divTrunc(d.ns, ns_per_ms);
    }

    pub fn asUs(d: Duration) i64 {
        return @divTrunc(d.ns, ns_per_us);
    }

    pub fn add(a: Duration, b: Duration) Duration {
        return .{ .ns = addSat(a.ns, b.ns) };
    }

    pub fn sub(a: Duration, b: Duration) Duration {
        return .{ .ns = addSat(a.ns, -b.ns) };
    }

    pub fn mul(a: Duration, factor: i64) Duration {
        return .{ .ns = mulSat(a.ns, factor) };
    }

    pub fn neg(a: Duration) Duration {
        return .{ .ns = -a.ns };
    }

    pub fn min(a: Duration, b: Duration) Duration {
        return .{ .ns = @min(a.ns, b.ns) };
    }

    pub fn max(a: Duration, b: Duration) Duration {
        return .{ .ns = @max(a.ns, b.ns) };
    }

    pub fn clamp(d: Duration, lo: Duration, hi: Duration) Duration {
        return .{ .ns = std.math.clamp(d.ns, lo.ns, hi.ns) };
    }

    pub fn eql(a: Duration, b: Duration) bool {
        return a.ns == b.ns;
    }

    pub fn lessThan(a: Duration, b: Duration) bool {
        return a.ns < b.ns;
    }
};

/// A monotonic timestamp in nanoseconds. Only differences are meaningful.
pub const Instant = struct {
    ns: i64 = 0,

    pub fn fromNs(value: i64) Instant {
        return .{ .ns = value };
    }

    pub fn since(self: Instant, earlier: Instant) Duration {
        return .{ .ns = self.ns -% earlier.ns };
    }

    pub fn plus(self: Instant, d: Duration) Instant {
        return .{ .ns = addSat(self.ns, d.ns) };
    }

    pub fn minus(self: Instant, d: Duration) Instant {
        return .{ .ns = addSat(self.ns, -d.ns) };
    }

    pub fn isAfter(self: Instant, other: Instant) bool {
        return self.ns > other.ns;
    }

    pub fn eql(a: Instant, b: Instant) bool {
        return a.ns == b.ns;
    }
};

/// Erased clock interface. Implementations own their storage.
pub const Clock = struct {
    ptr: *anyopaque,
    nowFn: *const fn (*anyopaque) Instant,

    pub fn now(self: Clock) Instant {
        return self.nowFn(self.ptr);
    }

    pub fn fixed(source: *const Instant) Clock {
        return .{ .ptr = @constCast(source), .nowFn = fixedNow };
    }

    fn fixedNow(ptr: *anyopaque) Instant {
        const instant: *const Instant = @ptrCast(@alignCast(ptr));
        return instant.*;
    }
};

/// A clock tests can advance by hand.
pub const FakeClock = struct {
    current: Instant = .{},

    pub fn clock(self: *FakeClock) Clock {
        return .{ .ptr = self, .nowFn = nowFromPtr };
    }

    fn nowFromPtr(ptr: *anyopaque) Instant {
        const self: *FakeClock = @ptrCast(@alignCast(ptr));
        return self.current;
    }

    pub fn advance(self: *FakeClock, d: Duration) void {
        self.current = self.current.plus(d);
    }
};

/// Fixed timestep accumulator. Consumes elapsed time and reports how many
/// simulation steps should run, capped so a long stall cannot spiral.
pub const FrameClock = struct {
    step: Duration,
    max_steps: u32 = 8,
    accumulator: Duration = .zero,

    pub fn init(step: Duration) FrameClock {
        std.debug.assert(step.ns > 0);
        return .{ .step = step };
    }

    pub fn addFrame(self: *FrameClock, delta: Duration) u32 {
        const clamped = delta.clamp(.zero, self.step.mul(@as(i64, self.max_steps)));
        self.accumulator = self.accumulator.add(clamped);
        const steps = @divTrunc(self.accumulator.ns, self.step.ns);
        self.accumulator = .{ .ns = @mod(self.accumulator.ns, self.step.ns) };
        return @intCast(steps);
    }

    /// Fraction of the next step already accumulated, in [0, 1).
    pub fn alpha(self: *const FrameClock) f32 {
        if (self.step.ns == 0) return 0;
        return @as(f32, @floatFromInt(self.accumulator.ns)) / @as(f32, @floatFromInt(self.step.ns));
    }
};

/// A single deadline. Deadlines are absolute instants on the shared clock.
pub const Timer = struct {
    deadline: ?Instant = null,

    pub fn arm(self: *Timer, now: Instant, delay: Duration) void {
        self.deadline = now.plus(delay);
    }

    pub fn disarm(self: *Timer) void {
        self.deadline = null;
    }

    pub fn isArmed(self: *const Timer) bool {
        return self.deadline != null;
    }

    pub fn remaining(self: *const Timer, now: Instant) Duration {
        const deadline = self.deadline orelse return .zero;
        if (now.ns >= deadline.ns) return .zero;
        return deadline.since(now);
    }

    pub fn isDue(self: *const Timer, now: Instant) bool {
        const deadline = self.deadline orelse return false;
        return now.ns >= deadline.ns;
    }

    /// Returns true once per armed deadline and disarms the timer.
    pub fn takeIfDue(self: *Timer, now: Instant) bool {
        if (!self.isDue(now)) return false;
        self.deadline = null;
        return true;
    }
};

test "durations saturate instead of wrapping" {
    try std.testing.expectEqual(@as(i64, 2500), @divTrunc(Duration.fromMs(2).add(Duration.fromUs(500)).ns, @as(i64, ns_per_us)));
    try std.testing.expectEqual(std.math.maxInt(i64), Duration.fromSecs(std.math.maxInt(i64)).mul(4).ns);
    try std.testing.expectEqual(std.math.minInt(i64), Duration.fromSecs(std.math.minInt(i64)).mul(4).ns);
    const one_second = Duration.fromFloatSeconds(1.0);
    try std.testing.expect(@abs(one_second.asFloatSeconds() - 1.0) < 1e-9);
}

test "frame clock caps catch-up and keeps a remainder" {
    var clock = FrameClock.init(Duration.fromMs(16));
    clock.max_steps = 4;
    try std.testing.expectEqual(@as(u32, 2), clock.addFrame(Duration.fromMs(33)));
    try std.testing.expect(clock.alpha() > 0.0 and clock.alpha() < 1.0);
    try std.testing.expectEqual(@as(u32, 4), clock.addFrame(Duration.fromMs(1000)));
}

test "timers fire once per deadline" {
    var timer: Timer = .{};
    const now = Instant.fromNs(100);
    try std.testing.expect(!timer.isDue(now));
    timer.arm(now, Duration.fromMs(5));
    try std.testing.expectEqual(@as(i64, 5 * ns_per_ms), timer.remaining(now).ns);
    try std.testing.expect(!timer.takeIfDue(now));
    try std.testing.expect(timer.takeIfDue(now.plus(Duration.fromMs(6))));
    try std.testing.expect(!timer.takeIfDue(now.plus(Duration.fromMs(7))));
}

test "fake clock advances through the erased interface" {
    var fake: FakeClock = .{};
    const clock = fake.clock();
    const start = clock.now();
    fake.advance(Duration.fromMs(12));
    try std.testing.expectEqual(@as(i64, 12 * ns_per_ms), clock.now().since(start).ns);
}
