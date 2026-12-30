//! The inspector overlay and its clock (PLAN I.31), driven through
//! `zer0.testing.Harness`.
const std = @import("std");
const testing = @import("../testing.zig");
const reactive = @import("../reactive/root.zig");
const ui = @import("../ui/root.zig");
const app_mod = @import("../app.zig");

const View = ui.View;
const expect = std.testing.expect;
const expectEqual = std.testing.expectEqual;
const a = std.testing.allocator;
const io = std.testing.io;

const Ticker = struct {
    pub const Action = union(enum) { tick, press };
    ticks: reactive.Cell(i64),
    ui: ?app_mod.Ui(Action) = null,

    pub fn init(graph: *reactive.Graph) !Ticker {
        return .{ .ticks = try reactive.Cell(i64).create(graph, 0) };
    }

    pub fn onStart(self: *Ticker, handle: app_mod.Ui(Action)) !void {
        self.ui = handle;
        _ = handle.every(100, .tick);
    }

    pub fn view(self: *Ticker, v: *View(Action)) !void {
        // Read as a whole-view dependency, so each tick rebuilds the view.
        _ = try v.read(self.ticks);
        var root = try v.column(.root, .{ .padding = .all(20), .gap = 8, .width = .{ .percent = 1 }, .height = .{ .percent = 1 } });
        try root.number(.count, self.ticks, .{});
        try root.button(.go, .{ .label = "Go", .width = .{ .px = 120 }, .height = .{ .px = 40 }, .activate = .press });
    }

    pub fn onAction(self: *Ticker, act: Action) !void {
        if (act == .tick) try self.ticks.set(try self.ticks.get() + 1);
    }
};

test "the inspector shows what is under the pointer and why it was rebuilt" {
    var h = try testing.Harness(Ticker).init(a, io, .init(400, 300));
    defer h.deinit();
    try h.key(.key_i, .{ .ctrl = true, .shift = true });
    try expect(h.rt.inspector.open);
    try h.hover(.{ .root, .go });
    try h.frame();
    const target = h.rt.inspector.target;
    try expect(target.isValid());
    // The pick is the button or the text painted on it.
    const button = try h.find(.{ .root, .go });
    var cur = target;
    while (!cur.eql(button)) {
        const n = h.rt.host.tree.resolveConst(cur).?;
        try expect(n.parent != ui.hot_node.none_slot);
        cur = ui.ids.MountId.init(n.parent, h.rt.host.tree.hot.items[n.parent].generation);
    }
    var text: std.ArrayList(u8) = .empty;
    defer text.deinit(a);
    @import("../app/inspector_host.zig").describe(h.rt, button, &text) catch unreachable;
    try expect(std.mem.indexOf(u8, text.items, "go") != null);
    try expect(std.mem.indexOf(u8, text.items, "role button") != null);
    try expect(std.mem.indexOf(u8, text.items, "bounds ") != null);
    try expect(std.mem.indexOf(u8, text.items, "rebuilt: ") != null);
    try expect(std.mem.indexOf(u8, text.items, "tree ") != null);
    // The ticks rebuilt the view because the cell it reads changed.
    try h.advance(120);
    try expectEqual(@import("../app/inspector_host.zig").RebuildReason.root_read, h.rt.inspector.lastRebuild(null).?.reason);
    // Escape closes it and the app gets keys again.
    try h.key(.escape, .{});
    try expect(!h.rt.inspector.open);
}

test "pausing the clock holds timers until a step or resume" {
    var h = try testing.Harness(Ticker).init(a, io, .init(400, 300));
    defer h.deinit();
    try h.advance(250);
    const before = try h.app().ticks.get();
    try expect(before >= 2);
    try h.key(.key_i, .{ .ctrl = true, .shift = true });
    try h.key(.key_p, .{ .ctrl = true, .shift = true });
    try expect(h.rt.inspector.paused);
    try h.advance(1000);
    try expectEqual(before, try h.app().ticks.get());
    // Seven steps of 16 ms cross the next 100 ms tick.
    for (0..7) |_| try h.key(.key_n, .{ .ctrl = true, .shift = true });
    try expectEqual(before + 1, try h.app().ticks.get());
    // Resuming carries on from the stepped time, not from the wall clock.
    try h.key(.key_p, .{ .ctrl = true, .shift = true });
    try h.advance(100);
    try expectEqual(before + 2, try h.app().ticks.get());
    try h.key(.key_i, .{ .ctrl = true, .shift = true });
    try expect(!h.rt.inspector.open and !h.rt.inspector.paused);
}
