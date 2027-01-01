//! A panel that hangs from the button it opens from.
const std = @import("std");
const z = @import("zer0");
const s = z.style;

pub const App = struct {
    const UI = z.UI(App);

    unread: bool = true,
    starred: bool = false,

    pub fn view(self: *const App, ui: *UI) UI.Node {
        return ui.col(.{ .style = s.fill().items(.center).p(7), .children = &.{
            ui.popover(.{
                .label = "Filters",
                .alignment = .center,
                .trigger = ui.button(.{ .label = "Filters", .variant = .secondary }),
                .content = self.filters(ui),
            }),
        } });
    }

    fn filters(self: *const App, ui: *UI) UI.Node {
        return ui.col(.{ .style = s.gap(2.5), .children = &.{
            ui.text(.{ .value = "Show only", .style = s.font(.semibold) }),
            ui.checkbox(.{
                .label = "Unread",
                .on = self.unread,
                .onClick = flipUnread,
            }),
            ui.checkbox(.{
                .label = "Starred",
                .on = self.starred,
                .onClick = flipStarred,
            }),
        } });
    }

    fn flipUnread(self: *App) void {
        self.unread = !self.unread;
    }

    fn flipStarred(self: *App) void {
        self.starred = !self.starred;
    }
};

pub fn main(init: std.process.Init) !void {
    var app = z.Application.init(init.gpa, .{});
    defer app.deinit();

    var demo: App = .{};
    _ = try app.open(&demo, .{ .title = "Popover", .width = 480, .height = 300 });
    try app.run();
}
