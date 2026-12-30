//! Multi-line editing, caret behaviour, rich and selectable text, driven
//! through a whole `UiRuntime` on the dummy GPU backend (D.2, I.18, I.19).
const std = @import("std");
const core = @import("../core/root.zig");
const reactive = @import("../reactive/root.zig");
const ui = @import("../ui/root.zig");
const scene = @import("../scene/root.zig");
const gpu = @import("gpu");
const renderer_mod = @import("../renderer/root.zig");
const app_mod = @import("../app.zig");

const dummy_sig: renderer_mod.gpu_renderer.TargetSignature = .{
    .color_format = .rgba8,
    .depth_format = .depth,
    .sample_count = 1,
};

fn frame(rt: anytype, t_ns: i64) !void {
    _ = try rt.prepareFrame(core.time.Instant.fromNs(t_ns), 0.0, 1.0, dummy_sig, 480, 360, scene.color_space.LinearPremul.black_opaque);
    rt.promoteCandidate();
}

fn typeText(rt: anytype, text: []const u8) !void {
    var view = std.unicode.Utf8View.initUnchecked(text);
    var it = view.iterator();
    while (it.nextCodepoint()) |cp| {
        if (cp == '\n') try rt.handleKey(.{ .code = .enter, .down = true }) else try rt.handleChar(cp);
    }
}

fn key(rt: anytype, code: ui.input_router.KeyCode, mods: struct { shift: bool = false, ctrl: bool = false }) !void {
    try rt.handleKey(.{ .code = code, .down = true, .shift = mods.shift, .ctrl = mods.ctrl });
}

const AreaApp = struct {
    pub const Action = union(enum) { changed: []const u8, submit, ctl_changed: []const u8 };
    changes: u32 = 0,
    submits: u32 = 0,
    read_only: bool = false,
    tab_inserts: bool = false,
    submit_on_enter: bool = false,
    wrap: bool = true,
    max_bytes: ?usize = null,
    area_width: f32 = 220,
    ctl_buf: [256]u8 = undefined,
    ctl_len: usize = 0,

    pub fn init(_: *reactive.Graph) !@This() {
        return .{};
    }

    pub fn view(self: *@This(), v: *ui.View(Action)) !void {
        var root = try v.column(.root, .{ .gap = 10, .padding = core.geometry.Insets.all(12) });
        try root.textArea(.notes, .{
            .placeholder = "Write here",
            .width = .{ .px = self.area_width },
            .rows = 4,
            .font_size = 14,
            .read_only = self.read_only,
            .tab_inserts = self.tab_inserts,
            .submit_on_enter = self.submit_on_enter,
            .wrap = self.wrap,
            .max_bytes = self.max_bytes,
            .change = .to(.changed),
            .submit = .submit,
        });
        try root.textField(.after, .{ .width = .{ .px = 120 } });
        try root.textArea(.ctl, .{ .width = .{ .px = 200 }, .rows = 2, .value = self.ctl_buf[0..self.ctl_len], .change = .to(.ctl_changed) });
    }

    pub fn onAction(self: *@This(), a: Action) !void {
        switch (a) {
            .changed => self.changes += 1,
            .submit => self.submits += 1,
            .ctl_changed => |text| {
                // Upper-case what is typed: the area follows the app.
                self.ctl_len = @min(text.len, self.ctl_buf.len);
                for (text[0..self.ctl_len], 0..) |c, i| self.ctl_buf[i] = std.ascii.toUpper(c);
            },
        }
    }
};

fn makeRuntime(dev: *gpu.Device) !*app_mod.UiRuntime(AreaApp) {
    const rt = try app_mod.UiRuntime(AreaApp).create(std.testing.allocator, std.testing.io, dev, 1, core.geometry.Size.init(480, 360));
    errdefer rt.destroy();
    try frame(rt, 0);
    try key(rt, .tab, .{});
    return rt;
}

fn testDevice() !gpu.Device {
    return gpu.Device.init(std.testing.allocator, .{ .backend = .dummy, .defaults = .{ .color_format = .rgba8, .depth_format = .depth } });
}

