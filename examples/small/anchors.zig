//! Popovers on every side of what opens them (`zig build run-anchors`). One
//! that would leave the window moves back into it.
const zer0 = @import("zer0");

const Anchors = struct {
    pub const Action = enum { none };

    const Place = struct { name: []const u8, side: zer0.ui.floating.Side, alignment: zer0.ui.floating.Alignment };
    const places = [_]?Place{
        .{ .name = "Above, start", .side = .top, .alignment = .start },
        .{ .name = "Above, centre", .side = .top, .alignment = .center },
        .{ .name = "Above, end", .side = .top, .alignment = .end },
        .{ .name = "Left", .side = .left, .alignment = .center },
        null,
        .{ .name = "Right", .side = .right, .alignment = .center },
        .{ .name = "Below, start", .side = .bottom, .alignment = .start },
        .{ .name = "Below, centre", .side = .bottom, .alignment = .center },
        .{ .name = "Below, end", .side = .bottom, .alignment = .end },
    };

    pub fn init(_: *zer0.Graph) !Anchors {
        return .{};
    }

    pub fn view(_: *Anchors, v: *zer0.View(Action)) !void {
        var page = try v.column(.page, .{ .width = .fill, .height = .fill, .align_items = .center, .justify_content = .center });
        var g = try page.grid(.buttons, .{ .columns = .{ .tracks = &.{ .px(140), .px(140), .px(140) } }, .gap = 40 });
        for (places, 0..) |place, i| {
            var cell = try g.column(i, .{});
            const p = place orelse {
                try cell.label(.middle, "Press one", .{ .color = .theme(.muted), .text_align = .center, .width = .fill, .margin = .{ .top = 14 } });
                continue;
            };
            try cell.button(.open, .{ .label = p.name, .variant = .secondary, .height = .{ .px = 48 }, .width = .fill });
            if (try cell.popover(.popover, .{ .side = p.side, .alignment = p.alignment, .accessible_name = p.name })) |shown| {
                var box = shown;
                try box.label(.text, p.name, .{ .weight = 600 });
                try box.label(.note, "Escape closes it", .{ .font_size = 12, .color = .theme(.muted) });
            }
        }
    }

    pub fn onAction(_: *Anchors, _: Action) !void {}
};

pub const main = zer0.entry(Anchors, .{ .title = "Anchors", .app_id = "zer0-anchors", .width = 640, .height = 440 });
