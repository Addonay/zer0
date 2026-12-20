//! Pure-Zig shader & pipeline cache deduplicating `gpu.Shader` / `gpu.Pipeline`
//! handles by full attachment `TargetSignature` (color format, depth format,
//! sample count), blend mode, vertex layout kind, and shader handle.
//! Reserves storage before registration / destroys newly created GPU objects
//! on failure so no handles leak. Rejects unsupported blend modes explicitly.
const std = @import("std");
const utils = @import("../utils/root.zig");
const gpu = @import("../gpu/root.zig");
const spirv = @import("../spirv/root.zig");
const scene = @import("../scene/root.zig");
const abi = @import("abi.zig");

pub const TargetSignature = struct {
    color_format: gpu.PixelFormat,
    depth_format: gpu.PixelFormat = .none,
    sample_count: u8 = 1,

    pub fn fromSwapchain(
        sc: gpu.Swapchain,
        default_color: gpu.PixelFormat,
        default_depth: gpu.PixelFormat,
        default_samples: u8,
    ) TargetSignature {
        return .{
            .color_format = sc.color_format orelse default_color,
            .depth_format = sc.depth_format orelse default_depth,
            .sample_count = if (sc.sample_count) |s| @intCast(s) else default_samples,
        };
    }

    pub fn eql(a: TargetSignature, b: TargetSignature) bool {
        return a.color_format == b.color_format and
            a.depth_format == b.depth_format and
            a.sample_count == b.sample_count;
    }
};

pub const LayoutKind = enum(u8) {
    fullscreen = 0,
    ui_quad = 1,
};

pub const PipelineKey = struct {
    shader_id: u64,
    target: TargetSignature,
    blend_mode: scene.color_space.BlendMode,
    layout: LayoutKind,

    pub fn hash(self: PipelineKey) u64 {
        var h = utils.hash.Hasher.init(utils.hash.default_seed);
        h.writeInt(self.shader_id);
        h.writeInt(@intFromEnum(self.target.color_format));
        h.writeInt(@intFromEnum(self.target.depth_format));
        h.writeInt(self.target.sample_count);
        h.writeInt(@intFromEnum(self.blend_mode));
        h.writeInt(@intFromEnum(self.layout));
        return h.final();
    }
};

pub fn resolveBlend(mode: scene.color_space.BlendMode) error{UnsupportedBlendMode}!?gpu.Blend {
    return switch (mode) {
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
        else => error.UnsupportedBlendMode,
    };
}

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
    /// Reserves list slot before creating the GPU object so OOM cannot leak.
    pub fn createSpirvShader(
        self: *PipelineCache,
        dev: *gpu.Device,
        vert_spv: []align(4) const u8,
        frag_spv: []align(4) const u8,
        desc_override: gpu.ShaderDesc,
    ) !gpu.Shader {
        _ = try spirv.validator.validate(self.allocator, std.mem.bytesAsSlice(u32, vert_spv));
        _ = try spirv.validator.validate(self.allocator, std.mem.bytesAsSlice(u32, frag_spv));
        try self.shaders.ensureUnusedCapacity(self.allocator, 1);

        var desc = desc_override;
        desc.stages = .{ .render = .{
            .vertex = .{ .code = .{ .bytecode = vert_spv }, .entry = desc_override.stages.render.vertex.entry orelse "main" },
            .fragment = .{ .code = .{ .bytecode = frag_spv }, .entry = desc_override.stages.render.fragment.entry orelse "main" },
        } };
        const sh = try dev.createShader(desc);
        self.shaders.appendAssumeCapacity(sh);
        self.spirv_bytes_compiled += vert_spv.len + frag_spv.len;
        return sh;
    }

    /// Look up or create a pipeline matched exactly to `target`.
    /// Destroys the GPU pipeline if map insertion fails.
    pub fn getOrCreatePipeline(
        self: *PipelineCache,
        dev: *gpu.Device,
        shader: gpu.Shader,
        target: TargetSignature,
        blend_mode: scene.color_space.BlendMode,
        layout: LayoutKind,
    ) !gpu.Pipeline {
        const key = (PipelineKey{
            .shader_id = @intFromEnum(shader),
            .target = target,
            .blend_mode = blend_mode,
            .layout = layout,
        }).hash();
        if (self.pipelines.get(key)) |existing| {
            self.hits += 1;
            return existing;
        }
        const blend_cfg = try resolveBlend(blend_mode);
        try self.pipelines.ensureUnusedCapacity(self.allocator, 1);

        const vb_layouts = [_]gpu.VertexBufferLayout{
            .{ .stride = @sizeOf(abi.UiVertex), .step = .per_vertex },
        };
        const v_attrs = [_]gpu.VertexAttr{
            .{ .format = .float2, .buffer = 0, .offset = @offsetOf(abi.UiVertex, "pos") },
            .{ .format = .float2, .buffer = 0, .offset = @offsetOf(abi.UiVertex, "uv") },
            .{ .format = .float4, .buffer = 0, .offset = @offsetOf(abi.UiVertex, "color") },
            .{ .format = .float4, .buffer = 0, .offset = @offsetOf(abi.UiVertex, "params") },
            .{ .format = .float4, .buffer = 0, .offset = @offsetOf(abi.UiVertex, "rect_local") },
        };

        const desc: gpu.PipelineDesc = switch (layout) {
            .fullscreen => .{
                .shader = shader,
                .colors = &.{.{ .format = target.color_format, .blend = blend_cfg }},
                .depth = .{ .format = target.depth_format },
                .sample_count = target.sample_count,
            },
            .ui_quad => .{
                .shader = shader,
                .vertex_buffers = &vb_layouts,
                .vertex_attrs = &v_attrs,
                .colors = &.{.{ .format = target.color_format, .blend = blend_cfg }},
                .depth = .{ .format = target.depth_format },
                .sample_count = target.sample_count,
            },
        };
        const pipe = try dev.createPipeline(desc);
        errdefer dev.destroy(pipe);
        self.pipelines.putAssumeCapacity(key, pipe);
        self.misses += 1;
        return pipe;
    }
};

