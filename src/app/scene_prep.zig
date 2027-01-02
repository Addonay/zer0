//! Visual tree emission, theme palette resolution, OOM-safe shaped label caching,
//! standard interactive control rendering, custom canvas/gradient/image/glass
//! emission, editable `TextField` rendering, 2D scrollbars, virtualized list row
//! positioning, and frontmost unclipped portal pass for `UiRuntime`.
const std = @import("std");
const editing = @import("editing.zig");
const core = @import("../core/root.zig");
const ui = @import("../ui/root.zig");
const scene = @import("../scene/root.zig");
const gpu = @import("gpu");
const renderer_mod = @import("../renderer/root.zig");
const editing_mod = @import("editing.zig");
const input_mod = @import("input.zig");
const scrollbars = @import("scrollbars.zig");
const motion_spec = ui.motion_spec;
const input_host_mod = @import("input_host.zig");
const sticky_mod = @import("sticky.zig");

const LinearPremul = scene.color_space.LinearPremul;

pub const Palette = struct {
    pub const text_primary = LinearPremul.fromSrgbHex(0xf1f5f9, 1.0);
    pub const text_muted = LinearPremul.fromSrgbHex(0x94a3b8, 1.0);
    pub const text_disabled = LinearPremul.fromSrgbHex(0x64748b, 1.0);
    pub const focus_ring = LinearPremul.fromSrgbHex(0x38bdf8, 1.0);
    pub const caret_col = LinearPremul.fromSrgbHex(0x38bdf8, 1.0);
    pub const selection_bg = LinearPremul.fromSrgbHex(0x2563eb, 0.45);
    pub const preedit_underline = LinearPremul.fromSrgbHex(0xfbbf24, 1.0);

    pub const primary_bg = LinearPremul.fromSrgbHex(0x2563eb, 1.0);
    pub const primary_hover = LinearPremul.fromSrgbHex(0x3b82f6, 1.0);
    pub const primary_press = LinearPremul.fromSrgbHex(0x1d4ed8, 1.0);

    pub const secondary_bg = LinearPremul.fromSrgbHex(0x334155, 1.0);
    pub const secondary_hover = LinearPremul.fromSrgbHex(0x475569, 1.0);
    pub const secondary_press = LinearPremul.fromSrgbHex(0x1e293b, 1.0);

    pub const selected_bg = LinearPremul.fromSrgbHex(0x1d4ed8, 0.65);
    pub const selected_border = LinearPremul.fromSrgbHex(0x60a5fa, 1.0);

    pub const quiet_bg = LinearPremul.fromSrgbHex(0x1e293b, 1.0);
    pub const quiet_hover = LinearPremul.fromSrgbHex(0x334155, 1.0);
    pub const quiet_press = LinearPremul.fromSrgbHex(0x0f172a, 1.0);
    pub const quiet_border = LinearPremul.fromSrgbHex(0x475569, 1.0);

    pub const input_bg = LinearPremul.fromSrgbHex(0x0f172a, 1.0);
    pub const input_border = LinearPremul.fromSrgbHex(0x334155, 1.0);
    pub const input_focus_border = LinearPremul.fromSrgbHex(0x38bdf8, 1.0);

    pub const destructive_bg = LinearPremul.fromSrgbHex(0xdc2626, 1.0);
    pub const destructive_hover = LinearPremul.fromSrgbHex(0xef4444, 1.0);
    pub const destructive_press = LinearPremul.fromSrgbHex(0xb91c1c, 1.0);

    pub const disabled_bg = LinearPremul.fromSrgbHex(0x1e293b, 0.55);
    pub const disabled_border = LinearPremul.fromSrgbHex(0x334155, 0.7);

    pub const background_dark = LinearPremul.fromSrgbHex(0x0b1120, 1.0);
    pub const on_accent = LinearPremul.fromSrgbHex(0xf8fafc, 1.0);
    pub const success = LinearPremul.fromSrgbHex(0x16a34a, 1.0);
    pub const warning = LinearPremul.fromSrgbHex(0xd97706, 1.0);
    pub const track_bg = LinearPremul.fromSrgbHex(0x334155, 1.0);
    pub const scrollbar_track = LinearPremul.fromSrgbHex(0x1e293b, 0.7);
    pub const scrollbar_thumb = LinearPremul.fromSrgbHex(0x64748b, 0.9);
};

/// Colours of parts of widgets, named as their tokens are.
const Parts = struct {
    placeholder: ?LinearPremul = null,
    slider_track: ?LinearPremul = null,
    slider_fill: ?LinearPremul = null,
    slider_thumb: ?LinearPremul = null,
    slider_thumb_border: ?LinearPremul = null,
    switch_track: ?LinearPremul = null,
    switch_on: ?LinearPremul = null,
    switch_thumb: ?LinearPremul = null,
    check_border: ?LinearPremul = null,
    check_on: ?LinearPremul = null,
    check_mark: ?LinearPremul = null,
    progress_track: ?LinearPremul = null,
    progress_fill: ?LinearPremul = null,
    caret_width: f32 = 1.5,
};

/// Resolved linear-premultiplied palette cascading through `v.theme(...)` subtrees.
pub const ThemePalette = struct {
    background: LinearPremul = Palette.background_dark,
    surface: LinearPremul = Palette.quiet_bg,
    surface_raised: LinearPremul = Palette.secondary_bg,
    text_primary: LinearPremul = Palette.text_primary,
    text_muted: LinearPremul = Palette.text_muted,
    text_disabled: LinearPremul = Palette.text_disabled,
    on_accent: LinearPremul = Palette.on_accent,
    focus_ring: LinearPremul = Palette.focus_ring,
    caret_col: LinearPremul = Palette.caret_col,
    selection_bg: LinearPremul = Palette.selection_bg,
    preedit_underline: LinearPremul = Palette.preedit_underline,

    primary_bg: LinearPremul = Palette.primary_bg,
    primary_hover: LinearPremul = Palette.primary_hover,
    primary_press: LinearPremul = Palette.primary_press,

    secondary_bg: LinearPremul = Palette.secondary_bg,
    secondary_hover: LinearPremul = Palette.secondary_hover,
    secondary_press: LinearPremul = Palette.secondary_press,

    selected_bg: LinearPremul = Palette.selected_bg,
    /// How dark `shadow_radius` is. Light surfaces need much less.
    shadow_alpha: f32 = 0.4,
    selected_border: LinearPremul = Palette.selected_border,

    quiet_bg: LinearPremul = Palette.quiet_bg,
    quiet_hover: LinearPremul = Palette.quiet_hover,
    quiet_press: LinearPremul = Palette.quiet_press,
    quiet_border: LinearPremul = Palette.quiet_border,

    input_bg: LinearPremul = Palette.input_bg,
    input_border: LinearPremul = Palette.input_border,
    input_focus_border: LinearPremul = Palette.input_focus_border,

    destructive_bg: LinearPremul = Palette.destructive_bg,
    destructive_hover: LinearPremul = Palette.destructive_hover,
    destructive_press: LinearPremul = Palette.destructive_press,

    success: LinearPremul = Palette.success,
    warning: LinearPremul = Palette.warning,
    track_bg: LinearPremul = Palette.track_bg,
    subtle_border: LinearPremul = Palette.quiet_border,

    disabled_bg: LinearPremul = Palette.disabled_bg,
    disabled_border: LinearPremul = Palette.disabled_border,

    scrollbar_track: LinearPremul = Palette.scrollbar_track,
    scrollbar_thumb: LinearPremul = Palette.scrollbar_thumb,
    default_radius: f32 = 8.0,
    /// What a theme says about parts of widgets, over the colours above.
    parts: Parts = .{},
    theme: ?*const ui.style_tokens.Theme = null,

    pub fn dark() ThemePalette {
        return .{};
    }

    /// A colour property: literal, or a token of the theme in effect. A token
    /// the theme does not define paints transparent.
    fn color(self: *const ThemePalette, value: ui.props.PropValue) LinearPremul {
        return switch (value) {
            .color => |c| rgbaToLin(c),
            .token => |id| rgbaToLin((self.theme orelse return LinearPremul.transparent).getColor(id) orelse return LinearPremul.transparent),
            else => LinearPremul.transparent,
        };
    }

    fn rgbaToLin(c: core.color.Rgba) LinearPremul {
        return LinearPremul.fromSrgb(c.r, c.g, c.b, c.a);
    }

    pub fn fromTheme(theme: *const ui.style_tokens.Theme) ThemePalette {
        const bt = ui.style_tokens.builtin_tokens;
        var p = ThemePalette.dark();
        p.theme = theme;
        if (theme.getColor(bt.background)) |c| p.background = rgbaToLin(c);
        if (theme.getColor(bt.surface)) |c| p.surface = rgbaToLin(c);
        if (theme.getColor(bt.surface_raised)) |c| p.surface_raised = rgbaToLin(c);
        if (theme.getColor(bt.foreground)) |c| p.text_primary = rgbaToLin(c);
        if (theme.getColor(bt.muted_foreground)) |c| p.text_muted = rgbaToLin(c);
        if (theme.getColor(bt.text_disabled)) |c| p.text_disabled = rgbaToLin(c);
        if (theme.getColor(bt.accent)) |c| p.primary_bg = rgbaToLin(c);
        if (theme.getColor(bt.accent_hover)) |c| p.primary_hover = rgbaToLin(c);
        if (theme.getColor(bt.accent_press)) |c| p.primary_press = rgbaToLin(c);
        if (theme.getColor(bt.subtle_border)) |c| p.subtle_border = rgbaToLin(c);
        if (theme.getColor(bt.focus_ring)) |c| {
            p.focus_ring = rgbaToLin(c);
            p.caret_col = p.focus_ring;
            p.input_focus_border = p.focus_ring;
        }
        if (theme.getColor(bt.danger)) |c| p.destructive_bg = rgbaToLin(c);
        if (theme.getColor(bt.on_accent)) |c| p.on_accent = rgbaToLin(c);
        if (theme.getColor(bt.success)) |c| p.success = rgbaToLin(c);
        if (theme.getColor(bt.warning)) |c| p.warning = rgbaToLin(c);
        if (theme.getColor(bt.input_bg)) |c| p.input_bg = rgbaToLin(c);
        if (theme.getColor(bt.track_bg)) |c| p.track_bg = rgbaToLin(c);
        if (theme.get(bt.corner_radius)) |tv| {
            if (tv == .length) p.default_radius = tv.length;
        }

        const bg_lum = 0.2126 * p.background.r + 0.7152 * p.background.g + 0.0722 * p.background.b;
        const is_light = bg_lum > 0.3;
        p.quiet_bg = p.surface;
        p.quiet_hover = p.surface_raised;
        p.quiet_press = p.background;
        p.quiet_border = p.subtle_border;
        p.secondary_bg = p.surface_raised;
        p.secondary_hover = if (is_light) p.subtle_border else Palette.secondary_hover;
        p.secondary_press = p.surface;
        p.input_border = p.subtle_border;
        if (is_light) {
            p.shadow_alpha = 0.16;
            p.selected_bg = LinearPremul.fromSrgbHex(0x2563eb, 0.16);
            p.selected_border = p.primary_bg;
            p.disabled_bg = LinearPremul.fromSrgbHex(0xe2e8f0, 0.7);
            p.disabled_border = LinearPremul.fromSrgbHex(0xcbd5e1, 0.9);
            p.scrollbar_track = LinearPremul.fromSrgbHex(0xe2e8f0, 0.75);
            p.scrollbar_thumb = LinearPremul.fromSrgbHex(0x94a3b8, 0.9);
        } else if (!std.meta.eql(p.surface_raised, Palette.secondary_bg)) {
            // An app's own dark surfaces: what has no token follows them.
            p.secondary_hover = mix(p.surface_raised, p.text_primary, 0.12);
            p.disabled_bg = p.surface.scaleAlpha(0.55);
            p.disabled_border = p.surface_raised.scaleAlpha(0.7);
            p.scrollbar_track = p.surface.scaleAlpha(0.7);
            p.scrollbar_thumb = p.text_muted.scaleAlpha(0.6);
        }
        inline for (@typeInfo(Parts).@"struct".field_names) |name| {
            if (@FieldType(Parts, name) != ?LinearPremul) continue;
            if (theme.getColor(@field(bt, name))) |c| @field(p.parts, name) = rgbaToLin(c);
        }
        if (theme.get(bt.caret_width)) |tv| {
            if (tv == .length) p.parts.caret_width = tv.length;
        }
        if (theme.getColor(bt.caret)) |c| p.caret_col = rgbaToLin(c);
        if (theme.getColor(bt.selection)) |c| p.selection_bg = rgbaToLin(c);
        if (theme.getColor(bt.scrollbar_track)) |c| p.scrollbar_track = rgbaToLin(c);
        if (theme.getColor(bt.scrollbar_thumb)) |c| p.scrollbar_thumb = rgbaToLin(c);
        return p;
    }
};

pub fn isSrgbFormat(fmt: gpu.PixelFormat) bool {
    return fmt == .srgb8a8 or fmt == .sbgr8a8;
}

/// Encode working linear-premultiplied color to sRGB-premultiplied bytes when
/// rendering into a UNORM swapchain/target that does not apply hardware sRGB
/// encoding on write.
pub fn encodeForTarget(c: LinearPremul, target_is_srgb: bool) LinearPremul {
    if (target_is_srgb) return c;
    const s = c.toSrgbStraight();
    return .{ .r = s[0] * s[3], .g = s[1] * s[3], .b = s[2] * s[3], .a = s[3] };
}

/// From one line to the next, in font sizes.
pub const usual_leading = 1.25;

pub fn defaultFontSizeFor(role: ui.props.TextRole, explicit: ?f32) f32 {
    if (explicit) |fs| return fs;
    return switch (role) {
        .heading1 => 26.0,
        .heading2 => 22.0,
        .heading3 => 18.0,
        .number => 48.0,
        .title => 20.0,
        .caption => 13.0,
        .body, .mono => 16.0,
    };
}

pub const CachedLabel = struct {
    label: renderer_mod.ShapedLabel,
    dynamic_max_width: ?f32 = null,
};

fn isTextCarryingKind(kind: ui.ids.ComponentKindId) bool {
    return switch (kind) {
        .label, .heading, .number, .button, .option_row, .checkbox, .toggle_switch, .radio, .tab, .badge => true,
        else => false,
    };
}

