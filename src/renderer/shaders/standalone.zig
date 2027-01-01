//! Shaders that draw one thing each, for the materials and the probes.
//!
//! Stages:
//! - `fullscreen_vert`: 3-vertex fullscreen triangle (`std.spirv.vertex_index`)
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
