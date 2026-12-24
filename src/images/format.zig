//! Encoded file type. Pixel layouts are specified separately by Image.Format.
const base = @import("base.zig");
const code = base.FourCC;

pub const Format = enum(u32) {
    unknown = 0,
    bmp = code.BMP,
    etc2 = code.ETC2,
    gif = code.GIF,
    handsum = code.HNSM,
    jpeg = code.JPEG,
    netpbm = code.NPBM,
    nie = code.NIE,
    png = code.PNG,
    qoi = code.QOI,
    tga = code.TGA,
    thumbhash = code.TH,
    wbmp = code.WBMP,
    webp = code.WEBP,
    gzip = code.GZ,
    bzip2 = code.BZ2,
    lzma = code.LZMA,
    lzip = code.LZIP,
    xz = code.XZ,
    zlib = code.ZLIB,
    // Magic numbers may also identify files without a decoder.
    ico = code.ICO,
    tiff = code.TIFF,
    zstd = code.ZSTD,
    _,

    pub const Kind = enum { image, compression, other };

    pub fn kind(self: Format) Kind {
        return switch (self) {
            .bmp, .etc2, .gif, .handsum, .jpeg, .netpbm, .nie, .png, .qoi, .tga, .thumbhash, .wbmp, .webp => .image,
            .gzip, .bzip2, .lzma, .lzip, .xz, .zlib => .compression,
            else => .other,
        };
    }
};

/// A signature is a hint, not validation. Raw DEFLATE, JSON and CBOR do
/// not have reliable magic bytes. Use their respective APIs directly.
pub fn detect(bytes: []const u8) Format {
    const guess = base.magic.guessFourcc(bytes, true);
    if (guess > 0) return @fromBackingInt(@intCast(@as(u32, @intCast(guess))));
    // Wuffs recognizes the common 78 9c header. Also accept the other
    // legal zlib window sizes, compression levels and dictionary flags.
    if (bytes.len >= 2 and bytes[0] & 0x0f == 8 and bytes[0] <= 0x78 and base.peekU16BE(bytes.ptr) % 31 == 0)
        return .zlib;
    return .unknown;
}
