//! The steps of something, and which are behind you.
const std = @import("std");
const z = @import("zer0");
const s = z.style;

pub const App = struct {
    const UI = z.UI(App);
    const steps = [_][]const u8{ "Cart", "Address", "Payment" };

    step: usize = 1,

    pub fn view(self: *const App, ui: *UI) UI.Node {
        const last = self.step == steps.len - 1;
        return ui.col(.{
            .style = s.fill().center().gap(6),
            .children = &.{
                ui.steps(.{ .steps = &steps, .current = self.step, .onChange = goTo }),
                ui.button(.{
                    .label = if (last) "Start again" else "Continue",
                    .onClick = next,
                }),
            },
        });
    }

    fn goTo(self: *App, step: usize) void {
        self.step = step;
    }

    fn next(self: *App) void {
        self.step = (self.step + 1) % steps.len;
    }
};

pub fn main(init: std.process.Init) !void {
    var app = z.Application.init(init.gpa, .{});
    defer app.deinit();

    var demo: App = .{};
    _ = try app.open(&demo, .{ .title = "Stepper", .width = 480, .height = 300 });
    try app.run();
}
