//! Saturating rubberband overscroll curve and exact derivative velocity transform
//! from spec/27-physics.md:
//!   visual(d)   = L * d / (L + |d|)
//!   dvisual/dd  = L^2 / (L + |d|)^2
//! Keeps raw displacement separate from rendered displacement and supports
//! reduced-motion clamping.
const std = @import("std");
const reduced_motion = @import("reduced_motion.zig");

/// Map raw overtravel `d` to saturating visual overtravel for scale length `limit > 0`.
pub fn apply(raw_overtravel: f64, limit: f64) f64 {
    if (!std.math.isFinite(raw_overtravel) or !std.math.isFinite(limit) or limit <= 0) return 0;
    return (limit * raw_overtravel) / (limit + @abs(raw_overtravel));
}

/// Exact analytical slope `L^2 / (L + |d|)^2` used to transform raw pointer
/// release velocity into visual overtravel velocity without a discontinuity.
pub fn derivative(raw_overtravel: f64, limit: f64) f64 {
    if (!std.math.isFinite(raw_overtravel) or !std.math.isFinite(limit) or limit <= 0) return 0;
    const denom = limit + @abs(raw_overtravel);
    return (limit * limit) / (denom * denom);
}

/// Transform raw pointer velocity at `raw_overtravel` into visual velocity.
pub fn transformVelocity(raw_velocity: f64, raw_overtravel: f64, limit: f64) f64 {
    return raw_velocity * derivative(raw_overtravel, limit);
}

/// Inverse mapping from visual displacement back to raw overtravel (for grabbing
/// a stretched edge mid-bounce). Clamps strictly inside `(-limit, limit)`.
pub fn inverse(visual_overtravel: f64, limit: f64) f64 {
    if (!std.math.isFinite(visual_overtravel) or !std.math.isFinite(limit) or limit <= 0) return 0;
    const safe_max = limit * 0.9999;
    const v = std.math.clamp(visual_overtravel, -safe_max, safe_max);
    return (limit * v) / (limit - @abs(v));
}

/// Clamp a raw value inside `[min_bound, max_bound]` while applying rubberband
/// resistance outside the range and honoring reduced-motion travel caps.
pub fn applyBounded(
    raw_value: f64,
    min_bound: f64,
    max_bound: f64,
    limit: f64,
    prefs: reduced_motion.MotionPreferences,
) struct { visual: f64, raw_overtravel: f64 } {
    const eff_limit = prefs.maxOvertravel(limit);
    if (raw_value < min_bound) {
        const d = raw_value - min_bound;
        return .{ .visual = min_bound + apply(d, eff_limit), .raw_overtravel = d };
    }
    if (raw_value > max_bound) {
        const d = raw_value - max_bound;
        return .{ .visual = max_bound + apply(d, eff_limit), .raw_overtravel = d };
    }
    return .{ .visual = raw_value, .raw_overtravel = 0 };
}

test "rubberband saturates, inverts cleanly, transforms release velocity, and respects reduced motion" {
    const L: f64 = 80.0;
    try std.testing.expectApproxEqAbs(@as(f64, 40.0), apply(80.0, L), 1e-12);
    try std.testing.expectApproxEqAbs(@as(f64, -40.0), apply(-80.0, L), 1e-12);
    try std.testing.expectApproxEqAbs(@as(f64, 0.25), derivative(80.0, L), 1e-12);
    try std.testing.expectApproxEqAbs(@as(f64, 1.0), derivative(0.0, L), 1e-12);

    // Round-trip inverse check.
    const raw = -123.5;
    const vis = apply(raw, L);
    try std.testing.expectApproxEqAbs(raw, inverse(vis, L), 1e-9);

    // Reduced motion tightens travel limit.
    const prefs: reduced_motion.MotionPreferences = .{ .reduce_motion = true };
    const r = applyBounded(200.0, 0.0, 100.0, L, prefs);
    try std.testing.expect(r.visual < 108.0);
    // Reversing through bound has continuous derivative 1.0 at d = 0.
    try std.testing.expectApproxEqAbs(@as(f64, 250.0), transformVelocity(250.0, 0.0, L), 1e-12);
}
