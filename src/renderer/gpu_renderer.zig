//! Pure-Zig GPU renderer connecting `src/spirv/` (built-in binary SPIR-V 1.3
//! shaders with zero external compiler calls), `src/gpu/` (`Device`/`Pass`),
//! and `src/scene/` (`SceneSnapshot` with real `TransformTree`, `ClipTree`,
//! nested rounded clips, and isolated offscreen opacity groups).
//!
//! Coordinate convention (single source of truth):
//! - `local_bounds` on each `PaintOp` are logical coordinates inside its `TransformId`.
//! - `TransformTree.ensureWorld` maps local corners to logical window coordinates.
//! - Multiplying by `snap.scale_factor` gives top-left physical framebuffer pixels.
//! - `spirv.shaders.buildUiQuadVert` maps top-left physical pixels to Vulkan's
//!   flipped-viewport NDC (`(-1, +1)` top-left, `(+1, -1)` bottom-right).
//!
//! Strict prepare-before-pass contract:
//! - ALL fallible work (transform resolution, clip scissor & rounded clip
//!   resolution, group stack balance checks, pooled offscreen group surface
//!   allocation, vertex buffer capacity checks, shader/pipeline lookup,
//!   unsupported-op checks) runs inside `prepareSnapshot` BEFORE `beginPass`.
//!   A failed prepare never opens, partially encodes, or commits a GPU pass.
const std = @import("std");
const gpu = @import("../gpu/root.zig");
const spirv = @import("../spirv/root.zig");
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

const GradientBlock = [10][4]f32;

pub const DrawPacket = struct {
    gradient: ?GradientBlock = null,
    custom: ?CustomMaterial = null,
    pipeline: gpu.Pipeline,
    scissor: gpu.Rect,
    clip_ubo: abi.ClipUniforms = .{},
    foil_ubo: ?abi.FoilParams = null,
    first_vertex: u32,
    vertex_count: u32,
    binding: ?TextureBinding = null,
};

pub const PassPlan = struct {
    /// `null` targets the caller's swapchain / offscreen target; non-null indexes `group_targets`.
    surface_idx: ?usize,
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
};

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

