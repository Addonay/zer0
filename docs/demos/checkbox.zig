//! Three choices, and one on top that speaks for all of them.
const std = @import("std");
const z = @import("zer0");
const s = z.style;

pub const App = struct {
    const UI = z.UI(App);
    const names = [_][]const u8{ "Replies", "Mentions", "New releases" };

    on: [3]bool = .{ true, false, true },

    pub fn view(self: *const App, ui: *UI) UI.Node {
        const count = std.mem.countScalar(bool, &self.on, true);

        var list = ui.beginCol(.{ .style = s.gap(2.5) });
        list.append(ui.checkbox(.{
            .label = "Notify me about",
            .on = count == names.len,
            .partly = count > 0 and count < names.len,
            .onClick = flipAll,
        }));
        for (names, self.on, 0..) |name, on, i| list.append(ui.checkbox(.{
            .label = name,
            .on = on,
            .onClick = ui.bind(flip, i),
            .style = s.ml(6.5),
        }));
        return ui.col(.{ .style = s.fill().center(), .children = &.{list.end()} });
    }

    fn flipAll(self: *App) void {
        self.on = @splat(!std.mem.allEqual(bool, &self.on, true));
    }

    fn flip(self: *App, index: usize) void {
        self.on[index] = !self.on[index];
    }
};

pub fn main(init: std.process.Init) !void {
    var app = z.Application.init(init.gpa, .{});
    defer app.deinit();

    var demo: App = .{};
    _ = try app.open(&demo, .{ .title = "Checkbox", .width = 480, .height = 300 });
    try app.run();
}
