//! Pixel goldens for drawing: turned and tilted shapes, gradients, shadows,
//! images, canvas paths and custom materials. Run by `zig build test-goldens`.
const std = @import("std");
const zer0 = @import("zer0").engine;
const goldens = @import("goldens.zig");

const Rotated = struct {
    pub const Action = union(enum) { none };
    pub const ui_fonts = goldens.fonts;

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
    pub const ui_fonts = goldens.fonts;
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

const Fills = struct {
    pub const Action = union(enum) { none };
    pub const ui_fonts = goldens.fonts;

    pub fn init(_: *zer0.Graph) !Fills {
        return .{};
    }

    const rainbow = [_]zer0.ui.view.GradientStop{
        .{ .position = 0, .color = .val(.rgbHex(0xff595e, 1)) },
        .{ .position = 0.25, .color = .val(.rgbHex(0xffca3a, 1)) },
        .{ .position = 0.5, .color = .val(.rgbHex(0x8ac926, 1)) },
        .{ .position = 0.75, .color = .val(.rgbHex(0x1982c4, 1)) },
        .{ .position = 1, .color = .val(.rgbHex(0x6a4c93, 1)) },
    };
    const hard = [_]zer0.ui.view.GradientStop{
        .{ .position = 0, .color = .val(.rgbHex(0xffffff, 1)) },
        .{ .position = 0.5, .color = .val(.rgbHex(0xffffff, 1)) },
        .{ .position = 0.5, .color = .val(.rgbHex(0x222222, 1)) },
        .{ .position = 1, .color = .val(.rgbHex(0x222222, 0.2)) },
    };

    pub fn view(_: *Fills, v: *zer0.View(Action)) !void {
        var root = try v.column(.root, .{ .padding = .all(16), .gap = 20, .width = .{ .percent = 1 }, .height = .{ .percent = 1 }, .background = .val(.rgbHex(0xe9edf2, 1)) });
        var gr = try root.row(.grads, .{ .gap = 16 });
        const box = zer0.ui.props.Length{ .px = 80 };
        _ = try gr.column(.linear, .{ .width = .{ .px = 140 }, .height = box, .corner_radius = 12, .gradient = .{ .stops = &rainbow } });
        _ = try gr.column(.radial, .{ .width = box, .height = box, .corner_radius = 40, .gradient = .{ .kind = .radial, .stops = &rainbow, .axis = .{ 0.5, 0.5, 0.5, 0 } } });
        _ = try gr.column(.conic, .{ .width = box, .height = box, .corner_radius = 40, .gradient = .{ .kind = .conic, .stops = &rainbow, .axis = .{ 0.5, 0.5, -std.math.pi / 2.0, 0 } } });
        _ = try gr.column(.hard, .{ .width = box, .height = box, .background = .val(.rgbHex(0xff0000, 1)), .gradient = .{ .stops = &hard, .axis = .{ 0, 0, 1, 1 } } });

        var sh = try root.row(.shadows, .{ .gap = 28, .padding = .all(8) });
        _ = try sh.column(.offset, .{ .width = box, .height = box, .corner_radius = 12, .background = .val(.rgbHex(0xffffff, 1)), .shadows = &.{.{ .offset_x = 6, .offset_y = 8, .blur = 6, .color = .val(.rgbHex(0x203040, 0.45)) }} });
        _ = try sh.column(.multi, .{ .width = box, .height = box, .corner_radius = 12, .background = .val(.rgbHex(0xffffff, 1)), .shadows = &.{
            .{ .offset_y = 1, .blur = 1.5, .color = .val(.rgbHex(0x000000, 0.3)) },
            .{ .offset_y = 10, .blur = 12, .spread = -4, .color = .val(.rgbHex(0x3a86ff, 0.6)) },
        } });
        _ = try sh.column(.spread, .{ .width = box, .height = box, .corner_radius = 12, .background = .val(.rgbHex(0xffffff, 1)), .shadows = &.{.{ .offset_y = 0, .blur = 0, .spread = 6, .color = .val(.rgbHex(0xff006e, 0.8)) }} });
        _ = try sh.column(.inset, .{ .width = box, .height = box, .corner_radius = 12, .background = .val(.rgbHex(0xdde3ea, 1)), .shadows = &.{.{ .offset_x = 4, .offset_y = 6, .blur = 6, .inset = true, .color = .val(.rgbHex(0x000000, 0.5)) }} });
        _ = try sh.column(.squircle, .{ .width = box, .height = box, .corner_radius = 22, .continuous_corners = true, .background = .val(.rgbHex(0x1b998b, 1)), .border_width = 3, .border_color = .val(.rgbHex(0x0b3954, 1)) });
        _ = try sh.column(.circle, .{ .width = box, .height = box, .corner_radius = 22, .background = .val(.rgbHex(0x1b998b, 1)), .border_width = 3, .border_color = .val(.rgbHex(0x0b3954, 1)) });
    }

    pub fn onAction(_: *Fills, _: Action) !void {}
};

test "golden: multi-stop, radial, conic and hard-edged gradients; offset, layered, spread and inset shadows; squircle corners" {
    const a = std.testing.allocator;
    var g = try goldens.Gpu.init(a);
    defer g.deinit(a);
    var h = try zer0.testing.Harness(Fills).initOn(a, std.testing.io, g.dev, .init(620, 250), {});
    defer h.deinit();
    try h.frame();
    try goldens.expectGolden(&h, "fills");
}

const Tilt = struct {
    pub const Action = union(enum) { none };
    pub const ui_fonts = goldens.fonts;

    pub fn init(_: *zer0.Graph) !Tilt {
        return .{};
    }

    pub fn view(_: *Tilt, v: *zer0.View(Action)) !void {
        var root = try v.row(.root, .{ .padding = .all(30), .gap = 40, .align_items = .center, .width = .{ .percent = 1 }, .height = .{ .percent = 1 }, .background = .val(.rgbHex(0x14161c, 1)) });
        var card = try root.column(.card, .{ .width = .{ .px = 120 }, .height = .{ .px = 150 }, .corner_radius = 16, .clip = .rounded, .background = .val(.rgbHex(0x3a86ff, 1)), .rotation_y = .val(0.7), .perspective = 300, .padding = .all(10), .gap = 8 });
        _ = try card.column(.band, .{ .width = .{ .px = 140 }, .height = .{ .px = 30 }, .background = .val(.rgbHex(0xffbe0b, 1)) });
        _ = try card.column(.dot, .{ .width = .{ .px = 40 }, .height = .{ .px = 40 }, .corner_radius = 20, .background = .val(.rgbHex(0xffffff, 1)) });
        _ = try root.column(.leaning, .{ .width = .{ .px = 120 }, .height = .{ .px = 150 }, .corner_radius = 16, .background = .val(.rgbHex(0xfb5607, 1)), .border_width = 4, .border_color = .val(.rgbHex(0xffffff, 1)), .rotation_x = .val(0.6), .perspective = 300 });
    }

    pub fn onAction(_: *Tilt, _: Action) !void {}
};

test "golden: cards tilted in perspective, with a clipped child" {
    const a = std.testing.allocator;
    var g = try goldens.Gpu.init(a);
    defer g.deinit(a);
    var h = try zer0.testing.Harness(Tilt).initOn(a, std.testing.io, g.dev, .init(380, 230), {});
    defer h.deinit();
    try h.frame();
    try goldens.expectGolden(&h, "tilt");
}

const CanvasArt = struct {
    pub const Action = union(enum) { none };
    pub const ui_fonts = goldens.fonts;
    card: []const u8 = "",

    pub fn init(_: *zer0.Graph) !CanvasArt {
        return .{};
    }

    const C = zer0.Color;
    const cp = zer0.ui.custom_paint;
    const warm = [_]cp.Stop{ .{ .position = 0, .color = C.fromHex(0xff595eff) }, .{ .position = 0.5, .color = C.fromHex(0xffca3aff) }, .{ .position = 1, .color = C.fromHex(0x8ac926ff) } };
    const cool = [_]cp.Stop{ .{ .position = 0, .color = C.fromHex(0xffffffff) }, .{ .position = 1, .color = C.fromHex(0x1982c4ff) } };

    fn paint(raw: ?*anyopaque, list: *zer0.PaintList) anyerror!void {
        const self: *CanvasArt = @ptrCast(@alignCast(raw.?));
        // A five-point star: nonzero fills its middle, even-odd leaves a hole.
        inline for (.{ .nonzero, .even_odd }, 0..) |rule, i| {
            var star = list.path();
            const cx: f32 = 45 + @as(f32, @floatFromInt(i)) * 90;
            for (0..5) |k| {
                const a = -std.math.pi / 2.0 + @as(f32, @floatFromInt(k * 2 % 5)) * std.math.tau / 5.0;
                if (k == 0) try star.moveTo(cx + 35 * @cos(a), 50 + 35 * @sin(a)) else try star.lineTo(cx + 35 * @cos(a), 50 + 35 * @sin(a));
            }
            try star.close();
            try list.fill(star.end(), .color(C.fromHex(0xffca3aff)), rule);
        }
        // Gradient fills: linear rounded rectangle, radial and conic circles.
        var rr = list.path();
        try rr.roundedRect(.init(190, 15, 90, 70), 18);
        try list.fill(rr.end(), .{ .linear = .{ .start = .init(190, 15), .end = .init(280, 85), .stops = &warm } }, .nonzero);
        var c1 = list.path();
        try c1.circle(330, 50, 35);
        try list.fill(c1.end(), .{ .radial = .{ .center = .init(320, 40), .radius = 45, .stops = &cool } }, .nonzero);
        var c2 = list.path();
        try c2.circle(415, 50, 35);
        try list.fill(c2.end(), .{ .conic = .{ .center = .init(415, 50), .stops = &warm } }, .nonzero);

        // Strokes: miter, round and bevel joins on a zigzag; caps; dashes; a curve.
        inline for (.{ .miter, .round, .bevel }, 0..) |join, i| {
            var z = list.path();
            const x0: f32 = 15 + @as(f32, @floatFromInt(i)) * 75;
            try z.moveTo(x0, 160);
            try z.lineTo(x0 + 20, 115);
            try z.lineTo(x0 + 40, 160);
            try z.lineTo(x0 + 60, 125);
            try list.stroke(z.end(), .color(C.fromHex(0xf1faeeff)), .{ .width = 9, .join = join, .cap = if (i == 1) .round else .butt });
        }
        var dashed = list.path();
        try dashed.moveTo(250, 120);
        try dashed.lineTo(440, 120);
        try list.stroke(dashed.end(), .{ .linear = .{ .start = .init(250, 0), .end = .init(440, 0), .stops = &warm } }, .{ .width = 6, .dash = &.{ 18, 8 }, .cap = .square });
        var curve = list.path();
        try curve.moveTo(250, 165);
        try curve.cubicTo(300, 120, 360, 200, 440, 145);
        try list.stroke(curve.end(), .color(C.fromHex(0x3a86ffff)), .{ .width = 3, .cap = .round });

        // A turned frame with a rounded clip, a picture and text.
        try list.pushTransform(zer0.ui.custom_paint.Affine.rotate(-0.2).then(.translate(40, 215)));
        try list.pushRoundedClip(.init(0, 0, 120, 60), 14);
        try list.fillRect(.init(0, 0, 120, 60), C.fromHex(0x6a4c93ff), 0);
        try list.image(.{ .static_bytes = self.card }, .init(60, 0, 60, 60), .{});
        try list.popClip();
        try list.popTransform();
        try list.text(.init(200, 205), "Canvas text", .{ .size = 20, .color = C.fromHex(0xffffffff) });
    }

    pub fn view(self: *CanvasArt, v: *zer0.View(Action)) !void {
        var root = try v.column(.root, .{ .width = .{ .percent = 1 }, .height = .{ .percent = 1 }, .background = .val(.rgbHex(0x1d2430, 1)) });
        try root.canvasWith(.art, .{ .width = .{ .px = 460 }, .height = .{ .px = 290 }, .paint_fn = paint, .ctx = self, .accessible_name = "art" });
    }

    pub fn onAction(_: *CanvasArt, _: Action) !void {}
};

test "golden: canvas paths, fill rules, gradient paints, joins, caps, dashes, transforms, clips, images and text" {
    const a = std.testing.allocator;
    var g = try goldens.Gpu.init(a);
    defer g.deinit(a);
    const card = try zer0.app.image_cache.testCard(a, 64, 64);
    defer a.free(card);
    var h = try zer0.testing.Harness(CanvasArt).initOn(a, std.testing.io, g.dev, .init(460, 290), {});
    defer h.deinit();
    h.app().card = card;
    h.rt.needs_rebuild = true;
    try h.frame();
    h.rt.awaitImages();
    try h.frame();
    try goldens.expectGolden(&h, "canvas");
}

const Foil = struct {
    pub const Action = union(enum) { none };
    pub const ui_fonts = goldens.fonts;
    material: ?zer0.MaterialId = null,
    card: []const u8 = "",

    pub fn init(_: *zer0.Graph) !Foil {
        return .{};
    }

    pub fn view(self: *Foil, v: *zer0.View(Action)) !void {
        var root = try v.row(.root, .{ .padding = .all(20), .gap = 20, .width = .{ .percent = 1 }, .height = .{ .percent = 1 }, .background = .val(.rgbHex(0x101318, 1)) });
        const id = self.material orelse return;
        const params: zer0.renderer.abi.FoilParams = .{
            .pointer_tilt = .{ 0.3, 0.4, 0, 0.5 },
            .size_strength_phase = .{ 120, 160, 1, 0 },
            .tint_opacity = .{ 1, 0.85, 0.4, 1 },
        };
        const textures = [_]zer0.ImageSource{ .{ .static_bytes = self.card }, .{ .texture = 9001 } };
        var card = try root.material(.foil, id, std.mem.asBytes(&params), &textures, .{ .container = .{ .width = .{ .px = 120 }, .height = .{ .px = 160 }, .corner_radius = 14, .padding = .all(10) } });
        _ = try card.column(.chip, .{ .width = .{ .px = 30 }, .height = .{ .px = 22 }, .corner_radius = 4, .background = .val(.rgbHex(0xd4af37, 1)) });
        // The same material, tilted, through the same pipeline.
        _ = try root.material(.tilted, id, std.mem.asBytes(&params), &textures, .{ .container = .{ .width = .{ .px = 120 }, .height = .{ .px = 160 }, .corner_radius = 14, .rotation_y = .val(-0.5), .perspective = 400 } });
    }

    pub fn onAction(_: *Foil, _: Action) !void {}
};

test "golden: a custom shader material (the two-texture foil) drawn through View.material" {
    const a = std.testing.allocator;
    var g = try goldens.Gpu.init(a);
    defer g.deinit(a);
    const card = try zer0.app.image_cache.testCard(a, 64, 64);
    defer a.free(card);
    var h = try zer0.testing.Harness(Foil).initOn(a, std.testing.io, g.dev, .init(320, 200), {});
    defer h.deinit();
    // The mask: bright on the left, dark on the right.
    var mask: [16 * 16 * 4]u8 = undefined;
    for (0..16) |y| for (0..16) |x| {
        const v: u8 = @intCast(255 - x * 16);
        mask[(y * 16 + x) * 4 ..][0..4].* = .{ v, v, v, 255 };
    };
    try h.rt.createRgbaTexture(9001, 16, 16, &mask);
    h.app().material = try h.rt.registerMaterial(.{
        .fragment = &zer0.renderer.shaders.ui_material_foil_frag,
        .uniform_size = @sizeOf(zer0.renderer.abi.FoilParams),
        .texture_count = 2,
        .label = "foil",
    });
    h.app().card = card;
    h.rt.needs_rebuild = true;
    try h.frame();
    h.rt.awaitImages();
    try h.frame();
    try goldens.expectGolden(&h, "material_foil");
}

const Glass = struct {
    pub const Action = union(enum) { none };
    pub const ui_fonts = goldens.fonts;

    pub fn init(_: *zer0.Graph) !Glass {
        return .{};
    }

    pub fn view(_: *Glass, v: *zer0.View(Action)) !void {
        var root = try v.column(.root, .{ .width = .{ .percent = 1 }, .height = .{ .percent = 1 } });
        var stripes = try root.row(.stripes, .{ .width = .{ .percent = 1 }, .height = .{ .percent = 1 } });
        for (0..10) |i| _ = try stripes.column(i, .{ .flex_grow = 1, .background = .val(if (i % 2 == 0) .rgbHex(0xff006e, 1) else .rgbHex(0x3a86ff, 1)) });
        _ = try root.column(.pane, .{ .position = .absolute, .inset = .{ .left = 30, .top = 30 }, .width = .{ .px = 180 }, .height = .{ .px = 90 }, .corner_radius = 20, .continuous_corners = true, .backdrop_blur = 10, .glass_tint = .val(.rgbHex(0xffffff, 0.2)), .border_width = 1, .border_color = .val(.rgbHex(0xffffff, 0.5)) });
        _ = try root.column(.soft, .{ .position = .absolute, .inset = .{ .left = 240, .top = 40 }, .width = .{ .px = 90 }, .height = .{ .px = 70 }, .corner_radius = 12, .content_blur = 4, .background = .val(.rgbHex(0xffffff, 1)) });
    }

    pub fn onAction(_: *Glass, _: Action) !void {}
};

test "golden: backdrop blur, glass tint and content blur on plain containers" {
    const a = std.testing.allocator;
    var g = try goldens.Gpu.init(a);
    defer g.deinit(a);
    var h = try zer0.testing.Harness(Glass).initOn(a, std.testing.io, g.dev, .init(360, 150), {});
    defer h.deinit();
    try h.frame();
    try goldens.expectGolden(&h, "glass");
}
