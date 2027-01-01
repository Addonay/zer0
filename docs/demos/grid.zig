//! As many columns as fit. Drag the slider to make less room.
const std = @import("std");
const z = @import("zer0");
const s = z.style;

pub const App = struct {
    const UI = z.UI(App);

    width: f32 = 420,

    pub fn view(self: *const App, ui: *UI) UI.Node {
        return ui.col(.{
            .style = s.fill().p(5).gap(4).items(.start),
            .children = &.{
                ui.slider(.{
                    .label = "Width",
                    .value = self.width,
                    .min = 120,
                    .max = 440,
                    .step = 1,
                    .onChange = resize,
                    .style = s.wPx(220),
                }),
                self.cards(ui),
            },
        });
    }

    fn cards(self: *const App, ui: *UI) UI.Node {
        var children = ui.nodes();
        for (0..7) |i| {
            const hue = 0.6 + @as(f32, @floatFromInt(i)) * 0.05;
            const look = s.h(14).rounded(.lg).bg(.hsv(hue, 0.6, 0.85));
            children.append(ui.box(.{
                .style = if (i == 0) look.colSpan(2) else look,
                .motion = .{ .layout = .snappy },
            }));
        }
        return ui.grid(.{
            .columns = .autoFill(&.{.minmax(.{ .px = 90 }, .{ .fr = 1 })}),
            .style = s.wPx(self.width).gap(2.5),
            .children = children.all(),
        });
    }

    fn resize(self: *App, width: f32) void {
        self.width = width;
    }
};

pub fn main(init: std.process.Init) !void {
    var app = z.Application.init(init.gpa, .{});
    defer app.deinit();

    var demo: App = .{};
    _ = try app.open(&demo, .{ .title = "Grid", .width = 480, .height = 300 });
    try app.run();
}
