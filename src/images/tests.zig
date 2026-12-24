// Copyright 2017 The Wuffs Authors. SPDX-License-Identifier: Apache-2.0 OR MIT

const std = @import("std");
const adler32 = @import("codecs/adler32.zig");
const aux = @import("aux.zig");
const crc32 = @import("codecs/crc32.zig");
const crc64 = @import("codecs/crc64.zig");
const json = @import("codecs/json.zig");
const lzw = @import("codecs/lzw.zig");
const png = @import("codecs/png.zig");
const sha256 = @import("codecs/sha256.zig");
const xxhash32 = @import("codecs/xxhash32.zig");
const xxhash64 = @import("codecs/xxhash64.zig");
const xz = @import("codecs/xz.zig");
const base = @import("base.zig");
const FourCC = base.FourCC;
const IoBuffer = base.IoBuffer;
const MoreInformation = base.MoreInformation;
const PixelFormat = base.PixelFormat;
const Status = base.Status;
const Token = base.Token;
const slicePrefix = base.slicePrefix;
const sliceSuffix = base.sliceSuffix;
const sliceTokenWriter = base.sliceTokenWriter;
const sliceU8Reader = base.sliceU8Reader;
const subsliceI = base.subsliceI;
const subsliceIJ = base.subsliceIJ;
const subsliceJ = base.subsliceJ;
const conversion = @import("conversion.zig");
const base16 = conversion.base16;
const base64 = conversion.base64;
const ieee754 = conversion.ieee754;
const strconv = conversion.strconv;
const utf8 = conversion.utf8;

test "JSON pointer walks nested values and decodes escaped text" {
    const Visitor = struct {
        count: usize = 0,
        pub fn onEvent(self: *@This(), ev: aux.Event) !void {
            try std.testing.expect(ev == .text);
            try std.testing.expectEqualStrings("Zig\n🐝", ev.text);
            self.count += 1;
        }
    };
    const data =
        \\{"skip":[1,{"key":false}],"a/b":[null,{"~":"Zig\n\ud83d\udc1d"}]}
    ;
    var visitor: Visitor = .{};
    const n = try aux.decodeJson(std.testing.allocator, data, .{ .pointer = "/a~1b/1/~0" }, &visitor);
    try std.testing.expectEqual(data.len - 3, n);
    try std.testing.expectEqual(1, visitor.count);
    try std.testing.expectError(error.NoMatch, aux.decodeJson(std.testing.allocator, data, .{ .pointer = "/missing" }, &visitor));
    try std.testing.expectError(error.BadJsonPointer, aux.decodeJson(std.testing.allocator, data, .{ .pointer = "/~2" }, &visitor));
    try std.testing.expectError(error.InvalidInput, aux.decodeJson(std.testing.allocator, "[1,", .{}, null));
}

test "CBOR events preserve tags, integer widths and float values" {
    const Visitor = struct {
        count: usize = 0,
        pub fn onEvent(self: *@This(), ev: aux.Event) !void {
            try std.testing.expect(switch (self.count) {
                0 => ev == .push,
                1 => ev == .tag and ev.tag == 1,
                2 => ev == .unsigned and ev.unsigned == std.math.maxInt(u64),
                3 => ev == .signed and ev.signed == -2,
                4 => ev == .float and ev.float == 1.5,
                5 => ev == .bytes and std.mem.eql(u8, ev.bytes, "ok"),
                6 => ev == .text and std.mem.eql(u8, ev.text, "hi"),
                7 => ev == .pop,
                else => false,
            });
            self.count += 1;
        }
    };
    var visitor: Visitor = .{};
    const data = "\x85\xc1\x1b" ++ "\xff\xff\xff\xff\xff\xff\xff\xff" ++ "\x21\xf9\x3e\x00\x42ok\x62hi";
    try std.testing.expectEqual(data.len, try aux.decodeCbor(std.testing.allocator, data ++ "\xf6", &.{}, &visitor));
    try std.testing.expectEqual(8, visitor.count);
}

