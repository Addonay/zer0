//! Preallocated deterministic CPU particle emitter (spec/17-effects.md):
//! declares seed, max live count, lifetime, blend/clip metadata, records
//! dropped emissions on saturation, and supports burst + continuous emission.
const std = @import("std");
const core = @import("../../core/root.zig");
const utils = @import("../../utils/root.zig");
const errors = @import("../../motion/errors.zig");

pub const BlendHint = enum(u8) {
    source_over,
    additive,
};

pub const Particle = struct {
    alive: bool = false,
    x: f32 = 0,
    y: f32 = 0,
    vx: f32 = 0,
    vy: f32 = 0,
    age_s: f32 = 0,
    lifetime_s: f32 = 1,
    size_start: f32 = 4,
    size_end: f32 = 0,
    color_start: core.color.Rgba = core.color.Rgba.white,
    color_end: core.color.Rgba = core.color.Rgba.transparent,

    pub fn lifeProgress(self: Particle) f32 {
        if (self.lifetime_s <= 0) return 1.0;
        return std.math.clamp(self.age_s / self.lifetime_s, 0.0, 1.0);
    }

    pub fn currentSize(self: Particle) f32 {
        const t = self.lifeProgress();
        return self.size_start + (self.size_end - self.size_start) * t;
    }

    pub fn currentColor(self: Particle) core.color.Rgba {
        const t = self.lifeProgress();
        return .{
            .r = self.color_start.r + (self.color_end.r - self.color_start.r) * t,
            .g = self.color_start.g + (self.color_end.g - self.color_start.g) * t,
            .b = self.color_start.b + (self.color_end.b - self.color_start.b) * t,
            .a = self.color_start.a + (self.color_end.a - self.color_start.a) * t,
        };
    }
};

pub const EmitterConfig = struct {
    seed: u64 = 0xCAFE_BABE,
    max_particles: usize = 128,
    emit_rate_per_s: f32 = 0,
    lifetime_min_s: f32 = 0.4,
    lifetime_max_s: f32 = 1.0,
    speed_min: f32 = 40,
    speed_max: f32 = 140,
    angle_min_rad: f32 = 0,
    angle_max_rad: f32 = std.math.tau,
    gravity_y: f32 = 200,
    drag: f32 = 0.5,
    blend: BlendHint = .source_over,
    clip_rect: ?core.geometry.Rect = null,
    origin_x: f32 = 0,
    origin_y: f32 = 0,
    color_start: core.color.Rgba = core.color.Rgba.white,
    color_end: core.color.Rgba = core.color.Rgba.transparent,
    size_start: f32 = 6,
    size_end: f32 = 1,
};

pub const ParticleEmitter = struct {
    allocator: std.mem.Allocator,
    config: EmitterConfig,
    slots: []Particle,
    rng: utils.rng.SplitMix64,
    emit_accum: f32 = 0,
    live_count: usize = 0,
    dropped_emissions: u64 = 0,
    total_emitted: u64 = 0,
    cursor: usize = 0,

    pub fn init(allocator: std.mem.Allocator, config: EmitterConfig) errors.Error!ParticleEmitter {
        if (config.max_particles == 0) return error.InvalidRange;
        if (config.lifetime_min_s <= 0 or config.lifetime_max_s < config.lifetime_min_s) return error.InvalidDuration;
        const slots = try allocator.alloc(Particle, config.max_particles);
        @memset(slots, .{});
        return .{
            .allocator = allocator,
            .config = config,
            .slots = slots,
            .rng = utils.rng.SplitMix64.init(config.seed),
        };
    }

    pub fn deinit(self: *ParticleEmitter) void {
        self.allocator.free(self.slots);
        self.* = undefined;
    }

    pub fn burst(self: *ParticleEmitter, count: usize) usize {
        var spawned: usize = 0;
        for (0..count) |_| {
            if (self.spawnOne()) {
                spawned += 1;
            } else {
                self.dropped_emissions += 1;
            }
        }
        return spawned;
    }

    fn spawnOne(self: *ParticleEmitter) bool {
        if (self.live_count >= self.slots.len) return false;
        for (0..self.slots.len) |_| {
            const idx = self.cursor;
            self.cursor = (self.cursor + 1) % self.slots.len;
            if (self.slots[idx].alive) continue;

            const c = self.config;
            const ang = c.angle_min_rad + self.rng.float32() * (c.angle_max_rad - c.angle_min_rad);
            const spd = c.speed_min + self.rng.float32() * (c.speed_max - c.speed_min);
            const life = c.lifetime_min_s + self.rng.float32() * (c.lifetime_max_s - c.lifetime_min_s);
            self.slots[idx] = .{
                .alive = true,
                .x = c.origin_x,
                .y = c.origin_y,
                .vx = @cos(ang) * spd,
                .vy = @sin(ang) * spd,
                .age_s = 0,
                .lifetime_s = life,
                .size_start = c.size_start,
                .size_end = c.size_end,
                .color_start = c.color_start,
                .color_end = c.color_end,
            };
            self.live_count += 1;
            self.total_emitted += 1;
            return true;
        }
        return false;
    }

    pub fn advanceDt(self: *ParticleEmitter, dt_s: f32) bool {
        if (!std.math.isFinite(dt_s) or dt_s < 0) return self.live_count > 0;
        if (self.config.emit_rate_per_s > 0) {
            self.emit_accum += dt_s * self.config.emit_rate_per_s;
            const n: usize = @intFromFloat(@floor(self.emit_accum));
            if (n > 0) {
                self.emit_accum -= @floatFromInt(n);
                _ = self.burst(n);
            }
        }

        const damp = @exp(-self.config.drag * dt_s);
        var alive: usize = 0;
        for (self.slots) |*p| {
            if (!p.alive) continue;
            p.age_s += dt_s;
            if (p.age_s >= p.lifetime_s) {
                p.alive = false;
                continue;
            }
            p.vy += self.config.gravity_y * dt_s;
            p.vx *= damp;
            p.vy *= damp;
            p.x += p.vx * dt_s;
            p.y += p.vy * dt_s;
            alive += 1;
        }
        self.live_count = alive;
        return alive > 0 or self.config.emit_rate_per_s > 0;
    }
};

test "particle emitter preallocates slots, counts dropped emissions, and replays deterministically" {
    var a = try ParticleEmitter.init(std.testing.allocator, .{ .seed = 123, .max_particles = 4 });
    defer a.deinit();
    var b = try ParticleEmitter.init(std.testing.allocator, .{ .seed = 123, .max_particles = 4 });
    defer b.deinit();

    try std.testing.expectEqual(@as(usize, 4), a.burst(7));
    try std.testing.expectEqual(@as(u64, 3), a.dropped_emissions);
    _ = b.burst(7);

    _ = a.advanceDt(0.1);
    _ = b.advanceDt(0.1);
    try std.testing.expectEqual(a.slots[0].x, b.slots[0].x);
    try std.testing.expectEqual(a.slots[0].y, b.slots[0].y);

    // After max lifetime, all particles die and emitter goes idle.
    try std.testing.expect(!a.advanceDt(2.0));
    try std.testing.expectEqual(@as(usize, 0), a.live_count);
}
