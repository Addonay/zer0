//! What zer0 draws (`zig build run-drawing`): pictures, gradients, shadows and
//! corners, a tilted card, glass, a shader with two pictures in it and a
//! canvas. Give it the path of a picture to see that too.
const std = @import("std");
const z = @import("zer0");
const shader = @import("shaders/drawing.zig");
const s = z.style;

pub fn main(init: std.process.Init) !void {
    var args = init.minimal.args.iterate();
    _ = args.next();

    var app = z.Application.init(init.gpa, .{ .app_id = "zer0-drawing" });
    defer app.deinit();

    var drawing: Drawing = .{
        .file = args.next(),
        .foil = try app.registerMaterial(.{
            .fragment = &spirv,
            .uniform_size = @sizeOf(shader.Uniforms),
            .texture_count = 2,
        }),
    };
    _ = try app.open(&drawing, .{ .title = "Drawing", .width = 900, .height = 760 });
    try app.run();
}

const spirv align(4) = @embedFile("drawing.spv").*;

const colors = [_]u24{ 0xff595e, 0xffca3a, 0x1982c4 };
const white: z.ThemeColor = .hex(0xf4f6f8);

/// The numbers of the pictures made in `onOpen`.
const art_id = 1;
const mask_id = 2;

const Drawing = struct {
    const UI = z.UI(Drawing);

    foil: z.MaterialId,
    file: ?[]const u8,
    tilt_x: f32 = 14,
    tilt_y: f32 = -26,
    band: f32 = 0.3,
    presses: u32 = 0,

    pub fn onOpen(_: *Drawing, window: *z.Window) !void {
        var art: [128 * 96][4]u8 = undefined;
        for (&art, 0..) |*pixel, i| pixel.* = sunset(i % 128, i / 128);
        try window.setTexture(art_id, 128, 96, @ptrCast(&art));
        var mask: [32 * 32][4]u8 = undefined;
        for (&mask, 0..) |*pixel, i| pixel.* = checks(i % 32, i / 32);
        try window.setTexture(mask_id, 32, 32, @ptrCast(&mask));
    }

    pub fn view(self: *const Drawing, ui: *UI) UI.Node {
        return ui.scroll(.{ .style = s.fill().p(5).gap(5.5), .children = &.{
            title(ui, "Pictures"),
            self.pictures(ui),
            title(ui, "Gradients, shadows and corners"),
            fills(ui),
            title(ui, "Perspective"),
            self.tilted(ui),
            title(ui, "Glass"),
            glass(ui),
            title(ui, "A shader"),
            self.shaded(ui),
            title(ui, "Canvas"),
            ui.canvas(.{
                .alt = "Stars, lines and a picture",
                .data = {},
                .paint = paint,
                .style = s.wPx(340).hPx(180),
            }),
        } });
    }

    fn title(ui: *UI, words: []const u8) UI.Node {
        return ui.text(.{
            .value = words,
            .heading = 2,
            .style = s.text(.lg).font(.semibold),
        });
    }

    // ---- pictures ----

    fn pictures(self: *const Drawing, ui: *UI) UI.Node {
        var row = ui.beginRow(.{ .style = s.gap(3) });
        for (std.enums.values(z.ImageFit)) |fit| row.append(ui.col(.{
            .style = s.gap(1).items(.center),
            .children = &.{
                ui.image(.{
                    .src = .{ .texture = art_id },
                    .alt = "A sunset over hills",
                    .fit = fit,
                    .style = s.sizePx(96).rounded(.xl),
                }),
                ui.text(.{ .value = @tagName(fit), .style = s.text(.xs).fg(.muted) }),
            },
        }));
        if (self.file) |path| row.append(ui.image(.{
            .src = .file(path),
            .alt = "Your picture",
            .fit = .cover,
            .style = s.sizePx(96).rounded(.xl),
        }));
        row.append(ui.image(.{
            .src = .embed("not a picture"),
            .alt = "A picture that is broken",
            .style = s.sizePx(96).rounded(.xl),
        }));
        return row.end();
    }

    /// Hills in front of a sun, so that it is easy to see what is cut off.
    fn sunset(column: usize, line: usize) [4]u8 {
        const x = @as(f32, @floatFromInt(column)) / 128;
        const y = @as(f32, @floatFromInt(line)) / 96;
        if (y > 0.62 + 0.12 * @sin(x * 9)) {
            return .{ 30, @trunc(90 + 60 * y), 60, 255 };
        }
        if (std.math.hypot(x - 0.7, y - 0.45) < 0.11) return .{ 255, 220, 120, 255 };
        return .{
            @trunc(250 - 90 * y),
            @trunc(120 + 60 * y),
            @trunc(90 + 120 * y),
            255,
        };
    }

    fn checks(x: usize, y: usize) [4]u8 {
        const v: u8 = if ((x / 4 + y / 4) % 2 == 0) 255 else @intCast(x * 8);
        return .{ v, v, v, 255 };
    }

    // ---- fills ----

    fn rainbow(kind: z.Gradient.Kind) z.Gradient {
        return .{
            .kind = kind,
            .from = .hex(colors[0]),
            .via = .hex(colors[1]),
            .to = .hex(colors[2]),
        };
    }

    fn fills(ui: *UI) UI.Node {
        const box = s.sizePx(96).rounded(.xl);
        const circle = s.sizePx(96).rounded(.full);
        return ui.row(.{ .style = s.gap(6).p(2), .children = &.{
            ui.box(.{ .style = box.gradient(rainbow(.linear)) }),
            ui.box(.{ .style = circle.gradient(rainbow(.radial)) }),
            ui.box(.{ .style = circle.gradient(rainbow(.conic)) }),
            ui.box(.{ .style = box.bg(white).shadow(.xl) }),
            ui.box(.{ .style = box.bg(white).shadowWith(.{
                .blur = 18,
                .spread = 2,
                .color = 0x3a86ffe6,
            }) }),
            ui.box(.{ .style = box.bg(.hex(0xc9d1db)).shadowInside(.{
                .x = 3,
                .y = 4,
                .blur = 8,
                .color = 0x00000073,
            }) }),
            ui.box(.{
                .style = s.sizePx(96).roundedPx(28).smoothCorners()
                    .bg(.hex(0x1b998b)),
            }),
        } });
    }

    /// A press lands where the button is drawn.
    fn tilted(self: *const Drawing, ui: *UI) UI.Node {
        return ui.row(.{ .style = s.gap(8).items(.center), .children = &.{
            ui.col(.{ .style = s.gap(2).w(50), .children = &.{
                ui.text(.{ .value = "Up and down" }),
                angle(ui, "Up and down", self.tilt_x, tiltX),
                ui.text(.{ .value = "Left and right" }),
                angle(ui, "Left and right", self.tilt_y, tiltY),
            } }),
            ui.col(.{
                .style = s.wPx(170).hPx(220).p(3.5).gap(2.5).items(.start)
                    .rounded(.xl2).gradient(rainbow(.linear))
                    .tilt(self.tilt_x, self.tilt_y),
                .children = &.{
                    ui.text(.{ .value = "Tilted", .style = s.fg(.white) }),
                    ui.button(.{ .label = "Press me", .onClick = press }),
                },
            }),
            ui.text(.{ .value = ui.fmt("Pressed {d} times", .{self.presses}) }),
        } });
    }

    fn angle(
        ui: *UI,
        label: []const u8,
        value: f32,
        onChange: *const fn (*Drawing, f32) void,
    ) UI.Node {
        return ui.slider(.{
            .label = label,
            .value = value,
            .min = -60,
            .max = 60,
            .onChange = onChange,
        });
    }

    fn glass(ui: *UI) UI.Node {
        var stripes = ui.beginRow(.{ .style = s.fill() });
        for (0..12) |i| stripes.append(ui.box(.{
            .style = s.grow().bg(.hex(if (i % 2 == 0) 0xff006e else 0x3a86ff)),
        }));
        return ui.box(.{ .style = s.wPx(520).hPx(140), .children = &.{
            stripes.end(),
            ui.box(.{
                .style = s.absolute(.{ .left = 40, .top = 20 }).wPx(260).hPx(100)
                    .p(4).rounded(.xl3).smoothCorners().glass(12)
                    .bg(z.ThemeColor.white.alpha(0.18))
                    .border(z.ThemeColor.white.alpha(0.4)),
                .children = &.{ui.text(.{
                    .value = "Frosted glass",
                    .style = s.text(.lg).fg(.white),
                })},
            }),
        } });
    }

    fn shaded(self: *const Drawing, ui: *UI) UI.Node {
        return ui.row(.{ .style = s.gap(8).items(.center), .children = &.{
            ui.material(.{
                .material = self.foil,
                .uniforms = .of(&shader.Uniforms{ .band = self.band, .radius = 16 }),
                .textures = &.{ .{ .texture = art_id }, .{ .texture = mask_id } },
                .style = s.wPx(150).hPx(210).p(3),
                .children = &.{ui.text(.{ .value = "Foil", .style = s.fg(.white) })},
            }),
            ui.slider(.{
                .label = "Foil",
                .value = self.band,
                .onChange = moveBand,
                .style = s.w(50),
            }),
        } });
    }

    // ---- the canvas ----

    const fire = [_]z.Stop{
        .{ 0, .hex(0xff595e) },
        .{ 0.5, .hex(0xffca3a) },
        .{ 1, .hex(0x8ac926) },
    };

    fn paint(canvas: *z.Canvas, _: void) void {
        var whole = star(canvas, 40);
        whole.fill(.solid(.hex(0xffca3a)));
        var hollow = star(canvas, 120);
        hollow.fillWithHoles(.solid(.hex(0xffca3a)));

        var leaf = canvas.path();
        leaf.moveTo(180, 20);
        leaf.cubicTo(260, 0, 280, 90, 200, 80);
        leaf.quadTo(150, 75, 180, 20);
        leaf.close();
        leaf.fill(.horizontal(&fire));
        canvas.circle(.{ .center = .init(305, 45), .radius = 26, .fill = .conic(&fire) });

        zigzag(canvas, 15, .miter, .butt);
        zigzag(canvas, 85, .round, .round);
        zigzag(canvas, 155, .bevel, .square);

        canvas.push(.{
            .at = .init(230, 120),
            .turn = -0.15,
            .clip = .init(0, 0, 100, 50),
            .radius = 12,
        });
        canvas.image(.{ .src = .{ .texture = art_id }, .bounds = .init(0, 0, 100, 75) });
        canvas.pop();
        canvas.text(.{
            .at = .init(20, 160),
            .value = "All of this is one canvas",
            .size = 13,
            .color = canvas.themed(.muted),
        });
    }

    fn star(canvas: *z.Canvas, x: f32) z.Path {
        var path = canvas.path();
        for (0..5) |i| {
            const turn = @as(f32, @floatFromInt(i * 2)) / 5 * std.math.tau;
            const at = [_]f32{ x + 32 * @sin(turn), 45 - 32 * @cos(turn) };
            if (i == 0) path.moveTo(at[0], at[1]) else path.lineTo(at[0], at[1]);
        }
        path.close();
        return path;
    }

    fn zigzag(canvas: *z.Canvas, x: f32, join: z.LineJoin, cap: z.LineCap) void {
        var path = canvas.path();
        path.moveTo(x, 145);
        path.lineTo(x + 18, 105);
        path.lineTo(x + 36, 145);
        path.lineTo(x + 54, 115);
        path.stroke(.{
            .color = canvas.themed(.primary),
            .width = 8,
            .join = join,
            .cap = cap,
        });
    }

    // ---- what can happen ----

    fn tiltX(self: *Drawing, value: f32) void {
        self.tilt_x = value;
    }

    fn tiltY(self: *Drawing, value: f32) void {
        self.tilt_y = value;
    }

    fn moveBand(self: *Drawing, value: f32) void {
        self.band = value;
    }

    fn press(self: *Drawing) void {
        self.presses += 1;
    }
};
