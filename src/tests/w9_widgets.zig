//! Behaviour of the widgets stream W9 added: radio groups, toggle buttons,
//! sheets, banners, cards and the small display widgets, driven through
//! `zer0.testing.Harness`.
const std = @import("std");
const testing = @import("../testing.zig");
const reactive = @import("../reactive/root.zig");
const ui = @import("../ui/root.zig");

const View = ui.View;
const expect = std.testing.expect;
const expectEqual = std.testing.expectEqual;
const a = std.testing.allocator;
const io = std.testing.io;

// ---- radio group, toggle button ----

const Choices = struct {
    pub const Action = union(enum) { size: usize, bold, before, after };
    size: ?usize = 1,
    bold: bool = false,
    changes: usize = 0,

    dirty: bool = false,

    /// Plain fields are not cells, so say when the view must be built again.
    pub fn consumeNeedsRebuild(self: *Choices) bool {
        defer self.dirty = false;
        return self.dirty;
    }

    pub fn init(_: *reactive.Graph) !Choices {
        return .{};
    }

    pub fn view(self: *Choices, v: *View(Action)) !void {
        var root = try v.column(.root, .{ .padding = .all(8), .gap = 8 });
        try root.button(.before, .{ .label = "Before", .activate = .before });
        try root.radioGroup(.sizes, .{ .options = &.{ "Small", "Medium", "Large" }, .selected = self.size, .accessible_name = "Size", .change = .to(.size) });
        try root.toggleButton(.bold, .{ .label = "Bold", .pressed = self.bold, .activate = .bold });
        try root.button(.after, .{ .label = "After", .activate = .after });
    }

    pub fn onAction(self: *Choices, act: Action) !void {
        self.dirty = true;
        switch (act) {
            .size => |i| {
                self.size = i;
                self.changes += 1;
            },
            .bold => self.bold = !self.bold,
            else => {},
        }
    }
};

test "W9 a radio group is one tab stop, on the chosen option" {
    var h = try testing.Harness(Choices).init(a, io, .init(400, 400));
    defer h.deinit();
    try h.click(.before);
    try h.key(.tab, .{});
    try h.expectFocused(.{ .sizes, 1 });
    try h.key(.tab, .{});
    try h.expectFocused(.bold);
    try h.key(.tab, .{ .shift = true });
    try h.expectFocused(.{ .sizes, 1 });
    try h.key(.tab, .{ .shift = true });
    try h.expectFocused(.before);
}

test "W9 the arrow keys move through a radio group and choose as they go" {
    var h = try testing.Harness(Choices).init(a, io, .init(400, 400));
    defer h.deinit();
    try h.click(.{ .sizes, 1 });
    try h.key(.arrow_down, .{});
    try h.expectFocused(.{ .sizes, 2 });
    try expectEqual(@as(?usize, 2), h.app().size);
    // It wraps, as radio groups do.
    try h.key(.arrow_down, .{});
    try h.expectFocused(.{ .sizes, 0 });
    try expectEqual(@as(?usize, 0), h.app().size);
    try h.key(.end, .{});
    try expectEqual(@as(?usize, 2), h.app().size);
    try expect((try h.accessOf(.{ .sizes, 2 })).states.checked);
    try expect(!(try h.accessOf(.{ .sizes, 0 })).states.checked);
    // Leaving and coming back lands on the new choice.
    try h.key(.tab, .{});
    try h.key(.tab, .{ .shift = true });
    try h.expectFocused(.{ .sizes, 2 });
}

test "W9 a toggle button reports pressed and flips" {
    var h = try testing.Harness(Choices).init(a, io, .init(400, 400));
    defer h.deinit();
    try expectEqual(@import("../os/root.zig").AccessRole.toggle_button, (try h.accessOf(.bold)).role);
    try expect(!(try h.accessOf(.bold)).states.checked);
    try h.click(.bold);
    try expect(h.app().bold);
    try expect((try h.accessOf(.bold)).states.checked);
    try h.key(.space, .{});
    try expect(!h.app().bold);
}

// ---- sheet ----

const Sheets = struct {
    pub const Action = union(enum) { open, close, save, behind };
    shown: bool = false,
    modal: bool = true,
    side: ui.floating.Side = .right,
    behind: usize = 0,

    dirty: bool = false,

    /// Plain fields are not cells, so say when the view must be built again.
    pub fn consumeNeedsRebuild(self: *Sheets) bool {
        defer self.dirty = false;
        return self.dirty;
    }

    pub fn init(_: *reactive.Graph) !Sheets {
        return .{};
    }

    pub fn view(self: *Sheets, v: *View(Action)) !void {
        var root = try v.column(.root, .{ .padding = .all(8), .gap = 8, .width = .{ .percent = 1 }, .height = .{ .percent = 1 } });
        try root.button(.open, .{ .label = "Details", .activate = .open });
        try root.button(.behind, .{ .label = "Behind", .activate = .behind });
        if (!self.shown) return;
        var s = try root.sheet(.panel, .{ .side = self.side, .size = 240, .modal = self.modal, .accessible_name = "Details", .dismiss = .close, .initial_focus = "save" });
        try s.label(.title, "Details", .{});
        try s.textField(.name, .{});
        var buttons = try s.row(.buttons, .{ .gap = 8 });
        try buttons.button(.save, .{ .label = "Save", .activate = .save });
    }

    pub fn onAction(self: *Sheets, act: Action) !void {
        self.dirty = true;
        switch (act) {
            .open => self.shown = true,
            .close, .save => self.shown = false,
            .behind => self.behind += 1,
        }
    }
};

test "W9 a sheet hugs its edge, takes focus where asked and gives it back" {
    var h = try testing.Harness(Sheets).init(a, io, .init(800, 600));
    defer h.deinit();
    try h.click(.open);
    try h.advance(400);
    const r = try h.rectOf(.panel);
    try expectEqual(@as(f32, 240), r.size.width);
    try expectEqual(@as(f32, 600), r.size.height);
    try expectEqual(@as(f32, 560), r.origin.x);
    try expectEqual(@as(f32, 0), r.origin.y);
    // Focus goes to the control it named, past the field before it.
    try h.expectFocused(.save);
    // Tab stays inside.
    try h.key(.tab, .{});
    try h.key(.tab, .{});
    try h.expectFocused(.save);
    try h.key(.escape, .{});
    try h.advance(400);
    try h.expectHidden(.panel);
    try h.expectFocused(.open);
}

