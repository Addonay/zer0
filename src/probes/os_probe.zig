//! `zig build os-probe -- [options]`: open one window with `zer0.os` and print
//! every event as one line, for scripted backend checks under Xvfb or a
//! headless Wayland compositor.
//!
//!   --backend wayland|x11|headless   force a backend
//!   --ms N                           exit after N milliseconds (default 3000)
//!   --clip-set TEXT                  own the clipboard with TEXT
//!   --clip-get                       read the clipboard once mapped
//!   --primary                        use the primary selection instead
//!   --title TEXT                     window title
//!   --size WxH                       logical size
//!   --frames                         request a frame after every frame
//!   --text-input                     enable the input method
//!   --no-decorations                 ask for an undecorated window
//!   --vulkan                         present frames through a Vulkan swapchain
//!   --transparent                    ask for an alpha-capable window
//!   --blur                           blur what is behind it, and print whether that works
//!   --radius N                       round corners of N logical pixels
//!   --lock locked|confined           constrain the pointer once mapped or entered
//!   --mode MODE                      initial normal|maximized|fullscreen|minimized
//!   --set-mode MODE                  change the mode after the first frame
//!   --set-title TEXT                 change the title after the first frame
//!   --set-decorations system|none    change the decorations after the first frame
//!   --icon                           two window icons, 16x16 and 32x16
//!   --cursor SHAPE                   the pointer shape
//!   --cursor-image                   a 16x16 red pointer image with hot spot 3,5
//!   --hide-show                      hide the window after 400 ms, show it 400 ms later
//!   --hidden                         create the window hidden, show it after 400 ms
//!   --clip-lazy                      own the clipboard with text and an application
//!                                    type that are made when asked for
//!   --drag-source                    left press drags a file URI, text and an
//!                                    application type, made when asked for
//!   --drag-move                      with --drag-source, allow and prefer a move
//!   --drop-custom                    prefer application/x-zer0 in drops
//!   --drop-action ACTION             answer drags with none|copy|move
//!   --clip-file PATH                 own the clipboard with a file's bytes
//!   --press-actions                  left press: startMove, right: startResize,
//!                                    middle: showWindowMenu, requestAttention, activate
const std = @import("std");
const zer0 = @import("zer0").engine;
const gpu = @import("gpu");
const os = zer0.os;

/// Clears the window through zer0's Vulkan swapchain, so compositors that
/// map a surface only once it has content (Wayland) show and focus it.
const Presenter = struct {
    ctx: gpu.vulkan.Context,
    swapchain: gpu.vulkan.WindowSwapchain,
    dev: gpu.Device,

    fn create(gpa: std.mem.Allocator, win: *os.Window, transparent: bool) !*Presenter {
        const native: gpu.vulkan.NativeSurface = switch (win.nativeSurface()) {
            .wayland => |w| .{ .wayland = .{ .display = w.display, .surface = w.surface } },
            .x11 => |x| .{ .x11 = .{ .display = x.display, .window = x.window } },
            .none => return error.NoNativeSurface,
        };
        const self = try gpa.create(Presenter);
        errdefer gpa.destroy(self);
        self.ctx = try gpu.vulkan.Context.init(if (native == .wayland) .wayland else .x11, .any);
        errdefer self.ctx.deinit();
        const px = win.pixelSize();
        self.swapchain = try gpu.vulkan.WindowSwapchain.init(&self.ctx, native, px.width, px.height, .{ .externally_paced = true, .transparent = transparent });
        errdefer self.swapchain.deinit();
        self.dev = try gpu.Device.init(gpa, .{ .backend = self.ctx.device_options(), .defaults = .{ .color_format = self.swapchain.color_format, .depth_format = .depth } });
        return self;
    }

    fn draw(self: *Presenter, win: *os.Window) void {
        const px = win.pixelSize();
        const image = (self.swapchain.acquire(px.width, px.height) catch return) orelse return;
        var pass = self.dev.beginPass(.{ .target = .{ .swapchain = image }, .colors = &.{.{ .load = .{ .clear = .{ 0.1, 0.2, 0.3, 1 } } }} });
        pass.end();
        self.dev.commit();
        self.swapchain.present() catch {};
    }

    fn destroy(self: *Presenter, gpa: std.mem.Allocator) void {
        self.ctx.wait_idle();
        self.dev.deinit();
        self.swapchain.deinit();
        self.ctx.deinit();
        gpa.destroy(self);
    }
};

