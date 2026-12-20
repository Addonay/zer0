//! Realistic Liquid Glass pure-Zig SPIR-V fragment shader (Pass 1B).
//! Samples the live rendered studio backdrop texture (`set=1, b0` image + `b1` sampler)
//! with hardware bilinear filtering for silky 9-tap frosted glass blur, curved bevel
//! refraction, R/G/B chromatic dispersion, smoked optical transmission, razor-sharp
//! directional Fresnel specular rims, analytic spline curve, and soft AO shadows.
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

const Img2D = @SpirvType(.{ .image = .{
    .usage = .{ .sampled = f32 },
    .format = .unknown,
    .dim = .@"2d",
    .depth = .not_depth,
    .access = .unknown,
    .arrayed = false,
    .multisampled = false,
} });
const Sampler = @SpirvType(.sampler);
const SampledImg2D = @SpirvType(.{ .sampled_image = Img2D });

const frame = @extern(*addrspace(.uniform) const L.Frame, .{
    .name = "frame",
    .decoration = .{ .descriptor = .{ .set = 0, .binding = 0 } },
});

const bg_img = @extern(*addrspace(.constant) const Img2D, .{
    .name = "bgImg",
    .decoration = .{ .descriptor = .{ .set = 1, .binding = 0 } },
});

const bg_smp = @extern(*addrspace(.constant) const Sampler, .{
    .name = "bgSmp",
    .decoration = .{ .descriptor = .{ .set = 1, .binding = 1 } },
});

const out_color = @extern(*addrspace(.output) Vec4, .{
    .name = "outColor",
    .decoration = .{ .location = 0 },
});

const col_yellow = vec3(0.953, 0.992, 0.165); // electric acid yellow #F3FD2A
const col_yellow_hi = vec3(0.980, 1.000, 0.255);
const col_cream = vec3(0.992, 0.945, 0.773); // warm ivory #FDF1C5
const col_cream_hi = vec3(1.000, 0.972, 0.855);

inline fn sampleBgUv(uv: Vec2) Vec3 {
    const tex = asm volatile (
        \\%img = OpLoad %Img %bg_img
        \\%smp = OpLoad %Smp %bg_smp
        \\%comb = OpSampledImage %SImg %img %smp
        \\%ret = OpImageSampleImplicitLod %Res %comb %uv
        : [ret] "" (-> Vec4),
        : [Img] "t" (Img2D),
          [bg_img] "" (bg_img),
          [Smp] "t" (Sampler),
          [bg_smp] "" (bg_smp),
          [SImg] "t" (SampledImg2D),
          [Res] "t" (Vec4),
          [uv] "" (uv),
    );
    return vec3(tex[0], tex[1], tex[2]);
}

inline fn sampleBackdrop(dp: Vec2) Vec3 {
    const ui_scale = @max(frame.viewport[2], 0.35);
    const uv = (s.xy(frame.origin) + dp * splat2(ui_scale)) / s.xy(frame.viewport);
    return sampleBgUv(uv);
}

/// 9-tap dual-ring hardware-filtered frosted Gaussian blur of the backdrop texture.
fn sampleBlurredBackdrop(dp: Vec2, radius: f32) Vec3 {
    if (radius <= 0.35) return sampleBackdrop(dp);
    const r1 = radius * 0.48;
    const r2 = radius;
    var acc = sampleBackdrop(dp) * splat3(0.24);
    // Inner 4 diagonal taps
    acc += sampleBackdrop(dp + vec2(r1, r1)) * splat3(0.11);
    acc += sampleBackdrop(dp + vec2(-r1, r1)) * splat3(0.11);
    acc += sampleBackdrop(dp + vec2(r1, -r1)) * splat3(0.11);
    acc += sampleBackdrop(dp + vec2(-r1, -r1)) * splat3(0.11);
    // Outer 4 cardinal taps
    acc += sampleBackdrop(dp + vec2(r2, 0.0)) * splat3(0.08);
    acc += sampleBackdrop(dp + vec2(-r2, 0.0)) * splat3(0.08);
    acc += sampleBackdrop(dp + vec2(0.0, r2)) * splat3(0.08);
    acc += sampleBackdrop(dp + vec2(0.0, -r2)) * splat3(0.08);
    return acc;
}

