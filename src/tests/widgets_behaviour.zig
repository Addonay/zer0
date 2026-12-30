//! The behaviour PLAN C.6 and E.2 promise for the built-in widgets, proven by
//! driving small apps through `zer0.testing.Harness`: no window, a test clock.
const std = @import("std");
const testing = @import("../testing.zig");
const reactive = @import("../reactive/root.zig");
const ui = @import("../ui/root.zig");
const app_mod = @import("../app.zig");
const core = @import("../core/root.zig");

const View = ui.View;
const expect = std.testing.expect;
const expectEqual = std.testing.expectEqual;
const expectEqualStrings = std.testing.expectEqualStrings;
const a = std.testing.allocator;
const io = std.testing.io;

/// Keeps the actions an app received, so tests can ask what happened.
fn Log(comptime Action: type) type {
    return struct {
        items: [64]Action = undefined,
        len: usize = 0,

        fn add(self: *@This(), act: Action) void {
            if (self.len < self.items.len) self.items[self.len] = act;
            self.len += 1;
        }

        fn count(self: *const @This(), comptime tag: std.meta.Tag(Action)) usize {
            var n: usize = 0;
            for (self.items[0..@min(self.len, self.items.len)]) |it| {
                if (it == tag) n += 1;
            }
            return n;
        }

        fn last(self: *const @This()) ?Action {
            if (self.len == 0 or self.len > self.items.len) return null;
            return self.items[self.len - 1];
        }
    };
}

// ---- menus ----

const Menus = struct {
    pub const Action = union(enum) { open, save, quit, alpha, beta, undo, copy, zoom, outside };
    log: Log(Action) = .{},

    pub fn init(_: *reactive.Graph) !Menus {
        return .{};
    }

    pub fn view(_: *Menus, v: *View(Action)) !void {
        var root = try v.column(.root, .{ .padding = .all(8), .gap = 8, .width = .{ .percent = 1 }, .height = .{ .percent = 1 } });
        var bar = try root.menuBar(.bar, .{});
        if (try bar.menu(.file, .{ .label = "File" })) |menu| {
            var m = menu;
            try m.menuItem(.open, .{ .label = "Open", .activate = .open });
            try m.menuItem(.save, .{ .label = "Save", .activate = .save });
            if (try m.submenu(.recent, .{ .label = "Recent" })) |sub| {
                var s = sub;
                try s.menuItem(.alpha, .{ .label = "Alpha", .activate = .alpha });
                try s.menuItem(.beta, .{ .label = "Beta", .activate = .beta });
            }
            try m.menuItem(.quit, .{ .label = "Quit", .activate = .quit });
        }
        if (try bar.menu(.edit, .{ .label = "Edit" })) |menu| {
            var m = menu;
            try m.menuItem(.undo, .{ .label = "Undo", .activate = .undo });
            try m.menuItem(.copy, .{ .label = "Copy", .activate = .copy });
        }
        if (try bar.menu(.view, .{ .label = "View" })) |menu| {
            var m = menu;
            try m.menuItem(.zoom, .{ .label = "Zoom", .activate = .zoom });
        }
        try root.button(.outside, .{ .label = "Outside", .activate = .outside, .margin = .{ .top = 200 } });
    }

    pub fn onAction(self: *Menus, act: Action) !void {
        self.log.add(act);
    }
};

fn menus() !testing.Harness(Menus) {
    return testing.Harness(Menus).init(a, io, .init(640, 480));
}

test "C.6 Escape closes the front surface only" {
    var h = try menus();
    defer h.deinit();
    try h.click(.file);
    try h.expectShown(.open);
    try h.click(.recent);
    try h.expectShown(.alpha);
    try h.key(.escape, .{});
    try h.expectHidden(.alpha);
    try h.expectShown(.open);
    try expect((try h.accessOf(.file)).states.expanded);
    try h.key(.escape, .{});
    try h.expectHidden(.open);
    try expect(!(try h.accessOf(.file)).states.expanded);
}