fn entryOf(rt: anytype, k: anytype) !*app_mod.editing.FieldEntry {
    const m = (try rt.resolveMountByKey(k)).?;
    return rt.fields.get(m).?;
}

test "text area: line breaks, vertical moves keep the column, line edges, pages, scrolling" {
    var dev = try testDevice();
    defer dev.deinit();
    const rt = try makeRuntime(&dev);
    defer rt.destroy();
    try std.testing.expect(rt.isInputFocused());

    // The first and third lines share their first nine characters, so the
    // same column is at the same x in a proportional font.
    try typeText(rt, "a long first line\nab\na long fifth line");
    try std.testing.expectEqualStrings("a long first line\nab\na long fifth line", (try rt.fieldTextOf(.notes)).?);
    try frame(rt, 1);
    const e = try entryOf(rt, .notes);
    try std.testing.expectEqual(3, e.layout.lines.items.len);

    // From column 9 of the third line, Up passes the short line and comes
    // back to the same column on the first.
    try key(rt, .home, .{});
    for (0..9) |_| try key(rt, .arrow_right, .{});
    const start = e.field.caret;
    try key(rt, .arrow_up, .{});
    try std.testing.expectEqual(20, e.field.caret); // end of "ab"
    try key(rt, .arrow_up, .{});
    try std.testing.expectEqual(start - 21, e.field.caret);
    try key(rt, .arrow_down, .{});
    try key(rt, .arrow_down, .{});
    try std.testing.expectEqual(start, e.field.caret);
    // Up on the first line goes to the start, Down on the last to the end.
    for (0..3) |_| try key(rt, .arrow_up, .{});
    try std.testing.expectEqual(0, e.field.caret);
    for (0..3) |_| try key(rt, .arrow_down, .{});
    try std.testing.expectEqual(e.field.text().len, e.field.caret);
    // Shift+Up selects back to the same column a line up.
    try key(rt, .arrow_up, .{ .shift = true });
    try std.testing.expect(e.field.hasSelection());
    try std.testing.expectEqual(e.field.text().len, e.field.anchor);

    // Ctrl+Home and Ctrl+End reach the ends of the text.
    try key(rt, .home, .{ .ctrl = true });
    try std.testing.expectEqual(0, e.field.caret);
    try key(rt, .end, .{ .ctrl = true });
    try std.testing.expectEqual(e.field.text().len, e.field.caret);

    // A paragraph longer than the width wraps; Home and End stay on the
    // visual line, and End at a wrap is drawn on the upper line.
    try key(rt, .enter, .{});
    try typeText(rt, "one two three four five six seven eight nine ten eleven twelve");
    try frame(rt, 2);
    try std.testing.expect(e.layout.lines.items.len >= 5);
    const last = e.layout.lines.items[e.layout.lines.items.len - 1];
    try std.testing.expect(!e.layout.lines.items[e.layout.lines.items.len - 2].hard);
    try key(rt, .home, .{});
    try std.testing.expectEqual(last.start, e.field.caret);
    try key(rt, .arrow_up, .{});
    try key(rt, .end, .{});
    try std.testing.expectEqual(ui.text_area.Affinity.upstream, e.field.affinity);
    try std.testing.expectEqual(last.start, e.field.caret);
    try frame(rt, 3);
    try std.testing.expectEqual(e.layout.lines.items.len - 2, e.layout.lineIndexOf(.{ .offset = e.field.caret, .affinity = e.field.affinity }));

    // Many lines: the view follows the caret down and back up.
    for (0..20) |_| try typeText(rt, "\nmore");
    try frame(rt, 4);
    try std.testing.expect(e.scroll_y > 0);
    try std.testing.expect(e.caret_y - e.scroll_y >= 0 and e.caret_y + e.caret_h - e.scroll_y <= e.last_inner_h + 0.5);
    try key(rt, .page_up, .{});
    const after_page = e.field.caret;
    try std.testing.expect(after_page < e.field.text().len);
    try key(rt, .page_down, .{});
    try std.testing.expect(e.field.caret > after_page);
    try key(rt, .home, .{ .ctrl = true });
    try frame(rt, 5);
    try std.testing.expectEqual(0, e.scroll_y);

    // The wheel scrolls the area, and the view does not snap back to the
    // caret until the caret moves.
    try rt.handlePointer(.{ .kind = .wheel, .position = .init(40, 30), .wheel_dy = 1 });
    try frame(rt, 6);
    try std.testing.expect(e.scroll_y > 0);
    const scrolled = e.scroll_y;
    try frame(rt, 7);
    try std.testing.expectEqual(scrolled, e.scroll_y);
    try key(rt, .arrow_right, .{});
    try frame(rt, 8);
    try std.testing.expectEqual(0, e.scroll_y);
}

