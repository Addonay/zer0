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
