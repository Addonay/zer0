//! Pure-Zig GPU renderer connecting `gpu.spirv` (built-in binary SPIR-V 1.3
//! shaders with zero external compiler calls), `gpu` (`Device`/`Pass`),
//! and `src/scene/` (`SceneSnapshot` with real `TransformTree`, `ClipTree`,
//! nested rounded clips, and isolated offscreen opacity groups).
//!
//! Coordinate convention (single source of truth):
//! - `local_bounds` on each `PaintOp` are logical coordinates inside its `TransformId`.
//! - `TransformTree.ensureWorld` maps local corners to logical window coordinates.
//! - Multiplying by `snap.scale_factor` gives top-left physical framebuffer pixels.
//! - `shaders.buildUiQuadVert` maps top-left physical pixels to Vulkan's
//!   flipped-viewport NDC (`(-1, +1)` top-left, `(+1, -1)` bottom-right).
//!
//! Strict prepare-before-pass contract:
//! - ALL fallible work (transform resolution, clip scissor & rounded clip
//!   resolution, group stack balance checks, pooled offscreen group surface
//!   allocation, vertex buffer capacity checks, shader/pipeline lookup,
//!   unsupported-op checks) runs inside `prepareSnapshot` BEFORE `beginPass`.
//!   A failed prepare never opens, partially encodes, or commits a GPU pass.
const std = @import("std");
const gpu = @import("gpu");
const shaders = @import("shaders.zig");
const scene = @import("../scene/root.zig");
const abi = @import("abi.zig");
const pipeline_cache = @import("pipeline_cache.zig");

pub const TargetSignature = pipeline_cache.TargetSignature;

pub const TextureBinding = struct {
    view: gpu.View,
    sampler: gpu.Sampler,
};

pub const TextureResolver = struct {
    ctx: ?*anyopaque = null,
    resolve_fn: *const fn (ctx: ?*anyopaque, texture_id: u32) ?TextureBinding,
};

/// The caller owns these resources and slices until executePass returns.
/// Use the UI quad vertex layout and frame/clip uniform blocks 0 and 1.
pub const CustomMaterial = struct {
    pipeline: gpu.Pipeline,
    views: []const gpu.View = &.{},
    samplers: []const gpu.Sampler = &.{},
    uniforms: []const []const u8 = &.{}, // consecutive slots starting at 2
};

pub const CustomResolver = struct {
    ctx: ?*anyopaque = null,
    resolve: *const fn (?*anyopaque, scene.paint_record.PaintOp, TargetSignature) anyerror!?CustomMaterial,
};

pub const MaterialResolver = struct {
    ctx: ?*anyopaque = null,
    resolve_fn: *const fn (ctx: ?*anyopaque, pipeline_id: u16) ?abi.FoilParams,
};

const GradientBlock = [11][4]f32;
const max_blur_levels: usize = 6;

const BlurSurfaceEntry = struct {
    surface: GroupSurface,
    used: bool = false,
};

const BlurPrepared = union(enum) {
    textured: TextureBinding,
    vertical: struct {
        binding: TextureBinding,
        kernel: abi.BlurKernelUniforms,
    },
};

pub const DrawPacket = struct {
    gradient: ?GradientBlock = null,
    blur: ?abi.BlurKernelUniforms = null,
    custom: ?CustomMaterial = null,
    pipeline: gpu.Pipeline,
    scissor: gpu.Rect,
    clip_id: scene.ids.ClipId = scene.ids.ClipId.invalid(),
    clip_ubo: abi.ClipUniforms = .{},
    foil_ubo: ?abi.FoilParams = null,
    first_vertex: u32,
    vertex_count: u32,
    binding: ?TextureBinding = null,
};

pub const PassTarget = union(enum) {
    root,
    group: usize,
    blur_pyramid_a: usize,
    blur_pyramid_b: usize,
    blur_output: usize,
};

pub const PassPlan = struct {
    target: PassTarget = .root,
    width: u32,
    height: u32,
    clear_color: scene.color_space.LinearPremul,
    packet_start: usize,
    packet_len: usize,
};

pub const RenderStats = struct {
    frames_rendered: u64 = 0,
    passes_executed: u64 = 0,
    ops_recorded: u64 = 0,
    ops_culled_scissor: u64 = 0,
    ops_unsupported: u64 = 0,
    batches_emitted: u64 = 0,
    pipeline_changes: u64 = 0,
    draws_emitted: u64 = 0,
    vertices_uploaded: u64 = 0,
    spirv_bytes_emitted: usize = 0,
};

pub const PreparedFrame = struct {
    target: TargetSignature,
    viewport_w: u32,
    viewport_h: u32,
    scale_factor: f32,
    vertices: []const abi.UiVertex,
    packets: []const DrawPacket,
    passes: []const PassPlan,
    clear_color: scene.color_space.LinearPremul,
    ops_recorded: u64,
    ops_culled_scissor: u64,
    ops_unsupported: u64,

    /// A number for everything the GPU is told but the vertices, which
    /// `GpuRenderer.isShown` compares byte by byte: that is cheaper than
    /// hashing them, and stops at the first difference.
    pub fn fingerprint(self: *const PreparedFrame) u64 {
        var h = std.hash.Wyhash.init(0);
        hashValue(&h, self.target);
        hashValue(&h, .{ self.viewport_w, self.viewport_h, self.scale_factor, self.clear_color });
        hashValue(&h, self.vertices.len);
        hashValue(&h, self.packets);
        hashValue(&h, self.passes);
        return h.final();
    }
};

/// Whether all of a `T`'s bytes are its value's, with nothing between the
/// fields, so that it can be hashed in one piece.
fn isPlain(comptime T: type) bool {
    return switch (@typeInfo(T)) {
        .int => |info| info.bits == @sizeOf(T) * 8,
        .float => true,
        .array => |info| isPlain(info.child),
        .@"struct" => |info| blk: {
            if (info.layout != .@"extern") break :blk false;
            var size: usize = 0;
            inline for (info.field_types) |F| {
                if (!isPlain(F)) break :blk false;
                size += @sizeOf(F);
            }
            break :blk size == @sizeOf(T);
        },
        else => false,
    };
}

/// Field by field, as the bytes between fields can be anything, and in one
/// piece where there are none.
fn hashValue(h: *std.hash.Wyhash, value: anytype) void {
    const T = @TypeOf(value);
    if (comptime isPlain(T)) return h.update(std.mem.asBytes(&value));
    switch (@typeInfo(T)) {
        .int, .float, .bool, .@"enum" => h.update(std.mem.asBytes(&value)),
        .void => {},
        .optional => if (value) |some| {
            h.update(&.{1});
            hashValue(h, some);
        } else h.update(&.{0}),
        .array => |info| switch (@typeInfo(info.child)) {
            .int, .float => h.update(std.mem.asBytes(&value)),
            else => for (value) |item| hashValue(h, item),
        },
        .pointer => {
            hashValue(h, value.len);
            if (comptime isPlain(std.meta.Elem(T))) return h.update(std.mem.sliceAsBytes(value));
            for (value) |item| hashValue(h, item);
        },
        .@"struct" => |info| inline for (info.field_names) |name| {
            // Only for merging packets: it is another one in every scene.
            if (T == DrawPacket and comptime std.mem.eql(u8, name, "clip_id")) continue;
            hashValue(h, @field(value, name));
        },
        .@"union" => switch (value) {
            inline else => |payload, tag| {
                hashValue(h, tag);
                hashValue(h, payload);
            },
        },
        else => @compileError("no hash for " ++ @typeName(T)),
    }
}

pub const GroupSurface = struct {
    target: OffscreenTarget,
    sampled_view: gpu.View,

    pub fn init(dev: *gpu.Device, width: u32, height: u32, color_format: gpu.PixelFormat) !GroupSurface {
        return initFor(dev, width, height, .{ .color_format = color_format, .depth_format = .none, .sample_count = 1 });
    }

    fn initFor(dev: *gpu.Device, width: u32, height: u32, sig: TargetSignature) !GroupSurface {
        var target = try OffscreenTarget.init(dev, width, height, sig);
        errdefer target.deinit();
        const sampled_view = try dev.createView(.{ .texture = .{ .image = target.color_img } });
        return .{ .target = target, .sampled_view = sampled_view };
    }

    pub fn deinit(self: *GroupSurface) void {
        if (self.sampled_view != .invalid) self.target.dev.destroy(self.sampled_view);
        self.target.deinit();
        self.* = undefined;
    }
};

const PassBuild = struct {
    surface_idx: ?usize,
    target_sig: TargetSignature,
    clear_color: scene.color_space.LinearPremul,
    packets: std.ArrayList(DrawPacket) = .empty,

    fn deinit(self: *PassBuild, allocator: std.mem.Allocator) void {
        self.packets.deinit(allocator);
    }
};

const GroupFrame = struct {
    content_sigma: f32 = 0,
    pass_idx: usize,
    surface_idx: usize,
    opacity: f32,
    clip: scene.ids.ClipId,
    blend_mode: scene.color_space.BlendMode,
    bounds_px: ?scene.geometry.Rect = null,
};

pub const UiShaderSlot = enum(u8) {
    solid,
    gradient,
    shape,
    textured,
    glyph,
    blur,
    downsample,
    foil,

    pub fn fromFilename(name: []const u8) ?UiShaderSlot {
        if (std.mem.indexOf(u8, name, "ui_solid_frag") != null) return .solid;
        if (std.mem.indexOf(u8, name, "ui_gradient_frag") != null) return .gradient;
        if (std.mem.indexOf(u8, name, "ui_shape_frag") != null) return .shape;
        if (std.mem.indexOf(u8, name, "ui_textured_frag") != null) return .textured;
        if (std.mem.indexOf(u8, name, "ui_glyph_frag") != null) return .glyph;
        if (std.mem.indexOf(u8, name, "ui_blur_frag") != null) return .blur;
        if (std.mem.indexOf(u8, name, "ui_downsample_frag") != null) return .downsample;
        if (std.mem.indexOf(u8, name, "ui_foil_frag") != null) return .foil;
        return null;
    }
};

