// Copyright 2017 The Wuffs Authors. SPDX-License-Identifier: Apache-2.0 OR MIT

const std = @import("std");
const bzip2 = @import("codecs/bzip2.zig");
const deflate = @import("codecs/deflate.zig");
const gzip = @import("codecs/gzip.zig");
const lzip = @import("codecs/lzip.zig");
const lzma = @import("codecs/lzma.zig");
const xz = @import("codecs/xz.zig");
const zlib = @import("codecs/zlib.zig");
const base = @import("base.zig");
const Status = base.Status;
const sliceU8Reader = base.sliceU8Reader;
const sliceU8Writer = base.sliceU8Writer;
const common = @import("common.zig");
const DecodeError = common.DecodeError;

pub const Options = struct {
    max_output_bytes: usize = std.math.maxInt(usize),
    max_work_bytes: usize = std.math.maxInt(usize),
};

pub const CompressionFormat = enum {
    auto,
    deflate,
    zlib,
    gzip,
    bzip2,
    lzma,
    lzip,
    xz,
};

fn run(comptime Dec: type, allocator: std.mem.Allocator, data: []const u8, options: Options) DecodeError![]u8 {
    const dec = try Dec.alloc(allocator);
    defer dec.destroy(allocator);
    var src = sliceU8Reader(data, true);
    var out: std.ArrayList(u8) = .empty;
    errdefer out.deinit(allocator);

    var chunk: [32768]u8 = undefined;
    var workbuf: []u8 = &.{};
    defer if (workbuf.len > 0) allocator.free(workbuf);

    while (true) {
        var dst = sliceU8Writer(&chunk);
        dst.meta.pos = out.items.len;
        const needed: usize = std.math.cast(usize, dec.workbufLen().max_incl) orelse return error.MaxSizeExceeded;
        if (needed > options.max_work_bytes) return error.MaxSizeExceeded;
        if (needed > workbuf.len) workbuf = try allocator.realloc(workbuf, needed);
        const st = dec.transformIo(&dst, &src, workbuf);
        if (dst.meta.wi > 0) {
            if (dst.meta.wi > options.max_output_bytes - out.items.len) return error.MaxSizeExceeded;
            try out.appendSlice(allocator, chunk[0..dst.meta.wi]);
        }
        if (st.isOk()) break;
        if (st.eql(Status.suspension_short_write) and dst.meta.wi > 0) continue;
        if (st.eql(Status.suspension_short_workbuf) and dec.workbufLen().max_incl > workbuf.len) continue;
        return error.DecompressFailed;
    }
    return out.toOwnedSlice(allocator);
}

/// Returns caller-owned bytes. Use .auto for self-identifying streams or
/// choose a format explicitly for raw DEFLATE and ambiguous headers.
pub fn decompress(allocator: std.mem.Allocator, data: []const u8, format: CompressionFormat) DecodeError![]u8 {
    return decompressWithOptions(allocator, data, format, .{});
}

pub fn decompressWithOptions(allocator: std.mem.Allocator, data: []const u8, format: CompressionFormat, options: Options) DecodeError![]u8 {
    const selected: CompressionFormat = if (format != .auto) format else switch (@import("format.zig").detect(data)) {
        .gzip => .gzip,
        .zlib => .zlib,
        .bzip2 => .bzip2,
        .lzma => .lzma,
        .lzip => .lzip,
        .xz => .xz,
        else => return error.UnsupportedFormat,
    };
    return switch (selected) {
        .auto => unreachable,
        .deflate => run(deflate.Decoder, allocator, data, options),
        .zlib => run(zlib.Decoder, allocator, data, options),
        .gzip => run(gzip.Decoder, allocator, data, options),
        .bzip2 => run(bzip2.Decoder, allocator, data, options),
        .lzma => run(lzma.Decoder, allocator, data, options),
        .lzip => run(lzip.Decoder, allocator, data, options),
        .xz => run(xz.Decoder, allocator, data, options),
    };
}
