const std = @import("std");

/// Exact critically damped unit-mass spring. Position and velocity survive
/// retargeting. Elapsed time is measured in seconds rather than frames.
pub const Spring = struct {
    value: f64 = 0,
    velocity: f64 = 0,
    target: f64 = 0,

    pub fn advance(s: *Spring, dt: f64) bool {
        std.debug.assert(dt >= 0 and std.math.isFinite(dt));
        const frequency = 15.0;
        const delta = s.value - s.target;
        const slope = s.velocity + frequency * delta;
        const decay = @exp(-frequency * dt);
        s.value = s.target + (delta + slope * dt) * decay;
        s.velocity = (s.velocity - frequency * slope * dt) * decay;
        if (@abs(s.value - s.target) < 0.0001 and @abs(s.velocity) < 0.001) {
            s.value = s.target;
            s.velocity = 0;
            return false;
        }
        return true;
    }
};

test "spring handoff preserves momentum and comes to rest" {
    var s: Spring = .{ .target = 1 };
    try std.testing.expect(s.advance(0.08));
    const x = s.value;
    s.target = 0;
    try std.testing.expect(s.advance(0.001) and s.value > x);
    try std.testing.expect(!s.advance(2));
    try std.testing.expectEqual(0, s.value);
}
