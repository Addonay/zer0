//! Next.js 15.2-inspired sculpted dual-ear Error Overlay UI for `zer0` HMR.
//!
//! Features:
//! - Iconic sculpted dual-ear container silhouette (raised left `< 1/N >` ear +
//!   raised right `● zer0 0.4.0 HMR` ear with cubic-Bezier S-curve shoulders dipping
//!   into a recessed center valley, continuous 1px anti-aliased perimeter border,
//!   and unified soft drop shadow).
//! - 2x supersampled analytical-SDF GPU textures (`TOP` / `MID` / `BOT`) with exact
//!   sRGB/linear swapchain color-space fidelity (`.srgb8a8` on hardware sRGB targets,
//!   `.rgba8` on UNORM targets) so colors match `#0F0F0F` / `#FFFFFF` to the exact byte.
//! - Real MIT-licensed Lucide + official Zig + `zer0` retina 64x64 icons bundled in
//!   `src/hmr/assets/icons/` and decoded once via `wuffs` into tinted GPU textures.
//! - Nested code-frame sub-card with common-indent dedenting, `[↗]` Open-in-Editor,
//!   flush left crimson accent bar, and pixel-exact monospace `^~~~~` caret alignment.
//! - Call Stack section with count pill, clickable frames, and `Show N ignore-listed
//!   frame(s)` toggle.
//! - Persistent dark-charcoal bottom-left floating issue capsule (`0 | N Issue(s) | <`).
const std = @import("std");
const wuffs = @import("wuffs");
const core = @import("../core/root.zig");
const scene = @import("../scene/root.zig");
const ui = @import("../ui/root.zig");
const abi = @import("abi.zig");
const diag_mod = @import("diagnostics.zig");

const Rgba = core.color.Rgba;
const LinearPremul = scene.color_space.LinearPremul;

pub const host_action_sentinel: u8 = 0xff;

pub const OverlayCmd = enum(u8) {
    prev_error = 1,
    next_error = 2,
    copy_error = 3,
    toggle_theme = 4,
    toggle_expand = 5,
    collapse = 6,
    toggle_ignored = 7,
    open_editor_primary = 8,
    open_editor_note = 9,
};

pub fn makeAction(cmd: OverlayCmd) abi.OpaqueAction {
    var out: abi.OpaqueAction = .{ .len = host_action_sentinel };
    out.bytes[0] = @backingInt(cmd);
    return out;
}

pub fn makeNoteAction(note_index: u16) abi.OpaqueAction {
    var out: abi.OpaqueAction = .{ .len = host_action_sentinel };
    out.bytes[0] = @backingInt(OverlayCmd.open_editor_note);
    out.bytes[1] = @truncate(note_index & 0xff);
    out.bytes[2] = @truncate((note_index >> 8) & 0xff);
    return out;
}

pub fn decodeCmd(act: abi.OpaqueAction) ?OverlayCmd {
    if (act.len != host_action_sentinel) return null;
    return switch (act.bytes[0]) {
        1 => .prev_error,
        2 => .next_error,
        3 => .copy_error,
        4 => .toggle_theme,
        5 => .toggle_expand,
        6 => .collapse,
        7 => .toggle_ignored,
        8 => .open_editor_primary,
        9 => .open_editor_note,
        else => null,
    };
}

pub fn decodeNoteIndex(act: abi.OpaqueAction) u16 {
    return @as(u16, act.bytes[1]) | (@as(u16, act.bytes[2]) << 8);
}

pub const OpenTarget = struct {
    file: []u8,
    line: u32,
    col: u32,

    pub fn deinit(self: *OpenTarget, allocator: std.mem.Allocator) void {
        allocator.free(self.file);
    }
};

/// Reserved high texture IDs (strictly below `TextEngine.atlas_texture_id = 0x7E57_0001`).
pub const tex_id_top: u32 = 0x7000_0001;
pub const tex_id_mid: u32 = 0x7000_0002;
pub const tex_id_bot: u32 = 0x7000_0003;
pub const tex_id_icon_base: u32 = 0x7000_0010;

pub const IconAsset = enum(u8) {
    chevron_left = 0,
    chevron_right = 1,
    copy = 2,
    check = 3,
    sun = 4,
    moon = 5,
    x = 6,
    external_link = 7,
    chevrons_up_down = 8,
    zig = 9,
    zer0 = 10,

    pub fn texId(self: IconAsset) u32 {
        return tex_id_icon_base + @backingInt(self);
    }

    pub fn pngBytes(self: IconAsset) []const u8 {
        return switch (self) {
            .chevron_left => @embedFile("assets/icons/chevron-left.png"),
            .chevron_right => @embedFile("assets/icons/chevron-right.png"),
            .copy => @embedFile("assets/icons/copy.png"),
            .check => @embedFile("assets/icons/check.png"),
            .sun => @embedFile("assets/icons/sun.png"),
            .moon => @embedFile("assets/icons/moon.png"),
            .x => @embedFile("assets/icons/x.png"),
            .external_link => @embedFile("assets/icons/external-link.png"),
            .chevrons_up_down => @embedFile("assets/icons/chevrons-up-down.png"),
            .zig => @embedFile("assets/icons/zig.png"),
            .zer0 => @embedFile("assets/icons/zer0.png"),
        };
    }
};

const icon_asset_count: usize = @backingInt(IconAsset.zer0) + 1;

pub const SculptedMetrics = struct {
    dialog_w: f32,
    notch_h: f32,
    slope_w: f32,
    corner_r: f32,
    left_ear_flat: f32,
    right_ear_flat: f32,
    shadow_pad_x: f32,
    shadow_pad_top: f32,
    shadow_pad_bot: f32,
    top_body_h: f32,
    bot_body_h: f32,

    pub fn compute(viewport_w: f32, total_errors: usize) SculptedMetrics {
        const clamped_vp = @max(viewport_w, 360.0);
        const dialog_w: f32 = @floor(std.math.clamp(clamped_vp - 48.0, 320.0, 920.0));
        var left_ear: f32 = if (total_errors >= 10) 114.0 else 102.0;
        var right_ear: f32 = 160.0;
        var slope: f32 = 38.0;

        const min_valley: f32 = 28.0;
        const needed = left_ear + right_ear + 2.0 * slope + min_valley;
        if (needed > dialog_w) {
            const avail = @max(dialog_w - min_valley, 120.0);
            const scale = avail / (left_ear + right_ear + 2.0 * slope);
            left_ear = @floor(@max(72.0, left_ear * scale));
            right_ear = @floor(@max(88.0, right_ear * scale));
            slope = @floor(@max(16.0, slope * scale));
        }
        return .{
            .dialog_w = dialog_w,
            .notch_h = 38.0,
            .slope_w = slope,
            .corner_r = 12.0,
            .left_ear_flat = left_ear,
            .right_ear_flat = right_ear,
            .shadow_pad_x = 32.0,
            .shadow_pad_top = 22.0,
            .shadow_pad_bot = 38.0,
            .top_body_h = 92.0,
            .bot_body_h = 24.0,
        };
    }

    pub fn eql(a: SculptedMetrics, b: SculptedMetrics) bool {
        return a.dialog_w == b.dialog_w and
            a.left_ear_flat == b.left_ear_flat and
            a.right_ear_flat == b.right_ear_flat and
            a.slope_w == b.slope_w and
            a.notch_h == b.notch_h;
    }
};

const TextureCacheKey = struct {
    metrics: SculptedMetrics,
    dark_mode: bool,
    target_is_srgb: bool,

    fn eql(a: TextureCacheKey, b: TextureCacheKey) bool {
        return a.dark_mode == b.dark_mode and
            a.target_is_srgb == b.target_is_srgb and
            a.metrics.eql(b.metrics);
    }
};

