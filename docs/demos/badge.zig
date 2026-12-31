//! Small marks beside other things.
const zer0 = @import("zer0");

pub const App = struct {
    pub const Action = enum { none };

    pub fn init(_: *zer0.Graph) !App {
        return .{};
    }

    pub fn view(_: *App, v: *zer0.View(Action)) !void {
        var page = try v.row(.page, .{ .width = .fill, .height = .fill, .gap = 12, .align_items = .center, .justify_content = .center });
        try page.badge(.draft, "Draft", .{});
        try page.badge(.new, "New", .{ .variant = .accent });
        try page.badge(.live, "Live", .{ .variant = .success });
        try page.badge(.late, "Due today", .{ .variant = .warning });
        try page.badge(.failed, "Failed", .{ .variant = .destructive });
    }

    pub fn onAction(_: *App, _: Action) !void {}
};

pub const main = zer0.entry(App, .{ .title = "Badge", .width = 480, .height = 300 });
