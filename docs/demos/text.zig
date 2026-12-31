//! The roles a label can have, and wrapping with an end.
const zer0 = @import("zer0");

pub const App = struct {
    pub const Action = enum { none };

    pub fn init(_: *zer0.Graph) !App {
        return .{};
    }

    pub fn view(_: *App, v: *zer0.View(Action)) !void {
        var page = try v.column(.page, .{ .width = .fill, .height = .fill, .padding = .all(24), .gap = 10 });
        try page.heading(.title, "Sphinx of black quartz", .{ .font_size = 28, .weight = 650, .letter_spacing = -0.02 });
        try page.label(.body, "Judge my vow. This paragraph wraps at the words, takes two lines at most, and ends in dots when there is more to say than there is room to say it in, as there is here.", .{ .wrap = .word, .max_lines = 2, .overflow = .ellipsis });
        try page.label(.muted, "Quieter, and you can select it", .{ .color = .theme(.muted), .selectable = true });
        try page.label(.mono, "const answer = 42;", .{ .role = .mono });
    }

    pub fn onAction(_: *App, _: Action) !void {}
};

pub const main = zer0.entry(App, .{ .title = "Text", .width = 480, .height = 300 });
