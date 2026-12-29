//! wayland backend for `zer0.os`. Placeholder until the backend lands: every
//! entry point of the backend contract (see ../BACKENDS.md) exists so the
//! rest of the library compiles.
const std = @import("std");
const os = @import("../root.zig");
const types = @import("../types.zig");
const sys = @import("sys.zig");

pub const Platform = struct {
    core: *os.Platform,

    pub fn init(core: *os.Platform) !*Platform {
        _ = core;
        return error.NoDisplay;
    }
    pub fn deinit(self: *Platform) void {
        self.core.allocator.destroy(self);
    }
    pub fn pump(self: *Platform, timeout_ns: ?u64, extra: []sys.pollfd) void {
        _ = self;
        _ = sys.pollFds(extra, timeout_ns);
    }
    pub fn displays(self: *Platform) []const types.Display {
        _ = self;
        return &.{};
    }
    pub fn setClipboard(self: *Platform, target: types.ClipboardTarget, items: []const types.ClipboardItem) !void {
        _ = self;
        _ = target;
        _ = items;
    }
    pub fn readClipboard(self: *Platform, target: types.ClipboardTarget, mime: []const u8, request: u32) void {
        self.core.push(.{ .data = .{ .clipboard_data = .{ .request = request, .target = target, .mime = mime, .bytes = null } } });
    }
    pub fn clipboardMimes(self: *Platform, target: types.ClipboardTarget) []const []const u8 {
        _ = self;
        _ = target;
        return &.{};
    }
};

pub const Window = struct {
    plat: *Platform,
    win: *os.Window,

    pub fn create(plat: *Platform, win: *os.Window, options: types.WindowOptions) !*Window {
        _ = plat;
        _ = win;
        _ = options;
        return error.NoDisplay;
    }
    pub fn destroy(self: *Window) void {
        self.plat.core.allocator.destroy(self);
    }
    pub fn nativeSurface(self: *Window) types.NativeSurface {
        _ = self;
        return .none;
    }
    pub fn setTitle(self: *Window, title: []const u8) void {
        _ = self;
        _ = title;
    }
    pub fn setSize(self: *Window, size: types.LogicalSize) void {
        _ = self;
        _ = size;
    }
    pub fn setMinSize(self: *Window, size: ?types.LogicalSize) void {
        _ = self;
        _ = size;
    }
    pub fn setMaxSize(self: *Window, size: ?types.LogicalSize) void {
        _ = self;
        _ = size;
    }
    pub fn setPosition(self: *Window, pos: types.LogicalPoint) void {
        _ = self;
        _ = pos;
    }
    pub fn setResizable(self: *Window, resizable: bool) void {
        _ = self;
        _ = resizable;
    }
    pub fn setDecorations(self: *Window, decorations: types.Decorations) void {
        _ = self;
        _ = decorations;
    }
    pub fn setMode(self: *Window, mode: types.WindowMode) void {
        _ = self;
        _ = mode;
    }
    pub fn setVisible(self: *Window, visible: bool) void {
        _ = self;
        _ = visible;
    }
    pub fn setAlwaysOnTop(self: *Window, on_top: bool) void {
        _ = self;
        _ = on_top;
    }
    pub fn setOpacity(self: *Window, opacity: f32) void {
        _ = self;
        _ = opacity;
    }
    pub fn setCursor(self: *Window, cursor: types.Cursor) void {
        _ = self;
        _ = cursor;
    }
    pub fn setCursorVisible(self: *Window, visible: bool) void {
        _ = self;
        _ = visible;
    }
    pub fn setPointerLock(self: *Window, lock: types.PointerLock) bool {
        _ = self;
        _ = lock;
        return false;
    }
    pub fn warpPointer(self: *Window, pos: types.LogicalPoint) void {
        _ = self;
        _ = pos;
    }
    pub fn startMove(self: *Window) void {
        _ = self;
    }
    pub fn startResize(self: *Window, edge: types.ResizeEdge) void {
        _ = self;
        _ = edge;
    }
    pub fn showWindowMenu(self: *Window, pos: types.LogicalPoint) void {
        _ = self;
        _ = pos;
    }
    pub fn requestAttention(self: *Window) void {
        _ = self;
    }
    pub fn activate(self: *Window) void {
        _ = self;
    }
    pub fn setTextInput(self: *Window, state: ?types.TextInputState) void {
        _ = self;
        _ = state;
    }
    pub fn requestFrame(self: *Window) void {
        _ = self;
    }
    pub fn setParent(self: *Window, parent: ?*os.Window) void {
        _ = self;
        _ = parent;
    }
};
