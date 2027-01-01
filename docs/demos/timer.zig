//! A stopwatch: `every` calls a function until it is cancelled.
const std = @import("std");
const z = @import("zer0");
const s = z.style;

pub const App = struct {
    const UI = z.UI(App);

    window: ?*z.Window = null,
    running: bool = false,
    tenths: u32 = 0,

    pub fn onOpen(self: *App, window: *z.Window) void {
        self.window = window;
    }

    pub fn view(self: *const App, ui: *UI) UI.Node {
        return ui.col(.{
            .style = s.fill().center().gap(3),
            .children = &.{
                ui.text(.{
                    .value = ui.fmt("{d}.{d}", .{ self.tenths / 10, self.tenths % 10 }),
                    .style = s.textPx(48).tabular(),
                }),
                ui.row(.{ .style = s.gap(2), .children = &.{
                    ui.button(.{
                        .label = if (self.running) "Stop" else "Start",
                        .onClick = flip,
                    }),
                    ui.button(.{ .label = "Reset", .variant = .ghost, .onClick = reset }),
                } }),
            },
        });
    }

    fn flip(self: *App) void {
        const app = self.window.?.app;
        self.running = !self.running;
        if (self.running)
            app.every(self, .clock, 100, tick)
        else
            app.cancel(self, .clock);
    }

    fn tick(self: *App) void {
        self.tenths += 1;
    }

    fn reset(self: *App) void {
        self.tenths = 0;
    }
};

pub fn main(init: std.process.Init) !void {
    var app = z.Application.init(init.gpa, .{});
    defer app.deinit();

    var demo: App = .{};
    _ = try app.open(&demo, .{ .title = "Timer", .width = 480, .height = 300 });
    try app.run();
}
