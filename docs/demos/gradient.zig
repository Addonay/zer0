//! Linear, radial and conic, and a shadow with the same colour.
const zer0 = @import("zer0");

pub const App = struct {
    pub const Action = enum { none };

    pub fn init(_: *zer0.Graph) !App {
        return .{};
    }

    pub fn view(_: *App, v: *zer0.View(Action)) !void {
        var page = try v.row(.page, .{ .width = .fill, .height = .fill, .gap = 20, .align_items = .center, .justify_content = .center });
        const stops = [_]zer0.GradientStop{
            .{ .position = 0, .color = .val(.rgbHex(0xffb224, 1)) },
            .{ .position = 0.5, .color = .val(.rgbHex(0xd6409f, 1)) },
            .{ .position = 1, .color = .val(.rgbHex(0x3e63dd, 1)) },
        };
        const gradients = [_]zer0.Gradient{
            .{ .kind = .linear, .axis = .{ 0, 0, 1, 1 }, .stops = &stops },
            .{ .kind = .radial, .axis = .{ 0.3, 0.3, 0.9, 0 }, .stops = &stops },
            .{ .kind = .conic, .axis = .{ 0.5, 0.5, 0, 0 }, .stops = &stops },
        };
        for (gradients, 0..) |gradient, i| {
            _ = try page.panel(i, .{
                .width = .{ .px = 116 },
                .height = .{ .px = 116 },
                .corner_radius = 32,
                .continuous_corners = true,
                .gradient = gradient,
                .shadows = &.{.{ .color = .val(.rgbHex(0xd6409f, 0.35)), .offset_y = 12, .blur = 32 }},
            });
        }
    }

    pub fn onAction(_: *App, _: Action) !void {}
};

pub const main = zer0.entry(App, .{ .title = "Gradient", .width = 480, .height = 300 });
