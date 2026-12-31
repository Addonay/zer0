//! A row that shares out its width, and a column inside it.
const zer0 = @import("zer0");

pub const App = struct {
    pub const Action = enum { none };

    pub fn init(_: *zer0.Graph) !App {
        return .{};
    }

    pub fn view(_: *App, v: *zer0.View(Action)) !void {
        var page = try v.row(.page, .{ .width = .fill, .height = .fill, .padding = .all(16), .gap = 12 });
        try box(&page, .side, 0x3e63dd, .{ .width = .{ .px = 90 } });
        var middle = try page.column(.middle, .{ .flex_grow = 2, .gap = 12 });
        try box(&middle, .top, 0x8e4ec6, .{ .height = .{ .px = 48 } });
        try box(&middle, .rest, 0xd6409f, .{ .flex_grow = 1 });
        try box(&page, .end, 0xf76b15, .{ .flex_grow = 1 });
    }

    pub fn onAction(_: *App, _: Action) !void {}

    fn box(parent: *zer0.View(Action), key: anytype, color: u24, options: zer0.ui.view.ContainerOptions) !void {
        var o = options;
        o.background = .val(.rgbHex(color, 1));
        o.corner_radius = 10;
        _ = try parent.panel(key, o);
    }
};

pub const main = zer0.entry(App, .{ .title = "Layout", .width = 480, .height = 300 });