test "pipeline cache separates depth vs depthless signatures and rejects unsupported blends" {
    var dev = try gpu.Device.init(std.testing.allocator, .{
        .backend = .dummy,
        .defaults = .{ .color_format = .rgba8, .depth_format = .depth },
    });
    defer dev.deinit();
    var cache = PipelineCache.init(std.testing.allocator);
    defer cache.deinit(&dev);

    const vs = try spirv.shaders.buildUiQuadVert(std.testing.allocator);
    defer std.testing.allocator.free(vs);
    const fs = try spirv.shaders.buildUiSolidFrag(std.testing.allocator);
    defer std.testing.allocator.free(fs);

    const sh = try cache.createSpirvShader(&dev, vs, fs, .{
        .stages = .{ .render = .{
            .vertex = .{ .code = .{ .bytecode = vs } },
            .fragment = .{ .code = .{ .bytecode = fs } },
        } },
        .uniform_blocks = &.{.{ .slot = 0, .stage = .vertex, .size = @sizeOf(abi.FrameUniforms) }},
    });
    const with_depth: TargetSignature = .{ .color_format = .rgba8, .depth_format = .depth, .sample_count = 1 };
    const no_depth: TargetSignature = .{ .color_format = .rgba8, .depth_format = .none, .sample_count = 1 };

    const p_depth = try cache.getOrCreatePipeline(&dev, sh, with_depth, .source_over, .ui_quad);
    const p_none = try cache.getOrCreatePipeline(&dev, sh, no_depth, .source_over, .ui_quad);
    try std.testing.expect(p_depth != p_none);
    try std.testing.expectEqual(@as(u64, 2), cache.misses);
    try std.testing.expectEqual(p_depth, try cache.getOrCreatePipeline(&dev, sh, with_depth, .source_over, .ui_quad));
    try std.testing.expectEqual(@as(u64, 1), cache.hits);
    try std.testing.expectError(error.UnsupportedBlendMode, cache.getOrCreatePipeline(&dev, sh, no_depth, .multiply, .ui_quad));
}

test "pipeline cache leaks zero GPU handles under allocation failure injection" {
    var dev = try gpu.Device.init(std.testing.allocator, .{
        .backend = .dummy,
        .defaults = .{ .color_format = .rgba8, .depth_format = .none },
    });
    defer dev.deinit();

    var failing = std.testing.FailingAllocator.init(std.testing.allocator, .{ .fail_index = 0 });
    var cache = PipelineCache.init(failing.allocator());
    defer cache.deinit(&dev);

    const vs = try spirv.shaders.buildUiQuadVert(std.testing.allocator);
    defer std.testing.allocator.free(vs);
    const fs = try spirv.shaders.buildUiSolidFrag(std.testing.allocator);
    defer std.testing.allocator.free(fs);

    try std.testing.expectError(error.OutOfMemory, cache.createSpirvShader(&dev, vs, fs, .{
        .stages = .{ .render = .{
            .vertex = .{ .code = .{ .bytecode = vs } },
            .fragment = .{ .code = .{ .bytecode = fs } },
        } },
        .uniform_blocks = &.{.{ .slot = 0, .stage = .vertex, .size = @sizeOf(abi.FrameUniforms) }},
    }));
    try std.testing.expectEqual(@as(usize, 0), cache.shaders.items.len);
}
