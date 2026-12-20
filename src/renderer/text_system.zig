//! Cozmic + FreeType/HarfBuzz text engine backed by an R8 GPU glyph atlas
//! (`TextureAtlas` + `gpu.Image(.r8)` + `spirv.shaders.buildUiSampledFrag(true)`).
//!
//! - `ShapedLabel` caches its shaped `cozmic.Buffer` and ONLY re-shapes when
//!   text, font size, line height, max width, wrap mode, or family changes.
//!   Color-only changes never invoke shaping.
//! - Provides exact measured bounds compatible with `ui.ZafiBridge.setMeasureCallback`.
//! - Emits `.glyph_run` `PaintOp`s into `scene.SceneSnapshot` with baseline-aligned
//!   1:1 physical-pixel glyph quads sharing one atlas binding.
const std = @import("std");
const cozmic = @import("cozmic");
const gpu = @import("../gpu/root.zig");
const utils = @import("../utils/root.zig");
const scene = @import("../scene/root.zig");
const atlas_mod = @import("atlas.zig");
const gpu_renderer = @import("gpu_renderer.zig");

pub const atlas_texture_id: u32 = 0x7E57_0001;

pub fn hashCacheKey(k: cozmic.CacheKey) u64 {
    var h = utils.hash.Hasher.init(utils.hash.default_seed);
    h.writeInt(k.font_id);
    h.writeInt(k.glyph_id);
    h.writeInt(k.font_size_bits);
    h.writeInt(k.font_weight);
    h.writeInt(k.flags.bits);
    h.writeInt(@backingInt(k.x_bin));
    h.writeInt(@backingInt(k.y_bin));
    return h.final();
}

