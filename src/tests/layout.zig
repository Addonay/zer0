//! Layout, input and lists (PLAN D.3, I.8 to I.12), proven by driving small
//! apps through `zer0.testing.Harness`.
const std = @import("std");
const testing = @import("../testing.zig");
const reactive = @import("../reactive/root.zig");
const ui = @import("../ui/root.zig");
const core = @import("../core/root.zig");

const View = ui.View;
const expect = std.testing.expect;
const expectEqual = std.testing.expectEqual;
const expectApprox = std.testing.expectApproxEqAbs;
const a = std.testing.allocator;
const io = std.testing.io;

// ---- grid ----

const Grid = struct {
    pub const Action = union(enum) { none };
    gallery_width: reactive.Cell(f32),

    pub fn init(graph: *reactive.Graph) !Grid {
        return .{ .gallery_width = try .create(graph, 400) };
    }

    pub fn view(self: *Grid, v: *View(Action)) !void {
        var root = try v.column(.root, .{ .width = .{ .percent = 1 }, .height = .{ .percent = 1 } });
        var g = try root.grid(.g, .{
            .columns = .{ .tracks = &.{ .px(100), .fr(1), .fr(2) } },
            .auto_rows = &.{.px(40)},
            .gap = 10,
            .container = .{ .width = .{ .px = 430 } },
        });
        try g.button(.a, .{ .label = "A" });
        try g.button(.b, .{ .label = "B" });
        try g.button(.c, .{ .label = "C" });
        // A whole row.
        try g.button(.wide, .{ .label = "Wide" });
        try g.place(.{ .column = 1, .column_span = 3 });
        // Two rows tall, in the last column: line -2 is where it starts.
        _ = try g.panel(.tall, .{ .column = -2, .row = 3, .row_span = 2 });

        var gallery = try root.grid(.gallery, .{
            .columns = .autoFill(&.{.minmax(.{ .px = 100 }, .{ .fr = 1 })}),
            .auto_rows = &.{.px(30)},
            .container = .{ .width = .{ .px = try v.read(self.gallery_width) } },
        });
        for (0..5) |i| _ = try gallery.panel(i, .{});
    }

    pub fn onAction(_: *Grid, _: Action) !void {}
};

test "a grid sizes fixed and shared columns, and places spans" {
    var h = try testing.Harness(Grid).init(a, io, .init(600, 400));
    defer h.deinit();
    const ra = try h.rectOf(.a);
    const rb = try h.rectOf(.b);
    const rc = try h.rectOf(.c);
    try expectApprox(@as(f32, 100), ra.size.width, 0.5);
    // 430 - 100 - 2 gaps = 310, shared 1:2.
    try expectApprox(@as(f32, 310.0 / 3.0), rb.size.width, 0.5);
    try expectApprox(@as(f32, 620.0 / 3.0), rc.size.width, 0.5);
    try expectApprox(ra.origin.x + 110, rb.origin.x, 0.5);
    try expectApprox(@as(f32, 40), ra.size.height, 0.5);

    const wide = try h.rectOf(.wide);
    try expectApprox(@as(f32, 430), wide.size.width, 0.5);
    try expectApprox(ra.origin.y + 50, wide.origin.y, 0.5);

    const tall = try h.rectOf(.tall);
    try expectApprox(rc.origin.x, tall.origin.x, 0.5);
    try expectApprox(rc.size.width, tall.size.width, 0.5);
    try expectApprox(@as(f32, 90), tall.size.height, 0.5);
    try expectApprox(wide.origin.y + 50, tall.origin.y, 0.5);
}

