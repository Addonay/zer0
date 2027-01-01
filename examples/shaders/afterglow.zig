//! A postcard of mountains at sunset, with foil that catches the light. All of
//! it is arithmetic: there is no picture.
const fx = @import("effects.zig");

const Vec2 = fx.Vec2;
const Vec3 = fx.Vec3;
const vec2 = fx.vec2;
const vec3 = fx.vec3;
const splat2 = fx.splat2;
const splat3 = fx.splat3;

pub const Uniforms = extern struct {
    /// Where the pointer is on the card, from -1 to 1.
    tilt_x: f32,
    tilt_y: f32,
    /// From 0 to 1, how much closer the card has come.
    zoom: f32,
    _: f32 = 0,
};

const in = fx.uniforms(Uniforms);

/// How large the card is in a window of this size.
pub fn cardSize(window: Vec2) Vec2 {
    const height = @min(window[1] * 0.76, window[0] * 1.1, 510);
    return .{ height * 5 / 7, height };
}

fn fragment() callconv(.{ .spirv_fragment = .{} }) void {
    const tilt = vec2(in.tilt_x, in.tilt_y);
    const card = cardSize(fx.size());
    // From here on the card is one high, with 0 in its middle.
    const half = card * splat2(0.5 / card[1]);
    const soft = 1 / card[1];
    var p = (fx.point() - fx.size() * splat2(0.5)) / splat2(card[1]);

    const glow = @exp(-2.5 * fx.dot2(p, p));
    var behind = vec3(0.055, 0.058, 0.085) + vec3(0.055, 0.06, 0.11) * splat3(glow);

    // The side the pointer is on comes nearer.
    p /= splat2((1 + 0.14 * fx.dot2(p, tilt)) * (1 + 0.065 * in.zoom));
    const edge = fx.roundBox(p, half, 0.044);
    const shadow = @max(0, fx.roundBox(p - vec2(0.01, 0.035), half, 0.044));
    behind *= splat3(1 - 0.64 * @exp(-12 * shadow));

    var ink = sky(p + splat2(0.5), tilt, soft);
    ink = mountains(ink, p + splat2(0.5), tilt, soft);
    ink += foil(p, tilt);
    const frame = 1 - fx.smoothstep(0, soft * 1.4, @abs(edge + 0.017));
    ink = fx.mix3(ink, vec3(0.97, 0.84, 0.66), 0.65 * frame);
    ink += splat3(0.024 * (fx.hash(fx.pixel()) - 0.5));
    fx.write(fx.mix3(ink, behind, fx.smoothstep(-soft, soft, edge)));
}

fn sky(uv: Vec2, tilt: Vec2, soft: f32) Vec3 {
    const dusk = vec3(0.11, 0.12, 0.29);
    const violet = vec3(0.67, 0.48, 0.78);
    const orange = vec3(1.0, 0.68, 0.44);
    var out = fx.mix3(dusk, violet, fx.smoothstep(0, 0.48, uv[1]));
    out = fx.mix3(out, orange, fx.smoothstep(0.38, 0.67, uv[1]));

    const grid = (uv - tilt * splat2(0.01)) * splat2(65);
    const star = fx.step(0.965, fx.hash(@floor(grid)));
    const far = fx.length2(fx.fract(grid) - splat2(0.5));
    out += splat3(star * 0.77 * (1 - fx.smoothstep(0.015, 0.085, far)));

    const sun = fx.length2(uv - vec2(0.55, 0.43) - tilt * splat2(0.018));
    out += vec3(0.32, 0.15, 0.028) * splat3(@exp(-9 * sun));
    const disc = 1 - fx.smoothstep(0.124 - soft, 0.124 + soft, sun);
    return fx.mix3(out, vec3(1.0, 0.93, 0.72), disc);
}

/// Five ranges, the nearest darkest. They move less the farther away they are.
fn mountains(behind: Vec3, uv: Vec2, tilt: Vec2, soft: f32) Vec3 {
    var out = behind;
    for (0..5) |i| {
        const near = @as(f32, @floatFromInt(i)) / 4;
        const at = uv - tilt * splat2(0.045 * near);
        const top = 0.56 + 0.32 * near + ridge(at[0], 1.5 + 4.2 * near);
        var land = fx.mix3(vec3(0.63, 0.34, 0.54), vec3(0.042, 0.064, 0.15), @sqrt(near));
        land += splat3(@max(0, at[1] - top) * 0.22);
        out = fx.mix3(out, land, fx.smoothstep(top - soft, top + soft, at[1]));
    }
    return out;
}

fn ridge(x: f32, seed: f32) f32 {
    return @sin(4 * x + seed) * 0.074 + @sin(11 * x + seed) * 0.029 +
        @sin(29 * x - 3 * seed) * 0.009 + @sin(99 * x + seed) * 0.002;
}

/// A band in all colours that crosses the card as it tilts.
fn foil(p: Vec2, tilt: Vec2) Vec3 {
    const across = fx.dot2(p - tilt * splat2(0.35), vec2(0.85, 0.46));
    const phase = splat3(12 * across) + vec3(0, 2, 4);
    const colors = splat3(0.55) + splat3(0.45) * fx.cos3(phase);
    return colors * splat3(0.15 * @exp(-50 * across * across));
}

comptime {
    if (@import("builtin").target.cpu.arch == .spirv32) {
        @export(&fragment, .{ .name = "main" });
    }
}