test "C.6 a press outside closes the whole menu chain and is swallowed" {
    var h = try menus();
    defer h.deinit();
    try h.click(.file);
    try h.click(.recent);
    try h.expectShown(.alpha);
    try h.click(.outside);
    try h.expectHidden(.alpha);
    try h.expectHidden(.open);
    try expectEqual(@as(usize, 0), h.app().log.count(.outside));
    // The next press is an ordinary one again.
    try h.click(.outside);
    try expectEqual(@as(usize, 1), h.app().log.count(.outside));
}

test "C.6 Up, Down, Home and End move through a menu and wrap" {
    var h = try menus();
    defer h.deinit();
    try h.click(.file);
    try h.expectFocused(.open);
    try h.key(.arrow_down, .{});
    try h.expectFocused(.save);
    try h.key(.arrow_up, .{});
    try h.expectFocused(.open);
    try h.key(.arrow_up, .{});
    try h.expectFocused(.quit);
    try h.key(.arrow_down, .{});
    try h.expectFocused(.open);
    try h.key(.end, .{});
    try h.expectFocused(.quit);
    try h.key(.home, .{});
    try h.expectFocused(.open);
    // Enter chooses the focused item and closes the menu.
    try h.key(.arrow_down, .{});
    try h.key(.enter, .{});
    try expectEqual(@as(usize, 1), h.app().log.count(.save));
    try h.expectHidden(.open);
}

test "C.6 Right opens a submenu and Left closes it" {
    var h = try menus();
    defer h.deinit();
    try h.click(.file);
    try h.key(.arrow_down, .{});
    try h.key(.arrow_down, .{});
    try h.expectFocused(.recent);
    try h.key(.arrow_right, .{});
    try h.expectShown(.alpha);
    try h.expectFocused(.alpha);
    try h.key(.arrow_down, .{});
    try h.expectFocused(.beta);
    try h.key(.arrow_left, .{});
    try h.expectHidden(.alpha);
    try h.expectShown(.open);
    try h.expectFocused(.recent);
}

test "C.6 Left and Right at the top level move along the menu bar" {
    var h = try menus();
    defer h.deinit();
    try h.click(.file);
    try h.key(.arrow_right, .{});
    try h.expectHidden(.open);
    try h.expectShown(.undo);
    try h.expectFocused(.undo);
    try h.key(.arrow_right, .{});
    try h.expectShown(.zoom);
    // Around the end to the first menu.
    try h.key(.arrow_right, .{});
    try h.expectShown(.open);
    try h.key(.arrow_left, .{});
    try h.expectShown(.zoom);
    try h.expectHidden(.open);
}

test "C.6 typing letters jumps to an item" {
    var h = try menus();
    defer h.deinit();
    try h.click(.file);
    try h.typeText("q");
    try h.expectFocused(.quit);
    try h.typeText("s");
    // "qs" starts nothing; a pause starts a new search.
    try h.expectFocused(.quit);
    try h.advance(1000);
    try h.typeText("s");
    try h.expectFocused(.save);
    try h.advance(1000);
    try h.typeText("o");
    try h.expectFocused(.open);
}

test "C.6 resting on an item for 180 ms opens its submenu and closes its siblings" {
    var h = try menus();
    defer h.deinit();
    try h.click(.file);
    try h.hover(.recent);
    try h.advance(170);
    try h.expectHidden(.alpha);
    try h.advance(10);
    try h.expectShown(.alpha);
    // Focus stays on the item under the pointer.
    try h.expectFocused(.recent);
    try h.hover(.open);
    try h.advance(100);
    try h.expectShown(.alpha);
    try h.advance(80);
    try h.expectHidden(.alpha);
    try h.expectShown(.open);
}

