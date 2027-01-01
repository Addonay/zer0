//! Boxes say how they come and go. The wave is each one's delay.
const std = @import("std");
const z = @import("zer0");
const s = z.style;

pub const App = struct {
    const UI = z.UI(App);

    shown: bool = true,

    pub fn view(self: *const App, ui: *UI) UI.Node {
        var row = ui.beginRow(.{ .style = s.hPx(90).gap(2.5).items(.center) });
        if (self.shown) for (0..6) |i| row.append(square(ui, i));
        return ui.col(.{
            .style = s.fill().center().gap(3),
            .children = &.{
                row.end(),
                ui.button(.{
                    .label = if (self.shown) "Leave" else "Enter",
                    .onClick = flip,
                }),
            },
        });
    }

    fn square(ui: *UI, i: usize) UI.Node {
        const hue = 0.55 + @as(f32, @floatFromInt(i)) * 0.07;
        const enter: z.Enter = .{ .y = 40, .scale = 0.6, .duration_ms = 420 };
        return ui.box(.{
            .style = s.size(12).rounded(.xl).bg(.hsv(hue, 0.6, 0.95)),
            .motion = .{
                .enter = enter.staggered(i, 6, .{ .step_ms = 60 }),
                .exit = .{ .y = -30, .duration_ms = 200 },
            },
        });
    }

    fn flip(self: *App) void {
        self.shown = !self.shown;
    }
};

pub fn main(init: std.process.Init) !void {
    var app = z.Application.init(init.gpa, .{});
    defer app.deinit();

    var demo: App = .{};
    _ = try app.open(&demo, .{ .title = "Enter and exit", .width = 480, .height = 300 });
    try app.run();
}