test "all image decoders match scalar Wuffs C RGBA checksums" {
    // Small synthetic fixtures. Each checksum covers every decoded pixel.
    const Case = struct { code: u32, crc: u32, data: []const u8 };
    const cases = [_]Case{
        .{ .code = FourCC.BMP, .crc = 0x55f43d90, .data = "\x42\x4d\x4e\x00\x00\x00\x00\x00\x00\x00\x36\x00\x00\x00\x28\x00\x00\x00\x03\x00" ++
            "\x00\x00\x02\x00\x00\x00\x01\x00\x18\x00\x00\x00\x00\x00\x18\x00\x00\x00\xc4\x0e" ++
            "\x00\x00\xc4\x0e\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x32\x7e\x3f\x32\xa8\x54" ++
            "\x32\xd2\x69\x00\x00\x00\x32\x00\x00\x32\x2a\x15\x32\x54\x2a\x00\x00\x00" },
        .{ .code = FourCC.ETC2, .crc = 0x5aa56aa4, .data = "\x50\x4b\x4d\x20\x32\x30\x00\x05\x00\x08\x00\x08\x00\x08\x00\x08\xd6\xa2\x44\xec" ++
            "\xd5\x8b\x8c\x78\xe5\xf5\x2d\x37\x64\xe9\xf4\x7e\xa3\x35\xc6\x78\x84\x69\x71\x82" ++
            "\x64\x10\x02\x4f\xb7\x20\xa6\x4d\xdb\x3f\x30\x58\x71\x6c\x5f\x71\x95\x99\x40\x92" ++
            "\x37\x1f\x78\x68\xb3\x3d\x5c\x0d\x75\x97\xca\x45\xf3\x6a\x4f\x5c\x4d\x22\xbe\x1b" },
        .{ .code = FourCC.GIF, .crc = 0x55f43d90, .data = "\x47\x49\x46\x38\x37\x61\x03\x00\x02\x00\x82\x00\x00\x69\xd2\x32\x54\xa8\x32\x3f" ++
            "\x7e\x32\x2a\x54\x32\x15\x2a\x32\x00\x00\x32\x00\x00\x00\x00\x00\x00\x2c\x00\x00" ++
            "\x00\x00\x03\x00\x02\x00\x00\x08\x09\x00\x0b\x10\x18\x20\x20\x00\x80\x80\x00\x3b" },
        .{ .code = FourCC.HNSM, .crc = 0x0295d37b, .data = "\xfe\xd7\x0b\x00\x11\x22\x33\x44\x55\x66\x77\x88\x99\xaa\xbb\xcc\xdd\xee\xff\x10" ++
            "\x21\x32\x43\x54\x65\x76\x87\x98\xa9\xba\xcb\xdc\xed\xfe\x0f\x20\x31\x42\x53\x64" ++
            "\x75\x86\x97\xa8\xb9\xca\xdb\xec\xfd\x0e\x1f\x30\x41\x52\x63\x74\x85\x96\xa7\xb8" ++
            "\xc9\xda\xeb\xfc\x0d\x1e\x2f\x40\x51\x62\x73\x84\x95\xa6\xb7\xc8\xd9\xea\xfb\x0c" ++
            "\x1d\x2e\x3f\x50\x61\x72\x83\x94\xa5\xb6\xc7\xd8\xe9\xfa\x0b\x1c\x2d\x3e\x4f\x60" ++
            "\x71\x82\x93\xa4\xb5\xc6\xd7\xe8\xf9\x0a\x1b\x2c\x3d\x4e\x5f\x70\x81\x92\xa3\xb4" ++
            "\xc5\xd6\xe7\xf8\x09\x1a\x2b\x3c\x4d\x5e\x6f" },
        .{ .code = FourCC.JPEG, .crc = 0xefa52ef3, .data = "\xff\xd8\xff\xe0\x00\x10\x4a\x46\x49\x46\x00\x01\x01\x00\x00\x01\x00\x01\x00\x00" ++
            "\xff\xdb\x00\x43\x00\x05\x03\x04\x04\x04\x03\x05\x04\x04\x04\x05\x05\x05\x06\x07" ++
            "\x0c\x08\x07\x07\x07\x07\x0f\x0b\x0b\x09\x0c\x11\x0f\x12\x12\x11\x0f\x11\x11\x13" ++
            "\x16\x1c\x17\x13\x14\x1a\x15\x11\x11\x18\x21\x18\x1a\x1d\x1d\x1f\x1f\x1f\x13\x17" ++
            "\x22\x24\x22\x1e\x24\x1c\x1e\x1f\x1e\xff\xdb\x00\x43\x01\x05\x05\x05\x07\x06\x07" ++
            "\x0e\x08\x08\x0e\x1e\x14\x11\x14\x1e\x1e\x1e\x1e\x1e\x1e\x1e\x1e\x1e\x1e\x1e\x1e" ++
            "\x1e\x1e\x1e\x1e\x1e\x1e\x1e\x1e\x1e\x1e\x1e\x1e\x1e\x1e\x1e\x1e\x1e\x1e\x1e\x1e" ++
            "\x1e\x1e\x1e\x1e\x1e\x1e\x1e\x1e\x1e\x1e\x1e\x1e\x1e\x1e\x1e\x1e\x1e\x1e\xff\xc2" ++
            "\x00\x11\x08\x00\x1d\x00\x25\x03\x01\x22\x00\x02\x11\x01\x03\x11\x01\xff\xc4\x00" ++
            "\x19\x00\x01\x01\x00\x03\x01\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x05\x00" ++
            "\x02\x04\x06\x07\xff\xc4\x00\x18\x01\x00\x03\x01\x01\x00\x00\x00\x00\x00\x00\x00" ++
            "\x00\x00\x00\x00\x00\x03\x05\x06\x04\x07\xff\xda\x00\x0c\x03\x01\x00\x02\x10\x03" ++
            "\x10\x00\x00\x01\xf3\x04\x55\x44\xa0\x29\x15\x51\x63\x50\x4d\xd2\xdb\x1e\x84\x8a" ++
            "\x28\xce\x70\x63\xb7\xd3\xc4\x15\x86\x4f\x50\x35\x3f\xff\xc4\x00\x1a\x10\x01\x01" ++
            "\x01\x01\x01\x01\x01\x00\x00\x00\x00\x00\x00\x00\x00\x00\x03\x00\x01\x02\x11\x21" ++
            "\x12\xff\xda\x00\x08\x01\x01\x00\x01\x05\x02\x31\x8c\x63\x18\xc6\xe4\x7e\x18\xc6" ++
            "\x31\x8c\x63\x72\x3f\x0c\x63\x18\xc6\xc2\xce\x73\x4f\x7a\x8c\xf2\x33\xc8\xcf\x2f" ++
            "\x3f\x5b\xc9\xe7\x9f\xff\xc4\x00\x19\x11\x00\x03\x01\x01\x01\x00\x00\x00\x00\x00" ++
            "\x00\x00\x00\x00\x00\x00\x00\x01\x04\x02\x11\x21\xff\xda\x00\x08\x01\x03\x01\x01" ++
            "\x3f\x01\x92\xf2\x4b\xcc\xdf\xe1\x25\xac\x82\xa7\xa6\x62\xce\x23\xff\xc4\x00\x1b" ++
            "\x11\x00\x02\x03\x01\x01\x01\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x01\x03\x00" ++
            "\x02\x05\x11\x31\x32\xff\xda\x00\x08\x01\x02\x01\x01\x3f\x01\x55\xa2\xad\x01\x8a" ++
            "\x33\x53\x58\x67\xa8\x73\xe8\xf9\x18\xfb\xba\xc6\xf7\x3d\x26\x7f\xff\xc4\x00\x17" ++
            "\x10\x00\x03\x01\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x01\x11\x20" ++
            "\x30\xff\xda\x00\x08\x01\x01\x00\x06\x3f\x02\xd5\x9b\xff\xc4\x00\x1d\x10\x00\x03" ++
            "\x00\x02\x02\x03\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x01\x61\x11\x51\x10" ++
            "\x20\x41\x71\x81\xff\xda\x00\x08\x01\x01\x00\x01\x3f\x21\x89\x12\x24\x4d\x62\x24" ++
            "\x48\x91\x35\x88\x91\x22\x78\x80\x31\xcb\x5e\x97\x42\x4a\x5c\xcf\xe2\xe2\xbf\xff" ++
            "\xda\x00\x0c\x03\x01\x00\x02\x00\x03\x00\x00\x00\x10\xc7\x03\xfd\xe0\xdf\xff\xc4" ++
            "\x00\x17\x11\x00\x03\x01\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00" ++
            "\x01\x21\x31\xff\xda\x00\x08\x01\x03\x01\x01\x3f\x10\xca\x99\x52\x0a\x4c\x29\x58" ++
            "\x86\xa5\x23\xff\xc4\x00\x1d\x11\x01\x00\x02\x02\x02\x03\x00\x00\x00\x00\x00\x00" ++
            "\x00\x00\x00\x00\x01\x11\x21\x10\x41\x00\x61\x91\xf0\xf1\xff\xda\x00\x08\x01\x02" ++
            "\x01\x01\x3f\x10\xc0\x53\x85\x00\x4c\xe0\xd5\x44\xaf\x44\x95\xbf\x28\xc5\xad\x2b" ++
            "\xef\xce\x7f\xff\xc4\x00\x1f\x10\x00\x02\x02\x01\x04\x03\x00\x00\x00\x00\x00\x00" ++
            "\x00\x00\x00\x00\x00\x01\x21\x31\xf1\x11\x71\xc1\xd1\x51\x61\xa1\xff\xda\x00\x08" ++
            "\x01\x01\x00\x01\x3f\x10\xa4\xd2\x69\x34\x9c\x29\x49\xa7\x89\x49\xa4\xe1\x4a\x4d" ++
            "\x26\x9e\x26\x91\xf4\x4f\x52\xdf\x84\x42\x32\x5b\x09\x10\x7a\x20\xf4\x41\x8f\x82" ++
            "\x8c\x69\x6c\x24\x60\x8f\xff\xd9" },
        .{ .code = FourCC.NPBM, .crc = 0x55f43d90, .data = "\x50\x36\x0a\x33\x20\x32\x0a\x32\x35\x35\x0a\x00\x00\x32\x15\x2a\x32\x2a\x54\x32" ++
            "\x3f\x7e\x32\x54\xa8\x32\x69\xd2\x32" },
        .{ .code = FourCC.NIE, .crc = 0x046c7a50, .data = "\x6e\xc3\xaf\x45\xff\x62\x6e\x34\x01\x00\x00\x00\x01\x00\x00\x00\x01\x02\x03\xff" },
        .{ .code = FourCC.PNG, .crc = 0x55f43d90, .data = "\x89\x50\x4e\x47\x0d\x0a\x1a\x0a\x00\x00\x00\x0d\x49\x48\x44\x52\x00\x00\x00\x03" ++
            "\x00\x00\x00\x02\x08\x02\x00\x00\x00\x12\x16\xf1\x4d\x00\x00\x00\x04\x67\x41\x4d" ++
            "\x41\x00\x00\xb1\x8f\x0b\xfc\x61\x05\x00\x00\x00\x17\x49\x44\x41\x54\x78\x9c\x63" ++
            "\x64\x60\x30\x12\xd5\x62\x10\xd5\x62\x60\xb1\xaf\x63\x80\xb0\x00\x12\x7b\x01\xf1" ++
            "\xd6\x49\xd0\x15\x00\x00\x00\x00\x49\x45\x4e\x44\xae\x42\x60\x82" },
        .{ .code = FourCC.QOI, .crc = 0x0c0abae2, .data = "\x71\x6f\x69\x66\x00\x00\x00\x01\x00\x00\x00\x01\x04\x00\xff\x00\x88\x33\xaa\x00" ++
            "\x00\x00\x00\x00\x00\x00\x01" },
        .{ .code = FourCC.TGA, .crc = 0x55f43d90, .data = "\x00\x00\x0a\x00\x00\x00\x00\x00\x00\x00\x00\x00\x03\x00\x02\x00\x18\x00\x02\x32" ++
            "\x7e\x3f\x32\xa8\x54\x32\xd2\x69\x02\x32\x00\x00\x32\x2a\x15\x32\x54\x2a\x00\x00" ++
            "\x00\x00\x00\x00\x00\x00\x54\x52\x55\x45\x56\x49\x53\x49\x4f\x4e\x2d\x58\x46\x49" ++
            "\x4c\x45\x2e\x00" },
        .{ .code = FourCC.TH, .crc = 0xa34ff742, .data = "\xc3\xbe\xfe\x1d\x08\x12\x2a\x82\x10\x20\x30\x40\x50\x60\x70\x80\x90\xa0\xb0\xc0" ++
            "\xd0\xe0\xf0\x11\x22\x33\x44\x55" },
        .{ .code = FourCC.WBMP, .crc = 0x80618b27, .data = "\x00\x00\x10\x08\xaa\xf0\x55\xf0\xaa\xf0\x55\xf0\xaa\x0f\x55\x0f\xaa\x0f\x55\x0f" },
        .{ .code = FourCC.WEBP, .crc = 0x660f4b2e, .data = "\x52\x49\x46\x46\x38\x00\x00\x00\x57\x45\x42\x50\x56\x50\x38\x4c\x2b\x00\x00\x00" ++
            "\x2f\x24\x00\x07\x10\xb9\x0a\x44\xf4\x3f\x76\x11\xd1\xff\x30\x08\x09\x08\xd5\xff" ++
            "\xd7\xb2\x34\x07\x0a\xd2\x36\x60\x61\xbb\x43\x90\x6d\x1b\xda\x76\xd6\x27\x38\xbf" ++
            "\x44\x67\x05\x00" },
    };
    const allocator = std.testing.allocator;
    for (cases) |case| {
        const image = try aux.decodeImageWithOptions(allocator, case.data, .{ .fourcc = case.code, .pixel_format = PixelFormat.RGBA_NONPREMUL });
        defer image.deinit(allocator);
        var hash = crc32.IeeeHasher.init();
        try std.testing.expectEqual(case.crc, hash.updateU32(image.pixels));
    }

    // The VP8 bitstream is also the payload of a lossy WebP container.
    const webp_data = "\x52\x49\x46\x46\xde\x00\x00\x00\x57\x45\x42\x50\x56\x50\x38\x20\xd2\x00\x00\x00" ++
        "\x10\x07\x00\x9d\x01\x2a\x25\x00\x1d\x00\x3e\x6d\x2e\x93\x46\xa4\x22\xa1\xa1\x25" ++
        "\x6e\x60\x80\x0d\x89\x6c\x00\x9d\x33\x04\xb6\xc7\xaa\xf1\x4f\xf0\xcf\x04\xaa\x01" ++
        "\x4a\xe9\x91\xc6\x99\x4a\xed\x4e\x77\x2f\xe9\xee\xe3\x72\xbc\xb8\x3d\x34\x22\x4c" ++
        "\xc1\x39\x07\x1f\x00\x00\xfe\xfe\xe9\xa2\xc3\x68\x50\x52\x06\x48\x2d\x5c\xaa\x0b" ++
        "\x4c\xe8\x1e\xeb\xf7\x60\xaa\xa3\x53\xd2\x23\x87\x25\x96\xbc\xff\x73\xdd\xc5\x35" ++
        "\x8a\x76\x69\x31\x68\x10\x9f\xbe\xfe\x45\x3a\x7a\xfa\x82\xb5\xa9\x12\x14\x51\xf8" ++
        "\x6f\x59\xee\x8a\xb0\x15\x62\x0f\x4d\xb2\x1c\xcf\x8a\x4d\x7d\x7f\x1a\xa8\x63\x7e" ++
        "\xb1\xfa\x95\x18\xfd\x49\x4a\x2d\x15\xb4\x55\x9e\x12\xc8\xfa\xff\xcf\xbf\xbf\x61" ++
        "\x54\xa1\xfe\xfd\x83\xe8\xff\x59\x1d\x2e\xf6\xf6\x7f\x6f\x96\x04\xe9\xc5\x2c\x1f" ++
        "\x1e\x2f\xdd\x59\x4c\xd1\xc6\xfc\x84\xea\xbb\x89\xd8\xf4\xf3\x61\xe6\x5b\x6e\xd6" ++
        "\xdf\x10\x69\xf8\xf5\x26\xc0\xc0\x70\x00";
    const image = try aux.decodeImage(allocator, webp_data, PixelFormat.RGBA_NONPREMUL);
    defer image.deinit(allocator);
    var hash = crc32.IeeeHasher.init();
    try std.testing.expectEqual(@as(u32, 0xf07f80a3), hash.updateU32(image.pixels));
}

