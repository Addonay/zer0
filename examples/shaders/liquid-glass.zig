//! A pane of smoked glass with a round edge: it bends, blurs and tints the
//! picture behind it, splits light where it is steep, and has a lit rim.
const fx = @import("effects.zig");

const Vec2 = fx.Vec2;
const Vec3 = fx.Vec3;
const vec2 = fx.vec2;
const vec3 = fx.vec3;
const splat2 = fx.splat2;
const splat3 = fx.splat3;

pub const Uniforms = extern struct {
    /// Where the pane is in the window, and how big the window is.
    left: f32,
    top: f32,
    window_width: f32,
    window_height: f32,
    /// In the window too.
    pointer_x: f32,
    pointer_y: f32,
    /// From 0, clear, to 1.
    frost: f32,
    /// From 1 to 0 after a click.
    pulse: f32,
    /// Of the corners, in pixels.
    radius: f32,
    /// How wide the round edge is, in pixels.
    bevel: f32,
    /// How far the edge moves what is behind it, in pixels.
    bend: f32,
    /// How dark the glass is, from 0 to 1.
    smoke: f32,
};

const in = fx.uniforms(Uniforms);
const Behind = fx.Texture(0);

fn fragment() callconv(.{ .spirv_fragment = .{} }) void {
    const half = fx.size() * splat2(0.5);
    const p = fx.point() - half;
    const far = fx.roundBox(p, half, in.radius);
    const depth = @max(-far, 0);
    const out = normal(p, half);

    // From 1 at the rim to 0 where the glass is flat.
    const slope = fx.clamp(1 - depth / in.bevel, 0, 1);
    const steep = fx.pow(slope, 2.8);
    const moved = in.bend * (0.88 + 0.32 * in.pulse) * fx.smoothstep(0, 1, slope);
    const from = fx.point() + vec2(in.left, in.top) - out * splat2(moved);

    const seen = through(from, out, steep);
    const bright = fx.smoothstep(0.08, 0.62, luma(seen)) * steep;
    const turn = fx.smoothstep(-0.6, 0.6, out[0] - out[1] * 0.5);
    const prism = fx.mix3(vec3(0.28, 0.5, 1), vec3(1, 0.78, 0.4), turn);
    var color = smoked(seen) + prism * splat3(0.54 * bright);
    color += shine(out, depth, luma(seen));
    fx.writeOver(color, 1 - fx.smoothstep(-0.8, 0.8, far));
}

/// Which way is out of the pane from here.
fn normal(p: Vec2, half: Vec2) Vec2 {
    const side = vec2(if (p[0] < 0) -1 else 1, if (p[1] < 0) -1 else 1);
    const q = @abs(p) - half + splat2(in.radius);
    if (q[0] > 0 and q[1] > 0) return side * q / splat2(@max(fx.length2(q), 0.0001));
    return if (q[0] > q[1]) vec2(side[0], 0) else vec2(0, side[1]);
}

/// What is behind the glass, blurred. At the steep edge red and blue come from
/// beside it.
fn through(at: Vec2, out: Vec2, steep: f32) Vec3 {
    const blur = (4.5 + 8.5 * in.frost) * (1 - 0.6 * steep);
    const near = splat2(blur * 0.48);
    var sum = behind(at) * splat3(0.24);
    for ([_]Vec2{ vec2(1, 1), vec2(-1, 1), vec2(1, -1), vec2(-1, -1) }) |way| {
        sum += behind(at + way * near) * splat3(0.11);
    }
    for ([_]Vec2{ vec2(1, 0), vec2(-1, 0), vec2(0, 1), vec2(0, -1) }) |way| {
        sum += behind(at + way * splat2(blur)) * splat3(0.08);
    }
    const apart = out * splat2(5.5 * steep * (1.2 - 0.45 * in.frost));
    const split = vec3(behind(at - apart)[0], sum[1], behind(at + apart)[2]);
    return fx.mix3(sum, split, steep * 0.84);
}

/// The picture behind at a place in the window, as a colour.
fn behind(at: Vec2) Vec3 {
    const seen = Behind.at(at / vec2(in.window_width, in.window_height));
    return fx.pow3(vec3(seen[0], seen[1], seen[2]), 1.0 / 2.2);
}

fn luma(color: Vec3) f32 {
    return color[0] * 0.299 + color[1] * 0.587 + color[2] * 0.114;
}

/// Dark glass, which bright light still comes through.
fn smoked(seen: Vec3) Vec3 {
    const open = 1 - in.smoke * (0.88 - 0.36 * fx.smoothstep(0.14, 0.84, luma(seen)));
    const tint = vec3(0.95, 0.97, 1.02);
    const clear = fx.mix3(vec3(0.022, 0.024, 0.029), seen * tint, open);
    const milky = vec3(0.12, 0.13, 0.16) + seen * splat3(0.54);
    return fx.mix3(clear, milky, in.frost * 0.24);
}

/// The rim, lit from above, a little from below, and from the pointer.
fn shine(out: Vec2, depth: f32, bright: f32) Vec3 {
    const pointer = vec2(in.pointer_x - in.left, in.pointer_y - in.top) - fx.point();
    const away = @max(fx.length2(pointer), 1);
    const key = @max(fx.dot2(out, vec2(-0.62, -0.78)), 0);
    const fill = @max(fx.dot2(out, vec2(0.58, 0.81)), 0);
    const beside = @max(fx.dot2(out, pointer / splat2(away)), 0) * @exp(-away / 220);

    const rim = 0.14 + 0.56 * fx.pow(key, 1.7) + 0.34 * fill * fill +
        0.38 * beside + 0.36 * bright;
    const warm = fx.mix3(vec3(0.84, 0.9, 1), vec3(1, 0.98, 0.94), key);
    const lip = @exp(-@abs(depth - 2.3) / 1.8) * (0.06 + 0.14 * bright);
    const broad = @exp(-depth / 8.5) * (0.018 + 0.075 * key + 0.045 * fill);
    return warm * splat3(rim * @exp(-depth / 0.9)) +
        vec3(0.9, 0.94, 1) * splat3(lip + broad + 0.036 * @exp(-away / 120));
}

comptime {
    if (@import("builtin").target.cpu.arch == .spirv32) {
        @export(&fragment, .{ .name = "main" });
    }
}