pub const GpuRenderer = struct {
    custom_materials: ?CustomResolver = null,
    allocator: std.mem.Allocator,
    dev: *gpu.Device,
    cache: pipeline_cache.PipelineCache,
    vbuf: gpu.Buffer,
    sampler_linear: gpu.Sampler,
    /// Hard pixels, for `ImageOptions.sampling = .nearest`.
    sampler_nearest: gpu.Sampler,
    max_vertices: usize,

    // Scratch buffers reused across frames (prepared strictly before beginPass).
    vertices: std.ArrayList(abi.UiVertex) = .empty,
    /// The vertices of the frame in the window, kept to compare the next one
    /// with (`isShown`). It and `vertices` trade places when a frame is shown.
    shown_vertices: std.ArrayList(abi.UiVertex) = .empty,
    packets: std.ArrayList(DrawPacket) = .empty,
    passes: std.ArrayList(PassPlan) = .empty,
    pass_builds_pool: std.ArrayList(PassBuild) = .empty,
    group_stack_scratch: std.ArrayList(GroupFrame) = .empty,

    // Reusable offscreen targets for isolated opacity groups & blur pyramids (rebuilt on resize/format change).
    group_targets: std.ArrayList(GroupSurface) = .empty,
    blur_pyramid_a: [max_blur_levels]?GroupSurface = @splat(null),
    blur_pyramid_b: [max_blur_levels]?GroupSurface = @splat(null),
    blur_outputs: std.ArrayList(BlurSurfaceEntry) = .empty,
    group_width: u32 = 0,
    group_height: u32 = 0,
    group_format: gpu.PixelFormat = .rgba8,

    // AOT-compiled native Zig SPIR-V bytecode (zero runtime allocations).
    vs_ui_quad: []align(4) const u8 = &shaders.ui_quad_vert,
    fs_ui_solid: []align(4) const u8 = &shaders.ui_solid_frag,
    fs_ui_shape: []align(4) const u8 = &shaders.ui_shape_frag,
    fs_ui_textured: []align(4) const u8 = &shaders.ui_textured_frag,
    fs_ui_glyph: []align(4) const u8 = &shaders.ui_glyph_frag,
    fs_ui_foil: []align(4) const u8 = &shaders.ui_foil_frag,

    // Compiled GPU shader handles.
    sh_gradient: gpu.Shader,
    fs_gradient: []align(4) const u8 = &shaders.ui_gradient_frag,
    sh_solid: gpu.Shader,
    sh_shape: gpu.Shader,
    sh_blur: gpu.Shader,
    fs_blur: []align(4) const u8 = &shaders.ui_blur_frag,
    sh_downsample: gpu.Shader,
    fs_downsample: []align(4) const u8 = &shaders.ui_downsample_frag,
    sh_textured: gpu.Shader,
    sh_glyph: gpu.Shader,
    sh_foil: gpu.Shader,

    materials: ?MaterialResolver = null,
    strict_ops: bool = false,
    stats: RenderStats = .{},

    pub fn init(allocator: std.mem.Allocator, dev: *gpu.Device, max_vertices: usize) !GpuRenderer {
        const cap = @max(max_vertices, 6);
        const vs_ui_quad: []align(4) const u8 = &shaders.ui_quad_vert;
        const fs_ui_solid: []align(4) const u8 = &shaders.ui_solid_frag;
        const fs_ui_shape: []align(4) const u8 = &shaders.ui_shape_frag;
        const fs_ui_textured: []align(4) const u8 = &shaders.ui_textured_frag;
        const fs_ui_glyph: []align(4) const u8 = &shaders.ui_glyph_frag;
        const fs_ui_foil: []align(4) const u8 = &shaders.ui_foil_frag;
        const fs_gradient: []align(4) const u8 = &shaders.ui_gradient_frag;
        const fs_blur: []align(4) const u8 = &shaders.ui_blur_frag;
        const fs_downsample: []align(4) const u8 = &shaders.ui_downsample_frag;

        var cache = pipeline_cache.PipelineCache.init(allocator);
        errdefer cache.deinit(dev);

        const ubos = [_]gpu.ShaderUniformBlock{
            .{ .slot = 0, .stage = .vertex, .size = @sizeOf(abi.FrameUniforms), .bindings = .{ .spirv = 0 } },
            .{ .slot = 1, .stage = .fragment, .size = @sizeOf(abi.ClipUniforms), .bindings = .{ .spirv = 1 } },
        };
        const foil_ubos = [_]gpu.ShaderUniformBlock{
            .{ .slot = 0, .stage = .vertex, .size = @sizeOf(abi.FrameUniforms), .bindings = .{ .spirv = 0 } },
            .{ .slot = 1, .stage = .fragment, .size = @sizeOf(abi.ClipUniforms), .bindings = .{ .spirv = 1 } },
            .{ .slot = 2, .stage = .fragment, .size = @sizeOf(abi.FoilParams), .bindings = .{ .spirv = 2 } },
        };
        const tex_views = [_]gpu.ShaderView{
            .{ .slot = 0, .stage = .fragment, .kind = .{ .texture = .{ .image_type = .@"2d", .sample_type = .float } }, .bindings = .{ .spirv = 0 } },
        };
        const tex_smps = [_]gpu.ShaderSampler{
            .{ .slot = 0, .stage = .fragment, .type = .filtering, .bindings = .{ .spirv = 1 } },
        };
        const tex_pairs = [_]gpu.TextureSamplerPair{
            .{ .stage = .fragment, .view = 0, .sampler = 0 },
        };

        const sh_gradient = try cache.createSpirvShader(dev, vs_ui_quad, fs_gradient, .{
            .stages = .{ .render = .{
                .vertex = .{ .code = .{ .bytecode = vs_ui_quad } },
                .fragment = .{ .code = .{ .bytecode = fs_gradient } },
            } },
            .uniform_blocks = &.{ ubos[0], ubos[1], .{ .slot = 2, .stage = .fragment, .size = @sizeOf(GradientBlock), .bindings = .{ .spirv = 2 } } },
            .label = "zer0_gradient",
        });
        const sh_solid = try cache.createSpirvShader(dev, vs_ui_quad, fs_ui_solid, .{
            .stages = .{ .render = .{
                .vertex = .{ .code = .{ .bytecode = vs_ui_quad } },
                .fragment = .{ .code = .{ .bytecode = fs_ui_solid } },
            } },
            .uniform_blocks = &ubos,
            .label = "zer0_ui_solid",
        });
        const sh_shape = try cache.createSpirvShader(dev, vs_ui_quad, fs_ui_shape, .{
            .stages = .{ .render = .{
                .vertex = .{ .code = .{ .bytecode = vs_ui_quad } },
                .fragment = .{ .code = .{ .bytecode = fs_ui_shape } },
            } },
            .uniform_blocks = &ubos,
            .label = "zer0_ui_shape",
        });
        const sh_blur = try cache.createSpirvShader(dev, vs_ui_quad, fs_blur, .{
            .stages = .{ .render = .{
                .vertex = .{ .code = .{ .bytecode = vs_ui_quad } },
                .fragment = .{ .code = .{ .bytecode = fs_blur } },
            } },
            .uniform_blocks = &.{ ubos[0], ubos[1], .{ .slot = 2, .stage = .fragment, .size = @sizeOf(abi.BlurKernelUniforms), .bindings = .{ .spirv = 2 } } },
            .views = &tex_views,
            .samplers = &tex_smps,
            .texture_sampler_pairs = &tex_pairs,
            .label = "zer0_ui_blur",
        });
        const sh_downsample = try cache.createSpirvShader(dev, vs_ui_quad, fs_downsample, .{
            .stages = .{ .render = .{
                .vertex = .{ .code = .{ .bytecode = vs_ui_quad } },
                .fragment = .{ .code = .{ .bytecode = fs_downsample } },
            } },
            .uniform_blocks = &ubos,
            .views = &tex_views,
            .samplers = &tex_smps,
            .texture_sampler_pairs = &tex_pairs,
            .label = "zer0_ui_downsample",
        });
        const sh_textured = try cache.createSpirvShader(dev, vs_ui_quad, fs_ui_textured, .{
            .stages = .{ .render = .{
                .vertex = .{ .code = .{ .bytecode = vs_ui_quad } },
                .fragment = .{ .code = .{ .bytecode = fs_ui_textured } },
            } },
            .uniform_blocks = &ubos,
            .views = &tex_views,
            .samplers = &tex_smps,
            .texture_sampler_pairs = &tex_pairs,
            .label = "zer0_ui_textured",
        });
        const sh_glyph = try cache.createSpirvShader(dev, vs_ui_quad, fs_ui_glyph, .{
            .stages = .{ .render = .{
                .vertex = .{ .code = .{ .bytecode = vs_ui_quad } },
                .fragment = .{ .code = .{ .bytecode = fs_ui_glyph } },
            } },
            .uniform_blocks = &ubos,
            .views = &tex_views,
            .samplers = &tex_smps,
            .texture_sampler_pairs = &tex_pairs,
            .label = "zer0_ui_glyph",
        });
        const sh_foil = try cache.createSpirvShader(dev, vs_ui_quad, fs_ui_foil, .{
            .stages = .{ .render = .{
                .vertex = .{ .code = .{ .bytecode = vs_ui_quad } },
                .fragment = .{ .code = .{ .bytecode = fs_ui_foil } },
            } },
            .uniform_blocks = &foil_ubos,
            .label = "zer0_ui_foil",
        });

        const vbuf = try dev.createBuffer(.{
            .size = cap * @sizeOf(abi.UiVertex),
            .usage = .{ .vertex = true, .writes = .transient },
            .label = "zer0_ui_vbuf",
        });
        errdefer dev.destroy(vbuf);

        const sampler_linear = try dev.createSampler(.{
            .min_filter = .linear,
            .mag_filter = .linear,
            .mipmap_filter = .nearest,
            .wrap_u = .clamp_to_edge,
            .wrap_v = .clamp_to_edge,
            .label = "zer0_ui_linear_clamp",
        });
        errdefer dev.destroy(sampler_linear);
        const sampler_nearest = try dev.createSampler(.{
            .min_filter = .nearest,
            .mag_filter = .nearest,
            .mipmap_filter = .nearest,
            .wrap_u = .clamp_to_edge,
            .wrap_v = .clamp_to_edge,
            .label = "zer0_ui_nearest_clamp",
        });

        return .{
            .allocator = allocator,
            .dev = dev,
            .cache = cache,
            .vbuf = vbuf,
            .sampler_linear = sampler_linear,
            .sampler_nearest = sampler_nearest,
            .max_vertices = cap,
            .vs_ui_quad = vs_ui_quad,
            .fs_ui_solid = fs_ui_solid,
            .fs_ui_shape = fs_ui_shape,
            .fs_ui_textured = fs_ui_textured,
            .fs_ui_glyph = fs_ui_glyph,
            .fs_ui_foil = fs_ui_foil,
            .sh_gradient = sh_gradient,
            .fs_gradient = fs_gradient,
            .sh_solid = sh_solid,
            .sh_shape = sh_shape,
            .sh_blur = sh_blur,
            .fs_blur = fs_blur,
            .sh_downsample = sh_downsample,
            .fs_downsample = fs_downsample,
            .sh_textured = sh_textured,
            .sh_glyph = sh_glyph,
            .sh_foil = sh_foil,
            .stats = .{
                .spirv_bytes_emitted = vs_ui_quad.len + fs_blur.len + fs_downsample.len + fs_gradient.len + fs_ui_solid.len + fs_ui_shape.len + fs_ui_textured.len + fs_ui_glyph.len + fs_ui_foil.len,
            },
        };
    }

    pub fn deinit(self: *GpuRenderer) void {
        self.releaseGroupTargets();
        self.group_targets.deinit(self.allocator);
        self.blur_outputs.deinit(self.allocator);
        for (self.pass_builds_pool.items) |*pb| pb.deinit(self.allocator);
        self.pass_builds_pool.deinit(self.allocator);
        self.group_stack_scratch.deinit(self.allocator);
        self.passes.deinit(self.allocator);
        self.vertices.deinit(self.allocator);
        self.shown_vertices.deinit(self.allocator);
        self.packets.deinit(self.allocator);
        if (self.sampler_linear != .invalid) self.dev.destroy(self.sampler_linear);
        if (self.sampler_nearest != .invalid) self.dev.destroy(self.sampler_nearest);
        if (self.vbuf != .invalid) self.dev.destroy(self.vbuf);
        self.cache.deinit(self.dev);
        self.* = undefined;
    }

    /// The device was lost: destroy every GPU object on it, keeping the CPU
    /// side (scratch lists, material resolvers) for `adoptGpu`.
    pub fn releaseGpu(self: *GpuRenderer) void {
        self.releaseGroupTargets();
        self.group_width = 0;
        self.group_height = 0;
        if (self.sampler_linear != .invalid) self.dev.destroy(self.sampler_linear);
        if (self.sampler_nearest != .invalid) self.dev.destroy(self.sampler_nearest);
        if (self.vbuf != .invalid) self.dev.destroy(self.vbuf);
        self.sampler_linear = .invalid;
        self.sampler_nearest = .invalid;
        self.vbuf = .invalid;
        self.cache.deinit(self.dev);
        self.cache = pipeline_cache.PipelineCache.init(self.allocator);
    }

    /// Build the shaders, buffers and samplers again on a new device after
    /// `releaseGpu`. Shaders come from the built-in bytecode: a slot changed
    /// with `reloadUiShader` has to be reloaded again.
    pub fn adoptGpu(self: *GpuRenderer, dev: *gpu.Device) !void {
        var fresh = try init(self.allocator, dev, self.max_vertices);
        self.cache.deinit(self.dev);
        self.dev = dev;
        self.cache = fresh.cache;
        self.vbuf = fresh.vbuf;
        self.sampler_linear = fresh.sampler_linear;
        self.sampler_nearest = fresh.sampler_nearest;
        inline for (.{ "vs_ui_quad", "fs_ui_solid", "fs_ui_shape", "fs_ui_textured", "fs_ui_glyph", "fs_ui_foil", "fs_gradient", "fs_blur", "fs_downsample", "sh_gradient", "sh_solid", "sh_shape", "sh_blur", "sh_downsample", "sh_textured", "sh_glyph", "sh_foil" }) |name| {
            @field(self, name) = @field(fresh, name);
        }
        // `fresh` owns no lists yet; its GPU objects now belong to `self`.
        fresh.cache = pipeline_cache.PipelineCache.init(self.allocator);
        fresh.vbuf = .invalid;
        fresh.sampler_linear = .invalid;
        fresh.sampler_nearest = .invalid;
        fresh.deinit();
    }

    /// Transactionally hot-reload one UI SPIR-V shader slot without recreating
    /// the window, swapchain, or unrelated pipelines. Caller must drain GPU
    /// queues (`ctx.wait_idle()`) before calling on an active Vulkan swapchain.
    pub fn reloadUiShader(
        self: *GpuRenderer,
        slot: UiShaderSlot,
        vert_spv_override: ?[]align(4) const u8,
        frag_spv: []align(4) const u8,
    ) !void {
        const vs = vert_spv_override orelse self.vs_ui_quad;
        const ubos = [_]gpu.ShaderUniformBlock{
            .{ .slot = 0, .stage = .vertex, .size = @sizeOf(abi.FrameUniforms), .bindings = .{ .spirv = 0 } },
            .{ .slot = 1, .stage = .fragment, .size = @sizeOf(abi.ClipUniforms), .bindings = .{ .spirv = 1 } },
        };
        const foil_ubos = [_]gpu.ShaderUniformBlock{
            .{ .slot = 0, .stage = .vertex, .size = @sizeOf(abi.FrameUniforms), .bindings = .{ .spirv = 0 } },
            .{ .slot = 1, .stage = .fragment, .size = @sizeOf(abi.ClipUniforms), .bindings = .{ .spirv = 1 } },
            .{ .slot = 2, .stage = .fragment, .size = @sizeOf(abi.FoilParams), .bindings = .{ .spirv = 2 } },
        };
        const grad_ubos = [_]gpu.ShaderUniformBlock{
            ubos[0],
            ubos[1],
            .{ .slot = 2, .stage = .fragment, .size = @sizeOf(GradientBlock), .bindings = .{ .spirv = 2 } },
        };
        const blur_ubos = [_]gpu.ShaderUniformBlock{
            ubos[0],
            ubos[1],
            .{ .slot = 2, .stage = .fragment, .size = @sizeOf(abi.BlurKernelUniforms), .bindings = .{ .spirv = 2 } },
        };
        const tex_views = [_]gpu.ShaderView{
            .{ .slot = 0, .stage = .fragment, .kind = .{ .texture = .{ .image_type = .@"2d", .sample_type = .float } }, .bindings = .{ .spirv = 0 } },
        };
        const tex_smps = [_]gpu.ShaderSampler{
            .{ .slot = 0, .stage = .fragment, .type = .filtering, .bindings = .{ .spirv = 1 } },
        };
        const tex_pairs = [_]gpu.TextureSamplerPair{
            .{ .stage = .fragment, .view = 0, .sampler = 0 },
        };

        const stages: @FieldType(gpu.ShaderDesc, "stages") = .{ .render = .{
            .vertex = .{ .code = .{ .bytecode = vs } },
            .fragment = .{ .code = .{ .bytecode = frag_spv } },
        } };

        switch (slot) {
            .solid => self.sh_solid = try self.cache.replaceSpirvShader(self.dev, self.sh_solid, vs, frag_spv, .{ .stages = stages, .uniform_blocks = &ubos, .label = "zer0_ui_solid" }),
            .gradient => self.sh_gradient = try self.cache.replaceSpirvShader(self.dev, self.sh_gradient, vs, frag_spv, .{ .stages = stages, .uniform_blocks = &grad_ubos, .label = "zer0_gradient" }),
            .shape => self.sh_shape = try self.cache.replaceSpirvShader(self.dev, self.sh_shape, vs, frag_spv, .{ .stages = stages, .uniform_blocks = &ubos, .label = "zer0_ui_shape" }),
            .textured => self.sh_textured = try self.cache.replaceSpirvShader(self.dev, self.sh_textured, vs, frag_spv, .{ .stages = stages, .uniform_blocks = &ubos, .views = &tex_views, .samplers = &tex_smps, .texture_sampler_pairs = &tex_pairs, .label = "zer0_ui_textured" }),
            .glyph => self.sh_glyph = try self.cache.replaceSpirvShader(self.dev, self.sh_glyph, vs, frag_spv, .{ .stages = stages, .uniform_blocks = &ubos, .views = &tex_views, .samplers = &tex_smps, .texture_sampler_pairs = &tex_pairs, .label = "zer0_ui_glyph" }),
            .blur => self.sh_blur = try self.cache.replaceSpirvShader(self.dev, self.sh_blur, vs, frag_spv, .{ .stages = stages, .uniform_blocks = &blur_ubos, .views = &tex_views, .samplers = &tex_smps, .texture_sampler_pairs = &tex_pairs, .label = "zer0_ui_blur" }),
            .downsample => self.sh_downsample = try self.cache.replaceSpirvShader(self.dev, self.sh_downsample, vs, frag_spv, .{ .stages = stages, .uniform_blocks = &ubos, .views = &tex_views, .samplers = &tex_smps, .texture_sampler_pairs = &tex_pairs, .label = "zer0_ui_downsample" }),
            .foil => self.sh_foil = try self.cache.replaceSpirvShader(self.dev, self.sh_foil, vs, frag_spv, .{ .stages = stages, .uniform_blocks = &foil_ubos, .label = "zer0_ui_foil" }),
        }
        self.stats.spirv_bytes_emitted += frag_spv.len;
    }

    fn releaseGroupTargets(self: *GpuRenderer) void {
        for (self.group_targets.items) |*gs| gs.deinit();
        self.group_targets.clearRetainingCapacity();
        for (&self.blur_pyramid_a) |*slot| {
            if (slot.*) |*gs| gs.deinit();
            slot.* = null;
        }
        for (&self.blur_pyramid_b) |*slot| {
            if (slot.*) |*gs| gs.deinit();
            slot.* = null;
        }
        for (self.blur_outputs.items) |*entry| entry.surface.deinit();
        self.blur_outputs.clearRetainingCapacity();
    }

    fn ensureBlurPyramid(self: *GpuRenderer, slot: *?GroupSurface, w: u32, h: u32, sig: TargetSignature) !void {
        if (slot.*) |*existing| {
            if (existing.target.width == w and existing.target.height == h and existing.target.signature.eql(sig)) return;
            const replacement = try GroupSurface.initFor(self.dev, w, h, sig);
            existing.deinit();
            existing.* = replacement;
            return;
        }
        slot.* = try GroupSurface.initFor(self.dev, w, h, sig);
    }

    fn acquireBlurOutput(self: *GpuRenderer, w: u32, h: u32, sig: TargetSignature) !usize {
        for (self.blur_outputs.items, 0..) |*entry, i| {
            if (!entry.used and entry.surface.target.width == w and entry.surface.target.height == h and entry.surface.target.signature.eql(sig)) {
                entry.used = true;
                return i;
            }
        }
        try self.blur_outputs.ensureUnusedCapacity(self.allocator, 1);
        var gs = try GroupSurface.initFor(self.dev, w, h, sig);
        errdefer gs.deinit();
        const idx = self.blur_outputs.items.len;
        self.blur_outputs.appendAssumeCapacity(.{ .surface = gs, .used = true });
        return idx;
    }

    fn emitSinglePass(self: *GpuRenderer, pass_target: PassTarget, w: u32, h: u32, clear: scene.color_space.LinearPremul, pkt: DrawPacket) !void {
        const start = self.packets.items.len;
        try self.packets.ensureUnusedCapacity(self.allocator, 1);
        try self.passes.ensureUnusedCapacity(self.allocator, 1);
        self.packets.appendAssumeCapacity(pkt);
        self.passes.appendAssumeCapacity(.{
            .target = pass_target,
            .width = w,
            .height = h,
            .clear_color = clear,
            .packet_start = start,
            .packet_len = 1,
        });
    }

    /// Run a ghost-free separable Gaussian blur with a 5-tap Dual-Kawase downsample pyramid
    /// whenever `sigma > 3.5` px. For small `sigma <= 3.5`, runs only the horizontal pass
    /// over `region_px` (+ vertical halo) and lets the caller fold the vertical pass directly
    /// into its destination pass with native corner radii.
    fn prepareBlur(
        self: *GpuRenderer,
        src_view: gpu.View,
        vp_w: u32,
        vp_h: u32,
        raw_sigma: f32,
        region_px: scene.geometry.Rect,
        blur_sig: TargetSignature,
    ) !BlurPrepared {
        const sigma: f32 = if (std.math.isFinite(raw_sigma) and raw_sigma > 0.0) raw_sigma else 0.0;
        if (sigma <= 0.05) {
            return .{ .textured = .{ .view = src_view, .sampler = self.sampler_linear } };
        }

        const vp_w_f: f32 = @floatFromInt(vp_w);
        const vp_h_f: f32 = @floatFromInt(vp_h);
        var k: usize = 0;
        var cur_w: u32 = vp_w;
        var cur_h: u32 = vp_h;
        while (k < max_blur_levels) {
            const sx = vp_w_f / @as(f32, @floatFromInt(cur_w));
            const sy = vp_h_f / @as(f32, @floatFromInt(cur_h));
            if (sigma / sx <= 3.5 and sigma / sy <= 3.5) break;
            if (cur_w <= 2 and cur_h <= 2) break;
            cur_w = @max(1, (cur_w + 1) / 2);
            cur_h = @max(1, (cur_h + 1) / 2);
            k += 1;
        }

        if (k == 0) {
            const out_idx = try self.acquireBlurOutput(vp_w, vp_h, blur_sig);
            const hx0 = @max(0.0, @floor(region_px.origin.x) - 1.0);
            const hy0 = @max(0.0, @floor(region_px.origin.y) - 9.0);
            const hx1 = @min(vp_w_f, @ceil(region_px.right()) + 1.0);
            const hy1 = @min(vp_h_f, @ceil(region_px.bottom()) + 9.0);
            const sx: i32 = @intFromFloat(hx0);
            const sy: i32 = @intFromFloat(hy0);
            const sw: i32 = @max(1, @min(@as(i32, @intCast(vp_w)) - sx, @as(i32, @intFromFloat(hx1 - hx0))));
            const sh: i32 = @max(1, @min(@as(i32, @intCast(vp_h)) - sy, @as(i32, @intFromFloat(hy1 - hy0))));
            const hw_f: f32 = @floatFromInt(sw);
            const hh_f: f32 = @floatFromInt(sh);
            const h_rect = scene.geometry.Rect.init(hx0, hy0, hw_f, hh_f);
            const h_uv = scene.geometry.Rect.init(hx0 / vp_w_f, hy0 / vp_h_f, hw_f / vp_w_f, hh_f / vp_h_f);
            const h_pipe = try self.cache.getOrCreatePipeline(self.dev, self.sh_blur, blur_sig, .source_over, .ui_quad);
            const h_first = try self.appendQuad(h_rect, h_uv, .white_opaque, @splat(0), .{ hx0 + hw_f * 0.5, hy0 + hh_f * 0.5, hw_f * 0.5, hh_f * 0.5 });
            try self.emitSinglePass(.{ .blur_output = out_idx }, vp_w, vp_h, .transparent, .{
                .blur = abi.BlurKernelUniforms.gaussian17(sigma, 1.0 / vp_w_f, 0.0),
                .pipeline = h_pipe,
                .scissor = .{ .x = sx, .y = sy, .width = sw, .height = sh },
                .first_vertex = h_first,
                .vertex_count = 6,
                .binding = .{ .view = src_view, .sampler = self.sampler_linear },
            });
            return .{ .vertical = .{
                .binding = .{ .view = self.blur_outputs.items[out_idx].surface.sampled_view, .sampler = self.sampler_linear },
                .kernel = abi.BlurKernelUniforms.gaussian17(sigma, 0.0, 1.0 / vp_h_f),
            } };
        }

        // Progressive 5-tap Dual-Kawase downsample to level k-1, then separable H + V Gaussian.
        var prev_view = src_view;
        var prev_w: u32 = vp_w;
        var prev_h: u32 = vp_h;
        const ds_pipe = try self.cache.getOrCreatePipeline(self.dev, self.sh_downsample, blur_sig, .source_over, .ui_quad);
        for (0..k) |lvl| {
            const dst_w: u32 = @max(1, (prev_w + 1) / 2);
            const dst_h: u32 = @max(1, (prev_h + 1) / 2);
            try self.ensureBlurPyramid(&self.blur_pyramid_a[lvl], dst_w, dst_h, blur_sig);
            const dst_wf: f32 = @floatFromInt(dst_w);
            const dst_hf: f32 = @floatFromInt(dst_h);
            const first = try self.appendQuad(
                scene.geometry.Rect.init(0, 0, dst_wf, dst_hf),
                scene.geometry.Rect.init(0, 0, 1, 1),
                .white_opaque,
                .{ 1.0 / @as(f32, @floatFromInt(prev_w)), 1.0 / @as(f32, @floatFromInt(prev_h)), 0, 0 },
                .{ dst_wf * 0.5, dst_hf * 0.5, dst_wf * 0.5, dst_hf * 0.5 },
            );
            try self.emitSinglePass(.{ .blur_pyramid_a = lvl }, dst_w, dst_h, .transparent, .{
                .pipeline = ds_pipe,
                .scissor = .{ .x = 0, .y = 0, .width = @intCast(dst_w), .height = @intCast(dst_h) },
                .first_vertex = first,
                .vertex_count = 6,
                .binding = .{ .view = prev_view, .sampler = self.sampler_linear },
            });
            prev_view = self.blur_pyramid_a[lvl].?.sampled_view;
            prev_w = dst_w;
            prev_h = dst_h;
        }

        // Subtract accumulated 5-tap downsample variance (~0.25 * (scale^2 - 1)) per axis so
        // total blur variance stays continuous across pyramid level transitions.
        const lvl = k - 1;
        const scale_x = vp_w_f / @as(f32, @floatFromInt(prev_w));
        const scale_y = vp_h_f / @as(f32, @floatFromInt(prev_h));
        const sigma_x = @sqrt(@max(0.0, sigma * sigma - 0.25 * (scale_x * scale_x - 1.0))) / scale_x;
        const sigma_y = @sqrt(@max(0.0, sigma * sigma - 0.25 * (scale_y * scale_y - 1.0))) / scale_y;

        try self.ensureBlurPyramid(&self.blur_pyramid_b[lvl], prev_w, prev_h, blur_sig);
        const out_idx = try self.acquireBlurOutput(prev_w, prev_h, blur_sig);
        const blur_pipe = try self.cache.getOrCreatePipeline(self.dev, self.sh_blur, blur_sig, .source_over, .ui_quad);
        const pw_f: f32 = @floatFromInt(prev_w);
        const ph_f: f32 = @floatFromInt(prev_h);
        const full_lvl = scene.geometry.Rect.init(0, 0, pw_f, ph_f);
        const full_uv = scene.geometry.Rect.init(0, 0, 1, 1);
        const full_rect = [4]f32{ pw_f * 0.5, ph_f * 0.5, pw_f * 0.5, ph_f * 0.5 };
        const lvl_scissor: gpu.Rect = .{ .x = 0, .y = 0, .width = @intCast(prev_w), .height = @intCast(prev_h) };

        const h_first = try self.appendQuad(full_lvl, full_uv, .white_opaque, @splat(0), full_rect);
        try self.emitSinglePass(.{ .blur_pyramid_b = lvl }, prev_w, prev_h, .transparent, .{
            .blur = abi.BlurKernelUniforms.gaussian17(sigma_x, 1.0 / pw_f, 0.0),
            .pipeline = blur_pipe,
            .scissor = lvl_scissor,
            .first_vertex = h_first,
            .vertex_count = 6,
            .binding = .{ .view = prev_view, .sampler = self.sampler_linear },
        });
        const v_first = try self.appendQuad(full_lvl, full_uv, .white_opaque, @splat(0), full_rect);
        try self.emitSinglePass(.{ .blur_output = out_idx }, prev_w, prev_h, .transparent, .{
            .blur = abi.BlurKernelUniforms.gaussian17(sigma_y, 0.0, 1.0 / ph_f),
            .pipeline = blur_pipe,
            .scissor = lvl_scissor,
            .first_vertex = v_first,
            .vertex_count = 6,
            .binding = .{ .view = self.blur_pyramid_b[lvl].?.sampled_view, .sampler = self.sampler_linear },
        });
        return .{ .textured = .{
            .view = self.blur_outputs.items[out_idx].surface.sampled_view,
            .sampler = self.sampler_linear,
        } };
    }

    fn ensureGroupSurface(self: *GpuRenderer, idx: usize, w: u32, h: u32, sig: TargetSignature) !void {
        const color_format = sig.color_format;
        if (self.group_width != w or self.group_height != h or self.group_format != color_format) {
            self.releaseGroupTargets();
            self.group_width = w;
            self.group_height = h;
            self.group_format = color_format;
        }
        while (self.group_targets.items.len <= idx) {
            var gs = try GroupSurface.initFor(self.dev, w, h, sig);
            errdefer gs.deinit();
            try self.group_targets.append(self.allocator, gs);
        }
        const surface = &self.group_targets.items[idx];
        if (!surface.target.signature.eql(sig)) {
            const replacement = try GroupSurface.initFor(self.dev, w, h, sig);
            surface.deinit();
            surface.* = replacement;
        }
    }

    fn finishPass(self: *GpuRenderer, pb: *const PassBuild, pass_target: PassTarget, w: u32, h: u32) !void {
        const start = self.packets.items.len;
        try self.packets.appendSlice(self.allocator, pb.packets.items);
        try self.passes.append(self.allocator, .{
            .target = pass_target,
            .width = w,
            .height = h,
            .clear_color = pb.clear_color,
            .packet_start = start,
            .packet_len = pb.packets.items.len,
        });
    }

    fn appendQuad(
        self: *GpuRenderer,
        world_rect: scene.geometry.Rect,
        uv: scene.geometry.Rect,
        color: scene.color_space.LinearPremul,
        params: [4]f32,
        sdf_rect_local: [4]f32,
    ) !u32 {
        if (self.vertices.items.len > std.math.maxInt(u32) - 6) return error.TooManyVertices;
        const first: u32 = @intCast(self.vertices.items.len);
        const x0 = world_rect.origin.x;
        const y0 = world_rect.origin.y;
        const x1 = world_rect.right();
        const y1 = world_rect.bottom();
        const uv_x0 = uv.origin.x;
        const uv_y0 = uv.origin.y;
        const uv_x1 = uv.right();
        const uv_y1 = uv.bottom();
        const col = [4]f32{ color.r, color.g, color.b, color.a };

        try self.vertices.appendSlice(self.allocator, &.{
            .{ .pos = .{ x0, y0 }, .uv = .{ uv_x0, uv_y0 }, .color = col, .params = params, .rect_local = sdf_rect_local },
            .{ .pos = .{ x1, y0 }, .uv = .{ uv_x1, uv_y0 }, .color = col, .params = params, .rect_local = sdf_rect_local },
            .{ .pos = .{ x1, y1 }, .uv = .{ uv_x1, uv_y1 }, .color = col, .params = params, .rect_local = sdf_rect_local },
            .{ .pos = .{ x0, y0 }, .uv = .{ uv_x0, uv_y0 }, .color = col, .params = params, .rect_local = sdf_rect_local },
            .{ .pos = .{ x1, y1 }, .uv = .{ uv_x1, uv_y1 }, .color = col, .params = params, .rect_local = sdf_rect_local },
            .{ .pos = .{ x0, y1 }, .uv = .{ uv_x0, uv_y1 }, .color = col, .params = params, .rect_local = sdf_rect_local },
        });
        return first;
    }

    /// Where one op's quad lands. Axis-aligned transforms draw straight in
    /// window pixels as before; anything rotated, sheared or projected draws
    /// the op's own local rectangle through the transform and hands the
    /// shaders local coordinates, so corners, borders and shadows keep their
    /// shape instead of filling the upright bounding box.
    const Placement = struct {
        world: scene.geometry.Mat4,
        scale: f32,
        aligned: bool,
        world_px: scene.geometry.Rect,
        local: scene.geometry.Rect,
        /// Device pixels per local unit in the frame the SDF is measured in.
        unit: f32,

        fn init(world: scene.geometry.Mat4, scale: f32, world_px: scene.geometry.Rect, local: scene.geometry.Rect) Placement {
            const aligned = world.isAxisAligned2D();
            return .{
                .world = world,
                .scale = scale,
                .aligned = aligned,
                .world_px = world_px,
                .local = local,
                .unit = if (aligned) scale else localUnit(world, local, scale),
            };
        }

        /// The SDF box `(centre_x, centre_y, half_w, half_h)` in shader units.
        fn box(self: Placement) scene.geometry.Rect {
            if (self.aligned) return self.world_px;
            const u = self.unit;
            return scene.geometry.Rect.init(self.local.origin.x * u, self.local.origin.y * u, self.local.size.width * u, self.local.size.height * u);
        }

        fn sdfRect(self: Placement) [4]f32 {
            const b = self.box();
            return .{ b.origin.x + b.size.width * 0.5, b.origin.y + b.size.height * 0.5, b.size.width * 0.5, b.size.height * 0.5 };
        }
    };

    /// Pixels per local unit at the centre of `local` under `world`: the
    /// square root of the Jacobian's determinant, so antialiasing widths and
    /// blur radii stay about one device pixel wide under rotation, scale and
    /// moderate perspective.
    fn localUnit(world: scene.geometry.Mat4, local: scene.geometry.Rect, scale: f32) f32 {
        const cx: f64 = local.origin.x + local.size.width * 0.5;
        const cy: f64 = local.origin.y + local.size.height * 0.5;
        const c = world.projectPoint2D(cx, cy) orelse return scale;
        const px = world.projectPoint2D(cx + 1, cy) orelse return scale;
        const py = world.projectPoint2D(cx, cy + 1) orelse return scale;
        const det = (px.x - c.x) * (py.y - c.y) - (px.y - c.y) * (py.x - c.x);
        const u: f32 = @floatCast(@sqrt(@abs(det)));
        return if (std.math.isFinite(u) and u > 1e-4) u * scale else scale;
    }

    /// Emit an op's quad, grown by `grow_px` device pixels on every side (a
    /// shadow's halo). Returns null when part of the quad falls behind the
    /// viewer, which culls the op rather than drawing a torn shape.
    fn placeQuad(
        self: *GpuRenderer,
        pl: Placement,
        grow_px: f32,
        uv: scene.geometry.Rect,
        color: scene.color_space.LinearPremul,
        params: [4]f32,
    ) !?u32 {
        if (pl.aligned) {
            const r = pl.world_px;
            return try self.appendQuad(scene.geometry.Rect.init(r.origin.x - grow_px, r.origin.y - grow_px, r.size.width + grow_px * 2, r.size.height + grow_px * 2), uv, color, params, pl.sdfRect());
        }
        const g = grow_px / pl.unit;
        const l = pl.local;
        const first = try self.appendQuad(scene.geometry.Rect.init(l.origin.x - g, l.origin.y - g, l.size.width + g * 2, l.size.height + g * 2), uv, color, params, pl.sdfRect());
        for (self.vertices.items[first..]) |*v| {
            const lx = v.pos[0];
            const ly = v.pos[1];
            const p = pl.world.projectPoint2D(lx, ly) orelse {
                self.vertices.shrinkRetainingCapacity(first);
                return null;
            };
            v.pos = .{ @floatCast(p.x * pl.scale), @floatCast(p.y * pl.scale) };
            v.local = .{ lx * pl.unit, ly * pl.unit, @floatCast(p.w), 1 };
        }
        return first;
    }

    /// A quad that samples the window behind it: its texture coordinates are
    /// screen positions, which stay linear on screen, so it skips the
    /// perspective divisor and keeps only the local frame for its corners.
    fn placeScreenQuad(self: *GpuRenderer, pl: Placement, uv: scene.geometry.Rect, vp_w: f32, vp_h: f32, radii: [4]f32) !?u32 {
        const first = (try self.placeQuad(pl, 0, uv, .white_opaque, radii)) orelse return null;
        if (!pl.aligned) for (self.vertices.items[first..]) |*v| {
            v.uv = .{ v.pos[0] / vp_w, v.pos[1] / vp_h };
            v.local[2] = 1;
        };
        return first;
    }

    fn gradientBlock(fill: scene.paint_record.GradientFill) !GradientBlock {
        var data: GradientBlock = @splat(@splat(0));
        const mode: f32 = switch (fill) {
            .linear => 0,
            .radial => 1,
            .mesh => 2,
            .conic => 3,
        };
        switch (fill) {
            .mesh => |colors| for (colors, 0..) |c, i| {
                data[i] = .{ c.r, c.g, c.b, c.a };
            },
            inline .linear, .radial, .conic => |g| try packStops(&data, g.stops),
        }
        data[10] = .{ mode, if (fill == .conic) fill.conic.start_angle else 0, 0, 0 };
        return data;
    }

    /// Eight stops for the gradient shader: colours in rows 0-7, positions in
    /// rows 8-9. Fewer stops repeat the last one, which the shader treats as
    /// a flat run to the end.
    fn packStops(data: *GradientBlock, stops: []const scene.gradient.Stop) !void {
        if (stops.len == 0 or stops.len > 8) return error.InvalidGradient;
        for (0..8) |i| {
            const stop = stops[@min(i, stops.len - 1)];
            if (i > 0 and stop.position < data[8 + (i - 1) / 4][(i - 1) % 4]) return error.InvalidGradient;
            const c = stop.color;
            data[i] = .{ c.r, c.g, c.b, c.a };
            data[8 + i / 4][i % 4] = stop.position;
        }
    }

    /// Shape-shader mode for a shadow: 3 is the classic falloff of
    /// `shadow_radius`, 4 an inset and 5 an outer blurred step (`shadows`).
    fn shadowMode(op: *const scene.paint_record.PaintOp) f32 {
        if (op.shadow_inset) return 4;
        return if (op.shadow_step) 5 else 3;
    }

    fn clipToScissor(logical_clip: scene.geometry.Rect, scale: f32, vp_w: u32, vp_h: u32) ?gpu.Rect {
        const fx0 = @max(0.0, @floor(logical_clip.origin.x * scale));
        const fy0 = @max(0.0, @floor(logical_clip.origin.y * scale));
        const fx1 = @min(@as(f32, @floatFromInt(vp_w)), @ceil(logical_clip.right() * scale));
        const fy1 = @min(@as(f32, @floatFromInt(vp_h)), @ceil(logical_clip.bottom() * scale));
        if (fx1 <= fx0 or fy1 <= fy0) return null;
        return .{
            .x = @intFromFloat(fx0),
            .y = @intFromFloat(fy0),
            .width = @intFromFloat(fx1 - fx0),
            .height = @intFromFloat(fy1 - fy0),
        };
    }

    /// Antialiased scanline fill of `points` (local, projected here) inside
    /// `bounds` (device pixels): four sub-rows per pixel row with exact
    /// horizontal coverage at span ends, then one quad per run of pixels with
    /// equal coverage, coloured `color` scaled by that coverage. Open
    /// contours close implicitly.
    fn appendFill(self: *GpuRenderer, points: []scene.path.Pt, contours: []const usize, rule: scene.path.FillRule, color: scene.color_space.LinearPremul, world: scene.geometry.Mat4, scale: f32, bounds: scene.geometry.Rect) !void {
        const Crossing = struct {
            x: f32,
            winding: i32,
            fn less(_: void, a: @This(), b: @This()) bool {
                return a.x < b.x;
            }
        };
        for (points) |*point| {
            const projected = world.projectPoint2D(point.x, point.y) orelse return error.InvalidPathProjection;
            point.* = .{ .x = @floatCast(projected.x * scale), .y = @floatCast(projected.y * scale) };
        }
        const x_left = @floor(bounds.origin.x);
        const x_right = @ceil(bounds.right());
        if (!(x_right > x_left)) return;
        const width: usize = @intFromFloat(x_right - x_left);
        const cov = try self.allocator.alloc(f32, width);
        defer self.allocator.free(cov);
        const crossings = try self.allocator.alloc(Crossing, points.len);
        defer self.allocator.free(crossings);
        const sub = 4;
        const weight: f32 = 1.0 / @as(f32, sub);
        var y = @floor(bounds.origin.y);
        while (y < bounds.bottom()) : (y += 1) {
            @memset(cov, 0);
            var any = false;
            for (0..sub) |si| {
                const sy = y + (@as(f32, @floatFromInt(si)) + 0.5) * weight;
                var count: usize = 0;
                for (contours, 0..) |begin, i| {
                    const end = if (i + 1 < contours.len) contours[i + 1] else points.len;
                    if (end <= begin + 1) continue;
                    var a = points[end - 1];
                    for (points[begin..end]) |b| {
                        defer a = b;
                        if ((a.y > sy) == (b.y > sy)) continue;
                        crossings[count] = .{ .x = a.x + (sy - a.y) * (b.x - a.x) / (b.y - a.y), .winding = if (b.y > a.y) 1 else -1 };
                        count += 1;
                    }
                }
                std.mem.sort(Crossing, crossings[0..count], {}, Crossing.less);
                var winding: i32 = 0;
                var left: f32 = 0;
                for (crossings[0..count]) |edge| {
                    const inside = if (rule == .even_odd) @mod(winding, 2) != 0 else winding != 0;
                    if (inside) {
                        addCoverage(cov, left - x_left, edge.x - x_left, weight);
                        any = true;
                    }
                    winding += edge.winding;
                    left = edge.x;
                }
            }
            if (!any) continue;
            var k: usize = 0;
            while (k < width) {
                const c = @min(cov[k], 1);
                var j = k + 1;
                while (j < width and @abs(@min(cov[j], 1) - c) < 1.0 / 256.0) : (j += 1) {}
                if (c >= 1.0 / 512.0) {
                    const x0 = x_left + @as(f32, @floatFromInt(k));
                    _ = try self.appendQuad(scene.geometry.Rect.init(x0, y, @floatFromInt(j - k), 1), .zero, color.scaleAlpha(c), @splat(0), .{ x0, y, 1e7, 1e7 });
                }
                k = j;
            }
        }
    }

    /// Add `w` times the covered part of each pixel between `a` and `b`
    /// (pixel units from the row's left edge).
    fn addCoverage(cov: []f32, a_raw: f32, b_raw: f32, w: f32) void {
        const n: f32 = @floatFromInt(cov.len);
        const a = std.math.clamp(a_raw, 0, n);
        const b = std.math.clamp(b_raw, 0, n);
        if (!(b > a)) return;
        const ia: usize = @intFromFloat(@floor(a));
        const ib: usize = @intFromFloat(@floor(b));
        if (ia == ib) {
            if (ia < cov.len) cov[ia] += (b - a) * w;
            return;
        }
        cov[ia] += (@as(f32, @floatFromInt(ia + 1)) - a) * w;
        for (ia + 1..@min(ib, cov.len)) |k| cov[k] += w;
        if (ib < cov.len) cov[ib] += (b - @as(f32, @floatFromInt(ib))) * w;
    }

    /// Flatten once; a stroke is outlined into polygons first. Both are
    /// filled with antialiasing. A gradient paint turns the fill's quads into
    /// gradient quads: each vertex gets its gradient coordinate from the
    /// local point under it.
    fn appendPath(self: *GpuRenderer, path: *const scene.path.Path2D, op: scene.paint_record.PaintOp, pl: Placement, bounds: scene.geometry.Rect) !void {
        var points: std.ArrayList(scene.path.Pt) = .empty;
        defer points.deinit(self.allocator);
        var contours: std.ArrayList(usize) = .empty;
        defer contours.deinit(self.allocator);
        try path.flatten(self.allocator, .standard, pl.unit, &points, &contours);
        const color = if (op.gradient != null) scene.color_space.LinearPremul.white_opaque else op.color;
        const first = self.vertices.items.len;
        if (op.kind == .path_fill) {
            try self.appendFill(points.items, contours.items, op.fill_rule, color, pl.world, pl.scale, bounds);
        } else {
            if (op.border_width <= 0) return;
            var outline: std.ArrayList(scene.path.Pt) = .empty;
            defer outline.deinit(self.allocator);
            var outline_contours: std.ArrayList(usize) = .empty;
            defer outline_contours.deinit(self.allocator);
            try scene.path.strokeToPolygons(self.allocator, points.items, contours.items, op.border_width, op.stroke, 0.25 * pl.scale / pl.unit, &outline, &outline_contours);
            try self.appendFill(outline.items, outline_contours.items, .nonzero, color, pl.world, pl.scale, bounds);
        }
        const fill = op.gradient orelse return;
        const inverse = pl.world.inverseHomography2D() orelse return error.InvalidPathProjection;
        const lb = op.local_bounds;
        for (self.vertices.items[first..]) |*v| {
            const local = scene.geometry.unprojectWithHomography(inverse, v.pos[0] / pl.scale, v.pos[1] / pl.scale) orelse continue;
            const u: f32 = @floatCast((local.x - lb.origin.x) / @max(lb.size.width, 1e-6));
            const w: f32 = @floatCast((local.y - lb.origin.y) / @max(lb.size.height, 1e-6));
            v.uv = try gradientCoord(fill, .{ u, w }, lb.size);
        }
    }

    /// The coordinate the gradient shader expects at box-relative `uv`.
    fn gradientCoord(fill: scene.paint_record.GradientFill, uv: [2]f32, size: @import("../core/root.zig").geometry.Size) ![2]f32 {
        return switch (fill) {
            .linear => |g| blk: {
                const dx = g.end[0] - g.start[0];
                const dy = g.end[1] - g.start[1];
                const denom = dx * dx + dy * dy;
                if (!(denom > 0)) return error.InvalidGradient;
                break :blk .{ ((uv[0] - g.start[0]) * dx + (uv[1] - g.start[1]) * dy) / denom, uv[1] };
            },
            .radial => |g| blk: {
                if (!(g.radius > 0)) return error.InvalidGradient;
                break :blk .{ (uv[0] - g.center[0]) / g.radius, (uv[1] - g.center[1]) / g.radius };
            },
            // In the op's own proportions, so a circle's sweep stays even
            // on a wide box.
            .conic => |g| .{ (uv[0] - g.center[0]) * size.width, (uv[1] - g.center[1]) * size.height },
            .mesh => uv,
        };
    }

    fn mapWorldRect(tw: scene.geometry.Mat4, local: scene.geometry.Rect, scale: f32) ?scene.geometry.Rect {
        // Fast path for pure 2D translation (the dominant UI op case).
        if (tw.m[0] == 1.0 and tw.m[5] == 1.0 and tw.m[1] == 0.0 and tw.m[4] == 0.0 and tw.m[3] == 0.0 and tw.m[7] == 0.0 and tw.m[15] == 1.0) {
            return scene.geometry.Rect.init(
                (@as(f32, @floatCast(tw.m[12])) + local.origin.x) * scale,
                (@as(f32, @floatCast(tw.m[13])) + local.origin.y) * scale,
                local.size.width * scale,
                local.size.height * scale,
            );
        }
        const logical = tw.mapRectBounds(local) orelse return null;
        return scene.geometry.Rect.init(
            logical.origin.x * scale,
            logical.origin.y * scale,
            logical.size.width * scale,
            logical.size.height * scale,
        );
    }

    fn resolveRoundedClips(
        snap: *scene.snapshot.SceneSnapshot,
        clip_id: scene.ids.ClipId,
        scale: f32,
    ) !abi.ClipUniforms {
        var ubo: abi.ClipUniforms = .{};
        if (clip_id.eql(snap.clips.root_id)) return ubo;
        var count: usize = 0;
        var curr: ?scene.ids.ClipId = clip_id;
        var guard: usize = 0;
        while (curr) |cid| : (guard += 1) {
            if (guard > snap.clips.nodes.items.len) return error.CycleDetected;
            const node = snap.clips.resolveConst(cid) orelse return error.StaleGeneration;
            const tw = try snap.transforms.ensureWorld(node.transform);
            if (node.kind == .complex_mask) return error.UnsupportedClipKind;
            if (!tw.world.isAxisAligned2D() or (node.kind == .rounded_rect and !node.shape.radii.isZero())) {
                if (count >= ubo.slots.len) return error.UnsupportedClipNesting;
                const inv = tw.world.inverseHomography2D() orelse return error.UnsupportedClipKind;
                const rect = node.shape.rect;
                const hw = rect.size.width * 0.5;
                const hh = rect.size.height * 0.5;
                const r = node.shape.radii.normalizeFor(rect.size.width, rect.size.height);
                // Negative radii select continuous corners in the shader.
                const rs: f32 = if (node.shape.continuous_corners) -scale else scale;
                // Rows x and y come out in physical pixels; row w stays
                // unscaled so the divide keeps them there under perspective.
                ubo.slots[count] = .{
                    .{ (rect.origin.x + hw) * scale, (rect.origin.y + hh) * scale, hw * scale, hh * scale },
                    .{ r.tl * rs, r.tr * rs, r.br * rs, r.bl * rs },
                    .{ @floatCast(inv[0]), @floatCast(inv[1]), @floatCast(inv[2] * scale), 1 },
                    .{ @floatCast(inv[3]), @floatCast(inv[4]), @floatCast(inv[5] * scale), 0 },
                    .{ @floatCast(inv[6] / scale), @floatCast(inv[7] / scale), @floatCast(inv[8]), 0 },
                };
                count += 1;
            }
            curr = node.parent;
        }
        return ubo;
    }

    fn pushOrMergePacket(
        self: *GpuRenderer,
        list: *std.ArrayList(DrawPacket),
        pipe: gpu.Pipeline,
        scissor: gpu.Rect,
        clip_id: scene.ids.ClipId,
        clip_ubo: *const abi.ClipUniforms,
        first_v: u32,
        count: u32,
        binding: ?TextureBinding,
    ) !void {
        return self.pushPacketWithMaterial(list, pipe, scissor, clip_id, clip_ubo, null, first_v, count, binding);
    }

    fn pushPacketWithMaterial(
        self: *GpuRenderer,
        list: *std.ArrayList(DrawPacket),
        pipe: gpu.Pipeline,
        scissor: gpu.Rect,
        clip_id: scene.ids.ClipId,
        clip_ubo: *const abi.ClipUniforms,
        foil_ubo: ?abi.FoilParams,
        first_v: u32,
        count: u32,
        binding: ?TextureBinding,
    ) !void {
        if (list.items.len > 0) {
            var last = &list.items[list.items.len - 1];
            const same_bind = (last.binding == null and binding == null) or
                (last.binding != null and binding != null and last.binding.?.view == binding.?.view and last.binding.?.sampler == binding.?.sampler);
            const same_scissor = last.scissor.x == scissor.x and last.scissor.y == scissor.y and
                last.scissor.width == scissor.width and last.scissor.height == scissor.height;
            if (last.custom == null and last.gradient == null and last.blur == null and foil_ubo == null and last.foil_ubo == null and last.pipeline == pipe and same_scissor and same_bind and last.first_vertex + last.vertex_count == first_v and
                ((clip_id.isValid() and last.clip_id.eql(clip_id)) or last.clip_ubo.eql(clip_ubo.*)))
            {
                last.vertex_count += count;
                return;
            }
        }
        try list.append(self.allocator, .{
            .pipeline = pipe,
            .scissor = scissor,
            .clip_id = clip_id,
            .clip_ubo = clip_ubo.*,
            .foil_ubo = foil_ubo,
            .first_vertex = first_v,
            .vertex_count = count,
            .binding = binding,
        });
    }

    fn expandGroupBounds(stack: []GroupFrame, rect_px: scene.geometry.Rect) void {
        if (stack.len == 0) return;
        const top = &stack[stack.len - 1];
        top.bounds_px = if (top.bounds_px) |prev| blk: {
            const x0 = @min(prev.origin.x, rect_px.origin.x);
            const y0 = @min(prev.origin.y, rect_px.origin.y);
            const x1 = @max(prev.right(), rect_px.right());
            const y1 = @max(prev.bottom(), rect_px.bottom());
            break :blk scene.geometry.Rect.init(x0, y0, x1 - x0, y1 - y0);
        } else rect_px;
    }

    /// Whether `frame`, just prepared, has the vertices of the frame last
    /// given to `noteShown`. The rest is in its `fingerprint`.
    pub fn isShown(self: *const GpuRenderer, frame: *const PreparedFrame) bool {
        return std.mem.eql(u8, std.mem.sliceAsBytes(frame.vertices), std.mem.sliceAsBytes(self.shown_vertices.items));
    }

    /// The frame last prepared went to the window. Its vertices stay, and
    /// `frame.vertices` stays good until the next `prepareSnapshot`.
    pub fn noteShown(self: *GpuRenderer) void {
        std.mem.swap(std.ArrayList(abi.UiVertex), &self.vertices, &self.shown_vertices);
    }

    /// Stage 1 (fallible preparation BEFORE acquire/beginPass): resolves transforms,
    /// clips (up to six affine rounded clips), isolated opacity group passes in valid
    /// child-before-parent order, vertex data, bindings, and target-matched pipelines.
    pub fn prepareSnapshot(
        self: *GpuRenderer,
        snap: *scene.snapshot.SceneSnapshot,
        target: TargetSignature,
        viewport_w: u32,
        viewport_h: u32,
        clear_color: scene.color_space.LinearPremul,
        textures: ?TextureResolver,
    ) !PreparedFrame {
        if (viewport_w == 0 or viewport_h == 0) return error.InvalidExtent;
        self.vertices.clearRetainingCapacity();
        self.packets.clearRetainingCapacity();
        self.passes.clearRetainingCapacity();
        for (self.blur_outputs.items) |*entry| entry.used = false;

        const scale: f32 = @floatCast(snap.scale_factor);
        const vp_w_f: f32 = @floatFromInt(viewport_w);
        const vp_h_f: f32 = @floatFromInt(viewport_h);
        const vp_logical = scene.geometry.Rect.init(0, 0, vp_w_f / scale, vp_h_f / scale);
        const vp_full_px = scene.geometry.Rect.init(0, 0, vp_w_f, vp_h_f);
        const group_sig: TargetSignature = .{ .color_format = target.color_format, .depth_format = .none, .sample_count = 1 };

        var pass_count: usize = 0;
        const acquirePass = struct {
            fn get(
                r: *GpuRenderer,
                count: *usize,
                surface_idx: ?usize,
                target_sig: TargetSignature,
                clear: scene.color_space.LinearPremul,
            ) !usize {
                const idx = count.*;
                if (idx < r.pass_builds_pool.items.len) {
                    var pb = &r.pass_builds_pool.items[idx];
                    pb.surface_idx = surface_idx;
                    pb.target_sig = target_sig;
                    pb.clear_color = clear;
                    pb.packets.clearRetainingCapacity();
                } else {
                    try r.pass_builds_pool.append(r.allocator, .{
                        .surface_idx = surface_idx,
                        .target_sig = target_sig,
                        .clear_color = clear,
                    });
                }
                count.* += 1;
                return idx;
            }
        }.get;
        _ = try acquirePass(self, &pass_count, null, target, clear_color);

        self.group_stack_scratch.clearRetainingCapacity();
        var next_surface_idx: usize = 0;

        var recorded: u64 = 0;
        var culled: u64 = 0;
        var unsupported: u64 = 0;

        // Per-frame consecutive-op memoization: adjacent glyph quads and row ops
        // share identical transform, clip, and pipeline states.
        var cached_tx_id = scene.ids.TransformId.invalid();
        var cached_tw: *const scene.transform_tree.TransformNode = undefined;
        var cached_clip_id = scene.ids.ClipId.invalid();
        var cached_clip_empty = false;
        var cached_scissor: gpu.Rect = .{ .width = 0, .height = 0 };
        var cached_sc_rect = scene.geometry.Rect.zero;
        var cached_clip_ubo: abi.ClipUniforms = .{};
        var cached_pipe_shader: gpu.Shader = .invalid;
        var cached_pipe_blend: scene.color_space.BlendMode = .source_over;
        var cached_pipe_sig: TargetSignature = .{ .color_format = .none, .depth_format = .none, .sample_count = 0 };
        var cached_pipe: gpu.Pipeline = .invalid;

        for (snap.paint.ops.items) |*op| {
            recorded += 1;
            if (op.kind == .group_push) {
                const surf_idx = next_surface_idx;
                next_surface_idx += 1;
                try self.ensureGroupSurface(surf_idx, viewport_w, viewport_h, group_sig);
                const pass_idx = try acquirePass(self, &pass_count, surf_idx, group_sig, scene.color_space.LinearPremul.transparent);
                try self.group_stack_scratch.append(self.allocator, .{
                    .content_sigma = if (snap.effects.resolveConst(op.effect)) |effect| switch (effect.op) {
                        .content_blur => |sigma| @floatCast(sigma * snap.scale_factor),
                        else => 0,
                    } else 0,
                    .pass_idx = pass_idx,
                    .surface_idx = surf_idx,
                    .opacity = std.math.clamp(op.group_opacity, 0.0, 1.0),
                    .clip = op.clip,
                    .blend_mode = op.blend_mode,
                });
                continue;
            }
            if (op.kind == .group_pop) {
                const grp = self.group_stack_scratch.pop() orelse return error.UnbalancedGroup;
                try self.finishPass(&self.pass_builds_pool.items[grp.pass_idx], .{ .group = grp.surface_idx }, viewport_w, viewport_h);
                const parent_pass_idx = if (self.group_stack_scratch.items.len > 0) self.group_stack_scratch.items[self.group_stack_scratch.items.len - 1].pass_idx else 0;
                const raw_bounds = grp.bounds_px orelse continue;
                const halo = @ceil(grp.content_sigma * 3.0);
                const expanded = scene.geometry.Rect.init(raw_bounds.origin.x - halo, raw_bounds.origin.y - halo, raw_bounds.size.width + halo * 2, raw_bounds.size.height + halo * 2);
                const clamped_bounds = expanded.intersect(vp_full_px) orelse continue;
                if (grp.opacity <= 0.0) continue;

                const parent_pb = &self.pass_builds_pool.items[parent_pass_idx];
                const clip_res = try snap.clips.resolveScreenClip(&snap.transforms, grp.clip);
                if (clip_res.empty) continue;
                const eff_clip = clip_res.scissor.intersect(vp_logical) orelse continue;
                const scissor = clipToScissor(eff_clip, scale, viewport_w, viewport_h) orelse continue;
                const clip_ubo = &try resolveRoundedClips(snap, grp.clip, scale);

                const uv = scene.geometry.Rect.init(
                    clamped_bounds.origin.x / vp_w_f,
                    clamped_bounds.origin.y / vp_h_f,
                    clamped_bounds.size.width / vp_w_f,
                    clamped_bounds.size.height / vp_h_f,
                );
                const tint: scene.color_space.LinearPremul = .{
                    .r = grp.opacity,
                    .g = grp.opacity,
                    .b = grp.opacity,
                    .a = grp.opacity,
                };
                const cx = clamped_bounds.origin.x + clamped_bounds.size.width * 0.5;
                const cy = clamped_bounds.origin.y + clamped_bounds.size.height * 0.5;
                const hw = clamped_bounds.size.width * 0.5;
                const hh = clamped_bounds.size.height * 0.5;
                const src_view = self.group_targets.items[grp.surface_idx].sampled_view;
                const blur_res = try self.prepareBlur(src_view, viewport_w, viewport_h, grp.content_sigma, clamped_bounds, group_sig);
                switch (blur_res) {
                    .textured => |bind| {
                        const pipe = try self.cache.getOrCreatePipeline(self.dev, self.sh_textured, parent_pb.target_sig, grp.blend_mode, .ui_quad);
                        const first = try self.appendQuad(clamped_bounds, uv, tint, @splat(0), .{ cx, cy, hw, hh });
                        try self.pushOrMergePacket(&parent_pb.packets, pipe, scissor, grp.clip, clip_ubo, first, 6, bind);
                    },
                    .vertical => |v| {
                        const pipe = try self.cache.getOrCreatePipeline(self.dev, self.sh_blur, parent_pb.target_sig, grp.blend_mode, .ui_quad);
                        const first = try self.appendQuad(clamped_bounds, uv, tint, @splat(0), .{ cx, cy, hw, hh });
                        try parent_pb.packets.append(self.allocator, .{
                            .blur = v.kernel,
                            .pipeline = pipe,
                            .scissor = scissor,
                            .clip_ubo = clip_ubo.*,
                            .first_vertex = first,
                            .vertex_count = 6,
                            .binding = v.binding,
                        });
                    },
                }
                expandGroupBounds(self.group_stack_scratch.items, clamped_bounds);
                continue;
            }

            const active_pass_idx = if (self.group_stack_scratch.items.len > 0) self.group_stack_scratch.items[self.group_stack_scratch.items.len - 1].pass_idx else 0;
            const active_pb = &self.pass_builds_pool.items[active_pass_idx];

            if (!op.transform.eql(cached_tx_id)) {
                cached_tw = try snap.transforms.ensureWorld(op.transform);
                cached_tx_id = op.transform;
            }
            const tw = cached_tw;
            if (tw.singular) {
                culled += 1;
                continue;
            }
            if (!op.clip.eql(cached_clip_id)) {
                cached_clip_id = op.clip;
                const clip_res = try snap.clips.resolveScreenClip(&snap.transforms, op.clip);
                if (clip_res.empty) {
                    cached_clip_empty = true;
                } else if (clip_res.scissor.intersect(vp_logical)) |eff_clip| {
                    if (clipToScissor(eff_clip, scale, viewport_w, viewport_h)) |sc| {
                        cached_clip_empty = false;
                        cached_scissor = sc;
                        cached_sc_rect = scene.geometry.Rect.init(
                            @floatFromInt(sc.x),
                            @floatFromInt(sc.y),
                            @floatFromInt(sc.width),
                            @floatFromInt(sc.height),
                        );
                        cached_clip_ubo = try resolveRoundedClips(snap, op.clip, scale);
                    } else {
                        cached_clip_empty = true;
                    }
                } else {
                    cached_clip_empty = true;
                }
            }
            if (cached_clip_empty) {
                culled += 1;
                continue;
            }
            const scissor = cached_scissor;
            const sc_rect = cached_sc_rect;
            const clip_ubo = &cached_clip_ubo;

            const world_px = mapWorldRect(tw.world, op.local_bounds, scale) orelse {
                culled += 1;
                continue;
            };
            const draw_rect_px = if (op.kind == .shadow) blk: {
                const sigma: f32 = @floatCast(@max(op.blur_sigma, 0.5) * snap.scale_factor);
                const halo: f32 = @ceil(3.0 * sigma);
                break :blk scene.geometry.Rect.init(
                    world_px.origin.x - halo,
                    world_px.origin.y - halo,
                    world_px.size.width + halo * 2.0,
                    world_px.size.height + halo * 2.0,
                );
            } else world_px;

            if (draw_rect_px.intersect(sc_rect) == null) {
                culled += 1;
                continue;
            }

            const pl = Placement.init(tw.world, scale, world_px, op.local_bounds);
            const sdf_box = pl.box();
            const corners = op.radii.normalizeFor(sdf_box.size.width / pl.unit, sdf_box.size.height / pl.unit);
            // Negative radii select continuous corners in the shaders.
            const ru: f32 = if (op.continuous) -pl.unit else pl.unit;
            const radii = [4]f32{ corners.tl * ru, corners.tr * ru, corners.br * ru, corners.bl * ru };
            switch (op.kind) {
                .rect => {
                    const pipe = if (cached_pipe_shader == self.sh_solid and cached_pipe_blend == op.blend_mode and
                        cached_pipe_sig.color_format == active_pb.target_sig.color_format and
                        cached_pipe_sig.depth_format == active_pb.target_sig.depth_format and
                        cached_pipe_sig.sample_count == active_pb.target_sig.sample_count)
                        cached_pipe
                    else blk: {
                        const p = try self.cache.getOrCreatePipeline(self.dev, self.sh_solid, active_pb.target_sig, op.blend_mode, .ui_quad);
                        cached_pipe_shader = self.sh_solid;
                        cached_pipe_blend = op.blend_mode;
                        cached_pipe_sig = active_pb.target_sig;
                        cached_pipe = p;
                        break :blk p;
                    };
                    const first = (try self.placeQuad(pl, 0, op.source_uv, op.color, .{ 0, 0, 0, 0 })) orelse {
                        culled += 1;
                        continue;
                    };
                    try self.pushOrMergePacket(&active_pb.packets, pipe, scissor, op.clip, clip_ubo, first, 6, null);
                    expandGroupBounds(self.group_stack_scratch.items, world_px);
                },
                .backdrop_blur => {
                    if (active_pb.target_sig.sample_count != 1) return error.UnsupportedMultisampleBlur;
                    const effect = snap.effects.resolveConst(op.effect) orelse return error.StaleGeneration;
                    const sigma: f32 = @floatCast(snap.scale_factor * switch (effect.op) {
                        .glass => |glass| glass.blur_sigma_logical,
                        .backdrop_blur => |amount| amount,
                        else => op.blur_sigma,
                    });
                    // Finish the prefix in a sampleable image before resuming this pass.
                    const surface = next_surface_idx;
                    next_surface_idx += 1;
                    try self.ensureGroupSurface(surface, viewport_w, viewport_h, active_pb.target_sig);
                    try self.finishPass(active_pb, .{ .group = surface }, viewport_w, viewport_h);
                    active_pb.packets.clearRetainingCapacity();
                    active_pb.clear_color = .transparent;
                    const captured_view = self.group_targets.items[surface].sampled_view;
                    const captured_bind = TextureBinding{ .view = captured_view, .sampler = self.sampler_linear };
                    const copy_pipe = try self.cache.getOrCreatePipeline(self.dev, self.sh_textured, active_pb.target_sig, .source_over, .ui_quad);
                    const copy = try self.appendQuad(vp_full_px, scene.geometry.Rect.init(0, 0, 1, 1), .white_opaque, @splat(0), .{ vp_w_f / 2, vp_h_f / 2, vp_w_f / 2, vp_h_f / 2 });
                    try self.pushOrMergePacket(&active_pb.packets, copy_pipe, .{ .width = @intCast(viewport_w), .height = @intCast(viewport_h) }, scene.ids.ClipId.invalid(), &.{}, copy, 6, captured_bind);

                    const blur_res = try self.prepareBlur(captured_view, viewport_w, viewport_h, sigma, world_px, group_sig);
                    const uv = scene.geometry.Rect.init(world_px.origin.x / vp_w_f, world_px.origin.y / vp_h_f, world_px.size.width / vp_w_f, world_px.size.height / vp_h_f);
                    switch (blur_res) {
                        .textured => |bind| {
                            const pipe = try self.cache.getOrCreatePipeline(self.dev, self.sh_textured, active_pb.target_sig, op.blend_mode, .ui_quad);
                            const first = try self.placeScreenQuad(pl, uv, vp_w_f, vp_h_f, radii) orelse continue;
                            try self.pushOrMergePacket(&active_pb.packets, pipe, scissor, op.clip, clip_ubo, first, 6, bind);
                        },
                        .vertical => |v| {
                            const pipe = try self.cache.getOrCreatePipeline(self.dev, self.sh_blur, active_pb.target_sig, op.blend_mode, .ui_quad);
                            const first = try self.placeScreenQuad(pl, uv, vp_w_f, vp_h_f, radii) orelse continue;
                            try active_pb.packets.append(self.allocator, .{
                                .blur = v.kernel,
                                .pipeline = pipe,
                                .scissor = scissor,
                                .clip_ubo = clip_ubo.*,
                                .first_vertex = first,
                                .vertex_count = 6,
                                .binding = v.binding,
                            });
                        },
                    }
                    if (effect.op == .glass) {
                        const glass_pipe = try self.cache.getOrCreatePipeline(self.dev, self.sh_shape, active_pb.target_sig, .source_over, .ui_quad);
                        const tint = (try self.placeQuad(pl, 0, scene.geometry.Rect.init(0, 1, 0, 0), effect.op.glass.tint, radii)) orelse continue;
                        try self.pushOrMergePacket(&active_pb.packets, glass_pipe, scissor, op.clip, clip_ubo, tint, 6, null);
                    }
                    expandGroupBounds(self.group_stack_scratch.items, world_px);
                },
                .path_fill, .path_stroke => {
                    const path = op.path orelse return error.MissingPath;
                    const start: u32 = @intCast(self.vertices.items.len);
                    try self.appendPath(path, op.*, pl, draw_rect_px.intersect(sc_rect).?);
                    const count: u32 = @intCast(self.vertices.items.len - start);
                    if (count != 0) {
                        if (op.gradient) |fill| {
                            const pipe = try self.cache.getOrCreatePipeline(self.dev, self.sh_gradient, active_pb.target_sig, op.blend_mode, .ui_quad);
                            try active_pb.packets.append(self.allocator, .{ .pipeline = pipe, .gradient = try gradientBlock(fill), .scissor = scissor, .clip_ubo = clip_ubo.*, .first_vertex = start, .vertex_count = count, .binding = null });
                        } else {
                            const pipe = try self.cache.getOrCreatePipeline(self.dev, self.sh_solid, active_pb.target_sig, op.blend_mode, .ui_quad);
                            try self.pushOrMergePacket(&active_pb.packets, pipe, scissor, op.clip, clip_ubo, start, count, null);
                        }
                    }
                    expandGroupBounds(self.group_stack_scratch.items, world_px);
                },
                .particle_batch => {
                    const pipe = try self.cache.getOrCreatePipeline(self.dev, self.sh_shape, active_pb.target_sig, op.blend_mode, .ui_quad);
                    for (op.particles) |particle| {
                        const rect = mapWorldRect(tw.world, particle.bounds, scale) orelse continue;
                        if (rect.intersect(sc_rect) == null) continue;
                        const x = rect.size.width * 0.5;
                        const y = rect.size.height * 0.5;
                        const radius = std.math.clamp(particle.radius * scale, 0, @min(x, y));
                        const first = try self.appendQuad(rect, scene.geometry.Rect.init(0, 1, 0, 0), particle.color, @splat(radius), .{ rect.origin.x + x, rect.origin.y + y, x, y });
                        try self.pushOrMergePacket(&active_pb.packets, pipe, scissor, op.clip, clip_ubo, first, 6, null);
                        expandGroupBounds(self.group_stack_scratch.items, rect);
                    }
                },
                .gradient => {
                    const fill = op.gradient orelse return error.MissingGradient;
                    const data = try gradientBlock(fill);
                    const pipe = try self.cache.getOrCreatePipeline(self.dev, self.sh_gradient, active_pb.target_sig, op.blend_mode, .ui_quad);
                    // A gradient op's colour is its stops; the vertex alpha the
                    // shader multiplies by is for path coverage, so it is 1 here.
                    const first = (try self.placeQuad(pl, 0, scene.geometry.Rect.init(0, 0, 1, 1), .white_opaque, radii)) orelse {
                        culled += 1;
                        continue;
                    };
                    for (self.vertices.items[first..]) |*vertex| vertex.uv = try gradientCoord(fill, vertex.uv, op.local_bounds.size);
                    try active_pb.packets.append(self.allocator, .{ .pipeline = pipe, .gradient = data, .scissor = scissor, .clip_ubo = clip_ubo.*, .first_vertex = first, .vertex_count = 6, .binding = null });
                    expandGroupBounds(self.group_stack_scratch.items, world_px);
                },
                .rounded_rect => {
                    const pipe = if (cached_pipe_shader == self.sh_shape and cached_pipe_blend == op.blend_mode and
                        cached_pipe_sig.color_format == active_pb.target_sig.color_format and
                        cached_pipe_sig.depth_format == active_pb.target_sig.depth_format and
                        cached_pipe_sig.sample_count == active_pb.target_sig.sample_count)
                        cached_pipe
                    else blk: {
                        const p = try self.cache.getOrCreatePipeline(self.dev, self.sh_shape, active_pb.target_sig, op.blend_mode, .ui_quad);
                        cached_pipe_shader = self.sh_shape;
                        cached_pipe_blend = op.blend_mode;
                        cached_pipe_sig = active_pb.target_sig;
                        cached_pipe = p;
                        break :blk p;
                    };
                    const first = (try self.placeQuad(pl, 0, scene.geometry.Rect.init(0, 1, 0, 0), op.color, radii)) orelse {
                        culled += 1;
                        continue;
                    };
                    try self.pushOrMergePacket(&active_pb.packets, pipe, scissor, op.clip, clip_ubo, first, 6, null);
                    expandGroupBounds(self.group_stack_scratch.items, world_px);
                },
                .border => {
                    const pipe = if (cached_pipe_shader == self.sh_shape and cached_pipe_blend == op.blend_mode and
                        cached_pipe_sig.color_format == active_pb.target_sig.color_format and
                        cached_pipe_sig.depth_format == active_pb.target_sig.depth_format and
                        cached_pipe_sig.sample_count == active_pb.target_sig.sample_count)
                        cached_pipe
                    else blk: {
                        const p = try self.cache.getOrCreatePipeline(self.dev, self.sh_shape, active_pb.target_sig, op.blend_mode, .ui_quad);
                        cached_pipe_shader = self.sh_shape;
                        cached_pipe_blend = op.blend_mode;
                        cached_pipe_sig = active_pb.target_sig;
                        cached_pipe = p;
                        break :blk p;
                    };
                    const bw = op.border_width * pl.unit;
                    const first = (try self.placeQuad(pl, 0, scene.geometry.Rect.init(bw, 2, 0, 0), op.color, radii)) orelse {
                        culled += 1;
                        continue;
                    };
                    try self.pushOrMergePacket(&active_pb.packets, pipe, scissor, op.clip, clip_ubo, first, 6, null);
                    expandGroupBounds(self.group_stack_scratch.items, world_px);
                },
                .shadow => {
                    const pipe = try self.cache.getOrCreatePipeline(self.dev, self.sh_shape, active_pb.target_sig, op.blend_mode, .ui_quad);
                    const sigma: f32 = @as(f32, @floatCast(@max(op.blur_sigma, 0.5))) * pl.unit;
                    // An inset shadow covers its whole box (`ink_bounds`); the
                    // moved, shrunk shape it falls from may sit anywhere inside.
                    const grow: f32 = if (op.shadow_inset and !op.ink_bounds.unknown) blk: {
                        const box = op.ink_bounds.rect;
                        const l = op.local_bounds;
                        const reach = @max(@max(l.origin.x - box.origin.x, box.right() - l.right()), @max(l.origin.y - box.origin.y, box.bottom() - l.bottom()));
                        break :blk @ceil(@max(reach, 0) * pl.unit + 1);
                    } else @ceil(3.0 * sigma);
                    const first = (try self.placeQuad(pl, grow, scene.geometry.Rect.init(sigma, shadowMode(op), 0, 0), op.color, radii)) orelse {
                        culled += 1;
                        continue;
                    };
                    try self.pushOrMergePacket(&active_pb.packets, pipe, scissor, op.clip, clip_ubo, first, 6, null);
                    expandGroupBounds(self.group_stack_scratch.items, draw_rect_px);
                },
                .image => {
                    const resolver = textures orelse {
                        unsupported += 1;
                        if (self.strict_ops) return error.UnsupportedPaintOp;
                        continue;
                    };
                    var bind = resolver.resolve_fn(resolver.ctx, op.texture_id) orelse {
                        unsupported += 1;
                        if (self.strict_ops) return error.UnsupportedPaintOp;
                        continue;
                    };
                    if (op.sample_mode == .nearest) bind.sampler = self.sampler_nearest;
                    const pipe = try self.cache.getOrCreatePipeline(self.dev, self.sh_textured, active_pb.target_sig, op.blend_mode, .ui_quad);
                    const first = (try self.placeQuad(pl, 0, op.source_uv, op.color, radii)) orelse {
                        culled += 1;
                        continue;
                    };
                    try self.pushOrMergePacket(&active_pb.packets, pipe, scissor, op.clip, clip_ubo, first, 6, bind);
                    expandGroupBounds(self.group_stack_scratch.items, world_px);
                },
                .glyph_run => {
                    const resolver = textures orelse {
                        unsupported += 1;
                        if (self.strict_ops) return error.UnsupportedPaintOp;
                        continue;
                    };
                    const bind = resolver.resolve_fn(resolver.ctx, op.texture_id) orelse {
                        unsupported += 1;
                        if (self.strict_ops) return error.UnsupportedPaintOp;
                        continue;
                    };
                    const pipe = if (cached_pipe_shader == self.sh_glyph and cached_pipe_blend == op.blend_mode and
                        cached_pipe_sig.color_format == active_pb.target_sig.color_format and
                        cached_pipe_sig.depth_format == active_pb.target_sig.depth_format and
                        cached_pipe_sig.sample_count == active_pb.target_sig.sample_count)
                        cached_pipe
                    else blk: {
                        const p = try self.cache.getOrCreatePipeline(self.dev, self.sh_glyph, active_pb.target_sig, op.blend_mode, .ui_quad);
                        cached_pipe_shader = self.sh_glyph;
                        cached_pipe_blend = op.blend_mode;
                        cached_pipe_sig = active_pb.target_sig;
                        cached_pipe = p;
                        break :blk p;
                    };
                    const is_srgb = active_pb.target_sig.color_format == .srgb8a8 or active_pb.target_sig.color_format == .sbgr8a8;
                    if (op.glyphs.len > 0) {
                        // A run: each glyph is placed and kept or left out just
                        // as it would be as an op of its own.
                        var bound_texture = op.texture_id;
                        var run_bind = bind;
                        for (op.glyphs) |g| {
                            if (g.texture_id != bound_texture) {
                                run_bind = resolver.resolve_fn(resolver.ctx, g.texture_id) orelse {
                                    unsupported += 1;
                                    if (self.strict_ops) return error.UnsupportedPaintOp;
                                    continue;
                                };
                                bound_texture = g.texture_id;
                            }
                            const glyph_px = mapWorldRect(tw.world, g.local_bounds, scale) orelse {
                                culled += 1;
                                continue;
                            };
                            if (glyph_px.intersect(sc_rect) == null) {
                                culled += 1;
                                continue;
                            }
                            var glyph_pl = Placement.init(tw.world, scale, glyph_px, g.local_bounds);
                            if (glyph_pl.aligned) glyph_pl.world_px = scene.geometry.Rect.init(@round(glyph_px.origin.x), @round(glyph_px.origin.y), glyph_px.size.width, glyph_px.size.height);
                            const color = if (g.color) |own| own.scaleAlpha(op.group_opacity) else op.color;
                            const first = (try self.placeQuad(glyph_pl, 0, g.source_uv, color, .{ if (is_srgb) 1.0 else 0.0, 0, 0, 5 })) orelse {
                                culled += 1;
                                continue;
                            };
                            try self.pushOrMergePacket(&active_pb.packets, pipe, scissor, op.clip, clip_ubo, first, 6, run_bind);
                            expandGroupBounds(self.group_stack_scratch.items, glyph_px);
                        }
                        continue;
                    }
                    // Upright glyphs snap to the pixel grid for crisp stems; a
                    // turned run follows its transform exactly.
                    var glyph_pl = pl;
                    if (pl.aligned) glyph_pl.world_px = scene.geometry.Rect.init(@round(world_px.origin.x), @round(world_px.origin.y), world_px.size.width, world_px.size.height);
                    const first = (try self.placeQuad(glyph_pl, 0, op.source_uv, op.color, .{ if (is_srgb) 1.0 else 0.0, 0, 0, 5 })) orelse {
                        culled += 1;
                        continue;
                    };
                    try self.pushOrMergePacket(&active_pb.packets, pipe, scissor, op.clip, clip_ubo, first, 6, bind);
                    expandGroupBounds(self.group_stack_scratch.items, world_px);
                },
                .material => {
                    if (self.custom_materials) |resolver| {
                        if (try resolver.resolve(resolver.ctx, op.*, active_pb.target_sig)) |custom| {
                            if (custom.views.len > gpu.max_views or custom.samplers.len > gpu.max_samplers or custom.uniforms.len > 6 or custom.pipeline == .invalid) return error.InvalidMaterial;
                            const first = (try self.placeQuad(pl, 0, op.source_uv, op.color, radii)) orelse {
                                culled += 1;
                                continue;
                            };
                            try active_pb.packets.append(self.allocator, .{
                                .pipeline = custom.pipeline,
                                .custom = custom,
                                .scissor = scissor,
                                .clip_ubo = clip_ubo.*,
                                .first_vertex = first,
                                .vertex_count = 6,
                                .binding = null,
                            });
                            expandGroupBounds(self.group_stack_scratch.items, world_px);
                            continue;
                        }
                    }
                    const resolver = self.materials orelse {
                        unsupported += 1;
                        if (self.strict_ops) return error.UnsupportedPaintOp;
                        continue;
                    };
                    const fparams = resolver.resolve_fn(resolver.ctx, op.pipeline_id) orelse {
                        unsupported += 1;
                        if (self.strict_ops) return error.UnsupportedPaintOp;
                        continue;
                    };
                    const pipe = try self.cache.getOrCreatePipeline(self.dev, self.sh_foil, active_pb.target_sig, op.blend_mode, .ui_quad);
                    const r = op.radii.maxRadius() * pl.unit;
                    const first = (try self.placeQuad(pl, 0, op.source_uv, op.color, .{ r, 0, 0, 6 })) orelse {
                        culled += 1;
                        continue;
                    };
                    try self.pushPacketWithMaterial(&active_pb.packets, pipe, scissor, op.clip, clip_ubo, fparams, first, 6, null);
                    expandGroupBounds(self.group_stack_scratch.items, world_px);
                },
                .group_push, .group_pop => unreachable,
            }
        }

        if (self.group_stack_scratch.items.len != 0) return error.UnbalancedGroup;

        try self.finishPass(&self.pass_builds_pool.items[0], .root, viewport_w, viewport_h);

        // Grow once per frame, keeping the previous allocation on failure.
        if (self.vertices.items.len > self.max_vertices) {
            const capacity = @max(self.max_vertices *| 2, self.vertices.items.len);
            const replacement = try self.dev.createBuffer(.{
                .size = try std.math.mul(usize, capacity, @sizeOf(abi.UiVertex)),
                .usage = .{ .vertex = true, .writes = .transient },
                .label = "zer0_ui_vbuf",
            });
            self.dev.destroy(self.vbuf);
            self.vbuf = replacement;
            self.max_vertices = capacity;
        }

        return .{
            .target = target,
            .viewport_w = viewport_w,
            .viewport_h = viewport_h,
            .scale_factor = scale,
            .vertices = self.vertices.items,
            .packets = self.packets.items,
            .passes = self.passes.items,
            .clear_color = clear_color,
            .ops_recorded = recorded,
            .ops_culled_scissor = culled,
            .ops_unsupported = unsupported,
        };
    }

    /// Stage 2 (encode & submit all prepared offscreen group passes followed by
    /// the root target pass, uploading `vbuf` once before any pass opens).
    pub fn executePass(
        self: *GpuRenderer,
        prepared: PreparedFrame,
        target: union(enum) {
            swapchain: gpu.Swapchain,
            attachments: gpu.Attachments,
        },
        commit_frame: bool,
    ) void {
        if (prepared.vertices.len > 0) {
            self.dev.writeBuffer(self.vbuf, 0, std.mem.sliceAsBytes(prepared.vertices));
        }

        const gles = self.dev.backend() == .gles;
        for (prepared.passes) |plan| {
            // OpenGL draws into textures upside down, see `shaders/glsl.zig`.
            const flip = gles and !(plan.target == .root and target == .swapchain);
            const frame_ubo: abi.FrameUniforms = .{
                .viewport_scale = .{
                    @floatFromInt(plan.width),
                    @floatFromInt(plan.height),
                    prepared.scale_factor,
                    if (flip) 1.0 else 0.0,
                },
            };
            const pass_desc: gpu.PassDesc = switch (plan.target) {
                .group => |si| .{
                    .target = .{ .attachments = self.group_targets.items[si].target.attachments() },
                    .colors = &.{.{
                        .load = .{ .clear = .{ plan.clear_color.r, plan.clear_color.g, plan.clear_color.b, plan.clear_color.a } },
                        .store = .store,
                    }},
                    .label = "zer0_opacity_group_pass",
                },
                .blur_pyramid_a => |lvl| .{
                    .target = .{ .attachments = self.blur_pyramid_a[lvl].?.target.attachments() },
                    .colors = &.{.{
                        .load = .{ .clear = .{ plan.clear_color.r, plan.clear_color.g, plan.clear_color.b, plan.clear_color.a } },
                        .store = .store,
                    }},
                    .label = "zer0_blur_downsample_pass",
                },
                .blur_pyramid_b => |lvl| .{
                    .target = .{ .attachments = self.blur_pyramid_b[lvl].?.target.attachments() },
                    .colors = &.{.{
                        .load = .{ .clear = .{ plan.clear_color.r, plan.clear_color.g, plan.clear_color.b, plan.clear_color.a } },
                        .store = .store,
                    }},
                    .label = "zer0_blur_h_pass",
                },
                .blur_output => |bi| .{
                    .target = .{ .attachments = self.blur_outputs.items[bi].surface.target.attachments() },
                    .colors = &.{.{
                        .load = .{ .clear = .{ plan.clear_color.r, plan.clear_color.g, plan.clear_color.b, plan.clear_color.a } },
                        .store = .store,
                    }},
                    .label = "zer0_blur_out_pass",
                },
                .root => switch (target) {
                    .swapchain => |sc| .{
                        .target = .{ .swapchain = sc },
                        .colors = &.{.{
                            .load = .{ .clear = .{ plan.clear_color.r, plan.clear_color.g, plan.clear_color.b, plan.clear_color.a } },
                            .store = .store,
                        }},
                        .label = "zer0_ui_pass",
                    },
                    .attachments => |atts| .{
                        .target = .{ .attachments = atts },
                        .colors = &.{.{
                            .load = .{ .clear = .{ plan.clear_color.r, plan.clear_color.g, plan.clear_color.b, plan.clear_color.a } },
                            .store = .store,
                        }},
                        .label = "zer0_offscreen_pass",
                    },
                },
            };

            var pass = self.dev.beginPass(pass_desc);
            pass.setViewport(.{ .width = @intCast(plan.width), .height = @intCast(plan.height) }, .top_left);

            var current_pipe: gpu.Pipeline = .invalid;
            const pkts = prepared.packets[plan.packet_start .. plan.packet_start + plan.packet_len];
            for (pkts) |pkt| {
                pass.setScissor(pkt.scissor, if (flip) .bottom_left else .top_left);
                if (pkt.pipeline != current_pipe) {
                    pass.setPipeline(pkt.pipeline);
                    current_pipe = pkt.pipeline;
                    self.stats.pipeline_changes += 1;
                }
                if (pkt.custom) |custom| {
                    pass.setBindings(.{
                        .vertex_buffers = &.{.{ .buffer = self.vbuf }},
                        .views = custom.views,
                        .samplers = custom.samplers,
                    });
                } else if (pkt.binding) |b| {
                    pass.setBindings(.{
                        .vertex_buffers = &.{.{ .buffer = self.vbuf }},
                        .views = &.{b.view},
                        .samplers = &.{b.sampler},
                    });
                } else {
                    pass.setBindings(.{
                        .vertex_buffers = &.{.{ .buffer = self.vbuf }},
                    });
                }
                pass.setUniforms(0, &frame_ubo);
                pass.setUniforms(1, &pkt.clip_ubo);
                if (pkt.custom) |custom| {
                    for (custom.uniforms, 2..) |bytes, slot| pass.setUniforms(@intCast(slot), bytes);
                }
                if (pkt.gradient) |*gradient| pass.setUniforms(2, gradient);
                if (pkt.blur) |*blur| pass.setUniforms(2, blur);
                if (pkt.foil_ubo) |*fu| {
                    pass.setUniforms(2, fu);
                }
                pass.draw(.{ .first = pkt.first_vertex, .count = pkt.vertex_count });
                self.stats.draws_emitted += 1;
            }
            pass.end();
            self.stats.passes_executed += 1;
        }
        if (commit_frame) self.dev.commit();

        self.stats.frames_rendered += 1;
        self.stats.ops_recorded += prepared.ops_recorded;
        self.stats.ops_culled_scissor += prepared.ops_culled_scissor;
        self.stats.ops_unsupported += prepared.ops_unsupported;
        self.stats.batches_emitted += prepared.packets.len;
        self.stats.vertices_uploaded += prepared.vertices.len;
    }

    pub fn renderSnapshot(
        self: *GpuRenderer,
        snap: *scene.snapshot.SceneSnapshot,
        swapchain: gpu.Swapchain,
        clear_color: scene.color_space.LinearPremul,
        textures: ?TextureResolver,
    ) !void {
        const sig = TargetSignature.fromSwapchain(swapchain, .rgba8, .none, 1);
        const prepared = try self.prepareSnapshot(snap, sig, swapchain.width, swapchain.height, clear_color, textures);
        self.executePass(prepared, .{ .swapchain = swapchain }, true);
    }
};

