//! Drawing in zer0 (`zig build run-drawing`, `--smoke` draws three frames).
//! Pass an image file as the first argument to see it decoded from disk.
//!
//! - Pictures: the five fit modes, rounded corners, a file from disk and the
//!   placeholder of one that cannot be decoded.
//! - Fills: multi-stop linear, radial and conic gradients; offset, layered,
//!   spread and inset shadows; squircle corners next to circular ones.
//! - A card tilted in perspective with the sliders; presses on it land where
//!   it is drawn.
//! - Frosted glass over a busy background.
//! - A custom shader material (the two-texture foil) registered with the
//!   application, its band following the slider.
//! - A canvas with paths, fill rules, gradient paint, joins, caps, dashes,
//!   transforms, clips, a picture and text, that only answers presses on
//!   what it painted.
const std = @import("std");
const zer0 = @import("zer0");

const C = zer0.Color;
const cp = zer0.ui.custom_paint;

const Init = struct {
    foil: zer0.MaterialId,
    file: ?[]const u8,
};

const Drawing = struct {
    pub const Action = union(enum) {
        tilt_x: f32,
        tilt_y: f32,
        band: f32,
        card_pressed,
    };

    graph: *zer0.Graph,
    allocator: std.mem.Allocator,
    foil: zer0.MaterialId,
    file: ?[]const u8,
    art: []u8,
    mask: []u8,
    tilt_x: zer0.Cell(f32),
    tilt_y: zer0.Cell(f32),
    band: zer0.Cell(f32),
    presses: zer0.Cell(u32),

    pub fn initWith(allocator: std.mem.Allocator, graph: *zer0.Graph, ctx: Init) !Drawing {
        const art = try zer0.app.image_cache.testPngWith(allocator, 128, 96, artPixel);
        errdefer allocator.free(art);
        const mask = try zer0.app.image_cache.testPngWith(allocator, 32, 32, maskPixel);
        return .{
            .graph = graph,
            .allocator = allocator,
            .foil = ctx.foil,
            .file = ctx.file,
            .art = art,
            .mask = mask,
            .tilt_x = try .create(graph, 0.25),
            .tilt_y = try .create(graph, -0.45),
            .band = try .create(graph, 0.3),
            .presses = try .create(graph, 0),
        };
    }

    pub fn deinit(self: *Drawing) void {
        self.allocator.free(self.art);
        self.allocator.free(self.mask);
    }

    /// A sunset over hills, so cropping and fitting are easy to see.
    fn artPixel(x: u32, y: u32, w: u32, h: u32) [4]u8 {
        const fx = @as(f32, @floatFromInt(x)) / @as(f32, @floatFromInt(w));
        const fy = @as(f32, @floatFromInt(y)) / @as(f32, @floatFromInt(h));
        const hill = 0.62 + 0.12 * @sin(fx * 9.0);
        if (fy > hill) return .{ 30, @intFromFloat(90 + 60 * fy), 60, 255 };
        const dx = fx - 0.7;
        const dy = fy - 0.45;
        if (dx * dx + dy * dy < 0.012) return .{ 255, 220, 120, 255 };
        return .{ @intFromFloat(250 - 90 * fy), @intFromFloat(120 + 60 * fy), @intFromFloat(90 + 120 * fy), 255 };
    }

    fn maskPixel(x: u32, y: u32, w: u32, _: u32) [4]u8 {
        const v: u8 = if ((x / 4 + y / 4) % 2 == 0) 255 else @intCast(@min(255, x * 255 / w));
        return .{ v, v, v, 255 };
    }

    fn paintCanvas(raw: ?*anyopaque, list: *zer0.PaintList) anyerror!void {
        const self: *Drawing = @ptrCast(@alignCast(raw.?));
        const warm = [_]cp.Stop{ .{ .position = 0, .color = C.fromHex(0xff595eff) }, .{ .position = 0.5, .color = C.fromHex(0xffca3aff) }, .{ .position = 1, .color = C.fromHex(0x8ac926ff) } };
        inline for (.{ .nonzero, .even_odd }, 0..) |rule, i| {
            var star = list.path();
            const cx: f32 = 40 + @as(f32, @floatFromInt(i)) * 80;
            for (0..5) |k| {
                const a = -std.math.pi / 2.0 + @as(f32, @floatFromInt(k * 2 % 5)) * std.math.tau / 5.0;
                if (k == 0) try star.moveTo(cx + 32 * @cos(a), 45 + 32 * @sin(a)) else try star.lineTo(cx + 32 * @cos(a), 45 + 32 * @sin(a));
            }
            try star.close();
            try list.fill(star.end(), .color(C.fromHex(0xffca3aff)), rule);
        }
        var blob = list.path();
        try blob.moveTo(180, 20);
        try blob.cubicTo(260, 0, 280, 90, 200, 80);
        try blob.quadTo(150, 75, 180, 20);
        try blob.close();
        try list.fill(blob.end(), .{ .linear = .{ .start = .init(170, 10), .end = .init(270, 80), .stops = &warm } }, .nonzero);
        inline for (.{ .miter, .round, .bevel }, 0..) |join, i| {
            var z = list.path();
            const x0: f32 = 15 + @as(f32, @floatFromInt(i)) * 70;
            try z.moveTo(x0, 145);
            try z.lineTo(x0 + 18, 105);
            try z.lineTo(x0 + 36, 145);
            try z.lineTo(x0 + 54, 115);
            try list.stroke(z.end(), .color(C.fromHex(0xf1faeeff)), .{ .width = 8, .join = join, .cap = if (i == 1) .round else .butt });
        }
        var dash = list.path();
        try dash.moveTo(230, 110);
        try dash.lineTo(330, 110);
        try list.stroke(dash.end(), .{ .conic = .{ .center = .init(280, 110), .stops = &warm } }, .{ .width = 5, .dash = &.{ 12, 6 }, .cap = .round });
        try list.pushTransform(cp.Affine.rotate(-0.15).then(.translate(230, 125)));
        try list.pushRoundedClip(.init(0, 0, 100, 50), 12);
        try list.image(.{ .static_bytes = self.art }, .init(0, 0, 100, 75), .{});
        try list.popClip();
        try list.popTransform();
        try list.text(.init(20, 160), "The pointer finds only what is painted", .{ .size = 13, .color = C.fromHex(0xc8d0dcff) });
    }

    pub fn view(self: *Drawing, v: *zer0.View(Action)) !void {
        const tx = try v.read(self.tilt_x);
        const ty = try v.read(self.tilt_y);
        const band = try v.read(self.band);
        const presses = try v.read(self.presses);
        var root = try v.scroll(.root, .{ .width = .fill, .height = .fill });
        var page = try root.column(.page, .{ .padding = .all(20), .gap = 22, .width = .fill, .background = .val(.rgbHex(0x161a22, 1)) });

        try page.heading(.pictures_title, "Pictures", .{ .heading_level = 2 });
        var pictures = try page.row(.pictures, .{ .gap = 12, .align_items = .center });
        const box = zer0.ui.props.Length{ .px = 96 };
        inline for (.{ .fill, .contain, .cover, .none, .scale_down }, 0..) |fit, i| {
            var cell = try pictures.column(i, .{ .gap = 4, .align_items = .center });
            try cell.image(.pic, .{ .static_bytes = self.art }, .{ .width = box, .height = box, .fit = fit, .corner_radius = 12, .accessible_name = @tagName(fit) });
            try cell.label(.name, @tagName(fit), .{ .font_size = 12 });
        }
        if (self.file) |path| try pictures.image(.file, .{ .path = path }, .{ .width = box, .height = box, .fit = .cover, .corner_radius = 12, .continuous_corners = true, .accessible_name = "from disk" });
        try pictures.image(.broken, .{ .bytes = "not a picture" }, .{ .width = box, .height = box, .corner_radius = 12 });

        try page.heading(.fills_title, "Gradients, shadows, corners", .{ .heading_level = 2 });
        var fills = try page.row(.fills, .{ .gap = 24, .padding = .all(8) });
        const stops = [_]zer0.GradientStop{
            .{ .position = 0, .color = .val(.rgbHex(0xff595e, 1)) },
            .{ .position = 0.3, .color = .val(.rgbHex(0xffca3a, 1)) },
            .{ .position = 0.6, .color = .val(.rgbHex(0x8ac926, 1)) },
            .{ .position = 1, .color = .val(.rgbHex(0x1982c4, 1)) },
        };
        _ = try fills.column(.linear, .{ .width = box, .height = box, .corner_radius = 14, .gradient = .{ .stops = &stops, .axis = .{ 0, 0, 1, 1 } } });
        _ = try fills.column(.radial, .{ .width = box, .height = box, .corner_radius = 48, .gradient = .{ .kind = .radial, .stops = &stops, .axis = .{ 0.5, 0.5, 0.5, 0 } } });
        _ = try fills.column(.conic, .{ .width = box, .height = box, .corner_radius = 48, .gradient = .{ .kind = .conic, .stops = &stops, .axis = .{ 0.5, 0.5, 0, 0 } } });
        const white = zer0.Input(zer0.Color).val(.rgbHex(0xf4f6f8, 1));
        _ = try fills.column(.lifted, .{ .width = box, .height = box, .corner_radius = 14, .background = white, .shadows = &.{
            .{ .offset_y = 1, .blur = 2, .color = .val(.rgbHex(0x000000, 0.35)) },
            .{ .offset_y = 12, .blur = 24, .spread = -4, .color = .val(.rgbHex(0x000000, 0.5)) },
        } });
        _ = try fills.column(.glow, .{ .width = box, .height = box, .corner_radius = 14, .background = white, .shadows = &.{.{ .blur = 18, .spread = 2, .color = .val(.rgbHex(0x3a86ff, 0.9)) }} });
        _ = try fills.column(.pressed, .{ .width = box, .height = box, .corner_radius = 14, .background = .val(.rgbHex(0xc9d1db, 1)), .shadows = &.{.{ .offset_x = 3, .offset_y = 4, .blur = 8, .inset = true, .color = .val(.rgbHex(0x000000, 0.45)) }} });
        _ = try fills.column(.squircle, .{ .width = box, .height = box, .corner_radius = 28, .continuous_corners = true, .background = .val(.rgbHex(0x1b998b, 1)) });

        try page.heading(.tilt_title, "Perspective", .{ .heading_level = 2 });
        var tilt = try page.row(.tilt, .{ .gap = 30, .align_items = .center });
        var controls = try tilt.column(.controls, .{ .gap = 8 });
        try controls.label(.x_label, "Tilt about x", .{});
        try controls.slider(.x, .{ .value = .val(tx), .min = -1, .max = 1, .change = .to(.tilt_x), .accessible_name = "Tilt about x" });
        try controls.label(.y_label, "Tilt about y", .{});
        try controls.slider(.y, .{ .value = .val(ty), .min = -1, .max = 1, .change = .to(.tilt_y), .accessible_name = "Tilt about y" });
        var card = try tilt.column(.card, .{ .width = .{ .px = 170 }, .height = .{ .px = 220 }, .corner_radius = 18, .clip = .rounded, .padding = .all(14), .gap = 10, .rotation_x = .val(tx), .rotation_y = .val(ty), .perspective = 600, .gradient = .{ .stops = &stops, .axis = .{ 0, 0, 0, 1 } } });
        try card.heading(.title, "Tilted", .{ .heading_level = 3 });
        try card.button(.press, .{ .label = "Press me", .activate = .card_pressed });

        try page.heading(.glass_title, "Glass", .{ .heading_level = 2 });
        var glass_stage = try page.column(.glass_stage, .{ .width = .{ .px = 520 }, .height = .{ .px = 140 } });
        var stripes = try glass_stage.row(.stripes, .{ .width = .fill, .height = .fill });
        for (0..12) |i| _ = try stripes.column(i, .{ .flex_grow = 1, .background = .val(if (i % 2 == 0) C.fromHex(0xff006eff) else C.fromHex(0x3a86ffff)) });
        var pane = try glass_stage.column(.pane, .{ .position = .absolute, .inset = .{ .left = 40, .top = 20 }, .width = .{ .px = 260 }, .height = .{ .px = 100 }, .corner_radius = 22, .continuous_corners = true, .backdrop_blur = 12, .glass_tint = .val(.rgbHex(0xffffff, 0.18)), .border_width = 1, .border_color = .val(.rgbHex(0xffffff, 0.4)), .padding = .all(16) });
        try pane.label(.text, "Frosted glass", .{ .font_size = 18 });

        try page.heading(.material_title, "A shader material", .{ .heading_level = 2 });
        var mat_row = try page.row(.material_row, .{ .gap = 30, .align_items = .center });
        const params: zer0.renderer.abi.FoilParams = .{
            .pointer_tilt = .{ band, 0.5, 0, band - 0.5 },
            .size_strength_phase = .{ 150, 210, 1, 0 },
            .tint_opacity = .{ 1, 0.9, 0.55, 1 },
        };
        const textures = [_]zer0.ImageSource{ .{ .static_bytes = self.art }, .{ .static_bytes = self.mask } };
        var foil = try mat_row.material(.foil, self.foil, std.mem.asBytes(&params), &textures, .{ .container = .{ .width = .{ .px = 150 }, .height = .{ .px = 210 }, .corner_radius = 16, .padding = .all(12) } });
        try foil.label(.name, "Foil", .{ .font_size = 16 });
        try mat_row.slider(.band, .{ .value = .val(band), .change = .to(.band), .accessible_name = "Foil band" });

        try page.heading(.canvas_title, "Canvas", .{ .heading_level = 2 });
        var canvas_row = try page.row(.canvas_row, .{ .gap = 20, .align_items = .center });
        try canvas_row.canvasWith(.canvas, .{ .width = .{ .px = 340 }, .height = .{ .px = 180 }, .paint_fn = paintCanvas, .ctx = self, .hit = .painted, .accessible_name = "Shapes" });
        var buf: [48]u8 = undefined;
        try canvas_row.label(.presses, try std.fmt.bufPrint(&buf, "{d} presses on the card", .{presses}), .{});
    }

    pub fn onAction(self: *Drawing, act: Action) !void {
        switch (act) {
            .tilt_x => |x| try self.tilt_x.set(x),
            .tilt_y => |y| try self.tilt_y.set(y),
            .band => |b| try self.band.set(b),
            .card_pressed => try self.presses.set((try self.presses.get()) + 1),
        }
    }
};

pub fn main(init: std.process.Init) !void {
    var args = init.minimal.args.iterate();
    _ = args.next();
    var opts: zer0.WindowOptions = .{ .title = "zer0 drawing", .app_id = "zer0-drawing", .width = 900, .height = 760 };
    var file: ?[]const u8 = null;
    while (args.next()) |arg| {
        if (std.mem.eql(u8, arg, "--smoke")) opts.frame_limit = 3 else file = arg;
    }
    const app = try zer0.Application.init(init.gpa, init.io, .{ .app_id = "zer0-drawing" });
    defer app.deinit();
    const foil = try app.registerMaterial(.{
        .fragment = &zer0.renderer.shaders.ui_material_foil_frag,
        .uniform_size = @sizeOf(zer0.renderer.abi.FoilParams),
        .texture_count = 2,
        .label = "foil",
    });
    _ = try app.open(Drawing, Init{ .foil = foil, .file = file }, opts);
    try app.run();
}
