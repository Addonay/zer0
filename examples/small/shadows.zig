//! Box shadows (`zig build run-shadows`): how blur, spread, offset and shape
//! change them, shadows on one side, inside the box, and several at once.
const zer0 = @import("zer0");

const Shadow = zer0.Shadow;
const soft: zer0.Input(zer0.Color) = .val(.rgbHex(0x000000, 0.35));

const Sample = struct { name: []const u8, radius: f32 = 8, shadows: []const Shadow };
const Group = struct { name: []const u8, samples: []const Sample };

const groups = [_]Group{
    .{ .name = "Shape", .samples = &.{
        .{ .name = "Square", .radius = 0, .shadows = &.{.{ .color = soft }} },
        .{ .name = "Rounded", .radius = 14, .shadows = &.{.{ .color = soft }} },
        .{ .name = "Pill", .radius = 32, .shadows = &.{.{ .color = soft }} },
    } },
    .{ .name = "Blur", .samples = &.{
        .{ .name = "0", .shadows = &.{.{ .color = soft, .offset_y = 6, .blur = 0 }} },
        .{ .name = "8", .shadows = &.{.{ .color = soft, .offset_y = 6, .blur = 8 }} },
        .{ .name = "16", .shadows = &.{.{ .color = soft, .offset_y = 6, .blur = 16 }} },
        .{ .name = "32", .shadows = &.{.{ .color = soft, .offset_y = 6, .blur = 32 }} },
    } },
    .{ .name = "Spread", .samples = &.{
        .{ .name = "-6", .shadows = &.{.{ .color = soft, .offset_y = 8, .spread = -6 }} },
        .{ .name = "0", .shadows = &.{.{ .color = soft, .offset_y = 8 }} },
        .{ .name = "6", .shadows = &.{.{ .color = soft, .offset_y = 8, .spread = 6 }} },
        .{ .name = "12", .shadows = &.{.{ .color = soft, .offset_y = 8, .spread = 12 }} },
    } },
    .{ .name = "Side", .samples = &.{
        .{ .name = "Left", .shadows = &.{.{ .color = soft, .offset_x = -10, .offset_y = 0 }} },
        .{ .name = "Right", .shadows = &.{.{ .color = soft, .offset_x = 10, .offset_y = 0 }} },
        .{ .name = "Above", .shadows = &.{.{ .color = soft, .offset_y = -10 }} },
        .{ .name = "Below", .shadows = &.{.{ .color = soft, .offset_y = 10 }} },
    } },
    .{ .name = "More", .samples = &.{
        .{ .name = "Inside", .shadows = &.{.{ .color = soft, .offset_y = 4, .blur = 10, .inset = true }} },
        .{ .name = "Layered", .shadows = &.{ .{ .color = .val(.rgbHex(0, 0.2)), .offset_y = 1, .blur = 2 }, .{ .color = .val(.rgbHex(0, 0.2)), .offset_y = 8, .blur = 20 } } },
        .{ .name = "Colours", .shadows = &.{
            .{ .color = .val(.rgbHex(0xe5484d, 0.7)), .offset_x = -8, .offset_y = -8, .blur = 14 },
            .{ .color = .val(.rgbHex(0xffd60a, 0.7)), .offset_x = 8, .offset_y = -8, .blur = 14 },
            .{ .color = .val(.rgbHex(0x46a758, 0.7)), .offset_x = 8, .offset_y = 8, .blur = 14 },
            .{ .color = .val(.rgbHex(0x3e63dd, 0.7)), .offset_x = -8, .offset_y = 8, .blur = 14 },
        } },
    } },
};

const Shadows = struct {
    pub const Action = enum { none };

    pub fn init(_: *zer0.Graph) !Shadows {
        return .{};
    }

    pub fn view(_: *Shadows, v: *zer0.View(Action)) !void {
        // Shadows are easiest to see on a light page.
        var light = try v.theme(.light, zer0.light_theme);
        var page = try light.scroll(.page, .{ .width = .fill, .height = .fill, .padding = .all(24), .gap = 32, .background = .theme(.background) });
        for (groups, 0..) |g, gi| {
            var row = try page.row(gi, .{ .gap = 36, .align_items = .center, .flex_shrink = 0 });
            try row.label(.name, g.name, .{ .width = .{ .px = 60 }, .weight = 600 });
            for (g.samples, 0..) |s, i| {
                var box = try row.panel(i, .{ .width = .{ .px = 96 }, .height = .{ .px = 64 }, .corner_radius = s.radius, .background = .val(.white), .shadows = s.shadows, .align_items = .center, .justify_content = .center });
                try box.label(.name, s.name, .{ .font_size = 13, .color = .val(.black) });
            }
        }
    }

    pub fn onAction(_: *Shadows, _: Action) !void {}
};

pub const main = zer0.entry(Shadows, .{ .title = "Shadows", .app_id = "zer0-shadows", .width = 720, .height = 640 });
