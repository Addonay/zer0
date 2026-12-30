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

// ---- nodes' own handlers ----

const Handlers = struct {
    pub const Action = union(enum) {
        down: ui.node_input.PointerInfo,
        move: ui.node_input.PointerInfo,
        up: ui.node_input.PointerInfo,
        enter: ui.node_input.PointerInfo,
        leave: ui.node_input.PointerInfo,
        outer_down: ui.node_input.PointerInfo,
        key: ui.node_input.KeyInfo,
        clicked,
    };
    last: ?Action = null,
    downs: u32 = 0,
    outer_downs: u32 = 0,
    moves: u32 = 0,
    ups: u32 = 0,
    enters: u32 = 0,
    leaves: u32 = 0,
    keys: u32 = 0,
    clicks: u32 = 0,
    bubble: bool = false,

    pub fn init(_: *reactive.Graph) !Handlers {
        return .{};
    }

    pub fn view(self: *Handlers, v: *View(Action)) !void {
        var root = try v.column(.root, .{ .width = .{ .percent = 1 }, .height = .{ .percent = 1 }, .padding = .all(20) });
        var outer = try root.interactive(.outer, .{ .width = .{ .px = 200 }, .height = .{ .px = 120 }, .padding = .all(20), .background = .val(core.color.Rgba.white) }, .{
            .accessible_name = "Outer",
            .on = .{ .pointer_down = .to(.outer_down), .pointer_enter = .to(.enter), .pointer_leave = .to(.leave) },
        });
        _ = try outer.panel(.pad, .{ .width = .{ .px = 100 }, .height = .{ .px = 60 }, .background = .val(core.color.Rgba.black) });
        try outer.on(.{
            .pointer_down = .to(.down),
            .pointer_move = .to(.move),
            .pointer_up = .to(.up),
            .stop_propagation = !self.bubble,
            .prevent_default = true,
        });
        var keys = try root.row(.keys, .{ .gap = 8 });
        try keys.button(.ok, .{ .label = "OK", .activate = .clicked });
        try keys.on(.{ .key_down = .to(.key), .keys = &.{.enter}, .prevent_default = true });
        // The row around the button hears every key, after the button.
        try root.on(.{ .key_down = .to(.key), .stop_propagation = false });
    }

    pub fn onAction(self: *Handlers, act: Action) !void {
        self.last = act;
        switch (act) {
            .down => self.downs += 1,
            .outer_down => self.outer_downs += 1,
            .move => self.moves += 1,
            .up => self.ups += 1,
            .enter => self.enters += 1,
            .leave => self.leaves += 1,
            .key => self.keys += 1,
            .clicked => self.clicks += 1,
        }
    }
};

test "a node's pointer handlers get local points, capture the press, and can stop and prevent" {
    var h = try testing.Harness(Handlers).init(a, io, .init(400, 300));
    defer h.deinit();
    const pad = try h.rectOf(.pad);
    try h.moveTo(.init(pad.origin.x + 10, pad.origin.y + 5));
    try expectEqual(@as(u32, 1), h.app().enters);
    try expect(h.app().moves >= 1);
    try h.press(0, .{ .shift = true });
    try expectEqual(@as(u32, 1), h.app().downs);
    // Stopped: the outer node's handler did not hear it.
    try expectEqual(@as(u32, 0), h.app().outer_downs);
    const d = h.app().last.?.down;
    try expectApprox(@as(f32, 10), d.x, 0.5);
    try expectApprox(@as(f32, 5), d.y, 0.5);
    try expect(d.mods.shift and d.held(0));
    // Prevented: the press did not focus the outer node around it.
    try expect(!(try h.isFocused(.outer)));

    // Captured: moves and the release outside still come here, in its coordinates.
    try h.moveTo(.init(pad.origin.x + 300, pad.origin.y + 150));
    const m = h.app().last.?.move;
    try expectApprox(@as(f32, 300), m.x, 0.5);
    try expect(m.held(0));
    try h.release(0, .{});
    try expectEqual(@as(u32, 1), h.app().ups);
    try expect(!h.app().last.?.up.held(0));
    // Outside the outer node now: it heard the pointer leave.
    try expectEqual(@as(u32, 1), h.app().leaves);
}