test "BMP redirect, PNG metadata, dimensions and allocation limits" {
    const data = "\x42\x4d\x96\x00\x00\x00\x00\x00\x00\x00\x36\x00\x00\x00\x28\x00\x00\x00\x03\x00" ++
        "\x00\x00\x02\x00\x00\x00\x01\x00\x00\x00\x05\x00\x00\x00\x60\x00\x00\x00\xc4\x0e" ++
        "\x00\x00\xc4\x0e\x00\x00\x00\x00\x00\x00\x00\x00\x00\x00\x89\x50\x4e\x47\x0d\x0a" ++
        "\x1a\x0a\x00\x00\x00\x0d\x49\x48\x44\x52\x00\x00\x00\x03\x00\x00\x00\x02\x08\x02" ++
        "\x00\x00\x00\x12\x16\xf1\x4d\x00\x00\x00\x04\x67\x41\x4d\x41\x00\x00\xb1\x8f\x0b" ++
        "\xfc\x61\x05\x00\x00\x00\x17\x49\x44\x41\x54\x78\x9c\x63\x64\x60\x30\x12\xd5\x62" ++
        "\x10\xd5\x62\x60\xb1\xaf\x63\x80\xb0\x00\x12\x7b\x01\xf1\xd6\x49\xd0\x15\x00\x00" ++
        "\x00\x00\x49\x45\x4e\x44\xae\x42\x60\x82";
    const Handler = struct {
        fn handle(ctx: *anyopaque, info: MoreInformation, bytes: []const u8) aux.DecodeError!void {
            if (info.metadataFourcc() != FourCC.GAMA or bytes.len != 0) return error.InvalidImage;
            const gamma: *u32 = @ptrCast(@alignCast(ctx));
            gamma.* = info.metadataParsedGama();
        }
    };
    const allocator = std.testing.allocator;
    const info = try aux.decodeImageInfo(allocator, data);
    try std.testing.expectEqual(FourCC.PNG, info.fourcc);
    try std.testing.expectEqual(3, info.width);
    try std.testing.expectEqual(2, info.height);
    var gamma: u32 = 0;
    const image = try aux.decodeImageWithOptions(allocator, data, .{
        .metadata = .{ .context = &gamma, .fourccs = &.{FourCC.GAMA}, .handle = Handler.handle },
    });
    defer image.deinit(allocator);
    try std.testing.expectEqual(45455, gamma);
    try std.testing.expectError(error.MaxSizeExceeded, aux.decodeImageWithOptions(allocator, data, .{ .max_dimension = 2 }));
    try std.testing.expectError(error.MaxSizeExceeded, aux.decodeImageWithOptions(allocator, data, .{ .max_pixel_bytes = 23 }));
    try std.testing.expectError(error.InvalidImage, aux.decodeImageInfo(allocator, data[0..54]));
}