test "W9 a press beside a modal sheet closes it; a sheet that is not modal lets the page work" {
    var h = try testing.Harness(Sheets).init(a, io, .init(800, 600));
    defer h.deinit();
    try h.click(.open);
    try h.advance(400);
    try h.click(.behind);
    try h.advance(400);
    try h.expectHidden(.panel);
    try expectEqual(@as(usize, 0), h.app().behind);

    h.app().side = .left;
    h.app().dirty = true;
    try h.click(.open);
    try h.advance(400);
    try expectEqual(@as(f32, 0), (try h.rectOf(.panel)).origin.x);
    try h.key(.escape, .{});
    try h.advance(400);

    h.app().modal = false;
    h.app().side = .bottom;
    h.app().dirty = true;
    try h.click(.open);
    try h.advance(400);
    const r = try h.rectOf(.panel);
    try expectEqual(@as(f32, 360), r.origin.y);
    try expectEqual(@as(f32, 800), r.size.width);
    try h.click(.behind);
    try expectEqual(@as(usize, 1), h.app().behind);
    try h.expectShown(.panel);
}

// ---- banner, card, empty state, breadcrumb, pagination, stepper ----

const Pages = struct {
    pub const Action = union(enum) { retry, hide, open_card, go: usize, page: usize, step: usize, add };
    banner: bool = true,
    page: usize = 4,
    step: usize = 1,
    last: ?Action = null,

    dirty: bool = false,

    /// Plain fields are not cells, so say when the view must be built again.
    pub fn consumeNeedsRebuild(self: *Pages) bool {
        defer self.dirty = false;
        return self.dirty;
    }

    pub fn init(_: *reactive.Graph) !Pages {
        return .{};
    }

    pub fn view(self: *Pages, v: *View(Action)) !void {
        var root = try v.column(.root, .{ .padding = .all(8), .gap = 8, .width = .{ .percent = 1 } });
        if (self.banner) try root.banner(.offline, .{ .tone = .warning, .title = "Offline", .body = "Changes are kept here.", .action_label = "Retry", .action = .retry, .dismiss = .hide });
        try root.breadcrumb(.trail, .{ .items = &.{ "Home", "Docs", "Widgets" }, .navigate = .to(.go) });
        var c = try root.card(.card, .{ .title = "Card", .subtitle = "Click me", .activate = .open_card });
        try c.label(.body, "Body", .{ .pointer_transparent = true });
        try root.pagination(.pages, .{ .page = self.page, .count = 20, .change = .to(.page) });
        try root.stepper(.steps, .{ .steps = &.{ "Cart", "Address", "Pay" }, .current = self.step, .change = .to(.step) });
        try root.avatar(.who, .{ .name = "Ada Lovelace", .size = 40 });
        try root.progressRing(.ring, .{ .value = 0.25 });
        try root.emptyState(.empty, .{ .title = "No files", .action_label = "Add", .action = .add });
    }

    pub fn onAction(self: *Pages, act: Action) !void {
        self.dirty = true;
        self.last = act;
        switch (act) {
            .hide => self.banner = false,
            .page => |p| self.page = p,
            .step => |s| self.step = s,
            else => {},
        }
    }
};

test "W9 a banner says what it is, offers its action and closes" {
    var h = try testing.Harness(Pages).init(a, io, .init(800, 700));
    defer h.deinit();
    const node = try h.accessOf(.offline);
    try expectEqual(@import("../os/root.zig").AccessRole.alert, node.role);
    try h.click(.{ .offline, .end, .act });
    try expect(h.app().last.? == .retry);
    try h.click(.{ .offline, .end, .close });
    try h.expectHidden(.offline);
}

test "W9 breadcrumb links go up; the last level is not a link" {
    var h = try testing.Harness(Pages).init(a, io, .init(800, 700));
    defer h.deinit();
    try h.click(.{ .trail, 1 });
    try expectEqual(@as(usize, 1), h.app().last.?.go);
    try expectEqual(@import("../os/root.zig").AccessRole.link, (try h.accessOf(.{ .trail, 0 })).role);
    try expectEqual(@import("../os/root.zig").AccessRole.label, (try h.accessOf(.{ .trail, 2 })).role);
}

test "W9 pagination shows the pages near this one and steps" {
    var h = try testing.Harness(Pages).init(a, io, .init(800, 700));
    defer h.deinit();
    try h.expectShown(.{ .pages, 3 });
    try h.expectShown(.{ .pages, 5 });
    try h.expectHidden(.{ .pages, 7 });
    try h.expectShown(.{ .pages, 19 });
    try expect((try h.accessOf(.{ .pages, 4 })).states.selected);
    try h.click(.{ .pages, .next });
    try expectEqual(@as(usize, 5), h.app().page);
    try h.click(.{ .pages, 19 });
    try expectEqual(@as(usize, 19), h.app().page);
    try expect((try h.accessOf(.{ .pages, .next })).states.disabled);
    try h.click(.{ .pages, .previous });
    try expectEqual(@as(usize, 18), h.app().page);
}

test "W9 a stepper goes back to finished steps but not ahead" {
    var h = try testing.Harness(Pages).init(a, io, .init(800, 700));
    defer h.deinit();
    try expect((try h.accessOf(.{ .steps, 0 })).states.checked);
    try expect((try h.accessOf(.{ .steps, 1 })).states.selected);
    try h.click(.{ .steps, 2 });
    try expectEqual(@as(usize, 1), h.app().step);
    try h.click(.{ .steps, 0 });
    try expectEqual(@as(usize, 0), h.app().step);
}

test "W9 card, avatar, ring and empty state" {
    var h = try testing.Harness(Pages).init(a, io, .init(800, 900));
    defer h.deinit();
    try h.click(.{ .card, .body });
    try expect(h.app().last.? == .open_card);
    const who = try h.accessOf(.who);
    try expectEqual(@import("../os/root.zig").AccessRole.image, who.role);
    try std.testing.expectEqualStrings("AL", try h.textOf(.{ .who, .initials }));
    try expectEqual(@as(f32, 40), (try h.rectOf(.who)).size.width);
    try expectEqual(@import("../os/root.zig").AccessRole.progressbar, (try h.accessOf(.ring)).role);
    try h.click(.{ .empty, .act });
    try expect(h.app().last.? == .add);
}

// ---- range slider ----

const Prices = struct {
    pub const Action = union(enum) { span: ui.widgets.Range };
    low: f32 = 20,
    high: f32 = 80,
    sent: usize = 0,
    dirty: bool = false,

    pub fn consumeNeedsRebuild(self: *Prices) bool {
        defer self.dirty = false;
        return self.dirty;
    }

    pub fn init(_: *reactive.Graph) !Prices {
        return .{};
    }

    pub fn view(self: *Prices, v: *View(Action)) !void {
        var root = try v.column(.root, .{ .padding = .all(20) });
        try root.rangeSlider(.price, .{ .low = self.low, .high = self.high, .min = 0, .max = 100, .step = 1, .min_gap = 10, .width = .{ .px = 236 }, .change = .to(.span) });
    }

    pub fn onAction(self: *Prices, act: Action) !void {
        self.dirty = true;
        self.sent += 1;
        self.low = act.span.low;
        self.high = act.span.high;
    }
};