pub const LabelCache = struct {
    allocator: std.mem.Allocator,
    entries: std.AutoHashMapUnmanaged(ui.ids.MountId, CachedLabel) = .empty,
    free_labels: std.ArrayList(renderer_mod.ShapedLabel) = .empty,
    /// What `fitLines` saw last, to skip it when nothing moved.
    fitted_layout: u64 = 0,
    fitted_reshapes: u64 = 0,
    stack: std.ArrayList(ui.ids.MountId) = .empty,
    dead: std.ArrayList(ui.ids.MountId) = .empty,
    last_prune_version: u64 = 0,
    last_sync_version: u64 = 0,
    text_reshapes: u64 = 0,
    /// Scratch for the styled runs and font settings of the label being
    /// shaped; `ShapedLabel.update` copies what it keeps.
    rich_spans: std.ArrayList(renderer_mod.text_system.RichSpan) = .empty,
    rich_features: std.ArrayList(renderer_mod.text_system.Feature) = .empty,
    rich_variations: std.ArrayList(renderer_mod.text_system.Variation) = .empty,
    /// How much larger than asked for text is drawn (the theme's text scale).
    text_scale: f32 = 1,

    pub fn init(allocator: std.mem.Allocator) LabelCache {
        return .{ .allocator = allocator };
    }

    pub fn deinit(self: *LabelCache) void {
        var it = self.entries.valueIterator();
        while (it.next()) |e| e.label.deinit();
        self.entries.deinit(self.allocator);
        for (self.free_labels.items) |*fl| fl.deinit();
        self.free_labels.deinit(self.allocator);
        self.stack.deinit(self.allocator);
        self.dead.deinit(self.allocator);
        self.rich_spans.deinit(self.allocator);
        self.rich_features.deinit(self.allocator);
        self.rich_variations.deinit(self.allocator);
        self.* = undefined;
    }

    /// Point `cfg` at the mount's styled runs and font settings, if it has
    /// any. Runs carry their 1-based position as the glyph tag, so a hit can
    /// find the link under the pointer.
    pub fn applyRich(self: *LabelCache, tree: *const ui.tree.MountTree, mount: ui.ids.MountId, cfg: *renderer_mod.text_system.LabelConfig) !void {
        const np = tree.getPropsConst(mount) orelse return;
        if (!np.rich_text.isValid()) return;
        const bytes = tree.texts.get(np.rich_text) orelse return;
        var r = ui.rich_text.Reader.init(bytes);
        self.rich_features.clearRetainingCapacity();
        self.rich_variations.clearRetainingCapacity();
        self.rich_spans.clearRetainingCapacity();
        for (0..r.feature_count) |i| {
            const f = r.feature(i);
            try self.rich_features.append(self.allocator, .{ .tag = f.tag, .value = f.value });
        }
        for (0..r.variation_count) |i| {
            const v = r.variation(i);
            try self.rich_variations.append(self.allocator, .{ .tag = v.tag, .value = v.value });
        }
        cfg.features = self.rich_features.items;
        cfg.variations = self.rich_variations.items;
        var tag: usize = 1;
        while (r.next()) |run| : (tag += 1) {
            // Runs that do not fit the text (it changed under them) are dropped.
            if (run.end > cfg.text.len) {
                self.rich_spans.clearRetainingCapacity();
                break;
            }
            try self.rich_spans.append(self.allocator, .{
                .text = cfg.text[run.start..run.end],
                .color = run.color,
                .weight = run.weight,
                .style = if (run.italic) |it| (if (it) .italic else .normal) else null,
                .family = run.family,
                .size = run.size,
                .underline = run.underline,
                .strike = run.strike,
                .tag = tag,
            });
        }
        var covered: usize = 0;
        for (self.rich_spans.items) |sp| covered += sp.text.len;
        if (covered == cfg.text.len) cfg.spans = self.rich_spans.items;
    }

    fn acquireLabelFor(self: *LabelCache, cfg: renderer_mod.text_system.LabelConfig) !renderer_mod.ShapedLabel {
        // Content-aware LRU hit: if a recently retired mount had the exact same
        // text/metrics/wrap/family config, revive its shaped buffer & glyph cache
        // with zero Cozmic reshaping and zero allocations!
        var idx = self.free_labels.items.len;
        while (idx > 0) {
            idx -= 1;
            if (self.free_labels.items[idx].configMatches(cfg)) {
                return self.free_labels.swapRemove(idx);
            }
        }
        if (self.free_labels.items.len >= 64) {
            // Pool reached bounded capacity: evict oldest retired entry (FIFO) to reuse its Cozmic buffer capacity.
            return self.reuseOldest();
        }
        return renderer_mod.ShapedLabel.init(self.allocator, cfg.font_size, cfg.line_height) catch |err| {
            if (self.free_labels.items.len > 0) return self.reuseOldest();
            return err;
        };
    }

    /// Both counters must restart together: a leftover quad stamp would match the
    /// next shape and draw the previous owner's glyphs.
    fn reuseOldest(self: *LabelCache) renderer_mod.ShapedLabel {
        var reused = self.free_labels.orderedRemove(0);
        reused.shape_count = 0;
        reused.settled = false;
        reused.cached_quads_shape = 0;
        return reused;
    }

    pub fn get(self: *const LabelCache, mount: ui.ids.MountId) ?CachedLabel {
        return self.entries.get(mount);
    }

    pub fn getPtr(self: *LabelCache, mount: ui.ids.MountId) ?*CachedLabel {
        return self.entries.getPtr(mount);
    }

    /// Keep a shaped label for the next one that needs the same, or its memory.
    fn retire(self: *LabelCache, label: renderer_mod.ShapedLabel) void {
        if (self.free_labels.items.len >= 64) {
            var evicted = self.free_labels.orderedRemove(0);
            evicted.deinit();
        }
        self.free_labels.append(self.allocator, label) catch {
            var dropped = label;
            dropped.deinit();
        };
    }

    pub fn pruneDead(self: *LabelCache, tree: *const ui.tree.MountTree) void {
        if (self.last_prune_version == tree.version) return;
        self.dead.clearRetainingCapacity();
        var lit = self.entries.iterator();
        while (lit.next()) |e| {
            if (!tree.isAlive(e.key_ptr.*)) {
                self.dead.append(self.allocator, e.key_ptr.*) catch break;
            }
        }
        for (self.dead.items) |mid| {
            if (self.entries.fetchRemove(mid)) |kv| {
                self.retire(kv.value.label);
            }
        }
        core.table.tidy(&self.entries);
        self.last_prune_version = tree.version;
    }

    fn readMountText(tree: *const ui.tree.MountTree, mount: ui.ids.MountId, buf: *[64]u8) ?[]const u8 {
        const hn = tree.resolveConst(mount) orelse return null;
        const np = tree.getPropsConst(mount) orelse return null;
        if (hn.kindId() == .number) {
            for (np.items.items) |prop| {
                if (prop.tag != .number_value) continue;
                return switch (prop.value) {
                    .int_val => |v| std.fmt.bufPrint(buf, "{d}", .{v}) catch null,
                    .f32_val => |v| std.fmt.bufPrint(buf, "{d}", .{v}) catch null,
                    else => null,
                };
            }
            return "0";
        }
        if (np.label_text.isValid()) {
            const slice = tree.texts.get(np.label_text) orelse return null;
            if (slice.len == 0 and (hn.kindId() == .checkbox or hn.kindId() == .toggle_switch or hn.kindId() == .radio)) {
                return null;
            }
            return slice;
        }
        return null;
    }

    pub fn labelConfigForMount(
        tree: *const ui.tree.MountTree,
        mount: ui.ids.MountId,
        txt: []const u8,
        default_family: ?[]const u8,
        override_max_w: ?f32,
        cached_dyn_w: ?f32,
    ) renderer_mod.text_system.LabelConfig {
        const hn = tree.resolveConst(mount).?;
        const kind = hn.kindId();
        var role: ui.props.TextRole = if (kind == .number) .number else if (kind == .badge) .caption else .body;
        var explicit_fs: ?f32 = null;
        var wrap_mode: ui.props.TextWrap = .none;
        var text_align: ui.props.TextAlign = .left;
        var max_lines: ?usize = null;
        var overflow: renderer_mod.text_system.Overflow = .clip;
        var weight: u16 = if (kind == .heading) 600 else 400;
        var italic = false;
        var letter_spacing: f32 = 0;
        var leading: f32 = usual_leading;
        var explicit_max_w: ?f32 = null;
        var fam_override: ?[]const u8 = null;

        if (tree.getPropsConst(mount)) |np| {
            if (np.font_family_text.isValid()) {
                fam_override = tree.texts.get(np.font_family_text);
            }
            for (np.items.items) |prop| {
                switch (prop.tag) {
                    .text_role => role = prop.value.text_role_val,
                    .font_size => explicit_fs = prop.value.f32_val,
                    .text_wrap => wrap_mode = prop.value.text_wrap_val,
                    .text_align => text_align = prop.value.text_align_val,
                    .max_lines => if (prop.value.u32_val > 0) {
                        max_lines = @intCast(prop.value.u32_val);
                    },
                    .text_overflow => overflow = switch (prop.value.text_overflow_val) {
                        .clip => .clip,
                        .ellipsis => .ellipsis,
                    },
                    .font_weight => weight = @intCast(@min(prop.value.u32_val, 1000)),
                    .font_italic => italic = prop.value.bool_val,
                    .letter_spacing => letter_spacing = prop.value.f32_val,
                    .line_height => leading = prop.value.f32_val,
                    .max_width => switch (prop.value.length) {
                        .px, .dp => |v| if (v > 0) {
                            explicit_max_w = v;
                        },
                        else => {},
                    },
                    else => {},
                }
            }
        }

        const fs = defaultFontSizeFor(role, explicit_fs);
        const lh = fs * leading;
        var max_w: ?f32 = null;
        if (override_max_w) |ow| {
            max_w = if (explicit_max_w) |ew| @min(ow, ew) else ow;
        } else if (explicit_max_w) |ew| {
            max_w = ew;
        } else if (cached_dyn_w) |dw| {
            max_w = dw;
        } else if ((wrap_mode != .none or text_align != .left or overflow == .ellipsis) and hn.rect.size.width > 0) {
            max_w = hn.rect.size.width;
        }

        const alignment: ?renderer_mod.text_system.Align = if (max_w != null) switch (text_align) {
            .left => null,
            .center => .center,
            .right => .right,
            .start => if (tree.isRtlAt(mount)) .right else null,
            .end => if (tree.isRtlAt(mount)) null else .right,
        } else null;

        const wrap: renderer_mod.text_system.Wrap = switch (wrap_mode) {
            .none => .none,
            .word => .word,
            .glyph => .glyph,
        };

        return .{
            .text = txt,
            .alignment = alignment,
            .max_lines = max_lines,
            .overflow = overflow,
            .weight = weight,
            .style = if (italic) .italic else .normal,
            .letter_spacing = letter_spacing,
            .font_size = fs,
            .line_height = lh,
            .max_width = max_w,
            .wrap = wrap,
            .family = fam_override orelse (if (role == .mono) "monospace" else default_family),
        };
    }

    /// Dynamic parent-constrained measurement for wrapping labels invoked from
    /// `ZafiBridge`'s `compute_layout_with_measure` callback.
    fn scaleText(self: *const LabelCache, cfg: *renderer_mod.text_system.LabelConfig) void {
        if (self.text_scale == 1) return;
        cfg.font_size *= self.text_scale;
        cfg.line_height *= self.text_scale;
    }

    pub fn measureLabel(
        self: *LabelCache,
        text_engine: *renderer_mod.TextEngine,
        tree: *const ui.tree.MountTree,
        mount: ui.ids.MountId,
        default_family: ?[]const u8,
        known_w: ?f32,
    ) core.geometry.Size {
        var tmp_buf: [64]u8 = undefined;
        const txt = readMountText(tree, mount, &tmp_buf) orelse return core.geometry.Size.zero;
        const constrained_w: ?f32 = if (known_w) |w| (if (w > 0 and std.math.isFinite(w)) w else null) else null;
        var cfg = labelConfigForMount(tree, mount, txt, default_family, constrained_w, null);
        self.scaleText(&cfg);
        self.applyRich(tree, mount, &cfg) catch return core.geometry.Size.zero;
        const gop = self.entries.getOrPut(self.allocator, mount) catch return core.geometry.Size.zero;
        if (!gop.found_existing) {
            gop.value_ptr.* = .{
                .label = self.acquireLabelFor(cfg) catch {
                    _ = self.entries.remove(mount);
                    return core.geometry.Size.zero;
                },
                .dynamic_max_width = cfg.max_width,
            };
        }
        const reshaped = gop.value_ptr.label.update(text_engine, cfg) catch return core.geometry.Size.zero;
        if (reshaped) self.text_reshapes += 1;
        gop.value_ptr.dynamic_max_width = cfg.max_width;
        return core.geometry.Size.init(
            @max(@ceil(gop.value_ptr.label.measured_width) + 2.0, 4.0),
            @max(@ceil(gop.value_ptr.label.measured_height), 16.0),
        );
    }

    /// The size of a label with no width to keep to. The label itself stays as
    /// it is shaped, for the width it has on screen.
    pub fn naturalSize(
        self: *LabelCache,
        text_engine: *renderer_mod.TextEngine,
        tree: *const ui.tree.MountTree,
        mount: ui.ids.MountId,
        default_family: ?[]const u8,
    ) core.geometry.Size {
        const entry = self.entries.getPtr(mount) orelse return core.geometry.Size.zero;
        const limit: ?f32 = if (tree.propOf(mount, .max_width)) |p| switch (p.length) {
            .px, .dp => |v| if (v > 0) v else null,
            else => null,
        } else null;
        const known = if (entry.label.natural) |n| std.meta.eql(n.limit, limit) else false;
        if (!known) {
            var tmp_buf: [64]u8 = undefined;
            const txt = readMountText(tree, mount, &tmp_buf) orelse return core.geometry.Size.zero;
            var cfg = labelConfigForMount(tree, mount, txt, default_family, limit, limit);
            cfg.max_width = limit;
            cfg.alignment = null;
            self.scaleText(&cfg);
            self.applyRich(tree, mount, &cfg) catch return core.geometry.Size.zero;
            var spare = self.acquireLabelFor(cfg) catch return core.geometry.Size.zero;
            defer self.retire(spare);
            const reshaped = spare.update(text_engine, cfg) catch return core.geometry.Size.zero;
            if (reshaped) self.text_reshapes += 1;
            entry.label.natural = .{ .width = spare.measured_width, .height = spare.measured_height, .limit = limit };
        }
        const n = entry.label.natural.?;
        return core.geometry.Size.init(@max(@ceil(n.width) + 2.0, 4.0), @max(@ceil(n.height), 16.0));
    }

    /// Shape one-line text that ends in "…" or is aligned for the width the
    /// layout that just ran gave it: before that only a guess was known.
    pub fn fitLines(self: *LabelCache, text_engine: *renderer_mod.TextEngine, tree: *const ui.tree.MountTree, default_family: ?[]const u8, layout_runs: u64) !void {
        if (self.fitted_layout == layout_runs and self.fitted_reshapes == self.text_reshapes) return;
        var it = self.entries.iterator();
        while (it.next()) |kv| {
            const mount = kv.key_ptr.*;
            const hn = tree.resolveConst(mount) orelse continue;
            if (!hn.isVisible() or hn.rect.size.width <= 0) continue;
            if (hn.kindId() != .label and hn.kindId() != .heading) continue;
            if (tree.propOf(mount, .text_wrap)) |w| if (w.text_wrap_val != .none) continue;
            const cut = if (tree.propOf(mount, .text_overflow)) |o| o.text_overflow_val == .ellipsis else false;
            const aligned = if (tree.propOf(mount, .text_align)) |al| al.text_align_val != .left else false;
            if (!cut and !aligned) continue;
            var tmp_buf: [64]u8 = undefined;
            const txt = readMountText(tree, mount, &tmp_buf) orelse continue;
            var cfg = labelConfigForMount(tree, mount, txt, default_family, hn.rect.size.width, null);
            self.scaleText(&cfg);
            try self.applyRich(tree, mount, &cfg);
            if (cfg.spans.len > 0 and kv.value_ptr.label.max_width == cfg.max_width) continue;
            if (try kv.value_ptr.label.update(text_engine, cfg)) self.text_reshapes += 1;
        }
        self.fitted_layout = layout_runs;
        self.fitted_reshapes = self.text_reshapes;
    }

    /// Walk live visible mounts and shape any new/changed text, numbers,
    /// controls, or editable inputs using persistent scratch buffers (zero
    /// steady-state allocations when unchanged).
    pub fn sync(
        self: *LabelCache,
        text_engine: *renderer_mod.TextEngine,
        tree: *ui.tree.MountTree,
        fields: *editing_mod.FieldRegistry,
        family: ?[]const u8,
    ) !void {
        self.pruneDead(tree);
        fields.pruneDead(tree);

        // O(1) clean-frame fast path: when neither tree topology nor any text or
        // visibility dirty bit changed since last sync, only refresh live inputs.
        if (self.last_sync_version == tree.version and
            !tree.dirty_summary.contains(.text) and
            !tree.dirty_summary.contains(.visibility))
        {
            var fit = fields.entries.keyIterator();
            while (fit.next()) |kp| {
                const mid = kp.*;
                const hn = tree.resolveConst(mid) orelse continue;
                if (!hn.isVisible()) continue;
                var explicit_fs: ?f32 = null;
                if (tree.getPropsConst(mid)) |np| {
                    for (np.items.items) |prop| {
                        if (prop.tag == .font_size) explicit_fs = prop.value.f32_val;
                    }
                }
                const fs = defaultFontSizeFor(.body, explicit_fs);
                const inner_w = @max(hn.rect.size.width - editing.sidePadding(tree, mid) * 2, 16.0);
                if (try fields.shapeField(text_engine, tree, mid, family, fs, inner_w)) {
                    self.text_reshapes += 1;
                }
            }
            return;
        }

        self.stack.clearRetainingCapacity();
        try self.stack.append(self.allocator, tree.root_id);
        while (self.stack.pop()) |mid| {
            const hn = tree.resolveConst(mid) orelse continue;
            if (!hn.isVisible()) continue;

            const kind = hn.kindId();
            if (kind == .input) {
                var explicit_fs: ?f32 = null;
                if (tree.getPropsConst(mid)) |np| {
                    for (np.items.items) |prop| {
                        if (prop.tag == .font_size) explicit_fs = prop.value.f32_val;
                    }
                }
                const fs = defaultFontSizeFor(.body, explicit_fs);
                const inner_w = @max(hn.rect.size.width - editing.sidePadding(tree, mid) * 2, 16.0);
                if (try fields.shapeField(text_engine, tree, mid, family, fs, inner_w)) {
                    self.text_reshapes += 1;
                }
            } else if (isTextCarryingKind(kind)) {
                var tmp_buf: [64]u8 = undefined;
                if (readMountText(tree, mid, &tmp_buf)) |txt| {
                    const existing_dyn = if (self.entries.get(mid)) |cl| cl.dynamic_max_width else null;
                    var cfg = labelConfigForMount(tree, mid, txt, family, null, existing_dyn);
                    self.scaleText(&cfg);
                    try self.applyRich(tree, mid, &cfg);
                    const gop = try self.entries.getOrPut(self.allocator, mid);
                    if (!gop.found_existing) {
                        // OOM-safe: remove map entry immediately if ShapedLabel acquisition fails
                        // so no undefined CachedLabel is ever retained.
                        gop.value_ptr.* = .{
                            .label = self.acquireLabelFor(cfg) catch |err| {
                                _ = self.entries.remove(mid);
                                return err;
                            },
                            .dynamic_max_width = existing_dyn,
                        };
                    }
                    const reshaped = try gop.value_ptr.label.update(text_engine, cfg);
                    if (reshaped) self.text_reshapes += 1;
                }
            }

            var child = hn.first_child;
            while (child != ui.hot_node.none_slot) {
                const cn = tree.hot.items[child];
                try self.stack.append(self.allocator, ui.ids.MountId.init(child, cn.generation));
                child = cn.next_sibling;
            }
        }
        self.last_sync_version = tree.version;
    }
};

