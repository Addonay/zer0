//! The area of a window with round corners as rectangles, which is how both
//! X11 and Wayland are told where to blur what is behind it.
const std = @import("std");

pub const Part = struct { x: i32, y: i32, width: i32, height: i32 };

/// One row at a time along the corners, and everything between them at once.
pub const Rows = struct {
    width: i32,
    height: i32,
    radius: i32,
    y: i32 = 0,

    pub fn init(width: i32, height: i32, radius: i32) Rows {
        const most = @divTrunc(@min(width, height), 2);
        return .{ .width = width, .height = height, .radius = std.math.clamp(radius, 0, @max(0, most)) };
    }

    pub fn next(self: *Rows) ?Part {
        if (self.width <= 0 or self.y >= self.height) return null;
        const y = self.y;
        const r = self.radius;
        if (y == r and self.height > 2 * r) {
            self.y = self.height - r;
            return .{ .x = 0, .y = y, .width = self.width, .height = self.height - 2 * r };
        }
        self.y += 1;
        // How far the middle of this row is from the centre of the corner.
        const row: f32 = @floatFromInt(if (y < r) r - y else y - (self.height - r) + 1);
        const radius: f32 = @floatFromInt(r);
        const up = row - 0.5;
        const inset: i32 = @intFromFloat(@ceil(radius - @sqrt(@max(0, radius * radius - up * up))));
        return .{ .x = inset, .y = y, .width = self.width - 2 * inset, .height = 1 };
    }
};

test "a round region covers every row once and is the same from both ends" {
    var rows: Rows = .init(40, 30, 8);
    var parts: std.ArrayList(Part) = .empty;
    defer parts.deinit(std.testing.allocator);
    while (rows.next()) |part| try parts.append(std.testing.allocator, part);
    try std.testing.expectEqual(17, parts.items.len);
    var y: i32 = 0;
    for (parts.items) |part| {
        try std.testing.expectEqual(y, part.y);
        y += part.height;
    }
    try std.testing.expectEqual(30, y);
    try std.testing.expect(parts.items[0].x > 0);
    try std.testing.expectEqual(parts.items[0].x, parts.items[16].x);
    try std.testing.expectEqual(40, parts.items[8].width);

    var square: Rows = .init(40, 30, 0);
    try std.testing.expectEqual(Part{ .x = 0, .y = 0, .width = 40, .height = 30 }, square.next().?);
    try std.testing.expectEqual(null, square.next());
}
