//! A row that shares out its width, and a column inside it.
const std = @import("std");
const z = @import("zer0");
const s = z.style;

pub const App = struct {
    const UI = z.UI(App);

    pub fn view(_: *const App, ui: *UI) UI.Node {
        const block = s.rounded(.lg);
        return ui.row(.{
            .style = s.fill().p(4).gap(3),
            .children = &.{
                ui.box(.{ .style = block.wPx(90).bg(.hex(0x3e63dd)) }),
                ui.col(.{ .style = s.grow().gap(3), .children = &.{
                    ui.box(.{ .style = block.h(12).bg(.hex(0x8e4ec6)) }),
                    ui.box(.{ .style = block.grow().bg(.hex(0xd6409f)) }),
                } }),
                ui.box(.{ .style = block.wPx(120).bg(.hex(0xf76b15)) }),
            },
        });
    }
};

pub fn main(init: std.process.Init) !void {
    var app = z.Application.init(init.gpa, .{});
    defer app.deinit();

    var demo: App = .{};
    _ = try app.open(&demo, .{ .title = "Layout", .width = 480, .height = 300 });
    try app.run();
}
