//! A tall page with a wide strip in it, each with its own scrolling.
const zer0 = @import("zer0");

pub const App = struct {
    pub const Action = enum { none };

    pub fn init(_: *zer0.Graph) !App {
        return .{};
    }

    pub fn view(_: *App, v: *zer0.View(Action)) !void {
        var page = try v.scroll(.page, .{ .width = .fill, .height = .fill, .padding = .all(16), .gap = 10 });
        var strip = try page.scrollWith(.strip, .{ .height = .{ .px = 96 }, .gap = 10, .flex_shrink = 0 }, .horizontal);
        for (0..16) |i| try block(&strip, i, .{ .px = 110 }, .{ .px = 76 });
        for (16..34) |i| try block(&page, i, .fill, .{ .px = 48 });
    }

    pub fn onAction(_: *App, _: Action) !void {}

    fn block(parent: *zer0.View(Action), i: usize, width: zer0.ui.props.Length, height: zer0.ui.props.Length) !void {
        const hue = @as(f32, @floatFromInt(i)) / 34;
        _ = try parent.panel(i, .{ .width = width, .height = height, .flex_shrink = 0, .corner_radius = 10, .background = .val(zer0.core.color.fromHsv(.{ .h = hue, .s = 0.55, .v = 0.8 }, 1)) });
    }
};

pub const main = zer0.entry(App, .{ .title = "Scroll", .width = 480, .height = 300 });
