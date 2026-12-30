//! Drawing by hand (`zig build run-painting`). Drag to draw a line; hold
//! Shift for a straight one. The buttons draw a scribble and a grid of short
//! lines, make every line dashed, or clear the page.
const std = @import("std");
const zer0 = @import("zer0");

const Painting = struct {
    pub const Action = union(enum) { down: zer0.ui.view.PointerInfo, move: zer0.ui.view.PointerInfo, dashed, scribble, grid, clear };
    const Line = std.ArrayList(zer0.Point);

    allocator: std.mem.Allocator,
    lines: std.ArrayList(Line) = .empty,
    dashed: bool = false,
    /// Goes up with every change, so the canvas knows to paint again.
    revision: u32 = 0,
    dirty: bool = false,

    pub fn initWith(allocator: std.mem.Allocator, _: *zer0.Graph, _: void) !Painting {
        return .{ .allocator = allocator };
    }

    pub fn deinit(self: *Painting) void {
        self.clear();
        self.lines.deinit(self.allocator);
    }

    fn clear(self: *Painting) void {
        for (self.lines.items) |*l| l.deinit(self.allocator);
        self.lines.clearRetainingCapacity();
    }

    pub fn consumeNeedsRebuild(self: *Painting) bool {
        defer self.dirty = false;
        return self.dirty;
    }

    pub fn view(self: *Painting, v: *zer0.View(Action)) !void {
        var page = try v.column(.page, .{ .width = .fill, .height = .fill, .padding = .all(16), .gap = 12 });
        var bar = try page.row(.bar, .{ .gap = 8, .align_items = .center });
        try bar.label(.hint, "Drag to draw, with Shift for a straight line", .{ .color = .theme(.muted), .flex_grow = 1 });
        try bar.button(.dashed, .{ .label = "Dashed", .variant = .secondary, .selected = .val(self.dashed), .activate = .dashed });
        try bar.button(.scribble, .{ .label = "Scribble", .variant = .secondary, .activate = .scribble });
        try bar.button(.grid, .{ .label = "Grid", .variant = .secondary, .activate = .grid });
        try bar.button(.clear, .{ .label = "Clear", .variant = .quiet, .activate = .clear });
        try page.canvasWith(.paper, .{ .flex_grow = 1, .width = .fill, .corner_radius = 10, .background = .val(.rgbHex(0xfbfaf6, 1)), .ctx = self, .paint_fn = paint, .revision = self.revision, .accessible_name = "Paper" });
        try page.on(.{ .pointer_down = .to(.down), .pointer_move = .to(.move) });
    }

    fn paint(raw: ?*anyopaque, list: *zer0.PaintList) anyerror!void {
        const self: *Painting = @ptrCast(@alignCast(raw.?));
        for (self.lines.items) |line| {
            var p = list.path();
            for (line.items, 0..) |at, i| if (i == 0) try p.moveTo(at.x, at.y) else try p.lineTo(at.x, at.y);
            // A press without a drag is a dot.
            if (line.items.len == 1) try p.lineTo(line.items[0].x + 0.1, line.items[0].y);
            try list.stroke(p.end(), .color(.rgbHex(0x23283a, 1)), .{ .width = 2.5, .cap = .round, .join = .round, .dash = if (self.dashed) &.{ 8, 7 } else &.{} });
        }
    }

    pub fn onAction(self: *Painting, act: Action) !void {
        switch (act) {
            .down => |p| if (p.button == 0) {
                try self.lines.append(self.allocator, .empty);
                try self.add(.init(p.x, p.y));
            },
            .move => |p| {
                if (!p.held(0) or self.lines.items.len == 0) return;
                const line = &self.lines.items[self.lines.items.len - 1];
                // Straight: only the start and where the pointer is now.
                if (p.mods.shift) line.shrinkRetainingCapacity(1);
                try self.add(.init(p.x, p.y));
            },
            .dashed => self.dashed = !self.dashed,
            .scribble => {
                try self.lines.append(self.allocator, .empty);
                for (0..240) |i| {
                    const t: f32 = @floatFromInt(i);
                    try self.add(.init(60 + t * 1.6 + 34 * @cos(t * 0.31), 130 + 60 * @sin(t * 0.31) + 18 * @sin(t * 0.05)));
                }
            },
            .grid => for (0..12) |row| for (0..18) |col| {
                const x = 30 + @as(f32, @floatFromInt(col)) * 32;
                const y = 30 + @as(f32, @floatFromInt(row)) * 28;
                try self.lines.append(self.allocator, .empty);
                try self.add(.init(x, y));
                try self.add(.init(x + 18, y + 10));
            },
            .clear => self.clear(),
        }
        self.revision += 1;
        self.dirty = true;
    }

    fn add(self: *Painting, at: zer0.Point) !void {
        try self.lines.items[self.lines.items.len - 1].append(self.allocator, at);
    }
};

pub const main = zer0.entry(Painting, .{ .title = "Painting", .app_id = "zer0-painting", .width = 720, .height = 520 });

test "a drag draws a line and Clear removes it" {
    var h = try zer0.testing.Harness(Painting).init(std.testing.allocator, std.testing.io, .init(720, 520));
    defer h.deinit();
    try h.click(.scribble);
    try h.moveTo(.init(200, 300));
    try h.press(0, .{});
    try h.moveTo(.init(260, 330));
    try h.moveTo(.init(300, 300));
    try h.release(0, .{});
    try std.testing.expectEqual(2, h.app().lines.items.len);
    try std.testing.expectEqual(3, h.app().lines.items[1].items.len);
    try h.click(.clear);
    try std.testing.expectEqual(0, h.app().lines.items.len);
}
