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
