const std = @import("std");
const z = @import("zer0");
const sample = @import("sample.zig");
const Editor = @import("main.zig").Editor;

const t = std.testing;

/// An editor in a window that is not on a screen.
const Stand = struct {
    app: z.Application,
    editor: Editor,

    fn init(self: *Stand, lines: usize, seed: u64) !z.testing.User(Editor) {
        self.app = z.testing.application(t.allocator, t.io, .{ .theme = &z.dark });
        self.editor = .{ .app = &self.app, .document = .init(t.allocator, t.io) };
        try self.editor.document.makeUp(lines, seed);
        const size: z.WindowOptions = .{ .width = 1100, .height = 800 };
        return z.testing.user(Editor, try self.app.open(&self.editor, size));
    }

    fn deinit(self: *Stand) void {
        self.app.deinit();
        self.editor.document.deinit();
    }

    fn text(self: *const Stand) []const u8 {
        return self.editor.document.text.items;
    }
};

fn expectInserted(before: []const u8, after: []const u8, at: usize, new: []const u8) !void {
    try t.expectEqual(before.len + new.len, after.len);
    try t.expectEqualStrings(before[0..at], after[0..at]);
    try t.expectEqualStrings(new, after[at..][0..new.len]);
    try t.expectEqualStrings(before[at..], after[at + new.len ..]);
}

test "the made up text is the same for the same seed, and has every kind of line" {
    var texts: [3]std.ArrayList(u8) = @splat(.empty);
    defer for (&texts) |*text| text.deinit(t.allocator);
    for (&texts, [_]u64{ 7, 7, 8 }) |*text, seed| {
        try sample.generate(t.allocator, text, 2000, seed);
    }
    const one = texts[0].items;
    try t.expectEqualStrings(one, texts[1].items);
    try t.expect(!std.mem.eql(u8, one, texts[2].items));
    try t.expectEqual(1999, std.mem.countScalar(u8, one, '\n'));
    try t.expect(std.unicode.utf8ValidateSlice(one));
    for ([_][]const u8{
        "\t",
        "שלום",
        "مرحبا",
        "\u{301}",
        "# Section 1: ",
        "\n\n",
    }) |piece| {
        try t.expect(std.mem.find(u8, one, piece) != null);
    }
    var longest: usize = 0;
    var lines = std.mem.splitScalar(u8, one, '\n');
    while (lines.next()) |line| longest = @max(longest, line.len);
    try t.expect(longest > 1000);
}

test "it opens at the beginning, with the status bar in the window" {
    var stand: Stand = undefined;
    const user = try stand.init(6000, 3);
    defer stand.deinit();
    try t.expectEqualStrings("Lines 6000", try user.textOf(.lines));
    try t.expectEqualStrings("Saved", try user.textOf(.state));
    try t.expectEqualStrings("Ln 1, Col 1", try user.textOf(.caret));
    const status = try user.rectOf(.status);
    try t.expect(status.origin.y + status.size.height <= 800);
    // The names in the outline end where it does.
    const side = try user.rectOf(.outline);
    const first = try user.rectOf(.{ .section = 0 });
    try t.expect(first.origin.x + first.size.width <= side.origin.x + side.size.width);
}

test "typing at the start, in the middle and at the end" {
    var stand: Stand = undefined;
    const user = try stand.init(120, 11);
    defer stand.deinit();
    var before = try t.allocator.dupe(u8, stand.text());
    defer t.allocator.free(before);

    try user.write("Start ");
    try expectInserted(before, stand.text(), 0, "Start ");

    t.allocator.free(before);
    before = try t.allocator.dupe(u8, stand.text());
    const second_line = std.mem.findScalar(u8, before, '\n').? + 1;
    user.window.selectText(.text, second_line, second_line);
    try user.write("Mid ");
    try expectInserted(before, stand.text(), second_line, "Mid ");

    t.allocator.free(before);
    before = try t.allocator.dupe(u8, stand.text());
    try user.press(.end, .{ .ctrl = true });
    try user.write("End");
    try expectInserted(before, stand.text(), before.len, "End");
    try t.expectEqualStrings("Modified", try user.textOf(.state));
}

test "Backspace at the start of a line joins it to the one before" {
    var stand: Stand = undefined;
    const user = try stand.init(40, 5);
    defer stand.deinit();
    const before = try t.allocator.dupe(u8, stand.text());
    defer t.allocator.free(before);
    const at = std.mem.findScalar(u8, before, '\n').? + 1;
    user.window.selectText(.text, at, at);
    try user.press(.backspace, .{});
    try t.expectEqualStrings(before[0 .. at - 1], stand.text()[0 .. at - 1]);
    try t.expectEqualStrings(before[at..], stand.text()[at - 1 ..]);
    try t.expectEqualStrings("Lines 39", try user.textOf(.lines));
}