test "without stop, a press goes on to the handlers around" {
    var h = try testing.Harness(Handlers).init(a, io, .init(400, 300));
    defer h.deinit();
    h.app().bubble = true;
    h.rt.needs_rebuild = true;
    try h.rt.rebuildAndCommit();
    try h.frame();
    try h.click(.pad);
    try expectEqual(@as(u32, 1), h.app().downs);
    try expectEqual(@as(u32, 1), h.app().outer_downs);
}

test "the focused node's key handler takes its keys first and can keep them from the widget" {
    var h = try testing.Harness(Handlers).init(a, io, .init(400, 300));
    defer h.deinit();
    try h.click(.ok);
    try expectEqual(@as(u32, 1), h.app().clicks);
    try h.key(.enter, .{});
    // The button's handler took Enter and kept it: no click, and the row
    // around it was not told.
    try expectEqual(@as(u32, 1), h.app().clicks);
    try expectEqual(@as(u32, 1), h.app().keys);
    try expectEqual(ui.input_router.KeyCode.enter, h.app().last.?.key.code);
    // Space is not in its keys: the row hears it and the button still clicks.
    try h.key(.space, .{});
    try expectEqual(@as(u32, 2), h.app().keys);
    try expectEqual(@as(u32, 2), h.app().clicks);
}

// ---- picking again under a still pointer ----

const Repick = struct {
    pub const Action = union(enum) { enter: u32, leave: u32 };
    entered: ?u32 = null,
    left: ?u32 = null,
    banner: reactive.Cell(bool),

    pub fn init(graph: *reactive.Graph) !Repick {
        return .{ .banner = try .create(graph, false) };
    }

    pub fn view(self: *Repick, v: *View(Action)) !void {
        var s = try v.scroll(.list, .{ .width = .{ .px = 200 }, .height = .{ .px = 120 } });
        if (try v.read(self.banner)) _ = try s.panel(.banner, .{ .height = .{ .px = 30 } });
        for (0..20) |i| try s.button(i, .{
            .label = "Row",
            .height = .{ .px = 30 },
            .width = .{ .px = 150 },
            .hover_enter = .{ .enter = @intCast(i) },
            .hover_leave = .{ .leave = @intCast(i) },
        });
    }

    pub fn onAction(self: *Repick, act: Action) !void {
        switch (act) {
            .enter => |i| self.entered = i,
            .leave => |i| self.left = i,
        }
    }
};

test "content scrolled or pushed under a still pointer is hovered without a move" {
    var h = try testing.Harness(Repick).init(a, io, .init(400, 300));
    defer h.deinit();
    try h.moveTo(.init(20, 15));
    try expectEqual(@as(?u32, 0), h.app().entered);

    try h.rt.scrollMountTo(try h.find(.list), null, 60);
    try h.frame();
    // An idle window would show no other frame, so this one asks for it.
    try expect(h.rt.needs_paint);
    try h.frame();
    try expectEqual(@as(?u32, 2), h.app().entered);
    try expectEqual(@as(?u32, 0), h.app().left);
    try expect(h.rt.host.input.hovered.eql(try h.find(.{ .list, 2 })));

    // Something appearing above pushes the rows down under it.
    try h.app().banner.set(true);
    try h.frame();
    try h.frame();
    try expectEqual(@as(?u32, 1), h.app().entered);
    try expect(h.rt.input_host.stats.repicks >= 2);

    // And it comes to rest, also with nothing hoverable under the pointer.
    for (0..3) |_| try h.frame();
    try expect(!h.rt.needs_paint);
    try h.rt.scrollMountTo(try h.find(.list), null, 0);
    for (0..4) |_| try h.frame();
    try expectEqual(@as(?u32, 1), h.app().left);
    try expect(!h.rt.needs_paint);
}

// ---- virtual list v2 ----