pub const ErrorOverlayState = struct {
    allocator: std.mem.Allocator,
    diagnostics: diag_mod.DiagnosticList,
    active_index: usize = 0,
    expanded: bool = true,
    show_ignored_frames: bool = false,
    dark_mode: bool = false,
    user_overrode_theme: bool = false,
    viewport_w: f32 = 1080.0,
    viewport_h: f32 = 820.0,
    copied_until_ns: i64 = 0,
    pending_clipboard: ?[]u8 = null,
    pending_open_editor: ?OpenTarget = null,
    icons_ready: bool = false,
    textures_ready: bool = false,
    tex_cache_key: ?TextureCacheKey = null,

    pub fn init(allocator: std.mem.Allocator) ErrorOverlayState {
        return .{
            .allocator = allocator,
            .diagnostics = diag_mod.DiagnosticList.init(allocator),
        };
    }

    pub fn deinit(self: *ErrorOverlayState) void {
        self.diagnostics.deinit();
        if (self.pending_clipboard) |c| self.allocator.free(c);
        if (self.pending_open_editor) |*t| t.deinit(self.allocator);
        self.* = undefined;
    }

    pub fn hasErrors(self: *const ErrorOverlayState) bool {
        return self.diagnostics.count() > 0;
    }

    pub fn isExpanded(self: *const ErrorOverlayState) bool {
        return self.hasErrors() and self.expanded;
    }

    pub fn activeDiagnostic(self: *const ErrorOverlayState) ?*const diag_mod.HmrDiagnostic {
        if (self.diagnostics.items.items.len == 0) return null;
        const idx = @min(self.active_index, self.diagnostics.items.items.len - 1);
        return &self.diagnostics.items.items[idx];
    }

    pub fn clear(self: *ErrorOverlayState) void {
        self.diagnostics.clear();
        self.active_index = 0;
        self.show_ignored_frames = false;
        self.copied_until_ns = 0;
    }

    pub fn setBuildError(self: *ErrorOverlayState, raw_stderr: []const u8) void {
        self.diagnostics.parseZigStderr(raw_stderr, .build_error, "Zig 0.17.1") catch {
            self.diagnostics.setSimple(.build_error, "Zig 0.17.1", raw_stderr) catch {};
        };
        self.active_index = 0;
        self.expanded = true;
        self.show_ignored_frames = false;
    }

    pub fn setReloadError(self: *ErrorOverlayState, msg: []const u8) void {
        self.diagnostics.parseZigStderr(msg, .reload_error, "Guest .so") catch {
            self.diagnostics.setSimple(.reload_error, "Guest .so", msg) catch {};
        };
        self.active_index = 0;
        self.expanded = true;
        self.show_ignored_frames = false;
    }

    pub fn setShaderError(self: *ErrorOverlayState, msg: []const u8) void {
        self.diagnostics.setSimple(.shader_error, "SPIR-V", msg) catch {};
        self.active_index = 0;
        self.expanded = true;
        self.show_ignored_frames = false;
    }

    pub fn setRuntimeError(self: *ErrorOverlayState, msg: []const u8) void {
        self.diagnostics.setSimple(.runtime_error, "Runtime", msg) catch {};
        self.active_index = 0;
        self.expanded = true;
        self.show_ignored_frames = false;
    }

    pub fn syncSystemTheme(self: *ErrorOverlayState, is_dark: bool) void {
        if (!self.user_overrode_theme) {
            self.dark_mode = is_dark;
        }
    }

    pub fn setViewport(self: *ErrorOverlayState, w: f32, h: f32) void {
        self.viewport_w = @max(w, 320.0);
        self.viewport_h = @max(h, 240.0);
    }

    pub fn takePendingClipboard(self: *ErrorOverlayState) ?[]u8 {
        const out = self.pending_clipboard;
        self.pending_clipboard = null;
        return out;
    }

    pub fn takePendingOpenEditor(self: *ErrorOverlayState) ?OpenTarget {
        const out = self.pending_open_editor;
        self.pending_open_editor = null;
        return out;
    }

    /// Handle an overlay action; returns true if the overlay state changed and needs rebuild.
    pub fn handleAction(self: *ErrorOverlayState, act: abi.OpaqueAction, now_ns: i64) bool {
        const cmd = decodeCmd(act) orelse return false;
        const total = self.diagnostics.count();
        switch (cmd) {
            .prev_error => {
                if (total > 1 and self.active_index > 0) {
                    self.active_index -= 1;
                    self.show_ignored_frames = false;
                    return true;
                }
                return false;
            },
            .next_error => {
                if (total > 1 and self.active_index + 1 < total) {
                    self.active_index += 1;
                    self.show_ignored_frames = false;
                    return true;
                }
                return false;
            },
            .copy_error => {
                if (self.activeDiagnostic()) |d| {
                    if (d.formatForClipboard(self.allocator)) |md| {
                        if (self.pending_clipboard) |old| self.allocator.free(old);
                        self.pending_clipboard = md;
                        self.copied_until_ns = now_ns + 2 * std.time.ns_per_s;
                        return true;
                    } else |_| {}
                }
                return false;
            },
            .toggle_theme => {
                self.dark_mode = !self.dark_mode;
                self.user_overrode_theme = true;
                return true;
            },
            .toggle_expand => {
                if (total > 0) {
                    self.expanded = !self.expanded;
                    return true;
                }
                return false;
            },
            .collapse => {
                if (self.expanded) {
                    self.expanded = false;
                    return true;
                }
                return false;
            },
            .toggle_ignored => {
                self.show_ignored_frames = !self.show_ignored_frames;
                return true;
            },
            .open_editor_primary => {
                if (self.activeDiagnostic()) |d| {
                    if (d.file.len > 0) {
                        self.queueOpenEditor(d.file, d.line, d.col);
                    }
                }
                return false;
            },
            .open_editor_note => {
                if (self.activeDiagnostic()) |d| {
                    const nidx = decodeNoteIndex(act);
                    if (nidx < d.notes.items.len) {
                        const n = d.notes.items[nidx];
                        if (n.file.len > 0) {
                            self.queueOpenEditor(n.file, n.line, n.col);
                        }
                    }
                }
                return false;
            },
        }
    }

    fn queueOpenEditor(self: *ErrorOverlayState, file: []const u8, line: u32, col: u32) void {
        const dup = self.allocator.dupe(u8, file) catch return;
        if (self.pending_open_editor) |*old| old.deinit(self.allocator);
        self.pending_open_editor = .{ .file = dup, .line = line, .col = col };
    }

    /// Handle keyboard shortcuts when the overlay is expanded.
    pub fn handleKey(self: *ErrorOverlayState, ev: ui.input_router.KeyEvent) bool {
        if (!ev.down or !self.isExpanded()) return false;
        switch (ev.code) {
            .escape => {
                self.expanded = false;
                return true;
            },
            .arrow_left => {
                if (self.diagnostics.count() > 1 and self.active_index > 0) {
                    self.active_index -= 1;
                    self.show_ignored_frames = false;
                    return true;
                }
                return false;
            },
            .arrow_right => {
                if (self.diagnostics.count() > 1 and self.active_index + 1 < self.diagnostics.count()) {
                    self.active_index += 1;
                    self.show_ignored_frames = false;
                    return true;
                }
                return false;
            },
            else => return false,
        }
    }

    /// Decode bundled Lucide / Zig / zer0 64x64 retina PNGs once and upload to GPU.
    pub fn ensureIconTextures(self: *ErrorOverlayState, runtime: anytype) !void {
        if (self.icons_ready) return;
        for (0..icon_asset_count) |i| {
            const asset: IconAsset = @fromBackingInt(@intCast(i));
            var img = try wuffs.Image.decode(self.allocator, asset.pngBytes(), .rgba8);
            defer img.deinit();
            try runtime.createRgbaTexture(asset.texId(), img.width, img.height, img.pixels);
        }
        self.icons_ready = true;
    }

    /// Lazily generate & upload the 3 seamless 2x-supersampled analytical-SDF textures
    /// for the sculpted Next.js 15.2 dual-ear container, color-matched to `target_is_srgb`.
    pub fn ensureSculptedTextures(self: *ErrorOverlayState, runtime: anytype, target_is_srgb: bool) !void {
        if (!self.isExpanded()) return;
        const m = SculptedMetrics.compute(self.viewport_w, self.diagnostics.count());
        const key: TextureCacheKey = .{
            .metrics = m,
            .dark_mode = self.dark_mode,
            .target_is_srgb = target_is_srgb,
        };
        if (self.textures_ready and self.tex_cache_key != null and self.tex_cache_key.?.eql(key)) {
            return;
        }

        const ss: u32 = 2;
        const tex_w: u32 = @as(u32, @intFromFloat(m.dialog_w + 2.0 * m.shadow_pad_x)) * ss;
        const top_h: u32 = @as(u32, @intFromFloat(m.shadow_pad_top + m.top_body_h)) * ss;
        const mid_h: u32 = 2;
        const bot_h: u32 = @as(u32, @intFromFloat(m.bot_body_h + m.shadow_pad_bot)) * ss;

        const pal = OverlayPalette.forMode(self.dark_mode);
        // Hardware `.srgb8a8` decodes sRGB->Linear on sample with full 8-bit dark precision
        // so real Wayland/X11 `.sbgr8a8` swapchains output exact `#0F0F0F`/`#FFFFFF`!
        const tex_fmt = if (target_is_srgb) @import("gpu").PixelFormat.srgb8a8 else @import("gpu").PixelFormat.rgba8;

        {
            const buf = try self.allocator.alloc(u8, @as(usize, tex_w) * @as(usize, top_h) * 4);
            defer self.allocator.free(buf);
            rasterizeTopBand(buf, tex_w, top_h, ss, m, pal, target_is_srgb);
            try runtime.createTextureWithFormat(tex_id_top, tex_w, top_h, tex_fmt, buf);
        }
        {
            const buf = try self.allocator.alloc(u8, @as(usize, tex_w) * @as(usize, mid_h) * 4);
            defer self.allocator.free(buf);
            rasterizeMidBand(buf, tex_w, mid_h, ss, m, pal, target_is_srgb);
            try runtime.createTextureWithFormat(tex_id_mid, tex_w, mid_h, tex_fmt, buf);
        }
        {
            const buf = try self.allocator.alloc(u8, @as(usize, tex_w) * @as(usize, bot_h) * 4);
            defer self.allocator.free(buf);
            rasterizeBotBand(buf, tex_w, bot_h, ss, m, pal, target_is_srgb);
            try runtime.createTextureWithFormat(tex_id_bot, tex_w, bot_h, tex_fmt, buf);
        }

        self.textures_ready = true;
        self.tex_cache_key = key;
    }
};

