//! Twelve shapes on springs, drawn by a shader (`zig build run-animations`).
//! They make way for the pointer. A click sends them from a grid to a ring and
//! back, one after the other, and Space makes them jump and change colour. The
//! shader is `shaders/animations.zig`.
const std = @import("std");
const z = @import("zer0");
const fx = @import("shaders/effects.zig");
const shader = @import("shaders/animations.zig");
const s = z.style;

pub fn main(init: std.process.Init) !void {
    var app = z.Application.init(init.gpa, .{ .app_id = "zer0-animations" });
    defer app.deinit();

    var animations: Animations = .{ .material = try app.registerMaterial(.{
        .fragment = &spirv,
        .uniform_size = @sizeOf(shader.Uniforms),
    }) };
    _ = try app.open(&animations, .{ .title = "Animations", .width = 960, .height = 680 });
    try app.run();
}

const spirv align(4) = @embedFile("animations.spv").*;
const count = shader.count;

/// Places are shares of the width and height, so they fit any window.
const Shape = struct {
    x: fx.Spring = .{},
    y: fx.Spring = .{},
    /// Follows the shape.
    trail_x: fx.Spring = .{},
    trail_y: fx.Spring = .{},
    jump: fx.Spring = .{},
    home: fx.Vec2 = .{ 0, 0 },
    /// Where it lives once `leaves_in` is over.
    next_home: fx.Vec2 = .{ 0, 0 },
    /// Seconds. 0 is not waiting.
    leaves_in: f32 = 0,
    jumps_in: f32 = 0,

    fn place(at: fx.Vec2) Shape {
        return .{
            .x = .at(at[0]),
            .y = .at(at[1]),
            .trail_x = .at(at[0]),
            .trail_y = .at(at[1]),
            .home = at,
            .next_home = at,
        };
    }

    fn advance(self: *Shape, seconds: f32, push: fx.Vec2) bool {
        if (ends(&self.leaves_in, seconds)) self.home = self.next_home;
        if (ends(&self.jumps_in, seconds)) self.jump.value = 1.1;
        self.x.target = self.home[0] + push[0];
        self.y.target = self.home[1] + push[1];
        self.trail_x.target = self.x.value;
        self.trail_y.target = self.y.value;
        var moving = self.leaves_in > 0 or self.jumps_in > 0;
        for ([_]*fx.Spring{
            &self.x,       &self.y,
            &self.trail_x, &self.trail_y,
            &self.jump,
        }) |spring| {
            if (spring.advance(seconds)) moving = true;
        }
        return moving;
    }

    /// Whether this wait is over now.
    fn ends(wait: *f32, seconds: f32) bool {
        if (wait.* == 0) return false;
        wait.* = @max(0, wait.* - seconds);
        return wait.* == 0;
    }
};

