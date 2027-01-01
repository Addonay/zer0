//! A text field and the keys that reach it (`zig build run-text-input`).
//! Selection, the clipboard, undo and input methods for other scripts come
//! with the field; the list below only listens. The names are where keys sit
//! on the layout in use.
const TextInput = struct {
    pub const Key = union(enum) { field, reset, pressed: usize };
    const UI = z.UI(TextInput);

    window: ?*z.Window = null,
    text: z.TextBuffer(256) = .{},
    /// The latest keys, newest first.
    keys: [10]z.KeyInfo = undefined,
    key_count: usize = 0,

    pub fn onOpen(self: *TextInput, window: *z.Window) void {
        self.window = window;
        window.focus(.field);
    }

    pub fn view(self: *const TextInput, ui: *UI) UI.Node {
        var page = ui.beginCol(.{ .style = s.fill().p(6).gap(3.5) });
        page.append(ui.row(.{
            .style = s.gap(2.5),
            .children = &.{
                // The field handles the keys; the box around it hears them too.
                ui.col(.{
                    .style = s.grow(),
                    .keyboard = .{ .onDown = listen },
                    .children = &.{ui.input(.{
                        .key = .field,
                        .label = "Text",
                        .placeholder = "Type here…",
                        .value = self.text.text(),
                        .onChange = change,
                        .style = s.wFull(),
                    })},
                }),
                ui.button(.{
                    .key = .reset,
                    .label = "Reset",
                    .variant = .secondary,
                    .onClick = reset,
                }),
            },
        }));
        page.append(ui.text(.{
            .value = ui.fmt("{d} letters", .{self.letters()}),
            .style = s.fg(.muted),
        }));
        page.append(ui.divider(.horizontal));
        for (self.keys[0..self.key_count], 0..) |key, i| page.append(ui.text(.{
            .key = .{ .pressed = i },
            .value = ui.fmt("{s}{s}{s}{t}", .{
                if (key.mods.ctrl) "Ctrl+" else "",
                if (key.mods.alt) "Alt+" else "",
                if (key.mods.shift) "Shift+" else "",
                key.code,
            }),
            .style = s.face(.mono).text(.sm).fg(if (i == 0) .text else .muted),
        }));
        return page.end();
    }

    /// Counted as people see them, not bytes.
    fn letters(self: *const TextInput) usize {
        return std.unicode.utf8CountCodepoints(self.text.text()) catch 0;
    }

    fn change(self: *TextInput, text: []const u8) void {
        self.text.set(text);
    }

    fn listen(self: *TextInput, key: z.KeyInfo) void {
        self.key_count = @min(self.key_count + 1, self.keys.len);
        const older = self.keys[0 .. self.key_count - 1];
        std.mem.copyBackwards(z.KeyInfo, self.keys[1..self.key_count], older);
        self.keys[0] = key;
    }

    fn reset(self: *TextInput) void {
        self.key_count = 0;
        self.text.clear();
        self.window.?.focus(.field);
    }
};

test "typing is counted, keys are listed, and Reset empties both" {
    const t = std.testing;
    var input: TextInput = .{};
    var app = z.testing.application(t.allocator, t.io, .{});
    defer app.deinit();
    const window = try app.open(&input, .{ .width = 480, .height = 420 });
    const user = z.testing.user(TextInput, window);

    try user.click(.field);
    try user.write("né");
    try user.press(.arrow_left, .{ .shift = true });
    try t.expectEqual(2, input.letters());
    try t.expectEqualStrings("Shift+arrow_left", try user.textOf(.{ .pressed = 0 }));
    try user.click(.reset);
    try t.expectEqualStrings("", try user.textOf(.field));
    try t.expectEqual(0, input.key_count);
}
const std = @import("std");
const z = @import("zer0");
const s = z.style;

pub fn main(init: std.process.Init) !void {
    var app = z.Application.init(init.gpa, .{ .app_id = "zer0-text-input" });
    defer app.deinit();

    var textInput: TextInput = .{};
    _ = try app.open(&textInput, .{ .title = "Text input", .width = 480, .height = 420 });
    try app.run();
}
