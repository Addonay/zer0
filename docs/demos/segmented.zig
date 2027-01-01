//! One of a few, side by side.
const std = @import("std");
const z = @import("zer0");
const s = z.style;

pub const App = struct {
    const UI = z.UI(App);

    range: usize = 1,

    pub fn view(self: *const App, ui: *UI) UI.Node {
        return ui.col(.{ .style = s.fill().center(), .children = &.{
            ui.segmented(.{
                .label = "Range",
                .options = &.{ "Day", "Week", "Month", "Year" },
                .selected = self.range,
                .onChange = choose,
            }),
        } });
    }

    fn choose(self: *App, range: usize) void {
        self.range = range;
    }
};

pub fn main(init: std.process.Init) !void {
    var app = z.Application.init(init.gpa, .{});
    defer app.deinit();

    var demo: App = .{};
    _ = try app.open(&demo, .{ .title = "Segmented", .width = 480, .height = 300 });
    try app.run();
}