test "W9 a range slider's thumbs sit at their values and move with the keys, never crossing" {
    var h = try testing.Harness(Prices).init(a, io, .init(400, 200));
    defer h.deinit();
    // 236 wide: each thumb moves along 236 - 2 * 18 = 200 pixels.
    const box = try h.rectOf(.price);
    const lo = try h.rectOf(.{ .price, .line, "low" });
    const hi = try h.rectOf(.{ .price, .line, "high" });
    try std.testing.expectApproxEqAbs(box.origin.x + 40, lo.origin.x, 0.5);
    try std.testing.expectApproxEqAbs(box.origin.x + 18 + 160, hi.origin.x, 0.5);
    const node = try h.accessOf(.{ .price, .line, "low" });
    try expectEqual(@import("../os/root.zig").AccessRole.slider, node.role);

    try h.click(.{ .price, .line, "low" });
    try h.key(.arrow_right, .{});
    try expectEqual(@as(f32, 21), h.app().low);
    try expectEqual(@as(f32, 80), h.app().high);
    try h.key(.page_up, .{});
    try expectEqual(@as(f32, 31), h.app().low);
    // End stops short of the other thumb by the gap.
    try h.key(.end, .{});
    try expectEqual(@as(f32, 70), h.app().low);
    try h.key(.tab, .{});
    try h.expectFocused(.{ .price, .line, "high" });
    try h.key(.home, .{});
    try expectEqual(@as(f32, 80), h.app().high);
    try h.key(.end, .{});
    try expectEqual(@as(f32, 100), h.app().high);
}

test "W9 dragging a range slider's thumb, and pressing its track, move the nearer end" {
    var h = try testing.Harness(Prices).init(a, io, .init(400, 200));
    defer h.deinit();
    const box = try h.rectOf(.price);
    const y = box.origin.y + box.size.height * 0.5;
    // Drag the low thumb to 50 (centre at 9 + 100).
    try h.drag(.{ .price, "low" }, @import("../core/root.zig").geometry.Point.init(box.origin.x + 9 + 100, y));
    try expectEqual(@as(f32, 50), h.app().low);
    try expectEqual(@as(f32, 80), h.app().high);
    // It stops at the gap, however far the pointer goes.
    try h.drag(.{ .price, "low" }, @import("../core/root.zig").geometry.Point.init(box.origin.x + 230, y));
    try expectEqual(@as(f32, 70), h.app().low);
    // A press near the right end of the track takes the high thumb there.
    try h.moveTo(.init(box.origin.x + 18 + 9 + 190, y));
    try h.press(0, .{});
    try h.release(0, .{});
    try expectEqual(@as(f32, 95), h.app().high);
    try expectEqual(@as(f32, 70), h.app().low);
}

// ---- tab bar ----

const Tabbed = struct {
    pub const Action = union(enum) { show: usize, before };
    shown: usize = 0,
    follow: bool = true,
    dirty: bool = false,

    pub fn consumeNeedsRebuild(self: *Tabbed) bool {
        defer self.dirty = false;
        return self.dirty;
    }

    pub fn init(_: *reactive.Graph) !Tabbed {
        return .{};
    }

    pub fn view(self: *Tabbed, v: *View(Action)) !void {
        var root = try v.column(.root, .{ .padding = .all(8), .gap = 8 });
        try root.button(.before, .{ .label = "Before", .activate = .before });
        var body = try root.tabBar(.views, .{ .tabs = &.{ "General", "Network", "Advanced" }, .selected = self.shown, .follow_focus = self.follow, .change = .to(.show) });
        try body.button(.inside, .{ .label = "Inside" });
    }

    pub fn onAction(self: *Tabbed, act: Action) !void {
        self.dirty = true;
        if (act == .show) self.shown = act.show;
    }
};

test "W9 a tab bar is one tab stop and shows tabs as the arrows reach them" {
    var h = try testing.Harness(Tabbed).init(a, io, .init(500, 300));
    defer h.deinit();
    try h.click(.before);
    try h.key(.tab, .{});
    try h.expectFocused(.{ .views, .tabs, 0 });
    try h.key(.arrow_right, .{});
    try h.expectFocused(.{ .views, .tabs, 1 });
    try expectEqual(@as(usize, 1), h.app().shown);
    try h.key(.tab, .{});
    try h.expectFocused(.{ .views, .panel, .inside });
    try h.key(.tab, .{ .shift = true });
    try h.expectFocused(.{ .views, .tabs, 1 });
    // Without follow_focus the arrows only move; Enter shows.
    h.app().follow = false;
    h.app().dirty = true;
    try h.frame();
    try h.key(.arrow_right, .{});
    try expectEqual(@as(usize, 1), h.app().shown);
    try h.key(.enter, .{});
    try expectEqual(@as(usize, 2), h.app().shown);
}

// ---- toasts held while used, second button ----

const Toasting = struct {
    pub const Action = union(enum) { undo, view, other };
    ui: ?@import("../app.zig").Ui(Action) = null,
    last: ?Action = null,

    pub fn init(_: *reactive.Graph) !Toasting {
        return .{};
    }

    pub fn onStart(self: *Toasting, handle: @import("../app.zig").Ui(Action)) !void {
        self.ui = handle;
    }

    pub fn view(_: *Toasting, v: *View(Action)) !void {
        var root = try v.column(.root, .{ .padding = .all(8), .width = .{ .percent = 1 }, .height = .{ .percent = 1 } });
        try root.button(.other, .{ .label = "Elsewhere", .activate = .other });
    }

    pub fn onAction(self: *Toasting, act: Action) !void {
        self.last = act;
    }
};

test "W9 a toast's time stops while the pointer is on it, and goes on after" {
    var h = try testing.Harness(Toasting).init(a, io, .init(800, 600));
    defer h.deinit();
    h.app().ui.?.toast(.{ .title = "Saved", .duration_ms = 1000 });
    try h.frame();
    try h.advance(600);
    try h.hover(.{ 1, .title });
    try h.advance(2000);
    try h.expectShown(.{ 1, .title });
    try h.hover(.other);
    // What it had left, but long enough to read it again.
    try h.advance(1400);
    try h.expectShown(.{ 1, .title });
    try h.advance(200);
    try h.expectHidden(.{ 1, .title });
}

test "W9 a toast's time stops while focus is in it; a toast can have two buttons" {
    var h = try testing.Harness(Toasting).init(a, io, .init(800, 600));
    defer h.deinit();
    h.app().ui.?.toast(.{ .title = "Deleted", .duration_ms = 1000, .button = .{ .label = "Undo", .action = .undo }, .second = .{ .label = "View", .action = .view } });
    try h.frame();
    h.handle().focus(.act2);
    try h.frame();
    try h.expectFocused(.{ 1, .act2 });
    try h.advance(3000);
    try h.expectShown(.{ 1, .title });
    try h.key(.enter, .{});
    try expect(h.app().last.? == .view);
    try h.expectHidden(.{ 1, .title });
}

// ---- dialog ----

