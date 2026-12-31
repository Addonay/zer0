//! The zero on the front page: 1,500 dots on a ring, each on a spring of its
//! own. The pointer pushes them aside, and they glow while they are fast.
const std = @import("std");
const zer0 = @import("zer0");

pub const App = struct {
    pub const Action = union(enum) { tick, pointer: zer0.ui.view.PointerInfo, press: zer0.ui.view.PointerInfo, leave };

    const count = 1500;
    const Dot = struct { x: f32 = 0, y: f32 = 0, vx: f32 = 0, vy: f32 = 0, depth: f32 = 0, light: f32 = 0 };

    dots: [count]Dot,
    size: zer0.Size = .init(0, 0),
    time: f32 = 0,
    pointer: ?zer0.Point = null,
    /// Where the ring is turned to, following the pointer slowly.
    turn: [2]f32 = .{ 0, 0 },
    dark: bool = true,
    still: bool = false,
    frame: zer0.Cell(u32),

    pub fn init(graph: *zer0.Graph) !App {
        var app: App = .{ .dots = undefined, .frame = try .create(graph, 0) };
        // They fly in from all over.
        var random = std.Random.DefaultPrng.init(4);
        for (&app.dots) |*dot| dot.* = .{
            .x = (random.random().float(f32) - 0.5) * 2400,
            .y = (random.random().float(f32) - 0.5) * 1600,
        };
        return app;
    }

    pub fn onStart(_: *App, ui: zer0.Ui(Action)) !void {
        _ = ui.every(12, .tick);
    }

    pub fn onSystemThemeChanged(self: *App, theme: zer0.os.Theme) !void {
        self.dark = theme != .light;
    }

    pub fn onAppearanceChanged(self: *App, appearance: zer0.os.Appearance) !void {
        self.still = appearance.reduce_motion;
    }

    pub fn view(self: *App, v: *zer0.View(Action)) !void {
        try v.canvasWith(.zero, .{ .width = .fill, .height = .fill, .ctx = self, .paint_fn = paint, .revision = try v.read(self.frame), .role = .image, .accessible_name = "A zero made of dots" });
        try v.on(.{ .pointer_move = .to(.pointer), .pointer_down = .to(.press), .pointer_leave = .{ .action = .leave } });
    }

    pub fn onAction(self: *App, action: Action) !void {
        switch (action) {
            .pointer => |p| self.pointer = .init(p.x, p.y),
            .leave => self.pointer = null,
            .press => |p| for (&self.dots) |*dot| {
                // A push away from the press, weaker with distance.
                const dx = dot.x + self.size.width / 2 - p.x;
                const dy = dot.y + self.size.height / 2 - p.y;
                const far = @sqrt(dx * dx + dy * dy) + 1;
                const push = 2600 * @exp(-far / 160);
                dot.vx += dx / far * push;
                dot.vy += dy / far * push;
            },
            .tick => {
                self.step(1.0 / 60.0);
                try self.frame.set(try self.frame.get() +% 1);
            },
        }
    }

    fn step(self: *App, dt: f32) void {
        // It keeps still for those who asked for less motion.
        if (!self.still) self.time += dt;
        const radius = @min(self.size.width, self.size.height) * 0.3;
        const lean: [2]f32 = if (self.pointer) |p| .{ p.x / self.size.width - 0.5, p.y / self.size.height - 0.5 } else .{ 0, 0 };
        for (&self.turn, lean) |*turn, to| turn.* += (to - turn.*) * 3 * dt;

        const yaw = 0.55 * @sin(self.time * 0.5) + self.turn[0] * 1.6;
        const pitch = 0.22 * @cos(self.time * 0.37) - self.turn[1] * 1.2;
        for (&self.dots, 0..) |*dot, i| {
            // Evenly over the skin of a ring, creeping round it.
            const n: f32 = @floatFromInt(i);
            const around = n / count * std.math.tau * 34 + self.time * 0.12;
            const along = n * 2.399963 + self.time * 0.25;
            const tube = 0.34 * @cos(around);
            const x0 = (0.72 + tube) * @cos(along);
            const y0 = (1.08 + tube) * @sin(along);
            const z0 = 0.34 * @sin(around);

            const x1 = x0 * @cos(yaw) + z0 * @sin(yaw);
            const z1 = z0 * @cos(yaw) - x0 * @sin(yaw);
            const y1 = y0 * @cos(pitch) - z1 * @sin(pitch);
            const z2 = z1 * @cos(pitch) + y0 * @sin(pitch);
            const near = 3.4 / (3.4 - z2);
            dot.depth = z2;
            dot.light = std.math.clamp(0.5 + 0.55 * @sin(around) - 0.35 * @cos(around) * @sin(along), 0, 1);

            const stiff: f32 = 46;
            var ax = (x1 * near * radius - dot.x) * stiff - dot.vx * 9;
            var ay = (y1 * near * radius - dot.y) * stiff - dot.vy * 9;
            if (self.pointer) |p| {
                const dx = dot.x + self.size.width / 2 - p.x;
                const dy = dot.y + self.size.height / 2 - p.y;
                const far = @sqrt(dx * dx + dy * dy) + 1;
                const push = 9000 * @exp(-far * far / 5200);
                ax += dx / far * push;
                ay += dy / far * push;
            }
            dot.vx += ax * dt;
            dot.vy += ay * dt;
            dot.x += dot.vx * dt;
            dot.y += dot.vy * dt;
        }
    }

    fn paint(raw: ?*anyopaque, list: *zer0.PaintList) anyerror!void {
        const self: *App = @ptrCast(@alignCast(raw.?));
        self.size = list.clip_bounds.size;
        const ink: zer0.Color = if (self.dark) .rgbHex(0xeef1f6, 1) else .rgbHex(0x0e1420, 1);
        const ember: zer0.Color = .rgbHex(0xff5a1f, 1);
        const unit = @min(self.size.width, self.size.height) / 560;
        // The far side first, so that the near side covers it.
        for ([_]bool{ false, true }) |near| for (self.dots) |dot| {
            if ((dot.depth > 0) != near) continue;
            const depth = std.math.clamp(dot.depth * 0.5 + 0.5, 0, 1);
            const heat = std.math.clamp((@sqrt(dot.vx * dot.vx + dot.vy * dot.vy) - 60) / 420, 0, 1);
            const r = (0.9 + 2.3 * depth * (0.45 + 0.55 * dot.light) + heat * 0.8) * unit;
            const shown = 0.12 + 0.88 * depth * (0.25 + 0.75 * dot.light);
            const color = zer0.Color.lerp(ink, ember, heat).withAlpha(@max(shown, heat));
            try list.fillRect(.init(self.size.width / 2 + dot.x - r, self.size.height / 2 + dot.y - r, 2 * r, 2 * r), color, r);
        };
    }
};

pub const main = zer0.entry(App, .{ .title = "Zero", .width = 720, .height = 640 });
