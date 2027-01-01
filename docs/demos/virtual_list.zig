//! A hundred thousand rows. Only those in sight exist.
const std = @import("std");
const z = @import("zer0");
const s = z.style;

pub const App = struct {
    const UI = z.UI(App);
    pub const Key = enum { rows };
    const count = 100_000;

    window: ?*z.Window = null,

    pub fn onOpen(self: *App, window: *z.Window) void {
        self.window = window;
    }

    pub fn view(_: *const App, ui: *UI) UI.Node {
        return ui.col(.{
            .style = s.fill(),
            .children = &.{
                ui.row(.{ .style = s.p(2.5).gap(2).bg(.surface), .children = &.{
                    jump(ui, "First", 0),
                    jump(ui, "Row 50,000", 49_999),
                    jump(ui, "Last", count - 1),
                } }),
                ui.list(.{
                    .key = .rows,
                    .label = "Rows",
                    .count = count,
                    .row_height = 34,
                    .row = row,
                    .style = s.grow(),
                }),
            },
        });
    }

    fn jump(ui: *UI, label: []const u8, index: usize) UI.Node {
        return ui.button(.{
            .label = label,
            .variant = .secondary,
            .onClick = ui.bind(goTo, index),
        });
    }

    fn row(_: *const App, ui: *UI, index: usize) UI.Node {
        const hue = @as(f32, @floatFromInt(index % 360)) / 360;
        return ui.row(.{ .style = s.hFull().px(3.5).gap(3).items(.center), .children = &.{
            ui.box(.{ .style = s.size(2.5).rounded(.full).bg(.hsv(hue, 0.6, 0.9)) }),
            ui.text(.{ .value = ui.fmt("Row {d}", .{index + 1}) }),
        } });
    }

    fn goTo(self: *App, index: usize) void {
        self.window.?.scrollToRow(.rows, index, .center);
    }
};

pub fn main(init: std.process.Init) !void {
    var app = z.Application.init(init.gpa, .{});
    defer app.deinit();

    var demo: App = .{};
    _ = try app.open(&demo, .{ .title = "Virtual list", .width = 480, .height = 300 });
    try app.run();
}