test "an auto-fill grid makes as many columns as fit" {
    var h = try testing.Harness(Grid).init(a, io, .init(600, 400));
    defer h.deinit();
    // 400 / 100 = 4 columns; the fifth child starts a second row.
    const first = try h.rectOf(.{ .gallery, 0 });
    const fourth = try h.rectOf(.{ .gallery, 3 });
    const fifth = try h.rectOf(.{ .gallery, 4 });
    try expectApprox(@as(f32, 100), first.size.width, 0.5);
    try expectApprox(first.origin.y, fourth.origin.y, 0.5);
    try expectApprox(first.origin.x, fifth.origin.x, 0.5);
    try expectApprox(first.origin.y + 30, fifth.origin.y, 0.5);

    // 550 / 100 = 5 columns, sharing the rest: 110 each, all in one row.
    try h.app().gallery_width.set(550);
    try h.frame();
    const f2 = try h.rectOf(.{ .gallery, 4 });
    try expectApprox(first.origin.y, f2.origin.y, 0.5);
    try expectApprox(@as(f32, 110), f2.size.width, 0.5);
}

// ---- scroll bars, keys, wheel, touch ----

fn Scroller(comptime smooth: bool) type {
    return struct {
        const Self = @This();
        pub const Action = union(enum) { row: u32 };
        pub const smooth_wheel = smooth;
        clicked: u32 = 0,

        pub fn init(_: *reactive.Graph) !Self {
            return .{};
        }

        pub fn view(_: *Self, v: *View(Action)) !void {
            var root = try v.column(.root, .{ .width = .{ .percent = 1 }, .height = .{ .percent = 1 } });
            var s = try root.scroll(.list, .{ .width = .{ .px = 200 }, .height = .{ .px = 100 } });
            for (0..20) |i| try s.button(i, .{ .label = "Row", .activate = .{ .row = @intCast(i) }, .height = .{ .px = 30 }, .width = .{ .px = 150 } });
            var wide_area = try root.scrollWith(.wide, .{ .width = .{ .px = 200 }, .height = .{ .px = 60 }, .scrollbars = .auto_hide }, .horizontal);
            for (0..10) |i| try wide_area.button(i, .{ .label = "Col", .width = .{ .px = 80 }, .height = .{ .px = 40 } });
        }

        pub fn onAction(self: *Self, act: Action) !void {
            switch (act) {
                .row => self.clicked += 1,
            }
        }
    };
}

test "dragging a scroll bar's thumb scrolls in proportion" {
    var h = try testing.Harness(Scroller(false)).init(a, io, .init(400, 300));
    defer h.deinit();
    const max = try h.rt.maxScrollOf(.list);
    try expectApprox(@as(f32, 500), max, 0.5);
    // Thumb: track 96 long from y 2, thumb 24, travel 72.
    try h.moveTo(.init(195, 14));
    try expect(h.rt.input_host.bar_hover != null);
    try h.press(0, .{});
    try h.moveTo(.init(195, 14 + 36));
    try expectApprox(@as(f32, 250), try h.rt.scrollOffsetOf(.list), 1);
    // Past the end stops at the end.
    try h.moveTo(.init(195, 400));
    try expectApprox(max, try h.rt.scrollOffsetOf(.list), 0.5);
    try h.release(0, .{});
    // Working the bar clicked nothing underneath.
    try expectEqual(@as(u32, 0), h.app().clicked);
}

test "a press on a scroll bar's track pages, and keeps paging while held" {
    var h = try testing.Harness(Scroller(false)).init(a, io, .init(400, 300));
    defer h.deinit();
    try h.moveTo(.init(195, 90));
    try h.press(0, .{});
    try expectApprox(@as(f32, 90), try h.rt.scrollOffsetOf(.list), 0.5);
    try h.advance(300);
    try expectApprox(@as(f32, 90), try h.rt.scrollOffsetOf(.list), 0.5);
    try h.advance(800);
    // Paging stops once the thumb reaches the pointer, short of the end.
    const held = try h.rt.scrollOffsetOf(.list);
    try expect(held > 90);
    try h.release(0, .{});
    try h.advance(500);
    try expectEqual(held, try h.rt.scrollOffsetOf(.list));
    try expect(h.rt.input_host.stats.pages >= 2);
}

