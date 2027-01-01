//! A burst of dots when the button is pressed.
const std = @import("std");
const z = @import("zer0");
const s = z.style;

pub const App = struct {
    const UI = z.UI(App);
    pub const Key = enum { confetti };

    window: ?*z.Window = null,

    pub fn onOpen(self: *App, window: *z.Window) void {
        self.window = window;
    }

    pub fn view(_: *const App, ui: *UI) UI.Node {
        return ui.stack(.{
            .style = s.fill(),
            .children = &.{
                ui.particles(.{
                    .key = .confetti,
                    .style = s.fill(),
                    .rate = 0,
                    .max = 256,
                    .lifetime_ms = .{ 700, 1600 },
                    .speed = .{ 120, 420 },
                    .angle = .{ 200, 340 },
                    .gravity = 520,
                    .size = .{ 8, 2 },
                    .from = .hex(0xffb224),
                    .to = z.ThemeColor.hex(0xe5484d).alpha(0),
                }),
                ui.col(.{ .style = s.fill().center(), .children = &.{
                    ui.button(.{ .label = "Celebrate", .onClick = celebrate }),
                } }),
            },
        });
    }

    fn celebrate(self: *App) void {
        self.window.?.burst(.confetti, 90);
    }
};

pub fn main(init: std.process.Init) !void {
    var app = z.Application.init(init.gpa, .{});
    defer app.deinit();

    var demo: App = .{};
    _ = try app.open(&demo, .{ .title = "Particles", .width = 480, .height = 300 });
    try app.run();
}
