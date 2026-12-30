//! Two hundred things moving at once (`zig build run-spinners`): a hundred
//! turning icons and a hundred pulsing dots. The library moves them; the app's
//! view runs once.
const zer0 = @import("zer0");

const Spinners = struct {
    pub const Action = enum { none };

    pub fn init(_: *zer0.Graph) !Spinners {
        return .{};
    }

    pub fn view(_: *Spinners, v: *zer0.View(Action)) !void {
        var page = try v.column(.page, .{ .width = .fill, .height = .fill, .padding = .all(24), .gap = 24 });
        const cells: zer0.ui.view.GridOptions = .{ .columns = .{ .count = 20 }, .gap = 10 };
        var turning = try page.grid(.turning, cells);
        for (0..100) |i| {
            var box = try turning.panel(i, .{ .width = .{ .px = 20 }, .height = .{ .px = 20 }, .loop = .{ .channel = .rotation, .period_ms = 1600, .offset = share(i) } });
            try box.glyph(.icon, .refresh, .{ .size = 20, .color = .val(tone(i)) });
        }
        var pulsing = try page.grid(.pulsing, cells);
        for (0..100) |i| {
            _ = try pulsing.panel(i, .{ .width = .{ .px = 20 }, .height = .{ .px = 20 }, .corner_radius = 10, .background = .val(tone(i)), .loop = .{ .channel = .scale, .from = 0.4, .to = 1, .period_ms = 1400, .wave = .sine, .offset = share(i) } });
        }
    }

    fn share(i: usize) f32 {
        return @as(f32, @floatFromInt(i)) / 100;
    }

    fn tone(i: usize) zer0.Color {
        return zer0.core.color.fromHsv(.{ .h = share(i), .s = 0.55, .v = 0.95 }, 1);
    }

    pub fn onAction(_: *Spinners, _: Action) !void {}
};

pub const main = zer0.entry(Spinners, .{ .title = "Spinners", .app_id = "zer0-spinners", .width = 660, .height = 420 });