/// Offscreen render target with optional depth attachment and CPU readback support.
pub const OffscreenTarget = struct {
    dev: *gpu.Device,
    color_img: gpu.Image,
    color_view: gpu.View,
    depth_img: gpu.Image = .invalid,
    depth_view: gpu.View = .invalid,
    signature: TargetSignature,
    width: u32,
    height: u32,

    pub fn init(dev: *gpu.Device, width: u32, height: u32, signature: TargetSignature) !OffscreenTarget {
        const color_img = try dev.createImage(.{
            .width = width,
            .height = height,
            .format = signature.color_format,
            .sample_count = signature.sample_count,
            .usage = .{ .color_attachment = true, .copy_src = true },
            .label = "zer0_offscreen_color",
        });
        errdefer dev.destroy(color_img);
        const color_view = try dev.createView(.{ .color_attachment = .{ .image = color_img } });
        errdefer dev.destroy(color_view);

        var depth_img: gpu.Image = .invalid;
        var depth_view: gpu.View = .invalid;
        if (signature.depth_format != .none) {
            depth_img = try dev.createImage(.{
                .width = width,
                .height = height,
                .format = signature.depth_format,
                .sample_count = signature.sample_count,
                .usage = .{ .depth_stencil_attachment = true },
                .label = "zer0_offscreen_depth",
            });
            errdefer dev.destroy(depth_img);
            depth_view = try dev.createView(.{ .depth_stencil_attachment = .{ .image = depth_img } });
        }

        return .{
            .dev = dev,
            .color_img = color_img,
            .color_view = color_view,
            .depth_img = depth_img,
            .depth_view = depth_view,
            .signature = signature,
            .width = width,
            .height = height,
        };
    }

    pub fn deinit(self: *OffscreenTarget) void {
        if (self.depth_view != .invalid) self.dev.destroy(self.depth_view);
        if (self.depth_img != .invalid) self.dev.destroy(self.depth_img);
        if (self.color_view != .invalid) self.dev.destroy(self.color_view);
        if (self.color_img != .invalid) self.dev.destroy(self.color_img);
        self.* = undefined;
    }

    pub fn attachments(self: *const OffscreenTarget) gpu.Attachments {
        return .{
            .colors = (&self.color_view)[0..1],
            .depth_stencil = self.depth_view,
        };
    }
};

