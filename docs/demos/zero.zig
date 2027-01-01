//! The zero on the front page: 1,500 dots on a ring, each on a spring of its
//! own. The pointer pushes them aside, and they glow while they are fast.
const std = @import("std");
const z = @import("zer0");
const s = z.style;

pub const App = struct {
    const UI = z.UI(App);

    dots: [count]Dot = @splat(.{}),
    size: z.Size = .init(0, 0),
    time: f32 = 0,
    pointer: ?z.Point = null,
    /// Where the ring is turned to, following the pointer slowly.
    turn: [2]f32 = .{ 0, 0 },
    still: bool = false,

    const count = 1500;
    const Dot = struct {
        x: f32 = 0,
        y: f32 = 0,
        vx: f32 = 0,
        vy: f32 = 0,
        depth: f32 = 0,
        light: f32 = 0,
    };

    pub fn onOpen(self: *App, window: *z.Window) void {
        // They fly in from all over.
        var random = std.Random.DefaultPrng.init(4);
        for (&self.dots) |*dot| dot.* = .{
            .x = (random.random().float(f32) - 0.5) * 2400,
            .y = (random.random().float(f32) - 0.5) * 1600,
        };
        window.app.every(self, .clock, 12, tick);
    }

    pub fn onAppearance(self: *App, appearance: z.Appearance) void {
        self.still = appearance.reduce_motion;
    }

    pub fn view(self: *App, ui: *UI) UI.Node {
        return ui.canvas(.{
            .alt = "A zero made of dots",
            .style = s.fill(),
            .data = self,
            .paint = paint,
            .pointer = UI.Pointer{ .onMove = move, .onDown = press, .onLeave = leave },
        });
    }

    fn move(self: *App, pointer: z.PointerInfo) void {
        self.pointer = .init(pointer.x, pointer.y);
    }

    fn leave(self: *App, _: z.PointerInfo) void {
        self.pointer = null;
    }

    /// A push away from the press, weaker with distance.
    fn press(self: *App, pointer: z.PointerInfo) void {
        for (&self.dots) |*dot| {
            const away = self.awayFrom(dot, .init(pointer.x, pointer.y));
            const push = 2600 * @exp(-away.far / 160);
            dot.vx += away.x * push;
            dot.vy += away.y * push;
        }
    }

    fn tick(self: *App) void {
        self.step(1.0 / 60.0);
    }

    const Away = struct { x: f32, y: f32, far: f32 };

    /// The direction from a place on the canvas to a dot, and how far it is.
    fn awayFrom(self: *const App, dot: *const Dot, point: z.Point) Away {
        const dx = dot.x + self.size.width / 2 - point.x;
        const dy = dot.y + self.size.height / 2 - point.y;
        const far = @sqrt(dx * dx + dy * dy) + 1;
        return .{ .x = dx / far, .y = dy / far, .far = far };
    }

    fn step(self: *App, dt: f32) void {
        // It keeps still for those who asked for less motion.
        if (!self.still) self.time += dt;
        const size = self.size;
        const lean: [2]f32 = if (self.pointer) |p|
            .{ p.x / size.width - 0.5, p.y / size.height - 0.5 }
        else
            .{ 0, 0 };
        for (&self.turn, lean) |*turn, to| turn.* += (to - turn.*) * 3 * dt;

        const yaw = 0.55 * @sin(self.time * 0.5) + self.turn[0] * 1.6;
        const pitch = 0.22 * @cos(self.time * 0.37) - self.turn[1] * 1.2;
        const radius = @min(size.width, size.height) * 0.3;
        for (&self.dots, 0..) |*dot, i| {
            const home = self.place(dot, i, yaw, pitch);
            self.pull(dot, home.x * radius, home.y * radius, dt);
        }
    }

    /// Evenly over the skin of a ring, creeping round it.
    fn place(self: *const App, dot: *Dot, i: usize, yaw: f32, pitch: f32) z.Point {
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

        const lit = 0.5 + 0.55 * @sin(around) - 0.35 * @cos(around) * @sin(along);
        dot.depth = z2;
        dot.light = std.math.clamp(lit, 0, 1);
        return .init(x1 * near, y1 * near);
    }

    /// A spring home, and a push from the pointer.
    fn pull(self: *const App, dot: *Dot, x: f32, y: f32, dt: f32) void {
        const stiff = 46;
        const drag = 9;
        var ax = (x - dot.x) * stiff - dot.vx * drag;
        var ay = (y - dot.y) * stiff - dot.vy * drag;
        if (self.pointer) |pointer| {
            const away = self.awayFrom(dot, pointer);
            const push = 9000 * @exp(-away.far * away.far / 5200);
            ax += away.x * push;
            ay += away.y * push;
        }
        dot.vx += ax * dt;
        dot.vy += ay * dt;
        dot.x += dot.vx * dt;
        dot.y += dot.vy * dt;
    }

    fn paint(canvas: *z.Canvas, self: *App) void {
        self.size = canvas.size;
        const ink = canvas.themed(.text);
        // The far side first, so that the near side covers it.
        for ([_]bool{ false, true }) |near| for (&self.dots) |*dot| {
            if ((dot.depth > 0) == near) self.paintDot(canvas, dot, ink);
        };
    }

    fn paintDot(self: *const App, canvas: *z.Canvas, dot: *const Dot, ink: z.Color) void {
        const unit = @min(self.size.width, self.size.height) / 560;
        const speed = @sqrt(dot.vx * dot.vx + dot.vy * dot.vy);
        const depth = std.math.clamp(dot.depth * 0.5 + 0.5, 0, 1);
        const heat = std.math.clamp((speed - 60) / 420, 0, 1);
        const radius = 0.9 + 2.3 * depth * (0.45 + 0.55 * dot.light) + heat * 0.8;
        const shown = 0.12 + 0.88 * depth * (0.25 + 0.75 * dot.light);
        canvas.circle(.{
            .center = .init(self.size.width / 2 + dot.x, self.size.height / 2 + dot.y),
            .radius = radius * unit,
            .fill = .solid(ink.lerp(.hex(0xff5a1f), heat).alpha(@max(shown, heat))),
        });
    }
};

pub fn main(init: std.process.Init) !void {
    var app = z.Application.init(init.gpa, .{});
    defer app.deinit();

    var demo: App = .{};
    _ = try app.open(&demo, .{ .title = "Zero", .width = 720, .height = 640 });
    try app.run();
}
