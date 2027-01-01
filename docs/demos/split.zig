//! Two panes and a divider. Drag it, or focus it and use the arrow keys.
const std = @import("std");
const z = @import("zer0");
const s = z.style;

pub const App = struct {
    const UI = z.UI(App);

    pub fn view(_: *const App, ui: *UI) UI.Node {
        return ui.split(.{
            .initial = 160,
            .min_first = 90,
            .min_second = 140,
            .first = ui.col(.{
                .style = s.fill().p(4).gap(2).bg(.surface),
                .children = &.{
                    ui.text(.{ .value = "Inbox" }),
                    ui.text(.{ .value = "Drafts" }),
                    ui.text(.{ .value = "Sent" }),
                },
            }),
            .second = ui.col(.{
                .style = s.fill().center(),
                .children = &.{
                    ui.text(.{ .value = "Drag the divider", .style = s.fg(.muted) }),
                },
            }),
        });
    }
};

pub fn main(init: std.process.Init) !void {
    var app = z.Application.init(init.gpa, .{});
    defer app.deinit();

    var demo: App = .{};
    _ = try app.open(&demo, .{ .title = "Split", .width = 480, .height = 300 });
    try app.run();
}
