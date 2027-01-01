//! A chart drawn by hand, from the numbers it is given.
const std = @import("std");
const z = @import("zer0");
const s = z.style;

pub const App = struct {
    const UI = z.UI(App);

    seed: u32 = 7,

    pub fn view(self: *const App, ui: *UI) UI.Node {
        return ui.col(.{
            .style = s.fill().p(5).gap(3),
            .children = &.{
                ui.canvas(.{
                    .alt = "Visits this month",
                    .style = s.grow(),
                    .data = Visits{ .seed = self.seed },
                    .paint = paint,
                }),
                ui.button(.{
                    .label = "Other numbers",
                    .variant = .secondary,
                    .onClick = shuffle,
                    .style = s.place(.start),
                }),
            },
        });
    }

    fn shuffle(self: *App) void {
        self.seed += 1;
    }
};

const Visits = struct { seed: u32 };

fn paint(canvas: *z.Canvas, visits: Visits) void {
    const size = canvas.size;
    const step = size.width / 12;
    var random = std.Random.DefaultPrng.init(visits.seed);

    var y = size.height * 0.6;
    var line = canvas.path();
    line.moveTo(0, y);
    for (1..13) |i| {
        const x = step * @as(f32, @floatFromInt(i));
        const change = (random.random().float(f32) - 0.55) * size.height * 0.5;
        const next = std.math.clamp(y + change, 8, size.height - 8);
        line.cubicTo(x - step / 2, y, x - step / 2, next, x, next);
        y = next;
    }
    line.stroke(.{ .color = .hex(0xf76b15), .width = 3, .cap = .round, .join = .round });

    canvas.rect(.{
        .bounds = .init(0, size.height - 1, size.width, 1),
        .fill = .solid(canvas.themed(.border)),
    });
}

pub fn main(init: std.process.Init) !void {
    var app = z.Application.init(init.gpa, .{});
    defer app.deinit();

    var demo: App = .{};
    _ = try app.open(&demo, .{ .title = "Canvas", .width = 480, .height = 300 });
    try app.run();
}
