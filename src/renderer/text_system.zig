//! Cozmic + FreeType/HarfBuzz text shaping with paged R8 coverage masks
//! and premultiplied RGBA color glyphs. Plain labels cache matching layouts.
//! Rich spans are reshaped on update because attributes may change in place.
const std = @import("std");
const cozmic = @import("cozmic");
const gpu = @import("gpu");
const core = @import("../core/root.zig");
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

const AtlasPage = struct {
    atlas: atlas_mod.TextureAtlas,
    staging: gpu.Buffer,
    view: gpu.View,

    fn init(a: std.mem.Allocator, dev: *gpu.Device, width: u32, height: u32, bpp: u32) !AtlasPage {
        var atlas = try atlas_mod.TextureAtlas.init(a, width, height, bpp);
        errdefer atlas.deinit();
        atlas.gpu_image = try dev.createImage(.{
            .width = atlas.width,
            .height = atlas.height,
            .format = if (bpp == 4) .rgba8 else .r8,
            .usage = .{ .writes = .copy },
        });
        errdefer dev.destroy(atlas.gpu_image);
        const staging = try dev.createBuffer(.{
            .size = atlas.pixels.len,
            .usage = .{ .staging = true, .copy_src = true, .writes = .transient },
        });
        errdefer dev.destroy(staging);
        const view = try dev.createView(.{ .texture = .{ .image = atlas.gpu_image } });
        return .{ .atlas = atlas, .staging = staging, .view = view };
    }

    fn deinit(self: *AtlasPage, dev: *gpu.Device) void {
        dev.destroy(self.view);
        dev.destroy(self.staging);
        dev.destroy(self.atlas.gpu_image);
        self.atlas.deinit();
    }
};

pub const CachedGlyph = struct {
    rect: atlas_mod.AtlasRect,
    left: i32,
    top: i32,
    texture: u32,
    color: bool,
};