test "one-shot decompression grows the dictionary and keeps absolute output positions" {
    const Case = struct { format: aux.CompressionFormat, data: []const u8 };
    const cases = [_]Case{
        .{ .format = .deflate, .data = "\xed\xc2\x41\x11\x00\x00\x0c\x02\xa0\xac\x6a\xff\x0e\xab\xb1\x07\x1c\xe9\xa2\xaa" ++
            "\xaa\xaa\xaa\xaa\xaa\xaa\xaa\xaa\xaa\xaa\xaa\xaa\xaa\xaa\xaa\xaa\xaa\xaa\xaa\xaa" ++
            "\xaa\xaa\xaa\xaa\xaa\xaa\xaa\xaa\xaa\xaa\xaa\xaa\xaa\xfe\x78" },
        .{ .format = .zlib, .data = "\x78\x9c\xed\xc2\x41\x11\x00\x00\x0c\x02\xa0\xac\x6a\xff\x0e\xab\xb1\x07\x1c\xe9" ++
            "\xa2\xaa\xaa\xaa\xaa\xaa\xaa\xaa\xaa\xaa\xaa\xaa\xaa\xaa\xaa\xaa\xaa\xaa\xaa\xaa" ++
            "\xaa\xaa\xaa\xaa\xaa\xaa\xaa\xaa\xaa\xaa\xaa\xaa\xaa\xaa\xaa\xfe\x78\x15\x15\xd8" ++
            "\x5c" },
        .{ .format = .gzip, .data = "\x1f\x8b\x08\x00\x00\x00\x00\x00\x00\xff\xed\xc2\x41\x11\x00\x00\x0c\x02\xa0\xac" ++
            "\x6a\xff\x0e\xab\xb1\x07\x1c\xe9\xa2\xaa\xaa\xaa\xaa\xaa\xaa\xaa\xaa\xaa\xaa\xaa" ++
            "\xaa\xaa\xaa\xaa\xaa\xaa\xaa\xaa\xaa\xaa\xaa\xaa\xaa\xaa\xaa\xaa\xaa\xaa\xaa\xaa" ++
            "\xaa\xaa\xaa\xfe\x78\x71\x6c\x74\xea\xa0\x8c\x00\x00" },
        .{ .format = .bzip2, .data = "\x42\x5a\x68\x39\x31\x41\x59\x26\x53\x59\x4a\x25\xd4\x5c\x00\x17\x6f\x81\x00\x38" ++
            "\x00\x20\x00\x20\xa5\x34\x19\x8c\x0a\x95\x38\x15\x2a\x60\x54\xa9\xe2\xee\x48\xa7" ++
            "\x0a\x12\x09\x44\xba\x8b\x80" },
        .{ .format = .lzma, .data = "\x5d\x00\x00\x04\x00\xff\xff\xff\xff\xff\xff\xff\xff\x00\x30\x98\x88\xad\x4b\x37" ++
            "\x12\xa3\x31\x85\xdd\xfa\x53\x04\xed\xeb\xdf\x42\xb8\x12\xf3\x1f\xea\x98\xae\x81" ++
            "\x01\x16\xef\x64\xc4\xd6\x00\xc6\x4d\xe9\xe4\x5d\x4c\x2a\xc0\xe8\x4c\x3b\x1f\x52" ++
            "\x9d\x4e\x09\x2f\xc9\x54\x7b\xca\xef\x91\x16\x4b\x63\x40\xd4\xe9\x36\xec\xac\xb5" ++
            "\x55\xb7\x96\xb2\x01\xff\xff\xd0\x1f\x00\x00" },
        .{ .format = .lzip, .data = "\x4c\x5a\x49\x50\x01\x0c\x00\x30\x98\x88\xad\x4b\x37\x12\xa3\x31\x85\xdd\xfa\x53" ++
            "\x04\xed\xeb\xdf\x42\xb8\x12\xf3\x1f\xea\x98\xae\x81\x01\x16\xef\x64\xc4\xd6\x00" ++
            "\xc6\x4d\xe9\xe4\x5d\x4c\x2a\xc0\xe8\x4c\x3b\x1f\x52\x9d\x4e\x09\x2f\xc9\x54\x7b" ++
            "\xca\xef\x91\x16\x4b\x63\x40\xd4\xe9\x36\xec\xac\xb5\x55\xb7\x96\xb2\x01\xff\xff" ++
            "\xd0\x1f\x00\x00\x71\x6c\x74\xea\xa0\x8c\x00\x00\x00\x00\x00\x00\x68\x00\x00\x00" ++
            "\x00\x00\x00\x00" },
        .{ .format = .xz, .data = "\xfd\x37\x7a\x58\x5a\x00\x00\x04\xe6\xd6\xb4\x46\x02\x00\x21\x01\x0c\x00\x00\x00" ++
            "\x8f\x98\x41\x9c\xe0\x8c\x9f\x00\x47\x5d\x00\x30\x98\x88\xad\x4b\x37\x12\xa3\x31" ++
            "\x85\xdd\xfa\x53\x04\xed\xeb\xdf\x42\xb8\x12\xf3\x1f\xea\x98\xae\x81\x01\x16\xef" ++
            "\x64\xc4\xd6\x00\xc6\x4d\xe9\xe4\x5d\x4c\x2a\xc0\xe8\x4c\x3b\x1f\x52\x9d\x4e\x09" ++
            "\x2f\xc9\x54\x7b\xca\xef\x91\x16\x4b\x63\x40\xd4\xe9\x36\xec\xac\xb5\x55\xb4\xae" ++
            "\x47\x00\x00\x00\x77\x44\x7b\x9e\x8f\xd2\x6c\x3f\x00\x01\x63\xa0\x99\x02\x00\x00" ++
            "\xff\x4c\xde\xfe\xb1\xc4\x67\xfb\x02\x00\x00\x00\x00\x04\x59\x5a" },
    };
    for (cases) |case| {
        const bytes = try aux.decompress(std.testing.allocator, case.format, case.data);
        defer std.testing.allocator.free(bytes);
        try std.testing.expectEqual(36000, bytes.len);
        for (bytes, 0..) |b, i| try std.testing.expectEqual("abc"[i % 3], b);
    }
    try std.testing.expectError(error.DecompressFailed, aux.decompress(std.testing.allocator, .zlib, cases[1].data[0..10]));
}

