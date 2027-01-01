//! Small marks beside other things.
const std = @import("std");
const z = @import("zer0");
const s = z.style;

pub const App = struct {
    const UI = z.UI(App);

    pub fn view(_: *const App, ui: *UI) UI.Node {
        return ui.row(.{
            .style = s.fill().center().gap(3),
            .children = &.{
                ui.badge(.{ .label = "Draft" }),
                ui.badge(.{ .label = "New", .tone = .primary }),
                ui.badge(.{ .label = "Live", .tone = .success }),
                ui.badge(.{ .label = "Due today", .tone = .warning }),
                ui.badge(.{ .label = "Failed", .tone = .danger }),
            },
        });
    }
};

pub fn main(init: std.process.Init) !void {
    var app = z.Application.init(init.gpa, .{});
    defer app.deinit();

    var demo: App = .{};
    _ = try app.open(&demo, .{ .title = "Badge", .width = 480, .height = 300 });
    try app.run();
}
