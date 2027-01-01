//! Every look a button has, one that is off and one that is busy.
const std = @import("std");
const z = @import("zer0");
const s = z.style;

pub const App = struct {
    const UI = z.UI(App);

    presses: u32 = 0,

    pub fn view(self: *const App, ui: *UI) UI.Node {
        return ui.col(.{
            .style = s.fill().center().gap(3),
            .children = &.{
                looks(ui),
                ui.row(.{ .style = s.gap(2), .children = &.{
                    ui.button(.{ .label = "Disabled", .enabled = false }),
                    ui.button(.{ .label = "Saving", .busy = true }),
                } }),
                ui.text(.{
                    .value = ui.fmt("Pressed {d} times", .{self.presses}),
                    .style = s.fg(.muted),
                }),
            },
        });
    }

    fn looks(ui: *UI) UI.Node {
        return ui.row(.{ .style = s.gap(2).wrap().justify(.center), .children = &.{
            ui.button(.{ .label = "Primary", .onClick = press }),
            ui.button(.{ .label = "Secondary", .variant = .secondary, .onClick = press }),
            ui.button(.{ .label = "Ghost", .variant = .ghost, .onClick = press }),
            ui.button(.{ .label = "Outline", .variant = .outline, .onClick = press }),
            ui.button(.{ .label = "Delete", .variant = .destructive, .onClick = press }),
        } });
    }

    fn press(self: *App) void {
        self.presses += 1;
    }
};

pub fn main(init: std.process.Init) !void {
    var app = z.Application.init(init.gpa, .{});
    defer app.deinit();

    var demo: App = .{};
    _ = try app.open(&demo, .{ .title = "Button", .width = 480, .height = 300 });
    try app.run();
}