test "LZW suspends on a short destination and resumes with its dictionary intact" {
    const data = "\x00\x91\x14\x61\xc2\xe4\x09\x88\x2b\x55\x8c\x18\x99\x02\x42\x4b\x92\x23\x20\x98" ++
        "\x68\xb9\x02\x82\x48\x91\x21\x4f\x88\x14\x91\x12\x22\x20";
    var decoder = lzw.Decoder.init();
    try std.testing.expect(decoder.setQuirk(lzw.QUIRK_LITERAL_WIDTH_PLUS_ONE, 9).isOk());
    var src = IoBuffer.fromConstSlice(data);
    var output: [64]u8 = undefined;
    var dst = IoBuffer.fromSlice(output[0..3]);
    try std.testing.expect(decoder.transformIo(&dst, &src, &.{}).eql(Status.suspension_short_write));
    dst.data = &output;
    try std.testing.expect(decoder.transformIo(&dst, &src, &.{}).isOk());
    try std.testing.expectEqualStrings("HELLO WUFFS ZIG LZW DECODER!", dst.readerSlice());
}

test "hash vectors and incremental hashing through interfaces" {
    var adler = adler32.Hasher.init();
    const h = adler.hasherU32();
    h.update("Wiki");
    try std.testing.expectEqual(0x11e60398, h.updateU32("pedia"));
    var crc = crc32.IeeeHasher.init();
    try std.testing.expectEqual(0xcbf43926, crc.updateU32("123456789"));
    var ecma = crc64.EcmaHasher.init();
    try std.testing.expectEqual(0x995dc9bbdf1939fa, ecma.hasherU64().updateU64("123456789"));
    var x32 = xxhash32.Hasher.init();
    try std.testing.expectEqual(0x02cc5d05, x32.updateU32(""));
    var x64 = xxhash64.Hasher.init();
    try std.testing.expectEqual(0xef46db3751d8e999, x64.updateU64(""));
    var sha = sha256.Hasher.init();
    const digest = sha.updateBitvec256("abc");
    try std.testing.expectEqualSlices(u64, &.{
        0xb410ff61f20015ad, 0xb00361a396177a9c, 0x414140de5dae2223, 0xba7816bf8f01cfea,
    }, &digest.elements_u64);
}

