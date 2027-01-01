//! A number kept between 0 and 10. The arrow keys and the buttons step it.
const std = @import("std");
const z = @import("zer0");
const s = z.style;

pub const App = struct {
    const UI = z.UI(App);

    amount: f64 = 3,

    pub fn view(self: *const App, ui: *UI) UI.Node {
        return ui.col(.{ .style = s.fill().center(), .children = &.{
            ui.numberField(.{
                .label = "Amount",
                .value = self.amount,
                .min = 0,
                .max = 10,
                .step = 0.5,
                .onChange = setAmount,
            }),
        } });
    }

    fn setAmount(self: *App, amount: f64) void {
        self.amount = amount;
    }
};

pub fn main(init: std.process.Init) !void {
    var app = z.Application.init(init.gpa, .{});
    defer app.deinit();

    var demo: App = .{};
    _ = try app.open(&demo, .{ .title = "Number field", .width = 480, .height = 300 });
    try app.run();
}