const Chat = struct {
    pub const Action = union(enum) { visible: ui.virtual_list.ListRange };
    ids: std.ArrayList(u64) = .empty,
    next_id: u64 = 1,
    rev: reactive.Cell(u32),
    last_visible: ?ui.virtual_list.ListRange = null,
    visible_calls: u32 = 0,

    pub fn initWith(allocator: std.mem.Allocator, graph: *reactive.Graph, _: void) !Chat {
        var self: Chat = .{ .rev = try .create(graph, 0) };
        for (0..100) |_| try self.push(allocator, false);
        return self;
    }

    pub fn deinit(self: *Chat) void {
        self.ids.deinit(a);
    }

    fn push(self: *Chat, allocator: std.mem.Allocator, front: bool) !void {
        const id = self.next_id;
        self.next_id += 1;
        if (front) try self.ids.insert(allocator, 0, id) else try self.ids.append(allocator, id);
    }

    fn bump(self: *Chat) !void {
        try self.rev.set(try self.rev.get() +% 1);
    }

    /// Rows are 20 or 60 tall by their id; the list only guesses 40.
    fn heightOf(id: u64) f32 {
        return if (id % 2 == 0) 60 else 20;
    }

    pub fn rowKey(self: *const Chat, index: usize) u64 {
        return self.ids.items[index];
    }

    fn row(self: *Chat, v: *View(Action), index: usize) !void {
        const id = self.ids.items[index];
        var r = try v.panel(id, .{ .height = .{ .px = heightOf(id) } });
        r.setRole(.option);
        try r.setName("Message");
    }

    pub fn view(self: *Chat, v: *View(Action)) !void {
        _ = try v.read(self.rev);
        try v.virtualList(.chat, .{
            .container = .{ .width = .{ .px = 200 }, .height = .{ .px = 200 } },
            .rows = .{ .estimated = .{ .count = self.ids.items.len, .height = 40 } },
            .follow_end = true,
            .visible = .to(.visible),
            .overscan = 1,
        }, self, row);
    }

    pub fn onAction(self: *Chat, act: Action) !void {
        switch (act) {
            .visible => |r| {
                self.last_visible = r;
                self.visible_calls += 1;
            },
        }
    }
};

test "a list of estimated rows measures them and scrolls to a row by index" {
    var h = try testing.Harness(Chat).initWith(a, io, .init(400, 400), {});
    defer h.deinit();
    const list = try h.rectOf(.chat);
    // The first rows are built and measured: 20, 60, 20, ...
    try expectApprox(@as(f32, 20), (try h.rectOf(.{ .chat, 1 })).size.height, 0.5);
    try expectApprox(list.origin.y + 20, (try h.rectOf(.{ .chat, 2 })).origin.y, 0.5);

    h.handle().scrollToIndex(.chat, 50, .start);
    try h.frame();
    try h.frame();
    try expectApprox(list.origin.y, (try h.rectOf(.{ .chat, 51 })).origin.y, 0.5);
    const r = h.app().last_visible.?;
    try expectEqual(@as(u32, 50), r.start);
    try expectEqual(@as(u32, 100), r.count);
    try expect(r.end > r.start);

    // Screen readers hear the row's place in the whole list.
    const node = try h.accessOf(.{ .chat, 51 });
    try expectEqual(@as(u32, 51), node.pos_in_set);
    try expectEqual(@as(u32, 100), node.set_size);
}

test "rows inserted above keep the row in sight where it was" {
    var h = try testing.Harness(Chat).initWith(a, io, .init(400, 400), {});
    defer h.deinit();
    h.handle().scrollToIndex(.chat, 30, .start);
    try h.frame();
    try h.frame();
    const before = (try h.rectOf(.{ .chat, 31 })).origin.y;
    for (0..5) |_| try h.app().push(a, true);
    try h.app().bump();
    try h.frame();
    try h.frame();
    try expectApprox(before, (try h.rectOf(.{ .chat, 31 })).origin.y, 0.5);
}

