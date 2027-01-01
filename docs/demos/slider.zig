//! A slider, and a number that follows it.
const std = @import("std");
const z = @import("zer0");
const s = z.style;

pub const App = struct {
    const UI = z.UI(App);

    volume: f32 = 40,

    pub fn view(self: *const App, ui: *UI) UI.Node {
        return ui.col(.{
            .style = s.fill().center().gap(3),
            .children = &.{
                ui.text(.{
                    .value = ui.fmt("{d:.0}%", .{self.volume}),
                    .style = s.text(.xl4),
                }),
                ui.slider(.{
                    .label = "Volume",
                    .value = self.volume,
                    .max = 100,
                    .step = 1,
                    .onChange = setVolume,
                    .style = s.wPx(260),
                }),
            },
        });
    }

    fn setVolume(self: *App, volume: f32) void {
        self.volume = volume;
    }
};

pub fn main(init: std.process.Init) !void {
    var app = z.Application.init(init.gpa, .{});
    defer app.deinit();

    var demo: App = .{};
    _ = try app.open(&demo, .{ .title = "Slider", .width = 480, .height = 300 });
    try app.run();
}