inline fn boxSdf(p: Vec2, b: L.Box) f32 {
    return s.sdRoundBox(p - vec2(b.cx(), b.cy()), vec2(b.w * 0.5, b.h * 0.5), b.r);
}

/// Exact analytic outward normal of a rounded rectangle.
fn boxNormal(p: Vec2, b: L.Box) Vec2 {
    const rel = p - vec2(b.cx(), b.cy());
    const sx: f32 = if (rel[0] < 0.0) -1.0 else 1.0;
    const sy: f32 = if (rel[1] < 0.0) -1.0 else 1.0;
    const qx = @abs(rel[0]) - (b.w * 0.5 - b.r);
    const qy = @abs(rel[1]) - (b.h * 0.5 - b.r);
    if (qx > 0.0 and qy > 0.0) {
        const inv = 1.0 / @max(@sqrt(qx * qx + qy * qy), 1e-5);
        return vec2(sx * qx * inv, sy * qy * inv);
    }
    if (qx > qy) return vec2(sx, 0.0);
    return vec2(0.0, sy);
}

const GlassStyle = struct {
    bevel: f32,
    refract: f32,
    dispersion: f32,
    blur: f32,
    smoke: f32,
    rim_boost: f32,
};

/// Physically-inspired curved Liquid Glass compositor sampling the live backdrop texture.
fn compositeLiquidGlass(bg: Vec3, dp: Vec2, b: L.Box, st: GlassStyle) Vec3 {
    const ui_scale = @max(frame.viewport[2], 0.35);
    const aa = 0.80 / ui_scale;
    const d = boxSdf(dp, b);
    const inside = 1.0 - s.smoothstep(-aa, aa, d);

    // Soft contact + elevation shadow outside the glass.
    const sd = boxSdf(dp - vec2(0.0, 12.0), b);
    const shadow_far = @exp(-@max(0.0, sd) / 26.0) * 0.66;
    const shadow_contact = @exp(-@max(0.0, d) / 6.0) * 0.32;
    const out = bg * splat3(1.0 - @min(0.88, shadow_far + shadow_contact) * (1.0 - inside));

    if (inside <= 0.0005) {
        return out + splat3(@exp(-@max(0.0, d) / 1.15) * 0.08 * st.rim_boost);
    }

    const frost_ctrl = frame.pointer[2];
    const clarity_pulse = frame.pointer[3];
    const edge = @max(-d, 0.0);
    const bevel = @min(st.bevel, @min(b.w, b.h) * 0.44);

    // Smooth zero-derivative bevel curve (1 at outer rim, 0 at inner bevel edge -> zero crease).
    const t_bevel = s.clamp(1.0 - edge / bevel, 0.0, 1.0);
    const curve = t_bevel * t_bevel * (3.0 - 2.0 * t_bevel);
    const steep = s.pow(t_bevel, 2.8);
    const n = boxNormal(dp, b);

    // Hardware texture refraction + 9-tap frosted blur + R/G/B chromatic bevel dispersion.
    const bend_len = st.refract * (0.88 + 0.32 * clarity_pulse) * curve;
    const base_sample = dp - n * splat2(bend_len);
    const blur_r = (st.blur * (0.55 + 1.05 * frost_ctrl)) * (1.0 - 0.60 * steep);

    var refracted = sampleBlurredBackdrop(base_sample, blur_r);
    if (steep > 0.08) {
        const disp = st.dispersion * steep * (0.75 + 0.45 * (1.0 - frost_ctrl));
        const r_col = sampleBackdrop(base_sample - n * splat2(disp));
        const b_col = sampleBackdrop(base_sample + n * splat2(disp));
        refracted = s.mix3(refracted, vec3(r_col[0], refracted[1], b_col[2]), steep * 0.84);
    }

    // Smoked optical glass absorption: deep obsidian glass transmitting bright silver highlights.
    const luma = refracted[0] * 0.299 + refracted[1] * 0.587 + refracted[2] * 0.114;
    const dark_base = vec3(0.022, 0.024, 0.029);
    const trans = 1.0 - st.smoke * (0.88 - 0.36 * s.smoothstep(0.14, 0.84, luma));
    var glass = s.mix3(dark_base, refracted * vec3(0.95, 0.97, 1.02), trans);
    glass = s.mix3(glass, vec3(0.12, 0.13, 0.16) + refracted * splat3(0.54), frost_ctrl * 0.24);

    // Prismatic bevel caustic where bright sculptural light bends across the curved lip.
    const caustic = s.smoothstep(0.08, 0.62, luma) * steep;
    const prism = s.mix3(
        vec3(0.28, 0.50, 1.00),
        vec3(1.00, 0.78, 0.40),
        s.smoothstep(-0.6, 0.6, n[0] - n[1] * 0.5),
    );
    glass += prism * splat3(caustic * 0.54 * st.rim_boost);

    // Razor-sharp studio Fresnel specular rim + pointer grazing reflection.
    const key_dir = s.normalize2(vec2(-0.62, -0.78));
    const fill_dir = s.normalize2(vec2(0.58, 0.81));
    const ptr_pos = s.xy(frame.pointer);
    const to_ptr = ptr_pos - dp;
    const ptr_dist = s.length2(to_ptr);
    const ptr_dir = to_ptr / splat2(@max(ptr_dist, 1.0));
    const ptr_fall = @exp(-ptr_dist / 220.0);

    const ndot_key = @max(s.dot2(n, key_dir), 0.0);
    const ndot_fill = @max(s.dot2(n, fill_dir), 0.0);
    const ndot_ptr = @max(s.dot2(n, ptr_dir), 0.0) * ptr_fall;

    const crisp_border = @exp(-edge / (0.90 / ui_scale));
    const inner_lip = @exp(-@abs(edge - 2.3) / 1.8) * (0.06 + 0.14 * luma);
    const broad_fresnel = @exp(-edge / 8.5) * (0.018 + 0.075 * ndot_key + 0.045 * ndot_fill);

    const rim_intensity = (0.14 +
        0.56 * s.pow(ndot_key, 1.7) +
        0.34 * s.pow(ndot_fill, 2.0) +
        0.38 * ndot_ptr +
        0.36 * luma) * st.rim_boost;

    const rim_col = s.mix3(vec3(0.84, 0.90, 1.00), vec3(1.00, 0.98, 0.94), ndot_key);
    glass += rim_col * splat3(crisp_border * rim_intensity);
    glass += vec3(0.76, 0.84, 1.00) * splat3(inner_lip * st.rim_boost);
    glass += vec3(0.90, 0.94, 1.00) * splat3(broad_fresnel * st.rim_boost);

    const local_uv = (dp - vec2(b.x, b.y)) / vec2(b.w, b.h);
    const sheen = @exp(-12.0 * s.squared((local_uv[0] * 0.65 + local_uv[1] * 0.85) - 0.16)) * 0.028;
    glass += vec3(0.92, 0.96, 1.00) * splat3(sheen);

    if (ptr_pos[0] > -500.0) {
        glass += vec3(0.88, 0.93, 1.00) * splat3(@exp(-ptr_dist / 120.0) * 0.036);
    }

    return s.mix3(out, glass, inside);
}

