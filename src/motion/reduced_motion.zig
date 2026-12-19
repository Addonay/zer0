//! Reduced-motion policy matrix (spec/19-motion.md, spec/47-motion-api.md).
//! Replaces spatial travel/parallax with instant snaps or short opacity fades,
//! suppresses decorative loops, and tracks preference-change revisions so
//! in-flight sequences resolve logical completion cleanly once.
const std = @import("std");
const ids = @import("ids.zig");

pub const ReduceMode = enum(u8) {
    instant,
    crossfade,
    keep,
    disable_loop,
};

pub const EffectiveAction = enum(u8) {
    normal,
    instant_snap,
    short_fade,
    suppress_loop,
};

pub const Resolution = struct {
    action: EffectiveAction,
    max_duration_s: f64,
};

pub const MotionPreferences = struct {
    reduce_motion: bool = false,
    short_fade_duration_s: f64 = 0.12,
    revision: u64 = 1,

    pub fn setReduceMotion(self: *MotionPreferences, enabled: bool) bool {
        if (self.reduce_motion == enabled) return false;
        self.reduce_motion = enabled;
        self.revision +%= 1;
        return true;
    }

    pub fn resolve(
        self: MotionPreferences,
        channel: ids.ChannelId,
        mode: ReduceMode,
        is_decorative_loop: bool,
    ) Resolution {
        if (!self.reduce_motion) return .{ .action = .normal, .max_duration_s = std.math.inf(f64) };
        if (is_decorative_loop) return .{ .action = .suppress_loop, .max_duration_s = 0 };
        return switch (mode) {
            .keep => .{ .action = .normal, .max_duration_s = std.math.inf(f64) },
            .disable_loop => .{ .action = .suppress_loop, .max_duration_s = 0 },
            .instant => .{ .action = .instant_snap, .max_duration_s = 0 },
            .crossfade => if (channel.isSpatial())
                .{ .action = .instant_snap, .max_duration_s = 0 }
            else
                .{ .action = .short_fade, .max_duration_s = self.short_fade_duration_s },
        };
    }

    /// Cap rubberband/parallax displacement under reduced motion.
    pub fn maxOvertravel(self: MotionPreferences, normal_limit: f64) f64 {
        return if (self.reduce_motion) @min(normal_limit, 8.0) else normal_limit;
    }
};

test "reduced motion matrix snaps spatial travel, fades opacity, and suppresses decorative loops" {
    var prefs: MotionPreferences = .{};
    try std.testing.expectEqual(EffectiveAction.normal, prefs.resolve(.translate_x, .crossfade, false).action);
    try std.testing.expect(prefs.setReduceMotion(true));
    try std.testing.expectEqual(@as(u64, 2), prefs.revision);
    try std.testing.expect(!prefs.setReduceMotion(true));

    try std.testing.expectEqual(EffectiveAction.instant_snap, prefs.resolve(.translate_x, .crossfade, false).action);
    const fade = prefs.resolve(.opacity, .crossfade, false);
    try std.testing.expectEqual(EffectiveAction.short_fade, fade.action);
    try std.testing.expectApproxEqAbs(@as(f64, 0.12), fade.max_duration_s, 1e-9);
    try std.testing.expectEqual(EffectiveAction.suppress_loop, prefs.resolve(.opacity, .crossfade, true).action);
    try std.testing.expectEqual(EffectiveAction.normal, prefs.resolve(.opacity, .keep, false).action);
    try std.testing.expectEqual(@as(f64, 8.0), prefs.maxOvertravel(80.0));
}
