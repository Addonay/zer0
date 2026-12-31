//! One paragraph, several looks, and a link.
const std = @import("std");
const zer0 = @import("zer0");

pub const App = struct {
    pub const Action = union(enum) { link: []const u8 };

    visits: zer0.Cell(u32),

    pub fn init(graph: *zer0.Graph) !App {
        return .{ .visits = try .create(graph, 0) };
    }

    pub fn view(self: *App, v: *zer0.View(Action)) !void {
        const visits = try v.read(self.visits);
        var buf: [40]u8 = undefined;
        var page = try v.column(.page, .{ .width = .fill, .height = .fill, .gap = 12, .align_items = .center, .justify_content = .center });
        try page.richText(.text, &.{
            .{ .text = "Text can be " },
            .{ .text = "bold", .weight = 700 },
            .{ .text = ", " },
            .{ .text = "slanted", .italic = true },
            .{ .text = ", " },
            .{ .text = "warm", .color = .rgbHex(0xf76b15, 1) },
            .{ .text = " or " },
            .{ .text = "a link", .link = "guide" },
            .{ .text = ", all in one paragraph that wraps." },
        }, .{ .font_size = 20, .max_width = .{ .px = 340 }, .width = .{ .px = 340 }, .link = .to(.link) });
        try page.label(.visits, try std.fmt.bufPrint(&buf, "Followed {d} times", .{visits}), .{ .color = .theme(.muted) });
    }

    pub fn onAction(self: *App, _: Action) !void {
        try self.visits.set(try self.visits.get() + 1);
    }
};

pub const main = zer0.entry(App, .{ .title = "Rich text", .width = 480, .height = 300 });
