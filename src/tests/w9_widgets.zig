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
    try h.click(.{ .offline, .act });
    try expect(h.app().last.? == .retry);
    try h.click(.{ .offline, .close });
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
