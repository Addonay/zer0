//! Pure-Zig shader & pipeline cache deduplicating `gpu.Shader` / `gpu.Pipeline`
//! handles by full attachment `TargetSignature` (color format, depth format,
//! sample count), blend mode, vertex layout kind, and shader handle.
//! Reserves storage before registration / destroys newly created GPU objects
//! on failure so no handles leak. Rejects unsupported blend modes explicitly.
const std = @import("std");
const utils = @import("../utils/root.zig");
const gpu = @import("gpu");
const shaders = @import("shaders.zig");
const spirv = gpu.spirv;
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
        h.writeInt(@backingInt(self.target.color_format));
        h.writeInt(@backingInt(self.target.depth_format));
        h.writeInt(self.target.sample_count);
        h.writeInt(@backingInt(self.blend_mode));
        h.writeInt(@backingInt(self.layout));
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

const CachedPipeline = struct {
    shader_id: u64,
    pipeline: gpu.Pipeline,
};

pub const PipelineCache = struct {
    allocator: std.mem.Allocator,
    pipelines: std.AutoHashMapUnmanaged(u64, CachedPipeline) = .empty,
    shaders: std.ArrayList(gpu.Shader) = .empty,
    hits: u64 = 0,
    misses: u64 = 0,
    reloads: u64 = 0,
    evicted_pipelines: u64 = 0,
    spirv_bytes_compiled: usize = 0,

    pub fn init(allocator: std.mem.Allocator) PipelineCache {
        return .{ .allocator = allocator };
    }

    pub fn deinit(self: *PipelineCache, dev: *gpu.Device) void {
        var it = self.pipelines.valueIterator();
        while (it.next()) |entry| {
            if (entry.pipeline != .invalid) dev.destroy(entry.pipeline);
        }
        self.pipelines.deinit(self.allocator);
        for (self.shaders.items) |s| {
            if (s != .invalid) dev.destroy(s);
        }
        self.shaders.deinit(self.allocator);
        self.* = undefined;
    }

    /// Destroy and remove every cached pipeline referencing `old_shader`, then
    /// destroy and untrack `old_shader` itself. Caller must ensure GPU idle
    /// (`ctx.wait_idle()`) on active Vulkan swapchains before calling.
    pub fn evictShader(self: *PipelineCache, dev: *gpu.Device, old_shader: gpu.Shader) void {
        if (old_shader == .invalid) return;
        const sid: u64 = @backingInt(old_shader);
        while (true) {
            var victim_key: ?u64 = null;
            var it = self.pipelines.iterator();
            while (it.next()) |entry| {
                if (entry.value_ptr.shader_id == sid) {
                    victim_key = entry.key_ptr.*;
                    break;
                }
            }
            if (victim_key) |k| {
                if (self.pipelines.fetchRemove(k)) |removed| {
                    if (removed.value.pipeline != .invalid) dev.destroy(removed.value.pipeline);
                    self.evicted_pipelines += 1;
                }
            } else break;
        }
        for (self.shaders.items, 0..) |s, i| {
            if (s == old_shader) {
                _ = self.shaders.swapRemove(i);
                break;
            }
        }
        dev.destroy(old_shader);
    }

    /// Transactional shader hot-reload: validates and builds the replacement
    /// SPIR-V shader FIRST; only after creation succeeds are `old_shader` and
    /// its dependent pipelines evicted. On validation or compile failure,
    /// `old_shader` and all live pipelines remain completely untouched.
    pub fn replaceSpirvShader(
        self: *PipelineCache,
        dev: *gpu.Device,
        old_shader: gpu.Shader,
        vert_spv: []align(4) const u8,
        frag_spv: []align(4) const u8,
        desc_override: gpu.ShaderDesc,
    ) !gpu.Shader {
        const next = try self.createSpirvShader(dev, vert_spv, frag_spv, desc_override);
        self.evictShader(dev, old_shader);
        self.reloads += 1;
        return next;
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
        // On the web they only stand for the GLSL, see `build.zig`.
        const web = comptime @import("builtin").cpu.arch.isWasm();
        if (!web) {
            if (vert_spv.len < 20 or frag_spv.len < 20 or (vert_spv.len & 3) != 0 or (frag_spv.len & 3) != 0) {
                return error.InvalidSpirv;
            }
            _ = try spirv.validator.validate(self.allocator, std.mem.bytesAsSlice(u32, vert_spv));
            _ = try spirv.validator.validate(self.allocator, std.mem.bytesAsSlice(u32, frag_spv));
        }
        try self.shaders.ensureUnusedCapacity(self.allocator, 1);

        var desc = desc_override;
        desc.stages = .{ .render = .{
            .vertex = .{ .code = .{ .bytecode = vert_spv }, .entry = desc_override.stages.render.vertex.entry orelse "main" },
            .fragment = .{ .code = .{ .bytecode = frag_spv }, .entry = desc_override.stages.render.fragment.entry orelse "main" },
        } };
        // WebGL takes no SPIR-V.
        const sh = if (web or dev.backend() == .gles)
            try @import("shaders/glsl.zig").createShader(dev, frag_spv, desc)
        else
            try dev.createShader(desc);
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
        const sid: u64 = @backingInt(shader);
        const key = (PipelineKey{
            .shader_id = sid,
            .target = target,
            .blend_mode = blend_mode,
            .layout = layout,
        }).hash();
        if (self.pipelines.get(key)) |existing| {
            self.hits += 1;
            return existing.pipeline;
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
            .{ .format = .float4, .buffer = 0, .offset = @offsetOf(abi.UiVertex, "local") },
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
        self.pipelines.putAssumeCapacity(key, .{ .shader_id = sid, .pipeline = pipe });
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

    const vs = try shaders.buildUiQuadVert(std.testing.allocator);
    defer std.testing.allocator.free(vs);
    const fs = try shaders.buildUiSolidFrag(std.testing.allocator);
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

    const vs = try shaders.buildUiQuadVert(std.testing.allocator);
    defer std.testing.allocator.free(vs);
    const fs = try shaders.buildUiSolidFrag(std.testing.allocator);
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