test "numeric conversion, Base16, Base64 and UTF-8" {
    const pi = strconv.parseNumberF64("3.141592653589793", 0);
    try std.testing.expect(pi.isOk());
    try std.testing.expectEqual(@as(f64, std.math.pi), pi.value);
    try std.testing.expectEqual(1, ieee754.fromF64ToU64(strconv.parseNumberF64("5e-324", 0).value));
    try std.testing.expect(!strconv.parseNumberU64("18446744073709551616", 0).isOk());
    try std.testing.expectEqual(std.math.minInt(i64), strconv.parseNumberI64("-9223372036854775808", 0).value);
    var buf: [16]u8 = undefined;
    const hex = base16.decode2(&buf, "00aBfF", true, 0);
    try std.testing.expect(hex.status.isOk());
    try std.testing.expectEqualSlices(u8, "\x00\xab\xff", buf[0..hex.num_dst]);
    const encoded = base64.encode(&buf, "Zig", true, 0);
    try std.testing.expect(encoded.status.isOk());
    try std.testing.expectEqualStrings("Wmln", buf[0..encoded.num_dst]);
    const decoded = base64.decode(&buf, "Wmln", true, 0);
    try std.testing.expect(decoded.status.isOk());
    try std.testing.expectEqualStrings("Zig", buf[0..decoded.num_dst]);
    try std.testing.expectEqual(5, utf8.longestValidPrefix("a🐝\xff", 6));
    try std.testing.expect(Status.suspension_short_read.isSuspension());
    try std.testing.expect(png.error_truncated_input.isTruncatedInputError());
}

