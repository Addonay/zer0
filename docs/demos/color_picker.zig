//! The swatch takes the colour as it is picked.
const std = @import("std");
const z = @import("zer0");
const s = z.style;

pub const App = struct {
    const UI = z.UI(App);
    const swatches = [_]z.Color{
        .hex(0xe5484d),
        .hex(0xf76b15),
        .hex(0x46a758),
        .hex(0x0090ff),
        .hex(0x8e4ec6),
    };

    color: z.Color = .hex(0xf76b15),

    pub fn view(self: *const App, ui: *UI) UI.Node {
        return ui.row(.{
            .style = s.fill().center().gap(6),
            .children = &.{
                ui.box(.{
                    .style = s.size(24).roundedPx(24).smoothCorners().bg(.of(self.color)),
                }),
                ui.colorPicker(.{
                    .value = self.color,
                    .alpha = true,
                    .swatches = &swatches,
                    .onChange = pick,
                }),
            },
        });
    }

    fn pick(self: *App, color: z.Color) void {
        self.color = color;
    }
};

pub fn main(init: std.process.Init) !void {
    var app = z.Application.init(init.gpa, .{});
    defer app.deinit();

    var demo: App = .{};
    _ = try app.open(&demo, .{ .title = "Color picker", .width = 480, .height = 300 });
    try app.run();
}
