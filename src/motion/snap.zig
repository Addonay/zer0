//! Snap-point projection and selection with directional hysteresis, velocity
//! bias, and keyboard direct-stop selection (spec/27-physics.md, spec/47-motion-api.md).
const std = @import("std");
const inertia = @import("inertia.zig");

pub const SnapPolicy = struct {
    decay_per_s: f64 = 5.5,
    /// Minimum velocity magnitude (px/s) triggering directional hysteresis.
    flick_threshold: f64 = 120.0,
    /// Bias added in the motion direction when selecting between two stops.
    hysteresis_fraction: f64 = 0.15,
};

pub const SnapChoice = struct {
    index: usize,
    target: f64,
    projected: f64,
};

/// Select the legal snap target closest to the decayed projection, applying
/// directional hysteresis when released with nonzero flick velocity.
pub fn selectStop(
    stops: []const f64,
    position: f64,
    velocity: f64,
    policy: SnapPolicy,
) ?SnapChoice {
    if (stops.len == 0) return null;
    const projected = inertia.projectEndpoint(position, velocity, policy.decay_per_s);

    var best_idx: usize = 0;
    var best_dist = @abs(stops[0] - projected);
    for (stops, 0..) |stop, i| {
        const d = @abs(stop - projected);
        if (d < best_dist) {
            best_dist = d;
            best_idx = i;
        }
    }

    // Apply directional hysteresis if user flicked purposefully away from `best_idx`.
    if (@abs(velocity) >= policy.flick_threshold and stops.len > 1) {
        if (velocity > 0 and stops[best_idx] < position) {
            var next_up: ?usize = null;
            for (stops, 0..) |s, i| {
                if (s > position + 1e-6) {
                    if (next_up == null or s < stops[next_up.?]) next_up = i;
                }
            }
            if (next_up) |nu| {
                const span = stops[nu] - stops[best_idx];
                if (projected >= stops[best_idx] + span * policy.hysteresis_fraction) {
                    best_idx = nu;
                }
            }
        } else if (velocity < 0 and stops[best_idx] > position) {
            var next_dn: ?usize = null;
            for (stops, 0..) |s, i| {
                if (s < position - 1e-6) {
                    if (next_dn == null or s > stops[next_dn.?]) next_dn = i;
                }
            }
            if (next_dn) |nd| {
                const span = stops[best_idx] - stops[nd];
                if (projected <= stops[best_idx] - span * policy.hysteresis_fraction) {
                    best_idx = nd;
                }
            }
        }
    }

    return .{
        .index = best_idx,
        .target = stops[best_idx],
        .projected = projected,
    };
}

/// Step to the next/previous stop for keyboard-driven sheet or carousel control.
pub fn stepStop(stops: []const f64, current_index: usize, delta: isize) ?SnapChoice {
    if (stops.len == 0) return null;
    const cur: isize = @intCast(@min(current_index, stops.len - 1));
    const max_i: isize = @intCast(stops.len - 1);
    const next_i: usize = @intCast(std.math.clamp(cur + delta, 0, max_i));
    return .{ .index = next_i, .target = stops[next_i], .projected = stops[next_i] };
}

test "snap selector projects flicks with directional hysteresis and steps via keyboard" {
    const stops = [_]f64{ 0, 270, 600 };
    const policy: SnapPolicy = .{ .decay_per_s = 5.5, .flick_threshold = 120, .hysteresis_fraction = 0.15 };

    // Flick forward from 20 toward 270: projection is 20 + 600/5.5 ≈ 129 -> hysteresis advances to 270.
    const up = selectStop(&stops, 20, 600, policy).?;
    try std.testing.expectEqual(@as(usize, 1), up.index);
    try std.testing.expectEqual(@as(f64, 270), up.target);

    // Gentle release stays at 0.
    const stay = selectStop(&stops, 20, 30, policy).?;
    try std.testing.expectEqual(@as(usize, 0), stay.index);

    // Keyboard stepping clamps cleanly inside legal stops.
    const kb = stepStop(&stops, 1, 1).?;
    try std.testing.expectEqual(@as(usize, 2), kb.index);
    try std.testing.expectEqual(@as(usize, 2), stepStop(&stops, 2, 5).?.index);
}