test "C.6 while one menu of a bar is open, moving to another title switches at once" {
    var h = try menus();
    defer h.deinit();
    try h.click(.file);
    try h.hover(.edit);
    try h.expectHidden(.open);
    try h.expectShown(.undo);
    try h.hover(.view);
    try h.expectShown(.zoom);
    try h.expectHidden(.undo);
    // With no menu open, passing over a title opens nothing.
    try h.key(.escape, .{});
    try h.hover(.file);
    try h.advance(300);
    try h.expectHidden(.open);
}

// ---- dialogs ----

const Dialogs = struct {
    pub const Action = union(enum) { ask, ask_later, yes, no, other };
    asking: reactive.Cell(bool),
    log: Log(Action) = .{},

    pub fn init(graph: *reactive.Graph) !Dialogs {
        return .{ .asking = try .create(graph, false) };
    }

    pub fn view(self: *Dialogs, v: *View(Action)) !void {
        var root = try v.column(.root, .{ .padding = .all(8), .gap = 8, .width = .{ .percent = 1 }, .height = .{ .percent = 1 } });
        var bar = try root.menuBar(.bar, .{});
        if (try bar.menu(.file, .{ .label = "File" })) |menu| {
            var m = menu;
            try m.menuItem(.delete, .{ .label = "Delete…", .activate = .ask });
        }
        try root.button(.before, .{ .label = "Before", .activate = .other });
        try root.button(.ask_button, .{ .label = "Ask", .activate = .ask });
        try root.button(.after, .{ .label = "After", .activate = .other });
        if (try v.read(self.asking)) try root.confirm(.question, .{ .title = "Delete it?", .confirm_label = "Delete", .confirm = .yes, .cancel = .no });
    }

    pub fn onAction(self: *Dialogs, act: Action) !void {
        self.log.add(act);
        switch (act) {
            .ask => try self.asking.set(true),
            .yes, .no => try self.asking.set(false),
            else => {},
        }
    }
};

test "C.6 a dialog keeps Tab inside it, and focus returns to what opened it" {
    var h = try testing.Harness(Dialogs).init(a, io, .init(640, 480));
    defer h.deinit();
    try h.click(.ask_button);
    try h.expectShown(.question);
    try h.expectFocused(.cancel);
    try h.key(.tab, .{});
    try h.expectFocused(.confirm);
    try h.key(.tab, .{});
    try h.expectFocused(.cancel);
    try h.key(.tab, .{ .shift = true });
    try h.expectFocused(.confirm);
    // Nothing behind a modal dialog takes a press.
    try h.click(.before);
    try expectEqual(@as(usize, 0), h.app().log.count(.other));
    try h.expectShown(.question);
    try h.key(.escape, .{});
    try h.expectHidden(.question);
    try expectEqual(@as(usize, 1), h.app().log.count(.no));
    try h.expectFocused(.ask_button);
}

test "E.2 a dialog opened from a menu gets focus and gives it back to the menu's button" {
    var h = try testing.Harness(Dialogs).init(a, io, .init(640, 480));
    defer h.deinit();
    try h.click(.file);
    try h.click(.delete);
    try h.expectHidden(.delete);
    try h.expectShown(.question);
    try h.expectFocused(.cancel);
    try h.key(.enter, .{});
    try h.expectHidden(.question);
    try expectEqual(@as(usize, 1), h.app().log.count(.no));
    try h.expectFocused(.file);
}

// ---- tooltips ----

const Tips = struct {
    pub const Action = union(enum) { go };

    pub fn init(_: *reactive.Graph) !Tips {
        return .{};
    }

    pub fn view(_: *Tips, v: *View(Action)) !void {
        var root = try v.column(.root, .{ .padding = .all(8), .gap = 8, .width = .{ .percent = 1 }, .height = .{ .percent = 1 } });
        var row = try root.row(.row, .{ .gap = 8 });
        try row.button(.first, .{ .label = "First", .activate = .go });
        try row.tip("The first");
        try row.button(.second, .{ .label = "Second", .activate = .go });
        try row.tip("The second");
        try row.button(.plain, .{ .label = "Plain", .activate = .go });
        var list = try root.scroll(.list, .{ .height = .{ .px = 100 } });
        for (0..20) |i| try list.label(i, "line", .{});
    }

    pub fn onAction(_: *Tips, _: Action) !void {}
};