fn compositeDarkGlassPill(base: Vec3, dp: Vec2, b: L.Box, aa: f32, hover: f32, press: f32, alpha_tint: f32, rim_scale: f32) Vec3 {
    const d = boxSdf(dp, b);
    if (d > 3.0) return base;
    const m = 1.0 - s.smoothstep(-aa, aa, d);
    if (m <= 0.0005) return base;

    const edge = @max(-d, 0.0);
    const n = boxNormal(dp, b);
    const top_lit = @max(s.dot2(n, s.normalize2(vec2(-0.35, -0.93))), 0.0);
    const bot_lit = @max(s.dot2(n, s.normalize2(vec2(0.30, 0.95))), 0.0);

    const well_col = base * splat3(0.72 + 0.12 * hover) + vec3(0.115, 0.120, 0.132) * splat3(alpha_tint + 0.34 * hover + 0.45 * press);
    const rim = @exp(-edge / 1.05) * (0.10 + 0.30 * top_lit + 0.12 * bot_lit + 0.30 * hover + 0.30 * press) * rim_scale;
    return s.mix3(base, well_col + vec3(0.88, 0.92, 1.00) * splat3(rim), m);
}

fn compositeSolidPill(base: Vec3, dp: Vec2, b: L.Box, aa: f32, c_top: Vec3, c_bot: Vec3, hover: f32, press: f32, shadow_amt: f32) Vec3 {
    const d = boxSdf(dp, b);
    if (d > 14.0) return base;

    var out = base;
    if (shadow_amt > 0.0) {
        const sd = boxSdf(dp - vec2(0.0, 3.0), b);
        out *= splat3(1.0 - @exp(-@max(0.0, sd) / 7.0) * shadow_amt);
    }

    const m = 1.0 - s.smoothstep(-aa, aa, d);
    if (m <= 0.0005) return out;

    const ty = s.clamp((dp[1] - b.y) / @max(b.h, 1.0), 0.0, 1.0);
    var fill = s.mix3(c_top, c_bot, ty) * splat3(1.0 + 0.06 * hover - 0.08 * press);
    const edge = @max(-d, 0.0);
    const n = boxNormal(dp, b);
    fill += splat3(@exp(-edge / 1.05) * (0.08 + 0.20 * @max(-n[1], 0.0)));
    return s.mix3(out, fill, m);
}