test isPlain {
    try std.testing.expect(isPlain([3][4]f32));
    try std.testing.expect(isPlain(abi.ClipUniforms));
    try std.testing.expect(!isPlain(bool));
    try std.testing.expect(!isPlain(DrawPacket));
    try std.testing.expect(!isPlain(extern struct { a: u8, b: u32 }));
}

test "pure-Zig GpuRenderer batches quads, isolates opacity groups, and grows storage and rejects unbalanced groups before beginPass" {
    var dev = try gpu.Device.init(std.testing.allocator, .{
        .backend = .dummy,
        .defaults = .{ .color_format = .rgba8, .depth_format = .depth },
    });
    defer dev.deinit();

    var renderer = try GpuRenderer.init(std.testing.allocator, &dev, 18);
    defer renderer.deinit();

    var snap = try scene.snapshot.SceneSnapshot.init(
        std.testing.allocator,
        @fromBackingInt(@intCast(1)),
        .{ .device = 1, .surface = 1, .scene = 1, .sequence = 0 },
        scene.geometry.Rect.init(0, 0, 840, 640),
        1.0,
    );
    defer snap.deinit();

    const p1 = try snap.transforms.add(snap.transforms.root_id, scene.geometry.Mat4.translation(20, 30, 0));
    const p2 = try snap.transforms.add(snap.transforms.root_id, scene.geometry.Mat4.translation(200, 30, 0));
    try snap.paint.emitSolidRect(p1, snap.clips.root_id, snap.effects.root_id, scene.geometry.Rect.init(0, 0, 100, 40), scene.color_space.LinearPremul.white_opaque, scene.ids.MountId.init(1, 1));
    try snap.paint.emitSolidRect(p2, snap.clips.root_id, snap.effects.root_id, scene.geometry.Rect.init(0, 0, 100, 40), scene.color_space.LinearPremul.white_opaque, scene.ids.MountId.init(2, 1));

    const sig = TargetSignature{ .color_format = .rgba8, .depth_format = .depth, .sample_count = 1 };
    const prep = try renderer.prepareSnapshot(&snap, sig, 840, 640, scene.color_space.LinearPremul.black_opaque, null);
    try std.testing.expectEqual(@as(usize, 1), prep.packets.len);
    try std.testing.expectEqual(@as(usize, 12), prep.vertices.len);
    try std.testing.expectEqual(@as(usize, 1), prep.passes.len);
    try std.testing.expectEqual(@as(f32, 20), prep.vertices[0].pos[0]);
    try std.testing.expectEqual(@as(f32, 30), prep.vertices[0].pos[1]);
    try std.testing.expectEqual(@as(f32, 200), prep.vertices[6].pos[0]);

    renderer.executePass(prep, .{ .swapchain = .{ .width = 840, .height = 640, .color_format = .rgba8, .depth_format = .depth } }, true);
    try std.testing.expectEqual(@as(u64, 1), renderer.stats.draws_emitted);

    // Unbalanced group_push fails cleanly before beginPass.
    try snap.paint.emit(.{
        .kind = .group_push,
        .transform = p1,
        .clip = snap.clips.root_id,
        .effect = snap.effects.root_id,
        .local_bounds = scene.geometry.Rect.zero,
        .ink_bounds = .{ .rect = scene.geometry.Rect.zero },
        .group_opacity = 0.5,
    });
    try std.testing.expectError(error.UnbalancedGroup, renderer.prepareSnapshot(&snap, sig, 840, 640, scene.color_space.LinearPremul.black_opaque, null));
    try std.testing.expectEqual(@as(u64, 1), renderer.stats.frames_rendered);

    // The group composite exceeds the initial 18 vertices.
    try snap.paint.emitSolidRect(p1, snap.clips.root_id, snap.effects.root_id, scene.geometry.Rect.init(0, 0, 10, 10), scene.color_space.LinearPremul.white_opaque, scene.ids.MountId.init(3, 1));
    try snap.paint.emit(.{
        .kind = .group_pop,
        .transform = p1,
        .clip = snap.clips.root_id,
        .effect = snap.effects.root_id,
        .local_bounds = scene.geometry.Rect.zero,
        .ink_bounds = .{ .rect = scene.geometry.Rect.zero },
        .group_opacity = 0.5,
    });
    const grown = try renderer.prepareSnapshot(&snap, sig, 840, 640, scene.color_space.LinearPremul.black_opaque, null);
    try std.testing.expect(grown.vertices.len > 18);
    try std.testing.expect(renderer.max_vertices >= grown.vertices.len);
    try std.testing.expectEqual(@as(u64, 1), renderer.stats.frames_rendered);
}

