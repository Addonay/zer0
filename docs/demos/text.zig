//! Sizes and weights, and wrapping with an end.
const std = @import("std");
const z = @import("zer0");
const s = z.style;

pub const App = struct {
    const UI = z.UI(App);
    const long = "Judge my vow. This paragraph wraps at the words, takes two lines " ++
        "at most, and ends in dots when there is more to say than there is room " ++
        "to say it in, as there is here.";

    pub fn view(_: *const App, ui: *UI) UI.Node {
        return ui.col(.{
            .style = s.fill().p(6).gap(2.5),
            .children = &.{
                ui.text(.{
                    .value = "Sphinx of black quartz",
                    .heading = 1,
                    .style = s.text(.xl3).font(.semibold).tracking(-0.02),
                }),
                ui.text(.{ .value = long, .style = s.lines(2) }),
                ui.text(.{
                    .value = "Quieter, and you can select it",
                    .selectable = true,
                    .style = s.fg(.muted),
                }),
                ui.text(.{ .value = "const answer = 42;", .style = s.face(.mono) }),
            },
        });
    }
};

pub fn main(init: std.process.Init) !void {
    var app = z.Application.init(init.gpa, .{});
    defer app.deinit();

    var demo: App = .{};
    _ = try app.open(&demo, .{ .title = "Text", .width = 480, .height = 300 });
    try app.run();
}
