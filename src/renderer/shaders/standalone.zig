//! Native Zig 0.17.1 `spirv32-vulkan` standalone & Afterglow shaders for `zer0`.
//! Replaces `fullscreen.vert`, `card.frag`, and hand-built SPIR-V standalone shaders.
//!
//! Stages:
//! - `fullscreen_vert`: 3-vertex fullscreen triangle (`std.spirv.vertex_index`)
//! - `card_frag`: Afterglow sunset/mountain/foil procedural card (`examples/afterglow.zig`)
//! - `solid_color_frag`: uniform-driven solid fill (`set=0, b0`)
//! - `rounded_rect_frag`: analytic SDF rounded-rectangle (`set=0, b0`)
//! - `textured_quad_frag`: combined sampled image (`set=1, b0`) * tint (`set=0, b0`)
//! - `blur_frag`: 3-tap 1D blur on combined sampled image (`set=1, b0`) + UBO (`set=0, b0`)
//! - `foil_frag`: `spec/44-material-abi.md` `foil_main` (`set=2, b0/b1`, `set=3, b0`)
const std = @import("std");
const stage_opts = @import("shader_stage");

const Vec2 = @Vector(2, f32);
const Vec3 = @Vector(3, f32);
const Vec4 = @Vector(4, f32);

const Image2D = @SpirvType(.{ .image = .{
    .usage = .{ .sampled = f32 },
    .format = .unknown,
    .dim = .@"2d",
    .depth = .not_depth,
    .access = .unknown,
    .arrayed = false,
    .multisampled = false,
} });
const SampledImg2D = @SpirvType(.{ .sampled_image = Image2D });

const CardUbo = extern struct {
    box: Vec4 align(16),
    motion: Vec4 align(16),
};

const SolidUbo = extern struct {
    color: Vec4 align(16),
};

const RoundedRectUbo = extern struct {
    rect_xywh: Vec4 align(16),
    color_premul: Vec4 align(16),
    radius_aa_pad: Vec4 align(16),
};

const TintUbo = extern struct {
    tint: Vec4 align(16),
};

const BlurUbo = extern struct {
    dir_step_sigma: Vec4 align(16),
    weights: Vec4 align(16),
};

const FoilUbo = extern struct {
    pointer_tilt: Vec4 align(16),
    size_strength_phase: Vec4 align(16),
    tint_opacity: Vec4 align(16),
};

inline fn clamp01(x: f32) f32 {
    return @min(@max(x, @as(f32, 0.0)), @as(f32, 1.0));
}

inline fn smoothstep(e0: f32, e1: f32, x: f32) f32 {
    const t = clamp01((x - e0) / (e1 - e0));
    return t * t * (3.0 - 2.0 * t);
}

inline fn mix3(a: Vec3, b: Vec3, t: f32) Vec3 {
    return a + (b - a) * @as(Vec3, @splat(t));
}

inline fn dot2(a: Vec2, b: Vec2) f32 {
    return a[0] * b[0] + a[1] * b[1];
}

inline fn length2(v: Vec2) f32 {
    return @sqrt(dot2(v, v));
}

inline fn fract1(x: f32) f32 {
    return x - @floor(x);
}

inline fn fract2(v: Vec2) Vec2 {
    return .{ v[0] - @floor(v[0]), v[1] - @floor(v[1]) };
}

inline fn fwidth(x: f32) f32 {
    return asm volatile (
        \\%ret = OpFwidth %F32 %x
        : [ret] "" (-> f32),
        : [F32] "t" (f32),
          [x] "" (x),
    );
}

const fullscreen_vert_stage = struct {
    fn main() callconv(.spirv_vertex) void {
        const vi = std.spirv.vertex_index;
        const px: f32 = @floatFromInt((vi << 1) & 2);
        const py: f32 = @floatFromInt(vi & 2);
        std.spirv.position_out.* = .{ px * 2.0 - 1.0, py * 2.0 - 1.0, 0.0, 1.0 };
    }
};

