//! How hard a pen presses (`zig build run-pressure`). Draw on the panel with a
//! tablet: the dot grows with the pressure. A mouse has none and shows zero.
const std = @import("std");
const zer0 = @import("zer0");

const Pressure = struct {
    pub const Action = union(enum) { pointer: zer0.ui.view.PointerInfo };

    at: zer0.Cell(zer0.ui.view.PointerInfo),

    pub fn init(graph: *zer0.Graph) !Pressure {
        return .{ .at = try .create(graph, .{}) };
    }

    pub fn view(self: *Pressure, v: *zer0.View(Action)) !void {
        const p = try v.read(self.at);
        var page = try v.column(.page, .{ .width = .fill, .height = .fill, .padding = .all(24), .gap = 14 });
        var buf: [64]u8 = undefined;
        try page.label(.source, try std.fmt.bufPrint(&buf, "{t}, {s}", .{ p.source, if (p.buttons != 0) "pressed" else "not pressed" }), .{});
        try page.progress(.amount, .{ .value = .val(p.pressure), .width = .fill, .accessible_name = "Pressure" });
        try page.label(.value, try std.fmt.bufPrint(&buf, "Pressure {d:.2}", .{p.pressure}), .{ .color = .theme(.muted) });
        var pad = try page.panel(.pad, .{ .flex_grow = 1, .width = .fill, .corner_radius = 10, .background = .theme(.surface), .clip = .rounded, .cursor = .crosshair });
        if (p.buttons != 0) {
            const r = 6 + 40 * p.pressure;
            _ = try pad.panel(.dot, .{ .position = .absolute, .inset = .{ .left = p.x - r, .top = p.y - r }, .width = .{ .px = r * 2 }, .height = .{ .px = r * 2 }, .corner_radius = r, .background = .theme(.accent), .pointer_transparent = true });
        }
        try page.on(.{ .pointer_down = .to(.pointer), .pointer_move = .to(.pointer), .pointer_up = .to(.pointer) });
    }

    pub fn onAction(self: *Pressure, act: Action) !void {
        try self.at.set(act.pointer);
    }
};

pub const main = zer0.entry(Pressure, .{ .title = "Pressure", .app_id = "zer0-pressure", .width = 480, .height = 380 });
