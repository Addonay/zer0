//! A small monospaced scratchpad. Byte positions stay on grapheme boundaries.
const std = @import("std");
const z = @import("zer0");
const gpu = @import("gpu");
const vk = gpu.vulkan;
const scene = z.scene;
const Snapshot = scene.snapshot.SceneSnapshot;
const Color = scene.color_space.LinearPremul;
const owner = scene.ids.MountId.init(1, 1);
const file_name = "zer0-note.txt";
const top = 74;
const left = 74;
const line_height = 26;
const ink = 0x28332e;
const accent = 0x266554;
const paper = 0xf8f7f2;
const sample = "Field notes\n\nThe light changed just after five.\nAcross the water, the old ferry made a slow turn.\n\nStart typing here, or press Ctrl+A to replace this note.";

const Editor = struct {
    field: z.ui.TextField,
    first: usize = 0,
    horizontal: usize = 0,
    dragging: bool = false,
    saved: u64 = 0,
    failure: bool = false,
    owns_file: bool = false,
    paste_revision: u64 = 0,

    fn save(self: *Editor, io: std.Io) !void {
        var af = try std.Io.Dir.cwd().createFileAtomic(io, file_name, .{ .replace = self.owns_file });
        defer af.deinit(io);
        try af.file.writeStreamingAll(io, self.field.text());
        if (self.owns_file) try af.replace(io) else try af.link(io);
        self.owns_file = true;
        self.saved = self.field.revision;
        self.failure = false;
    }

    fn paste(raw: ?*anyopaque, bytes: []const u8) void {
        const self: *Editor = @ptrCast(@alignCast(raw.?));
        if (self.field.revision != self.paste_revision or !std.unicode.utf8ValidateSlice(bytes)) return;
        self.field.insert(bytes) catch {
            self.failure = true;
        };
    }

    fn row(self: *Editor) usize {
        return std.mem.countScalar(u8, self.field.text()[0..self.field.caret], '\n');
    }

    fn start(self: *Editor, n: usize) usize {
        const t = self.field.text();
        var pos: usize = 0;
        for (0..n) |_| pos = (std.mem.findScalarPos(u8, t, pos, '\n') orelse return t.len) + 1;
        return pos;
    }

    fn end(self: *Editor, pos: usize) usize {
        const t = self.field.text();
        return std.mem.findScalarPos(u8, t, pos, '\n') orelse t.len;
    }

    fn column(self: *Editor) usize {
        return (z.ui.Text.init(self.field.text()[self.start(self.row())..self.field.caret]) catch unreachable).count();
    }

    fn at(self: *Editor, n: usize, col: usize) usize {
        const pos = self.start(n);
        const limit = self.end(pos);
        const line = z.ui.Text.init(self.field.text()[pos..limit]) catch unreachable;
        return pos + line.byteAtColumn(col);
    }

    fn moveTo(self: *Editor, pos: usize, extend: bool) void {
        self.field.caret = pos;
        if (!extend) self.field.anchor = pos;
    }

    fn visible(c: *Canvas) usize {
        return @intFromFloat(@max(1, @floor((c.height - top - 36) / line_height)));
    }

    fn cols(c: *Canvas) !usize {
        return @intFromFloat(@max(1, @floor((c.width - left - 18) / try c.measure(16, "M"))));
    }

    fn point(self: *Editor, c: *Canvas, extend: bool) !void {
        const n: usize = @intFromFloat(@max(0, @floor((c.my - top) / line_height)));
        const col: usize = @intFromFloat(@max(0, @round((c.mx - left) / try c.measure(16, "M"))));
        self.moveTo(self.at(self.first + n, self.horizontal + col), extend);
    }

    pub fn event(self: *Editor, c: *Canvas, e: Event) !void {
        const f = &self.field;
        switch (e) {
            .down => {
                if (c.hit(c.width - 122, 12, 96, 32)) {
                    self.save(c.io) catch {
                        self.failure = true;
                    };
                    return;
                }
                if (c.my >= top and c.my < c.height - 32) {
                    self.dragging = true;
                    try self.point(c, c.shift);
                }
            },
            .move => if (self.dragging) {
                try self.point(c, true);
            } else return,
            .up, .leave, .blur => {
                self.dragging = false;
                return;
            },
            .wheel => |dy| {
                const last = std.mem.countScalar(u8, f.text(), '\n') + 1 -| visible(c);
                self.first = if (dy > 0) @min(last, self.first + 3) else self.first -| 3;
                return;
            },
            .character => |ch| {
                var buf: [4]u8 = undefined;
                const len = try std.unicode.utf8Encode(ch, &buf);
                try f.insert(buf[0..len]);
            },
            .key => |k| if (c.ctrl) {
                switch (k) {
                    .a => f.selectAll(),
                    .c, .x => if (f.hasSelection()) {
                        c.setClipboardText(f.selectedText());
                        if (k == .x) try f.deleteSelection();
                    },
                    .v => {
                        self.paste_revision = f.revision;
                        c.getClipboardText(.{ .function = paste, .data = self });
                    },
                    .s => self.save(c.io) catch {
                        self.failure = true;
                    },
                    .z => _ = if (c.shift) try f.redo() else try f.undo(),
                    .y => _ = try f.redo(),
                    else => {},
                }
            } else switch (k) {
                .escape => c.close = true,
                .enter => try f.insert("\n"),
                .delete => _ = try f.deleteForward(),
                .backspace => _ = try f.backspace(),
                .left => f.moveLeft(c.shift),
                .right => f.moveRight(c.shift),
                .home => self.moveTo(self.start(self.row()), c.shift),
                .end => self.moveTo(self.end(f.caret), c.shift),
                .up => self.moveTo(self.at(self.row() -| 1, self.column()), c.shift),
                .down => self.moveTo(self.at(self.row() + 1, self.column()), c.shift),
                else => {},
            },
        }
        const row_idx = self.row();
        const col = self.column();
        self.first = @min(row_idx, @max(self.first, row_idx + 1 -| visible(c)));
        self.horizontal = @min(col, @max(self.horizontal, col + 1 -| try cols(c)));
    }
    pub fn draw(self: *Editor, c: *Canvas) !void {
        var buf: [96]u8 = undefined;
        const f = &self.field;
        const sel = f.selectionRange();
        try c.rect(0, 0, c.width, c.height, 0, paper);
        try c.rect(0, 0, c.width, 56, 0, 0xedece5);
        try c.dot(28, 28, 5, if (self.saved == f.revision) accent else 0xd69046);
        try c.text(46, 17, 16, ink, file_name);
        try c.rect(c.width - 122, 12, 96, 32, 7, accent);
        try c.text(c.width - 106, 19, 13, paper, "Save  ^S");
        const current = self.row();
        const start_col = self.horizontal;
        const ncols = try cols(c);
        const total = std.mem.countScalar(u8, f.text(), '\n') + 1;
        for (self.first..@min(total, self.first + visible(c))) |i| {
            const y: f32 = top + @as(f32, @floatFromInt(i - self.first)) * line_height;
            const a = self.at(i, start_col);
            const b = self.at(i, start_col + ncols);
            if (i == current) try c.rect(12, y - 2, c.width - 24, 26, 4, 0xebece4);
            try c.text(25, y + 2, 13, if (i == current) accent else 0x989b94, try std.fmt.bufPrint(&buf, "{d: >3}", .{i + 1}));
            if (sel.start < b and sel.end > a) {
                const sx = try c.measure(16, f.text()[a..@max(a, sel.start)]);
                const ex = try c.measure(16, f.text()[a..@min(b, sel.end)]);
                try c.rect(left + sx, y, ex - sx, 22, 1, 0xb9dbce);
            }
            try c.text(left, y, 16, ink, f.text()[a..b]);
            if (i == current and f.caret >= a and f.caret <= b) {
                const cx = try c.measure(16, f.text()[a..f.caret]);
                try c.rect(left + cx, y, 1.8, 22, 0, accent);
            }
        }
        try c.rect(0, c.height - 32, c.width, 32, 0, 0xe3e7de);
        try c.text(23, c.height - 25, 13, accent, if (self.failure) "Operation failed" else if (self.saved == f.revision) "Saved" else "Unsaved edits");
        if (c.width > 400) try c.text(c.width - 215, c.height - 25, 13, ink, try std.fmt.bufPrint(&buf, "Ln {d}   Col {d}    UTF-8", .{ current + 1, self.column() + 1 }));
    }
};
pub fn main(init: std.process.Init) !void {
    var editor: Editor = .{ .field = z.ui.TextField.init(init.gpa) };
    editor.field.multiline = true;
    defer editor.field.deinit();
    editor.field.max_bytes = 65536;
    const bytes = std.Io.Dir.cwd().readFileAlloc(init.io, file_name, init.gpa, .limited(65536)) catch |err| switch (err) {
        error.FileNotFound => null,
        else => return err,
    };
    defer if (bytes) |b| init.gpa.free(b);
    _ = try z.ui.Text.init(bytes orelse sample);
    try editor.field.setText(bytes orelse sample);
    editor.owns_file = bytes != null;
    if (editor.owns_file) editor.saved = editor.field.revision;
    editor.field.moveHome(false);
    try run(init, &editor, .{ .title = "Field notes", .width = 800, .height = 500, .typing = true, .mono = true });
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