/// Launch user's editor (`$VISUAL` / `$EDITOR` / `code` / `xdg-open`) at `file:line:col`.
pub fn openInEditor(allocator: std.mem.Allocator, io: std.Io, target: OpenTarget) void {
    const editor_z = std.c.getenv("VISUAL") orelse std.c.getenv("EDITOR");
    const editor: []const u8 = if (editor_z) |p| std.mem.span(p) else "xdg-open";
    const trimmed = std.mem.trim(u8, editor, " \t");
    if (trimmed.len == 0) return;

    const base = std.fs.path.basename(trimmed);
    var loc_buf: [512]u8 = undefined;
    var plus_buf: [32]u8 = undefined;
    var argv_buf: [4][]const u8 = undefined;
    var argc: usize = 0;

    if (std.mem.eql(u8, base, "code") or std.mem.eql(u8, base, "cursor") or std.mem.eql(u8, base, "codium")) {
        const spec = std.fmt.bufPrint(&loc_buf, "{s}:{d}:{d}", .{ target.file, @max(1, target.line), @max(1, target.col) }) catch target.file;
        argv_buf = .{ trimmed, "-g", spec, "" };
        argc = 3;
    } else if (std.mem.eql(u8, base, "zed") or std.mem.eql(u8, base, "subl") or std.mem.eql(u8, base, "hx") or std.mem.eql(u8, base, "helix")) {
        const spec = std.fmt.bufPrint(&loc_buf, "{s}:{d}:{d}", .{ target.file, @max(1, target.line), @max(1, target.col) }) catch target.file;
        argv_buf = .{ trimmed, spec, "", "" };
        argc = 2;
    } else if (std.mem.eql(u8, base, "nvim") or std.mem.eql(u8, base, "vim") or std.mem.eql(u8, base, "vi") or std.mem.eql(u8, base, "nano")) {
        const plus = std.fmt.bufPrint(&plus_buf, "+{d}", .{@max(1, target.line)}) catch "+1";
        argv_buf = .{ trimmed, plus, target.file, "" };
        argc = 3;
    } else {
        argv_buf = .{ trimmed, target.file, "", "" };
        argc = 2;
    }

    _ = std.process.spawn(io, .{
        .argv = argv_buf[0..argc],
        .stdin = .ignore,
        .stdout = .ignore,
        .stderr = .ignore,
    }) catch {};
    _ = allocator;
}

// ============================================================================
// Theme Palette (Exact Next.js 15.2 Light & Dark Tokens)
// ============================================================================

const OverlayPalette = struct {
    backdrop: Rgba,
    surface: Rgba,
    surface_border: Rgba,
    ear_btn_bg: Rgba,
    ear_pill_bg: Rgba,
    circle_btn_bg: Rgba,
    circle_btn_border: Rgba,
    code_header_bg: Rgba,
    card_border: Rgba,
    footer_bg: Rgba,
    footer_border: Rgba,
    err_badge_bg: Rgba,
    env_badge_bg: Rgba,
    err_red: Rgba,
    err_line_bg: Rgba,
    text_primary: Rgba,
    text_secondary: Rgba,
    text_muted: Rgba,
    gutter: Rgba,
    count_pill_bg: Rgba,
    green_dot: Rgba,
    green_halo: Rgba,
    hmr_accent: Rgba,
    zig_accent: Rgba,
    icon_color: Rgba,
    icon_disabled: Rgba,
    copied_green: Rgba,
    shadow_tight_a: f32,
    shadow_wide_a: f32,

    fn forMode(dark: bool) OverlayPalette {
        if (!dark) {
            return .{
                .backdrop = Rgba.rgbHex(0xFAFAFA, 0.82),
                .surface = Rgba.rgbHex(0xFFFFFF, 1.0),
                .surface_border = Rgba.rgbHex(0xE2E2E2, 1.0),
                .ear_btn_bg = Rgba.rgbHex(0xF3F3F3, 1.0),
                .ear_pill_bg = Rgba.rgbHex(0xF3F3F3, 1.0),
                .circle_btn_bg = Rgba.rgbHex(0xFFFFFF, 1.0),
                .circle_btn_border = Rgba.rgbHex(0xE5E5E5, 1.0),
                .code_header_bg = Rgba.rgbHex(0xFAFAFA, 1.0),
                .card_border = Rgba.rgbHex(0xEAEAEA, 1.0),
                .footer_bg = Rgba.rgbHex(0xFAFAFA, 1.0),
                .footer_border = Rgba.rgbHex(0xEFEFEF, 1.0),
                .err_badge_bg = Rgba.rgbHex(0xFFF0F0, 1.0),
                .env_badge_bg = Rgba.rgbHex(0xF2F2F2, 1.0),
                .err_red = Rgba.rgbHex(0xCA2A30, 1.0),
                .err_line_bg = Rgba.rgbHex(0xFFEFEF, 1.0),
                .text_primary = Rgba.rgbHex(0x171717, 1.0),
                .text_secondary = Rgba.rgbHex(0x666666, 1.0),
                .text_muted = Rgba.rgbHex(0x888888, 1.0),
                .gutter = Rgba.rgbHex(0x8A8A8A, 1.0),
                .count_pill_bg = Rgba.rgbHex(0xEBEBEB, 1.0),
                .green_dot = Rgba.rgbHex(0x2EB85C, 1.0),
                .green_halo = Rgba.rgbHex(0x2EB85C, 0.22),
                .hmr_accent = Rgba.rgbHex(0xE11D60, 1.0),
                .zig_accent = Rgba.rgbHex(0xE59010, 1.0),
                .icon_color = Rgba.rgbHex(0x525252, 1.0),
                .icon_disabled = Rgba.rgbHex(0xC2C2C2, 1.0),
                .copied_green = Rgba.rgbHex(0x16A34A, 1.0),
                .shadow_tight_a = 0.035,
                .shadow_wide_a = 0.065,
            };
        }
        return .{
            .backdrop = Rgba.rgbHex(0x000000, 0.78),
            .surface = Rgba.rgbHex(0x0E0E10, 1.0),
            .surface_border = Rgba.rgbHex(0x2A2A2E, 1.0),
            .ear_btn_bg = Rgba.rgbHex(0x1C1C1F, 1.0),
            .ear_pill_bg = Rgba.rgbHex(0x1A1A1D, 1.0),
            .circle_btn_bg = Rgba.rgbHex(0x161619, 1.0),
            .circle_btn_border = Rgba.rgbHex(0x2D2D32, 1.0),
            .code_header_bg = Rgba.rgbHex(0x141417, 1.0),
            .card_border = Rgba.rgbHex(0x26262A, 1.0),
            .footer_bg = Rgba.rgbHex(0x131316, 1.0),
            .footer_border = Rgba.rgbHex(0x232327, 1.0),
            .err_badge_bg = Rgba.rgbHex(0x2E1416, 1.0),
            .env_badge_bg = Rgba.rgbHex(0x1E1E22, 1.0),
            .err_red = Rgba.rgbHex(0xFF6369, 1.0),
            .err_line_bg = Rgba.rgbHex(0x361619, 1.0),
            .text_primary = Rgba.rgbHex(0xEDEDED, 1.0),
            .text_secondary = Rgba.rgbHex(0xA3A3A8, 1.0),
            .text_muted = Rgba.rgbHex(0x7A7A82, 1.0),
            .gutter = Rgba.rgbHex(0x73737B, 1.0),
            .count_pill_bg = Rgba.rgbHex(0x252529, 1.0),
            .green_dot = Rgba.rgbHex(0x34D399, 1.0),
            .green_halo = Rgba.rgbHex(0x34D399, 0.24),
            .hmr_accent = Rgba.rgbHex(0xFF5C93, 1.0),
            .zig_accent = Rgba.rgbHex(0xF7A41D, 1.0),
            .icon_color = Rgba.rgbHex(0xB8B8BE, 1.0),
            .icon_disabled = Rgba.rgbHex(0x4D4D54, 1.0),
            .copied_green = Rgba.rgbHex(0x4ADE80, 1.0),
            .shadow_tight_a = 0.20,
            .shadow_wide_a = 0.40,
        };
    }
};

// ============================================================================
// 2x Supersampled Analytical SDF Sculpted Dual-Ear Rasterizer (Exact sRGB/Linear)
// ============================================================================

const Vec2 = struct { x: f32, y: f32 };
const Seg = struct { ax: f32, ay: f32, bx: f32, by: f32, min_x: f32, max_x: f32 };

inline fn smoothstep(e0: f32, e1: f32, x: f32) f32 {
    const t = std.math.clamp((x - e0) / (e1 - e0), 0.0, 1.0);
    return t * t * (3.0 - 2.0 * t);
}

