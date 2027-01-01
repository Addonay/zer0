//! Questions of which one is open at a time. The app keeps which.
const std = @import("std");
const z = @import("zer0");
const s = z.style;

pub const App = struct {
    const UI = z.UI(App);
    const Answer = struct { question: []const u8, text: []const u8 };
    const answers = [_]Answer{
        .{ .question = "Where are my files?", .text = "On this computer, and nowhere else." },
        .{ .question = "Can I undo that?", .text = "Yes, as far back as when you opened it." },
        .{ .question = "Does it work offline?", .text = "It knows no other way." },
    };

    open: ?usize = 0,

    pub fn view(self: *const App, ui: *UI) UI.Node {
        var list = ui.beginCol(.{ .style = s.fill().p(5) });
        for (answers, 0..) |answer, i| list.append(ui.accordion(.{
            .title = answer.question,
            .open = self.open == i,
            .onToggle = ui.bind(toggle, i),
            .content = ui.text(.{ .value = answer.text, .style = s.wrap().fg(.muted) }),
        }));
        return list.end();
    }

    fn toggle(self: *App, index: usize) void {
        self.open = if (self.open == index) null else index;
    }
};

pub fn main(init: std.process.Init) !void {
    var app = z.Application.init(init.gpa, .{});
    defer app.deinit();

    var demo: App = .{};
    _ = try app.open(&demo, .{ .title = "Accordion", .width = 480, .height = 300 });
    try app.run();
}
