//! Lines or bars, from numbers.
const std = @import("std");
const z = @import("zer0");
const s = z.style;

pub const App = struct {
    const UI = z.UI(App);

    bars: bool = false,

    pub fn view(self: *const App, ui: *UI) UI.Node {
        return ui.col(.{
            .style = s.fill().p(5).gap(3),
            .children = &.{
                ui.chart(.{
                    .title = "Plays",
                    .kind = if (self.bars) .bar else .line,
                    .x = .{ .labels = &.{ "Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun" } },
                    .series = &.{
                        .{ .name = "This week", .values = &.{ 12, 18, 9, 22, 31, 44, 38 } },
                        .{
                            .name = "Last week",
                            .values = &.{ 15, 11, 14, 16, 24, 36, 29 },
                            .color = .muted,
                        },
                    },
                    .style = s.grow(),
                }),
                ui.toggle(.{
                    .label = "As bars",
                    .on = self.bars,
                    .onClick = flip,
                    .style = s.place(.start),
                }),
            },
        });
    }

    fn flip(self: *App) void {
        self.bars = !self.bars;
    }
};

pub fn main(init: std.process.Init) !void {
    var app = z.Application.init(init.gpa, .{});
    defer app.deinit();

    var demo: App = .{};
    _ = try app.open(&demo, .{ .title = "Chart", .width = 480, .height = 300 });
    try app.run();
}
