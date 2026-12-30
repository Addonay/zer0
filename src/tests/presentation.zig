//! Motion tied to appearing and scrolling, canvases that size themselves,
//! image sampling, component senders, and text the app changes while an
//! input method is composing, all through the harness.
const std = @import("std");
const core = @import("../core/root.zig");
const reactive = @import("../reactive/root.zig");
const ui = @import("../ui/root.zig");
const app_mod = @import("../app.zig");
const testing = @import("../testing.zig");

const a = std.testing.allocator;
const io = std.testing.io;
const expect = std.testing.expect;
const expectEqual = std.testing.expectEqual;
const expectApprox = std.testing.expectApproxEqAbs;

/// Where a node is drawn: its transform applied to its top-left corner.
fn drawnAt(h: anytype, target: anytype) !core.geometry.Point {
    const m = try h.find(target);
    const snap = &h.rt.displayed_snap.?;
    for (snap.layers.items) |l| if (l.mount.eql(m)) {
        const w = (try snap.transforms.ensureWorld(l.transform_id)).world;
        return (w.mapRectBounds(.init(0, 0, 1, 1)) orelse return error.Hidden).origin;
    };
    return error.NotDrawn;
}

const Entering = struct {
    pub const Action = union(enum) { show, hit };
    shown: bool = false,
    hits: u32 = 0,

    pub fn init(_: *reactive.Graph) !Entering {
        return .{};
    }

    pub fn view(self: *Entering, v: *ui.View(Action)) !void {
        var root = try v.column(.root, .{ .width = .{ .percent = 1 }, .height = .{ .percent = 1 } });
        try root.button(.show, .{ .label = "Show", .activate = .show });
        if (!self.shown) return;
        var card = try root.column(.card, .{ .width = .{ .px = 200 }, .height = .{ .px = 100 }, .enter = .{
            .y = 40,
            .duration_ms = 1000,
            .ease = .linear,
            .frames = &.{.{ .at = 0.5, .y = -10 }},
        } });
        try card.button(.hit, .{ .label = "Hit", .activate = .hit });
    }

    pub fn onAction(self: *Entering, act: Action) !void {
        switch (act) {
            .show => self.shown = true,
            .hit => self.hits += 1,
        }
    }
};

test "something fading in takes a click while it is still invisible" {
    var h = try testing.Harness(Entering).init(a, io, .init(400, 300));
    defer h.deinit();
    try h.click(.show);
    h.rt.needs_rebuild = true;
    try h.frame();
    const card = try h.find(.card);
    for (h.rt.displayed_snap.?.layers.items) |l| if (l.mount.eql(card)) {
        try expect(l.opacity < 0.05);
        try expectEqual(@as(?f32, 1), l.pick_opacity);
    };
    // Where it is drawn now, still on its way in.
    const at = try drawnAt(&h, .hit);
    try h.moveTo(.init(at.x + 8, at.y + 8));
    try h.press(0, .{});
    try h.release(0, .{});
    try expectEqual(@as(u32, 1), h.app().hits);
}

test "an entrance passes through its poses and comes to rest" {
    var h = try testing.Harness(Entering).init(a, io, .init(400, 300));
    defer h.deinit();
    try h.click(.show);
    h.rt.needs_rebuild = true;
    try h.frame();
    const start = (try drawnAt(&h, .card)).y;
    try h.advance(500);
    const middle = (try drawnAt(&h, .card)).y;
    try h.advance(1000);
    const rest = (try drawnAt(&h, .card)).y;
    try expect(start > rest + 30);
    try expect(middle < rest - 5);
    try expectApprox((try h.rectOf(.card)).origin.y, rest, 0.01);
}

const Linked = struct {
    pub const Action = union(enum) { none };

    pub fn init(_: *reactive.Graph) !Linked {
        return .{};
    }

    pub fn view(_: *Linked, v: *ui.View(Action)) !void {
        var list = try v.scroll(.list, .{ .width = .{ .px = 300 }, .height = .{ .px = 200 } });
        _ = try list.panel(.hero, .{ .height = .{ .px = 100 }, .flex_shrink = 0, .scroll_link = .{ .to = 50, .range = .offset, .start = 0, .end = 100 } });
        _ = try list.panel(.fade, .{ .height = .{ .px = 100 }, .flex_shrink = 0, .scroll_link = .{ .channel = .opacity, .from = 1, .to = 0, .range = .offset, .start = 0, .end = 200 } });
        _ = try list.panel(.rest, .{ .height = .{ .px = 1000 }, .flex_shrink = 0 });
    }

    pub fn onAction(_: *Linked, _: Action) !void {}
};

