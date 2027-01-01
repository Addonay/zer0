//! The same card under both themes, and one colour of its own.
const std = @import("std");
const z = @import("zer0");
const s = z.style;

pub const App = struct {
    const UI = z.UI(App);

    pub fn view(_: *const App, ui: *UI) UI.Node {
        return ui.row(.{ .style = s.fill(), .children = &.{
            ui.theme(.{ .theme = &z.dark, .content = half(ui) }),
            ui.theme(.{ .theme = &z.light, .content = half(ui) }),
        } });
    }

    fn half(ui: *UI) UI.Node {
        return ui.col(.{
            .style = s.grow().hFull().center().bg(.background),
            .children = &.{ui.col(.{
                .style = s.p(4.5).gap(2.5).rounded(.xl).border(.border).bg(.surface),
                .children = &.{
                    ui.text(.{ .value = "Theme colours", .style = s.font(.semibold) }),
                    ui.text(.{ .value = "Named, not fixed", .style = s.fg(.muted) }),
                    ui.button(.{
                        .label = "Mine",
                        .style = s.bg(.hex(0xd6409f)).fg(.white),
                    }),
                },
            })},
        });
    }
};

pub fn main(init: std.process.Init) !void {
    var app = z.Application.init(init.gpa, .{});
    defer app.deinit();

    var demo: App = .{};
    _ = try app.open(&demo, .{ .title = "Theme", .width = 480, .height = 300 });
    try app.run();
}