inline fn srgbChannelToLinear(c: f32) f32 {
    const x = std.math.clamp(c, 0.0, 1.0);
    return if (x <= 0.04045) x / 12.92 else std.math.pow(f32, (x + 0.055) / 1.055, 2.4);
}

inline fn linearChannelToSrgb(c: f32) f32 {
    const x = std.math.clamp(c, 0.0, 1.0);
    return if (x <= 0.0031308) x * 12.92 else 1.055 * std.math.pow(f32, x, 1.0 / 2.4) - 0.055;
}

fn cubicPt(p0: Vec2, p1: Vec2, p2: Vec2, p3: Vec2, t: f32) Vec2 {
    const u = 1.0 - t;
    const uu = u * u;
    const tt = t * t;
    return .{
        .x = uu * u * p0.x + 3.0 * uu * t * p1.x + 3.0 * u * tt * p2.x + tt * t * p3.x,
        .y = uu * u * p0.y + 3.0 * uu * t * p1.y + 3.0 * u * tt * p2.y + tt * t * p3.y,
    };
}

fn distSqToSeg(px: f32, py: f32, s: Seg) f32 {
    const dx = s.bx - s.ax;
    const dy = s.by - s.ay;
    const len2 = dx * dx + dy * dy;
    const t = if (len2 > 1e-8) std.math.clamp(((px - s.ax) * dx + (py - s.ay) * dy) / len2, 0.0, 1.0) else 0.0;
    const ex = px - (s.ax + t * dx);
    const ey = py - (s.ay + t * dy);
    return ex * ex + ey * ey;
}

inline fn cubicX(t: f32) f32 {
    const u = 1.0 - t;
    return 3.0 * u * u * t * 0.52 + 3.0 * u * t * t * 0.48 + t * t * t;
}

inline fn cubicY(t: f32) f32 {
    const u = 1.0 - t;
    return 3.0 * u * t * t + t * t * t;
}

fn invertSCurveX(target: f32) f32 {
    var lo: f32 = 0.0;
    var hi: f32 = 1.0;
    inline for (0..12) |_| {
        const mid = 0.5 * (lo + hi);
        if (cubicX(mid) < target) lo = mid else hi = mid;
    }
    return 0.5 * (lo + hi);
}

fn evalTopY(x: f32, m: SculptedMetrics) f32 {
    const W = m.dialog_w;
    const r = m.corner_r;
    const l0 = m.left_ear_flat;
    const l1 = l0 + m.slope_w;
    const r1 = W - m.right_ear_flat;
    const r0 = r1 - m.slope_w;

    if (x < r) {
        const dx = r - @max(x, 0.0);
        return r - @sqrt(@max(0.0, r * r - dx * dx));
    }
    if (x <= l0) return 0.0;
    if (x < l1) {
        const target_u = (x - l0) / m.slope_w;
        return cubicY(invertSCurveX(target_u)) * m.notch_h;
    }
    if (x <= r0) return m.notch_h;
    if (x < r1) {
        const target_u = (r1 - x) / m.slope_w;
        return cubicY(invertSCurveX(target_u)) * m.notch_h;
    }
    if (x <= W - r) return 0.0;
    const dx = @min(x, W) - (W - r);
    return r - @sqrt(@max(0.0, r * r - dx * dx));
}

fn buildTopPerimeterSegs(m: SculptedMetrics, out: *[256]Seg) usize {
    const W = m.dialog_w;
    const r = m.corner_r;
    const l0 = m.left_ear_flat;
    const l1 = l0 + m.slope_w;
    const r1 = W - m.right_ear_flat;
    const r0 = r1 - m.slope_w;
    const wall_bot = m.top_body_h + 64.0;

    var pts: [257]Vec2 = undefined;
    var n: usize = 0;

    pts[n] = .{ .x = 0.0, .y = wall_bot };
    n += 1;
    // High-resolution 20-step top-left corner arc
    const arc_steps: usize = 20;
    for (0..arc_steps + 1) |i| {
        const a = std.math.pi + (@as(f32, @floatFromInt(i)) / @as(f32, arc_steps)) * (std.math.pi * 0.5);
        pts[n] = .{ .x = r + @cos(a) * r, .y = r + @sin(a) * r };
        n += 1;
    }
    pts[n] = .{ .x = l0, .y = 0.0 };
    n += 1;
    // High-resolution 40-step cubic Bezier left S-curve
    const s_steps: usize = 40;
    const lp0 = Vec2{ .x = l0, .y = 0.0 };
    const lp1 = Vec2{ .x = l0 + 0.52 * m.slope_w, .y = 0.0 };
    const lp2 = Vec2{ .x = l0 + 0.48 * m.slope_w, .y = m.notch_h };
    const lp3 = Vec2{ .x = l1, .y = m.notch_h };
    for (1..s_steps + 1) |i| {
        const t = @as(f32, @floatFromInt(i)) / @as(f32, s_steps);
        pts[n] = cubicPt(lp0, lp1, lp2, lp3, t);
        n += 1;
    }
    pts[n] = .{ .x = r0, .y = m.notch_h };
    n += 1;
    // High-resolution 40-step cubic Bezier right S-curve
    const rp0 = Vec2{ .x = r0, .y = m.notch_h };
    const rp1 = Vec2{ .x = r0 + 0.52 * m.slope_w, .y = m.notch_h };
    const rp2 = Vec2{ .x = r0 + 0.48 * m.slope_w, .y = 0.0 };
    const rp3 = Vec2{ .x = r1, .y = 0.0 };
    for (1..s_steps + 1) |i| {
        const t = @as(f32, @floatFromInt(i)) / @as(f32, s_steps);
        pts[n] = cubicPt(rp0, rp1, rp2, rp3, t);
        n += 1;
    }
    // High-resolution 20-step top-right corner arc
    for (0..arc_steps + 1) |i| {
        const a = 1.5 * std.math.pi + (@as(f32, @floatFromInt(i)) / @as(f32, arc_steps)) * (std.math.pi * 0.5);
        pts[n] = .{ .x = (W - r) + @cos(a) * r, .y = r + @sin(a) * r };
        n += 1;
    }
    pts[n] = .{ .x = W, .y = wall_bot };
    n += 1;

    var seg_count: usize = 0;
    var i: usize = 0;
    while (i + 1 < n) : (i += 1) {
        const a = pts[i];
        const b = pts[i + 1];
        if (@abs(a.x - b.x) < 1e-4 and @abs(a.y - b.y) < 1e-4) continue;
        out[seg_count] = .{
            .ax = a.x,
            .ay = a.y,
            .bx = b.x,
            .by = b.y,
            .min_x = @min(a.x, b.x),
            .max_x = @max(a.x, b.x),
        };
        seg_count += 1;
    }
    return seg_count;
}

fn sdfTopSculpted(px: f32, py: f32, m: SculptedMetrics, segs: []const Seg) f32 {
    const inside = px >= 0.0 and px <= m.dialog_w and py >= evalTopY(px, m);
    if (inside and px > 4.0 and px < m.dialog_w - 4.0 and py > m.notch_h + 4.0) {
        return -4.0;
    }
    var best_d2: f32 = 1e12;
    const x_band: f32 = 42.0;
    for (segs) |s| {
        if (px < s.min_x - x_band or px > s.max_x + x_band) continue;
        const d2 = distSqToSeg(px, py, s);
        if (d2 < best_d2) best_d2 = d2;
    }
    const dist = @sqrt(best_d2);
    return if (inside) -dist else dist;
}

fn sdfBotRounded(px: f32, py: f32, m: SculptedMetrics) f32 {
    const W = m.dialog_w;
    const H = m.bot_body_h;
    const r = m.corner_r;
    const dx_left = -px;
    const dx_right = px - W;
    const dy_bot = py - H;

    if (py <= H - r) return @max(dx_left, dx_right);
    if (px < r) {
        return @sqrt((px - r) * (px - r) + (py - (H - r)) * (py - (H - r))) - r;
    }
    if (px > W - r) {
        return @sqrt((px - (W - r)) * (px - (W - r)) + (py - (H - r)) * (py - (H - r))) - r;
    }
    return dy_bot;
}

const PreparedShadeColors = struct {
    surf_r: f32,
    surf_g: f32,
    surf_b: f32,
    bord_r: f32,
    bord_g: f32,
    bord_b: f32,
    solid_px: [4]u8,
    shadow_tight_a: f32,
    shadow_wide_a: f32,
    target_is_srgb: bool,

    fn init(pal: OverlayPalette, target_is_srgb: bool) PreparedShadeColors {
        const sr = if (target_is_srgb) srgbChannelToLinear(pal.surface.r) else pal.surface.r;
        const sg = if (target_is_srgb) srgbChannelToLinear(pal.surface.g) else pal.surface.g;
        const sb = if (target_is_srgb) srgbChannelToLinear(pal.surface.b) else pal.surface.b;
        const br = if (target_is_srgb) srgbChannelToLinear(pal.surface_border.r) else pal.surface_border.r;
        const bg = if (target_is_srgb) srgbChannelToLinear(pal.surface_border.g) else pal.surface_border.g;
        const bb = if (target_is_srgb) srgbChannelToLinear(pal.surface_border.b) else pal.surface_border.b;
        return .{
            .surf_r = sr,
            .surf_g = sg,
            .surf_b = sb,
            .bord_r = br,
            .bord_g = bg,
            .bord_b = bb,
            .solid_px = .{
                @intFromFloat(@round(std.math.clamp(pal.surface.r, 0.0, 1.0) * 255.0)),
                @intFromFloat(@round(std.math.clamp(pal.surface.g, 0.0, 1.0) * 255.0)),
                @intFromFloat(@round(std.math.clamp(pal.surface.b, 0.0, 1.0) * 255.0)),
                255,
            },
            .shadow_tight_a = pal.shadow_tight_a,
            .shadow_wide_a = pal.shadow_wide_a,
            .target_is_srgb = target_is_srgb,
        };
    }
};