test "C.6 a tooltip shows after 500 ms, at once if another was just showing" {
    var h = try testing.Harness(Tips).init(a, io, .init(480, 320));
    defer h.deinit();
    try h.hover(.first);
    try h.advance(480);
    try expect(!h.tipShown());
    try h.advance(20);
    try expectEqualStrings("The first", h.tipText().?);
    try h.hover(.second);
    try expectEqualStrings("The second", h.tipText().?);
    // Off any tip for a while, the delay is back.
    try h.hover(.plain);
    try expect(!h.tipShown());
    try h.advance(1000);
    try h.hover(.first);
    try expect(!h.tipShown());
    try h.advance(500);
    try expect(h.tipShown());
}

test "C.6 a tooltip hides on a press, a key or the wheel, and keyboard focus shows it" {
    var h = try testing.Harness(Tips).init(a, io, .init(480, 320));
    defer h.deinit();
    try h.hover(.first);
    try h.advance(500);
    try expect(h.tipShown());
    try h.press(ui.input_router.PointerButton.left, .{});
    try expect(!h.tipShown());
    try h.release(ui.input_router.PointerButton.left, .{});

    try h.hover(.second);
    try h.advance(500);
    try expect(h.tipShown());
    try h.key(.left_shift, .{});
    try expect(!h.tipShown());

    try h.hover(.first);
    try h.advance(500);
    try expect(h.tipShown());
    try h.rt.handlePointer(.{ .kind = .wheel, .position = h.pointer, .wheel_dy = 1 });
    try h.frame();
    try expect(!h.tipShown());

    // From the keyboard: Tab onto a control with a tip.
    try h.moveTo(.init(470, 310));
    try h.advance(1000);
    try h.click(.plain);
    try h.key(.tab, .{ .shift = true });
    try h.expectFocused(.second);
    try h.advance(500);
    try expectEqualStrings("The second", h.tipText().?);
}

// ---- toasts ----

const Toasts = struct {
    pub const Action = union(enum) { undo };
    ui: ?app_mod.Ui(Action) = null,
    undone: usize = 0,

    pub fn init(_: *reactive.Graph) !Toasts {
        return .{};
    }

    pub fn onStart(self: *Toasts, handle: app_mod.Ui(Action)) !void {
        self.ui = handle;
    }

    pub fn view(_: *Toasts, v: *View(Action)) !void {
        _ = try v.column(.root, .{ .width = .{ .percent = 1 }, .height = .{ .percent = 1 } });
    }

    pub fn onAction(self: *Toasts, act: Action) !void {
        switch (act) {
            .undo => self.undone += 1,
        }
    }
};

test "C.6 at most four toasts show and the oldest goes first" {
    var h = try testing.Harness(Toasts).init(a, io, .init(800, 600));
    defer h.deinit();
    const names = [_][]const u8{ "one", "two", "three", "four", "five" };
    for (names) |n| h.app().ui.?.toast(.{ .title = n, .duration_ms = 0 });
    try h.frame();
    try expect(!try h.isShown(.{ 1, .title }));
    for (2..6) |id| try h.expectShown(.{ id, .title });
    try expectEqualStrings("two", try h.textOf(.{ 2, .title }));
    try expectEqualStrings("five", try h.textOf(.{ 5, .title }));
    // The newest is lowest, nearest the corner.
    try expect((try h.rectOf(5)).origin.y > (try h.rectOf(2)).origin.y);
    // A toast's close button closes it alone.
    try h.click(.{ 3, .close });
    try h.expectHidden(.{ 3, .title });
    try h.expectShown(.{ 4, .title });
}

