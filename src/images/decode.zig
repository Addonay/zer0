// Copyright 2017 The Wuffs Authors. SPDX-License-Identifier: Apache-2.0 OR MIT

const Input = @import("input.zig");
const std = @import("std");
const bmp = @import("codecs/bmp.zig");
const etc2 = @import("codecs/etc2.zig");
const gif = @import("codecs/gif.zig");
const handsum = @import("codecs/handsum.zig");
const jpeg = @import("codecs/jpeg.zig");
const netpbm = @import("codecs/netpbm.zig");
const nie = @import("codecs/nie.zig");
const png = @import("codecs/png.zig");
const qoi = @import("codecs/qoi.zig");
const targa = @import("codecs/targa.zig");
const thumbhash = @import("codecs/thumbhash.zig");
const wbmp = @import("codecs/wbmp.zig");
const webp = @import("codecs/webp.zig");
const base = @import("base.zig");
const ColorU32ArgbPremul = base.ColorU32ArgbPremul;
const FourCC = base.FourCC;
const FrameConfig = base.FrameConfig;
const ImageConfig = base.ImageConfig;
const ImageDecoder = base.ImageDecoder;
const IoBuffer = base.IoBuffer;
const MoreInformation = base.MoreInformation;
const PIXEL_BLEND__SRC = base.PIXEL_BLEND__SRC;
const PixelBlend = base.PixelBlend;
const PixelBuffer = base.PixelBuffer;
const PixelFormat = base.PixelFormat;
const PixelSubsampling = base.PixelSubsampling;
const Status = base.Status;
const color = base.color;
const magic = base.magic;
const common = @import("common.zig");
const DecodeError = common.DecodeError;
const DynIoBuffer = common.DynIoBuffer;
const QuirkSetting = common.QuirkSetting;

pub const ImageInfo = struct {
    fourcc: u32,
    width: u32,
    height: u32,
    pixel_format: PixelFormat,
    first_frame_is_opaque: bool,
};

pub const DecodedImage = struct {
    fourcc: u32,
    width: u32,
    height: u32,
    pixel_format: PixelFormat,
    pixels: []u8,
    warning: ?Status = null,

    pub fn deinit(self: DecodedImage, allocator: std.mem.Allocator) void {
        if (self.pixels.len > 0) {
            allocator.free(self.pixels);
        }
    }
};

pub const ImageOptions = struct {
    /// Override format detection for inputs without a reliable signature.
    fourcc: ?u32 = null,
    pixel_format: u32 = PixelFormat.BGRA_PREMUL,
    blend: PixelBlend = PIXEL_BLEND__SRC,
    background: ?ColorU32ArgbPremul = null,
    max_dimension: u32 = 1_048_575,
    max_pixel_bytes: usize = std.math.maxInt(usize),
    max_metadata_bytes: usize = 16_777_215,
    quirks: []const QuirkSetting = &.{},
    metadata: ?MetadataHandler = null,
    allow_partial: bool = false,
    max_work_bytes: usize = std.math.maxInt(usize),
};

pub const MetadataHandler = struct {
    fourccs: []const u32,
    context: *anyopaque,
    /// The raw data is only valid during this call. Parsed metadata
    /// (e.g. gamma) lives in MoreInformation instead.
    handle: *const fn (*anyopaque, MoreInformation, []const u8) DecodeError!void,
};

fn readMetadata(allocator: std.mem.Allocator, dec: ImageDecoder, input: *Input, options: ImageOptions) DecodeError!void {
    const src = &input.buf;
    const handler = options.metadata orelse return error.InvalidImage;
    var raw = DynIoBuffer.init(options.max_metadata_bytes);
    defer raw.deinit(allocator);
    while (true) {
        var info: MoreInformation = .{};
        const st = dec.tellMeMore(&raw.buf, &info, src);
        switch (info.flavor) {
            0, MoreInformation.FLAVOR__METADATA_RAW_TRANSFORM, MoreInformation.FLAVOR__METADATA_PARSED => {},
            MoreInformation.FLAVOR__METADATA_RAW_PASSTHROUGH => {
                const range = info.metadataRawPassthroughRange();
                if (!range.isEmpty()) {
                    try input.advance(range.min_incl);
                    const len = range.max_excl - range.min_incl;
                    if (len > raw.max_incl - raw.buf.meta.wi) return error.MaxSizeExceeded;
                    try raw.grow(allocator, raw.buf.meta.wi + @as(usize, @intCast(len)));
                    while (src.readerPosition() < range.max_excl) {
                        if (src.readerLength() == 0) {
                            try input.refill();
                            continue;
                        }
                        const n = @min(src.readerLength(), range.max_excl - src.readerPosition());
                        @memcpy(raw.buf.writerSlice()[0..n], src.readerSlice()[0..n]);
                        raw.buf.meta.wi += n;
                        src.meta.ri += n;
                    }
                }
            },
            else => return error.InvalidImage,
        }
        if (st.isOk()) return handler.handle(handler.context, info, raw.buf.readerSlice());
        if (st.eql(Status.suspension_short_read)) {
            try input.refill();
        } else if (st.eql(Status.suspension_short_write)) {
            if (raw.buf.data.len == raw.max_incl) return error.MaxSizeExceeded;
            try raw.grow(allocator, raw.buf.data.len + 1);
        } else if (!st.eql(Status.suspension_even_more_information)) return error.InvalidImage;
    }
}

