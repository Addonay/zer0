//! Drag to draw. The canvas hears the pointer in its own coordinates.
const std = @import("std");
const zer0 = @import("zer0");

pub const App = struct {
    pub const Action = union(enum) { down: zer0.ui.view.PointerInfo, move: zer0.ui.view.PointerInfo, clear };
    const Dot = struct { at: zer0.Point, starts: bool };

    allocator: std.mem.Allocator,
    dots: std.ArrayList(Dot) = .empty,
    /// Goes up with every change, so that the canvas is painted again.
    revision: zer0.Cell(u32),

    pub fn initWith(allocator: std.mem.Allocator, graph: *zer0.Graph, _: void) !App {
        return .{ .allocator = allocator, .revision = try .create(graph, 0) };
    }

    pub fn deinit(self: *App) void {
        self.dots.deinit(self.allocator);
    }

    pub fn view(self: *App, v: *zer0.View(Action)) !void {
        var page = try v.column(.page, .{ .width = .fill, .height = .fill, .padding = .all(16), .gap = 10 });
        try page.canvasWith(.paper, .{ .width = .fill, .flex_grow = 1, .corner_radius = 12, .background = .val(.rgbHex(0xfbfaf6, 1)), .ctx = self, .paint_fn = paint, .revision = try v.read(self.revision), .accessible_name = "Paper" });
        try page.on(.{ .pointer_down = .to(.down), .pointer_move = .to(.move) });
        try page.button(.clear, .{ .label = "Clear", .variant = .quiet, .align_self = .start, .activate = .clear });
    }

    fn paint(raw: ?*anyopaque, list: *zer0.PaintList) anyerror!void {
        const self: *App = @ptrCast(@alignCast(raw.?));
        var line = list.path();
        for (self.dots.items) |dot| {
            if (dot.starts) try line.moveTo(dot.at.x, dot.at.y) else try line.lineTo(dot.at.x, dot.at.y);
        }
        try list.stroke(line.end(), .color(.rgbHex(0x23283a, 1)), .{ .width = 3, .cap = .round, .join = .round });
    }

    pub fn onAction(self: *App, action: Action) !void {
        switch (action) {
            .down => |p| try self.dots.append(self.allocator, .{ .at = .init(p.x, p.y), .starts = true }),
            .move => |p| if (p.held(0) and self.dots.items.len > 0) {
                try self.dots.append(self.allocator, .{ .at = .init(p.x, p.y), .starts = false });
            } else return,
            .clear => self.dots.clearRetainingCapacity(),
        }
        try self.revision.set(try self.revision.get() + 1);
    }
};

pub const main = zer0.entry(App, .{ .title = "Drawing", .width = 480, .height = 300 });
