//! A type specimen (`zig build run-typography`): the sizes of one family,
//! every printable ASCII character, OpenType features, and scripts the font
//! does not have itself. The button switches between the system's font and
//! Lilex, which the app ships.
const std = @import("std");
const zer0 = @import("zer0");

const pangram = "Sphinx of black quartz, judge my vow";
const families = [_]?[]const u8{ null, "Lilex" };

const Typography = struct {
    pub const Action = union(enum) { family: usize };

    /// Fonts the app ships. The first is also the one for text that names no
    /// family, here the button's.
    pub const ui_fonts: []const zer0.FontFace = &.{
        .{ .family = "Lilex", .bytes = @embedFile("assets/Lilex-Regular.ttf") },
    };

    family: zer0.Cell(usize),

    pub fn init(graph: *zer0.Graph) !Typography {
        return .{ .family = try .create(graph, 1) };
    }

    pub fn view(self: *Typography, v: *zer0.View(Action)) !void {
        const chosen = try v.read(self.family);
        const family = families[chosen] orelse "sans-serif";
        var page = try v.scroll(.page, .{ .width = .fill, .height = .fill, .padding = .all(28), .gap = 18 });
        try page.segmented(.family, .{ .options = &.{ "System", "Lilex" }, .selected = chosen, .accessible_name = "Font", .change = .to(.family) });

        for ([_]f32{ 30, 24, 18, 14, 11 }) |size| {
            var line = try page.row(@as(u64, @trunc(size)), .{ .gap = 16, .align_items = .baseline, .flex_shrink = 0 });
            var buf: [8]u8 = undefined;
            try line.label(.size, try std.fmt.bufPrint(&buf, "{d:.0}", .{size}), .{ .width = .{ .px = 28 }, .color = .theme(.muted), .font_size = 12 });
            try line.label(.text, pangram, .{ .font_size = size, .family = family });
        }
        try page.divider(.line_1, .{});

        var chars = try page.grid(.chars, .{ .columns = .autoFill(&.{.px(34)}), .gap = 4 });
        for (0x21..0x7f) |c| {
            var cell = try chars.panel(c, .{ .height = .{ .px = 34 }, .corner_radius = 4, .background = .theme(.surface), .align_items = .center, .justify_content = .center });
            try cell.label(.char, &.{@intCast(c)}, .{ .font_size = 17, .family = family });
        }
        try page.divider(.line_2, .{});

        var figures = try page.row(.figures, .{ .gap = 28 });
        try figures.label(.plain, "1111 0000 != >=", .{ .family = family });
        try figures.label(.tabular, "1111 0000 != >=", .{ .family = family, .features = &.{ .{ .tag = "tnum".* }, .{ .tag = "calt".*, .value = 0 } } });
        for ([_][]const u8{ "你好，世界", "こんにちは、カタカナ", "안녕하세요", "Привет, мир" }, 0..) |text, i| {
            try page.label(i, text, .{ .font_size = 18, .family = family });
        }
    }

    pub fn onAction(self: *Typography, act: Action) !void {
        try self.family.set(act.family);
    }
};

pub const main = zer0.entry(Typography, .{ .title = "Typography", .app_id = "zer0-typography", .width = 760, .height = 820 });