test "keys page a scroll area, and arrows move a sideways one" {
    var h = try testing.Harness(Scroller(false)).init(a, io, .init(400, 300));
    defer h.deinit();
    try h.click(.{ .list, 0 });
    try h.key(.page_down, .{});
    try expectApprox(@as(f32, 90), try h.rt.scrollOffsetOf(.list), 0.5);
    try h.key(.end, .{});
    try expectApprox(@as(f32, 500), try h.rt.scrollOffsetOf(.list), 0.5);
    try h.key(.home, .{});
    try expectApprox(@as(f32, 0), try h.rt.scrollOffsetOf(.list), 0.5);

    // With nothing focused, the area under the pointer takes the keys.
    h.rt.host.focus.clearFocus();
    try h.hover(.{ .wide, 0 });
    try h.key(.arrow_right, .{});
    try expectApprox(@as(f32, 40), try h.rt.scrollOffsetXOf(.wide), 0.5);
}

test "an auto-hiding bar fades after a rest and comes back on scrolling" {
    var h = try testing.Harness(Scroller(false)).init(a, io, .init(400, 300));
    defer h.deinit();
    const wide = try h.find(.wide);
    try expect(h.rt.input_host.seen.get(wide) != null);
    try h.advance(1200);
    const rested = h.rt.input_host.barLook(wide, .auto_hide, 0, 0);
    try expectEqual(@as(f32, 0), rested.alpha);
    const shifted = h.rt.input_host.barLook(wide, .auto_hide, 40, 0);
    try expectEqual(@as(f32, 1), shifted.alpha);
}

test "a notched wheel glides when the app asks for smooth scrolling" {
    var h = try testing.Harness(Scroller(true)).init(a, io, .init(400, 300));
    defer h.deinit();
    try h.scroll(.list, 1);
    // Nothing moved yet: the glide takes time.
    try expect((try h.rt.scrollOffsetOf(.list)) < 40);
    try h.advance(32);
    const mid = try h.rt.scrollOffsetOf(.list);
    try expect(mid > 0 and mid < 40);
    // A second notch while gliding adds to where it was headed.
    try h.scroll(.list, 1);
    try h.advance(400);
    try expectApprox(@as(f32, 80), try h.rt.scrollOffsetOf(.list), 0.5);

    // Reduced motion jumps.
    h.rt.setReduceMotion(true);
    try h.scroll(.list, 1);
    try expectApprox(@as(f32, 120), try h.rt.scrollOffsetOf(.list), 0.5);
}

test "a finger drags a scroll area, and the press clicks nothing" {
    var h = try testing.Harness(Scroller(false)).init(a, io, .init(400, 300));
    defer h.deinit();
    const r = try h.rectOf(.{ .list, 1 });
    var p: core.geometry.Point = .init(r.origin.x + 20, r.origin.y + 10);
    try h.rt.handlePointer(.{ .kind = .down, .position = p, .source = .touch });
    try h.frame();
    for (0..5) |_| {
        p.y -= 20;
        try h.rt.handlePointer(.{ .kind = .move, .position = p, .source = .touch });
        try h.frame();
    }
    try h.rt.handlePointer(.{ .kind = .up, .position = p, .source = .touch });
    try h.frame();
    try expectApprox(@as(f32, 100), try h.rt.scrollOffsetOf(.list), 0.5);
    try expectEqual(@as(u32, 0), h.app().clicked);
    try expectEqual(@as(u64, 1), h.rt.input_host.stats.touch_scrolls);

    // A tap still clicks.
    const tap: core.geometry.Point = .init(20, 50);
    try h.rt.handlePointer(.{ .kind = .down, .position = tap, .source = .touch });
    try h.rt.handlePointer(.{ .kind = .up, .position = tap, .source = .touch });
    try h.frame();
    try expectEqual(@as(u32, 1), h.app().clicked);
}