test "toasts close by themselves, and their button runs its action once" {
    var h = try testing.Harness(Toasts).init(a, io, .init(800, 600));
    defer h.deinit();
    h.app().ui.?.toast(.{ .title = "Saved", .duration_ms = 1000 });
    h.app().ui.?.toast(.{ .title = "Deleted", .duration_ms = 0, .button = .{ .label = "Undo", .action = .undo } });
    try h.frame();
    try h.expectShown(.{ 1, .title });
    try h.advance(1000);
    try h.expectHidden(.{ 1, .title });
    try h.click(.{ 2, .act });
    try expectEqual(@as(usize, 1), h.app().undone);
    try h.expectHidden(.{ 2, .title });
}

// ---- fields the app controls ----

const Fields = struct {
    pub const Action = union(enum) { amount: f64, name: []const u8, reset };
    amount: reactive.Cell(f64),
    /// Bumped to rebuild after the name changes.
    rev: reactive.Cell(u32),
    name: [32]u8 = undefined,
    name_len: usize = 0,
    sent: usize = 0,

    pub fn init(graph: *reactive.Graph) !Fields {
        return .{ .amount = try .create(graph, 2), .rev = try .create(graph, 0) };
    }

    pub fn view(self: *Fields, v: *View(Action)) !void {
        _ = try v.read(self.rev);
        var root = try v.column(.root, .{ .padding = .all(8), .gap = 8 });
        try root.numberField(.amount, .{ .value = try v.read(self.amount), .min = 0, .max = 10, .step = 0.5, .accessible_name = "Amount", .change = .to(.amount) });
        try root.textField(.name, .{ .value = self.name[0..self.name_len], .change = .to(.name) });
        try root.button(.reset, .{ .label = "Reset", .activate = .reset });
    }

    pub fn onAction(self: *Fields, act: Action) !void {
        switch (act) {
            .amount => |n| {
                self.sent += 1;
                try self.amount.set(n);
            },
            .name => |t| {
                // Upper case, to show the field follows what the app decides.
                self.name_len = @min(t.len, self.name.len);
                for (self.name[0..self.name_len], t[0..self.name_len]) |*d, c| d.* = std.ascii.toUpper(c);
                try self.rev.set(try self.rev.get() +% 1);
            },
            .reset => try self.amount.set(7),
        }
    }
};

test "C.6 a field with value follows the app, but leaves \"1.\" alone on the way to \"1.5\"" {
    var h = try testing.Harness(Fields).init(a, io, .init(480, 320));
    defer h.deinit();
    try expectEqualStrings("2.0", try h.textOf(.value));
    try h.click(.value);
    try h.key(.key_a, .{ .ctrl = true });
    try h.typeText("1.");
    try expectEqualStrings("1.", try h.textOf(.value));
    try expectEqual(@as(f64, 1), try h.app().amount.get());
    try h.typeText("5");
    try expectEqualStrings("1.5", try h.textOf(.value));
    try expectEqual(@as(f64, 1.5), try h.app().amount.get());
    // The app changes it: the field shows the app's number.
    try h.click(.reset);
    try expectEqualStrings("7.0", try h.textOf(.value));
    // Up steps it, and the buttons do too, within the limits.
    try h.click(.value);
    try h.key(.arrow_up, .{});
    try expectEqual(@as(f64, 7.5), try h.app().amount.get());
    try h.click(.more);
    try expectEqual(@as(f64, 8), try h.app().amount.get());
    try h.click(.less);
    try h.click(.less);
    try expectEqual(@as(f64, 7), try h.app().amount.get());

    // A text field with value shows what the app makes of each edit.
    try h.click(.name);
    try h.typeText("ada");
    try expectEqualStrings("ADA", try h.textOf(.name));
}


// ---- tables ----

