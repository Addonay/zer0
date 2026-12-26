//! Host window and fragment shader in one file: the build compiles this file
//! twice, once for the native window and once for the SPIR-V fragment stage.
const builtin = @import("builtin");
const is_shader = builtin.target.cpu.arch == .spirv32;
const std = @import("std");
const z = if (is_shader) struct {} else @import("zer0");

/// Shader math, shared by the fragment stage below.
const s = struct {
    pub const Vec2 = @Vector(2, f32);
    pub const Vec3 = @Vector(3, f32);
    pub const Vec4 = @Vector(4, f32);

    pub const pi: f32 = 3.14159265359;

    pub inline fn vec2(x: f32, y: f32) Vec2 {
        return .{ x, y };
    }
    pub inline fn vec3(x: f32, y: f32, z_: f32) Vec3 {
        return .{ x, y, z_ };
    }
    pub inline fn vec4(x: f32, y: f32, z_: f32, w: f32) Vec4 {
        return .{ x, y, z_, w };
    }
    pub inline fn splat2(x: f32) Vec2 {
        return @splat(x);
    }
    pub inline fn splat3(x: f32) Vec3 {
        return @splat(x);
    }
    pub inline fn xy(v: Vec4) Vec2 {
        return .{ v[0], v[1] };
    }
    pub inline fn zw(v: Vec4) Vec2 {
        return .{ v[2], v[3] };
    }
    pub inline fn fract(x: anytype) @TypeOf(x) {
        return x - @floor(x);
    }
    pub inline fn mix3(a: Vec3, b: Vec3, t: f32) Vec3 {
        return a + (b - a) * splat3(t);
    }
    pub inline fn smoothstep(e0: f32, e1: f32, x: f32) f32 {
        const t = @min(@max((x - e0) / (e1 - e0), 0.0), 1.0);
        return t * t * (3.0 - 2.0 * t);
    }
    pub inline fn dot2(a: Vec2, b: Vec2) f32 {
        return a[0] * b[0] + a[1] * b[1];
    }
    pub inline fn length2(v: Vec2) f32 {
        return @sqrt(dot2(v, v));
    }
    pub inline fn pow(x: f32, y: f32) f32 {
        return if (x <= 0.0) 0.0 else @exp2(y * @log2(x));
    }
    pub inline fn pow3(v: Vec3, y: f32) Vec3 {
        return .{ pow(v[0], y), pow(v[1], y), pow(v[2], y) };
    }
    pub inline fn cos3(v: Vec3) Vec3 {
        return .{ @cos(v[0]), @cos(v[1]), @cos(v[2]) };
    }
    pub inline fn exp3(v: Vec3) Vec3 {
        return .{ @exp(v[0]), @exp(v[1]), @exp(v[2]) };
    }
    pub fn hash(p_in: Vec2) f32 {
        var p = fract(p_in * vec2(123.34, 456.21));
        p += splat2(dot2(p, p + splat2(45.32)));
        return fract(p[0] * p[1]);
    }
    pub fn palette(t: f32) Vec3 {
        const phase = splat3(6.28318) * (splat3(t) + vec3(0.0, 0.33, 0.67));
        return splat3(0.5) + splat3(0.5) * cos3(phase);
    }
    pub fn sdRoundBox(p: Vec2, b: Vec2, r: f32) f32 {
        const q = @abs(p) - b + splat2(r);
        return length2(@max(q, splat2(0.0))) + @min(@max(q[0], q[1]), 0.0) - r;
    }
};