test "a list that follows its end stays there as rows arrive, unless scrolled away" {
    var h = try testing.Harness(Chat).initWith(a, io, .init(400, 400), {});
    defer h.deinit();
    h.handle().scrollToIndex(.chat, 99, .end);
    try h.frame();
    try h.frame();
    try h.frame();
    try expectApprox(try h.rt.maxScrollOf(.chat), try h.rt.scrollOffsetOf(.chat), 0.5);
    for (0..3) |_| try h.app().push(a, false);
    try h.app().bump();
    try h.frame();
    try h.frame();
    try expectApprox(try h.rt.maxScrollOf(.chat), try h.rt.scrollOffsetOf(.chat), 0.5);
    const list = try h.rectOf(.chat);
    const last = try h.rectOf(.{ .chat, 103 });
    try expectApprox(list.origin.y + list.size.height, last.origin.y + last.size.height, 0.5);

    // Scrolled away from the end, new rows do not move the view.
    try h.scroll(.chat, -3);
    const away = try h.rt.scrollOffsetOf(.chat);
    const seen = (try h.rectOf(.{ .chat, 98 })).origin.y;
    try h.app().push(a, false);
    try h.app().bump();
    try h.frame();
    try h.frame();
    try expectApprox(away, try h.rt.scrollOffsetOf(.chat), 0.5);
    try expectApprox(seen, (try h.rectOf(.{ .chat, 98 })).origin.y, 0.5);
}

// ---- virtual grid ----

const Sheet = struct {
    pub const Action = union(enum) { cell: u32 };
    clicked: ?u32 = null,

    pub fn init(_: *reactive.Graph) !Sheet {
        return .{};
    }

    fn cell(_: *Sheet, v: *View(Action), row: usize, col: usize) !void {
        try v.button(.b, .{ .label = "Cell", .variant = .bare, .activate = .{ .cell = @intCast(row * 1000 + col) }, .width = .{ .percent = 1 }, .height = .{ .percent = 1 } });
    }

    pub fn view(self: *Sheet, v: *View(Action)) !void {
        try v.virtualGrid(.sheet, .{
            .container = .{ .width = .{ .px = 400 }, .height = .{ .px = 200 } },
            .rows = 10_000,
            .columns = 500,
            .row_height = 28,
            .column_width = 100,
            .column_widths = &.{60},
            .sticky_rows = 1,
            .sticky_columns = 1,
            .accessible_name = "Sheet",
        }, self, cell);
    }

    pub fn onAction(self: *Sheet, act: Action) !void {
        switch (act) {
            .cell => |c| self.clicked = c,
        }
    }
};

test "a virtual grid builds the cells near the view and keeps header rows and columns in view" {
    var h = try testing.Harness(Sheet).init(a, io, .init(600, 400));
    defer h.deinit();
    const sheet = try h.find(.sheet);
    // A few dozen cells of five million.
    const built = h.rt.host.tree.resolveConst(sheet).?;
    var n: usize = 0;
    var c = built.first_child;
    while (c != ui.hot_node.none_slot) : (n += 1) c = h.rt.host.tree.hot.items[c].next_sibling;
    try expect(n > 10 and n < 120);

    const key = struct {
        fn of(row: u64, col: u64) u64 {
            return (row << 32) | col;
        }
    }.of;
    try expectApprox(@as(f32, 60), (try h.rectOf(.{ .sheet, ui.Key.item(key(3, 0)) })).size.width, 0.5);
    try expectApprox(@as(f32, 160), (try h.rectOf(.{ .sheet, ui.Key.item(key(3, 2)) })).origin.x, 0.5);

    try h.rt.scrollMountTo(sheet, 1000, 2800);
    try h.frame();
    try h.frame();
    // Row 100 is now right under the header row, column 10 next to the header column.
    const body = try h.rectOf(.{ .sheet, ui.Key.item(key(101, 11)) });
    try expectApprox(@as(f32, 28), body.origin.y, 0.5);
    try expectApprox(@as(f32, 60), body.origin.x, 0.5);
    const head = try h.rectOf(.{ .sheet, ui.Key.item(key(0, 11)) });
    try expectApprox(@as(f32, 0), head.origin.y, 0.5);
    const side = try h.rectOf(.{ .sheet, ui.Key.item(key(101, 0)) });
    try expectApprox(@as(f32, 0), side.origin.x, 0.5);
    const corner = try h.rectOf(.{ .sheet, ui.Key.item(key(0, 0)) });
    try expectApprox(@as(f32, 0), corner.origin.x, 0.5);
    try expectApprox(@as(f32, 0), corner.origin.y, 0.5);

    // A header row covers the body scrolling under it.
    try h.click(core.geometry.Point.init(body.origin.x + 30, 10));
    try expectEqual(@as(?u32, 11), h.app().clicked);
    try h.click(core.geometry.Point.init(body.origin.x + 30, body.origin.y + 10));
    try expectEqual(@as(?u32, 101 * 1000 + 11), h.app().clicked);
}

