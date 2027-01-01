//! A message that stays until it is dealt with.
const std = @import("std");
const z = @import("zer0");
const s = z.style;

pub const App = struct {
    const UI = z.UI(App);

    offline: bool = true,

    pub fn view(self: *const App, ui: *UI) UI.Node {
        return ui.col(.{
            .style = s.fill().p(5).gap(3),
            .children = &.{if (self.offline) message(ui) else ui.button(.{
                .label = "Go offline",
                .variant = .secondary,
                .onClick = disconnect,
                .style = s.place(.start),
            })},
        });
    }

    fn message(ui: *UI) UI.Node {
        return ui.banner(.{
            .tone = .warning,
            .title = "You are offline",
            .text = "Changes are kept here until you reconnect.",
            .action = "Retry",
            .onAction = reconnect,
            .onDismiss = reconnect,
        });
    }

    fn disconnect(self: *App) void {
        self.offline = true;
    }

    fn reconnect(self: *App) void {
        self.offline = false;
    }
};

pub fn main(init: std.process.Init) !void {
    var app = z.Application.init(init.gpa, .{});
    defer app.deinit();

    var demo: App = .{};
    _ = try app.open(&demo, .{ .title = "Banner", .width = 480, .height = 300 });
    try app.run();
}