pub const TextEngine = struct {
    allocator: std.mem.Allocator,
    dev: *gpu.Device,
    fsys: cozmic.FontSystem,
    raster: cozmic.font_raster.Raster,
    swash: cozmic.SwashCache,
    atlas: atlas_mod.TextureAtlas,
    atlas_img: gpu.Image,
    atlas_staging: gpu.Buffer,
    atlas_view: gpu.View,
    atlas_sampler: gpu.Sampler,
    glyphs_rasterized: u64 = 0,
    atlas_uploads: u64 = 0,
    fonts_loaded: u64 = 0,

    pub fn init(allocator: std.mem.Allocator, dev: *gpu.Device, atlas_w: u32, atlas_h: u32) !TextEngine {
        var fsys = try cozmic.FontSystem.init(allocator);
        errdefer fsys.deinit();
        var raster = try cozmic.font_raster.Raster.init(allocator);
        errdefer raster.deinit();
        var swash = cozmic.SwashCache.init(allocator, null);
        errdefer swash.deinit();
        var atlas = try atlas_mod.TextureAtlas.init(allocator, atlas_w, atlas_h, 1);
        errdefer atlas.deinit();

        const atlas_img = try dev.createImage(.{
            .width = atlas.width,
            .height = atlas.height,
            .format = .r8,
            .usage = .{ .writes = .copy },
            .label = "zer0_glyph_atlas_r8",
        });
        errdefer dev.destroy(atlas_img);
        const atlas_staging = try dev.createBuffer(.{
            .size = atlas.pixels.len,
            .usage = .{ .staging = true, .copy_src = true, .writes = .transient },
            .label = "zer0_glyph_atlas_staging",
        });
        errdefer dev.destroy(atlas_staging);
        const atlas_view = try dev.createView(.{ .texture = .{ .image = atlas_img } });
        errdefer dev.destroy(atlas_view);
        const atlas_sampler = try dev.createSampler(.{
            .min_filter = .linear,
            .mag_filter = .linear,
            .mipmap_filter = .nearest,
            .wrap_u = .clamp_to_edge,
            .wrap_v = .clamp_to_edge,
            .label = "zer0_glyph_atlas_smp",
        });

        atlas.gpu_image = atlas_img;
        return .{
            .allocator = allocator,
            .dev = dev,
            .fsys = fsys,
            .raster = raster,
            .swash = swash,
            .atlas = atlas,
            .atlas_img = atlas_img,
            .atlas_staging = atlas_staging,
            .atlas_view = atlas_view,
            .atlas_sampler = atlas_sampler,
        };
    }

    pub fn deinit(self: *TextEngine) void {
        self.swash.deinit();
        self.raster.deinit();
        self.fsys.deinit();
        if (self.atlas_sampler != .invalid) self.dev.destroy(self.atlas_sampler);
        if (self.atlas_view != .invalid) self.dev.destroy(self.atlas_view);
        if (self.atlas_staging != .invalid) self.dev.destroy(self.atlas_staging);
        if (self.atlas_img != .invalid) self.dev.destroy(self.atlas_img);
        self.atlas.deinit();
        self.* = undefined;
    }

    /// Re-bind `swash.raster` pointer after moving `TextEngine` into final storage.
    pub fn bindRaster(self: *TextEngine) void {
        self.swash.setRaster(&self.raster);
    }

    /// Load a TTF/OTF font file from disk into both HarfBuzz shaping and FreeType rasterization.
    pub fn loadFontFile(self: *TextEngine, io: std.Io, path: []const u8, family: []const u8, mono: bool) !u32 {
        const bytes = try std.Io.Dir.cwd().readFileAlloc(io, path, self.allocator, .limited(32 * 1024 * 1024));
        defer self.allocator.free(bytes);
        const id = try self.fsys.dbMut().addFace(
            path,
            0,
            &.{family},
            family,
            cozmic.font_system.WEIGHT_NORMAL,
            .normal,
            .normal,
            mono,
        );
        try self.fsys.addFontData(id, bytes, 0, false, null);
        try self.raster.addFromFontSystem(&self.fsys, self.fsys.fontIds());
        self.bindRaster();
        self.fonts_loaded += 1;
        return id;
    }

    /// Upload dirty atlas contents to the persistent R8 GPU image only when new glyphs were rasterized.
    pub fn syncAtlasToGpu(self: *TextEngine) void {
        if (self.atlas.dirty_regions.items.len == 0) return;
        self.dev.writeBuffer(self.atlas_staging, 0, self.atlas.pixels);
        self.dev.copyBufferToImage(.{
            .src = self.atlas_staging,
            .dst = self.atlas_img,
            .layout = .{ .bytes_per_row = self.atlas.width },
        });
        self.atlas.dirty_regions.clearRetainingCapacity();
        self.atlas_uploads += 1;
    }

    pub fn atlasBinding(self: *const TextEngine) gpu_renderer.TextureBinding {
        return .{ .view = self.atlas_view, .sampler = self.atlas_sampler };
    }

    pub fn resolver(self: *TextEngine) gpu_renderer.TextureResolver {
        const Fn = struct {
            fn resolve(ctx: ?*anyopaque, tex_id: u32) ?gpu_renderer.TextureBinding {
                if (tex_id != atlas_texture_id) return null;
                const eng: *TextEngine = @ptrCast(@alignCast(ctx.?));
                return eng.atlasBinding();
            }
        };
        return .{ .ctx = self, .resolve_fn = Fn.resolve };
    }

    fn ensureGlyphInAtlas(
        self: *TextEngine,
        cache_key: cozmic.CacheKey,
        frame_num: u64,
    ) !?struct { rect: atlas_mod.AtlasRect, left: i32, top: i32 } {
        self.bindRaster();
        const key = hashCacheKey(cache_key);
        const view = (try self.swash.getImage(cache_key)) orelse return null;
        if (view.content != .mask or view.placement.width == 0 or view.placement.height == 0) return null;

        if (self.atlas.lookup(key, frame_num)) |entry| {
            return .{ .rect = entry.rect, .left = view.placement.left, .top = view.placement.top };
        }
        const handle = (try self.atlas.insert(key, view.placement.width, view.placement.height, view.data, frame_num)) orelse {
            return error.GlyphAtlasFull;
        };
        self.glyphs_rasterized += 1;
        const entry = self.atlas.entries.items[handle.slot];
        return .{ .rect = entry.rect, .left = view.placement.left, .top = view.placement.top };
    }
};

