//! A counter: two buttons, and a third that works once there is something to
//! reset.
const std = @import("std");
const z = @import("zer0");
const s = z.style;

pub const App = struct {
    const UI = z.UI(App);

    count: i64 = 0,

    pub fn view(self: *const App, ui: *UI) UI.Node {
        return ui.col(.{
            .style = s.fill().center().gap(4),
            .children = &.{
                ui.number(.{ .value = self.count, .style = s.textPx(48) }),
                ui.row(.{ .style = s.gap(2), .children = &.{
                    ui.button(.{
                        .label = "−",
                        .variant = .secondary,
                        .onClick = decrement,
                    }),
                    ui.button(.{ .label = "+", .onClick = increment }),
                    ui.button(.{
                        .label = "Reset",
                        .variant = .ghost,
                        .enabled = self.count != 0,
                        .onClick = reset,
                    }),
                } }),
            },
        });
    }

    fn decrement(self: *App) void {
        self.count -= 1;
    }

    fn increment(self: *App) void {
        self.count += 1;
    }

    fn reset(self: *App) void {
        self.count = 0;
    }
};

pub fn main(init: std.process.Init) !void {
    var app = z.Application.init(init.gpa, .{});
    defer app.deinit();

    var demo: App = .{};
    _ = try app.open(&demo, .{ .title = "Counter", .width = 360, .height = 240 });
    try app.run();
}