// ---- O(1) Card-specific interior glass details ------------------------------

fn drawCalcDetails(col_in: Vec3, dp: Vec2, aa: f32) Vec3 {
    var col = col_in;
    const b = L.calc_card;

    if (dp[0] >= b.x + 14.0 and dp[0] <= b.right() - 14.0 and @abs(dp[1] - (b.y + 66.0)) < 3.0) {
        col += vec3(0.85, 0.90, 1.0) * splat3(@exp(-@abs(dp[1] - (b.y + 66.0)) * 2.4) * 0.13);
    }

    col = compositeSolidPill(col, dp, L.usd_pill, aa, col_yellow_hi, col_yellow, frame.stat[3], 0.0, 0.16);

    if (dp[1] >= b.y + 70.0 and dp[1] <= b.y + 106.0) {
        const idx_f = @floor((dp[0] - (b.x + 14.0)) / 50.0);
        if (idx_f >= 0.0 and idx_f < 5.0) {
            const ii: i32 = @intFromFloat(idx_f);
            const active_preset: i32 = @intFromFloat(@round(frame.calc[0]));
            const hover_preset: i32 = @intFromFloat(@round(frame.calc[3]));
            const pb = L.calcPresetBox(@intCast(ii));
            if (ii == active_preset) {
                col = compositeSolidPill(col, dp, pb, aa, col_yellow_hi, col_yellow, if (ii == hover_preset) 1.0 else 0.0, 0.0, 0.20);
            } else if (ii == hover_preset) {
                col = compositeDarkGlassPill(col, dp, pb, aa, 0.8, 0.0, 0.85, 0.85);
            }
        }
    }

    if (dp[1] >= b.y + 108.0 and dp[1] <= b.bottom() - 8.0) {
        const cf = @floor((dp[0] - (b.x + 12.0)) / 62.0);
        const rf = @floor((dp[1] - (b.y + 110.0)) / 62.0);
        if (cf >= 0.0 and cf < 4.0 and rf >= 0.0 and rf < 4.0) {
            const ci: u32 = @intFromFloat(cf);
            const ri: u32 = @intFromFloat(rf);
            const key_idx: u32 = if (ci == 3 and ri >= 2) 11 else if (ri < 3) ri * 4 + ci else 12 + ci;
            const ii: i32 = @intCast(key_idx);
            const kb = L.calcKeyBox(key_idx);
            const hover_key: i32 = @intFromFloat(@round(frame.calc[1]));
            const press_key: i32 = @intFromFloat(@round(frame.calc[2]));
            const hov: f32 = if (ii == hover_key) 1.0 else 0.0;
            const prs: f32 = if (ii == press_key) 1.0 else 0.0;

            if (key_idx == 11) {
                col = compositeSolidPill(col, dp, kb, aa, col_yellow_hi, col_yellow, hov, prs, 0.24);
            } else if (key_idx == 3 or key_idx == 7 or key_idx == 12) {
                col = compositeSolidPill(col, dp, kb, aa, col_cream_hi, col_cream, hov, prs, 0.22);
            } else {
                col = compositeDarkGlassPill(col, dp, kb, aa, hov, prs, 0.88, 0.62 + 0.55 * hov);
            }
        }
    }

    return col;
}

