//! Initials, in a colour that stays with the name.
const zer0 = @import("zer0");

pub const App = struct {
    pub const Action = enum { none };

    pub fn init(_: *zer0.Graph) !App {
        return .{};
    }

    pub fn view(_: *App, v: *zer0.View(Action)) !void {
        var page = try v.row(.page, .{ .width = .fill, .height = .fill, .gap = 12, .align_items = .center, .justify_content = .center });
        for ([_][]const u8{ "Ada Lovelace", "Grace Hopper", "Alan Turing", "Radia Perlman" }, 0..) |name, i| {
            try page.avatar(i, .{ .name = name, .size = 44 });
            try page.tip(name);
        }
    }

    pub fn onAction(_: *App, _: Action) !void {}
};

pub const main = zer0.entry(App, .{ .title = "Avatar", .width = 480, .height = 300 });
