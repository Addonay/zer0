//! A client-decorated window whose titlebar doubles as the palette switcher.
const std = @import("std");
const z = @import("zer0");
const canvas = @import("canvas");
const Canvas = canvas.Canvas;

/// Caption buttons with zer0's default geometry and a 13px glyph centered
/// inside. Hover tints stay here since they are this example's theme.
const controls = struct {
    const metrics = z.ui.window_icons.button_metrics;
    const hover: u32 = 0x39393B;
    const close_hover: u32 = 0xE81123;
    const close_ink: u32 = 0xFFFFFF;

    fn left(c: *const Canvas, index: usize) f32 {
        return metrics.left(c.width, index);
    }
    fn hit(c: *const Canvas, index: usize) bool {
        return c.hit(left(c, index), metrics.inset_top, metrics.button, metrics.button);
    }
};

const Palette = struct { name: []const u8, colors: [5]u32 };
const palettes = [_]Palette{
    .{ .name = "Persimmon", .colors = .{ 0x4b2024, 0x9d3337, 0xe35b3f, 0xffa45e, 0xffe0ab } },
    .{ .name = "Blue hour", .colors = .{ 0x131c43, 0x283b81, 0x5267cb, 0x9daeff, 0xe4e7fc } },
    .{ .name = "Glasshouse", .colors = .{ 0x132e2a, 0x236b55, 0x5a9770, 0xbada90, 0xf5f6c7 } },
};

const Studio = struct {
    index: usize = 0,
    copied: ?usize = null,
    const Self = @This();

    fn next(self: *Self) void {
        self.index = (self.index + 1) % palettes.len;
        self.copied = null;
    }
    fn swatchWidth(c: *Canvas) f32 {
        return @max(1, (c.width - 96) / 5);
    }

    pub fn event(self: *Self, c: *Canvas, e: canvas.Event) !void {
        switch (e) {
            .key => |key| switch (key) {
                .escape => c.close = true,
                .space, .right => self.next(),
                else => {},
            },
            .down => {
                if (c.my < 52) {
                    if (controls.hit(c, 2)) c.close = true else if (controls.hit(c, 1)) c.toggleMaximize() else if (controls.hit(c, 0)) c.window.minimize() else if (c.hit(16, 10, 118, 32)) self.next() else c.startMove();
                    return;
                }
                for (palettes[self.index].colors, 0..) |rgb, i| {
                    const w = swatchWidth(c);
                    if (c.hit(32 + @as(f32, @floatFromInt(i)) * (w + 8), 146, w, c.height - 216)) {
                        var buf: [8]u8 = undefined;
                        c.window.setClipboardText(try std.fmt.bufPrint(&buf, "#{X:0>6}", .{rgb}));
                        self.copied = i;
                    }
                }
            },
            else => {},
        }
    }
    pub fn draw(self: *Self, c: *Canvas) !void {
        const ink = 0xf6f3ed;
        try c.rect(0, 0, c.width, c.height, 0, 0x171719);
        try c.rect(0, 0, c.width, 52, 0, 0x242427);
        try c.rect(16, 10, 118, 32, 7, if (c.hit(16, 10, 118, 32)) 0x505054 else 0x38383d);
        try c.text(28, 16, 14, ink, "Next palette");
        try c.line(115, 22, 120, 26, 1.5, ink);
        try c.line(120, 26, 115, 30, 1.5, ink);
        if (c.width > 440) try c.text(c.width / 2 - 34, 15, 16, ink, "Swatches");
        for ([_]*const z.ui.window_icons.Icon{ &c.icons.minimize, &c.icons.maximize, &c.icons.close }, 0..) |ic, i| {
            const hovered = controls.hit(c, i);
            if (hovered) try c.rect(controls.left(c, i), controls.metrics.inset_top, controls.metrics.button, controls.metrics.button, controls.metrics.radius, if (i == 2) controls.close_hover else controls.hover);
            const under: u32 = if (!hovered) 0x242427 else if (i == 2) controls.close_hover else controls.hover;
            const tint: u32 = if (hovered and i == 2) controls.close_ink else ink;
            try c.iconIn(ic.*, controls.left(c, i), controls.metrics.inset_top, controls.metrics.button, controls.metrics.button, tint, under);
        }
        const palette = palettes[self.index];
        var buf: [48]u8 = undefined;
        try c.text(32, 77, 32, ink, palette.name);
        try c.text(c.width - 102, 94, 13, 0xa9a7ad, try std.fmt.bufPrint(&buf, "0{d}   /   03", .{self.index + 1}));
        const w = swatchWidth(c);
        for (palette.colors, 0..) |rgb, i| {
            const left = 32 + @as(f32, @floatFromInt(i)) * (w + 8);
            const dy: f32 = if (c.hit(left, 146, w, c.height - 216)) -6 else 0;
            try c.rect(left, 146 + dy, w, c.height - 216, 10, rgb);
            if (w > 75) try c.text(left + 2, c.height - 54, 14, if (self.copied == i) 0xc2e996 else ink, if (self.copied == i) "Copied!" else try std.fmt.bufPrint(&buf, "#{X:0>6}", .{rgb}));
        }
    }
};

pub fn main(init: std.process.Init) !void {
    var studio: Studio = .{};
    try canvas.run(init, &studio, .{ .title = "Swatches", .width = 740, .height = 460, .chrome = true });
}