const Table = struct {
    pub const Action = union(enum) { row: usize, sort: usize };
    picked: ?usize = null,
    sorted: ?usize = null,

    pub fn init(_: *reactive.Graph) !Table {
        return .{};
    }

    const columns = [_]ui.widgets.Column{ .{ .title = "Name", .sortable = true }, .{ .title = "Size", .width = .{ .px = 80 }, .alignment = .end } };

    fn row(_: *Table, v: *View(Action), i: usize) anyerror!void {
        var r = try v.tableRow(i, .{ .columns = &columns, .index = i, .activate = .{ .row = i } });
        var buf: [16]u8 = undefined;
        try r.text(std.fmt.bufPrint(&buf, "row {d}", .{i}) catch "");
        try r.text("1 KB");
    }

    pub fn view(self: *Table, v: *View(Action)) !void {
        var root = try v.column(.root, .{ .padding = .all(8), .width = .{ .percent = 1 }, .height = .{ .percent = 1 } });
        try root.table(.table, .{ .columns = &columns, .count = 400, .sort_change = .to(.sort) }, self, row);
    }

    pub fn onAction(self: *Table, act: Action) !void {
        switch (act) {
            .row => |i| self.picked = i,
            .sort => |c| self.sorted = c,
        }
    }
};

fn expectInside(h: anytype, inner: anytype, outer: anytype) !void {
    const r = try h.rectOf(inner);
    const o = try h.rectOf(outer);
    if (r.origin.y < o.origin.y - 0.5 or r.bottom() > o.bottom() + 0.5) {
        std.debug.print("{any} at y {d}..{d} is outside {any} at {d}..{d}\n", .{ inner, r.origin.y, r.bottom(), outer, o.origin.y, o.bottom() });
        return error.TestUnexpectedResult;
    }
}

test "B.4 table rows: Up and Down walk past the built rows and keep the focused row in sight" {
    var h = try testing.Harness(Table).init(a, io, .init(400, 300));
    defer h.deinit();
    try h.click(.{ .rows, 0 });
    try expectEqual(@as(?usize, 0), h.app().picked);
    try h.expectFocused(.{ .rows, 0 });
    for (0..40) |_| try h.key(.arrow_down, .{});
    try h.expectFocused(.{ .rows, 40 });
    try expectInside(&h, .{ .rows, 40 }, .rows);
    for (0..15) |_| try h.key(.arrow_up, .{});
    try h.expectFocused(.{ .rows, 25 });
    try expectInside(&h, .{ .rows, 25 }, .rows);
    try h.key(.enter, .{});
    try expectEqual(@as(?usize, 25), h.app().picked);
}

test "B.4 table rows: Home and End go to the first and last row, built or not" {
    var h = try testing.Harness(Table).init(a, io, .init(400, 300));
    defer h.deinit();
    try h.click(.{ .rows, 1 });
    try h.key(.end, .{});
    try h.expectFocused(.{ .rows, 399 });
    try expectInside(&h, .{ .rows, 399 }, .rows);
    try h.key(.home, .{});
    try h.expectFocused(.{ .rows, 0 });
    try expectInside(&h, .{ .rows, 0 }, .rows);
    // A page is the rows in sight less one, so one row stays for context.
    try h.key(.page_down, .{});
    const k = h.focusedKey().?.index;
    try expect(k >= 4 and k <= 8);
    try expectInside(&h, .{ .rows, k }, .rows);
    try h.key(.page_up, .{});
    try h.expectFocused(.{ .rows, 0 });
}

test "table headers sort, and keep the column's alignment" {
    var h = try testing.Harness(Table).init(a, io, .init(400, 300));
    defer h.deinit();
    try h.click(.{ .header, 0 });
    try expectEqual(@as(?usize, 0), h.app().sorted);
    const cell = try h.rectOf(.{ .header, 0 });
    const title = try h.rectOf(.{ .header, 0, .title });
    try expect(title.origin.x - cell.origin.x < 16);
    // The fixed column on the right ends its text at the right.
    const size_cell = try h.rectOf(.{ .rows, 0, 1 });
    const size_text = try h.rectOf(.{ .rows, 0, 1, .text });
    try expect(size_cell.right() - size_text.right() < 16);
}



// ---- choosing ----

const cities = [_][]const u8{ "Oslo", "Osaka", "Ottawa", "Paris", "Perth" };

