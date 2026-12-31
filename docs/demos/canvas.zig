//! A chart drawn by hand. It is painted again only when its numbers change.
const std = @import("std");
const zer0 = @import("zer0");

pub const App = struct {
    pub const Action = enum { shuffle };

    seed: zer0.Cell(u32),

    pub fn init(graph: *zer0.Graph) !App {
        return .{ .seed = try .create(graph, 7) };
    }

    pub fn view(self: *App, v: *zer0.View(Action)) !void {
        var page = try v.column(.page, .{ .width = .fill, .height = .fill, .padding = .all(20), .gap = 12 });
        try page.canvasWith(.chart, .{ .width = .fill, .flex_grow = 1, .ctx = self, .paint_fn = paint, .revision = try v.read(self.seed), .role = .image, .accessible_name = "Visits this month" });
        try page.button(.shuffle, .{ .label = "Other numbers", .variant = .secondary, .align_self = .start, .activate = .shuffle });
    }

    pub fn onAction(self: *App, _: Action) !void {
        try self.seed.set(try self.seed.get() + 1);
    }

    fn paint(raw: ?*anyopaque, list: *zer0.PaintList) anyerror!void {
        const self: *App = @ptrCast(@alignCast(raw.?));
        const size = list.clip_bounds.size;
        var random = std.Random.DefaultPrng.init(try self.seed.get());
        var y: f32 = size.height * 0.6;

        var line = list.path();
        try line.moveTo(0, y);
        for (1..13) |i| {
            const x = size.width * @as(f32, @floatFromInt(i)) / 12;
            const next = std.math.clamp(y + (random.random().float(f32) - 0.55) * size.height * 0.5, 8, size.height - 8);
            const half = size.width / 24;
            try line.cubicTo(x - half, y, x - half, next, x, next);
            y = next;
        }
        const curve = line.end();
        try list.stroke(curve, .color(.rgbHex(0xf76b15, 1)), .{ .width = 3, .cap = .round, .join = .round });
        try list.fillRect(.init(0, size.height - 1, size.width, 1), .rgbHex(0x888888, 0.4), 0);
    }
};

pub const main = zer0.entry(App, .{ .title = "Canvas", .width = 480, .height = 300 });
