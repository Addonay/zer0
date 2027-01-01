//! Press the panel, and press it again before the ball arrives: it turns
//! round and keeps its speed.
const std = @import("std");
const z = @import("zer0");
const s = z.style;

pub const App = struct {
    const UI = z.UI(App);
    const colors = [_]u24{ 0x3e63dd, 0xd6409f, 0xf76b15 };

    place: usize = 0,
    bounce: f32 = 0.35,

    pub fn view(self: *const App, ui: *UI) UI.Node {
        return ui.col(.{
            .style = s.fill().center().gap(3),
            .children = &.{
                ui.button(.{
                    .label = "Move",
                    .variant = .bare,
                    .onClick = next,
                    .style = s.wPx(320).p(4).items(.start).rounded(.full).bg(.surface),
                    .content = self.ball(ui),
                }),
                ui.text(.{ .value = "Bounce", .style = s.fg(.muted) }),
                ui.slider(.{
                    .label = "Bounce",
                    .value = self.bounce,
                    .max = 0.9,
                    .step = 0.05,
                    .onChange = setBounce,
                    .style = s.wPx(220),
                }),
            },
        });
    }

    fn ball(self: *const App, ui: *UI) UI.Node {
        const x = @as(f32, @floatFromInt(self.place)) * 120;
        return ui.box(.{
            .style = s.size(12).rounded(.full).bg(.hex(colors[self.place])).offsetPx(x, 0),
            .motion = .{ .animate = .{ .curve = .{ .spring = .{
                .response_ms = 500,
                .bounce = self.bounce,
            } } } },
        });
    }

    fn next(self: *App) void {
        self.place = (self.place + 1) % colors.len;
    }

    fn setBounce(self: *App, bounce: f32) void {
        self.bounce = bounce;
    }
};

pub fn main(init: std.process.Init) !void {
    var app = z.Application.init(init.gpa, .{});
    defer app.deinit();

    var demo: App = .{};
    _ = try app.open(&demo, .{ .title = "Spring", .width = 480, .height = 300 });
    try app.run();
}
