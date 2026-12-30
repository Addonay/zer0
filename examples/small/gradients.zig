//! Gradients (`zig build run-gradients`): directions, hard and soft stops,
//! the three kinds, and one painted on a shape.
const std = @import("std");
const zer0 = @import("zer0");

const red = 0xe5484d;
const green = 0x46a758;
const blue = 0x3e63dd;
const yellow = 0xffd60a;
const white = 0xffffff;

/// A two-colour linear gradient's start and end across the box, at `degrees`
/// clockwise from pointing up, as in CSS.
fn axisOf(degrees: f32) [4]f32 {
    const a = std.math.degreesToRadians(degrees);
    const x = @sin(a) / 2;
    const y = -@cos(a) / 2;
    return .{ 0.5 - x, 0.5 - y, 0.5 + x, 0.5 + y };
}

const Gradients = struct {
    pub const Action = enum { none };
    const View = zer0.View(Action);

    pub fn init(_: *zer0.Graph) !Gradients {
        return .{};
    }

    fn box(row: *View, key: usize, kind: @FieldType(zer0.Gradient, "kind"), axis: [4]f32, stops: []const struct { f32, u24 }) !void {
        var all: [8]zer0.GradientStop = undefined;
        for (stops, all[0..stops.len]) |s, *out| out.* = .{ .position = s[0], .color = .val(.rgbHex(s[1], 1)) };
        _ = try row.panel(key, .{ .flex_grow = 1, .corner_radius = 12, .gradient = .{ .kind = kind, .axis = axis, .stops = all[0..stops.len] } });
    }

    pub fn view(_: *Gradients, v: *View) !void {
        var page = try v.column(.page, .{ .width = .fill, .height = .fill, .padding = .all(20), .gap = 12 });
        var corners = try page.row(.corners, .{ .gap = 12, .flex_grow = 1 });
        try box(&corners, 0, .linear, axisOf(45), &.{ .{ 0, red }, .{ 1, blue } });
        try box(&corners, 1, .linear, axisOf(135), &.{ .{ 0, red }, .{ 1, green } });
        try box(&corners, 2, .linear, axisOf(225), &.{ .{ 0, green }, .{ 1, blue } });
        try box(&corners, 3, .linear, axisOf(315), &.{ .{ 0, green }, .{ 1, yellow } });
        var sides = try page.row(.sides, .{ .gap = 12, .flex_grow = 1 });
        try box(&sides, 0, .linear, axisOf(0), &.{ .{ 0, red }, .{ 1, white } });
        try box(&sides, 1, .linear, axisOf(90), &.{ .{ 0, blue }, .{ 1, white } });
        try box(&sides, 2, .linear, axisOf(180), &.{ .{ 0, green }, .{ 1, white } });
        try box(&sides, 3, .linear, axisOf(270), &.{ .{ 0, yellow }, .{ 1, white } });
        var stops = try page.row(.stops, .{ .gap = 12, .flex_grow = 1 });
        // Two stops at one place make a hard edge.
        try box(&stops, 0, .linear, axisOf(90), &.{ .{ 0.5, blue }, .{ 0.5, red } });
        try box(&stops, 1, .linear, axisOf(90), &.{ .{ 0, red }, .{ 0.25, yellow }, .{ 0.5, green }, .{ 0.75, blue }, .{ 1, red } });
        var kinds = try page.row(.kinds, .{ .gap = 12, .flex_grow = 1 });
        try box(&kinds, 0, .radial, .{ 0.5, 0.5, 0.6, 0 }, &.{ .{ 0, yellow }, .{ 1, red } });
        try box(&kinds, 1, .conic, .{ 0.5, 0.5, 0, 0 }, &.{ .{ 0, red }, .{ 0.33, green }, .{ 0.66, blue }, .{ 1, red } });
        try kinds.canvasWith(.shape, .{ .flex_grow = 1, .paint_fn = shape, .accessible_name = "A shape with a gradient" });
    }

    fn shape(_: ?*anyopaque, list: *zer0.PaintList) anyerror!void {
        const w = list.clip_bounds.size.width;
        const h = list.clip_bounds.size.height;
        var p = list.path();
        try p.moveTo(0, h);
        try p.lineTo(w * 0.2, h * 0.1);
        try p.lineTo(w * 0.8, h * 0.1);
        try p.lineTo(w, h);
        try p.close();
        try list.fill(p.end(), .{ .linear = .{ .start = .init(0, 0), .end = .init(0, h), .stops = &.{
            .{ .position = 0, .color = .rgbHex(red, 1) },
            .{ .position = 1, .color = .rgbHex(blue, 1) },
        } } }, .nonzero);
    }

    pub fn onAction(_: *Gradients, _: Action) !void {}
};

pub const main = zer0.entry(Gradients, .{ .title = "Gradients", .app_id = "zer0-gradients", .width = 720, .height = 560 });
