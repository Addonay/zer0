//! Owned first frame in a packed pixel layout. The input can be released
//! immediately after decoding. Call deinit once on the returned image.
const std = @import("std");
const base = @import("base.zig");
const engine = @import("decode.zig");
const Input = @import("input.zig");
const common = @import("common.zig");
const Image = @This();
const Allocator = std.mem.Allocator;
pub const Error = common.DecodeError;
pub const Source = @import("format.zig").Format;
pub const MetadataHandler = engine.MetadataHandler;
pub const Decoder = @import("Frames.zig");
/// Iterate composited frames. Input must stay alive until the decoder is closed.
pub const frames = Decoder.init;

width: u32,
height: u32,
stride: usize,
source: Source,
format: Format,
pixels: []u8,
/// Present only when allow_partial was requested and the frame failed.
warning: ?base.Status,
allocator: Allocator,

pub const Format = enum(u32) {
    rgba8 = base.PixelFormat.RGBA_NONPREMUL,
    bgra8 = base.PixelFormat.BGRA_NONPREMUL,
    rgba8_premultiplied = base.PixelFormat.RGBA_PREMUL,
    bgra8_premultiplied = base.PixelFormat.BGRA_PREMUL,
    rgb8 = base.PixelFormat.RGB,
    bgr8 = base.PixelFormat.BGR,
    gray8 = base.PixelFormat.Y,
    bgr565 = base.PixelFormat.BGR_565,

    pub fn bytesPerPixel(self: Format) usize {
        return switch (self) {
            .rgba8, .bgra8, .rgba8_premultiplied, .bgra8_premultiplied => 4,
            .rgb8, .bgr8 => 3,
            .bgr565 => 2,
            .gray8 => 1,
        };
    }
};

pub const Info = struct {
    source: Source,
    width: u32,
    height: u32,
    is_opaque: bool,

    /// Exact space required by decodeInto, including every row.
    pub fn byteLen(self: Info, format: Format) error{MaxSizeExceeded}!usize {
        const area = std.math.mul(usize, self.width, self.height) catch return error.MaxSizeExceeded;
        return std.math.mul(usize, area, format.bytesPerPixel()) catch error.MaxSizeExceeded;
    }
};

pub const Options = struct {
    format: Format = .rgba8,
    /// Force a decoder for input with an ambiguous file signature.
    source: ?Source = null,
    blend: enum { src, src_over } = .src,
    /// Premultiplied ARGB. Defaults to transparent black.
    background: ?u32 = null,
    max_dimension: u32 = 1_048_575,
    max_pixel_bytes: usize = std.math.maxInt(usize),
    max_work_bytes: usize = std.math.maxInt(usize),
    max_metadata_bytes: usize = 16_777_215,
    metadata: ?MetadataHandler = null,
    quirks: []const common.QuirkSetting = &.{},
    /// Keep the initialized canvas on a frame error and report it in warning.
    /// Invalid headers and allocation failures still return errors.
    allow_partial: bool = false,

    fn raw(self: Options) engine.ImageOptions {
        return .{
            .pixel_format = @backingInt(self.format),
            .fourcc = if (self.source) |f| @backingInt(f) else null,
            .blend = if (self.blend == .src_over) base.PIXEL_BLEND__SRC_OVER else base.PIXEL_BLEND__SRC,
            .background = self.background,
            .max_dimension = self.max_dimension,
            .max_pixel_bytes = self.max_pixel_bytes,
            .max_work_bytes = self.max_work_bytes,
            .max_metadata_bytes = self.max_metadata_bytes,
            .metadata = self.metadata,
            .quirks = self.quirks,
            .allow_partial = self.allow_partial,
        };
    }
};

/// A borrowed pixel buffer. Its owner is either an Image or the caller of decodeInto.
pub const View = struct {
    width: u32,
    height: u32,
    stride: usize,
    source: Source,
    format: Format,
    pixels: []u8,
    warning: ?base.Status,

    pub fn row(self: View, y: usize) []u8 {
        std.debug.assert(y < self.height);
        return self.pixels[y * self.stride ..][0..self.stride];
    }
};

pub fn deinit(self: *Image) void {
    self.allocator.free(self.pixels);
    self.* = undefined;
}

pub fn view(self: Image) View {
    return .{ .width = self.width, .height = self.height, .stride = self.stride, .source = self.source, .format = self.format, .pixels = self.pixels, .warning = self.warning };
}

pub fn row(self: Image, y: usize) []u8 {
    return self.view().row(y);
}

/// Inspect the header without allocating or decoding the image pixels.
pub fn info(allocator: Allocator, bytes: []const u8) Error!Info {
    var input = Input.memory(bytes);
    const meta = try engine.readImage(engine.ImageInfo, allocator, &input, .{}, null);
    return .{ .source = @fromBackingInt(@intCast(meta.fourcc)), .width = meta.width, .height = meta.height, .is_opaque = meta.first_frame_is_opaque };
}

pub fn decode(allocator: Allocator, bytes: []const u8, format: Format) Error!Image {
    return decodeWithOptions(allocator, bytes, .{ .format = format });
}

pub fn decodeWithOptions(allocator: Allocator, bytes: []const u8, options: Options) Error!Image {
    var input = Input.memory(bytes);
    return load(allocator, &input, options);
}

/// Read a single image with a bounded input window. The reader may read ahead,
/// so use a reader limited to one file when the underlying stream is framed.
pub fn read(allocator: Allocator, reader: *std.Io.Reader, format: Format) Error!Image {
    return readWithOptions(allocator, reader, .{ .format = format });
}

pub fn readWithOptions(allocator: Allocator, reader: *std.Io.Reader, options: Options) Error!Image {
    const window = try allocator.alloc(u8, 32 * 1024);
    defer allocator.free(window);
    var input = Input.stream(reader, window);
    return load(allocator, &input, options);
}

fn load(allocator: Allocator, input: *Input, options: Options) Error!Image {
    const image = try engine.readImage(engine.DecodedImage, allocator, input, options.raw(), null);
    return .{ .allocator = allocator, .pixels = image.pixels, .width = image.width, .height = image.height, .stride = image.width * options.format.bytesPerPixel(), .source = @fromBackingInt(@intCast(image.fourcc)), .format = options.format, .warning = image.warning };
}

/// Reuse an existing output allocation. The decoder and scratch storage still
/// use allocator. Output must not overlap bytes and can be modified on failure.
pub fn decodeInto(allocator: Allocator, bytes: []const u8, format: Format, output: []u8) Error!View {
    var input = Input.memory(bytes);
    const options: Options = .{ .format = format };
    const image = try engine.readImage(engine.DecodedImage, allocator, &input, options.raw(), output);
    return .{ .pixels = image.pixels, .width = image.width, .height = image.height, .stride = image.width * format.bytesPerPixel(), .source = @fromBackingInt(@intCast(image.fourcc)), .format = format, .warning = image.warning };
}