test "undo takes back what was typed, and redo brings it back" {
    var stand: Stand = undefined;
    const user = try stand.init(30, 9);
    defer stand.deinit();
    const original = try t.allocator.dupe(u8, stand.text());
    defer t.allocator.free(original);
    try user.press(.end, .{ .ctrl = true });
    try user.write(" added words");
    for (0..20) |_| {
        if (std.mem.eql(u8, original, stand.text())) break;
        try user.press(.key_z, .{ .ctrl = true });
    }
    try t.expectEqualStrings(original, stand.text());
    try user.press(.key_z, .{ .ctrl = true, .shift = true });
    try t.expect(!std.mem.eql(u8, original, stand.text()));
}

test "find goes from match to match, and round" {
    var stand: Stand = undefined;
    const user = try stand.init(80, 21);
    defer stand.deinit();
    try user.press(.end, .{ .ctrl = true });
    try user.write("\nneedle one");
    try user.press(.home, .{ .ctrl = true });
    try user.write("needle two ");
    try user.press(.home, .{ .ctrl = true });
    const last = stand.text().len - "needle one".len;

    try user.press(.key_f, .{ .ctrl = true });
    try user.write("needle");
    try t.expectEqual(2, stand.editor.matches);
    for ([_]usize{ 0, last, 0 }) |expected| {
        try user.press(.f3, .{});
        try t.expectEqual(expected, stand.editor.match.?);
        try user.wait(0);
        try t.expectEqual(expected, stand.editor.caret.anchor);
        try t.expectEqual(expected + 6, stand.editor.caret.caret);
    }
    try user.press(.f3, .{ .shift = true });
    try t.expectEqual(last, stand.editor.match.?);
}

test "a section of the outline is gone to" {
    var stand: Stand = undefined;
    const user = try stand.init(450, 2);
    defer stand.deinit();
    try t.expectEqual(3, stand.editor.document.sections.items.len);
    try user.click(.{ .section = 1 });
    try user.wait(0);
    try t.expectEqual(stand.editor.document.sections.items[1], stand.editor.caret.caret);
    try t.expect(try user.isFocused(.text));
}

test "shortcuts change the theme, the wrapping and the outline" {
    var stand: Stand = undefined;
    const user = try stand.init(30, 6);
    defer stand.deinit();
    const before = try t.allocator.dupe(u8, stand.text());
    defer t.allocator.free(before);
    try user.press(.key_t, .{ .ctrl = true, .shift = true });
    try t.expect(stand.app.theme == &z.light);
    try user.press(.key_z, .{ .alt = true });
    try t.expect(!stand.editor.wraps);
    try user.press(.key_o, .{ .ctrl = true, .shift = true });
    try t.expect(!try user.isShown(.outline));
    try t.expectEqualStrings(before, stand.text());

    user.window.focus(.text);
    try user.press(.home, .{ .ctrl = true });
    try user.write("ab");
    try user.press(.enter, .{});
    try user.write("e\u{301}x");
    try user.wait(0);
    try t.expectEqualStrings("Ln 2, Col 3", try user.textOf(.caret));
}

test "a new document asks first, and cannot be undone into the last" {
    var stand: Stand = undefined;
    const user = try stand.init(10, 6);
    defer stand.deinit();
    try user.write("word");
    try user.press(.key_n, .{ .ctrl = true });
    try t.expect(stand.editor.asking != null);
    try t.expect(stand.text().len > 0);
    try user.press(.tab, .{});
    try user.press(.enter, .{});
    try t.expectEqual(null, stand.editor.asking);
    try t.expectEqualStrings("", stand.text());
    user.window.undoText(.text);
    try user.wait(0);
    try t.expectEqualStrings("", stand.text());
}

test "saving again goes to the same file" {
    var tmp = t.tmpDir(.{});
    defer tmp.cleanup();
    var buffer: [std.fs.max_path_bytes]u8 = undefined;
    const path = try std.fmt.bufPrint(&buffer, ".zig-cache/tmp/{s}/note.txt", .{
        tmp.sub_path,
    });
    var stand: Stand = undefined;
    const user = try stand.init(5, 6);
    defer stand.deinit();
    try stand.editor.document.setPath(path);
    try user.write("more");
    try t.expectEqualStrings("Modified", try user.textOf(.state));
    try user.press(.key_s, .{ .ctrl = true });
    try t.expectEqualStrings("Saved", try user.textOf(.state));
    const saved = try tmp.dir.readFileAlloc(t.io, "note.txt", t.allocator, .limited(1 << 20));
    defer t.allocator.free(saved);
    try t.expectEqualStrings(stand.text(), saved);
}
