//! Toasts come from the window, not from the view.
const std = @import("std");
const z = @import("zer0");
const s = z.style;

pub const App = struct {
    const UI = z.UI(App);

    window: ?*z.Window = null,

    pub fn onOpen(self: *App, window: *z.Window) void {
        self.window = window;
    }

    pub fn view(_: *const App, ui: *UI) UI.Node {
        return ui.row(.{
            .style = s.fill().p(7).gap(2).justify(.center).items(.start),
            .children = &.{
                ui.button(.{ .label = "Save", .onClick = save }),
                ui.button(.{ .label = "Delete", .variant = .secondary, .onClick = delete }),
            },
        });
    }

    fn save(self: *App) void {
        self.window.?.toastWith(self, .{
            .title = "Saved",
            .text = "Your changes are safe.",
            .tone = .success,
            .duration_ms = 3000,
        });
    }

    fn delete(self: *App) void {
        self.window.?.toastWith(self, .{
            .title = "File deleted",
            .action = "Undo",
            .onAction = undo,
        });
    }

    fn undo(self: *App) void {
        self.window.?.toast("It is back");
    }
};

pub fn main(init: std.process.Init) !void {
    var app = z.Application.init(init.gpa, .{});
    defer app.deinit();

    var demo: App = .{};
    _ = try app.open(&demo, .{ .title = "Toast", .width = 480, .height = 300 });
    try app.run();
}