const Asking = struct {
    pub const Action = union(enum) { open, close, save, keep };
    open: bool = false,
    restore: bool = true,
    dirty: bool = false,

    pub fn consumeNeedsRebuild(self: *Asking) bool {
        defer self.dirty = false;
        return self.dirty;
    }

    pub fn init(_: *reactive.Graph) !Asking {
        return .{};
    }

    pub fn view(self: *Asking, v: *View(Action)) !void {
        var root = try v.column(.root, .{ .padding = .all(8), .gap = 8, .width = .{ .percent = 1 }, .height = .{ .percent = 1 } });
        try root.button(.open, .{ .label = "Rename", .activate = .open });
        try root.button(.keep, .{ .label = "Keep", .activate = .keep });
        var d = try root.dialog(.rename, .{ .title = "Rename", .open = self.open, .dismiss = .close, .initial_focus = "save", .restore_focus = self.restore });
        try d.textField(.name, .{});
        var buttons = try d.row(.buttons, .{ .gap = 8 });
        try buttons.button(.cancel, .{ .label = "Cancel", .activate = .close });
        try buttons.button(.save, .{ .label = "Save", .activate = .save });
    }

    pub fn onAction(self: *Asking, act: Action) !void {
        self.dirty = true;
        switch (act) {
            .open => self.open = true,
            .close, .save => self.open = false,
            .keep => {},
        }
    }
};

test "W9 a dialog is modal, focuses what it names and gives focus back, or not" {
    var h = try testing.Harness(Asking).init(a, io, .init(800, 600));
    defer h.deinit();
    try h.expectHidden(.rename);
    try h.click(.open);
    try h.advance(300);
    try h.expectShown(.rename);
    try h.expectFocused(.save);
    try expect((try h.accessOf(.rename)).states.modal);
    try h.key(.tab, .{});
    try h.expectFocused(.name);
    try h.key(.escape, .{});
    try h.advance(300);
    try h.expectHidden(.rename);
    try h.expectFocused(.open);

    h.app().restore = false;
    h.app().dirty = true;
    try h.click(.open);
    try h.advance(300);
    try h.click(.save);
    try h.advance(300);
    try h.expectHidden(.rename);
    try expect(!try h.isFocused(.open));
}

// ---- submenu aim ----

const Aiming = struct {
    pub const Action = union(enum) { a, b, c, x, y };

    pub fn init(_: *reactive.Graph) !Aiming {
        return .{};
    }

    pub fn view(_: *Aiming, v: *View(Action)) !void {
        var root = try v.column(.root, .{ .padding = .all(8), .width = .{ .percent = 1 }, .height = .{ .percent = 1 } });
        var bar = try root.menuBar(.bar, .{});
        if (try bar.menu(.file, .{ .label = "File" })) |menu| {
            var m = menu;
            if (try m.submenu(.recent, .{ .label = "Recent" })) |sub| {
                var s = sub;
                try s.menuItem(.x, .{ .label = "X", .activate = .x });
                try s.menuItem(.y, .{ .label = "Y", .activate = .y });
            }
            try m.menuItem(.a, .{ .label = "A", .activate = .a });
            try m.menuItem(.b, .{ .label = "B", .activate = .b });
            try m.menuItem(.c, .{ .label = "C", .activate = .c });
        }
    }

    pub fn onAction(_: *Aiming, _: Action) !void {}
};

test "W9 moving across siblings towards an open submenu keeps it open" {
    var h = try testing.Harness(Aiming).init(a, io, .init(800, 600));
    defer h.deinit();
    try h.click(.file);
    try h.hover(.recent);
    try h.advance(200);
    try h.expectShown(.x);
    const item = try h.rectOf(.recent);
    const sub = try h.rectOf(.x);
    // From the left of Recent, slant down and right across A towards Y.
    const start = @import("../core/root.zig").geometry.Point.init(item.origin.x + 20, item.origin.y + item.size.height * 0.5);
    try h.moveTo(start);
    const a_rect = try h.rectOf(.a);
    const target_x = sub.origin.x - 4;
    const via = @import("../core/root.zig").geometry.Point.init(start.x + (target_x - start.x) * 0.8, a_rect.origin.y + a_rect.size.height * 0.5);
    try h.moveTo(via);
    try h.advance(100);
    try h.expectShown(.x);
    try h.expectFocused(.recent);
    // Into the submenu: it is still there to use.
    try h.hover(.y);
    try h.advance(50);
    try h.expectShown(.y);
    try h.click(.y);
    // Resting on a sibling, not heading anywhere, still switches.
    try h.click(.file);
    try h.hover(.recent);
    try h.advance(200);
    try h.expectShown(.x);
    try h.hover(.c);
    try h.moveTo(.init((try h.rectOf(.c)).origin.x + 4, (try h.rectOf(.c)).origin.y + 4));
    try h.advance(400);
    try h.expectHidden(.x);
    try h.expectFocused(.c);
}

// ---- combobox: marked is not chosen ----

const Combo = struct {
    pub const Action = union(enum) { typed: []const u8, chose: usize };
    chosen: ?usize = 1,
    dirty: bool = false,

    pub fn consumeNeedsRebuild(self: *Combo) bool {
        defer self.dirty = false;
        return self.dirty;
    }

    pub fn init(_: *reactive.Graph) !Combo {
        return .{};
    }

    pub fn view(self: *Combo, v: *View(Action)) !void {
        var root = try v.column(.root, .{ .padding = .all(8), .width = .{ .percent = 1 }, .height = .{ .percent = 1 } });
        try root.autocomplete(.city, .{ .options = &.{ "Oslo", "Osaka", "Ottawa" }, .value = "O", .selected = self.chosen, .change = .to(.typed), .choose = .to(.chose) });
    }

    pub fn onAction(self: *Combo, act: Action) !void {
        self.dirty = true;
        if (act == .chose) self.chosen = act.chose;
    }
};

test "W9 a combobox ticks the chosen option and marks another for Enter" {
    var h = try testing.Harness(Combo).init(a, io, .init(480, 400));
    defer h.deinit();
    try h.click(.city);
    try h.key(.arrow_down, .{});
    try expect((try h.accessOf(.city)).states.expanded);
    try expect((try h.accessOf(.{ .root, 1 })).states.selected);
    try h.key(.arrow_down, .{});
    try h.key(.arrow_down, .{});
    try expectEqual((try h.accessOf(.{ .root, 2 })).id, (try h.accessOf(.city)).active_descendant);
    try expect((try h.accessOf(.{ .root, 1 })).states.selected);
    try expect(!(try h.accessOf(.{ .root, 2 })).states.selected);
    try h.key(.enter, .{});
    try expectEqual(@as(?usize, 2), h.app().chosen);
    try expectEqual(@as(u64, 0), (try h.accessOf(.city)).active_descendant);
}

// ---- choosing several rows ----