test "partial input, decoder errors and reset" {
    var decoder = json.Decoder.init();
    var tokens: [16]Token = undefined;
    var dst = sliceTokenWriter(&tokens);
    var src = sliceU8Reader("[", false);
    const reader = decoder.tokenDecoder();
    try std.testing.expect(reader.decodeTokens(&dst, &src, &.{}).eql(Status.suspension_short_read));
    src = IoBuffer.fromConstSlice("?");
    src.meta.pos = 1;
    try std.testing.expect(reader.decodeTokens(&dst, &src, &.{}).isError());
    try std.testing.expect(reader.decodeTokens(&dst, &src, &.{}).eql(Status.error_disabled_by_previous_error));
    decoder.reset();
    src = IoBuffer.fromConstSlice("false");
    try std.testing.expect(reader.decodeTokens(&dst, &src, &.{}).isOk());
}

test "dynamic IO buffer respects small limits and preserves unread data" {
    var dyn = aux.DynIoBuffer.init(8);
    const allocator = std.testing.allocator;
    defer dyn.deinit(allocator);
    try dyn.grow(allocator, 4);
    try std.testing.expect(dyn.buf.data.len <= 8);
    @memcpy(dyn.buf.data[0..4], "test");
    dyn.buf.meta = .{ .wi = 4, .ri = 2 };
    try std.testing.expectEqual(1, dyn.buf.compactRetaining(1));
    try std.testing.expectEqualStrings("st", dyn.buf.readerSlice());
    try std.testing.expectEqual(2, dyn.buf.readerPosition());
    try std.testing.expectError(error.MaxSizeExceeded, dyn.grow(allocator, 9));
}

