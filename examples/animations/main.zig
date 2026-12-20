const std = @import("std");
const z = @import("zer0");

pub fn main(init: std.process.Init) !void {
    var args = init.minimal.args.iterate();
    _ = args.next();
    var smoke = false;
    while (args.next()) |arg| {
        if (std.mem.eql(u8, arg, "--smoke")) smoke = true else return error.UnknownOption;
    }
    var demo = Choreo{};
    try z.runSurface(init.gpa, init.io, .{
        .title = "zer0  /  Spring Choreography",
        .frame_limit = if (smoke) 3 else null,
    }, &demo);
}

const N = 12;

/// Twelve shapes, each with its own spring, trail spring and staggered
/// retarget timer. Positions are stored normalized so resize is free.
const Choreo = struct {
    pub const fragment align(4) = @embedFile("scene.spv").*;
    pub const Uniforms = extern struct {
        box: [4]f32,
        state: [4]f32,
        shapes: [N][4]f32,
        trails: [N][4]f32,
    };

    const Shape = struct {
        x: z.Spring = .{},
        y: z.Spring = .{},
        scale: z.Spring = .{ .value = 1, .target = 1 },
        tx: z.Spring = .{},
        ty: z.Spring = .{},
        burst: z.Spring = .{},
        delay: f64 = 0,
        burst_delay: f64 = 0,
        base_x: f64 = 0,
        base_y: f64 = 0,
        goal_x: f64 = 0,
        goal_y: f64 = 0,
    };

    viewport: z.Rect = .{ .origin = .{ .x = 0, .y = 0 }, .size = .{ .width = 1, .height = 1 } },
    pointer: ?z.Point = null,
    shapes: [N]Shape = @splat(.{}),
    ring: bool = false,
    seeded: bool = false,
    hue: z.Spring = .{},

    fn layoutAt(self: *const Choreo, i: usize) z.Point {
        const w = @max(1, self.viewport.size.width);
        const h = @max(1, self.viewport.size.height);
        const fi: f32 = @floatFromInt(i);
        if (self.ring) {
            const a = -std.math.pi / 2.0 + fi / @as(f32, N) * 2 * std.math.pi;
            const r = @min(w, h) * 0.32 * (1 + 0.10 * @sin(a * 2));
            return .{ .x = 0.5 + r * @cos(a) / w, .y = 0.5 + r * @sin(a) / h };
        }
        const col = i % 4;
        const row = i / 4;
        const fc: f32 = @floatFromInt(col);
        const fr: f32 = @floatFromInt(row);
        return .{ .x = 0.22 + fc * 0.187, .y = 0.30 + fr * 0.20 };
    }

    fn configure(self: *Choreo, stagger: bool) void {
        for (&self.shapes, 0..) |*sh, i| {
            const p = self.layoutAt(i);
            sh.goal_x = p.x;
            sh.goal_y = p.y;
            if (!self.seeded) {
                sh.base_x = p.x;
                sh.base_y = p.y;
                sh.x.value = p.x;
                sh.x.target = p.x;
                sh.y.value = p.y;
                sh.y.target = p.y;
                sh.tx.value = p.x;
                sh.ty.value = p.y;
            } else if (stagger) {
                const order = if (self.ring) i else N - 1 - i;
                sh.delay = @as(f64, @floatFromInt(order)) * 0.036;
                if (order == 0) {
                    sh.base_x = p.x;
                    sh.base_y = p.y;
                }
            } else {
                sh.base_x = p.x;
                sh.base_y = p.y;
            }
        }
        self.seeded = true;
    }

    pub fn event(self: *Choreo, input: z.SurfaceEvent) !void {
        switch (input) {
            .resize => |size| {
                self.viewport = z.Rect.fromSize(size);
                self.configure(false);
            },
            .pointer => |pos| self.pointer = pos,
            .press => {
                self.ring = !self.ring;
                self.configure(true);
            },
            .space => {
                self.hue.target += 0.19;
                for (&self.shapes, 0..) |*sh, i| {
                    sh.burst_delay = @as(f64, @floatFromInt(i)) * 0.028;
                    if (i == 0) sh.burst.value = 1.1;
                }
            },
        }
    }

    pub fn advance(self: *Choreo, dt: f64) bool {
        var moving = false;
        const w: f64 = @max(1, self.viewport.size.width);
        const h: f64 = @max(1, self.viewport.size.height);
        const reach: f64 = @min(w, h) * 0.22;
        for (&self.shapes) |*sh| {
            if (sh.delay > 0) {
                sh.delay -= dt;
                if (sh.delay <= 0) {
                    sh.base_x = sh.goal_x;
                    sh.base_y = sh.goal_y;
                }
            }
            if (sh.burst_delay > 0) {
                sh.burst_delay -= dt;
                if (sh.burst_delay <= 0) sh.burst.value = 1.1;
            }
            var push_x: f64 = 0;
            var push_y: f64 = 0;
            if (self.pointer) |pt| {
                const sx = sh.x.value * w;
                const sy = sh.y.value * h;
                const dx = sx - @as(f64, pt.x);
                const dy = sy - @as(f64, pt.y);
                const dist = @sqrt(dx * dx + dy * dy);
                if (dist < reach and dist > 0.001) {
                    const f = 1 - dist / reach;
                    const fall = f * f * 0.055;
                    push_x = dx / dist * fall;
                    push_y = dy / dist * fall;
                }
            }
            sh.x.target = sh.base_x + push_x;
            sh.y.target = sh.base_y + push_y;
            sh.tx.target = sh.x.value;
            sh.ty.target = sh.y.value;
            const ax = sh.x.advance(dt);
            const ay = sh.y.advance(dt);
            const as = sh.scale.advance(dt);
            const atx = sh.tx.advance(dt);
            const aty = sh.ty.advance(dt);
            const ab = sh.burst.advance(dt);
            if (sh.delay > 0 or sh.burst_delay > 0 or ax or ay or as or atx or aty or ab) moving = true;
        }
        if (self.hue.advance(dt)) moving = true;
        return moving;
    }

    pub fn uniforms(self: *const Choreo, scale: z.Point) Uniforms {
        const box = self.viewport.pixels(scale);
        const minDim = @max(1, @min(box.size.width, box.size.height));
        const base = @max(24, minDim * 0.105);
        const hueOffset: f32 = @floatCast(self.hue.value);
        var shapes: [N][4]f32 = undefined;
        var trails: [N][4]f32 = undefined;
        for (0..N) |i| {
            const sh = self.shapes[i];
            const raw = @as(f32, @floatFromInt(i)) / @as(f32, N) + hueOffset;
            const hue = raw - @floor(raw);
            const pop: f32 = @floatCast(1 + sh.burst.value * 0.75);
            const size = base * @as(f32, @floatCast(sh.scale.value)) * pop;
            const cx: f32 = @floatCast(sh.x.value * box.size.width);
            const cy: f32 = @floatCast(sh.y.value * box.size.height);
            const tx: f32 = @floatCast(sh.tx.value * box.size.width);
            const ty: f32 = @floatCast(sh.ty.value * box.size.height);
            const lag = @sqrt((cx - tx) * (cx - tx) + (cy - ty) * (cy - ty)) / minDim;
            shapes[i] = .{ cx, cy, @max(2, size), hue };
            trails[i] = .{ tx, ty, @max(2, size * 1.45), std.math.clamp(lag * 5, 0, 0.5) };
        }
        const ptr = self.pointer orelse z.Point{ .x = -1000, .y = -1000 };
        return .{
            .box = .{ box.origin.x, box.origin.y, @max(1, box.size.width), @max(1, box.size.height) },
            .state = .{ ptr.x * scale.x, ptr.y * scale.y, hueOffset, if (self.ring) 1 else 0 },
            .shapes = shapes,
            .trails = trails,
        };
    }
};
