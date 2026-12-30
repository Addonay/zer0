//! How text wraps and where it stops (`zig build run-text-wrap`): word wrap,
//! line limits, dots at the end, scripts without spaces, and words longer
//! than the line. Drag the slider to change the width.
const std = @import("std");
const zer0 = @import("zer0");

const english = "The longest word in any of the major English language dictionaries is pneumonoultramicroscopicsilicovolcanoconiosis, a word that refers to a lung disease contracted from the inhalation of very fine silica particles, specifically from a volcano; medically, it is the same as silicosis.";
const chinese = "你好，世界。这段文字没有空格，仍然可以在任意两个字之间换行，但标点符号不会出现在行首。";
const url = "https://example.com/a/very/long/address/without/any/spaces/that/has/to/be/broken/somewhere?query=1";

const TextWrap = struct {
    pub const Action = union(enum) { width: f32 };

    width: zer0.Cell(f32),

    pub fn init(graph: *zer0.Graph) !TextWrap {
        return .{ .width = try .create(graph, 420) };
    }

    pub fn view(self: *TextWrap, v: *zer0.View(Action)) !void {
        const width = try v.read(self.width);
        var page = try v.scroll(.page, .{ .width = .fill, .height = .fill, .padding = .all(24), .gap = 16 });
        var top = try page.row(.top, .{ .gap = 12, .align_items = .center });
        try top.slider(.width, .{ .accessible_name = "Width", .min = 160, .max = 700, .step = 10, .value = .val(width), .change = .to(.width), .width = .{ .px = 260 } });
        var buf: [32]u8 = undefined;
        try top.label(.value, try std.fmt.bufPrint(&buf, "{d:.0} wide", .{width}), .{ .color = .theme(.muted) });

        const LabelOptions = zer0.ui.view.LabelOptions;
        const samples = [_]struct { []const u8, []const u8, LabelOptions }{
            .{ "Wraps", english, .{ .wrap = .word } },
            .{ "At most two lines, then dots", english, .{ .wrap = .word, .max_lines = 2, .overflow = .ellipsis } },
            .{ "At most three lines, cut", english, .{ .wrap = .word, .max_lines = 3 } },
            .{ "One line, then dots", english, .{ .overflow = .ellipsis } },
            .{ "No spaces to break at", chinese, .{ .wrap = .word } },
            .{ "Wraps between any two letters", url, .{ .wrap = .glyph } },
        };
        for (samples, 0..) |s, i| {
            const title, const text, var opts = s;
            var block = try page.column(i, .{ .gap = 4, .width = .{ .px = width }, .padding = .all(10), .corner_radius = 8, .background = .theme(.surface), .flex_shrink = 0 });
            try block.label(.title, title, .{ .font_size = 12, .color = .theme(.muted) });
            opts.width = .fill;
            opts.font_size = 14;
            try block.label(.text, text, opts);
        }
    }

    pub fn onAction(self: *TextWrap, act: Action) !void {
        try self.width.set(act.width);
    }
};

pub const main = zer0.entry(TextWrap, .{ .title = "Text wrap", .app_id = "zer0-text-wrap", .width = 780, .height = 720 });
