//! Position-based distance, anchor, and bounding-box constraints for linked UI
//! controls, elastic chains, and particle containment (spec/27-physics.md).
const std = @import("std");
const simulation = @import("../../motion/simulation.zig");

pub const DistanceConstraint = struct {
    a: usize,
    b: usize,
    rest_length: f64,
    stiffness: f64 = 1.0, // [0, 1]
};

pub const BoxConstraint = struct {
    min_x: f64,
    min_y: f64,
    max_x: f64,
    max_y: f64,
    restitution: f64 = 0.0,
};

pub fn solveDistance(bodies: []simulation.Body, c: DistanceConstraint) void {
    if (c.a >= bodies.len or c.b >= bodies.len) return;
    const ba = &bodies[c.a];
    const bb = &bodies[c.b];
    if (ba.quarantined or bb.quarantined) return;
    const w_sum = ba.inv_mass + bb.inv_mass;
    if (w_sum <= 0) return;

    const dx = bb.x - ba.x;
    const dy = bb.y - ba.y;
    const dist = @sqrt(dx * dx + dy * dy);
    if (dist <= 1e-9) return;

    const err = (dist - c.rest_length) * std.math.clamp(c.stiffness, 0.0, 1.0);
    const nx = dx / dist;
    const ny = dy / dist;
    const ca = (ba.inv_mass / w_sum) * err;
    const cb = (bb.inv_mass / w_sum) * err;
    ba.x += nx * ca;
    ba.y += ny * ca;
    bb.x -= nx * cb;
    bb.y -= ny * cb;
}

pub fn solveBox(bodies: []simulation.Body, bounds: BoxConstraint) void {
    for (bodies) |*b| {
        if (b.isStatic() or b.quarantined) continue;
        if (b.x < bounds.min_x) {
            b.x = bounds.min_x;
            if (b.vx < 0) b.vx = -b.vx * bounds.restitution;
        } else if (b.x > bounds.max_x) {
            b.x = bounds.max_x;
            if (b.vx > 0) b.vx = -b.vx * bounds.restitution;
        }
        if (b.y < bounds.min_y) {
            b.y = bounds.min_y;
            if (b.vy < 0) b.vy = -b.vy * bounds.restitution;
        } else if (b.y > bounds.max_y) {
            b.y = bounds.max_y;
            if (b.vy > 0) b.vy = -b.vy * bounds.restitution;
        }
    }
}

pub fn solveChain(bodies: []simulation.Body, constraints: []const DistanceConstraint, iterations: usize) void {
    for (0..iterations) |_| {
        for (constraints) |c| solveDistance(bodies, c);
    }
}

test "distance and box constraints converge cleanly without moving static anchors" {
    var bodies = [_]simulation.Body{
        .{ .x = 0, .y = 0, .prev_x = 0, .prev_y = 0, .inv_mass = 0 },
        .{ .x = 120, .y = 0, .prev_x = 120, .prev_y = 0, .inv_mass = 1 },
        .{ .x = 260, .y = 0, .prev_x = 260, .prev_y = 0, .inv_mass = 1 },
    };
    const links = [_]DistanceConstraint{
        .{ .a = 0, .b = 1, .rest_length = 50, .stiffness = 1.0 },
        .{ .a = 1, .b = 2, .rest_length = 50, .stiffness = 1.0 },
    };
    solveChain(&bodies, &links, 16);
    try std.testing.expectEqual(@as(f64, 0), bodies[0].x);
    try std.testing.expectApproxEqAbs(@as(f64, 50), bodies[1].x, 0.5);
    try std.testing.expectApproxEqAbs(@as(f64, 100), bodies[2].x, 0.5);

    solveBox(&bodies, .{ .min_x = 0, .min_y = 0, .max_x = 80, .max_y = 80, .restitution = 0.5 });
    try std.testing.expectEqual(@as(f64, 80), bodies[2].x);
}
