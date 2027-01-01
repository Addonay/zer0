//! Diagonal stripes painted on a canvas, for "disabled" and "removed" areas
//! (`zig build run-patterns`). The stripe width, gap and colour are the data
//! of the canvas.
const Patterns = struct {
    const UI = z.UI(Patterns);
    const samples = [_]Stripes{
        .{ .color = 0xe5484d, .width = 2, .gap = 2 },
        .{ .color = 0x46a758, .width = 4, .gap = 4 },
        .{ .color = 0x3e63dd, .width = 8, .gap = 8 },
        .{ .color = 0xf5a524, .width = 1, .gap = 6 },
    };

    pub fn view(_: *const Patterns, ui: *UI) UI.Node {
        var row = ui.beginRow(.{ .style = s.gap(4).grow() });
        for (samples) |stripes| row.append(ui.canvas(.{
            .alt = "Stripes",
            .data = stripes,
            .paint = Stripes.paint,
            .style = s.grow().minW(15).rounded(.lg).clip().bg(.surface),
        }));
        return ui.col(.{ .style = s.fill().p(6).gap(4), .children = &.{
            ui.text(.{
                .value = "Stripes",
                .heading = 1,
                .style = s.text(.xl).font(.semibold),
            }),
            row.end(),
            ui.box(.{ .style = s.h(10).rounded(.lg).gradient(.{
                .from = .hex(0xe5484d),
                .via = .hex(0xffd60a),
                .to = .hex(0x3e63dd),
                .angle = 0,
            }) }),
        } });
    }
};

const Stripes = struct {
    color: u24,
    width: f32,
    gap: f32,

    /// Lines at 45 degrees across the whole canvas.
    fn paint(canvas: *z.Canvas, stripes: Stripes) void {
        const w = canvas.size.width;
        const h = canvas.size.height;
        // Across a diagonal line the step is longer by the square root of two.
        const step = (stripes.width + stripes.gap) * @sqrt(2.0);
        var x: f32 = -h;
        while (x < w) : (x += step) canvas.line(.{
            .from = .init(x, h),
            .to = .init(x + h, 0),
            .color = .hex(stripes.color),
            .width = stripes.width,
        });
    }
};
const std = @import("std");
const z = @import("zer0");
const s = z.style;

pub fn main(init: std.process.Init) !void {
    var app = z.Application.init(init.gpa, .{ .app_id = "zer0-patterns" });
    defer app.deinit();

    var patterns: Patterns = .{};
    _ = try app.open(&patterns, .{ .title = "Patterns", .width = 600, .height = 360 });
    try app.run();
}
