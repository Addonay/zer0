//! The same card under both themes, and one colour of its own.
const zer0 = @import("zer0");

pub const App = struct {
    pub const Action = enum { none };

    pub fn init(_: *zer0.Graph) !App {
        return .{};
    }

    pub fn view(_: *App, v: *zer0.View(Action)) !void {
        var page = try v.row(.page, .{ .width = .fill, .height = .fill });
        try half(&page, .dark, zer0.dark_theme);
        try half(&page, .light, zer0.light_theme);
    }

    pub fn onAction(_: *App, _: Action) !void {}

    fn half(parent: *zer0.View(Action), key: anytype, theme: zer0.ui.ids.ThemeId) !void {
        var side = try parent.column(key, .{ .flex_grow = 1, .flex_basis = .{ .px = 0 } });
        var themed = try side.theme(.themed, theme);
        var back = try themed.column(.back, .{ .width = .fill, .height = .fill, .background = .theme(.background), .align_items = .center, .justify_content = .center });
        var card = try back.column(.card, .{ .padding = .all(18), .gap = 10, .corner_radius = 14, .border_width = 1, .border_color = .theme(.border), .background = .theme(.surface) });
        try card.label(.title, "Theme colours", .{ .weight = 600 });
        try card.label(.note, "Named, not fixed", .{ .color = .theme(.muted) });
        try card.button(.brand, .{ .label = "Mine", .style = .{ .background = .val(.rgbHex(0xd6409f, 1)), .foreground = .val(.white) } });
    }
};

pub const main = zer0.entry(App, .{ .title = "Theme", .width = 480, .height = 300 });
