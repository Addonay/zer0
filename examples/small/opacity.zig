//! A panel fading in and out over other content (`zig build run-opacity`).
//! Opacity takes everything in the panel along: text, icons, shadows and
//! pictures.
const zer0 = @import("zer0");

const Opacity = struct {
    pub const Action = enum { toggle };

    shown: zer0.Cell(bool),

    pub fn init(graph: *zer0.Graph) !Opacity {
        return .{ .shown = try .create(graph, true) };
    }

    pub fn view(self: *Opacity, v: *zer0.View(Action)) !void {
        const shown = try v.read(self.shown);
        var page = try v.column(.page, .{ .width = .fill, .height = .fill, .padding = .all(24), .gap = 16 });
        try page.button(.toggle, .{ .label = if (shown) "Fade out" else "Fade in", .activate = .toggle, .align_self = .start });
        var stage = try page.overlay(.stage, .{ .flex_grow = 1, .width = .fill, .corner_radius = 12, .background = .val(.rgbHex(0x2a3350, 1)), .align_items = .center, .justify_content = .center });
        var behind = try stage.panel(.behind, .{ .position = .absolute, .inset = .{ .left = 0, .top = 0, .right = 0, .bottom = 0 }, .align_items = .center, .justify_content = .center });
        try behind.label(.text, "Behind the panel", .{ .font_size = 50, .weight = 700, .color = .val(.rgbHex(0x7f95e0, 1)) });
        var panel = try stage.column(.panel, .{
            .width = .{ .px = 300 },
            .padding = .all(20),
            .gap = 10,
            .corner_radius = 14,
            .background = .val(.rgbHex(0xf4f5fa, 1)),
            .shadows = &.{.{ .offset_y = 12, .blur = 30 }},
            .opacity = .val(if (shown) 0.92 else 0),
            .animate = .{ .curve = .{ .tween = .{ .duration_ms = 700, .ease = .in_out_cubic } } },
        });
        try panel.label(.text, "Everything fades together", .{ .color = .val(.black), .font_size = 16 });
        try panel.image(.picture, .{ .static_bytes = @embedFile("assets/hills.png") }, .{ .width = .fill, .height = .{ .px = 150 }, .fit = .cover, .corner_radius = 8, .accessible_name = "Hills" });
        var glyphs = try panel.row(.glyphs, .{ .gap = 10 });
        for ([_]zer0.ui.widget.Glyph{ .search, .calendar, .check, .copy, .refresh }, 0..) |g, i| {
            try glyphs.glyph(i, g, .{ .size = 20, .color = .val(.rgbHex(0x3e63dd, 1)) });
        }
    }

    pub fn onAction(self: *Opacity, act: Action) !void {
        switch (act) {
            .toggle => try self.shown.set(!try self.shown.get()),
        }
    }
};

pub const main = zer0.entry(Opacity, .{ .title = "Opacity", .app_id = "zer0-opacity", .width = 560, .height = 460 });
