//! A link in the text's own size, and keys as they look on a keyboard.
const std = @import("std");
const z = @import("zer0");
const s = z.style;

pub const App = struct {
    const UI = z.UI(App);

    pub fn view(_: *const App, ui: *UI) UI.Node {
        return ui.col(.{
            .style = s.fill().center().gap(3),
            .children = &.{
                ui.link(.{
                    .label = "Read the guide",
                    .url = "https://zer0-ui.vercel.app/guide",
                }),
                ui.row(.{ .style = s.gap(1).items(.center), .children = &.{
                    ui.keyHint("Ctrl"),
                    ui.keyHint("K"),
                    ui.text(.{
                        .value = "opens the search",
                        .style = s.ml(1.5).fg(.muted),
                    }),
                } }),
            },
        });
    }
};

pub fn main(init: std.process.Init) !void {
    var app = z.Application.init(init.gpa, .{});
    defer app.deinit();

    var demo: App = .{};
    _ = try app.open(&demo, .{ .title = "Link", .width = 480, .height = 300 });
    try app.run();
}
