//! A burst of dots when the button is pressed.
const zer0 = @import("zer0");

pub const App = struct {
    pub const Action = enum { celebrate };

    ui: ?zer0.Ui(Action) = null,

    pub fn init(_: *zer0.Graph) !App {
        return .{};
    }

    pub fn onStart(self: *App, handle: zer0.Ui(Action)) !void {
        self.ui = handle;
    }

    pub fn view(_: *App, v: *zer0.View(Action)) !void {
        var page = try v.overlay(.page, .{ .width = .fill, .height = .fill });
        try page.particles(.confetti, .{
            .rate = 0,
            .max = 256,
            .lifetime_ms = .{ 700, 1600 },
            .speed = .{ 120, 420 },
            .angle_deg = .{ 200, 340 },
            .gravity = 520,
            .size = .{ 8, 2 },
            .color_start = .rgbHex(0xffb224, 1),
            .color_end = .rgbHex(0xe5484d, 0),
        });
        var middle = try page.column(.middle, .{ .width = .fill, .height = .fill, .align_items = .center, .justify_content = .center });
        try middle.button(.celebrate, .{ .label = "Celebrate", .activate = .celebrate });
    }

    pub fn onAction(self: *App, _: Action) !void {
        if (self.ui) |ui| ui.burst(.confetti, 90);
    }
};

pub const main = zer0.entry(App, .{ .title = "Particles", .width = 480, .height = 300 });
