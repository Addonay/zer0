//! Buttons that stay down. The app keeps which ones are.
const std = @import("std");
const z = @import("zer0");
const s = z.style;

pub const App = struct {
    const UI = z.UI(App);
    const names = [_][]const u8{ "Bold", "Italic", "Underline" };

    on: [3]bool = .{ true, false, false },

    pub fn view(self: *const App, ui: *UI) UI.Node {
        var row = ui.beginRow(.{ .style = s.gap(1.5) });
        for (names, self.on, 0..) |name, on, i| row.append(ui.toggleButton(.{
            .label = name,
            .on = on,
            .onClick = ui.bind(flip, i),
        }));
        return ui.col(.{
            .style = s.fill().center().gap(3),
            .children = &.{
                row.end(),
                ui.richText(.{
                    .spans = &.{.{
                        .text = "The quick brown fox",
                        .weight = if (self.on[0]) .bold else .regular,
                        .italic = self.on[1],
                        .underline = self.on[2],
                    }},
                    .style = s.textPx(20),
                }),
            },
        });
    }

    fn flip(self: *App, index: usize) void {
        self.on[index] = !self.on[index];
    }
};

pub fn main(init: std.process.Init) !void {
    var app = z.Application.init(init.gpa, .{});
    defer app.deinit();

    var demo: App = .{};
    _ = try app.open(&demo, .{ .title = "Toggle button", .width = 480, .height = 300 });
    try app.run();
}
