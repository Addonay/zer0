//! A tall page with a wide strip in it, each with its own scrolling.
const std = @import("std");
const z = @import("zer0");
const s = z.style;

pub const App = struct {
    const UI = z.UI(App);

    pub fn view(_: *const App, ui: *UI) UI.Node {
        var strip = ui.nodes();
        for (0..16) |i| strip.append(block(ui, i, s.wPx(110).h(19)));

        var page = ui.beginScroll(.{ .style = s.fill().p(4).gap(2.5) });
        page.append(ui.scroll(.{
            .scrolling = .{ .direction = .horizontal },
            .style = s.h(24).gap(2.5).rigid(),
            .children = strip.all(),
        }));
        for (16..34) |i| page.append(block(ui, i, s.wFull().h(12)));
        return page.end();
    }

    fn block(ui: *UI, i: usize, size: z.Style) UI.Node {
        const hue = @as(f32, @floatFromInt(i)) / 34;
        return ui.box(.{ .style = size.rigid().rounded(.lg).bg(.hsv(hue, 0.55, 0.8)) });
    }
};

pub fn main(init: std.process.Init) !void {
    var app = z.Application.init(init.gpa, .{});
    defer app.deinit();

    var demo: App = .{};
    _ = try app.open(&demo, .{ .title = "Scroll", .width = 480, .height = 300 });
    try app.run();
}