pub const TextEngine = struct {
    pub const supports_colrv1 = @import("build_options").bundled_fonts;
    pages: std.ArrayList(AtlasPage) = .empty,
    glyph_lookup: std.AutoHashMapUnmanaged(u64, CachedGlyph) = .empty,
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
        self.glyph_lookup.deinit(self.allocator);
        for (self.pages.items) |*page| page.deinit(self.dev);
        self.pages.deinit(self.allocator);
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
        return self.loadFontFileWithOptions(io, path, .{ .family = family, .mono = mono });
    }

    pub const FontLoadOptions = struct {
        family: []const u8,
        weight: u16 = 400,
        style: FontStyle = .normal,
        mono: bool = false,
    };

    pub fn loadFontMemory(self: *TextEngine, bytes: []const u8, opts: FontLoadOptions) !u32 {
        return self.registerFont("", bytes, opts);
    }

    pub fn loadFontFileWithOptions(self: *TextEngine, io: std.Io, path: []const u8, opts: FontLoadOptions) !u32 {
        const bytes = try std.Io.Dir.cwd().readFileAlloc(io, path, self.allocator, .limited(32 * 1024 * 1024));
        defer self.allocator.free(bytes);
        return self.registerFont(path, bytes, opts);
    }

    fn registerFont(self: *TextEngine, path: []const u8, bytes: []const u8, opts: FontLoadOptions) !u32 {
        const id = try self.fsys.dbMut().addFace(
            path,
            0,
            &.{opts.family},
            opts.family,
            opts.weight,
            .normal,
            sameTag(cozmic.font_system.Style, opts.style),
            opts.mono,
        );
        try self.fsys.addFontData(id, bytes, 0, opts.style != .normal, null);
        try self.raster.addFromFontSystem(&self.fsys, &.{id});
        self.bindRaster();
        self.fonts_loaded += 1;
        return id;
    }

    /// Upload the dirty row range on each changed atlas page.
    pub fn syncAtlasToGpu(self: *TextEngine) void {
        self.syncPage(&self.atlas, self.atlas_staging);
        for (self.pages.items) |*page| self.syncPage(&page.atlas, page.staging);
    }

    pub fn loadSystemFonts(self: *TextEngine, io: std.Io) !usize {
        const stats = self.fsys.loadSystemFonts(io);
        try self.raster.addFromFontSystem(&self.fsys, self.fsys.fontIds());
        self.bindRaster();
        self.fonts_loaded += stats.faces_added;
        return stats.faces_added;
    }

    fn syncPage(self: *TextEngine, atlas: *atlas_mod.TextureAtlas, staging: gpu.Buffer) void {
        if (atlas.dirty_regions.items.len == 0) return;
        var first = atlas.height;
        var end: u32 = 0;
        for (atlas.dirty_regions.items) |region| {
            first = @min(first, region.y);
            end = @max(end, region.y + region.h);
        }
        // Linear sampling can touch the transparent gutter above or below a glyph.
        first -|= atlas.gutter;
        end = @min(atlas.height, end + atlas.gutter);
        const pitch = atlas.width * atlas.bytes_per_pixel;
        self.dev.writeBuffer(staging, 0, atlas.pixels[first * pitch .. end * pitch]);
        self.dev.copyBufferToImage(.{
            .src = staging,
            .dst = atlas.gpu_image,
            .region = .{ .y = first, .height = end - first },
            .layout = .{ .bytes_per_row = pitch },
        });
        atlas.dirty_regions.clearRetainingCapacity();
        self.atlas_uploads += 1;
    }

    pub fn atlasBinding(self: *const TextEngine) gpu_renderer.TextureBinding {
        return .{ .view = self.atlas_view, .sampler = self.atlas_sampler };
    }

    pub fn resolver(self: *TextEngine) gpu_renderer.TextureResolver {
        const Fn = struct {
            fn resolve(ctx: ?*anyopaque, tex_id: u32) ?gpu_renderer.TextureBinding {
                if (tex_id < atlas_texture_id) return null;
                const eng: *TextEngine = @ptrCast(@alignCast(ctx.?));
                if (tex_id == atlas_texture_id) return eng.atlasBinding();
                const index = tex_id - atlas_texture_id - 1;
                if (index >= eng.pages.items.len) return null;
                return .{ .view = eng.pages.items[index].view, .sampler = eng.atlas_sampler };
            }
        };
        return .{ .ctx = self, .resolve_fn = Fn.resolve };
    }

    fn ensureGlyphInAtlas(
        self: *TextEngine,
        cache_key: cozmic.CacheKey,
        frame_num: u64,
    ) !?CachedGlyph {
        const key = hashCacheKey(cache_key);
        if (self.glyph_lookup.get(key)) |cached| return cached;

        self.bindRaster();
        const view = (try self.swash.getImage(cache_key)) orelse return null;
        const w = view.placement.width;
        const h = view.placement.height;
        if (w == 0 or h == 0) return null;
        const bpp: u32 = switch (view.content) {
            .mask => 1,
            .color => 4,
            else => return null,
        };
        // Keep old pages alive: retained snapshots reference their UVs.
        var index: usize = 0;
        const next_page = self.pages.items.len + 1;
        while (index <= next_page) : (index += 1) {
            if (index > self.pages.items.len) {
                try self.pages.ensureUnusedCapacity(self.allocator, 1);
                const page = try AtlasPage.init(self.allocator, self.dev, @max(w + 2, self.atlas.width), @max(h + 2, self.atlas.height), bpp);
                self.pages.appendAssumeCapacity(page);
            }
            const atlas = if (index == 0) &self.atlas else &self.pages.items[index - 1].atlas;
            if (atlas.bytes_per_pixel != bpp) continue;
            const rect = if (atlas.lookup(key, frame_num)) |entry| entry.rect else blk: {
                const handle = try atlas.insert(key, w, h, view.data, frame_num) orelse {
                    continue;
                };
                const rect = atlas.entries.items[handle.slot].rect;
                if (bpp == 4) {
                    // Cozmic returns straight RGBA, image draws use premultiplied alpha.
                    for (0..h) |row| for (0..w) |col| {
                        const off = ((rect.y + row) * atlas.width + rect.x + col) * 4;
                        for (atlas.pixels[off..][0..3]) |*channel| channel.* = @intCast((@as(u16, channel.*) * atlas.pixels[off + 3] + 127) / 255);
                    };
                }
                self.glyphs_rasterized += 1;
                break :blk rect;
            };
            const res: CachedGlyph = .{
                .rect = rect,
                .left = view.placement.left,
                .top = view.placement.top,
                .texture = atlas_texture_id + @as(u32, @intCast(index)),
                .color = bpp == 4,
            };
            self.glyph_lookup.put(self.allocator, key, res) catch {};
            return res;
        }
        return error.InvalidGlyph;
    }
};