pub fn main(init: std.process.Init) !void {
    const gpa = init.gpa;
    var args = try init.minimal.args.iterateAllocator(gpa);
    defer args.deinit();
    _ = args.next();
    var backend: ?os.Backend = null;
    var ms: u64 = 3000;
    var clip_set: ?[]const u8 = null;
    var clip_get = false;
    var target: os.ClipboardTarget = .clipboard;
    var title: []const u8 = "zer0 os probe";
    var size: os.LogicalSize = .{ .width = 480, .height = 320 };
    var frames = false;
    var text_input = false;
    var decorations: os.Decorations = .system;
    var vulkan = false;
    var transparent = false;
    var blur = false;
    var radius: f32 = 0;
    var lock: os.PointerLock = .none;
    var mode: os.WindowMode = .normal;
    var set_mode: ?os.WindowMode = null;
    var set_title: ?[]const u8 = null;
    var set_decorations: ?os.Decorations = null;
    var clip_file: ?[]const u8 = null;
    var press_actions = false;
    var icon = false;
    var clip_lazy = false;
    var drag_source = false;
    var drag_move = false;
    var drop_custom = false;
    var drop_action: ?os.DragAction = null;
    var cursor: ?os.Cursor = null;
    var cursor_image = false;
    var hidden = false;
    var hide_at: u64 = std.math.maxInt(u64);
    var show_at: u64 = std.math.maxInt(u64);
    while (args.next()) |a| {
        if (std.mem.eql(u8, a, "--backend")) {
            backend = std.meta.stringToEnum(os.Backend, args.next() orelse return error.MissingValue) orelse return error.BadBackend;
        } else if (std.mem.eql(u8, a, "--ms")) {
            ms = try std.fmt.parseInt(u64, args.next() orelse return error.MissingValue, 10);
        } else if (std.mem.eql(u8, a, "--clip-set")) {
            clip_set = args.next() orelse return error.MissingValue;
        } else if (std.mem.eql(u8, a, "--clip-get")) {
            clip_get = true;
        } else if (std.mem.eql(u8, a, "--primary")) {
            target = .primary;
        } else if (std.mem.eql(u8, a, "--title")) {
            title = args.next() orelse return error.MissingValue;
        } else if (std.mem.eql(u8, a, "--size")) {
            const v = args.next() orelse return error.MissingValue;
            const x = std.mem.indexOfScalar(u8, v, 'x') orelse return error.BadSize;
            size = .{ .width = try std.fmt.parseFloat(f32, v[0..x]), .height = try std.fmt.parseFloat(f32, v[x + 1 ..]) };
        } else if (std.mem.eql(u8, a, "--frames")) {
            frames = true;
        } else if (std.mem.eql(u8, a, "--text-input")) {
            text_input = true;
        } else if (std.mem.eql(u8, a, "--lock")) {
            lock = std.meta.stringToEnum(os.PointerLock, args.next() orelse return error.MissingValue) orelse return error.BadLock;
        } else if (std.mem.eql(u8, a, "--vulkan")) {
            vulkan = true;
        } else if (std.mem.eql(u8, a, "--no-decorations")) {
            decorations = .none;
        } else if (std.mem.eql(u8, a, "--transparent")) {
            transparent = true;
        } else if (std.mem.eql(u8, a, "--blur")) {
            blur = true;
        } else if (std.mem.eql(u8, a, "--radius")) {
            radius = try std.fmt.parseFloat(f32, args.next().?);
        } else if (std.mem.eql(u8, a, "--mode")) {
            mode = std.meta.stringToEnum(os.WindowMode, args.next() orelse return error.MissingValue) orelse return error.BadMode;
        } else if (std.mem.eql(u8, a, "--set-mode")) {
            set_mode = std.meta.stringToEnum(os.WindowMode, args.next() orelse return error.MissingValue) orelse return error.BadMode;
        } else if (std.mem.eql(u8, a, "--set-title")) {
            set_title = args.next() orelse return error.MissingValue;
        } else if (std.mem.eql(u8, a, "--set-decorations")) {
            set_decorations = std.meta.stringToEnum(os.Decorations, args.next() orelse return error.MissingValue) orelse return error.BadDecorations;
        } else if (std.mem.eql(u8, a, "--clip-file")) {
            clip_file = args.next() orelse return error.MissingValue;
        } else if (std.mem.eql(u8, a, "--press-actions")) {
            press_actions = true;
        } else if (std.mem.eql(u8, a, "--clip-lazy")) {
            clip_lazy = true;
        } else if (std.mem.eql(u8, a, "--drag-source")) {
            drag_source = true;
        } else if (std.mem.eql(u8, a, "--drag-move")) {
            drag_move = true;
        } else if (std.mem.eql(u8, a, "--drop-custom")) {
            drop_custom = true;
        } else if (std.mem.eql(u8, a, "--drop-action")) {
            drop_action = std.meta.stringToEnum(os.DragAction, args.next() orelse return error.MissingValue) orelse return error.BadAction;
        } else if (std.mem.eql(u8, a, "--icon")) {
            icon = true;
        } else if (std.mem.eql(u8, a, "--cursor")) {
            cursor = std.meta.stringToEnum(os.Cursor, args.next() orelse return error.MissingValue) orelse return error.BadCursor;
        } else if (std.mem.eql(u8, a, "--cursor-image")) {
            cursor_image = true;
        } else if (std.mem.eql(u8, a, "--hide-show")) {
            hide_at = 400;
            show_at = 800;
        } else if (std.mem.eql(u8, a, "--hidden")) {
            hidden = true;
            show_at = 400;
        }
    }

    const plat = try os.Platform.init(.{ .allocator = gpa, .app_id = "dev.zer0.probe", .backend = backend });
    defer plat.deinit();
    const win = try plat.createWindow(.{ .title = title, .size = size, .decorations = decorations, .mode = mode, .transparent = transparent, .blur_behind = blur, .corner_radius = radius, .visible = !hidden });
    defer win.destroy();
    var out_buf: [4096]u8 = undefined;
    var fw = std.Io.File.stdout().writer(init.io, &out_buf);
    const out = &fw.interface;
    try out.print("backend {s}\n", .{@tagName(plat.backend())});
    for (plat.displays()) |d| {
        try out.print("display {d} {s} {d}x{d}@{d:.2} scale {d:.2} primary {} modes {d} mm {d}x{d}\n", .{ @backingInt(d.id), d.name, d.pixels.width, d.pixels.height, d.refreshHz(), d.scale, d.primary, d.modes.len, d.physical_mm[0], d.physical_mm[1] });
    }
    try out.print("theme {s}\n", .{@tagName(plat.theme())});
    try out.flush();
    if (clip_set) |text| try plat.setClipboardText(target, text);
    if (clip_file) |path| {
        const bytes = try std.Io.Dir.cwd().readFileAlloc(init.io, path, gpa, .limited(64 << 20));
        defer gpa.free(bytes);
        try plat.setClipboardText(target, bytes);
    }
    const presenter: ?*Presenter = if (vulkan) try Presenter.create(gpa, win, transparent) else null;
    defer if (presenter) |p| p.destroy(gpa);
    if (presenter) |p| try out.print("vulkan swapchain {s}\n", .{if (p.swapchain.composite_alpha == 1) "opaque" else "alpha"});
    if (text_input) win.setTextInput(.{ .area = .{ .x = 10, .y = 10, .width = 200, .height = 24 }, .caret = .{ .x = 12, .y = 12, .width = 1, .height = 20 } });

    var maker: Maker = .{ .out = out };
    if (clip_lazy) try plat.setClipboardLazy(target, &.{ .{ .mime = "application/x-zer0" }, .{ .mime = os.text_mime } }, maker.provider());
    if (drop_custom) try win.setDropTypes(&.{"application/x-zer0"});
    const red: [32 * 16][4]u8 = @splat(.{ 255, 0, 0, 255 });
    const pixels = std.mem.sliceAsBytes(&red);
    if (icon) try win.setIcon(&.{
        .{ .width = 16, .height = 16, .rgba = pixels[0 .. 16 * 16 * 4] },
        .{ .width = 32, .height = 16, .rgba = pixels },
    });
    if (cursor) |c| win.setCursor(c);
    if (cursor_image) try win.setCursorImage(.{ .image = .{ .width = 16, .height = 16, .rgba = pixels[0 .. 16 * 16 * 4] }, .hot_x = 3, .hot_y = 5 });

    const start = plat.now();
    const deadline = plat.now() + ms * std.time.ns_per_ms;
    var asked = false;
    var retried = false;
    var wait_change = false;
    while (true) {
        const t = plat.now();
        if (t >= deadline) break;
        const elapsed = (t - start) / std.time.ns_per_ms;
        if (elapsed >= hide_at) {
            hide_at = std.math.maxInt(u64);
            win.setVisible(false);
        } else if (elapsed >= show_at) {
            show_at = std.math.maxInt(u64);
            win.setVisible(true);
        }
        const due = @min(hide_at, show_at) -| elapsed;
        plat.pump(@min(deadline - t, @max(1, due) *| std.time.ns_per_ms));
        while (plat.next()) |ev| {
            try printEvent(out, ev);
            switch (ev.data) {
                .close_requested, .desktop_gone => {
                    try out.flush();
                    return;
                },
                .frame => {
                    if (blur) try out.print("blurs {}\n", .{win.blursBehind()});
                    if (frames or presenter != null) win.requestFrame();
                    if (presenter) |p| p.draw(win);
                    if (set_mode) |m| {
                        set_mode = null;
                        win.setMode(m);
                    }
                    if (set_title) |new_title| {
                        set_title = null;
                        win.setTitle(new_title);
                    }
                    if (set_decorations) |d| {
                        set_decorations = null;
                        win.setDecorations(d);
                    }
                },
                .visible => |v| if (v and !asked) {
                    asked = true;
                    if (clip_get) _ = plat.readClipboardText(target);
                    // X11 grants a lock as soon as the window is mapped.
                    if (lock != .none and win.setPointerLock(lock)) {
                        try out.print("lock {s} true\n", .{@tagName(lock)});
                        lock = .none;
                    }
                },
                .clipboard_data => |c| {
                    try out.writeAll("mimes");
                    for (plat.clipboardMimes(c.target)) |m| try out.print(" {s}", .{m});
                    try out.writeByte('\n');
                    // Wayland hands the selection over only once the window has focus.
                    if (c.bytes == null and !retried) {
                        retried = true;
                        wait_change = true;
                    }
                },
                // Wayland grants a lock only once the pointer is inside.
                .pointer_enter => if (lock != .none) {
                    try out.print("lock {s} {}\n", .{ @tagName(lock), win.setPointerLock(lock) });
                    lock = .none;
                },
                .drop => |d| if (d.phase == .enter) if (drop_action) |act| win.setDropAction(act),
                .pointer_button => |b| if (drag_source) {
                    if (b.down and b.button == .left) try win.startDrag(.{
                        .items = &.{ .{ .mime = os.types.uri_list_mime, .bytes = "file:///tmp/zer0%20drag.txt\r\n" }, .{ .mime = os.text_mime }, .{ .mime = "application/x-zer0" } },
                        .provider = maker.provider(),
                        .actions = .{ .copy = !drag_move, .move = drag_move },
                        .image = .{ .image = .{ .width = 16, .height = 16, .rgba = pixels[0 .. 16 * 16 * 4] }, .hot_x = 4, .hot_y = 4 },
                    });
                } else if (press_actions and b.down) switch (b.button) {
                    .left => win.startMove(),
                    .right => win.startResize(.bottom_right),
                    .middle => {
                        win.showWindowMenu(.{ .x = b.x, .y = b.y });
                        win.requestAttention();
                        win.activate();
                    },
                    else => {},
                },
                .clipboard_changed => |which| if (wait_change and which == target) {
                    wait_change = false;
                    _ = plat.readClipboardText(target);
                },
                else => {},
            }
        }
        try out.flush();
    }
    try out.print("state {d}x{d} pixels {d}x{d} scale {d:.2} focused {} client_decorated {}\n", .{
        win.logicalSize().width, win.logicalSize().height, win.pixelSize().width, win.pixelSize().height,
        win.scale(),             win.isFocused(),          win.clientDecorated(),
    });
    try out.flush();
}

