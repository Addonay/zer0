//! Property-specific settlement tolerances and non-destructive output clamp
//! policies (spec/18-springs.md, spec/47-motion-api.md).
const std = @import("std");
const ids = @import("ids.zig");

/// Position and velocity thresholds checked simultaneously so a turning point
/// (zero velocity, nonzero displacement) cannot falsely settle.
pub const Tolerance = struct {
    position: f64,
    velocity: f64,

    pub const pixels: Tolerance = .{ .position = 0.05, .velocity = 0.5 };
    pub const subpixel: Tolerance = .{ .position = 0.001, .velocity = 0.01 };
    pub const scale: Tolerance = .{ .position = 0.0005, .velocity = 0.005 };
    pub const radians: Tolerance = .{ .position = 0.0005, .velocity = 0.005 };
    pub const alpha: Tolerance = .{ .position = 0.001, .velocity = 0.01 };
    pub const color: Tolerance = .{ .position = 0.001, .velocity = 0.01 };
    pub const unit: Tolerance = .{ .position = 0.0001, .velocity = 0.001 };

    pub fn forChannel(ch: ids.ChannelId) Tolerance {
        return switch (ch) {
            .opacity => alpha,
            .scale, .scale_x, .scale_y => scale,
            .rotation => radians,
            .background_color, .foreground_color, .border_color => color,
            .translate_x, .translate_y, .translate_z, .width, .height, .corner_radius, .border_width, .blur_radius, .shadow_radius, .shadow_offset_y, .scroll_x, .scroll_y => pixels,
            else => unit,
        };
    }

    pub fn isSettled(self: Tolerance, position: f64, target: f64, velocity: f64) bool {
        if (!std.math.isFinite(position) or !std.math.isFinite(target) or !std.math.isFinite(velocity)) {
            return false;
        }
        return @abs(position - target) <= self.position and @abs(velocity) <= self.velocity;
    }

    pub fn isValid(self: Tolerance) bool {
        return std.math.isFinite(self.position) and self.position > 0 and
            std.math.isFinite(self.velocity) and self.velocity > 0;
    }
};

/// Result of constraining a rendered property (e.g. alpha to `[0, 1]`) without
/// feeding the clamped value back into the underlying oscillator state.
pub const ClampedSample = struct {
    rendered: f64,
    was_clamped: bool,
};

pub const ClampPolicy = struct {
    min: ?f64 = null,
    max: ?f64 = null,

    pub const none: ClampPolicy = .{};
    pub const unit: ClampPolicy = .{ .min = 0.0, .max = 1.0 };
    pub const non_negative: ClampPolicy = .{ .min = 0.0, .max = null };

    pub fn forChannel(ch: ids.ChannelId) ClampPolicy {
        return switch (ch) {
            .opacity => unit,
            .blur_radius, .shadow_radius, .corner_radius, .border_width, .width, .height => non_negative,
            else => none,
        };
    }

    pub fn apply(self: ClampPolicy, raw: f64) ClampedSample {
        var out = raw;
        var clamped = false;
        if (self.min) |lo| {
            if (out < lo) {
                out = lo;
                clamped = true;
            }
        }
        if (self.max) |hi| {
            if (out > hi) {
                out = hi;
                clamped = true;
            }
        }
        return .{ .rendered = out, .was_clamped = clamped };
    }
};

test "tolerance rejects turning points and clamp policy reports alpha bounds without mutating raw" {
    const tol = Tolerance.pixels;
    // Turning point: v == 0 but displacement is still 10 px -> NOT settled.
    try std.testing.expect(!tol.isSettled(10.0, 0.0, 0.0));
    // Fast crossing through target: x == target but v == 50 px/s -> NOT settled.
    try std.testing.expect(!tol.isSettled(0.0, 0.0, 50.0));
    // Both within tolerance -> settled.
    try std.testing.expect(tol.isSettled(0.02, 0.0, -0.2));

    const raw_alpha: f64 = 1.24;
    const sample = ClampPolicy.forChannel(.opacity).apply(raw_alpha);
    try std.testing.expect(sample.was_clamped);
    try std.testing.expectEqual(@as(f64, 1.0), sample.rendered);
    // Transform channel is not clamped.
    const tx = ClampPolicy.forChannel(.translate_x).apply(raw_alpha);
    try std.testing.expect(!tx.was_clamped);
    try std.testing.expectEqual(raw_alpha, tx.rendered);
}
