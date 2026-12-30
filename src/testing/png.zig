//! Just enough PNG for pixel goldens: write 8-bit RGBA, and read back 8-bit
//! RGB or RGBA without interlacing, which is what this module and common
//! image tools write for such pictures.
const std = @import("std");
const flate = std.compress.flate;

/// Pixels as RGBA8, rows from the top.
pub const Image = struct {
    width: u32,
    height: u32,
    pixels: []u8,

    pub fn deinit(self: *Image, allocator: std.mem.Allocator) void {
        allocator.free(self.pixels);
        self.* = undefined;
    }

    pub fn at(self: Image, x: u32, y: u32) [4]u8 {
        const i = (@as(usize, y) * self.width + x) * 4;
        return self.pixels[i..][0..4].*;
    }
};

const signature = "\x89PNG\r\n\x1a\n";

pub const DecodeError = error{ NotPng, UnsupportedPng, CorruptPng, OutOfMemory };

/// The PNG file for `img`.
pub fn encode(allocator: std.mem.Allocator, img: Image) ![]u8 {
    std.debug.assert(img.pixels.len == @as(usize, img.width) * img.height * 4);
    // Each row starts with its filter byte. "Up" squeezes flat UI areas well.
    const stride = @as(usize, img.width) * 4;
    const raw = try allocator.alloc(u8, (stride + 1) * img.height);
    defer allocator.free(raw);
    for (0..img.height) |y| {
        const row = img.pixels[y * stride ..][0..stride];
        const out = raw[y * (stride + 1) ..][0 .. stride + 1];
        out[0] = 2;
        if (y == 0) {
            @memcpy(out[1..], row);
        } else {
            const above = img.pixels[(y - 1) * stride ..][0..stride];
            for (out[1..], row, above) |*o, c, a| o.* = c -% a;
        }
    }

    var zbuf: std.Io.Writer.Allocating = try .initCapacity(allocator, 4096);
    defer zbuf.deinit();
    {
        const window = try allocator.alloc(u8, flate.max_window_len);
        defer allocator.free(window);
        var z = try flate.Compress.init(&zbuf.writer, window, .zlib, .default);
        try z.writer.writeAll(raw);
        try z.finish();
    }

    var out: std.Io.Writer.Allocating = .init(allocator);
    errdefer out.deinit();
    const w = &out.writer;
    try w.writeAll(signature);
    var ihdr: [13]u8 = undefined;
    std.mem.writeInt(u32, ihdr[0..4], img.width, .big);
    std.mem.writeInt(u32, ihdr[4..8], img.height, .big);
    ihdr[8..13].* = .{ 8, 6, 0, 0, 0 };
    try chunk(w, "IHDR", &ihdr);
    try chunk(w, "IDAT", zbuf.written());
    try chunk(w, "IEND", "");
    return out.toOwnedSlice();
}

fn chunk(w: *std.Io.Writer, comptime kind: *const [4]u8, data: []const u8) !void {
    try w.writeInt(u32, @intCast(data.len), .big);
    try w.writeAll(kind);
    try w.writeAll(data);
    var crc = std.hash.Crc32.init();
    crc.update(kind);
    crc.update(data);
    try w.writeInt(u32, crc.final(), .big);
}

/// Read a PNG written by `encode`, or any 8-bit RGB/RGBA PNG that is not
/// interlaced.
pub fn decode(allocator: std.mem.Allocator, file: []const u8) DecodeError!Image {
    if (file.len < signature.len or !std.mem.eql(u8, file[0..signature.len], signature)) return error.NotPng;
    var pos: usize = signature.len;
    var width: u32 = 0;
    var height: u32 = 0;
    var channels: usize = 0;
    var idat: std.ArrayList(u8) = .empty;
    defer idat.deinit(allocator);
    while (true) {
        if (pos + 12 > file.len) return error.CorruptPng;
        const len = std.mem.readInt(u32, file[pos..][0..4], .big);
        const kind = file[pos + 4 ..][0..4];
        if (pos + 12 + len > file.len) return error.CorruptPng;
        const data = file[pos + 8 ..][0..len];
        pos += 12 + len;
        if (std.mem.eql(u8, kind, "IHDR")) {
            if (len != 13) return error.CorruptPng;
            width = std.mem.readInt(u32, data[0..4], .big);
            height = std.mem.readInt(u32, data[4..8], .big);
            if (data[8] != 8 or data[12] != 0) return error.UnsupportedPng;
            channels = switch (data[9]) {
                2 => 3,
                6 => 4,
                else => return error.UnsupportedPng,
            };
        } else if (std.mem.eql(u8, kind, "IDAT")) {
            try idat.appendSlice(allocator, data);
        } else if (std.mem.eql(u8, kind, "IEND")) break;
    }
    if (width == 0 or height == 0 or channels == 0) return error.CorruptPng;

    const stride = @as(usize, width) * channels;
    const raw = try allocator.alloc(u8, (stride + 1) * height);
    defer allocator.free(raw);
    {
        var in: std.Io.Reader = .fixed(idat.items);
        const window = try allocator.alloc(u8, flate.max_window_len);
        defer allocator.free(window);
        var z: flate.Decompress = .init(&in, .zlib, window);
        z.reader.readSliceAll(raw) catch return error.CorruptPng;
    }

    // Undo the filters in place, row by row.
    var prev: ?[]u8 = null;
    for (0..height) |y| {
        const line = raw[y * (stride + 1) ..][0 .. stride + 1];
        const row = line[1..];
        const ft = line[0];
        for (row, 0..) |*p, i| {
            const a: u8 = if (i >= channels) row[i - channels] else 0;
            const b: u8 = if (prev) |pr| pr[i] else 0;
            const c: u8 = if (prev != null and i >= channels) prev.?[i - channels] else 0;
            p.* = switch (ft) {
                0 => p.*,
                1 => p.* +% a,
                2 => p.* +% b,
                3 => p.* +% @as(u8, @intCast((@as(u16, a) + b) / 2)),
                4 => p.* +% paeth(a, b, c),
                else => return error.CorruptPng,
            };
        }
        prev = row;
    }

    const pixels = try allocator.alloc(u8, @as(usize, width) * height * 4);
    for (0..height) |y| {
        const row = raw[y * (stride + 1) + 1 ..][0..stride];
        for (0..width) |x| {
            const o = pixels[(y * width + x) * 4 ..][0..4];
            const s = row[x * channels ..];
            o.* = .{ s[0], s[1], s[2], if (channels == 4) s[3] else 255 };
        }
    }
    return .{ .width = width, .height = height, .pixels = pixels };
}

fn paeth(a: u8, b: u8, c: u8) u8 {
    const p = @as(i16, a) + b - c;
    const pa = @abs(p - a);
    const pb = @abs(p - b);
    const pc = @abs(p - c);
    return if (pa <= pb and pa <= pc) a else if (pb <= pc) b else c;
}

test "a picture survives writing and reading back" {
    const a = std.testing.allocator;
    var px: [7 * 5 * 4]u8 = undefined;
    for (&px, 0..) |*p, i| p.* = @truncate(i *% 37 +% i / 7);
    const file = try encode(a, .{ .width = 7, .height = 5, .pixels = &px });
    defer a.free(file);
    var back = try decode(a, file);
    defer back.deinit(a);
    try std.testing.expectEqual(@as(u32, 7), back.width);
    try std.testing.expectEqualSlices(u8, &px, back.pixels);
    try std.testing.expectError(error.NotPng, decode(a, "GIF89a"));
}
