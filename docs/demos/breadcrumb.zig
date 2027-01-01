//! Where you are, and the way back up.
const std = @import("std");
const z = @import("zer0");
const s = z.style;

pub const App = struct {
    const UI = z.UI(App);
    const path = [_][]const u8{ "Home", "Projects", "zer0", "Docs" };

    depth: usize = path.len,

    pub fn view(self: *const App, ui: *UI) UI.Node {
        return ui.col(.{
            .style = s.fill().center().gap(3),
            .children = &.{
                ui.breadcrumb(.{ .items = path[0..self.depth], .onChange = goTo }),
                ui.button(.{
                    .label = "Back to Docs",
                    .variant = .ghost,
                    .enabled = self.depth < path.len,
                    .onClick = reset,
                }),
            },
        });
    }

    fn goTo(self: *App, index: usize) void {
        self.depth = index + 1;
    }

    fn reset(self: *App) void {
        self.depth = path.len;
    }
};

pub fn main(init: std.process.Init) !void {
    var app = z.Application.init(init.gpa, .{});
    defer app.deinit();

    var demo: App = .{};
    _ = try app.open(&demo, .{ .title = "Breadcrumb", .width = 480, .height = 300 });
    try app.run();
}
