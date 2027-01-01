//! Two hundred things moving at once (`zig build run-spinners`): a hundred
//! turning icons and a hundred pulsing dots. zer0 moves them; the app's view
//! runs once.
const Spinners = struct {
    const UI = z.UI(Spinners);
    const count = 100;

    pub fn view(_: *const Spinners, ui: *UI) UI.Node {
        var turning = ui.nodes();
        var pulsing = ui.nodes();
        for (0..count) |i| {
            const share = @as(f32, @floatFromInt(i)) / count;
            const color: z.ThemeColor = .hsv(share, 0.55, 0.95);
            turning.append(ui.box(.{
                .style = s.size(5),
                .motion = .{ .loop = .{
                    .channel = .rotation,
                    .period_ms = 1600,
                    .offset = share,
                } },
                .children = &.{
                    ui.iconWith(.{ .icon = .refresh, .style = s.textPx(20).fg(color) }),
                },
            }));
            pulsing.append(ui.box(.{
                .style = s.size(5).rounded(.full).bg(color),
                .motion = .{ .loop = .{
                    .channel = .scale,
                    .from = 0.4,
                    .to = 1,
                    .period_ms = 1400,
                    .wave = .sine,
                    .offset = share,
                } },
            }));
        }
        return ui.col(.{ .style = s.fill().p(6).gap(6), .children = &.{
            cells(ui, turning.all()),
            cells(ui, pulsing.all()),
        } });
    }

    fn cells(ui: *UI, children: []const UI.Node) UI.Node {
        return ui.grid(.{
            .columns = .{ .count = 20 },
            .style = s.gap(2.5),
            .children = children,
        });
    }
};
const std = @import("std");
const z = @import("zer0");
const s = z.style;

pub fn main(init: std.process.Init) !void {
    var app = z.Application.init(init.gpa, .{ .app_id = "zer0-spinners" });
    defer app.deinit();

    var spinners: Spinners = .{};
    _ = try app.open(&spinners, .{ .title = "Spinners", .width = 660, .height = 420 });
    try app.run();
}