test "text area: clicks place the caret on the right line, three clicks take the paragraph" {
    var dev = try testDevice();
    defer dev.deinit();
    const rt = try makeRuntime(&dev);
    defer rt.destroy();
    try typeText(rt, "first\nsecond line here\nthird");
    try frame(rt, 1);
    const e = try entryOf(rt, .notes);
    const m = (try rt.resolveMountByKey(.notes)).?;
    const rect = rt.host.tree.resolveConst(m).?.rect;
    const line1 = e.layout.lines.items[1];
    const y = rect.origin.y + e.pad_y + line1.top + line1.height * 0.5;
    try rt.handlePointer(.{ .kind = .down, .position = .init(rect.origin.x + e.pad_x + 1, y) });
    try rt.handlePointer(.{ .kind = .up, .position = .init(rect.origin.x + e.pad_x + 1, y) });
    try std.testing.expectEqual(6, e.field.caret);
    try std.testing.expect(!e.field.hasSelection());

    // Drag down to the third line selects across the break.
    try rt.handlePointer(.{ .kind = .down, .position = .init(rect.origin.x + e.pad_x + 1, y) });
    const line2 = e.layout.lines.items[2];
    try rt.handlePointer(.{ .kind = .move, .position = .init(rect.origin.x + 200, rect.origin.y + e.pad_y + line2.top + 2) });
    try rt.handlePointer(.{ .kind = .up, .position = .init(rect.origin.x + 200, rect.origin.y + e.pad_y + line2.top + 2) });
    try std.testing.expectEqualStrings("second line here\nthird", e.field.selectedText());

    try rt.handlePointer(.{ .kind = .down, .position = .init(rect.origin.x + e.pad_x + 30, y), .clicks = 3 });
    try rt.handlePointer(.{ .kind = .up, .position = .init(rect.origin.x + e.pad_x + 30, y), .clicks = 3 });
    try std.testing.expectEqualStrings("second line here", e.field.selectedText());
}

