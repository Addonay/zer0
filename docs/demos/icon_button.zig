//! Buttons with a mark instead of words, each with a tooltip.
const std = @import("std");
const z = @import("zer0");
const s = z.style;

pub const App = struct {
    const UI = z.UI(App);

    pub fn view(_: *const App, ui: *UI) UI.Node {
        return ui.row(.{
            .style = s.fill().center().gap(3),
            .children = &.{
                ui.iconButton(.{ .icon = .plus, .label = "Add" }),
                ui.iconButton(.{ .icon = .search, .label = "Search" }),
                ui.iconButton(.{ .icon = .copy, .label = "Copy" }),
                ui.iconButton(.{ .icon = .refresh, .label = "Refresh" }),
                ui.iconButton(.{ .icon = .close, .label = "Close" }),
            },
        });
    }
};

pub fn main(init: std.process.Init) !void {
    var app = z.Application.init(init.gpa, .{});
    defer app.deinit();

    var demo: App = .{};
    _ = try app.open(&demo, .{ .title = "Icon button", .width = 480, .height = 300 });
    try app.run();
}
