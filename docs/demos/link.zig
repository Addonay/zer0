//! A link in the text's own size, and keys as they look on a keyboard.
const zer0 = @import("zer0");

pub const App = struct {
    pub const Action = enum { follow };

    pub fn init(_: *zer0.Graph) !App {
        return .{};
    }

    pub fn view(_: *App, v: *zer0.View(Action)) !void {
        var page = try v.column(.page, .{ .width = .fill, .height = .fill, .gap = 12, .align_items = .center, .justify_content = .center });
        var line = try page.row(.line, .{});
        try line.link(.guide, "Read the guide", .{ .activate = .follow });
        var keys = try page.row(.keys, .{ .gap = 4, .align_items = .center });
        try keys.keyHint(.ctrl, "Ctrl");
        try keys.keyHint(.k, "K");
        try keys.label(.what, "opens the search", .{ .color = .theme(.muted), .margin = .{ .left = 6 } });
    }

    pub fn onAction(_: *App, _: Action) !void {}
};

pub const main = zer0.entry(App, .{ .title = "Link", .width = 480, .height = 300 });
