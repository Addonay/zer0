//! What to show when there is nothing to show.
const std = @import("std");
const z = @import("zer0");
const s = z.style;

pub const App = struct {
    const UI = z.UI(App);

    files: u32 = 0,

    pub fn view(self: *const App, ui: *UI) UI.Node {
        return ui.col(.{
            .style = s.fill().center().gap(3),
            .children = if (self.files == 0) &.{
                ui.emptyState(.{
                    .title = "No files yet",
                    .text = "Files you add show up here.",
                    .icon = .plus,
                    .action = "Add a file",
                    .onAction = add,
                }),
            } else &.{
                ui.text(.{
                    .value = ui.fmt("{d} files", .{self.files}),
                    .style = s.text(.xl),
                }),
                ui.button(.{ .label = "Remove all", .variant = .ghost, .onClick = clear }),
            },
        });
    }

    fn add(self: *App) void {
        self.files = 3;
    }

    fn clear(self: *App) void {
        self.files = 0;
    }
};

pub fn main(init: std.process.Init) !void {
    var app = z.Application.init(init.gpa, .{});
    defer app.deinit();

    var demo: App = .{};
    _ = try app.open(&demo, .{ .title = "Empty state", .width = 480, .height = 300 });
    try app.run();
}
