//! Words that explain a control, on hover and on keyboard focus.
const std = @import("std");
const z = @import("zer0");
const s = z.style;

pub const App = struct {
    const UI = z.UI(App);

    pub fn view(_: *const App, ui: *UI) UI.Node {
        return ui.row(.{
            .style = s.fill().center().gap(3),
            .children = &.{
                ui.button(.{
                    .label = "Publish",
                    .tip = "Everyone with the link will see it",
                }),
                ui.tip("Drafts are kept for 30 days", ui.badge(.{ .label = "Draft" })),
            },
        });
    }
};

pub fn main(init: std.process.Init) !void {
    var app = z.Application.init(init.gpa, .{});
    defer app.deinit();

    var demo: App = .{};
    _ = try app.open(&demo, .{ .title = "Tooltip", .width = 480, .height = 300 });
    try app.run();
}
