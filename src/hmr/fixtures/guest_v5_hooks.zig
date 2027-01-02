//! Hot reload fixture: what an app does when its window opens, timers, and the
//! events of the desktop.
const std = @import("std");
const z = @import("zer0");
const s = z.style;

pub fn main(init: std.process.Init) !void {
    var app = z.Application.init(init.gpa, .{});
    defer app.deinit();
    var fixture: Fixture = .{ .app = &app };
    _ = try app.open(&fixture, .{ .title = "Hot reload fixture", .width = 480, .height = 360 });
    try app.run();
}

const Fixture = struct {
    const UI = z.UI(Fixture);
    pub const Key = enum { banner, count, opened, ticks, moved, frames };

    app: *z.Application,
    count: i64 = 0,
    opened: i64 = 0,
    ticks: i64 = 0,
    moved_x: f32 = 0,
    frames: i64 = 0,

    pub fn onOpen(self: *Fixture, _: *z.Window) void {
        self.opened += 1;
        self.count += 1000;
        self.app.after(self, .tick, 30, tick);
    }

    pub fn onEvent(self: *Fixture, event: z.WindowEvent) void {
        switch (event.data) {
            .moved => |place| self.moved_x = @floatFromInt(@as(i32, @intFromFloat(place.x))),
            else => {},
        }
    }

    pub fn onFrame(self: *Fixture) void {
        self.frames += 1;
    }

    fn tick(self: *Fixture) void {
        self.ticks += 1;
    }

    pub fn view(self: *const Fixture, ui: *UI) UI.Node {
        return ui.col(.{ .style = s.fill().p(3).gap(2), .children = &.{
            ui.text(.{ .key = .banner, .value = "v5-hooks" }),
            ui.text(.{ .key = .count, .value = ui.fmt("{d}", .{self.count}) }),
            ui.text(.{ .key = .opened, .value = ui.fmt("{d}", .{self.opened}) }),
            ui.text(.{ .key = .ticks, .value = ui.fmt("{d}", .{self.ticks}) }),
            ui.text(.{ .key = .moved, .value = ui.fmt("{d}", .{self.moved_x}) }),
            ui.text(.{ .key = .frames, .value = ui.fmt("{d}", .{self.frames}) }),
        } });
    }
};
