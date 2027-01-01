//! Everything the app can do, by name and by key. Ctrl+Shift+P lists it.
const std = @import("std");
const z = @import("zer0");
const s = z.style;

pub const App = struct {
    const UI = z.UI(App);

    count: i32 = 0,

    pub fn view(self: *const App, ui: *UI) UI.Node {
        return ui.col(.{
            .style = s.fill().center().gap(3),
            .children = &.{
                ui.commandPalette(.{ .width = 360, .commands = &.{
                    .{ .name = "Count up", .shortcut = "Ctrl+Up", .onRun = up },
                    .{ .name = "Count down", .shortcut = "Ctrl+Down", .onRun = down },
                    .{ .name = "Start again", .onRun = reset },
                } }),
                ui.number(.{ .value = self.count, .style = s.text(.xl4) }),
                ui.row(.{ .style = s.gap(1).items(.center), .children = &.{
                    ui.keyHint("Ctrl"),
                    ui.keyHint("Shift"),
                    ui.keyHint("P"),
                } }),
            },
        });
    }

    fn up(self: *App) void {
        self.count += 1;
    }

    fn down(self: *App) void {
        self.count -= 1;
    }

    fn reset(self: *App) void {
        self.count = 0;
    }
};

pub fn main(init: std.process.Init) !void {
    var app = z.Application.init(init.gpa, .{});
    defer app.deinit();

    var demo: App = .{};
    _ = try app.open(&demo, .{ .title = "Commands", .width = 480, .height = 300 });
    try app.run();
}
