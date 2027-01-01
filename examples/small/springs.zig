//! Springs (`zig build run-springs`). Click the panel to send the ball and the
//! bar to the next of three places. Click again before they arrive: they turn
//! round and keep their speed. The sliders change the spring.
const Springs = struct {
    pub const Key = enum { stage, bar };
    const UI = z.UI(Springs);
    const widths = [_]f32{ 80, 380, 180 };
    const colors = [_]u24{ 0xf97316, 0x22c55e, 0xa855f7 };

    place: usize = 0,
    response: f32 = 450,
    bounce: f32 = 0.4,

    pub fn view(self: *const Springs, ui: *UI) UI.Node {
        return ui.col(.{ .style = s.fill().p(6).gap(4.5), .children = &.{
            ui.button(.{
                .key = .stage,
                .label = "Move",
                .variant = .bare,
                .onClick = next,
                .style = s.wPx(420).p(5).rounded(.lg).bg(.surface),
                .content = self.moving(ui),
            }),
            setting(ui, "Response", ui.fmt("{d:.0} ms", .{self.response}), .{
                .label = "Response",
                .value = self.response,
                .min = 100,
                .max = 1200,
                .step = 50,
                .onChange = setResponse,
            }),
            setting(ui, "Bounce", ui.fmt("{d:.2}", .{self.bounce}), .{
                .label = "Bounce",
                .value = self.bounce,
                .min = -0.5,
                .max = 0.9,
                .step = 0.05,
                .onChange = setBounce,
            }),
        } });
    }

    fn moving(self: *const Springs, ui: *UI) UI.Node {
        const motion: z.Motion = .{ .animate = .{
            .curve = .{ .spring = .{
                .response_ms = self.response,
                .bounce = self.bounce,
            } },
            .size = true,
        } };
        const x = @as(f32, @floatFromInt(self.place)) * 172;
        return ui.col(.{ .style = s.wFull().gap(4.5).items(.start), .children = &.{
            ui.box(.{
                .style = s.size(9).rounded(.full).bg(.hex(0x3e63dd)).offsetPx(x, 0),
                .motion = motion,
            }),
            ui.box(.{
                .key = .bar,
                .style = s.wPx(widths[self.place]).h(7).rounded(.md)
                    .bg(.hex(colors[self.place])),
                .motion = motion,
            }),
        } });
    }

    fn setting(
        ui: *UI,
        name: []const u8,
        value: []const u8,
        slider: UI.SliderOptions,
    ) UI.Node {
        var wide = slider;
        wide.style = s.wPx(220);
        return ui.row(.{ .style = s.gap(3).items(.center), .children = &.{
            ui.text(.{ .value = name, .style = s.w(20) }),
            ui.slider(wide),
            ui.text(.{ .value = value, .style = s.fg(.muted) }),
        } });
    }

    fn next(self: *Springs) void {
        self.place = (self.place + 1) % widths.len;
    }

    fn setResponse(self: *Springs, ms: f32) void {
        self.response = ms;
    }

    fn setBounce(self: *Springs, bounce: f32) void {
        self.bounce = bounce;
    }
};

test "a press sends the bar on, and it arrives" {
    const t = std.testing;
    var springs: Springs = .{};
    var app = z.testing.application(t.allocator, t.io, .{});
    defer app.deinit();
    const window = try app.open(&springs, .{ .width = 480, .height = 300 });
    const user = z.testing.user(Springs, window);

    const small = (try user.rectOf(.bar)).size.width;
    try user.click(.stage);
    try t.expectEqual(1, springs.place);
    try user.wait(4000);
    try t.expect((try user.rectOf(.bar)).size.width > small + 250);
}
const std = @import("std");
const z = @import("zer0");
const s = z.style;

pub fn main(init: std.process.Init) !void {
    var app = z.Application.init(init.gpa, .{ .app_id = "zer0-springs" });
    defer app.deinit();

    var springs: Springs = .{};
    _ = try app.open(&springs, .{ .title = "Springs", .width = 480, .height = 300 });
    try app.run();
}
