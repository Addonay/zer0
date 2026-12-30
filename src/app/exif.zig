//! The note a camera leaves in a JPEG saying which way up the picture is, and
//! turning the pixels accordingly. Nothing else of EXIF is read.
const std = @import("std");

/// How the stored pixels have to be moved to be the right way up, with the
/// numbers EXIF uses.
pub const Orientation = enum(u8) {
    normal = 1,
    mirrored = 2,
    upside_down = 3,
    upside_down_mirrored = 4,
    /// Mirrored along the diagonal from the top left.
    transposed = 5,
    /// To be turned a quarter clockwise.
    right = 6,
    transversed = 7,
    /// To be turned a quarter anticlockwise.
    left = 8,

    /// Width and height change places.
    pub fn swapsSides(self: Orientation) bool {
        return @backingInt(self) >= 5;
    }
};

/// The orientation noted in `jpeg`. `.normal` for other files, for one
/// without a note, and for a note that is damaged.
pub fn orientation(jpeg: []const u8) Orientation {
    return find(jpeg) orelse .normal;
}

fn find(jpeg: []const u8) ?Orientation {
    if (!std.mem.startsWith(u8, jpeg, "\xff\xd8")) return null;
    var at: usize = 2;
    // Segments: 0xff, a marker, and a length that counts itself.
    while (at + 4 <= jpeg.len and jpeg[at] == 0xff) {
        const marker = jpeg[at + 1];
        // Any 0xff before a marker is filler.
        if (marker == 0xff) {
            at += 1;
            continue;
        }
        // The picture itself starts: no more notes.
        if (marker == 0xda) return null;
        const len = std.mem.readInt(u16, jpeg[at + 2 ..][0..2], .big);
        if (len < 2 or at + 2 + len > jpeg.len) return null;
        const body = jpeg[at + 4 .. at + 2 + len];
        if (marker == 0xe1 and std.mem.startsWith(u8, body, "Exif\x00\x00")) return inTiff(body[6..]);
        at += 2 + @as(usize, len);
    }
    return null;
}

fn inTiff(tiff: []const u8) ?Orientation {
    if (tiff.len < 8) return null;
    const endian: std.builtin.Endian = if (std.mem.startsWith(u8, tiff, "II")) .little else if (std.mem.startsWith(u8, tiff, "MM")) .big else return null;
    const dir = std.mem.readInt(u32, tiff[4..8], endian);
    if (dir > tiff.len or tiff.len - dir < 2) return null;
    const entries = tiff[dir + 2 ..];
    const count = std.mem.readInt(u16, tiff[dir..][0..2], endian);
    for (0..count) |i| {
        if ((i + 1) * 12 > entries.len) return null;
        const e = entries[i * 12 ..][0..12];
        if (std.mem.readInt(u16, e[0..2], endian) != 0x0112) continue;
        const value = std.mem.readInt(u16, e[8..10], endian);
        return if (value >= 1 and value <= 8) @fromBackingInt(@as(u8, @intCast(value))) else null;
    }
    return null;
}

/// A copy of `pixels`, four bytes each and `width * height` of them, the
/// right way up. Its width is `height` when `how.swapsSides()`.
pub fn turned(allocator: std.mem.Allocator, pixels: []const u8, width: usize, height: usize, how: Orientation) ![]u8 {
    std.debug.assert(pixels.len == width * height * 4);
    const out = try allocator.alloc(u8, pixels.len);
    const out_w = if (how.swapsSides()) height else width;
    for (0..height) |y| for (0..width) |x| {
        const right = width - 1 - x;
        const below = height - 1 - y;
        const to: [2]usize = switch (how) {
            .normal => .{ x, y },
            .mirrored => .{ right, y },
            .upside_down => .{ right, below },
            .upside_down_mirrored => .{ x, below },
            .transposed => .{ y, x },
            .right => .{ below, x },
            .transversed => .{ below, right },
            .left => .{ y, right },
        };
        out[(to[1] * out_w + to[0]) * 4 ..][0..4].* = pixels[(y * width + x) * 4 ..][0..4].*;
    };
    return out;
}

/// The start of a JPEG with a note, for tests.
fn withNote(comptime value: u8, comptime endian: std.builtin.Endian) []const u8 {
    const tiff = switch (endian) {
        .little => "II\x2a\x00\x08\x00\x00\x00" ++ "\x01\x00" ++ "\x12\x01\x03\x00\x01\x00\x00\x00" ++ .{ value, 0, 0, 0 },
        .big => "MM\x00\x2a\x00\x00\x00\x08" ++ "\x00\x01" ++ "\x01\x12\x00\x03\x00\x00\x00\x01" ++ .{ 0, value, 0, 0 },
    };
    const body = "Exif\x00\x00" ++ tiff;
    return "\xff\xd8" ++ "\xff\xe0\x00\x04ab" ++ "\xff\xe1" ++ .{ 0, body.len + 2 } ++ body ++ "\xff\xda";
}

test "the orientation is found in either byte order, and nothing damaged is believed" {
    try std.testing.expectEqual(.right, orientation(withNote(6, .big)));
    try std.testing.expectEqual(.upside_down, orientation(withNote(3, .little)));
    try std.testing.expectEqual(.normal, orientation(withNote(9, .big)));
    try std.testing.expectEqual(.normal, orientation("\x89PNG"));
    // Cut anywhere, it is refused or still right, and never read past the end.
    const whole = withNote(6, .big);
    for (0..whole.len) |n| {
        const got = orientation(whole[0..n]);
        try std.testing.expect(got == .normal or got == .right);
    }
}

test "pixels end up the right way up" {
    const a = std.testing.allocator;
    // A B C
    // D E F
    const px = "AAAABBBBCCCCDDDDEEEEFFFF";
    const cases = .{
        .{ .normal, "ABCDEF" },
        .{ .mirrored, "CBAFED" },
        .{ .upside_down, "FEDCBA" },
        .{ .upside_down_mirrored, "DEFABC" },
        .{ .transposed, "ADBECF" },
        .{ .right, "DAEBFC" },
        .{ .transversed, "FCEBDA" },
        .{ .left, "CFBEAD" },
    };
    inline for (cases) |c| {
        const out = try turned(a, px, 3, 2, c[0]);
        defer a.free(out);
        for (c[1], 0..) |want, i| try std.testing.expectEqual(want, out[i * 4]);
    }
}