/// Decode the first frame. The caller owns the pixels and must call
/// result.deinit(allocator) when done.
pub fn decodeImage(allocator: std.mem.Allocator, data: []const u8, pixel_format: u32) DecodeError!DecodedImage {
    return decodeImageWithOptions(allocator, data, .{ .pixel_format = pixel_format });
}

pub fn decodeImageWithOptions(allocator: std.mem.Allocator, data: []const u8, options: ImageOptions) DecodeError!DecodedImage {
    var input = Input.memory(data);
    return readImage(DecodedImage, allocator, &input, options, null) catch |err| switch (err) {
        error.TruncatedInput => error.InvalidImage,
        else => err,
    };
}

/// Read the image header without allocating a pixel buffer.
pub fn decodeImageInfo(allocator: std.mem.Allocator, data: []const u8) DecodeError!ImageInfo {
    var input = Input.memory(data);
    return readImage(ImageInfo, allocator, &input, .{}, null) catch |err| switch (err) {
        error.TruncatedInput => error.InvalidImage,
        else => err,
    };
}

/// Owns a concrete codec while exposing its shared decoding interface.
pub const Session = struct {
    decoder: ImageDecoder,
    release: *const fn (*anyopaque, std.mem.Allocator) void,
    config: ImageConfig = .{},
    fourcc: u32,

    pub fn deinit(self: *Session, allocator: std.mem.Allocator) void {
        self.release(self.decoder.ptr, allocator);
        self.* = undefined;
    }
};

fn create(allocator: std.mem.Allocator, fourcc: u32) DecodeError!Session {
    return switch (fourcc) {
        inline FourCC.BMP, FourCC.ETC2, FourCC.GIF, FourCC.HNSM, FourCC.JPEG, FourCC.NPBM, FourCC.NIE, FourCC.PNG, FourCC.QOI, FourCC.TGA, FourCC.TH, FourCC.WBMP, FourCC.WEBP => |code| {
            const Decoder = switch (code) {
                FourCC.BMP => bmp.Decoder,
                FourCC.ETC2 => etc2.Decoder,
                FourCC.GIF => gif.Decoder,
                FourCC.HNSM => handsum.Decoder,
                FourCC.JPEG => jpeg.Decoder,
                FourCC.NPBM => netpbm.Decoder,
                FourCC.NIE => nie.Decoder,
                FourCC.PNG => png.Decoder,
                FourCC.QOI => qoi.Decoder,
                FourCC.TGA => targa.Decoder,
                FourCC.TH => thumbhash.Decoder,
                FourCC.WBMP => wbmp.Decoder,
                FourCC.WEBP => webp.Decoder,
                else => unreachable,
            };
            const decoder = try Decoder.alloc(allocator);
            return .{
                .fourcc = code,
                .decoder = decoder.imageDecoder(),
                .release = struct {
                    fn release(ptr: *anyopaque, alloc: std.mem.Allocator) void {
                        const concrete: *Decoder = @ptrCast(@alignCast(ptr));
                        concrete.destroy(alloc);
                    }
                }.release,
            };
        },
        else => error.UnsupportedFormat,
    };
}

pub fn open(allocator: std.mem.Allocator, input: *Input, options: ImageOptions) DecodeError!Session {
    const fourcc: u32 = options.fourcc orelse blk: {
        while (true) {
            const guess = magic.guessFourcc(input.buf.readerSlice(), input.buf.meta.closed);
            if (guess > 0) break :blk @intCast(guess);
            if (guess == 0 or input.buf.meta.closed) return error.UnsupportedFormat;
            try input.refill();
        }
    };
    var session = try create(allocator, fourcc);
    errdefer session.deinit(allocator);
    var did_redirect = false;
    while (true) {
        const dec = session.decoder;
        const src = &input.buf;
        for (options.quirks) |q| _ = dec.setQuirkU64(q.key, q.value);
        if (options.metadata) |handler| {
            for (handler.fourccs) |code| dec.setReportMetadata(code, true);
        }
        while (true) {
            const st = dec.decodeImageConfig(&session.config, src);
            if (st.isOk()) {
                if (session.config.pixcfg.width() > options.max_dimension or session.config.pixcfg.height() > options.max_dimension)
                    return error.MaxSizeExceeded;
                return session;
            }
            if (st.eql(Status.note_i_o_redirect) and !did_redirect) {
                // A BMP can embed an entire JPEG or PNG. Preserve absolute
                // input positions, and follow at most one forward redirect.
                var info: MoreInformation = .{};
                var empty: IoBuffer = .{};
                if (!dec.tellMeMore(&empty, &info, src).isOk() or info.flavor != MoreInformation.FLAVOR__IO_REDIRECT)
                    return error.InvalidImage;
                const pos = info.ioRedirectRange().min_incl;
                if (pos == 0) return error.InvalidImage;
                try input.advance(pos);
                const embedded = try create(allocator, info.ioRedirectFourcc());
                session.deinit(allocator);
                session = embedded;
                did_redirect = true;
                break;
            }
            try resumeHeader(allocator, dec, input, options, st);
        }
    }
}