test "rotated solid keeps its four corners rather than filling its culling bounds" {
    const a = std.testing.allocator;
    var dev = try gpu.Device.init(a, .{ .backend = .dummy });
    defer dev.deinit();
    var renderer = try GpuRenderer.init(a, &dev, 6);
    defer renderer.deinit();
    var snap = try scene.snapshot.SceneSnapshot.init(a, @fromBackingInt(@intCast(1)), .{ .scene = 1, .sequence = 0 }, scene.geometry.Rect.init(0, 0, 100, 100), 2);
    defer snap.deinit();
    const mat = scene.geometry.Mat4;
    const tx = try snap.transforms.add(snap.transforms.root_id, mat.translation(20, 30, 0).mul(mat.rotationZ(std.math.pi / 4.0)));
    try snap.paint.emitSolidRect(tx, snap.clips.root_id, snap.effects.root_id, scene.geometry.Rect.init(0, 0, 20, 2), .white_opaque, scene.ids.MountId.init(1, 1));
    const prep = try renderer.prepareSnapshot(&snap, .{ .color_format = .rgba8, .depth_format = .none, .sample_count = 1 }, 200, 200, .black_opaque, null);
    try std.testing.expectEqual(6, prep.vertices.len);
    try std.testing.expectApproxEqAbs(@as(f32, 40), prep.vertices[0].pos[0], 0.001);
    try std.testing.expectApproxEqAbs(@as(f32, 88.28427), prep.vertices[1].pos[1], 0.001);
    try std.testing.expectApproxEqAbs(@as(f32, 37.17157), prep.vertices[5].pos[0], 0.001);
}

