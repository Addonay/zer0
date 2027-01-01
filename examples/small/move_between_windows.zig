//! State that outlives its window (`zig build run-move-between-windows`). The
//! button opens a new window for the same struct and closes the old one; the
//! counter keeps ticking.
pub fn main(init: std.process.Init) !void {
    var app = z.Application.init(init.gpa, .{ .app_id = "zer0-move-between-windows" });
    defer app.deinit();

    // It belongs to `main`, and not to any of the windows that show it.
    var counter: Counter = .{};
    _ = try app.open(&counter, Counter.options);
    try app.run();
}

const Counter = struct {
    const UI = z.UI(Counter);
    const options: z.WindowOptions = .{
        .title = "Move between windows",
        .width = 380,
        .height = 220,
    };

    window: ?*z.Window = null,
    ticks: u32 = 0,
    moves: u32 = 0,

    pub fn onOpen(self: *Counter, window: *z.Window) void {
        self.window = window;
        window.app.every(self, .tick, 1000, tick);
    }

    pub fn view(self: *const Counter, ui: *UI) UI.Node {
        return ui.col(.{ .style = s.fill().center().gap(3), .children = &.{
            ui.text(.{ .value = ui.fmt("{d} seconds", .{self.ticks}), .style = s.text(.xl) }),
            ui.text(.{
                .value = ui.fmt("Moved {d} times", .{self.moves}),
                .style = s.fg(.muted),
            }),
            ui.button(.{ .label = "Move to a new window", .onClick = UI.attempt(move) }),
        } });
    }

    fn tick(self: *Counter) void {
        self.ticks += 1;
    }

    fn move(self: *Counter) !void {
        const old = self.window.?;
        self.window = try old.app.open(self, options);
        self.moves += 1;
        old.close();
    }
};
const std = @import("std");
const z = @import("zer0");
const s = z.style;
