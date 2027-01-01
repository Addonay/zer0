//! A date field that opens a calendar.
const std = @import("std");
const z = @import("zer0");
const s = z.style;

pub const App = struct {
    const UI = z.UI(App);

    day: ?z.Date = null,

    pub fn view(self: *const App, ui: *UI) UI.Node {
        return ui.col(.{ .style = s.fill().items(.center).p(5), .children = &.{
            ui.datePicker(.{
                .label = "Due",
                .value = self.day,
                .today = .{ .year = 2027, .month = 1, .day = 14 },
                .onChange = choose,
            }),
        } });
    }

    fn choose(self: *App, day: z.Date) void {
        self.day = day;
    }
};

pub fn main(init: std.process.Init) !void {
    var app = z.Application.init(init.gpa, .{});
    defer app.deinit();

    var demo: App = .{};
    _ = try app.open(&demo, .{ .title = "Date picker", .width = 480, .height = 300 });
    try app.run();
}
