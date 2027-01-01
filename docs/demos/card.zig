//! A card that is a control: all of it can be pressed.
const std = @import("std");
const z = @import("zer0");
const s = z.style;

pub const App = struct {
    const UI = z.UI(App);
    const Plan = struct { name: []const u8, text: []const u8, price: []const u8 };
    const plans = [_]Plan{
        .{ .name = "Solo", .text = "For one person", .price = "$0" },
        .{ .name = "Team", .text = "Up to ten people", .price = "$12" },
    };

    plan: usize = 0,

    pub fn view(self: *const App, ui: *UI) UI.Node {
        var row = ui.beginRow(.{ .style = s.fill().center().gap(3) });
        for (plans, 0..) |plan, i| row.append(ui.card(.{
            .title = plan.name,
            .subtitle = plan.text,
            .selected = self.plan == i,
            .onClick = ui.bind(choose, i),
            .style = s.wPx(180).p(4).gap(2),
            .children = &.{ui.text(.{ .value = plan.price, .style = s.text(.xl3) })},
        }));
        return row.end();
    }

    fn choose(self: *App, plan: usize) void {
        self.plan = plan;
    }
};

pub fn main(init: std.process.Init) !void {
    var app = z.Application.init(init.gpa, .{});
    defer app.deinit();

    var demo: App = .{};
    _ = try app.open(&demo, .{ .title = "Card", .width = 480, .height = 300 });
    try app.run();
}