test "text area: Tab, Enter modes, read-only, length limit, placeholder, undo by word" {
    var dev = try testDevice();
    defer dev.deinit();
    const rt = try makeRuntime(&dev);
    defer rt.destroy();
    const e = try entryOf(rt, .notes);

    // Placeholder shows while empty, and the caret has a line to stand on.
    try frame(rt, 1);
    try std.testing.expectEqualStrings("Write here", e.placeholder());
    try std.testing.expectEqual(1, e.layout.lines.items.len);

    // Tab moves focus unless the area types tabs.
    try key(rt, .tab, .{});
    try std.testing.expect(!(try rt.resolveMountByKey(.notes)).?.eql(rt.host.focus.current()));
    try key(rt, .tab, .{ .shift = true });
    rt.app.tab_inserts = true;
    rt.needs_rebuild = true;
    try frame(rt, 2);
    try typeText(rt, "a");
    try key(rt, .tab, .{});
    try typeText(rt, "b");
    try std.testing.expectEqualStrings("a\tb", e.field.text());

    // Enter breaks the line; Ctrl+Enter submits. With submit_on_enter,
    // Enter submits and Shift+Enter breaks.
    try key(rt, .enter, .{});
    try key(rt, .enter, .{ .ctrl = true });
    try std.testing.expectEqualStrings("a\tb\n", e.field.text());
    try std.testing.expectEqual(1, rt.app.submits);
    rt.app.submit_on_enter = true;
    rt.needs_rebuild = true;
    try frame(rt, 3);
    try key(rt, .enter, .{});
    try std.testing.expectEqual(2, rt.app.submits);
    try key(rt, .enter, .{ .shift = true });
    try std.testing.expectEqualStrings("a\tb\n\n", e.field.text());

    // Typing is undone a word at a time, line breaks on their own.
    try typeText(rt, "hello world");
    try key(rt, .key_z, .{ .ctrl = true });
    try std.testing.expectEqualStrings("a\tb\n\nhello ", e.field.text());
    try key(rt, .key_z, .{ .ctrl = true });
    try std.testing.expectEqualStrings("a\tb\n\n", e.field.text());
    try key(rt, .key_z, .{ .ctrl = true });
    try std.testing.expectEqualStrings("a\tb\n", e.field.text());

    // Read-only: no typing, no breaks, but movement and selection work.
    rt.app.read_only = true;
    rt.needs_rebuild = true;
    try frame(rt, 4);
    try typeText(rt, "x");
    try key(rt, .enter, .{ .shift = true });
    try key(rt, .backspace, .{});
    try std.testing.expectEqualStrings("a\tb\n", e.field.text());
    try key(rt, .home, .{ .ctrl = true });
    try key(rt, .end, .{ .shift = true });
    try std.testing.expectEqualStrings("a\tb", e.field.selectedText());

    // The length limit keeps what fits of a paste.
    rt.app.read_only = false;
    rt.app.max_bytes = 8;
    rt.needs_rebuild = true;
    try frame(rt, 5);
    try key(rt, .end, .{ .ctrl = true });
    try rt.handlePasteText("line\r\nmore");
    try std.testing.expectEqualStrings("a\tb\nline", e.field.text());
}

test "text area: input method preedit across lines, caret rectangle follows the line, commit is one undo" {
    var dev = try testDevice();
    defer dev.deinit();
    const rt = try makeRuntime(&dev);
    defer rt.destroy();
    const e = try entryOf(rt, .notes);
    try typeText(rt, "top\nsecond");
    try frame(rt, 1);
    const before = rt.focusedInputImeOptions().?;

    try rt.handlePreeditText("にほん", .{ 9, 9 });
    try frame(rt, 2);
    try std.testing.expectEqualStrings("top\nsecond", e.field.text());
    // The layout shows the composition on the second line.
    try std.testing.expectEqual(2, e.layout.lines.items.len);
    try std.testing.expectEqual("second".len + "にほん".len, e.layout.lines.items[1].end - e.layout.lines.items[1].start);
    const during = rt.focusedInputImeOptions().?;
    try std.testing.expect(during.caret.y > before.area.y + 10);
    try std.testing.expect(during.caret.x > before.caret.x);
    try std.testing.expectEqualStrings("top\nsecond", during.surrounding);

    _ = try rt.fields.commitPreeditText(&rt.host.tree, (try rt.resolveMountByKey(.notes)).?, "日本");
    try frame(rt, 3);
    try std.testing.expectEqualStrings("top\nsecond日本", e.field.text());
    try key(rt, .key_z, .{ .ctrl = true });
    try std.testing.expectEqualStrings("top\nsecond", e.field.text());

    // Moving the caret up a line moves the candidate window with it.
    try key(rt, .arrow_up, .{});
    try frame(rt, 4);
    const up = rt.focusedInputImeOptions().?;
    try std.testing.expect(up.caret.y < during.caret.y);
}

test "text area: a controlled value follows the app" {
    var dev = try testDevice();
    defer dev.deinit();
    const rt = try makeRuntime(&dev);
    defer rt.destroy();
    try key(rt, .tab, .{});
    try key(rt, .tab, .{});
    try typeText(rt, "ab\nc");
    // The app keeps its value in plain fields, so ask for the rebuild.
    rt.needs_rebuild = true;
    try frame(rt, 1);
    const e = try entryOf(rt, .ctl);
    try std.testing.expectEqualStrings("AB\nC", e.field.text());
    try std.testing.expectEqualStrings("AB\nC", rt.app.ctl_buf[0..rt.app.ctl_len]);
    try std.testing.expectEqual(4, e.field.caret);
}

