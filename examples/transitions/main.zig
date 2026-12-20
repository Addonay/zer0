const std = @import("std");
const z = @import("zer0");

pub fn main(init: std.process.Init) !void {
    var args = init.minimal.args.iterate();
    _ = args.next();
    var smoke = false;
    while (args.next()) |arg| {
        if (std.mem.eql(u8, arg, "--smoke")) smoke = true else return error.UnknownOption;
    }
    var demo = Morph{};
    try z.runSurface(init.gpa, init.io, .{
        .title = "zer0  /  Solstice to Nocturne",
        .frame_limit = if (smoke) 3 else null,
    }, &demo);
}

/// One shared disc and one shared panel morph between a warm daylight view
/// and a cool night view. The progress spring is retargeted mid-flight, so
/// the transition reverses without losing momentum.
const Morph = struct {
    pub const fragment align(4) = @embedFile("scene.spv").*;
    pub const Uniforms = extern struct {
        box: [4]f32,
        state: [4]f32,
        ptr: [4]f32,
    };

    viewport: z.Rect = .{ .origin = .{ .x = 0, .y = 0 }, .size = .{ .width = 1, .height = 1 } },
    pointer: ?z.Point = null,
    progress: z.Spring = .{},
    hover: z.Spring = .{},
    press: z.Spring = .{},
    px: z.Spring = .{},
    py: z.Spring = .{},

    fn panel(self: *const Morph) z.Rect {
        const w = @max(1, self.viewport.size.width);
        const h = @max(1, self.viewport.size.height);
        const m = @min(w, h);
        const t: f32 = @floatCast(self.progress.value);
        const ca = z.Point{ .x = 0.5 * w - 0.08 * m, .y = 0.5 * h + 0.14 * m };
        const cb = z.Point{ .x = 0.5 * w + 0.24 * m, .y = 0.5 * h + 0.02 * m };
        const ha = z.Point{ .x = 0.24 * m, .y = 0.105 * m };
        const hb = z.Point{ .x = 0.105 * m, .y = 0.22 * m };
        const c = z.Point{ .x = ca.x + (cb.x - ca.x) * t, .y = ca.y + (cb.y - ca.y) * t };
        const half = z.Point{ .x = ha.x + (hb.x - ha.x) * t, .y = ha.y + (hb.y - ha.y) * t };
        return .{
            .origin = .{ .x = c.x - half.x, .y = c.y - half.y },
            .size = .{ .width = half.x * 2, .height = half.y * 2 },
        };
    }

    fn aim(self: *Morph) void {
        self.hover.target = if (self.pointer) |p| blk: {
            const box = self.panel().outset(.{ .top = 24, .right = 24, .bottom = 24, .left = 24 });
            break :blk if (box.contains(p)) 1 else 0;
        } else 0;
        if (self.pointer) |p| {
            if (self.viewport.normalized(p)) |n| {
                self.px.target = n.x;
                self.py.target = n.y;
            }
        } else {
            self.px.target = 0;
            self.py.target = 0;
        }
    }

    pub fn event(self: *Morph, input: z.SurfaceEvent) !void {
        switch (input) {
            .resize => |size| {
                self.viewport = z.Rect.fromSize(size);
                self.aim();
            },
            .pointer => |pos| {
                self.pointer = pos;
                self.aim();
            },
            .press => {
                self.progress.target = 1 - self.progress.target;
                self.press.value = 1;
                self.press.velocity = 0;
                self.press.target = 0;
            },
            .space => self.progress.target = 1 - self.progress.target,
        }
    }

    pub fn advance(self: *Morph, dt: f64) bool {
        self.aim();
        const ap = self.progress.advance(dt);
        const ah = self.hover.advance(dt);
        const ar = self.press.advance(dt);
        const ax = self.px.advance(dt);
        const ay = self.py.advance(dt);
        return ap or ah or ar or ax or ay;
    }

    pub fn uniforms(self: *const Morph, scale: z.Point) Uniforms {
        const box = self.viewport.pixels(scale);
        const ptr = self.pointer orelse z.Point{ .x = -1000, .y = -1000 };
        return .{
            .box = .{ box.origin.x, box.origin.y, @max(1, box.size.width), @max(1, box.size.height) },
            .state = .{ @floatCast(self.progress.value), @floatCast(self.hover.value), @floatCast(self.press.value), 0 },
            .ptr = .{ ptr.x * scale.x, ptr.y * scale.y, @floatCast(self.px.value), @floatCast(self.py.value) },
        };
    }
};
