//! Runs a demo from `docs/demos` in a web page. The page's script
//! (`docs/assets/zer0.js`) owns the canvas, the WebGL2 context and the clock;
//! this side owns the app. One instance of the module runs one demo.
//!
//! It does what `src/app/application.zig` does for a native window, with the
//! page in the place of the window system.
const std = @import("std");
const zer0 = @import("zer0");
const gpu = @import("gpu");
const demos = @import("demos").all;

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

const abi = zer0.hmr.abi;
const Vtable = abi.GuestVTable;

/// Any demo, behind the table hot reload uses. One runtime then serves all of
/// them, which keeps the module small and quick to build.
const App = struct {
    guest: *const Vtable,
    ptr: *anyopaque,
    gpa: std.mem.Allocator,

    pub const Action = abi.OpaqueAction;

    pub fn initWith(gpa: std.mem.Allocator, graph: *zer0.reactive.Graph, guest: *const Vtable) !App {
        var ptr: ?*anyopaque = null;
        var why: [128]u8 = undefined;
        var len: usize = 0;
        if (guest.create(&gpa, graph, &ptr, &why, why.len, &len) != 0) {
            std.debug.print("zer0 demo: init: {s}\n", .{why[0..len]});
            return error.DemoFailed;
        }
        return .{ .guest = guest, .ptr = ptr.?, .gpa = gpa };
    }

    pub fn deinit(self: *App) void {
        self.guest.destroy(&self.gpa, self.ptr);
    }

    pub fn view(self: *App, v: *zer0.View(Action)) !void {
        v.staged.nodes.items[v.parent_index].theme_id = page_theme;
        var why: [128]u8 = undefined;
        var len: usize = 0;
        if (self.guest.view(self.ptr, v.staged, v.graph, v.diagnostic, v.recorder.ctx, v.recorder.record_fn, &why, why.len, &len) != 0) {
            std.debug.print("zer0 demo: view: {s}\n", .{why[0..len]});
            return error.DemoFailed;
        }
    }

    pub fn onAction(self: *App, act: Action) !void {
        try ok(self.guest.on_action(self.ptr, &act.bytes, act.len));
    }

    /// A control's new value, for the demo to put into its own action.
    pub fn forwardPayload(self: *App, act: Action, value: anytype) !void {
        const g = self.guest;
        const T = @TypeOf(value);
        try ok(switch (T) {
            f32 => g.on_value_change.?(self.ptr, &act.bytes, act.len, value),
            f64 => g.on_number_change.?(self.ptr, &act.bytes, act.len, value),
            u32 => g.on_index_change.?(self.ptr, &act.bytes, act.len, value),
            []const u8 => g.on_text_change.?(self.ptr, &act.bytes, act.len, value.ptr, value.len),
            zer0.core.color.Rgba => g.on_color_change.?(self.ptr, &act.bytes, act.len, &.{ value.r, value.g, value.b, value.a }),
            zer0.ui.node_input.PointerInfo => g.on_pointer_info.?(self.ptr, &act.bytes, act.len, &value),
            zer0.ui.node_input.KeyInfo => g.on_key_info.?(self.ptr, &act.bytes, act.len, &value),
            zer0.ui.virtual_list.ListRange => g.on_list_range.?(self.ptr, &act.bytes, act.len, &value),
            else => g.on_struct_change.?(self.ptr, &act.bytes, act.len, abi.payloadKind(T), std.mem.asBytes(&value), @sizeOf(T)),
        });
    }

    pub fn onStart(self: *App, handle: zer0.app.Ui(Action)) !void {
        if (self.guest.on_start) |on_start| try ok(on_start(self.ptr, handle.core));
    }

    pub fn onKeyEvent(self: *App, ev: zer0.KeyEvent) !bool {
        const on_key = self.guest.on_key_event orelse return false;
        var handled = false;
        try ok(on_key(self.ptr, &ev, &handled));
        return handled;
    }

    pub fn onSystemThemeChanged(self: *App, theme: zer0.os.Theme) !void {
        if (self.guest.on_system_theme_changed) |changed| try ok(changed(self.ptr, @backingInt(theme)));
    }

    pub fn onAppearanceChanged(self: *App, a: zer0.os.Appearance) !void {
        if (self.guest.on_appearance_changed) |changed| try ok(changed(self.ptr, &.{
            .theme = @backingInt(a.theme),
            .has_accent = a.accent != null,
            .high_contrast = a.high_contrast,
            .reduce_motion = a.reduce_motion,
            .accent = a.accent orelse @splat(0),
            .reduce_transparency = a.reduce_transparency,
            .text_scale = a.text_scale,
        }));
    }

    fn ok(status: i32) !void {
        if (status != 0) return error.DemoFailed;
    }
};