pub const GpuRenderer = struct {
    custom_materials: ?CustomResolver = null,
    allocator: std.mem.Allocator,
    dev: *gpu.Device,
    cache: pipeline_cache.PipelineCache,
    vbuf: gpu.Buffer,
    sampler_linear: gpu.Sampler,
    max_vertices: usize,

    // Scratch buffers reused across frames (prepared strictly before beginPass).
    vertices: std.ArrayList(abi.UiVertex) = .empty,
    packets: std.ArrayList(DrawPacket) = .empty,
    passes: std.ArrayList(PassPlan) = .empty,
    pass_builds_pool: std.ArrayList(PassBuild) = .empty,
    group_stack_scratch: std.ArrayList(GroupFrame) = .empty,

    // Reusable offscreen targets for isolated opacity groups (rebuilt on resize/format change).
    group_targets: std.ArrayList(GroupSurface) = .empty,
    group_width: u32 = 0,
    group_height: u32 = 0,
    group_format: gpu.PixelFormat = .rgba8,

    // Pure-Zig SPIR-V bytecode retained for diagnostics & hot rebuild.
    vs_ui_quad: []align(4) u8,
    fs_ui_solid: []align(4) u8,
    fs_ui_shape: []align(4) u8,
    fs_ui_textured: []align(4) u8,
    fs_ui_glyph: []align(4) u8,
    fs_ui_foil: []align(4) u8,

    // Compiled GPU shader handles.
    sh_gradient: gpu.Shader,
    fs_gradient: []align(4) u8,
    sh_solid: gpu.Shader,
    sh_shape: gpu.Shader,
    sh_blur: gpu.Shader,
    fs_blur: []align(4) u8,
    sh_textured: gpu.Shader,
    sh_glyph: gpu.Shader,
    sh_foil: gpu.Shader,

    materials: ?MaterialResolver = null,
    strict_ops: bool = false,
    stats: RenderStats = .{},

    pub fn init(allocator: std.mem.Allocator, dev: *gpu.Device, max_vertices: usize) !GpuRenderer {
        const cap = @max(max_vertices, 6);
        const vs_ui_quad = try spirv.shaders.buildUiQuadVert(allocator);
        errdefer allocator.free(vs_ui_quad);
        const fs_ui_solid = try spirv.shaders.buildUiSolidFrag(allocator);
        errdefer allocator.free(fs_ui_solid);
        const fs_ui_shape = try spirv.shaders.buildUiShapeFrag(allocator);
        errdefer allocator.free(fs_ui_shape);
        const fs_ui_textured = try spirv.shaders.buildUiSampledFrag(allocator, false);
        errdefer allocator.free(fs_ui_textured);
        const fs_ui_glyph = try spirv.shaders.buildUiSampledFrag(allocator, true);
        errdefer allocator.free(fs_ui_glyph);
        const fs_ui_foil = try spirv.shaders.buildUiFoilFrag(allocator);
        errdefer allocator.free(fs_ui_foil);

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

        const fs_gradient = try spirv.shaders.buildGradientFrag(allocator);
        errdefer allocator.free(fs_gradient);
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
        const fs_blur = try spirv.shaders.buildUiBlurFrag(allocator);
        errdefer allocator.free(fs_blur);
        const sh_blur = try cache.createSpirvShader(dev, vs_ui_quad, fs_blur, .{
            .stages = .{ .render = .{
                .vertex = .{ .code = .{ .bytecode = vs_ui_quad } },
                .fragment = .{ .code = .{ .bytecode = fs_blur } },
            } },
            .uniform_blocks = &ubos,
            .views = &tex_views,
            .samplers = &tex_smps,
            .texture_sampler_pairs = &tex_pairs,
            .label = "zer0_ui_blur",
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

        return .{
            .allocator = allocator,
            .dev = dev,
            .cache = cache,
            .vbuf = vbuf,
            .sampler_linear = sampler_linear,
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
            .sh_textured = sh_textured,
            .sh_glyph = sh_glyph,
            .sh_foil = sh_foil,
            .stats = .{
                .spirv_bytes_emitted = vs_ui_quad.len + fs_blur.len + fs_gradient.len + fs_ui_solid.len + fs_ui_shape.len + fs_ui_textured.len + fs_ui_glyph.len + fs_ui_foil.len,
            },
        };
    }

    pub fn deinit(self: *GpuRenderer) void {
        self.releaseGroupTargets();
        self.group_targets.deinit(self.allocator);
        for (self.pass_builds_pool.items) |*pb| pb.deinit(self.allocator);
        self.pass_builds_pool.deinit(self.allocator);
        self.group_stack_scratch.deinit(self.allocator);
        self.passes.deinit(self.allocator);
        self.vertices.deinit(self.allocator);
        self.packets.deinit(self.allocator);
        if (self.sampler_linear != .invalid) self.dev.destroy(self.sampler_linear);
        if (self.vbuf != .invalid) self.dev.destroy(self.vbuf);
        self.cache.deinit(self.dev);
        self.allocator.free(self.fs_ui_foil);
        self.allocator.free(self.fs_ui_glyph);
        self.allocator.free(self.fs_blur);
        self.allocator.free(self.fs_ui_textured);
        self.allocator.free(self.fs_ui_shape);
        self.allocator.free(self.fs_gradient);
        self.allocator.free(self.fs_ui_solid);
        self.allocator.free(self.vs_ui_quad);
        self.* = undefined;
    }

    fn releaseGroupTargets(self: *GpuRenderer) void {
        for (self.group_targets.items) |*gs| gs.deinit();
        self.group_targets.clearRetainingCapacity();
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

    fn finishPass(self: *GpuRenderer, pb: *const PassBuild, surface: ?usize) !void {
        const start = self.packets.items.len;
        try self.packets.appendSlice(self.allocator, pb.packets.items);
        try self.passes.append(self.allocator, .{ .surface_idx = surface, .clear_color = pb.clear_color, .packet_start = start, .packet_len = pb.packets.items.len });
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

    /// Fill one horizontal span per winding interval, including implicit
    /// closing edges for open contours. Evaluate coverage at pixel centers.
    fn appendFill(self: *GpuRenderer, points: []scene.path.Pt, contours: []const usize, op: scene.paint_record.PaintOp, world: scene.geometry.Mat4, scale: f32, bounds: scene.geometry.Rect) !void {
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
        const crossings = try self.allocator.alloc(Crossing, points.len);
        defer self.allocator.free(crossings);
        var y = @floor(bounds.origin.y) + 0.5;
        while (y < bounds.bottom()) : (y += 1) {
            var count: usize = 0;
            for (contours, 0..) |begin, i| {
                const end = if (i + 1 < contours.len) contours[i + 1] else points.len;
                if (end <= begin + 1) continue;
                var a = points[end - 1];
                for (points[begin..end]) |b| {
                    defer a = b;
                    if ((a.y > y) == (b.y > y)) continue;
                    crossings[count] = .{ .x = a.x + (y - a.y) * (b.x - a.x) / (b.y - a.y), .winding = if (b.y > a.y) 1 else -1 };
                    count += 1;
                }
            }
            std.mem.sort(Crossing, crossings[0..count], {}, Crossing.less);
            var winding: i32 = 0;
            var left: f32 = 0;
            for (crossings[0..count]) |edge| {
                const right = @ceil(std.math.clamp(edge.x, bounds.origin.x, bounds.right()) - 0.5);
                const inside = if (op.fill_rule == .even_odd) @mod(winding, 2) != 0 else winding != 0;
                if (inside and right > left) _ = try self.appendQuad(scene.geometry.Rect.init(left, y - 0.5, right - left, 1), .zero, op.color, @splat(0), @splat(0));
                winding += edge.winding;
                left = right;
            }
        }
    }

    /// Flatten once, then emit horizontal coverage spans. Overlapping stroke
    /// segments are unioned before blending so translucent joins stay uniform.
    fn appendPath(self: *GpuRenderer, path: *const scene.path.Path2D, op: scene.paint_record.PaintOp, world: scene.geometry.Mat4, scale: f32, bounds: scene.geometry.Rect) !void {
        var points: std.ArrayList(scene.path.Pt) = .empty;
        defer points.deinit(self.allocator);
        var contours: std.ArrayList(usize) = .empty;
        defer contours.deinit(self.allocator);
        try path.flatten(self.allocator, .standard, scale, &points, &contours);
        if (op.kind == .path_fill) return self.appendFill(points.items, contours.items, op, world, scale, bounds);
        if (op.border_width <= 0) return;
        const inverse = world.inverseHomography2D() orelse return;
        const radius = op.border_width * 0.5;
        var y = @floor(bounds.origin.y);
        while (y < bounds.bottom()) : (y += 1) {
            var start: ?f32 = null;
            var x = @floor(bounds.origin.x);
            while (x <= @ceil(bounds.right())) : (x += 1) {
                const inside = hit: {
                    if (x >= @ceil(bounds.right())) break :hit false;
                    const local = scene.geometry.unprojectWithHomography(inverse, (x + 0.5) / scale, (y + 0.5) / scale) orelse break :hit false;
                    const px: f32 = @floatCast(local.x);
                    const py: f32 = @floatCast(local.y);
                    for (contours.items, 0..) |begin, i| {
                        const end = if (i + 1 < contours.items.len) contours.items[i + 1] else points.items.len;
                        var k = begin + 1;
                        while (k < end) : (k += 1) {
                            const a = points.items[k - 1];
                            const b = points.items[k];
                            const dx = b.x - a.x;
                            const dy = b.y - a.y;
                            const t = std.math.clamp(((px - a.x) * dx + (py - a.y) * dy) / @max(dx * dx + dy * dy, 1e-12), 0, 1);
                            const ex = px - a.x - t * dx;
                            const ey = py - a.y - t * dy;
                            if (ex * ex + ey * ey <= radius * radius) break :hit true;
                        }
                    }
                    break :hit false;
                };
                if (inside) {
                    if (start == null) start = x;
                } else if (start) |left| {
                    _ = try self.appendQuad(scene.geometry.Rect.init(left, y, x - left, 1), .zero, op.color, @splat(0), @splat(0));
                    start = null;
                }
            }
        }
    }

    fn mapWorldRect(tw: scene.geometry.Mat4, local: scene.geometry.Rect, scale: f32) ?scene.geometry.Rect {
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
                if (inv[6] != 0 or inv[7] != 0 or inv[8] != 1) return error.UnsupportedClipKind;
                const rect = node.shape.rect;
                const hw = rect.size.width * 0.5;
                const hh = rect.size.height * 0.5;
                const r = node.shape.radii.normalizeFor(rect.size.width, rect.size.height);
                ubo.slots[count] = .{
                    .{ (rect.origin.x + hw) * scale, (rect.origin.y + hh) * scale, hw * scale, hh * scale },
                    .{ r.tl * scale, r.tr * scale, r.br * scale, r.bl * scale },
                    .{ @floatCast(inv[0]), @floatCast(inv[1]), @floatCast(inv[2] * scale), 1 },
                    .{ @floatCast(inv[3]), @floatCast(inv[4]), @floatCast(inv[5] * scale), 0 },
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
        clip_ubo: abi.ClipUniforms,
        first_v: u32,
        count: u32,
        binding: ?TextureBinding,
    ) !void {
        return self.pushPacketWithMaterial(list, pipe, scissor, clip_ubo, null, first_v, count, binding);
    }

    fn pushPacketWithMaterial(
        self: *GpuRenderer,
        list: *std.ArrayList(DrawPacket),
        pipe: gpu.Pipeline,
        scissor: gpu.Rect,
        clip_ubo: abi.ClipUniforms,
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
            if (last.custom == null and foil_ubo == null and last.foil_ubo == null and last.pipeline == pipe and same_scissor and same_bind and last.clip_ubo.eql(clip_ubo) and last.first_vertex + last.vertex_count == first_v) {
                last.vertex_count += count;
                return;
            }
        }
        try list.append(self.allocator, .{
            .pipeline = pipe,
            .scissor = scissor,
            .clip_ubo = clip_ubo,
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

        for (snap.paint.ops.items) |op| {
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
                try self.finishPass(&self.pass_builds_pool.items[grp.pass_idx], grp.surface_idx);
                const parent_pass_idx = if (self.group_stack_scratch.items.len > 0) self.group_stack_scratch.items[self.group_stack_scratch.items.len - 1].pass_idx else 0;
                const raw_bounds = grp.bounds_px orelse continue;
                const halo = @ceil(grp.content_sigma * 2);
                const expanded = scene.geometry.Rect.init(raw_bounds.origin.x - halo, raw_bounds.origin.y - halo, raw_bounds.size.width + halo * 2, raw_bounds.size.height + halo * 2);
                const clamped_bounds = expanded.intersect(vp_full_px) orelse continue;
                if (grp.opacity <= 0.0) continue;

                const parent_pb = &self.pass_builds_pool.items[parent_pass_idx];
                const clip_res = try snap.clips.resolveScreenClip(&snap.transforms, grp.clip);
                if (clip_res.empty) continue;
                const eff_clip = clip_res.scissor.intersect(vp_logical) orelse continue;
                const scissor = clipToScissor(eff_clip, scale, viewport_w, viewport_h) orelse continue;
                const clip_ubo = try resolveRoundedClips(snap, grp.clip, scale);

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
                const pipe = try self.cache.getOrCreatePipeline(self.dev, if (grp.content_sigma > 0) self.sh_blur else self.sh_textured, parent_pb.target_sig, grp.blend_mode, .ui_quad);
                const first = try self.appendQuad(clamped_bounds, uv, tint, .{ grp.content_sigma / vp_w_f, grp.content_sigma / vp_h_f, 0, 0 }, .{ cx, cy, hw, hh });
                const bind: TextureBinding = .{
                    .view = self.group_targets.items[grp.surface_idx].sampled_view,
                    .sampler = self.sampler_linear,
                };
                try self.pushOrMergePacket(&parent_pb.packets, pipe, scissor, clip_ubo, first, 6, bind);
                expandGroupBounds(self.group_stack_scratch.items, clamped_bounds);
                continue;
            }

            const active_pass_idx = if (self.group_stack_scratch.items.len > 0) self.group_stack_scratch.items[self.group_stack_scratch.items.len - 1].pass_idx else 0;
            const active_pb = &self.pass_builds_pool.items[active_pass_idx];

            const tw = try snap.transforms.ensureWorld(op.transform);
            if (tw.singular) {
                culled += 1;
                continue;
            }
            const clip_res = try snap.clips.resolveScreenClip(&snap.transforms, op.clip);
            if (clip_res.empty) {
                culled += 1;
                continue;
            }
            const eff_clip = clip_res.scissor.intersect(vp_logical) orelse {
                culled += 1;
                continue;
            };
            const scissor = clipToScissor(eff_clip, scale, viewport_w, viewport_h) orelse {
                culled += 1;
                continue;
            };
            const clip_ubo = try resolveRoundedClips(snap, op.clip, scale);

            const world_px = mapWorldRect(tw.world, op.local_bounds, scale) orelse {
                culled += 1;
                continue;
            };
            const sc_rect = scene.geometry.Rect.init(
                @floatFromInt(scissor.x),
                @floatFromInt(scissor.y),
                @floatFromInt(scissor.width),
                @floatFromInt(scissor.height),
            );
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

            const cx = world_px.origin.x + world_px.size.width * 0.5;
            const cy = world_px.origin.y + world_px.size.height * 0.5;
            const hw = world_px.size.width * 0.5;
            const hh = world_px.size.height * 0.5;

            const corners = op.radii.normalizeFor(world_px.size.width / scale, world_px.size.height / scale);
            const radii = [4]f32{ corners.tl * scale, corners.tr * scale, corners.br * scale, corners.bl * scale };
            switch (op.kind) {
                .rect => {
                    const pipe = try self.cache.getOrCreatePipeline(self.dev, self.sh_solid, active_pb.target_sig, op.blend_mode, .ui_quad);
                    // The projected bounding box is conservative for culling. Rotated
                    // and sheared solid fills need their actual corners for rasterization.
                    const first = if (tw.world.isAxisAligned2D())
                        try self.appendQuad(world_px, op.source_uv, op.color, .{ 0, 0, 0, 0 }, .{ cx, cy, hw, hh })
                    else blk: {
                        const start = try self.appendQuad(op.local_bounds, op.source_uv, op.color, .{ 0, 0, 0, 0 }, .{ cx, cy, hw, hh });
                        for (self.vertices.items[start..]) |*v| {
                            const pos = tw.world.projectPoint2D(v.pos[0], v.pos[1]) orelse return error.UnsupportedProjection;
                            v.pos = .{ @floatCast(pos.x * scale), @floatCast(pos.y * scale) };
                        }
                        break :blk start;
                    };
                    try self.pushOrMergePacket(&active_pb.packets, pipe, scissor, clip_ubo, first, 6, null);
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
                    try self.finishPass(active_pb, surface);
                    active_pb.packets.clearRetainingCapacity();
                    active_pb.clear_color = .transparent;
                    const bind = TextureBinding{ .view = self.group_targets.items[surface].sampled_view, .sampler = self.sampler_linear };
                    const copy_pipe = try self.cache.getOrCreatePipeline(self.dev, self.sh_textured, active_pb.target_sig, .source_over, .ui_quad);
                    const copy = try self.appendQuad(vp_full_px, scene.geometry.Rect.init(0, 0, 1, 1), .white_opaque, @splat(0), .{ vp_w_f / 2, vp_h_f / 2, vp_w_f / 2, vp_h_f / 2 });
                    try self.pushOrMergePacket(&active_pb.packets, copy_pipe, .{ .width = @intCast(viewport_w), .height = @intCast(viewport_h) }, .{}, copy, 6, bind);
                    const pipe = try self.cache.getOrCreatePipeline(self.dev, self.sh_blur, active_pb.target_sig, op.blend_mode, .ui_quad);
                    const uv = scene.geometry.Rect.init(world_px.origin.x / vp_w_f, world_px.origin.y / vp_h_f, world_px.size.width / vp_w_f, world_px.size.height / vp_h_f);
                    const first = try self.appendQuad(world_px, uv, .white_opaque, .{ sigma / vp_w_f, sigma / vp_h_f, 0, 0 }, .{ cx, cy, hw, hh });
                    try self.pushOrMergePacket(&active_pb.packets, pipe, scissor, clip_ubo, first, 6, bind);
                    if (effect.op == .glass) {
                        const glass_pipe = try self.cache.getOrCreatePipeline(self.dev, self.sh_shape, active_pb.target_sig, .source_over, .ui_quad);
                        const tint = try self.appendQuad(world_px, scene.geometry.Rect.init(0, 1, 0, 0), effect.op.glass.tint, radii, .{ cx, cy, hw, hh });
                        try self.pushOrMergePacket(&active_pb.packets, glass_pipe, scissor, clip_ubo, tint, 6, null);
                    }
                    expandGroupBounds(self.group_stack_scratch.items, world_px);
                },
                .path_fill, .path_stroke => {
                    const path = op.path orelse return error.MissingPath;
                    const pipe = try self.cache.getOrCreatePipeline(self.dev, self.sh_solid, active_pb.target_sig, op.blend_mode, .ui_quad);
                    const start: u32 = @intCast(self.vertices.items.len);
                    try self.appendPath(path, op, tw.world, scale, draw_rect_px.intersect(sc_rect).?);
                    const count: u32 = @intCast(self.vertices.items.len - start);
                    if (count != 0) try self.pushOrMergePacket(&active_pb.packets, pipe, scissor, clip_ubo, start, count, null);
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
                        try self.pushOrMergePacket(&active_pb.packets, pipe, scissor, clip_ubo, first, 6, null);
                        expandGroupBounds(self.group_stack_scratch.items, rect);
                    }
                },
                .gradient => {
                    const fill = op.gradient orelse return error.MissingGradient;
                    var data: GradientBlock = @splat(@splat(0));
                    const mode: f32 = switch (fill) {
                        .linear => 0,
                        .radial => 1,
                        .mesh => 2,
                    };
                    switch (fill) {
                        .mesh => |colors| for (colors, 0..) |c, i| {
                            data[i] = .{ c.r, c.g, c.b, c.a };
                        },
                        inline .linear, .radial => |g| {
                            if (g.stops.len == 0 or g.stops.len > 8) return error.InvalidGradient;
                            for (0..8) |i| {
                                const stop = g.stops[@min(i, g.stops.len - 1)];
                                if (i > 0 and stop.position < data[8 + (i - 1) / 4][(i - 1) % 4]) return error.InvalidGradient;
                                const c = stop.color;
                                data[i] = .{ c.r, c.g, c.b, c.a };
                                data[8 + i / 4][i % 4] = stop.position;
                            }
                        },
                    }
                    const pipe = try self.cache.getOrCreatePipeline(self.dev, self.sh_gradient, active_pb.target_sig, op.blend_mode, .ui_quad);
                    const first = try self.appendQuad(world_px, scene.geometry.Rect.init(0, 0, 1, 1), op.color, .{ mode, 0, 0, 0 }, .{ cx, cy, hw, hh });
                    for (self.vertices.items[first..]) |*vertex| {
                        const uv = vertex.uv;
                        switch (fill) {
                            .linear => |g| {
                                const dx = g.end[0] - g.start[0];
                                const dy = g.end[1] - g.start[1];
                                const denom = dx * dx + dy * dy;
                                if (!(denom > 0)) return error.InvalidGradient;
                                vertex.uv[0] = ((uv[0] - g.start[0]) * dx + (uv[1] - g.start[1]) * dy) / denom;
                            },
                            .radial => |g| {
                                if (!(g.radius > 0)) return error.InvalidGradient;
                                vertex.uv = .{ (uv[0] - g.center[0]) / g.radius, (uv[1] - g.center[1]) / g.radius };
                            },
                            .mesh => {},
                        }
                    }
                    try active_pb.packets.append(self.allocator, .{ .pipeline = pipe, .gradient = data, .scissor = scissor, .clip_ubo = clip_ubo, .first_vertex = first, .vertex_count = 6, .binding = null });
                    expandGroupBounds(self.group_stack_scratch.items, world_px);
                },
                .rounded_rect => {
                    const pipe = try self.cache.getOrCreatePipeline(self.dev, self.sh_shape, active_pb.target_sig, op.blend_mode, .ui_quad);
                    const first = try self.appendQuad(world_px, scene.geometry.Rect.init(0, 1, 0, 0), op.color, radii, .{ cx, cy, hw, hh });
                    try self.pushOrMergePacket(&active_pb.packets, pipe, scissor, clip_ubo, first, 6, null);
                    expandGroupBounds(self.group_stack_scratch.items, world_px);
                },
                .border => {
                    const pipe = try self.cache.getOrCreatePipeline(self.dev, self.sh_shape, active_pb.target_sig, op.blend_mode, .ui_quad);
                    const bw = op.border_width * scale;
                    const first = try self.appendQuad(world_px, scene.geometry.Rect.init(bw, 2, 0, 0), op.color, radii, .{ cx, cy, hw, hh });
                    try self.pushOrMergePacket(&active_pb.packets, pipe, scissor, clip_ubo, first, 6, null);
                    expandGroupBounds(self.group_stack_scratch.items, world_px);
                },
                .shadow => {
                    const pipe = try self.cache.getOrCreatePipeline(self.dev, self.sh_shape, active_pb.target_sig, op.blend_mode, .ui_quad);
                    const sigma: f32 = @floatCast(@max(op.blur_sigma, 0.5) * snap.scale_factor);
                    const first = try self.appendQuad(draw_rect_px, scene.geometry.Rect.init(sigma, 3, 0, 0), op.color, radii, .{ cx, cy, hw, hh });
                    try self.pushOrMergePacket(&active_pb.packets, pipe, scissor, clip_ubo, first, 6, null);
                    expandGroupBounds(self.group_stack_scratch.items, draw_rect_px);
                },
                .image => {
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
                    const pipe = try self.cache.getOrCreatePipeline(self.dev, self.sh_textured, active_pb.target_sig, op.blend_mode, .ui_quad);
                    const first = try self.appendQuad(world_px, op.source_uv, op.color, radii, .{ cx, cy, hw, hh });
                    try self.pushOrMergePacket(&active_pb.packets, pipe, scissor, clip_ubo, first, 6, bind);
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
                    const pipe = try self.cache.getOrCreatePipeline(self.dev, self.sh_glyph, active_pb.target_sig, op.blend_mode, .ui_quad);
                    const first = try self.appendQuad(world_px, op.source_uv, op.color, .{ 0, 0, 0, 5 }, .{ cx, cy, hw, hh });
                    try self.pushOrMergePacket(&active_pb.packets, pipe, scissor, clip_ubo, first, 6, bind);
                    expandGroupBounds(self.group_stack_scratch.items, world_px);
                },
                .material => {
                    if (self.custom_materials) |resolver| {
                        if (try resolver.resolve(resolver.ctx, op, active_pb.target_sig)) |custom| {
                            if (custom.views.len > gpu.max_views or custom.samplers.len > gpu.max_samplers or custom.uniforms.len > 6 or custom.pipeline == .invalid) return error.InvalidMaterial;
                            const first = try self.appendQuad(world_px, op.source_uv, op.color, radii, .{ cx, cy, hw, hh });
                            try active_pb.packets.append(self.allocator, .{
                                .pipeline = custom.pipeline,
                                .custom = custom,
                                .scissor = scissor,
                                .clip_ubo = clip_ubo,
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
                    const r = op.radii.maxRadius() * scale;
                    const first = try self.appendQuad(world_px, op.source_uv, op.color, .{ r, 0, 0, 6 }, .{ cx, cy, hw, hh });
                    try self.pushPacketWithMaterial(&active_pb.packets, pipe, scissor, clip_ubo, fparams, first, 6, null);
                    expandGroupBounds(self.group_stack_scratch.items, world_px);
                },
                .group_push, .group_pop => unreachable,
            }
        }

        if (self.group_stack_scratch.items.len != 0) return error.UnbalancedGroup;

        try self.finishPass(&self.pass_builds_pool.items[0], null);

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

        const frame_ubo: abi.FrameUniforms = .{
            .viewport_scale = .{
                @floatFromInt(prepared.viewport_w),
                @floatFromInt(prepared.viewport_h),
                prepared.scale_factor,
                0.0,
            },
        };

        for (prepared.passes) |plan| {
            const pass_desc: gpu.PassDesc = if (plan.surface_idx) |si| .{
                .target = .{ .attachments = self.group_targets.items[si].target.attachments() },
                .colors = &.{.{
                    .load = .{ .clear = .{ plan.clear_color.r, plan.clear_color.g, plan.clear_color.b, plan.clear_color.a } },
                    .store = .store,
                }},
                .label = "zer0_opacity_group_pass",
            } else switch (target) {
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
            };

            var pass = self.dev.beginPass(pass_desc);
            pass.setViewport(.{ .width = @intCast(prepared.viewport_w), .height = @intCast(prepared.viewport_h) }, .top_left);

            var current_pipe: gpu.Pipeline = .invalid;
            const pkts = prepared.packets[plan.packet_start .. plan.packet_start + plan.packet_len];
            for (pkts) |pkt| {
                pass.setScissor(pkt.scissor, .top_left);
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
