//! Scrolling both ways (`zig build run-scrolling`): a tall page with a wide
//! strip inside it. The wheel scrolls the page, Shift and the wheel (or a
//! touchpad) the strip.
const std = @import("std");
const zer0 = @import("zer0");

const Scrolling = struct {
    pub const Action = enum { none };

    pub fn init(_: *zer0.Graph) !Scrolling {
        return .{};
    }

    pub fn view(_: *Scrolling, v: *zer0.View(Action)) !void {
        var page = try v.scroll(.page, .{ .width = .fill, .height = .fill, .padding = .all(20), .gap = 12 });
        try page.heading(.title, "Scroll down, and the strip sideways", .{ .font_size = 18, .weight = 600 });
        var strip = try page.scrollWith(.strip, .{ .height = .{ .px = 140 }, .gap = 10, .flex_shrink = 0 }, .horizontal);
        for (0..24) |i| try block(&strip, i, .{ .px = 120 }, .{ .px = 110 });
        for (24..60) |i| try block(&page, i, .fill, .{ .px = 72 });
    }

    fn block(parent: *zer0.View(Action), i: usize, width: zer0.ui.props.Length, height: zer0.ui.props.Length) !void {
        const hue = @as(f32, @floatFromInt(i % 24)) / 24;
        var box = try parent.panel(i, .{ .width = width, .height = height, .flex_shrink = 0, .corner_radius = 8, .align_items = .center, .justify_content = .center, .background = .val(zer0.core.color.fromHsv(.{ .h = hue, .s = 0.5, .v = 0.75 }, 1)) });
        var buf: [16]u8 = undefined;
        try box.label(.number, try std.fmt.bufPrint(&buf, "{d}", .{i + 1}), .{ .color = .val(.black), .weight = 600 });
    }

    pub fn onAction(_: *Scrolling, _: Action) !void {}
};

pub const main = zer0.entry(Scrolling, .{ .title = "Scrolling", .app_id = "zer0-scrolling", .width = 560, .height = 560 });
