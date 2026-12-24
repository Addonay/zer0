const std = @import("std");
const wuffs = @import("root.zig");
const testing = std.testing;
const allocator = testing.allocator;
const ppm = "P6\n1 2\n255\n" ++ "\x11\x22\x33\x44\x55\x66";

test "source detection and pixel layout are independent" {
    try testing.expectEqual(.netpbm, wuffs.detect(ppm));
    try testing.expectEqual(.image, wuffs.detect(ppm).kind());
    try testing.expectEqual(.compression, wuffs.detect("\x1f\x8b\x08").kind());
    try testing.expectEqual(.unknown, wuffs.detect("unrecognized"));
    const header = try wuffs.Image.info(allocator, ppm);
    try testing.expectEqual(.netpbm, header.source);
    try testing.expectEqual(8, try header.byteLen(.rgba8));
    var img = try wuffs.Image.decode(allocator, ppm, .rgba8);
    defer img.deinit();
    try testing.expectEqual(header.source, img.source);
    try testing.expectEqual(.rgba8, img.format);
    try testing.expectEqual(4, img.stride);
    try testing.expectEqualSlices(u8, "\x11\x22\x33\xff", img.row(0));
    try testing.expectEqualSlices(u8, "\x44\x55\x66\xff", img.row(1));
    var other = try wuffs.decode(allocator, ppm, .bgra8);
    defer other.deinit();
    try testing.expectEqualSlices(u8, "\x33\x22\x11\xff", other.row(0));
}

test "Image.decodeInto borrows the exact prefix and checks aliasing and bounds" {
    var buf: [9]u8 = @splat(0xba);
    const view = try wuffs.Image.decodeInto(allocator, ppm, .rgba8, &buf);
    try testing.expect(view.pixels.ptr == &buf);
    try testing.expectEqualSlices(u8, "\x44\x55\x66\xff", view.row(1));
    try testing.expectEqual(0xba, buf[8]);
    try testing.expectError(error.BufferTooSmall, wuffs.Image.decodeInto(allocator, ppm, .rgba8, buf[0..7]));
    var data = ppm.*;
    try testing.expectError(error.OverlappingBuffers, wuffs.Image.decodeInto(allocator, &data, .rgba8, &data));
    try testing.expectEqualSlices(u8, ppm, &data);
    try testing.expectError(error.MaxSizeExceeded, wuffs.Image.decodeWithOptions(allocator, ppm, .{ .max_pixel_bytes = 7 }));
}

test "recover a partial image only on explicit request" {
    const truncated = ppm[0 .. ppm.len - 3];
    try testing.expectError(error.TruncatedInput, wuffs.Image.decode(allocator, truncated, .rgba8));
    var partial = try wuffs.Image.decodeWithOptions(allocator, truncated, .{ .allow_partial = true });
    defer partial.deinit();
    try testing.expect(partial.warning.?.isTruncatedInputError());
    try testing.expectEqualSlices(u8, "\x11\x22\x33\xff\x00\x00\x00\x00", partial.pixels);
}

test "a reader spans multiple input windows and produces identical pixels" {
    const header = "P6\n223 129\n255\n";
    const src = try allocator.alloc(u8, header.len + 223 * 129 * 3);
    defer allocator.free(src);
    @memcpy(src[0..header.len], header);
    for (src[header.len..], 0..) |*byte, i| byte.* = @truncate(i);
    var reader = std.Io.Reader.fixed(src);
    var img = try wuffs.Image.read(allocator, &reader, .rgba8);
    defer img.deinit();
    const out = try allocator.alloc(u8, img.pixels.len);
    defer allocator.free(out);
    const view = try wuffs.Image.decodeInto(allocator, src, .rgba8, out);
    try testing.expectEqualSlices(u8, view.pixels, img.pixels);
}

test "swapping red and blue handles unaligned rows, scalar tails and in-place pixels" {
    var swizzler: wuffs.raw.PixelSwizzler = .{};
    try testing.expect(swizzler.prepare(wuffs.raw.makePixelFormat(wuffs.raw.PixelFormat.RGBA_NONPREMUL), &.{}, wuffs.raw.makePixelFormat(wuffs.raw.PixelFormat.BGRA_NONPREMUL), &.{}, wuffs.raw.PIXEL_BLEND__SRC).isOk());
    var data: [256]u8 = undefined;
    for (0..61) |n| {
        for (&data, 0..) |*b, i| b.* = @intCast(i);
        const pixels = data[1..][0 .. n * 4];
        try testing.expectEqual(n, swizzler.swizzleInterleavedFromSlice(pixels, &.{}, pixels));
        for (0..n) |i| {
            const offset: u8 = @intCast(4 * i + 1);
            try testing.expectEqualSlices(u8, &.{ offset + 2, offset + 1, offset, offset + 3 }, pixels[i * 4 ..][0..4]);
        }
        try testing.expectEqual(1 + n * 4, data[1 + n * 4]);
    }
}