test "rewrap oracle: the editor's lines equal a cold layout after every edit and width change" {
    var dev = try testDevice();
    defer dev.deinit();
    const rt = try makeRuntime(&dev);
    defer rt.destroy();
    const e = try entryOf(rt, .notes);
    const a = std.testing.allocator;

    const Check = struct {
        fn run(runtime: anytype, entry: *app_mod.editing.FieldEntry) !void {
            const alloc = std.testing.allocator;
            const disp = try entry.ensureDisplayText(alloc);
            const m = (try runtime.resolveMountByKey(.notes)).?;
            const inner_w = @max(runtime.host.tree.resolveConst(m).?.rect.size.width - 20.0, 16.0);
            var cold_label = try renderer_mod.ShapedLabel.init(alloc, 14, 17.5);
            defer cold_label.deinit();
            _ = try cold_label.update(&runtime.text, app_mod.editing.FieldRegistry.multilineConfig(entry, disp, runtime.primary_family, 14, inner_w));
            var cold: ui.text_area.Layout = .{};
            defer cold.deinit(alloc);
            try cold.fromBuffer(alloc, &cold_label.buffer, disp, 17.5);
            try std.testing.expectEqual(cold.lines.items.len, entry.layout.lines.items.len);
            for (cold.lines.items, entry.layout.lines.items) |c, w| {
                try std.testing.expectEqual(c.start, w.start);
                try std.testing.expectEqual(c.end, w.end);
                try std.testing.expectEqual(c.hard, w.hard);
                try std.testing.expectEqual(c.top, w.top);
                try std.testing.expectEqualSlices(ui.text_area.Stop, cold.stopsOf(c), entry.layout.stopsOf(w));
            }
        }
    };

    const words = "The quick brown fox jumps over the lazy dog, then naps in the sun until evening falls.";
    try typeText(rt, words);
    try frame(rt, 1);
    try Check.run(rt, e);
    // Edits in the middle that move wrap points.
    try key(rt, .home, .{ .ctrl = true });
    for (0..4) |_| try key(rt, .arrow_right, .{});
    try typeText(rt, "very, very ");
    try frame(rt, 2);
    try Check.run(rt, e);
    for (0..6) |_| try key(rt, .delete, .{});
    try frame(rt, 3);
    try Check.run(rt, e);
    try key(rt, .enter, .{});
    try frame(rt, 4);
    try Check.run(rt, e);
    // 220 -> 140 -> 220: rewrapping back gives the first layout again.
    var first: std.ArrayList(ui.text_area.Line) = .empty;
    defer first.deinit(a);
    try first.appendSlice(a, e.layout.lines.items);
    rt.app.area_width = 140;
    rt.needs_rebuild = true;
    try frame(rt, 5);
    try frame(rt, 6);
    try Check.run(rt, e);
    try std.testing.expect(e.layout.lines.items.len > first.items.len);
    rt.app.area_width = 220;
    rt.needs_rebuild = true;
    try frame(rt, 7);
    try frame(rt, 8);
    try Check.run(rt, e);
    try std.testing.expectEqual(first.items.len, e.layout.lines.items.len);
    for (first.items, e.layout.lines.items) |f, l| {
        try std.testing.expectEqual(f.start, l.start);
        try std.testing.expectEqual(f.end, l.end);
    }
}