/// Paint a multi-line field: selection per visual line, the text scrolled
/// by the field, the input-method underline per line, and the caret.
fn emitTextArea(
    ec: *const EmitContext,
    snap: *scene.snapshot.SceneSnapshot,
    hn: *const ui.hot_node.HotNode,
    entry: *const editing_mod.FieldEntry,
    palette: anytype,
    is_focused: bool,
    tx: scene.ids.TransformId,
    clip_id: scene.ids.ClipId,
    eff_id: scene.ids.EffectId,
    mount: scene.ids.MountId,
) !void {
    const inner_rect = scene.geometry.Rect.init(
        entry.pad_x,
        entry.pad_y,
        @max(0.0, hn.rect.size.width - entry.pad_x * 2.0),
        @max(0.0, hn.rect.size.height - entry.pad_y * 2.0),
    );
    const text_clip = try snap.clips.add(clip_id, tx, .rect, .{ .rect = inner_rect });
    const ox = entry.pad_x - entry.scroll_x;
    const oy = entry.pad_y - entry.scroll_y;
    const has_content = entry.display_buf.items.len > 0;
    const visible: [2]f32 = .{ entry.scroll_y, entry.scroll_y + inner_rect.size.height };
    var rects: std.ArrayList(ui.text_area.Rect) = .empty;
    defer rects.deinit(ec.frame_arena);
    if (has_content and entry.field.hasSelection()) {
        const sel = entry.field.selectionRange();
        try entry.layout.visibleSelectionRects(ec.frame_arena, entry.displayOffsetFor(sel.start), entry.displayOffsetFor(sel.end), visible, &rects);
        for (rects.items) |r| {
            try snap.paint.emitSolidRect(tx, text_clip, eff_id, .init(ox + r.x, oy + r.y, r.width, r.height), encodeForTarget(palette.selection_bg, ec.target_is_srgb), mount);
        }
    }
    if (entry.shaped) |sh| {
        const txt_col = if (!hn.isEnabled()) palette.text_disabled else if (has_content) palette.text_primary else palette.parts.placeholder orelse palette.text_muted;
        _ = try sh.emitLines(ec.text, snap, tx, text_clip, eff_id, ox, oy, encodeForTarget(txt_col, ec.target_is_srgb), mount, ec.frame_num, visible);
    }
    if (entry.field.composing and entry.display_preedit_end > entry.display_preedit_start) {
        rects.clearRetainingCapacity();
        try entry.layout.selectionRects(ec.frame_arena, entry.display_preedit_start, entry.display_preedit_end, &rects);
        for (rects.items) |r| {
            const u = scene.geometry.Rect.init(ox + r.x, oy + r.y + r.height - 2.0, @max(4.0, r.width), 2.0);
            try snap.paint.emitSolidRect(tx, text_clip, eff_id, u, encodeForTarget(palette.preedit_underline, ec.target_is_srgb), mount);
        }
    }
    if (is_focused and hn.isEnabled() and entry.caret_visible) {
        const box = entry.caretBox(hn.rect.size.height);
        try snap.paint.emitSolidRect(tx, text_clip, eff_id, .init(box.x, box.y, palette.parts.caret_width, box.height), encodeForTarget(palette.caret_col, ec.target_is_srgb), mount);
    }
}
const motion_host_mod = @import("motion_host.zig");
const image_cache_mod = @import("image_cache.zig");
const canvas_host_mod = @import("canvas_host.zig");

pub const EmitContext = struct {
    tree: *const ui.tree.MountTree,
    input: *const ui.input_router.InputRouter,
    focus: *const ui.focus.FocusManager,
    scroll: *input_mod.ScrollController,
    motions: *const @import("../motion/root.zig").engine.MotionEngine,
    labels: *LabelCache,
    fields: *const editing_mod.FieldRegistry,
    text: *renderer_mod.TextEngine,
    themes: *const ui.style_tokens.ThemeRegistry,
    canvases: *const std.AutoHashMapUnmanaged(ui.ids.MountId, ui.descriptor.StagedCanvas),
    frame_arena: std.mem.Allocator,
    portal_mounts: *std.ArrayList(ui.ids.MountId),
    keyboard_focus_visible: bool,
    frame_num: u64,
    target_is_srgb: bool,
    virtual_row_offsets: ?*const std.AutoHashMapUnmanaged(ui.ids.MountId, f32) = null,
    looks: *Looks,
    now_ns: i64 = 0,
    reduce_motion: bool = false,
    /// Draw glass as a solid surface.
    reduce_transparency: bool = false,
    /// The selection in a selectable label, painted behind its text.
    label_selection: ?*const @import("text_select.zig").Selection = null,
    /// Motion options and `Ui` animations; null draws every value as given.
    motion: ?*motion_host_mod.MotionHost = null,
    /// How scroll bars look under the pointer and over time; null draws them thin.
    bars: ?*input_host_mod.InputHost = null,
    /// Decoded `View.image` sources and which one each image node shows.
    /// Without them image nodes draw only textures the app registered.
    images: ?*image_cache_mod.ImageCache = null,
    /// Canvases' recorded lists, text runs and pictures. Without it canvases
    /// are not painted.
    canvas_host: ?*canvas_host_mod.CanvasHost = null,
    image_bindings: ?*const std.AutoHashMapUnmanaged(ui.ids.MountId, u64) = null,
};

/// Opacity, scale and ring of each interaction state, in the order of the
/// state props. Below 0 is left alone.
const StateEffects = struct {
    any: bool = false,
    values: [5][4]f32 = @splat(@splat(-1)),
    rings: [5]LinearPremul = @splat(LinearPremul.transparent),

    const Ring = struct { width: f32, offset: f32, color: LinearPremul };

    /// The ring of the last state in `order` that is on and has one.
    fn ring(self: *const StateEffects, on: [5]bool, order: [5]usize) ?Ring {
        var found: ?Ring = null;
        if (!self.any) return found;
        for (order) |s| if (on[s] and self.values[s][2] >= 0) {
            found = .{ .width = self.values[s][2], .offset = @max(self.values[s][3], 0), .color = self.rings[s] };
        };
        return found;
    }
};

/// Colours on their way to a new interaction state, and nodes on their way in.
pub const Looks = struct {
    allocator: std.mem.Allocator,
    map: std.AutoHashMapUnmanaged(ui.ids.MountId, Look) = .empty,
    /// Something is still moving, so the next frame must be drawn too.
    moving: bool = false,

    const Look = struct {
        from: [3]LinearPremul = @splat(.transparent),
        /// Null before its colours were ever drawn.
        to: ?[3]LinearPremul = null,
        since: i64 = 0,
        shown_at: i64 = 0,
        frame: u64 = 0,
        /// Opacity and scale on their way to a new state.
        effect_from: [2]f32 = .{ 1, 1 },
        effect_to: ?[2]f32 = null,
        effect_since: i64 = 0,

        /// Where opacity and scale are now, on the way to `want`.
        fn follow(self: *Look, want: [2]f32, now: i64, dur_ms: f32, ease: ui.motion_spec.Ease, moving: *bool) [2]f32 {
            const to = self.effect_to orelse {
                self.effect_to = want;
                return want;
            };
            const t = if (self.effect_since == 0) 1 else eased(self.effect_since, now, dur_ms, ease);
            const shown: [2]f32 = .{
                self.effect_from[0] + (to[0] - self.effect_from[0]) * t,
                self.effect_from[1] + (to[1] - self.effect_from[1]) * t,
            };
            if (!std.meta.eql(want, to)) {
                self.effect_from = shown;
                self.effect_to = want;
                self.effect_since = now;
                moving.* = true;
            } else if (t < 1) moving.* = true;
            return shown;
        }
    };

    pub fn deinit(self: *Looks) void {
        self.map.deinit(self.allocator);
    }

    /// Forget nodes that were not drawn in the last frame.
    pub fn prune(self: *Looks, frame: u64) void {
        var removed = false;
        var it = self.map.iterator();
        while (it.next()) |e| if (e.value_ptr.frame != frame) {
            const gone = e.key_ptr.*;
            _ = self.map.remove(gone);
            removed = true;
            it = self.map.iterator();
        };
        if (removed) core.table.tidy(&self.map);
    }

    fn get(self: *Looks, mount: ui.ids.MountId, now: i64, frame: u64) !struct { look: *Look } {
        const e = try self.map.getOrPut(self.allocator, mount);
        if (!e.found_existing) e.value_ptr.* = .{ .shown_at = now };
        e.value_ptr.frame = frame;
        return .{ .look = e.value_ptr };
    }

    fn eased(since: i64, now: i64, dur_ms: f32, ease: ui.motion_spec.Ease) f32 {
        const t = @as(f32, @floatFromInt(@max(0, now - since))) / (dur_ms * std.time.ns_per_ms);
        return ui.motion_spec.easeEval(ease, std.math.clamp(t, 0, 1));
    }
};

fn mix(a: LinearPremul, b: LinearPremul, t: f32) LinearPremul {
    return .{ .r = a.r + (b.r - a.r) * t, .g = a.g + (b.g - a.g) * t, .b = a.b + (b.b - a.b) * t, .a = a.a + (b.a - a.a) * t };
}

