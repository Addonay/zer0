//! Pixel goldens for drawing: turned and tilted shapes, gradients, shadows,
//! images, canvas paths and custom materials. Run by `zig build test-goldens`.
const std = @import("std");
const zer0 = @import("zer0");
const goldens = @import("goldens.zig");

const Rotated = struct {
    pub const Action = union(enum) { none };

    pub fn init(_: *zer0.Graph) !Rotated {
        return .{};
    }

    pub fn view(_: *Rotated, v: *zer0.View(Action)) !void {
        var root = try v.row(.root, .{ .padding = .all(24), .gap = 36, .align_items = .center, .width = .{ .percent = 1 }, .height = .{ .percent = 1 }, .background = .val(.rgbHex(0x101820, 1)) });
        _ = try root.column(.card, .{ .width = .{ .px = 90 }, .height = .{ .px = 60 }, .corner_radius = 14, .background = .val(.rgbHex(0x3a86ff, 1)), .border_width = 3, .border_color = .val(.rgbHex(0xffbe0b, 1)), .rotation = .val(0.5) });
        _ = try root.column(.shadowed, .{ .width = .{ .px = 70 }, .height = .{ .px = 70 }, .corner_radius = 10, .background = .val(.rgbHex(0xf1faee, 1)), .shadow_radius = 6, .rotation = .val(-0.35) });
        var glyphs = try root.column(.glyphs, .{ .gap = 6 });
        try glyphs.glyph(.check, .check, .{ .size = 40, .color = .val(.rgbHex(0xffffff, 1)) });
        try glyphs.glyph(.close, .close, .{ .size = 40, .color = .val(.rgbHex(0xffffff, 1)) });
    }

    pub fn onAction(_: *Rotated, _: Action) !void {}
};

test "golden: rotated rounded rectangles keep their corners, glyph strokes are solid bars" {
    const a = std.testing.allocator;
    var g = try goldens.Gpu.init(a);
    defer g.deinit(a);
    var h = try zer0.testing.Harness(Rotated).initOn(a, std.testing.io, g.dev, .init(360, 200), {});
    defer h.deinit();
    try h.frame();
    try goldens.expectGolden(&h, "rotated_shapes");
}
