//! SVG pictures (`zig build run-vector-icon`): one file sharp at every size,
//! an icon of one shape in any colour, and artwork in its own colours. With a
//! `tint` only the shape of a picture counts.
const leaf =
    \\<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 24" fill="none"
    \\  stroke="currentColor" stroke-width="1.5" stroke-linecap="round"
    \\  stroke-linejoin="round">
    \\<path d="M4 20C4 9 10 4 21 3C21 14 16 20 7 19M4 21C6 15 10 11 15 9"/></svg>
;
const leaf_shape =
    \\<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 24">
    \\<path d="M4 20C4 9 10 4 21 3C21 14 16 20 7 19L5 21Z"/></svg>
;
const bolt =
    \\<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 24">
    \\<path d="M13 2L4 14h6l-1 8l9-12h-6z"/></svg>
;
const sunset =
    \\<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 24">
    \\<linearGradient id="sky" x2="0" y2="1">
    \\  <stop stop-color="#3e63dd"/>
    \\  <stop offset=".6" stop-color="#e5484d"/>
    \\  <stop offset="1" stop-color="#f5a524"/>
    \\</linearGradient>
    \\<clipPath id="round"><rect width="24" height="24" rx="5"/></clipPath>
    \\<g clip-path="url(#round)">
    \\  <rect width="24" height="24" fill="url(#sky)"/>
    \\  <circle cx="12" cy="16" r="5" fill="#ffe8a3"/>
    \\  <path d="M0 17c4-2 8 2 12 0s8 2 12 0v7H0z" fill="#101a3a"/>
    \\</g></svg>
;

const VectorIcon = struct {
    const UI = z.UI(VectorIcon);
    const Icon = struct { svg: []const u8, name: []const u8, color: ?u24 = null };
    const icons = [_]Icon{
        .{ .svg = leaf_shape, .name = "Leaf", .color = 0xe5484d },
        .{ .svg = leaf_shape, .name = "Leaf", .color = 0x46a758 },
        .{ .svg = leaf_shape, .name = "Leaf", .color = 0x3e63dd },
        .{ .svg = leaf, .name = "Leaf", .color = 0x46a758 },
        .{ .svg = bolt, .name = "Bolt", .color = 0xf5a524 },
        .{ .svg = sunset, .name = "Sunset" },
    };

    pub fn view(_: *const VectorIcon, ui: *UI) UI.Node {
        var page = ui.beginCol(.{ .style = s.fill().center().gap(6) });
        for ([_]f32{ 96, 32, 16 }) |size| {
            var row = ui.beginRow(.{ .style = s.gap(5) });
            for (icons) |icon| row.append(ui.svg(.{
                .src = .embed(icon.svg),
                .alt = icon.name,
                .tint = if (icon.color) |color| .hex(color) else null,
                .style = s.sizePx(size),
            }));
            page.append(row.end());
        }
        return page.end();
    }
};

test "each icon is decoded once for all its sizes" {
    const t = std.testing;
    var icons: VectorIcon = .{};
    var app = z.testing.application(t.allocator, t.io, .{});
    defer app.deinit();
    const window = try app.open(&icons, .{ .width = 780, .height = 340 });

    const there = z.testing.user(VectorIcon, window).harness();
    there.rt.awaitImages();
    try there.frame();
    try t.expectEqual(4, there.rt.images.stats.decodes_started);
    try t.expectEqual(0, there.rt.images.stats.failed);
}
const std = @import("std");
const z = @import("zer0");
const s = z.style;

pub fn main(init: std.process.Init) !void {
    var app = z.Application.init(init.gpa, .{ .app_id = "zer0-vector-icon" });
    defer app.deinit();

    var vectorIcon: VectorIcon = .{};
    _ = try app.open(&vectorIcon, .{ .title = "Vector icon", .width = 780, .height = 340 });
    try app.run();
}
