//! Windows on the desktop, over the engine.
const std = @import("std");
const core = @import("../core/root.zig");
const os = @import("../os/root.zig");
const engine_mod = @import("../app/application.zig");
const application = @import("application.zig");
const screen = @import("screen.zig");
const types = @import("../app/types.zig");
const window_icon = @import("window_icon.zig");
const Source = @import("source.zig").Source;

const log = std.log.scoped(.zer0);

const Application = application.Application;
const Window = application.Window;

pub const stage: Application.Stage = .{
    .open = open,
    .run = run,
    .deinit = deinit,
    .register_material = registerMaterial,
    .appearance = appearance,
    .displays = displays,
};

fn engineOf(app: *Application) ?*engine_mod.Application {
    return @ptrCast(@alignCast(app.engine));
}

/// Nothing is connected to before something needs it.
fn connect(app: *Application) !*engine_mod.Application {
    if (engineOf(app)) |engine| return engine;
    const engine = try engine_mod.Application.init(app.gpa, try app.ioOf(), .{
        .app_id = app.options.app_id,
    });
    app.engine = engine;
    return engine;
}

fn open(window: *Window) anyerror!void {
    const engine = try connect(window.app);
    var options = window.engineOptions();
    if (window.options.parent) |parent| {
        if (parent.frame) |frame_of| options.parent = of(frame_of.ctx).window.id;
    }
    askEnvironment(&options);
    const icon = if (window.options.icon) |from| readIcon(window.app, from) else null;
    defer if (icon) |image| image.deinit(window.app.gpa);
    if (icon) |*image| options.icon = image[0..1];
    _ = try engine.open(application.Host, window, options);
}

/// An app works without its icon, so one that cannot be read is only logged.
fn readIcon(app: *Application, from: Source) ?os.Image {
    const io = app.ioOf() catch return null;
    return window_icon.read(app.gpa, io, from) catch |err| {
        log.err("cannot read the window icon: {s}", .{@errorName(err)});
        return null;
    };
}

/// What is useful when looking into an app, without a change to it:
/// `ZER0_SMOKE` draws a few frames and ends, `ZER0_TRACE` prints what each
/// frame did, `ZER0_PROFILE` where its time went, and `ZER0_LOSE_DEVICE`
/// takes the graphics card away after two frames.
fn askEnvironment(options: *types.WindowOptions) void {
    options.trace = isSet("ZER0_TRACE");
    options.profile = isSet("ZER0_PROFILE");
    if (isSet("ZER0_SMOKE")) options.frame_limit = 3;
    if (!isSet("ZER0_LOSE_DEVICE")) return;
    options.lose_device_after = 2;
    if (options.frame_limit != null) options.frame_limit = 6;
}

fn isSet(name: [:0]const u8) bool {
    const value = std.c.getenv(name) orelse return false;
    return value[0] != 0 and !std.mem.eql(u8, std.mem.span(value), "0");
}

fn run(app: *Application) anyerror!void {
    if (engineOf(app)) |engine| try engine.run();
}

fn deinit(app: *Application) void {
    if (engineOf(app)) |engine| engine.deinit();
    app.engine = null;
}

fn registerMaterial(
    app: *Application,
    material: application.Material,
) anyerror!application.MaterialId {
    return (try connect(app)).registerMaterial(material);
}

fn appearance(app: *Application) os.Appearance {
    const engine = connect(app) catch return .{};
    return engine.platform.appearance();
}

fn displays(app: *Application) []const os.Display {
    const engine = connect(app) catch return &.{};
    return engine.platform.displays();
}

pub fn frameOf(window: *engine_mod.AppWindow) screen.Frame {
    return .{ .ctx = window, .calls = &frame };
}

const frame: screen.Frame.Calls = .{
    .close = close,
    .set_title = setTitle,
    .resize = resize,
    .size = size,
    .scale = scale,
    .is_focused = isFocused,
    .blurs_behind = blursBehind,
    .set_blur_behind = setBlurBehind,
    .move_to = moveTo,
    .set_visible = setVisible,
    .start_resize = startResize,
    .mode = mode,
    .set_mode = setMode,
    .draws_frame = drawsFrame,
    .activate = activate,
    .activate_with = activateWith,
    .request_attention = requestAttention,
    .start_move = startMove,
    .show_menu = showMenu,
    .set_icon = setIcon,
    .read_clipboard = readClipboard,
    .write_clipboard = writeClipboard,
    .watch = watch,
};

fn of(raw: *anyopaque) *engine_mod.AppWindow {
    return @ptrCast(@alignCast(raw));
}

fn close(raw: *anyopaque) void {
    of(raw).close();
}

fn setTitle(raw: *anyopaque, title: []const u8) void {
    of(raw).setTitle(title);
}

fn resize(raw: *anyopaque, width: u16, height: u16) void {
    of(raw).window.setSize(.{ .width = width, .height = height });
}

fn size(raw: *anyopaque) core.geometry.Size {
    const logical = of(raw).window.logicalSize();
    return .init(logical.width, logical.height);
}

fn scale(raw: *anyopaque) f32 {
    return of(raw).window.scale();
}

fn isFocused(raw: *anyopaque) bool {
    return of(raw).window.isFocused();
}

fn blursBehind(raw: *anyopaque) bool {
    return of(raw).window.blursBehind();
}

fn setBlurBehind(raw: *anyopaque, on: bool) void {
    of(raw).window.setBlurBehind(on);
}

fn moveTo(raw: *anyopaque, x: f32, y: f32) void {
    of(raw).window.setPosition(.{ .x = x, .y = y });
}

fn setVisible(raw: *anyopaque, visible: bool) void {
    of(raw).window.setVisible(visible);
}

fn startResize(raw: *anyopaque, edge: os.ResizeEdge) void {
    of(raw).window.startResize(edge);
}

fn mode(raw: *anyopaque) os.WindowMode {
    return of(raw).mode();
}

fn setMode(raw: *anyopaque, wanted: os.WindowMode) void {
    of(raw).setMode(wanted);
}

fn drawsFrame(raw: *anyopaque) bool {
    return of(raw).drawsFrame();
}

fn activate(raw: *anyopaque) void {
    of(raw).window.activate();
}

fn activateWith(raw: *anyopaque, token: []const u8) void {
    of(raw).window.activateWith(token);
}

fn startMove(raw: *anyopaque) void {
    of(raw).window.startMove();
}

fn showMenu(raw: *anyopaque, x: f32, y: f32) void {
    of(raw).window.showWindowMenu(.{ .x = x, .y = y });
}

fn setIcon(raw: *anyopaque, source: ?*const Source) bool {
    const engine = of(raw);
    const from = source orelse {
        engine.window.setIcon(&.{}) catch return false;
        return true;
    };
    const gpa = engine.application.allocator;
    const image = window_icon.read(gpa, engine.application.io, from.*) catch return false;
    defer image.deinit(gpa);
    engine.window.setIcon(&.{image}) catch return false;
    return true;
}

fn requestAttention(raw: *anyopaque) void {
    of(raw).window.requestAttention();
}

fn readClipboard(raw: *anyopaque) u32 {
    return of(raw).application.platform.readClipboardText(.clipboard);
}

fn writeClipboard(raw: *anyopaque, text: []const u8) bool {
    of(raw).application.platform.setClipboardText(.clipboard, text) catch return false;
    return true;
}

fn watch(raw: *anyopaque, fd: std.posix.fd_t, on: bool) bool {
    const platform = of(raw).application.platform;
    if (on) platform.watchFd(fd) catch return false else platform.unwatchFd(fd);
    return true;
}
