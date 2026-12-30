//! A page with a header, two sidebars and a footer, laid out as a grid
//! (`zig build run-grid-layout`). Make the window narrow and the parts stack.
const zer0 = @import("zer0");

const GridLayout = struct {
    pub const Action = enum { none };
    const View = zer0.View(Action);

    pub fn init(_: *zer0.Graph) !GridLayout {
        return .{};
    }

    pub fn view(self: *GridLayout, v: *View) !void {
        // Asks for the width this part gets, not the window's.
        try v.adaptive(.page, .{ .breakpoints = &.{480}, .container = .{ .width = .fill, .height = .fill, .padding = .all(12) } }, self, build);
    }

    fn build(_: *GridLayout, v: *View, layout: usize) anyerror!void {
        const wide = layout == 1;
        var g = try v.grid(.grid, .{
            .columns = if (wide) .{ .tracks = &.{ .px(130), .fr(1), .px(130) } } else .{ .count = 1 },
            .rows = if (wide) .{ .tracks = &.{ .px(64), .fr(1), .px(48) } } else .{ .tracks = &.{ .px(64), .px(64), .fr(1), .px(64), .px(48) } },
            .gap = 10,
            .container = .{ .flex_grow = 1, .width = .fill },
        });
        const across: u16 = if (wide) 3 else 1;
        try part(&g, "Header", 0x3e63dd, across);
        try part(&g, "Contents", 0x8e4ec6, 1);
        try part(&g, "Main", 0x46a758, 1);
        try part(&g, "Notes", 0xf5a524, 1);
        try part(&g, "Footer", 0xe5484d, across);
    }

    fn part(g: *View, comptime name: []const u8, color: u24, across: u16) !void {
        var box = try g.panel(@as([]const u8, name), .{ .column_span = across, .corner_radius = 8, .align_items = .center, .justify_content = .center, .background = .val(.rgbHex(color, 0.85)) });
        try box.label(.name, name, .{ .color = .val(.white), .weight = 600 });
    }

    pub fn onAction(_: *GridLayout, _: Action) !void {}
};

pub const main = zer0.entry(GridLayout, .{ .title = "Grid layout", .app_id = "zer0-grid-layout", .width = 640, .height = 460 });
