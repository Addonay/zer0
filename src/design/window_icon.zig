//! The icon of a window: any picture zer0 reads, as the pixels the desktop
//! wants.
const std = @import("std");
const wuffz = @import("wuffz");
const os = @import("../os/types.zig");
const svg_image = @import("../app/svg_image.zig");
const Source = @import("source.zig").Source;

/// What an SVG is drawn at. Desktops make it smaller where they need to.
const svg_side = 256;
const max_file = 16 << 20;

/// Free its pixels with `gpa`.
pub fn read(gpa: std.mem.Allocator, io: std.Io, source: Source) !os.Image {
    switch (source) {
        .texture => return error.NotAPicture,
        .data, .embedded => |bytes| return decode(gpa, io, bytes, null),
        .path => |path| {
            const bytes = try std.Io.Dir.cwd().readFileAlloc(io, path, gpa, .limited(max_file));
            defer gpa.free(bytes);
            return decode(gpa, io, bytes, std.fs.path.dirname(path) orelse ".");
        },
    }
}

fn decode(gpa: std.mem.Allocator, io: std.Io, bytes: []const u8, folder: ?[]const u8) !os.Image {
    if (svg_image.isSvg(bytes)) return drawn(gpa, io, bytes, folder);
    const picture = try wuffz.Image.decodeWithOptions(gpa, bytes, .{
        .format = .rgba8,
        .max_dimension = os.Image.max_side,
    });
    return .{ .width = picture.width, .height = picture.height, .rgba = picture.pixels };
}

fn drawn(gpa: std.mem.Allocator, io: std.Io, bytes: []const u8, folder: ?[]const u8) !os.Image {
    const doc = try svg_image.Doc.parse(gpa, io, bytes, folder);
    defer doc.unref();
    const wide: f32 = @floatFromInt(doc.width);
    const high: f32 = @floatFromInt(doc.height);
    const scale = svg_side / @max(wide, high);
    const width: u32 = @max(1, @as(u32, @round(wide * scale)));
    const height: u32 = @max(1, @as(u32, @round(high * scale)));
    const pixels = try doc.draw(width, height);
    straighten(pixels);
    return .{ .width = width, .height = height, .rgba = pixels };
}

/// Colours as they are, from colours multiplied by their alpha.
fn straighten(pixels: []u8) void {
    var i: usize = 0;
    while (i + 4 <= pixels.len) : (i += 4) {
        const alpha: u32 = pixels[i + 3];
        if (alpha == 0 or alpha == 255) continue;
        for (pixels[i..][0..3]) |*channel| {
            channel.* = @intCast(@min(255, (@as(u32, channel.*) * 255 + alpha / 2) / alpha));
        }
    }
}

test "an icon comes from an SVG, with its colours whole again" {
    const gpa = std.testing.allocator;
    const icon = try read(gpa, std.testing.io, .embed(
        \\<svg xmlns="http://www.w3.org/2000/svg" width="20" height="10">
        \\<rect width="20" height="10" fill="#ff8000" fill-opacity="0.5"/></svg>
    ));
    defer icon.deinit(gpa);
    try icon.check();
    try std.testing.expectEqual(256, icon.width);
    try std.testing.expectEqual(128, icon.height);
    const middle = icon.rgba[(64 * 256 + 128) * 4 ..][0..4];
    try std.testing.expectEqual(255, middle[0]);
    try std.testing.expectApproxEqAbs(128, @as(f32, @floatFromInt(middle[1])), 2);
    try std.testing.expectApproxEqAbs(128, @as(f32, @floatFromInt(middle[3])), 2);
    try std.testing.expectError(error.NotAPicture, read(gpa, std.testing.io, .{ .texture = 1 }));
}