pub fn readImage(comptime Output: type, allocator: std.mem.Allocator, input: *Input, options: ImageOptions, destination: ?[]u8) DecodeError!Output {
    var session = try open(allocator, input, options);
    defer session.deinit(allocator);
    const dec = session.decoder;
    const fourcc = session.fourcc;
    const src = &input.buf;
    var ic = session.config;
    const w = ic.pixcfg.width();
    const h = ic.pixcfg.height();
    if (Output == ImageInfo) return .{
        .fourcc = fourcc,
        .width = w,
        .height = h,
        .pixel_format = ic.pixcfg.pixelFormat(),
        .first_frame_is_opaque = ic.firstFrameIsOpaque(),
    };

    ic.pixcfg.set(options.pixel_format, PixelSubsampling.NONE, w, h);
    const size = ic.pixcfg.pixbufLen();
    if (size == 0) return error.UnsupportedPixelFormat;
    if (size > options.max_pixel_bytes) return error.MaxSizeExceeded;
    const pixels = if (destination) |buffer| blk: {
        if (size > buffer.len) return error.BufferTooSmall;
        if (base.sliceOverlaps(buffer, src.data)) return error.OverlappingBuffers;
        break :blk buffer[0..@intCast(size)];
    } else try allocator.alloc(u8, @intCast(size));
    errdefer if (destination == null) allocator.free(pixels);
    @memset(pixels, 0);
    var pb: PixelBuffer = .{};
    if (!pb.setFromSlice(&ic.pixcfg, pixels).isOk()) return error.UnsupportedPixelFormat;
    if (options.background) |argb| {
        if (!color.colorU32ArgbPremulIsValid(argb) or !pb.setColorU32ArgbPremulFillRect(ic.pixcfg.bounds(), argb).isOk())
            return error.UnsupportedPixelFormat;
    }
    var frame: FrameConfig = .{};
    while (true) {
        const st = dec.decodeFrameConfig(&frame, src);
        if (st.isOk()) break;
        try resumeHeader(allocator, dec, input, options, st);
    }
    const needed = std.math.cast(usize, dec.workbufLen().max_incl) orelse return error.MaxSizeExceeded;
    if (needed > options.max_work_bytes) return error.MaxSizeExceeded;
    const workbuf = try allocator.alloc(u8, needed);
    defer allocator.free(workbuf);
    const blend = if (frame.overwriteInsteadOfBlend()) PIXEL_BLEND__SRC else options.blend;
    var warning: ?Status = null;
    while (true) {
        const status = dec.decodeFrame(&pb, src, blend, workbuf, null);
        if (status.isOk()) break;
        if (status.eql(Status.suspension_short_read) and !src.meta.closed) {
            try input.refill();
            continue;
        }
        if (!options.allow_partial) return decodeFailure(status);
        warning = status;
        break;
    }
    if (options.metadata != null and warning == null) {
        while (true) {
            const st = dec.decodeFrameConfig(null, src);
            if (st.eql(Status.note_end_of_data)) break;
            if (st.isOk()) continue;
            try resumeHeader(allocator, dec, input, options, st);
        }
    }
    return .{ .fourcc = fourcc, .width = w, .height = h, .pixel_format = ic.pixcfg.pixelFormat(), .pixels = pixels, .warning = warning };
}

pub fn decodeFailure(status: Status) DecodeError {
    if (status.isTruncatedInputError() or status.eql(Status.suspension_short_read)) return error.TruncatedInput;
    if (status.eql(Status.error_unsupported_pixel_swizzler_option)) return error.UnsupportedPixelFormat;
    return error.InvalidImage;
}

fn resumeHeader(allocator: std.mem.Allocator, dec: ImageDecoder, input: *Input, options: ImageOptions, status: Status) DecodeError!void {
    if (status.eql(Status.suspension_short_read)) return input.refill();
    if (status.eql(Status.note_metadata_reported)) return readMetadata(allocator, dec, input, options);
    return decodeFailure(status);
}
