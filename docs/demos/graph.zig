//! Boxes joined by lines. Each says where it is, from 0 to 1.
const std = @import("std");
const z = @import("zer0");
const s = z.style;

pub const App = struct {
    const UI = z.UI(App);

    pub fn view(_: *const App, ui: *UI) UI.Node {
        return ui.col(.{ .style = s.fill().p(5), .children = &.{
            ui.graph(.{
                .title = "How a song is made",
                .nodes = &.{
                    .{ .id = "idea", .label = "Idea", .x = 0.1, .y = 0.5 },
                    .{ .id = "words", .label = "Words", .x = 0.4, .y = 0.15 },
                    .{ .id = "tune", .label = "Tune", .x = 0.4, .y = 0.85 },
                    .{ .id = "take", .label = "First take", .x = 0.68, .y = 0.5 },
                    .{ .id = "mix", .label = "Mix", .x = 0.92, .y = 0.5 },
                },
                .edges = &.{
                    .{ .from = "idea", .to = "words" },
                    .{ .from = "idea", .to = "tune" },
                    .{ .from = "words", .to = "take" },
                    .{ .from = "tune", .to = "take" },
                    .{ .from = "take", .to = "mix" },
                },
                .style = s.grow(),
            }),
        } });
    }
};

pub fn main(init: std.process.Init) !void {
    var app = z.Application.init(init.gpa, .{});
    defer app.deinit();

    var demo: App = .{};
    _ = try app.open(&demo, .{ .title = "Graph", .width = 480, .height = 300 });
    try app.run();
}
