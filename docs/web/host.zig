//! Runs a demo from `docs/demos` in a web page. The page's script
//! (`docs/assets/zer0.js`) owns the canvas, the WebGL2 context and the clock;
//! this side owns the app. One instance of the module runs one demo.
//!
//! It is a `Stage`, as `src/design/desktop.zig` is for native windows, with the
//! page in the place of the window system.
const std = @import("std");
const z = @import("zer0");
const gpu = @import("gpu");
const demos = @import("demos").all;

const zer0 = z.engine;
const allocator = std.heap.c_allocator;

pub const zer0_default_fonts: []const zer0.FontFace = &.{
    .{ .family = "Adwaita Sans", .bytes = @embedFile("sans.ttf") },
    .{ .family = "monospace", .bytes = @embedFile("mono.ttf") },
};

const page = struct {
    extern "page" fn copy(text: [*]const u8, len: usize) void;
    extern "page" fn paste() void;
};

pub fn main() void {}

/// The site has no colour of its own, so neither have the surfaces in it. Any
/// app can do this, see `docs/pages/themes.md`.
const grey_dark = z.dark.with(.{ .name = "Docs dark", .colors = .{
    .background = 0x0e0e0e,
    .surface = 0x1b1b1b,
    .border = 0x3a3a3a,
    .text = 0xf3f3f3,
    .muted = 0xa0a0a0,
} });
const grey_light = z.light.with(.{ .name = "Docs light", .colors = .{
    .background = 0xfcfcfc,
    .surface = 0xf2f2f2,
    .border = 0xcfcfcf,
    .text = 0x141414,
    .muted = 0x5c5c5c,
} });

const Open = *const fn (*z.Application) anyerror!*z.Window;

const openers = blk: {
    var list: [demos.len]struct { name: []const u8, open: Open } = undefined;
    for (demos, &list) |d, *to| to.* = .{ .name = d.name, .open = opener(d.file.App) };
    break :blk list;
};

fn opener(comptime App: type) Open {
    return struct {
        fn open(to: *z.Application) anyerror!*z.Window {
            const root = try allocator.create(App);
            errdefer allocator.destroy(root);
            root.* = .{};
            return to.open(root, .{});
        }
    }.open;
}

const Runtime = zer0.app.UiRuntime(zer0.Host);

var app: z.Application = undefined;
var demo: ?*Runtime = null;
var dev: gpu.Device = undefined;
var size: zer0.Size = .init(1, 1);
var pixels: [2]u32 = .{ 1, 1 };
var now_ns: i64 = 0;
var reduce_motion = false;

const stage: z.Application.Stage = .{ .open = open };

/// A page has room for one window.
fn open(window: *z.Window) anyerror!void {
    if (demo != null) return error.OneWindowOnly;
    const r = try Runtime.createWith(allocator, std.Io.failing, &dev, 1, size, window);
    errdefer r.destroy();
    r.fields.set_clip_fn = copy;
    r.fields.request_clip_fn = paste;
    demo = r;
}

fn copy(_: ?*anyopaque, text: []const u8) void {
    page.copy(text.ptr, text.len);
}

fn paste(_: ?*anyopaque) void {
    page.paste();
}

fn start(opens: Open, dark: bool) !void {
    zer0.setStage(&stage);
    app = .init(allocator, .{ .theme = themeOf(dark), .io = std.Io.failing });
    _ = try opens(&app);
    try tellAppearance(dark);
}

fn themeOf(dark: bool) *const z.Theme {
    return if (dark) &grey_dark else &grey_light;
}

fn setTheme(dark: bool) !void {
    app.setTheme(themeOf(dark));
    try tellAppearance(dark);
}

fn tellAppearance(dark: bool) !void {
    const r = demo orelse return;
    const theme: zer0.os.Theme = if (dark) .dark else .light;
    try r.handleSystemThemeChanged(theme);
    try r.handleAppearanceChanged(.{ .theme = theme, .reduce_motion = reduce_motion }, false);
    r.needs_paint = true;
}

fn busy(r: *Runtime) bool {
    return r.needs_paint or r.scheduler.hasDirty() or r.motions.needsFrame();
}

fn frame(r: *Runtime, now_ms: f64) !f64 {
    const next: i64 = @intFromFloat(now_ms * std.time.ns_per_ms);
    const dt = @as(f64, @floatFromInt(@max(0, next - now_ns))) / std.time.ns_per_s;
    now_ns = next;
    const now: zer0.core.time.Instant = .fromNs(now_ns);
    try r.pump(now);
    if (busy(r)) {
        try r.announceFrame();
        const scale = @as(f64, @floatFromInt(pixels[0])) / size.width;
        const prepared = try r.prepareFrame(now, dt, scale, .{
            .color_format = .rgba8,
            .depth_format = .none,
            .sample_count = 1,
        }, pixels[0], pixels[1], .{ .r = 0, .g = 0, .b = 0, .a = 0 });
        r.uploadTextures();
        r.renderer.executePass(prepared, .{ .swapchain = .{
            .width = pixels[0],
            .height = pixels[1],
            .sample_count = 1,
            .color_format = .rgba8,
            .depth_format = .none,
            .native = .{ .gl = .{} },
        } }, true);
        r.promoteCandidate();
    }
    if (busy(r)) return 0;
    return if (r.nextWake(now)) |ns| @as(f64, @floatFromInt(ns)) / std.time.ns_per_ms else -1;
}

