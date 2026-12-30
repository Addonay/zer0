//! A window that draws its own frame, round corners and shadow
//! (`zig build run-window-shadow`). The window is see-through and larger than
//! what looks like it: the margin holds the shadow and is where it is resized
//! from. A maximised window has no margin.
const std = @import("std");
const zer0 = @import("zer0");

const margin = 16;

const WindowShadow = struct {
    pub const Action = union(enum) { edge: zer0.ui.view.PointerInfo };

    window: ?*zer0.AppWindow = null,
    dirty: bool = false,

    pub fn init(_: *zer0.Graph) !WindowShadow {
        return .{};
    }

    pub fn onWindowOpen(self: *WindowShadow, window: *zer0.AppWindow) !void {
        self.window = window;
    }

    /// The window was maximised or restored: the margin comes or goes.
    pub fn onOsEvent(self: *WindowShadow, event: zer0.os.Event) !void {
        if (event.data == .mode) self.dirty = true;
    }

    pub fn consumeNeedsRebuild(self: *WindowShadow) bool {
        defer self.dirty = false;
        return self.dirty;
    }

    pub fn view(self: *WindowShadow, v: *zer0.View(Action)) !void {
        const filled = if (self.window) |w| w.mode() != .normal else false;
        const room: f32 = if (filled) 0 else margin;
        var back = try v.panel(.back, .{ .width = .fill, .height = .fill, .padding = .all(room) });
        var frame = try back.column(.frame, .{
            .flex_grow = 1,
            .corner_radius = if (filled) 0 else 12,
            .clip = .rounded,
            .border_width = if (filled) 0 else 1,
            .border_color = .theme(.border),
            .background = .theme(.background),
            .shadows = if (filled) &.{} else &.{.{ .color = .val(.rgbHex(0, 0.5)), .offset_y = 2, .blur = margin }},
        });
        _ = try frame.titleBar(.bar, .{ .title = "Own frame and shadow", .maximized = filled });
        var body = try frame.column(.body, .{ .flex_grow = 1, .align_items = .center, .justify_content = .center });
        try body.label(.text, "Resize me from the shadow", .{ .color = .theme(.muted) });
        try v.on(.{ .pointer_down = .to(.edge), .prevent_default = false });
    }

    pub fn onAction(self: *WindowShadow, act: Action) !void {
        const window = self.window orelse return;
        const size = window.window.logicalSize();
        if (window.mode() != .normal or act.edge.button != 0) return;
        if (edgeAt(act.edge.x, act.edge.y, size.width, size.height)) |edge| window.window.startResize(edge);
    }

    /// Which edge or corner a point of the margin belongs to.
    fn edgeAt(x: f32, y: f32, w: f32, h: f32) ?zer0.os.ResizeEdge {
        const left = x < margin;
        const right = x > w - margin;
        if (y < margin) return if (left) .top_left else if (right) .top_right else .top;
        if (y > h - margin) return if (left) .bottom_left else if (right) .bottom_right else .bottom;
        return if (left) .left else if (right) .right else null;
    }
};

pub const main = zer0.entry(WindowShadow, .{ .title = "Window shadow", .app_id = "zer0-window-shadow", .width = 520, .height = 360, .custom_chrome = true, .transparent = true, .clear_color = .{ .r = 0, .g = 0, .b = 0, .a = 0 } });

test "the margin knows its corners" {
    try std.testing.expectEqual(.top_left, WindowShadow.edgeAt(3, 3, 500, 300));
    try std.testing.expectEqual(.right, WindowShadow.edgeAt(495, 150, 500, 300));
    try std.testing.expectEqual(null, WindowShadow.edgeAt(250, 150, 500, 300));
}