test "scroll links follow the scroll offset, and stay out under reduced motion" {
    var h = try testing.Harness(Linked).init(a, io, .init(300, 200));
    defer h.deinit();
    const list = try h.find(.list);
    try expectApprox(@as(f32, 0), (try drawnAt(&h, .hero)).y, 0.01);
    h.handle().scrollTo(.list, .{ .y = 80 });
    try h.advance(600);
    const off = h.rt.scroll.getOffset(list);
    try expect(off > 1);
    // Scrolled up by `off`, moved back down by half of it.
    try expectApprox(-off + 50 * @min(off / 100, 1), (try drawnAt(&h, .hero)).y, 0.5);
    const fade = try h.find(.fade);
    for (h.rt.displayed_snap.?.layers.items) |l| if (l.mount.eql(fade)) try expectApprox(1 - off / 200, l.opacity, 0.01);
    h.rt.motions.prefs.reduce_motion = true;
    h.rt.needs_paint = true;
    try h.frame();
    try expectApprox(-h.rt.scroll.getOffset(list), (try drawnAt(&h, .hero)).y, 0.01);
}

const Chart = struct {
    pub const Action = union(enum) { taller };
    rows: f32 = 2,

    pub fn init(_: *reactive.Graph) !Chart {
        return .{};
    }

    pub fn view(self: *Chart, v: *ui.View(Action)) !void {
        var root = try v.column(.root, .{ .width = .{ .px = 200 }, .align_items = .start });
        try root.canvasWith(.chart, .{ .ctx = self, .paint_fn = paint, .measure_fn = measure, .revision = @intFromFloat(self.rows), .role = .image, .accessible_name = "Sales" });
        try root.button(.taller, .{ .label = "More", .activate = .taller });
        try root.image(.pixels, .{ .texture = 9 }, .{ .width = .{ .px = 40 }, .height = .{ .px = 40 }, .sampling = .nearest });
    }

    fn paint(_: ?*anyopaque, list: *ui.PaintList) !void {
        try list.fillRect(.init(0, 0, 10, 10), .white, 0);
    }

    fn measure(raw: ?*anyopaque, _: ?f32) core.geometry.Size {
        const self: *Chart = @ptrCast(@alignCast(raw.?));
        return .init(120, self.rows * 20);
    }

    pub fn onAction(self: *Chart, _: Action) !void {
        self.rows += 3;
    }
};

test "a canvas sizes itself and grows with its revision; an image keeps hard pixels" {
    var h = try testing.Harness(Chart).init(a, io, .init(300, 300));
    defer h.deinit();
    const before = try h.rectOf(.chart);
    try expectEqual(@as(f32, 120), before.size.width);
    try expectEqual(@as(f32, 40), before.size.height);
    try expectEqual(@as(@TypeOf((try h.accessOf(.chart)).role), .image), (try h.accessOf(.chart)).role);
    try h.rt.createRgbaTexture(9, 1, 1, &.{ 255, 0, 0, 255 });
    try h.click(.taller);
    h.rt.needs_rebuild = true;
    try h.frame();
    try expectEqual(@as(f32, 100), (try h.rectOf(.chart)).size.height);
    var seen = false;
    for (h.rt.displayed_snap.?.paint.ops.items) |op| if (op.kind == .image) {
        seen = true;
        try expect(op.sample_mode == .nearest);
    };
    try expect(seen);
}

const Sending = struct {
    pub const Action = union(enum) { picked: u8 };
    const Pick = union(enum) { first, nth: u8 };
    last: u8 = 0,

    pub fn init(_: *reactive.Graph) !Sending {
        return .{};
    }

    pub fn view(_: *Sending, v: *ui.View(Action)) !void {
        _ = try v.column(.root, .{});
    }

    fn wrap(p: Pick) Action {
        return .{ .picked = switch (p) {
            .first => 1,
            .nth => |n| n,
        } };
    }

    pub fn onAction(self: *Sending, act: Action) !void {
        self.last = act.picked;
    }
};

test "a component's sender puts its actions into the app's" {
    var h = try testing.Harness(Sending).init(a, io, .init(100, 100));
    defer h.deinit();
    const s = h.handle().sender(Sending.Pick, Sending.wrap);
    s.send(.first);
    try h.frame();
    try expectEqual(@as(u8, 1), h.app().last);
    s.send(.{ .nth = 7 });
    try h.frame();
    try expectEqual(@as(u8, 7), h.app().last);
}