test "JSON and CBOR namespaces visit and validate one complete item" {
    const Visitor = struct {
        value: i64 = 0,
        pub fn onEvent(self: *@This(), item: wuffs.Event) !void {
            if (item == .signed) self.value = item.signed;
        }
    };
    var visitor: Visitor = .{};
    const doc = "{\"width\":42}";
    _ = try wuffs.Json.select(allocator, doc, "/width", &visitor);
    try testing.expectEqual(42, visitor.value);
    try wuffs.Json.validate(allocator, doc ++ " \n");
    try testing.expectError(error.TrailingData, wuffs.Json.validate(allocator, doc ++ " false"));
    try wuffs.Cbor.validate(allocator, "\xf6");
    try testing.expectError(error.TrailingData, wuffs.Cbor.validate(allocator, "\xf6\xf6"));
}

test "compressed formats and bounded decompression" {
    const z = "\x78\x9c\xcb\x48\xcd\xc9\xc9\x07\x00\x06\x2c\x02\x15";
    try testing.expectEqual(.zlib, wuffs.detect(z));
    const plain = try wuffs.decompress(allocator, z, .auto);
    defer allocator.free(plain);
    try testing.expectEqualStrings("hello", plain);
    try testing.expectError(error.MaxSizeExceeded, wuffs.Compression.decompressWithOptions(allocator, z, .zlib, .{ .max_output_bytes = 4 }));
    try testing.expectError(error.UnsupportedFormat, wuffs.decompress(allocator, ppm, .auto));
}

test "single-call hash functions" {
    try testing.expectEqual(0x11e60398, wuffs.adler32.hash("Wikipedia"));
    try testing.expectEqual(0xcbf43926, wuffs.crc32.hash("123456789"));
    try testing.expectEqual(0x995dc9bbdf1939fa, wuffs.crc64.hash("123456789"));
    try testing.expectEqual(0x02cc5d05, wuffs.xxhash32.hash(""));
    try testing.expectEqual(0xef46db3751d8e999, wuffs.xxhash64.hash(""));
    var expected: [32]u8 = undefined;
    std.crypto.hash.sha2.Sha256.hash("abc", &expected, .{});
    try testing.expectEqualSlices(u8, &expected, &wuffs.sha256.hash("abc"));
}

// Three 2x1 canvases. The second frame replaces the left pixel, then asks
// the decoder to restore its previous contents before drawing frame three.
const gif = "GIF89a\x02\x00\x01\x00\x81\x00\x00" ++
    "\xff\x00\x00\x00\xff\x00\x00\x00\xff\x00\x00\x00" ++
    "\x21\xf9\x04\x04\x0a\x00\x00\x00" ++
    "\x2c\x00\x00\x00\x00\x02\x00\x01\x00\x00\x02\x02\x04\x0a\x00" ++
    "\x21\xf9\x04\x0c\x14\x00\x00\x00" ++
    "\x2c\x00\x00\x00\x00\x01\x00\x01\x00\x00\x02\x02\x4c\x01\x00" ++
    "\x21\xf9\x04\x04\x05\x00\x00\x00" ++
    "\x2c\x01\x00\x00\x00\x01\x00\x01\x00\x00\x02\x02\x54\x01\x00\x3b";

fn frameSequence(alloc: std.mem.Allocator) !void {
    var it = try wuffs.Image.frames(alloc, gif, .rgba8);
    defer it.deinit();
    const red = "\xff\x00\x00\xff";
    const green = "\x00\xff\x00\xff";
    const blue = "\x00\x00\xff\xff";
    const expected = [_][]const u8{ red ++ red, green ++ red, red ++ blue };
    for (expected, [_]u64{ 100, 200, 50 }, 0..) |pixels, delay, index| {
        const frame = (try it.nextFrame()) orelse return error.MissingFrame;
        try testing.expectEqual(index, frame.index);
        try testing.expectEqual(delay, frame.duration_ms);
        try testing.expectEqualSlices(u8, pixels, frame.image.pixels);
    }
    try testing.expect(try it.nextFrame() == null);
    try testing.expect(try it.nextFrame() == null);
}

test "GIF iterator restores the previous frame and releases resources on every allocation failure" {
    try testing.checkAllAllocationFailures(allocator, frameSequence, .{});
}

fn allocationPaths(alloc: std.mem.Allocator) !void {
    var reader = std.Io.Reader.fixed(ppm);
    var image = try wuffs.Image.read(alloc, &reader, .rgba8);
    defer image.deinit();
    const z = "\x78\x9c\xcb\x48\xcd\xc9\xc9\x07\x00\x06\x2c\x02\x15";
    const bytes = try wuffs.decompress(alloc, z, .zlib);
    defer alloc.free(bytes);
    try wuffs.Json.validate(alloc, "{\"s\":\"a long enough string\"}");
}

test "reader, compressed output and JSON scratch are released on allocation failures" {
    try testing.checkAllAllocationFailures(allocator, allocationPaths, .{});
}
