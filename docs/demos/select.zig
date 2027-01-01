//! One of a list that opens.
const std = @import("std");
const z = @import("zer0");
const s = z.style;

pub const App = struct {
    const UI = z.UI(App);

    size: ?usize = null,

    pub fn view(self: *const App, ui: *UI) UI.Node {
        return ui.col(.{ .style = s.fill().items(.center).p(7), .children = &.{
            ui.select(.{
                .label = "Size",
                .options = &.{ "Small", "Medium", "Large", "Extra large" },
                .selected = self.size,
                .placeholder = "Pick a size",
                .onChange = choose,
            }),
        } });
    }

    fn choose(self: *App, size: usize) void {
        self.size = size;
    }
};

pub fn main(init: std.process.Init) !void {
    var app = z.Application.init(init.gpa, .{});
    defer app.deinit();

    var demo: App = .{};
    _ = try app.open(&demo, .{ .title = "Select", .width = 480, .height = 300 });
    try app.run();
}
