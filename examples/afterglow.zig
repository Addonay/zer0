//! A card drawn by a shader (`zig build run`). It tilts after the pointer, and
//! a click or Space brings it nearer. The shader is
//! `shaders/afterglow.zig`.
const std = @import("std");
const z = @import("zer0");
const fx = @import("shaders/effects.zig");
const shader = @import("shaders/afterglow.zig");
const s = z.style;

pub fn main(init: std.process.Init) !void {
    var app = z.Application.init(init.gpa, .{ .app_id = "zer0-afterglow" });
    defer app.deinit();

    var afterglow: Afterglow = .{ .material = try app.registerMaterial(.{
        .fragment = &spirv,
        .uniform_size = @sizeOf(shader.Uniforms),
    }) };
    _ = try app.open(&afterglow, .{ .title = "Afterglow", .width = 960, .height = 680 });
    try app.run();
}

const spirv align(4) = @embedFile("afterglow.spv").*;

const Afterglow = struct {
    const UI = z.UI(Afterglow);

    material: z.MaterialId,
    window: ?*z.Window = null,
    /// When the springs moved last. Null while they rest.
    moved: ?u64 = null,
    x: fx.Spring = .{},
    y: fx.Spring = .{},
    zoom: fx.Spring = .{},

    pub fn onOpen(self: *Afterglow, window: *z.Window) void {
        self.window = window;
    }

    pub fn view(self: *const Afterglow, ui: *UI) UI.Node {
        return ui.col(.{
            .style = s.fill(),
            .shortcuts = &.{.{ .key = .space, .onPress = toggle }},
            .pointer = .{ .onDown = press, .onMove = point, .onLeave = leave },
            .children = &.{ui.material(.{
                .material = self.material,
                .uniforms = .of(&shader.Uniforms{
                    .tilt_x = self.x.value,
                    .tilt_y = self.y.value,
                    .zoom = self.zoom.value,
                }),
                .style = s.fill(),
            })},
        });
    }

    /// Where on the card this is, from -1 to 1. Null is beside it.
    fn onCard(self: *const Afterglow, pointer: z.PointerInfo) ?fx.Vec2 {
        const size = self.window.?.size();
        const window: fx.Vec2 = .{ size.width, size.height };
        const half = shader.cardSize(window) * fx.splat2(0.5);
        const at = (fx.Vec2{ pointer.x, pointer.y } - window * fx.splat2(0.5)) / half;
        return if (@reduce(.Max, @abs(at)) <= 1) at else null;
    }

    fn point(self: *Afterglow, pointer: z.PointerInfo) void {
        const at = self.onCard(pointer) orelse fx.splat2(0);
        self.x.target = at[0];
        self.y.target = at[1];
        self.start();
    }

    fn leave(self: *Afterglow, _: z.PointerInfo) void {
        self.x.target = 0;
        self.y.target = 0;
        self.start();
    }

    fn press(self: *Afterglow, pointer: z.PointerInfo) void {
        if (self.onCard(pointer) != null) self.toggle();
    }

    fn toggle(self: *Afterglow) void {
        self.zoom.target = 1 - self.zoom.target;
        self.start();
    }

    /// Move the springs every frame until they rest.
    fn start(self: *Afterglow) void {
        if (self.moved != null) return;
        self.moved = self.window.?.now();
        self.window.?.app.every(self, .move, 8, move);
    }

    fn move(self: *Afterglow) void {
        const now = self.window.?.now();
        const seconds = @as(f32, @floatFromInt(now - self.moved.?)) / 1000;
        self.moved = now;
        var moving = false;
        for ([_]*fx.Spring{ &self.x, &self.y, &self.zoom }) |spring| {
            if (spring.advance(seconds)) moving = true;
        }
        if (moving) return;
        self.moved = null;
        self.window.?.app.cancel(self, .move);
    }
};
