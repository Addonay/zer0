//! Pure-Zig GPU renderer built on the standalone `gpu` package (`gpu`, `gpu.spirv`, `gpu.vulkan`) and `src/scene/`.
pub const shaders = @import("shaders.zig");
pub const abi = @import("abi.zig");
pub const uniform_ring = @import("uniform_ring.zig");
pub const atlas = @import("atlas.zig");
pub const material = @import("material.zig");
pub const pipeline_cache = @import("pipeline_cache.zig");
pub const gpu_renderer = @import("gpu_renderer.zig");
pub const text_system = @import("text_system.zig");
pub const uploads = @import("uploads.zig");
pub const frame_driver = @import("frame_driver.zig");

pub const FoilParams = abi.FoilParams;
pub const UniformRing = uniform_ring.UniformRing;
pub const TextureAtlas = atlas.TextureAtlas;
pub const MaterialRegistry = material.MaterialRegistry;
pub const PipelineCache = pipeline_cache.PipelineCache;
pub const GpuRenderer = gpu_renderer.GpuRenderer;
pub const Uploads = uploads.Uploads;
pub const TextEngine = text_system.TextEngine;
pub const ShapedLabel = text_system.ShapedLabel;

test {
    @import("std").testing.refAllDecls(@This());
}
