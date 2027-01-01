//! Panes of glass over a picture (`zig build run-liquid-glass`). The glass is
//! a shader of the app's own, in `examples/shaders/liquid-glass.zig`; what is
//! on it is ordinary zer0. A click beside the panes, or Space, frosts them.
const std = @import("std");
const z = @import("zer0");
const s = z.style;

const shader = @import("shaders/liquid-glass.zig");
const fx = @import("shaders/effects.zig");
const backdrop = @import("liquid-glass/backdrop.zig");
const calculator = @import("liquid-glass/calculator.zig");
const calendar = @import("liquid-glass/calendar.zig");
const chart = @import("liquid-glass/chart.zig");
const confirm = @import("liquid-glass/confirm.zig");
const statistics = @import("liquid-glass/statistics.zig");

const spirv align(4) = @embedFile("liquid-glass.spv").*;
const theme = z.Theme.of(struct {}, @import("liquid-glass/theme.zon"));

pub fn main(init: std.process.Init) !void {
    var app = z.Application.init(init.gpa, .{
        .app_id = "zer0-liquid-glass",
        .theme = &theme,
    });
    defer app.deinit();

    var showcase: Showcase = .{ .app = &app, .glass = try app.registerMaterial(.{
        .fragment = &spirv,
        .uniform_size = @sizeOf(shader.Uniforms),
        .texture_count = 1,
    }) };
    _ = try app.open(&showcase, .{
        .title = "Liquid Glass",
        .width = 1040,
        .height = 760,
        .min_width = 880,
        .min_height = 580,
    });
    try app.run();
}

pub const Showcase = struct {
    pub const UI = z.UI(Showcase);
    /// The picture that the glass is over.
    const picture = 1;

    app: *z.Application,
    glass: z.MaterialId,
    window: ?*z.Window = null,
    /// When the springs moved last. Null while they rest.
    moved: ?u64 = null,
    pointer: fx.Vec2 = .{ -1000, -1000 },
    frost: fx.Spring = .at(0.22),
    pulse: fx.Spring = .{},

    calculator: calculator.State = .{},
    chart: chart.State = .{},
    calendar: calendar.State = .{},
    statistics: statistics.State = .{},
    confirm: confirm.State = .{},

    pub fn onOpen(self: *Showcase, window: *z.Window) !void {
        self.window = window;
        const pixels = try self.app.gpa.create(backdrop.Pixels);
        defer self.app.gpa.destroy(pixels);
        backdrop.paint(pixels);
        try window.setTexture(picture, backdrop.width, backdrop.height, pixels);
    }

    pub fn view(self: *const Showcase, ui: *UI) UI.Node {
        return ui.stack(.{
            .style = s.fill().bg(.background),
            .shortcuts = &.{.{ .key = .space, .onPress = toggleFrost }},
            .pointer = .{ .onMove = point, .onLeave = leave },
            .children = &.{
                ui.image(.{
                    .src = .{ .texture = picture },
                    .decorative = true,
                    .fit = .fill,
                    .style = s.fill(),
                }),
                ui.button(.{
                    .label = "Frost the glass",
                    .variant = .bare,
                    .content = .empty,
                    .onClick = toggleFrost,
                    .style = s.fill().rounded(.none),
                }),
                self.pane(ui, .{
                    .place = .{ 0, 56, 272, 368 },
                    .bend = 22,
                    .smoke = 0.68,
                    .content = calculator.view(ui, &self.calculator),
                }),
                self.card(ui, .{ 288, 0, 266, 244 }, chart.view(ui, self)),
                self.pane(ui, .{
                    .place = .{ 288, 258, 266, 284 },
                    .smoke = 0.42,
                    .content = calendar.view(ui, &self.calendar),
                }),
                self.pane(ui, .{
                    .place = .{ 570, 56, 274, 298 },
                    .smoke = 0.66,
                    .content = statistics.view(ui, &self.statistics),
                }),
                self.pane(ui, .{
                    .place = .{ 570, 368, 274, 64 },
                    .radius = 32,
                    .bevel = 16,
                    .bend = 18,
                    .smoke = 0.64,
                    .content = confirm.view(ui, &self.confirm),
                }),
            },
        });
    }

    /// From the left and from the top of what is shown, and how big.
    const Place = [4]f32;

    const Pane = struct {
        place: Place,
        radius: f32 = 28,
        bevel: f32 = 21,
        bend: f32 = 24,
        smoke: f32,
        content: UI.Node,
    };

    fn pane(self: *const Showcase, ui: *UI, options: Pane) UI.Node {
        const window = self.window.?.size();
        const corner = self.cornerOf(options.place);
        return ui.material(.{
            .material = self.glass,
            .textures = &.{.{ .texture = picture }},
            .uniforms = .of(&shader.Uniforms{
                .left = corner[0],
                .top = corner[1],
                .window_width = window.width,
                .window_height = window.height,
                .pointer_x = self.pointer[0],
                .pointer_y = self.pointer[1],
                .frost = self.frost.value,
                .pulse = self.pulse.value,
                .radius = options.radius,
                .bevel = options.bevel,
                .bend = options.bend,
                .smoke = options.smoke,
            }),
            .style = self.at(options.place).roundedPx(options.radius),
            .children = &.{options.content},
        });
    }

    /// One that is not glass.
    fn card(self: *const Showcase, ui: *UI, place: Place, content: UI.Node) UI.Node {
        return ui.box(.{
            .style = self.at(place).roundedPx(28).bg(.primary),
            .children = &.{content},
        });
    }

    fn at(self: *const Showcase, place: Place) z.Style {
        const corner = self.cornerOf(place);
        return s.absolute(.{ .left = corner[0], .top = corner[1] })
            .wPx(place[2]).hPx(place[3])
            .shadowWith(.{ .y = 12, .blur = 34, .color = 0x000000b0 });
    }

    /// Everything is in the middle of the window.
    fn cornerOf(self: *const Showcase, place: Place) fx.Vec2 {
        const window = self.window.?.size();
        return .{
            @round((window.width - 844) / 2) + place[0],
            @round((window.height - 542) / 2) + place[1],
        };
    }

    // ---- what moves ----

    fn point(self: *Showcase, pointer: z.PointerInfo) void {
        self.pointer = .{ pointer.x, pointer.y };
    }

    fn leave(self: *Showcase, _: z.PointerInfo) void {
        self.pointer = .{ -1000, -1000 };
    }

    fn toggleFrost(self: *Showcase) void {
        self.frost.target = if (self.frost.target > 0.5) 0.22 else 0.85;
        self.stir();
    }

    /// Something was pressed: the glass answers, and the springs start.
    pub fn stir(self: *Showcase) void {
        self.pulse = .{ .value = 1 };
        self.start();
    }

    /// Move the springs every frame until they rest.
    pub fn start(self: *Showcase) void {
        if (self.moved != null) return;
        self.moved = self.window.?.now();
        self.app.every(self, .move, 8, move);
    }

    fn move(self: *Showcase) void {
        const now = self.window.?.now();
        const seconds = @as(f32, @floatFromInt(now - self.moved.?)) / 1000;
        self.moved = now;
        var moving = false;
        for ([_][]fx.Spring{
            (&self.frost)[0..1],
            (&self.pulse)[0..1],
            (&self.chart.marked)[0..1],
            (&self.confirm.slide)[0..1],
            &self.chart.points,
            &self.statistics.income,
        }) |springs| for (springs) |*spring| {
            if (spring.advance(seconds)) moving = true;
        };
        if (moving) return;
        self.moved = null;
        self.app.cancel(self, .move);
    }
};