const Shared = struct {
    pub const Action = union(enum) { typed: []const u8 };
    text: []const u8 = "one three",

    pub fn init(_: *reactive.Graph) !Shared {
        return .{};
    }

    pub fn view(self: *Shared, v: *ui.View(Action)) !void {
        try v.textField(.field, .{ .accessible_name = "Shared", .value = self.text, .change = .to(.typed) });
    }

    pub fn onAction(_: *Shared, _: Action) !void {}
};

test "text the app changes under a composition moves it along instead of dropping it" {
    var h = try testing.Harness(Shared).init(a, io, .init(300, 100));
    defer h.deinit();
    try h.click(.field);
    const m = try h.find(.field);
    const entry = h.rt.fields.get(m).?;
    entry.field.moveTo(4, .downstream, false);
    try h.rt.fields.setPreeditText(&h.rt.host.tree, m, "two");
    // Someone else edits the start of the shared text.
    h.app().text = "zero one three";
    h.rt.needs_rebuild = true;
    try h.frame();
    const f = &h.rt.fields.get(m).?.field;
    try std.testing.expectEqualStrings("zero one three", f.text());
    try std.testing.expectEqualStrings("two", f.preeditText());
    try expectEqual(@as(usize, 9), f.caret);
    // Replacing the text outright ends the composition.
    h.handle().setText(.field, "new");
    try h.frame();
    try expectEqual(@as(usize, 0), h.rt.fields.get(m).?.field.preeditText().len);
}

const Loading = struct {
    pub const Action = union(enum) { loaded: anyerror!u32 };
    last: ?anyerror!u32 = null,

    pub fn init(_: *reactive.Graph) !Loading {
        return .{};
    }

    pub fn view(_: *Loading, v: *ui.View(Action)) !void {
        var root = try v.column(.root, .{ .align_items = .start });
        try root.image(.pixels, .{ .texture = 3 }, .{ .width = .{ .px = 20 }, .height = .{ .px = 20 } });
    }

    fn load(n: u32) !u32 {
        if (n == 0) return error.FileNotFound;
        return n;
    }

    pub fn onAction(self: *Loading, act: Action) !void {
        self.last = act.loaded;
    }
};

test "work that can fail delivers its error or its value" {
    var h = try testing.Harness(Loading).init(a, io, .init(100, 100));
    defer h.deinit();
    for ([_]u32{ 5, 0 }) |n| {
        h.app().last = null;
        try h.handle().run(Loading.load, .{n}, .to(.loaded));
        var tries: usize = 0;
        while (h.app().last == null and tries < 2000) : (tries += 1) {
            try io.sleep(.fromMilliseconds(1), .awake);
            try h.frame();
        }
        const got = h.app().last orelse return error.NeverDelivered;
        if (n == 0) try std.testing.expectError(error.FileNotFound, got) else try expectEqual(n, try got);
    }
}

test "the handle sets, replaces and removes pixels, and tells the time" {
    var h = try testing.Harness(Loading).init(a, io, .init(100, 100));
    defer h.deinit();
    const ui_handle = h.handle();
    try std.testing.expectError(error.InvalidExtent, ui_handle.setTexture(3, 2, 2, &.{ 1, 2, 3 }));
    try ui_handle.setTexture(3, 1, 1, &.{ 255, 0, 0, 255 });
    try h.frame();
    try expectEqual(@as(u32, 1), h.rt.owned_textures.get(3).?.width);
    try ui_handle.setTexture(3, 2, 1, &.{ 255, 0, 0, 255, 0, 255, 0, 255 });
    try h.frame();
    try expectEqual(@as(u32, 2), h.rt.owned_textures.get(3).?.width);
    // Shown as a picture file with the same pixels would be: on an sRGB target
    // both are decoded by the sampler.
    try expectEqual(.rgba8, h.rt.owned_textures.get(3).?.format);
    h.rt.last_target_is_srgb = true;
    try ui_handle.setTexture(3, 1, 1, &.{ 128, 128, 128, 255 });
    try h.rt.pump(.fromNs(h.now_ns));
    try expectEqual(.srgb8a8, h.rt.owned_textures.get(3).?.format);
    ui_handle.removeTexture(3);
    try h.frame();
    try expect(!h.rt.owned_textures.contains(3));
    // Still queued when the window closes, so it must be freed.
    try ui_handle.setTexture(4, 1, 1, &.{ 0, 0, 0, 0 });
    const t = ui_handle.now();
    try expect(!t.isAfter(ui_handle.now()));
}