pub const LabelConfig = struct {
    text: []const u8,
    font_size: f32 = 16.0,
    line_height: f32 = 22.0,
    max_width: ?f32 = null,
    wrap: cozmic.Wrap = .word,
    family: ?[]const u8 = null,
};

pub const ShapedLabel = struct {
    allocator: std.mem.Allocator,
    buffer: cozmic.Buffer,
    text_owned: []u8 = &.{},
    family_owned: ?[]u8 = null,
    font_size: f32 = 0,
    line_height: f32 = 0,
    max_width: ?f32 = null,
    wrap: cozmic.Wrap = .none,
    shape_count: u64 = 0,
    measured_width: f32 = 0,
    measured_height: f32 = 0,
    first_baseline_y: f32 = 0,
    line_count: usize = 0,

    pub fn init(allocator: std.mem.Allocator, font_size: f32, line_height: f32) !ShapedLabel {
        const buf = try cozmic.Buffer.initWithAllocator(allocator, cozmic.Metrics.new(font_size, line_height));
        return .{ .allocator = allocator, .buffer = buf };
    }

    pub fn deinit(self: *ShapedLabel) void {
        if (self.family_owned) |f| self.allocator.free(f);
        if (self.text_owned.len > 0) self.allocator.free(self.text_owned);
        self.buffer.deinit();
        self.* = undefined;
    }

    fn configMatches(self: *const ShapedLabel, cfg: LabelConfig) bool {
        const same_w = (self.max_width == null and cfg.max_width == null) or
            (self.max_width != null and cfg.max_width != null and @abs(self.max_width.? - cfg.max_width.?) < 0.01);
        const same_fam = (self.family_owned == null and cfg.family == null) or
            (self.family_owned != null and cfg.family != null and std.mem.eql(u8, self.family_owned.?, cfg.family.?));
        return self.shape_count > 0 and
            std.mem.eql(u8, self.text_owned, cfg.text) and
            self.font_size == cfg.font_size and
            self.line_height == cfg.line_height and
            self.wrap == cfg.wrap and
            same_w and same_fam;
    }

    /// Shape text with Cozmic ONLY if content, metrics, wrapping, width, or family changed.
    /// Color-only changes do not pass through here and never trigger reshaping.
    pub fn update(self: *ShapedLabel, engine: *TextEngine, cfg: LabelConfig) !bool {
        if (self.configMatches(cfg)) return false;

        const text_copy = try self.allocator.dupe(u8, cfg.text);
        errdefer self.allocator.free(text_copy);
        const fam_copy: ?[]u8 = if (cfg.family) |f| try self.allocator.dupe(u8, f) else null;
        errdefer if (fam_copy) |f| self.allocator.free(f);

        var attrs = cozmic.Attrs.init(self.allocator);
        defer attrs.deinit();
        if (fam_copy) |f| attrs.family = .{ .name = f };

        try self.buffer.setMetrics(cozmic.Metrics.new(cfg.font_size, cfg.line_height));
        self.buffer.setWrap(cfg.wrap);
        self.buffer.setSize(cfg.max_width orelse 10_000.0, 10_000.0);
        try self.buffer.setText(text_copy, &attrs, .advanced, null);
        try self.buffer.shapeUntilScroll(&engine.fsys, false);

        var max_w: f32 = 0;
        var lines: usize = 0;
        var first_base: f32 = cfg.line_height;
        var it = self.buffer.layoutRuns();
        while (it.next()) |run| {
            if (lines == 0) first_base = run.line_y;
            max_w = @max(max_w, run.line_w);
            lines += 1;
        }

        if (self.family_owned) |f| self.allocator.free(f);
        if (self.text_owned.len > 0) self.allocator.free(self.text_owned);
        self.text_owned = text_copy;
        self.family_owned = fam_copy;
        self.font_size = cfg.font_size;
        self.line_height = cfg.line_height;
        self.max_width = cfg.max_width;
        self.wrap = cfg.wrap;
        self.measured_width = max_w;
        self.measured_height = @as(f32, @floatFromInt(@max(lines, 1))) * cfg.line_height;
        self.first_baseline_y = first_base;
        self.line_count = lines;
        self.shape_count += 1;
        return true;
    }

    /// Emit shaped glyphs into `snap` as `.glyph_run` quads sharing the R8 atlas.
    /// Changing `color` here emits recolored vertices without re-shaping.
    pub fn emitToSnapshot(
        self: *const ShapedLabel,
        engine: *TextEngine,
        snap: *scene.snapshot.SceneSnapshot,
        transform: scene.ids.TransformId,
        clip: scene.ids.ClipId,
        effect: scene.ids.EffectId,
        origin_x: f32,
        origin_y: f32,
        color: scene.color_space.LinearPremul,
        mount: scene.ids.MountId,
        frame_num: u64,
    ) !usize {
        const scale: f32 = @floatCast(snap.scale_factor);
        var emitted: usize = 0;
        var it = self.buffer.layoutRuns();
        while (it.next()) |run| {
            for (run.glyphs) |g| {
                if (g.w <= 0 or g.glyph_id == 0) continue;
                const pg = g.physical(origin_x * scale, (origin_y + run.line_y) * scale, scale);
                const cached = (try engine.ensureGlyphInAtlas(pg.cache_key, frame_num)) orelse continue;

                const gx_px: f32 = @floatFromInt(pg.x + cached.left);
                const gy_px: f32 = @floatFromInt(pg.y - cached.top);
                const gw_px: f32 = @floatFromInt(cached.rect.w);
                const gh_px: f32 = @floatFromInt(cached.rect.h);
                const rect_logical = scene.geometry.Rect.init(
                    gx_px / scale,
                    gy_px / scale,
                    gw_px / scale,
                    gh_px / scale,
                );
                const uv = scene.geometry.Rect.init(
                    cached.rect.u0,
                    cached.rect.v0,
                    cached.rect.u1 - cached.rect.u0,
                    cached.rect.v1 - cached.rect.v0,
                );
                try snap.paint.emit(.{
                    .kind = .glyph_run,
                    .transform = transform,
                    .clip = clip,
                    .effect = effect,
                    .local_bounds = rect_logical,
                    .ink_bounds = scene.geometry.InkBounds.fromRect(rect_logical),
                    .color = color,
                    .texture_id = atlas_texture_id,
                    .source_uv = uv,
                    .mount = mount,
                });
                emitted += 1;
            }
        }
        return emitted;
    }

    pub fn usedFontIds(self: *const ShapedLabel, out: *std.ArrayList(u32), allocator: std.mem.Allocator) !void {
        var it = self.buffer.layoutRuns();
        while (it.next()) |run| {
            for (run.glyphs) |g| {
                if (g.glyph_id == 0) continue;
                var seen = false;
                for (out.items) |id| {
                    if (id == g.font_id) {
                        seen = true;
                        break;
                    }
                }
                if (!seen) try out.append(allocator, g.font_id);
            }
        }
    }
};

test "hashCacheKey distinguishes glyph ids, fonts, and subpixel bins" {
    const k1 = cozmic.CacheKey.new(1, 42, 16.0, .{ .x = 0.0, .y = 0.0 }, 400, .{}).key;
    const k2 = cozmic.CacheKey.new(1, 43, 16.0, .{ .x = 0.0, .y = 0.0 }, 400, .{}).key;
    const k3 = cozmic.CacheKey.new(2, 42, 16.0, .{ .x = 0.0, .y = 0.0 }, 400, .{}).key;
    try std.testing.expect(hashCacheKey(k1) != hashCacheKey(k2));
    try std.testing.expect(hashCacheKey(k1) != hashCacheKey(k3));
}
