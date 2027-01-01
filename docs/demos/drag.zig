//! Throw the card. It lands on the nearest of three stops, with the speed
//! you gave it.
const std = @import("std");
const z = @import("zer0");
const s = z.style;

pub const App = struct {
    const UI = z.UI(App);

    pub fn view(_: *const App, ui: *UI) UI.Node {
        return ui.col(.{ .style = s.fill().center(), .children = &.{
            ui.row(.{
                .style = s.wPx(380).p(2).rounded(.xl3).bg(.surface),
                .children = &.{card(ui)},
            }),
        } });
    }

    fn card(ui: *UI) UI.Node {
        return ui.button(.{
            .label = "Throw me",
            .variant = .bare,
            .style = s.wPx(120).hPx(90).center().roundedPx(18)
                .bg(.hex(0x3e63dd)).fg(.white).font(.semibold).cursor(.grab),
            .motion = .{ .drag = .{
                .axis = .x,
                .min = 0,
                .max = 244,
                .stops = &.{ 0, 122, 244 },
                .curve = .bouncy,
            } },
        });
    }
};

pub fn main(init: std.process.Init) !void {
    var app = z.Application.init(init.gpa, .{});
    defer app.deinit();

    var demo: App = .{};
    _ = try app.open(&demo, .{ .title = "Drag", .width = 480, .height = 300 });
    try app.run();
}
