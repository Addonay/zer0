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
    pub inline fn clamp(x: f32, lo: f32, hi: f32) f32 {
        return @min(@max(x, lo), hi);
    }
    pub inline fn mix(a: f32, b: f32, t: f32) f32 {
        return a + (b - a) * t;
    }
    pub inline fn mix2(a: Vec2, b: Vec2, t: f32) Vec2 {
        return a + (b - a) * splat2(t);
    }
    pub inline fn mix3(a: Vec3, b: Vec3, t: f32) Vec3 {
        return a + (b - a) * splat3(t);
    }
    pub inline fn step(edge: f32, x: f32) f32 {
        return if (x < edge) 0.0 else 1.0;
    }
    pub inline fn smoothstep(e0: f32, e1: f32, x: f32) f32 {
        const t = clamp((x - e0) / (e1 - e0), 0.0, 1.0);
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
    pub fn atan2(y: f32, x: f32) f32 {
        const ax = @abs(x);
        const ay = @abs(y);
        if (ax == 0.0 and ay == 0.0) return 0.0;
        const base = if (ax >= ay) atanUnit(ay / ax) else (pi * 0.5) - atanUnit(ax / ay);
        const q = if (x < 0.0) pi - base else base;
        return if (y < 0.0) -q else q;
    }
    fn atanUnit(z_: f32) f32 {
        // Minimax polynomial for atan(z) on [0, 1], max error < 2e-7 rad.
        const z2 = z_ * z_;
        return z_ * (0.99999933 + z2 * (-0.33329856 + z2 * (0.19946536 + z2 * (-0.13908534 + z2 * (0.09642004 + z2 * (-0.05590989 + z2 * (0.02186123 - 0.00405406 * z2)))))));
    }
    pub fn hash(p_in: Vec2) f32 {
        var p = fract(p_in * vec2(123.34, 456.21));
        p += splat2(dot2(p, p + splat2(45.32)));
        return fract(p[0] * p[1]);
    }
    pub fn noise(p: Vec2) f32 {
        const i = @floor(p);
        var f = fract(p);
        f = f * f * (splat2(3.0) - splat2(2.0) * f);
        const a = hash(i);
        const b = hash(i + vec2(1.0, 0.0));
        const cc = hash(i + vec2(0.0, 1.0));
        const d = hash(i + vec2(1.0, 1.0));
        return mix(mix(a, b, f[0]), mix(cc, d, f[0]), f[1]);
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
    var demo = Morph{};
    try z.surface.run(init.gpa, init.io, .{
        .title = "zer0  /  Solstice to Nocturne",
        .frame_limit = if (smoke) 3 else null,
    }, &demo);
}

/// One shared disc and one shared panel morph between a warm daylight view
/// and a cool night view. The progress spring is retargeted mid-flight, so
/// the transition reverses without losing momentum.
const Morph = struct {
    pub const fragment align(4) = @embedFile("scene.spv").*;
    pub const Uniforms = extern struct {
        box: [4]f32,
        state: [4]f32,
        ptr: [4]f32,
    };

    viewport: z.Rect = .{ .origin = .{ .x = 0, .y = 0 }, .size = .{ .width = 1, .height = 1 } },
    pointer: ?z.Point = null,
    progress: z.surface.Spring = .{},
    hover: z.surface.Spring = .{},
    press: z.surface.Spring = .{},
    px: z.surface.Spring = .{},
    py: z.surface.Spring = .{},

    fn panel(self: *const Morph) z.Rect {
        const w = @max(1, self.viewport.size.width);
        const h = @max(1, self.viewport.size.height);
        const m = @min(w, h);
        const t: f32 = @floatCast(self.progress.value);
        const ca = z.Point{ .x = 0.5 * w - 0.08 * m, .y = 0.5 * h + 0.14 * m };
        const cb = z.Point{ .x = 0.5 * w + 0.24 * m, .y = 0.5 * h + 0.02 * m };
        const ha = z.Point{ .x = 0.24 * m, .y = 0.105 * m };
        const hb = z.Point{ .x = 0.105 * m, .y = 0.22 * m };
        const c = z.Point{ .x = ca.x + (cb.x - ca.x) * t, .y = ca.y + (cb.y - ca.y) * t };
        const half = z.Point{ .x = ha.x + (hb.x - ha.x) * t, .y = ha.y + (hb.y - ha.y) * t };
        return .{
            .origin = .{ .x = c.x - half.x, .y = c.y - half.y },
            .size = .{ .width = half.x * 2, .height = half.y * 2 },
        };
    }

    fn aim(self: *Morph) void {
        self.hover.target = if (self.pointer) |p| blk: {
            const box = self.panel().outset(.{ .top = 24, .right = 24, .bottom = 24, .left = 24 });
            break :blk if (box.contains(p)) 1 else 0;
        } else 0;
        if (self.pointer) |p| {
            if (self.viewport.normalized(p)) |n| {
                self.px.target = n.x;
                self.py.target = n.y;
            }
        } else {
            self.px.target = 0;
            self.py.target = 0;
        }
    }

    pub fn event(self: *Morph, input: z.surface.Event) !void {
        switch (input) {
            .resize => |size| {
                self.viewport = z.Rect.fromSize(size);
                self.aim();
            },
            .pointer => |pos| {
                self.pointer = pos;
                self.aim();
            },
            .press => {
                self.progress.target = 1 - self.progress.target;
                self.press.value = 1;
                self.press.velocity = 0;
                self.press.target = 0;
            },
            .space => self.progress.target = 1 - self.progress.target,
        }
    }

    pub fn advance(self: *Morph, dt: f64) bool {
        self.aim();
        const ap = self.progress.advance(dt);
        const ah = self.hover.advance(dt);
        const ar = self.press.advance(dt);
        const ax = self.px.advance(dt);
        const ay = self.py.advance(dt);
        return ap or ah or ar or ax or ay;
    }

    pub fn uniforms(self: *const Morph, scale: z.Point) Uniforms {
        const box = self.viewport.pixels(scale);
        const ptr = self.pointer orelse z.Point{ .x = -1000, .y = -1000 };
        return .{
            .box = .{ box.origin.x, box.origin.y, @max(1, box.size.width), @max(1, box.size.height) },
            .state = .{ @floatCast(self.progress.value), @floatCast(self.hover.value), @floatCast(self.press.value), 0 },
            .ptr = .{ ptr.x * scale.x, ptr.y * scale.y, @floatCast(self.px.value), @floatCast(self.py.value) },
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
        state: Vec4, // progress, hover, press, unused
        ptr: Vec4, // pointer xy (physical), parallax xy
    };

    const frame = @extern(*addrspace(.uniform) const Frame, .{
        .name = "frame",
        .decoration = .{ .descriptor = .{ .set = 0, .binding = 0 } },
    });

    const out_color = @extern(*addrspace(.output) Vec4, .{
        .name = "outColor",
        .decoration = .{ .location = 0 },
    });

    fn segment(p: Vec2, a: Vec2, b: Vec2) f32 {
        const pa = p - a;
        const ba = b - a;
        const h = s.clamp(s.dot2(pa, ba) / s.dot2(ba, ba), 0.0, 1.0);
        return s.length2(pa - ba * splat2(h));
    }

    fn fragment() callconv(.{ .spirv_fragment = .{} }) void {
        const frag_xy = s.xy(std.spirv.frag_coord);
        const res = @max(s.zw(frame.box), splat2(1.0));
        const p = frag_xy - s.xy(frame.box);
        const m = @min(res[0], res[1]);
        var q = (p - splat2(0.5) * res) / splat2(m);
        q += s.zw(frame.ptr) * splat2(0.016);

        const t = s.clamp(frame.state[0], 0.0, 1.0);
        const press = frame.state[2];

        // ---- two full views -------------------------------------------------
        const sun_a = vec2(-0.22, -0.16);
        const moon_b = vec2(0.30, -0.33);

        var day = s.mix3(vec3(0.995, 0.945, 0.855), vec3(1.00, 0.715, 0.470), s.smoothstep(-0.55, 0.55, q[1]));
        day += vec3(1.0, 0.52, 0.14) * splat3(0.55 * @exp(-3.4 * s.length2(q - sun_a)));
        day += splat3((s.noise(q * splat2(90.0)) - 0.5) * 0.020);
        const h1 = 0.245 + 0.055 * @sin(q[0] * 3.4 + 0.8) + 0.018 * @sin(q[0] * 9.0);
        day = s.mix3(day, vec3(0.92, 0.42, 0.30), s.smoothstep(h1 - 0.004, h1 + 0.004, q[1]));
        const h2 = 0.365 + 0.050 * @sin(q[0] * 5.1 - 1.6);
        day = s.mix3(day, vec3(0.60, 0.17, 0.23), s.smoothstep(h2 - 0.004, h2 + 0.004, q[1]));
        day = s.mix3(day, vec3(0.34, 0.15, 0.13), 1.0 - s.smoothstep(0.0015, 0.0035, @abs(q[1] + 0.365)));
        day = s.mix3(day, vec3(0.34, 0.15, 0.13), @exp(-@abs(q[0] - 0.415) * 420.0) * s.step(-0.365, q[1]) * s.step(q[1], 0.20) * 0.8);

        var night = s.mix3(vec3(0.008, 0.010, 0.040), vec3(0.030, 0.018, 0.085), s.smoothstep(-0.6, 0.6, q[1]));
        night += vec3(0.16, 0.10, 0.52) * splat3(0.55 * @exp(-2.6 * s.length2(q - moon_b)));
        const sg = q * splat2(24.0);
        const sid = @floor(sg);
        const sf = s.fract(sg) - splat2(0.5);
        const sh = s.hash(sid);
        const star = s.step(0.90, sh) * @exp(-70.0 * s.dot2(sf, sf)) * (0.45 + 0.55 * s.hash(sid + splat2(7.1)));
        night += vec3(0.75, 0.85, 1.0) * splat3(star * 1.5);
        night += vec3(0.50, 0.65, 1.0) * splat3(0.10 * @exp(-300.0 * segment(q, vec2(-0.30, 0.10), vec2(-0.10, -0.10))));
        night += vec3(0.50, 0.65, 1.0) * splat3(0.08 * @exp(-300.0 * segment(q, vec2(-0.10, -0.10), vec2(0.02, 0.16))));
        night += vec3(0.40, 0.55, 0.90) * splat3(0.16 * @exp(-@abs(q[0] + 0.375) * 400.0) * s.smoothstep(-0.42, 0.42, q[1]));

        var col = s.mix3(day, night, s.smoothstep(0.15, 0.85, t));

        // ---- shared panel ---------------------------------------------------
        const pc_a = vec2(-0.08, 0.14);
        const ph_a = vec2(0.24, 0.105);
        const pc_b = vec2(0.24, 0.02);
        const ph_b = vec2(0.105, 0.22);
        const pc = s.mix2(pc_a, pc_b, t);
        const ph = s.mix2(ph_a, ph_b, t) * splat2(1.0 + 0.018 * press);
        const pr = s.mix(0.045, 0.065, t);
        const pd = s.sdRoundBox(q - pc, ph, pr);
        const pm = 1.0 - s.smoothstep(-0.0025, 0.0025, pd);

        col *= splat3(1.0 - 0.12 * @exp(-@max(0.0, pd) / 0.035) * (1.0 - t));

        var fill = s.mix3(vec3(0.995, 0.955, 0.900), vec3(0.075, 0.065, 0.155), t);
        fill *= splat3(0.94 + 0.12 * (1.0 - s.smoothstep(-ph[1], ph[1], q[1] - pc[1])));
        col = s.mix3(col, fill, pm);

        const rim_col = s.mix3(vec3(1.0, 0.88, 0.66), vec3(0.52, 0.72, 1.0), t);
        col += rim_col * splat3(@exp(-@abs(pd) * 220.0) * 0.35);
        col += rim_col * splat3(frame.state[1] * 0.10 * @exp(-@max(0.0, pd) / 0.05));

        // Panel content: horizontal rows in daylight, a vertical stack at night.
        const pl = q - pc;
        var day_ink: f32 = 0.0;
        for (0..3) |i| {
            const fi: f32 = @floatFromInt(i);
            const bp = pl - vec2(-ph[0] * 0.58, ph[1] * 0.38 - fi * ph[1] * 0.34);
            const bd = s.sdRoundBox(bp, vec2(ph[0] * 0.26, ph[1] * 0.045), ph[1] * 0.045);
            day_ink = @max(day_ink, 1.0 - s.smoothstep(-0.0015, 0.0015, bd));
        }
        const chip = 1.0 - s.smoothstep(ph[0] * 0.075 - 0.0015, ph[0] * 0.075 + 0.0015, s.length2(pl - vec2(ph[0] * 0.55, -ph[1] * 0.35)));
        day_ink = @max(day_ink, chip);

        var night_ink: f32 = 0.0;
        for (0..4) |i| {
            const fi: f32 = @floatFromInt(i);
            const bp = pl - vec2(0.0, -ph[1] * 0.55 + fi * ph[1] * 0.30);
            const bd = s.sdRoundBox(bp, vec2(ph[0] * 0.45 - fi * ph[0] * 0.07, 0.006), 0.006);
            night_ink = @max(night_ink, 1.0 - s.smoothstep(-0.0015, 0.0015, bd));
        }
        night_ink = @max(night_ink, 1.0 - s.smoothstep(ph[0] * 0.09 - 0.0015, ph[0] * 0.09 + 0.0015, s.length2(pl - vec2(0.0, -ph[1] * 0.70))));

        col = s.mix3(col, vec3(0.36, 0.16, 0.13), day_ink * pm * (1.0 - s.smoothstep(0.0, 0.45, t)));
        col = s.mix3(col, vec3(0.62, 0.78, 1.0), night_ink * pm * s.smoothstep(0.55, 1.0, t));

        // ---- shared disc ----------------------------------------------------
        const dc = s.mix2(sun_a, moon_b, t);
        const dr = s.mix(0.155, 0.065, t) * (1.0 + 0.04 * press);
        const dd = s.length2(q - dc);
        const disc_col = s.mix3(vec3(1.0, 0.74, 0.28), vec3(0.84, 0.91, 1.0), t);

        const ang = s.atan2(q[1] - dc[1], q[0] - dc[0]);
        const rays = s.pow(@max(0.0, @cos(ang * 10.0)), 12.0) * @exp(-2.6 * dd) * (1.0 - t);
        col += vec3(1.0, 0.55, 0.20) * splat3(rays * 0.25);
        col += disc_col * splat3(0.22 * @exp(-3.0 * @max(0.0, dd - dr)));

        var dm = 1.0 - s.smoothstep(dr - 0.0025, dr + 0.0025, dd);
        var surf = s.mix3(vec3(1.0, 0.83, 0.42), vec3(0.90, 0.94, 1.0), t);
        surf *= splat3(1.10 - 0.50 * s.smoothstep(0.0, dr, dd));
        const cut = dc + vec2(dr * 0.55, -dr * 0.35);
        const cd = s.length2(q - cut);
        const crescent = (1.0 - s.smoothstep(dr * 0.80 - 0.002, dr * 0.80 + 0.002, cd)) * t;
        dm *= 1.0 - crescent * 0.92;
        col = s.mix3(col, surf, dm);
        col += disc_col * splat3(@exp(-@abs(dd - dr) * 260.0) * 0.25);

        // ---- finish ---------------------------------------------------------
        col *= splat3(1.0 - 0.16 * s.dot2(q, q) * (0.5 + 0.5 * t));
        col += splat3((s.hash(frag_xy) - 0.5) * 0.012);
        const out = @max(col, splat3(0.0));
        out_color.* = vec4(out[0], out[1], out[2], 1.0);
    }
};

comptime {
    if (is_shader) @export(&shader.fragment, .{ .name = "main" });
}