const Choosing = struct {
    pub const Action = union(enum) { typed: []const u8, chose: usize, submitted, size: usize, copy, paste, open_context, open_city };
    ui: ?app_mod.Ui(Action) = null,
    rev: reactive.Cell(u32),
    text: [32]u8 = undefined,
    text_len: usize = 0,
    offered: [cities.len][]const u8 = undefined,
    offered_len: usize = 0,
    chosen: ?[]const u8 = null,
    size: ?usize = null,
    log: Log(Action) = .{},

    pub fn init(graph: *reactive.Graph) !Choosing {
        var c: Choosing = .{ .rev = try .create(graph, 0) };
        c.filter();
        return c;
    }

    pub fn onStart(self: *Choosing, handle: app_mod.Ui(Action)) !void {
        self.ui = handle;
    }

    fn filter(self: *Choosing) void {
        self.offered_len = 0;
        if (self.text_len == 0) return;
        for (cities) |c| if (std.ascii.startsWithIgnoreCase(c, self.text[0..self.text_len]) and c.len != self.text_len) {
            self.offered[self.offered_len] = c;
            self.offered_len += 1;
        };
    }

    pub fn view(self: *Choosing, v: *View(Action)) !void {
        _ = try v.read(self.rev);
        var root = try v.column(.root, .{ .padding = .all(8), .gap = 8, .width = .{ .percent = 1 }, .height = .{ .percent = 1 } });
        try root.autocomplete(.city, .{ .options = self.offered[0..self.offered_len], .value = self.text[0..self.text_len], .change = .to(.typed), .choose = .to(.chose), .submit = .submitted });
        try root.select(.size, .{ .options = &.{ "Small", "Medium", "Large" }, .selected = self.size, .change = .to(.size) });
        var area = try root.column(.area, .{ .width = .{ .px = 200 }, .height = .{ .px = 80 } });
        try area.label(.hint, "Right-click", .{});
        if (try area.contextMenu(.context, .{})) |m| {
            var menu = m;
            try menu.menuItem(.copy, .{ .label = "Copy", .activate = .copy });
            try menu.menuItem(.paste, .{ .label = "Paste", .activate = .paste });
        }
        try root.button(.open_context, .{ .label = "Open context", .activate = .open_context });
        try root.button(.open_city, .{ .label = "Open city", .activate = .open_city });
    }

    pub fn onAction(self: *Choosing, act: Action) !void {
        self.log.add(act);
        switch (act) {
            .typed => |t| {
                self.text_len = @min(t.len, self.text.len);
                @memcpy(self.text[0..self.text_len], t[0..self.text_len]);
                self.filter();
            },
            .chose => |i| {
                const c = self.offered[i];
                @memcpy(self.text[0..c.len], c);
                self.text_len = c.len;
                self.chosen = c;
                self.filter();
            },
            .size => |i| self.size = i,
            .open_context => self.ui.?.setOpen(.context, true),
            .open_city => self.ui.?.setOpen(.city, true),
            else => {},
        }
        try self.rev.set(try self.rev.get() +% 1);
    }
};

test "autocomplete offers, marks with Up and Down, and Enter chooses" {
    var h = try testing.Harness(Choosing).init(a, io, .init(480, 400));
    defer h.deinit();
    try h.click(.city);
    try h.typeText("O");
    // The list opens with the first option marked, focus staying in the field.
    try expect((try h.accessOf(.city)).states.expanded);
    try h.expectFocused(.city);
    try expect((try h.accessOf(.{ .root, 0 })).states.selected);
    try h.key(.arrow_down, .{});
    try expect((try h.accessOf(.{ .root, 1 })).states.selected);
    try h.key(.enter, .{});
    try expectEqualStrings("Osaka", h.app().chosen.?);
    try expectEqualStrings("Osaka", try h.textOf(.city));
    try expect(!(try h.accessOf(.city)).states.expanded);
    try h.expectFocused(.city);
    // With no list open, Enter submits.
    try h.key(.enter, .{});
    try expectEqual(@as(usize, 1), h.app().log.count(.submitted));
}

