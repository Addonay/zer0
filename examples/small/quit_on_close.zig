//! Two windows, and a program that ends with the last of them
//! (`zig build run-quit-on-close`). Ctrl+W closes one, Ctrl+Q both.
const std = @import("std");
const zer0 = @import("zer0");

const Page = struct {
    pub const Action = enum { close, quit };

    number: usize,
    window: ?*zer0.AppWindow = null,

    pub fn initWith(_: std.mem.Allocator, _: *zer0.Graph, number: usize) !Page {
        return .{ .number = number };
    }

    pub fn onWindowOpen(self: *Page, window: *zer0.AppWindow) !void {
        self.window = window;
    }

    pub fn view(self: *Page, v: *zer0.View(Action)) !void {
        var page = try v.column(.page, .{ .width = .fill, .height = .fill, .align_items = .center, .justify_content = .center, .gap = 12 });
        var buf: [32]u8 = undefined;
        try page.label(.name, try std.fmt.bufPrint(&buf, "Window {d}", .{self.number}), .{ .font_size = 20 });
        try page.button(.close, .{ .label = "Close  (Ctrl+W)", .variant = .secondary, .activate = .close });
        try page.button(.quit, .{ .label = "Quit  (Ctrl+Q)", .variant = .quiet, .activate = .quit });
    }

    pub fn onKeyEvent(self: *Page, ev: zer0.KeyEvent) !bool {
        if (!ev.down or !ev.ctrl) return false;
        try self.onAction(switch (ev.code) {
            .key_w => .close,
            .key_q => .quit,
            else => return false,
        });
        return true;
    }

    pub fn onAction(self: *Page, act: Action) !void {
        const window = self.window orelse return;
        switch (act) {
            .close => window.close(),
            .quit => window.application.quit(),
        }
    }
};

pub fn main(init: std.process.Init) !void {
    const application = try zer0.Application.init(init.gpa, init.io, .{ .app_id = "zer0-quit-on-close" });
    defer application.deinit();
    for (1..3) |n| _ = try application.open(Page, n, .{ .title = "Quit on close", .app_id = "zer0-quit-on-close", .width = 340, .height = 220 });
    // Returns when no window is left.
    try application.run();
}
