//! Studio-lit 3D monochrome sculptural folded-ribbon backdrop shader (Pass 1A).
//! Rendered once per pixel into an offscreen texture that `scene.zig` samples
//! with hardware bilinear filtering for frosted glass blur and chromatic refraction.
const std = @import("std");
const s = @import("shader");
const L = @import("layout");

const Vec2 = s.Vec2;
const Vec3 = s.Vec3;
const Vec4 = s.Vec4;
const vec2 = s.vec2;
const vec3 = s.vec3;
const vec4 = s.vec4;
const splat2 = s.splat2;
const splat3 = s.splat3;

const frame = @extern(*addrspace(.uniform) const L.Frame, .{
    .name = "frame",
    .decoration = .{ .descriptor = .{ .set = 0, .binding = 0 } },
});

const out_color = @extern(*addrspace(.output) Vec4, .{
    .name = "outColor",
    .decoration = .{ .location = 0 },
});

fn blendRibbon(
    base: Vec3,
    d: f32,
    half_w: f32,
    lit_side: f32,
    peak_bright: f32,
    mid_bright: f32,
    shadow_width: f32,
    shadow_strength: f32,
) Vec3 {
    const dist_out = @abs(d) - half_w;
    if (dist_out > shadow_width * 4.5) return base;

    const sh_side: f32 = if (d * lit_side < 0.0) 1.0 else 0.45;
    const sh = @exp(-@max(0.0, dist_out) / shadow_width) * shadow_strength * sh_side;
    var out = base * splat3(1.0 - sh);

    const edge_aa: f32 = 0.0045;
    if (dist_out > edge_aa) return out;
    const mask = 1.0 - s.smoothstep(-edge_aa, edge_aa, dist_out);

    const t = s.clamp((d / half_w) * lit_side, -1.0, 1.0);
    const arch = @sqrt(@max(0.0, 1.0 - t * t * 0.72));
    const lit_ramp = s.smoothstep(-0.75, 0.92, t);
    const spec_ridge = @exp(-s.squared((t - 0.72) * 3.6));
    const rim_sheen = @exp(-s.squared((t - 0.96) * 11.0));
    const back_rim = @exp(-s.squared((t + 0.92) * 9.0)) * 0.14;

    const shade = 0.020 +
        mid_bright * arch * (0.28 + 0.72 * lit_ramp) +
        peak_bright * (0.58 * spec_ridge + 0.48 * rim_sheen) +
        peak_bright * back_rim;

    const ribbon_col = vec3(shade * 0.985, shade * 0.995, shade * 1.015);
    out = s.mix3(out, ribbon_col, mask);
    return out;
}

export fn main() callconv(.{ .spirv_fragment = .{} }) void {
    const frag_xy = s.xy(std.spirv.frag_coord);
    const ui_scale = @max(frame.viewport[2], 0.35);
    const dp = (frag_xy - s.xy(frame.origin)) / splat2(ui_scale);

    const par = s.zw(frame.origin);
    const ux = dp[0] / L.design_w;
    const vy = dp[1] / L.design_h;

    var col = s.mix3(
        vec3(0.020, 0.022, 0.026),
        vec3(0.044, 0.047, 0.053),
        s.smoothstep(0.95, 0.05, vy) * 0.65,
    );

    // Layer 1: Far right vertical obsidian-satin fins behind Statistic Overview's right bevel.
    {
        const u = ux + par[0] * 0.008;
        const v = vy + par[1] * 0.008;
        col = blendRibbon(col, u - (0.94 - 0.09 * @sin(v * 2.5 - 0.2)), 0.082, -1.0, 0.22, 0.09, 0.08, 0.55);
        col = blendRibbon(col, u - (0.86 - 0.08 * @sin(v * 2.7 + 0.3)), 0.068, -1.0, 0.48, 0.15, 0.08, 0.60);
    }

    // Layer 2: Upper-left deep matte charcoal sweep behind Calculator top.
    {
        const u = ux + par[0] * 0.012;
        const v = vy + par[1] * 0.012;
        const c = (v - 0.16) - 0.22 * @sin((u - 0.06) * 2.4) + 0.11 * u;
        col = blendRibbon(col, c, 0.140, 1.0, 0.20, 0.08, 0.10, 0.62);
    }

    // Layer 3: Upper-center luminous silver crest peeking above yellow chart
    // and grazing the top-right curve of Statistic Overview.
    {
        const u = ux + par[0] * 0.018;
        const v = vy + par[1] * 0.018;
        const arc = v - (-0.09 + 0.42 * u * u + 0.04 * u);
        const along = s.smoothstep(0.10, 0.34, u) * (1.0 - s.smoothstep(0.84, 1.06, u));
        col = blendRibbon(col, arc, 0.108, -1.0, 0.90 * along + 0.12, 0.24 * along + 0.04, 0.10, 0.72);
    }

    // Layer 4: Hero diagonal silky silver ribbon sweeping behind Calendar rows 2..4.
    {
        const u = ux + par[0] * 0.024;
        const v = vy + par[1] * 0.024;
        const dx = u - 0.54;
        const dy = v - 0.68;
        const diag = (dy + dx * 0.74) + 0.09 * @sin(dx * 4.0 + 0.25);
        const span = s.smoothstep(0.22, 0.44, u) * (1.0 - s.smoothstep(0.70, 0.92, u));
        col = blendRibbon(col, diag, 0.084, -1.0, 0.88 * span + 0.06, 0.28 * span + 0.04, 0.09, 0.70);
    }

    // Layer 5: Dramatic lower-left sweeping silver-white architectural lip curving
    // under the Calculator & Calendar.
    {
        const u = ux + par[0] * 0.030;
        const v = vy + par[1] * 0.030;
        const q = vec2(u - 0.46, (v - 0.25) * 1.18);
        const lip_d = s.length2(q) - 0.62;
        const arc_mask = s.smoothstep(0.34, 0.66, v) * (1.0 - s.smoothstep(0.46, 0.76, u));
        col = blendRibbon(col, lip_d, 0.072, 1.0, 0.88 * arc_mask + 0.08, 0.26 * arc_mask + 0.04, 0.09, 0.76);
    }

    // Layer 6: Foreground velvety obsidian curls framing top-left & bottom-right.
    {
        const u = ux + par[0] * 0.034;
        const v = vy + par[1] * 0.034;
        col = blendRibbon(col, (u * 0.82 + v * 0.62) - 0.24, 0.16, 1.0, 0.15, 0.04, 0.09, 0.68);
        col = blendRibbon(col, ((1.0 - u) * 0.75 + (1.0 - v) * 0.85) - 0.22, 0.15, -1.0, 0.13, 0.04, 0.09, 0.65);
    }

    const vig = vec2(ux - 0.5, vy - 0.5);
    col *= splat3(1.0 - 0.36 * s.dot2(vig, vig));
    const out = @max(@min(col, splat3(1.0)), splat3(0.0));
    out_color.* = vec4(out[0], out[1], out[2], 1.0);
}