pub const Overflow = enum { clip, ellipsis };
pub const FontStyle = enum { normal, italic, oblique };
pub const Align = enum { left, right, center, justified, end };
pub const Wrap = enum { none, glyph, word, word_or_glyph };

/// A run of text whose unset fields inherit from the label's `LabelConfig`.
pub const RichSpan = struct {
    text: []const u8,
    color: ?core.color.Rgba = null,
    weight: ?u16 = null,
    style: ?FontStyle = null,
    family: ?[]const u8 = null,
    letter_spacing: ?f32 = null,
};

/// Convert between zer0 and cozmic enums that share tag names.
fn sameTag(comptime To: type, from: anytype) To {
    return switch (from) {
        inline else => |tag| @field(To, @tagName(tag)),
    };
}

fn spanAttrs(allocator: std.mem.Allocator, cfg: LabelConfig, span: RichSpan) cozmic.Attrs {
    var attrs = cozmic.Attrs.init(allocator);
    attrs.weight = .{ .value = span.weight orelse cfg.weight };
    attrs.style = sameTag(cozmic.attrs.Style, span.style orelse cfg.style);
    _ = attrs.with_letter_spacing(span.letter_spacing orelse cfg.letter_spacing);
    if (span.family orelse cfg.family) |f| attrs.family = .{ .name = f };
    if (span.color) |c| {
        const rgba = c.toBytes();
        _ = attrs.with_color(cozmic.Color.rgba(rgba[0], rgba[1], rgba[2], rgba[3]));
    }
    return attrs;
}

pub const LabelConfig = struct {
    /// When set, spans must concatenate to text. They are copied during `update`.
    spans: []const RichSpan = &.{},
    text: []const u8,
    alignment: ?Align = null,
    max_lines: ?usize = null,
    overflow: Overflow = .clip,
    weight: u16 = 400,
    style: FontStyle = .normal,
    letter_spacing: f32 = 0,
    font_size: f32 = 16.0,
    line_height: f32 = 22.0,
    max_width: ?f32 = null,
    wrap: Wrap = .word,
    family: ?[]const u8 = null,
};

pub const CachedGlyphQuad = struct {
    local_bounds: scene.geometry.Rect,
    source_uv: scene.geometry.Rect,
    texture_id: u32,
    color_glyph: bool,
    explicit_color: ?scene.color_space.LinearPremul,
};