inline fn shadePixel(d: f32, d_shadow: f32, c: PreparedShadeColors) [4]u8 {
    // Silky-smooth cubic smoothstep across 0.5px logical radius (sampled at 2x SSAA!)
    const aa: f32 = 0.50;
    const fill_cov = 1.0 - smoothstep(-aa, aa, d);
    const inner_cov = 1.0 - smoothstep(-aa, aa, d + 1.0);
    const border_cov = @max(0.0, fill_cov - inner_cov);

    var sh_a: f32 = 0.0;
    if (fill_cov < 0.999) {
        const d_pos = @max(d, 0.0);
        const d_off = @max(d_shadow, 0.0);
        const sh_tight = c.shadow_tight_a * @exp(-(d_pos * d_pos) / (2.0 * 3.5 * 3.5));
        const sh_wide = c.shadow_wide_a * @exp(-(d_off * d_off) / (2.0 * 13.5 * 13.5));
        sh_a = std.math.clamp(sh_tight + sh_wide, 0.0, 0.85);
    }

    // Premultiplied composition: (fill + 1px border) OVER black shadow.
    const fg_r = inner_cov * c.surf_r + border_cov * c.bord_r;
    const fg_g = inner_cov * c.surf_g + border_cov * c.bord_g;
    const fg_b = inner_cov * c.surf_b + border_cov * c.bord_b;
    const out_a = fill_cov + (1.0 - fill_cov) * sh_a;

    // When uploading to `.srgb8a8`, encode linear premul RGB -> sRGB bytes so hardware
    // sRGB texture sampling decodes straight back to exact linear premultiplied RGB!
    const enc_r = if (c.target_is_srgb) linearChannelToSrgb(fg_r) else fg_r;
    const enc_g = if (c.target_is_srgb) linearChannelToSrgb(fg_g) else fg_g;
    const enc_b = if (c.target_is_srgb) linearChannelToSrgb(fg_b) else fg_b;

    return .{
        @intFromFloat(@round(std.math.clamp(enc_r, 0.0, 1.0) * 255.0)),
        @intFromFloat(@round(std.math.clamp(enc_g, 0.0, 1.0) * 255.0)),
        @intFromFloat(@round(std.math.clamp(enc_b, 0.0, 1.0) * 255.0)),
        @intFromFloat(@round(std.math.clamp(out_a, 0.0, 1.0) * 255.0)),
    };
}

fn rasterizeTopBand(buf: []u8, tex_w: u32, tex_h: u32, ss: u32, m: SculptedMetrics, pal: OverlayPalette, target_is_srgb: bool) void {
    var seg_storage: [256]Seg = undefined;
    const seg_count = buildTopPerimeterSegs(m, &seg_storage);
    const segs = seg_storage[0..seg_count];
    const sc = PreparedShadeColors.init(pal, target_is_srgb);
    const inv_ss: f32 = 1.0 / @as(f32, @floatFromInt(ss));
    const y_shadow_off: f32 = 6.0;

    for (0..tex_h) |yi| {
        const py = (@as(f32, @floatFromInt(yi)) + 0.5) * inv_ss - m.shadow_pad_top;
        const row_off = yi * @as(usize, tex_w) * 4;
        for (0..tex_w) |xi| {
            const px = (@as(f32, @floatFromInt(xi)) + 0.5) * inv_ss - m.shadow_pad_x;
            const out = buf[row_off + xi * 4 ..][0..4];
            if (px > 3.0 and px < m.dialog_w - 3.0 and py > m.notch_h + 3.0) {
                out.* = sc.solid_px;
                continue;
            }
            const d = sdfTopSculpted(px, py, m, segs);
            const d_sh = if (d > -0.7) sdfTopSculpted(px, py - y_shadow_off, m, segs) else d;
            out.* = shadePixel(d, d_sh, sc);
        }
    }
}

fn rasterizeMidBand(buf: []u8, tex_w: u32, tex_h: u32, ss: u32, m: SculptedMetrics, pal: OverlayPalette, target_is_srgb: bool) void {
    const sc = PreparedShadeColors.init(pal, target_is_srgb);
    const inv_ss: f32 = 1.0 / @as(f32, @floatFromInt(ss));
    for (0..tex_w) |xi| {
        const px = (@as(f32, @floatFromInt(xi)) + 0.5) * inv_ss - m.shadow_pad_x;
        const d = @max(-px, px - m.dialog_w);
        const p = shadePixel(d, d, sc);
        for (0..tex_h) |yi| {
            buf[(yi * @as(usize, tex_w) + xi) * 4 ..][0..4].* = p;
        }
    }
}

fn rasterizeBotBand(buf: []u8, tex_w: u32, tex_h: u32, ss: u32, m: SculptedMetrics, pal: OverlayPalette, target_is_srgb: bool) void {
    const sc = PreparedShadeColors.init(pal, target_is_srgb);
    const inv_ss: f32 = 1.0 / @as(f32, @floatFromInt(ss));
    const y_shadow_off: f32 = 6.0;
    for (0..tex_h) |yi| {
        const py = (@as(f32, @floatFromInt(yi)) + 0.5) * inv_ss;
        const row_off = yi * @as(usize, tex_w) * 4;
        for (0..tex_w) |xi| {
            const px = (@as(f32, @floatFromInt(xi)) + 0.5) * inv_ss - m.shadow_pad_x;
            const d = sdfBotRounded(px, py, m);
            const d_sh = if (d > -0.7) sdfBotRounded(px, py - y_shadow_off, m) else d;
            buf[row_off + xi * 4 ..][0..4].* = shadePixel(d, d_sh, sc);
        }
    }
}

// ============================================================================
// Helper for Tinted Retina PNG Icons
// ============================================================================

fn emitIcon(
    v: *ui.View(abi.OpaqueAction),
    key: anytype,
    asset: IconAsset,
    size: f32,
    tint: Rgba,
    ready: bool,
) !void {
    if (!ready) return;
    try v.image(key, .{
        .texture_id = asset.texId(),
        .width = .{ .px = size },
        .height = .{ .px = size },
        .fit = .contain,
        .tint = .val(tint),
        .pointer_transparent = true,
    });
}

// ============================================================================
// Declarative View Emission (Expanded Sculpted Dialog + Floating Issue Pill)
// ============================================================================

