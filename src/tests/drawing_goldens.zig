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

const Images = struct {
    pub const Action = union(enum) { none };
    card: []const u8 = "",

    pub fn init(_: *zer0.Graph) !Images {
        return .{};
    }

    pub fn view(self: *Images, v: *zer0.View(Action)) !void {
        var root = try v.row(.root, .{ .padding = .all(12), .gap = 12, .align_items = .center, .width = .{ .percent = 1 }, .height = .{ .percent = 1 }, .background = .val(.rgbHex(0x202830, 1)) });
        const src: zer0.ui.view.ImageSource = .{ .static_bytes = self.card };
        const box = zer0.ui.props.Length{ .px = 72 };
        inline for (.{ .fill, .contain, .cover, .none, .scale_down }, 0..) |fit, i| {
            var frame = try root.column(i, .{ .border_width = 1, .border_color = .val(.rgbHex(0x506070, 1)) });
            try frame.image(.pic, src, .{ .width = box, .height = box, .fit = fit, .corner_radius = 10, .alignment = .{ 0, 1 } });
        }
        try root.image(.broken, .{ .bytes = "nope" }, .{ .width = box, .height = box, .corner_radius = 10 });
    }

    pub fn onAction(_: *Images, _: Action) !void {}
};

test "golden: image fit modes, rounded corners, alpha and the error placeholder" {
    const a = std.testing.allocator;
    var g = try goldens.Gpu.init(a);
    defer g.deinit(a);
    const card = try zer0.app.image_cache.testCard(a, 96, 48);
    defer a.free(card);
    var h = try zer0.testing.Harness(Images).initOn(a, std.testing.io, g.dev, .init(500, 100), {});
    defer h.deinit();
    h.app().card = card;
    h.rt.needs_rebuild = true;
    try h.frame();
    h.rt.awaitImages();
    try h.frame();
    try goldens.expectGolden(&h, "images");
}
