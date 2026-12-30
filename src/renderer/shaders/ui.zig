//! Native Zig 0.17.1 `spirv32-vulkan` retained UI renderer shaders for `zer0`.
//! Compiled ahead-of-time by `build.zig` via `gpu.addZigShaderImport` — zero
//! GLSL and zero runtime SPIR-V assembly.
//!
//! Stages:
//! - `ui_quad_vert`: physical px -> Vulkan flipped-viewport NDC vertex shader
//! - `ui_solid_frag`: linear premultiplied solid fill + 6 nested rounded clips
//! - `ui_gradient_frag`: linear/radial/conic/4-corner mesh 8-stop gradient + corner SDF + clips
//! - `ui_shape_frag`: analytic SDF rounded-rect fill, border, & outer shadow + clips
//! - `ui_textured_frag`: separate Image2D+Sampler textured quad + corner SDF + clips
//! - `ui_glyph_frag`: R8 alpha-mask glyph + perceptual sRGB luminance compensation + clips
//! - `ui_blur_frag`: 17-tap (9 bilinear fetch) 1D Gaussian blur + corner SDF + clips
//! - `ui_downsample_frag`: 5-tap Dual-Kawase 2x prefilter downsample + clips
//! - `ui_foil_frag`: procedural holographic foil card + glare/iridescence/rim + clips
//! - `ui_material_foil_frag`: the spec/44 two-texture foil written as a
//!   `View.material` shader (art and mask textures, `FoilParams` at binding 2);
//!   the reference for writing custom materials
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
const Sampler = @SpirvType(.sampler);
const Combined2D = @SpirvType(.{ .sampled_image = Image2D });

const FrameUbo = extern struct {
    viewport_scale: Vec4 align(16),
};

const ClipSlot = extern struct {
    rect: Vec4 align(16),
    radii: Vec4 align(16),
    inv_x: Vec4 align(16),
    inv_y: Vec4 align(16),
    /// Third row of the inverse homography, `(0, 0, 1)` for flat clips.
    inv_w: Vec4 align(16),
};

const ClipUbo = extern struct {
    slots: [6]ClipSlot,
};

const GradientUbo = extern struct {
    data: [11]Vec4,
};

