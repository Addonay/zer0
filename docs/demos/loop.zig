//! Values that keep moving while they are shown.
const std = @import("std");
const z = @import("zer0");
const s = z.style;

pub const App = struct {
    const UI = z.UI(App);

    pub fn view(_: *const App, ui: *UI) UI.Node {
        var row = ui.beginRow(.{ .style = s.fill().center().gap(3) });
        for (0..9) |i| {
            const at = @as(f32, @floatFromInt(i)) / 9;
            row.append(ui.box(.{
                .style = s.wPx(14).hPx(90).rounded(.full).bg(.hsv(0.58 + at * 0.4, 0.6, 0.95)),
                .motion = .{ .loop = .{
                    .channel = .translate_y,
                    .from = -28,
                    .to = 28,
                    .period_ms = 1600,
                    .wave = .sine,
                    .offset = at,
                } },
            }));
        }
        return row.end();
    }
};

pub fn main(init: std.process.Init) !void {
    var app = z.Application.init(init.gpa, .{});
    defer app.deinit();

    var demo: App = .{};
    _ = try app.open(&demo, .{ .title = "Loop", .width = 480, .height = 300 });
    try app.run();
}