/// Makes clipboard and drag data on request, and says so.
const Maker = struct {
    out: *std.Io.Writer,

    fn provider(self: *Maker) os.DataProvider {
        return .{ .context = self, .provide = provide, .release = release };
    }

    fn provide(ctx: ?*anyopaque, gpa: std.mem.Allocator, mime: []const u8) ?[]const u8 {
        const self: *Maker = @ptrCast(@alignCast(ctx.?));
        self.out.print("provide {s}\n", .{mime}) catch {};
        return std.fmt.allocPrint(gpa, "made {s}", .{mime}) catch null;
    }

    fn release(ctx: ?*anyopaque) void {
        const self: *Maker = @ptrCast(@alignCast(ctx.?));
        self.out.writeAll("release\n") catch {};
        self.out.flush() catch {};
    }
};

fn printEvent(out: *std.Io.Writer, ev: os.Event) !void {
    try out.print("event {s}", .{@tagName(ev.data)});
    switch (ev.data) {
        .resized => |r| try out.print(" {d}x{d} px {d}x{d} scale {d:.2}", .{ r.logical.width, r.logical.height, r.pixels.width, r.pixels.height, r.scale }),
        .focus, .visible, .decorations => |b| try out.print(" {}", .{b}),
        .pointer_enter, .pointer_motion, .moved => |p| try out.print(" {d:.1},{d:.1}", .{ p.x, p.y }),
        .relative_motion => |r| try out.print(" {d:.1},{d:.1}", .{ r.dx, r.dy }),
        .pointer_button => |b| try out.print(" {s} {s} clicks {d} at {d:.1},{d:.1}", .{ @tagName(b.button), if (b.down) "down" else "up", b.clicks, b.x, b.y }),
        .scroll => |s| try out.print(" dx {d:.2} dy {d:.2} steps {d:.2},{d:.2} {s} {s}", .{ s.dx, s.dy, s.steps_x, s.steps_y, @tagName(s.source), @tagName(s.phase) }),
        .key => |k| try out.print(" {s} physical {s} {s}{s} sym 0x{x} ctrl {} shift {}", .{ @tagName(k.key), @tagName(k.physical), if (k.down) "down" else "up", if (k.repeat) " repeat" else "", k.keysym, k.mods.ctrl, k.mods.shift }),
        .modifiers => |m| try out.print(" ctrl {} shift {} alt {} super {}", .{ m.ctrl, m.shift, m.alt, m.super }),
        .text => |t| try out.print(" \"{s}\"", .{t}),
        .preedit => |p| try out.print(" \"{s}\"", .{p.text}),
        .delete_surrounding => |d| try out.print(" {d},{d}", .{ d.before, d.after }),
        .mode => |m| try out.print(" {s}", .{@tagName(m)}),
        .clipboard_data => |c| if (c.bytes) |b| try out.print(" {s} \"{s}\"", .{ c.mime, b }) else try out.print(" {s} (none)", .{c.mime}),
        .clipboard_changed => |t| try out.print(" {s}", .{@tagName(t)}),
        .display_added, .display_removed, .display_changed, .window_display => |d| try out.print(" {d}", .{@backingInt(d)}),
        .drag_finished => |a| try out.print(" {s}", .{@tagName(a)}),
        .theme_changed => |t| try out.print(" {s}", .{@tagName(t)}),
        .touch => |t| try out.print(" {d} {s} {d:.1},{d:.1}", .{ t.id, @tagName(t.phase), t.x, t.y }),
        .drop => |d| {
            try out.print(" {s} {d:.1},{d:.1}", .{ @tagName(d.phase), d.x, d.y });
            for (d.paths) |p| try out.print(" path:{s}", .{p});
            if (d.text) |t| try out.print(" text:\"{s}\"", .{t});
            if (d.phase == .enter) for (d.mimes) |m| try out.print(" {s}", .{m});
            if (d.phase == .drop) try out.print(" as {s} {d} bytes action {s}", .{ d.mime, if (d.bytes) |b| b.len else 0, @tagName(d.action) });
        },
        else => {},
    }
    try out.writeByte('\n');
}