test "gradient/backdrop_blur carry native radii, large sigma uses pyramid with reuse, and glyph marks sRGB targets" {
    const a = std.testing.allocator;
    var dev = try gpu.Device.init(a, .{ .backend = .dummy });
    defer dev.deinit();
    var renderer = try GpuRenderer.init(a, &dev, 64);
    defer renderer.deinit();

    // 1. Gradient carries mode in GradientBlock[10][0] and radii in vertex params.
    var snap = try scene.snapshot.SceneSnapshot.init(a, @fromBackingInt(@intCast(1)), .{ .scene = 1, .sequence = 0 }, scene.geometry.Rect.init(0, 0, 256, 256), 1.0);
    defer snap.deinit();
    const stops = [_]scene.gradient.Stop{
        .{ .position = 0, .color = .black_opaque },
        .{ .position = 1, .color = .white_opaque },
    };
    try snap.paint.emit(.{
        .kind = .gradient,
        .transform = snap.transforms.root_id,
        .clip = snap.clips.root_id,
        .effect = snap.effects.root_id,
        .local_bounds = scene.geometry.Rect.init(0, 0, 128, 128),
        .ink_bounds = .{ .rect = scene.geometry.Rect.init(0, 0, 128, 128) },
        .radii = .{ .tl = 20, .tr = 8, .br = 16, .bl = 4 },
        .gradient = .{ .radial = .{ .center = .{ 0.5, 0.5 }, .radius = 0.5, .stops = &stops } },
    });
    const sig_unorm = TargetSignature{ .color_format = .rgba8, .depth_format = .none, .sample_count = 1 };
    const grad_prep = try renderer.prepareSnapshot(&snap, sig_unorm, 256, 256, .black_opaque, null);
    try std.testing.expectEqual(@as(usize, 1), grad_prep.packets.len);
    try std.testing.expectEqual(@as(f32, 1.0), grad_prep.packets[0].gradient.?[10][0]);
    try std.testing.expectEqual([4]f32{ 20, 8, 16, 4 }, grad_prep.vertices[0].params);

    // 2. Large-sigma backdrop_blur builds half+quarter pyramid passes, passes radii to composite, and reuses targets.
    snap.paint.clear();
    const blur_fx = try snap.effects.add(snap.effects.root_id, .{ .backdrop_blur = 14.0 });
    try snap.paint.emitSolidRect(snap.transforms.root_id, snap.clips.root_id, snap.effects.root_id, scene.geometry.Rect.init(0, 0, 256, 256), .white_opaque, scene.ids.MountId.init(1, 1));
    try snap.paint.emit(.{
        .kind = .backdrop_blur,
        .transform = snap.transforms.root_id,
        .clip = snap.clips.root_id,
        .effect = blur_fx,
        .local_bounds = scene.geometry.Rect.init(32, 32, 192, 192),
        .ink_bounds = .{ .rect = scene.geometry.Rect.init(32, 32, 192, 192) },
        .radii = .{ .tl = 24, .br = 24 },
    });
    const blur_prep = try renderer.prepareSnapshot(&snap, sig_unorm, 256, 256, .black_opaque, null);
    // Passes: capture (256x256) -> ds0 (128x128) -> ds1 (64x64) -> H (64x64) -> V (64x64) -> root (256x256)
    try std.testing.expectEqual(@as(usize, 6), blur_prep.passes.len);
    try std.testing.expectEqual(@as(u32, 128), blur_prep.passes[1].width);
    try std.testing.expectEqual(@as(u32, 64), blur_prep.passes[2].width);
    try std.testing.expectEqual(@as(u32, 64), blur_prep.passes[3].width);
    try std.testing.expectEqual(@as(u32, 64), blur_prep.passes[4].width);
    try std.testing.expectEqual(@as(u32, 256), blur_prep.passes[5].width);
    const root_plan = blur_prep.passes[5];
    const comp_pkt = blur_prep.packets[root_plan.packet_start + root_plan.packet_len - 1];
    try std.testing.expectEqual([4]f32{ 24, 0, 24, 0 }, blur_prep.vertices[comp_pkt.first_vertex].params);
    try std.testing.expectEqual(@as(usize, 1), renderer.blur_outputs.items.len);

    // Second frame with same size reuses blur_outputs without allocating another surface.
    _ = try renderer.prepareSnapshot(&snap, sig_unorm, 256, 256, .black_opaque, null);
    try std.testing.expectEqual(@as(usize, 1), renderer.blur_outputs.items.len);

    // 3. Two sibling content_blur groups in one pass get distinct blur_outputs so neither clobbers the other.
    snap.paint.clear();
    const cb_fx = try snap.effects.add(snap.effects.root_id, .{ .content_blur = 2.0 });
    for (0..2) |i| {
        const x: f32 = @floatFromInt(20 + i * 100);
        try snap.paint.emit(.{
            .kind = .group_push,
            .transform = snap.transforms.root_id,
            .clip = snap.clips.root_id,
            .effect = cb_fx,
            .local_bounds = .zero,
            .ink_bounds = .{ .rect = .zero },
        });
        try snap.paint.emitSolidRect(snap.transforms.root_id, snap.clips.root_id, snap.effects.root_id, scene.geometry.Rect.init(x, 20, 40, 40), .white_opaque, scene.ids.MountId.init(@intCast(i + 1), 1));
        try snap.paint.emit(.{
            .kind = .group_pop,
            .transform = snap.transforms.root_id,
            .clip = snap.clips.root_id,
            .effect = cb_fx,
            .local_bounds = .zero,
            .ink_bounds = .{ .rect = .zero },
        });
    }
    const two_cb = try renderer.prepareSnapshot(&snap, sig_unorm, 256, 256, .black_opaque, null);
    const cb_root = two_cb.passes[two_cb.passes.len - 1];
    try std.testing.expectEqual(@as(usize, 2), cb_root.packet_len);
    const b0 = two_cb.packets[cb_root.packet_start].binding.?.view;
    const b1 = two_cb.packets[cb_root.packet_start + 1].binding.?.view;
    try std.testing.expect(b0 != b1);

    // 4. Glyph run marks sRGB targets (params[0] = 1) vs UNORM targets (params[0] = 0).
    const DummyTex = struct {
        bind: TextureBinding,
        fn resolve(ctx: ?*anyopaque, _: u32) ?TextureBinding {
            return @as(*const @This(), @ptrCast(@alignCast(ctx.?))).bind;
        }
    };
    const tex_img = try dev.createImage(.{ .width = 4, .height = 4, .format = .r8, .usage = .{ .writes = .copy } });
    defer dev.destroy(tex_img);
    const tex_view = try dev.createView(.{ .texture = .{ .image = tex_img } });
    defer dev.destroy(tex_view);
    var dtex = DummyTex{ .bind = .{ .view = tex_view, .sampler = renderer.sampler_linear } };
    const tres = TextureResolver{ .ctx = &dtex, .resolve_fn = DummyTex.resolve };
    snap.paint.clear();
    try snap.paint.emit(.{
        .kind = .glyph_run,
        .transform = snap.transforms.root_id,
        .clip = snap.clips.root_id,
        .effect = snap.effects.root_id,
        .local_bounds = scene.geometry.Rect.init(10, 10, 16, 16),
        .ink_bounds = .{ .rect = scene.geometry.Rect.init(10, 10, 16, 16) },
        .color = .white_opaque,
        .texture_id = 1,
    });
    const g_unorm = try renderer.prepareSnapshot(&snap, sig_unorm, 256, 256, .black_opaque, tres);
    try std.testing.expectEqual(@as(f32, 0.0), g_unorm.vertices[0].params[0]);
    const sig_srgb = TargetSignature{ .color_format = .sbgr8a8, .depth_format = .none, .sample_count = 1 };
    const g_srgb = try renderer.prepareSnapshot(&snap, sig_srgb, 256, 256, .black_opaque, tres);
    try std.testing.expectEqual(@as(f32, 1.0), g_srgb.vertices[0].params[0]);
}

