//! A window that draws its own frame, round corners and shadow
//! (`zig build run-window-shadow`). The window is see-through and larger than
//! what looks like it: the margin holds the shadow and is where it is resized
//! from. A maximised window has no margin.
const WindowShadow = struct {
    const UI = z.UI(WindowShadow);
    const margin = 16;

    window: ?*z.Window = null,

    pub fn onOpen(self: *WindowShadow, window: *z.Window) void {
        self.window = window;
    }

    fn fills(self: *const WindowShadow) bool {
        const window = self.window orelse return false;
        return window.mode() != .normal;
    }

    pub fn view(self: *const WindowShadow, ui: *UI) UI.Node {
        const frame = s.grow().clip().bg(.background);
        const floating = frame.rounded(.xl).border(.border)
            .shadowWith(.{ .y = 2, .blur = margin, .color = 0x00000080 });
        return ui.col(.{
            .style = s.fill().pPx(if (self.fills()) 0 else margin),
            .pointer = .{ .onDown = press },
            .children = &.{
                ui.col(.{
                    .style = if (self.fills()) frame else floating,
                    .children = &.{ bar(ui), body(ui) },
                }),
            },
        });
    }

    fn bar(ui: *UI) UI.Node {
        return ui.titleBar(.{ .style = s.h(9).pl(3).bg(.surface), .children = &.{
            ui.text(.{ .value = "Own frame and shadow", .style = s.grow() }),
            ui.windowControls(.{}),
        } });
    }

    fn body(ui: *UI) UI.Node {
        return ui.col(.{ .style = s.grow().center(), .children = &.{
            ui.text(.{ .value = "Resize me from the shadow", .style = s.fg(.muted) }),
        } });
    }

    fn press(self: *WindowShadow, pointer: z.PointerInfo) void {
        const window = self.window.?;
        if (self.fills() or pointer.button != 0) return;
        const size = window.size();
        const edge = edgeAt(pointer.x, pointer.y, size.width, size.height) orelse return;
        window.startResize(edge);
    }

    /// Which edge or corner a point of the margin belongs to.
    fn edgeAt(x: f32, y: f32, w: f32, h: f32) ?z.ResizeEdge {
        const left = x < margin;
        const right = x > w - margin;
        if (y < margin) return if (left) .top_left else if (right) .top_right else .top;
        if (y > h - margin) {
            return if (left) .bottom_left else if (right) .bottom_right else .bottom;
        }
        return if (left) .left else if (right) .right else null;
    }
};

test "the margin knows its corners" {
    const t = std.testing;
    try t.expectEqual(.top_left, WindowShadow.edgeAt(3, 3, 500, 300));
    try t.expectEqual(.right, WindowShadow.edgeAt(495, 150, 500, 300));
    try t.expectEqual(null, WindowShadow.edgeAt(250, 150, 500, 300));
}
const std = @import("std");
const z = @import("zer0");
const s = z.style;

pub fn main(init: std.process.Init) !void {
    var app = z.Application.init(init.gpa, .{ .app_id = "zer0-window-shadow" });
    defer app.deinit();

    var windowShadow: WindowShadow = .{};
    _ = try app.open(&windowShadow, .{ .title = "Window shadow", .width = 520, .height = 360, .titlebar = .custom, .transparent = true });
    try app.run();
}