inline fn chartPt(idx: i32) f32 {
    return switch (idx) {
        0 => frame.chart_pts_0[0],
        1 => frame.chart_pts_0[1],
        2 => frame.chart_pts_0[2],
        3 => frame.chart_pts_0[3],
        4 => frame.chart_pts_1[0],
        else => frame.chart_pts_1[1],
    };
}

fn evalChartY(x: f32) f32 {
    const x0 = L.chart_card.x + 56.0;
    const span: f32 = 186.0;
    const u = s.clamp((x - x0) / span * 5.0, 0.0, 5.0);
    const i_raw: i32 = @intFromFloat(@floor(u));
    const idx: i32 = if (i_raw > 4) 4 else i_raw;
    const t = u - @as(f32, @floatFromInt(idx));
    const p0 = chartPt(if (idx > 0) idx - 1 else 0);
    const p1 = chartPt(idx);
    const p2 = chartPt(idx + 1);
    const p3 = chartPt(if (idx + 2 < 6) idx + 2 else 5);
    const t2 = t * t;
    const t3 = t2 * t;
    const v = 0.5 * ((2.0 * p1) +
        (-p0 + p2) * t +
        (2.0 * p0 - 5.0 * p1 + 4.0 * p2 - p3) * t2 +
        (-p0 + 3.0 * p1 - 3.0 * p2 + p3) * t3);
    return L.chartValueY(v);
}

fn drawChartCard(col_in: Vec3, dp: Vec2, aa: f32) Vec3 {
    var col = col_in;
    const b = L.chart_card;
    const d = boxSdf(dp, b);
    if (d > 80.0) return col;

    const sd = boxSdf(dp - vec2(0.0, 12.0), b);
    const sh = @exp(-@max(0.0, sd) / 24.0) * 0.64;
    const inside = 1.0 - s.smoothstep(-aa, aa, d);
    col *= splat3(1.0 - sh * (1.0 - inside));
    if (inside <= 0.0005) return col;

    const ty = s.clamp((dp[1] - b.y) / b.h, 0.0, 1.0);
    var card = s.mix3(col_yellow_hi, vec3(0.925, 0.965, 0.115), ty);
    const edge = @max(-d, 0.0);
    const n = boxNormal(dp, b);
    card += splat3(@exp(-edge / 1.4) * (0.26 * @max(-n[1] - n[0] * 0.35, 0.0)));

    const active_m = frame.chart[1];
    const active_v = frame.chart[2];
    const mx = L.chart_card.x + 56.0 + active_m * (186.0 / 5.0);
    const my = L.chartValueY(active_v);
    const col_box = L.Box{
        .x = mx - 14.0,
        .y = my - 30.0,
        .w = 28.0,
        .h = (b.y + 196.0) - (my - 30.0),
        .r = 6.0,
    };
    const cd = boxSdf(dp, col_box);
    if (cd < aa) {
        const cm = 1.0 - s.smoothstep(-aa, aa, cd);
        const fade = s.clamp((dp[1] - col_box.y) / @max(col_box.h, 1.0), 0.0, 1.0);
        card = s.mix3(card, s.mix3(vec3(0.64, 0.68, 0.16), card, fade * 0.92), cm * 0.72);
    }

    // Silky analytic anti-aliased Catmull-Rom spline curve.
    const x_start = L.chart_card.x + 52.0;
    const x_end = L.chart_card.x + 246.0;
    if (dp[0] >= x_start - 2.0 and dp[0] <= x_end + 2.0 and dp[1] >= b.y + 72.0 and dp[1] <= b.y + 206.0) {
        const cy = evalChartY(dp[0]);
        const slope = (evalChartY(dp[0] + 1.0) - evalChartY(dp[0] - 1.0)) * 0.5;
        const perp_dist = @abs(dp[1] - cy) / @sqrt(1.0 + slope * slope);
        const cap_x = @max(x_start - dp[0], dp[0] - x_end);
        const line_d = @max(perp_dist, cap_x);
        const line_m = 1.0 - s.smoothstep(0.75 - aa * 0.5, 0.75 + aa * 0.85, line_d);
        card = s.mix3(card, vec3(0.06, 0.065, 0.08), line_m);
    }

    const dot_d = s.length2(dp - vec2(mx, my)) - 5.4;
    if (dot_d < aa + 1.0) {
        card = s.mix3(card, vec3(0.06, 0.065, 0.08), 1.0 - s.smoothstep(-aa, aa, dot_d));
    }

    const active_range: u32 = @intFromFloat(@max(0.0, @min(4.0, @round(frame.chart[0]))));
    card = compositeSolidPill(card, dp, L.chartRangeBox(active_range), aa, vec3(1.0, 1.0, 1.0), vec3(0.97, 0.97, 0.97), 0.0, 0.0, 0.08);
    card = compositeSolidPill(card, dp, L.chart_date_pill, aa, vec3(1.0, 1.0, 1.0), vec3(0.97, 0.97, 0.97), 0.0, 0.0, 0.08);

    const tip = L.chartTooltipBox(active_m, active_v);
    const tip_d = boxSdf(dp, tip);
    const notch_p = dp - vec2(tip.cx(), tip.bottom() + 2.0);
    const notch_d = @max(@abs(notch_p[0]) + notch_p[1] * 1.15 - 4.5, -notch_p[1] - 3.5);
    const full_tip_d = @min(tip_d, notch_d);
    if (full_tip_d < 14.0) {
        card *= splat3(1.0 - @exp(-@max(0.0, full_tip_d) / 6.0) * 0.14);
        card = s.mix3(card, vec3(1.0, 1.0, 1.0), 1.0 - s.smoothstep(-aa, aa, full_tip_d));
    }

    return s.mix3(col, card, inside);
}

