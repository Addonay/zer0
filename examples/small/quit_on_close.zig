//! Two windows, and a program that ends with the last of them
//! (`zig build run-quit-on-close`). Ctrl+W closes one, Ctrl+Q both.
pub fn main(init: std.process.Init) !void {
    var app = z.Application.init(init.gpa, .{ .app_id = "zer0-quit-on-close" });
    defer app.deinit();

    var pages = [_]Page{ .{ .number = 1 }, .{ .number = 2 } };
    for (&pages) |*page| {
        _ = try app.open(page, .{ .title = "Quit on close", .width = 340, .height = 220 });
    }
    // Returns when no window is left.
    try app.run();
}

const Page = struct {
    const UI = z.UI(Page);

    number: usize,
    window: ?*z.Window = null,

    pub fn onOpen(self: *Page, window: *z.Window) void {
        self.window = window;
    }

    pub fn view(self: *const Page, ui: *UI) UI.Node {
        return ui.col(.{
            .style = s.fill().center().gap(3),
            .shortcuts = &.{
                .{ .key = .key_w, .ctrl = true, .onPress = close },
                .{ .key = .key_q, .ctrl = true, .onPress = quit },
            },
            .children = &.{
                ui.text(.{
                    .value = ui.fmt("Window {d}", .{self.number}),
                    .style = s.text(.xl),
                }),
                ui.button(.{
                    .label = "Close  (Ctrl+W)",
                    .variant = .secondary,
                    .onClick = close,
                }),
                ui.button(.{ .label = "Quit  (Ctrl+Q)", .variant = .ghost, .onClick = quit }),
            },
        });
    }

    fn close(self: *Page) void {
        self.window.?.close();
    }

    fn quit(self: *Page) void {
        self.window.?.app.quit();
    }
};
const std = @import("std");
const z = @import("zer0");
const s = z.style;
