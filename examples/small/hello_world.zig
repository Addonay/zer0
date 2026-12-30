//! The smallest window: centred text and a row of coloured squares
//! (`zig build run-hello-world`).
const zer0 = @import("zer0");

const Hello = struct {
    pub const Action = enum { none };

    pub fn init(_: *zer0.Graph) !Hello {
        return .{};
    }

    pub fn view(_: *Hello, v: *zer0.View(Action)) !void {
        var page = try v.column(.page, .{ .width = .fill, .height = .fill, .align_items = .center, .justify_content = .center, .gap = 14 });
        try page.heading(.greeting, "Hello, World!", .{ .font_size = 24, .weight = 600 });
        var squares = try page.row(.squares, .{ .gap = 8 });
        for ([_]u24{ 0xe5484d, 0x46a758, 0x3e63dd, 0xffd60a, 0x000000, 0xffffff }, 0..) |rgb, i| {
            _ = try squares.panel(i, .{ .width = .{ .px = 32 }, .height = .{ .px = 32 }, .corner_radius = 6, .background = .val(.rgbHex(rgb, 1)), .border_width = 1, .border_color = .theme(.border) });
        }
    }

    pub fn onAction(_: *Hello, _: Action) !void {}
};

pub const main = zer0.entry(Hello, .{ .title = "Hello, World!", .app_id = "zer0-hello-world", .width = 500, .height = 300 });