const card_frag_stage = struct {
    const frame = @extern(*addrspace(.uniform) const CardUbo, .{
        .name = "Frame",
        .decoration = .{ .descriptor = .{ .set = 0, .binding = 0 } },
    });
    const out_color = @extern(*addrspace(.output) Vec4, .{ .name = "outColor", .decoration = .{ .location = 0 } });

    inline fn rounded(p: Vec2, b: Vec2, r: f32) f32 {
        const q = @abs(p) - b + @as(Vec2, @splat(r));
        return length2(@max(q, Vec2{ 0, 0 })) + @min(@max(q[0], q[1]), @as(f32, 0.0)) - r;
    }

    inline fn hash(p: Vec2) f32 {
        return fract1(@sin(dot2(p, Vec2{ 12.9898, 78.233 })) * 43758.545);
    }

    inline fn ridge(x: f32, seed: f32) f32 {
        return @sin(4.0 * x + seed) * 0.074 +
            @sin(11.0 * x + seed) * 0.029 +
            @sin(29.0 * x - 3.0 * seed) * 0.009 +
            @sin(99.0 * x + seed) * 0.002;
    }

    fn main() callconv(.{ .spirv_fragment = .{} }) void {
        const fc = std.spirv.frag_coord;
        const frag_xy = Vec2{ fc[0], fc[1] };
        const box = frame.box;
        const motion = frame.motion;
        const box_xy = Vec2{ box[0], box[1] };
        const box_zw = Vec2{ box[2], box[3] };

        var p = (frag_xy - box_xy - box_zw * @as(Vec2, @splat(0.5))) / @as(Vec2, @splat(box[3]));
        const tilt = Vec2{ motion[0], motion[1] };
        const half_size = box_zw * @as(Vec2, @splat(0.5 / box[3]));
        const aa = 1.0 / box[3];

        var bg = Vec3{ 0.055, 0.058, 0.085 } + Vec3{ 0.055, 0.06, 0.11 } * @as(Vec3, @splat(@exp(-2.5 * dot2(p, p))));
        const persp = (1.0 + 0.14 * dot2(p, tilt)) * (1.0 + 0.065 * motion[2]);
        p /= @as(Vec2, @splat(persp));

        const d = rounded(p, half_size, 0.044);
        const shadow_d = @max(@as(f32, 0.0), rounded(p - Vec2{ 0.01, 0.035 }, half_size, 0.044));
        bg *= @as(Vec3, @splat(1.0 - 0.64 * @exp(-12.0 * shadow_d)));

        const uv = p + Vec2{ 0.5, 0.5 };
        var sky = mix3(Vec3{ 0.11, 0.12, 0.29 }, Vec3{ 0.67, 0.48, 0.78 }, smoothstep(0.0, 0.48, uv[1]));
        sky = mix3(sky, Vec3{ 1.0, 0.68, 0.44 }, smoothstep(0.38, 0.67, uv[1]));

        const star = (uv - tilt * @as(Vec2, @splat(0.01))) * @as(Vec2, @splat(65.0));
        const star_cell = Vec2{ @floor(star[0]), @floor(star[1]) };
        const star_f = fract2(star) - Vec2{ 0.5, 0.5 };
        const star_on: f32 = if (hash(star_cell) >= 0.965) 1.0 else 0.0;
        const star_val = star_on * 0.77 * (1.0 - smoothstep(0.015, 0.085, length2(star_f)));
        sky += @as(Vec3, @splat(star_val));

        const sun = uv - Vec2{ 0.55, 0.43 } - tilt * @as(Vec2, @splat(0.018));
        const sun_len = length2(sun);
        sky += Vec3{ 0.32, 0.15, 0.028 } * @as(Vec3, @splat(@exp(-9.0 * sun_len)));
        sky = mix3(sky, Vec3{ 1.0, 0.93, 0.72 }, 1.0 - smoothstep(0.124 - aa, 0.124 + aa, sun_len));

        var ink = sky;
        inline for (0..5) |i| {
            const t: f32 = @as(f32, @floatFromInt(i)) / 4.0;
            const q = uv - tilt * @as(Vec2, @splat(0.045 * t));
            const edge = 0.56 + 0.32 * t + ridge(q[0], 1.5 + 4.2 * t);
            var land = mix3(Vec3{ 0.63, 0.34, 0.54 }, Vec3{ 0.042, 0.064, 0.15 }, @sqrt(t));
            land += @as(Vec3, @splat(@max(@as(f32, 0.0), q[1] - edge) * 0.22));
            ink = mix3(ink, land, smoothstep(edge - aa, edge + aa, q[1]));
        }

        const glint = dot2(p - tilt * @as(Vec2, @splat(0.35)), Vec2{ 0.85, 0.46 });
        const foil = Vec3{
            0.55 + 0.45 * @cos(12.0 * glint),
            0.55 + 0.45 * @cos(12.0 * glint + 2.0),
            0.55 + 0.45 * @cos(12.0 * glint + 4.0),
        };
        ink += foil * @as(Vec3, @splat(0.15 * @exp(-50.0 * glint * glint)));
        ink = mix3(ink, Vec3{ 0.97, 0.84, 0.66 }, 0.65 * (1.0 - smoothstep(0.0, aa * 1.4, @abs(d + 0.017))));
        ink += @as(Vec3, @splat(0.024 * (hash(frag_xy) - 0.5)));

        const final_rgb = mix3(ink, bg, smoothstep(-aa, aa, d));
        out_color.* = .{ final_rgb[0], final_rgb[1], final_rgb[2], 1.0 };
    }
};