/// Hooks `App` passes on. A demo with another would be shown not working.
const passed_on = .{ "onAction", "onStart", "onKeyEvent", "onSystemThemeChanged", "onAppearanceChanged" };

const guests = blk: {
    @setEvalBranchQuota(100_000);
    var list: [demos.len]struct { name: []const u8, guest: *const Vtable } = undefined;
    for (demos, &list) |d, *g| {
        for (@typeInfo(d.file.App).@"struct".decl_names) |decl| {
            if (!std.mem.startsWith(u8, decl, "on")) continue;
            for (passed_on) |known| {
                if (std.mem.eql(u8, known, decl)) break;
            } else @compileError("docs/demos/" ++ d.name ++ ".zig: docs/web/host.zig does not pass on " ++ decl);
        }
        g.* = .{ .name = d.name, .guest = &zer0.hmr.guest.Guest(d.file.App, .{}).vtable };
    }
    break :blk list;
};

const Runtime = zer0.app.UiRuntime(App);

/// The site has no colour of its own, so neither have the surfaces in it. Any
/// app can do this, see `docs/pages/styling.md`.
const greys_dark = greys(.{ 0x0e0e0e, 0x1b1b1b, 0x2b2b2b, 0x3a3a3a, 0xf3f3f3, 0xa0a0a0, 0x6e6e6e, 0x151515, 0x333333, 0x191919 });
const greys_light = greys(.{ 0xfcfcfc, 0xf2f2f2, 0xe4e4e4, 0xcfcfcf, 0x141414, 0x5c5c5c, 0x9b9b9b, 0xffffff, 0xd4d4d4, 0xf1f1f1 });

fn greys(hex: [10]u24) [10]zer0.ui.style_tokens.TokenDef {
    const t = zer0.ui.style_tokens.builtin_tokens;
    const ids = [10]zer0.ui.ids.StyleTokenId{ t.background, t.surface, t.surface_raised, t.subtle_border, t.foreground, t.muted_foreground, t.text_disabled, t.input_bg, t.track_bg, t.stripe };
    var out: [10]zer0.ui.style_tokens.TokenDef = undefined;
    for (&out, ids, hex) |*def, id, c| def.* = .{ .id = id, .value = .{ .color = .rgbHex(c, 1) } };
    return out;
}

var demo: ?*Runtime = null;
var dev: gpu.Device = undefined;
var size: zer0.Size = .init(1, 1);
var pixels: [2]u32 = .{ 1, 1 };
var now_ns: i64 = 0;
var reduce_motion = false;
/// Sits on the root, above the demo's own: apps start out dark.
var page_theme = zer0.dark_theme;

fn copy(_: ?*anyopaque, text: []const u8) void {
    page.copy(text.ptr, text.len);
}

fn paste(_: ?*anyopaque) void {
    page.paste();
}

fn start(guest: *const Vtable, dark: bool) !void {
    const r = try Runtime.createWith(allocator, std.Io.failing, &dev, 1, size, guest);
    errdefer r.destroy();
    r.fields.set_clip_fn = copy;
    r.fields.request_clip_fn = paste;
    r.handle().defineTokens(&greys_dark, &greys_light);
    try setTheme(r, dark);
    demo = r;
}

fn setTheme(r: *Runtime, dark: bool) !void {
    page_theme = if (dark) zer0.dark_theme else zer0.light_theme;
    r.host.tree.getProps(r.host.tree.root_id).?.theme_id = page_theme;
    // Applies the theme to everything again.
    r.handle().setDensity(.comfortable);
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
        const scale = @as(f64, @floatFromInt(pixels[0])) / size.width;
        const prepared = try r.prepareFrame(now, dt, scale, .{ .color_format = .rgba8, .depth_format = .none, .sample_count = 1 }, pixels[0], pixels[1], .{ .r = 0, .g = 0, .b = 0, .a = 0 });
        r.text.syncAtlasToGpu();
        r.renderer.executePass(prepared, .{ .swapchain = .{ .width = pixels[0], .height = pixels[1], .sample_count = 1, .color_format = .rgba8, .depth_format = .none, .native = .{ .gl = .{} } } }, true);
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
    for (guests) |g| {
        if (!std.mem.eql(u8, g.name, name[0..len])) continue;
        start(g.guest, dark) catch |err| {
            failed(g.name, err);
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
    d.handleChar(std.math.cast(u21, cp) orelse return) catch |err| failed("text", err);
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
    if (demo) |d| setTheme(d, on) catch |err| failed("theme", err);
}

/// A `zer0.ui.props.CursorShape`, as its number.
export fn zer0_cursor() u8 {
    return if (demo) |d| @backingInt(d.cursorShape()) else 0;
}

/// Whether a text field has the focus, for on-screen keyboards.
export fn zer0_typing() bool {
    return if (demo) |d| d.isInputFocused() else false;
}