fn drawCalDetails(col_in: Vec3, dp: Vec2, aa: f32) Vec3 {
    var col = col_in;
    const b = L.cal_card;
    const cf = @floor((dp[0] - (b.x + 10.5)) / 35.0);
    const rf = @floor((dp[1] - (b.y + 90.5)) / 35.0);
    if (cf >= 0.0 and cf < 7.0 and rf >= 0.0 and rf < 5.0) {
        const slot: i32 = @as(i32, @intFromFloat(rf)) * 7 + @as(i32, @intFromFloat(cf));
        const day: i32 = slot - @as(i32, L.cal_start_col) + 1;
        if (day >= 1 and day <= @as(i32, L.cal_days_count)) {
            const db = L.calDayBox(@intCast(day));
            const sel_a: i32 = @intFromFloat(@round(frame.cal[0]));
            const sel_b: i32 = @intFromFloat(@round(frame.cal[1]));
            const hov_d: i32 = @intFromFloat(@round(frame.cal[2]));
            if (day == sel_a or day == sel_b) {
                col = compositeSolidPill(col, dp, db, aa, col_yellow_hi, col_yellow, if (day == hov_d) 1.0 else 0.0, 0.0, 0.25);
            } else {
                const hov: f32 = if (day == hov_d) 1.0 else 0.0;
                col = compositeDarkGlassPill(col, dp, db, aa, hov, 0.0, 0.28, 0.22 + 0.78 * hov);
            }
        }
    }
    return col;
}

inline fn barIncome(idx: u32) f32 {
    return switch (idx) {
        0 => frame.bar_income_0[0],
        1 => frame.bar_income_0[1],
        2 => frame.bar_income_0[2],
        3 => frame.bar_income_0[3],
        4 => frame.bar_income_1[0],
        else => frame.bar_income_1[1],
    };
}

inline fn barSpend(idx: u32) f32 {
    return switch (idx) {
        0 => frame.bar_spend_0[0],
        1 => frame.bar_spend_0[1],
        2 => frame.bar_spend_0[2],
        3 => frame.bar_spend_0[3],
        4 => frame.bar_spend_1[0],
        else => frame.bar_spend_1[1],
    };
}

