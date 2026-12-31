//! Throw the card. It lands on the nearest of three stops, with the speed
//! you gave it.
const zer0 = @import("zer0");

pub const App = struct {
    pub const Action = enum { none };

    pub fn init(_: *zer0.Graph) !App {
        return .{};
    }

    pub fn view(_: *App, v: *zer0.View(Action)) !void {
        var page = try v.column(.page, .{ .width = .fill, .height = .fill, .gap = 12, .align_items = .center, .justify_content = .center });
        var track = try page.row(.track, .{ .width = .{ .px = 380 }, .padding = .all(8), .corner_radius = 24, .background = .theme(.surface) });
        var card = try track.interactive(.card, .{
            .width = .{ .px = 120 },
            .height = .{ .px = 90 },
            .corner_radius = 18,
            .align_items = .center,
            .justify_content = .center,
            .background = .val(.rgbHex(0x3e63dd, 1)),
            .cursor = .grab,
            .drag = .{ .axis = .x, .min = 0, .max = 244, .stops = &.{ 0, 122, 244 }, .curve = .bouncy },
        }, .{ .accessible_name = "Card" });
        try card.label(.hint, "Throw me", .{ .color = .val(.white), .weight = 600, .pointer_transparent = true });
    }

    pub fn onAction(_: *App, _: Action) !void {}
};

pub const main = zer0.entry(App, .{ .title = "Drag", .width = 480, .height = 300 });
