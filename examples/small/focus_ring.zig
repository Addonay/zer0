//! When to show what has focus (`zig build run-focus-ring`). Every control
//! draws a ring once the keyboard is used, and none after a click. A border of
//! your own in `states.focused` shows for both. Click the two boxes, then
//! press Tab.
const zer0 = @import("zer0");

const FocusRing = struct {
    pub const Action = enum { clicked };

    pub fn init(_: *zer0.Graph) !FocusRing {
        return .{};
    }

    pub fn view(_: *FocusRing, v: *zer0.View(Action)) !void {
        var page = try v.column(.page, .{ .width = .fill, .height = .fill, .padding = .all(28), .gap = 16 });
        try page.label(.hint, "Click a box, then press Tab and Shift+Tab.", .{ .color = .theme(.muted) });
        const box: zer0.ui.view.ContainerOptions = .{ .width = .fill, .height = .{ .px = 72 }, .corner_radius = 10, .background = .theme(.surface), .border_width = 3, .border_color = .val(.transparent), .align_items = .center, .justify_content = .center, .cursor = .pointer };
        var always = box;
        always.states.focused.border = .val(.rgbHex(0xf5a524, 1));
        var first = try page.interactive(.always, always, .{ .accessible_name = "Always", .activate = .clicked });
        try first.label(.text, "Its own border, after a click and after a key", .{ .pointer_transparent = true });
        var second = try page.interactive(.keyboard, box, .{ .accessible_name = "Keyboard only", .activate = .clicked });
        try second.label(.text, "Only the ring, and only after a key", .{ .pointer_transparent = true });
        var row = try page.row(.row, .{ .gap = 10 });
        try row.button(.save, .{ .label = "Save", .activate = .clicked });
        try row.button(.cancel, .{ .label = "Cancel", .variant = .quiet, .activate = .clicked });
    }

    pub fn onAction(_: *FocusRing, _: Action) !void {}
};

pub const main = zer0.entry(FocusRing, .{ .title = "Focus ring", .app_id = "zer0-focus-ring", .width = 480, .height = 330 });
