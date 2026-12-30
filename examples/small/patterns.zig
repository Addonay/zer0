//! Diagonal stripes painted on a canvas, for "disabled" and "removed" areas
//! (`zig build run-patterns`). The stripe width, gap and colour are the
//! canvas's context.
const zer0 = @import("zer0");

const Stripes = struct {
    color: u24,
    width: f32,
    gap: f32,

    /// Lines at 45 degrees across the whole canvas. The clip keeps their ends
    /// inside the rounded corners.
    fn paint(raw: ?*anyopaque, list: *zer0.PaintList) anyerror!void {
        const s: *const Stripes = @ptrCast(@alignCast(raw.?));
        const w = list.clip_bounds.size.width;
        const h = list.clip_bounds.size.height;
        try list.pushRoundedClip(.init(0, 0, w, h), 10);
        // Across a diagonal line the step is longer by the square root of two.
        const step = (s.width + s.gap) * @sqrt(2.0);
        var x: f32 = -h;
        while (x < w) : (x += step) try list.line(.init(x, h), .init(x + h, 0), .rgbHex(s.color, 1), s.width);
        try list.popClip();
    }
};

const samples = [_]Stripes{
    .{ .color = 0xe5484d, .width = 2, .gap = 2 },
    .{ .color = 0x46a758, .width = 4, .gap = 4 },
    .{ .color = 0x3e63dd, .width = 8, .gap = 8 },
    .{ .color = 0xf5a524, .width = 1, .gap = 6 },
};

const Patterns = struct {
    pub const Action = enum { none };

    pub fn init(_: *zer0.Graph) !Patterns {
        return .{};
    }

    pub fn view(_: *Patterns, v: *zer0.View(Action)) !void {
        var page = try v.column(.page, .{ .width = .fill, .height = .fill, .padding = .all(24), .gap = 16 });
        try page.heading(.title, "Stripes", .{ .font_size = 20, .weight = 600 });
        var row = try page.row(.samples, .{ .gap = 16, .flex_grow = 1 });
        for (&samples, 0..) |*s, i| {
            try row.canvasWith(i, .{ .flex_grow = 1, .min_width = .{ .px = 60 }, .ctx = @constCast(s), .paint_fn = Stripes.paint, .corner_radius = 10, .background = .theme(.surface), .accessible_name = "Stripes" });
        }
        _ = try page.gradient(.bar, .{ .stops = &.{
            .{ .position = 0, .color = .val(.rgbHex(0xe5484d, 1)) },
            .{ .position = 0.5, .color = .val(.rgbHex(0xffd60a, 1)) },
            .{ .position = 1, .color = .val(.rgbHex(0x3e63dd, 1)) },
        }, .container = .{ .height = .{ .px = 40 }, .corner_radius = 10 } });
    }

    pub fn onAction(_: *Patterns, _: Action) !void {}
};

pub const main = zer0.entry(Patterns, .{ .title = "Patterns", .app_id = "zer0-patterns", .width = 600, .height = 360 });
