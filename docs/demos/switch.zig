//! Settings that apply at once.
const std = @import("std");
const z = @import("zer0");
const s = z.style;

pub const App = struct {
    const UI = z.UI(App);

    wifi: bool = true,
    airplane: bool = false,

    pub fn view(self: *const App, ui: *UI) UI.Node {
        return ui.col(.{ .style = s.fill().center(), .children = &.{
            ui.col(.{ .style = s.gap(3.5), .children = &.{
                ui.toggle(.{ .label = "Wi-Fi", .on = self.wifi, .onClick = flipWifi }),
                ui.toggle(.{
                    .label = "Airplane mode",
                    .on = self.airplane,
                    .onClick = flipAirplane,
                }),
            } }),
        } });
    }

    fn flipWifi(self: *App) void {
        self.wifi = !self.wifi;
    }

    fn flipAirplane(self: *App) void {
        self.airplane = !self.airplane;
        if (self.airplane) self.wifi = false;
    }
};

pub fn main(init: std.process.Init) !void {
    var app = z.Application.init(init.gpa, .{});
    defer app.deinit();

    var demo: App = .{};
    _ = try app.open(&demo, .{ .title = "Switch", .width = 480, .height = 300 });
    try app.run();
}
