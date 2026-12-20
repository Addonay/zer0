const std = @import("std");
const s = @import("shader");

const Vec2 = s.Vec2;
const Vec3 = s.Vec3;
const Vec4 = s.Vec4;
const vec2 = s.vec2;
const vec3 = s.vec3;
const vec4 = s.vec4;
const splat2 = s.splat2;
const splat3 = s.splat3;

const N = 12;

const Frame = extern struct {
    box: Vec4,
    state: Vec4, // pointer xy (physical), hue offset, ring flag
    shapes: [N]Vec4, // center xy, size, hue
    trails: [N]Vec4, // center xy, size, alpha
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

export fn main() callconv(.{ .spirv_fragment = .{} }) void {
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
