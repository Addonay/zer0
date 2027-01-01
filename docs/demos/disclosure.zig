//! Titles that open. Several under each other make an accordion.
const std = @import("std");
const z = @import("zer0");
const s = z.style;

pub const App = struct {
    const UI = z.UI(App);

    pub fn view(_: *const App, ui: *UI) UI.Node {
        return ui.col(.{
            .style = s.fill().p(5),
            .children = &.{
                ui.disclosure(.{
                    .title = "What is kept?",
                    .initially_open = true,
                    .content = answer(ui, "Whether each one is open. zer0 remembers it, " ++
                        "so this app has no state at all."),
                }),
                ui.disclosure(.{
                    .title = "What if the app wants to know?",
                    .content = answer(ui, "Then it uses an accordion, and keeps `open` itself."),
                }),
            },
        });
    }

    fn answer(ui: *UI, words: []const u8) UI.Node {
        return ui.text(.{ .value = words, .style = s.wrap().fg(.muted) });
    }
};

pub fn main(init: std.process.Init) !void {
    var app = z.Application.init(init.gpa, .{});
    defer app.deinit();

    var demo: App = .{};
    _ = try app.open(&demo, .{ .title = "Disclosure", .width = 480, .height = 300 });
    try app.run();
}
