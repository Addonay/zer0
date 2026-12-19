//! Pure-Zig GPU renderer connecting `src/spirv/` (built-in binary SPIR-V 1.3
//! shaders with zero external compiler calls), `src/gpu/` (`Device`/`Pass`),
//! `src/scene/` (`SceneSnapshot`/`batcher`/`RenderGraph`), `TextureAtlas`, and
//! `UniformRing`. Runs headlessly against `gpu.Backend.dummy` and natively on
//! Vulkan/D3D12/Metal/WebGPU/GL.
const std = @import("std");
const gpu = @import("../gpu/root.zig");
const spirv = @import("../spirv/root.zig");
const scene = @import("../scene/root.zig");
const abi = @import("abi.zig");
const uniform_ring = @import("uniform_ring.zig");
const atlas_mod = @import("atlas.zig");
const pipeline_cache = @import("pipeline_cache.zig");

pub const RenderStats = struct {
    frames_rendered: u64 = 0,
    draws_emitted: u64 = 0,
    uniform_bytes_written: usize = 0,
    spirv_bytes_emitted: usize = 0,
    culled_scissor: u64 = 0,
};

pub const GpuRenderer = struct {
    allocator: std.mem.Allocator,
    dev: *gpu.Device,
    color_format: gpu.PixelFormat,
    cache: pipeline_cache.PipelineCache,
    uniforms: uniform_ring.UniformRing,
    atlas: atlas_mod.TextureAtlas,

    // Pure-Zig SPIR-V bytecode retained for diagnostics & hot rebuild.
    vs_fullscreen: []align(4) u8,
    fs_solid: []align(4) u8,
    fs_rounded: []align(4) u8,
    fs_textured: []align(4) u8,
    fs_blur: []align(4) u8,
    fs_foil: []align(4) u8,

    // Compiled GPU shader handles.
    sh_solid: gpu.Shader,
    sh_rounded: gpu.Shader,
    sh_textured: gpu.Shader,
    sh_blur: gpu.Shader,
    sh_foil: gpu.Shader,

    stats: RenderStats = .{},

    pub fn init(allocator: std.mem.Allocator, dev: *gpu.Device, color_format: gpu.PixelFormat) !GpuRenderer {
        const vs_fullscreen = try spirv.shaders.buildFullscreenVert(allocator);
        errdefer allocator.free(vs_fullscreen);
        const fs_solid = try spirv.shaders.buildSolidColorFrag(allocator);
        errdefer allocator.free(fs_solid);
        const fs_rounded = try spirv.shaders.buildRoundedRectFrag(allocator);
        errdefer allocator.free(fs_rounded);
        const fs_textured = try spirv.shaders.buildTexturedQuadFrag(allocator);
        errdefer allocator.free(fs_textured);
        const fs_blur = try spirv.shaders.buildBlurFrag(allocator);
        errdefer allocator.free(fs_blur);
        const fs_foil = try spirv.shaders.buildFoilFrag(allocator);
        errdefer allocator.free(fs_foil);

        var cache = pipeline_cache.PipelineCache.init(allocator);
        errdefer cache.deinit(dev);

        const sh_solid = try cache.createSpirvShader(dev, vs_fullscreen, fs_solid, .{
            .stages = .{ .render = .{
                .vertex = .{ .code = .{ .bytecode = vs_fullscreen } },
                .fragment = .{ .code = .{ .bytecode = fs_solid } },
            } },
            .uniform_blocks = &.{.{ .slot = 0, .stage = .fragment, .size = @sizeOf(abi.SolidColorUniforms) }},
            .label = "zer0_solid",
        });
        const sh_rounded = try cache.createSpirvShader(dev, vs_fullscreen, fs_rounded, .{
            .stages = .{ .render = .{
                .vertex = .{ .code = .{ .bytecode = vs_fullscreen } },
                .fragment = .{ .code = .{ .bytecode = fs_rounded } },
            } },
            .uniform_blocks = &.{.{ .slot = 0, .stage = .fragment, .size = @sizeOf(abi.RoundedRectUniforms) }},
            .label = "zer0_rounded_rect",
        });
        const sh_textured = try cache.createSpirvShader(dev, vs_fullscreen, fs_textured, .{
            .stages = .{ .render = .{
                .vertex = .{ .code = .{ .bytecode = vs_fullscreen } },
                .fragment = .{ .code = .{ .bytecode = fs_textured } },
            } },
            .uniform_blocks = &.{.{ .slot = 0, .stage = .fragment, .size = @sizeOf(abi.TexturedQuadUniforms) }},
            .label = "zer0_textured",
        });
        const sh_blur = try cache.createSpirvShader(dev, vs_fullscreen, fs_blur, .{
            .stages = .{ .render = .{
                .vertex = .{ .code = .{ .bytecode = vs_fullscreen } },
                .fragment = .{ .code = .{ .bytecode = fs_blur } },
            } },
            .uniform_blocks = &.{.{ .slot = 0, .stage = .fragment, .size = @sizeOf(abi.BlurUniforms) }},
            .label = "zer0_blur",
        });
        const sh_foil = try cache.createSpirvShader(dev, vs_fullscreen, fs_foil, .{
            .stages = .{ .render = .{
                .vertex = .{ .code = .{ .bytecode = vs_fullscreen } },
                .fragment = .{ .code = .{ .bytecode = fs_foil }, .entry = "foil_main" },
            } },
            .uniform_blocks = &.{.{ .slot = 0, .stage = .fragment, .size = @sizeOf(abi.FoilParams) }},
            .label = "zer0_foil",
        });

        var uniforms = try uniform_ring.UniformRing.init(allocator, 256 * 1024, 256);
        errdefer uniforms.deinit();
        const atlas = try atlas_mod.TextureAtlas.init(allocator, 512, 512, 4);

        return .{
            .allocator = allocator,
            .dev = dev,
            .color_format = color_format,
            .cache = cache,
            .uniforms = uniforms,
            .atlas = atlas,
            .vs_fullscreen = vs_fullscreen,
            .fs_solid = fs_solid,
            .fs_rounded = fs_rounded,
            .fs_textured = fs_textured,
            .fs_blur = fs_blur,
            .fs_foil = fs_foil,
            .sh_solid = sh_solid,
            .sh_rounded = sh_rounded,
            .sh_textured = sh_textured,
            .sh_blur = sh_blur,
            .sh_foil = sh_foil,
            .stats = .{
                .spirv_bytes_emitted = vs_fullscreen.len + fs_solid.len + fs_rounded.len + fs_textured.len + fs_blur.len + fs_foil.len,
            },
        };
    }

    pub fn deinit(self: *GpuRenderer) void {
        self.atlas.deinit();
        self.uniforms.deinit();
        self.cache.deinit(self.dev);
        self.allocator.free(self.fs_foil);
        self.allocator.free(self.fs_blur);
        self.allocator.free(self.fs_textured);
        self.allocator.free(self.fs_rounded);
        self.allocator.free(self.fs_solid);
        self.allocator.free(self.vs_fullscreen);
        self.* = undefined;
    }

    /// Encode and commit a `SceneSnapshot` to `swapchain` using pure-Zig SPIR-V
    /// pipelines and deterministic uniform packing.
    pub fn renderSnapshot(
        self: *GpuRenderer,
        snap: *const scene.snapshot.SceneSnapshot,
        swapchain: gpu.Swapchain,
        clear_color: scene.color_space.LinearPremul,
    ) !void {
        self.uniforms.reset();
        var batch_res = try scene.batcher.batchOps(self.allocator, snap.paint.ops.items, 0, snap.viewport_logical);
        defer batch_res.deinit(self.allocator);
        self.stats.culled_scissor += batch_res.culled_scissor;

        var pass = self.dev.beginPass(.{
            .target = .{ .swapchain = swapchain },
            .colors = &.{.{
                .load = .{ .clear = .{ clear_color.r, clear_color.g, clear_color.b, clear_color.a } },
                .store = .store,
            }},
            .label = "zer0_main_pass",
        });
        defer {
            pass.end();
            self.dev.commit();
        }

        const scale: f32 = @floatCast(snap.scale_factor);
        for (batch_res.batches.items) |batch| {
            var idx = batch.start_op;
            const end_idx = batch.start_op + batch.op_count;
            while (idx < end_idx) : (idx += 1) {
                const op = snap.paint.ops.items[idx];
                switch (op.kind) {
                    .rect => {
                        const pipe = try self.cache.getOrCreatePipeline(self.dev, self.sh_solid, self.color_format, op.blend_mode, 1);
                        const ubo: abi.SolidColorUniforms = .{ .color = .{ op.color.r, op.color.g, op.color.b, op.color.a } };
                        const alloc = try self.uniforms.push(ubo);
                        pass.setPipeline(pipe);
                        pass.setUniforms(0, alloc.slice);
                        pass.draw(.{ .count = 3 });
                        self.stats.draws_emitted += 1;
                        self.stats.uniform_bytes_written += alloc.size;
                    },
                    .rounded_rect => {
                        const pipe = try self.cache.getOrCreatePipeline(self.dev, self.sh_rounded, self.color_format, op.blend_mode, 1);
                        const ubo: abi.RoundedRectUniforms = .{
                            .rect_xywh = .{
                                op.local_bounds.origin.x * scale,
                                op.local_bounds.origin.y * scale,
                                op.local_bounds.size.width * scale,
                                op.local_bounds.size.height * scale,
                            },
                            .color_premul = .{ op.color.r, op.color.g, op.color.b, op.color.a },
                            .radius_aa_pad = .{ op.radii.maxRadius() * scale, 1.0, op.border_width * scale, 0.0 },
                        };
                        const alloc = try self.uniforms.push(ubo);
                        pass.setPipeline(pipe);
                        pass.setUniforms(0, alloc.slice);
                        pass.draw(.{ .count = 3 });
                        self.stats.draws_emitted += 1;
                        self.stats.uniform_bytes_written += alloc.size;
                    },
                    .backdrop_blur => {
                        const pipe = try self.cache.getOrCreatePipeline(self.dev, self.sh_blur, self.color_format, .source_over, 1);
                        const ubo: abi.BlurUniforms = .{
                            .dir_step_sigma = .{ 1.0 / @max(snap.viewport_logical.size.width, 1.0), 0.0, @floatCast(op.blur_sigma), 0.0 },
                            .weights = .{ 0.4, 0.24, 0.06, 0.0 },
                        };
                        const alloc = try self.uniforms.push(ubo);
                        pass.setPipeline(pipe);
                        pass.setUniforms(0, alloc.slice);
                        pass.draw(.{ .count = 3 });
                        self.stats.draws_emitted += 1;
                        self.stats.uniform_bytes_written += alloc.size;
                    },
                    else => {},
                }
            }
        }
        self.stats.frames_rendered += 1;
    }
};

