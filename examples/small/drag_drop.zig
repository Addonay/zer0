//! Drag a colour onto the box and the box takes it (`zig build run-drag-drop`).
//! From the keyboard: focus a colour and press Alt, Shift and the right arrow.
const std = @import("std");
const zer0 = @import("zer0");

const Paint = struct { name: []const u8, color: u24 };
const paints = [_]Paint{
    .{ .name = "Tomato", .color = 0xe5484d },
    .{ .name = "Grass", .color = 0x46a758 },
    .{ .name = "Indigo", .color = 0x3e63dd },
};

const DragDrop = struct {
    pub const Action = union(enum) { dropped: zer0.ui.widgets.DropMove };

    /// The two lists, by the `id` their drop zones have.
    const palette = 0;
    const target = 1;

    chosen: zer0.Cell(?usize),

    pub fn init(graph: *zer0.Graph) !DragDrop {
        return .{ .chosen = try .create(graph, null) };
    }

    pub fn view(self: *DragDrop, v: *zer0.View(Action)) !void {
        const chosen = try v.read(self.chosen);
        var page = try v.row(.page, .{ .width = .fill, .height = .fill, .padding = .all(28), .gap = 28 });
        var from = try page.dropZone(.palette, .{ .id = palette, .group = 1, .accessible_name = "Colours", .move = .to(.dropped), .container = .{ .gap = 12, .width = .{ .px = 140 } } });
        for (paints, 0..) |p, i| {
            var item = try from.interactive(i, .{ .height = .{ .px = 56 }, .corner_radius = 10, .background = .val(.rgbHex(p.color, 1)), .align_items = .center, .justify_content = .center, .cursor = .grab }, .{ .accessible_name = p.name });
            try item.label(.name, p.name, .{ .color = .val(.white), .weight = 600, .pointer_transparent = true });
        }
        var box = try page.dropZone(.target, .{ .id = target, .group = 1, .accessible_name = "Box", .move = .to(.dropped), .container = .{
            .flex_grow = 1,
            .corner_radius = 14,
            .border_width = 2,
            .border_color = .theme(.border),
            .background = if (chosen) |c| .val(.rgbHex(paints[c].color, 1)) else .theme(.surface),
            .transition_ms = 200,
            .align_items = .center,
            .justify_content = .center,
        } });
        try box.label(.hint, if (chosen) |c| paints[c].name else "Drop a colour here", .{ .font_size = 18, .pointer_transparent = true });
    }

    pub fn onAction(self: *DragDrop, act: Action) !void {
        // Taking the colour is all; the item itself stays in the palette.
        const m = act.dropped;
        if (m.from_list == palette and m.to_list == target) try self.chosen.set(m.from);
    }
};

pub const main = zer0.entry(DragDrop, .{ .title = "Drag and drop", .app_id = "zer0-drag-drop", .width = 560, .height = 300 });

test "the box takes the colour dropped on it" {
    var h = try zer0.testing.Harness(DragDrop).init(std.testing.allocator, std.testing.io, .init(560, 300));
    defer h.deinit();
    try h.drag(.{ .palette, 1 }, .target);
    try std.testing.expectEqual(1, try h.app().chosen.get());
    try std.testing.expectEqualStrings("Grass", try h.textOf(.hint));
}