test "XZ branch filter carries partial instructions across output windows" {
    const input = "\xfd\x37\x7a\x58\x5a\x00\x00\x04\xe6\xd6\xb4\x46\x02\x01\x04\x00\x21\x01\x00\x00" ++
        "\xda\x33\xad\x03\xe0\x01\xf3\x00\x50\x5d\x00\x74\x01\x7c\x3e\x36\x4f\x07\xa0\x76" ++
        "\x58\x56\x74\xab\xb0\x68\x29\x4c\x27\x72\xd0\xc0\xde\x02\x68\xdf\x78\x6f\xfa\xf5" ++
        "\x50\x73\xb6\x2e\xff\xb1\x02\x29\xf1\xb9\x3b\x85\x80\x4e\x4c\x68\x61\xd1\x1c\xec" ++
        "\x77\x38\x01\x32\xb3\xa6\x60\x63\x36\xbc\x18\xc1\x73\x02\x3a\xbb\x14\xa7\x11\x7a" ++
        "\xf5\x87\xa6\xf3\x13\xaf\x11\x77\x9d\xd5\x40\x00\x9a\x60\x0e\x56\x3e\x65\x7d\xf3" ++
        "\x00\x01\x6c\xf4\x03\x00\x00\x00\x8f\x42\x62\x13\xb1\xc4\x67\xfb\x02\x00\x00\x00" ++
        "\x00\x04\x59\x5a";
    const pattern = "\xe8\x01\x02\x03\x00abcdefghijklmno\xeb\x08\x12\x23\x00";
    const allocator = std.testing.allocator;
    const decoder = try xz.Decoder.alloc(allocator);
    defer decoder.destroy(allocator);
    var src = IoBuffer.fromConstSlice(input);
    var scratch: [4096 + 273]u8 = undefined;
    var chunk: [310]u8 = undefined;
    var written: usize = 0;
    while (true) {
        var dst = IoBuffer.fromSlice(&chunk);
        dst.meta.pos = written;
        const status = decoder.transformIo(&dst, &src, &scratch);
        for (dst.readerSlice()) |b| {
            try std.testing.expectEqual(pattern[written % pattern.len], b);
            written += 1;
        }
        if (status.isOk()) break;
        try std.testing.expect(status.eql(Status.suspension_short_write) and dst.meta.wi != 0);
    }
    try std.testing.expectEqual(pattern.len * 20, written);
}

test "checked ranges distinguish out-of-bounds from clamped prefixes" {
    try std.testing.expectEqualStrings("", subsliceJ("abc", 4));
    try std.testing.expectEqualStrings("abc", slicePrefix("abc", 4));
    try std.testing.expectEqualStrings("bc", sliceSuffix("abc", 2));
    try std.testing.expectEqualStrings("", subsliceI("abc", std.math.maxInt(u64)));
    try std.testing.expectEqualStrings("", subsliceIJ("abc", 2, 1));
    var bytes = [_]u8{ 1, 2, 3 };
    subsliceIJ(&bytes, 1, 2)[0] = 7;
    try std.testing.expectEqual(7, bytes[1]);
}

test "integer rendering handles limits, placement and short destinations" {
    var buf: [21]u8 = @splat('.');
    const opts = strconv.RENDER_NUMBER_XXX__ALIGN_RIGHT | strconv.RENDER_NUMBER_XXX__LEADING_PLUS_SIGN;
    try std.testing.expectEqual(0, strconv.renderNumberI64(buf[0..2], -123, opts));
    try std.testing.expectEqualStrings("..", buf[0..2]);
    try std.testing.expectEqual(20, strconv.renderNumberI64(&buf, std.math.minInt(i64), opts));
    try std.testing.expectEqualStrings(".-9223372036854775808", &buf);
    try std.testing.expectEqual(21, strconv.renderNumberU64(&buf, std.math.maxInt(u64), opts));
    try std.testing.expectEqualStrings("+18446744073709551615", &buf);
}
