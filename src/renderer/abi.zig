//! Compile-time-verified `std140` uniform block ABIs and vertex/instance
//! layouts matching `src/spirv/shaders.zig` and `spec/44-material-abi.md`.
//! All structs are `extern`, 16-byte lane-aligned, free of pointers, and free
//! of uninitialized padding bytes.
const std = @import("std");
const spirv = @import("../spirv/root.zig");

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
/// Up to 2 nested axis-aligned rounded clips in top-left physical px.
pub const ClipUniforms = extern struct {
    clip0: [4]f32 = .{ 0, 0, 0, 0 }, // (center_x, center_y, half_w, half_h)
    clip1: [4]f32 = .{ 0, 0, 0, 0 }, // (center_x, center_y, half_w, half_h)
    radii: [4]f32 = .{ 0, 0, 0, 0 }, // (r0_px, r1_px, active_count, 0)

    pub fn eql(a: ClipUniforms, b: ClipUniforms) bool {
        return std.mem.eql(f32, &a.clip0, &b.clip0) and
            std.mem.eql(f32, &a.clip1, &b.clip1) and
            std.mem.eql(f32, &a.radii, &b.radii);
    }
};

/// Bounded per-vertex UI primitive record (80 bytes, top-left physical px).
/// Locations match `spirv.shaders.buildUiQuadVert`.
pub const UiVertex = extern struct {
    pos: [2]f32, // loc 0: top-left physical framebuffer pixels
    uv: [2]f32, // loc 1: local/atlas UV
    color: [4]f32, // loc 2: linear premultiplied RGBA
    params: [4]f32, // loc 3: (radius_px, border_w_px, shadow_sigma_px, mode)
    rect_local: [4]f32, // loc 4: (center_x, center_y, half_w, half_h) in physical px
    clip_rrect: [4]f32 = .{ 0, 0, 0, 0 }, // unused reserved for future rounded clip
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
    spirv.types.assertStd140(GradientUniforms, 64);
    spirv.types.assertStd140(FrameUniforms, 16);
    spirv.types.assertStd140(ClipUniforms, 48);
    if (@offsetOf(ClipUniforms, "clip1") != 16) @compileError("ClipUniforms clip1 offset");
    if (@offsetOf(ClipUniforms, "radii") != 32) @compileError("ClipUniforms radii offset");
    if (@sizeOf(UiVertex) != 80) @compileError("UiVertex ABI size");
    if (@offsetOf(UiVertex, "uv") != 8) @compileError("UiVertex uv offset");
    if (@offsetOf(UiVertex, "color") != 16) @compileError("UiVertex color offset");
    if (@offsetOf(UiVertex, "params") != 32) @compileError("UiVertex params offset");
    if (@offsetOf(UiVertex, "rect_local") != 48) @compileError("UiVertex rect_local offset");
    if (@offsetOf(UiVertex, "clip_rrect") != 64) @compileError("UiVertex clip_rrect offset");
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
