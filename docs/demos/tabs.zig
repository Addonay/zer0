//! The names of the tabs, and what the chosen one shows.
const std = @import("std");
const z = @import("zer0");
const s = z.style;

pub const App = struct {
    const UI = z.UI(App);

    tab: usize = 0,

    pub fn view(self: *const App, ui: *UI) UI.Node {
        return ui.col(.{ .style = s.fill().p(5), .children = &.{
            ui.tabs(.{
                .label = "Settings",
                .tabs = &.{ "Account", "Billing", "Members" },
                .selected = self.tab,
                .onChange = show,
                .content = ui.text(.{
                    .value = switch (self.tab) {
                        0 => "Your name, picture and password.",
                        1 => "The plan you are on, and past invoices.",
                        else => "Who can see and change this project.",
                    },
                    .style = s.mt(4).fg(.muted),
                }),
            }),
        } });
    }

    fn show(self: *App, tab: usize) void {
        self.tab = tab;
    }
};

pub fn main(init: std.process.Init) !void {
    var app = z.Application.init(init.gpa, .{});
    defer app.deinit();

    var demo: App = .{};
    _ = try app.open(&demo, .{ .title = "Tabs", .width = 480, .height = 300 });
    try app.run();
}