/// How far through `link`'s range `hn` is in the scroll area around it.
/// Null outside one.
fn scrollProgress(ec: *const EmitContext, hn: *const ui.hot_node.HotNode, link: ui.motion_spec.ScrollLink) ?f32 {
    const x = link.horizontal;
    var pos = if (x) hn.rect.origin.x else hn.rect.origin.y;
    var slot = hn.parent;
    while (slot != ui.hot_node.none_slot) {
        const pn = &ec.tree.hot.items[slot];
        if (input_mod.ScrollController.isScrollableKind(pn.kindId())) {
            const m = ui.ids.MountId.init(slot, pn.generation);
            const max = if (x) ec.scroll.maxScrollXFor(ec.tree, ec.motions, m) else ec.scroll.maxScrollForCached(ec.tree, ec.motions, m);
            const off = std.math.clamp(if (x) ec.scroll.getOffsetX(m) else ec.scroll.getOffset(m), 0, max);
            const len = if (x) hn.rect.size.width else hn.rect.size.height;
            return link.progress(pos, len, if (x) pn.rect.size.width else pn.rect.size.height, off);
        }
        pos += if (x) pn.rect.origin.x else pn.rect.origin.y;
        slot = pn.parent;
    }
    return null;
}

fn focusWithin(ec: *const EmitContext, mount: ui.ids.MountId) bool {
    var cur = ec.focus.current();
    while (ec.tree.resolveConst(cur)) |n| {
        if (cur.eql(mount)) return true;
        if ((n.flags & ui.hot_node.HotNode.flag_portal) != 0 or n.parent == ui.hot_node.none_slot) return false;
        cur = ui.ids.MountId.init(n.parent, ec.tree.hot.items[n.parent].generation);
    }
    return false;
}

fn zIndexOf(tree: *const ui.tree.MountTree, mount: ui.ids.MountId) i32 {
    const np = tree.getPropsConst(mount) orelse return 0;
    for (np.items.items) |prop| {
        if (prop.tag == .z_index and prop.value == .int_val) {
            return @intCast(std.math.clamp(prop.value.int_val, std.math.minInt(i32), std.math.maxInt(i32)));
        }
    }
    return 0;
}

fn hasTransformOrShadowProp(tree: *const ui.tree.MountTree, mount: ui.ids.MountId) bool {
    const np = tree.getPropsConst(mount) orelse return false;
    for (np.items.items) |prop| {
        switch (prop.tag) {
            .translate_x, .translate_y, .scale, .rotation, .shadow_radius => return true,
            else => {},
        }
    }
    return false;
}

/// The colours in effect around `mount`: those of the nearest theme above it.
pub fn paletteFor(ec: *const EmitContext, mount: ui.ids.MountId) ThemePalette {
    var slot = mount.slot;
    while (slot != ui.hot_node.none_slot and slot < ec.tree.hot.items.len) {
        const n = ec.tree.hot.items[slot];
        if (ec.tree.getPropsConst(ui.ids.MountId.init(slot, n.generation))) |np| {
            if (np.theme_id.isValid()) if (ec.themes.get(np.theme_id)) |th| return ThemePalette.fromTheme(th);
        }
        slot = n.parent;
    }
    const window = ec.themes.get(ui.style_tokens.default_theme) orelse return .dark();
    return .fromTheme(window);
}

pub fn emitTree(
    ec: *const EmitContext,
    snap: *scene.snapshot.SceneSnapshot,
    mount: ui.ids.MountId,
    parent_t: scene.ids.TransformId,
    parent_c: scene.ids.ClipId,
    parent_e: scene.ids.EffectId,
    in_portal_pass: bool,
) !void {
    const palette = paletteFor(ec, mount);
    return emitTreeWithTheme(ec, snap, mount, parent_t, parent_c, parent_e, in_portal_pass, &palette);
}

fn isDirectional(g: ui.widget.Glyph) bool {
    return switch (g) {
        .chevron_left, .chevron_right, .arrow_left, .arrow_right => true,
        else => false,
    };
}

/// The glyph pointing the other way across.
pub fn mirrored(g: ui.widget.Glyph) ui.widget.Glyph {
    return switch (g) {
        .chevron_left => .chevron_right,
        .chevron_right => .chevron_left,
        .arrow_left => .arrow_right,
        .arrow_right => .arrow_left,
        else => g,
    };
}

/// Draw a glyph as round-ended strokes. A slanted stroke is one rounded bar
/// in its own rotated frame; the renderer draws it with its real corners.
pub fn emitGlyph(
    snap: *scene.snapshot.SceneSnapshot,
    g: ui.widget.Glyph,
    /// Which stroke of a spinner is brightest.
    turn: f32,
    tx: scene.ids.TransformId,
    clip: scene.ids.ClipId,
    eff: scene.ids.EffectId,
    box: scene.geometry.Rect,
    col: LinearPremul,
    mount: ui.ids.MountId,
) !void {
    const s = box.size.width;
    if (s <= 0) return;
    const dots = g == .more or g == .dot or g == .info or g == .warning;
    const w = @max(1.25, s * @as(f32, if (dots) 0.14 else 0.1));
    const round = scene.geometry.CornerRadii.uniform(w * 0.5);
    for (ui.widget.glyphStrokes(g), 0..) |st, i| {
        const c = if (g != .spinner) col else col.scaleAlpha(1 - 0.11 * @mod(turn - @as(f32, @floatFromInt(i)) + 8, 8));
        const x0 = box.origin.x + st.x0 * s;
        const y0 = box.origin.y + st.y0 * s;
        const x1 = box.origin.x + st.x1 * s;
        const y1 = box.origin.y + st.y1 * s;
        const dx = x1 - x0;
        const dy = y1 - y0;
        if (@abs(dx) < 0.01 or @abs(dy) < 0.01) {
            const r = scene.geometry.Rect.init(@min(x0, x1) - w * 0.5, @min(y0, y1) - w * 0.5, @abs(dx) + w, @abs(dy) + w);
            try snap.paint.emitRoundedRect(tx, clip, eff, .{ .rect = r, .radii = round }, c, mount);
            continue;
        }
        const len = @sqrt(dx * dx + dy * dy);
        const ang = std.math.atan2(@as(f64, dy), @as(f64, dx));
        const stx = try snap.transforms.add(tx, scene.geometry.Mat4.translation(x0, y0, 0).mul(scene.geometry.Mat4.rotationZ(ang)));
        const r = scene.geometry.Rect.init(-w * 0.5, -w * 0.5, len + w, w);
        try snap.paint.emitRoundedRect(stx, clip, eff, .{ .rect = r, .radii = round }, c, mount);
    }
}

/// Draw a progress ring as dots along a circle: a faint full ring, and the
/// part done from the top clockwise. A `value` below 0 draws a quarter arc
/// that `turn` (0 to 1) carries round.
pub fn emitRing(
    snap: *scene.snapshot.SceneSnapshot,
    value: f32,
    turn: f32,
    tx: scene.ids.TransformId,
    clip: scene.ids.ClipId,
    eff: scene.ids.EffectId,
    box: scene.geometry.Rect,
    col: LinearPremul,
    mount: ui.ids.MountId,
) !void {
    const s = box.size.width;
    if (s <= 0) return;
    const w = @max(2, s * 0.11);
    const r = (s - w) * 0.5;
    const cx = box.origin.x + s * 0.5;
    const cy = box.origin.y + s * 0.5;
    const round = scene.geometry.CornerRadii.uniform(w * 0.5);
    // Close enough that the dots read as one smooth stroke.
    const steps: usize = @max(24, @as(usize, @intFromFloat(@ceil(2 * std.math.pi * r / (w * 0.3)))));
    const from: f32 = if (value < 0) turn else 0;
    const to: f32 = if (value < 0) turn + 0.25 else value;
    for (0..steps) |i| {
        const t = @as(f32, @floatFromInt(i)) / @as(f32, @floatFromInt(steps));
        const lit = (t >= from and t <= to) or (t + 1 >= from and t + 1 <= to);
        const a = (t - 0.25) * 2 * std.math.pi;
        const dot = scene.geometry.Rect.init(cx + @cos(a) * r - w * 0.5, cy + @sin(a) * r - w * 0.5, w, w);
        try snap.paint.emitRoundedRect(tx, clip, eff, .{ .rect = dot, .radii = round }, if (lit) col else col.scaleAlpha(0.18), mount);
    }
}

const ShadowPaint = struct {
    tx: scene.ids.TransformId,
    clip: scene.ids.ClipId,
    eff: scene.ids.EffectId,
    box: scene.geometry.Rect,
    radii: scene.geometry.CornerRadii,
    continuous: bool,
    color: LinearPremul,
    /// `(dx, dy, blur, spread)` in logical pixels.
    geom: [4]f32,
    inset: bool,
    mount: ui.ids.MountId,
};

/// One shadow of `ContainerOptions.shadows`. Outside, the box is moved and
/// grown by `spread`; inside, moved and shrunk, so the edge it falls from
/// matches what CSS draws for the same numbers.
fn emitShadow(ec: *const EmitContext, snap: *scene.snapshot.SceneSnapshot, sp: ShadowPaint) !void {
    if (sp.color.a <= 0) return;
    const dx = sp.geom[0];
    const dy = sp.geom[1];
    const blur = @max(sp.geom[2], 0);
    const spread = if (sp.inset) -sp.geom[3] else sp.geom[3];
    const b = sp.box;
    const w = @max(b.size.width + spread * 2, 0);
    const h = @max(b.size.height + spread * 2, 0);
    const shape = scene.geometry.Rect.init(b.origin.x + dx - spread, b.origin.y + dy - spread, w, h);
    const grow = struct {
        fn r(v: f32, by: f32) f32 {
            return if (v > 0) @max(v + by, 0) else 0;
        }
    }.r;
    const radii: scene.geometry.CornerRadii = .{ .tl = grow(sp.radii.tl, spread), .tr = grow(sp.radii.tr, spread), .br = grow(sp.radii.br, spread), .bl = grow(sp.radii.bl, spread) };
    // CSS blur radius is twice the Gaussian's sigma. A sharp shadow still
    // needs a little blur to be antialiased.
    const sigma: f64 = @max(blur * 0.5, 0.5);
    try snap.paint.emit(.{
        .kind = .shadow,
        .transform = sp.tx,
        .clip = sp.clip,
        .effect = sp.eff,
        .local_bounds = shape,
        .ink_bounds = if (sp.inset) scene.geometry.InkBounds.fromRect(b) else scene.geometry.InkBounds.fromRect(shape).expand(scene.geometry.InkBounds.blurHaloPx(sigma, snap.scale_factor)),
        .radii = radii,
        .continuous = sp.continuous,
        .shadow_inset = sp.inset,
        .shadow_step = true,
        .color = encodeForTarget(sp.color, ec.target_is_srgb),
        .blur_sigma = sigma,
        .mount = sp.mount,
    });
}

const ImagePaint = struct {
    mount: ui.ids.MountId,
    tx: scene.ids.TransformId,
    clip: scene.ids.ClipId,
    eff: scene.ids.EffectId,
    box: scene.geometry.Rect,
    radii: scene.geometry.CornerRadii,
    continuous: bool,
    /// A texture of the app's own; 0 when the picture comes from the cache.
    texture_id: u32,
    fit: ui.props.ImageFit,
    alignment: [2]f32,
    show_error: bool,
    nearest: bool,
    source_uv: scene.geometry.Rect,
    tint: LinearPremul,
    placeholder: LinearPremul,
    mark: LinearPremul,
};

/// The cached picture `key` for a node that shows the part `uv` of it in
/// `dest`: an SVG is drawn for exactly the screen pixels it covers.
pub fn pictureTexture(ec: *const EmitContext, snap: *const scene.snapshot.SceneSnapshot, key: u64, dest: scene.geometry.Rect, uv: scene.geometry.Rect) u32 {
    const scale: f32 = @floatCast(snap.scale_factor);
    return ec.images.?.textureFor(key, dest.size.width / uv.size.width * scale, dest.size.height / uv.size.height * scale);
}

/// Draw an image node: the cached picture fitted into its box, or the
/// placeholder while it loads, with a warning mark if it failed.
fn emitImage(ec: *const EmitContext, snap: *scene.snapshot.SceneSnapshot, ip: ImagePaint) !void {
    var texture = ip.texture_id;
    var size: ?core.geometry.Size = null;
    var cached: ?u64 = null;
    var failed = false;
    if (ec.image_bindings) |bindings| if (bindings.get(ip.mount)) |key| {
        texture = 0;
        if (ec.images.?.get(key)) |e| switch (e.state) {
            .ready => {
                texture = e.texture_id;
                cached = key;
                size = .init(@floatFromInt(e.width), @floatFromInt(e.height));
            },
            .loading => {},
            .failed => failed = true,
        };
    };
    if (texture == 0) {
        if (ip.placeholder.a > 0) {
            try snap.paint.emitRoundedRect(ip.tx, ip.clip, ip.eff, .{ .rect = ip.box, .radii = ip.radii, .continuous_corners = ip.continuous }, encodeForTarget(ip.placeholder, ec.target_is_srgb), ip.mount);
        }
        if (failed and ip.show_error) {
            const side = @min(20.0, @min(ip.box.size.width, ip.box.size.height) * 0.5);
            const mark = scene.geometry.Rect.init(ip.box.origin.x + (ip.box.size.width - side) * 0.5, ip.box.origin.y + (ip.box.size.height - side) * 0.5, side, side);
            try emitGlyph(snap, .warning, 0, ip.tx, ip.clip, ip.eff, mark, encodeForTarget(ip.mark, ec.target_is_srgb), ip.mount);
        }
        return;
    }
    // A texture of the app's own has no known size; it fills the box.
    const placed = if (size) |sz|
        ui.image_source.place(ip.fit, ip.box, sz, ip.alignment, ip.source_uv) orelse return
    else
        ui.image_source.Placement{ .dest = ip.box, .uv = ip.source_uv };
    if (cached) |key| texture = pictureTexture(ec, snap, key, placed.dest, placed.uv);
    try snap.paint.emit(.{
        .kind = .image,
        .transform = ip.tx,
        .clip = ip.clip,
        .effect = ip.eff,
        .local_bounds = placed.dest,
        .ink_bounds = scene.geometry.InkBounds.fromRect(placed.dest),
        .radii = ip.radii,
        .continuous = ip.continuous,
        .color = encodeForTarget(ip.tint, ec.target_is_srgb),
        .texture_id = texture,
        .sample_mode = if (ip.nearest) .nearest else .linear,
        .source_uv = placed.uv,
        .mount = ip.mount,
    });
}