const Files = struct {
    pub const Action = union(enum) { pick: ui.widgets.SelectEvent, open: usize, width: ui.widgets.ColumnWidth };
    sel: ui.widgets.Selection = .{},
    opened: ?usize = null,
    widths: usize = 0,
    dirty: bool = false,

    const names = [_][]const u8{ "alpha", "beta", "gamma", "delta", "epsilon", "zeta", "eta" };
    const columns = [_]ui.widgets.Column{ .{ .title = "Name", .min_width = 60, .max_width = 300, .width = .{ .px = 120 } }, .{ .title = "Size" } };

    pub fn consumeNeedsRebuild(self: *Files) bool {
        defer self.dirty = false;
        return self.dirty;
    }

    pub fn init(_: *reactive.Graph) !Files {
        return .{};
    }

    pub fn deinit(self: *Files) void {
        self.sel.deinit(a);
    }

    fn row(self: *Files, v: *View(Action), i: usize) anyerror!void {
        var r = try v.tableRow(i, .{ .columns = &columns, .index = i, .striped = true, .selected = self.sel.contains(i), .select = .to(.pick) });
        try r.text(names[i]);
        try r.text("1 KB");
    }

    pub fn view(self: *Files, v: *View(Action)) !void {
        var root = try v.row(.root, .{ .padding = .all(8), .gap = 8, .width = .{ .percent = 1 }, .height = .{ .percent = 1 } });
        var l = try root.list(.files, .{ .multi_select = true, .container = .{ .width = .{ .px = 200 } } });
        for (names, 0..) |n, i| try l.listItem(i, .{ .label = n, .index = i, .selected = self.sel.contains(i), .select = .to(.pick), .activate = .{ .open = i } });
        var side = try root.column(.side, .{ .flex_grow = 1, .height = .{ .percent = 1 } });
        try side.table(.grid, .{ .columns = &columns, .count = names.len, .multi_select = true, .column_resize = .to(.width) }, self, row);
    }

    pub fn onAction(self: *Files, act: Action) !void {
        self.dirty = true;
        switch (act) {
            .pick => |p| try self.sel.apply(a, p, names.len),
            .open => |i| self.opened = i,
            .width => self.widths += 1,
        }
    }
};

fn chosen(h: anytype) [7]bool {
    var out: [7]bool = undefined;
    for (&out, 0..) |*o, i| o.* = h.app().sel.contains(i);
    return out;
}

test "W9 a list chooses rows with clicks, Ctrl and Shift" {
    var h = try testing.Harness(Files).init(a, io, .init(800, 400));
    defer h.deinit();
    try h.click(.{ .files, 1 });
    try expectEqual([7]bool{ false, true, false, false, false, false, false }, chosen(&h));
    try h.clickWith(.{ .files, 3 }, 0, .{ .ctrl = true });
    try expectEqual([7]bool{ false, true, false, true, false, false, false }, chosen(&h));
    try h.clickWith(.{ .files, 5 }, 0, .{ .shift = true });
    try expectEqual([7]bool{ false, false, false, true, true, true, false }, chosen(&h));
    try expect((try h.accessOf(.{ .files, 4 })).states.selected);
    try expectEqual(@as(?usize, 5), h.app().opened);
}

test "W9 the keys choose rows: arrows, Shift, Ctrl, Space and Ctrl+A" {
    var h = try testing.Harness(Files).init(a, io, .init(800, 400));
    defer h.deinit();
    try h.click(.{ .files, 0 });
    try h.key(.arrow_down, .{});
    try expectEqual([7]bool{ false, true, false, false, false, false, false }, chosen(&h));
    try h.key(.arrow_down, .{ .shift = true });
    try h.key(.arrow_down, .{ .shift = true });
    try expectEqual([7]bool{ false, true, true, true, false, false, false }, chosen(&h));
    // Ctrl moves without choosing; Ctrl+Space adds.
    try h.key(.arrow_down, .{ .ctrl = true });
    try h.key(.arrow_down, .{ .ctrl = true });
    try h.expectFocused(.{ .files, 5 });
    try expectEqual([7]bool{ false, true, true, true, false, false, false }, chosen(&h));
    try h.key(.space, .{ .ctrl = true });
    try expectEqual([7]bool{ false, true, true, true, false, true, false }, chosen(&h));
    try h.key(.key_a, .{ .ctrl = true });
    try expectEqual([7]bool{ true, true, true, true, true, true, true }, chosen(&h));
    try h.key(.arrow_up, .{});
    try expectEqual([7]bool{ false, false, false, false, true, false, false }, chosen(&h));
}

test "W9 table rows choose with Ctrl and Shift, and stripes are their own colour" {
    var h = try testing.Harness(Files).init(a, io, .init(800, 400));
    defer h.deinit();
    try h.click(.{ .grid, .rows, 2 });
    try h.clickWith(.{ .grid, .rows, 4 }, 0, .{ .shift = true });
    try expectEqual([7]bool{ false, false, true, true, true, false, false }, chosen(&h));
    try h.key(.arrow_down, .{ .shift = true });
    try expectEqual([7]bool{ false, false, true, true, true, true, false }, chosen(&h));
    const odd = try h.find(.{ .grid, .rows, 1 });
    const bg = h.rt.host.tree.propOf(odd, .background_color).?;
    try expectEqual(@as(u32, @backingInt(ui.ThemeColor.stripe)), @as(u32, @intCast(bg.token)));
}

test "W9 a table column's edge drags to a new width, kept within its limits, rows following" {
    var h = try testing.Harness(Files).init(a, io, .init(800, 400));
    defer h.deinit();
    try expectEqual(@as(f32, 120), (try h.rectOf(.{ .grid, .header, 0 })).size.width);
    const edge = try h.rectOf(.{ .grid, .header, 0, .edge });
    const from = @import("../core/root.zig").geometry.Point.init(edge.origin.x + 3, edge.origin.y + 10);
    try h.drag(from, @import("../core/root.zig").geometry.Point.init(from.x + 60, from.y));
    try expectEqual(@as(f32, 180), (try h.rectOf(.{ .grid, .header, 0 })).size.width);
    try expectEqual(@as(f32, 180), (try h.rectOf(.{ .grid, .rows, 0, .cells, 0 })).size.width);
    try expect(h.app().widths > 0);
    const moved = try h.rectOf(.{ .grid, .header, 0, .edge });
    const again = @import("../core/root.zig").geometry.Point.init(moved.origin.x + 3, moved.origin.y + 10);
    try h.drag(again, @import("../core/root.zig").geometry.Point.init(again.x + 900, again.y));
    try expectEqual(@as(f32, 300), (try h.rectOf(.{ .grid, .header, 0 })).size.width);
    // The keyboard reaches the edge too.
    h.handle().focus(.edge);
    try h.frame();
    try h.key(.arrow_left, .{});
    try expectEqual(@as(f32, 284), (try h.rectOf(.{ .grid, .header, 0 })).size.width);
    try expectEqual(@as(f32, 284), (try h.rectOf(.{ .grid, .rows, 3, .cells, 0 })).size.width);
}

