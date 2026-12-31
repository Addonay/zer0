//! A stopwatch: `every` sends an action until it is cancelled.
const std = @import("std");
const zer0 = @import("zer0");

pub const App = struct {
    pub const Action = enum { tick, toggle, reset };

    ui: ?zer0.Ui(Action) = null,
    timer: zer0.Cell(?zer0.TimerId),
    tenths: zer0.Cell(u32),

    pub fn init(graph: *zer0.Graph) !App {
        return .{ .timer = try .create(graph, null), .tenths = try .create(graph, 0) };
    }

    pub fn onStart(self: *App, handle: zer0.Ui(Action)) !void {
        self.ui = handle;
    }

    pub fn view(self: *App, v: *zer0.View(Action)) !void {
        const tenths = try v.read(self.tenths);
        const running = try v.read(self.timer) != null;
        var buf: [16]u8 = undefined;
        var page = try v.column(.page, .{ .width = .fill, .height = .fill, .gap = 12, .align_items = .center, .justify_content = .center });
        try page.label(.time, try std.fmt.bufPrint(&buf, "{d}.{d}", .{ tenths / 10, tenths % 10 }), .{ .font_size = 48, .features = &.{.{ .tag = "tnum".* }} });
        var row = try page.row(.row, .{ .gap = 8 });
        try row.button(.toggle, .{ .label = if (running) "Stop" else "Start", .activate = .toggle });
        try row.button(.reset, .{ .label = "Reset", .variant = .quiet, .activate = .reset });
    }

    pub fn onAction(self: *App, action: Action) !void {
        const ui = self.ui orelse return;
        switch (action) {
            .tick => try self.tenths.set(try self.tenths.get() + 1),
            .toggle => if (try self.timer.get()) |id| {
                ui.cancel(id);
                try self.timer.set(null);
            } else try self.timer.set(ui.every(100, .tick)),
            .reset => try self.tenths.set(0),
        }
    }
};

pub const main = zer0.entry(App, .{ .title = "Timer", .width = 480, .height = 300 });
