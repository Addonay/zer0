//! Two panes and a divider. Drag it, or focus it and use the arrow keys.
const zer0 = @import("zer0");

pub const App = struct {
    pub const Action = enum { none };

    pub fn init(_: *zer0.Graph) !App {
        return .{};
    }

    pub fn view(_: *App, v: *zer0.View(Action)) !void {
        var panes = try v.split(.panes, .{ .initial = 160, .min_first = 90, .min_second = 140 });
        var side = try panes.first.column(.side, .{ .width = .fill, .height = .fill, .padding = .all(16), .gap = 8, .background = .theme(.surface) });
        for ([_][]const u8{ "Inbox", "Drafts", "Sent" }, 0..) |name, i| try side.label(i, name, .{});
        var main_pane = try panes.second.column(.main, .{ .width = .fill, .height = .fill, .align_items = .center, .justify_content = .center });
        try main_pane.label(.hint, "Drag the divider", .{ .color = .theme(.muted) });
    }

    pub fn onAction(_: *App, _: Action) !void {}
};

pub const main = zer0.entry(App, .{ .title = "Split", .width = 480, .height = 300 });
