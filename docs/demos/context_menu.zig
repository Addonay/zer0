//! Right-click the panel, or press the menu key while it has the focus.
const std = @import("std");
const z = @import("zer0");
const s = z.style;

pub const App = struct {
    const UI = z.UI(App);

    color: u24 = 0x3e63dd,

    pub fn view(self: *const App, ui: *UI) UI.Node {
        return ui.col(.{ .style = s.fill().center(), .children = &.{
            ui.button(.{
                .label = "Right-click here",
                .variant = .bare,
                .motion = .{ .animate = .{} },
                .menu = &.{
                    self.choice(ui, "Blue", 0x3e63dd),
                    self.choice(ui, "Green", 0x2b9a66),
                    self.choice(ui, "Orange", 0xcc4e00),
                },
                .style = s.wPx(300).hPx(150).center()
                    .rounded(.xl2).bg(.hex(self.color))
                    .fg(.white).font(.semibold),
            }),
        } });
    }

    fn choice(self: *const App, ui: *UI, name: []const u8, color: u24) UI.MenuItem {
        return .{
            .label = name,
            .checked = self.color == color,
            .onClick = ui.bind(paint, color),
        };
    }

    fn paint(self: *App, color: u24) void {
        self.color = color;
    }
};

pub fn main(init: std.process.Init) !void {
    var app = z.Application.init(init.gpa, .{});
    defer app.deinit();

    var demo: App = .{};
    _ = try app.open(&demo, .{ .title = "Context menu", .width = 480, .height = 300 });
    try app.run();
}
