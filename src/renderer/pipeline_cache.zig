//! Pure-Zig shader & pipeline cache deduplicating `gpu.Shader` / `gpu.Pipeline`
//! handles by shader content hash, target pixel format, blend mode, and sample
//! count, while tracking creation stats separately from draw execution.
const std = @import("std");
const utils = @import("../utils/root.zig");
const gpu = @import("../gpu/root.zig");
const spirv = @import("../spirv/root.zig");
const scene = @import("../scene/root.zig");

pub const PipelineKey = struct {
    shader_id: u64,
    color_format: gpu.PixelFormat,
    blend_mode: scene.color_space.BlendMode,
    sample_count: u8,

    pub fn hash(self: PipelineKey) u64 {
        var h = utils.hash.Hasher.init(utils.hash.default_seed);
        h.writeInt(self.shader_id);
        h.writeInt(@intFromEnum(self.color_format));
        h.writeInt(@intFromEnum(self.blend_mode));
        h.writeInt(self.sample_count);
        return h.final();
    }
};

pub const PipelineCache = struct {
    allocator: std.mem.Allocator,
    pipelines: std.AutoHashMapUnmanaged(u64, gpu.Pipeline) = .empty,
    shaders: std.ArrayList(gpu.Shader) = .empty,
    hits: u64 = 0,
    misses: u64 = 0,
    spirv_bytes_compiled: usize = 0,

    pub fn init(allocator: std.mem.Allocator) PipelineCache {
        return .{ .allocator = allocator };
    }

    pub fn deinit(self: *PipelineCache, dev: *gpu.Device) void {
        var it = self.pipelines.valueIterator();
        while (it.next()) |p| {
            if (p.* != .invalid) dev.destroy(p.*);
        }
        self.pipelines.deinit(self.allocator);
        for (self.shaders.items) |s| {
            if (s != .invalid) dev.destroy(s);
        }
        self.shaders.deinit(self.allocator);
        self.* = undefined;
    }

    /// Validate pure-Zig SPIR-V bytecode and create a tracked `gpu.Shader`.
    pub fn createSpirvShader(
        self: *PipelineCache,
        dev: *gpu.Device,
        vert_spv: []align(4) const u8,
        frag_spv: []align(4) const u8,
        desc_override: gpu.ShaderDesc,
    ) !gpu.Shader {
        // Validate both stages in pure Zig before submitting to any backend driver.
        _ = try spirv.validator.validate(self.allocator, std.mem.bytesAsSlice(u32, vert_spv));
        _ = try spirv.validator.validate(self.allocator, std.mem.bytesAsSlice(u32, frag_spv));

        var desc = desc_override;
        desc.stages = .{ .render = .{
            .vertex = .{ .code = .{ .bytecode = vert_spv }, .entry = desc_override.stages.render.vertex.entry orelse "main" },
            .fragment = .{ .code = .{ .bytecode = frag_spv }, .entry = desc_override.stages.render.fragment.entry orelse "main" },
        } };
        const sh = try dev.createShader(desc);
        try self.shaders.append(self.allocator, sh);
        self.spirv_bytes_compiled += vert_spv.len + frag_spv.len;
        return sh;
    }

    pub fn getOrCreatePipeline(
        self: *PipelineCache,
        dev: *gpu.Device,
        shader: gpu.Shader,
        color_format: gpu.PixelFormat,
        blend_mode: scene.color_space.BlendMode,
        sample_count: u8,
    ) !gpu.Pipeline {
        const key = (PipelineKey{
            .shader_id = @intFromEnum(shader),
            .color_format = color_format,
            .blend_mode = blend_mode,
            .sample_count = sample_count,
        }).hash();
        if (self.pipelines.get(key)) |existing| {
            self.hits += 1;
            return existing;
        }
        self.misses += 1;
        const blend_cfg: ?gpu.Blend = switch (blend_mode) {
            .source_over => .{
                .src_rgb = .one,
                .dst_rgb = .one_minus_src_alpha,
                .op_rgb = .add,
                .src_alpha = .one,
                .dst_alpha = .one_minus_src_alpha,
                .op_alpha = .add,
            },
            .plus_lighter => .{
                .src_rgb = .one,
                .dst_rgb = .one,
                .op_rgb = .add,
                .src_alpha = .one,
                .dst_alpha = .one,
                .op_alpha = .add,
            },
            else => null,
        };
        const pipe = try dev.createPipeline(.{
            .shader = shader,
            .colors = &.{.{ .format = color_format, .blend = blend_cfg }},
            .depth = .{ .format = .none },
            .sample_count = sample_count,
        });
        try self.pipelines.put(self.allocator, key, pipe);
        return pipe;
    }
};

test "pipeline cache validates pure-Zig SPIR-V and deduplicates pipeline creation" {
    var dev = try gpu.Device.init(std.testing.allocator, .{ .backend = .dummy });
    defer dev.deinit();
    var cache = PipelineCache.init(std.testing.allocator);
    defer cache.deinit(&dev);

    const vs = try spirv.shaders.buildFullscreenVert(std.testing.allocator);
    defer std.testing.allocator.free(vs);
    const fs = try spirv.shaders.buildSolidColorFrag(std.testing.allocator);
    defer std.testing.allocator.free(fs);

    const sh = try cache.createSpirvShader(&dev, vs, fs, .{
        .stages = .{ .render = .{
            .vertex = .{ .code = .{ .bytecode = vs } },
            .fragment = .{ .code = .{ .bytecode = fs } },
        } },
        .uniform_blocks = &.{.{ .slot = 0, .stage = .fragment, .size = @sizeOf(@import("abi.zig").SolidColorUniforms) }},
    });
    const p1 = try cache.getOrCreatePipeline(&dev, sh, .rgba8, .source_over, 1);
    const p2 = try cache.getOrCreatePipeline(&dev, sh, .rgba8, .source_over, 1);
    try std.testing.expectEqual(p1, p2);
    try std.testing.expectEqual(@as(u64, 1), cache.hits);
    try std.testing.expectEqual(@as(u64, 1), cache.misses);
    try std.testing.expect(cache.spirv_bytes_compiled > 0);
}