fn drawStatDetails(col_in: Vec3, dp: Vec2, aa: f32) Vec3 {
    var col = col_in;
    const b = L.stat_card;

    const active_range: u32 = @intFromFloat(@max(0.0, @min(4.0, @round(frame.stat[0]))));
    col = compositeDarkGlassPill(col, dp, L.statRangeBox(active_range), aa, 0.25, 0.0, 0.72, 0.85);

    const active_bar: i32 = @intFromFloat(@round(frame.stat[1]));
    const hover_bar: i32 = @intFromFloat(@round(frame.stat[2]));
    const full_h = L.stat_bar_bot - L.stat_bar_top;

    if (dp[1] >= L.stat_bar_top - 4.0 and dp[1] <= L.stat_bar_bot + 12.0) {
        const cf = @floor((dp[0] - (b.x + 11.0)) / (L.stat_bar_w + L.stat_bar_gap));
        if (cf >= 0.0 and cf < 6.0) {
            const idx: u32 = @intFromFloat(cf);
            const ii: i32 = @intCast(idx);
            const col_box = L.statBarColumnBox(idx);
            const inc_h = @max(22.0, full_h * barIncome(idx));
            const sp_h = @max(22.0, full_h * barSpend(idx));
            const hov: f32 = if (ii == hover_bar) 1.0 else 0.0;

            if (ii != active_bar) {
                const spend_box = L.Box{
                    .x = col_box.x,
                    .y = L.stat_bar_bot - sp_h,
                    .w = col_box.w,
                    .h = sp_h,
                    .r = col_box.w * 0.5,
                };
                const sd = boxSdf(dp, spend_box);
                if (sd < aa) {
                    const sm = 1.0 - s.smoothstep(-aa, aa, sd);
                    const edge = @max(-sd, 0.0);
                    const ty = s.clamp((dp[1] - spend_box.y) / @max(spend_box.h, 1.0), 0.0, 1.0);
                    var sp_col = col * splat3(0.54) + s.mix3(vec3(0.28, 0.29, 0.32), vec3(0.075, 0.080, 0.090), ty);
                    sp_col += vec3(0.85, 0.90, 1.0) * splat3(@exp(-edge / 1.1) * (0.14 + 0.16 * hov));
                    col = s.mix3(col, sp_col, sm * 0.90);
                }
            }

            const inc_box = if (ii == active_bar)
                L.Box{ .x = col_box.x, .y = L.stat_bar_top + 4.0, .w = col_box.w, .h = full_h - 4.0, .r = col_box.w * 0.5 }
            else
                L.Box{ .x = col_box.x, .y = L.stat_bar_top + 4.0, .w = col_box.w, .h = inc_h, .r = col_box.w * 0.5 };

            if (ii == active_bar) {
                col = compositeSolidPill(col, dp, inc_box, aa, vec3(1.0, 1.0, 1.0), vec3(0.95, 0.96, 0.98), hov, 0.0, 0.28);
            } else if (idx == 1 or idx == 2) {
                col = compositeSolidPill(col, dp, inc_box, aa, col_cream_hi, col_cream, hov, 0.0, 0.22);
            } else {
                col = compositeSolidPill(col, dp, inc_box, aa, col_yellow_hi, col_yellow, hov, 0.0, 0.22);
            }

            if (ii != active_bar) {
                const badge = L.Box{
                    .x = col_box.cx() - 16.0,
                    .y = L.stat_bar_top + 4.0 + inc_h - 8.0,
                    .w = 32.0,
                    .h = 15.0,
                    .r = 7.5,
                };
                const bd = boxSdf(dp, badge);
                if (bd < 6.0) {
                    col *= splat3(1.0 - @exp(-@max(0.0, bd) / 3.5) * 0.36);
                    const bm = 1.0 - s.smoothstep(-aa, aa, bd);
                    const edge = @max(-bd, 0.0);
                    var pill = col * splat3(0.22) + vec3(0.045, 0.050, 0.060);
                    pill += vec3(0.88, 0.92, 1.0) * splat3(@exp(-edge / 0.95) * 0.34);
                    col = s.mix3(col, pill, bm);
                }
            }
        }
    }

    const tip = L.statTooltipBox(@intCast(@max(active_bar, 0)));
    const td = boxSdf(dp, tip);
    if (td < 8.0) {
        col *= splat3(1.0 - @exp(-@max(0.0, td) / 5.0) * 0.42);
        const tm = 1.0 - s.smoothstep(-aa, aa, td);
        const edge = @max(-td, 0.0);
        var pill = col * splat3(0.20) + vec3(0.045, 0.050, 0.060);
        pill += vec3(0.90, 0.94, 1.0) * splat3(@exp(-edge / 0.95) * 0.38);
        col = s.mix3(col, pill, tm);
    }

    col = compositeDarkGlassPill(col, dp, L.stat_legend_pill, aa, 0.12, 0.0, 0.65, 0.72);
    return col;
}