test "caret blinks with timed wakeups, steady under reduced motion, quiet when unfocused" {
    var dev = try testDevice();
    defer dev.deinit();
    const rt = try makeRuntime(&dev);
    defer rt.destroy();
    const ms = std.time.ns_per_ms;
    const e = try entryOf(rt, .notes);
    try rt.pump(.fromNs(0));
    try std.testing.expect(e.caret_visible);
    try std.testing.expectEqual(530 * ms, rt.nextWake(.fromNs(0)).?);
    rt.needs_paint = false;
    try rt.pump(.fromNs(600 * ms));
    try std.testing.expect(!e.caret_visible);
    try std.testing.expect(rt.needs_paint);
    // Typing shows the caret at once.
    try typeText(rt, "x");
    try rt.pump(.fromNs(650 * ms));
    try std.testing.expect(e.caret_visible);
    // Idle for ten seconds: steady, no more wakeups.
    try rt.pump(.fromNs(650 * ms + 10 * std.time.ns_per_s));
    try std.testing.expect(e.caret_visible);
    try std.testing.expect(rt.nextWake(.fromNs(650 * ms + 10 * std.time.ns_per_s)) == null);
    // A window without focus does not blink or wake.
    try key(rt, .arrow_left, .{});
    rt.handleWindowUnfocused();
    try rt.pump(.fromNs(20 * std.time.ns_per_s));
    try std.testing.expect(rt.nextWake(.fromNs(20 * std.time.ns_per_s)) == null);
    rt.handleWindowFocused();
    // Reduced motion: the caret never turns off.
    rt.setReduceMotion(true);
    try rt.pump(.fromNs(30 * std.time.ns_per_s));
    try rt.pump(.fromNs(30 * std.time.ns_per_s + 600 * ms));
    try std.testing.expect(e.caret_visible);
    try std.testing.expect(rt.nextWake(.fromNs(30 * std.time.ns_per_s + 600 * ms)) == null);
}

const RichApp = struct {
    pub const Action = union(enum) { open: []const u8, other };
    opened_buf: [64]u8 = undefined,
    opened_len: usize = 0,
    opens: u32 = 0,

    pub fn init(_: *reactive.Graph) !@This() {
        return .{};
    }

    pub fn view(_: *@This(), v: *ui.View(Action)) !void {
        var root = try v.column(.root, .{ .gap = 10, .padding = core.geometry.Insets.all(12) });
        try root.richText(.para, &.{
            .{ .text = "Read " },
            .{ .text = "the guide", .weight = 700, .underline = true, .color = .{ .r = 0.2, .g = 0.4, .b = 1 }, .link = "guide" },
            .{ .text = " or ", .italic = true },
            .{ .text = "BIG", .size = 30, .strike = true },
        }, .{ .font_size = 14, .link = .to(.open), .width = .{ .px = 400 } });
        try root.label(.quote, "first words here\nsecond paragraph", .{ .selectable = true, .font_size = 14, .features = &.{.{ .tag = "tnum".* }} });
        try root.button(.btn, .{ .label = "Elsewhere", .activate = .other });
    }

    pub fn onAction(self: *@This(), a: Action) !void {
        switch (a) {
            .open => |link| {
                self.opens += 1;
                self.opened_len = @min(link.len, self.opened_buf.len);
                @memcpy(self.opened_buf[0..self.opened_len], link[0..self.opened_len]);
            },
            .other => {},
        }
    }
};

var test_primary: [64]u8 = undefined;
var test_primary_len: usize = 0;
fn recordPrimary(_: ?*anyopaque, text: []const u8) void {
    test_primary_len = @min(text.len, test_primary.len);
    @memcpy(test_primary[0..test_primary_len], text[0..test_primary_len]);
}

