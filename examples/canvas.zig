//! Small example-only adapter for zer0's lower-level paint, text and GPU APIs.
//! All positions are logical. Input and rendering share the same Wio thread.
const std = @import("std");
const z = @import("zer0");
const wio = @import("wio");
const vk = z.renderer.vulkan;
const scene = z.scene;
const Snapshot = scene.snapshot.SceneSnapshot;
const Color = scene.color_space.LinearPremul;
const owner = scene.ids.MountId.init(1, 1);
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

fn color(rgb: u32) Color {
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
    window: *wio.Window,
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
        if (r <= 0) return s.paint.emitSolidRect(s.transforms.root_id, s.clips.root_id, s.effects.root_id, box, color(rgb), owner);
        try s.paint.emitRoundedRect(s.transforms.root_id, s.clips.root_id, s.effects.root_id, .{ .rect = box, .radii = scene.geometry.CornerRadii.uniform(r) }, color(rgb), owner);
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
        try s.paint.emitSolidRect(tr, s.clips.root_id, s.effects.root_id, scene.geometry.Rect.init(-0.35, -t / 2, len + 0.7, t), color(rgb), owner);
    }
    /// Draws a window-control icon with its top-left at `x, y`. Lines get round
    /// caps from end dots; a rounded-rect outline is an outer fill plus an
    /// inset fill in the color underneath (`under`).
    pub fn icon(c: *Canvas, ic: z.ui.window_icons.Icon, x: f32, y: f32, ink: u32, under: u32) !void {
        const half = ic.stroke / 2;
        for (ic.primitives) |primitive| switch (primitive) {
            .line => |l| {
                try c.line(x + l.from.x, y + l.from.y, x + l.to.x, y + l.to.y, ic.stroke, ink);
                try c.dot(x + l.from.x, y + l.from.y, half, ink);
                try c.dot(x + l.to.x, y + l.to.y, half, ink);
            },
            .round_rect => |r| {
                try c.rect(x + r.rect.origin.x - half, y + r.rect.origin.y - half, r.rect.size.width + ic.stroke, r.rect.size.height + ic.stroke, r.radius + half, ink);
                try c.rect(x + r.rect.origin.x + half, y + r.rect.origin.y + half, r.rect.size.width - ic.stroke, r.rect.size.height - ic.stroke, @max(0, r.radius - half), under);
            },
        };
    }
    /// Draws `ic` centered inside the `w x h` box at `x, y`.
    pub fn iconIn(c: *Canvas, ic: z.ui.window_icons.Icon, x: f32, y: f32, w: f32, h: f32, ink: u32, under: u32) !void {
        try c.icon(ic, x + (w - ic.extent) / 2, y + (h - ic.extent) / 2, ink, under);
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
        _ = try c.label.emitToSnapshot(c.engine, s, s.transforms.root_id, s.clips.root_id, s.effects.root_id, x, y, color(rgb), owner, c.frame);
    }
    pub fn startMove(c: *Canvas) void {
        switch (wio.backend.active) {
            .wayland => c.window.backend.wayland.startMove(),
            .x11 => c.window.backend.x11.startMove(),
        }
    }
    pub fn toggleMaximize(c: *Canvas) void {
        c.maximized = !c.maximized;
        c.window.setMode(if (c.maximized) .maximized else .normal);
    }
};

fn mapKey(k: wio.Key) Key {
    if (k == .kp_enter) return .enter;
    return std.meta.stringToEnum(Key, @tagName(k)) orelse .other;
}

