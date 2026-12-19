//! Fixed-step physics simulation (1/240 s default) for linked controls,
//! particles, and constrained chains (spec/27-physics.md):
//! - Bounded catch-up steps with dropped-time reporting after suspension.
//! - Interpolated presentation state (`alpha = accumulator / fixed_dt`).
//! - NaN/explosion quarantine so unstable systems never poison layout.
//! - Deterministic PRNG seeding (`utils.rng.SplitMix64`) for replayable tests.
const std = @import("std");
const utils = @import("../utils/root.zig");
const errors = @import("errors.zig");

pub const Body = struct {
    x: f64,
    y: f64,
    prev_x: f64,
    prev_y: f64,
    vx: f64 = 0,
    vy: f64 = 0,
    fx: f64 = 0,
    fy: f64 = 0,
    inv_mass: f64 = 1.0, // 0 = pinned static anchor
    damping: f64 = 0.02,
    quarantined: bool = false,

    pub fn isStatic(self: Body) bool {
        return self.inv_mass == 0;
    }

    pub fn interpolated(self: Body, alpha: f64) struct { x: f64, y: f64 } {
        const a = std.math.clamp(alpha, 0.0, 1.0);
        return .{
            .x = self.prev_x + (self.x - self.prev_x) * a,
            .y = self.prev_y + (self.y - self.prev_y) * a,
        };
    }
};

pub const SpringLink = struct {
    a: usize,
    b: usize,
    rest_length: f64,
    stiffness: f64,
    damping: f64,
};

pub const SimConfig = struct {
    fixed_dt_s: f64 = 1.0 / 240.0,
    max_steps_per_frame: u32 = 8,
    max_accumulator_s: f64 = 0.1,
    gravity_x: f64 = 0,
    gravity_y: f64 = 0,
    max_speed: f64 = 20_000.0,
    max_coord: f64 = 1.0e6,
    seed: u64 = 0x5EED_0001,
};

