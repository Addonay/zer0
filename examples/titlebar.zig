//! A client-decorated window whose titlebar doubles as the palette switcher.
const std = @import("std");
const z = @import("zer0");
const gpu = @import("gpu");
const vk = gpu.vulkan;
const scene = z.scene;
const Snapshot = scene.snapshot.SceneSnapshot;
const Color = scene.color_space.LinearPremul;
const owner = scene.ids.MountId.init(1, 1);

/// Caption buttons with zer0's default geometry and a 13px glyph centered
/// inside. Hover tints stay here since they are this example's theme.
const controls = struct {
    const metrics = z.ui.window_icons.button_metrics;
    const hover: u32 = 0x39393B;
    const close_hover: u32 = 0xE81123;
    const close_ink: u32 = 0xFFFFFF;

    fn left(c: *const Canvas, index: usize) f32 {
        return metrics.left(c.width, index);
    }
    fn hit(c: *const Canvas, index: usize) bool {
        return c.hit(left(c, index), metrics.inset_top, metrics.button, metrics.button);
    }
};

const Palette = struct { name: []const u8, colors: [5]u32 };
const palettes = [_]Palette{
    .{ .name = "Persimmon", .colors = .{ 0x4b2024, 0x9d3337, 0xe35b3f, 0xffa45e, 0xffe0ab } },
    .{ .name = "Blue hour", .colors = .{ 0x131c43, 0x283b81, 0x5267cb, 0x9daeff, 0xe4e7fc } },
    .{ .name = "Glasshouse", .colors = .{ 0x132e2a, 0x236b55, 0x5a9770, 0xbada90, 0xf5f6c7 } },
};

const Studio = struct {
    index: usize = 0,
    copied: ?usize = null,
    const Self = @This();

    fn next(self: *Self) void {
        self.index = (self.index + 1) % palettes.len;
        self.copied = null;
    }
    fn swatchWidth(c: *Canvas) f32 {
        return @max(1, (c.width - 96) / 5);
    }

    pub fn event(self: *Self, c: *Canvas, e: Event) !void {
        switch (e) {
            .key => |key| switch (key) {
                .escape => c.close = true,
                .space, .right => self.next(),
                else => {},
            },
            .down => {
                if (c.my < 52) {
                    if (controls.hit(c, 2)) c.close = true else if (controls.hit(c, 1)) c.toggleMaximize() else if (controls.hit(c, 0)) c.window.setMode(.minimized) else if (c.hit(16, 10, 118, 32)) self.next() else c.startMove();
                    return;
                }
                for (palettes[self.index].colors, 0..) |rgb, i| {
                    const w = swatchWidth(c);
                    if (c.hit(32 + @as(f32, @floatFromInt(i)) * (w + 8), 146, w, c.height - 216)) {
                        var buf: [8]u8 = undefined;
                        c.setClipboardText(try std.fmt.bufPrint(&buf, "#{X:0>6}", .{rgb}));
                        self.copied = i;
                    }
                }
            },
            else => {},
        }
    }
    pub fn draw(self: *Self, c: *Canvas) !void {
        const ink = 0xf6f3ed;
        try c.rect(0, 0, c.width, c.height, 0, 0x171719);
        try c.rect(0, 0, c.width, 52, 0, 0x242427);
        try c.rect(16, 10, 118, 32, 7, if (c.hit(16, 10, 118, 32)) 0x505054 else 0x38383d);
        try c.text(28, 16, 14, ink, "Next palette");
        try c.line(115, 22, 120, 26, 1.5, ink);
        try c.line(120, 26, 115, 30, 1.5, ink);
        if (c.width > 440) try c.text(c.width / 2 - 34, 15, 16, ink, "Swatches");
        for ([_]*const z.ui.window_icons.Icon{ &c.icons.minimize, &c.icons.maximize, &c.icons.close }, 0..) |ic, i| {
            const hovered = controls.hit(c, i);
            if (hovered) try c.rect(controls.left(c, i), controls.metrics.inset_top, controls.metrics.button, controls.metrics.button, controls.metrics.radius, if (i == 2) controls.close_hover else controls.hover);
            const under: u32 = if (!hovered) 0x242427 else if (i == 2) controls.close_hover else controls.hover;
            const tint: u32 = if (hovered and i == 2) controls.close_ink else ink;
            try c.iconIn(ic.*, controls.left(c, i), controls.metrics.inset_top, controls.metrics.button, controls.metrics.button, tint, under);
        }
        const palette = palettes[self.index];
        var buf: [48]u8 = undefined;
        try c.text(32, 77, 32, ink, palette.name);
        try c.text(c.width - 102, 94, 13, 0xa9a7ad, try std.fmt.bufPrint(&buf, "0{d}   /   03", .{self.index + 1}));
        const w = swatchWidth(c);
        for (palette.colors, 0..) |rgb, i| {
            const left = 32 + @as(f32, @floatFromInt(i)) * (w + 8);
            const dy: f32 = if (c.hit(left, 146, w, c.height - 216)) -6 else 0;
            try c.rect(left, 146 + dy, w, c.height - 216, 10, rgb);
            if (w > 75) try c.text(left + 2, c.height - 54, 14, if (self.copied == i) 0xc2e996 else ink, if (self.copied == i) "Copied!" else try std.fmt.bufPrint(&buf, "#{X:0>6}", .{rgb}));
        }
    }
};

