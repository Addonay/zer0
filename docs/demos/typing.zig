//! An editor that draws its own letters: typing, a caret, the wheel, and
//! input methods, on a canvas.
const std = @import("std");
const z = @import("zer0");
const s = z.style;

pub const App = struct {
    const UI = z.UI(App);
    pub const Key = enum { page };

    const line_height = 24;
    const margin = 14;

    text: z.TextBuffer(2000) = .init(
        \\Every letter here is drawn by hand.
        \\Click between two of them and type.
    ),
    /// A place in `text`, in bytes.
    caret: usize = 0,
    /// What an input method is still making.
    making: z.TextBuffer(100) = .{},
    scrolled: f32 = 0,
    window: ?*z.Window = null,

    pub fn onOpen(self: *App, window: *z.Window) void {
        self.window = window;
        self.caret = self.text.text().len;
        window.focus(.page);
    }

    pub fn view(self: *const App, ui: *UI) UI.Node {
        return ui.canvas(.{
            .key = .page,
            .alt = "A page to write on",
            .style = s.fill().bg(.surface),
            .data = self,
            .paint = paint,
            .pointer = UI.Pointer{ .onDown = press, .onWheel = scroll },
            .keyboard = UI.Keyboard{
                .onDown = key,
                .only = &.{ .enter, .backspace, .arrow_left, .arrow_right },
                .instead = true,
            },
            .typing = UI.Typing{
                .onText = insert,
                .onCompose = compose,
                .onDelete = delete,
                .caret = self.caretBox(),
                .around = .{ .text = self.text.text(), .caret = @intCast(self.caret) },
            },
        });
    }

    fn paint(canvas: *z.Canvas, self: *const App) void {
        const color = canvas.themed(.text);
        var lines = std.mem.splitScalar(u8, self.text.text(), '\n');
        var y = margin - self.scrolled;
        while (lines.next()) |line| : (y += line_height) {
            canvas.text(.{ .at = .init(margin, y), .value = line, .color = color, .size = 16 });
        }
        var caret = self.caretBox();
        if (self.making.text().len > 0) {
            const words = self.making.text();
            const room = canvas.measure(.{ .value = words, .size = 16 });
            canvas.rect(.{
                .bounds = .init(caret.origin.x, caret.origin.y, room.width, line_height),
                .fill = .solid(canvas.themed(.border)),
                .radius = 4,
            });
            canvas.text(.{ .at = caret.origin, .value = words, .color = color, .size = 16 });
            caret.origin.x += room.width;
        }
        canvas.rect(.{ .bounds = caret, .fill = .solid(canvas.themed(.primary)) });
    }

    fn widthOf(self: *const App, text: []const u8) f32 {
        const window = self.window orelse return 0;
        return window.measureText(.{ .value = text, .size = 16 }).width;
    }

    fn caretBox(self: *const App) z.Rect {
        const before = self.text.text()[0..self.caret];
        const start = if (std.mem.findScalarLast(u8, before, '\n')) |at| at + 1 else 0;
        const row: f32 = @floatFromInt(std.mem.countScalar(u8, before, '\n'));
        return .init(
            margin + self.widthOf(before[start..]),
            margin + row * line_height - self.scrolled,
            2,
            line_height,
        );
    }

    fn press(self: *App, pointer: z.PointerInfo) void {
        const row: usize = @trunc(@max(0, (pointer.y - margin + self.scrolled) / line_height));
        const all = self.text.text();
        var start: usize = 0;
        for (0..row) |_| start = (std.mem.findScalarPos(u8, all, start, '\n') orelse break) + 1;
        const end = std.mem.findScalarPos(u8, all, start, '\n') orelse all.len;
        self.caret = start;
        while (self.caret < end) {
            const after = self.next();
            const letter = self.widthOf(all[start..after]) + self.widthOf(all[start..self.caret]);
            if (margin + letter / 2 > pointer.x) break;
            self.caret = after;
        }
    }

    fn scroll(self: *App, wheel: z.WheelInfo) void {
        const rows: f32 = @floatFromInt(std.mem.countScalar(u8, self.text.text(), '\n'));
        self.scrolled = std.math.clamp(self.scrolled + wheel.dy, 0, rows * line_height);
    }

    fn key(self: *App, pressed: z.KeyInfo) void {
        switch (pressed.code) {
            .enter => self.insert("\n"),
            .backspace => self.replace(self.previous(), self.caret, ""),
            .arrow_left => self.caret = self.previous(),
            .arrow_right => self.caret = self.next(),
            else => {},
        }
    }

    fn insert(self: *App, text: []const u8) void {
        self.replace(self.caret, self.caret, text);
    }

    fn compose(self: *App, composition: z.Composition) void {
        self.making.set(composition.text);
    }

    fn delete(self: *App, what: z.TextDelete) void {
        const to = @min(self.caret + what.after, self.text.text().len);
        self.replace(self.caret -| what.before, to, "");
    }

    /// Put `text` in the place of what is between two places.
    fn replace(self: *App, from: usize, to: usize, text: []const u8) void {
        var whole: [2000]u8 = undefined;
        const old = self.text.text();
        const now = std.fmt.bufPrint(&whole, "{s}{s}{s}", .{
            old[0..from], text, old[to..],
        }) catch return;
        self.text.set(now);
        self.caret = from + text.len;
    }

    fn previous(self: *const App) usize {
        var at = self.caret -| 1;
        while (at > 0 and !startsLetter(self.text.text()[at])) at -= 1;
        return at;
    }

    fn next(self: *const App) usize {
        const all = self.text.text();
        var at = @min(self.caret + 1, all.len);
        while (at < all.len and !startsLetter(all[at])) at += 1;
        return at;
    }

    fn startsLetter(byte: u8) bool {
        return byte & 0xc0 != 0x80;
    }
};

pub fn main(init: std.process.Init) !void {
    var app = z.Application.init(init.gpa, .{});
    defer app.deinit();

    var demo: App = .{};
    _ = try app.open(&demo, .{ .title = "Typing", .width = 480, .height = 260 });
    try app.run();
}