fn emitTreeWithTheme(
    ec: *const EmitContext,
    snap: *scene.snapshot.SceneSnapshot,
    mount: ui.ids.MountId,
    parent_t: scene.ids.TransformId,
    parent_c: scene.ids.ClipId,
    parent_e: scene.ids.EffectId,
    in_portal_pass: bool,
    parent_palette: *const ThemePalette,
) !void {
    const hn = ec.tree.resolveConst(mount) orelse return;
    if (!hn.isVisible()) return;

    // Defer portals to the frontmost unclipped root pass so popovers/dialogs
    // always escape `.scroll` and rounded `.panel` clips and hit-test first!
    if (!in_portal_pass and (hn.flags & ui.hot_node.HotNode.flag_portal) != 0) {
        try ec.portal_mounts.append(snap.allocator, mount);
        return;
    }

    // The parent's, copied only when this node changes it.
    var palette: *const ThemePalette = parent_palette;
    var own_palette: ThemePalette = undefined;
    if (ec.tree.getPropsConst(mount)) |np| {
        if (np.theme_id.isValid()) {
            if (ec.themes.get(np.theme_id)) |th| {
                own_palette = ThemePalette.fromTheme(th);
                palette = &own_palette;
            }
        }
    }

    var local_x = hn.rect.origin.x;
    var local_y = hn.rect.origin.y;
    if (ec.virtual_row_offsets) |vro| {
        if (vro.get(mount)) |vy| local_y = vy;
    }
    const tx = try snap.transforms.add(parent_t, scene.geometry.Mat4.translation(local_x, local_y, 0));
    var clip_id = parent_c;
    var eff_id = parent_e;

    var bg_col = LinearPremul.transparent;
    var fg_col = palette.text_primary;
    var has_explicit_fg = false;
    var border_col = LinearPremul.transparent;
    var border_w: f32 = 0;
    var radius: f32 = 0;
    var explicit_radii: ?scene.geometry.CornerRadii = null;
    var clip_mode: ui.props.ClipMode = .none;
    var clip_radius: f32 = 0;
    var opacity: f32 = 1.0;
    var shadow_sigma: f64 = 0;
    var backdrop_blur: f64 = 0;
    var glass_tint: ?LinearPremul = null;
    var content_blur: f64 = 0;
    var variant: ui.props.ButtonVariant = .primary;
    var badge_variant: ui.props.BadgeVariant = .neutral;
    var pointer_transparent = false;
    var prop_tx: f32 = 0;
    var prop_ty: f32 = 0;
    var prop_scale: f32 = 1.0;
    var prop_rot: f32 = 0.0;
    var image_id: u32 = 0;
    var image_fit: ui.props.ImageFit = .fill;
    var image_align: [4]f32 = .{ 0.5, 0.5, 1, 0 };
    var image_placeholder: ?LinearPremul = null;
    var source_uv = scene.geometry.Rect.init(0, 0, 1, 1);
    var grad_kind: ui.props.GradientKind = .linear;
    var grad_start = LinearPremul.transparent;
    var grad_end = LinearPremul.transparent;
    var grad_extra_a: ?LinearPremul = null;
    var grad_extra_b: ?LinearPremul = null;
    var grad_axis: [4]f32 = .{ 0.0, 0.0, 1.0, 0.0 };
    var grad_stop_cols: [8]LinearPremul = @splat(LinearPremul.transparent);
    var grad_stop_pos: [8]f32 = @splat(0);
    var grad_stop_count: u32 = 0;
    var shadow_cols: [4]LinearPremul = @splat(LinearPremul.transparent);
    var shadow_geoms: [4][4]f32 = @splat(@splat(0));
    var shadow_flags: u32 = 0;
    var continuous = false;
    var tilt_x: f32 = 0;
    var tilt_y: f32 = 0;
    var persp: f32 = 800;
    var material_id: ?u32 = null;
    var slider_val: f32 = 0.0;
    var slider_min: f32 = 0.0;
    var slider_max: f32 = 1.0;
    var progress_val: f32 = 0.0;
    var track_col_override: ?LinearPremul = null;
    var slider_look: ui.props.SliderLook = .{};
    var indeterminate = false;
    var glyph: ?ui.widget.Glyph = null;
    var ring: ?f32 = null;
    // Background, foreground and border the app asked for, per state.
    var own: [3]?LinearPremul = @splat(null);
    var by_state: [5][3]?LinearPremul = @splat(@splat(null));
    var has_states = false;
    var transition_ms: f32 = 0;
    var transition_ease: ui.motion_spec.Ease = .out_cubic;
    var enter_from: ?[4]f32 = null;
    var enter_ms: f32 = 0;
    var enter_delay_ms: f32 = 0;
    var enter_ease: motion_spec.Ease = .out_cubic;
    var enter_frames: [motion_spec.Pose.max]?[4]f32 = @splat(null);
    var link_a: ?[4]f32 = null;
    var link_b: [4]f32 = @splat(0);
    var own_border_w: ?f32 = null;
    var has_motion = false;
    var css_states = false;
    var effects: StateEffects = .{};

    if (ec.tree.getPropsConst(mount)) |np| {
        for (np.items.items) |prop| {
            switch (prop.tag) {
                .background_color => {
                    bg_col = palette.color(prop.value);
                    own[0] = bg_col;
                },
                .foreground_color => {
                    fg_col = palette.color(prop.value);
                    own[1] = fg_col;
                    has_explicit_fg = true;
                },
                .border_color => {
                    border_col = palette.color(prop.value);
                    own[2] = border_col;
                },
                .slider_shape => slider_look.setShape(prop.value),
                .slider_thumb => slider_look.setThumb(prop.value),
                .track_color => track_col_override = palette.color(prop.value),
                .border_width => {
                    border_w = prop.value.f32_val;
                    own_border_w = border_w;
                },
                .corner_radius => radius = prop.value.f32_val,
                .corner_radii => {
                    const r = prop.value.radii;
                    explicit_radii = .{ .tl = r.tl, .tr = r.tr, .br = r.br, .bl = r.bl };
                },
                .opacity => opacity = prop.value.f32_val,
                .translate_x => prop_tx = prop.value.f32_val,
                .translate_y => prop_ty = prop.value.f32_val,
                .scale => prop_scale = prop.value.f32_val,
                .rotation => prop_rot = prop.value.f32_val,
                .clip_mode => clip_mode = prop.value.clip_val,
                .clip_radius => clip_radius = prop.value.f32_val,
                .shadow_radius => shadow_sigma = prop.value.f32_val,
                .backdrop_blur => backdrop_blur = prop.value.f32_val,
                .glass_tint => glass_tint = palette.color(prop.value),
                .content_blur => content_blur = prop.value.f32_val,
                .button_variant => variant = prop.value.variant_val,
                .badge_variant => badge_variant = prop.value.badge_variant_val,
                .pointer_transparent => pointer_transparent = prop.value.bool_val,
                .image_id => image_id = prop.value.u32_val,
                .image_fit => image_fit = prop.value.image_fit_val,
                .image_align => image_align = prop.value.f32x4,
                .image_placeholder => image_placeholder = palette.color(prop.value),
                .source_uv => source_uv = prop.value.rect,
                .gradient_kind => grad_kind = prop.value.gradient_kind_val,
                .gradient_start_color => grad_start = palette.color(prop.value),
                .gradient_end_color => grad_end = palette.color(prop.value),
                .gradient_extra_a => grad_extra_a = palette.color(prop.value),
                .gradient_extra_b => grad_extra_b = palette.color(prop.value),
                .gradient_axis => grad_axis = prop.value.f32x4,
                .gradient_stop_0, .gradient_stop_1, .gradient_stop_2, .gradient_stop_3, .gradient_stop_4, .gradient_stop_5, .gradient_stop_6, .gradient_stop_7 => {
                    grad_stop_cols[@backingInt(prop.tag) - @backingInt(ui.props.PropTag.gradient_stop_0)] = palette.color(prop.value);
                },
                .gradient_stop_pos_a => grad_stop_pos[0..4].* = prop.value.f32x4,
                .gradient_stop_pos_b => grad_stop_pos[4..8].* = prop.value.f32x4,
                .gradient_stop_count => grad_stop_count = @min(prop.value.u32_val, 8),
                .shadow_color_0, .shadow_color_1, .shadow_color_2, .shadow_color_3 => {
                    shadow_cols[@backingInt(prop.tag) - @backingInt(ui.props.PropTag.shadow_color_0)] = palette.color(prop.value);
                },
                .shadow_geom_0, .shadow_geom_1, .shadow_geom_2, .shadow_geom_3 => {
                    shadow_geoms[@backingInt(prop.tag) - @backingInt(ui.props.PropTag.shadow_geom_0)] = prop.value.f32x4;
                },
                .shadow_flags => shadow_flags = prop.value.u32_val,
                .continuous_corners => continuous = prop.value.bool_val,
                .rotation_x => tilt_x = prop.value.f32_val,
                .rotation_y => tilt_y = prop.value.f32_val,
                .perspective => persp = prop.value.f32_val,
                .material_id => material_id = prop.value.u32_val,
                .slider_value => slider_val = prop.value.f32_val,
                .slider_min => slider_min = prop.value.f32_val,
                .slider_max => slider_max = prop.value.f32_val,
                .progress_value => progress_val = prop.value.f32_val,
                .indeterminate => indeterminate = prop.value.bool_val,
                .glyph => glyph = prop.value.glyph_val,
                .ring_value => ring = prop.value.f32_val,
                // Read by the runtime, not painted.
                .roving, .initial_focus, .highlighted, .drop_zone, .window_chrome, .multi_select => {},
                .transition => transition_ms = prop.value.f32_val,
                .transition_ease => transition_ease = @fromBackingInt(@intCast(prop.value.u32_val)),
                .state_rules => css_states = true,
                .hover_effect, .pressed_effect, .focused_effect, .selected_effect, .disabled_effect => {
                    effects.any = true;
                    effects.values[@backingInt(prop.tag) - @backingInt(ui.props.PropTag.hover_effect)] = prop.value.f32x4;
                },
                .hover_ring, .pressed_ring, .focused_ring, .selected_ring, .disabled_ring => {
                    effects.rings[@backingInt(prop.tag) - @backingInt(ui.props.PropTag.hover_ring)] = palette.color(prop.value);
                },
                .enter_from => enter_from = prop.value.f32x4,
                .enter_ms => enter_ms = prop.value.f32_val,
                .enter_delay => enter_delay_ms = prop.value.f32_val,
                .enter_ease => enter_ease = motion_spec.easeFrom(@floatFromInt(prop.value.u32_val)),
                .enter_frame_0, .enter_frame_1, .enter_frame_2, .enter_frame_3 => enter_frames[@backingInt(prop.tag) - @backingInt(ui.props.PropTag.enter_frame_0)] = prop.value.f32x4,
                .scroll_link_a => link_a = prop.value.f32x4,
                .scroll_link_b => link_b = prop.value.f32x4,
                .canvas_measure => {},
                .sticky => {
                    const by = sticky_mod.shift(ec.tree, ec.scroll, ec.motions, mount);
                    prop_tx += by.x;
                    prop_ty += by.y;
                },
                .grid_place, .direction, .scrollbars, .smooth_wheel, .input_flags, .key_filter, .typing_caret, .typing_how, .set_position, .adaptive_breaks, .adaptive_how => {},
                else => {
                    if (@backingInt(prop.tag) >= @backingInt(ui.props.PropTag.animate)) has_motion = true;
                    const first = @backingInt(ui.props.PropTag.hover_background);
                    const at = @backingInt(prop.tag);
                    if (at >= first and at < first + 15) {
                        by_state[(at - first) / 3][(at - first) % 3] = palette.color(prop.value);
                        has_states = true;
                    }
                },
            }
        }
    }

    const is_hovered = ec.input.hovered.eql(mount);
    const is_pressed = ec.input.captured.eql(mount) and is_hovered;
    const is_focused = ec.focus.current().eql(mount);
    const is_selected = (hn.flags & ui.hot_node.HotNode.flag_selected) != 0;
    const is_checked = (hn.flags & ui.hot_node.HotNode.flag_checked) != 0;
    // Hover, pressed, focused, selected, disabled: as the state props.
    const state_on = [5]bool{
        hn.isEnabled() and is_hovered,
        hn.isEnabled() and is_pressed,
        hn.isEnabled() and if (css_states)
            is_focused and ec.keyboard_focus_visible
        else
            (is_focused or (hn.first_child != ui.hot_node.none_slot and focusWithin(ec, mount))),
        is_selected and (css_states or hn.isEnabled()),
        !hn.isEnabled(),
    };
    const state_order: [5]usize = if (css_states) .{ 0, 3, 1, 2, 4 } else .{ 3, 2, 0, 1, 4 };
    if (effects.any) {
        for (state_order) |s| if (state_on[s]) {
            const v = effects.values[s];
            if (v[0] >= 0) opacity = v[0];
            if (v[1] >= 0) prop_scale = v[1];
        };
        if (transition_ms > 0 and !ec.reduce_motion) {
            const l = try ec.looks.get(mount, ec.now_ns, ec.frame_num);
            const shown = l.look.follow(.{ opacity, prop_scale }, ec.now_ns, transition_ms, transition_ease, &ec.looks.moving);
            opacity = shown[0];
            prop_scale = shown[1];
        }
    }

    // What picking goes by while the node fades in; null for `opacity`.
    var pick_opacity: ?f32 = null;
    if (enter_from) |from| if (enter_ms > 0 and !ec.reduce_motion) {
        const l = try ec.looks.get(mount, ec.now_ns, ec.frame_num);
        const delay_ns: i64 = @intFromFloat(@max(enter_delay_ms, 0) * std.time.ns_per_ms);
        const u = @as(f32, @floatFromInt(@max(0, ec.now_ns - l.look.shown_at - delay_ns))) / (enter_ms * std.time.ns_per_ms);
        if (u < 1) {
            ec.looks.moving = true;
            // Something appearing takes input from its first frame, however
            // faint it still is.
            pick_opacity = opacity;
            var frames: [motion_spec.Pose.max]motion_spec.Pose = undefined;
            const n = motion_spec.decodeFrames(&enter_frames, &frames);
            const at = motion_spec.poseAt(from, .{ 1, 0, 0, 1 }, frames[0..n], enter_ease, u);
            opacity *= at[0];
            prop_tx += at[1];
            prop_ty += at[2];
            prop_scale *= at[3];
        }
    };

    if (link_a) |a| {
        const link = motion_spec.decodeScrollLink(a, link_b);
        if (!(link.decorative and ec.reduce_motion)) if (scrollProgress(ec, hn, link)) |p| {
            const v = link.valueAt(p);
            switch (link.channel) {
                .opacity => opacity *= v,
                .translate_x => prop_tx += v,
                .translate_y => prop_ty += v,
                .scale => prop_scale *= v,
                .rotation => prop_rot += v,
            }
        };
    }

    var mo: motion_host_mod.NodeMotion = .{};
    if (ec.motion) |mh| if (has_motion or mh.hasOverrides()) {
        mo = try mh.nodeBegin(ec.tree, snap, mount, hn, parent_t, local_x, local_y, &opacity, &prop_tx, &prop_ty, &prop_scale, &prop_rot);
    };

    const tilted = tilt_x != 0 or tilt_y != 0;
    if (prop_tx != 0 or prop_ty != 0 or prop_scale != 1.0 or prop_rot != 0.0 or tilted or mo.moved()) {
        local_x += prop_tx + mo.dx;
        local_y += prop_ty + mo.dy;
        // A layout glide or a flight scales from the top-left corner, the
        // node's own scale and rotation from its centre.
        var m = scene.geometry.Mat4.translation(local_x, local_y, 0);
        if (mo.sx != 1 or mo.sy != 1) m = m.mul(scene.geometry.Mat4.scaling(mo.sx, mo.sy, 1.0));
        if (prop_scale != 1.0 or prop_rot != 0.0 or tilted) {
            const pcx: f64 = @as(f64, hn.rect.size.width) * 0.5;
            const pcy: f64 = @as(f64, hn.rect.size.height) * 0.5;
            m = m.mul(scene.geometry.Mat4.translation(pcx, pcy, 0));
            // Tilt about the centre, seen from `persp` in front of it; the
            // renderer and picking both go through the resulting homography.
            if (tilted) {
                m = m.mul(scene.geometry.Mat4.perspective(@max(persp, 1)));
                if (tilt_x != 0) m = m.mul(scene.geometry.Mat4.rotationX(tilt_x));
                if (tilt_y != 0) m = m.mul(scene.geometry.Mat4.rotationY(tilt_y));
            }
            if (prop_rot != 0.0) m = m.mul(scene.geometry.Mat4.rotationZ(prop_rot));
            if (prop_scale != 1.0) m = m.mul(scene.geometry.Mat4.scaling(prop_scale, prop_scale, 1.0));
            m = m.mul(scene.geometry.Mat4.translation(-pcx, -pcy, 0));
        }
        try snap.transforms.setLocal(tx, m);
    }

    const kind = hn.kindId();

    if (kind == .button or kind == .option_row) {
        if (!hn.isEnabled() and variant == .bare) {
            fg_col = palette.text_disabled;
        } else if (!hn.isEnabled()) {
            bg_col = palette.disabled_bg;
            border_col = palette.disabled_border;
            border_w = 1.0;
            fg_col = palette.text_disabled;
        } else if (is_selected) {
            bg_col = palette.selected_bg;
            border_col = palette.selected_border;
            border_w = 1.0;
            fg_col = palette.text_primary;
        } else {
            switch (variant) {
                .primary => {
                    bg_col = if (is_pressed) palette.primary_press else if (is_hovered) palette.primary_hover else palette.primary_bg;
                    fg_col = palette.on_accent;
                },
                .secondary => {
                    bg_col = if (is_pressed) palette.secondary_press else if (is_hovered) palette.secondary_hover else palette.secondary_bg;
                    fg_col = palette.text_primary;
                },
                .quiet => {
                    bg_col = if (is_pressed) palette.quiet_press else if (is_hovered) palette.quiet_hover else palette.quiet_bg;
                    border_col = palette.quiet_border;
                    border_w = 1.0;
                    fg_col = palette.text_primary;
                },
                .destructive => {
                    bg_col = if (is_pressed) palette.destructive_press else if (is_hovered) palette.destructive_hover else palette.destructive_bg;
                    fg_col = palette.on_accent;
                },
                .bare => {
                    bg_col = if (is_pressed) palette.quiet_press else if (is_hovered) palette.quiet_hover else LinearPremul.transparent;
                    fg_col = palette.text_primary;
                },
            }
        }
        if (radius == 0 and explicit_radii == null) radius = palette.default_radius;
    } else if (kind == .input) {
        bg_col = if (hn.isEnabled()) palette.input_bg else palette.disabled_bg;
        border_col = if (!hn.isEnabled()) palette.disabled_border else if (is_focused) palette.input_focus_border else palette.input_border;
        border_w = if (is_focused) 1.5 else 1.0;
        fg_col = if (hn.isEnabled()) palette.text_primary else palette.text_disabled;
        if (radius == 0 and explicit_radii == null) radius = palette.default_radius;
    } else if (kind == .tab) {
        if (!hn.isEnabled()) {
            fg_col = palette.text_disabled;
        } else {
            if (is_hovered and !is_selected) bg_col = palette.surface_raised.scaleAlpha(0.5);
            fg_col = if (is_selected) palette.text_primary else palette.text_muted;
        }
        if (radius == 0 and explicit_radii == null) radius = 6.0;
    } else if (kind == .badge) {
        switch (badge_variant) {
            .neutral => {
                bg_col = palette.surface_raised;
                fg_col = palette.text_primary;
            },
            .accent => {
                bg_col = palette.primary_bg;
                fg_col = palette.on_accent;
            },
            .success => {
                bg_col = palette.success;
                fg_col = palette.on_accent;
            },
            .warning => {
                bg_col = palette.warning;
                fg_col = palette.on_accent;
            },
            .destructive => {
                bg_col = palette.destructive_bg;
                fg_col = palette.on_accent;
            },
        }
        if (radius == 0 and explicit_radii == null) radius = 10.0;
    } else if (kind == .divider) {
        if (bg_col.a <= 0) bg_col = palette.subtle_border;
    } else if (kind == .checkbox or kind == .toggle_switch or kind == .radio) {
        if (!hn.isEnabled()) fg_col = palette.text_disabled;
    }

    if (kind == .button or kind == .option_row or kind == .input or kind == .tab) {
        if (hn.isEnabled()) {
            if (own[0]) |c| if (!is_selected) {
                bg_col = c;
                // A custom fill still answers the pointer.
                if (kind != .input and by_state[0][0] == null and is_hovered) bg_col = mix(c, palette.text_primary, if (is_pressed) 0.2 else 0.1);
            };
            if (own[1]) |c| fg_col = c;
            if (own[2]) |c| border_col = c;
        }
        if (own_border_w) |w| border_w = w;
    }
    var sets_fg = own[1] != null;
    if (has_states) {
        // Selection and focus are states of rest, the pointer goes on top.
        for (state_order) |s| if (state_on[s]) {
            if (by_state[s][0]) |c| bg_col = c;
            if (by_state[s][1]) |c| {
                fg_col = c;
                sets_fg = true;
            }
            if (by_state[s][2]) |c| {
                border_col = c;
                if (border_w == 0) border_w = 1;
            }
        };
    }
    if (transition_ms > 0 and !ec.reduce_motion) {
        const l = try ec.looks.get(mount, ec.now_ns, ec.frame_num);
        const want = [3]LinearPremul{ bg_col, fg_col, border_col };
        if (l.look.to) |to| {
            const t = Looks.eased(l.look.since, ec.now_ns, transition_ms, transition_ease);
            var shown: [3]LinearPremul = undefined;
            for (&shown, l.look.from, to) |*out, a, b| out.* = mix(a, b, t);
            if (!std.meta.eql(want, to)) {
                l.look.from = shown;
                l.look.to = want;
                l.look.since = ec.now_ns;
                ec.looks.moving = true;
            } else if (t < 1) ec.looks.moving = true;
            bg_col, fg_col, border_col = shown;
        } else {
            l.look.from = want;
            l.look.to = want;
        }
    }
    if (ec.motion) |mh| if (has_motion or mh.hasOverrides()) {
        var cols = [3]LinearPremul{ bg_col, fg_col, border_col };
        try mh.nodeColors(mount, &mo, &cols);
        bg_col, fg_col, border_col = cols;
    };

    const radii = explicit_radii orelse scene.geometry.CornerRadii.uniform(radius);
    const local_rect = scene.geometry.Rect.init(0, 0, hn.rect.size.width, hn.rect.size.height);
    const is_scroll = kind == .scroll or kind == .virtual_list;
    const is_virtual = kind == .virtual_list;
    if (clip_mode != .none or is_scroll) {
        const eff_radii = if (clip_radius > 0) scene.geometry.CornerRadii.uniform(clip_radius) else radii;
        const ckind: scene.clip_tree.ClipKind = if (clip_mode == .rounded or (clip_mode != .none and !eff_radii.isZero())) .rounded_rect else .rect;
        clip_id = try snap.clips.add(parent_c, tx, ckind, .{
            .rect = local_rect,
            .radii = if (ckind == .rounded_rect) eff_radii else .zero,
            .continuous_corners = continuous and ckind == .rounded_rect,
        });
    }
    var child_tx = tx;
    var scroll_max: f32 = 0;
    var scroll_y: f32 = 0;
    var scroll_max_x: f32 = 0;
    var scroll_x: f32 = 0;
    if (is_scroll) {
        scroll_max = ec.scroll.maxScrollForCached(ec.tree, ec.motions, mount);
        scroll_y = std.math.clamp(ec.scroll.getOffset(mount), 0.0, scroll_max);
        if (!is_virtual) {
            scroll_max_x = ec.scroll.maxScrollXFor(ec.tree, ec.motions, mount);
            scroll_x = std.math.clamp(ec.scroll.getOffsetX(mount), 0.0, scroll_max_x);
            const over = if (ec.motion) |mh| mh.overscroll(mount) else [2]f32{ 0, 0 };
            if (scroll_x != 0 or scroll_y != 0 or over[0] != 0 or over[1] != 0) {
                child_tx = try snap.transforms.add(tx, scene.geometry.Mat4.translation(-scroll_x - over[0], -scroll_y - over[1], 0));
            }
        }
    }

    const has_group = opacity < 0.9999 or content_blur > 0.0;
    if (has_group) {
        if (content_blur > 0.0) {
            eff_id = try snap.effects.add(eff_id, .{ .content_blur = content_blur });
        } else {
            eff_id = try snap.effects.add(eff_id, .{ .opacity = opacity });
            snap.effects.nodes.items[eff_id.slot].pick_opacity = pick_opacity;
        }
        try snap.paint.emit(.{
            .kind = .group_push,
            .transform = tx,
            .clip = clip_id,
            .effect = eff_id,
            .local_bounds = scene.geometry.Rect.zero,
            .ink_bounds = .{ .rect = scene.geometry.Rect.zero },
            .group_opacity = opacity,
            .mount = mount,
        });
    }

    const layer_id = try snap.addLayer(.{
        .id = scene.ids.SceneNodeId.init(0, mount.generation),
        .mount = mount,
        .transform_id = tx,
        .clip_id = clip_id,
        .effect_id = eff_id,
        .x = local_x,
        .y = local_y,
        .width = hn.rect.size.width,
        .height = hn.rect.size.height,
        .opacity = opacity,
        .pick_opacity = pick_opacity,
        .pointer_transparent = pointer_transparent,
    });

    const shadow_count = @min(shadow_flags & 0xF, 4);
    for (0..shadow_count) |i| {
        if (shadow_flags & (@as(u32, 1) << @intCast(4 + i)) != 0) continue;
        try emitShadow(ec, snap, .{ .tx = tx, .clip = clip_id, .eff = eff_id, .box = local_rect, .radii = radii, .continuous = continuous, .color = shadow_cols[i], .geom = shadow_geoms[i], .inset = false, .mount = mount });
    }
    if (shadow_sigma > 0) {
        try snap.paint.emit(.{
            .kind = .shadow,
            .continuous = continuous,
            .transform = tx,
            .clip = clip_id,
            .effect = eff_id,
            .local_bounds = local_rect,
            .ink_bounds = scene.geometry.InkBounds.fromRect(local_rect).expand(scene.geometry.InkBounds.blurHaloPx(shadow_sigma, snap.scale_factor)),
            .radii = radii,
            .color = .{ .r = 0, .g = 0, .b = 0, .a = palette.shadow_alpha },
            .blur_sigma = shadow_sigma,
            .mount = mount,
        });
    }
    // Solid surfaces were asked for: what glass stands on, opaque.
    if (ec.reduce_transparency and backdrop_blur > 0) {
        backdrop_blur = 0;
        const st = (if (bg_col.a > 0.01) bg_col else if (glass_tint) |gt| gt else palette.surface).toStraight();
        bg_col = LinearPremul.fromLinearStraight(st[0], st[1], st[2], 1);
    }
    if (backdrop_blur > 0) {
        const blur_eff = if (glass_tint) |gt|
            try snap.effects.add(eff_id, .{ .glass = .{
                .blur_sigma_logical = backdrop_blur,
                .tint = encodeForTarget(gt, ec.target_is_srgb),
            } })
        else
            try snap.effects.add(eff_id, .{ .backdrop_blur = backdrop_blur });
        try snap.paint.emit(.{
            .kind = .backdrop_blur,
            .transform = tx,
            .clip = clip_id,
            .effect = blur_eff,
            .local_bounds = local_rect,
            .ink_bounds = scene.geometry.InkBounds.fromRect(local_rect).expand(scene.geometry.InkBounds.blurHaloPx(backdrop_blur, snap.scale_factor)),
            .radii = radii,
            .blur_sigma = backdrop_blur,
            .mount = mount,
        });
    }
    if (bg_col.a > 0) {
        const out_bg = encodeForTarget(bg_col, ec.target_is_srgb);
        if (!radii.isZero()) {
            try snap.paint.emitRoundedRect(tx, clip_id, eff_id, .{
                .rect = local_rect,
                .radii = radii,
                .continuous_corners = continuous,
            }, out_bg, mount);
        } else {
            try snap.paint.emitSolidRect(tx, clip_id, eff_id, local_rect, out_bg, mount);
        }
    }
    // A gradient lies over the plain background, as in CSS.
    if (kind == .gradient or grad_stop_count > 0) {
        // Stops the app listed, or the two (start, end) colours of `gradient`.
        var stops_buf: [8]scene.gradient.Stop = undefined;
        const n: usize = if (grad_stop_count > 0) grad_stop_count else 2;
        if (grad_stop_count > 0) {
            var last: f32 = 0;
            for (0..n) |i| {
                // Positions never go back, so the shader sees a valid ramp.
                last = std.math.clamp(@max(grad_stop_pos[i], last), 0, 1);
                stops_buf[i] = .{ .position = last, .color = encodeForTarget(grad_stop_cols[i], ec.target_is_srgb) };
            }
        } else {
            stops_buf[0] = .{ .position = 0, .color = encodeForTarget(grad_start, ec.target_is_srgb) };
            stops_buf[1] = .{ .position = 1, .color = encodeForTarget(grad_end, ec.target_is_srgb) };
        }
        const stops = try ec.frame_arena.dupe(scene.gradient.Stop, stops_buf[0..n]);
        const grad_fill: scene.paint_record.GradientFill = switch (grad_kind) {
            .linear => .{ .linear = .{
                .start = .{ grad_axis[0], grad_axis[1] },
                .end = .{ grad_axis[2], grad_axis[3] },
                .stops = stops,
            } },
            .radial => .{ .radial = .{
                .center = .{ grad_axis[0], grad_axis[1] },
                .radius = @max(grad_axis[2], 1e-3),
                .stops = stops,
            } },
            .conic => .{ .conic = .{
                .center = .{ grad_axis[0], grad_axis[1] },
                .start_angle = grad_axis[2],
                .stops = stops,
            } },
            .mesh => .{ .mesh = .{
                stops[0].color,
                stops[@min(1, n - 1)].color,
                encodeForTarget(grad_extra_a orelse grad_end, ec.target_is_srgb),
                encodeForTarget(grad_extra_b orelse grad_start, ec.target_is_srgb),
            } },
        };
        try snap.paint.emit(.{
            .kind = .gradient,
            .transform = tx,
            .clip = clip_id,
            .effect = eff_id,
            .local_bounds = local_rect,
            .ink_bounds = scene.geometry.InkBounds.fromRect(local_rect).expand(1.0),
            .radii = radii,
            .continuous = continuous,
            .color = LinearPremul.white_opaque,
            .gradient = grad_fill,
            .mount = mount,
        });
    }
    // A material draws over the background and gradient, under the content.
    // The renderer asks the runtime for its shader, uniforms and textures.
    if (material_id != null) {
        try snap.paint.emit(.{
            .kind = .material,
            .transform = tx,
            .clip = clip_id,
            .effect = eff_id,
            .local_bounds = local_rect,
            .ink_bounds = scene.geometry.InkBounds.fromRect(local_rect),
            .radii = radii,
            .continuous = continuous,
            .color = encodeForTarget(if (has_explicit_fg) fg_col else LinearPremul.white_opaque, ec.target_is_srgb),
            .mount = mount,
        });
    }
    // Inset shadows sit on the background and under the content, inside a
    // clip of the box itself.
    if (shadow_flags >> 4 != 0) {
        const box_clip = try snap.clips.add(clip_id, tx, if (radii.isZero()) .rect else .rounded_rect, .{ .rect = local_rect, .radii = radii, .continuous_corners = continuous });
        for (0..shadow_count) |i| {
            if (shadow_flags & (@as(u32, 1) << @intCast(4 + i)) == 0) continue;
            try emitShadow(ec, snap, .{ .tx = tx, .clip = box_clip, .eff = eff_id, .box = local_rect, .radii = radii, .continuous = continuous, .color = shadow_cols[i], .geom = shadow_geoms[i], .inset = true, .mount = mount });
        }
    }
    if (mo.props.particles) if (ec.motion) |mh| try mh.paintParticles(ec, snap, mount, tx, clip_id, eff_id, local_rect);
    if (kind == .image or (kind == .icon and image_id != 0)) {
        try emitImage(ec, snap, .{
            .mount = mount,
            .tx = tx,
            .clip = clip_id,
            .eff = eff_id,
            .box = local_rect,
            .radii = radii,
            .continuous = continuous,
            .texture_id = image_id,
            .fit = image_fit,
            .alignment = .{ image_align[0], image_align[1] },
            .show_error = image_align[2] > 0.5,
            .nearest = image_align[3] > 0.5,
            .source_uv = source_uv,
            .tint = if (has_explicit_fg) fg_col else LinearPremul.white_opaque,
            .placeholder = image_placeholder orelse palette.surface_raised,
            .mark = palette.text_muted,
        });
    }
    if (kind == .canvas) {
        if (ec.canvases.get(mount)) |sc| try canvas_host_mod.emitCanvas(ec, snap, .{
            .mount = mount,
            .tx = tx,
            .clip = clip_id,
            .eff = eff_id,
            .box = local_rect,
            .radii = radii,
            .layer = layer_id,
            .staged = sc,
        });
    }

    // Standard interactive controls vector chrome.
    if (kind == .checkbox) {
        const box_y = @max(0.0, (hn.rect.size.height - 18.0) * 0.5);
        const box_rect = scene.geometry.Rect.init(0, box_y, 18.0, 18.0);
        const active_box = is_checked or indeterminate;
        const fill = if (!hn.isEnabled())
            palette.disabled_bg
        else if (active_box)
            palette.parts.check_on orelse (if (is_pressed) palette.primary_press else if (is_hovered) palette.primary_hover else palette.primary_bg)
        else
            palette.input_bg;
        const bcol = if (!hn.isEnabled())
            palette.disabled_border
        else if (active_box)
            palette.parts.check_on orelse palette.primary_bg
        else if (is_hovered)
            palette.focus_ring
        else
            palette.parts.check_border orelse palette.subtle_border;
        try snap.paint.emitRoundedRect(tx, clip_id, eff_id, .{
            .rect = box_rect,
            .radii = scene.geometry.CornerRadii.uniform(4.0),
        }, encodeForTarget(fill, ec.target_is_srgb), mount);
        try snap.paint.emit(.{
            .kind = .border,
            .transform = tx,
            .clip = clip_id,
            .effect = eff_id,
            .local_bounds = box_rect,
            .ink_bounds = scene.geometry.InkBounds.fromRect(box_rect).expand(1.0),
            .radii = scene.geometry.CornerRadii.uniform(4.0),
            .border_width = 1.5,
            .color = encodeForTarget(bcol, ec.target_is_srgb),
            .mount = mount,
        });
        const mark_col = encodeForTarget(if (hn.isEnabled()) palette.parts.check_mark orelse palette.on_accent else palette.text_disabled, ec.target_is_srgb);
        if (indeterminate) {
            try snap.paint.emitRoundedRect(tx, clip_id, eff_id, .{
                .rect = scene.geometry.Rect.init(4.0, box_y + 7.75, 10.0, 2.5),
                .radii = scene.geometry.CornerRadii.uniform(1.25),
            }, mark_col, mount);
        } else if (is_checked) {
            const t1 = try snap.transforms.add(tx, scene.geometry.Mat4.translation(4.2, box_y + 9.2, 0).mul(scene.geometry.Mat4.rotationZ(0.785)));
            try snap.paint.emitSolidRect(t1, clip_id, eff_id, scene.geometry.Rect.init(0, -1.1, 4.8, 2.2), mark_col, mount);
            const t2 = try snap.transforms.add(tx, scene.geometry.Mat4.translation(7.3, box_y + 12.2, 0).mul(scene.geometry.Mat4.rotationZ(-0.785)));
            try snap.paint.emitSolidRect(t2, clip_id, eff_id, scene.geometry.Rect.init(0, -1.1, 8.4, 2.2), mark_col, mount);
        }
    } else if (kind == .toggle_switch) {
        const track_y = @max(0.0, (hn.rect.size.height - 22.0) * 0.5);
        const track_rect = scene.geometry.Rect.init(0, track_y, 38.0, 22.0);
        const track_fill = if (!hn.isEnabled())
            palette.disabled_bg
        else if (is_checked)
            palette.parts.switch_on orelse (if (is_pressed) palette.primary_press else if (is_hovered) palette.primary_hover else palette.primary_bg)
        else
            palette.parts.switch_track orelse (if (is_hovered) palette.subtle_border else palette.track_bg);
        try snap.paint.emitRoundedRect(tx, clip_id, eff_id, .{
            .rect = track_rect,
            .radii = scene.geometry.CornerRadii.uniform(11.0),
        }, encodeForTarget(track_fill, ec.target_is_srgb), mount);
        const thumb_x: f32 = if (is_checked) 19.0 else 3.0;
        const thumb_fill = if (hn.isEnabled()) palette.parts.switch_thumb orelse palette.on_accent else palette.text_disabled;
        try snap.paint.emitRoundedRect(tx, clip_id, eff_id, .{
            .rect = scene.geometry.Rect.init(thumb_x, track_y + 3.0, 16.0, 16.0),
            .radii = scene.geometry.CornerRadii.uniform(8.0),
        }, encodeForTarget(thumb_fill, ec.target_is_srgb), mount);
    } else if (kind == .radio) {
        const box_y = @max(0.0, (hn.rect.size.height - 18.0) * 0.5);
        const box_rect = scene.geometry.Rect.init(0, box_y, 18.0, 18.0);
        const bcol = if (!hn.isEnabled())
            palette.disabled_border
        else if (is_selected or is_checked)
            palette.parts.check_on orelse palette.primary_bg
        else if (is_hovered)
            palette.focus_ring
        else
            palette.parts.check_border orelse palette.subtle_border;
        try snap.paint.emitRoundedRect(tx, clip_id, eff_id, .{
            .rect = box_rect,
            .radii = scene.geometry.CornerRadii.uniform(9.0),
        }, encodeForTarget(if (hn.isEnabled()) palette.input_bg else palette.disabled_bg, ec.target_is_srgb), mount);
        try snap.paint.emit(.{
            .kind = .border,
            .transform = tx,
            .clip = clip_id,
            .effect = eff_id,
            .local_bounds = box_rect,
            .ink_bounds = scene.geometry.InkBounds.fromRect(box_rect).expand(1.0),
            .radii = scene.geometry.CornerRadii.uniform(9.0),
            .border_width = 1.5,
            .color = encodeForTarget(bcol, ec.target_is_srgb),
            .mount = mount,
        });
        if (is_selected or is_checked) {
            const dot_col = if (hn.isEnabled()) palette.parts.check_on orelse palette.primary_bg else palette.text_disabled;
            try snap.paint.emitRoundedRect(tx, clip_id, eff_id, .{
                .rect = scene.geometry.Rect.init(5.0, box_y + 5.0, 8.0, 8.0),
                .radii = scene.geometry.CornerRadii.uniform(4.0),
            }, encodeForTarget(dot_col, ec.target_is_srgb), mount);
        }
    } else if (kind == .slider) {
        const span = @max(slider_max - slider_min, 1e-6);
        const t = std.math.clamp((slider_val - slider_min) / span, 0.0, 1.0);
        const thumb = slider_look.thumb;
        const thick = slider_look.track;
        const track_radii = scene.geometry.CornerRadii.uniform(@min(slider_look.track_radius, thick * 0.5));
        const track_x: f32 = thumb * 0.5;
        const track_w: f32 = @max(hn.rect.size.width - thumb, 4.0);
        const track_y: f32 = (hn.rect.size.height - thick) * 0.5;
        const track_rect = scene.geometry.Rect.init(track_x, track_y, track_w, thick);
        try snap.paint.emitRoundedRect(tx, clip_id, eff_id, .{
            .rect = track_rect,
            .radii = track_radii,
        }, encodeForTarget(track_col_override orelse palette.parts.slider_track orelse palette.track_bg, ec.target_is_srgb), mount);
        const fill_w = track_w * t;
        if (fill_w > 0.5) {
            const fill_col = if (hn.isEnabled()) palette.parts.slider_fill orelse palette.primary_bg else palette.disabled_border;
            try snap.paint.emitRoundedRect(tx, clip_id, eff_id, .{
                .rect = scene.geometry.Rect.init(track_x, track_y, fill_w, thick),
                .radii = track_radii,
            }, encodeForTarget(fill_col, ec.target_is_srgb), mount);
        }
        const thumb_cx = track_x + fill_w;
        const thumb_cy = hn.rect.size.height * 0.5;
        const grown = thumb * (if (!hn.isEnabled())
            1
        else if (is_pressed)
            slider_look.active_scale
        else if (is_hovered)
            slider_look.hover_scale
        else
            1);
        const thumb_radii = scene.geometry.CornerRadii.uniform(@min(slider_look.thumb_radius, grown * 0.5));
        const thumb_rect = scene.geometry.Rect.init(thumb_cx - grown * 0.5, thumb_cy - grown * 0.5, grown, grown);
        try snap.paint.emitRoundedRect(tx, clip_id, eff_id, .{
            .rect = thumb_rect,
            .radii = thumb_radii,
        }, encodeForTarget(if (hn.isEnabled()) palette.parts.slider_thumb orelse palette.on_accent else palette.disabled_bg, ec.target_is_srgb), mount);
        const thumb_border = if (!hn.isEnabled())
            palette.disabled_border
        else if (palette.parts.slider_thumb_border) |border|
            border
        else if (is_pressed or is_hovered)
            palette.primary_hover
        else
            palette.primary_bg;
        try snap.paint.emit(.{
            .kind = .border,
            .transform = tx,
            .clip = clip_id,
            .effect = eff_id,
            .local_bounds = thumb_rect,
            .ink_bounds = scene.geometry.InkBounds.fromRect(thumb_rect).expand(1.0),
            .radii = thumb_radii,
            .border_width = slider_look.thumb_border,
            .color = encodeForTarget(thumb_border, ec.target_is_srgb),
            .mount = mount,
        });
    } else if (kind == .progress) {
        const t = std.math.clamp(progress_val, 0.0, 1.0);
        const pradii = if (radii.isZero()) scene.geometry.CornerRadii.uniform(hn.rect.size.height * 0.5) else radii;
        try snap.paint.emitRoundedRect(tx, clip_id, eff_id, .{
            .rect = local_rect,
            .radii = pradii,
        }, encodeForTarget(track_col_override orelse palette.parts.progress_track orelse palette.track_bg, ec.target_is_srgb), mount);
        const fill_w = hn.rect.size.width * t;
        if (fill_w > 0.5) {
            const bar_col = if (has_explicit_fg) fg_col else palette.parts.progress_fill orelse palette.primary_bg;
            try snap.paint.emitRoundedRect(tx, clip_id, eff_id, .{
                .rect = scene.geometry.Rect.init(0, 0, fill_w, hn.rect.size.height),
                .radii = pradii,
            }, encodeForTarget(bar_col, ec.target_is_srgb), mount);
        }
    } else if (kind == .tab and is_selected) {
        const bar_h: f32 = 2.5;
        const bar_rect = scene.geometry.Rect.init(4.0, @max(0.0, hn.rect.size.height - bar_h), @max(0.0, hn.rect.size.width - 8.0), bar_h);
        try snap.paint.emitRoundedRect(tx, clip_id, eff_id, .{
            .rect = bar_rect,
            .radii = scene.geometry.CornerRadii.uniform(1.25),
        }, encodeForTarget(palette.primary_bg, ec.target_is_srgb), mount);
    }

    if (border_w > 0 and border_col.a > 0) {
        try snap.paint.emit(.{
            .kind = .border,
            .transform = tx,
            .clip = clip_id,
            .effect = eff_id,
            .local_bounds = local_rect,
            .ink_bounds = scene.geometry.InkBounds.fromRect(local_rect).expand(1.0),
            .radii = radii,
            .continuous = continuous,
            .border_width = border_w,
            .color = encodeForTarget(border_col, ec.target_is_srgb),
            .mount = mount,
        });
    }
    const keyboard_focus = is_focused and hn.isEnabled() and ec.keyboard_focus_visible and kind != .input;
    const own_ring = effects.ring(state_on, state_order);
    if (keyboard_focus or own_ring != null) {
        // The library's own ring always marks keyboard focus, unless the app
        // gave the focused state another.
        const chosen = if (keyboard_focus and effects.values[2][2] < 0) null else own_ring;
        const ring_w: f32 = if (chosen) |r| r.width else 2.5;
        const ring_col = if (chosen) |r| r.color else palette.focus_ring;
        const out: f32 = if (chosen) |r| r.width + r.offset else ring_w + 0.5;
        const ring_rect = scene.geometry.Rect.init(-out, -out, hn.rect.size.width + out * 2, hn.rect.size.height + out * 2);
        try snap.paint.emit(.{
            .kind = .border,
            .transform = tx,
            .clip = parent_c,
            .effect = eff_id,
            .local_bounds = ring_rect,
            .ink_bounds = scene.geometry.InkBounds.fromRect(ring_rect).expand(1.0),
            .radii = .{
                .tl = radii.tl + out,
                .tr = radii.tr + out,
                .br = radii.br + out,
                .bl = radii.bl + out,
            },
            .border_width = ring_w,
            .color = encodeForTarget(ring_col, ec.target_is_srgb),
            .mount = mount,
        });
    }

    if (glyph) |g| {
        const side = if (kind == .button) @min(16.0, @min(hn.rect.size.width, hn.rect.size.height)) else @min(hn.rect.size.width, hn.rect.size.height);
        const col = if (kind == .icon and !has_explicit_fg and !hn.isEnabled()) palette.text_disabled else fg_col;
        if (g == .spinner and !ec.reduce_motion) ec.looks.moving = true;
        const turn: f32 = if (g == .spinner and !ec.reduce_motion) @floatFromInt(@mod(@divFloor(ec.now_ns, 90 * std.time.ns_per_ms), 8)) else 0;
        // Pointing glyphs point the other way where things run right to left.
        const shown = if (isDirectional(g) and ec.tree.isRtlAt(mount)) mirrored(g) else g;
        try emitGlyph(snap, shown, turn, tx, clip_id, eff_id, .init((hn.rect.size.width - side) * 0.5, (hn.rect.size.height - side) * 0.5, side, side), encodeForTarget(col, ec.target_is_srgb), mount);
    }

    if (ring) |value| {
        const side = @min(hn.rect.size.width, hn.rect.size.height);
        const spin = value < 0 and !ec.reduce_motion;
        if (spin) ec.looks.moving = true;
        const turn: f32 = if (spin) @as(f32, @floatFromInt(@mod(ec.now_ns, 1200 * std.time.ns_per_ms))) / (1200 * std.time.ns_per_ms) else 0;
        try emitRing(snap, value, turn, tx, clip_id, eff_id, .init((hn.rect.size.width - side) * 0.5, (hn.rect.size.height - side) * 0.5, side, side), encodeForTarget(fg_col, ec.target_is_srgb), mount);
    }

    if (kind == .input and ec.fields.getConst(mount) != null and ec.fields.getConst(mount).?.isMultiline()) {
        try emitTextArea(ec, snap, hn, ec.fields.getConst(mount).?, palette, is_focused, tx, clip_id, eff_id, mount);
    } else if (kind == .input) {
        if (ec.fields.getConst(mount)) |entry| {
            const inner_rect = scene.geometry.Rect.init(
                entry.pad_x,
                0,
                @max(0.0, hn.rect.size.width - entry.pad_x * 2.0),
                hn.rect.size.height,
            );
            const text_clip = try snap.clips.add(clip_id, tx, .rect, .{ .rect = inner_rect });
            if (entry.shaped) |sh| {
                const oy = @max(0.0, (hn.rect.size.height - sh.measured_height) * 0.5);
                const ox = entry.pad_x - entry.scroll_x;
                const has_content = entry.display_buf.items.len > 0;

                if (has_content and entry.field.hasSelection()) {
                    const sel = entry.field.selectionRange();
                    const sx0 = sh.caretXForByteOffset(entry.displayOffsetFor(sel.start));
                    const sx1 = sh.caretXForByteOffset(entry.displayOffsetFor(sel.end));
                    const sel_rect = scene.geometry.Rect.init(ox + sx0, oy + 2.0, @max(0.0, sx1 - sx0), @max(1.0, sh.measured_height - 4.0));
                    try snap.paint.emitSolidRect(tx, text_clip, eff_id, sel_rect, encodeForTarget(palette.selection_bg, ec.target_is_srgb), mount);
                }

                const txt_col = if (!hn.isEnabled())
                    palette.text_disabled
                else if (has_content)
                    palette.text_primary
                else
                    palette.parts.placeholder orelse palette.text_muted;
                _ = try sh.emitToSnapshot(ec.text, snap, tx, text_clip, eff_id, ox, oy, encodeForTarget(txt_col, ec.target_is_srgb), mount, ec.frame_num);

                // Distinct underline under active IME preedit span.
                if (entry.field.composing and entry.display_preedit_end > entry.display_preedit_start) {
                    const px0 = sh.caretXForByteOffset(entry.display_preedit_start);
                    const px1 = sh.caretXForByteOffset(entry.display_preedit_end);
                    const urect = scene.geometry.Rect.init(ox + px0, oy + sh.measured_height - 2.0, @max(4.0, px1 - px0), 2.0);
                    try snap.paint.emitSolidRect(tx, text_clip, eff_id, urect, encodeForTarget(palette.preedit_underline, ec.target_is_srgb), mount);
                }
            }
            if (is_focused and hn.isEnabled() and entry.caret_visible) {
                const box = entry.caretBox(hn.rect.size.height);
                const crect = scene.geometry.Rect.init(box.x, box.y, palette.parts.caret_width, box.height);
                try snap.paint.emitSolidRect(tx, text_clip, eff_id, crect, encodeForTarget(palette.caret_col, ec.target_is_srgb), mount);
            }
        }
    } else if (ec.labels.getPtr(mount)) |entry| {
        const ox: f32 = switch (kind) {
            .button, .tab, .badge => @max(0.0, (hn.rect.size.width - entry.label.measured_width) * 0.5),
            .option_row => 10.0,
            .checkbox, .radio => 26.0,
            .toggle_switch => 46.0,
            else => 0.0,
        };
        const oy: f32 = switch (kind) {
            .button, .option_row, .tab, .badge, .checkbox, .radio, .toggle_switch => @max(0.0, (hn.rect.size.height - entry.label.measured_height) * 0.5),
            else => 0.0,
        };
        if (ec.label_selection) |sel| if (sel.mount.eql(mount) and !sel.isEmpty()) {
            var rects: std.ArrayList(ui.text_area.Rect) = .empty;
            const r = sel.range();
            try sel.layout.selectionRects(ec.frame_arena, r.start, r.end, &rects);
            for (rects.items) |rr| try snap.paint.emitSolidRect(tx, clip_id, eff_id, .init(ox + rr.x, oy + rr.y, rr.width, rr.height), encodeForTarget(palette.selection_bg, ec.target_is_srgb), mount);
        };
        _ = try entry.label.emitToSnapshotCached(
            ec.text,
            snap,
            tx,
            clip_id,
            eff_id,
            ox,
            oy,
            encodeForTarget(fg_col, ec.target_is_srgb),
            mount,
            ec.frame_num,
        );
    }

    // Text and marks inside follow the container's own text colour, in
    // whatever state it is, unless they set one.
    if (sets_fg) switch (kind) {
        .row, .column, .panel, .scroll, .virtual_list, .overlay, .layer, .stack, .portal => if (!std.meta.eql(palette.text_primary, fg_col)) {
            if (palette != &own_palette) own_palette = palette.*;
            own_palette.text_primary = fg_col;
            palette = &own_palette;
        },
        else => {},
    };

    // Emit children in DOM order (zero-alloc fast path) or stable `z_index` order
    // when any direct child specifies a non-zero `z_index`.
    const can_scroll_cull = is_scroll and !is_virtual and
        ec.motions.tracks.items.len == 0 and ec.motions.settled_poses.count() == 0;
    const cull_top = scroll_y - 4.0;
    const cull_bottom = scroll_y + hn.rect.size.height + 4.0;
    const cull_left = scroll_x - 4.0;
    const cull_right = scroll_x + hn.rect.size.width + 4.0;

    var has_nonzero_z = false;
    var child_count: usize = 0;
    if (ec.tree.has_nonzero_z) {
        var scan = hn.first_child;
        while (scan != ui.hot_node.none_slot) {
            const cn = ec.tree.hot.items[scan];
            const cm = ui.ids.MountId.init(scan, cn.generation);
            if (!has_nonzero_z and zIndexOf(ec.tree, cm) != 0) has_nonzero_z = true;
            child_count += 1;
            scan = cn.next_sibling;
        }
    }
    if (!has_nonzero_z or child_count <= 1) {
        // Sticky children go last, so rows scrolling under them stay beneath.
        var stuck = false;
        var child = hn.first_child;
        while (child != ui.hot_node.none_slot) {
            const cn = ec.tree.hot.items[child];
            const cm = ui.ids.MountId.init(child, cn.generation);
            if (sticky_mod.isSticky(ec.tree, cm)) {
                stuck = true;
                child = cn.next_sibling;
                continue;
            }
            if (can_scroll_cull and cn.first_child == ui.hot_node.none_slot and
                (cn.flags & ui.hot_node.HotNode.flag_portal) == 0 and
                !hasTransformOrShadowProp(ec.tree, cm))
            {
                if (cn.rect.origin.y + cn.rect.size.height < cull_top or
                    cn.rect.origin.y > cull_bottom or
                    cn.rect.origin.x + cn.rect.size.width < cull_left or
                    cn.rect.origin.x > cull_right)
                {
                    child = cn.next_sibling;
                    continue;
                }
            }
            try emitTreeWithTheme(ec, snap, cm, child_tx, clip_id, eff_id, false, palette);
            child = cn.next_sibling;
        }
        if (stuck) {
            child = hn.first_child;
            while (child != ui.hot_node.none_slot) {
                const cn = ec.tree.hot.items[child];
                const cm = ui.ids.MountId.init(child, cn.generation);
                if (sticky_mod.isSticky(ec.tree, cm)) try emitTreeWithTheme(ec, snap, cm, child_tx, clip_id, eff_id, false, palette);
                child = cn.next_sibling;
            }
        }
    } else {
        const ZItem = struct { mount: ui.ids.MountId, z: i32 };
        var stack_buf: [64]ZItem = undefined;
        const items: []ZItem = if (child_count <= stack_buf.len)
            stack_buf[0..child_count]
        else
            try ec.frame_arena.alloc(ZItem, child_count);
        var idx: usize = 0;
        var scan = hn.first_child;
        while (scan != ui.hot_node.none_slot) : (idx += 1) {
            const cn = ec.tree.hot.items[scan];
            const cm = ui.ids.MountId.init(scan, cn.generation);
            items[idx] = .{ .mount = cm, .z = zIndexOf(ec.tree, cm) };
            scan = cn.next_sibling;
        }
        // Stable insertion sort preserves authored order for equal z_index.
        var i: usize = 1;
        while (i < items.len) : (i += 1) {
            const key_item = items[i];
            var j = i;
            while (j > 0 and items[j - 1].z > key_item.z) : (j -= 1) {
                items[j] = items[j - 1];
            }
            items[j] = key_item;
        }
        for (items) |it| {
            try emitTreeWithTheme(ec, snap, it.mount, child_tx, clip_id, eff_id, false, palette);
        }
    }

    if (ec.motion) |mh| try mh.paintLeavingUnder(snap, mount);

    if (is_scroll) {
        const mode = scrollbars.modeOf(ec.tree, mount);
        const look: scrollbars.Look = if (ec.bars) |b| b.barLook(mount, mode, scroll_x, scroll_y) else if (mode == .hidden) .{ .alpha = 0 } else .{};
        try scrollbars.paint(snap, tx, clip_id, eff_id, mount, hn.rect.size, scroll_max, scroll_y, if (is_virtual) 0 else scroll_max_x, scroll_x, look, encodeForTarget(palette.scrollbar_track, ec.target_is_srgb), encodeForTarget(palette.scrollbar_thumb, ec.target_is_srgb));
    }

    if (has_group) {
        try snap.paint.emit(.{
            .kind = .group_pop,
            .transform = tx,
            .clip = clip_id,
            .effect = eff_id,
            .local_bounds = scene.geometry.Rect.zero,
            .ink_bounds = .{ .rect = scene.geometry.Rect.zero },
            .group_opacity = opacity,
            .mount = mount,
        });
    }
    if (ec.motion) |mh| mh.nodeEnd(mount, &mo, snap.paint.ops.items.len);
}