const Folders = struct {
    pub const Action = union(enum) { pick: ui.widgets.SelectEvent };
    sel: ui.widgets.Selection = .{},
    dirty: bool = false,

    pub fn consumeNeedsRebuild(self: *Folders) bool {
        defer self.dirty = false;
        return self.dirty;
    }

    pub fn init(_: *reactive.Graph) !Folders {
        return .{};
    }

    pub fn deinit(self: *Folders) void {
        self.sel.deinit(a);
    }

    pub fn view(self: *Folders, v: *View(Action)) !void {
        var t = try v.tree(.tree, .{ .multi_select = true });
        if (try t.treeItem(.src, .{ .label = "src", .expandable = true, .initially_open = true, .index = 0, .selected = self.sel.contains(0), .select = .to(.pick) })) |u| {
            var under = u;
            _ = try under.treeItem(.ui, .{ .label = "ui", .index = 1, .selected = self.sel.contains(1), .select = .to(.pick) });
            _ = try under.treeItem(.app, .{ .label = "app", .index = 2, .selected = self.sel.contains(2), .select = .to(.pick) });
        }
        _ = try t.treeItem(.docs, .{ .label = "docs", .index = 3, .selected = self.sel.contains(3), .select = .to(.pick) });
    }

    pub fn onAction(self: *Folders, act: Action) !void {
        self.dirty = true;
        try self.sel.apply(a, act.pick, 4);
    }
};

test "W9 tree items choose with the keys and Shift, and Right still opens" {
    var h = try testing.Harness(Folders).init(a, io, .init(400, 300));
    defer h.deinit();
    try h.click(.src);
    try expect(h.app().sel.contains(0));
    try h.key(.arrow_down, .{});
    try h.key(.arrow_down, .{ .shift = true });
    try expect(!h.app().sel.contains(0) and h.app().sel.contains(1) and h.app().sel.contains(2));
    try h.clickWith(.docs, 0, .{ .ctrl = true });
    try expectEqual(@as(usize, 3), h.app().sel.count());
    try expect((try h.accessOf(.docs)).states.selected);
}

// ---- dragging items ----

const Board = struct {
    pub const Action = union(enum) { move: ui.widgets.DropMove, columns: ui.widgets.DropMove };
    todo: std.ArrayList(u8) = .empty,
    done: std.ArrayList(u8) = .empty,
    order: [3]u8 = .{ 0, 1, 2 },
    moves: usize = 0,
    dirty: bool = false,

    const titles = [_][]const u8{ "Name", "Size", "Kind" };

    pub fn consumeNeedsRebuild(self: *Board) bool {
        defer self.dirty = false;
        return self.dirty;
    }

    pub fn init(_: *reactive.Graph) !Board {
        var b: Board = .{};
        try b.todo.appendSlice(a, "abcd");
        try b.done.appendSlice(a, "x");
        return b;
    }

    pub fn deinit(self: *Board) void {
        self.todo.deinit(a);
        self.done.deinit(a);
    }

    fn row(_: *Board, v: *View(Action), i: usize) anyerror!void {
        _ = try v.tableRow(i, .{ .columns = &.{}, .index = i });
    }

    pub fn view(self: *Board, v: *View(Action)) !void {
        var root = try v.column(.root, .{ .padding = .all(8), .gap = 8, .width = .{ .percent = 1 }, .height = .{ .percent = 1 } });
        var lanes = try root.row(.lanes, .{ .gap = 16 });
        inline for (.{ "todo", "done" }, 0..) |name, id| {
            var zone = try lanes.dropZone(@as([]const u8, name), .{ .id = id, .group = 1, .accessible_name = name, .container = .{ .gap = 4, .width = .{ .px = 160 }, .min_height = .{ .px = 120 } }, .move = .to(.move) });
            for (@field(self, name).items) |c| try zone.listItem(@as(u64, c), .{ .label = &.{c} });
        }
        var cols: [3]ui.widgets.Column = undefined;
        for (&cols, self.order) |*c, o| c.* = .{ .title = titles[o], .width = .{ .px = 100 } };
        try root.table(.grid, .{ .columns = &cols, .count = 0, .column_move = .to(.columns), .container = .{ .height = .{ .px = 80 } } }, self, row);
    }

    pub fn onAction(self: *Board, act: Action) !void {
        self.dirty = true;
        self.moves += 1;
        switch (act) {
            .move => |m| try m.apply(u8, a, &.{ &self.todo, &self.done }),
            .columns => |m| {
                const c = self.order[m.from];
                var rest: [2]u8 = undefined;
                var n: usize = 0;
                for (self.order, 0..) |o, i| if (i != m.from) {
                    rest[n] = o;
                    n += 1;
                };
                var out: [3]u8 = undefined;
                var k: usize = 0;
                for (0..3) |i| {
                    if (i == m.to) out[i] = c else {
                        out[i] = rest[k];
                        k += 1;
                    }
                }
                self.order = out;
            },
        }
    }
};

fn P(x: f32, y: f32) @import("../core/root.zig").geometry.Point {
    return .init(x, y);
}

test "W9 dragging an item reorders its list, shows where it goes, and Escape puts it back" {
    var h = try testing.Harness(Board).init(a, io, .init(800, 500));
    defer h.deinit();
    const from = try h.rectOf(.{ .todo, @as(u64, 'a') });
    const c = try h.rectOf(.{ .todo, @as(u64, 'c') });
    // Press on "a", move past "c"'s middle, release: it lands after c.
    try h.moveTo(P(from.origin.x + 20, from.origin.y + 10));
    try h.press(0, .{});
    try h.moveTo(P(from.origin.x + 20, from.origin.y + 30));
    try expect(h.rt.w9.drag.isDragging());
    try h.moveTo(P(c.origin.x + 20, c.origin.y + c.size.height * 0.75));
    try expectEqual(@as(u32, 3), h.rt.w9.drop_index);
    try h.release(0, .{});
    try std.testing.expectEqualStrings("bcad", h.app().todo.items);
    // A press and release with no move is still a click.
    try h.click(.{ .todo, @as(u64, 'b') });
    try h.expectFocused(.{ .todo, @as(u64, 'b') });
    try expectEqual(@as(usize, 1), h.app().moves);
    // Escape in the middle of a drag moves nothing.
    try h.moveTo(P(from.origin.x + 20, from.origin.y + 10));
    try h.press(0, .{});
    try h.moveTo(P(from.origin.x + 20, from.origin.y + 60));
    try h.key(.escape, .{});
    try h.release(0, .{});
    try std.testing.expectEqualStrings("bcad", h.app().todo.items);
}

