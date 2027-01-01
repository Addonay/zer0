//! Gradients (`zig build run-gradients`): directions, hard and soft stops,
//! the four kinds, and one painted on a shape.
const Gradients = struct {
    const UI = z.UI(Gradients);
    const red: z.ThemeColor = .hex(0xe5484d);
    const green: z.ThemeColor = .hex(0x46a758);
    const blue: z.ThemeColor = .hex(0x3e63dd);
    const yellow: z.ThemeColor = .hex(0xffd60a);

    const rows = [_][]const z.Gradient{
        &.{
            .{ .from = red, .to = blue, .angle = -45 },
            .{ .from = red, .to = green, .angle = 45 },
            .{ .from = green, .to = blue, .angle = 135 },
            .{ .from = green, .to = yellow, .angle = 225 },
        },
        &.{
            .{ .from = red, .to = .white, .angle = -90 },
            .{ .from = blue, .to = .white, .angle = 0 },
            .{ .from = green, .to = .white, .angle = 90 },
            .{ .from = yellow, .to = .white, .angle = 180 },
        },
        &.{
            // Both stops at one place make a hard edge.
            .{ .from = blue, .to = red, .angle = 0, .from_at = 0.5, .to_at = 0.5 },
            .{ .from = red, .via = yellow, .to = green, .angle = 0 },
        },
        &.{
            .{ .kind = .radial, .from = yellow, .to = red, .radius = 0.6 },
            .{ .kind = .conic, .from = red, .via = blue, .to = red },
            .{ .kind = .mesh, .from = red, .via = yellow, .to = green, .last = blue },
        },
    };

    pub fn view(_: *const Gradients, ui: *UI) UI.Node {
        var page = ui.beginCol(.{ .style = s.fill().p(5).gap(3) });
        for (rows, 0..) |gradients, i| {
            var row = ui.beginRow(.{ .style = s.grow().gap(3) });
            for (gradients) |gradient| row.append(ui.box(.{
                .style = s.grow().rounded(.lg).gradient(gradient),
            }));
            if (i == rows.len - 1) row.append(ui.canvas(.{
                .alt = "A shape with a gradient",
                .data = {},
                .paint = shape,
                .style = s.grow(),
            }));
            page.append(row.end());
        }
        return page.end();
    }

    fn shape(canvas: *z.Canvas, _: void) void {
        const w = canvas.size.width;
        const h = canvas.size.height;
        canvas.polygon(.{
            .points = &.{
                .init(0, h),
                .init(w * 0.2, h * 0.1),
                .init(w * 0.8, h * 0.1),
                .init(w, h),
            },
            .fill = .vertical(&.{
                .{ 0, .hex(0xe5484d) },
                .{ 1, .hex(0x3e63dd) },
            }),
        });
    }
};
const std = @import("std");
const z = @import("zer0");
const s = z.style;

pub fn main(init: std.process.Init) !void {
    var app = z.Application.init(init.gpa, .{ .app_id = "zer0-gradients" });
    defer app.deinit();

    var gradients: Gradients = .{};
    _ = try app.open(&gradients, .{ .title = "Gradients", .width = 720, .height = 560 });
    try app.run();
}
