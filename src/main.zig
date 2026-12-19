const std = @import("std");
const z = @import("zer0");

pub fn main(init: std.process.Init) !void {
    var args = init.minimal.args.iterate();
    _ = args.next();
    var smoke = false;
    while (args.next()) |arg| {
        if (std.mem.eql(u8, arg, "--smoke")) smoke = true else return error.UnknownOption;
    }
    var card = Card{ .center = try z.Center.init(init.gpa) };
    defer card.center.deinit();
    try z.runSurface(init.gpa, init.io, .{
        .title = "zer0  /  Afterglow",
        .frame_limit = if (smoke) 3 else null,
    }, &card);
}

/// Example scene. Input is logical, shader uniforms are physical.
const Card = struct {
    pub const fragment align(4) = @embedFile("renderer/card.frag.spv").*;
    pub const Uniforms = extern struct { box: [4]f32, motion: [4]f32 };
    center: z.Center,
    pointer: ?z.Point = null,
    rect: z.Rect = undefined,
    x: z.Spring = .{},
    y: z.Spring = .{},
    zoom: z.Spring = .{},

    fn point(self: *Card) void {
        const target = if (self.pointer) |p| self.rect.normalized(p) else null;
        self.x.target = if (target) |t| t.x else 0;
        self.y.target = if (target) |t| t.y else 0;
    }

    pub fn event(self: *Card, input: z.SurfaceEvent) !void {
        switch (input) {
            .resize => |size| {
                const h = @min(size.height * 0.76, size.width * 1.1, 510);
                self.rect = try self.center.compute(size, .{ .width = h * 5 / 7, .height = h });
                self.point();
            },
            .pointer => |pos| {
                self.pointer = pos;
                self.point();
            },
            .press => if (self.pointer != null and self.rect.contains(self.pointer.?)) {
                self.zoom.target = 1 - self.zoom.target;
            },
            .space => self.zoom.target = 1 - self.zoom.target,
        }
    }
    pub fn advance(self: *Card, dt: f64) bool {
        const x = self.x.advance(dt);
        const y = self.y.advance(dt);
        const zoom = self.zoom.advance(dt);
        return x or y or zoom;
    }

    pub fn uniforms(self: *const Card, scale: z.Point) Uniforms {
        const box = self.rect.pixels(scale);
        return .{
            .box = .{ box.origin.x, box.origin.y, @max(1, box.size.width), @max(1, box.size.height) },
            .motion = .{ @floatCast(self.x.value), @floatCast(self.y.value), @floatCast(self.zoom.value), 0 },
        };
    }
};
