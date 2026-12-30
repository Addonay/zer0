//! Native Zig `spirv32-vulkan` built-in shader library for `zer0`.
//!
//! All shaders are authored in Zig (`src/renderer/shaders/ui.zig` and
//! `src/renderer/shaders/standalone.zig`) and compiled ahead-of-time by
//! `build.zig` via `gpu.addZigShaderImport` — zero GLSL, zero precompiled
//! binary blobs, and zero runtime SPIR-V assembly overhead.
const std = @import("std");
const gpu = @import("gpu");
const spirv = gpu.spirv;
const spec = spirv.spec;
const validator = spirv.validator;
const reflect = spirv.reflect;
const abi = @import("abi.zig");

// Zero-allocation AOT-compiled SPIR-V bytecode slices (4-byte aligned).
pub const ui_quad_vert align(4) = @embedFile("spv_ui_quad_vert").*;
pub const ui_solid_frag align(4) = @embedFile("spv_ui_solid_frag").*;
pub const ui_gradient_frag align(4) = @embedFile("spv_ui_gradient_frag").*;
pub const ui_shape_frag align(4) = @embedFile("spv_ui_shape_frag").*;
pub const ui_textured_frag align(4) = @embedFile("spv_ui_textured_frag").*;
pub const ui_glyph_frag align(4) = @embedFile("spv_ui_glyph_frag").*;
pub const ui_blur_frag align(4) = @embedFile("spv_ui_blur_frag").*;
pub const ui_downsample_frag align(4) = @embedFile("spv_ui_downsample_frag").*;
pub const ui_foil_frag align(4) = @embedFile("spv_ui_foil_frag").*;
/// The two-texture foil as a `View.material` shader, for tests and as an example.
pub const ui_material_foil_frag align(4) = @embedFile("spv_ui_material_foil_frag").*;

pub const fullscreen_vert align(4) = @embedFile("spv_fullscreen_vert").*;
pub const card_frag align(4) = @embedFile("spv_card_frag").*;
pub const solid_color_frag align(4) = @embedFile("spv_solid_color_frag").*;
pub const rounded_rect_frag align(4) = @embedFile("spv_rounded_rect_frag").*;
pub const textured_quad_frag align(4) = @embedFile("spv_textured_quad_frag").*;
pub const blur_frag align(4) = @embedFile("spv_blur_frag").*;
pub const foil_frag align(4) = @embedFile("spv_foil_frag").*;

fn dupeAligned(allocator: std.mem.Allocator, bytes: []align(4) const u8) ![]align(4) u8 {
    const out = try allocator.alignedAlloc(u8, .@"4", bytes.len);
    @memcpy(out, bytes);
    return out;
}

// Backwards-compatible allocating builders returning copies of the AOT-compiled SPIR-V.
pub fn buildUiQuadVert(allocator: std.mem.Allocator) ![]align(4) u8 {
    return dupeAligned(allocator, &ui_quad_vert);
}
pub fn buildUiSolidFrag(allocator: std.mem.Allocator) ![]align(4) u8 {
    return dupeAligned(allocator, &ui_solid_frag);
}
pub fn buildGradientFrag(allocator: std.mem.Allocator) ![]align(4) u8 {
    return dupeAligned(allocator, &ui_gradient_frag);
}
pub fn buildUiShapeFrag(allocator: std.mem.Allocator) ![]align(4) u8 {
    return dupeAligned(allocator, &ui_shape_frag);
}
pub fn buildUiSampledFrag(allocator: std.mem.Allocator, alpha_mask_only: bool) ![]align(4) u8 {
    return dupeAligned(allocator, if (alpha_mask_only) &ui_glyph_frag else &ui_textured_frag);
}
pub fn buildUiBlurFrag(allocator: std.mem.Allocator) ![]align(4) u8 {
    return dupeAligned(allocator, &ui_blur_frag);
}
pub fn buildUiDownsampleFrag(allocator: std.mem.Allocator) ![]align(4) u8 {
    return dupeAligned(allocator, &ui_downsample_frag);
}
pub fn buildUiFoilFrag(allocator: std.mem.Allocator) ![]align(4) u8 {
    return dupeAligned(allocator, &ui_foil_frag);
}
pub fn buildFullscreenVert(allocator: std.mem.Allocator) ![]align(4) u8 {
    return dupeAligned(allocator, &fullscreen_vert);
}
pub fn buildCardFrag(allocator: std.mem.Allocator) ![]align(4) u8 {
    return dupeAligned(allocator, &card_frag);
}
pub fn buildSolidColorFrag(allocator: std.mem.Allocator) ![]align(4) u8 {
    return dupeAligned(allocator, &solid_color_frag);
}
pub fn buildRoundedRectFrag(allocator: std.mem.Allocator) ![]align(4) u8 {
    return dupeAligned(allocator, &rounded_rect_frag);
}
pub fn buildTexturedQuadFrag(allocator: std.mem.Allocator) ![]align(4) u8 {
    return dupeAligned(allocator, &textured_quad_frag);
}
pub fn buildBlurFrag(allocator: std.mem.Allocator) ![]align(4) u8 {
    return dupeAligned(allocator, &blur_frag);
}
pub fn buildFoilFrag(allocator: std.mem.Allocator) ![]align(4) u8 {
    return dupeAligned(allocator, &foil_frag);
}

