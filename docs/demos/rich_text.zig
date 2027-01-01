//! One paragraph, several looks, and a link.
const std = @import("std");
const z = @import("zer0");
const s = z.style;

pub const App = struct {
    const UI = z.UI(App);

    visits: u32 = 0,

    pub fn view(self: *const App, ui: *UI) UI.Node {
        return ui.col(.{
            .style = s.fill().center().gap(3),
            .children = &.{
                ui.richText(.{
                    .spans = &.{
                        .{ .text = "Text can be " },
                        .{ .text = "bold", .weight = .bold },
                        .{ .text = ", " },
                        .{ .text = "slanted", .italic = true },
                        .{ .text = ", " },
                        .{ .text = "warm", .color = .hex(0xf76b15) },
                        .{ .text = " or " },
                        .{ .text = "a link", .link = "guide" },
                        .{ .text = ", all in one paragraph that wraps." },
                    },
                    .onLink = follow,
                    .style = s.wPx(340).textPx(20),
                }),
                ui.text(.{
                    .value = ui.fmt("Followed {d} times", .{self.visits}),
                    .style = s.fg(.muted),
                }),
            },
        });
    }

    /// Gets the `.link` of the words that were pressed.
    fn follow(self: *App, _: []const u8) void {
        self.visits += 1;
    }
};

pub fn main(init: std.process.Init) !void {
    var app = z.Application.init(init.gpa, .{});
    defer app.deinit();

    var demo: App = .{};
    _ = try app.open(&demo, .{ .title = "Rich text", .width = 480, .height = 300 });
    try app.run();
}