test "rich text: runs shape with their styles, and a click on a link sends its text" {
    var dev = try testDevice();
    defer dev.deinit();
    const rt = try app_mod.UiRuntime(RichApp).create(std.testing.allocator, std.testing.io, &dev, 1, core.geometry.Size.init(480, 360));
    defer rt.destroy();
    try frame(rt, 0);
    try frame(rt, 1);
    const m = (try rt.resolveMountByKey(.para)).?;
    try std.testing.expectEqualStrings("Read the guide or BIG", rt.host.tree.labelOf(m).?);
    const label = &rt.labels.getPtr(m).?.label;
    try std.testing.expect(label.rich);
    // The 30 px run makes the paragraph taller than one 14 px line.
    try std.testing.expect(label.measured_height > 30);
    var it = label.buffer.layoutRuns();
    const run = it.next().?;
    try std.testing.expectEqual(2, run.decorations.len);

    // Find the x of "guide" and of "Read" from the shaped glyphs.
    var guide_x: f32 = 0;
    var read_x: f32 = 0;
    for (run.glyphs) |g| {
        if (g.start == 9) guide_x = g.x + g.w * 0.5;
        if (g.start == 1) read_x = g.x + g.w * 0.5;
    }
    const rect = rt.host.tree.resolveConst(m).?.rect;
    const y = rect.origin.y + run.line_top + run.line_height * 0.5;
    try rt.handlePointer(.{ .kind = .down, .position = .init(rect.origin.x + read_x, y) });
    try rt.handlePointer(.{ .kind = .up, .position = .init(rect.origin.x + read_x, y) });
    try std.testing.expectEqual(0, rt.app.opens);
    try rt.handlePointer(.{ .kind = .down, .position = .init(rect.origin.x + guide_x, y) });
    try rt.handlePointer(.{ .kind = .up, .position = .init(rect.origin.x + guide_x, y) });
    try std.testing.expectEqual(1, rt.app.opens);
    try std.testing.expectEqualStrings("guide", rt.app.opened_buf[0..rt.app.opened_len]);
}

test "selectable label: drag, double and triple click, Ctrl+C and the primary selection" {
    var dev = try testDevice();
    defer dev.deinit();
    const rt = try app_mod.UiRuntime(RichApp).create(std.testing.allocator, std.testing.io, &dev, 1, core.geometry.Size.init(480, 360));
    defer rt.destroy();
    var clip_ctx: u8 = 0;
    rt.fields.set_clip_ctx = &clip_ctx;
    rt.fields.set_primary_fn = recordPrimary;
    try frame(rt, 0);
    try frame(rt, 1);
    const m = (try rt.resolveMountByKey(.quote)).?;
    const rect = rt.host.tree.resolveConst(m).?.rect;
    const label = &rt.labels.getPtr(m).?.label;
    var it = label.buffer.layoutRuns();
    const first = it.next().?;
    const second = it.next().?;
    const y1 = rect.origin.y + first.line_top + first.line_height * 0.5;
    const y2 = rect.origin.y + second.line_top + second.line_height * 0.5;

    // Drag from the start of the first line into the second.
    try rt.handlePointer(.{ .kind = .down, .position = .init(rect.origin.x + 0.5, y1) });
    try rt.handlePointer(.{ .kind = .move, .position = .init(rect.origin.x + 1000, y2) });
    try rt.handlePointer(.{ .kind = .up, .position = .init(rect.origin.x + 1000, y2) });
    try frame(rt, 2);
    try std.testing.expectEqualStrings("first words here\nsecond paragraph", test_primary[0..test_primary_len]);

    // A double click takes a word, a triple click the paragraph.
    var words_x: f32 = 0;
    for (first.glyphs) |g| {
        if (g.start == 7) words_x = g.x + g.w * 0.5;
    }
    try rt.handlePointer(.{ .kind = .down, .position = .init(rect.origin.x + words_x, y1), .clicks = 2 });
    try rt.handlePointer(.{ .kind = .up, .position = .init(rect.origin.x + words_x, y1), .clicks = 2 });
    try std.testing.expectEqualStrings("words", test_primary[0..test_primary_len]);
    try rt.handlePointer(.{ .kind = .down, .position = .init(rect.origin.x + words_x, y2), .clicks = 3 });
    try rt.handlePointer(.{ .kind = .up, .position = .init(rect.origin.x + words_x, y2), .clicks = 3 });
    try std.testing.expectEqualStrings("second paragraph", test_primary[0..test_primary_len]);

    // Ctrl+C copies it.
    try key(rt, .key_c, .{ .ctrl = true });
    try std.testing.expectEqualStrings("second paragraph", rt.fields.clipboard.items);
    try frame(rt, 3);

    // A press elsewhere clears it, and Ctrl+C then copies nothing new.
    const b = rt.host.tree.resolveConst((try rt.resolveMountByKey(.btn)).?).?.rect;
    try rt.handlePointer(.{ .kind = .down, .position = .init(b.origin.x + 5, b.origin.y + 5) });
    try rt.handlePointer(.{ .kind = .up, .position = .init(b.origin.x + 5, b.origin.y + 5) });
    try std.testing.expect(rt.label_selection.isEmpty());
}