test "a run of glyphs draws just what the same glyphs draw one by one" {
    const a = std.testing.allocator;
    var dev = try gpu.Device.init(a, .{ .backend = .dummy });
    defer dev.deinit();
    var renderer = try GpuRenderer.init(a, &dev, 64);
    defer renderer.deinit();
    const DummyTex = struct {
        bind: TextureBinding,
        fn resolve(ctx: ?*anyopaque, _: u32) ?TextureBinding {
            return @as(*const @This(), @ptrCast(@alignCast(ctx.?))).bind;
        }
    };
    const tex_img = try dev.createImage(.{ .width = 4, .height = 4, .format = .r8, .usage = .{ .writes = .copy } });
    defer dev.destroy(tex_img);
    const tex_view = try dev.createView(.{ .texture = .{ .image = tex_img } });
    defer dev.destroy(tex_view);
    var dtex = DummyTex{ .bind = .{ .view = tex_view, .sampler = renderer.sampler_linear } };
    const tres = TextureResolver{ .ctx = &dtex, .resolve_fn = DummyTex.resolve };
    const sig = TargetSignature{ .color_format = .rgba8, .depth_format = .none, .sample_count = 1 };

    var snap = try scene.snapshot.SceneSnapshot.init(a, @fromBackingInt(@intCast(1)), .{ .scene = 1, .sequence = 0 }, scene.geometry.Rect.init(0, 0, 100, 40), 1.5);
    defer snap.deinit();
    const moved = try snap.transforms.add(snap.transforms.root_id, scene.geometry.Mat4.translation(3.3, 4.7, 0));
    const clip = try snap.clips.add(snap.clips.root_id, snap.transforms.root_id, .rect, .{ .rect = .init(0, 0, 60, 40) });
    const red = scene.color_space.LinearPremul.fromLinearStraight(1, 0, 0, 1);
    // The last one is out of the clip, and one has a color of its own.
    const glyphs = [_]scene.paint_record.GlyphQuad{
        .{ .local_bounds = .init(1.2, 2.1, 7, 9), .source_uv = .init(0, 0, 0.25, 0.5), .texture_id = 1 },
        .{ .local_bounds = .init(9.6, 2.4, 6, 9), .source_uv = .init(0.25, 0, 0.25, 0.5), .texture_id = 1, .color = red },
        .{ .local_bounds = .init(17.1, 1.9, 7, 10), .source_uv = .init(0.5, 0, 0.25, 0.5), .texture_id = 1 },
        .{ .local_bounds = .init(80, 2, 7, 9), .source_uv = .init(0.75, 0, 0.25, 0.5), .texture_id = 1 },
    };
    for (glyphs) |g| try snap.paint.emit(.{
        .kind = .glyph_run,
        .transform = moved,
        .clip = clip,
        .effect = snap.effects.root_id,
        .local_bounds = g.local_bounds,
        .ink_bounds = .fromRect(g.local_bounds),
        .color = g.color orelse .white_opaque,
        .texture_id = g.texture_id,
        .source_uv = g.source_uv,
    });
    const single = try renderer.prepareSnapshot(&snap, sig, 150, 60, .black_opaque, tres);
    const single_vertices = try a.dupe(abi.UiVertex, single.vertices);
    defer a.free(single_vertices);
    const single_packets = single.packets.len;

    snap.paint.clear();
    var bounds = glyphs[0].local_bounds;
    for (glyphs[1..]) |g| bounds = bounds.unite(g.local_bounds);
    try snap.paint.emit(.{
        .kind = .glyph_run,
        .glyphs = &glyphs,
        .transform = moved,
        .clip = clip,
        .effect = snap.effects.root_id,
        .local_bounds = bounds,
        .ink_bounds = .fromRect(bounds),
        .color = .white_opaque,
        .texture_id = 1,
        .source_uv = glyphs[0].source_uv,
    });
    const run = try renderer.prepareSnapshot(&snap, sig, 150, 60, .black_opaque, tres);
    try std.testing.expectEqual(@as(usize, 18), single_vertices.len);
    try std.testing.expectEqualSlices(u8, std.mem.sliceAsBytes(single_vertices), std.mem.sliceAsBytes(run.vertices));
    try std.testing.expectEqual(single_packets, run.packets.len);
}