test "pure-Zig GpuRenderer compiles SPIR-V shaders and renders SceneSnapshot on dummy device" {
    var dev = try gpu.Device.init(std.testing.allocator, .{
        .backend = .dummy,
        .defaults = .{ .color_format = .rgba8, .depth_format = .none },
    });
    defer dev.deinit();

    var renderer = try GpuRenderer.init(std.testing.allocator, &dev, .rgba8);
    defer renderer.deinit();
    try std.testing.expect(renderer.stats.spirv_bytes_emitted > 512);

    var snap = try scene.snapshot.SceneSnapshot.init(
        std.testing.allocator,
        @enumFromInt(1),
        .{ .device = 1, .surface = 1, .scene = 1, .sequence = 0 },
        scene.geometry.Rect.init(0, 0, 800, 600),
        2.0,
    );
    defer snap.deinit();

    try snap.paint.emitSolidRect(
        snap.transforms.root_id,
        snap.clips.root_id,
        snap.effects.root_id,
        scene.geometry.Rect.init(0, 0, 100, 40),
        scene.color_space.LinearPremul.fromSrgbHex(0x2244ff, 1.0),
        scene.ids.MountId.init(1, 1),
    );
    try snap.paint.emitRoundedRect(
        snap.transforms.root_id,
        snap.clips.root_id,
        snap.effects.root_id,
        .{ .rect = scene.geometry.Rect.init(20, 60, 200, 80), .radii = scene.geometry.CornerRadii.uniform(12) },
        scene.color_space.LinearPremul.white_opaque,
        scene.ids.MountId.init(2, 1),
    );

    try renderer.renderSnapshot(&snap, .{ .width = 1600, .height = 1200 }, scene.color_space.LinearPremul.black_opaque);
    try std.testing.expectEqual(@as(u64, 1), renderer.stats.frames_rendered);
    try std.testing.expectEqual(@as(u64, 2), renderer.stats.draws_emitted);
    try std.testing.expectEqual(@as(usize, 64), renderer.stats.uniform_bytes_written);
}
