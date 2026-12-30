//! Compile-time-verified `std140` uniform block ABIs and vertex/instance
//! layouts matching `src/renderer/shaders.zig` and `spec/44-material-abi.md`.
//! All structs are `extern`, 16-byte lane-aligned, free of pointers, and free
//! of uninitialized padding bytes.
const std = @import("std");
const spirv = @import("gpu").spirv;

/// `spec/44-material-abi.md` `demo.foil` exact 48-byte ABI.
pub const FoilParams = extern struct {
    pointer_tilt: [4]f32, // (u, v, pitch, yaw)
    size_strength_phase: [4]f32, // (width, height, strength, phase)
    tint_opacity: [4]f32, // (tint_r, tint_g, tint_b, opacity)
};

pub const SolidColorUniforms = extern struct {
    color: [4]f32,
};

pub const RoundedRectUniforms = extern struct {
    rect_xywh: [4]f32,
    color_premul: [4]f32,
    radius_aa_pad: [4]f32, // (radius, aa_px, border_width, 0)
};

pub const TexturedQuadUniforms = extern struct {
    tint: [4]f32,
};

pub const BlurUniforms = extern struct {
    dir_step_sigma: [4]f32, // (dx, dy, sigma, 0)
    weights: [4]f32, // (w0, w1, w2, w3)
};

/// Separable 17-tap (9 hardware-bilinear fetches) 1D Gaussian blur kernel
/// matching `shaders.buildUiBlurFrag` (`set=0, binding=2`, 48 B std140).
pub const BlurKernelUniforms = extern struct {
    /// `(dir_x, dir_y, w0, 0)` where `dir_xy` is the 1-texel UV step along the pass axis.
    dir_w0: [4]f32,
    /// Bilinear tap offsets (in source texels) for symmetric pairs `(1,2), (3,4), (5,6), (7,8)`.
    offsets: [4]f32,
    /// Combined weights for each symmetric pair (applied to both `+offset` and `-offset`).
    weights: [4]f32,

    pub fn gaussian17(sigma: f32, dir_x: f32, dir_y: f32) BlurKernelUniforms {
        if (!(sigma > 1e-4) or !std.math.isFinite(sigma)) {
            return .{
                .dir_w0 = .{ dir_x, dir_y, 1.0, 0.0 },
                .offsets = .{ 1.0, 3.0, 5.0, 7.0 },
                .weights = .{ 0.0, 0.0, 0.0, 0.0 },
            };
        }
        const inv_2s2: f64 = 1.0 / (2.0 * @as(f64, sigma) * @as(f64, sigma));
        var g: [9]f64 = undefined;
        g[0] = 1.0;
        var sum: f64 = 1.0;
        for (1..9) |k| {
            const kf: f64 = @floatFromInt(k);
            g[k] = @exp(-(kf * kf) * inv_2s2);
            sum += 2.0 * g[k];
        }
        const inv_sum = 1.0 / sum;
        for (&g) |*v| v.* *= inv_sum;

        var offsets: [4]f32 = undefined;
        var weights: [4]f32 = undefined;
        for (0..4) |p| {
            const k1 = 2 * p + 1;
            const k2 = 2 * p + 2;
            const w = g[k1] + g[k2];
            weights[p] = @floatCast(w);
            offsets[p] = if (w > 1e-12)
                @floatCast((@as(f64, @floatFromInt(k1)) * g[k1] + @as(f64, @floatFromInt(k2)) * g[k2]) / w)
            else
                @floatFromInt(k1);
        }
        return .{
            .dir_w0 = .{ dir_x, dir_y, @floatCast(g[0]), 0.0 },
            .offsets = offsets,
            .weights = weights,
        };
    }
};

pub const GradientUniforms = extern struct {
    axis_xyxy: [4]f32,
    color_a: [4]f32,
    color_b: [4]f32,
    stops_pad: [4]f32,
};

pub const FrameUniforms = extern struct {
    viewport_scale: [4]f32, // (viewport_w_px, viewport_h_px, scale_factor, 0)
};

/// Fragment-stage nested rounded-clip uniform block (`set=0, binding=1`).
/// Each clip stores local bounds, corner radii (negative for continuous
/// corners), and the three rows of its inverse homography.
pub const ClipUniforms = extern struct {
    /// Per slot: rect, radii, inverse rows x, y and w.
    slots: [6][5][4]f32 = @splat(@splat(@splat(0))),

    pub fn eql(a: ClipUniforms, b: ClipUniforms) bool {
        return std.mem.eql(u8, std.mem.asBytes(&a), std.mem.asBytes(&b));
    }
};

