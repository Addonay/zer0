//! What a `Window` needs of the two things around it, behind tables of
//! functions: the `Screen` its tree is on, and the `Frame` the desktop draws
//! around that. A window in a test, in a web page or in a library that is
//! loaded again while it runs then needs no engine of its own.
//!
//! Errors have other numbers in such a library, so none go through here.
const std = @import("std");
const core = @import("../core/root.zig");
const ui = @import("../ui/root.zig");
const os = @import("../os/types.zig");
const Source = @import("source.zig").Source;

const ThemeId = ui.ids.ThemeId;
const TokenDef = ui.style_tokens.TokenDef;
const TextOptions = ui.custom_paint.TextOptions;

/// What a window has done since it opened. `Window.stats` gives it, and the
/// difference between two of them tells what something costs: a handler that
/// changes nothing in the window should leave `frames` as it was.
pub const RenderStats = struct {
    /// How often the `view` ran.
    views: u64 = 0,
    /// How often the places and sizes of things were worked out.
    layouts: u64 = 0,
    /// How often the paint function of a canvas ran.
    canvas_paints: u64 = 0,
    /// Pictures of the window that went to the screen.
    frames: u64 = 0,
    /// Those that were made, and then looked just like the one before.
    frames_skipped: u64 = 0,
    /// Pixels of pictures sent to the graphics card, in bytes.
    texture_bytes: u64 = 0,
};

pub const Screen = struct {
    ctx: *anyopaque,
    calls: *const Calls,

    pub const Calls = struct {
        define_tokens: *const fn (*anyopaque, []const TokenDef) bool,
        publish_theme: *const fn (*anyopaque, dark: bool, []const TokenDef) ?ThemeId,
        replace_theme: *const fn (*anyopaque, ThemeId, dark: bool, []const TokenDef) bool,
        load_font: *const fn (*anyopaque, []const u8, family: []const u8, mono: bool) bool,
        now: *const fn (*anyopaque) i64,
        measure_text: *const fn (*anyopaque, []const u8, *const TextOptions) core.geometry.Size,
        each_used: *const fn (*anyopaque, *anyopaque, Visit) void,
        stats: *const fn (*anyopaque) RenderStats,
    };

    pub const Visit = *const fn (*anyopaque, *anyopaque) void;

    /// That of a `UiRuntime`, whatever app is in it.
    pub fn of(runtime: anytype) Screen {
        const Runtime = @typeInfo(@TypeOf(runtime)).pointer.child;
        return .{ .ctx = runtime, .calls = &OfRuntime(Runtime).calls };
    }

    /// The colours and sizes of the window's theme.
    pub fn defineTokens(self: Screen, tokens: []const TokenDef) !void {
        if (!self.calls.define_tokens(self.ctx, tokens)) return error.ThemeFailed;
    }

    /// Another theme, for a part of the window.
    pub fn publishTheme(self: Screen, dark: bool, tokens: []const TokenDef) !ThemeId {
        return self.calls.publish_theme(self.ctx, dark, tokens) orelse error.ThemeFailed;
    }

    pub fn replaceTheme(self: Screen, id: ThemeId, dark: bool, tokens: []const TokenDef) !void {
        if (!self.calls.replace_theme(self.ctx, id, dark, tokens)) return error.ThemeFailed;
    }

    /// `bytes` must stay.
    pub fn loadFont(self: Screen, bytes: []const u8, family: []const u8, mono: bool) !void {
        if (!self.calls.load_font(self.ctx, bytes, family, mono)) return error.NotAFont;
    }

    /// Nanoseconds on the clock its motion goes by.
    pub fn now(self: Screen) i64 {
        return self.calls.now(self.ctx);
    }

    /// How much room words take.
    pub fn measureText(self: Screen, text: []const u8, options: TextOptions) core.geometry.Size {
        return self.calls.measure_text(self.ctx, text, &options);
    }

    pub fn stats(self: Screen) RenderStats {
        return self.calls.stats(self.ctx);
    }

    /// Tell `visit` of everything of the view that is still in use.
    pub fn eachUsed(self: Screen, visitor: *anyopaque, visit: Visit) void {
        self.calls.each_used(self.ctx, visitor, visit);
    }
};

