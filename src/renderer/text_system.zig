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
    // Packed into two words and mixed once: this runs for every glyph drawn.
    const a: u64 = @as(u64, k.glyph_id) | @as(u64, k.font_size_bits) << 16 |
        @as(u64, @backingInt(k.x_bin)) << 48 | @as(u64, @backingInt(k.y_bin)) << 56;
    const flags: u32 = k.flags.bits;
    const b: u64 = @as(u64, k.font_id) | @as(u64, k.font_weight) << 32 |
        @as(u64, @as(u16, @truncate(flags ^ (flags >> 16)))) << 48;
    return utils.hash.mix64(a ^ utils.hash.mix64(b));
}

/// How many bytes `a` and `b` have the same at their ends, at most `limit`.
fn sameTail(a: []const u8, b: []const u8, limit: usize) usize {
    const V = @Vector(32, u8);
    var n: usize = 0;
    while (n + 32 <= limit) : (n += 32) {
        const va: V = a[a.len - n - 32 ..][0..32].*;
        const vb: V = b[b.len - n - 32 ..][0..32].*;
        if (!@reduce(.And, va == vb)) break;
    }
    while (n < limit and a[a.len - 1 - n] == b[b.len - 1 - n]) n += 1;
    return n;
}

test sameTail {
    try std.testing.expectEqual(@as(usize, 3), sameTail("xxabc", "yabc", 4));
    try std.testing.expectEqual(@as(usize, 2), sameTail("abc", "abc", 2));
    const zs: [100]u8 = @splat('z');
    const long_a = "q" ++ zs;
    const long_b = "w" ++ zs;
    try std.testing.expectEqual(@as(usize, 100), sameTail(long_a, long_b, 101));
    try std.testing.expectEqual(@as(usize, 64), sameTail(long_a, long_b, 64));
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
        self.releaseGpu(dev);
        self.atlas.deinit();
    }

    fn releaseGpu(self: *AtlasPage, dev: *gpu.Device) void {
        if (self.view != .invalid) dev.destroy(self.view);
        if (self.staging != .invalid) dev.destroy(self.staging);
        if (self.atlas.gpu_image != .invalid) dev.destroy(self.atlas.gpu_image);
        self.view = .invalid;
        self.staging = .invalid;
        self.atlas.gpu_image = .invalid;
    }

    fn adoptGpu(self: *AtlasPage, dev: *gpu.Device) !void {
        self.atlas.gpu_image = try dev.createImage(.{
            .width = self.atlas.width,
            .height = self.atlas.height,
            .format = if (self.atlas.bytes_per_pixel == 4) .rgba8 else .r8,
            .usage = .{ .writes = .copy },
        });
        self.staging = try dev.createBuffer(.{
            .size = self.atlas.pixels.len,
            .usage = .{ .staging = true, .copy_src = true, .writes = .transient },
        });
        self.view = try dev.createView(.{ .texture = .{ .image = self.atlas.gpu_image } });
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
    glyph_lookup: std.HashMapUnmanaged(u64, CachedGlyph, utils.hash.Premixed, std.hash_map.default_max_load_percentage) = .empty,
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

    /// The device was lost: destroy the atlas textures on it. The glyph
    /// pixels stay in the CPU atlases, so nothing is rasterized again.
    pub fn releaseGpu(self: *TextEngine) void {
        for (self.pages.items) |*page| page.releaseGpu(self.dev);
        if (self.atlas_sampler != .invalid) self.dev.destroy(self.atlas_sampler);
        if (self.atlas_view != .invalid) self.dev.destroy(self.atlas_view);
        if (self.atlas_staging != .invalid) self.dev.destroy(self.atlas_staging);
        if (self.atlas_img != .invalid) self.dev.destroy(self.atlas_img);
        self.atlas_sampler = .invalid;
        self.atlas_view = .invalid;
        self.atlas_staging = .invalid;
        self.atlas_img = .invalid;
        self.atlas.gpu_image = .invalid;
    }

    /// Create the atlas textures on a new device and mark every page wholly
    /// dirty, so the next `syncAtlasToGpu` uploads all glyphs again. Cached
    /// glyphs keep their places and texture ids.
    pub fn adoptGpu(self: *TextEngine, dev: *gpu.Device) !void {
        self.dev = dev;
        self.atlas_img = try dev.createImage(.{
            .width = self.atlas.width,
            .height = self.atlas.height,
            .format = .r8,
            .usage = .{ .writes = .copy },
            .label = "zer0_glyph_atlas_r8",
        });
        self.atlas.gpu_image = self.atlas_img;
        self.atlas_staging = try dev.createBuffer(.{
            .size = self.atlas.pixels.len,
            .usage = .{ .staging = true, .copy_src = true, .writes = .transient },
            .label = "zer0_glyph_atlas_staging",
        });
        self.atlas_view = try dev.createView(.{ .texture = .{ .image = self.atlas_img } });
        self.atlas_sampler = try dev.createSampler(.{
            .min_filter = .linear,
            .mag_filter = .linear,
            .mipmap_filter = .nearest,
            .wrap_u = .clamp_to_edge,
            .wrap_v = .clamp_to_edge,
            .label = "zer0_glyph_atlas_smp",
        });
        try markWhole(&self.atlas);
        for (self.pages.items) |*page| {
            try page.adoptGpu(dev);
            try markWhole(&page.atlas);
        }
    }

    fn markWhole(atlas: *atlas_mod.TextureAtlas) !void {
        atlas.dirty_regions.clearRetainingCapacity();
        try atlas.dirty_regions.append(atlas.allocator, .{ .x = 0, .y = 0, .w = atlas.width, .h = atlas.height });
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

    /// The file is mapped, not read: its pages are shared with every window
    /// and program that uses the same file, and only the tables used are
    /// loaded, when they are first used.
    pub fn loadFontFileWithOptions(self: *TextEngine, io: std.Io, path: []const u8, opts: FontLoadOptions) !u32 {
        // A missing file fails here, as it did when it was read at once.
        const stat = try std.Io.Dir.cwd().statFile(io, path, .{});
        if (stat.kind != .file) return error.IsDir;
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
        try self.fsys.addFontSource(id, path, 0, opts.style != .normal, opts.mono, null);
        try self.raster.addFromFontSystem(&self.fsys, &.{id});
        self.bindRaster();
        self.fonts_loaded += 1;
        return id;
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

    /// Letters were drawn into the atlas that the GPU does not have yet.
    pub fn atlasChanged(self: *const TextEngine) bool {
        if (self.atlas.dirty_regions.items.len > 0) return true;
        for (self.pages.items) |*page| if (page.atlas.dirty_regions.items.len > 0) return true;
        return false;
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
    /// Font size of this run; the line grows to fit it.
    size: ?f32 = null,
    underline: bool = false,
    strike: bool = false,
    /// Carried onto every glyph of the run (`GlyphStyle.metadata`), so a
    /// hit can tell which run it landed in. Zero means nothing.
    tag: usize = 0,
};

/// An OpenType feature setting such as `.{ .tag = "tnum".*, .value = 1 }`.
pub const Feature = struct {
    tag: [4]u8,
    value: u32 = 1,
};

/// A variable-font axis setting such as `.{ .tag = "wght".*, .value = 650 }`.
/// The shaper and rasteriser apply `wght` as the weight coordinate, `ital`
/// (at 0.5 or more) as italic and a non-zero `slnt` as oblique. Other axes
/// are not exposed by cozmic and leave the face at its default instance.
pub const Variation = struct {
    tag: [4]u8,
    value: f32,
};

/// Convert between zer0 and cozmic enums that share tag names.
fn sameTag(comptime To: type, from: anytype) To {
    return switch (from) {
        inline else => |tag| @field(To, @tagName(tag)),
    };
}

/// The weight and slant a label asks for once its variable axes are applied.
fn resolvedFace(cfg: LabelConfig) struct { weight: u16, style: FontStyle } {
    var weight = cfg.weight;
    var style = cfg.style;
    for (cfg.variations) |v| {
        if (std.mem.eql(u8, &v.tag, "wght")) {
            weight = @intFromFloat(std.math.clamp(@round(v.value), 1, 1000));
        } else if (std.mem.eql(u8, &v.tag, "ital")) {
            style = if (v.value >= 0.5) .italic else .normal;
        } else if (std.mem.eql(u8, &v.tag, "slnt")) {
            if (v.value != 0) style = .oblique;
        }
    }
    return .{ .weight = weight, .style = style };
}

fn spanAttrs(allocator: std.mem.Allocator, cfg: LabelConfig, span: RichSpan) !cozmic.Attrs {
    var attrs = cozmic.Attrs.init(allocator);
    errdefer attrs.deinit();
    const face = resolvedFace(cfg);
    attrs.weight = .{ .value = span.weight orelse face.weight };
    attrs.style = sameTag(cozmic.attrs.Style, span.style orelse face.style);
    _ = attrs.with_letter_spacing(span.letter_spacing orelse cfg.letter_spacing);
    if (span.family orelse cfg.family) |f| attrs.family = .{ .name = f };
    if (span.color) |c| {
        const rgba = c.toBytes();
        _ = attrs.with_color(cozmic.Color.rgba(rgba[0], rgba[1], rgba[2], rgba[3]));
    }
    if (span.size) |size| attrs.metrics_opt = cozmic.CacheMetrics.new(size, size * (cfg.line_height / @max(cfg.font_size, 1)));
    if (span.underline) attrs.text_decoration.underline = .single;
    attrs.text_decoration.strikethrough = span.strike;
    attrs.metadata = span.tag;
    for (cfg.features) |f| _ = try attrs.font_features.set(.{ .bytes = f.tag }, f.value);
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
    /// Lines beyond this height are not laid out. Null lays out everything,
    /// which an editor needs.
    max_height: ?f32 = 10_000.0,
    /// OpenType features for the whole label. Copied during `update`.
    features: []const Feature = &.{},
    /// Variable-font axes for the whole label. Copied during `update`.
    variations: []const Variation = &.{},
};

pub const CachedGlyphQuad = struct {
    local_bounds: scene.geometry.Rect,
    source_uv: scene.geometry.Rect,
    texture_id: u32,
    color_glyph: bool,
    explicit_color: ?scene.color_space.LinearPremul,
    /// An underline or strike line rather than a glyph.
    solid: bool = false,
};

/// The glyphs in `pending` as one `glyph_run` op, kept by the snapshot.
fn flushRun(
    snap: *scene.snapshot.SceneSnapshot,
    pending: *std.ArrayList(scene.paint_record.GlyphQuad),
    bounds: scene.geometry.Rect,
    transform: scene.ids.TransformId,
    clip: scene.ids.ClipId,
    effect: scene.ids.EffectId,
    color: scene.color_space.LinearPremul,
    mount: scene.ids.MountId,
) !void {
    if (pending.items.len == 0) return;
    defer pending.clearRetainingCapacity();
    const glyphs = try snap.paint.keepGlyphs(pending.items);
    try snap.paint.emit(.{
        .kind = .glyph_run,
        .glyphs = glyphs,
        .transform = transform,
        .clip = clip,
        .effect = effect,
        .local_bounds = bounds,
        .ink_bounds = scene.geometry.InkBounds.fromRect(bounds),
        .color = color,
        .texture_id = glyphs[0].texture_id,
        .source_uv = glyphs[0].source_uv,
        .mount = mount,
    });
}

/// An underline or strike line of `span` as a solid quad (cosmic-text's
/// `renderDecoration` geometry).
fn appendDecoration(
    allocator: std.mem.Allocator,
    out: *std.ArrayList(CachedGlyphQuad),
    run: cozmic.LayoutRun,
    span: *const cozmic.layout.DecorationSpan,
    origin_x: f32,
    origin_y: f32,
) !void {
    if (span.glyph_range.start >= span.glyph_range.end or span.glyph_range.end > run.glyphs.len) return;
    const xr = span.xRange(run.glyphs);
    const w = xr.end - xr.start;
    if (!(w > 0)) return;
    const td = span.data.text_decoration;
    const fs = span.font_size;
    const colour = struct {
        fn of(c: ?cozmic.Color) ?scene.color_space.LinearPremul {
            const v = c orelse return null;
            return scene.color_space.LinearPremul.fromSrgbHex((@as(u32, v.r()) << 16) | (@as(u32, v.g()) << 8) | v.b(), @as(f32, @floatFromInt(v.a())) / 255.0);
        }
    };
    if (td.underline != .none) {
        const m = span.data.underline_metrics;
        const t = @max(1.0, m.thickness * fs);
        const y = run.line_y - m.offset * fs;
        const col = colour.of(td.underline_color_opt orelse span.color_opt);
        try out.append(allocator, .{ .local_bounds = .init(origin_x + xr.start, origin_y + y, w, t), .source_uv = .init(0, 0, 0, 0), .texture_id = 0, .color_glyph = false, .explicit_color = col, .solid = true });
        if (td.underline == .double) {
            try out.append(allocator, .{ .local_bounds = .init(origin_x + xr.start, origin_y + y + 2 * t, w, t), .source_uv = .init(0, 0, 0, 0), .texture_id = 0, .color_glyph = false, .explicit_color = col, .solid = true });
        }
    }
    if (td.strikethrough) {
        const m = span.data.strikethrough_metrics;
        const t = @max(1.0, m.thickness * fs);
        const y = run.line_y - m.offset * fs;
        try out.append(allocator, .{ .local_bounds = .init(origin_x + xr.start, origin_y + y, w, t), .source_uv = .init(0, 0, 0, 0), .texture_id = 0, .color_glyph = false, .explicit_color = colour.of(td.strikethrough_color_opt orelse span.color_opt), .solid = true });
    }
}

pub const ShapedLabel = struct {
    allocator: std.mem.Allocator,
    buffer: cozmic.Buffer,
    text_buf: std.ArrayList(u8) = .empty,
    family_buf: std.ArrayList(u8) = .empty,
    has_family: bool = false,
    /// The features and variations the label was shaped with, as bytes.
    face_buf: std.ArrayList(u8) = .empty,
    max_height: ?f32 = 10_000.0,
    cached_quads: std.ArrayList(CachedGlyphQuad) = .empty,
    /// The mask glyphs of `cached_quads`, in order, for the runs drawn of them.
    cached_glyphs: std.ArrayList(scene.paint_record.GlyphQuad) = .empty,
    /// The frame whose ops borrow `cached_glyphs`: they stay as they are
    /// until that frame is prepared.
    cached_glyphs_frame: u64 = std.math.maxInt(u64),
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
    /// The size with no width to keep to, while it is known for this text.
    /// Narrowing the label does not change it.
    natural: ?Natural = null,
    /// `buffer` holds `text_buf`, shaped with the fields above. Off while an
    /// update is under way, so one that fails is done in full next time.
    settled: bool = false,
    /// What the last update changed, in hard lines of the buffer.
    change: Change = .all,

    pub const Change = union(enum) {
        /// Every line may differ.
        all,
        /// Lines `[first, old_end)` became `[first, new_end)`. The others are
        /// as they were, up to where they start.
        lines: struct { first: usize, old_end: usize, new_end: usize },
    };

    pub const Natural = struct {
        width: f32,
        height: f32,
        /// The widest the label was allowed to get then.
        limit: ?f32,
    };

    pub fn init(allocator: std.mem.Allocator, font_size: f32, line_height: f32) !ShapedLabel {
        const buf = try cozmic.Buffer.initWithAllocator(allocator, cozmic.Metrics.new(font_size, line_height));
        return .{ .allocator = allocator, .buffer = buf };
    }

    pub fn deinit(self: *ShapedLabel) void {
        self.cached_quads.deinit(self.allocator);
        self.cached_glyphs.deinit(self.allocator);
        self.face_buf.deinit(self.allocator);
        self.family_buf.deinit(self.allocator);
        self.text_buf.deinit(self.allocator);
        self.buffer.deinit();
        self.* = undefined;
    }

    pub fn configMatches(self: *const ShapedLabel, cfg: LabelConfig) bool {
        const same_w = (self.max_width == null and cfg.max_width == null) or
            (self.max_width != null and cfg.max_width != null and @abs(self.max_width.? - cfg.max_width.?) < 0.01);
        return same_w and self.alignment == cfg.alignment and self.contentMatches(cfg);
    }

    /// Everything but the width to keep to, and the alignment within it.
    fn contentMatches(self: *const ShapedLabel, cfg: LabelConfig) bool {
        const same_h = (self.max_height == null and cfg.max_height == null) or
            (self.max_height != null and cfg.max_height != null and self.max_height.? == cfg.max_height.?);
        return !self.rich and cfg.spans.len == 0 and self.settled and same_h and
            self.faceMatches(cfg) and
            self.max_lines == cfg.max_lines and self.overflow == cfg.overflow and
            std.mem.eql(u8, self.text_buf.items, cfg.text) and
            self.weight == cfg.weight and self.style == cfg.style and self.letter_spacing == cfg.letter_spacing and
            self.font_size == cfg.font_size and
            self.line_height == cfg.line_height and
            self.wrap == cfg.wrap and
            self.familyMatches(cfg);
    }

    fn familyMatches(self: *const ShapedLabel, cfg: LabelConfig) bool {
        return (!self.has_family and cfg.family == null) or
            (self.has_family and cfg.family != null and std.mem.eql(u8, self.family_buf.items, cfg.family.?));
    }

    fn faceMatches(self: *const ShapedLabel, cfg: LabelConfig) bool {
        const f = std.mem.sliceAsBytes(cfg.features);
        const v = std.mem.sliceAsBytes(cfg.variations);
        const have = self.face_buf.items;
        return have.len == f.len + v.len and std.mem.eql(u8, have[0..f.len], f) and std.mem.eql(u8, have[f.len..], v);
    }

    /// Shape text with Cozmic ONLY if content, metrics, wrapping, width, or family changed.
    /// Color-only changes do not pass through here and never trigger reshaping.
    pub fn update(self: *ShapedLabel, engine: *TextEngine, cfg: LabelConfig) !bool {
        return self.updateWith(&engine.fsys, cfg);
    }

    /// `update` with only the font system, for shaping without a GPU.
    pub fn updateWith(self: *ShapedLabel, fsys: *cozmic.FontSystem, cfg: LabelConfig) !bool {
        if (self.configMatches(cfg)) return false;
        const natural = if (self.contentMatches(cfg)) self.natural else null;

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
        const face_f = std.mem.sliceAsBytes(cfg.features);
        const face_v = std.mem.sliceAsBytes(cfg.variations);
        try self.face_buf.ensureTotalCapacity(self.allocator, face_f.len + face_v.len);

        var attrs = try spanAttrs(self.allocator, cfg, .{ .text = cfg.text });
        defer attrs.deinit();
        const alignment: ?cozmic.Align = if (cfg.alignment) |a| sameTag(cozmic.Align, a) else null;

        // The lines already shaped stay when only the text around them changed.
        const keeps_lines = self.settled and !self.rich and cfg.spans.len == 0 and
            self.alignment == cfg.alignment and self.faceMatches(cfg) and self.familyMatches(cfg) and
            self.weight == cfg.weight and self.style == cfg.style and self.letter_spacing == cfg.letter_spacing;
        const relaid = !self.settled or self.font_size != cfg.font_size or self.line_height != cfg.line_height or
            self.wrap != cfg.wrap or self.max_width != cfg.max_width or self.max_height != cfg.max_height or
            self.overflow != cfg.overflow or self.max_lines != cfg.max_lines;
        self.settled = false;

        try self.buffer.setMetrics(cozmic.Metrics.new(cfg.font_size, cfg.line_height));
        self.buffer.setWrap(sameTag(cozmic.Wrap, cfg.wrap));
        self.buffer.setSize(cfg.max_width orelse 10_000.0, cfg.max_height);
        self.buffer.setEllipsize(if (cfg.overflow == .ellipsis)
            .{ .end = .{ .lines = cfg.max_lines orelse 1 } }
        else
            .{ .none = {} });
        self.change = .all;
        if (keeps_lines) {
            const change = try self.replaceLines(cfg.text, &attrs, alignment);
            if (!relaid) self.change = change;
        } else if (cfg.spans.len == 0) {
            try self.buffer.setText(cfg.text, &attrs, .advanced, alignment);
        } else {
            const spans = try self.allocator.alloc(cozmic.Buffer.RichSpan, cfg.spans.len);
            defer self.allocator.free(spans);
            var made: usize = 0;
            defer for (spans[0..made]) |*span| span.attrs.deinit();
            for (spans, cfg.spans) |*out, span| {
                out.* = .{ .text = span.text, .attrs = try spanAttrs(self.allocator, cfg, span) };
                made += 1;
            }
            try self.buffer.setRichText(spans, &attrs, .advanced, alignment);
        }
        try self.buffer.shapeUntilScroll(fsys, false);

        var max_w: f32 = 0;
        var lines: usize = 0;
        var first_base: f32 = cfg.line_height;
        var bottom: f32 = 0;
        var it = self.buffer.layoutRuns();
        while (it.next()) |run| {
            if (lines == (cfg.max_lines orelse std.math.maxInt(usize))) break;
            if (lines == 0) first_base = run.line_y;
            max_w = @max(max_w, run.line_w);
            // Runs with a bigger size make their line taller.
            bottom = run.line_top + run.line_height;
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
        self.face_buf.clearRetainingCapacity();
        self.face_buf.appendSliceAssumeCapacity(face_f);
        self.face_buf.appendSliceAssumeCapacity(face_v);
        self.max_height = cfg.max_height;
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
        self.measured_height = @max(bottom, cfg.line_height);
        self.first_baseline_y = first_base;
        self.line_count = lines;
        self.natural = if (cfg.max_width == null) .{ .width = max_w, .height = self.measured_height, .limit = null } else natural;
        self.shape_count += 1;
        self.settled = true;
        return true;
    }

    /// Put `text` in the buffer in place of `text_buf`, keeping the lines both
    /// have at the start and at the end with everything shaped for them.
    fn replaceLines(self: *ShapedLabel, text: []const u8, attrs: *const cozmic.Attrs, alignment: ?cozmic.Align) !Change {
        const old = self.text_buf.items;
        const lines = &self.buffer.lines;
        self.buffer.setScroll(.{});
        // Makes the buffer look for lines without a layout.
        self.buffer.dirty.scroll = true;
        self.buffer.redraw = true;
        const same_head = std.mem.findDiff(u8, old, text) orelse {
            const all = lines.items.len;
            return .{ .lines = .{ .first = all, .old_end = all, .new_end = all } };
        };
        const shortest = @min(old.len, text.len);
        const same_tail = sameTail(old, text, shortest - @min(same_head, shortest));

        // A line stays when the byte after its break is the same too, because
        // that byte can belong to the break ("\r" and "\r\n").
        var first: usize = 0;
        var at: usize = 0;
        while (first < lines.items.len) : (first += 1) {
            const end = at + lineBytes(&lines.items[first]);
            if (end >= same_head) break;
            at = end;
        }

        // New lines until one starts where an old line did, with only text
        // both have after it.
        var made: std.ArrayList(cozmic.BufferLine) = .empty;
        defer made.deinit(self.allocator);
        errdefer for (made.items) |*l| l.deinit();
        var old_end = first;
        var old_at = at;
        var it = cozmic.LineIter{ .string = text, .pos = at };
        var last_ending: cozmic.LineEnding = .lf;
        while (true) {
            // A line without a break is the last one.
            if (last_ending == .none) {
                old_end = lines.items.len;
                break;
            }
            const start = it.pos;
            if (start + same_tail >= text.len) {
                const want = old.len - (text.len - start);
                while (old_end < lines.items.len and old_at < want) : (old_end += 1) old_at += lineBytes(&lines.items[old_end]);
                if (old_at == want and old_end < lines.items.len) break;
            }
            // After a last break, and in an empty text, there is an empty line.
            const next: cozmic.Line = it.next() orelse .{ .start = text.len, .end = text.len, .ending = .none };
            last_ending = next.ending;
            try made.ensureUnusedCapacity(self.allocator, 1);
            var line = try cozmic.BufferLine.init(self.allocator, text[next.start..next.end], next.ending, attrs, .advanced);
            _ = line.setAlign(alignment);
            made.appendAssumeCapacity(line);
        }

        try lines.ensureUnusedCapacity(self.allocator, made.items.len);
        for (lines.items[first..old_end]) |*l| l.deinit();
        lines.replaceRangeAssumeCapacity(first, old_end - first, made.items);
        const new_end = first + made.items.len;
        made.clearRetainingCapacity();
        return .{ .lines = .{ .first = first, .old_end = old_end, .new_end = new_end } };
    }

    fn lineBytes(line: *const cozmic.BufferLine) usize {
        return line.textSlice().len + line.ending.asStr().len;
    }

    /// The width of the widest piece that never breaks over two lines: a word,
    /// or a character when wrapping anywhere. Read from the shaped glyphs, so
    /// nothing is shaped again.
    pub fn narrowestWidth(self: *const ShapedLabel) f32 {
        if (self.wrap == .none) return self.measured_width;
        var widest: f32 = 0;
        var it = self.buffer.layoutRuns();
        while (it.next()) |run| {
            var piece: f32 = 0;
            for (run.glyphs) |g| {
                const c = if (g.start < run.text.len) run.text[g.start] else ' ';
                if (c == ' ' or c == '\t') {
                    piece = 0;
                    continue;
                }
                // Chinese, Japanese and Korean text breaks between characters.
                if (self.wrap == .glyph or (c >= 0xE3 and c <= 0xED)) piece = 0;
                piece += g.w;
                widest = @max(widest, piece);
            }
        }
        return widest;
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
            // Ops of this frame borrow the glyphs: draw them one by one instead.
            if (self.cached_glyphs_frame == frame_num) return self.emitLines(engine, snap, transform, clip, effect, origin_x, origin_y, color, mount, frame_num, null);
            self.cached_quads.clearRetainingCapacity();
            self.cached_glyphs.clearRetainingCapacity();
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
                    const explicit_col: ?scene.color_space.LinearPremul = if (g.style.color_opt) |c|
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
                for (run.decorations) |*span| try appendDecoration(self.allocator, &self.cached_quads, run, span, origin_x, origin_y);
            }
            for (self.cached_quads.items) |q| {
                if (q.solid or q.color_glyph) continue;
                try self.cached_glyphs.append(self.allocator, .{ .local_bounds = q.local_bounds, .source_uv = q.source_uv, .texture_id = q.texture_id, .color = q.explicit_color });
            }
            self.cached_quads_shape = self.shape_count;
            self.cached_quads_scale = scale;
            self.cached_quads_ox = origin_x;
            self.cached_quads_oy = origin_y;
        }

        const quads = self.cached_quads.items;
        if (quads.len == 0) return 0;
        // Mask glyphs next to each other are one op; lines and color glyphs
        // between them are ops of their own, in the same order.
        var next: usize = 0;
        var i: usize = 0;
        while (i < quads.len) {
            const q = quads[i];
            if (q.solid) {
                try snap.paint.emitSolidRect(transform, clip, effect, q.local_bounds, q.explicit_color orelse color, mount);
                i += 1;
                continue;
            }
            if (q.color_glyph) {
                try snap.paint.emit(.{
                    .kind = .image,
                    .transform = transform,
                    .clip = clip,
                    .effect = effect,
                    .local_bounds = q.local_bounds,
                    .ink_bounds = scene.geometry.InkBounds.fromRect(q.local_bounds),
                    .color = scene.color_space.LinearPremul.white_opaque.scaleAlpha(color.a),
                    .texture_id = q.texture_id,
                    .source_uv = q.source_uv,
                    .mount = mount,
                });
                i += 1;
                continue;
            }
            const first = next;
            var bounds = q.local_bounds;
            while (i < quads.len and !quads[i].solid and !quads[i].color_glyph) : (i += 1) {
                bounds = bounds.unite(quads[i].local_bounds);
                next += 1;
            }
            const glyphs = self.cached_glyphs.items[first..next];
            try snap.paint.emit(.{
                .kind = .glyph_run,
                .glyphs = glyphs,
                .transform = transform,
                .clip = clip,
                .effect = effect,
                .local_bounds = bounds,
                .ink_bounds = scene.geometry.InkBounds.fromRect(bounds),
                .color = color,
                .texture_id = glyphs[0].texture_id,
                .source_uv = glyphs[0].source_uv,
                .mount = mount,
            });
        }
        self.cached_glyphs_frame = frame_num;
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
        return self.emitLines(engine, snap, transform, clip, effect, origin_x, origin_y, color, mount, frame_num, null);
    }

    /// As `emitToSnapshot`, leaving out lines that are above `visible[0]` or
    /// below `visible[1]` in the label's own coordinates.
    pub fn emitLines(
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
        visible: ?[2]f32,
    ) !usize {
        const scale: f32 = @floatCast(snap.scale_factor);
        var emitted: usize = 0;
        // Mask glyphs next to each other on a line are drawn as one op.
        var pending: std.ArrayList(scene.paint_record.GlyphQuad) = .empty;
        defer pending.deinit(self.allocator);
        var pending_bounds = scene.geometry.Rect.zero;
        var it = self.buffer.layoutRuns();
        var remaining = self.line_count;
        while (it.next()) |run| {
            if (remaining == 0) break;
            remaining -= 1;
            // A line's glyphs may reach a little into the lines around it.
            if (visible) |v| {
                if (run.line_top + run.line_height * 2 < v[0]) continue;
                if (run.line_top - run.line_height > v[1]) break;
            }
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
                emitted += 1;
                if (!cached.color) {
                    if (pending.items.len == 0) pending_bounds = rect_logical else pending_bounds = pending_bounds.unite(rect_logical);
                    try pending.append(self.allocator, .{
                        .local_bounds = rect_logical,
                        .source_uv = uv,
                        .texture_id = cached.texture,
                        .color = if (g.style.color_opt) |c| scene.color_space.LinearPremul.fromSrgbHex(
                            (@as(u32, c.r()) << 16) | (@as(u32, c.g()) << 8) | c.b(),
                            @as(f32, @floatFromInt(c.a())) / 255.0,
                        ) else null,
                    });
                    continue;
                }
                try flushRun(snap, &pending, pending_bounds, transform, clip, effect, color, mount);
                try snap.paint.emit(.{
                    .kind = .image,
                    .transform = transform,
                    .clip = clip,
                    .effect = effect,
                    .local_bounds = rect_logical,
                    .ink_bounds = scene.geometry.InkBounds.fromRect(rect_logical),
                    .color = scene.color_space.LinearPremul.white_opaque.scaleAlpha(color.a),
                    .texture_id = cached.texture,
                    .source_uv = uv,
                    .mount = mount,
                });
            }
            try flushRun(snap, &pending, pending_bounds, transform, clip, effect, color, mount);
            if (run.decorations.len > 0) {
                var lines: std.ArrayList(CachedGlyphQuad) = .empty;
                defer lines.deinit(self.allocator);
                for (run.decorations) |*span| try appendDecoration(self.allocator, &lines, run, span, origin_x, origin_y);
                for (lines.items) |q| try snap.paint.emitSolidRect(transform, clip, effect, q.local_bounds, q.explicit_color orelse color, mount);
            }
        }
        return emitted;
    }

    /// The run-metadata tag of the glyph under a point in label
    /// coordinates, zero when no tagged glyph is there.
    pub fn tagAt(self: *const ShapedLabel, x: f32, y: f32) usize {
        var it = self.buffer.layoutRuns();
        var remaining = self.line_count;
        while (it.next()) |run| {
            if (remaining == 0) break;
            remaining -= 1;
            if (y < run.line_top or y >= run.line_top + run.line_height) continue;
            for (run.glyphs) |g| {
                if (x >= g.x and x < g.x + g.w) return g.style.metadata;
            }
        }
        return 0;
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
                    if (id == g.style.font_id) {
                        seen = true;
                        break;
                    }
                }
                if (!seen) try out.append(allocator, g.style.font_id);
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

/// A font system holding one sans face from the usual system paths, named
/// "Test Sans", for shaping in tests without a GPU. Null when none of the
/// faces is installed.
pub fn testFontSystem(allocator: std.mem.Allocator, io: std.Io) !?cozmic.FontSystem {
    const paths = [_][]const u8{
        "/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf",
        "/usr/share/fonts/TTF/DejaVuSans.ttf",
        "/usr/share/fonts/dejavu/DejaVuSans.ttf",
        "/usr/share/fonts/truetype/noto/NotoSans-Regular.ttf",
        "/usr/share/fonts/noto/NotoSans-Regular.ttf",
        "/usr/share/fonts/google-noto/NotoSans-Regular.ttf",
        "/usr/share/fonts/truetype/liberation/LiberationSans-Regular.ttf",
    };
    for (paths) |path| {
        const bytes = std.Io.Dir.cwd().readFileAlloc(io, path, allocator, .limited(32 * 1024 * 1024)) catch continue;
        defer allocator.free(bytes);
        var fsys = try cozmic.FontSystem.init(allocator);
        errdefer fsys.deinit();
        const id = try fsys.dbMut().addFace(path, 0, &.{"Test Sans"}, "Test Sans", 400, .normal, .normal, false);
        fsys.addFontData(id, bytes, 0, false, null) catch continue;
        return fsys;
    }
    return null;
}

test "rich runs shape with their own size, decorations, tags and features" {
    const a = std.testing.allocator;
    var fsys = (try testFontSystem(a, std.testing.io)) orelse return error.SkipZigTest;
    defer fsys.deinit();
    var label = try ShapedLabel.init(a, 16, 20);
    defer label.deinit();
    const spans = [_]RichSpan{
        .{ .text = "plain " },
        .{ .text = "big", .size = 32, .underline = true, .tag = 7 },
        .{ .text = " gone", .strike = true },
    };
    _ = try label.updateWith(&fsys, .{ .text = "plain big gone", .spans = &spans, .font_size = 16, .line_height = 20, .family = "Test Sans", .wrap = .none });
    // The 32 px run makes the line taller than the label's own line height.
    try std.testing.expect(label.measured_height > 30);
    var it = label.buffer.layoutRuns();
    const run = it.next().?;
    try std.testing.expectEqual(2, run.decorations.len);
    // A hit in the middle of "big" finds its tag; one in "plain" finds none.
    var big_x: f32 = 0;
    for (run.glyphs) |g| {
        if (g.start == 6) big_x = g.x + g.w * 0.5;
    }
    try std.testing.expectEqual(7, label.tagAt(big_x, run.line_top + 2));
    try std.testing.expectEqual(0, label.tagAt(2, run.line_top + 2));

    // Features and variations take part in deciding whether to reshape.
    var plain = try ShapedLabel.init(a, 16, 20);
    defer plain.deinit();
    const base: LabelConfig = .{ .text = "0123", .font_size = 16, .line_height = 20, .family = "Test Sans" };
    try std.testing.expect(try plain.updateWith(&fsys, base));
    try std.testing.expect(!try plain.updateWith(&fsys, base));
    var with_tnum = base;
    with_tnum.features = &.{.{ .tag = "tnum".* }};
    try std.testing.expect(try plain.updateWith(&fsys, with_tnum));
    try std.testing.expect(!try plain.updateWith(&fsys, with_tnum));
    var heavy = base;
    heavy.variations = &.{.{ .tag = "wght".*, .value = 700 }};
    try std.testing.expect(try plain.updateWith(&fsys, heavy));
    try std.testing.expectEqual(700, resolvedFace(heavy).weight);
    try std.testing.expectEqual(FontStyle.italic, resolvedFace(.{ .text = "", .variations = &.{.{ .tag = "ital".*, .value = 1 }} }).style);
}
