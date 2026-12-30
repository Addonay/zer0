//! Vector pictures (`zig build run-vector-icon`): the path of an SVG file,
//! drawn on a canvas in any colour and at any size. zer0 does not read SVG
//! files; the small parser here takes the `d` of a `<path>`, which is enough
//! for most icons.
const std = @import("std");
const zer0 = @import("zer0");

const cp = zer0.ui.custom_paint;

const Icon = struct {
    path: []const u8,
    /// The side of the SVG's square `viewBox`.
    box: f32,
    color: u24,
    /// Width of the line, or null to fill the shape.
    stroke: ?f32 = null,

    fn paint(raw: ?*anyopaque, list: *zer0.PaintList) anyerror!void {
        const self: *const Icon = @ptrCast(@alignCast(raw.?));
        const s = @min(list.clip_bounds.size.width, list.clip_bounds.size.height) / self.box;
        try list.pushTransform(.scale(s, s));
        var p = list.path();
        try parsePath(self.path, &p);
        const ink: cp.Paint = .color(.rgbHex(self.color, 1));
        if (self.stroke) |w| {
            try list.stroke(p.end(), ink, .{ .width = w, .cap = .round, .join = .round });
        } else try list.fill(p.end(), ink, .nonzero);
        try list.popTransform();
    }
};

/// The commands M, L, H, V, C, Q and Z, absolute and relative.
fn parsePath(d: []const u8, out: *cp.PathBuilder) !void {
    var i: usize = 0;
    var command: u8 = 0;
    var x: f32 = 0;
    var y: f32 = 0;
    var start: [2]f32 = .{ 0, 0 };
    while (true) {
        while (i < d.len and (d[i] == ' ' or d[i] == ',' or d[i] == '\n')) i += 1;
        if (i == d.len) return;
        if (std.ascii.isAlphabetic(d[i])) {
            command = d[i];
            i += 1;
        } else if (command == 0) return error.InvalidPath;
        // A relative command counts from where the pen is.
        const relative = std.ascii.isLower(command);
        const ox: f32 = if (relative) x else 0;
        const oy: f32 = if (relative) y else 0;
        switch (std.ascii.toUpper(command)) {
            'M' => {
                x = ox + try number(d, &i);
                y = oy + try number(d, &i);
                start = .{ x, y };
                try out.moveTo(x, y);
                // More points after a move are lines.
                command = if (relative) 'l' else 'L';
            },
            'L' => {
                x = ox + try number(d, &i);
                y = oy + try number(d, &i);
                try out.lineTo(x, y);
            },
            'H' => {
                x = ox + try number(d, &i);
                try out.lineTo(x, y);
            },
            'V' => {
                y = oy + try number(d, &i);
                try out.lineTo(x, y);
            },
            'Q' => {
                const cx = ox + try number(d, &i);
                const cy = oy + try number(d, &i);
                x = ox + try number(d, &i);
                y = oy + try number(d, &i);
                try out.quadTo(cx, cy, x, y);
            },
            'C' => {
                var c: [4]f32 = undefined;
                for (&c, 0..) |*v, k| v.* = (if (k % 2 == 0) ox else oy) + try number(d, &i);
                x = ox + try number(d, &i);
                y = oy + try number(d, &i);
                try out.cubicTo(c[0], c[1], c[2], c[3], x, y);
            },
            'Z' => {
                try out.close();
                x, y = start;
                command = 0;
            },
            else => return error.UnsupportedPathCommand,
        }
    }
}

fn number(d: []const u8, i: *usize) !f32 {
    while (i.* < d.len and (d[i.*] == ' ' or d[i.*] == ',' or d[i.*] == '\n')) i.* += 1;
    const from = i.*;
    if (i.* < d.len and (d[i.*] == '-' or d[i.*] == '+')) i.* += 1;
    var dot = false;
    while (i.* < d.len and (std.ascii.isDigit(d[i.*]) or (d[i.*] == '.' and !dot))) : (i.* += 1) dot = dot or d[i.*] == '.';
    return std.fmt.parseFloat(f32, d[from..i.*]) catch error.InvalidPath;
}

const leaf = "M4 20C4 9 10 4 21 3C21 14 16 20 7 19M4 21C6 15 10 11 15 9";
const leaf_shape = "M4 20C4 9 10 4 21 3C21 14 16 20 7 19L5 21Z";
const bolt = "M13 2L4 14h6l-1 8l9-12h-6z";
const icons = [_]Icon{
    .{ .path = leaf_shape, .box = 24, .color = 0xe5484d },
    .{ .path = leaf_shape, .box = 24, .color = 0x46a758 },
    .{ .path = leaf_shape, .box = 24, .color = 0x3e63dd },
    .{ .path = leaf, .box = 24, .color = 0x46a758, .stroke = 1.5 },
    .{ .path = bolt, .box = 24, .color = 0xf5a524 },
    .{ .path = bolt, .box = 24, .color = 0xf5a524, .stroke = 1 },
};

const VectorIcon = struct {
    pub const Action = enum { none };

    pub fn init(_: *zer0.Graph) !VectorIcon {
        return .{};
    }

    pub fn view(_: *VectorIcon, v: *zer0.View(Action)) !void {
        var page = try v.column(.page, .{ .width = .fill, .height = .fill, .align_items = .center, .justify_content = .center, .gap = 24 });
        for ([_]f32{ 96, 32, 16 }, 0..) |size, r| {
            var row = try page.row(r, .{ .gap = 20 });
            for (&icons, 0..) |*icon, i| {
                try row.canvasWith(i, .{ .width = .{ .px = size }, .height = .{ .px = size }, .ctx = @constCast(icon), .paint_fn = Icon.paint, .role = .image, .accessible_name = if (i < 4) "Leaf" else "Bolt" });
            }
        }
    }

    pub fn onAction(_: *VectorIcon, _: Action) !void {}
};

pub const main = zer0.entry(VectorIcon, .{ .title = "Vector icon", .app_id = "zer0-vector-icon", .width = 780, .height = 340 });

test "relative commands count from the pen, and a bad path is refused" {
    var list: zer0.PaintList = .init(std.testing.allocator, .init(0, 0, 24, 24), 1);
    defer list.deinit();
    var p = list.path();
    try parsePath("M13 2L4 14h6l-1 8z", &p);
    const elems = list.elemsOf(p.end());
    try std.testing.expectEqual(5, elems.len);
    try std.testing.expectEqual(zer0.Point.init(10, 14), elems[2].line_to);
    try std.testing.expectEqual(zer0.Point.init(9, 22), elems[3].line_to);
    var bad = list.path();
    try std.testing.expectError(error.InvalidPath, parsePath("12 4", &bad));
    try std.testing.expectError(error.InvalidPath, parsePath("M12", &bad));
    try std.testing.expectError(error.UnsupportedPathCommand, parsePath("A1 1 0 0 0 1 1", &bad));
}
