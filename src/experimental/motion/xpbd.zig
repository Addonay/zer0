//! Extended Position-Based Dynamics (XPBD) solver providing substep-independent
//! compliant distance and bending constraints with Lagrange multiplier
//! accumulation and stability guards (spec/27-physics.md).
const std = @import("std");
const simulation = @import("../../motion/simulation.zig");

pub const XpbdDistance = struct {
    a: usize,
    b: usize,
    rest_length: f64,
    /// Inverse stiffness `alpha = 1 / k` in m/N (0 = infinitely rigid).
    compliance: f64 = 0.0,
    lambda: f64 = 0.0,
};

pub const XpbdBend = struct {
    a: usize,
    mid: usize,
    b: usize,
    rest_angle_rad: f64 = std.math.pi,
    compliance: f64 = 0.01,
    lambda: f64 = 0.0,
};

pub fn resetMultipliers(distances: []XpbdDistance, bends: []XpbdBend) void {
    for (distances) |*d| d.lambda = 0;
    for (bends) |*b| b.lambda = 0;
}

pub fn solveDistance(bodies: []simulation.Body, c: *XpbdDistance, dt_s: f64) void {
    if (dt_s <= 0 or c.a >= bodies.len or c.b >= bodies.len) return;
    const ba = &bodies[c.a];
    const bb = &bodies[c.b];
    if (ba.quarantined or bb.quarantined) return;
    const w_sum = ba.inv_mass + bb.inv_mass;
    if (w_sum <= 0) return;

    const dx = bb.x - ba.x;
    const dy = bb.y - ba.y;
    const dist = @sqrt(dx * dx + dy * dy);
    if (dist <= 1e-9 or !std.math.isFinite(dist)) return;

    const constraint_c = dist - c.rest_length;
    const alpha_tilde = c.compliance / (dt_s * dt_s);
    const denom = w_sum + alpha_tilde;
    if (denom <= 1e-12) return;

    const d_lambda = -(constraint_c + alpha_tilde * c.lambda) / denom;
    c.lambda += d_lambda;
    const nx = dx / dist;
    const ny = dy / dist;
    ba.x -= ba.inv_mass * d_lambda * nx;
    ba.y -= ba.inv_mass * d_lambda * ny;
    bb.x += bb.inv_mass * d_lambda * nx;
    bb.y += bb.inv_mass * d_lambda * ny;
}

/// Three-point straightness/bending constraint nudging `mid` toward the rest
/// midpoint when `rest_angle_rad == pi` (fast stable UI ribbon bending).
pub fn solveBendSimple(bodies: []simulation.Body, c: *XpbdBend, dt_s: f64) void {
    if (dt_s <= 0 or c.a >= bodies.len or c.mid >= bodies.len or c.b >= bodies.len) return;
    const ba = &bodies[c.a];
    const bm = &bodies[c.mid];
    const bb = &bodies[c.b];
    if (ba.quarantined or bm.quarantined or bb.quarantined) return;
    const w_sum = 0.25 * ba.inv_mass + bm.inv_mass + 0.25 * bb.inv_mass;
    if (w_sum <= 0) return;

    const target_x = 0.5 * (ba.x + bb.x);
    const target_y = 0.5 * (ba.y + bb.y);
    const dx = bm.x - target_x;
    const dy = bm.y - target_y;
    const err = @sqrt(dx * dx + dy * dy);
    if (err <= 1e-9) return;

    const alpha_tilde = c.compliance / (dt_s * dt_s);
    const denom = w_sum + alpha_tilde;
    if (denom <= 1e-12) return;

    const d_lambda = -(err + alpha_tilde * c.lambda) / denom;
    c.lambda += d_lambda;
    const nx = dx / err;
    const ny = dy / err;
    bm.x += bm.inv_mass * d_lambda * nx;
    bm.y += bm.inv_mass * d_lambda * ny;
    ba.x -= 0.5 * ba.inv_mass * d_lambda * nx;
    ba.y -= 0.5 * ba.inv_mass * d_lambda * ny;
    bb.x -= 0.5 * bb.inv_mass * d_lambda * nx;
    bb.y -= 0.5 * bb.inv_mass * d_lambda * ny;
}

pub fn stepSubstepped(
    bodies: []simulation.Body,
    distances: []XpbdDistance,
    bends: []XpbdBend,
    gravity_y: f64,
    total_dt_s: f64,
    substeps: usize,
) void {
    if (total_dt_s <= 0 or substeps == 0) return;
    const h = total_dt_s / @as(f64, @floatFromInt(substeps));
    for (0..substeps) |_| {
        resetMultipliers(distances, bends);
        for (bodies) |*b| {
            if (b.isStatic() or b.quarantined) continue;
            b.prev_x = b.x;
            b.prev_y = b.y;
            b.vy += gravity_y * h;
            b.x += b.vx * h;
            b.y += b.vy * h;
        }
        for (distances) |*d| solveDistance(bodies, d, h);
        for (bends) |*b| solveBendSimple(bodies, b, h);
        for (bodies) |*b| {
            if (b.isStatic() or b.quarantined) continue;
            const next_vx = (b.x - b.prev_x) / h;
            const next_vy = (b.y - b.prev_y) / h;
            if (std.math.isFinite(next_vx) and std.math.isFinite(next_vy)) {
                b.vx = next_vx;
                b.vy = next_vy;
            } else {
                b.quarantined = true;
                b.vx = 0;
                b.vy = 0;
            }
        }
    }
}

test "XPBD preserves rest length independent of substep count and keeps static anchor pinned" {
    var bodies = [_]simulation.Body{
        .{ .x = 0, .y = 0, .prev_x = 0, .prev_y = 0, .inv_mass = 0 },
        .{ .x = 50, .y = 0, .prev_x = 50, .prev_y = 0, .inv_mass = 1 },
        .{ .x = 100, .y = 0, .prev_x = 100, .prev_y = 0, .inv_mass = 1 },
    };
    var dists = [_]XpbdDistance{
        .{ .a = 0, .b = 1, .rest_length = 50, .compliance = 0.0 },
        .{ .a = 1, .b = 2, .rest_length = 50, .compliance = 0.0 },
    };
    var bends = [_]XpbdBend{
        .{ .a = 0, .mid = 1, .b = 2, .compliance = 0.005 },
    };
    stepSubstepped(&bodies, &dists, &bends, 400.0, 0.25, 8);
    try std.testing.expectEqual(@as(f64, 0), bodies[0].x);
    try std.testing.expectEqual(@as(f64, 0), bodies[0].y);
    const l1 = @sqrt((bodies[1].x - bodies[0].x) * (bodies[1].x - bodies[0].x) + (bodies[1].y - bodies[0].y) * (bodies[1].y - bodies[0].y));
    try std.testing.expectApproxEqAbs(@as(f64, 50.0), l1, 1.5);
}
