//! SVG pictures (`zig build run-vector-icon`): one file sharp at every size,
//! an icon of one shape in any colour, and artwork in its own colours.
//! `View.image` takes SVG like any other picture; `mask` keeps only the shape,
//! for the tint to colour.
const std = @import("std");
const zer0 = @import("zer0");

const leaf =
    \\<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.5" stroke-linecap="round" stroke-linejoin="round">
    \\<path d="M4 20C4 9 10 4 21 3C21 14 16 20 7 19M4 21C6 15 10 11 15 9"/></svg>
;
const leaf_shape =
    \\<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 24"><path d="M4 20C4 9 10 4 21 3C21 14 16 20 7 19L5 21Z"/></svg>
;
const bolt =
    \\<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 24"><path d="M13 2L4 14h6l-1 8l9-12h-6z"/></svg>
;
const sunset =
    \\<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 24">
    \\<linearGradient id="sky" x2="0" y2="1"><stop stop-color="#3e63dd"/><stop offset=".6" stop-color="#e5484d"/><stop offset="1" stop-color="#f5a524"/></linearGradient>
    \\<clipPath id="round"><rect width="24" height="24" rx="5"/></clipPath>
    \\<g clip-path="url(#round)"><rect width="24" height="24" fill="url(#sky)"/><circle cx="12" cy="16" r="5" fill="#ffe8a3"/>
    \\<path d="M0 17c4-2 8 2 12 0s8 2 12 0v7H0z" fill="#101a3a"/></g></svg>
;

const Icon = struct { svg: []const u8, name: []const u8, color: ?u24 };
const icons = [_]Icon{
    .{ .svg = leaf_shape, .name = "Leaf", .color = 0xe5484d },
    .{ .svg = leaf_shape, .name = "Leaf", .color = 0x46a758 },
    .{ .svg = leaf_shape, .name = "Leaf", .color = 0x3e63dd },
    .{ .svg = leaf, .name = "Leaf", .color = 0x46a758 },
    .{ .svg = bolt, .name = "Bolt", .color = 0xf5a524 },
    .{ .svg = sunset, .name = "Sunset", .color = null },
};

const VectorIcon = struct {
    pub const Action = enum { none };

    pub fn init(_: *zer0.Graph) !VectorIcon {
        return .{};
    }

    pub fn view(_: *VectorIcon, v: *zer0.View(Action)) !void {
        var page = try v.column(.page, .{ .width = .fill, .height = .fill, .align_items = .center, .justify_content = .center, .gap = 24 });
        for ([_]f32{ 96, 32, 16 }, 0..) |size, r| {
            var row = try page.row(r, .{ .gap = 20 });
            for (icons, 0..) |icon, i| {
                try row.image(i, .{ .static_bytes = icon.svg }, .{
                    .width = .{ .px = size },
                    .height = .{ .px = size },
                    .mask = icon.color != null,
                    .tint = if (icon.color) |c| .val(.rgbHex(c, 1)) else null,
                    .placeholder = .val(.transparent),
                    .accessible_name = icon.name,
                });
            }
        }
    }

    pub fn onAction(_: *VectorIcon, _: Action) !void {}
};

pub const main = zer0.entry(VectorIcon, .{ .title = "Vector icon", .app_id = "zer0-vector-icon", .width = 780, .height = 340 });

test "each icon is decoded once for all its sizes" {
    var h = try zer0.testing.Harness(VectorIcon).init(std.testing.allocator, std.testing.io, .init(780, 340));
    defer h.deinit();
    h.rt.awaitImages();
    try h.frame();
    try std.testing.expectEqual(@as(u64, 4), h.rt.images.stats.decodes_started);
    try std.testing.expectEqual(@as(u64, 0), h.rt.images.stats.failed);
}
