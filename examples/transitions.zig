//! One view that turns into another, drawn by a shader
//! (`zig build run-transitions`). Click anywhere or press Space to turn day
//! into night. A click on the way turns back from where it is. The shader is
//! `shaders/transitions.zig`.
const std = @import("std");
const z = @import("zer0");
const fx = @import("shaders/effects.zig");
const shader = @import("shaders/transitions.zig");
const s = z.style;

pub fn main(init: std.process.Init) !void {
    var app = z.Application.init(init.gpa, .{ .app_id = "zer0-transitions" });
    defer app.deinit();

    var postcard: Postcard = .{ .material = try app.registerMaterial(.{
        .fragment = &spirv,
        .uniform_size = @sizeOf(shader.Uniforms),
    }) };
    _ = try app.open(&postcard, .{ .title = "Day and night", .width = 960, .height = 680 });
    try app.run();
}

const spirv align(4) = @embedFile("transitions.spv").*;

const Postcard = struct {
    const UI = z.UI(Postcard);

    material: z.MaterialId,
    window: ?*z.Window = null,
    /// When the springs moved last. Null while they rest.
    moved: ?u64 = null,
    night: fx.Spring = .{},
    near: fx.Spring = .{},
    press: fx.Spring = .{},
    x: fx.Spring = .{},
    y: fx.Spring = .{},

    pub fn onOpen(self: *Postcard, window: *z.Window) void {
        self.window = window;
    }

    pub fn view(self: *const Postcard, ui: *UI) UI.Node {
        return ui.col(.{
            .style = s.fill(),
            .shortcuts = &.{.{ .key = .space, .onPress = turn }},
            .pointer = .{ .onDown = pressed, .onMove = point, .onLeave = leave },
            .children = &.{ui.material(.{
                .material = self.material,
                .uniforms = .of(&shader.Uniforms{
                    .pointer_x = self.x.value,
                    .pointer_y = self.y.value,
                    .night = self.night.value,
                    .near = self.near.value,
                    .press = self.press.value,
                }),
                .style = s.fill(),
            })},
        });
    }

    fn point(self: *Postcard, pointer: z.PointerInfo) void {
        const size = self.window.?.size();
        const extent: fx.Vec2 = .{ size.width, size.height };
        const from = fx.Vec2{ pointer.x, pointer.y } - extent * fx.splat2(0.5);
        const at = from / extent * fx.splat2(2);
        self.x.target = at[0];
        self.y.target = at[1];

        const panel: shader.Box = .panel(self.night.value);
        const unit = fx.splat2(@min(extent[0], extent[1]));
        const away = @abs(from - panel.middle * unit) - panel.half * unit;
        self.near.target = if (@reduce(.Max, away) < 24) 1 else 0;
        self.start();
    }

    fn leave(self: *Postcard, _: z.PointerInfo) void {
        self.x.target = 0;
        self.y.target = 0;
        self.near.target = 0;
        self.start();
    }

    fn pressed(self: *Postcard, _: z.PointerInfo) void {
        self.press.value = 1;
        self.turn();
    }

    fn turn(self: *Postcard) void {
        self.night.target = 1 - self.night.target;
        self.start();
    }

    /// Move the springs every frame until they rest.
    fn start(self: *Postcard) void {
        if (self.moved != null) return;
        self.moved = self.window.?.now();
        self.window.?.app.every(self, .move, 8, move);
    }

    fn move(self: *Postcard) void {
        const now = self.window.?.now();
        const seconds = @as(f32, @floatFromInt(now - self.moved.?)) / 1000;
        self.moved = now;
        var moving = false;
        for ([_]*fx.Spring{
            &self.night, &self.near, &self.press, &self.x, &self.y,
        }) |spring| {
            if (spring.advance(seconds)) moving = true;
        }
        if (moving) return;
        self.moved = null;
        self.window.?.app.cancel(self, .move);
    }
};