pub const Simulation = struct {
    allocator: std.mem.Allocator,
    config: SimConfig,
    bodies: std.ArrayList(Body) = .empty,
    links: std.ArrayList(SpringLink) = .empty,
    rng: utils.rng.SplitMix64,
    accumulator_s: f64 = 0,
    dropped_time_s: f64 = 0,
    nan_quarantines: u64 = 0,
    steps_taken: u64 = 0,

    pub fn init(allocator: std.mem.Allocator, config: SimConfig) errors.Error!Simulation {
        if (!std.math.isFinite(config.fixed_dt_s) or config.fixed_dt_s <= 0) {
            return error.InvalidDuration;
        }
        return .{
            .allocator = allocator,
            .config = config,
            .rng = utils.rng.SplitMix64.init(config.seed),
        };
    }

    pub fn deinit(self: *Simulation) void {
        self.bodies.deinit(self.allocator);
        self.links.deinit(self.allocator);
        self.* = undefined;
    }

    pub fn addBody(self: *Simulation, x: f64, y: f64, mass: f64) !usize {
        if (!std.math.isFinite(x) or !std.math.isFinite(y) or !std.math.isFinite(mass) or mass < 0) {
            return error.InvalidParameters;
        }
        const idx = self.bodies.items.len;
        try self.bodies.append(self.allocator, .{
            .x = x,
            .y = y,
            .prev_x = x,
            .prev_y = y,
            .inv_mass = if (mass == 0) 0 else 1.0 / mass,
        });
        return idx;
    }

    pub fn addLink(self: *Simulation, link: SpringLink) !void {
        if (link.a >= self.bodies.items.len or link.b >= self.bodies.items.len) return error.InvalidRange;
        if (!std.math.isFinite(link.rest_length) or !std.math.isFinite(link.stiffness) or !std.math.isFinite(link.damping)) {
            return error.NonFiniteInput;
        }
        try self.links.append(self.allocator, link);
    }

    pub fn applyImpulse(self: *Simulation, body_idx: usize, ix: f64, iy: f64) void {
        if (body_idx >= self.bodies.items.len) return;
        const b = &self.bodies.items[body_idx];
        if (b.isStatic() or b.quarantined or !std.math.isFinite(ix) or !std.math.isFinite(iy)) return;
        b.vx += ix * b.inv_mass;
        b.vy += iy * b.inv_mass;
    }

    pub fn alpha(self: *const Simulation) f64 {
        return std.math.clamp(self.accumulator_s / self.config.fixed_dt_s, 0.0, 1.0);
    }

    /// Advance simulation with clamped suspension debt and bounded catch-up steps.
    pub fn advance(self: *Simulation, raw_dt_s: f64) u32 {
        if (!std.math.isFinite(raw_dt_s) or raw_dt_s <= 0) return 0;
        self.accumulator_s += raw_dt_s;
        if (self.accumulator_s > self.config.max_accumulator_s) {
            self.dropped_time_s += self.accumulator_s - self.config.max_accumulator_s;
            self.accumulator_s = self.config.max_accumulator_s;
        }

        var ran: u32 = 0;
        const h = self.config.fixed_dt_s;
        while (self.accumulator_s >= h and ran < self.config.max_steps_per_frame) : (ran += 1) {
            self.stepFixed(h);
            self.accumulator_s -= h;
            self.steps_taken += 1;
        }
        // If frame hit catch-up cap, drop excess backlog to avoid spiral of death.
        if (ran == self.config.max_steps_per_frame and self.accumulator_s >= h) {
            self.dropped_time_s += self.accumulator_s;
            self.accumulator_s = 0;
        }
        return ran;
    }

    fn stepFixed(self: *Simulation, h: f64) void {
        for (self.bodies.items) |*b| {
            b.prev_x = b.x;
            b.prev_y = b.y;
            b.fx = 0;
            b.fy = 0;
        }

        // Accumulate pairwise spring-damper link forces.
        for (self.links.items) |link| {
            const ba = &self.bodies.items[link.a];
            const bb = &self.bodies.items[link.b];
            if (ba.quarantined or bb.quarantined) continue;
            const dx = bb.x - ba.x;
            const dy = bb.y - ba.y;
            const dist = @sqrt(dx * dx + dy * dy);
            if (dist <= 1e-9) continue;
            const nx = dx / dist;
            const ny = dy / dist;
            const stretch = dist - link.rest_length;
            const rel_vx = bb.vx - ba.vx;
            const rel_vy = bb.vy - ba.vy;
            const rel_vn = rel_vx * nx + rel_vy * ny;
            const force = link.stiffness * stretch + link.damping * rel_vn;
            const fx = force * nx;
            const fy = force * ny;
            ba.fx += fx;
            ba.fy += fy;
            bb.fx -= fx;
            bb.fy -= fy;
        }

        // Semi-implicit Euler integration with stability quarantine.
        for (self.bodies.items) |*b| {
            if (b.isStatic() or b.quarantined) continue;
            const ax = b.fx * b.inv_mass + self.config.gravity_x;
            const ay = b.fy * b.inv_mass + self.config.gravity_y;
            const damp = @exp(-b.damping * h);
            b.vx = (b.vx + ax * h) * damp;
            b.vy = (b.vy + ay * h) * damp;
            const speed = @sqrt(b.vx * b.vx + b.vy * b.vy);
            if (!std.math.isFinite(speed) or speed > self.config.max_speed) {
                if (!std.math.isFinite(speed)) {
                    self.quarantine(b);
                    continue;
                }
                const s = self.config.max_speed / speed;
                b.vx *= s;
                b.vy *= s;
            }
            b.x += b.vx * h;
            b.y += b.vy * h;
            if (!std.math.isFinite(b.x) or !std.math.isFinite(b.y) or
                @abs(b.x) > self.config.max_coord or @abs(b.y) > self.config.max_coord)
            {
                self.quarantine(b);
            }
        }
    }

    fn quarantine(self: *Simulation, b: *Body) void {
        b.x = if (std.math.isFinite(b.prev_x)) b.prev_x else 0;
        b.y = if (std.math.isFinite(b.prev_y)) b.prev_y else 0;
        b.vx = 0;
        b.vy = 0;
        b.quarantined = true;
        self.nan_quarantines += 1;
    }

    /// Spawn a small deterministic jitter impulse using the seeded PRNG.
    pub fn nextJitter(self: *Simulation, amplitude: f64) f64 {
        const u = self.rng.float();
        return (u * 2.0 - 1.0) * amplitude;
    }
};

test "fixed-step simulation clamps suspension debt, interpolates, and quarantines NaNs" {
    var sim = try Simulation.init(std.testing.allocator, .{ .gravity_y = 980.0 });
    defer sim.deinit();

    const anchor = try sim.addBody(0, 0, 0);
    const bob = try sim.addBody(0, 100, 1.0);
    try sim.addLink(.{ .a = anchor, .b = bob, .rest_length = 100, .stiffness = 180, .damping = 12 });

    // 2s suspension spike clamps debt and drops excess instead of stalling.
    const steps = sim.advance(2.0);
    try std.testing.expectEqual(@as(u32, 8), steps);
    try std.testing.expect(sim.dropped_time_s > 1.8);

    const interp = sim.bodies.items[bob].interpolated(sim.alpha());
    try std.testing.expect(std.math.isFinite(interp.y));

    // Poisoning velocity with NaN triggers quarantine without poisoning coordinates.
    sim.bodies.items[bob].vx = std.math.nan(f64);
    _ = sim.advance(1.0 / 60.0);
    try std.testing.expect(sim.bodies.items[bob].quarantined);
    try std.testing.expectEqual(@as(u64, 1), sim.nan_quarantines);
    try std.testing.expect(std.math.isFinite(sim.bodies.items[bob].x));
}