test "a virtual grid keeps its cells, and the focus in one, when the page around it rebuilds" {
    var h = try testing.Harness(Sheet).init(a, io, .init(600, 400));
    defer h.deinit();
    const tree = &h.rt.host.tree;
    const at = ui.Key.item((3 << 32) | 2);
    const button = try h.find(.{ .sheet, at, .b });
    try expect(h.rt.host.focus.setFocus(tree, button));
    try h.frame();

    h.rt.needs_rebuild = true;
    try h.frame();
    try expect(button.eql(try h.find(.{ .sheet, at, .b })));
    try expect(h.rt.host.focus.current().eql(button));
    // The cells were built anew all the same, and still answer.
    const r = try h.rectOf(.{ .sheet, at });
    try h.click(core.geometry.Point.init(r.origin.x + 20, r.origin.y + 10));
    try expectEqual(@as(?u32, 3 * 1000 + 2), h.app().clicked);
}

// ---- container queries ----

const Adaptive = struct {
    pub const Action = union(enum) { none };
    width: reactive.Cell(f32),
    builds: u32 = 0,
    last_layout: usize = 99,

    pub fn init(graph: *reactive.Graph) !Adaptive {
        return .{ .width = try .create(graph, 500) };
    }

    fn card(self: *Adaptive, v: *View(Action), layout: usize) !void {
        self.builds += 1;
        self.last_layout = layout;
        var box = if (layout == 0) try v.column(.box, .{ .gap = 4 }) else try v.row(.box, .{ .gap = 4 });
        _ = try box.panel(.a, .{ .width = .{ .px = 40 }, .height = .{ .px = 40 } });
        _ = try box.panel(.b, .{ .width = .{ .px = 40 }, .height = .{ .px = 40 } });
    }

    pub fn view(self: *Adaptive, v: *View(Action)) !void {
        var outer = try v.column(.outer, .{ .width = .{ .px = try v.read(self.width) } });
        try outer.adaptive(.card, .{ .breakpoints = &.{400}, .hysteresis = 20 }, self, card);
    }

    pub fn onAction(_: *Adaptive, _: Action) !void {}
};

test "an adaptive container picks its layout by the width it gets, with hysteresis" {
    var h = try testing.Harness(Adaptive).init(a, io, .init(800, 400));
    defer h.deinit();
    // 500 wide: past the breakpoint, so the second layout, side by side,
    // already in the first frame drawn.
    try expectEqual(@as(usize, 1), h.app().last_layout);
    var ra = try h.rectOf(.{ .card, .a });
    var rb = try h.rectOf(.{ .card, .b });
    try expectApprox(ra.origin.y, rb.origin.y, 0.5);

    // 390 is below 400 but within the hysteresis: no change.
    try h.app().width.set(390);
    try h.frame();
    try expectEqual(@as(usize, 1), h.app().last_layout);
    // 370 is far enough below: stacked.
    try h.app().width.set(370);
    try h.frame();
    try expectEqual(@as(usize, 0), h.app().last_layout);
    ra = try h.rectOf(.{ .card, .a });
    rb = try h.rectOf(.{ .card, .b });
    try expectApprox(ra.origin.x, rb.origin.x, 0.5);
    try expect(rb.origin.y > ra.origin.y);
    // And back up only past 420.
    try h.app().width.set(410);
    try h.frame();
    try expectEqual(@as(usize, 0), h.app().last_layout);
    const builds = h.app().builds;
    try h.frame();
    try expectEqual(builds, h.app().builds);
}

// ---- right to left ----