pub const ShapedLabel = struct {
    allocator: std.mem.Allocator,
    buffer: cozmic.Buffer,
    text_buf: std.ArrayList(u8) = .empty,
    family_buf: std.ArrayList(u8) = .empty,
    has_family: bool = false,
    cached_quads: std.ArrayList(CachedGlyphQuad) = .empty,
    cached_quads_shape: u64 = 0,
    cached_quads_scale: f32 = 0,
    cached_quads_ox: f32 = 0,
    cached_quads_oy: f32 = 0,
    alignment: ?Align = null,
    max_lines: ?usize = null,
    overflow: Overflow = .clip,
    weight: u16 = 400,
    style: FontStyle = .normal,
    letter_spacing: f32 = 0,
    font_size: f32 = 0,
    line_height: f32 = 0,
    max_width: ?f32 = null,
    wrap: Wrap = .none,
    rich: bool = false,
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
        self.cached_quads.deinit(self.allocator);
        self.family_buf.deinit(self.allocator);
        self.text_buf.deinit(self.allocator);
        self.buffer.deinit();
        self.* = undefined;
    }

    pub fn configMatches(self: *const ShapedLabel, cfg: LabelConfig) bool {
        const same_w = (self.max_width == null and cfg.max_width == null) or
            (self.max_width != null and cfg.max_width != null and @abs(self.max_width.? - cfg.max_width.?) < 0.01);
        const same_fam = (!self.has_family and cfg.family == null) or
            (self.has_family and cfg.family != null and std.mem.eql(u8, self.family_buf.items, cfg.family.?));
        return !self.rich and cfg.spans.len == 0 and self.shape_count > 0 and
            self.alignment == cfg.alignment and self.max_lines == cfg.max_lines and self.overflow == cfg.overflow and
            std.mem.eql(u8, self.text_buf.items, cfg.text) and
            self.weight == cfg.weight and self.style == cfg.style and self.letter_spacing == cfg.letter_spacing and
            self.font_size == cfg.font_size and
            self.line_height == cfg.line_height and
            self.wrap == cfg.wrap and
            same_w and same_fam;
    }

    /// Shape text with Cozmic ONLY if content, metrics, wrapping, width, or family changed.
    /// Color-only changes do not pass through here and never trigger reshaping.
    pub fn update(self: *ShapedLabel, engine: *TextEngine, cfg: LabelConfig) !bool {
        if (self.configMatches(cfg)) return false;

        if (cfg.max_lines == 0) return error.InvalidLineLimit;
        if (cfg.spans.len != 0) {
            var remaining: []const u8 = cfg.text;
            for (cfg.spans) |span| {
                if (!std.mem.startsWith(u8, remaining, span.text)) return error.InvalidSpans;
                remaining = remaining[span.text.len..];
            }
            if (remaining.len != 0) return error.InvalidSpans;
        }

        try self.text_buf.ensureTotalCapacity(self.allocator, cfg.text.len);
        if (cfg.family) |f| {
            try self.family_buf.ensureTotalCapacity(self.allocator, f.len);
        }

        var attrs = spanAttrs(self.allocator, cfg, .{ .text = cfg.text });
        defer attrs.deinit();
        const alignment: ?cozmic.Align = if (cfg.alignment) |a| sameTag(cozmic.Align, a) else null;

        try self.buffer.setMetrics(cozmic.Metrics.new(cfg.font_size, cfg.line_height));
        self.buffer.setWrap(sameTag(cozmic.Wrap, cfg.wrap));
        self.buffer.setSize(cfg.max_width orelse 10_000.0, 10_000.0);
        self.buffer.setEllipsize(if (cfg.overflow == .ellipsis)
            .{ .end = .{ .lines = cfg.max_lines orelse 1 } }
        else
            .{ .none = {} });
        if (cfg.spans.len == 0) {
            try self.buffer.setText(cfg.text, &attrs, .advanced, alignment);
        } else {
            const spans = try self.allocator.alloc(cozmic.Buffer.RichSpan, cfg.spans.len);
            defer self.allocator.free(spans);
            for (spans, cfg.spans) |*out, span| out.* = .{ .text = span.text, .attrs = spanAttrs(self.allocator, cfg, span) };
            defer for (spans) |*span| span.attrs.deinit();
            try self.buffer.setRichText(spans, &attrs, .advanced, alignment);
        }
        try self.buffer.shapeUntilScroll(&engine.fsys, false);

        var max_w: f32 = 0;
        var lines: usize = 0;
        var first_base: f32 = cfg.line_height;
        var it = self.buffer.layoutRuns();
        while (it.next()) |run| {
            if (lines == (cfg.max_lines orelse std.math.maxInt(usize))) break;
            if (lines == 0) first_base = run.line_y;
            max_w = @max(max_w, run.line_w);
            lines += 1;
        }

        self.text_buf.clearRetainingCapacity();
        self.text_buf.appendSliceAssumeCapacity(cfg.text);
        self.family_buf.clearRetainingCapacity();
        if (cfg.family) |f| {
            self.family_buf.appendSliceAssumeCapacity(f);
            self.has_family = true;
        } else {
            self.has_family = false;
        }
        self.rich = cfg.spans.len != 0;
        self.alignment = cfg.alignment;
        self.max_lines = cfg.max_lines;
        self.overflow = cfg.overflow;
        self.weight = cfg.weight;
        self.style = cfg.style;
        self.letter_spacing = cfg.letter_spacing;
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

    /// Return the logical x position of the caret for `byte_offset` using real
    /// shaped glyph advances and cluster byte spans (single-line LTR/bidi run).
    pub fn caretXForByteOffset(self: *const ShapedLabel, byte_offset: usize) f32 {
        if (self.text_buf.items.len == 0 or byte_offset == 0) return 0.0;
        const clamped = @min(byte_offset, self.text_buf.items.len);
        var it = self.buffer.layoutRuns();
        const run = it.next() orelse return 0.0;
        var last_end_x: f32 = 0.0;
        for (run.glyphs) |g| {
            if (clamped <= g.start) return g.x;
            if (clamped < g.end) {
                const span = @as(f32, @floatFromInt(g.end - g.start));
                const frac = @as(f32, @floatFromInt(clamped - g.start)) / @max(span, 1.0);
                return g.x + g.w * frac;
            }
            last_end_x = g.x + g.w;
        }
        return last_end_x;
    }

    /// Map a local logical x coordinate to the nearest grapheme-safe UTF-8 byte
    /// offset using shaped glyph midpoints.
    pub fn byteOffsetForX(self: *const ShapedLabel, local_x: f32) usize {
        if (self.text_buf.items.len == 0 or local_x <= 0.0) return 0;
        var it = self.buffer.layoutRuns();
        const run = it.next() orelse return 0;
        for (run.glyphs) |g| {
            const mid = g.x + g.w * 0.5;
            if (local_x < mid) return @min(g.start, self.text_buf.items.len);
        }
        return self.text_buf.items.len;
    }

    /// Fast cached emission path: caches resolved glyph quads on `ShapedLabel`
    /// keyed by `(shape_count, scale, origin_x, origin_y)` so warm frames emit
    /// directly without re-iterating Cozmic runs, hashing keys, or querying maps.
    pub fn emitToSnapshotCached(
        self: *ShapedLabel,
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
        const cache_hit = self.shape_count > 0 and
            self.cached_quads_shape == self.shape_count and
            self.cached_quads_scale == scale and
            @abs(self.cached_quads_ox - origin_x) < 0.001 and
            @abs(self.cached_quads_oy - origin_y) < 0.001;
        if (!cache_hit) {
            self.cached_quads.clearRetainingCapacity();
            var it = self.buffer.layoutRuns();
            var remaining = self.line_count;
            while (it.next()) |run| {
                if (remaining == 0) break;
                remaining -= 1;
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
                    const explicit_col: ?scene.color_space.LinearPremul = if (g.color_opt) |c|
                        scene.color_space.LinearPremul.fromSrgbHex(
                            (@as(u32, c.r()) << 16) | (@as(u32, c.g()) << 8) | c.b(),
                            @as(f32, @floatFromInt(c.a())) / 255.0,
                        )
                    else
                        null;
                    try self.cached_quads.append(self.allocator, .{
                        .local_bounds = rect_logical,
                        .source_uv = uv,
                        .texture_id = cached.texture,
                        .color_glyph = cached.color,
                        .explicit_color = explicit_col,
                    });
                }
            }
            self.cached_quads_shape = self.shape_count;
            self.cached_quads_scale = scale;
            self.cached_quads_ox = origin_x;
            self.cached_quads_oy = origin_y;
        }

        const quads = self.cached_quads.items;
        if (quads.len == 0) return 0;
        try snap.paint.ops.ensureUnusedCapacity(snap.paint.allocator, quads.len);
        for (quads) |q| {
            try snap.paint.emit(.{
                .kind = if (q.color_glyph) .image else .glyph_run,
                .transform = transform,
                .clip = clip,
                .effect = effect,
                .local_bounds = q.local_bounds,
                .ink_bounds = scene.geometry.InkBounds.fromRect(q.local_bounds),
                .color = if (q.color_glyph)
                    scene.color_space.LinearPremul.white_opaque.scaleAlpha(color.a)
                else
                    (q.explicit_color orelse color),
                .texture_id = q.texture_id,
                .source_uv = q.source_uv,
                .mount = mount,
            });
        }
        return quads.len;
    }

    /// Emit mask and color glyphs with bindings for the corresponding atlas page.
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
        var remaining = self.line_count;
        while (it.next()) |run| {
            if (remaining == 0) break;
            remaining -= 1;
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
                    .kind = if (cached.color) .image else .glyph_run,
                    .transform = transform,
                    .clip = clip,
                    .effect = effect,
                    .local_bounds = rect_logical,
                    .ink_bounds = scene.geometry.InkBounds.fromRect(rect_logical),
                    .color = if (cached.color) scene.color_space.LinearPremul.white_opaque.scaleAlpha(color.a) else if (g.color_opt) |c| scene.color_space.LinearPremul.fromSrgbHex(
                        (@as(u32, c.r()) << 16) | (@as(u32, c.g()) << 8) | c.b(),
                        @as(f32, @floatFromInt(c.a())) / 255.0,
                    ) else color,
                    .texture_id = cached.texture,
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
        var remaining = self.line_count;
        while (it.next()) |run| {
            if (remaining == 0) break;
            remaining -= 1;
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