test "theme colours follow the theme in effect, including custom tokens" {
    const Rgba = core.color.Rgba;
    var themes = ui.style_tokens.ThemeRegistry.init(std.testing.allocator);
    defer themes.deinit();
    const dark = try themes.publishDark();
    const light = try themes.publishLight();
    const brand: ui.ids.StyleTokenId = 200;
    const custom = try themes.publish(light, &.{.{ .id = brand, .value = .{ .color = Rgba.fromHex(0xff00aaff) } }});
    try std.testing.expect(dark.eql(ui.style_tokens.default_theme));

    const surface: ui.props.PropValue = .{ .token = @backingInt(ui.ThemeColor.surface) };
    for ([_]ui.ids.ThemeId{ dark, light, custom }) |id| {
        const theme = themes.get(id).?;
        const palette = ThemePalette.fromTheme(theme);
        const expected = theme.getColor(ui.style_tokens.builtin_tokens.surface).?;
        try std.testing.expectEqual(LinearPremul.fromSrgb(expected.r, expected.g, expected.b, expected.a), palette.color(surface));
    }
    const pink = LinearPremul.fromSrgb(1.0, 0.0, @as(f32, 0xaa) / 255.0, 1.0);
    try std.testing.expectEqual(pink, ThemePalette.fromTheme(themes.get(custom).?).color(.{ .token = brand }));
    try std.testing.expectEqual(LinearPremul.transparent, ThemePalette.fromTheme(themes.get(light).?).color(.{ .token = brand }));
}

test "a reused label never draws its previous owner's glyphs" {
    const a = std.testing.allocator;
    var cache = LabelCache.init(a);
    defer cache.deinit();
    for (0..64) |_| {
        var old = try renderer_mod.ShapedLabel.init(a, 12, 15);
        errdefer old.deinit();
        old.shape_count = 1;
        old.cached_quads_shape = 1;
        try cache.free_labels.append(a, old);
    }
    var label = try cache.acquireLabelFor(.{ .text = "new", .font_size = 12, .line_height = 15 });
    defer label.deinit();
    label.shape_count += 1; // what the next reshape does
    try std.testing.expect(label.cached_quads_shape != label.shape_count);
}