const Rtl = struct {
    pub const Action = union(enum) { none };
    pub const direction = .rtl;

    pub fn init(_: *reactive.Graph) !Rtl {
        return .{};
    }

    pub fn view(_: *Rtl, v: *View(Action)) !void {
        var root = try v.column(.root, .{ .width = .{ .percent = 1 }, .height = .{ .percent = 1 } });
        var row = try root.row(.row, .{ .gap = 10 });
        try row.button(.first, .{ .label = "One", .width = .{ .px = 60 } });
        try row.button(.second, .{ .label = "Two", .width = .{ .px = 60 } });
        var ltr = try root.row(.ltr, .{ .gap = 10, .direction = .ltr });
        try ltr.button(.first, .{ .label = "One", .width = .{ .px = 60 } });
        try ltr.button(.second, .{ .label = "Two", .width = .{ .px = 60 } });
        var g = try root.grid(.g, .{ .columns = .{ .tracks = &.{ .px(50), .px(80) } }, .container = .{ .width = .{ .px = 130 } } });
        _ = try g.panel(.c1, .{ .height = .{ .px = 20 } });
        _ = try g.panel(.c2, .{ .height = .{ .px = 20 } });
        var tabs = try root.tabs(.tabs, .{});
        try tabs.tab(.t0, .{ .label = "A" });
        try tabs.tab(.t1, .{ .label = "B" });
        try tabs.tab(.t2, .{ .label = "C" });
    }

    pub fn onAction(_: *Rtl, _: Action) !void {}
};

test "right to left mirrors rows, grids and arrow keys, and a subtree can go back" {
    var h = try testing.Harness(Rtl).init(a, io, .init(400, 300));
    defer h.deinit();
    const one = try h.rectOf(.{ .row, .first });
    const two = try h.rectOf(.{ .row, .second });
    // The first child starts at the right edge.
    try expectApprox(@as(f32, 400), one.origin.x + one.size.width, 0.5);
    try expectApprox(one.origin.x - 10 - 60, two.origin.x, 0.5);
    // A subtree that asks for left to right gets it.
    const l1 = try h.rectOf(.{ .ltr, .first });
    const l2 = try h.rectOf(.{ .ltr, .second });
    try expect(l1.origin.x < l2.origin.x);
    // The first grid column is the right one.
    const c1 = try h.rectOf(.{ .g, .c1 });
    const c2 = try h.rectOf(.{ .g, .c2 });
    try expectApprox(@as(f32, 50), c1.size.width, 0.5);
    try expect(c1.origin.x > c2.origin.x);

    // Left goes to what comes next on screen: the next tab.
    try h.click(.t0);
    try h.key(.arrow_left, .{});
    try h.expectFocused(.t1);
    try h.key(.arrow_right, .{});
    try h.expectFocused(.t0);

    // Back to left to right for the whole window.
    h.handle().setDirection(.ltr);
    try h.frame();
    try h.frame();
    try expect((try h.rectOf(.{ .row, .first })).origin.x < (try h.rectOf(.{ .row, .second })).origin.x);
}

// ---- context menu keys, link cursor, auto-scroll ----

const Extras = struct {
    pub const Action = union(enum) { copy, link: []const u8, pad: ui.node_input.PointerInfo };
    last_pad_y: f32 = 0,
    pad_moves: u32 = 0,

    pub fn init(_: *reactive.Graph) !Extras {
        return .{};
    }

    pub fn view(self: *Extras, v: *View(Action)) !void {
        _ = self;
        var root = try v.column(.root, .{ .gap = 8, .padding = .all(8), .width = .{ .percent = 1 }, .height = .{ .percent = 1 } });
        var area = try root.interactive(.area, .{ .width = .{ .px = 200 }, .height = .{ .px = 60 } }, .{ .accessible_name = "Area" });
        try area.label(.hint, "Area", .{});
        if (try area.contextMenu(.context, .{})) |m| {
            var menu = m;
            try menu.menuItem(.copy, .{ .label = "Copy", .activate = .copy });
        }
        try root.richText(.para, &.{
            .{ .text = "Link", .link = "here" },
            .{ .text = " and then a good deal of plain text" },
        }, .{ .font_size = 14, .link = .to(.link), .width = .{ .px = 360 } });
        try root.label(.quote, "Selectable words", .{ .selectable = true, .font_size = 14 });
        var notes = try root.row(.notes_row, .{ .gap = 8 });
        try notes.textArea(.notes, .{ .width = .{ .px = 200 }, .rows = 3, .font_size = 14 });
        var s = try notes.scroll(.list, .{ .width = .{ .px = 120 }, .height = .{ .px = 80 } });
        _ = try s.panel(.pad, .{ .height = .{ .px = 400 }, .background = .val(core.color.Rgba.white) });
        try s.on(.{ .pointer_down = .to(.pad), .pointer_move = .to(.pad) });
    }

    pub fn onAction(self: *Extras, act: Action) !void {
        switch (act) {
            .pad => |p| {
                self.last_pad_y = p.y;
                self.pad_moves += 1;
            },
            else => {},
        }
    }
};

