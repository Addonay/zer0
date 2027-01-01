//! A panel that slides in from an edge of the window.
const std = @import("std");
const z = @import("zer0");
const s = z.style;

pub const App = struct {
    const UI = z.UI(App);

    open: bool = false,
    sound: bool = true,

    pub fn view(self: *const App, ui: *UI) UI.Node {
        return ui.col(.{
            .style = s.fill().center(),
            .children = &.{
                ui.button(.{ .label = "Settings", .variant = .secondary, .onClick = show }),
                if (self.open) self.settings(ui) else .empty,
            },
        });
    }

    fn settings(self: *const App, ui: *UI) UI.Node {
        return ui.sheet(.{
            .label = "Settings",
            .size = 240,
            .onDismiss = close,
            .children = &.{
                ui.text(.{
                    .value = "Settings",
                    .heading = 2,
                    .style = s.text(.lg).font(.semibold),
                }),
                ui.toggle(.{ .label = "Sounds", .on = self.sound, .onClick = flipSound }),
                ui.button(.{ .label = "Done", .onClick = close }),
            },
        });
    }

    fn show(self: *App) void {
        self.open = true;
    }

    fn close(self: *App) void {
        self.open = false;
    }

    fn flipSound(self: *App) void {
        self.sound = !self.sound;
    }
};

pub fn main(init: std.process.Init) !void {
    var app = z.Application.init(init.gpa, .{});
    defer app.deinit();

    var demo: App = .{};
    _ = try app.open(&demo, .{ .title = "Sheet", .width = 480, .height = 300 });
    try app.run();
}