pub fn emitOverlay(
    state: *const ErrorOverlayState,
    v: *ui.View(abi.OpaqueAction),
    now_ns: i64,
) !void {
    const total = state.diagnostics.count();
    if (total == 0) return;
    const diag = state.activeDiagnostic() orelse return;
    const pal = OverlayPalette.forMode(state.dark_mode);
    const copied = now_ns < state.copied_until_ns;

    if (state.expanded) {
        const m = SculptedMetrics.compute(state.viewport_w, total);
        const max_scroll_h: f32 = @max(140.0, state.viewport_h - 330.0);

        var root = try v.column(.hmr_overlay_root, .{
            .position = .absolute,
            .inset = .{ .top = 0, .right = 0, .bottom = 0, .left = 0 },
            .z_index = 99990,
        });

        // Blurred backdrop scrim — clicking outside dialog or inside the recessed valley collapses to pill!
        _ = try root.interactive(.hmr_backdrop, .{
            .position = .absolute,
            .inset = .{ .top = 0, .right = 0, .bottom = 0, .left = 0 },
            .backdrop_blur = 14,
            .background = .{ .fixed = pal.backdrop },
        }, .{
            .accessible_name = "Minimize error overlay",
            .activate = makeAction(.collapse),
            .focusable = false,
        });

        var frame = try root.column(.hmr_dialog_frame, .{
            .width = .fill,
            .height = .fill,
            .align_items = .center,
            .padding = .{ .top = 40, .right = 24, .bottom = 76, .left = 24 },
            .pointer_transparent = true,
        });

        // Sculpted dual-ear container root (`.hmr_error_overlay`)
        var dialog = try frame.column(.hmr_error_overlay, .{
            .width = .{ .px = m.dialog_w },
            .min_height = .{ .px = 148.0 },
            .pointer_transparent = true,
        });

        // Background Layer: 3-Band 2x-Supersampled Analytical-SDF Sculpted Container
        if (state.textures_ready) {
            var bg_col = try dialog.column(.hmr_sculpted_bg, .{
                .position = .absolute,
                .inset = .{
                    .top = -m.shadow_pad_top,
                    .right = -m.shadow_pad_x,
                    .bottom = -m.shadow_pad_bot,
                    .left = -m.shadow_pad_x,
                },
                .pointer_transparent = true,
            });
            try bg_col.image(.hmr_bg_top, .{
                .texture_id = tex_id_top,
                .width = .fill,
                .height = .{ .px = m.shadow_pad_top + m.top_body_h },
                .fit = .fill,
                .pointer_transparent = true,
            });
            try bg_col.image(.hmr_bg_mid, .{
                .texture_id = tex_id_mid,
                .width = .fill,
                .flex_grow = 1.0,
                .fit = .fill,
                .pointer_transparent = true,
            });
            try bg_col.image(.hmr_bg_bot, .{
                .texture_id = tex_id_bot,
                .width = .fill,
                .height = .{ .px = m.bot_body_h + m.shadow_pad_bot },
                .fit = .fill,
                .pointer_transparent = true,
            });
        }

        // ---- TOP EARS BAR (Left Pagination Ear + Transparent Valley + Right Version Ear) ----
        var ears = try dialog.row(.hmr_ears_row, .{
            .width = .fill,
            .height = .{ .px = m.notch_h + 6.0 },
            .align_items = .center,
            .pointer_transparent = true,
        });

        // Left Ear: (<) 1/N (>)
        {
            var left_ear = try ears.row(.hmr_left_ear, .{
                .width = .{ .px = m.left_ear_flat + m.slope_w * 0.28 },
                .height = .fill,
                .padding = .{ .top = 6, .left = 12, .right = 8, .bottom = 4 },
                .align_items = .center,
                .gap = 8,
            });
            const can_prev = total > 1 and state.active_index > 0;
            const can_next = total > 1 and state.active_index + 1 < total;

            var prev_btn = try left_ear.interactive(.hmr_prev_btn, .{
                .width = .{ .px = 24 },
                .height = .{ .px = 24 },
                .corner_radius = 12,
                .background = .{ .fixed = pal.ear_btn_bg },
                .align_items = .center,
                .justify_content = .center,
                .cursor = if (can_prev) .pointer else .default,
            }, .{
                .accessible_name = "Previous error",
                .enabled = .val(can_prev),
                .activate = makeAction(.prev_error),
            });
            try emitIcon(&prev_btn, .hmr_prev_ic, .chevron_left, 14, if (can_prev) pal.icon_color else pal.icon_disabled, state.icons_ready);

            var page_buf: [24]u8 = undefined;
            const page_txt = std.fmt.bufPrint(&page_buf, "{d}/{d}", .{ state.active_index + 1, total }) catch "1/1";
            try left_ear.label(.hmr_page_lbl, page_txt, .{
                .font_size = 13,
                .weight = 500,
                .color = .{ .fixed = pal.text_secondary },
            });

            var next_btn = try left_ear.interactive(.hmr_next_btn, .{
                .width = .{ .px = 24 },
                .height = .{ .px = 24 },
                .corner_radius = 12,
                .background = .{ .fixed = pal.ear_btn_bg },
                .align_items = .center,
                .justify_content = .center,
                .cursor = if (can_next) .pointer else .default,
            }, .{
                .accessible_name = "Next error",
                .enabled = .val(can_next),
                .activate = makeAction(.next_error),
            });
            try emitIcon(&next_btn, .hmr_next_ic, .chevron_right, 14, if (can_next) pal.icon_color else pal.icon_disabled, state.icons_ready);
        }

        // Recessed center valley spacer (transparent to backdrop clicks!)
        try ears.spacer(.hmr_ear_valley, .fill);

        // Right Ear: [ ● zer0 0.4.0  HMR ]
        {
            var right_ear = try ears.row(.hmr_right_ear, .{
                .height = .fill,
                .padding = .{ .top = 6, .left = 8, .right = 12, .bottom = 4 },
                .align_items = .center,
                .justify_content = .end,
            });
            var ver_pill = try right_ear.row(.hmr_ver_pill, .{
                .height = .{ .px = 28 },
                .corner_radius = 999,
                .background = .{ .fixed = pal.ear_pill_bg },
                .padding = .{ .top = 0, .bottom = 0, .left = 9, .right = 11 },
                .align_items = .center,
                .gap = 6,
            });
            // Native GPU-SDF concentric green status dot
            var dot_halo = try ver_pill.column(.hmr_ver_dot_halo, .{
                .width = .{ .px = 12 },
                .height = .{ .px = 12 },
                .corner_radius = 6,
                .background = .{ .fixed = pal.green_halo },
                .align_items = .center,
                .justify_content = .center,
                .pointer_transparent = true,
            });
            _ = try dot_halo.panel(.hmr_ver_dot, .{
                .width = .{ .px = 7 },
                .height = .{ .px = 7 },
                .corner_radius = 3.5,
                .background = .{ .fixed = pal.green_dot },
                .pointer_transparent = true,
            });
            try ver_pill.label(.hmr_ver_txt, "zer0 0.6.0", .{
                .font_size = 12,
                .weight = 500,
                .color = .{ .fixed = pal.text_secondary },
            });
            try ver_pill.label(.hmr_ver_hmr, "HMR", .{
                .font_size = 12,
                .weight = 600,
                .color = .{ .fixed = pal.hmr_accent },
            });
        }

        // ---- MAIN BODY (below the sculpted ear/valley band) ----
        var body = try dialog.column(.hmr_body, .{
            .width = .fill,
            .padding = .{ .top = 12, .right = 22, .bottom = 18, .left = 22 },
            .gap = 14,
            .background = if (!state.textures_ready) .{ .fixed = pal.surface } else null,
            .corner_radius = if (!state.textures_ready) 12 else 0,
        });

        // Header Row: Error Type Badge + Environment Badge + 3 Circular Action Buttons
        {
            var hdr = try body.row(.hmr_hdr_row, .{
                .width = .fill,
                .align_items = .center,
                .gap = 8,
            });
            var err_badge = try hdr.row(.hmr_err_badge, .{
                .background = .{ .fixed = pal.err_badge_bg },
                .corner_radius = 6,
                .padding = .{ .top = 4, .bottom = 4, .left = 9, .right = 9 },
                .align_items = .center,
            });
            try err_badge.label(.hmr_err_badge_lbl, diag.kind.badgeLabel(), .{
                .role = .mono,
                .font_size = 12,
                .weight = 600,
                .color = .{ .fixed = pal.err_red },
            });

            if (diag.environment.len > 0) {
                var env_badge = try hdr.row(.hmr_env_badge, .{
                    .background = .{ .fixed = pal.env_badge_bg },
                    .corner_radius = 6,
                    .padding = .{ .top = 4, .bottom = 4, .left = 8, .right = 8 },
                    .align_items = .center,
                });
                try env_badge.label(.hmr_env_badge_lbl, diag.environment, .{
                    .role = .mono,
                    .font_size = 12,
                    .weight = 500,
                    .color = .{ .fixed = pal.text_secondary },
                });
            }

            try hdr.spacer(.hmr_hdr_sp, .fill);

            // Circular Button 1: Copy Markdown Error
            var copy_btn = try hdr.interactive(.hmr_copy_btn, .{
                .width = .{ .px = 30 },
                .height = .{ .px = 30 },
                .corner_radius = 15,
                .background = .{ .fixed = pal.circle_btn_bg },
                .border_width = 1,
                .border_color = .{ .fixed = pal.circle_btn_border },
                .align_items = .center,
                .justify_content = .center,
                .cursor = .pointer,
            }, .{
                .accessible_name = "Copy error details",
                .activate = makeAction(.copy_error),
            });
            try emitIcon(&copy_btn, .hmr_copy_ic, if (copied) .check else .copy, 15, if (copied) pal.copied_green else pal.icon_color, state.icons_ready);

            // Circular Button 2: Light / Dark Theme Toggle (Sun in dark mode, Moon in light mode)
            var theme_btn = try hdr.interactive(.hmr_theme_btn, .{
                .width = .{ .px = 30 },
                .height = .{ .px = 30 },
                .corner_radius = 15,
                .background = .{ .fixed = pal.circle_btn_bg },
                .border_width = 1,
                .border_color = .{ .fixed = pal.circle_btn_border },
                .align_items = .center,
                .justify_content = .center,
                .cursor = .pointer,
            }, .{
                .accessible_name = "Toggle light or dark theme",
                .activate = makeAction(.toggle_theme),
            });
            try emitIcon(&theme_btn, .hmr_theme_ic, if (state.dark_mode) .sun else .moon, 15, pal.icon_color, state.icons_ready);

            // Circular Button 3: Minimize / Collapse Overlay to Pill
            var close_btn = try hdr.interactive(.hmr_close_btn, .{
                .width = .{ .px = 30 },
                .height = .{ .px = 30 },
                .corner_radius = 15,
                .background = .{ .fixed = pal.circle_btn_bg },
                .border_width = 1,
                .border_color = .{ .fixed = pal.circle_btn_border },
                .align_items = .center,
                .justify_content = .center,
                .cursor = .pointer,
            }, .{
                .accessible_name = "Minimize error overlay",
                .activate = makeAction(.collapse),
            });
            try emitIcon(&close_btn, .hmr_close_ic, .x, 15, pal.icon_color, state.icons_ready);
        }

        // Error Headline Message
        try body.label(.hmr_error_msg, diag.message, .{
            .font_size = 16,
            .weight = 500,
            .wrap = .word,
            .color = .{ .fixed = pal.err_red },
        });

        // Scrollable Content Area (Code Frame + Call Stack)
        var scroll = try body.scroll(.hmr_content_scroll, .{
            .width = .fill,
            .max_height = .{ .px = max_scroll_h },
            .gap = 18,
        });

        // ---- NESTED CODE FRAME SUB-CARD ----
        if (diag.file.len > 0 or diag.code_lines.items.len > 0) {
            var code_card = try scroll.column(.hmr_code_card, .{
                .width = .fill,
                .corner_radius = 10,
                .border_width = 1,
                .border_color = .{ .fixed = pal.card_border },
                .background = .{ .fixed = pal.code_header_bg },
                .clip = .rounded,
                .clip_radius = 10,
            });

            // Sub-header: official Zig mark + `file (line:col) @ symbol` + Lucide `[↗]` open-in-editor
            var chdr = try code_card.row(.hmr_code_hdr, .{
                .width = .fill,
                .padding = .{ .top = 9, .bottom = 9, .left = 14, .right = 12 },
                .align_items = .center,
                .gap = 8,
            });
            try emitIcon(&chdr, .hmr_code_emblem, .zig, 16, pal.zig_accent, state.icons_ready);

            var hdr_buf: [320]u8 = undefined;
            const hdr_loc = formatHeaderLoc(&hdr_buf, diag);
            try chdr.label(.hmr_code_loc, hdr_loc, .{
                .role = .mono,
                .font_size = 12.5,
                .color = .{ .fixed = pal.text_primary },
            });
            try chdr.spacer(.hmr_code_sp, .fill);

            if (diag.file.len > 0) {
                var open_btn = try chdr.interactive(.hmr_open_editor, .{
                    .width = .{ .px = 26 },
                    .height = .{ .px = 26 },
                    .corner_radius = 6,
                    .align_items = .center,
                    .justify_content = .center,
                    .cursor = .pointer,
                }, .{
                    .accessible_name = "Open in Editor",
                    .activate = makeAction(.open_editor_primary),
                });
                try emitIcon(&open_btn, .hmr_open_ic, .external_link, 14, pal.text_secondary, state.icons_ready);
            }

            try code_card.divider(.hmr_code_div, .{ .thickness = 1, .color = .val(pal.card_border) });

            // Code body with highlighted errored row + flush crimson bar + column-exact caret
            var pre = try code_card.column(.hmr_code_pre, .{
                .width = .fill,
                .background = .{ .fixed = pal.surface },
                .padding = .{ .top = 10, .bottom = 10, .left = 0, .right = 0 },
                .gap = 1,
            });

            const max_lines = @min(diag.code_lines.items.len, 12);
            for (diag.code_lines.items[0..max_lines], 0..) |cl, li| {
                var row = try pre.row(1000 + li, .{
                    .width = .fill,
                    .align_items = .center,
                    .background = if (cl.is_errored) .{ .fixed = pal.err_line_bg } else null,
                    .padding = .{ .top = 1, .bottom = 1, .left = 0, .right = 14 },
                });
                _ = try row.panel(2000 + li, .{
                    .width = .{ .px = 2.5 },
                    .height = .{ .px = 20 },
                    .background = .{ .fixed = if (cl.is_errored) pal.err_red else Rgba.transparent },
                });

                var gutter_buf: [24]u8 = undefined;
                const gutter = std.fmt.bufPrint(&gutter_buf, " {c} {d:>4} | ", .{
                    if (cl.is_errored) @as(u8, '>') else @as(u8, ' '),
                    cl.line_number,
                }) catch "        | ";
                try row.label(3000 + li, gutter, .{
                    .role = .mono,
                    .font_size = 12.5,
                    .weight = if (cl.is_errored) 700 else 400,
                    .color = .{ .fixed = if (cl.is_errored) pal.err_red else pal.gutter },
                });

                const display_code = if (cl.text.len > 118) cl.text[0..118] else cl.text;
                try row.label(4000 + li, if (display_code.len > 0) display_code else " ", .{
                    .role = .mono,
                    .font_size = 12.5,
                    .color = .{ .fixed = pal.text_primary },
                });

                if (cl.is_errored and diag.col > 0) {
                    var crow = try pre.row(.hmr_caret_row, .{
                        .width = .fill,
                        .align_items = .center,
                        .padding = .{ .top = 0, .bottom = 2, .left = 0, .right = 14 },
                    });
                    _ = try crow.panel(.hmr_caret_bar, .{
                        .width = .{ .px = 2.5 },
                        .height = .{ .px = 16 },
                    });
                    try crow.label(.hmr_caret_gutter, "        | ", .{
                        .role = .mono,
                        .font_size = 12.5,
                        .color = .{ .fixed = pal.gutter },
                    });
                    var caret_buf: [160]u8 = undefined;
                    const vis_col = if (diag.col > diag.code_dedent) diag.col - diag.code_dedent else 1;
                    const caret_str = buildCaretLine(&caret_buf, vis_col, diag.caret_len);
                    try crow.label(.hmr_caret_txt, caret_str, .{
                        .role = .mono,
                        .font_size = 12.5,
                        .weight = 700,
                        .color = .{ .fixed = pal.err_red },
                    });
                }
            }
        }

        // ---- CALL STACK / COMPILER TRACE SECTION ----
        const has_primary_frame = diag.file.len > 0;
        const primary_sym = if (diag.symbol.len > 0) diag.symbol else "<module root>";
        const total_frames = diag.totalFrameCount() + @as(usize, if (has_primary_frame) 1 else 0);
        if (total_frames > 0) {
            var stack_sec = try scroll.column(.hmr_stack_sec, .{
                .width = .fill,
                .gap = 12,
            });
            var shdr = try stack_sec.row(.hmr_stack_hdr, .{
                .width = .fill,
                .align_items = .center,
                .gap = 8,
            });
            try shdr.label(.hmr_stack_title, "Call Stack", .{
                .font_size = 15.5,
                .weight = 600,
                .color = .{ .fixed = pal.text_primary },
            });

            var cnt_buf: [16]u8 = undefined;
            const cnt_str = std.fmt.bufPrint(&cnt_buf, "{d}", .{total_frames}) catch "0";
            var cnt_pill = try shdr.row(.hmr_stack_cnt_pill, .{
                .height = .{ .px = 20 },
                .min_width = .{ .px = 20 },
                .padding = .{ .top = 0, .bottom = 0, .left = 6, .right = 6 },
                .corner_radius = 999,
                .background = .{ .fixed = pal.count_pill_bg },
                .align_items = .center,
                .justify_content = .center,
            });
            try cnt_pill.label(.hmr_stack_cnt_lbl, cnt_str, .{
                .font_size = 11.5,
                .weight = 600,
                .color = .{ .fixed = pal.text_secondary },
            });

            try shdr.spacer(.hmr_stack_sp, .fill);

            const ignored_n = diag.ignoredCount();
            if (ignored_n > 0) {
                var tog_btn = try shdr.interactive(.hmr_toggle_ignored, .{
                    .padding = .{ .top = 4, .bottom = 4, .left = 8, .right = 8 },
                    .corner_radius = 6,
                    .cursor = .pointer,
                }, .{
                    .accessible_name = "Toggle ignore-listed frames",
                    .activate = makeAction(.toggle_ignored),
                });
                var tog_row = try tog_btn.row(.hmr_toggle_ignored_row, .{
                    .align_items = .center,
                    .gap = 5,
                    .pointer_transparent = true,
                });
                var tog_buf: [64]u8 = undefined;
                const tog_lbl = std.fmt.bufPrint(&tog_buf, "{s} {d} ignore-listed frame{s}", .{
                    if (state.show_ignored_frames) "Hide" else "Show",
                    ignored_n,
                    if (ignored_n == 1) "" else "s",
                }) catch "Show ignore-listed frames";
                try tog_row.label(.hmr_toggle_ignored_lbl, tog_lbl, .{
                    .font_size = 13,
                    .color = .{ .fixed = pal.text_secondary },
                    .pointer_transparent = true,
                });
                try emitIcon(&tog_row, .hmr_toggle_ignored_ic, .chevrons_up_down, 14, pal.text_secondary, state.icons_ready);
            }

            // Primary source frame entry (always present when file location is known)
            if (has_primary_frame) {
                var pf = try stack_sec.interactive(.hmr_primary_frame, .{
                    .width = .fill,
                    .gap = 3,
                    .cursor = .pointer,
                }, .{
                    .accessible_name = primary_sym,
                    .activate = makeAction(.open_editor_primary),
                });
                var pf_top = try pf.row(.hmr_pf_top, .{
                    .align_items = .center,
                    .gap = 6,
                    .pointer_transparent = true,
                });
                try pf_top.label(.hmr_pf_sym, primary_sym, .{
                    .role = .mono,
                    .font_size = 13.5,
                    .weight = 700,
                    .color = .{ .fixed = pal.text_primary },
                    .pointer_transparent = true,
                });
                try emitIcon(&pf_top, .hmr_pf_ic, .external_link, 13, pal.text_secondary, state.icons_ready);

                var loc_buf: [256]u8 = undefined;
                const loc = std.fmt.bufPrint(&loc_buf, "{s} ({d}:{d})", .{ diag.file, diag.line, diag.col }) catch diag.file;
                try pf.label(.hmr_pf_loc, loc, .{
                    .font_size = 13,
                    .color = .{ .fixed = pal.text_secondary },
                    .pointer_transparent = true,
                });
            }

            // Compiler notes & `referenced by:` frames
            var shown: usize = 0;
            for (diag.notes.items, 0..) |note, ni| {
                if (note.is_ignored and !state.show_ignored_frames) continue;
                if (shown >= 24) break;
                shown += 1;

                var nf = try stack_sec.interactive(5000 + ni, .{
                    .width = .fill,
                    .gap = 3,
                    .cursor = if (note.file.len > 0) .pointer else .default,
                }, .{
                    .accessible_name = note.title,
                    .enabled = .val(note.file.len > 0),
                    .activate = makeNoteAction(@intCast(@min(ni, std.math.maxInt(u16)))),
                });
                var nf_top = try nf.row(6000 + ni, .{
                    .align_items = .center,
                    .gap = 6,
                    .pointer_transparent = true,
                });
                try nf_top.label(7000 + ni, note.title, .{
                    .role = .mono,
                    .font_size = 13.5,
                    .weight = if (note.is_ignored) 400 else 700,
                    .wrap = .word,
                    .color = .{ .fixed = if (note.is_ignored) pal.text_muted else pal.text_primary },
                    .pointer_transparent = true,
                });
                if (note.file.len > 0) {
                    try emitIcon(&nf_top, 8000 + ni, .external_link, 13, pal.text_secondary, state.icons_ready);
                    var nloc_buf: [256]u8 = undefined;
                    const nloc = std.fmt.bufPrint(&nloc_buf, "{s} ({d}:{d})", .{ note.file, note.line, note.col }) catch note.file;
                    try nf.label(9000 + ni, nloc, .{
                        .font_size = 12.5,
                        .color = .{ .fixed = pal.text_secondary },
                        .pointer_transparent = true,
                    });
                }
            }

            if (diag.hidden_ref_count > 0 and state.show_ignored_frames) {
                var hbuf: [80]u8 = undefined;
                const htxt = std.fmt.bufPrint(&hbuf, "+ {d} additional reference(s) hidden by Zig compiler", .{diag.hidden_ref_count}) catch "";
                try stack_sec.label(.hmr_hidden_refs, htxt, .{
                    .font_size = 12,
                    .color = .{ .fixed = pal.text_muted },
                });
            }
        }

        // ---- SUBTLE BOTTOM FOOTER STRIP (Exact concentric 10.5px bottom corners) ----
        var footer_wrap = try dialog.column(.hmr_footer_wrap, .{
            .width = .fill,
            .margin = .{ .top = 0, .right = 1.5, .bottom = 1.5, .left = 1.5 },
            .background = .{ .fixed = pal.footer_bg },
            .corner_radii = .{ .tl = 0, .tr = 0, .br = 10.5, .bl = 10.5 },
        });
        try footer_wrap.divider(.hmr_footer_div, .{ .thickness = 1, .color = .val(pal.footer_border) });
        var footer = try footer_wrap.row(.hmr_footer_row, .{
            .width = .fill,
            .padding = .{ .top = 10, .bottom = 10, .left = 20, .right = 20 },
            .align_items = .center,
            .gap = 12,
        });
        if (copied) {
            try footer.label(.hmr_footer_status, "Copied error markdown to clipboard", .{
                .font_size = 12,
                .weight = 500,
                .color = .{ .fixed = pal.copied_green },
            });
        } else {
            try footer.label(.hmr_footer_status, "App state preserved  ·  Save file to auto-recover", .{
                .font_size = 12,
                .color = .{ .fixed = pal.text_muted },
            });
        }
        try footer.spacer(.hmr_footer_sp, .fill);
        try footer.label(.hmr_footer_hint, if (total > 1) "← → switch   ·   Esc minimize" else "Esc minimize", .{
            .font_size = 12,
            .color = .{ .fixed = pal.text_muted },
        });
    }

    // ---- BOTTOM-LEFT FLOATING ISSUE CAPSULE (ALWAYS VISIBLE WHILE ERRORS EXIST) ----
    var pill = try v.row(.hmr_issue_capsule, .{
        .position = .absolute,
        .inset = .{ .left = 20, .bottom = 20 },
        .z_index = 100000,
        .background = .{ .fixed = Rgba.rgbHex(0x161618, 1.0) },
        .corner_radius = 999,
        .border_width = 1,
        .border_color = .{ .fixed = Rgba.rgbHex(0xFFFFFF, 0.14) },
        .padding = .{ .top = 4, .bottom = 4, .left = 4, .right = 10 },
        .align_items = .center,
        .gap = 8,
        .shadow_radius = 5,
    });

    // Dark circular `zer0` badge
    var emblem = try pill.column(.hmr_pill_emblem, .{
        .width = .{ .px = 28 },
        .height = .{ .px = 28 },
        .corner_radius = 14,
        .background = .{ .fixed = Rgba.rgbHex(0x26262A, 1.0) },
        .border_width = 1,
        .border_color = .{ .fixed = Rgba.rgbHex(0xFFFFFF, 0.12) },
        .align_items = .center,
        .justify_content = .center,
    });
    try emitIcon(&emblem, .hmr_pill_logo, .zer0, 15, Rgba.rgbHex(0xF5F5F7, 1.0), state.icons_ready);

    // Crimson "1 Issue" / "N Issues" toggle pill button
    var issue_btn = try pill.interactive(.hmr_issue_pill, .{
        .height = .{ .px = 28 },
        .corner_radius = 999,
        .background = .{ .fixed = Rgba.rgbHex(0xD92D36, 1.0) },
        .padding = .{ .top = 0, .bottom = 0, .left = 11, .right = 11 },
        .align_items = .center,
        .justify_content = .center,
        .cursor = .pointer,
    }, .{
        .accessible_name = "Toggle error overlay",
        .activate = makeAction(.toggle_expand),
    });
    var pill_buf: [28]u8 = undefined;
    const pill_txt = std.fmt.bufPrint(&pill_buf, "{d} Issue{s}", .{ total, if (total == 1) "" else "s" }) catch "1 Issue";
    try issue_btn.label(.hmr_issue_pill_lbl, pill_txt, .{
        .font_size = 12.5,
        .weight = 600,
        .color = .{ .fixed = Rgba.rgbHex(0xFFFFFF, 1.0) },
        .pointer_transparent = true,
    });

    // Right collapse/expand chevron button
    var chev_btn = try pill.interactive(.hmr_pill_chevron, .{
        .width = .{ .px = 20 },
        .height = .{ .px = 24 },
        .corner_radius = 10,
        .align_items = .center,
        .justify_content = .center,
        .cursor = .pointer,
    }, .{
        .accessible_name = if (state.expanded) "Collapse error overlay" else "Expand error overlay",
        .activate = makeAction(.toggle_expand),
    });
    try emitIcon(&chev_btn, .hmr_pill_chev_ic, if (state.expanded) .chevron_left else .chevron_right, 14, Rgba.rgbHex(0xA3A3A8, 1.0), state.icons_ready);
}

fn formatHeaderLoc(buf: []u8, diag: *const diag_mod.HmrDiagnostic) []const u8 {
    if (diag.file.len == 0) return "source";
    if (diag.symbol.len > 0 and !std.mem.eql(u8, diag.symbol, "<module root>") and diag.line > 0) {
        return std.fmt.bufPrint(buf, "{s} ({d}:{d}) @ {s}", .{ diag.file, diag.line, diag.col, diag.symbol }) catch diag.file;
    }
    if (diag.line > 0) {
        return std.fmt.bufPrint(buf, "{s} ({d}:{d})", .{ diag.file, diag.line, diag.col }) catch diag.file;
    }
    return diag.file;
}

fn buildCaretLine(buf: []u8, col: u32, caret_len: u32) []const u8 {
    const spaces: usize = @min(if (col > 0) col - 1 else 0, buf.len - 2);
    @memset(buf[0..spaces], ' ');
    buf[spaces] = '^';
    const tilde_max = @min(if (caret_len > 1) caret_len - 1 else 0, buf.len - spaces - 1);
    if (tilde_max > 0) {
        @memset(buf[spaces + 1 .. spaces + 1 + tilde_max], '~');
    }
    return buf[0 .. spaces + 1 + tilde_max];
}