/// Bounded per-vertex UI primitive record (80 bytes, top-left physical px).
/// Locations match `shaders.buildUiQuadVert`.
pub const UiVertex = extern struct {
    pos: [2]f32, // loc 0: top-left physical framebuffer pixels
    uv: [2]f32, // loc 1: local/atlas UV or (width/sigma, shape mode)
    color: [4]f32, // loc 2: linear premultiplied RGBA
    params: [4]f32, // loc 3: TL, TR, BR, BL radii for shape and image shaders
    rect_local: [4]f32, // loc 4: (center_x, center_y, half_w, half_h) in physical px
    /// loc 5: `(local_x, local_y, w, use_local)`. When `use_local` is 1 the
    /// shape shaders measure their SDF in this local frame instead of in
    /// window pixels, so a rotated or tilted quad keeps its own corners;
    /// `w` is the homogeneous divisor that makes the GPU interpolate the
    /// local point correctly under perspective.
    local: [4]f32 = .{ 0, 0, 1, 0 },
};

pub const VertexPosUvColor = extern struct {
    pos: [2]f32,
    uv: [2]f32,
    color: [4]f32,
};

pub const InstanceQuad = extern struct {
    rect: [4]f32,
    uv: [4]f32,
    color: [4]f32,
    radii: [4]f32,
    flags: [4]u32,
};

comptime {
    spirv.types.assertStd140(FoilParams, 48);
    if (@offsetOf(FoilParams, "tint_opacity") != 32) @compileError("foil ABI offset");
    spirv.types.assertStd140(SolidColorUniforms, 16);
    spirv.types.assertStd140(RoundedRectUniforms, 48);
    spirv.types.assertStd140(TexturedQuadUniforms, 16);
    spirv.types.assertStd140(BlurUniforms, 32);
    spirv.types.assertStd140(BlurKernelUniforms, 48);
    spirv.types.assertStd140(GradientUniforms, 64);
    spirv.types.assertStd140(FrameUniforms, 16);
    spirv.types.assertStd140(ClipUniforms, 480);
    if (@sizeOf(UiVertex) != 80) @compileError("UiVertex ABI size");
    if (@offsetOf(UiVertex, "uv") != 8) @compileError("UiVertex uv offset");
    if (@offsetOf(UiVertex, "color") != 16) @compileError("UiVertex color offset");
    if (@offsetOf(UiVertex, "params") != 32) @compileError("UiVertex params offset");
    if (@offsetOf(UiVertex, "rect_local") != 48) @compileError("UiVertex rect_local offset");
    if (@offsetOf(UiVertex, "local") != 64) @compileError("UiVertex local offset");
    if (@sizeOf(VertexPosUvColor) != 32) @compileError("vertex ABI size");
    if (@sizeOf(InstanceQuad) != 80) @compileError("instance quad ABI size");
}

test "GPU ABI structs match spec/44 offsets and std140 alignment" {
    const fp: FoilParams align(16) = .{
        .pointer_tilt = .{ 0.5, 0.5, 0.1, -0.1 },
        .size_strength_phase = .{ 300, 420, 0.8, 0.2 },
        .tint_opacity = .{ 1.0, 0.86, 0.7, 1.0 },
    };
    try std.testing.expectEqual(@as(usize, 48), std.mem.asBytes(&fp).len);
    try std.testing.expectEqual(@as(usize, 32), @offsetOf(FoilParams, "tint_opacity"));
    try std.testing.expectEqual(@as(usize, 0), @intFromPtr(&fp) % 16);
}

test "BlurKernelUniforms.gaussian17 conserves energy and stays bounded for all sigma" {
    const sigmas = [_]f32{ 0.0, -1.0, 0.25, 1.0, 2.0, 3.5, 8.0 };
    for (sigmas) |s| {
        const k = BlurKernelUniforms.gaussian17(s, 0.01, 0.0);
        var total: f32 = k.dir_w0[2];
        for (0..4) |i| {
            try std.testing.expect(std.math.isFinite(k.offsets[i]));
            try std.testing.expect(std.math.isFinite(k.weights[i]));
            try std.testing.expect(k.weights[i] >= 0.0);
            try std.testing.expect(k.offsets[i] >= @as(f32, @floatFromInt(2 * i + 1)) - 1e-4);
            try std.testing.expect(k.offsets[i] <= @as(f32, @floatFromInt(2 * i + 2)) + 1e-4);
            total += 2.0 * k.weights[i];
        }
        try std.testing.expectApproxEqAbs(@as(f32, 1.0), total, 1e-5);
    }
}