const solid_color_frag_stage = struct {
    const ubo = @extern(*addrspace(.uniform) const SolidUbo, .{
        .name = "solidUbo",
        .decoration = .{ .descriptor = .{ .set = 0, .binding = 0 } },
    });
    const out_col = @extern(*addrspace(.output) Vec4, .{ .name = "outCol", .decoration = .{ .location = 0 } });

    fn main() callconv(.{ .spirv_fragment = .{} }) void {
        out_col.* = ubo.color;
    }
};

const rounded_rect_frag_stage = struct {
    const ubo = @extern(*addrspace(.uniform) const RoundedRectUbo, .{
        .name = "rrUbo",
        .decoration = .{ .descriptor = .{ .set = 0, .binding = 0 } },
    });
    const out_col = @extern(*addrspace(.output) Vec4, .{ .name = "outCol", .decoration = .{ .location = 0 } });

    fn main() callconv(.{ .spirv_fragment = .{} }) void {
        const fc = std.spirv.frag_coord;
        const frag_xy = Vec2{ fc[0], fc[1] };
        const rect = ubo.rect_xywh;
        const half_sz = Vec2{ rect[2], rect[3] } * @as(Vec2, @splat(0.5));
        const center = Vec2{ rect[0], rect[1] } + half_sz;
        const abs_rel = @abs(frag_xy - center);
        const radius = ubo.radius_aa_pad[0];
        const aa = ubo.radius_aa_pad[1];
        const q = abs_rel - half_sz + @as(Vec2, @splat(radius));
        const out_dist = length2(@max(q, Vec2{ 0, 0 }));
        const in_dist = @min(@max(q[0], q[1]), @as(f32, 0.0));
        const sdf = (out_dist + in_dist) - radius;
        const cov = 1.0 - smoothstep(-aa, aa, sdf);
        out_col.* = ubo.color_premul * @as(Vec4, @splat(cov));
    }
};

const textured_quad_frag_stage = struct {
    const ubo = @extern(*addrspace(.uniform) const TintUbo, .{
        .name = "tintUbo",
        .decoration = .{ .descriptor = .{ .set = 0, .binding = 0 } },
    });
    const tex = @extern(*addrspace(.constant) const SampledImg2D, .{
        .name = "tex",
        .decoration = .{ .descriptor = .{ .set = 1, .binding = 0 } },
    });
    const in_uv = @extern(*addrspace(.input) const Vec2, .{ .name = "inUv", .decoration = .{ .location = 0 } });
    const out_col = @extern(*addrspace(.output) Vec4, .{ .name = "outCol", .decoration = .{ .location = 0 } });

    fn main() callconv(.{ .spirv_fragment = .{} }) void {
        const texel = std.spirv.imageSampleImplicitLod(tex, in_uv.*);
        out_col.* = texel * ubo.tint;
    }
};

