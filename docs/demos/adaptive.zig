//! A layout chosen by the room it gets, not by the size of the window.
const std = @import("std");
const z = @import("zer0");
const s = z.style;

pub const App = struct {
    const UI = z.UI(App);

    width: f32 = 400,

    pub fn view(self: *const App, ui: *UI) UI.Node {
        return ui.col(.{
            .style = s.fill().p(5).gap(4).items(.start),
            .children = &.{
                ui.slider(.{
                    .label = "Width",
                    .value = self.width,
                    .min = 160,
                    .max = 440,
                    .step = 1,
                    .onChange = resize,
                    .style = s.wPx(220),
                }),
                ui.adaptive(.{
                    .breakpoints = &.{300},
                    .content = person,
                    .style = s.wPx(self.width),
                }),
            },
        });
    }

    /// `fits` is 0 below the first breakpoint, 1 from there on.
    fn person(_: *const App, ui: *UI, fits: usize) UI.Node {
        const look = s.wFull().p(4).gap(3).items(.center).rounded(.xl).bg(.surface);
        const parts = [_]UI.Node{
            ui.avatar(.{ .name = "Grace Hopper", .size = 44 }),
            ui.text(.{ .value = "Grace Hopper", .style = s.font(.semibold) }),
            if (fits > 0) ui.spacer() else .empty,
            ui.button(.{ .label = "Follow" }),
        };
        if (fits == 0) return ui.col(.{ .style = look, .children = &parts });
        return ui.row(.{ .style = look, .children = &parts });
    }

    fn resize(self: *App, width: f32) void {
        self.width = width;
    }
};

pub fn main(init: std.process.Init) !void {
    var app = z.Application.init(init.gpa, .{});
    defer app.deinit();

    var demo: App = .{};
    _ = try app.open(&demo, .{ .title = "Adaptive", .width = 480, .height = 300 });
    try app.run();
}