fn drawSliderDetails(col_in: Vec3, dp: Vec2, aa: f32) Vec3 {
    var col = col_in;
    const b = L.slider_card;
    const progress = s.clamp(frame.slider[0], 0.0, 1.0);
    const knob = L.sliderKnobBox(progress);

    if (progress > 0.01) {
        const trail = L.Box{
            .x = b.x + 6.0,
            .y = b.y + 6.0,
            .w = (knob.cx() - (b.x + 6.0)) + knob.r,
            .h = b.h - 12.0,
            .r = (b.h - 12.0) * 0.5,
        };
        const td = boxSdf(dp, trail);
        if (td < aa) {
            col = s.mix3(col, col * splat3(0.5) + col_yellow * splat3(0.28 * progress), 1.0 - s.smoothstep(-aa, aa, td));
        }
    }

    return compositeSolidPill(col, dp, knob, aa, vec3(1.0, 1.0, 1.0), vec3(0.93, 0.94, 0.96), frame.slider[1], frame.slider[2], 0.36);
}

export fn main() callconv(.{ .spirv_fragment = .{} }) void {
    const frag_xy = s.xy(std.spirv.frag_coord);
    const ui_scale = @max(frame.viewport[2], 0.35);
    const aa = 0.80 / ui_scale;
    const dp = (frag_xy - s.xy(frame.origin)) / splat2(ui_scale);

    var col = sampleBgUv(frag_xy / s.xy(frame.viewport));

    const d_calc = boxSdf(dp, L.calc_card);
    const d_cal = boxSdf(dp, L.cal_card);
    const d_stat = boxSdf(dp, L.stat_card);
    const d_slider = boxSdf(dp, L.slider_card);

    var best_d = d_calc;
    var best_id: u32 = 0;
    if (d_cal < best_d) {
        best_d = d_cal;
        best_id = 1;
    }
    if (d_stat < best_d) {
        best_d = d_stat;
        best_id = 2;
    }
    if (d_slider < best_d) {
        best_d = d_slider;
        best_id = 3;
    }

    if (best_d < 84.0) {
        const card_box = switch (best_id) {
            0 => L.calc_card,
            1 => L.cal_card,
            2 => L.stat_card,
            else => L.slider_card,
        };
        const style: GlassStyle = switch (best_id) {
            0 => .{ .bevel = 22.0, .refract = 22.0, .dispersion = 5.4, .blur = 8.4, .smoke = 0.68, .rim_boost = 1.04 },
            1 => .{ .bevel = 20.0, .refract = 24.0, .dispersion = 5.6, .blur = 7.4, .smoke = 0.42, .rim_boost = 1.06 },
            2 => .{ .bevel = 22.0, .refract = 24.0, .dispersion = 6.4, .blur = 8.8, .smoke = 0.66, .rim_boost = 1.12 },
            else => .{ .bevel = 16.0, .refract = 18.0, .dispersion = 4.4, .blur = 7.2, .smoke = 0.64, .rim_boost = 1.02 },
        };
        col = compositeLiquidGlass(col, dp, card_box, style);
        if (best_d < 2.0) {
            col = switch (best_id) {
                0 => drawCalcDetails(col, dp, aa),
                1 => drawCalDetails(col, dp, aa),
                2 => drawStatDetails(col, dp, aa),
                else => drawSliderDetails(col, dp, aa),
            };
        }
    }

    col = drawChartCard(col, dp, aa);

    col += splat3((s.hash(frag_xy) - 0.5) * 0.008);
    const out = @max(@min(col, splat3(1.0)), splat3(0.0));
    out_color.* = vec4(out[0], out[1], out[2], 1.0);
}