test "autocomplete: a click on an option chooses it" {
    var h = try testing.Harness(Choosing).init(a, io, .init(480, 400));
    defer h.deinit();
    try h.click(.city);
    try h.typeText("P");
    try h.click(.{ .root, 1 });
    try expectEqualStrings("Perth", h.app().chosen.?);
    try expectEqualStrings("Perth", try h.textOf(.city));
}

test "B.4 autocomplete: a press on the field while the list is open moves the caret and keeps the list" {
    var h = try testing.Harness(Choosing).init(a, io, .init(480, 400));
    defer h.deinit();
    try h.click(.city);
    try h.typeText("Ot");
    try expect((try h.accessOf(.city)).states.expanded);
    // Press at the start of the field: the caret goes there and typing lands in front.
    const r = try h.rectOf(.city);
    try h.moveTo(.init(r.origin.x + 2, r.origin.y + r.size.height / 2));
    try h.press(ui.input_router.PointerButton.left, .{});
    try h.release(ui.input_router.PointerButton.left, .{});
    try expect((try h.accessOf(.city)).states.expanded);
    try h.expectFocused(.city);
    try h.key(.delete, .{});
    try expectEqualStrings("t", try h.textOf(.city));
}

test "B.4 Ui.setOpen reaches a context menu and an autocomplete list" {
    var h = try testing.Harness(Choosing).init(a, io, .init(480, 400));
    defer h.deinit();
    try h.click(.open_context);
    try h.expectShown(.copy);
    // It opens in the middle of the area it belongs to.
    const area = try h.rectOf(.area);
    const item = try h.rectOf(.copy);
    try expect(item.origin.y >= area.origin.y + area.size.height / 2 - 1);
    try h.key(.escape, .{});
    try h.expectHidden(.copy);
    h.app().ui.?.setOpen(.context, true);
    try h.frame();
    try h.expectShown(.copy);
    h.app().ui.?.setOpen(.context, false);
    try h.frame();
    try h.expectHidden(.copy);

    try h.click(.city);
    try h.typeText("O");
    try h.key(.escape, .{});
    try expect(!(try h.accessOf(.city)).states.expanded);
    try h.click(.open_city);
    try expect((try h.accessOf(.city)).states.expanded);
}

test "a context menu opens at the pointer after a right click and runs its item" {
    var h = try testing.Harness(Choosing).init(a, io, .init(480, 400));
    defer h.deinit();
    const r = try h.rectOf(.area);
    try h.moveTo(.init(r.origin.x + 30, r.origin.y + 20));
    try h.press(ui.input_router.PointerButton.right, .{});
    try h.release(ui.input_router.PointerButton.right, .{});
    try h.expectShown(.copy);
    const item = try h.rectOf(.copy);
    try expect(@abs(item.origin.x - (r.origin.x + 30)) < 16 and @abs(item.origin.y - (r.origin.y + 20)) < 16);
    try h.click(.paste);
    try expectEqual(@as(usize, 1), h.app().log.count(.paste));
    try h.expectHidden(.copy);
}

test "select opens with Down, marks the chosen option, and sends the choice" {
    var h = try testing.Harness(Choosing).init(a, io, .init(480, 400));
    defer h.deinit();
    try h.click(.size);
    // Its list is at least as wide as the button.
    const button = try h.rectOf(.size);
    const option = try h.rectOf(.{ .root, 2 });
    try expect(option.size.width >= button.size.width - 12);
    try h.click(.{ .root, 2 });
    try expectEqual(@as(?usize, 2), h.app().size);
    try expectEqualStrings("Large", try h.textOf(.size));
    try h.expectFocused(.size);
    try h.key(.arrow_down, .{});
    try h.expectFocused(.{ .root, 2 });
    try h.key(.arrow_up, .{});
    try h.key(.enter, .{});
    try expectEqual(@as(?usize, 1), h.app().size);
}