pub fn main(init: std.process.Init) !void {
    var args = init.minimal.args.iterate();
    _ = args.next();
    var smoke = false;
    while (args.next()) |arg| {
        if (std.mem.eql(u8, arg, "--smoke")) smoke = true else return error.UnknownOption;
    }
    var demo = Choreo{};
    try z.surface.run(init.gpa, init.io, .{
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
        x: z.surface.Spring = .{},
        y: z.surface.Spring = .{},
        scale: z.surface.Spring = .{ .value = 1, .target = 1 },
        tx: z.surface.Spring = .{},
        ty: z.surface.Spring = .{},
        burst: z.surface.Spring = .{},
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
    hue: z.surface.Spring = .{},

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

    pub fn event(self: *Choreo, input: z.surface.Event) !void {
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

/// Fragment stage. Only analyzed when this file is compiled for SPIR-V.
const shader = struct {
    const Vec2 = s.Vec2;
    const Vec3 = s.Vec3;
    const Vec4 = s.Vec4;
    const vec2 = s.vec2;
    const vec3 = s.vec3;
    const vec4 = s.vec4;
    const splat2 = s.splat2;
    const splat3 = s.splat3;

    const Frame = extern struct {
        box: Vec4,
        state: Vec4,
        shapes: [N]Vec4,
        trails: [N]Vec4,
    };

    const frame = @extern(*addrspace(.uniform) const Frame, .{
        .name = "frame",
        .decoration = .{ .descriptor = .{ .set = 0, .binding = 0 } },
    });
    const out_color = @extern(*addrspace(.output) Vec4, .{
        .name = "outColor",
        .decoration = .{ .location = 0 },
    });

    fn palette(t: f32) Vec3 {
        return s.pow3(s.palette(t), 1.15);
    }

    fn backdrop(p: Vec2, res: Vec2) Vec3 {
        const min_res = @min(res[0], res[1]);
        const q = (p - splat2(0.5) * res) / splat2(min_res);
        var col = s.mix3(
            vec3(0.020, 0.024, 0.055),
            vec3(0.045, 0.030, 0.085),
            s.smoothstep(-0.7, 0.6, q[1]),
        );

        const ptr = (s.xy(frame.state) - splat2(0.5) * res) / splat2(min_res);
        if (frame.state[0] > -500.0) {
            col += vec3(0.35, 0.20, 0.75) * splat3(0.30 * @exp(-2.6 * s.length2(q - ptr)));
        }
        col += vec3(0.05, 0.28, 0.42) * splat3(0.18 * @exp(-2.2 * s.length2(q - vec2(-0.30, 0.25))));
        col += vec3(0.45, 0.08, 0.34) * splat3(0.16 * @exp(-2.8 * s.length2(q - vec2(0.32, -0.22))));

        const r = s.length2(q);
        const rings = 0.5 + 0.5 * @sin(r * 78.0);
        col += vec3(0.50, 0.65, 1.0) * splat3(0.035 * rings * frame.state[3] * @exp(-2.2 * r));

        const g = s.fract(p / splat2(min_res * 0.034)) - splat2(0.5);
        col += vec3(0.55, 0.65, 1.0) * splat3(0.045 * (1.0 - s.smoothstep(0.0, 0.14, s.length2(g))));

        col += splat3((s.hash(p) - 0.5) * 0.012);
        col *= splat3(1.0 - 0.28 * s.dot2(q, q));
        return @max(col, splat3(0.0));
    }

    fn fragment() callconv(.{ .spirv_fragment = .{} }) void {
        const frag_xy = s.xy(std.spirv.frag_coord);
        const res = @max(s.zw(frame.box), splat2(1.0));
        const p = frag_xy - s.xy(frame.box);
        var col = backdrop(p, res);

        // Lagging motion trails.
        for (0..N) |i| {
            const tr = frame.trails[i];
            const hue = frame.shapes[i][3];
            const d = s.length2(p - s.xy(tr)) - tr[2] * 0.5;
            const g = @exp(-@max(0.0, d) / (tr[2] * 0.55));
            col += palette(hue) * splat3(g * tr[3] * 0.55);
        }

        // Bloom.
        for (0..N) |i| {
            const sh = frame.shapes[i];
            const d = s.sdRoundBox(p - s.xy(sh), splat2(sh[2] * 0.5), sh[2] * 0.30);
            col += palette(sh[3]) * splat3(@exp(-@max(0.0, d) / (sh[2] * 0.42)) * 0.20);
        }

        // Bodies.
        for (0..N) |i| {
            const sh = frame.shapes[i];
            const l = p - s.xy(sh);
            const ss = sh[2];
            const d = s.sdRoundBox(l, splat2(ss * 0.5), ss * 0.30);
            const aa: f32 = 1.0;
            const m = 1.0 - s.smoothstep(-aa, aa, d);
            var body = s.mix3(
                palette(sh[3] + 0.07),
                palette(sh[3] - 0.10) * splat3(0.55),
                s.smoothstep(-ss * 0.5, ss * 0.5, l[1]),
            );
            body *= splat3(0.85 + 0.35 * (1.0 - s.smoothstep(-ss * 0.5, ss * 0.5, l[1])));
            const core = @exp(-18.0 * s.dot2(l, l) / (ss * ss));
            body += splat3(core * 0.16);
            const rim = @exp(-@abs(d) / 1.4);
            body += palette(sh[3] + 0.18) * splat3(rim * 0.30);
            col = s.mix3(col, body, m);
        }

        col = splat3(1.0) - s.exp3(-col * splat3(1.25));
        col += splat3((s.hash(frag_xy) - 0.5) * 0.008);
        const out = @max(col, splat3(0.0));
        out_color.* = vec4(out[0], out[1], out[2], 1.0);
    }
};

comptime {
    if (is_shader) @export(&shader.fragment, .{ .name = "main" });
}