pub fn run(init: std.process.Init, state: anytype, options: Options) !void {
    const a = init.gpa;
    var args = init.minimal.args.iterate();
    _ = args.next();
    var smoke = false;
    while (args.next()) |arg| {
        if (std.mem.eql(u8, arg, "--smoke")) smoke = true else return error.UnknownOption;
    }
    try wio.init(.{ .allocator = a, .io = init.io, .eventFn = wio.EventQueue.eventFn });
    defer wio.deinit();
    var events: wio.EventQueue = .empty;
    defer events.deinit();
    var size: wio.Size = .{ .width = options.width, .height = options.height };
    var win = try wio.Window.create(.{ .title = options.title, .app_id = "zer0-example", .event_fn_data = &events, .size = size, .scale = 1, .custom_chrome = options.chrome });
    defer win.destroy();
    if (options.typing) win.enableTextInput(.{});
    const native: vk.NativeSurface = switch (wio.backend.nativeSurface(win.backend)) {
        .wayland => |w| .{ .wayland = .{ .display = w.display, .surface = w.surface } },
        .x11 => |x| .{ .x11 = .{ .display = x.display, .window = x.window } },
    };
    var ctx = try vk.Context.init(switch (native) {
        .x11 => .x11,
        .wayland => .wayland,
    }, .any);
    defer ctx.deinit();
    var surface = try vk.WindowSwapchain.init(&ctx, native, size.width, size.height, .{});
    defer surface.deinit();
    var dev = try z.gpu.Device.init(a, .{ .backend = ctx.device_options(), .defaults = .{ .color_format = surface.color_format, .depth_format = .depth } });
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
    var c: Canvas = .{ .window = &win, .icons = options.icons, .width = @floatFromInt(size.width), .height = @floatFromInt(size.height), .engine = &te, .label = &label, .io = init.io };
    var dirty = true;
    var visible = false;
    while (!c.close) {
        wio.update();
        while (events.pop()) |event| {
            dirty = true;
            switch (event) {
                .close => return,
                .visible => visible = true,
                .hidden => visible = false,
                .mode => |mode| c.maximized = mode == .maximized,
                .size_physical => |s| size = s,
                .size_logical => |s| {
                    c.width = @floatFromInt(s.width);
                    c.height = @floatFromInt(s.height);
                },
                .modifiers => |m| {
                    c.ctrl = m.control;
                    c.shift = m.shift;
                },
                .mouse => |p| {
                    c.mx = @floatFromInt(p.x);
                    c.my = @floatFromInt(p.y);
                    try state.event(&c, .move);
                },
                .mouse_leave => {
                    c.mx = -1;
                    c.my = -1;
                    try state.event(&c, .leave);
                },
                .unfocused => {
                    c.ctrl = false;
                    c.shift = false;
                    try state.event(&c, .blur);
                },
                .mouse_press => |b| if (b == .left) try state.event(&c, .down),
                .mouse_release => |b| if (b == .left) try state.event(&c, .up),
                .scroll_vertical => |dy| try state.event(&c, .{ .wheel = dy }),
                .char => |cp| if (!c.ctrl and cp >= 32 and cp != 127) try state.event(&c, .{ .character = cp }),
                .key_press, .key_repeat => |k| try state.event(&c, .{ .key = mapKey(k.physical) }),
                else => {},
            }
            if (c.close) return;
        }
        const drawable = visible and size.width > 0 and size.height > 0 and c.width > 0 and c.height > 0;
        if (drawable and (dirty or smoke)) {
            const scale = @as(f64, @floatFromInt(size.width)) / c.width;
            var snap = try Snapshot.init(a, @fromBackingInt(@intCast(c.frame + 1)), .{ .device = 1, .surface = 1, .scene = c.frame + 1, .sequence = 0 }, scene.geometry.Rect.init(0, 0, c.width, c.height), scale);
            defer snap.deinit();
            c.snap = &snap;
            try state.draw(&c);
            const prep = try renderer.prepareSnapshot(&snap, .{ .color_format = surface.color_format, .depth_format = .depth, .sample_count = 1 }, size.width, size.height, color(0x101216), te.resolver());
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
        wio.wait(.{ .timeout_ns = if (drawable and (dirty or smoke)) 10 * std.time.ns_per_ms else null });
    }
}