const Animations = struct {
    const UI = z.UI(Animations);

    material: z.MaterialId,
    window: ?*z.Window = null,
    shapes: [count]Shape = undefined,
    ring: bool = false,
    hue: fx.Spring = .{},
    pointer: ?fx.Vec2 = null,
    /// When the springs moved last. Null while they rest.
    moved: ?u64 = null,

    pub fn onOpen(self: *Animations, window: *z.Window) void {
        self.window = window;
        for (&self.shapes, 0..) |*shape, i| shape.* = .place(self.home(i));
    }

    /// The ring depends on the shape of the window.
    pub fn onEvent(self: *Animations, event: z.WindowEvent) void {
        if (event.data != .resized) return;
        for (&self.shapes, 0..) |*shape, i| {
            shape.next_home = self.home(i);
            if (shape.leaves_in == 0) shape.home = shape.next_home;
        }
        self.start();
    }

    pub fn view(self: *const Animations, ui: *UI) UI.Node {
        return ui.col(.{
            .style = s.fill(),
            .shortcuts = &.{.{ .key = .space, .onPress = jump }},
            .pointer = .{ .onDown = press, .onMove = point, .onLeave = leave },
            .children = &.{ui.material(.{
                .material = self.material,
                .uniforms = .of(&self.uniforms()),
                .style = s.fill(),
            })},
        });
    }

    fn uniforms(self: *const Animations) shader.Uniforms {
        const pointer = self.pointer orelse fx.splat2(-10);
        var out: shader.Uniforms = .{
            .pointer_x = pointer[0],
            .pointer_y = pointer[1],
            .ring = if (self.ring) 1 else 0,
            .shapes = undefined,
        };
        for (&out.shapes, &self.shapes, 0..) |*to, *shape, i| to.* = .{
            .x = shape.x.value,
            .y = shape.y.value,
            .follower_x = shape.trail_x.value,
            .follower_y = shape.trail_y.value,
            .scale = 1 + shape.jump.value * 0.75,
            .hue = fx.fract(share(i) + self.hue.value),
        };
        return out;
    }

    fn share(i: usize) f32 {
        return @as(f32, @floatFromInt(i)) / count;
    }

    /// Width and height.
    fn extent(self: *const Animations) fx.Vec2 {
        const size = self.window.?.size();
        return .{ @max(1, size.width), @max(1, size.height) };
    }

    fn home(self: *const Animations, i: usize) fx.Vec2 {
        if (!self.ring) {
            const column: f32 = @floatFromInt(i % 4);
            const row: f32 = @floatFromInt(i / 4);
            return .{ 0.22 + column * 0.187, 0.30 + row * 0.20 };
        }
        const size = self.extent();
        const angle = (share(i) * 2 - 0.5) * fx.pi;
        const radius = @reduce(.Min, size) * 0.32 * (1 + 0.10 * @sin(angle * 2));
        const way: fx.Vec2 = .{ @cos(angle), @sin(angle) };
        return fx.splat2(0.5) + fx.splat2(radius) * way / size;
    }

    fn press(self: *Animations, _: z.PointerInfo) void {
        self.ring = !self.ring;
        for (&self.shapes, 0..) |*shape, i| {
            const turn = if (self.ring) i else count - 1 - i;
            shape.next_home = self.home(i);
            shape.leaves_in = 0.001 + @as(f32, @floatFromInt(turn)) * 0.036;
        }
        self.start();
    }

    fn jump(self: *Animations) void {
        self.hue.target += 0.19;
        for (&self.shapes, 0..) |*shape, i| {
            shape.jumps_in = 0.001 + @as(f32, @floatFromInt(i)) * 0.028;
        }
        self.start();
    }

    fn point(self: *Animations, pointer: z.PointerInfo) void {
        self.pointer = fx.Vec2{ pointer.x, pointer.y } / self.extent();
        self.start();
    }

    fn leave(self: *Animations, _: z.PointerInfo) void {
        self.pointer = null;
        self.start();
    }

    /// Move the springs every frame until they rest.
    fn start(self: *Animations) void {
        if (self.moved != null) return;
        self.moved = self.window.?.now();
        self.window.?.app.every(self, .move, 8, move);
    }

    fn move(self: *Animations) void {
        const now = self.window.?.now();
        const seconds = @as(f32, @floatFromInt(now - self.moved.?)) / 1000;
        self.moved = now;
        var moving = self.hue.advance(seconds);
        for (&self.shapes) |*shape| {
            if (shape.advance(seconds, self.push(shape))) moving = true;
        }
        if (moving) return;
        self.moved = null;
        self.window.?.app.cancel(self, .move);
    }

    /// How far the pointer moves a shape out of its way.
    fn push(self: *const Animations, shape: *const Shape) fx.Vec2 {
        const pointer = self.pointer orelse return fx.splat2(0);
        const size = self.extent();
        const reach = @reduce(.Min, size) * 0.22;
        const away = (fx.Vec2{ shape.x.value, shape.y.value } - pointer) * size;
        const distance = fx.length2(away);
        if (distance >= reach or distance < 0.001) return fx.splat2(0);
        const force = fx.squared(1 - distance / reach) * 0.055;
        return away * fx.splat2(force / distance);
    }
};