fn failed(what: []const u8, err: anyerror) void {
    std.debug.print("zer0 demo: {s}: {s}\n", .{ what, @errorName(err) });
}

export fn zer0_alloc(len: usize) ?[*]u8 {
    return (allocator.alloc(u8, len) catch return null).ptr;
}
export fn zer0_free(ptr: [*]u8, len: usize) void {
    allocator.free(ptr[0..len]);
}

/// Start the demo called `name`, without motion when `still`. False when there is none or it fails.
export fn zer0_start(name: [*]const u8, len: usize, width: f32, height: f32, px_w: u32, px_h: u32, dark: bool, still: bool) bool {
    reduce_motion = still;
    size = .init(width, height);
    pixels = .{ px_w, px_h };
    dev = gpu.Device.init(allocator, .{
        .backend = .{ .gles = .{ .get_proc_address = gpu.web.glProcAddress } },
        .defaults = .{ .color_format = .rgba8, .depth_format = .none },
    }) catch |err| {
        failed("WebGL2", err);
        return false;
    };
    for (openers) |known| {
        if (!std.mem.eql(u8, known.name, name[0..len])) continue;
        start(known.open, dark) catch |err| {
            failed(known.name, err);
            return false;
        };
        return true;
    }
    return false;
}

/// One turn of the loop: draws if there is something new. Returns the
/// milliseconds until there is more to do, -1 to sleep until the next input,
/// -2 when the demo failed.
export fn zer0_frame(now_ms: f64) f64 {
    const d = demo orelse return -1;
    return frame(d, now_ms) catch |err| {
        failed("frame", err);
        return -2;
    };
}

export fn zer0_resize(width: f32, height: f32, px_w: u32, px_h: u32) void {
    size = .init(width, height);
    pixels = .{ px_w, px_h };
    const d = demo orelse return;
    d.setViewport(size);
    d.needs_paint = true;
}

const Mods = packed struct(u32) { shift: bool, ctrl: bool, alt: bool, super: bool, repeat: bool, _: u27 };

/// `kind`: 0 move, 1 down, 2 up, 3 wheel (`a`, `b` in notches), 4 cancel.
export fn zer0_pointer(kind: u32, x: f32, y: f32, button: u8, clicks: u8, a: f32, b: f32, mods: Mods, touch: bool) void {
    const d = demo orelse return;
    d.handlePointer(.{
        .kind = switch (kind) {
            0 => .move,
            1 => .down,
            2 => .up,
            3 => .wheel,
            else => .cancel,
        },
        .position = .init(x, y),
        .button = switch (button) {
            1 => zer0.ui.input_router.PointerButton.middle,
            2 => zer0.ui.input_router.PointerButton.right,
            else => zer0.ui.input_router.PointerButton.left,
        },
        .clicks = clicks,
        .wheel_dx = a,
        .wheel_dy = b,
        .wheel_steps_x = a,
        .wheel_steps_y = b,
        .source = if (touch) .touch else .mouse,
        .shift = mods.shift,
        .ctrl = mods.ctrl,
        .alt = mods.alt,
        .super = mods.super,
        .timestamp_ns = now_ns,
    }) catch |err| failed("pointer", err);
}

export fn zer0_leave() void {
    if (demo) |d| d.handlePointerLeave();
}

/// `name` is a `zer0.Key` tag, such as `arrow_down`.
export fn zer0_key(name: [*]const u8, len: usize, down: bool, mods: Mods) void {
    const d = demo orelse return;
    const code = std.meta.stringToEnum(zer0.core.keys.Key, name[0..len]) orelse return;
    d.handleKey(.{
        .code = code,
        .down = down,
        .repeat = mods.repeat,
        .shift = mods.shift,
        .ctrl = mods.ctrl,
        .alt = mods.alt,
        .super = mods.super,
        .timestamp_ns = now_ns,
    }) catch |err| failed("key", err);
}

export fn zer0_char(cp: u32) void {
    const d = demo orelse return;
    var letter: [4]u8 = undefined;
    const code = std.math.cast(u21, cp) orelse return;
    const len = std.unicode.utf8Encode(code, &letter) catch return;
    d.handleText(letter[0..len]) catch |err| failed("text", err);
}

export fn zer0_paste(text: [*]const u8, len: usize) void {
    const d = demo orelse return;
    d.handlePasteText(text[0..len]) catch |err| failed("paste", err);
}

export fn zer0_focus(focused: bool) void {
    const d = demo orelse return;
    if (focused) d.handleWindowFocused() else d.handleWindowUnfocused();
}

export fn zer0_dark(on: bool) void {
    if (demo != null) setTheme(on) catch |err| failed("theme", err);
}

/// A `zer0.ui.props.CursorShape`, as its number.
export fn zer0_cursor() u8 {
    return if (demo) |d| @backingInt(d.cursorShape()) else 0;
}

/// Whether a text field has the focus, for on-screen keyboards.
export fn zer0_typing() bool {
    return if (demo) |d| d.isInputFocused() else false;
}
