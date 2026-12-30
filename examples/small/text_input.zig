//! A text field and the keys that reach it (`zig build run-text-input`).
//! Selection, the clipboard, undo and input methods for other scripts come
//! with the field; the list below only listens. The names are where keys sit
//! on the layout in use.
const std = @import("std");
const zer0 = @import("zer0");

const TextInput = struct {
    pub const Action = union(enum) { changed: []const u8, key: zer0.ui.view.KeyInfo, reset };

    ui: ?zer0.Ui(Action) = null,
    /// The latest keys, newest first.
    keys: [10]zer0.ui.view.KeyInfo = undefined,
    key_count: usize = 0,
    /// Letters in the field, counted as people see them, not bytes.
    letters: usize = 0,
    dirty: bool = false,

    pub fn init(_: *zer0.Graph) !TextInput {
        return .{};
    }

    pub fn onStart(self: *TextInput, ui: zer0.Ui(Action)) !void {
        self.ui = ui;
        ui.focus(.field);
    }

    pub fn consumeNeedsRebuild(self: *TextInput) bool {
        defer self.dirty = false;
        return self.dirty;
    }

    pub fn view(self: *TextInput, v: *zer0.View(Action)) !void {
        var page = try v.column(.page, .{ .width = .fill, .height = .fill, .padding = .all(24), .gap = 14 });
        var row = try page.row(.row, .{ .gap = 10 });
        // The field handles the keys; this container hears them on the way.
        var listener = try row.column(.listener, .{ .flex_grow = 1 });
        try listener.textField(.field, .{ .placeholder = "Type here…", .accessible_name = "Text", .width = .fill, .change = .to(.changed) });
        try listener.on(.{ .key_down = .to(.key), .stop_propagation = false });
        try row.button(.reset, .{ .label = "Reset", .variant = .secondary, .activate = .reset });
        var buf: [48]u8 = undefined;
        try page.label(.letters, try std.fmt.bufPrint(&buf, "{d} letters", .{self.letters}), .{ .color = .theme(.muted) });
        try page.divider(.line, .{});
        for (self.keys[0..self.key_count], 0..) |k, i| {
            const text = try std.fmt.bufPrint(&buf, "{s}{s}{s}{t}", .{ if (k.mods.ctrl) "Ctrl+" else "", if (k.mods.alt) "Alt+" else "", if (k.mods.shift) "Shift+" else "", k.code });
            try page.label(i, text, .{ .role = .mono, .font_size = 13, .color = if (i == 0) .theme(.foreground) else .theme(.muted) });
        }
    }

    pub fn onAction(self: *TextInput, act: Action) !void {
        switch (act) {
            .changed => |t| self.letters = std.unicode.utf8CountCodepoints(t) catch 0,
            .key => |k| {
                self.key_count = @min(self.key_count + 1, self.keys.len);
                std.mem.copyBackwards(zer0.ui.view.KeyInfo, self.keys[1..self.key_count], self.keys[0 .. self.key_count - 1]);
                self.keys[0] = k;
            },
            .reset => {
                self.key_count = 0;
                self.letters = 0;
                self.ui.?.setText(.field, "");
                self.ui.?.focus(.field);
            },
        }
        self.dirty = true;
    }
};

pub const main = zer0.entry(TextInput, .{ .title = "Text input", .app_id = "zer0-text-input", .width = 480, .height = 420 });

test "typing is counted, keys are listed, and Reset empties both" {
    var h = try zer0.testing.Harness(TextInput).init(std.testing.allocator, std.testing.io, .init(480, 420));
    defer h.deinit();
    try h.click(.field);
    try h.typeText("né");
    try h.key(.arrow_left, .{ .shift = true });
    try std.testing.expectEqual(2, h.app().letters);
    try std.testing.expectEqualStrings("Shift+arrow_left", try h.textOf(0));
    try h.click(.reset);
    try std.testing.expectEqualStrings("", try h.textOf(.field));
    try std.testing.expectEqual(0, h.app().key_count);
}
