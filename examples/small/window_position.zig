//! Windows placed on each display (`zig build run-window-position`): one in
//! every corner and one in the middle, each naming its display. X11 lets an
//! app place its windows; Wayland does not, and the compositor puts them
//! where it likes.
const std = @import("std");
const zer0 = @import("zer0");

const width = 260;
const height = 150;
const margin = 24;

const Place = struct { corner: []const u8, display: []const u8, bounds: zer0.os.LogicalRect, x: f32, y: f32 };

const Placed = struct {
    pub const Action = enum { quit };

    place: Place,
    window: ?*zer0.AppWindow = null,

    pub fn initWith(_: std.mem.Allocator, _: *zer0.Graph, place: Place) !Placed {
        return .{ .place = place };
    }

    pub fn onWindowOpen(self: *Placed, window: *zer0.AppWindow) !void {
        self.window = window;
        window.window.setPosition(.{ .x = self.place.x, .y = self.place.y });
    }

    pub fn view(self: *Placed, v: *zer0.View(Action)) !void {
        const p = self.place;
        var page = try v.column(.page, .{ .width = .fill, .height = .fill, .padding = .all(16), .gap = 6, .align_items = .start });
        try page.label(.corner, p.corner, .{ .font_size = 17, .weight = 600 });
        var buf: [96]u8 = undefined;
        try page.label(.display, try std.fmt.bufPrint(&buf, "{s}, {d:.0} x {d:.0}", .{ if (p.display.len > 0) p.display else "Display", p.bounds.width, p.bounds.height }), .{ .color = .theme(.muted) });
        try page.label(.at, try std.fmt.bufPrint(&buf, "Asked for {d:.0}, {d:.0}", .{ p.x, p.y }), .{ .color = .theme(.muted) });
        try page.button(.quit, .{ .label = "Close all", .variant = .quiet, .activate = .quit });
    }

    pub fn onAction(self: *Placed, _: Action) !void {
        if (self.window) |w| w.application.quit();
    }
};

pub fn main(init: std.process.Init) !void {
    const application = try zer0.Application.init(init.gpa, init.io, .{ .app_id = "zer0-window-position" });
    defer application.deinit();
    for (application.platform.displays()) |d| {
        // Without panels and docks, when the desktop says where they are.
        const area = if (d.work_area.width > 0) d.work_area else d.bounds;
        const left = area.x + margin;
        const top = area.y + margin;
        const right = area.x + area.width - width - margin;
        const bottom = area.y + area.height - height - margin;
        const places = [_]struct { []const u8, f32, f32 }{
            .{ "Top left", left, top },
            .{ "Top right", right, top },
            .{ "Middle", (left + right) / 2, (top + bottom) / 2 },
            .{ "Bottom left", left, bottom },
            .{ "Bottom right", right, bottom },
        };
        for (places) |p| {
            _ = try application.open(Placed, Place{ .corner = p[0], .display = d.name, .bounds = d.bounds, .x = p[1], .y = p[2] }, .{ .title = p[0], .app_id = "zer0-window-position", .width = width, .height = height });
        }
    }
    try application.run();
}
