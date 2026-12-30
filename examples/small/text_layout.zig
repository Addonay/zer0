//! Lines of text (`zig build run-text-layout`): alignment, underline and
//! strike, text cut off at the edge, and runs of several styles in one
//! paragraph.
const zer0 = @import("zer0");

const TextLayout = struct {
    pub const Action = union(enum) { link: []const u8 };

    opened: bool = false,
    dirty: bool = false,

    pub fn init(_: *zer0.Graph) !TextLayout {
        return .{};
    }

    pub fn view(self: *TextLayout, v: *zer0.View(Action)) !void {
        var page = try v.column(.page, .{ .width = .fill, .height = .fill, .padding = .all(24), .gap = 14 });
        inline for (.{ .left, .center, .right }) |side| {
            try page.label(side, "Text aligned " ++ @tagName(side), .{ .text_align = side, .width = .fill, .font_size = 16 });
        }
        try page.divider(.line_1, .{});

        var marks = try page.row(.marks, .{ .gap = 20 });
        try marks.richText(.underline, &.{.{ .text = "Underlined", .underline = true }}, .{});
        try marks.richText(.strike, &.{.{ .text = "Struck through", .strike = true }}, .{});
        try marks.richText(.both, &.{.{ .text = "Both", .underline = true, .strike = true }}, .{});
        try page.divider(.line_2, .{});

        // One line that does not fit: cut by a box that clips, or ended with
        // dots.
        const long = "A long line that is not allowed to wrap and does not fit in its box";
        var cut = try page.panel(.clipped, .{ .width = .{ .px = 260 }, .clip = .bounds });
        try cut.label(.text, long, .{});
        try page.label(.dots, long, .{ .width = .{ .px = 260 }, .overflow = .ellipsis });
        try page.divider(.line_3, .{});

        try page.richText(.mixed, &.{
            .{ .text = "One paragraph can be " },
            .{ .text = "bold", .weight = 700 },
            .{ .text = ", " },
            .{ .text = "italic", .italic = true },
            .{ .text = ", " },
            .{ .text = "coloured", .color = .rgbHex(0xe5484d, 1) },
            .{ .text = ", " },
            .{ .text = "bigger", .size = 22 },
            .{ .text = ", or hold a " },
            .{ .text = "link", .link = "zer0", .color = .rgbHex(0x6d9bff, 1), .underline = true },
            .{ .text = ", and still wraps as one." },
        }, .{ .font_size = 15, .link = .to(.link) });
        try page.label(.answer, if (self.opened) "The link was pressed." else "The link sends an action.", .{ .color = .theme(.muted), .font_size = 13 });
    }

    pub fn onAction(self: *TextLayout, act: Action) !void {
        switch (act) {
            .link => self.opened = true,
        }
        self.dirty = true;
    }

    pub fn consumeNeedsRebuild(self: *TextLayout) bool {
        defer self.dirty = false;
        return self.dirty;
    }
};

pub const main = zer0.entry(TextLayout, .{ .title = "Text layout", .app_id = "zer0-text-layout", .width = 560, .height = 420 });
