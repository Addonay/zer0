//! Where Tab goes (`zig build run-tab-order`). Tab follows the order controls
//! are written in and skips the ones that are disabled or not `focusable`. A
//! group with `arrowKeys` can also be walked with the arrow keys. An app can
//! move focus itself, by name or to the next control.
const std = @import("std");
const zer0 = @import("zer0");

const TabOrder = struct {
    pub const Action = union(enum) { pressed: usize, next, previous, jump };

    ui: ?zer0.Ui(Action) = null,
    last: zer0.Cell(?usize),

    pub fn init(graph: *zer0.Graph) !TabOrder {
        return .{ .last = try .create(graph, null) };
    }

    pub fn onStart(self: *TabOrder, ui: zer0.Ui(Action)) !void {
        self.ui = ui;
        ui.focus(.start);
    }

    pub fn view(self: *TabOrder, v: *zer0.View(Action)) !void {
        const last = try v.read(self.last);
        var page = try v.column(.page, .{ .width = .fill, .height = .fill, .padding = .all(24), .gap = 14 });
        var buf: [32]u8 = undefined;
        try page.label(.last, if (last) |n| try std.fmt.bufPrint(&buf, "You pressed {d}", .{n}) else "Tab and Shift+Tab move the focus", .{ .color = .theme(.muted) });
        try page.button(.start, .{ .label = "1  Focused at the start", .activate = .{ .pressed = 1 } });
        try page.button(.disabled, .{ .label = "Disabled, skipped", .enabled = .val(false) });
        var box = try page.interactive(.not_a_stop, .{ .padding = .all(10), .corner_radius = 8, .background = .theme(.surface) }, .{ .focusable = false, .accessible_name = "Not a stop", .activate = .{ .pressed = 0 } });
        try box.label(.text, "Can be clicked, but Tab passes it by", .{ .pointer_transparent = true });

        var group = try page.row(.group, .{ .gap = 8 });
        try group.arrowKeys(.horizontal);
        inline for (.{ .two, .three, .four }, 2..) |key, n| {
            try group.button(key, .{ .label = std.fmt.comptimePrint("{d}", .{n}), .variant = .secondary, .flex_grow = 1, .activate = .{ .pressed = n } });
        }
        var moves = try page.row(.moves, .{ .gap = 8 });
        try moves.button(.previous, .{ .label = "Focus the previous", .variant = .quiet, .activate = .previous });
        try moves.button(.next, .{ .label = "Focus the next", .variant = .quiet, .activate = .next });
        try moves.button(.jump, .{ .label = "Jump to 3", .variant = .quiet, .activate = .jump });
    }

    pub fn onAction(self: *TabOrder, act: Action) !void {
        switch (act) {
            .pressed => |n| try self.last.set(n),
            .next => self.ui.?.focusNext(),
            .previous => self.ui.?.focusPrevious(),
            .jump => self.ui.?.focus(.three),
        }
    }
};

pub const main = zer0.entry(TabOrder, .{ .title = "Tab order", .app_id = "zer0-tab-order", .width = 520, .height = 340 });

test "Tab skips what is disabled or not a stop" {
    var h = try zer0.testing.Harness(TabOrder).init(std.testing.allocator, std.testing.io, .init(520, 340));
    defer h.deinit();
    try h.frame();
    try h.expectFocused(.start);
    try h.key(.tab, .{});
    try h.expectFocused(.two);
    try h.key(.arrow_right, .{});
    try h.expectFocused(.three);
    try h.key(.tab, .{ .shift = true });
    try h.key(.tab, .{ .shift = true });
    try h.expectFocused(.start);
    try h.click(.jump);
    try h.expectFocused(.three);
}