test "W9 dragging an item to another zone of its group moves it there" {
    var h = try testing.Harness(Board).init(a, io, .init(800, 500));
    defer h.deinit();
    const x = try h.rectOf(.{ .done, @as(u64, 'x') });
    try h.drag(.{ .todo, @as(u64, 'b') }, P(x.origin.x + 20, x.origin.y + 2));
    try std.testing.expectEqualStrings("acd", h.app().todo.items);
    try std.testing.expectEqualStrings("bx", h.app().done.items);
    // Below the last item of a zone appends to it.
    const lane = try h.rectOf(.done);
    try h.drag(.{ .todo, @as(u64, 'a') }, P(lane.origin.x + 20, lane.bottom() - 4));
    try std.testing.expectEqualStrings("bxa", h.app().done.items);
}

test "W9 Alt and the arrow keys move the focused item, within its list and across" {
    var h = try testing.Harness(Board).init(a, io, .init(800, 500));
    defer h.deinit();
    try h.click(.{ .todo, @as(u64, 'b') });
    try h.key(.arrow_down, .{ .alt = true });
    try std.testing.expectEqualStrings("acbd", h.app().todo.items);
    try h.expectFocused(.{ .todo, @as(u64, 'b') });
    try h.key(.arrow_up, .{ .alt = true });
    try h.key(.arrow_up, .{ .alt = true });
    try std.testing.expectEqualStrings("bacd", h.app().todo.items);
    // At the top it stays.
    try h.key(.arrow_up, .{ .alt = true });
    try std.testing.expectEqualStrings("bacd", h.app().todo.items);
    try h.key(.arrow_right, .{ .alt = true });
    try std.testing.expectEqualStrings("acd", h.app().todo.items);
    try std.testing.expectEqualStrings("bx", h.app().done.items);
    try h.expectFocused(.{ .done, @as(u64, 'b') });
}

test "W9 table headers reorder by dragging and with Alt+Right" {
    var h = try testing.Harness(Board).init(a, io, .init(800, 500));
    defer h.deinit();
    const kind = try h.rectOf(.{ .grid, .header, 2 });
    try h.drag(.{ .grid, .header, 0 }, P(kind.right() - 10, kind.origin.y + 10));
    try expectEqual([3]u8{ 1, 2, 0 }, h.app().order);
    try h.click(.{ .grid, .header, 0 });
    try h.key(.arrow_right, .{ .alt = true });
    try expectEqual([3]u8{ 2, 1, 0 }, h.app().order);
}

// ---- theme ----

const style = ui.style_tokens;

const Themed = struct {
    pub const Action = union(enum) { none };

    pub fn init(_: *reactive.Graph) !Themed {
        return .{};
    }

    pub fn view(_: *Themed, v: *View(Action)) !void {
        var root = try v.column(.root, .{ .padding = .all(8), .gap = 8, .width = .{ .percent = 1 }, .height = .{ .percent = 1 } });
        _ = try root.panel(.brand, .{ .width = .{ .px = 40 }, .height = .{ .px = 20 }, .background = .theme(.named("brand")) });
        const gutter = if (root.token(style.tokenId("gutter"))) |t| t.length else 0;
        _ = try root.panel(.gutter, .{ .width = .{ .px = gutter }, .height = .{ .px = 4 } });
        var l = try root.list(.items, .{});
        try l.listItem(0, .{ .label = "Row" });
        try root.label(.text, "Text", .{ .font_size = 16 });
        try root.glyph(.icon, .check, .{ .size = 16 });
        _ = try root.panel(.glass, .{ .width = .{ .px = 100 }, .height = .{ .px = 40 }, .backdrop_blur = 12, .glass_tint = .val(.init(1, 1, 1, 0.2)) });
    }

    pub fn onAction(_: *Themed, _: Action) !void {}
};

test "W9 an app's own tokens sit beside the built-in ones and reach the view" {
    var h = try testing.Harness(Themed).init(a, io, .init(400, 400));
    defer h.deinit();
    try h.rt.defineTokens(&.{ style.TokenDef.color("brand", .fromHex(0x7c3aedff)), style.TokenDef.length("gutter", 24) }, &.{style.TokenDef.color("brand", .fromHex(0x5b21b6ff))});
    try h.frame();
    const dark = h.rt.themes.get(h.rt.darkTheme()).?;
    try expect(dark.getColor(style.tokenId("brand")).?.eql(.fromHex(0x7c3aedff)));
    try expect(h.rt.themes.get(h.rt.lightTheme()).?.getColor(style.tokenId("brand")).?.eql(.fromHex(0x5b21b6ff)));
    // The built-in ones are still there.
    try expect(dark.getColor(style.builtin_tokens.accent) != null);
    try expectEqual(@as(f32, 24), (try h.rectOf(.gutter)).size.width);
    const bg = h.rt.host.tree.propOf(try h.find(.brand), .background_color).?;
    try expectEqual(@as(u32, style.tokenId("brand")), @as(u32, bg.token));
}

test "W9 density changes the rows of the built-in widgets" {
    var h = try testing.Harness(Themed).init(a, io, .init(400, 400));
    defer h.deinit();
    try expectEqual(@as(f32, 30), (try h.rectOf(.{ .items, 0 })).size.height);
    try h.rt.setDensity(.compact);
    try h.frame();
    try expectEqual(@as(f32, 25), (try h.rectOf(.{ .items, 0 })).size.height);
    try h.rt.setDensity(.spacious);
    try h.frame();
    try expectEqual(@as(f32, 36), (try h.rectOf(.{ .items, 0 })).size.height);
    // From the app's handle, as from any thread.
    h.handle().setDensity(.comfortable);
    h.handle().defineTokens(&.{style.TokenDef.length("gutter", 12)}, &.{});
    try h.frame();
    try h.frame();
    try expectEqual(@as(f32, 30), (try h.rectOf(.{ .items, 0 })).size.height);
    try expectEqual(@as(f32, 12), (try h.rectOf(.gutter)).size.width);
}

test "W9 high contrast from the desktop swaps the palettes and makes glass solid" {
    var h = try testing.Harness(Themed).init(a, io, .init(400, 400));
    defer h.deinit();
    const count = struct {
        fn blurs(hh: anytype) usize {
            var n: usize = 0;
            for (hh.rt.displayed_snap.?.paint.ops.items) |op| {
                if (op.kind == .backdrop_blur) n += 1;
            }
            return n;
        }
    }.blurs;
    try expect(count(&h) > 0);
    try h.rt.handleAppearanceChanged(.{ .theme = .dark, .high_contrast = true, .reduce_transparency = true }, false);
    try h.frame();
    const dark = h.rt.themes.get(h.rt.darkTheme()).?;
    try expect(dark.getColor(style.builtin_tokens.background).?.eql(.fromHex(0x000000ff)));
    try expect(h.rt.themes.get(h.rt.lightTheme()).?.getColor(style.builtin_tokens.background).?.eql(.fromHex(0xffffffff)));
    try expectEqual(@as(usize, 0), count(&h));
    try h.rt.handleAppearanceChanged(.{ .theme = .dark }, false);
    try h.frame();
    try expect(!h.rt.themes.get(h.rt.darkTheme()).?.getColor(style.builtin_tokens.background).?.eql(.fromHex(0x000000ff)));
    try expect(count(&h) > 0);
    // The app can ask for solid surfaces itself.
    try h.rt.setReduceTransparency(true);
    try h.frame();
    try expectEqual(@as(usize, 0), count(&h));
}