pub fn main(init: std.process.Init) !void {
    var studio: Studio = .{};
    try run(init, &studio, .{ .title = "Swatches", .width = 740, .height = 460, .chrome = true });
}
pub const Key = enum { delete, backspace, space, enter, escape, left, right, up, down, home, end, a, c, v, x, z, y, s, other };
pub const Event = union(enum) { move, down, up, leave, key: Key, character: u21, wheel: f32, blur };
pub const Options = struct {
    title: []const u8,
    width: u16,
    height: u16,
    chrome: bool = false,
    typing: bool = false,
    mono: bool = false,
    /// Controls drawn by the custom chrome. Defaults to zer0's built-in set;
    /// pass your own to restyle individual icons.
    icons: z.ui.window_icons.Set = z.ui.window_icons.default,
};

fn rgba(rgb: u32) Color {
    // Current native swapchain is UNORM.
    return .{ .r = @as(f32, @floatFromInt((rgb >> 16) & 255)) / 255, .g = @as(f32, @floatFromInt((rgb >> 8) & 255)) / 255, .b = @as(f32, @floatFromInt(rgb & 255)) / 255, .a = 1 };
}

pub const Canvas = struct {
    width: f32,
    height: f32,
    mx: f32 = -1,
    my: f32 = -1,
    ctrl: bool = false,
    shift: bool = false,
    close: bool = false,
    maximized: bool = false,
    window: *z.os.Window,
    paste_request: u32 = 0,
    paste_fn: ?*const fn (?*anyopaque, []const u8) void = null,
    paste_data: ?*anyopaque = null,
    icons: z.ui.window_icons.Set = z.ui.window_icons.default,
    snap: *Snapshot = undefined,
    engine: *z.renderer.TextEngine,
    label: *z.renderer.ShapedLabel,
    frame: u64 = 0,
    io: std.Io,

    pub fn hit(c: *const Canvas, x: f32, y: f32, w: f32, h: f32) bool {
        return c.mx >= x and c.mx < x + w and c.my >= y and c.my < y + h;
    }
    pub fn rect(c: *Canvas, x: f32, y: f32, w: f32, h: f32, r: f32, rgb: u32) !void {
        if (w <= 0 or h <= 0) return;
        const s = c.snap;
        const box = scene.geometry.Rect.init(x, y, w, h);
        if (r <= 0) return s.paint.emitSolidRect(s.transforms.root_id, s.clips.root_id, s.effects.root_id, box, rgba(rgb), owner);
        try s.paint.emitRoundedRect(s.transforms.root_id, s.clips.root_id, s.effects.root_id, .{ .rect = box, .radii = scene.geometry.CornerRadii.uniform(r) }, rgba(rgb), owner);
    }
    pub fn dot(c: *Canvas, x: f32, y: f32, r: f32, rgb: u32) !void {
        try c.rect(x - r, y - r, r * 2, r * 2, r, rgb);
    }
    pub fn line(c: *Canvas, x: f32, y: f32, x2: f32, y2: f32, t: f32, rgb: u32) !void {
        const dx = x2 - x;
        const dy = y2 - y;
        const len = @sqrt(dx * dx + dy * dy);
        if (len < 0.001) return;
        const s = c.snap;
        const Mat = scene.geometry.Mat4;
        const tr = try s.transforms.add(s.transforms.root_id, Mat.translation(x, y, 0).mul(Mat.rotationZ(std.math.atan2(dy, dx))));
        try s.paint.emitSolidRect(tr, s.clips.root_id, s.effects.root_id, scene.geometry.Rect.init(-0.35, -t / 2, len + 0.7, t), rgba(rgb), owner);
    }
    /// Draws a window-control icon with its top-left at `x, y`. Lines get round
    /// caps from end dots; a rounded-rect outline is an outer fill plus an
    /// inset fill in the color underneath (`below`).
    pub fn icon(c: *Canvas, ic: z.ui.window_icons.Icon, x: f32, y: f32, fill: u32, below: u32) !void {
        const half = ic.stroke / 2;
        for (ic.primitives) |primitive| switch (primitive) {
            .line => |l| {
                try c.line(x + l.from.x, y + l.from.y, x + l.to.x, y + l.to.y, ic.stroke, fill);
                try c.dot(x + l.from.x, y + l.from.y, half, fill);
                try c.dot(x + l.to.x, y + l.to.y, half, fill);
            },
            .round_rect => |r| {
                try c.rect(x + r.rect.origin.x - half, y + r.rect.origin.y - half, r.rect.size.width + ic.stroke, r.rect.size.height + ic.stroke, r.radius + half, fill);
                try c.rect(x + r.rect.origin.x + half, y + r.rect.origin.y + half, r.rect.size.width - ic.stroke, r.rect.size.height - ic.stroke, @max(0, r.radius - half), below);
            },
        };
    }
    /// Draws `ic` centered inside the `w x h` box at `x, y`.
    pub fn iconIn(c: *Canvas, ic: z.ui.window_icons.Icon, x: f32, y: f32, w: f32, h: f32, fill: u32, below: u32) !void {
        try c.icon(ic, x + (w - ic.extent) / 2, y + (h - ic.extent) / 2, fill, below);
    }
    pub fn measure(c: *Canvas, size: f32, str: []const u8) !f32 {
        if (str.len == 0) return 0;
        _ = try c.label.update(c.engine, .{ .text = str, .font_size = size, .line_height = size * 1.35, .wrap = .none, .family = "Demo" });
        return c.label.measured_width;
    }
    pub fn text(c: *Canvas, x: f32, y: f32, size: f32, rgb: u32, str: []const u8) !void {
        if (str.len == 0) return;
        _ = try c.measure(size, str);
        const s = c.snap;
        _ = try c.label.emitToSnapshot(c.engine, s, s.transforms.root_id, s.clips.root_id, s.effects.root_id, x, y, rgba(rgb), owner, c.frame);
    }
    pub fn setClipboardText(c: *Canvas, bytes: []const u8) void {
        c.window.platform.setClipboardText(.clipboard, bytes) catch {};
    }
    /// Read the clipboard; `cb.function` runs when the text arrives.
    pub fn getClipboardText(c: *Canvas, cb: struct { function: *const fn (?*anyopaque, []const u8) void, data: ?*anyopaque }) void {
        c.paste_fn = cb.function;
        c.paste_data = cb.data;
        c.paste_request = c.window.platform.readClipboardText(.clipboard);
    }
    pub fn startMove(c: *Canvas) void {
        c.window.startMove();
    }
    pub fn toggleMaximize(c: *Canvas) void {
        c.maximized = !c.maximized;
        c.window.setMode(if (c.maximized) .maximized else .normal);
    }
};

