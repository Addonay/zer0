//! Twelve glowing shapes over a dark ground. Where they are comes from the
//! springs in `animations.zig`.
const fx = @import("effects.zig");

const Vec2 = fx.Vec2;
const Vec3 = fx.Vec3;
const vec2 = fx.vec2;
const vec3 = fx.vec3;
const splat2 = fx.splat2;
const splat3 = fx.splat3;

pub const count = 12;

/// Places are shares of the width and height.
pub const Uniforms = extern struct {
    /// Far outside when there is none.
    pointer_x: f32,
    pointer_y: f32,
    /// 1 while the shapes stand in a ring.
    ring: f32,
    _: f32 = 0,
    shapes: [count]Shape,
};

const in = fx.uniforms(Uniforms);

pub const Shape = extern struct {
    x: f32,
    y: f32,
    /// 1 is its usual size.
    scale: f32,
    hue: f32,
    /// What follows it, a little late.
    follower_x: f32,
    follower_y: f32,
    _a: f32 = 0,
    _b: f32 = 0,

    fn at(shape: Shape) Vec2 {
        return vec2(shape.x, shape.y) * fx.size();
    }

    fn trail(shape: Shape) Vec2 {
        return vec2(shape.follower_x, shape.follower_y) * fx.size();
    }

    fn side(shape: Shape) f32 {
        const size = fx.size();
        return @max(2, @max(24, @min(size[0], size[1]) * 0.105) * shape.scale);
    }
};

fn fragment() callconv(.{ .spirv_fragment = .{} }) void {
    const p = fx.point();
    const size = fx.size();
    const smaller = @min(size[0], size[1]);
    var color = ground(p, size);

    for (0..count) |i| {
        const shape = in.shapes[i];
        const side = shape.side() * 1.45;
        const late = fx.length2(shape.at() - shape.trail()) / smaller;
        const far = @max(0, fx.length2(p - shape.trail()) - side * 0.5);
        const trail = @exp(-far / (side * 0.55)) * fx.clamp(late * 5, 0, 0.5);
        color += palette(shape.hue) * splat3(trail * 0.55);
    }
    for (0..count) |i| {
        const shape = in.shapes[i];
        const glow = @exp(-@max(0, distance(shape, p)) / (shape.side() * 0.42));
        color += palette(shape.hue) * splat3(glow * 0.20);
    }
    for (0..count) |i| color = body(color, in.shapes[i], p);

    color = splat3(1) - fx.exp3(-color * splat3(1.25));
    fx.write(color + splat3((fx.hash(fx.pixel()) - 0.5) * 0.008));
}

fn palette(t: f32) Vec3 {
    return fx.pow3(fx.palette(t), 1.15);
}

fn distance(shape: Shape, p: Vec2) f32 {
    const side = shape.side();
    return fx.roundBox(p - shape.at(), splat2(side * 0.5), side * 0.30);
}

/// Lighter above than below, with a shine in the middle and along the edge.
fn body(behind: Vec3, shape: Shape, p: Vec2) Vec3 {
    const side = shape.side();
    const from = p - shape.at();
    const edge = distance(shape, p);
    const down = fx.smoothstep(-side * 0.5, side * 0.5, from[1]);
    const dark = palette(shape.hue - 0.10) * splat3(0.55);
    var out = fx.mix3(palette(shape.hue + 0.07), dark, down);
    out *= splat3(0.85 + 0.35 * (1 - down));
    out += splat3(0.16 * @exp(-18 * fx.dot2(from, from) / (side * side)));
    out += palette(shape.hue + 0.18) * splat3(0.30 * @exp(-@abs(edge) / 1.4));
    return fx.mix3(behind, out, 1 - fx.smoothstep(-1, 1, edge));
}

fn ground(p: Vec2, size: Vec2) Vec3 {
    const unit = splat2(@min(size[0], size[1]));
    const q = (p - splat2(0.5) * size) / unit;
    const top = vec3(0.020, 0.024, 0.055);
    const bottom = vec3(0.045, 0.030, 0.085);
    var out = fx.mix3(top, bottom, fx.smoothstep(-0.7, 0.6, q[1]));

    if (in.pointer_x > -1) {
        const pointer = (vec2(in.pointer_x, in.pointer_y) - splat2(0.5)) * size / unit;
        const near = @exp(-2.6 * fx.length2(q - pointer));
        out += vec3(0.35, 0.20, 0.75) * splat3(0.30 * near);
    }
    const teal = @exp(-2.2 * fx.length2(q - vec2(-0.30, 0.25)));
    out += vec3(0.05, 0.28, 0.42) * splat3(0.18 * teal);
    const pink = @exp(-2.8 * fx.length2(q - vec2(0.32, -0.22)));
    out += vec3(0.45, 0.08, 0.34) * splat3(0.16 * pink);

    const r = fx.length2(q);
    const rings = (0.5 + 0.5 * @sin(r * 78)) * in.ring * @exp(-2.2 * r);
    out += vec3(0.50, 0.65, 1.0) * splat3(0.035 * rings);

    const cell = fx.fract(p / (unit * splat2(0.034))) - splat2(0.5);
    const dot = 1 - fx.smoothstep(0, 0.14, fx.length2(cell));
    out += vec3(0.55, 0.65, 1.0) * splat3(0.045 * dot);
    return @max(out * splat3(1 - 0.28 * fx.dot2(q, q)), splat3(0));
}

comptime {
    if (@import("builtin").target.cpu.arch == .spirv32) {
        @export(&fragment, .{ .name = "main" });
    }
}
