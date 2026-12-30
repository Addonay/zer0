//! Caret blinking (spec/12-editing.md, PLAN I.18). The caret shows at once
//! after every edit or move, blinks while the user pauses, and goes steady
//! after a while so an idle window stops waking up. Under reduced motion it
//! never blinks. Only a focused field in a focused window blinks, so nothing
//! wakes the app while no one is typing.
const std = @import("std");

pub const Blink = struct {
    /// Time the caret stays on, then off.
    pub const half_period_ns: i64 = 530 * std.time.ns_per_ms;
    /// After this long without an edit or move the caret stays on.
    pub const idle_stop_ns: i64 = 10 * std.time.ns_per_s;

    /// What the caret looked like (field, text revision, ends) last time.
    stamp: u64 = 0,
    /// When the caret last moved, or the field gained focus.
    epoch_ns: i64 = 0,
    /// A focused field in a focused window, so the caret may blink.
    active: bool = false,
    reduce_motion: bool = false,
    visible: bool = true,

    /// Bring the blink up to `now_ns`. `stamp` must change whenever the
    /// caret moves or the text changes. Returns whether the caret's
    /// visibility changed, so the caller knows to repaint.
    pub fn update(self: *Blink, now_ns: i64, stamp: u64, active: bool, reduce_motion: bool) bool {
        const was = self.visible;
        if (!active) {
            self.active = false;
            self.visible = true;
            self.stamp = 0;
            return was != self.visible;
        }
        if (!self.active or stamp != self.stamp) {
            self.epoch_ns = now_ns;
            self.stamp = stamp;
        }
        self.active = true;
        self.reduce_motion = reduce_motion;
        const elapsed = now_ns - self.epoch_ns;
        self.visible = reduce_motion or elapsed >= idle_stop_ns or @mod(@divFloor(elapsed, half_period_ns), 2) == 0;
        return was != self.visible;
    }

    /// Nanoseconds until the caret next turns on or off, null when it will
    /// not change by itself.
    pub fn nextWake(self: *const Blink, now_ns: i64) ?u64 {
        if (!self.active or self.reduce_motion) return null;
        const elapsed = now_ns - self.epoch_ns;
        if (elapsed >= idle_stop_ns) return null;
        const into = @mod(elapsed, half_period_ns);
        return @intCast(@min(half_period_ns - into, idle_stop_ns - elapsed));
    }
};

test "the caret blinks while idle, shows at once after a move, and stops" {
    const ms = std.time.ns_per_ms;
    var b: Blink = .{};
    try std.testing.expect(!b.update(0, 1, true, false));
    try std.testing.expect(b.visible);
    try std.testing.expectEqual(530 * ms, b.nextWake(0).?);
    try std.testing.expect(b.update(600 * ms, 1, true, false));
    try std.testing.expect(!b.visible);
    try std.testing.expectEqual(460 * ms, b.nextWake(600 * ms).?);
    // A move shows the caret and restarts the cycle.
    try std.testing.expect(b.update(700 * ms, 2, true, false));
    try std.testing.expect(b.visible);
    try std.testing.expect(!b.update(1000 * ms, 2, true, false));
    // Ten seconds after the last move it stays on and needs no wakeups.
    _ = b.update(700 * ms + Blink.idle_stop_ns, 2, true, false);
    try std.testing.expect(b.visible);
    try std.testing.expect(b.nextWake(700 * ms + Blink.idle_stop_ns) == null);
    // The last wake before the stop lands on the stop, not past it.
    _ = b.update(800 * ms, 3, true, false);
    try std.testing.expect(b.nextWake(800 * ms + Blink.idle_stop_ns - 10 * ms).? <= 10 * ms);
}

test "reduced motion keeps the caret steady; no focus means no wakeups" {
    var b: Blink = .{};
    _ = b.update(0, 1, true, true);
    _ = b.update(600 * std.time.ns_per_ms, 1, true, true);
    try std.testing.expect(b.visible);
    try std.testing.expect(b.nextWake(600 * std.time.ns_per_ms) == null);
    _ = b.update(0, 1, true, false);
    _ = b.update(600 * std.time.ns_per_ms, 1, false, false);
    try std.testing.expect(b.visible);
    try std.testing.expect(b.nextWake(600 * std.time.ns_per_ms) == null);
}
