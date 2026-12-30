//! Boxes inside boxes, fifty deep, to see that nesting is cheap and nothing
//! overflows (`zig build run-deep-tree`).
const zer0 = @import("zer0");

const depth = 50;
const colors = [_]u24{ 0x3e63dd, 0x46a758, 0xf5a524, 0xe5484d, 0x8e4ec6 };

const DeepTree = struct {
    pub const Action = enum { none };

    pub fn init(_: *zer0.Graph) !DeepTree {
        return .{};
    }

    pub fn view(_: *DeepTree, v: *zer0.View(Action)) !void {
        const page = try v.column(.page, .{ .width = .fill, .height = .fill, .padding = .all(12) });
        var box = page;
        for (0..depth) |i| {
            box = try box.panel(i, .{ .flex_grow = 1, .padding = .all(4), .corner_radius = 4, .background = .val(.rgbHex(colors[i % colors.len], 1)) });
        }
        try box.label(.middle, "50", .{ .color = .val(.white), .font_size = 13 });
    }

    pub fn onAction(_: *DeepTree, _: Action) !void {}
};

pub const main = zer0.entry(DeepTree, .{ .title = "Deep tree", .app_id = "zer0-deep-tree", .width = 640, .height = 560 });