fn OfRuntime(comptime Runtime: type) type {
    return struct {
        const calls: Screen.Calls = .{
            .define_tokens = defineTokens,
            .publish_theme = publishTheme,
            .replace_theme = replaceTheme,
            .load_font = loadFont,
            .now = now,
            .measure_text = measureText,
            .each_used = eachUsed,
            .stats = stats,
        };

        fn of(raw: *anyopaque) *Runtime {
            return @ptrCast(@alignCast(raw));
        }

        fn defineTokens(raw: *anyopaque, tokens: []const TokenDef) bool {
            of(raw).defineTokens(tokens, tokens) catch return false;
            return true;
        }

        fn base(rt: *Runtime, dark: bool) ThemeId {
            return if (dark) rt.darkTheme() else rt.lightTheme();
        }

        fn publishTheme(raw: *anyopaque, dark: bool, tokens: []const TokenDef) ?ThemeId {
            const rt = of(raw);
            return rt.publishTheme(base(rt, dark), tokens) catch null;
        }

        fn replaceTheme(
            raw: *anyopaque,
            id: ThemeId,
            dark: bool,
            tokens: []const TokenDef,
        ) bool {
            const rt = of(raw);
            rt.themes.replace(id, base(rt, dark), tokens) catch return false;
            return true;
        }

        fn loadFont(raw: *anyopaque, bytes: []const u8, family: []const u8, mono: bool) bool {
            _ = of(raw).text.loadFontMemory(bytes, .{
                .family = family,
                .mono = mono,
            }) catch return false;
            return true;
        }

        fn now(raw: *anyopaque) i64 {
            return of(raw).now.ns;
        }

        fn measureText(
            raw: *anyopaque,
            text: []const u8,
            options: *const TextOptions,
        ) core.geometry.Size {
            return of(raw).measureText(text, options);
        }

        fn stats(raw: *anyopaque) RenderStats {
            const rt = of(raw);
            return .{
                .views = rt.stats.builder_runs,
                .layouts = rt.stats.layout_runs,
                .canvas_paints = rt.canvas_host.paints,
                .frames = rt.stats.frames_presented,
                .frames_skipped = rt.stats.frames_skipped,
                .texture_bytes = rt.stats.texture_bytes,
            };
        }

        fn eachUsed(raw: *anyopaque, visitor: *anyopaque, visit: Screen.Visit) void {
            const rt = of(raw);
            var canvases = rt.canvases.valueIterator();
            while (canvases.next()) |c| if (c.ctx) |ctx| visit(visitor, ctx);
            for (rt.virtual_host.lists.items) |list| if (list.ctx) |ctx| visit(visitor, ctx);
            for (rt.virtual_host.grids.items) |grid| if (grid.ctx) |ctx| visit(visitor, ctx);
            for (rt.scheduler.scopes.items) |scope| if (scope.ctx) |ctx| visit(visitor, ctx);
        }
    };
}

/// The window of the desktop. A test has none.
pub const Frame = struct {
    ctx: *anyopaque,
    calls: *const Calls,

    pub const Calls = struct {
        close: *const fn (*anyopaque) void,
        set_title: *const fn (*anyopaque, []const u8) void,
        resize: *const fn (*anyopaque, width: u16, height: u16) void,
        size: *const fn (*anyopaque) core.geometry.Size,
        scale: *const fn (*anyopaque) f32,
        is_focused: *const fn (*anyopaque) bool,
        blurs_behind: *const fn (*anyopaque) bool,
        set_blur_behind: *const fn (*anyopaque, bool) void,
        move_to: *const fn (*anyopaque, x: f32, y: f32) void,
        set_visible: *const fn (*anyopaque, bool) void,
        start_resize: *const fn (*anyopaque, os.ResizeEdge) void,
        mode: *const fn (*anyopaque) os.WindowMode,
        set_mode: *const fn (*anyopaque, os.WindowMode) void,
        draws_frame: *const fn (*anyopaque) bool,
        activate: *const fn (*anyopaque) void,
        activate_with: *const fn (*anyopaque, token: []const u8) void,
        request_attention: *const fn (*anyopaque) void,
        start_move: *const fn (*anyopaque) void,
        show_menu: *const fn (*anyopaque, x: f32, y: f32) void,
        set_icon: *const fn (*anyopaque, ?*const Source) bool,
        read_clipboard: *const fn (*anyopaque) u32,
        write_clipboard: *const fn (*anyopaque, []const u8) bool,
        /// Send `fd_ready` events for it, or stop that.
        watch: *const fn (*anyopaque, fd: std.posix.fd_t, on: bool) bool,
    };
};
