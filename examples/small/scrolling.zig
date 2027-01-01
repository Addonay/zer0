//! Scrolling both ways (`zig build run-scrolling`): a tall page with a wide
//! strip inside it. The wheel scrolls the page, Shift and the wheel (or a
//! touchpad) the strip.
const Scrolling = struct {
    const UI = z.UI(Scrolling);

    pub fn view(_: *const Scrolling, ui: *UI) UI.Node {
        var page = ui.beginScroll(.{ .style = s.fill().p(5).gap(3) });
        page.append(ui.text(.{
            .value = "Scroll down, and the strip sideways",
            .heading = 1,
            .style = s.text(.lg).font(.semibold),
        }));
        var strip = ui.beginScroll(.{
            .style = s.h(35).gap(2.5).rigid(),
            .scrolling = .{ .direction = .horizontal },
        });
        for (0..24) |i| strip.append(block(ui, i, s.wPx(120).hPx(110)));
        page.append(strip.end());
        for (24..60) |i| page.append(block(ui, i, s.wFull().h(18)));
        return page.end();
    }

    fn block(ui: *UI, index: usize, size: z.Style) UI.Node {
        const hue = @as(f32, @floatFromInt(index % 24)) / 24;
        return ui.col(.{
            .style = size.rigid().center().rounded(.md).bg(.hsv(hue, 0.5, 0.75)),
            .children = &.{
                ui.number(.{ .value = index + 1, .style = s.fg(.black).font(.semibold) }),
            },
        });
    }
};
const std = @import("std");
const z = @import("zer0");
const s = z.style;

pub fn main(init: std.process.Init) !void {
    var app = z.Application.init(init.gpa, .{ .app_id = "zer0-scrolling" });
    defer app.deinit();

    var scrolling: Scrolling = .{};
    _ = try app.open(&scrolling, .{ .title = "Scrolling", .width = 560, .height = 560 });
    try app.run();
}
