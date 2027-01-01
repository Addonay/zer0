//! A canvas is a leaf in the tree. Its paint callback gets a snapshot of
//! just the drawing inputs, so it never needs the application or a UI handle.
const z = @import("zer0");
const s = z.style;
const UI = @import("../main.zig").Studio.UI;
const palettes = @import("../palettes.zig").all;

pub fn view(ui: *UI, index: usize) UI.Node {
    const palette = palettes[index];

    return ui.canvas(.{
        .alt = ui.fmt("Mountain lake at sunset in {s}", .{palette.name}),
        .style = s.grow().rounded(.xl).clip(),
        .data = Print{
            .colors = palette.colors,
            .sun = palette.sun,
            .seed = @intCast(17 + index * 101),
        },
        .paint = paint,
    });
}

const Print = struct {
    colors: [6]u24,
    sun: f32,
    seed: u32,
};

// Draw in a 720 × 344 design space. Canvas handles window and display scaling.
fn paint(canvas: *z.Canvas, print: Print) void {
    canvas.viewBox(.{ .width = 720, .height = 344 });

    const light = z.Color.hex(print.colors[0]);
    const horizon = z.Color.hex(print.colors[1]);
    const sky = z.Color.hex(print.colors[2]);
    const ridge = z.Color.hex(print.colors[3]);
    const shadow = z.Color.hex(print.colors[4]);
    const ink = z.Color.hex(print.colors[5]);
    const sun_x = print.sun * 720;
    var noise = Noise{ .seed = print.seed };

    canvas.rect(.{
        .bounds = .init(0, 0, 720, 230),
        .fill = .vertical(&.{
            .{ 0.00, sky.lerp(ridge, 0.24) },
            .{ 0.74, horizon },
            .{ 1.00, light },
        }),
    });
    canvas.circle(.{
        .center = .init(sun_x, 117),
        .radius = 52,
        .fill = .solid(light),
    });

    for (0..14) |_| {
        const x = noise.next() * 720;
        const y = 40 + noise.next() * 100;
        const length = 28 + noise.next() * 94;
        streak(canvas, x, y, length, light.alpha(0.24));
        streak(canvas, x - 12, y + 4, length * 0.6, light.alpha(0.25));
    }

    const layers = [_]z.Color{ sky, ridge.lerp(sky, 0.4), ridge, shadow };
    for (layers, 0..) |shade, layer| {
        mountains(canvas, &noise, @floatFromInt(layer), shade);
    }

    canvas.rect(.{
        .bounds = .init(0, 229, 720, 115),
        .fill = .vertical(&.{
            .{ 0.0, horizon },
            .{ 0.6, ridge },
            .{ 1.0, shadow },
        }),
    });

    for (0..85) |_| {
        const x = noise.next() * 720;
        const y = 229 + noise.next() * 115;
        streak(canvas, x, y, noise.next() * 90, shadow.alpha(0.24));
    }

    for (0..44) |i| {
        const t = @as(f32, @floatFromInt(i)) / 44;
        const length = 52 * (0.1 + noise.next()) * (1.3 - t);
        const x = sun_x + (noise.next() - 0.5) * 52 * (0.6 + t);
        const glint = light.alpha(0.92 - t * 0.6);
        streak(canvas, x - length / 2, 229 + t * 93, length, glint);
    }

    bank(canvas, &noise, ink, .left);
    bank(canvas, &noise, ink, .right);
    bird(canvas, 230, 84, 9, ink);
    bird(canvas, 256, 65, 7, ink);
    bird(canvas, 276, 83, 5, ink);
}

fn streak(canvas: *z.Canvas, x: f32, y: f32, width: f32, color: z.Color) void {
    canvas.rect(.{
        .bounds = .init(x, y, width, 1.5),
        .fill = .solid(color),
    });
}

fn mountains(canvas: *z.Canvas, noise: *Noise, layer: f32, shade: z.Color) void {
    const phase = layer * 11 + noise.next() * 5;
    var ridge = canvas.path();
    ridge.moveTo(0, 230);

    for (0..151) |i| {
        const u = @as(f32, @floatFromInt(i)) / 150;
        const slope = @abs(u - 0.52) * (110 + 24 * layer);
        const texture = 15 * @sin(16 * u + phase) +
            6 * @sin(41 * u + phase) +
            3 * @cos(89 * u + phase) +
            4 * noise.next();

        ridge.lineTo(720 * u, @min(230, 160 + 32 * layer - slope + texture));
    }

    ridge.lineTo(720, 230);
    ridge.close();
    ridge.fill(.solid(shade));
}

const Side = enum { left, right };

fn bank(canvas: *z.Canvas, noise: *Noise, ink: z.Color, side: Side) void {
    const left = side == .left;
    const origin: f32 = if (left) 0 else 720;
    const span: f32 = if (left) 410 else -281;
    const start: f32 = if (left) 220 else 251;

    var points: [65]z.Point = undefined;
    var shore = canvas.path();
    shore.moveTo(origin, 344);

    for (&points, 0..) |*point, i| {
        const u = @as(f32, @floatFromInt(i)) / 64;
        const y = start + 127 * u + 8 * @sin(7 * u) + 4 * noise.next();
        point.* = .init(origin + span * u, y);
        shore.lineTo(point.x, point.y);
    }

    shore.lineTo(origin + span, 344);
    shore.close();
    shore.fill(.solid(ink));

    for (points[0..53], 0..) |point, i| {
        const distance = 1 - @as(f32, @floatFromInt(i)) / 64;
        const height = distance * distance * (28 + 96 * noise.next());
        if (height < 6) continue;

        for (0..5) |level| {
            const k: f32 = @floatFromInt(level);
            const tip = point.y - height * (1 - k * 0.15);
            const width = height * (0.055 + k * 0.019);
            const base = tip + height * 0.4;
            canvas.polygon(.{
                .points = &.{
                    .init(point.x, tip),
                    .init(point.x + width, base),
                    .init(point.x - width, base),
                },
                .fill = .solid(ink),
            });
        }
    }
}

fn bird(canvas: *z.Canvas, x: f32, y: f32, r: f32, ink: z.Color) void {
    var wings = canvas.path();
    wings.moveTo(x - r, y - r * 0.25);
    wings.quadTo(x - r * 0.3, y - r * 0.25, x, y + r * 0.24);
    wings.quadTo(x + r * 0.2, y - r * 0.32, x + r, y - r * 0.5);
    wings.stroke(.{ .color = ink, .width = 1.6, .cap = .round });
}

// Repeatable grain keeps the print still when another control animates.
const Noise = struct {
    seed: u32,

    fn next(self: *Noise) f32 {
        self.seed = self.seed *% 1664525 +% 1013904223;
        return @as(f32, @floatFromInt(self.seed >> 8)) / 16777216;
    }
};
