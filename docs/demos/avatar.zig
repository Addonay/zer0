//! Initials, in a colour that stays with the name.
const std = @import("std");
const z = @import("zer0");
const s = z.style;

pub const App = struct {
    const UI = z.UI(App);
    const names = [_][]const u8{
        "Ada Lovelace",
        "Grace Hopper",
        "Alan Turing",
        "Radia Perlman",
    };

    pub fn view(_: *const App, ui: *UI) UI.Node {
        var row = ui.beginRow(.{ .style = s.fill().center().gap(3) });
        for (names) |name| {
            row.append(ui.tip(name, ui.avatar(.{ .name = name, .size = 44 })));
        }
        return row.end();
    }
};

pub fn main(init: std.process.Init) !void {
    var app = z.Application.init(init.gpa, .{});
    defer app.deinit();

    var demo: App = .{};
    _ = try app.open(&demo, .{ .title = "Avatar", .width = 480, .height = 300 });
    try app.run();
}
