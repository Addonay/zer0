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

export fn main() callconv(.{ .spirv_fragment = .{} }) void {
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
