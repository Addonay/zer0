//! State that outlives its window (`zig build run-move-between-windows`). The
//! button opens a new window, hands it the counter and closes the old one; the
//! counter keeps ticking.
const std = @import("std");
const zer0 = @import("zer0");

/// Made in `main`, before any window, so it belongs to none of them.
const Counter = struct {
    ticks: zer0.Cell(u32),
    moves: zer0.Cell(u32),
};

const options: zer0.WindowOptions = .{ .title = "Move between windows", .app_id = "zer0-move-between-windows", .width = 380, .height = 220 };

const Holder = struct {
    pub const Action = enum { tick, move };

    counter: *Counter,
    window: ?*zer0.AppWindow = null,

    pub fn initWith(_: std.mem.Allocator, _: *zer0.Graph, counter: *Counter) !Holder {
        return .{ .counter = counter };
    }

    pub fn onWindowOpen(self: *Holder, window: *zer0.AppWindow) !void {
        self.window = window;
    }

    /// The timer belongs to the window, and stops with it.
    pub fn onStart(_: *Holder, ui: zer0.Ui(Action)) !void {
        _ = ui.every(1000, .tick);
    }

    pub fn view(self: *Holder, v: *zer0.View(Action)) !void {
        var page = try v.column(.page, .{ .width = .fill, .height = .fill, .align_items = .center, .justify_content = .center, .gap = 12 });
        var buf: [48]u8 = undefined;
        try page.label(.ticks, try std.fmt.bufPrint(&buf, "{d} seconds", .{try v.read(self.counter.ticks)}), .{ .font_size = 24 });
        try page.label(.moves, try std.fmt.bufPrint(&buf, "Moved {d} times", .{try v.read(self.counter.moves)}), .{ .color = .theme(.muted) });
        try page.button(.move, .{ .label = "Move to a new window", .activate = .move });
    }

    pub fn onAction(self: *Holder, act: Action) !void {
        switch (act) {
            .tick => try self.counter.ticks.set(try self.counter.ticks.get() + 1),
            .move => {
                const window = self.window orelse return;
                try self.counter.moves.set(try self.counter.moves.get() + 1);
                _ = try window.application.open(Holder, self.counter, options);
                window.close();
            },
        }
    }
};

pub fn main(init: std.process.Init) !void {
    const application = try zer0.Application.init(init.gpa, init.io, .{ .app_id = "zer0-move-between-windows" });
    defer application.deinit();
    var counter: Counter = .{ .ticks = try .create(application.graph, 0), .moves = try .create(application.graph, 0) };
    _ = try application.open(Holder, &counter, options);
    try application.run();
}
