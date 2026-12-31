//! Buttons with a mark instead of words, each with a tooltip.
const zer0 = @import("zer0");

pub const App = struct {
    pub const Action = enum { press };

    pub fn init(_: *zer0.Graph) !App {
        return .{};
    }

    pub fn view(_: *App, v: *zer0.View(Action)) !void {
        var page = try v.row(.page, .{ .width = .fill, .height = .fill, .gap = 12, .align_items = .center, .justify_content = .center });
        const marks = [_]struct { zer0.ui.widget.Glyph, []const u8 }{
            .{ .plus, "Add" }, .{ .search, "Search" }, .{ .copy, "Copy" }, .{ .refresh, "Refresh" }, .{ .close, "Close" },
        };
        for (marks, 0..) |mark, i| {
            try page.iconButton(i, .{ .glyph = mark[0], .accessible_name = mark[1], .variant = .quiet, .size = 40, .activate = .press });
            try page.tip(mark[1]);
        }
    }

    pub fn onAction(_: *App, _: Action) !void {}
};

pub const main = zer0.entry(App, .{ .title = "Icon button", .width = 480, .height = 300 });