test "W9 a text scale makes text larger and leaves icons alone" {
    var h = try testing.Harness(Themed).init(a, io, .init(400, 400));
    defer h.deinit();
    const before = try h.rectOf(.{ .root, .text });
    try h.rt.handleAppearanceChanged(.{ .theme = .dark, .text_scale = 2 }, false);
    try h.frame();
    const after = try h.rectOf(.{ .root, .text });
    try expect(after.size.height >= before.size.height * 1.8);
    try expect(after.size.width >= before.size.width * 1.6);
    try expectEqual(@as(f32, 16), (try h.rectOf(.{ .root, .icon })).size.width);
    // The app's own scale wins over the desktop's.
    try h.rt.setTextScale(1);
    try h.frame();
    try std.testing.expectApproxEqAbs(before.size.height, (try h.rectOf(.{ .root, .text })).size.height, 0.5);
}

// ---- window chrome ----

const os_mod = @import("../os/root.zig");
const WindowOps = @import("../app/widget_host.zig").WindowOps;

/// Stands in for the window: notes what the view asked of it.
const FakeWindow = struct {
    moves: usize = 0,
    menus: usize = 0,
    closes: usize = 0,
    resized: ?os_mod.ResizeEdge = null,
    mode: os_mod.WindowMode = .normal,
    frame: bool = true,
    title: [32]u8 = undefined,
    title_len: usize = 0,

    fn of(ctx: *anyopaque) *FakeWindow {
        return @ptrCast(@alignCast(ctx));
    }

    const vtable: WindowOps.VTable = .{
        .startMove = struct {
            fn f(c: *anyopaque) void {
                of(c).moves += 1;
            }
        }.f,
        .startResize = struct {
            fn f(c: *anyopaque, e: os_mod.ResizeEdge) void {
                of(c).resized = e;
            }
        }.f,
        .showMenu = struct {
            fn f(c: *anyopaque, _: @import("../core/root.zig").geometry.Point) void {
                of(c).menus += 1;
            }
        }.f,
        .mode = struct {
            fn f(c: *anyopaque) os_mod.WindowMode {
                return of(c).mode;
            }
        }.f,
        .setMode = struct {
            fn f(c: *anyopaque, m: os_mod.WindowMode) void {
                of(c).mode = m;
            }
        }.f,
        .drawsFrame = struct {
            fn f(c: *anyopaque) bool {
                return of(c).frame;
            }
        }.f,
        .close = struct {
            fn f(c: *anyopaque) void {
                of(c).closes += 1;
            }
        }.f,
        .setTitle = struct {
            fn f(c: *anyopaque, t: []const u8) void {
                const w = of(c);
                w.title_len = @min(t.len, w.title.len);
                @memcpy(w.title[0..w.title_len], t[0..w.title_len]);
            }
        }.f,
    };
};

const Framed = struct {
    pub const Action = union(enum) { share };
    shared: usize = 0,

    pub fn init(_: *reactive.Graph) !Framed {
        return .{};
    }

    pub fn view(_: *Framed, v: *View(Action)) !void {
        var root = try v.column(.root, .{ .width = .{ .percent = 1 }, .height = .{ .percent = 1 } });
        var room = try root.titleBar(.bar, .{ .title = "Swatches" });
        try room.button(.share, .{ .label = "Share", .variant = .quiet, .activate = .share });
        try room.spacer(.gap, .fill);
        try root.label(.body, "Body", .{ .margin = .all(20) });
    }

    pub fn onAction(self: *Framed, _: Action) !void {
        self.shared += 1;
    }
};

test "W9 a title bar moves the window, maximises on a double click and shows the menu; its controls still work" {
    var h = try testing.Harness(Framed).init(a, io, .init(600, 400));
    defer h.deinit();
    var win: FakeWindow = .{};
    h.rt.w9.window = .{ .ctx = &win, .vtable = &FakeWindow.vtable };
    const gap = try h.rectOf(.{ .room, .gap });
    const spot = P(gap.origin.x + 10, gap.origin.y + gap.size.height * 0.5);
    try h.moveTo(spot);
    try h.press(0, .{});
    try h.release(0, .{});
    try expectEqual(@as(usize, 1), win.moves);
    try h.press(0, .{});
    try h.release(0, .{});
    try expectEqual(os_mod.WindowMode.maximized, win.mode);
    try h.clickWith(spot, 1, .{});
    try expectEqual(@as(usize, 1), win.menus);
    // A control in the bar is a control, not a handle.
    try h.advance(600);
    try h.click(.share);
    try expectEqual(@as(usize, 1), h.app().shared);
    try expectEqual(@as(usize, 1), win.moves);
}

test "W9 window controls minimise, maximise and restore, and close; the edges resize" {
    var h = try testing.Harness(Framed).init(a, io, .init(600, 400));
    defer h.deinit();
    var win: FakeWindow = .{};
    h.rt.w9.window = .{ .ctx = &win, .vtable = &FakeWindow.vtable };
    try expectEqual(@import("../os/root.zig").AccessRole.button, (try h.accessOf(.{ .controls, "close" })).role);
    try h.click(.{ .controls, "maximize" });
    try expectEqual(os_mod.WindowMode.maximized, win.mode);
    try h.click(.{ .controls, "maximize" });
    try expectEqual(os_mod.WindowMode.normal, win.mode);
    try h.click(.{ .controls, "close" });
    try expectEqual(@as(usize, 1), win.closes);
    try h.click(.{ .controls, "minimize" });
    try expectEqual(os_mod.WindowMode.minimized, win.mode);
    win.mode = .normal;
    try h.moveTo(P(2, 200));
    try expectEqual(ui.props.CursorShape.ew_resize, h.rt.cursorShape());
    try h.press(0, .{});
    try h.release(0, .{});
    try expectEqual(os_mod.ResizeEdge.left, win.resized.?);
    try h.moveTo(P(598, 398));
    try h.press(0, .{});
    try h.release(0, .{});
    try expectEqual(os_mod.ResizeEdge.bottom_right, win.resized.?);
    // Maximised, or with a frame the system draws, the edges are content.
    win.resized = null;
    win.mode = .maximized;
    try h.moveTo(P(2, 200));
    try h.press(0, .{});
    try h.release(0, .{});
    try expect(win.resized == null);
    // The app's handle reaches the window too.
    win.mode = .normal;
    h.handle().toggleMaximize();
    h.handle().setWindowTitle("Renamed");
    try h.frame();
    try expectEqual(os_mod.WindowMode.maximized, win.mode);
    try std.testing.expectEqualStrings("Renamed", win.title[0..win.title_len]);
}
