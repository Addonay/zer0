//! How far, as a bar and as a ring, and a ring for when nobody knows.
const std = @import("std");
const z = @import("zer0");
const s = z.style;

pub const App = struct {
    const UI = z.UI(App);

    done: f32 = 0.6,

    pub fn view(self: *const App, ui: *UI) UI.Node {
        return ui.col(.{
            .style = s.fill().center().gap(6),
            .children = &.{
                ui.row(.{ .style = s.gap(5).items(.center), .children = &.{
                    ui.progressRing(.{ .value = self.done, .size = 56 }),
                    ui.progressRing(.{ .size = 32 }),
                    ui.spinner(.{}),
                } }),
                ui.progress(.{
                    .label = "Copied",
                    .value = self.done,
                    .style = s.wPx(260),
                }),
                ui.slider(.{
                    .label = "Done",
                    .value = self.done,
                    .step = 0.01,
                    .onChange = setDone,
                    .style = s.wPx(260),
                }),
            },
        });
    }

    fn setDone(self: *App, done: f32) void {
        self.done = done;
    }
};

pub fn main(init: std.process.Init) !void {
    var app = z.Application.init(init.gpa, .{});
    defer app.deinit();

    var demo: App = .{};
    _ = try app.open(&demo, .{ .title = "Progress", .width = 480, .height = 300 });
    try app.run();
}