test "the Menu key and Shift+F10 open the focused node's context menu at its middle" {
    var h = try testing.Harness(Extras).init(a, io, .init(600, 500));
    defer h.deinit();
    try h.click(.area);
    try h.expectFocused(.area);
    try h.key(.menu, .{});
    try h.expectShown(.copy);
    const area = try h.rectOf(.area);
    const item = try h.rectOf(.copy);
    try expect(item.origin.y >= area.origin.y + area.size.height / 2 - 1);
    try h.key(.escape, .{});
    try h.expectHidden(.copy);
    try h.key(.f10, .{ .shift = true });
    try h.expectShown(.copy);
    try expectEqual(@as(u64, 2), h.rt.input_host.stats.context_keys);
}

test "the pointer shows a hand over a link in rich text and a text cursor over selectable text" {
    var h = try testing.Harness(Extras).init(a, io, .init(600, 500));
    defer h.deinit();
    const para = try h.rectOf(.para);
    try h.moveTo(.init(para.origin.x + 8, para.origin.y + para.size.height / 2));
    try expectEqual(ui.props.CursorShape.pointer, h.rt.cursorShape());
    try h.moveTo(.init(para.origin.x + 200, para.origin.y + para.size.height / 2));
    try expectEqual(ui.props.CursorShape.default, h.rt.cursorShape());
    try h.hover(.quote);
    try expectEqual(ui.props.CursorShape.text, h.rt.cursorShape());
}

test "dragging out of a text area or a scroll area scrolls it while held" {
    var h = try testing.Harness(Extras).init(a, io, .init(600, 500));
    defer h.deinit();
    // Fill the text area well past its three lines.
    try h.click(.notes);
    for (0..20) |_| {
        try h.typeText("line");
        try h.key(.enter, .{});
    }
    try h.key(.home, .{ .ctrl = true });
    const notes = try h.find(.notes);
    try expectApprox(@as(f32, 0), h.rt.fields.getConst(notes).?.scroll_y, 0.5);
    const r = try h.rectOf(.notes);
    try h.moveTo(.init(r.origin.x + 20, r.origin.y + 10));
    try h.press(0, .{});
    try h.moveTo(.init(r.origin.x + 20, r.origin.y + r.size.height + 40));
    try h.advance(300);
    try expect(h.rt.fields.getConst(notes).?.scroll_y > 20);
    try expect(h.rt.fields.getConst(notes).?.field.hasSelection());
    try h.release(0, .{});
    const stopped = h.rt.fields.getConst(notes).?.scroll_y;
    try h.advance(200);
    try expectEqual(stopped, h.rt.fields.getConst(notes).?.scroll_y);

    // A node's own drag in a scroll area: the area scrolls and the node sees
    // the pointer over what came under it.
    const list = try h.rectOf(.list);
    try h.moveTo(.init(list.origin.x + 20, list.origin.y + 20));
    try h.press(0, .{});
    try h.moveTo(.init(list.origin.x + 20, list.origin.y + list.size.height + 30));
    const before = h.app().last_pad_y;
    try h.advance(300);
    try expect((try h.rt.scrollOffsetOf(.list)) > 20);
    try expect(h.app().last_pad_y > before + 20);
    try h.release(0, .{});
}
