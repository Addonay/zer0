//! One value shown in two windows (`zig build run-shared-state`). Both read
//! the same cell, and the second also a value worked out from it. Changing it
//! in either updates both.
const std = @import("std");
const zer0 = @import("zer0");

const Shared = struct { count: zer0.Cell(i64), doubled: zer0.Memo(i64) };

fn double(reads: *zer0.Reads, count: zer0.Cell(i64)) anyerror!i64 {
    return try reads.get(count) * 2;
}

const Panel = struct {
    pub const Action = enum { more, less };
    const Init = struct { shared: *Shared, doubled: bool };

    shared: *Shared,
    doubled: bool,

    pub fn initWith(_: std.mem.Allocator, _: *zer0.Graph, ctx: Init) !Panel {
        return .{ .shared = ctx.shared, .doubled = ctx.doubled };
    }

    pub fn view(self: *Panel, v: *zer0.View(Action)) !void {
        var page = try v.column(.page, .{ .width = .fill, .height = .fill, .align_items = .center, .justify_content = .center, .gap = 12 });
        try page.label(.what, if (self.doubled) "Doubled" else "Count", .{ .color = .theme(.muted) });
        const n = if (self.doubled) try v.read(self.shared.doubled) else try v.read(self.shared.count);
        var buf: [24]u8 = undefined;
        try page.label(.number, try std.fmt.bufPrint(&buf, "{d}", .{n}), .{ .font_size = 36, .weight = 600 });
        var row = try page.row(.buttons, .{ .gap = 8 });
        try row.iconButton(.less, .{ .glyph = .minus, .accessible_name = "Less", .activate = .less });
        try row.iconButton(.more, .{ .glyph = .plus, .accessible_name = "More", .activate = .more });
    }

    pub fn onAction(self: *Panel, act: Action) !void {
        const by: i64 = switch (act) {
            .more => 1,
            .less => -1,
        };
        try self.shared.count.set(try self.shared.count.get() + by);
    }
};

pub fn main(init: std.process.Init) !void {
    const application = try zer0.Application.init(init.gpa, init.io, .{ .app_id = "zer0-shared-state" });
    defer application.deinit();
    const count: zer0.Cell(i64) = try .create(application.graph, 1);
    var shared: Shared = .{ .count = count, .doubled = try .create(application.graph, count, double) };
    for ([_]bool{ false, true }) |doubled| {
        _ = try application.open(Panel, Panel.Init{ .shared = &shared, .doubled = doubled }, .{ .title = if (doubled) "Doubled" else "Count", .app_id = "zer0-shared-state", .width = 260, .height = 220 });
    }
    try application.run();
}