const Kinetic = struct {
    pub const Action = union(enum) { none };

    pub fn init(_: *reactive.Graph) !Kinetic {
        return .{};
    }

    pub fn view(_: *Kinetic, v: *View(Action)) !void {
        var s = try v.scroll(.list, .{ .width = .{ .px = 200 }, .height = .{ .px = 100 }, .scroll_motion = .{} });
        for (0..60) |i| _ = try s.panel(i, .{ .height = .{ .px = 30 }, .background = .val(core.color.Rgba.white) });
    }

    pub fn onAction(_: *Kinetic, _: Action) !void {}
};

test "a finger flung over a kinetic scroll area keeps it going after the lift" {
    var h = try testing.Harness(Kinetic).init(a, io, .init(400, 300));
    defer h.deinit();
    var p: core.geometry.Point = .init(50, 90);
    try h.rt.handlePointer(.{ .kind = .down, .position = p, .source = .touch, .timestamp_ns = h.now_ns });
    try h.frame();
    for (0..6) |_| {
        p.y -= 12;
        h.now_ns += 8 * std.time.ns_per_ms;
        try h.rt.handlePointer(.{ .kind = .move, .position = p, .source = .touch, .timestamp_ns = h.now_ns });
        try h.frame();
    }
    try h.rt.handlePointer(.{ .kind = .up, .position = p, .source = .touch, .timestamp_ns = h.now_ns });
    try h.frame();
    const at_lift = try h.rt.scrollOffsetOf(.list);
    try expectApprox(@as(f32, 72), at_lift, 1);
    try h.advance(300);
    try expect((try h.rt.scrollOffsetOf(.list)) > at_lift + 20);
}

// ---- sticky ----

const Sections = struct {
    pub const Action = union(enum) { header: u32, row };
    headers: u32 = 0,
    rows: u32 = 0,

    pub fn init(_: *reactive.Graph) !Sections {
        return .{};
    }

    pub fn view(_: *Sections, v: *View(Action)) !void {
        var s = try v.scroll(.list, .{ .width = .{ .px = 200 }, .height = .{ .px = 100 } });
        for (0..3) |sec| {
            var section = try s.column(sec, .{});
            var head = try section.interactive(.head, .{ .height = .{ .px = 30 }, .sticky = true, .background = .val(core.color.Rgba.white) }, .{ .activate = .{ .header = @intCast(sec) }, .accessible_name = "Header" });
            try head.label(.t, "Section", .{});
            for (0..5) |i| try section.button(i, .{ .label = "Row", .height = .{ .px = 30 }, .activate = .row });
        }
    }

    pub fn onAction(self: *Sections, act: Action) !void {
        switch (act) {
            .header => self.headers += 1,
            .row => self.rows += 1,
        }
    }
};

test "a sticky header stays at the top while its section is in view, then is pushed away" {
    var h = try testing.Harness(Sections).init(a, io, .init(400, 300));
    defer h.deinit();
    try h.rt.scrollMountTo(try h.find(.list), null, 40);
    try h.frame();
    try expectApprox(@as(f32, 0), (try h.rectOf(.{ .list, 0, .head })).origin.y, 0.5);
    // The header covers the rows scrolling under it, so a press there is on it.
    try h.click(core.geometry.Point.init(100, 10));
    try expectEqual(@as(u32, 1), h.app().headers);
    try expectEqual(@as(u32, 0), h.app().rows);

    // The section ends at 180: its header is pushed up by the next one coming.
    try h.rt.scrollMountTo(try h.find(.list), null, 170);
    try h.frame();
    try expectApprox(@as(f32, -20), (try h.rectOf(.{ .list, 0, .head })).origin.y, 0.5);
    try expectApprox(@as(f32, 10), (try h.rectOf(.{ .list, 1, .head })).origin.y, 0.5);
}