test "all native Zig SPIR-V shaders pass structural validator, reflection, and Host-ABI checks" {
    const alloc = std.testing.allocator;
    const all = [_]struct { name: []const u8, bytes: []align(4) const u8, model: spec.ExecutionModel, entry: []const u8 }{
        .{ .name = "ui_quad_vert", .bytes = &ui_quad_vert, .model = .vertex, .entry = "main" },
        .{ .name = "ui_solid_frag", .bytes = &ui_solid_frag, .model = .fragment, .entry = "main" },
        .{ .name = "ui_gradient_frag", .bytes = &ui_gradient_frag, .model = .fragment, .entry = "main" },
        .{ .name = "ui_shape_frag", .bytes = &ui_shape_frag, .model = .fragment, .entry = "main" },
        .{ .name = "ui_textured_frag", .bytes = &ui_textured_frag, .model = .fragment, .entry = "main" },
        .{ .name = "ui_glyph_frag", .bytes = &ui_glyph_frag, .model = .fragment, .entry = "main" },
        .{ .name = "ui_blur_frag", .bytes = &ui_blur_frag, .model = .fragment, .entry = "main" },
        .{ .name = "ui_downsample_frag", .bytes = &ui_downsample_frag, .model = .fragment, .entry = "main" },
        .{ .name = "ui_foil_frag", .bytes = &ui_foil_frag, .model = .fragment, .entry = "main" },
        .{ .name = "ui_material_foil_frag", .bytes = &ui_material_foil_frag, .model = .fragment, .entry = "main" },
        .{ .name = "fullscreen_vert", .bytes = &fullscreen_vert, .model = .vertex, .entry = "main" },
        .{ .name = "card_frag", .bytes = &card_frag, .model = .fragment, .entry = "main" },
        .{ .name = "solid_color_frag", .bytes = &solid_color_frag, .model = .fragment, .entry = "main" },
        .{ .name = "rounded_rect_frag", .bytes = &rounded_rect_frag, .model = .fragment, .entry = "main" },
        .{ .name = "textured_quad_frag", .bytes = &textured_quad_frag, .model = .fragment, .entry = "main" },
        .{ .name = "blur_frag", .bytes = &blur_frag, .model = .fragment, .entry = "main" },
        .{ .name = "foil_frag", .bytes = &foil_frag, .model = .fragment, .entry = "foil_main" },
    };

    for (all) |item| {
        const words = std.mem.bytesAsSlice(u32, item.bytes);
        const rep = try validator.validate(alloc, words);
        try std.testing.expectEqual(@as(usize, 1), rep.entry_point_count);
        try std.testing.expect(rep.function_count >= 1);

        var info = try reflect.reflect(alloc, words);
        defer info.deinit();
        try std.testing.expectEqual(item.model, info.entries.items[0].model);
        try std.testing.expectEqualStrings(item.entry, info.entries.items[0].name);
    }

    // Host-vs-SPIR-V uniform ABI verification across key renderer blocks.
    {
        var info = try reflect.reflect(alloc, std.mem.bytesAsSlice(u32, &ui_quad_vert));
        defer info.deinit();
        try spirv.checkModuleUniformAbi(abi.FrameUniforms, &info, 0, 0);
    }
    {
        var info = try reflect.reflect(alloc, std.mem.bytesAsSlice(u32, &ui_blur_frag));
        defer info.deinit();
        try spirv.checkModuleUniformAbi(abi.ClipUniforms, &info, 0, 1);
        try spirv.checkModuleUniformAbi(abi.BlurKernelUniforms, &info, 0, 2);
    }
    {
        var info = try reflect.reflect(alloc, std.mem.bytesAsSlice(u32, &ui_foil_frag));
        defer info.deinit();
        try spirv.checkModuleUniformAbi(abi.ClipUniforms, &info, 0, 1);
        try spirv.checkModuleUniformAbi(abi.FoilParams, &info, 0, 2);
    }
    {
        var info = try reflect.reflect(alloc, std.mem.bytesAsSlice(u32, &ui_material_foil_frag));
        defer info.deinit();
        try spirv.checkModuleUniformAbi(abi.ClipUniforms, &info, 0, 1);
        try spirv.checkModuleUniformAbi(abi.FoilParams, &info, 0, 2);
        for (0..4) |b| try std.testing.expect(info.findBinding(1, @intCast(b)) != null);
    }
    {
        var info = try reflect.reflect(alloc, std.mem.bytesAsSlice(u32, &rounded_rect_frag));
        defer info.deinit();
        try spirv.checkModuleUniformAbi(abi.RoundedRectUniforms, &info, 0, 0);
    }
    {
        // Verify spec/44 foil shader reflects exact descriptor sets 2 & 3 + FoilParams ABI.
        var info = try reflect.reflect(alloc, std.mem.bytesAsSlice(u32, &foil_frag));
        defer info.deinit();
        try std.testing.expect(info.findBinding(2, 0) != null); // art
        try std.testing.expect(info.findBinding(2, 1) != null); // mask
        try spirv.checkModuleUniformAbi(abi.FoilParams, &info, 3, 0);
    }
}
