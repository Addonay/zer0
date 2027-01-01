//! Drag to draw. The canvas hears the pointer in its own coordinates.
const std = @import("std");
const z = @import("zer0");
const s = z.style;

pub const App = struct {
    const UI = z.UI(App);
    const Dot = struct { at: z.Point, starts: bool };

    gpa: std.mem.Allocator = undefined,
    dots: std.ArrayList(Dot) = .empty,

    pub fn onOpen(self: *App, window: *z.Window) void {
        self.gpa = window.app.gpa;
    }

    pub fn onClose(self: *App) void {
        self.dots.deinit(self.gpa);
    }

    pub fn view(self: *const App, ui: *UI) UI.Node {
        return ui.col(.{
            .style = s.fill().p(4).gap(2.5),
            .children = &.{
                ui.canvas(.{
                    .alt = "Paper",
                    .style = s.grow().rounded(.xl).bg(.hex(0xfbfaf6)),
                    .data = self,
                    .paint = paint,
                    .pointer = UI.Pointer{
                        .onDown = UI.attempt(down),
                        .onMove = UI.attempt(move),
                    },
                }),
                ui.button(.{
                    .label = "Clear",
                    .variant = .ghost,
                    .onClick = clear,
                    .style = s.place(.start),
                }),
            },
        });
    }

    fn paint(canvas: *z.Canvas, self: *const App) void {
        var line = canvas.path();
        for (self.dots.items) |dot| {
            if (dot.starts)
                line.moveTo(dot.at.x, dot.at.y)
            else
                line.lineTo(dot.at.x, dot.at.y);
        }
        line.stroke(.{ .color = .hex(0x23283a), .width = 3, .cap = .round, .join = .round });
    }

    fn down(self: *App, pointer: z.PointerInfo) !void {
        try self.dots.append(self.gpa, .{
            .at = .init(pointer.x, pointer.y),
            .starts = true,
        });
    }

    fn move(self: *App, pointer: z.PointerInfo) !void {
        if (!pointer.held(0) or self.dots.items.len == 0) return;
        try self.dots.append(self.gpa, .{
            .at = .init(pointer.x, pointer.y),
            .starts = false,
        });
    }

    fn clear(self: *App) void {
        self.dots.clearRetainingCapacity();
    }
};

pub fn main(init: std.process.Init) !void {
    var app = z.Application.init(init.gpa, .{});
    defer app.deinit();

    var demo: App = .{};
    _ = try app.open(&demo, .{ .title = "Drawing", .width = 480, .height = 300 });
    try app.run();
}