const BlurKernelUbo = extern struct {
    dir_w0: Vec4 align(16),
    offsets: Vec4 align(16),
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

inline fn mix4(a: Vec4, b: Vec4, t: f32) Vec4 {
    return a + (b - a) * @as(Vec4, @splat(t));
}

inline fn length2(v: Vec2) f32 {
    return @sqrt(v[0] * v[0] + v[1] * v[1]);
}

/// atan2 from arithmetic alone (about 1e-5 rad), since the shader target has
/// no inverse-trigonometry builtin.
inline fn atan2Approx(y: f32, x: f32) f32 {
    const ax = @abs(x);
    const ay = @abs(y);
    const a = @min(ax, ay) / @max(@max(ax, ay), @as(f32, 1e-20));
    const sq = a * a;
    var r = ((-0.0464964749 * sq + 0.15931422) * sq - 0.327622764) * sq * a + a;
    if (ay > ax) r = 1.57079637 - r;
    if (x < 0.0) r = 3.14159274 - r;
    if (y < 0.0) r = -r;
    return r;
}

/// erf from exp and sqrt (Abramowitz and Stegun 7.1.26-style, error about
/// 1e-4), for shadows whose edge is a blurred step as in CSS.
inline fn erfApprox(x: f32) f32 {
    const x2 = x * x;
    const a: f32 = 0.147;
    const t = @sqrt(1.0 - @exp(-x2 * (1.2732395 + a * x2) / (1.0 + a * x2)));
    return if (x < 0.0) -t else t;
}

inline fn cornerRadius(xy: Vec2, rect: Vec4, radii: Vec4) f32 {
    const pos_x = xy[0] > rect[0];
    const pos_y = xy[1] > rect[1];
    const top = if (pos_x) radii[1] else radii[0];
    const bottom = if (pos_x) radii[2] else radii[3];
    return if (pos_y) bottom else top;
}

/// Signed distance to a rounded rectangle. A negative `signed_radius` asks
/// for a continuous (squircle) corner of that size; carrying the flag in the
/// sign keeps the vertex format and the clip block unchanged.
inline fn roundedRectSdf(xy: Vec2, rect: Vec4, signed_radius: f32) f32 {
    const center = Vec2{ rect[0], rect[1] };
    const half_sz = Vec2{ rect[2], rect[3] };
    const p = @abs(xy - center);
    const continuous = signed_radius < 0.0;
    // A squircle's curve starts further from the corner than a circle of
    // the same nominal radius, as in Apple's continuous corners.
    const radius = if (continuous) @min(-signed_radius * 1.528, @min(half_sz[0], half_sz[1])) else signed_radius;
    const q = p - half_sz + @as(Vec2, @splat(radius));
    const q_pos = @max(q, Vec2{ 0.0, 0.0 });
    const out_d = if (continuous) superNorm5(q_pos) else length2(q_pos);
    const in_d = @min(@max(q[0], q[1]), @as(f32, 0.0));
    return (out_d + in_d) - radius;
}

/// `(x^5 + y^5)^(1/5)` for non-negative x, y: the superellipse whose
/// quarter is a continuous corner.
inline fn superNorm5(v: Vec2) f32 {
    const m = @max(@max(v[0], v[1]), @as(f32, 1e-20));
    const a = v[0] / m;
    const b = v[1] / m;
    const sum = a * a * a * a * a + b * b * b * b * b;
    return m * @exp(@log(sum) * 0.2);
}

inline fn roundedRectCov(xy: Vec2, rect: Vec4, radius: f32) f32 {
    return 1.0 - smoothstep(-0.5, 0.5, roundedRectSdf(xy, rect, radius));
}

inline fn applyNestedClips(clip_ubo: *addrspace(.uniform) const ClipUbo, col: Vec4) Vec4 {
    const fc = std.spirv.frag_coord;
    const fxy = Vec2{ fc[0], fc[1] };
    var clip_cov: f32 = 1.0;
    inline for (0..6) |s| {
        const slot = clip_ubo.slots[s];
        const enabled = slot.inv_x[3];
        if (enabled > 0.5) {
            const lx = slot.inv_x[0] * fxy[0] + slot.inv_x[1] * fxy[1] + slot.inv_x[2];
            const ly = slot.inv_y[0] * fxy[0] + slot.inv_y[1] * fxy[1] + slot.inv_y[2];
            const lw = slot.inv_w[0] * fxy[0] + slot.inv_w[1] * fxy[1] + slot.inv_w[2];
            const inv_lw = 1.0 / (if (@abs(lw) > 1e-6) lw else @as(f32, 1e-6));
            const local = Vec2{ lx * inv_lw, ly * inv_lw };
            const r = cornerRadius(local, slot.rect, slot.radii);
            clip_cov *= roundedRectCov(local, slot.rect, r);
        }
    }
    return col * @as(Vec4, @splat(clip_cov));
}

inline fn sampleSeparate2D(
    tex: *addrspace(.constant) const Image2D,
    smp: *addrspace(.constant) const Sampler,
    uv: Vec2,
) Vec4 {
    return asm volatile (
        \\%img_val = OpLoad %ImgTy %tex
        \\%smp_val = OpLoad %SmpTy %smp
        \\%comb    = OpSampledImage %CombTy %img_val %smp_val
        \\%ret     = OpImageSampleImplicitLod %Vec4 %comb %uv
        : [ret] "" (-> Vec4),
        : [ImgTy] "t" (Image2D),
          [SmpTy] "t" (Sampler),
          [CombTy] "t" (Combined2D),
          [Vec4] "t" (Vec4),
          [tex] "" (tex),
          [smp] "" (smp),
          [uv] "" (uv),
    );
}

const ui_quad_vert_stage = struct {
    const frame = @extern(*addrspace(.uniform) const FrameUbo, .{
        .name = "frame",
        .decoration = .{ .descriptor = .{ .set = 0, .binding = 0 } },
    });
    const in_pos = @extern(*addrspace(.input) const Vec2, .{ .name = "inPos", .decoration = .{ .location = 0 } });
    const in_uv = @extern(*addrspace(.input) const Vec2, .{ .name = "inUv", .decoration = .{ .location = 1 } });
    const in_col = @extern(*addrspace(.input) const Vec4, .{ .name = "inCol", .decoration = .{ .location = 2 } });
    const in_params = @extern(*addrspace(.input) const Vec4, .{ .name = "inParams", .decoration = .{ .location = 3 } });
    const in_rect = @extern(*addrspace(.input) const Vec4, .{ .name = "inRect", .decoration = .{ .location = 4 } });
    const in_local = @extern(*addrspace(.input) const Vec4, .{ .name = "inLocal", .decoration = .{ .location = 5 } });

    const out_uv = @extern(*addrspace(.output) Vec2, .{ .name = "outUv", .decoration = .{ .location = 0 } });
    const out_col = @extern(*addrspace(.output) Vec4, .{ .name = "outCol", .decoration = .{ .location = 1 } });
    const out_params = @extern(*addrspace(.output) Vec4, .{ .name = "outParams", .decoration = .{ .location = 2 } });
    const out_rect = @extern(*addrspace(.output) Vec4, .{ .name = "outRect", .decoration = .{ .location = 3 } });
    const out_local = @extern(*addrspace(.output) Vec2, .{ .name = "outLocal", .decoration = .{ .location = 4 } });

    fn main() callconv(.spirv_vertex) void {
        const pos = in_pos.*;
        const vp = frame.viewport_scale;
        const ux = pos[0] / vp[0];
        const uy = pos[1] / vp[1];
        const nx = ux * 2.0 - 1.0;
        // Vulkan backend flips viewport height negative, so NDC y=+1 is top edge.
        const ny = 1.0 - uy * 2.0;
        // Multiplying through by w leaves the position where it was but makes
        // every varying interpolate in the quad's own plane, which is what a
        // tilted card needs for its corners and texture.
        const loc = in_local.*;
        const w = if (loc[2] > 0.0) loc[2] else 1.0;
        std.spirv.position_out.* = .{ nx * w, ny * w, 0.0, w };
        out_local.* = if (loc[3] > 0.5) Vec2{ loc[0], loc[1] } else pos;
        out_uv.* = in_uv.*;
        out_col.* = in_col.*;
        out_params.* = in_params.*;
        out_rect.* = in_rect.*;
    }
};

const ui_solid_frag_stage = struct {
    const clip_ubo = @extern(*addrspace(.uniform) const ClipUbo, .{
        .name = "clipUbo",
        .decoration = .{ .descriptor = .{ .set = 0, .binding = 1 } },
    });
    const in_uv = @extern(*addrspace(.input) const Vec2, .{ .name = "inUv", .decoration = .{ .location = 0 } });
    const in_col = @extern(*addrspace(.input) const Vec4, .{ .name = "inCol", .decoration = .{ .location = 1 } });
    const in_params = @extern(*addrspace(.input) const Vec4, .{ .name = "inParams", .decoration = .{ .location = 2 } });
    const in_rect = @extern(*addrspace(.input) const Vec4, .{ .name = "inRect", .decoration = .{ .location = 3 } });
    const out_col = @extern(*addrspace(.output) Vec4, .{ .name = "outCol", .decoration = .{ .location = 0 } });

    fn main() callconv(.{ .spirv_fragment = .{} }) void {
        _ = in_uv;
        _ = in_params;
        _ = in_rect;
        out_col.* = applyNestedClips(clip_ubo, in_col.*);
    }
};

const ui_gradient_frag_stage = struct {
    const clip_ubo = @extern(*addrspace(.uniform) const ClipUbo, .{
        .name = "clipUbo",
        .decoration = .{ .descriptor = .{ .set = 0, .binding = 1 } },
    });
    const grad_ubo = @extern(*addrspace(.uniform) const GradientUbo, .{
        .name = "gradUbo",
        .decoration = .{ .descriptor = .{ .set = 0, .binding = 2 } },
    });
    const in_uv = @extern(*addrspace(.input) const Vec2, .{ .name = "inUv", .decoration = .{ .location = 0 } });
    const in_col = @extern(*addrspace(.input) const Vec4, .{ .name = "inCol", .decoration = .{ .location = 1 } });
    const in_params = @extern(*addrspace(.input) const Vec4, .{ .name = "inParams", .decoration = .{ .location = 2 } });
    const in_rect = @extern(*addrspace(.input) const Vec4, .{ .name = "inRect", .decoration = .{ .location = 3 } });
    const in_local = @extern(*addrspace(.input) const Vec2, .{ .name = "inLocal", .decoration = .{ .location = 4 } });
    const out_col = @extern(*addrspace(.output) Vec4, .{ .name = "outCol", .decoration = .{ .location = 0 } });

    fn main() callconv(.{ .spirv_fragment = .{} }) void {
        const uv = in_uv.*;
        const mode = grad_ubo.data[10][0];
        // Conic: the turn from the start angle, clockwise on screen (y down).
        const turn = (atan2Approx(uv[1], uv[0]) - grad_ubo.data[10][1]) * 0.159154943;
        const conic_t = turn - @floor(turn);
        const t = if (mode > 2.5) conic_t else if (mode > 0.5) length2(uv) else uv[0];

        var result = grad_ubo.data[0];
        var prev = grad_ubo.data[8][0];
        inline for (1..8) |i| {
            const pos = grad_ubo.data[8 + i / 4][i % 4];
            const safe = @max(pos - prev, @as(f32, 0.000001));
            const weight = clamp01((t - prev) / safe);
            result = mix4(result, grad_ubo.data[i], weight);
            prev = pos;
        }

        const top = mix4(grad_ubo.data[0], grad_ubo.data[1], uv[0]);
        const bottom = mix4(grad_ubo.data[3], grad_ubo.data[2], uv[0]);
        const mesh = mix4(top, bottom, uv[1]);
        const grad_col = if (mode > 1.5 and mode < 2.5) mesh else result;

        const xy = in_local.*;
        const rect = in_rect.*;
        const r = cornerRadius(xy, rect, in_params.*);
        const cov = roundedRectCov(xy, rect, r);
        // The vertex alpha scales the whole gradient: path coverage, or 1.
        out_col.* = applyNestedClips(clip_ubo, grad_col * @as(Vec4, @splat(cov * in_col.*[3])));
    }
};

const ui_shape_frag_stage = struct {
    const clip_ubo = @extern(*addrspace(.uniform) const ClipUbo, .{
        .name = "clipUbo",
        .decoration = .{ .descriptor = .{ .set = 0, .binding = 1 } },
    });
    const in_uv = @extern(*addrspace(.input) const Vec2, .{ .name = "inUv", .decoration = .{ .location = 0 } });
    const in_col = @extern(*addrspace(.input) const Vec4, .{ .name = "inCol", .decoration = .{ .location = 1 } });
    const in_params = @extern(*addrspace(.input) const Vec4, .{ .name = "inParams", .decoration = .{ .location = 2 } });
    const in_rect = @extern(*addrspace(.input) const Vec4, .{ .name = "inRect", .decoration = .{ .location = 3 } });
    const in_local = @extern(*addrspace(.input) const Vec2, .{ .name = "inLocal", .decoration = .{ .location = 4 } });
    const out_col = @extern(*addrspace(.output) Vec4, .{ .name = "outCol", .decoration = .{ .location = 0 } });

    fn main() callconv(.{ .spirv_fragment = .{} }) void {
        const fxy = in_local.*;
        const rloc = in_rect.*;
        const radius = cornerRadius(fxy, rloc, in_params.*);
        const style = in_uv.*;
        const border_or_sigma = style[0];
        const mode = style[1];

        const sdf = roundedRectSdf(fxy, rloc, radius);
        const cov_fill = 1.0 - smoothstep(-0.5, 0.5, sdf);

        const cov: f32 = if (mode > 3.5) blk: {
            // A blurred step across the shape's edge: half at the edge, as a
            // CSS box shadow. Mode 4 is inset (dark outside the moved, shrunk
            // shape, trimmed by the box's own clip), mode 5 outside.
            const sigma = @max(border_or_sigma, @as(f32, 0.001));
            const step = 0.5 + 0.5 * erfApprox(sdf * (0.70710678 / sigma));
            break :blk if (mode > 4.5) 1.0 - step else step;
        } else if (mode > 2.5) blk: {
            const sigma = @max(border_or_sigma, @as(f32, 0.001));
            const d_pos = @max(sdf, @as(f32, 0.0));
            break :blk @exp(-(d_pos * d_pos) / (2.0 * sigma * sigma));
        } else if (mode > 1.5) blk: {
            const inside_inner = 1.0 - smoothstep(-0.5, 0.5, sdf + border_or_sigma);
            break :blk clamp01(cov_fill - inside_inner);
        } else cov_fill;

        out_col.* = applyNestedClips(clip_ubo, in_col.* * @as(Vec4, @splat(cov)));
    }
};

const ui_textured_frag_stage = struct {
    const clip_ubo = @extern(*addrspace(.uniform) const ClipUbo, .{
        .name = "clipUbo",
        .decoration = .{ .descriptor = .{ .set = 0, .binding = 1 } },
    });
    const tex = @extern(*addrspace(.constant) const Image2D, .{
        .name = "tex",
        .decoration = .{ .descriptor = .{ .set = 1, .binding = 0 } },
    });
    const smp = @extern(*addrspace(.constant) const Sampler, .{
        .name = "smp",
        .decoration = .{ .descriptor = .{ .set = 1, .binding = 1 } },
    });
    const in_uv = @extern(*addrspace(.input) const Vec2, .{ .name = "inUv", .decoration = .{ .location = 0 } });
    const in_col = @extern(*addrspace(.input) const Vec4, .{ .name = "inCol", .decoration = .{ .location = 1 } });
    const in_params = @extern(*addrspace(.input) const Vec4, .{ .name = "inParams", .decoration = .{ .location = 2 } });
    const in_rect = @extern(*addrspace(.input) const Vec4, .{ .name = "inRect", .decoration = .{ .location = 3 } });
    const in_local = @extern(*addrspace(.input) const Vec2, .{ .name = "inLocal", .decoration = .{ .location = 4 } });
    const out_col = @extern(*addrspace(.output) Vec4, .{ .name = "outCol", .decoration = .{ .location = 0 } });

    fn main() callconv(.{ .spirv_fragment = .{} }) void {
        const texel = sampleSeparate2D(tex, smp, in_uv.*);
        const xy = in_local.*;
        const rect = in_rect.*;
        const r = cornerRadius(xy, rect, in_params.*);
        const cov = roundedRectCov(xy, rect, r);
        const tinted = texel * in_col.* * @as(Vec4, @splat(cov));
        out_col.* = applyNestedClips(clip_ubo, tinted);
    }
};

const ui_glyph_frag_stage = struct {
    const clip_ubo = @extern(*addrspace(.uniform) const ClipUbo, .{
        .name = "clipUbo",
        .decoration = .{ .descriptor = .{ .set = 0, .binding = 1 } },
    });
    const tex = @extern(*addrspace(.constant) const Image2D, .{
        .name = "tex",
        .decoration = .{ .descriptor = .{ .set = 1, .binding = 0 } },
    });
    const smp = @extern(*addrspace(.constant) const Sampler, .{
        .name = "smp",
        .decoration = .{ .descriptor = .{ .set = 1, .binding = 1 } },
    });
    const in_uv = @extern(*addrspace(.input) const Vec2, .{ .name = "inUv", .decoration = .{ .location = 0 } });
    const in_col = @extern(*addrspace(.input) const Vec4, .{ .name = "inCol", .decoration = .{ .location = 1 } });
    const in_params = @extern(*addrspace(.input) const Vec4, .{ .name = "inParams", .decoration = .{ .location = 2 } });
    const in_rect = @extern(*addrspace(.input) const Vec4, .{ .name = "inRect", .decoration = .{ .location = 3 } });
    const out_col = @extern(*addrspace(.output) Vec4, .{ .name = "outCol", .decoration = .{ .location = 0 } });

    fn main() callconv(.{ .spirv_fragment = .{} }) void {
        _ = in_rect;
        const texel = sampleSeparate2D(tex, smp, in_uv.*);
        const col = in_col.*;
        const cov = texel[0];
        const eff_cov: f32 = if (in_params.*[0] > 0.5) blk: {
            const safe_a = @max(col[3], @as(f32, 0.0001));
            const inv_a = 1.0 / safe_a;
            const y_raw = (col[0] * inv_a) * 0.2126 + (col[1] * inv_a) * 0.7152 + (col[2] * inv_a) * 0.0722;
            const luma = @sqrt(clamp01(y_raw));
            const w = smoothstep(0.15, 0.65, luma);
            break :blk cov * (1.0 + (1.0 - 2.0 * w) * (1.0 - cov));
        } else cov;
        out_col.* = applyNestedClips(clip_ubo, col * @as(Vec4, @splat(eff_cov)));
    }
};

const ui_blur_frag_stage = struct {
    const clip_ubo = @extern(*addrspace(.uniform) const ClipUbo, .{
        .name = "clipUbo",
        .decoration = .{ .descriptor = .{ .set = 0, .binding = 1 } },
    });
    const blur_ubo = @extern(*addrspace(.uniform) const BlurKernelUbo, .{
        .name = "blurUbo",
        .decoration = .{ .descriptor = .{ .set = 0, .binding = 2 } },
    });
    const tex = @extern(*addrspace(.constant) const Image2D, .{
        .name = "tex",
        .decoration = .{ .descriptor = .{ .set = 1, .binding = 0 } },
    });
    const smp = @extern(*addrspace(.constant) const Sampler, .{
        .name = "smp",
        .decoration = .{ .descriptor = .{ .set = 1, .binding = 1 } },
    });
    const in_uv = @extern(*addrspace(.input) const Vec2, .{ .name = "inUv", .decoration = .{ .location = 0 } });
    const in_col = @extern(*addrspace(.input) const Vec4, .{ .name = "inCol", .decoration = .{ .location = 1 } });
    const in_params = @extern(*addrspace(.input) const Vec4, .{ .name = "inParams", .decoration = .{ .location = 2 } });
    const in_rect = @extern(*addrspace(.input) const Vec4, .{ .name = "inRect", .decoration = .{ .location = 3 } });
    const in_local = @extern(*addrspace(.input) const Vec2, .{ .name = "inLocal", .decoration = .{ .location = 4 } });
    const out_col = @extern(*addrspace(.output) Vec4, .{ .name = "outCol", .decoration = .{ .location = 0 } });

    fn main() callconv(.{ .spirv_fragment = .{} }) void {
        const uv = in_uv.*;
        const dir_w0 = blur_ubo.dir_w0;
        const offsets = blur_ubo.offsets;
        const weights = blur_ubo.weights;
        const dir_xy = Vec2{ dir_w0[0], dir_w0[1] };

        var sum = sampleSeparate2D(tex, smp, uv) * @as(Vec4, @splat(dir_w0[2]));
        inline for (0..4) |i| {
            const delta = dir_xy * @as(Vec2, @splat(offsets[i]));
            const s_pos = sampleSeparate2D(tex, smp, uv + delta);
            const s_neg = sampleSeparate2D(tex, smp, uv - delta);
            sum += (s_pos + s_neg) * @as(Vec4, @splat(weights[i]));
        }
        const tinted = sum * in_col.*;
        const xy = in_local.*;
        const rect = in_rect.*;
        const r = cornerRadius(xy, rect, in_params.*);
        const cov = roundedRectCov(xy, rect, r);
        out_col.* = applyNestedClips(clip_ubo, tinted * @as(Vec4, @splat(cov)));
    }
};

const ui_downsample_frag_stage = struct {
    const clip_ubo = @extern(*addrspace(.uniform) const ClipUbo, .{
        .name = "clipUbo",
        .decoration = .{ .descriptor = .{ .set = 0, .binding = 1 } },
    });
    const tex = @extern(*addrspace(.constant) const Image2D, .{
        .name = "tex",
        .decoration = .{ .descriptor = .{ .set = 1, .binding = 0 } },
    });
    const smp = @extern(*addrspace(.constant) const Sampler, .{
        .name = "smp",
        .decoration = .{ .descriptor = .{ .set = 1, .binding = 1 } },
    });
    const in_uv = @extern(*addrspace(.input) const Vec2, .{ .name = "inUv", .decoration = .{ .location = 0 } });
    const in_col = @extern(*addrspace(.input) const Vec4, .{ .name = "inCol", .decoration = .{ .location = 1 } });
    const in_params = @extern(*addrspace(.input) const Vec4, .{ .name = "inParams", .decoration = .{ .location = 2 } });
    const in_rect = @extern(*addrspace(.input) const Vec4, .{ .name = "inRect", .decoration = .{ .location = 3 } });
    const out_col = @extern(*addrspace(.output) Vec4, .{ .name = "outCol", .decoration = .{ .location = 0 } });

    fn main() callconv(.{ .spirv_fragment = .{} }) void {
        _ = in_rect;
        const uv = in_uv.*;
        const sx = in_params.*[0];
        const sy = in_params.*[1];
        var sum = sampleSeparate2D(tex, smp, uv) * @as(Vec4, @splat(0.5));
        sum += sampleSeparate2D(tex, smp, uv + Vec2{ -sx, -sy }) * @as(Vec4, @splat(0.125));
        sum += sampleSeparate2D(tex, smp, uv + Vec2{ sx, -sy }) * @as(Vec4, @splat(0.125));
        sum += sampleSeparate2D(tex, smp, uv + Vec2{ -sx, sy }) * @as(Vec4, @splat(0.125));
        sum += sampleSeparate2D(tex, smp, uv + Vec2{ sx, sy }) * @as(Vec4, @splat(0.125));
        out_col.* = applyNestedClips(clip_ubo, sum * in_col.*);
    }
};

const ui_foil_frag_stage = struct {
    const clip_ubo = @extern(*addrspace(.uniform) const ClipUbo, .{
        .name = "clipUbo",
        .decoration = .{ .descriptor = .{ .set = 0, .binding = 1 } },
    });
    const foil_ubo = @extern(*addrspace(.uniform) const FoilUbo, .{
        .name = "foilUbo",
        .decoration = .{ .descriptor = .{ .set = 0, .binding = 2 } },
    });
    const in_uv = @extern(*addrspace(.input) const Vec2, .{ .name = "inUv", .decoration = .{ .location = 0 } });
    const in_col = @extern(*addrspace(.input) const Vec4, .{ .name = "inCol", .decoration = .{ .location = 1 } });
    const in_params = @extern(*addrspace(.input) const Vec4, .{ .name = "inParams", .decoration = .{ .location = 2 } });
    const in_rect = @extern(*addrspace(.input) const Vec4, .{ .name = "inRect", .decoration = .{ .location = 3 } });
    const in_local = @extern(*addrspace(.input) const Vec2, .{ .name = "inLocal", .decoration = .{ .location = 4 } });
    const out_col = @extern(*addrspace(.output) Vec4, .{ .name = "outCol", .decoration = .{ .location = 0 } });

    fn main() callconv(.{ .spirv_fragment = .{} }) void {
        const fxy = in_local.*;
        const uv = in_uv.*;
        const col = in_col.*;
        const radius = in_params.*[0];
        const sdf = roundedRectSdf(fxy, in_rect.*, radius);
        const cov_card = 1.0 - smoothstep(-0.5, 0.5, sdf);

        const f_pt = foil_ubo.pointer_tilt;
        const f_sp = foil_ubo.size_strength_phase;
        const f_to = foil_ubo.tint_opacity;

        const d_uv = uv - Vec2{ f_pt[0], f_pt[1] };
        const d2 = d_uv[0] * d_uv[0] + d_uv[1] * d_uv[1];
        const glare_s = @exp(d2 * -6.0) * f_sp[2];

        const ph_base = (uv[0] + uv[1]) * 6.2831853 + (f_pt[2] - f_pt[3]) * 4.0 + f_sp[3];
        const sheen = Vec3{
            0.5 + 0.5 * @cos(ph_base),
            0.5 + 0.5 * @cos(ph_base + 2.0943951),
            0.5 + 0.5 * @cos(ph_base + 4.1887902),
        };
        const tint = Vec3{ f_to[0], f_to[1], f_to[2] };
        const irid_rgb = sheen * tint * @as(Vec3, @splat(0.28 * f_sp[2]));
        const glare_rgb = tint * @as(Vec3, @splat(glare_s * 0.55));
        const rim_rgb = tint * @as(Vec3, @splat(smoothstep(-6.0, 0.0, sdf) * 0.25));

        const base_rgb = Vec3{ col[0], col[1], col[2] };
        const lit = @min(@max(base_rgb + irid_rgb + glare_rgb + rim_rgb, Vec3{ 0, 0, 0 }), Vec3{ 1, 1, 1 });
        const alpha = cov_card * clamp01(f_to[3]);
        const foil_col = Vec4{ lit[0], lit[1], lit[2], 1.0 } * @as(Vec4, @splat(alpha));
        out_col.* = applyNestedClips(clip_ubo, foil_col);
    }
};

inline fn fwidth(x: f32) f32 {
    return asm volatile (
        \\%ret = OpFwidth %F32 %x
        : [ret] "" (-> f32),
        : [F32] "t" (f32),
          [x] "" (x),
    );
}

/// A custom material, as `View.material` runs it. Inputs are the UI quad's:
/// uv over the node (location 0), premultiplied tint (1), corner radii (2),
/// the SDF box (3) and the local point (4). Uniform blocks: frame at set 0
/// binding 0, clips at binding 1, the material's own at binding 2. Texture
/// `i` is at set 1, image binding `2i` and sampler binding `2i + 1`.
const ui_material_foil_frag_stage = struct {
    const clip_ubo = @extern(*addrspace(.uniform) const ClipUbo, .{
        .name = "clipUbo",
        .decoration = .{ .descriptor = .{ .set = 0, .binding = 1 } },
    });
    const foil_ubo = @extern(*addrspace(.uniform) const FoilUbo, .{
        .name = "foilUbo",
        .decoration = .{ .descriptor = .{ .set = 0, .binding = 2 } },
    });
    const art_tex = @extern(*addrspace(.constant) const Image2D, .{ .name = "artTex", .decoration = .{ .descriptor = .{ .set = 1, .binding = 0 } } });
    const art_smp = @extern(*addrspace(.constant) const Sampler, .{ .name = "artSmp", .decoration = .{ .descriptor = .{ .set = 1, .binding = 1 } } });
    const mask_tex = @extern(*addrspace(.constant) const Image2D, .{ .name = "maskTex", .decoration = .{ .descriptor = .{ .set = 1, .binding = 2 } } });
    const mask_smp = @extern(*addrspace(.constant) const Sampler, .{ .name = "maskSmp", .decoration = .{ .descriptor = .{ .set = 1, .binding = 3 } } });
    const in_uv = @extern(*addrspace(.input) const Vec2, .{ .name = "inUv", .decoration = .{ .location = 0 } });
    const in_col = @extern(*addrspace(.input) const Vec4, .{ .name = "inCol", .decoration = .{ .location = 1 } });
    const in_params = @extern(*addrspace(.input) const Vec4, .{ .name = "inParams", .decoration = .{ .location = 2 } });
    const in_rect = @extern(*addrspace(.input) const Vec4, .{ .name = "inRect", .decoration = .{ .location = 3 } });
    const in_local = @extern(*addrspace(.input) const Vec2, .{ .name = "inLocal", .decoration = .{ .location = 4 } });
    const out_col = @extern(*addrspace(.output) Vec4, .{ .name = "outCol", .decoration = .{ .location = 0 } });

    fn main() callconv(.{ .spirv_fragment = .{} }) void {
        const uv = in_uv.*;
        const base = sampleSeparate2D(art_tex, art_smp, uv);
        const mask_r = sampleSeparate2D(mask_tex, mask_smp, uv)[0];
        const pt_tilt = foil_ubo.pointer_tilt;
        const sz_str = foil_ubo.size_strength_phase;
        const tint_op = foil_ubo.tint_opacity;
        // A bright band across the card, moved by the pointer and tilt.
        const delta = uv - Vec2{ pt_tilt[0], pt_tilt[1] };
        const stripe = delta[0] * 0.8 + delta[1] * 0.6 + pt_tilt[3] * 0.2;
        const width = @max(fwidth(stripe), @as(f32, 0.001));
        const glow = 1.0 - smoothstep(0.0, 0.12 + width, @abs(stripe));
        const amount = clamp01(mask_r * glow * sz_str[2]);
        const base_a = base[3];
        const premul_tint = Vec4{ tint_op[0] * base_a, tint_op[1] * base_a, tint_op[2] * base_a, base_a };
        const lit = mix4(base, premul_tint, amount) * @as(Vec4, @splat(clamp01(tint_op[3])));
        const xy = in_local.*;
        const rect = in_rect.*;
        const cov = roundedRectCov(xy, rect, cornerRadius(xy, rect, in_params.*));
        out_col.* = applyNestedClips(clip_ubo, lit * in_col.* * @as(Vec4, @splat(cov)));
    }
};

comptime {
    if (std.mem.eql(u8, stage_opts.stage, "ui_quad_vert")) {
        @export(&ui_quad_vert_stage.main, .{ .name = "main" });
    } else if (std.mem.eql(u8, stage_opts.stage, "ui_solid_frag")) {
        @export(&ui_solid_frag_stage.main, .{ .name = "main" });
    } else if (std.mem.eql(u8, stage_opts.stage, "ui_gradient_frag")) {
        @export(&ui_gradient_frag_stage.main, .{ .name = "main" });
    } else if (std.mem.eql(u8, stage_opts.stage, "ui_shape_frag")) {
        @export(&ui_shape_frag_stage.main, .{ .name = "main" });
    } else if (std.mem.eql(u8, stage_opts.stage, "ui_textured_frag")) {
        @export(&ui_textured_frag_stage.main, .{ .name = "main" });
    } else if (std.mem.eql(u8, stage_opts.stage, "ui_glyph_frag")) {
        @export(&ui_glyph_frag_stage.main, .{ .name = "main" });
    } else if (std.mem.eql(u8, stage_opts.stage, "ui_blur_frag")) {
        @export(&ui_blur_frag_stage.main, .{ .name = "main" });
    } else if (std.mem.eql(u8, stage_opts.stage, "ui_downsample_frag")) {
        @export(&ui_downsample_frag_stage.main, .{ .name = "main" });
    } else if (std.mem.eql(u8, stage_opts.stage, "ui_foil_frag")) {
        @export(&ui_foil_frag_stage.main, .{ .name = "main" });
    } else if (std.mem.eql(u8, stage_opts.stage, "ui_material_foil_frag")) {
        @export(&ui_material_foil_frag_stage.main, .{ .name = "main" });
    } else {
        @compileError("unknown zer0 ui shader stage: " ++ stage_opts.stage);
    }
}