const Fitting = struct {
    pub const Action = union(enum) { none };

    pub fn init(_: *reactive.Graph) !Fitting {
        return .{};
    }

    pub fn view(self: *Fitting, v: *ui.View(Action)) !void {
        var root = try v.column(.root, .{ .width = .{ .percent = 1 }, .height = .{ .percent = 1 } });
        var cards = try root.row(.cards, .{ .width = .fill, .gap = 10 });
        _ = try cards.panel(.left, .{ .width = .{ .px = 200 }, .flex_shrink = 0 });
        var right = try cards.panel(.right, .{});
        try right.label(.words, "Some words that go on for long enough to need several lines in a narrow window", .{ .wrap = .word });
        try root.label(.title, "A title that does not fit in a narrow window", .{ .overflow = .ellipsis });
        try root.virtualList(.list, .{
            .container = .{ .flex_grow = 1, .flex_basis = .{ .px = 0 }, .min_height = .{ .px = 0 } },
            .rows = .{ .uniform = .{ .count = 50, .height = 100 } },
        }, self, row);
    }

    fn row(_: *Fitting, v: *ui.View(Action), i: usize) anyerror!void {
        var line = try v.row(i, .{ .padding = .symmetric(0, 6), .height = .{ .percent = 1 } });
        _ = try line.panel(.card, .{ .flex_grow = 1 });
    }

    pub fn onAction(_: *Fitting, _: Action) !void {}
};

test "wrapping text lets its box shrink to the window, and grow back" {
    var h = try testing.Harness(Fitting).init(a, io, .init(1200, 400));
    defer h.deinit();
    const wide = (try h.rectOf(.words)).size;
    try h.resize(.init(500, 400));
    const narrow = (try h.rectOf(.words)).size;
    try expect(narrow.width <= 290 and narrow.width > 60);
    try expect(narrow.height > wide.height * 1.5);
    // The card is as tall as the text it holds, also after another layout.
    try expect((try h.rectOf(.right)).size.height >= narrow.height);
    try h.resize(.init(501, 400));
    try h.resize(.init(500, 400));
    try expectEqual(narrow, (try h.rectOf(.words)).size);
    try h.resize(.init(1200, 400));
    try expectEqual(wide, (try h.rectOf(.words)).size);
}

test "a list row as tall as its place in the list, not as the list" {
    var h = try testing.Harness(Fitting).init(a, io, .init(500, 400));
    defer h.deinit();
    const first = try h.rectOf(.{ .list, 0 });
    const second = try h.rectOf(.{ .list, 1 });
    try expectEqual(100, first.size.height);
    try expectEqual(100, second.origin.y - first.origin.y);
    try expectEqual(88, (try h.rectOf(.{ .list, 0, .card })).size.height);
}

test "a long line ends in an ellipsis in the first frame, and is whole again when there is room" {
    var h = try testing.Harness(Fitting).init(a, io, .init(200, 400));
    defer h.deinit();
    const title = h.rt.labels.getPtr(try h.find(.title)).?;
    try expect((try h.rectOf(.title)).size.width <= 200);
    try expect(title.label.measured_width <= 200);
    try h.resize(.init(900, 400));
    try expect(title.label.measured_width > 250);
}

const Named = struct {
    pub const Action = union(enum) { none };
    pub fn init(_: *reactive.Graph) !Named {
        return .{};
    }
    pub fn view(_: *Named, v: *ui.View(Action)) !void {
        var root = try v.column(.root, .{ .padding = .all(8), .gap = 8 });
        try root.textField(.name, .{ .initial_text = "editable", .width = .{ .px = 280 } });
        try root.canvasWith(.lines, .{ .width = .{ .px = 100 }, .height = .{ .px = 100 }, .paint_fn = paint });
    }
    fn paint(_: ?*anyopaque, list: *ui.PaintList) anyerror!void {
        try list.line(.init(0, 10), .init(100, 10), .white, 2);
        try list.line(.init(0, 100), .init(100, 0), .white, 2);
    }
    pub fn onAction(_: *Named, _: Action) !void {}
};

test "a field that fits its text shows all of it from the first frame" {
    var h = try testing.Harness(Named).init(a, io, .init(320, 200));
    defer h.deinit();
    const field = h.rt.fields.entries.getPtr(try h.find(.name)).?;
    try expect(field.caret_x > 20);
    try expectEqual(0, field.scroll_x);
}

test "slanting canvas lines get smooth edges, level ones stay crisp" {
    var h = try testing.Harness(Named).init(a, io, .init(320, 200));
    defer h.deinit();
    const canvas = try h.find(.lines);
    var level: usize = 0;
    var slanting: usize = 0;
    for (h.rt.displayed_snap.?.paint.ops.items) |op| {
        if (!op.mount.eql(canvas)) continue;
        if (op.kind == .rect) level += 1;
        if (op.kind == .rounded_rect) slanting += 1;
    }
    try expectEqual(1, level);
    try expectEqual(1, slanting);
}
