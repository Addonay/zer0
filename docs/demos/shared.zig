//! The tile flies from its place in one view to its place in the next.
const std = @import("std");
const z = @import("zer0");
const s = z.style;

pub const App = struct {
    const UI = z.UI(App);
    const colors = [_]u24{ 0x3e63dd, 0xd6409f, 0xf76b15, 0x2b9a66 };
    const names = [_][]const u8{ "Blue", "Pink", "Orange", "Green" };

    open: ?usize = null,

    pub fn view(self: *const App, ui: *UI) UI.Node {
        return ui.col(.{
            .style = s.fill().center(),
            .children = &.{if (self.open) |i| large(ui, i) else tiles(ui)},
        });
    }

    fn tiles(ui: *UI) UI.Node {
        var row = ui.beginRow(.{ .style = s.gap(3) });
        for (colors, names, 0..) |color, name, i| row.append(ui.button(.{
            .label = name,
            .variant = .bare,
            .content = .empty,
            .onClick = ui.bind(show, i),
            .motion = .{ .shared = name },
            .style = s.size(16).rounded(.xl2).bg(.hex(color)),
        }));
        return row.end();
    }

    fn large(ui: *UI, i: usize) UI.Node {
        return ui.button(.{
            .label = "Close",
            .variant = .bare,
            .onClick = close,
            .motion = .{ .shared = names[i] },
            .style = s.wPx(300).hPx(180).p(4.5).items(.start)
                .rounded(.xl3).bg(.hex(colors[i])),
            .content = ui.box(.{
                .motion = .{ .enter = .{ .duration_ms = 300, .delay_ms = 150 } },
                .children = &.{
                    ui.text(.{ .value = "Press to go back", .style = s.fg(.white) }),
                },
            }),
        });
    }

    fn show(self: *App, index: usize) void {
        self.open = index;
    }

    fn close(self: *App) void {
        self.open = null;
    }
};

pub fn main(init: std.process.Init) !void {
    var app = z.Application.init(init.gpa, .{});
    defer app.deinit();

    var demo: App = .{};
    _ = try app.open(&demo, .{ .title = "Shared", .width = 480, .height = 300 });
    try app.run();
}
