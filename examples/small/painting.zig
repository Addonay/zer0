//! Drawing by hand (`zig build run-painting`). Drag to draw a line; hold
//! Shift for a straight one. The buttons draw a scribble and a grid of short
//! lines, make every line dashed, or clear the page.
const Painting = struct {
    pub const Key = enum { paper, scribble, clear };
    const UI = z.UI(Painting);
    const Line = std.ArrayList(z.Point);

    gpa: std.mem.Allocator = undefined,
    lines: std.ArrayList(Line) = .empty,
    dashed: bool = false,

    pub fn onOpen(self: *Painting, window: *z.Window) void {
        self.gpa = window.app.gpa;
    }

    pub fn onClose(self: *Painting) void {
        self.clear();
        self.lines.deinit(self.gpa);
    }

    pub fn view(self: *const Painting, ui: *UI) UI.Node {
        const tool: UI.ButtonOptions = .{ .label = "", .variant = .secondary };
        return ui.col(.{ .style = s.fill().p(4).gap(3), .children = &.{
            ui.row(.{ .style = s.gap(2).items(.center), .children = &.{
                ui.text(.{
                    .value = "Drag to draw, with Shift for a straight line",
                    .style = s.grow().fg(.muted),
                }),
                ui.toggleButton(.{ .label = "Dashed", .on = self.dashed, .onClick = dash }),
                ui.button(.{
                    .key = .scribble,
                    .label = "Scribble",
                    .variant = tool.variant,
                    .onClick = UI.attempt(scribble),
                }),
                ui.button(.{
                    .label = "Grid",
                    .variant = tool.variant,
                    .onClick = UI.attempt(grid),
                }),
                ui.button(.{
                    .key = .clear,
                    .label = "Clear",
                    .variant = .ghost,
                    .onClick = clear,
                }),
            } }),
            ui.canvas(.{
                .key = .paper,
                .alt = "Paper",
                .data = self,
                .paint = paint,
                .pointer = UI.Pointer{
                    .onDown = UI.attempt(down),
                    .onMove = UI.attempt(move),
                },
                .style = s.grow().wFull().rounded(.lg).bg(.hex(0xfbfaf6)),
            }),
        } });
    }

    fn paint(canvas: *z.Canvas, self: *const Painting) void {
        for (self.lines.items) |line| {
            var path = canvas.path();
            for (line.items, 0..) |at, i| {
                if (i == 0) path.moveTo(at.x, at.y) else path.lineTo(at.x, at.y);
            }
            // A press without a drag is a dot.
            if (line.items.len == 1) path.lineTo(line.items[0].x + 0.1, line.items[0].y);
            path.stroke(.{
                .color = .hex(0x23283a),
                .width = 2.5,
                .cap = .round,
                .join = .round,
                .dash = if (self.dashed) &.{ 8, 7 } else &.{},
            });
        }
    }

    fn down(self: *Painting, pointer: z.PointerInfo) !void {
        if (pointer.button != 0) return;
        try self.begin();
        try self.add(pointer.x, pointer.y);
    }

    fn move(self: *Painting, pointer: z.PointerInfo) !void {
        if (!pointer.held(0) or self.lines.items.len == 0) return;
        const line = &self.lines.items[self.lines.items.len - 1];
        // Straight: only the start and where the pointer is now.
        if (pointer.mods.shift) line.shrinkRetainingCapacity(1);
        try self.add(pointer.x, pointer.y);
    }

    fn dash(self: *Painting) void {
        self.dashed = !self.dashed;
    }

    fn scribble(self: *Painting) !void {
        try self.begin();
        for (0..240) |i| {
            const t: f32 = @floatFromInt(i);
            const x = 60 + t * 1.6 + 34 * @cos(t * 0.31);
            const y = 130 + 60 * @sin(t * 0.31) + 18 * @sin(t * 0.05);
            try self.add(x, y);
        }
    }

    fn grid(self: *Painting) !void {
        for (0..12) |row| for (0..18) |col| {
            const x = 30 + @as(f32, @floatFromInt(col)) * 32;
            const y = 30 + @as(f32, @floatFromInt(row)) * 28;
            try self.begin();
            try self.add(x, y);
            try self.add(x + 18, y + 10);
        };
    }

    fn clear(self: *Painting) void {
        for (self.lines.items) |*line| line.deinit(self.gpa);
        self.lines.clearRetainingCapacity();
    }

    fn begin(self: *Painting) !void {
        try self.lines.append(self.gpa, .empty);
    }

    fn add(self: *Painting, x: f32, y: f32) !void {
        try self.lines.items[self.lines.items.len - 1].append(self.gpa, .init(x, y));
    }
};

test "a drag draws a line and Clear removes it" {
    const t = std.testing;
    var painting: Painting = .{};
    var app = z.testing.application(t.allocator, t.io, .{});
    defer app.deinit();
    const window = try app.open(&painting, .{ .width = 720, .height = 520 });
    const user = z.testing.user(Painting, window);

    try user.click(.scribble);
    try user.drag(.paper, &.{ .init(200, 200), .init(260, 230), .init(300, 200) });
    try t.expectEqual(2, painting.lines.items.len);
    try t.expectEqual(4, painting.lines.items[1].items.len);
    try user.click(.clear);
    try t.expectEqual(0, painting.lines.items.len);
}
const std = @import("std");
const z = @import("zer0");
const s = z.style;

pub fn main(init: std.process.Init) !void {
    var app = z.Application.init(init.gpa, .{ .app_id = "zer0-painting" });
    defer app.deinit();

    var painting: Painting = .{};
    _ = try app.open(&painting, .{ .title = "Painting", .width = 720, .height = 520 });
    try app.run();
}