const blur_frag_stage = struct {
    const ubo = @extern(*addrspace(.uniform) const BlurUbo, .{
        .name = "blurUbo",
        .decoration = .{ .descriptor = .{ .set = 0, .binding = 0 } },
    });
    const tex = @extern(*addrspace(.constant) const SampledImg2D, .{
        .name = "tex",
        .decoration = .{ .descriptor = .{ .set = 1, .binding = 0 } },
    });
    const in_uv = @extern(*addrspace(.input) const Vec2, .{ .name = "inUv", .decoration = .{ .location = 0 } });
    const out_col = @extern(*addrspace(.output) Vec4, .{ .name = "outCol", .decoration = .{ .location = 0 } });

    fn main() callconv(.{ .spirv_fragment = .{} }) void {
        const uv = in_uv.*;
        const step_xy = Vec2{ ubo.dir_step_sigma[0], ubo.dir_step_sigma[1] };
        const w0 = ubo.weights[0];
        const w1 = ubo.weights[1];
        const c0 = std.spirv.imageSampleImplicitLod(tex, uv);
        const cp1 = std.spirv.imageSampleImplicitLod(tex, uv + step_xy);
        const cm1 = std.spirv.imageSampleImplicitLod(tex, uv - step_xy);
        out_col.* = c0 * @as(Vec4, @splat(w0)) + (cp1 + cm1) * @as(Vec4, @splat(w1));
    }
};

const foil_frag_stage = struct {
    const art = @extern(*addrspace(.constant) const SampledImg2D, .{
        .name = "art",
        .decoration = .{ .descriptor = .{ .set = 2, .binding = 0 } },
    });
    const mask = @extern(*addrspace(.constant) const SampledImg2D, .{
        .name = "mask",
        .decoration = .{ .descriptor = .{ .set = 2, .binding = 1 } },
    });
    const ubo = @extern(*addrspace(.uniform) const FoilUbo, .{
        .name = "foilUbo",
        .decoration = .{ .descriptor = .{ .set = 3, .binding = 0 } },
    });
    const in_uv = @extern(*addrspace(.input) const Vec2, .{ .name = "inUv", .decoration = .{ .location = 0 } });
    const out_col = @extern(*addrspace(.output) Vec4, .{ .name = "outCol", .decoration = .{ .location = 0 } });

    fn main() callconv(.{ .spirv_fragment = .{} }) void {
        const uv = in_uv.*;
        const base = std.spirv.imageSampleImplicitLod(art, uv);
        const mask_r = std.spirv.imageSampleImplicitLod(mask, uv)[0];

        const pt_tilt = ubo.pointer_tilt;
        const sz_str = ubo.size_strength_phase;
        const tint_op = ubo.tint_opacity;

        const delta = uv - Vec2{ pt_tilt[0], pt_tilt[1] };
        const stripe = dot2(delta, Vec2{ 0.8, 0.6 }) + pt_tilt[3] * 0.2;
        const width = @max(fwidth(stripe), @as(f32, 0.001));
        const glow = 1.0 - smoothstep(0.0, 0.12 + width, @abs(stripe));
        const amount = clamp01(mask_r * glow * sz_str[2]);

        const base_rgb = Vec3{ base[0], base[1], base[2] };
        const base_a = base[3];
        const premul_tint = Vec3{ tint_op[0], tint_op[1], tint_op[2] } * @as(Vec3, @splat(base_a));
        const rgb = mix3(base_rgb, premul_tint, amount);
        const op = clamp01(tint_op[3]);
        out_col.* = Vec4{ rgb[0], rgb[1], rgb[2], base_a } * @as(Vec4, @splat(op));
    }
};

comptime {
    if (std.mem.eql(u8, stage_opts.stage, "fullscreen_vert")) {
        @export(&fullscreen_vert_stage.main, .{ .name = "main" });
    } else if (std.mem.eql(u8, stage_opts.stage, "card_frag")) {
        @export(&card_frag_stage.main, .{ .name = "main" });
    } else if (std.mem.eql(u8, stage_opts.stage, "solid_color_frag")) {
        @export(&solid_color_frag_stage.main, .{ .name = "main" });
    } else if (std.mem.eql(u8, stage_opts.stage, "rounded_rect_frag")) {
        @export(&rounded_rect_frag_stage.main, .{ .name = "main" });
    } else if (std.mem.eql(u8, stage_opts.stage, "textured_quad_frag")) {
        @export(&textured_quad_frag_stage.main, .{ .name = "main" });
    } else if (std.mem.eql(u8, stage_opts.stage, "blur_frag")) {
        @export(&blur_frag_stage.main, .{ .name = "main" });
    } else if (std.mem.eql(u8, stage_opts.stage, "foil_frag")) {
        @export(&foil_frag_stage.main, .{ .name = "foil_main" });
    } else {
        @compileError("unknown zer0 standalone shader stage: " ++ stage_opts.stage);
    }
}
