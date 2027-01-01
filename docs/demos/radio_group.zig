//! One tab stop for the group; the arrow keys choose.
const std = @import("std");
const z = @import("zer0");
const s = z.style;

pub const App = struct {
    const UI = z.UI(App);

    plan: usize = 0,

    pub fn view(self: *const App, ui: *UI) UI.Node {
        return ui.col(.{ .style = s.fill().center(), .children = &.{
            ui.radioGroup(.{
                .label = "Back up",
                .options = &.{ "Every day", "Every week", "Never" },
                .selected = self.plan,
                .onChange = choose,
            }),
        } });
    }

    fn choose(self: *App, plan: usize) void {
        self.plan = plan;
    }
};

pub fn main(init: std.process.Init) !void {
    var app = z.Application.init(init.gpa, .{});
    defer app.deinit();

    var demo: App = .{};
    _ = try app.open(&demo, .{ .title = "Radio group", .width = 480, .height = 300 });
    try app.run();
}