fn mapKey(k: z.os.Key) Key {
    return switch (k.unified()) {
        .delete => .delete,
        .backspace => .backspace,
        .space => .space,
        .enter => .enter,
        .escape => .escape,
        .arrow_left => .left,
        .arrow_right => .right,
        .arrow_up => .up,
        .arrow_down => .down,
        .home => .home,
        .end => .end,
        .key_a => .a,
        .key_c => .c,
        .key_v => .v,
        .key_x => .x,
        .key_z => .z,
        .key_y => .y,
        .key_s => .s,
        else => .other,
    };
}

pub fn run(init: std.process.Init, state: anytype, options: Options) !void {
    const a = init.gpa;
    var args = init.minimal.args.iterate();
    _ = args.next();
    var smoke = false;
    while (args.next()) |arg| {
        if (std.mem.eql(u8, arg, "--smoke")) smoke = true else return error.UnknownOption;
    }
    const plat = try z.os.Platform.init(.{ .allocator = a, .app_id = "zer0-example" });
    defer plat.deinit();
    const win = try plat.createWindow(.{
        .title = options.title,
        .size = .{ .width = @floatFromInt(options.width), .height = @floatFromInt(options.height) },
        .decorations = if (options.chrome) .none else .system,
    });
    defer win.destroy();
    if (options.typing) win.setTextInput(.{});
    const native = try z.app.platform.nativeSurface(win);
    var ctx = try vk.Context.init(switch (native) {
        .x11 => .x11,
        .wayland => .wayland,
    }, .any);
    defer ctx.deinit();
    var size = win.pixelSize();
    var surface = try vk.WindowSwapchain.init(&ctx, native, size.width, size.height, .{ .linear_blending = false });
    defer surface.deinit();
    var dev = try gpu.Device.init(a, .{ .backend = ctx.device_options(), .defaults = .{ .color_format = surface.color_format, .depth_format = .depth } });
    defer dev.deinit();
    var renderer = try z.renderer.GpuRenderer.init(a, &dev, 65536);
    defer renderer.deinit();
    var te = try z.renderer.TextEngine.init(a, &dev, 1024, 1024);
    defer te.deinit();
    te.bindRaster();
    const paths = if (options.mono) &[_][]const u8{ "/usr/share/fonts/liberation-mono-fonts/LiberationMono-Regular.ttf", "/usr/share/fonts/truetype/dejavu/DejaVuSansMono.ttf" } else &[_][]const u8{ "/usr/share/fonts/google-noto/NotoSans-Regular.ttf", "/usr/share/fonts/truetype/dejavu/DejaVuSans.ttf" };
    for (paths) |path| {
        _ = te.loadFontFile(init.io, path, "Demo", options.mono) catch continue;
        break;
    } else return error.NoDemoFont;
    var label = try z.renderer.ShapedLabel.init(a, 16, 22);
    defer label.deinit();
    defer ctx.wait_idle();
    var c: Canvas = .{ .window = win, .icons = options.icons, .width = win.logicalSize().width, .height = win.logicalSize().height, .engine = &te, .label = &label, .io = init.io };
    var dirty = true;
    var wait: ?u64 = 0;
    while (!c.close) {
        plat.pump(wait);
        while (plat.next()) |event| {
            dirty = true;
            switch (event.data) {
                .close_requested => return,
                .mode => |mode| c.maximized = mode == .maximized,
                .resized => |r| {
                    size = r.pixels;
                    c.width = r.logical.width;
                    c.height = r.logical.height;
                },
                .modifiers => |m| {
                    c.ctrl = m.ctrl;
                    c.shift = m.shift;
                },
                .pointer_enter, .pointer_motion => |p| {
                    c.mx = p.x;
                    c.my = p.y;
                    try state.event(&c, .move);
                },
                .pointer_leave => {
                    c.mx = -1;
                    c.my = -1;
                    try state.event(&c, .leave);
                },
                .focus => |f| if (!f) {
                    c.ctrl = false;
                    c.shift = false;
                    try state.event(&c, .blur);
                },
                .pointer_button => |b| if (b.button == .left) try state.event(&c, if (b.down) .down else .up),
                .scroll => |s| if (s.dy != 0) try state.event(&c, .{ .wheel = s.dy / 40.0 }),
                .text => |t| if (!c.ctrl) {
                    var it = (std.unicode.Utf8View.init(t) catch continue).iterator();
                    while (it.nextCodepoint()) |cp| if (cp >= 32 and cp != 127) try state.event(&c, .{ .character = cp });
                },
                .key => |k| if (k.down) try state.event(&c, .{ .key = mapKey(k.physical) }),
                .clipboard_data => |d| if (d.request == c.paste_request) {
                    c.paste_request = 0;
                    if (d.bytes) |bytes| if (c.paste_fn) |f| f(c.paste_data, bytes);
                },
                else => {},
            }
            if (c.close) return;
        }
        const drawable = win.isVisible() and size.width > 0 and size.height > 0 and c.width > 0 and c.height > 0;
        if (drawable and (dirty or smoke)) {
            const scale = @as(f64, @floatFromInt(size.width)) / c.width;
            var snap = try Snapshot.init(a, @fromBackingInt(@intCast(c.frame + 1)), .{ .device = 1, .surface = 1, .scene = c.frame + 1, .sequence = 0 }, scene.geometry.Rect.init(0, 0, c.width, c.height), scale);
            defer snap.deinit();
            c.snap = &snap;
            try state.draw(&c);
            const prep = try renderer.prepareSnapshot(&snap, .{ .color_format = surface.color_format, .depth_format = .depth, .sample_count = 1 }, size.width, size.height, rgba(0x101216), te.resolver());
            if (try surface.acquire(size.width, size.height)) |sc| {
                te.syncAtlasToGpu();
                renderer.executePass(prep, .{ .swapchain = sc }, true);
                try surface.present();
                c.frame += 1;
                if (smoke and c.frame == 3) {
                    std.debug.print("{s}: 3 frames on {s}\n", .{ options.title, @tagName(native) });
                    return;
                }
                dirty = false;
            }
        }
        wait = if (drawable and (dirty or smoke)) 0 else null;
    }
}
