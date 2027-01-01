//! A postcard of a day that turns into a night. Nothing is swapped: one disc
//! is the sun and the moon, and one panel serves both.
const fx = @import("effects.zig");

const Vec2 = fx.Vec2;
const Vec3 = fx.Vec3;
const vec2 = fx.vec2;
const vec3 = fx.vec3;
const splat2 = fx.splat2;
const splat3 = fx.splat3;

pub const Uniforms = extern struct {
    /// Where the pointer is in the window, from -1 to 1.
    pointer_x: f32,
    pointer_y: f32,
    /// 0 is day and 1 is night.
    night: f32,
    /// 1 while the pointer is over the panel.
    near: f32,
    /// 1 at the moment of a press.
    press: f32,
    _a: f32 = 0,
    _b: f32 = 0,
    _c: f32 = 0,
};

const in = fx.uniforms(Uniforms);

/// Places are shares of the smaller side of the window, from its middle.
pub const Box = struct {
    middle: Vec2,
    half: Vec2,

    /// The panel, flat by day and tall by night.
    pub fn panel(night: f32) Box {
        return .{
            .middle = fx.mix2(vec2(-0.08, 0.14), vec2(0.24, 0.02), night),
            .half = fx.mix2(vec2(0.24, 0.105), vec2(0.105, 0.22), night),
        };
    }
};

const sun = vec2(-0.22, -0.16);
const moon = vec2(0.30, -0.33);

fn fragment() callconv(.{ .spirv_fragment = .{} }) void {
    const t = fx.clamp(in.night, 0, 1);
    const size = fx.size();
    var q = (fx.point() - splat2(0.5) * size) / splat2(@min(size[0], size[1]));
    q += vec2(in.pointer_x, in.pointer_y) * splat2(0.016);

    var color = fx.mix3(dayView(q), nightView(q), fx.smoothstep(0.15, 0.85, t));
    color = panel(color, q, t, in.near, in.press);
    color = disc(color, q, t, in.press);
    color *= splat3(1 - 0.16 * fx.dot2(q, q) * (0.5 + 0.5 * t));
    fx.write(color + splat3((fx.hash(fx.pixel()) - 0.5) * 0.012));
}

// ---- the two views ----

/// A warm sky over two hills, and the sea behind a mast.
fn dayView(q: Vec2) Vec3 {
    const wood = vec3(0.34, 0.15, 0.13);
    const top = vec3(0.995, 0.945, 0.855);
    var out = fx.mix3(top, vec3(1.00, 0.715, 0.470), fx.smoothstep(-0.55, 0.55, q[1]));
    out += vec3(1.0, 0.52, 0.14) * splat3(0.55 * @exp(-3.4 * fx.length2(q - sun)));
    out += splat3((fx.noise(q * splat2(90)) - 0.5) * 0.020);

    const far = 0.245 + 0.055 * @sin(q[0] * 3.4 + 0.8) + 0.018 * @sin(q[0] * 9);
    out = fx.mix3(out, vec3(0.92, 0.42, 0.30), below(far, q[1]));
    const near = 0.365 + 0.050 * @sin(q[0] * 5.1 - 1.6);
    out = fx.mix3(out, vec3(0.60, 0.17, 0.23), below(near, q[1]));

    const line = 1 - fx.smoothstep(0.0015, 0.0035, @abs(q[1] + 0.365));
    out = fx.mix3(out, wood, line);
    const mast = @exp(-@abs(q[0] - 0.415) * 420);
    const reach = fx.step(-0.365, q[1]) * fx.step(q[1], 0.20);
    return fx.mix3(out, wood, mast * reach * 0.8);
}

fn below(edge: f32, y: f32) f32 {
    return fx.smoothstep(edge - 0.004, edge + 0.004, y);
}

/// Stars, a few lines between them and a glow around the moon.
fn nightView(q: Vec2) Vec3 {
    const top = vec3(0.008, 0.010, 0.040);
    const bottom = vec3(0.030, 0.018, 0.085);
    var out = fx.mix3(top, bottom, fx.smoothstep(-0.6, 0.6, q[1]));
    out += vec3(0.16, 0.10, 0.52) * splat3(0.55 * @exp(-2.6 * fx.length2(q - moon)));

    const grid = q * splat2(24);
    const cell = @floor(grid);
    const from = fx.fract(grid) - splat2(0.5);
    const there = fx.step(0.90, fx.hash(cell));
    const bright = 0.45 + 0.55 * fx.hash(cell + splat2(7.1));
    const star = there * bright * @exp(-70 * fx.dot2(from, from));
    out += vec3(0.75, 0.85, 1.0) * splat3(star * 1.5);

    const turn = vec2(-0.10, -0.10);
    const first = @exp(-300 * segment(q, vec2(-0.30, 0.10), turn));
    const second = @exp(-300 * segment(q, turn, vec2(0.02, 0.16)));
    out += vec3(0.50, 0.65, 1.0) * splat3(0.10 * first + 0.08 * second);
    const beam = @exp(-@abs(q[0] + 0.375) * 400) * fx.smoothstep(-0.42, 0.42, q[1]);
    return out + vec3(0.40, 0.55, 0.90) * splat3(0.16 * beam);
}

