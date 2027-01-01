//! Linear, radial and conic, and a shadow with the same colour.
const std = @import("std");
const z = @import("zer0");
const s = z.style;

pub const App = struct {
    const UI = z.UI(App);

    pub fn view(_: *const App, ui: *UI) UI.Node {
        return ui.row(.{
            .style = s.fill().center().gap(5),
            .children = &.{
                tile(ui, .{ .angle = 45, .from = yellow, .via = pink, .to = blue }),
                tile(ui, .{
                    .kind = .radial,
                    .center = .{ 0.3, 0.3 },
                    .radius = 0.9,
                    .from = yellow,
                    .via = pink,
                    .to = blue,
                }),
                tile(ui, .{ .kind = .conic, .from = yellow, .via = pink, .to = blue }),
            },
        });
    }

    const yellow: z.ThemeColor = .hex(0xffb224);
    const pink: z.ThemeColor = .hex(0xd6409f);
    const blue: z.ThemeColor = .hex(0x3e63dd);

    fn tile(ui: *UI, colors: z.Gradient) UI.Node {
        return ui.box(.{ .style = s.size(29).roundedPx(32).smoothCorners()
            .gradient(colors)
            .shadowWith(.{ .y = 12, .blur = 32, .color = 0xd6409f59 }) });
    }
};

pub fn main(init: std.process.Init) !void {
    var app = z.Application.init(init.gpa, .{});
    defer app.deinit();

    var demo: App = .{};
    _ = try app.open(&demo, .{ .title = "Gradient", .width = 480, .height = 300 });
    try app.run();
}
