//! Two thumbs that keep ten apart.
const std = @import("std");
const z = @import("zer0");
const s = z.style;

pub const App = struct {
    const UI = z.UI(App);

    price: z.Range = .{ .low = 20, .high = 80 },

    pub fn view(self: *const App, ui: *UI) UI.Node {
        return ui.col(.{
            .style = s.fill().center().gap(3),
            .children = &.{
                ui.text(.{
                    .value = ui.fmt("${d:.0} to ${d:.0}", .{ self.price.low, self.price.high }),
                    .style = s.text(.xl2),
                }),
                ui.rangeSlider(.{
                    .label = "Price",
                    .low = self.price.low,
                    .high = self.price.high,
                    .max = 100,
                    .step = 1,
                    .min_gap = 10,
                    .onChange = setPrice,
                    .style = s.wPx(280),
                }),
            },
        });
    }

    fn setPrice(self: *App, price: z.Range) void {
        self.price = price;
    }
};

pub fn main(init: std.process.Init) !void {
    var app = z.Application.init(init.gpa, .{});
    defer app.deinit();

    var demo: App = .{};
    _ = try app.open(&demo, .{ .title = "Range slider", .width = 480, .height = 300 });
    try app.run();
}
