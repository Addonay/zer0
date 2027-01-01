//! Twelve pages, with gaps where they do not fit.
const std = @import("std");
const z = @import("zer0");
const s = z.style;

pub const App = struct {
    const UI = z.UI(App);

    page: usize = 4,

    pub fn view(self: *const App, ui: *UI) UI.Node {
        return ui.col(.{ .style = s.fill().center(), .children = &.{
            ui.pagination(.{ .page = self.page, .count = 12, .onChange = goTo }),
        } });
    }

    fn goTo(self: *App, page: usize) void {
        self.page = page;
    }
};

pub fn main(init: std.process.Init) !void {
    var app = z.Application.init(init.gpa, .{});
    defer app.deinit();

    var demo: App = .{};
    _ = try app.open(&demo, .{ .title = "Pagination", .width = 480, .height = 300 });
    try app.run();
}