test "random edits keep the shaped lines and the line map equal to a cold start" {
    const a = std.testing.allocator;
    var fsys = (try renderer_mod.text_system.testFontSystem(a, std.testing.io)) orelse return error.SkipZigTest;
    defer fsys.deinit();
    var prng = std.Random.DefaultPrng.init(0x5eed);
    const rng = prng.random();
    const pieces = [_][]const u8{
        "a",          "word ",                                 "\n", "\r\n", "\r", "\n\r", "\n\n", "\t",
        "שלום ",
        "e\u{301}",
        "日本語",
        "two\nlines", "a long run of words that has to wrap ", "",   "x\n",
    };
    var text: std.ArrayList(u8) = .empty;
    defer text.deinit(a);
    var warm = try renderer_mod.ShapedLabel.init(a, 14, 17.5);
    defer warm.deinit();
    var map: ui.text_area.Layout = .{};
    defer map.deinit(a);
    var in_place: usize = 0;
    for (0..600) |round| {
        // Replace a random stretch, cut at character boundaries.
        var from = rng.uintAtMost(usize, text.items.len);
        while (from > 0 and from < text.items.len and text.items[from] & 0xc0 == 0x80) from -= 1;
        var to = @min(text.items.len, from + if (round % 50 == 49) text.items.len else rng.uintAtMost(usize, 12));
        while (to < text.items.len and text.items[to] & 0xc0 == 0x80) to += 1;
        const many = if (rng.uintLessThan(u8, 3) == 0) @as(usize, 0) else rng.uintAtMost(usize, 4);
        try text.replaceRange(a, from, to - from, "");
        for (0..many) |_| try text.insertSlice(a, from, pieces[rng.uintLessThan(usize, pieces.len)]);

        const cfg: renderer_mod.text_system.LabelConfig = .{
            .text = text.items,
            .font_size = 14,
            .line_height = 17.5,
            .max_width = if (round % 40 < 20) 160 else 220,
            .wrap = .word_or_glyph,
            .family = "Test Sans",
            .max_height = null,
        };
        const before = warm.shape_count;
        if (!try warm.updateWith(&fsys, cfg)) continue;
        try std.testing.expectEqual(before + 1, warm.shape_count);
        switch (warm.change) {
            .all => try map.fromBuffer(a, &warm.buffer, text.items, 17.5),
            .lines => |c| {
                in_place += 1;
                try map.replaceLines(a, &warm.buffer, c.first, c.old_end, c.new_end);
            },
        }

        var cold = try renderer_mod.ShapedLabel.init(a, 14, 17.5);
        defer cold.deinit();
        _ = try cold.updateWith(&fsys, cfg);
        var cold_map: ui.text_area.Layout = .{};
        defer cold_map.deinit(a);
        try cold_map.fromBuffer(a, &cold.buffer, text.items, 17.5);

        errdefer std.debug.print("round {d}, text {f}\n", .{ round, std.ascii.hexEscape(text.items, .lower) });
        try std.testing.expectEqual(cold.buffer.lines.items.len, warm.buffer.lines.items.len);
        for (cold.buffer.lines.items, warm.buffer.lines.items) |*c, *w| {
            try std.testing.expectEqualStrings(c.textSlice(), w.textSlice());
            try std.testing.expectEqual(c.ending, w.ending);
        }
        try std.testing.expectEqual(cold.measured_width, warm.measured_width);
        try std.testing.expectEqual(cold.measured_height, warm.measured_height);
        try std.testing.expectEqual(cold.line_count, warm.line_count);
        try std.testing.expectEqualSlices(ui.text_area.Line, cold_map.lines.items, map.lines.items);
        try std.testing.expectEqualSlices(ui.text_area.Stop, cold_map.stops.items, map.stops.items);
        try std.testing.expectEqual(cold_map.height, map.height);
        try std.testing.expectEqual(cold_map.width, map.width);
    }
    try std.testing.expect(in_place > 400);
}
