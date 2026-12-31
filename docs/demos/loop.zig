//! Values that keep moving while they are shown.
const zer0 = @import("zer0");

pub const App = struct {
    pub const Action = enum { none };

    pub fn init(_: *zer0.Graph) !App {
        return .{};
    }

    pub fn view(_: *App, v: *zer0.View(Action)) !void {
        var page = try v.row(.page, .{ .width = .fill, .height = .fill, .gap = 12, .align_items = .center, .justify_content = .center });
        for (0..9) |i| {
            const at = @as(f32, @floatFromInt(i)) / 9;
            _ = try page.panel(i, .{
                .width = .{ .px = 14 },
                .height = .{ .px = 90 },
                .corner_radius = 7,
                .background = .val(zer0.core.color.fromHsv(.{ .h = 0.58 + at * 0.4, .s = 0.6, .v = 0.95 }, 1)),
                .loop = .{ .channel = .translate_y, .from = -28, .to = 28, .period_ms = 1600, .wave = .sine, .offset = at },
            });
        }
    }

    pub fn onAction(_: *App, _: Action) !void {}
};

pub const main = zer0.entry(App, .{ .title = "Loop", .width = 480, .height = 300 });