/// How far a point is from the line between `a` and `b`.
fn segment(p: Vec2, a: Vec2, b: Vec2) f32 {
    const along = b - a;
    const share = fx.dot2(p - a, along) / fx.dot2(along, along);
    return fx.length2(p - a - along * splat2(fx.clamp(share, 0, 1)));
}

// ---- what both views have ----

fn panel(behind: Vec3, q: Vec2, t: f32, near: f32, press: f32) Vec3 {
    const box: Box = .panel(t);
    const p = q - box.middle;
    const half = box.half * splat2(1 + 0.018 * press);
    const edge = fx.roundBox(p, half, fx.mix(0.045, 0.065, t));
    const inside = 1 - fx.smoothstep(-0.0025, 0.0025, edge);
    const outside = @max(0, edge);

    const shadow = 0.12 * @exp(-outside / 0.035) * (1 - t);
    var out = behind * splat3(1 - shadow);
    var fill = fx.mix3(vec3(0.995, 0.955, 0.900), vec3(0.075, 0.065, 0.155), t);
    fill *= splat3(1.06 - 0.12 * fx.smoothstep(-half[1], half[1], p[1]));
    out = fx.mix3(out, fill, inside);

    const rim = fx.mix3(vec3(1.0, 0.88, 0.66), vec3(0.52, 0.72, 1.0), t);
    const glow = near * 0.10 * @exp(-outside / 0.05);
    out += rim * splat3(@exp(-@abs(edge) * 220) * 0.35 + glow);

    const by_day = rows(p, half) * inside * (1 - fx.smoothstep(0, 0.45, t));
    out = fx.mix3(out, vec3(0.36, 0.16, 0.13), by_day);
    const by_night = stack(p, half) * inside * fx.smoothstep(0.55, 1, t);
    return fx.mix3(out, vec3(0.62, 0.78, 1.0), by_night);
}

/// What the panel says by day: three lines and a round button.
fn rows(p: Vec2, half: Vec2) f32 {
    const line = half * vec2(0.26, 0.045);
    var ink = dot(p - half * vec2(0.55, -0.35), half[0] * 0.075);
    for (0..3) |i| {
        const down = 0.38 - 0.34 * @as(f32, @floatFromInt(i));
        ink = @max(ink, bar(p - half * vec2(-0.58, down), line));
    }
    return ink;
}

/// What it says by night: a dot over four lines that get shorter.
fn stack(p: Vec2, half: Vec2) f32 {
    var ink = dot(p - half * vec2(0, -0.70), half[0] * 0.09);
    for (0..4) |i| {
        const n: f32 = @floatFromInt(i);
        const line = vec2(half[0] * (0.45 - 0.07 * n), 0.006);
        ink = @max(ink, bar(p - half * vec2(0, 0.30 * n - 0.55), line));
    }
    return ink;
}

fn bar(p: Vec2, half: Vec2) f32 {
    return 1 - fx.smoothstep(-0.0015, 0.0015, fx.roundBox(p, half, half[1]));
}

fn dot(p: Vec2, radius: f32) f32 {
    return 1 - fx.smoothstep(radius - 0.0015, radius + 0.0015, fx.length2(p));
}

/// The sun, which gets smaller and loses a piece until it is the moon.
fn disc(behind: Vec3, q: Vec2, t: f32, press: f32) Vec3 {
    const middle = fx.mix2(sun, moon, t);
    const from = q - middle;
    const far = fx.length2(from);
    const radius = fx.mix(0.155, 0.065, t) * (1 + 0.04 * press);
    const light = fx.mix3(vec3(1.0, 0.74, 0.28), vec3(0.84, 0.91, 1.0), t);

    const turn = fx.atan2(from[1], from[0]);
    const rays = fx.pow(@max(0, @cos(turn * 10)), 12) * @exp(-2.6 * far) * (1 - t);
    var out = behind + vec3(1.0, 0.55, 0.20) * splat3(rays * 0.25);
    out += light * splat3(0.22 * @exp(-3 * @max(0, far - radius)));

    var face = fx.mix3(vec3(1.0, 0.83, 0.42), vec3(0.90, 0.94, 1.0), t);
    face *= splat3(1.10 - 0.50 * fx.smoothstep(0, radius, far));
    const bite = fx.length2(from - vec2(radius * 0.55, -radius * 0.35));
    const gone = 1 - fx.smoothstep(radius * 0.80 - 0.002, radius * 0.80 + 0.002, bite);
    const inside = 1 - fx.smoothstep(radius - 0.0025, radius + 0.0025, far);
    out = fx.mix3(out, face, inside * (1 - gone * t * 0.92));
    return out + light * splat3(@exp(-@abs(far - radius) * 260) * 0.25);
}

comptime {
    if (@import("builtin").target.cpu.arch == .spirv32) {
        @export(&fragment, .{ .name = "main" });
    }
}
