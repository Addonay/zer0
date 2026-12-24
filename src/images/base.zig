// Copyright 2017 The Wuffs Authors. SPDX-License-Identifier: Apache-2.0 OR MIT

const std = @import("std");
const swizzle = @import("swizzle.zig");
const privCompositeNonpremulNonpremulU32Axxx = swizzle.privCompositeNonpremulNonpremulU32Axxx;
const privCompositeNonpremulNonpremulU64Axxx = swizzle.privCompositeNonpremulNonpremulU64Axxx;
const privCompositePremulNonpremulU32Axxx = swizzle.privCompositePremulNonpremulU32Axxx;
const privCompositePremulNonpremulU64Axxx = swizzle.privCompositePremulNonpremulU64Axxx;
const privPixelBufferSetColorU32FillRectXx = swizzle.privPixelBufferSetColorU32FillRectXx;
const privPixelBufferSetColorU32FillRectXxx = swizzle.privPixelBufferSetColorU32FillRectXxx;
const privPixelBufferSetColorU32FillRectXxxx = swizzle.privPixelBufferSetColorU32FillRectXxxx;
const privPixelBufferSetColorU32FillRectXxxxxxxx = swizzle.privPixelBufferSetColorU32FillRectXxxxxxxx;
const privPixelSwizzlerPrepareBgr = swizzle.privPixelSwizzlerPrepareBgr;
const privPixelSwizzlerPrepareBgr565 = swizzle.privPixelSwizzlerPrepareBgr565;
const privPixelSwizzlerPrepareBgraBinary = swizzle.privPixelSwizzlerPrepareBgraBinary;
const privPixelSwizzlerPrepareBgraNonpremul = swizzle.privPixelSwizzlerPrepareBgraNonpremul;
const privPixelSwizzlerPrepareBgraNonpremul4x16le = swizzle.privPixelSwizzlerPrepareBgraNonpremul4x16le;
const privPixelSwizzlerPrepareBgraPremul = swizzle.privPixelSwizzlerPrepareBgraPremul;
const privPixelSwizzlerPrepareBgraPremul4x16le = swizzle.privPixelSwizzlerPrepareBgraPremul4x16le;
const privPixelSwizzlerPrepareBgrx = swizzle.privPixelSwizzlerPrepareBgrx;
const privPixelSwizzlerPrepareIndexedBgraBinary = swizzle.privPixelSwizzlerPrepareIndexedBgraBinary;
const privPixelSwizzlerPrepareIndexedBgraNonpremul = swizzle.privPixelSwizzlerPrepareIndexedBgraNonpremul;
const privPixelSwizzlerPrepareRgb = swizzle.privPixelSwizzlerPrepareRgb;
const privPixelSwizzlerPrepareRgbaNonpremul = swizzle.privPixelSwizzlerPrepareRgbaNonpremul;
const privPixelSwizzlerPrepareRgbaPremul = swizzle.privPixelSwizzlerPrepareRgbaPremul;
const privPixelSwizzlerPrepareY = swizzle.privPixelSwizzlerPrepareY;
const privPixelSwizzlerPrepareY16be = swizzle.privPixelSwizzlerPrepareY16be;
const privPixelSwizzlerPrepareY16le = swizzle.privPixelSwizzlerPrepareY16le;
const privPixelSwizzlerPrepareYaNonpremul = swizzle.privPixelSwizzlerPrepareYaNonpremul;
const privSwizzleCmykConvert4General = swizzle.privSwizzleCmykConvert4General;
const privSwizzleHasTriangleUpsampler = swizzle.privSwizzleHasTriangleUpsampler;
const privSwizzleRgbConvert3General = swizzle.privSwizzleRgbConvert3General;
const privSwizzleTransparentBlackSrc = swizzle.privSwizzleTransparentBlackSrc;
const privSwizzleTransparentBlackSrcOver = swizzle.privSwizzleTransparentBlackSrcOver;
const privSwizzleYccBt601frConvert3Bgrx = swizzle.privSwizzleYccBt601frConvert3Bgrx;
const privSwizzleYccBt601frConvert3General = swizzle.privSwizzleYccBt601frConvert3General;
const privSwizzleYccBt601frConvert3Rgbx = swizzle.privSwizzleYccBt601frConvert3Rgbx;
const privSwizzleYccBt601srConvert3Bgrx = swizzle.privSwizzleYccBt601srConvert3Bgrx;
const privSwizzleYccBt601srConvert3General = swizzle.privSwizzleYccBt601srConvert3General;
const privSwizzleYccBt601srConvert3Rgbx = swizzle.privSwizzleYccBt601srConvert3Rgbx;
const privSwizzleYccGeneralBoxFilter = swizzle.privSwizzleYccGeneralBoxFilter;
const privSwizzleYccGeneralTriangleFilter = swizzle.privSwizzleYccGeneralTriangleFilter;
const privSwizzleYccUpsampleInvH1v2Triangle = swizzle.privSwizzleYccUpsampleInvH1v2Triangle;
const privSwizzleYccUpsampleInvH2v1Triangle = swizzle.privSwizzleYccUpsampleInvH2v1Triangle;
const privSwizzleYccUpsampleInvH2v2TriangleLibjpeg = swizzle.privSwizzleYccUpsampleInvH2v2TriangleLibjpeg;
const privSwizzleYccUpsampleInvH2v2TriangleLibwebp = swizzle.privSwizzleYccUpsampleInvH2v2TriangleLibwebp;
const privSwizzleYccaBt601srSrcConvert4BgraPremul = swizzle.privSwizzleYccaBt601srSrcConvert4BgraPremul;
const privSwizzleYccaBt601srSrcConvert4General = swizzle.privSwizzleYccaBt601srSrcConvert4General;
const privSwizzleYccaBt601srSrcOverConvert4BgraPremul = swizzle.privSwizzleYccaBt601srSrcOverConvert4BgraPremul;
const privSwizzleYccaBt601srSrcOverConvert4General = swizzle.privSwizzleYccaBt601srSrcOverConvert4General;
const privSwizzleYcckConvert4General = swizzle.privSwizzleYcckConvert4General;
const privSwizzleYcckGeneralBoxFilter = swizzle.privSwizzleYcckGeneralBoxFilter;
const privSwizzleYcckGeneralTriangleFilter = swizzle.privSwizzleYcckGeneralTriangleFilter;
const privU32MaxOf4 = swizzle.privU32MaxOf4;
const swizzle_ycc__upsample_funcs = swizzle.swizzle_ycc__upsample_funcs;

// ============================================================================
// Version & Initialization Options
// ============================================================================

pub const VERSION: u64 = 0x000040000;
pub const VERSION_MAJOR: u32 = 0;
pub const VERSION_MINOR: u32 = 4;
pub const VERSION_PATCH: u32 = 0;
pub const VERSION_PRE_RELEASE_LABEL: []const u8 = "alpha.13";
pub const VERSION_BUILD_METADATA_COMMIT_COUNT: u32 = 4116;
pub const VERSION_BUILD_METADATA_COMMIT_DATE: u32 = 20261212;
pub const VERSION_STRING: []const u8 = "0.4.0-alpha.13+4116.20261212";

pub const InitializeOptions = struct {
    pub const DEFAULT: u32 = 0x0000_0000;
    pub const ALREADY_ZEROED: u32 = 0x0000_0001;
    pub const LEAVE_INTERNAL_BUFFERS_UNINITIALIZED: u32 = 0x0000_0002;
};

pub const MAGIC_OK: u32 = 0x3CCB6C71;
pub const MAGIC_DISABLED: u32 = 0x075AE3D2;

// ============================================================================
// Core Primitives & Low-Level Helpers
// ============================================================================

pub inline fn emptyMutPtr(comptime T: type) [*]T {
    return @as([*]T, @ptrFromInt(@alignOf(T)));
}

pub inline fn emptyConstPtr(comptime T: type) [*]const T {
    return @as([*]const T, @ptrFromInt(@alignOf(T)));
}

pub inline fn byteDistance(end: anytype, start: anytype) usize {
    return @intFromPtr(end) -% @intFromPtr(start);
}

pub inline fn ptrDiffU8(a: anytype, b: anytype) isize {
    return @as(isize, @bitCast(@intFromPtr(a) -% @intFromPtr(b)));
}

pub inline fn tokenDistance(end: [*]Token, start: [*]Token) usize {
    return @divExact(byteDistance(end, start), @sizeOf(Token));
}

pub inline fn ptrAddSigned(ptr: anytype, offset: anytype) @TypeOf(ptr) {
    const off: isize = @intCast(offset);
    if (off >= 0) return ptr + @as(usize, @intCast(off));
    return ptr - @as(usize, @intCast(-off));
}

inline fn ptrSubSigned(ptr: anytype, offset: anytype) @TypeOf(ptr) {
    const off: isize = @intCast(offset);
    if (off >= 0) return ptr - @as(usize, @intCast(off));
    return ptr + @as(usize, @intCast(-off));
}

pub inline fn statusReprEql(a: ?[]const u8, b: ?[]const u8) bool {
    if (a == null and b == null) return true;
    if (a == null or b == null) return false;
    const sa = a.?;
    const sb = b.?;
    return std.mem.eql(u8, sa, sb);
}

inline fn cMemcmp(a: anytype, b: anytype, len: usize) i32 {
    const pa: [*]const u8 = @ptrCast(a);
    const pb: [*]const u8 = @ptrCast(b);
    return switch (std.mem.order(u8, pa[0..len], pb[0..len])) {
        .lt => -1,
        .eq => 0,
        .gt => 1,
    };
}

pub inline fn bulkLoadHostEndian(ptr: anytype, len: usize, src: []const u8) void {
    if (len != 0 and len <= src.len) {
        const dst_bytes: [*]u8 = @ptrCast(ptr);
        @memmove(dst_bytes[0..len], src[0..len]);
    }
}

pub inline fn bulkMemset(ptr: anytype, len: u64, byte_value: u8) void {
    if (len != 0) {
        const dst_bytes: [*]u8 = @ptrCast(ptr);
        @memset(dst_bytes[0..@intCast(len)], byte_value);
    }
}

pub inline fn bulkSaveHostEndian(ptr: anytype, len: usize, dst: []u8) void {
    if (len != 0 and len <= dst.len) {
        const src_bytes: [*]const u8 = @ptrCast(ptr);
        @memmove(dst[0..len], src_bytes[0..len]);
    }
}

// ---------------- Unaligned Endianness Peek / Poke ----------------

pub inline fn peekU8(p: [*]const u8) u8 {
    return p[0];
}

pub inline fn peekU16BE(p: [*]const u8) u16 {
    return std.mem.readInt(u16, p[0..2], .big);
}

pub inline fn peekU16LE(p: [*]const u8) u16 {
    return std.mem.readInt(u16, p[0..2], .little);
}

pub inline fn peekU24BE(p: [*]const u8) u32 {
    return (@as(u32, p[0]) << 16) | (@as(u32, p[1]) << 8) | @as(u32, p[2]);
}

pub inline fn peekU24LE(p: [*]const u8) u32 {
    return @as(u32, p[0]) | (@as(u32, p[1]) << 8) | (@as(u32, p[2]) << 16);
}

pub inline fn peekU32BE(p: [*]const u8) u32 {
    return std.mem.readInt(u32, p[0..4], .big);
}

pub inline fn peekU32LE(p: [*]const u8) u32 {
    return std.mem.readInt(u32, p[0..4], .little);
}

pub inline fn peekU40BE(p: [*]const u8) u64 {
    return (@as(u64, peekU32BE(p)) << 8) | @as(u64, p[4]);
}

pub inline fn peekU40LE(p: [*]const u8) u64 {
    return @as(u64, peekU32LE(p)) | (@as(u64, p[4]) << 32);
}

pub inline fn peekU48BE(p: [*]const u8) u64 {
    return (@as(u64, peekU32BE(p)) << 16) | @as(u64, peekU16BE(p + 4));
}

pub inline fn peekU48LE(p: [*]const u8) u64 {
    return @as(u64, peekU32LE(p)) | (@as(u64, peekU16LE(p + 4)) << 32);
}

pub inline fn peekU56BE(p: [*]const u8) u64 {
    return (@as(u64, peekU32BE(p)) << 24) | @as(u64, peekU24BE(p + 4));
}

pub inline fn peekU56LE(p: [*]const u8) u64 {
    return @as(u64, peekU32LE(p)) | (@as(u64, peekU24LE(p + 4)) << 32);
}

pub inline fn peekU64BE(p: [*]const u8) u64 {
    return std.mem.readInt(u64, p[0..8], .big);
}

pub inline fn peekU64LE(p: [*]const u8) u64 {
    return std.mem.readInt(u64, p[0..8], .little);
}

pub inline fn pokeU8(p: [*]u8, x: u8) void {
    p[0] = x;
}

pub inline fn pokeU16BE(p: [*]u8, x: u16) void {
    std.mem.writeInt(u16, p[0..2], x, .big);
}

pub inline fn pokeU16LE(p: [*]u8, x: u16) void {
    std.mem.writeInt(u16, p[0..2], x, .little);
}

pub inline fn pokeU24BE(p: [*]u8, x: u32) void {
    p[0] = @truncate(x >> 16);
    p[1] = @truncate(x >> 8);
    p[2] = @truncate(x);
}

pub inline fn pokeU24LE(p: [*]u8, x: u32) void {
    p[0] = @truncate(x);
    p[1] = @truncate(x >> 8);
    p[2] = @truncate(x >> 16);
}

pub inline fn pokeU32BE(p: [*]u8, x: u32) void {
    std.mem.writeInt(u32, p[0..4], x, .big);
}

pub inline fn pokeU32LE(p: [*]u8, x: u32) void {
    std.mem.writeInt(u32, p[0..4], x, .little);
}

pub inline fn pokeU40BE(p: [*]u8, x: u64) void {
    pokeU32BE(p, @truncate(x >> 8));
    p[4] = @truncate(x);
}

pub inline fn pokeU40LE(p: [*]u8, x: u64) void {
    pokeU32LE(p, @truncate(x));
    p[4] = @truncate(x >> 32);
}

pub inline fn pokeU48BE(p: [*]u8, x: u64) void {
    pokeU32BE(p, @truncate(x >> 16));
    pokeU16BE(p + 4, @truncate(x));
}

pub inline fn pokeU48LE(p: [*]u8, x: u64) void {
    pokeU32LE(p, @truncate(x));
    pokeU16LE(p + 4, @truncate(x >> 32));
}

pub inline fn pokeU56BE(p: [*]u8, x: u64) void {
    pokeU32BE(p, @truncate(x >> 24));
    pokeU24BE(p + 4, @truncate(x));
}

pub inline fn pokeU56LE(p: [*]u8, x: u64) void {
    pokeU32LE(p, @truncate(x));
    pokeU24LE(p + 4, @truncate(x >> 32));
}

pub inline fn pokeU64BE(p: [*]u8, x: u64) void {
    std.mem.writeInt(u64, p[0..8], x, .big);
}

pub inline fn pokeU64LE(p: [*]u8, x: u64) void {
    std.mem.writeInt(u64, p[0..8], x, .little);
}

// ---------------- Safe Subslice Helpers ----------------

fn ByteSlice(comptime T: type) type {
    return if (@typeInfo(T).pointer.attrs.@"const") []const u8 else []u8;
}

/// Checked ranges return an empty slice on invalid bounds. Offsets are
/// 64-bit even when the target address space is smaller.
pub inline fn subsliceI(s: anytype, i: u64) ByteSlice(@TypeOf(s)) {
    return if (i <= s.len) s[@intCast(i)..] else &.{};
}

pub inline fn subsliceJ(s: anytype, j: u64) ByteSlice(@TypeOf(s)) {
    return if (j <= s.len) s[0..@intCast(j)] else &.{};
}

pub inline fn subsliceIJ(s: anytype, i: u64, j: u64) ByteSlice(@TypeOf(s)) {
    return if (i <= j and j <= s.len) s[@intCast(i)..@intCast(j)] else &.{};
}

/// Prefix and suffix lengths are clamped to the available input.
pub inline fn slicePrefix(s: anytype, up_to: u64) ByteSlice(@TypeOf(s)) {
    return s[0..@min(s.len, up_to)];
}

pub inline fn sliceSuffix(s: anytype, up_to: u64) ByteSlice(@TypeOf(s)) {
    return s[s.len - @min(s.len, up_to) ..];
}

pub inline fn sliceOverlaps(s: []const u8, t: []const u8) bool {
    if (s.len == 0 or t.len == 0) return false;
    const s0 = @intFromPtr(s.ptr);
    const s1 = s0 + s.len;
    const t0 = @intFromPtr(t.ptr);
    const t1 = t0 + t.len;
    return s0 < t1 and t0 < s1;
}

pub inline fn privIoSince(mark: u64, index: u64, ptr: anytype) if (@TypeOf(ptr) == [*]const u8) []const u8 else []u8 {
    if (index >= mark) {
        return (ptr + @as(usize, @intCast(mark)))[0..@as(usize, @intCast(index -% mark))];
    }
    return &.{};
}

pub inline fn privIoReaderSet(
    b: *IoBuffer,
    ptr_iop_r: *[*]const u8,
    ptr_io0_r: *[*]const u8,
    ptr_io1_r: *[*]const u8,
    ptr_io2_r: *[*]const u8,
    data: []const u8,
    history_position: u64,
) *IoBuffer {
    b.data = @constCast(data);
    b.meta.wi = data.len;
    b.meta.ri = 0;
    b.meta.pos = history_position;
    b.meta.closed = false;
    ptr_iop_r.* = data.ptr;
    ptr_io0_r.* = data.ptr;
    ptr_io1_r.* = data.ptr;
    ptr_io2_r.* = data.ptr + data.len;
    return b;
}

// ============================================================================
// Status, Result, Table, Typedef Aliases
// ============================================================================

pub const StatusError = error{
    WuffsError,
    WuffsSuspension,
};

pub const Status = struct {
    repr: ?[]const u8 = null,

    pub const ok: Status = .{ .repr = null };

    // Base notes, suspensions, and errors
    pub const note_i_o_redirect: Status = .{ .repr = "@base: I/O redirect" };
    pub const note_end_of_data: Status = .{ .repr = "@base: end of data" };
    pub const note_metadata_reported: Status = .{ .repr = "@base: metadata reported" };
    pub const suspension_even_more_information: Status = .{ .repr = "$base: even more information" };
    pub const suspension_mispositioned_read: Status = .{ .repr = "$base: mispositioned read" };
    pub const suspension_mispositioned_write: Status = .{ .repr = "$base: mispositioned write" };
    pub const suspension_short_read: Status = .{ .repr = "$base: short read" };
    pub const suspension_short_workbuf: Status = .{ .repr = "$base: short workbuf" };
    pub const suspension_short_write: Status = .{ .repr = "$base: short write" };
    pub const error_bad_i_o_position: Status = .{ .repr = "#base: bad I/O position" };
    pub const error_bad_argument_length_too_long: Status = .{ .repr = "#base: bad argument (length too long)" };
    pub const error_bad_argument_length_too_short: Status = .{ .repr = "#base: bad argument (length too short)" };
    pub const error_bad_argument: Status = .{ .repr = "#base: bad argument" };
    pub const error_bad_call_sequence: Status = .{ .repr = "#base: bad call sequence" };
    pub const error_bad_data: Status = .{ .repr = "#base: bad data" };
    pub const error_bad_receiver: Status = .{ .repr = "#base: bad receiver" };
    pub const error_bad_restart: Status = .{ .repr = "#base: bad restart" };
    pub const error_bad_sizeof_receiver: Status = .{ .repr = "#base: bad sizeof receiver" };
    pub const error_bad_vtable: Status = .{ .repr = "#base: bad vtable" };
    pub const error_bad_workbuf_length: Status = .{ .repr = "#base: bad workbuf length" };
    pub const error_bad_wuffs_version: Status = .{ .repr = "#base: bad wuffs version" };
    pub const error_cannot_return_a_suspension: Status = .{ .repr = "#base: cannot return a suspension" };
    pub const error_disabled_by_wuffs_config_dst_pixel_format_enable_allowlist: Status = .{ .repr = "#base: disabled by WUFFS_CONFIG__DST_PIXEL_FORMAT__ENABLE_ALLOWLIST" };
    pub const error_disabled_by_previous_error: Status = .{ .repr = "#base: disabled by previous error" };
    pub const error_initialize_falsely_claimed_already_zeroed: Status = .{ .repr = "#base: initialize falsely claimed already zeroed" };
    pub const error_initialize_not_called: Status = .{ .repr = "#base: initialize not called" };
    pub const error_insufficient_history: Status = .{ .repr = "#base: insufficient history" };
    pub const error_interleaved_coroutine_calls: Status = .{ .repr = "#base: interleaved coroutine calls" };
    pub const error_no_more_information: Status = .{ .repr = "#base: no more information" };
    pub const error_not_enough_data: Status = .{ .repr = "#base: not enough data" };
    pub const error_out_of_bounds: Status = .{ .repr = "#base: out of bounds" };
    pub const error_password_is_incorrect: Status = .{ .repr = "#base: password is incorrect" };
    pub const error_password_required: Status = .{ .repr = "#base: password required" };
    pub const error_unsupported_image_dimension: Status = .{ .repr = "#base: unsupported image dimension" };
    pub const error_unsupported_method: Status = .{ .repr = "#base: unsupported method" };
    pub const error_unsupported_option: Status = .{ .repr = "#base: unsupported option" };
    pub const error_unsupported_pixel_swizzler_option: Status = .{ .repr = "#base: unsupported pixel swizzler option" };
    pub const error_too_much_data: Status = .{ .repr = "#base: too much data" };

    pub inline fn isOk(self: Status) bool {
        return self.repr == null;
    }

    pub inline fn isComplete(self: Status) bool {
        const r = self.repr orelse return true;
        return r.len == 0 or (r[0] != '$' and r[0] != '#');
    }

    pub inline fn isError(self: Status) bool {
        const r = self.repr orelse return false;
        return r.len > 0 and r[0] == '#';
    }

    pub inline fn isNote(self: Status) bool {
        const r = self.repr orelse return false;
        return r.len == 0 or (r[0] != '$' and r[0] != '#');
    }

    pub inline fn isSuspension(self: Status) bool {
        const r = self.repr orelse return false;
        return r.len > 0 and r[0] == '$';
    }

    pub fn isTruncatedInputError(self: Status) bool {
        const r = self.repr orelse return false;
        if (r.len == 0 or r[0] != '#') return false;
        const colon = std.mem.findScalar(u8, r[1..], ':') orelse return false;
        return std.mem.eql(u8, r[1 + colon + 1 ..], " truncated input");
    }

    /// Strips the leading '$', '#', or '@' category prefix.
    pub inline fn message(self: Status) []const u8 {
        const r = self.repr orelse return "";
        if (r.len > 0 and (r[0] == '$' or r[0] == '#' or r[0] == '@')) {
            return r[1..];
        }
        return r;
    }

    pub inline fn eql(self: Status, other: Status) bool {
        return statusReprEql(self.repr, other.repr);
    }

    pub inline fn ensureNotSuspension(self: Status) Status {
        if (self.isSuspension()) return Status.error_cannot_return_a_suspension;
        return self;
    }

    pub inline fn check(self: Status) StatusError!void {
        if (self.isError()) return error.WuffsError;
        if (self.isSuspension()) return error.WuffsSuspension;
    }
};

pub fn Result(comptime T: type) type {
    return struct {
        status: Status = .{},
        value: T = 0,

        pub inline fn isOk(self: @This()) bool {
            return self.status.isOk();
        }
    };
}

pub const ResultF64 = Result(f64);
pub const ResultI64 = Result(i64);
pub const ResultU64 = Result(u64);

pub fn Table(comptime T: type) type {
    return struct {
        ptr: [*]T = emptyMutPtr(T),
        width: usize = 0,
        height: usize = 0,
        stride: usize = 0,

        pub inline fn row(self: @This(), y: usize) []T {
            if (y >= self.height) return &.{};
            return (self.ptr + y * self.stride)[0..self.width];
        }

        pub inline fn subtableIj(self: @This(), x0: usize, y0: usize, x1: usize, y1: usize) @This() {
            if (x0 <= x1 and x1 <= self.width and y0 <= y1 and y1 <= self.height) {
                return .{
                    .ptr = self.ptr + y0 * self.stride + x0,
                    .width = x1 - x0,
                    .height = y1 - y0,
                    .stride = self.stride,
                };
            }
            return .{};
        }

        pub inline fn rowU32(self: @This(), y: u32) []T {
            return (self.ptr + @as(usize, y) * self.stride)[0..self.width];
        }
    };
}

pub const TableU8 = Table(u8);
pub const TableU16 = Table(u16);
pub const TableU32 = Table(u32);
pub const TableU64 = Table(u64);

pub const AnimationDisposal = u8;
pub const ColorU32ArgbNonpremul = u32;
pub const ColorU32ArgbPremul = u32;
pub const Flicks = i64;
pub const PixelAlphaTransparency = u32;
pub const PixelBlend = u8;
pub const PixelColoration = u32;

pub const PixelSwizzlerFunc = *const fn (
    dst_ptr: [*]u8,
    dst_len: usize,
    dst_palette_ptr: [*]u8,
    dst_palette_len: usize,
    src_ptr: [*]const u8,
    src_len: usize,
) u64;

pub const PixelSwizzlerTransparentBlackFunc = *const fn (
    dst_ptr: [*]u8,
    dst_len: usize,
    dst_palette_ptr: [*]u8,
    dst_palette_len: usize,
    num_dst_pixels: u64,
    src_pixfmt_repr: u32,
) u64;

pub const SwizzleYccConvert3Func = *const fn (
    dst: *PixelBuffer,
    x: u32,
    x_end: u32,
    y: u32,
    up0: [*]const u8,
    up1: [*]const u8,
    up2: [*]const u8,
) void;

pub const SwizzleYccConvert4Func = *const fn (
    dst: *PixelBuffer,
    x: u32,
    x_end: u32,
    y: u32,
    up0: [*]const u8,
    up1: [*]const u8,
    up2: [*]const u8,
    up3: [*]const u8,
) void;

pub const SwizzleYccUpsampleFunc = *const fn (
    dst: [*]u8,
    src_ptr_major: [*]const u8,
    src_ptr_minor: [*]const u8,
    src_len: usize,
    h1v2_bias: u32,
    first_column: bool,
    last_column: bool,
) [*]const u8;

// ---------------- Makers & Buffer Constructors ----------------

pub inline fn makeBitvec256(e00: u64, e01: u64, e02: u64, e03: u64) Bitvec256 {
    return .{ .elements_u64 = .{ e00, e01, e02, e03 } };
}

pub inline fn makeIoBuffer(data: []u8, meta: IoBufferMeta) IoBuffer {
    return .{ .data = data, .meta = meta };
}

pub inline fn makeIoBufferMeta(wi: usize, ri: usize, pos: u64, closed: bool) IoBufferMeta {
    return .{ .wi = wi, .ri = ri, .pos = pos, .closed = closed };
}

pub inline fn makeOptionalU63(has_value: bool, value: u64) OptionalU63 {
    return .{ .repr = if (has_value) ((value << 1) | 1) else 0 };
}

pub inline fn makePixelBlend(repr: u8) PixelBlend {
    return repr;
}

pub inline fn makePixelFormat(repr: u32) PixelFormat {
    return .{ .repr = repr };
}

pub inline fn makePixelSubsampling(repr: u32) PixelSubsampling {
    return .{ .repr = repr };
}

pub inline fn makeRangeIeI32(min_incl: i32, max_excl: i32) RangeIEI32 {
    return .{ .min_incl = min_incl, .max_excl = max_excl };
}

pub inline fn makeRangeIeU32(min_incl: u32, max_excl: u32) RangeIEU32 {
    return .{ .min_incl = min_incl, .max_excl = max_excl };
}

pub inline fn makeRangeIeU64(min_incl: u64, max_excl: u64) RangeIEU64 {
    return .{ .min_incl = min_incl, .max_excl = max_excl };
}

pub inline fn makeRangeIiU32(min_incl: u32, max_incl: u32) RangeIIU32 {
    return .{ .min_incl = min_incl, .max_incl = max_incl };
}

pub inline fn makeRangeIiU64(min_incl: u64, max_incl: u64) RangeIIU64 {
    return .{ .min_incl = min_incl, .max_incl = max_incl };
}

pub inline fn makeRectIeI32(min_incl_x: i32, min_incl_y: i32, max_excl_x: i32, max_excl_y: i32) RectIEI32 {
    return .{ .min_incl_x = min_incl_x, .min_incl_y = min_incl_y, .max_excl_x = max_excl_x, .max_excl_y = max_excl_y };
}

pub inline fn makeRectIeU32(min_incl_x: u32, min_incl_y: u32, max_excl_x: u32, max_excl_y: u32) RectIEU32 {
    return .{ .min_incl_x = min_incl_x, .min_incl_y = min_incl_y, .max_excl_x = max_excl_x, .max_excl_y = max_excl_y };
}

pub inline fn makeRectIiU32(min_incl_x: u32, min_incl_y: u32, max_incl_x: u32, max_incl_y: u32) RectIIU32 {
    return .{ .min_incl_x = min_incl_x, .min_incl_y = min_incl_y, .max_incl_x = max_incl_x, .max_incl_y = max_incl_y };
}

pub inline fn makeToken(repr: u64) Token {
    return .{ .repr = repr };
}

pub inline fn makeTokenBuffer(data: []Token, meta: TokenBufferMeta) TokenBuffer {
    return .{ .data = data, .meta = meta };
}

pub inline fn makeTokenBufferMeta(wi: usize, ri: usize, pos: u64, closed: bool) TokenBufferMeta {
    return .{ .wi = wi, .ri = ri, .pos = pos, .closed = closed };
}

pub inline fn makeUtf8NextOutput(code_point: u32, byte_length: u32) Utf8NextOutput {
    return .{ .code_point = code_point, .byte_length = byte_length };
}

/// Borrows the input without copying. Only use a reader over immutable
/// memory as a source. Compaction and writing require mutable backing storage.
pub inline fn sliceU8Reader(s: []const u8, closed: bool) IoBuffer {
    return .{
        .data = @constCast(s),
        .meta = .{ .wi = s.len, .ri = 0, .pos = 0, .closed = closed },
    };
}

pub inline fn sliceU8Writer(s: []u8) IoBuffer {
    return .{
        .data = s,
        .meta = .{ .wi = 0, .ri = 0, .pos = 0, .closed = false },
    };
}

pub inline fn ptrU8Reader(ptr: [*]const u8, len: usize, closed: bool) IoBuffer {
    return sliceU8Reader(ptr[0..len], closed);
}

pub inline fn ptrU8Writer(ptr: [*]u8, len: usize) IoBuffer {
    return sliceU8Writer(ptr[0..len]);
}

pub inline fn sliceTokenReader(s: []Token, closed: bool) TokenBuffer {
    return .{
        .data = s,
        .meta = .{ .wi = s.len, .ri = 0, .pos = 0, .closed = closed },
    };
}

pub inline fn sliceTokenWriter(s: []Token) TokenBuffer {
    return .{
        .data = s,
        .meta = .{ .wi = 0, .ri = 0, .pos = 0, .closed = false },
    };
}

// ============================================================================
// FourCC, Quirk, and Base Constants
// ============================================================================

pub const FourCC = struct {
    pub const ABXR: u32 = 0x41425852;
    pub const ABXS: u32 = 0x41425853;
    pub const BGCL: u32 = 0x4247434C;
    pub const BMP: u32 = 0x424D5020;
    pub const BRTL: u32 = 0x4252544C;
    pub const BZ2: u32 = 0x425A3220;
    pub const CBOR: u32 = 0x43424F52;
    pub const CHRM: u32 = 0x4348524D;
    pub const CICP: u32 = 0x43494350;
    pub const CSS: u32 = 0x43535320;
    pub const EPS: u32 = 0x45505320;
    pub const ETC2: u32 = 0x45544332;
    pub const EXIF: u32 = 0x45584946;
    pub const FLAC: u32 = 0x464C4143;
    pub const GAMA: u32 = 0x47414D41;
    pub const GIF: u32 = 0x47494620;
    pub const GZ: u32 = 0x475A2020;
    pub const HEIF: u32 = 0x48454946;
    pub const HNSM: u32 = 0x484E534D;
    pub const HTML: u32 = 0x48544D4C;
    pub const ICCP: u32 = 0x49434350;
    pub const ICO: u32 = 0x49434F20;
    pub const ICVG: u32 = 0x49435647;
    pub const INI: u32 = 0x494E4920;
    pub const JPEG: u32 = 0x4A504547;
    pub const JS: u32 = 0x4A532020;
    pub const JSON: u32 = 0x4A534F4E;
    pub const JWCC: u32 = 0x4A574343;
    pub const KVP: u32 = 0x4B565020;
    pub const KVPK: u32 = 0x4B56504B;
    pub const KVPV: u32 = 0x4B565056;
    pub const LZ4: u32 = 0x4C5A3420;
    pub const LZIP: u32 = 0x4C5A4950;
    pub const LZMA: u32 = 0x4C5A4D41;
    pub const MD: u32 = 0x4D442020;
    pub const MTIM: u32 = 0x4D54494D;
    pub const MP3: u32 = 0x4D503320;
    pub const NIE: u32 = 0x4E494520;
    pub const NPBM: u32 = 0x4E50424D;
    pub const OFS2: u32 = 0x4F465332;
    pub const OTF: u32 = 0x4F544620;
    pub const PDF: u32 = 0x50444620;
    pub const PHYD: u32 = 0x50485944;
    pub const PNG: u32 = 0x504E4720;
    pub const PS: u32 = 0x50532020;
    pub const QOI: u32 = 0x514F4920;
    pub const RAC: u32 = 0x52414320;
    pub const RAW: u32 = 0x52415720;
    pub const RIFF: u32 = 0x52494646;
    pub const RIGL: u32 = 0x5249474C;
    pub const SNPY: u32 = 0x534E5059;
    pub const SRGB: u32 = 0x53524742;
    pub const SVG: u32 = 0x53564720;
    pub const TAR: u32 = 0x54415220;
    pub const TEXT: u32 = 0x54455854;
    pub const TGA: u32 = 0x54474120;
    pub const TH: u32 = 0x54482020;
    pub const TIFF: u32 = 0x54494646;
    pub const TOML: u32 = 0x544F4D4C;
    pub const WAVE: u32 = 0x57415645;
    pub const WBMP: u32 = 0x57424D50;
    pub const WEBP: u32 = 0x57454250;
    pub const WOFF: u32 = 0x574F4646;
    pub const XML: u32 = 0x584D4C20;
    pub const XMP: u32 = 0x584D5020;
    pub const XZ: u32 = 0x585A2020;
    pub const ZIP: u32 = 0x5A495020;
    pub const ZLIB: u32 = 0x5A4C4942;
    pub const ZSTD: u32 = 0x5A535444;
};

pub const Quirk = struct {
    pub const IGNORE_ANIMATION = 1;
    pub const IGNORE_CHECKSUM = 2;
    pub const PASSWORD = 3;
    pub const QUALITY = 4;
    pub const SOURCE_LENGTH = 5;
    pub const QUALITY__VALUE__LOWER_QUALITY = std.math.maxInt(u64);
    pub const QUALITY__VALUE__HIGHER_QUALITY = 1;
};

pub const MIME_TYPE__APPLICATION_DEFLATE = 2757997688197120;
pub const MIME_TYPE__APPLICATION_OCTET_STREAM = 2757998919514112;
pub const FLICKS_PER_SECOND = 705600000;
pub const FLICKS_PER_MILLISECOND = 705600;
pub const SRGB_RENDERING_INTENT__PERCEPTUAL = 0;
pub const SRGB_RENDERING_INTENT__RELATIVE_COLORIMETRIC = 1;
pub const SRGB_RENDERING_INTENT__SATURATION = 2;
pub const SRGB_RENDERING_INTENT__ABSOLUTE_COLORIMETRIC = 3;
pub const IMAGE__DIMENSION_MAX_INCL = 0xFFFFFF;
pub const PIXEL_BLEND__SRC = 0;
pub const PIXEL_BLEND__SRC_OVER = 1;
pub const PIXEL_ALPHA_TRANSPARENCY__OPAQUE = 0;
pub const PIXEL_ALPHA_TRANSPARENCY__NONPREMULTIPLIED_ALPHA = 1;
pub const PIXEL_ALPHA_TRANSPARENCY__PREMULTIPLIED_ALPHA = 2;
pub const PIXEL_ALPHA_TRANSPARENCY__BINARY_ALPHA = 3;
pub const PIXEL_COLORATION__NONE = 0;
pub const PIXEL_COLORATION__GRAY = 1;
pub const PIXEL_COLORATION__RICH = 3;
pub const YCC_MODEL__BT_601_FULL_RANGE = 0x00;
pub const YCC_MODEL__BT_601_STUDIO_RANGE = 0x04;
pub const YCC_MODEL__BT_601_STUDIO_RANGE__ALPHA__SRC = 0x06;
pub const YCC_MODEL__BT_601_STUDIO_RANGE__ALPHA__SRC_OVER = 0x07;
pub const YCC_MODEL__RGB = 0x40;
pub const YCC_MODEL__CMY = 0x80;
pub const ANIMATION_DISPOSAL__NONE = 0;
pub const ANIMATION_DISPOSAL__RESTORE_BACKGROUND = 1;
pub const ANIMATION_DISPOSAL__RESTORE_PREVIOUS = 2;
pub const I64__BYTE_LENGTH__MAX_INCL = 20;
pub const U64__BYTE_LENGTH__MAX_INCL = 21;
pub const UNICODE_CODE_POINT__MIN_INCL = 0x00000000;
pub const UNICODE_CODE_POINT__MAX_INCL = 0x0010FFFF;
pub const UNICODE_REPLACEMENT_CHARACTER = 0x0000FFFD;
pub const UNICODE_SURROGATE__MIN_INCL = 0x0000D800;
pub const UNICODE_SURROGATE__MAX_INCL = 0x0000DFFF;
pub const ASCII__MIN_INCL = 0x00;
pub const ASCII__MAX_INCL = 0x7F;

// ============================================================================
// Base Data Types
// ============================================================================

pub const TransformOutput = struct {
    status: Status = .{},
    num_dst: usize = 0,
    num_src: usize = 0,
};

pub const MultiplyU64Output = struct {
    lo: u64 = 0,
    hi: u64 = 0,
};

pub const Bitvec256 = struct {
    elements_u64: [4]u64 = @splat(0),

    pub fn getU64(b: *const Bitvec256, i: u32) u64 {
        return b.elements_u64[@as(usize, @intCast(i & 3))];
    }
};

pub const OptionalU63 = struct {
    repr: u64 = 0,

    pub inline fn toOptional(self: OptionalU63) ?u64 {
        return if ((self.repr & 1) != 0) (self.repr >> 1) else null;
    }

    pub inline fn fromOptional(v: ?u64) OptionalU63 {
        return if (v) |x| makeOptionalU63(true, x) else .{};
    }

    pub fn hasValue(o: *const OptionalU63) bool {
        return o.repr != 0;
    }

    pub fn value(o: *const OptionalU63) u64 {
        return o.repr >> 1;
    }

    pub fn valueOr(o: *const OptionalU63, default_value: u64) u64 {
        return (if (o.repr != 0) (o.repr >> 1) else default_value);
    }
};

pub const RangeIEI32 = struct {
    min_incl: i32 = 0,
    max_excl: i32 = 0,

    pub fn isEmpty(r: *const RangeIEI32) bool {
        return r.min_incl >= r.max_excl;
    }

    pub fn equals(r: *const RangeIEI32, arg_s: RangeIEI32) bool {
        var s: RangeIEI32 = arg_s;
        return ((r.min_incl == s.min_incl) and (r.max_excl == s.max_excl)) or (r.isEmpty() and s.isEmpty());
    }

    pub fn intersect(r: *const RangeIEI32, s: RangeIEI32) RangeIEI32 {
        var t: RangeIEI32 = .{};
        t.min_incl = @as(i32, @max(r.min_incl, s.min_incl));
        t.max_excl = @as(i32, @min(r.max_excl, s.max_excl));
        return t;
    }

    pub fn unite(r: *const RangeIEI32, arg_s: RangeIEI32) RangeIEI32 {
        var s: RangeIEI32 = arg_s;
        if (r.isEmpty()) {
            return s;
        }
        if (s.isEmpty()) {
            return r.*;
        }
        var t: RangeIEI32 = .{};
        t.min_incl = @as(i32, @min(r.min_incl, s.min_incl));
        t.max_excl = @as(i32, @max(r.max_excl, s.max_excl));
        return t;
    }

    pub fn contains(r: *const RangeIEI32, x: i32) bool {
        return (r.min_incl <= x) and (x < r.max_excl);
    }

    pub fn containsRange(r: *const RangeIEI32, arg_s: RangeIEI32) bool {
        var s: RangeIEI32 = arg_s;
        return s.equals(r.intersect(s));
    }

    pub fn length(r: *const RangeIEI32) u32 {
        return (if (r.max_excl > r.min_incl) ((@as(u32, @bitCast(r.max_excl))) -% (@as(u32, @bitCast(r.min_incl)))) else 0);
    }
};

pub const RangeIEU32 = struct {
    min_incl: u32 = 0,
    max_excl: u32 = 0,

    pub fn isEmpty(r: *const RangeIEU32) bool {
        return r.min_incl >= r.max_excl;
    }

    pub fn equals(r: *const RangeIEU32, arg_s: RangeIEU32) bool {
        var s: RangeIEU32 = arg_s;
        return ((r.min_incl == s.min_incl) and (r.max_excl == s.max_excl)) or (r.isEmpty() and s.isEmpty());
    }

    pub fn intersect(r: *const RangeIEU32, s: RangeIEU32) RangeIEU32 {
        var t: RangeIEU32 = .{};
        t.min_incl = @as(u32, @max(r.min_incl, s.min_incl));
        t.max_excl = @as(u32, @min(r.max_excl, s.max_excl));
        return t;
    }

    pub fn unite(r: *const RangeIEU32, arg_s: RangeIEU32) RangeIEU32 {
        var s: RangeIEU32 = arg_s;
        if (r.isEmpty()) {
            return s;
        }
        if (s.isEmpty()) {
            return r.*;
        }
        var t: RangeIEU32 = .{};
        t.min_incl = @as(u32, @min(r.min_incl, s.min_incl));
        t.max_excl = @as(u32, @max(r.max_excl, s.max_excl));
        return t;
    }

    pub fn contains(r: *const RangeIEU32, x: u32) bool {
        return (r.min_incl <= x) and (x < r.max_excl);
    }

    pub fn containsRange(r: *const RangeIEU32, arg_s: RangeIEU32) bool {
        var s: RangeIEU32 = arg_s;
        return s.equals(r.intersect(s));
    }

    pub fn length(r: *const RangeIEU32) u32 {
        return r.max_excl -| r.min_incl;
    }
};

pub const RangeIEU64 = struct {
    min_incl: u64 = 0,
    max_excl: u64 = 0,

    pub fn isEmpty(r: *const RangeIEU64) bool {
        return r.min_incl >= r.max_excl;
    }

    pub fn equals(r: *const RangeIEU64, arg_s: RangeIEU64) bool {
        var s: RangeIEU64 = arg_s;
        return ((r.min_incl == s.min_incl) and (r.max_excl == s.max_excl)) or (r.isEmpty() and s.isEmpty());
    }

    pub fn intersect(r: *const RangeIEU64, s: RangeIEU64) RangeIEU64 {
        var t: RangeIEU64 = .{};
        t.min_incl = @as(u64, @max(r.min_incl, s.min_incl));
        t.max_excl = @as(u64, @min(r.max_excl, s.max_excl));
        return t;
    }

    pub fn unite(r: *const RangeIEU64, arg_s: RangeIEU64) RangeIEU64 {
        var s: RangeIEU64 = arg_s;
        if (r.isEmpty()) {
            return s;
        }
        if (s.isEmpty()) {
            return r.*;
        }
        var t: RangeIEU64 = .{};
        t.min_incl = @as(u64, @min(r.min_incl, s.min_incl));
        t.max_excl = @as(u64, @max(r.max_excl, s.max_excl));
        return t;
    }

    pub fn contains(r: *const RangeIEU64, x: u64) bool {
        return (r.min_incl <= x) and (x < r.max_excl);
    }

    pub fn containsRange(r: *const RangeIEU64, arg_s: RangeIEU64) bool {
        var s: RangeIEU64 = arg_s;
        return s.equals(r.intersect(s));
    }

    pub fn length(r: *const RangeIEU64) u64 {
        return r.max_excl -| r.min_incl;
    }
};

pub const RangeIIU32 = struct {
    min_incl: u32 = 0,
    max_incl: u32 = 0,

    pub fn isEmpty(r: *const RangeIIU32) bool {
        return r.min_incl > r.max_incl;
    }

    pub fn equals(r: *const RangeIIU32, arg_s: RangeIIU32) bool {
        var s: RangeIIU32 = arg_s;
        return ((r.min_incl == s.min_incl) and (r.max_incl == s.max_incl)) or (r.isEmpty() and s.isEmpty());
    }

    pub fn intersect(r: *const RangeIIU32, s: RangeIIU32) RangeIIU32 {
        var t: RangeIIU32 = .{};
        t.min_incl = @as(u32, @max(r.min_incl, s.min_incl));
        t.max_incl = @as(u32, @min(r.max_incl, s.max_incl));
        return t;
    }

    pub fn unite(r: *const RangeIIU32, arg_s: RangeIIU32) RangeIIU32 {
        var s: RangeIIU32 = arg_s;
        if (r.isEmpty()) {
            return s;
        }
        if (s.isEmpty()) {
            return r.*;
        }
        var t: RangeIIU32 = .{};
        t.min_incl = @as(u32, @min(r.min_incl, s.min_incl));
        t.max_incl = @as(u32, @max(r.max_incl, s.max_incl));
        return t;
    }

    pub fn contains(r: *const RangeIIU32, x: u32) bool {
        return (r.min_incl <= x) and (x <= r.max_incl);
    }

    pub fn containsRange(r: *const RangeIIU32, arg_s: RangeIIU32) bool {
        var s: RangeIIU32 = arg_s;
        return s.equals(r.intersect(s));
    }
};

pub const RangeIIU64 = struct {
    min_incl: u64 = 0,
    max_incl: u64 = 0,

    pub fn isEmpty(r: *const RangeIIU64) bool {
        return r.min_incl > r.max_incl;
    }

    pub fn equals(r: *const RangeIIU64, arg_s: RangeIIU64) bool {
        var s: RangeIIU64 = arg_s;
        return ((r.min_incl == s.min_incl) and (r.max_incl == s.max_incl)) or (r.isEmpty() and s.isEmpty());
    }

    pub fn intersect(r: *const RangeIIU64, s: RangeIIU64) RangeIIU64 {
        var t: RangeIIU64 = .{};
        t.min_incl = @as(u64, @max(r.min_incl, s.min_incl));
        t.max_incl = @as(u64, @min(r.max_incl, s.max_incl));
        return t;
    }

    pub fn unite(r: *const RangeIIU64, arg_s: RangeIIU64) RangeIIU64 {
        var s: RangeIIU64 = arg_s;
        if (r.isEmpty()) {
            return s;
        }
        if (s.isEmpty()) {
            return r.*;
        }
        var t: RangeIIU64 = .{};
        t.min_incl = @as(u64, @min(r.min_incl, s.min_incl));
        t.max_incl = @as(u64, @max(r.max_incl, s.max_incl));
        return t;
    }

    pub fn contains(r: *const RangeIIU64, x: u64) bool {
        return (r.min_incl <= x) and (x <= r.max_incl);
    }

    pub fn containsRange(r: *const RangeIIU64, arg_s: RangeIIU64) bool {
        var s: RangeIIU64 = arg_s;
        return s.equals(r.intersect(s));
    }
};

pub const RectIEI32 = struct {
    min_incl_x: i32 = 0,
    min_incl_y: i32 = 0,
    max_excl_x: i32 = 0,
    max_excl_y: i32 = 0,

    pub fn isEmpty(r: *const RectIEI32) bool {
        return (r.min_incl_x >= r.max_excl_x) or (r.min_incl_y >= r.max_excl_y);
    }

    pub fn equals(r: *const RectIEI32, arg_s: RectIEI32) bool {
        var s: RectIEI32 = arg_s;
        return ((((r.min_incl_x == s.min_incl_x) and (r.min_incl_y == s.min_incl_y)) and (r.max_excl_x == s.max_excl_x)) and (r.max_excl_y == s.max_excl_y)) or (r.isEmpty() and s.isEmpty());
    }

    pub fn intersect(r: *const RectIEI32, s: RectIEI32) RectIEI32 {
        var t: RectIEI32 = .{};
        t.min_incl_x = @as(i32, @max(r.min_incl_x, s.min_incl_x));
        t.min_incl_y = @as(i32, @max(r.min_incl_y, s.min_incl_y));
        t.max_excl_x = @as(i32, @min(r.max_excl_x, s.max_excl_x));
        t.max_excl_y = @as(i32, @min(r.max_excl_y, s.max_excl_y));
        return t;
    }

    pub fn unite(r: *const RectIEI32, arg_s: RectIEI32) RectIEI32 {
        var s: RectIEI32 = arg_s;
        if (r.isEmpty()) {
            return s;
        }
        if (s.isEmpty()) {
            return r.*;
        }
        var t: RectIEI32 = .{};
        t.min_incl_x = @as(i32, @min(r.min_incl_x, s.min_incl_x));
        t.min_incl_y = @as(i32, @min(r.min_incl_y, s.min_incl_y));
        t.max_excl_x = @as(i32, @max(r.max_excl_x, s.max_excl_x));
        t.max_excl_y = @as(i32, @max(r.max_excl_y, s.max_excl_y));
        return t;
    }

    pub fn contains(r: *const RectIEI32, x: i32, y: i32) bool {
        return (((r.min_incl_x <= x) and (x < r.max_excl_x)) and (r.min_incl_y <= y)) and (y < r.max_excl_y);
    }

    pub fn containsRect(r: *const RectIEI32, arg_s: RectIEI32) bool {
        var s: RectIEI32 = arg_s;
        return s.equals(r.intersect(s));
    }

    pub fn width(r: *const RectIEI32) u32 {
        return (if (r.max_excl_x > r.min_incl_x) ((@as(u32, @bitCast(r.max_excl_x))) -% (@as(u32, @bitCast(r.min_incl_x)))) else 0);
    }

    pub fn height(r: *const RectIEI32) u32 {
        return (if (r.max_excl_y > r.min_incl_y) ((@as(u32, @bitCast(r.max_excl_y))) -% (@as(u32, @bitCast(r.min_incl_y)))) else 0);
    }
};

pub const RectIEU32 = struct {
    min_incl_x: u32 = 0,
    min_incl_y: u32 = 0,
    max_excl_x: u32 = 0,
    max_excl_y: u32 = 0,

    pub fn isEmpty(r: *const RectIEU32) bool {
        return (r.min_incl_x >= r.max_excl_x) or (r.min_incl_y >= r.max_excl_y);
    }

    pub fn equals(r: *const RectIEU32, arg_s: RectIEU32) bool {
        var s: RectIEU32 = arg_s;
        return ((((r.min_incl_x == s.min_incl_x) and (r.min_incl_y == s.min_incl_y)) and (r.max_excl_x == s.max_excl_x)) and (r.max_excl_y == s.max_excl_y)) or (r.isEmpty() and s.isEmpty());
    }

    pub fn intersect(r: *const RectIEU32, s: RectIEU32) RectIEU32 {
        var t: RectIEU32 = .{};
        t.min_incl_x = @as(u32, @max(r.min_incl_x, s.min_incl_x));
        t.min_incl_y = @as(u32, @max(r.min_incl_y, s.min_incl_y));
        t.max_excl_x = @as(u32, @min(r.max_excl_x, s.max_excl_x));
        t.max_excl_y = @as(u32, @min(r.max_excl_y, s.max_excl_y));
        return t;
    }

    pub fn unite(r: *const RectIEU32, arg_s: RectIEU32) RectIEU32 {
        var s: RectIEU32 = arg_s;
        if (r.isEmpty()) {
            return s;
        }
        if (s.isEmpty()) {
            return r.*;
        }
        var t: RectIEU32 = .{};
        t.min_incl_x = @as(u32, @min(r.min_incl_x, s.min_incl_x));
        t.min_incl_y = @as(u32, @min(r.min_incl_y, s.min_incl_y));
        t.max_excl_x = @as(u32, @max(r.max_excl_x, s.max_excl_x));
        t.max_excl_y = @as(u32, @max(r.max_excl_y, s.max_excl_y));
        return t;
    }

    pub fn contains(r: *const RectIEU32, x: u32, y: u32) bool {
        return (((r.min_incl_x <= x) and (x < r.max_excl_x)) and (r.min_incl_y <= y)) and (y < r.max_excl_y);
    }

    pub fn containsRect(r: *const RectIEU32, arg_s: RectIEU32) bool {
        var s: RectIEU32 = arg_s;
        return s.equals(r.intersect(s));
    }

    pub fn width(r: *const RectIEU32) u32 {
        return r.max_excl_x -| r.min_incl_x;
    }

    pub fn height(r: *const RectIEU32) u32 {
        return r.max_excl_y -| r.min_incl_y;
    }
};

pub const RectIIU32 = struct {
    min_incl_x: u32 = 0,
    min_incl_y: u32 = 0,
    max_incl_x: u32 = 0,
    max_incl_y: u32 = 0,

    pub fn isEmpty(r: *const RectIIU32) bool {
        return (r.min_incl_x > r.max_incl_x) or (r.min_incl_y > r.max_incl_y);
    }

    pub fn equals(r: *const RectIIU32, arg_s: RectIIU32) bool {
        var s: RectIIU32 = arg_s;
        return ((((r.min_incl_x == s.min_incl_x) and (r.min_incl_y == s.min_incl_y)) and (r.max_incl_x == s.max_incl_x)) and (r.max_incl_y == s.max_incl_y)) or (r.isEmpty() and s.isEmpty());
    }

    pub fn intersect(r: *const RectIIU32, s: RectIIU32) RectIIU32 {
        var t: RectIIU32 = .{};
        t.min_incl_x = @as(u32, @max(r.min_incl_x, s.min_incl_x));
        t.min_incl_y = @as(u32, @max(r.min_incl_y, s.min_incl_y));
        t.max_incl_x = @as(u32, @min(r.max_incl_x, s.max_incl_x));
        t.max_incl_y = @as(u32, @min(r.max_incl_y, s.max_incl_y));
        return t;
    }

    pub fn unite(r: *const RectIIU32, arg_s: RectIIU32) RectIIU32 {
        var s: RectIIU32 = arg_s;
        if (r.isEmpty()) {
            return s;
        }
        if (s.isEmpty()) {
            return r.*;
        }
        var t: RectIIU32 = .{};
        t.min_incl_x = @as(u32, @min(r.min_incl_x, s.min_incl_x));
        t.min_incl_y = @as(u32, @min(r.min_incl_y, s.min_incl_y));
        t.max_incl_x = @as(u32, @max(r.max_incl_x, s.max_incl_x));
        t.max_incl_y = @as(u32, @max(r.max_incl_y, s.max_incl_y));
        return t;
    }

    pub fn contains(r: *const RectIIU32, x: u32, y: u32) bool {
        return (((r.min_incl_x <= x) and (x <= r.max_incl_x)) and (r.min_incl_y <= y)) and (y <= r.max_incl_y);
    }

    pub fn containsRect(r: *const RectIIU32, arg_s: RectIIU32) bool {
        var s: RectIIU32 = arg_s;
        return s.equals(r.intersect(s));
    }
};

pub const MoreInformation = struct {
    flavor: u32 = 0,
    w: u32 = 0,
    x: u64 = 0,
    y: u64 = 0,
    z: u64 = 0,

    pub const FLAVOR__IO_REDIRECT = 1;
    pub const FLAVOR__IO_SEEK = 2;
    pub const FLAVOR__METADATA_RAW_PASSTHROUGH = 3;
    pub const FLAVOR__METADATA_RAW_TRANSFORM = 4;
    pub const FLAVOR__METADATA_PARSED = 5;
    pub const METADATA_PARSED__CHRM__WHITE_X = 0;
    pub const METADATA_PARSED__CHRM__WHITE_Y = 1;
    pub const METADATA_PARSED__CHRM__RED_X = 2;
    pub const METADATA_PARSED__CHRM__RED_Y = 3;
    pub const METADATA_PARSED__CHRM__GREEN_X = 4;
    pub const METADATA_PARSED__CHRM__GREEN_Y = 5;
    pub const METADATA_PARSED__CHRM__BLUE_X = 6;
    pub const METADATA_PARSED__CHRM__BLUE_Y = 7;
    pub const METADATA_PARSED__CICP__COLOR_PRIMARIES = 0;
    pub const METADATA_PARSED__CICP__TRANSFER_FUNCTION = 1;
    pub const METADATA_PARSED__CICP__MATRIX_COEFFICIENTS = 2;
    pub const METADATA_PARSED__CICP__VIDEO_FULL_RANGE_FLAG = 3;

    pub fn set(m: *MoreInformation, flavor: u32, w: u32, x: u64, y: u64, z: u64) void {
        m.flavor = flavor;
        m.w = w;
        m.x = x;
        m.y = y;
        m.z = z;
    }

    pub fn ioRedirectFourcc(m: *const MoreInformation) u32 {
        return m.w;
    }

    pub fn ioRedirectRange(m: *const MoreInformation) RangeIEU64 {
        var ret: RangeIEU64 = .{};
        ret.min_incl = m.y;
        ret.max_excl = m.z;
        return ret;
    }

    pub fn ioSeekPosition(m: *const MoreInformation) u64 {
        return m.x;
    }

    pub fn metadataFourcc(m: *const MoreInformation) u32 {
        return m.w;
    }

    pub fn metadataRawPassthroughRange(m: *const MoreInformation) RangeIEU64 {
        var ret: RangeIEU64 = .{};
        ret.min_incl = m.y;
        ret.max_excl = m.z;
        return ret;
    }

    pub fn metadataParsedChrm(m: *const MoreInformation, component: u32) i32 {
        var u: u32 = 0;
        switch (component & 7) {
            0 => {
                u = @as(u32, @truncate(m.x >> 0));
            },
            1 => {
                u = @as(u32, @truncate(m.x >> 24));
            },
            2 => {
                u = @as(u32, @truncate((m.x >> 48) | (m.y << 16)));
            },
            3 => {
                u = @as(u32, @truncate(m.y >> 8));
            },
            4 => {
                u = @as(u32, @truncate(m.y >> 32));
            },
            5 => {
                u = @as(u32, @truncate((m.y >> 56) | (m.z << 8)));
            },
            6 => {
                u = @as(u32, @truncate(m.z >> 16));
            },
            7 => {
                u = @as(u32, @truncate(m.z >> 40));
            },
            else => {},
        }
        return (@as(i32, @bitCast(u << 8))) >> 8;
    }

    pub fn metadataParsedCicp(m: *const MoreInformation, component: u32) u8 {
        const shift: i32 = @as(i32, @bitCast(8 *% (component & 3)));
        return @as(u8, @truncate(m.x >> @intCast(shift)));
    }

    pub fn metadataParsedGama(m: *const MoreInformation) u32 {
        return @as(u32, @truncate(m.x));
    }

    pub fn metadataParsedSrgb(m: *const MoreInformation) u32 {
        return @as(u32, @truncate(m.x & 3));
    }
};

/// The readable range is data[ri..wi]. pos is the absolute offset of
/// data[0], including the bytes discarded by previous compactions.
pub const IoBufferMeta = struct {
    wi: usize = 0,
    ri: usize = 0,
    pos: u64 = 0,
    closed: bool = false,
};

pub const IoBuffer = struct {
    data: []u8 = &.{},
    meta: IoBufferMeta = .{},

    pub inline fn fromSlice(buf: []u8) IoBuffer {
        return sliceU8Writer(buf);
    }

    /// Read-only view of complete input. See sliceU8Reader.
    pub inline fn fromConstSlice(buf: []const u8) IoBuffer {
        return sliceU8Reader(buf, true);
    }

    pub inline fn empty() IoBuffer {
        return .{};
    }

    pub fn isValid(buf: *const IoBuffer) bool {
        return buf.meta.ri <= buf.meta.wi and buf.meta.wi <= buf.data.len;
    }

    pub fn compact(buf: *IoBuffer) usize {
        return buf.compactRetaining(0);
    }

    pub fn compactRetaining(buf: *IoBuffer, history_retain_length: u64) usize {
        const drop = buf.meta.ri - @min(buf.meta.ri, history_retain_length);
        if (drop == 0) return 0;
        const remaining = buf.data[drop..buf.meta.wi];
        @memmove(buf.data[0..remaining.len], remaining);
        buf.meta.pos +|= drop;
        buf.meta.wi = remaining.len;
        buf.meta.ri -= drop;
        return drop;
    }

    pub fn readerLength(buf: *const IoBuffer) usize {
        return buf.meta.wi -% buf.meta.ri;
    }

    pub fn readerPointer(buf: *const IoBuffer) [*]const u8 {
        return buf.data.ptr + buf.meta.ri;
    }

    pub fn readerPosition(buf: *const IoBuffer) u64 {
        return buf.meta.pos +| buf.meta.ri;
    }

    pub fn readerSlice(buf: *const IoBuffer) []const u8 {
        return buf.data[buf.meta.ri..buf.meta.wi];
    }

    pub fn writerLength(buf: *const IoBuffer) usize {
        return buf.data.len -% buf.meta.wi;
    }

    pub fn writerPointer(buf: *const IoBuffer) [*]u8 {
        return buf.data.ptr + buf.meta.wi;
    }

    pub fn writerPosition(buf: *const IoBuffer) u64 {
        return buf.meta.pos +| buf.meta.wi;
    }

    pub fn writerSlice(buf: *const IoBuffer) []u8 {
        return buf.data[buf.meta.wi..];
    }
};

pub const Token = struct {
    repr: u64 = 0,

    pub const LENGTH__MAX_INCL = 0xFFFF;
    pub const VALUE__SHIFT = 17;
    pub const VALUE_EXTENSION__SHIFT = 17;
    pub const VALUE_MAJOR__SHIFT = 42;
    pub const VALUE_MINOR__SHIFT = 17;
    pub const VALUE_BASE_CATEGORY__SHIFT = 38;
    pub const VALUE_BASE_DETAIL__SHIFT = 17;
    pub const CONTINUED__SHIFT = 16;
    pub const LENGTH__SHIFT = 0;
    pub const VALUE_EXTENSION__NUM_BITS = 46;
    pub const VBC__FILLER = 0;
    pub const VBC__STRUCTURE = 1;
    pub const VBC__STRING = 2;
    pub const VBC__UNICODE_CODE_POINT = 3;
    pub const VBC__LITERAL = 4;
    pub const VBC__NUMBER = 5;
    pub const VBC__INLINE_INTEGER_SIGNED = 6;
    pub const VBC__INLINE_INTEGER_UNSIGNED = 7;
    pub const VBD__FILLER__PUNCTUATION = 0x00001;
    pub const VBD__FILLER__COMMENT_BLOCK = 0x00002;
    pub const VBD__FILLER__COMMENT_LINE = 0x00004;
    pub const VBD__FILLER__COMMENT_ANY = 0x00006;
    pub const VBD__STRUCTURE__PUSH = 0x00001;
    pub const VBD__STRUCTURE__POP = 0x00002;
    pub const VBD__STRUCTURE__FROM_NONE = 0x00010;
    pub const VBD__STRUCTURE__FROM_LIST = 0x00020;
    pub const VBD__STRUCTURE__FROM_DICT = 0x00040;
    pub const VBD__STRUCTURE__TO_NONE = 0x01000;
    pub const VBD__STRUCTURE__TO_LIST = 0x02000;
    pub const VBD__STRUCTURE__TO_DICT = 0x04000;
    pub const VBD__STRING__DEFINITELY_UTF_8 = 0x00001;
    pub const VBD__STRING__CHAIN_MUST_BE_UTF_8 = 0x00002;
    pub const VBD__STRING__CHAIN_SHOULD_BE_UTF_8 = 0x00004;
    pub const VBD__STRING__DEFINITELY_ASCII = 0x00010;
    pub const VBD__STRING__CHAIN_MUST_BE_ASCII = 0x00020;
    pub const VBD__STRING__CHAIN_SHOULD_BE_ASCII = 0x00040;
    pub const VBD__STRING__CONVERT_0_DST_1_SRC_DROP = 0x00100;
    pub const VBD__STRING__CONVERT_1_DST_1_SRC_COPY = 0x00200;
    pub const VBD__STRING__CONVERT_1_DST_2_SRC_HEXADECIMAL = 0x00400;
    pub const VBD__STRING__CONVERT_1_DST_4_SRC_BACKSLASH_X = 0x00800;
    pub const VBD__STRING__CONVERT_3_DST_4_SRC_BASE_64_STD = 0x01000;
    pub const VBD__STRING__CONVERT_3_DST_4_SRC_BASE_64_URL = 0x02000;
    pub const VBD__STRING__CONVERT_4_DST_5_SRC_ASCII_85 = 0x04000;
    pub const VBD__STRING__CONVERT_5_DST_8_SRC_BASE_32_HEX = 0x08000;
    pub const VBD__STRING__CONVERT_5_DST_8_SRC_BASE_32_STD = 0x10000;
    pub const VBD__LITERAL__UNDEFINED = 0x00001;
    pub const VBD__LITERAL__NULL = 0x00002;
    pub const VBD__LITERAL__FALSE = 0x00004;
    pub const VBD__LITERAL__TRUE = 0x00008;
    pub const VBD__NUMBER__CONTENT_FLOATING_POINT = 0x00001;
    pub const VBD__NUMBER__CONTENT_INTEGER_SIGNED = 0x00002;
    pub const VBD__NUMBER__CONTENT_INTEGER_UNSIGNED = 0x00004;
    pub const VBD__NUMBER__CONTENT_NEG_INF = 0x00010;
    pub const VBD__NUMBER__CONTENT_POS_INF = 0x00020;
    pub const VBD__NUMBER__CONTENT_NEG_NAN = 0x00040;
    pub const VBD__NUMBER__CONTENT_POS_NAN = 0x00080;
    pub const VBD__NUMBER__FORMAT_BINARY_BIG_ENDIAN = 0x00100;
    pub const VBD__NUMBER__FORMAT_BINARY_LITTLE_ENDIAN = 0x00200;
    pub const VBD__NUMBER__FORMAT_TEXT = 0x00400;
    pub const VBD__NUMBER__FORMAT_IGNORE_FIRST_BYTE = 0x01000;

    pub fn value(t: *const Token) i64 {
        return (@as(i64, @bitCast(t.repr))) >> 17;
    }

    pub fn valueExtension(t: *const Token) i64 {
        return (~(@as(i64, @bitCast(t.repr)))) >> 17;
    }

    pub fn valueMajor(t: *const Token) i64 {
        return (@as(i64, @bitCast(t.repr))) >> 42;
    }

    pub fn valueBaseCategory(t: *const Token) i64 {
        return (@as(i64, @bitCast(t.repr))) >> 38;
    }

    pub fn valueMinor(t: *const Token) u64 {
        return (t.repr >> 17) & 33554431;
    }

    pub fn valueBaseDetail(t: *const Token) u64 {
        return (t.repr >> 17) & 2097151;
    }

    pub fn valueBaseDetailSignExtended(t: *const Token) i64 {
        const u: u64 = t.repr << @intCast(43 - 17);
        return (@as(i64, @bitCast(u))) >> 43;
    }

    pub fn continued(t: *const Token) bool {
        return (t.repr & 65536) != 0;
    }

    pub fn length(t: *const Token) u64 {
        return (t.repr >> 0) & 65535;
    }
};

pub const TokenBufferMeta = struct {
    wi: usize = 0,
    ri: usize = 0,
    pos: u64 = 0,
    closed: bool = false,
};

pub const TokenBuffer = struct {
    data: []Token = &.{},
    meta: TokenBufferMeta = .{},

    pub fn isValid(buf: *const TokenBuffer) bool {
        return buf.meta.ri <= buf.meta.wi and buf.meta.wi <= buf.data.len;
    }

    pub fn compact(buf: *TokenBuffer) usize {
        return buf.compactRetaining(0);
    }

    pub fn compactRetaining(buf: *TokenBuffer, history_retain_length: u64) usize {
        const drop = buf.meta.ri - @min(buf.meta.ri, history_retain_length);
        if (drop == 0) return 0;
        const remaining = buf.data[drop..buf.meta.wi];
        @memmove(buf.data[0..remaining.len], remaining);
        buf.meta.pos +|= drop;
        buf.meta.wi = remaining.len;
        buf.meta.ri -= drop;
        return drop;
    }

    pub fn readerLength(buf: *const TokenBuffer) u64 {
        return buf.meta.wi -% buf.meta.ri;
    }

    pub fn readerPointer(buf: *const TokenBuffer) [*]Token {
        return buf.data.ptr + buf.meta.ri;
    }

    pub fn readerSlice(buf: *const TokenBuffer) []Token {
        return buf.data[buf.meta.ri..buf.meta.wi];
    }

    pub fn readerTokenPosition(buf: *const TokenBuffer) u64 {
        return buf.meta.pos +| buf.meta.ri;
    }

    pub fn writerLength(buf: *const TokenBuffer) u64 {
        return buf.data.len -% buf.meta.wi;
    }

    pub fn writerPointer(buf: *const TokenBuffer) [*]Token {
        return buf.data.ptr + buf.meta.wi;
    }

    pub fn writerSlice(buf: *const TokenBuffer) []Token {
        return buf.data[buf.meta.wi..];
    }

    pub fn writerTokenPosition(buf: *const TokenBuffer) u64 {
        return buf.meta.pos +| buf.meta.wi;
    }
};

pub const PixelFormat = struct {
    repr: u32 = 0,

    pub const NUM_PLANES_MAX = 4;
    pub const NUM_PLANES_MAX_INCL = 4;
    pub const INDEXED__INDEX_PLANE = 0;
    pub const INDEXED__COLOR_PLANE = 3;
    pub const INDEXED__PALETTE_BYTE_LENGTH = 1024;
    pub const INVALID = 0x00000000;
    pub const A = 0x02000008;
    pub const Y = 0x20000008;
    pub const Y_16LE = 0x2000000B;
    pub const Y_16BE = 0x2010000B;
    pub const YA_NONPREMUL = 0x21000088;
    pub const YA_PREMUL = 0x22000088;
    pub const YXXX = 0x30008888;
    pub const YCBCR = 0x40020888;
    pub const YCBCRA_NONPREMUL = 0x41038888;
    pub const YCBCRK = 0x50038888;
    pub const YCOCG = 0x60020888;
    pub const YCOCGA_NONPREMUL = 0x61038888;
    pub const YCOCGK = 0x70038888;
    pub const INDEXED__BGRA_NONPREMUL = 0x81040008;
    pub const INDEXED__BGRA_PREMUL = 0x82040008;
    pub const INDEXED__BGRA_BINARY = 0x83040008;
    pub const BGR_565 = 0x80000565;
    pub const BGR = 0x80000888;
    pub const BGRA_NONPREMUL = 0x81008888;
    pub const BGRA_NONPREMUL_4X16LE = 0x8100BBBB;
    pub const BGRA_PREMUL = 0x82008888;
    pub const BGRA_PREMUL_4X16LE = 0x8200BBBB;
    pub const BGRA_BINARY = 0x83008888;
    pub const BGRX = 0x90008888;
    pub const RGB = 0xA0000888;
    pub const RGBA_NONPREMUL = 0xA1008888;
    pub const RGBA_NONPREMUL_4X16LE = 0xA100BBBB;
    pub const RGBA_PREMUL = 0xA2008888;
    pub const RGBA_PREMUL_4X16LE = 0xA200BBBB;
    pub const RGBA_BINARY = 0xA3008888;
    pub const RGBX = 0xB0008888;
    pub const CMY = 0xC0020888;
    pub const CMYK = 0xD0038888;

    pub fn isValid(f: *const PixelFormat) bool {
        return f.repr != 0;
    }

    pub fn bitsPerPixel(f: *const PixelFormat) u32 {
        if (((f.repr >> 16) & 3) != 0) {
            return 0;
        }
        return ((pixel_format__bits_per_channel[@as(usize, @intCast(15 & (f.repr >> 0)))] +% pixel_format__bits_per_channel[@as(usize, @intCast(15 & (f.repr >> 4)))]) +% pixel_format__bits_per_channel[@as(usize, @intCast(15 & (f.repr >> 8)))]) +% pixel_format__bits_per_channel[@as(usize, @intCast(15 & (f.repr >> 12)))];
    }

    pub fn defaultBackgroundColor(f: *const PixelFormat) u32 {
        return (if ((f.repr & 50331648) == 0) @as(u32, 4278190080) else 0);
    }

    pub fn isDirect(f: *const PixelFormat) bool {
        return ((f.repr >> 18) & 1) == 0;
    }

    pub fn isIndexed(f: *const PixelFormat) bool {
        return ((f.repr >> 18) & 1) != 0;
    }

    pub fn isInterleaved(f: *const PixelFormat) bool {
        return ((f.repr >> 16) & 3) == 0;
    }

    pub fn isPlanar(f: *const PixelFormat) bool {
        return ((f.repr >> 16) & 3) != 0;
    }

    pub fn coloration(f: *const PixelFormat) u32 {
        const n: u32 = f.repr >> 29;
        return (if (n <= 1) n else 3);
    }

    pub fn numPlanes(f: *const PixelFormat) u32 {
        return ((f.repr >> 16) & 3) +% 1;
    }

    pub fn transparency(f: *const PixelFormat) PixelAlphaTransparency {
        return (f.repr >> 24) & 3;
    }
};

pub const PixelSubsampling = struct {
    repr: u32 = 0,

    pub const NONE = 0x00000000;
    pub const @"444" = 0x000000;
    pub const @"440" = 0x010100;
    pub const @"422" = 0x101000;
    pub const @"420" = 0x111100;
    pub const @"411" = 0x303000;
    pub const @"410" = 0x313100;

    pub fn biasX(s: *const PixelSubsampling, plane: u32) u32 {
        const shift: u32 = ((plane & 3) *% 8) +% 6;
        return (s.repr >> @intCast(shift)) & 3;
    }

    pub fn denominatorX(s: *const PixelSubsampling, plane: u32) u32 {
        const shift: u32 = ((plane & 3) *% 8) +% 4;
        return ((s.repr >> @intCast(shift)) & 3) +% 1;
    }

    pub fn biasY(s: *const PixelSubsampling, plane: u32) u32 {
        const shift: u32 = ((plane & 3) *% 8) +% 2;
        return (s.repr >> @intCast(shift)) & 3;
    }

    pub fn denominatorY(s: *const PixelSubsampling, plane: u32) u32 {
        const shift: u32 = ((plane & 3) *% 8) +% 0;
        return ((s.repr >> @intCast(shift)) & 3) +% 1;
    }
};

pub const PixelConfig = struct {
    state: struct {
        pixfmt: PixelFormat = .{},
        pixsub: PixelSubsampling = .{},
        width: u32 = 0,
        height: u32 = 0,
    } = .{},

    pub fn set(c: *PixelConfig, pixfmt_repr: u32, pixsub_repr: u32, p_width: u32, p_height: u32) void {
        if (pixfmt_repr != 0) {
            c.state.pixfmt.repr = pixfmt_repr;
            c.state.pixsub.repr = pixsub_repr;
            c.state.width = p_width;
            c.state.height = p_height;
            return;
        }
        c.state.pixfmt.repr = 0;
        c.state.pixsub.repr = 0;
        c.state.width = 0;
        c.state.height = 0;
    }

    pub fn invalidate(c: *PixelConfig) void {
        c.state.pixfmt.repr = 0;
        c.state.pixsub.repr = 0;
        c.state.width = 0;
        c.state.height = 0;
    }

    pub fn isValid(c: *const PixelConfig) bool {
        return c.state.pixfmt.repr != 0;
    }

    pub fn pixelFormat(c: *const PixelConfig) PixelFormat {
        return c.state.pixfmt;
    }

    pub fn pixelSubsampling(c: *const PixelConfig) PixelSubsampling {
        return c.state.pixsub;
    }

    pub fn bounds(c: *const PixelConfig) RectIEU32 {
        return .{ .max_excl_x = c.state.width, .max_excl_y = c.state.height };
    }

    pub fn width(c: *const PixelConfig) u32 {
        return c.state.width;
    }

    pub fn height(c: *const PixelConfig) u32 {
        return c.state.height;
    }

    pub fn pixbufLen(c: *const PixelConfig) u64 {
        if (c.state.pixfmt.isPlanar()) {
            return 0;
        }
        const bits_per_pixel: u32 = c.state.pixfmt.bitsPerPixel();
        if ((bits_per_pixel == 0) or ((bits_per_pixel % 8) != 0)) {
            return 0;
        }
        const bytes_per_pixel: u64 = @as(u64, bits_per_pixel / 8);
        var n: u64 = (@as(u64, c.state.width)) *% (@as(u64, c.state.height));
        if (n > (18446744073709551615 / bytes_per_pixel)) {
            return 0;
        }
        n *%= bytes_per_pixel;
        if (c.state.pixfmt.isIndexed()) {
            if (n > (18446744073709551615 -% 1024)) {
                return 0;
            }
            n +%= 1024;
        }
        return n;
    }
};

pub const ImageConfig = struct {
    pixcfg: PixelConfig = .{},
    state: struct {
        first_frame_io_position: u64 = 0,
        first_frame_is_opaque: bool = false,
    } = .{},

    pub fn set(c: *ImageConfig, pixfmt_repr: u32, pixsub_repr: u32, width: u32, height: u32, first_frame_io_position: u64, first_frame_is_opaque: bool) void {
        if (pixfmt_repr != 0) {
            c.pixcfg.state.pixfmt.repr = pixfmt_repr;
            c.pixcfg.state.pixsub.repr = pixsub_repr;
            c.pixcfg.state.width = width;
            c.pixcfg.state.height = height;
            c.state.first_frame_io_position = first_frame_io_position;
            c.state.first_frame_is_opaque = first_frame_is_opaque;
            return;
        }
        c.pixcfg.state.pixfmt.repr = 0;
        c.pixcfg.state.pixsub.repr = 0;
        c.pixcfg.state.width = 0;
        c.pixcfg.state.height = 0;
        c.state.first_frame_io_position = 0;
        c.state.first_frame_is_opaque = false;
    }

    pub fn invalidate(c: *ImageConfig) void {
        c.pixcfg.state.pixfmt.repr = 0;
        c.pixcfg.state.pixsub.repr = 0;
        c.pixcfg.state.width = 0;
        c.pixcfg.state.height = 0;
        c.state.first_frame_io_position = 0;
        c.state.first_frame_is_opaque = false;
    }

    pub fn isValid(c: *const ImageConfig) bool {
        return c.pixcfg.isValid();
    }

    pub fn firstFrameIoPosition(c: *const ImageConfig) u64 {
        return c.state.first_frame_io_position;
    }

    pub fn firstFrameIsOpaque(c: *const ImageConfig) bool {
        return @as(i32, @intFromBool(c.state.first_frame_is_opaque)) != 0;
    }
};

pub const FrameConfig = struct {
    state: struct {
        bounds: RectIEU32 = .{},
        duration: Flicks = 0,
        index: u64 = 0,
        io_position: u64 = 0,
        disposal: AnimationDisposal = 0,
        opaque_within_bounds: bool = false,
        overwrite_instead_of_blend: bool = false,
        background_color: ColorU32ArgbPremul = 0,
    } = .{},

    pub fn set(c: *FrameConfig, p_bounds: RectIEU32, p_duration: Flicks, p_index: u64, io_position: u64, p_disposal: AnimationDisposal, opaque_within_bounds: bool, overwrite_instead_of_blend: bool, background_color: ColorU32ArgbPremul) void {
        c.state.bounds = p_bounds;
        c.state.duration = p_duration;
        c.state.index = p_index;
        c.state.io_position = io_position;
        c.state.disposal = p_disposal;
        c.state.opaque_within_bounds = opaque_within_bounds;
        c.state.overwrite_instead_of_blend = overwrite_instead_of_blend;
        c.state.background_color = background_color;
    }

    pub fn bounds(c: *const FrameConfig) RectIEU32 {
        return c.state.bounds;
    }

    pub fn width(c: *const FrameConfig) u32 {
        return c.state.bounds.width();
    }

    pub fn height(c: *const FrameConfig) u32 {
        return c.state.bounds.height();
    }

    pub fn duration(c: *const FrameConfig) Flicks {
        return c.state.duration;
    }

    pub fn index(c: *const FrameConfig) u64 {
        return c.state.index;
    }

    pub fn ioPosition(c: *const FrameConfig) u64 {
        return c.state.io_position;
    }

    pub fn disposal(c: *const FrameConfig) AnimationDisposal {
        return @as(AnimationDisposal, @bitCast(@as(i8, @truncate(@as(i32, c.state.disposal)))));
    }

    pub fn opaqueWithinBounds(c: *const FrameConfig) bool {
        return c.state.opaque_within_bounds;
    }

    pub fn overwriteInsteadOfBlend(c: *const FrameConfig) bool {
        return c.state.overwrite_instead_of_blend;
    }

    pub fn backgroundColor(c: *const FrameConfig) ColorU32ArgbPremul {
        return c.state.background_color;
    }
};

pub const PixelBuffer = struct {
    pixcfg: PixelConfig = .{},
    state: struct {
        planes: [4]TableU8 = @splat(.{}),
    } = .{},

    pub fn setInterleaved(pb: *PixelBuffer, pixcfg: *const PixelConfig, primary_memory: TableU8, palette_memory: []u8) Status {
        pb.* = .{};
        if (pixcfg.state.pixfmt.isPlanar()) {
            return Status.error_bad_argument;
        }
        if (pixcfg.state.pixfmt.isIndexed() and (palette_memory.len < 1024)) {
            return Status.error_bad_argument_length_too_short;
        }
        const bits_per_pixel: u32 = pixcfg.state.pixfmt.bitsPerPixel();
        if ((bits_per_pixel == 0) or ((bits_per_pixel % 8) != 0)) {
            return Status.error_unsupported_option;
        }
        const bytes_per_pixel: u64 = @as(u64, bits_per_pixel / 8);
        const width_in_bytes: u64 = (@as(u64, pixcfg.state.width)) *% bytes_per_pixel;
        if ((width_in_bytes > primary_memory.width) or (@as(usize, @intCast(pixcfg.state.height)) > primary_memory.height)) {
            return Status.error_bad_argument;
        }
        pb.pixcfg = pixcfg.*;
        pb.state.planes[0] = primary_memory;
        if (pixcfg.state.pixfmt.isIndexed()) {
            const tab: *TableU8 = &pb.state.planes[3];
            tab.ptr = palette_memory.ptr;
            tab.width = 1024;
            tab.height = 1;
            tab.stride = 1024;
        }
        return Status.ok;
    }

    pub fn setFromSlice(pb: *PixelBuffer, pixcfg: *const PixelConfig, pixbuf_memory: []u8) Status {
        pb.* = .{};
        if (pixcfg.state.pixfmt.isPlanar()) {
            return Status.error_unsupported_option;
        }
        const bits_per_pixel: u32 = pixcfg.state.pixfmt.bitsPerPixel();
        if ((bits_per_pixel == 0) or ((bits_per_pixel % 8) != 0)) {
            return Status.error_unsupported_option;
        }
        const bytes_per_pixel: u64 = @as(u64, bits_per_pixel / 8);
        var ptr: [*]u8 = pixbuf_memory.ptr;
        var len: u64 = pixbuf_memory.len;
        if (pixcfg.state.pixfmt.isIndexed()) {
            if (len < 1024) {
                return Status.error_bad_argument_length_too_short;
            }
            const tab: *TableU8 = &pb.state.planes[3];
            tab.ptr = ptr;
            tab.width = 1024;
            tab.height = 1;
            tab.stride = 1024;
            ptr += 1024;
            len -%= 1024;
        }
        var wh: u64 = (@as(u64, pixcfg.state.width)) *% (@as(u64, pixcfg.state.height));
        var width: usize = @as(usize, @intCast(pixcfg.state.width));
        if ((wh > (18446744073709551615 / bytes_per_pixel)) or (width > (18446744073709551615 / bytes_per_pixel))) {
            return Status.error_bad_argument;
        }
        wh *%= bytes_per_pixel;
        width = std.math.mul(usize, width, @intCast(bytes_per_pixel)) catch return Status.error_bad_argument;
        if (wh > len) {
            return Status.error_bad_argument_length_too_short;
        }
        pb.pixcfg = pixcfg.*;
        const tab_1: *TableU8 = &pb.state.planes[0];
        tab_1.ptr = ptr;
        tab_1.width = width;
        tab_1.height = @as(usize, @intCast(pixcfg.state.height));
        tab_1.stride = width;
        return Status.ok;
    }

    pub fn palette(pb: *PixelBuffer) []u8 {
        if (pb.pixcfg.state.pixfmt.isIndexed()) {
            const tab: *TableU8 = &pb.state.planes[3];
            if ((tab.width == 1024) and (tab.height == 1)) {
                return tab.ptr[0..1024];
            }
        }
        return &.{};
    }

    pub fn paletteOrElse(pb: *PixelBuffer, fallback: []u8) []u8 {
        if (pb.pixcfg.state.pixfmt.isIndexed()) {
            const tab: *TableU8 = &pb.state.planes[3];
            if ((tab.width == 1024) and (tab.height == 1)) {
                return tab.ptr[0..1024];
            }
        }
        return fallback;
    }

    pub fn pixelFormat(pb: *const PixelBuffer) PixelFormat {
        return pb.pixcfg.state.pixfmt;
    }

    pub fn plane(pb: *PixelBuffer, p: u32) TableU8 {
        if (p < 4) {
            return pb.state.planes[@intCast(p)];
        }
        var ret: TableU8 = .{};
        ret.ptr = emptyMutPtr(u8);
        ret.width = 0;
        ret.height = 0;
        ret.stride = 0;
        return ret;
    }

    pub fn colorU32ArgbPremulAt(pb: *const PixelBuffer, x: u32, y: u32) ColorU32ArgbPremul {
        if ((x >= pb.pixcfg.state.width) or (y >= pb.pixcfg.state.height)) {
            return 0;
        }
        if (pb.pixcfg.state.pixfmt.isPlanar()) {
            return 0;
        }
        const stride: usize = pb.state.planes[0].stride;
        const row: [*]const u8 = pb.state.planes[0].ptr + (stride *% (@as(usize, @intCast(y))));
        switch (pb.pixcfg.state.pixfmt.repr) {
            2181073032, 2197850248 => {
                return peekU32LE(row + (4 *% (@as(usize, @intCast(x)))));
            },
            2181300232, 2198077448 => {
                {
                    const palette_1: [*]u8 = pb.state.planes[3].ptr;
                    return peekU32LE(palette_1 + (4 *% (@as(usize, @intCast(row[@intCast(x)])))));
                }
            },
            536870920 => {
                return 4278190080 | (65793 *% (@as(u32, row[@intCast(x)])));
            },
            536870923 => {
                return 4278190080 | (65793 *% (@as(u32, row[@as(usize, @intCast((2 *% x) +% 1))])));
            },
            537919499 => {
                return 4278190080 | (65793 *% (@as(u32, row[@as(usize, @intCast((2 *% x) +% 0))])));
            },
            553648264 => {
                return color.colorU32ArgbNonpremulAsColorU32ArgbPremul(((@as(u32, row[@as(usize, @intCast((2 *% x) +% 1))])) << 24) | ((@as(u32, row[@as(usize, @intCast((2 *% x) +% 0))])) *% 65793));
            },
            2164523016 => {
                {
                    const palette_2: [*]u8 = pb.state.planes[3].ptr;
                    return color.colorU32ArgbNonpremulAsColorU32ArgbPremul(peekU32LE(palette_2 + (4 *% (@as(usize, @intCast(row[@intCast(x)]))))));
                }
            },
            2147485029 => {
                return color.colorU16Rgb565AsColorU32ArgbPremul(peekU16LE(row + (2 *% (@as(usize, @intCast(x))))));
            },
            2147485832 => {
                return 4278190080 | peekU24LE(row + (3 *% (@as(usize, @intCast(x)))));
            },
            2164295816 => {
                return color.colorU32ArgbNonpremulAsColorU32ArgbPremul(peekU32LE(row + (4 *% (@as(usize, @intCast(x))))));
            },
            2164308923 => {
                return color.colorU64ArgbNonpremulAsColorU32ArgbPremul(peekU64LE(row + (8 *% (@as(usize, @intCast(x))))));
            },
            2181086139 => {
                return color.colorU64AsColorU32(peekU64LE(row + (8 *% (@as(usize, @intCast(x))))));
            },
            2415954056 => {
                return 4278190080 | peekU32LE(row + (4 *% (@as(usize, @intCast(x)))));
            },
            2684356744 => {
                return 4278190080 | peekU24BE(row + (3 *% (@as(usize, @intCast(x)))));
            },
            2701166728 => {
                return color.colorSwapU32ArgbAbgr(color.colorU32ArgbNonpremulAsColorU32ArgbPremul(peekU32LE(row + (4 *% (@as(usize, @intCast(x)))))));
            },
            2717943944, 2734721160 => {
                return color.colorSwapU32ArgbAbgr(peekU32LE(row + (4 *% (@as(usize, @intCast(x))))));
            },
            2952824968 => {
                return color.colorSwapU32ArgbAbgr(4278190080 | peekU32LE(row + (4 *% (@as(usize, @intCast(x))))));
            },
            else => {},
        }
        return 0;
    }

    pub fn setColorU32ArgbPremulAt(pb: *PixelBuffer, x: u32, y: u32, p_color: ColorU32ArgbPremul) Status {
        if ((x >= pb.pixcfg.state.width) or (y >= pb.pixcfg.state.height)) {
            return Status.error_bad_argument;
        }
        if (pb.pixcfg.state.pixfmt.isPlanar()) {
            return Status.error_unsupported_option;
        }
        const stride: usize = pb.state.planes[0].stride;
        const row: [*]u8 = pb.state.planes[0].ptr + (stride *% (@as(usize, @intCast(y))));
        switch (pb.pixcfg.state.pixfmt.repr) {
            2181073032, 2415954056 => {
                pokeU32LE((row + (4 *% (@as(usize, @intCast(x))))), p_color);
            },
            536870920 => {
                pokeU8((row + (@as(usize, @intCast(x)))), color.colorU32ArgbPremulAsColorU8Gray(p_color));
            },
            536870923 => {
                pokeU16LE((row + (2 *% (@as(usize, @intCast(x))))), color.colorU32ArgbPremulAsColorU16Gray(p_color));
            },
            537919499 => {
                pokeU16BE((row + (2 *% (@as(usize, @intCast(x))))), color.colorU32ArgbPremulAsColorU16Gray(p_color));
            },
            553648264 => {
                pokeU16LE((row + (2 *% (@as(usize, @intCast(x))))), color.colorU32ArgbPremulAsColorU16AlphaGrayNonpremul(p_color));
            },
            2164523016, 2181300232, 2198077448 => {
                pokeU8((row + (@as(usize, @intCast(x)))), color.pixelPaletteClosestElement(pb.palette(), pb.pixcfg.state.pixfmt, p_color));
            },
            2147485029 => {
                pokeU16LE((row + (2 *% (@as(usize, @intCast(x))))), color.colorU32ArgbPremulAsColorU16Rgb565(p_color));
            },
            2147485832 => {
                pokeU24LE((row + (3 *% (@as(usize, @intCast(x))))), p_color);
            },
            2164295816 => {
                pokeU32LE((row + (4 *% (@as(usize, @intCast(x))))), color.colorU32ArgbPremulAsColorU32ArgbNonpremul(p_color));
            },
            2164308923 => {
                pokeU64LE((row + (8 *% (@as(usize, @intCast(x))))), color.colorU32ArgbPremulAsColorU64ArgbNonpremul(p_color));
            },
            2181086139 => {
                pokeU64LE((row + (8 *% (@as(usize, @intCast(x))))), color.colorU32AsColorU64(p_color));
            },
            2197850248 => {
                pokeU32LE((row + (4 *% (@as(usize, @intCast(x))))), (if ((p_color >> 31) != 0) (p_color | 4278190080) else 0));
            },
            2684356744 => {
                pokeU24LE((row + (3 *% (@as(usize, @intCast(x))))), color.colorSwapU32ArgbAbgr(p_color));
            },
            2701166728 => {
                pokeU32LE((row + (4 *% (@as(usize, @intCast(x))))), color.colorU32ArgbPremulAsColorU32ArgbNonpremul(color.colorSwapU32ArgbAbgr(p_color)));
            },
            2717943944, 2952824968 => {
                pokeU32LE((row + (4 *% (@as(usize, @intCast(x))))), color.colorSwapU32ArgbAbgr(p_color));
            },
            else => {
                return Status.error_unsupported_option;
            },
        }
        return Status.ok;
    }

    pub fn setColorU32ArgbNonpremulAt(pb: *PixelBuffer, x: u32, y: u32, p_color: ColorU32ArgbNonpremul) Status {
        if ((x >= pb.pixcfg.state.width) or (y >= pb.pixcfg.state.height)) {
            return Status.error_bad_argument;
        }
        if (pb.pixcfg.state.pixfmt.isPlanar()) {
            return Status.error_unsupported_option;
        }
        const stride: usize = pb.state.planes[0].stride;
        const row: [*]u8 = pb.state.planes[0].ptr + (stride *% (@as(usize, @intCast(y))));
        switch (pb.pixcfg.state.pixfmt.repr) {
            2181073032, 2415954056 => {
                pokeU32LE((row + (4 *% (@as(usize, @intCast(x))))), color.colorU32ArgbNonpremulAsColorU32ArgbPremul(p_color));
            },
            536870920 => {
                pokeU8((row + (@as(usize, @intCast(x)))), color.colorU32ArgbPremulAsColorU8Gray(color.colorU32ArgbNonpremulAsColorU32ArgbPremul(p_color)));
            },
            536870923 => {
                pokeU16LE((row + (2 *% (@as(usize, @intCast(x))))), color.colorU32ArgbPremulAsColorU16Gray(color.colorU32ArgbNonpremulAsColorU32ArgbPremul(p_color)));
            },
            537919499 => {
                pokeU16BE((row + (2 *% (@as(usize, @intCast(x))))), color.colorU32ArgbPremulAsColorU16Gray(color.colorU32ArgbNonpremulAsColorU32ArgbPremul(p_color)));
            },
            553648264 => {
                pokeU8((row + (2 *% (@as(usize, @intCast(x))))), color.colorU32ArgbPremulAsColorU8Gray(p_color | 4278190080));
                pokeU8(((row + (2 *% (@as(usize, @intCast(x))))) + 1), @as(u8, @truncate(p_color >> 24)));
            },
            2164523016, 2181300232, 2198077448 => {
                pokeU8((row + (@as(usize, @intCast(x)))), color.pixelPaletteClosestElement(pb.palette(), pb.pixcfg.state.pixfmt, color.colorU32ArgbNonpremulAsColorU32ArgbPremul(p_color)));
            },
            2147485029 => {
                pokeU16LE((row + (2 *% (@as(usize, @intCast(x))))), color.colorU32ArgbPremulAsColorU16Rgb565(color.colorU32ArgbNonpremulAsColorU32ArgbPremul(p_color)));
            },
            2147485832 => {
                pokeU24LE((row + (3 *% (@as(usize, @intCast(x))))), color.colorU32ArgbNonpremulAsColorU32ArgbPremul(p_color));
            },
            2164295816 => {
                pokeU32LE((row + (4 *% (@as(usize, @intCast(x))))), p_color);
            },
            2164308923 => {
                pokeU64LE((row + (8 *% (@as(usize, @intCast(x))))), color.colorU32AsColorU64(p_color));
            },
            2181086139 => {
                pokeU64LE((row + (8 *% (@as(usize, @intCast(x))))), color.colorU64ArgbNonpremulAsColorU64ArgbPremul(color.colorU32AsColorU64(p_color)));
            },
            2197850248 => {
                pokeU32LE((row + (4 *% (@as(usize, @intCast(x))))), (if ((p_color >> 31) != 0) (color.colorU32ArgbNonpremulAsColorU32ArgbPremul(p_color) | 4278190080) else 0));
            },
            2684356744 => {
                pokeU24LE((row + (3 *% (@as(usize, @intCast(x))))), color.colorSwapU32ArgbAbgr(color.colorU32ArgbNonpremulAsColorU32ArgbPremul(p_color)));
            },
            2701166728 => {
                pokeU32LE((row + (4 *% (@as(usize, @intCast(x))))), color.colorSwapU32ArgbAbgr(p_color));
            },
            2717943944, 2952824968 => {
                pokeU32LE((row + (4 *% (@as(usize, @intCast(x))))), color.colorSwapU32ArgbAbgr(color.colorU32ArgbNonpremulAsColorU32ArgbPremul(p_color)));
            },
            else => {
                return Status.error_unsupported_option;
            },
        }
        return Status.ok;
    }

    pub fn compositeColorU32NonpremulAt(pb: *PixelBuffer, x: u32, y: u32, p_color: ColorU32ArgbNonpremul) Status {
        if ((x >= pb.pixcfg.state.width) or (y >= pb.pixcfg.state.height)) {
            return Status.error_bad_argument;
        }
        if (pb.pixcfg.state.pixfmt.isPlanar()) {
            return Status.error_unsupported_option;
        }
        const stride: usize = pb.state.planes[0].stride;
        const row: [*]u8 = pb.state.planes[0].ptr + (stride *% (@as(usize, @intCast(y))));
        switch (pb.pixcfg.state.pixfmt.repr) {
            2181073032 => __swp_1: {
                {
                    const ptr: [*]u8 = row + (4 *% (@as(usize, @intCast(x))));
                    var dst: u32 = peekU32LE(ptr);
                    dst = privCompositePremulNonpremulU32Axxx(dst, p_color);
                    pokeU32LE(ptr, dst);
                    break :__swp_1;
                }
            },
            2415954056 => __swp_2: {
                {
                    const ptr_1: [*]u8 = row + (4 *% (@as(usize, @intCast(x))));
                    var dst_1: u32 = peekU32LE(ptr_1) | 4278190080;
                    dst_1 = privCompositePremulNonpremulU32Axxx(dst_1, p_color);
                    pokeU32LE(ptr_1, dst_1);
                    break :__swp_2;
                }
            },
            536870920 => __swp_3: {
                {
                    const ptr_2: [*]u8 = row + (@as(usize, @intCast(x)));
                    var dst_2: u32 = 4278190080 | (65793 *% (@as(u32, ptr_2[0])));
                    dst_2 = privCompositePremulNonpremulU32Axxx(dst_2, p_color);
                    ptr_2[0] = @as(u8, @truncate(dst_2));
                    break :__swp_3;
                }
            },
            536870923 => __swp_4: {
                {
                    const ptr_3: [*]u8 = row + (2 *% (@as(usize, @intCast(x))));
                    var dst_3: u64 = 18446462598732840960 | (4295032833 *% (@as(u64, peekU16LE(ptr_3))));
                    dst_3 = privCompositePremulNonpremulU64Axxx(dst_3, color.colorU32AsColorU64(p_color));
                    pokeU16LE(ptr_3, @as(u16, @truncate(dst_3)));
                    break :__swp_4;
                }
            },
            537919499 => __swp_5: {
                {
                    const ptr_4: [*]u8 = row + (2 *% (@as(usize, @intCast(x))));
                    var dst_4: u64 = 18446462598732840960 | (4295032833 *% (@as(u64, peekU16BE(ptr_4))));
                    dst_4 = privCompositePremulNonpremulU64Axxx(dst_4, color.colorU32AsColorU64(p_color));
                    pokeU16BE(ptr_4, @as(u16, @truncate(dst_4)));
                    break :__swp_5;
                }
            },
            553648264 => __swp_6: {
                {
                    const ptr_5: [*]u8 = row + (2 *% (@as(usize, @intCast(x))));
                    var dst_5: u32 = ((@as(u32, ptr_5[1])) << 24) | ((@as(u32, ptr_5[0])) *% 65793);
                    dst_5 = privCompositeNonpremulNonpremulU32Axxx(dst_5, p_color);
                    ptr_5[0] = color.colorU32ArgbPremulAsColorU8Gray(dst_5 | 4278190080);
                    ptr_5[1] = @as(u8, @truncate(dst_5 >> 24));
                    break :__swp_6;
                }
            },
            2164523016 => __swp_7: {
                {
                    const palette_1: []u8 = pb.palette();
                    if (palette_1.len != 0) {
                        var dst_6: u32 = peekU32LE(palette_1.ptr + (4 *% (@as(usize, @intCast(row[@intCast(x)])))));
                        dst_6 = privCompositeNonpremulNonpremulU32Axxx(dst_6, p_color);
                        row[@intCast(x)] = color.pixelPaletteClosestElement(pb.palette(), pb.pixcfg.state.pixfmt, color.colorU32ArgbNonpremulAsColorU32ArgbPremul(dst_6));
                    }
                    break :__swp_7;
                }
            },
            2181300232, 2198077448 => __swp_8: {
                {
                    const palette_2: []u8 = pb.palette();
                    if (palette_2.len != 0) {
                        var dst_7: u32 = peekU32LE(palette_2.ptr + (4 *% (@as(usize, @intCast(row[@intCast(x)])))));
                        dst_7 = privCompositePremulNonpremulU32Axxx(dst_7, p_color);
                        row[@intCast(x)] = color.pixelPaletteClosestElement(pb.palette(), pb.pixcfg.state.pixfmt, dst_7);
                    }
                    break :__swp_8;
                }
            },
            2147485029 => __swp_9: {
                {
                    const ptr_6: [*]u8 = row + (2 *% (@as(usize, @intCast(x))));
                    var dst_8: u32 = color.colorU16Rgb565AsColorU32ArgbPremul(peekU16LE(ptr_6));
                    dst_8 = privCompositePremulNonpremulU32Axxx(dst_8, p_color);
                    pokeU16LE(ptr_6, color.colorU32ArgbPremulAsColorU16Rgb565(dst_8));
                    break :__swp_9;
                }
            },
            2147485832 => __swp_10: {
                {
                    const ptr_7: [*]u8 = row + (3 *% (@as(usize, @intCast(x))));
                    var dst_9: u32 = 4278190080 | peekU24LE(ptr_7);
                    dst_9 = privCompositePremulNonpremulU32Axxx(dst_9, p_color);
                    pokeU24LE(ptr_7, dst_9);
                    break :__swp_10;
                }
            },
            2164295816 => __swp_11: {
                {
                    const ptr_8: [*]u8 = row + (4 *% (@as(usize, @intCast(x))));
                    var dst_10: u32 = peekU32LE(ptr_8);
                    dst_10 = privCompositeNonpremulNonpremulU32Axxx(dst_10, p_color);
                    pokeU32LE(ptr_8, dst_10);
                    break :__swp_11;
                }
            },
            2164308923 => __swp_12: {
                {
                    const ptr_9: [*]u8 = row + (8 *% (@as(usize, @intCast(x))));
                    var dst_11: u64 = peekU64LE(ptr_9);
                    dst_11 = privCompositeNonpremulNonpremulU64Axxx(dst_11, color.colorU32AsColorU64(p_color));
                    pokeU64LE(ptr_9, dst_11);
                    break :__swp_12;
                }
            },
            2181086139 => __swp_13: {
                {
                    const ptr_10: [*]u8 = row + (8 *% (@as(usize, @intCast(x))));
                    var dst_12: u64 = peekU64LE(ptr_10);
                    dst_12 = privCompositePremulNonpremulU64Axxx(dst_12, color.colorU32AsColorU64(p_color));
                    pokeU64LE(ptr_10, dst_12);
                    break :__swp_13;
                }
            },
            2197850248 => __swp_14: {
                {
                    const ptr_11: [*]u8 = row + (4 *% (@as(usize, @intCast(x))));
                    var dst_13: u32 = peekU32LE(ptr_11);
                    if (dst_13 != 0) {
                        dst_13 = privCompositePremulNonpremulU32Axxx(dst_13, p_color);
                    } else if ((p_color >> 31) != 0) {
                        dst_13 = color.colorU32ArgbNonpremulAsColorU32ArgbPremul(p_color) | 4278190080;
                    }
                    pokeU32LE(ptr_11, dst_13);
                    break :__swp_14;
                }
            },
            2684356744 => __swp_15: {
                {
                    const ptr_12: [*]u8 = row + (3 *% (@as(usize, @intCast(x))));
                    var dst_14: u32 = 4278190080 | peekU24LE(ptr_12);
                    dst_14 = privCompositePremulNonpremulU32Axxx(dst_14, color.colorSwapU32ArgbAbgr(p_color));
                    pokeU24LE(ptr_12, dst_14);
                    break :__swp_15;
                }
            },
            2701166728 => __swp_16: {
                {
                    const ptr_13: [*]u8 = row + (4 *% (@as(usize, @intCast(x))));
                    var dst_15: u32 = peekU32LE(ptr_13);
                    dst_15 = privCompositeNonpremulNonpremulU32Axxx(dst_15, color.colorSwapU32ArgbAbgr(p_color));
                    pokeU32LE(ptr_13, dst_15);
                    break :__swp_16;
                }
            },
            2717943944 => __swp_17: {
                {
                    const ptr_14: [*]u8 = row + (4 *% (@as(usize, @intCast(x))));
                    var dst_16: u32 = peekU32LE(ptr_14);
                    dst_16 = privCompositePremulNonpremulU32Axxx(dst_16, color.colorSwapU32ArgbAbgr(p_color));
                    pokeU32LE(ptr_14, dst_16);
                    break :__swp_17;
                }
            },
            2952824968 => __swp_18: {
                {
                    const ptr_15: [*]u8 = row + (4 *% (@as(usize, @intCast(x))));
                    var dst_17: u32 = peekU32LE(ptr_15) | 4278190080;
                    dst_17 = privCompositePremulNonpremulU32Axxx(dst_17, color.colorSwapU32ArgbAbgr(p_color));
                    pokeU32LE(ptr_15, dst_17);
                    break :__swp_18;
                }
            },
            else => {
                return Status.error_unsupported_option;
            },
        }
        return Status.ok;
    }

    pub fn setColorU32ArgbPremulFillRect(pb: *PixelBuffer, rect: RectIEU32, p_color: ColorU32ArgbPremul) Status {
        var bounds: RectIEU32 = pb.pixcfg.bounds();
        if (!bounds.containsRect(rect)) {
            return Status.error_bad_argument;
        }
        if (pb.pixcfg.state.pixfmt.isPlanar()) {
            return Status.error_unsupported_option;
        }
        switch (pb.pixcfg.state.pixfmt.repr) {
            2181073032, 2415954056 => {
                privPixelBufferSetColorU32FillRectXxxx(pb, rect, p_color);
                return Status.ok;
            },
            2147485029 => {
                privPixelBufferSetColorU32FillRectXx(pb, rect, color.colorU32ArgbPremulAsColorU16Rgb565(p_color));
                return Status.ok;
            },
            2147485832 => {
                privPixelBufferSetColorU32FillRectXxx(pb, rect, p_color);
                return Status.ok;
            },
            2164295816 => {
                privPixelBufferSetColorU32FillRectXxxx(pb, rect, color.colorU32ArgbPremulAsColorU32ArgbNonpremul(p_color));
                return Status.ok;
            },
            2164308923 => {
                privPixelBufferSetColorU32FillRectXxxxxxxx(pb, rect, color.colorU32ArgbPremulAsColorU64ArgbNonpremul(p_color));
                return Status.ok;
            },
            2701166728 => {
                privPixelBufferSetColorU32FillRectXxxx(pb, rect, color.colorU32ArgbPremulAsColorU32ArgbNonpremul(color.colorSwapU32ArgbAbgr(p_color)));
                return Status.ok;
            },
            2717943944, 2952824968 => {
                privPixelBufferSetColorU32FillRectXxxx(pb, rect, color.colorSwapU32ArgbAbgr(p_color));
                return Status.ok;
            },
            else => {},
        }
        var y: u32 = 0;
        {
            y = rect.min_incl_y;
            while (y < rect.max_excl_y) : (y +%= 1) {
                var x: u32 = 0;
                {
                    x = rect.min_incl_x;
                    while (x < rect.max_excl_x) : (x +%= 1) {
                        _ = pb.setColorU32ArgbPremulAt(x, y, p_color);
                    }
                }
            }
        }
        return Status.ok;
    }

    pub fn isOpaque(pb: *const PixelBuffer) bool {
        const w: u32 = pb.pixcfg.state.width;
        const h: u32 = pb.pixcfg.state.height;
        if ((w <= 0) or (h <= 0)) {
            return true;
        }
        const p: *const TableU8 = &pb.state.planes[0];
        switch (pb.pixcfg.state.pixfmt.repr) {
            2164295816, 2181073032, 2197850248, 2701166728, 2717943944, 2734721160 => {
                {
                    {
                        var y: u32 = 0;
                        while (y < h) : (y +%= 1) {
                            const row: [*]const u8 = p.ptr + (p.stride *% @as(usize, @intCast(y)));
                            {
                                var x: u32 = 0;
                                while (x < w) : (x +%= 1) {
                                    if (@as(i32, row[(4 *% @as(usize, @intCast(x))) +% 3]) != 255) {
                                        return false;
                                    }
                                }
                            }
                        }
                    }
                    return true;
                }
            },
            2164308923 => {
                {
                    {
                        var y_1: u32 = 0;
                        while (y_1 < h) : (y_1 +%= 1) {
                            const row_1: [*]const u8 = p.ptr + (p.stride *% @as(usize, @intCast(y_1)));
                            {
                                var x_1: u32 = 0;
                                while (x_1 < w) : (x_1 +%= 1) {
                                    if ((@as(i32, row_1[(8 *% @as(usize, @intCast(x_1))) +% 6]) != 255) or (@as(i32, row_1[(8 *% @as(usize, @intCast(x_1))) +% 7]) != 255)) {
                                        return false;
                                    }
                                }
                            }
                        }
                    }
                    return true;
                }
            },
            553648264 => {
                {
                    {
                        var y_2: u32 = 0;
                        while (y_2 < h) : (y_2 +%= 1) {
                            const row_2: [*]const u8 = p.ptr + (p.stride *% @as(usize, @intCast(y_2)));
                            {
                                var x_2: u32 = 0;
                                while (x_2 < w) : (x_2 +%= 1) {
                                    if (@as(i32, row_2[(2 *% @as(usize, @intCast(x_2))) +% 1]) != 255) {
                                        return false;
                                    }
                                }
                            }
                        }
                    }
                    return true;
                }
            },
            2181300232, 2198077448, 2164523016 => {
                {
                    const palette_1: [*]const u8 = pb.state.planes[3].ptr;
                    {
                        var i: u32 = 0;
                        while (true) : (i +%= 1) {
                            if (i >= 256) {
                                return true;
                            } else if (@as(i32, palette_1[(4 *% @as(usize, @intCast(i))) +% 3]) != 255) {
                                break;
                            }
                        }
                    }
                    {
                        var y_3: u32 = 0;
                        while (y_3 < h) : (y_3 +%= 1) {
                            const row_3: [*]const u8 = p.ptr + (p.stride *% @as(usize, @intCast(y_3)));
                            {
                                var x_3: u32 = 0;
                                while (x_3 < w) : (x_3 +%= 1) {
                                    if (@as(i32, palette_1[(4 *% @as(usize, @intCast(row_3[@intCast(x_3)]))) +% 3]) != 255) {
                                        return false;
                                    }
                                }
                            }
                        }
                    }
                    return true;
                }
            },
            else => {},
        }
        return false;
    }
};

pub const DecodeFrameOptions = struct {
    state: struct {
        reserved: u8 = 0,
    } = .{},
};

pub const PixelSwizzler = struct {
    state: struct {
        func: ?PixelSwizzlerFunc = null,
        transparent_black_func: ?PixelSwizzlerTransparentBlackFunc = null,
        dst_pixfmt_bytes_per_pixel: u32 = 0,
        src_pixfmt_bytes_per_pixel: u32 = 0,
    } = .{},

    pub fn prepare(p: *PixelSwizzler, arg_dst_pixfmt: PixelFormat, dst_palette: []u8, arg_src_pixfmt: PixelFormat, src_palette: []u8, blend: PixelBlend) Status {
        var dst_pixfmt: PixelFormat = arg_dst_pixfmt;
        var src_pixfmt: PixelFormat = arg_src_pixfmt;
        p.state.func = null;
        p.state.transparent_black_func = null;
        p.state.dst_pixfmt_bytes_per_pixel = 0;
        p.state.src_pixfmt_bytes_per_pixel = 0;
        var func: ?PixelSwizzlerFunc = null;
        var transparent_black_func: ?PixelSwizzlerTransparentBlackFunc = null;
        const dst_pixfmt_bits_per_pixel: u32 = dst_pixfmt.bitsPerPixel();
        if ((dst_pixfmt_bits_per_pixel == 0) or ((dst_pixfmt_bits_per_pixel & 7) != 0)) {
            return Status.error_unsupported_pixel_swizzler_option;
        }
        const src_pixfmt_bits_per_pixel: u32 = src_pixfmt.bitsPerPixel();
        if ((src_pixfmt_bits_per_pixel == 0) or ((src_pixfmt_bits_per_pixel & 7) != 0)) {
            return Status.error_unsupported_pixel_swizzler_option;
        }
        switch (@as(i32, blend)) {
            0 => {
                transparent_black_func = privSwizzleTransparentBlackSrc;
            },
            1 => {
                transparent_black_func = privSwizzleTransparentBlackSrcOver;
            },
            else => {},
        }
        switch (src_pixfmt.repr) {
            536870920 => {
                func = privPixelSwizzlerPrepareY(p, dst_pixfmt, dst_palette, src_palette, blend);
            },
            537919499 => {
                func = privPixelSwizzlerPrepareY16be(p, dst_pixfmt, dst_palette, src_palette, blend);
            },
            536870923 => {
                func = privPixelSwizzlerPrepareY16le(p, dst_pixfmt, dst_palette, src_palette, blend);
            },
            553648264 => {
                func = privPixelSwizzlerPrepareYaNonpremul(p, dst_pixfmt, dst_palette, src_palette, blend);
            },
            2164523016 => {
                func = privPixelSwizzlerPrepareIndexedBgraNonpremul(p, dst_pixfmt, dst_palette, src_palette, blend);
            },
            2198077448 => {
                func = privPixelSwizzlerPrepareIndexedBgraBinary(p, dst_pixfmt, dst_palette, src_palette, blend);
            },
            2147485029 => {
                func = privPixelSwizzlerPrepareBgr565(p, dst_pixfmt, dst_palette, src_palette, blend);
            },
            2147485832 => {
                func = privPixelSwizzlerPrepareBgr(p, dst_pixfmt, dst_palette, src_palette, blend);
            },
            2164295816 => {
                func = privPixelSwizzlerPrepareBgraNonpremul(p, dst_pixfmt, dst_palette, src_palette, blend);
            },
            2164308923 => {
                func = privPixelSwizzlerPrepareBgraNonpremul4x16le(p, dst_pixfmt, dst_palette, src_palette, blend);
            },
            2181073032 => {
                func = privPixelSwizzlerPrepareBgraPremul(p, dst_pixfmt, dst_palette, src_palette, blend);
            },
            2181086139 => {
                func = privPixelSwizzlerPrepareBgraPremul4x16le(p, dst_pixfmt, dst_palette, src_palette, blend);
            },
            2197850248 => {
                func = privPixelSwizzlerPrepareBgraBinary(p, dst_pixfmt, dst_palette, src_palette, blend);
            },
            2415954056 => {
                func = privPixelSwizzlerPrepareBgrx(p, dst_pixfmt, dst_palette, src_palette, blend);
            },
            2684356744 => {
                func = privPixelSwizzlerPrepareRgb(p, dst_pixfmt, dst_palette, src_palette, blend);
            },
            2701166728 => {
                func = privPixelSwizzlerPrepareRgbaNonpremul(p, dst_pixfmt, dst_palette, src_palette, blend);
            },
            2717943944 => {
                func = privPixelSwizzlerPrepareRgbaPremul(p, dst_pixfmt, dst_palette, src_palette, blend);
            },
            else => {},
        }
        p.state.func = func;
        p.state.transparent_black_func = transparent_black_func;
        p.state.dst_pixfmt_bytes_per_pixel = dst_pixfmt_bits_per_pixel / 8;
        p.state.src_pixfmt_bytes_per_pixel = src_pixfmt_bits_per_pixel / 8;
        return Status{ .repr = (if (func != null) null else Status.error_unsupported_pixel_swizzler_option.repr) };
    }

    pub fn limitedSwizzleU32InterleavedFromReader(p: *const PixelSwizzler, up_to_num_pixels: u32, dst: []u8, dst_palette: []u8, ptr_iop_r: *[*]const u8, io2_r: [*]const u8) u64 {
        if (p.state.func != null) {
            const iop_r: [*]const u8 = ptr_iop_r.*;
            const src_len = @min(@as(u64, up_to_num_pixels) * p.state.src_pixfmt_bytes_per_pixel, byteDistance(io2_r, iop_r));
            const n: u64 = p.state.func.?(dst.ptr, dst.len, dst_palette.ptr, dst_palette.len, iop_r, src_len);
            ptr_iop_r.* += @as(usize, @intCast(n *% @as(u64, p.state.src_pixfmt_bytes_per_pixel)));
            return n;
        }
        return 0;
    }

    pub fn swizzleInterleavedFromReader(p: *const PixelSwizzler, dst: []u8, dst_palette: []u8, ptr_iop_r: *[*]const u8, io2_r: [*]const u8) u64 {
        if (p.state.func != null) {
            const iop_r: [*]const u8 = ptr_iop_r.*;
            const src_len = byteDistance(io2_r, iop_r);
            const n: u64 = p.state.func.?(dst.ptr, dst.len, dst_palette.ptr, dst_palette.len, iop_r, src_len);
            ptr_iop_r.* += @as(usize, @intCast(n *% @as(u64, p.state.src_pixfmt_bytes_per_pixel)));
            return n;
        }
        return 0;
    }

    pub fn swizzleInterleavedFromSlice(p: *const PixelSwizzler, dst: []u8, dst_palette: []u8, src: []const u8) u64 {
        if (p.state.func != null) {
            return p.state.func.?(dst.ptr, dst.len, dst_palette.ptr, dst_palette.len, src.ptr, src.len);
        }
        return 0;
    }

    pub fn swizzleInterleavedTransparentBlack(p: *const PixelSwizzler, dst: []u8, dst_palette: []u8, num_pixels: u64) u64 {
        if (p.state.transparent_black_func != null) {
            return p.state.transparent_black_func.?(dst.ptr, dst.len, dst_palette.ptr, dst_palette.len, num_pixels, p.state.dst_pixfmt_bytes_per_pixel);
        }
        return 0;
    }

    pub fn swizzleYcck(p: *const PixelSwizzler, dst: *PixelBuffer, dst_palette: []u8, x_min_incl: u32, arg_x_max_excl: u32, y_min_incl: u32, arg_y_max_excl: u32, src0: []const u8, src1: []const u8, src2: []const u8, src3: []const u8, width0: u32, width1: u32, width2: u32, width3: u32, height0: u32, height1: u32, height2: u32, height3: u32, stride0: u32, stride1: u32, stride2: u32, stride3: u32, h0: u8, h1: u8, h2: u8, h3: u8, v0: u8, v1: u8, v2: u8, v3: u8, ycc_model: u8, ycc_upsampling: u8, scratch_buffer_2k: []u8) Status {
        _ = p;
        _ = dst_palette;
        var x_max_excl: u32 = arg_x_max_excl;
        var y_max_excl: u32 = arg_y_max_excl;
        if ((@as(u32, h3) != 0) or (@as(u32, v3) != 0)) {
            if (((4 <= (@as(u32, h3) -% 1)) or (4 <= (@as(u32, v3) -% 1))) or (@as(u32, @bitCast(@as(i32, h3) * @as(i32, v3))) == 0)) {
                return Status.error_bad_argument;
            }
        }
        const max_incl_h: u32 = privU32MaxOf4(@as(u32, h0), @as(u32, h1), @as(u32, h2), @as(u32, h3));
        const max_incl_v: u32 = privU32MaxOf4(@as(u32, v0), @as(u32, v1), @as(u32, v2), @as(u32, v3));
        const inv_h0: u32 = max_incl_h / @as(u32, h0);
        const inv_h1: u32 = max_incl_h / @as(u32, h1);
        const inv_h2: u32 = max_incl_h / @as(u32, h2);
        const inv_h3: u32 = (if (@as(i32, h3) != 0) (max_incl_h / @as(u32, h3)) else 0);
        const inv_v0: u32 = max_incl_v / @as(u32, v0);
        const inv_v1: u32 = max_incl_v / @as(u32, v1);
        const inv_v2: u32 = max_incl_v / @as(u32, v2);
        const inv_v3: u32 = (if (@as(i32, v3) != 0) (max_incl_v / @as(u32, v3)) else 0);
        if (((((((((@as(u32, h0) *% inv_h0) != max_incl_h) or ((@as(u32, h1) *% inv_h1) != max_incl_h)) or ((@as(u32, h2) *% inv_h2) != max_incl_h)) or ((@as(u32, v0) *% inv_v0) != max_incl_v)) or ((@as(u32, v1) *% inv_v1) != max_incl_v)) or ((@as(u32, v2) *% inv_v2) != max_incl_v)) or ((@as(u32, h3) != 0) and ((@as(u32, h3) *% inv_h3) != max_incl_h))) or ((@as(u32, v3) != 0) and ((@as(u32, v3) *% inv_v3) != max_incl_v))) {
            return Status.error_bad_argument;
        }
        if ((x_min_incl >= x_max_excl) or (y_min_incl >= y_max_excl)) {
            return Status.ok;
        }
        const dx: u32 = x_max_excl -% x_min_incl;
        const dy: u32 = y_max_excl -% y_min_incl;
        const expanded_width: u32 = width0 *% inv_h0;
        const expanded_height: u32 = height0 *% inv_v0;
        if ((((((expanded_width < dx) or (expanded_height < dy)) or (expanded_width != (width1 *% inv_h1))) or (expanded_width != (width2 *% inv_h2))) or (expanded_height != (height1 *% inv_v1))) or (expanded_height != (height2 *% inv_v2))) {
            return Status.error_bad_argument;
        } else if ((inv_h3 *% inv_v3) == 0) {} else if ((((inv_h3 *% inv_v3) == 1) and (dx == width3)) and (dy == height3)) {} else if (((width3 *% inv_h3) != expanded_width) or ((height3 *% inv_v3) != expanded_height)) {
            return Status.error_bad_argument;
        }
        if (x_min_incl != 0) {
            if (((((x_min_incl % inv_h0) != 0) or ((x_min_incl % inv_h1) != 0)) or ((x_min_incl % inv_h2) != 0)) or ((inv_h3 != 0) and ((x_min_incl % inv_h3) != 0))) {
                return Status.error_bad_argument;
            }
        }
        if (y_min_incl != 0) {
            if (((((y_min_incl % inv_v0) != 0) or ((y_min_incl % inv_v1) != 0)) or ((y_min_incl % inv_v2) != 0)) or ((inv_v3 != 0) and ((y_min_incl % inv_v3) != 0))) {
                return Status.error_bad_argument;
            }
        }
        var half_width_for_2to1: u32 = ((x_max_excl -% x_min_incl) +% 1) / 2;
        if (inv_h0 == 2) {
            half_width_for_2to1 = @as(u32, @min(half_width_for_2to1, width0));
        }
        if (inv_h1 == 2) {
            half_width_for_2to1 = @as(u32, @min(half_width_for_2to1, width1));
        }
        if (inv_h2 == 2) {
            half_width_for_2to1 = @as(u32, @min(half_width_for_2to1, width2));
        }
        if (inv_h3 == 2) {
            half_width_for_2to1 = @as(u32, @min(half_width_for_2to1, width3));
        }
        var half_height_for_2to1: u32 = ((y_max_excl -% y_min_incl) +% 1) / 2;
        if (inv_v0 == 2) {
            half_height_for_2to1 = @as(u32, @min(half_height_for_2to1, height0));
        }
        if (inv_v1 == 2) {
            half_height_for_2to1 = @as(u32, @min(half_height_for_2to1, height1));
        }
        if (inv_v2 == 2) {
            half_height_for_2to1 = @as(u32, @min(half_height_for_2to1, height2));
        }
        if (inv_v3 == 2) {
            half_height_for_2to1 = @as(u32, @min(half_height_for_2to1, height3));
        }
        x_max_excl = @as(u32, @min(x_max_excl, dst.pixcfg.width()));
        y_max_excl = @as(u32, @min(y_max_excl, dst.pixcfg.height()));
        if ((x_min_incl >= x_max_excl) or (y_min_incl >= y_max_excl)) {
            return Status.ok;
        }
        if (dst.pixcfg.state.pixfmt.isPlanar()) {
            return Status.error_unsupported_pixel_swizzler_option;
        }
        switch (dst.pixcfg.state.pixfmt.repr) {
            536870920, 536870923, 537919499, 553648264, 2164523016, 2181300232, 2198077448, 2147485029, 2147485832, 2164295816, 2164308923, 2181073032, 2415954056, 2684356744, 2701166728, 2717943944, 2952824968 => {},
            else => {
                return Status.error_unsupported_pixel_swizzler_option;
            },
        }
        var conv3func: ?SwizzleYccConvert3Func = null;
        if (@as(i32, ycc_model) >= 64) {
            conv3func = &privSwizzleRgbConvert3General;
        } else if (@as(i32, ycc_model) >= 4) {
            switch (dst.pixcfg.state.pixfmt.repr) {
                2164295816, 2181073032, 2415954056 => {
                    conv3func = &privSwizzleYccBt601srConvert3Bgrx;
                },
                2701166728, 2717943944, 2952824968 => {
                    conv3func = &privSwizzleYccBt601srConvert3Rgbx;
                },
                else => {
                    conv3func = &privSwizzleYccBt601srConvert3General;
                },
            }
        } else {
            switch (dst.pixcfg.state.pixfmt.repr) {
                2164295816, 2181073032, 2415954056 => {
                    conv3func = &privSwizzleYccBt601frConvert3Bgrx;
                },
                2701166728, 2717943944, 2952824968 => {
                    conv3func = &privSwizzleYccBt601frConvert3Rgbx;
                },
                else => {
                    conv3func = &privSwizzleYccBt601frConvert3General;
                },
            }
        }
        var func3: *const fn (*PixelBuffer, u32, u32, u32, u32, [*]const u8, [*]const u8, [*]const u8, u32, u32, u32, u32, u32, u32, u32, u32, u32, u32, u32, [*]u8, *[4][4]?SwizzleYccUpsampleFunc, ?SwizzleYccConvert3Func) void = &privSwizzleYccGeneralBoxFilter;
        var func4: *const fn (*PixelBuffer, u32, u32, u32, u32, [*]const u8, [*]const u8, [*]const u8, [*]const u8, u32, u32, u32, u32, u32, u32, u32, u32, u32, u32, u32, u32, u32, u32, [*]u8, *[4][4]?SwizzleYccUpsampleFunc, ?SwizzleYccConvert4Func) void = &privSwizzleYcckGeneralBoxFilter;
        var upfuncs = swizzle_ycc__upsample_funcs;
        if ((@as(i32, ycc_upsampling) != 0) and ((((privSwizzleHasTriangleUpsampler(inv_h0, inv_v0) != 0) or (privSwizzleHasTriangleUpsampler(inv_h1, inv_v1) != 0)) or (privSwizzleHasTriangleUpsampler(inv_h2, inv_v2) != 0)) or (privSwizzleHasTriangleUpsampler(inv_h3, inv_v3) != 0))) {
            func3 = &privSwizzleYccGeneralTriangleFilter;
            func4 = &privSwizzleYcckGeneralTriangleFilter;
            upfuncs[0][1] = privSwizzleYccUpsampleInvH1v2Triangle;
            upfuncs[1][0] = privSwizzleYccUpsampleInvH2v1Triangle;
            upfuncs[1][1] = (if (@as(i32, ycc_upsampling) == 1) privSwizzleYccUpsampleInvH2v2TriangleLibjpeg else privSwizzleYccUpsampleInvH2v2TriangleLibwebp);
        }
        if ((@as(u32, h3) != 0) or (@as(u32, v3) != 0)) {
            var conv4func: ?SwizzleYccConvert4Func = null;
            switch (@as(i32, ycc_model)) {
                0 => {
                    conv4func = &privSwizzleYcckConvert4General;
                },
                6 => {
                    if (dst.pixcfg.state.pixfmt.repr == 2181073032) {
                        conv4func = &privSwizzleYccaBt601srSrcConvert4BgraPremul;
                    } else {
                        conv4func = &privSwizzleYccaBt601srSrcConvert4General;
                    }
                },
                7 => {
                    if (dst.pixcfg.state.pixfmt.repr == 2181073032) {
                        conv4func = &privSwizzleYccaBt601srSrcOverConvert4BgraPremul;
                    } else {
                        conv4func = &privSwizzleYccaBt601srSrcOverConvert4General;
                    }
                },
                128 => {
                    conv4func = &privSwizzleCmykConvert4General;
                },
                else => {
                    return Status.error_unsupported_pixel_swizzler_option;
                },
            }
            func4(dst, x_min_incl, x_max_excl, y_min_incl, y_max_excl, src0.ptr, src1.ptr, src2.ptr, src3.ptr, stride0, stride1, stride2, stride3, inv_h0, inv_h1, inv_h2, inv_h3, inv_v0, inv_v1, inv_v2, inv_v3, half_width_for_2to1, half_height_for_2to1, scratch_buffer_2k.ptr, &upfuncs, conv4func);
        } else {
            func3(dst, x_min_incl, x_max_excl, y_min_incl, y_max_excl, src0.ptr, src1.ptr, src2.ptr, stride0, stride1, stride2, inv_h0, inv_h1, inv_h2, inv_v0, inv_v1, inv_v2, half_width_for_2to1, half_height_for_2to1, scratch_buffer_2k.ptr, &upfuncs, conv3func);
        }
        return Status.ok;
    }
};

pub const LossyValueU16 = struct {
    value: u16 = 0,
    lossy: bool = false,
};

pub const LossyValueU32 = struct {
    value: u32 = 0,
    lossy: bool = false,
};

pub const Utf8NextOutput = struct {
    code_point: u32 = 0,
    byte_length: u32 = 0,

    pub fn isValid(o: *const Utf8NextOutput) bool {
        return switch (o.byte_length) {
            1 => o.code_point <= 0x7f,
            2 => o.code_point >= 0x80 and o.code_point <= 0x7ff,
            3 => switch (o.code_point) {
                0x800...0xd7ff, 0xe000...0xffff => true,
                else => false,
            },
            4 => o.code_point >= 0x10000 and o.code_point <= 0x10ffff,
            else => false,
        };
    }
};

// ============================================================================
// Polymorphic Zig Interfaces
// ============================================================================

pub const HasherU32 = struct {
    ptr: *anyopaque,
    vtable: *const VTable,

    pub const VTable = struct {
        checksumU32: *const fn (*const anyopaque) u32,
        getQuirk: *const fn (*const anyopaque, u32) u64,
        getQuirkU64: *const fn (*const anyopaque, u32) u64,
        setQuirk: *const fn (*anyopaque, u32, u64) Status,
        setQuirkBytes: *const fn (*anyopaque, u32, []const u8) Status,
        setQuirkU64: *const fn (*anyopaque, u32, u64) Status,
        update: *const fn (*anyopaque, []const u8) void,
        updateU32: *const fn (*anyopaque, []const u8) u32,
    };

    pub fn from(impl_ptr: anytype) HasherU32 {
        const Ptr = @TypeOf(impl_ptr);
        const T = @typeInfo(Ptr).pointer.child;
        const gen = struct {
            fn vChecksumU32(p: *const anyopaque) u32 {
                return @as(*const T, @ptrCast(@alignCast(p))).checksumU32();
            }
            fn vGetQuirk(p: *const anyopaque, k: u32) u64 {
                return @as(*const T, @ptrCast(@alignCast(p))).getQuirk(k);
            }
            fn vGetQuirkU64(p: *const anyopaque, k: u32) u64 {
                return @as(*const T, @ptrCast(@alignCast(p))).getQuirkU64(k);
            }
            fn vSetQuirk(p: *anyopaque, k: u32, v: u64) Status {
                return @as(*T, @ptrCast(@alignCast(p))).setQuirk(k, v);
            }
            fn vSetQuirkBytes(p: *anyopaque, k: u32, v: []const u8) Status {
                return @as(*T, @ptrCast(@alignCast(p))).setQuirkBytes(k, v);
            }
            fn vSetQuirkU64(p: *anyopaque, k: u32, v: u64) Status {
                return @as(*T, @ptrCast(@alignCast(p))).setQuirkU64(k, v);
            }
            fn vUpdate(p: *anyopaque, x: []const u8) void {
                @as(*T, @ptrCast(@alignCast(p))).update(x);
            }
            fn vUpdateU32(p: *anyopaque, x: []const u8) u32 {
                return @as(*T, @ptrCast(@alignCast(p))).updateU32(x);
            }
            const vtable = VTable{
                .checksumU32 = vChecksumU32,
                .getQuirk = vGetQuirk,
                .getQuirkU64 = vGetQuirkU64,
                .setQuirk = vSetQuirk,
                .setQuirkBytes = vSetQuirkBytes,
                .setQuirkU64 = vSetQuirkU64,
                .update = vUpdate,
                .updateU32 = vUpdateU32,
            };
        };
        return .{ .ptr = impl_ptr, .vtable = &gen.vtable };
    }

    pub inline fn checksumU32(self: HasherU32) u32 {
        return self.vtable.checksumU32(self.ptr);
    }
    pub inline fn getQuirk(self: HasherU32, key: u32) u64 {
        return self.vtable.getQuirk(self.ptr, key);
    }
    pub inline fn getQuirkU64(self: HasherU32, key: u32) u64 {
        return self.vtable.getQuirkU64(self.ptr, key);
    }
    pub inline fn setQuirk(self: HasherU32, key: u32, val: u64) Status {
        return self.vtable.setQuirk(self.ptr, key, val);
    }
    pub inline fn setQuirkBytes(self: HasherU32, key: u32, val: []const u8) Status {
        return self.vtable.setQuirkBytes(self.ptr, key, val);
    }
    pub inline fn setQuirkU64(self: HasherU32, key: u32, val: u64) Status {
        return self.vtable.setQuirkU64(self.ptr, key, val);
    }
    pub inline fn update(self: HasherU32, x: []const u8) void {
        self.vtable.update(self.ptr, x);
    }
    pub inline fn updateU32(self: HasherU32, x: []const u8) u32 {
        return self.vtable.updateU32(self.ptr, x);
    }
};

pub const HasherU64 = struct {
    ptr: *anyopaque,
    vtable: *const VTable,

    pub const VTable = struct {
        checksumU64: *const fn (*const anyopaque) u64,
        getQuirk: *const fn (*const anyopaque, u32) u64,
        getQuirkU64: *const fn (*const anyopaque, u32) u64,
        setQuirk: *const fn (*anyopaque, u32, u64) Status,
        setQuirkBytes: *const fn (*anyopaque, u32, []const u8) Status,
        setQuirkU64: *const fn (*anyopaque, u32, u64) Status,
        update: *const fn (*anyopaque, []const u8) void,
        updateU64: *const fn (*anyopaque, []const u8) u64,
    };

    pub fn from(impl_ptr: anytype) HasherU64 {
        const Ptr = @TypeOf(impl_ptr);
        const T = @typeInfo(Ptr).pointer.child;
        const gen = struct {
            fn vChecksumU64(p: *const anyopaque) u64 {
                return @as(*const T, @ptrCast(@alignCast(p))).checksumU64();
            }
            fn vGetQuirk(p: *const anyopaque, k: u32) u64 {
                return @as(*const T, @ptrCast(@alignCast(p))).getQuirk(k);
            }
            fn vGetQuirkU64(p: *const anyopaque, k: u32) u64 {
                return @as(*const T, @ptrCast(@alignCast(p))).getQuirkU64(k);
            }
            fn vSetQuirk(p: *anyopaque, k: u32, v: u64) Status {
                return @as(*T, @ptrCast(@alignCast(p))).setQuirk(k, v);
            }
            fn vSetQuirkBytes(p: *anyopaque, k: u32, v: []const u8) Status {
                return @as(*T, @ptrCast(@alignCast(p))).setQuirkBytes(k, v);
            }
            fn vSetQuirkU64(p: *anyopaque, k: u32, v: u64) Status {
                return @as(*T, @ptrCast(@alignCast(p))).setQuirkU64(k, v);
            }
            fn vUpdate(p: *anyopaque, x: []const u8) void {
                @as(*T, @ptrCast(@alignCast(p))).update(x);
            }
            fn vUpdateU64(p: *anyopaque, x: []const u8) u64 {
                return @as(*T, @ptrCast(@alignCast(p))).updateU64(x);
            }
            const vtable = VTable{
                .checksumU64 = vChecksumU64,
                .getQuirk = vGetQuirk,
                .getQuirkU64 = vGetQuirkU64,
                .setQuirk = vSetQuirk,
                .setQuirkBytes = vSetQuirkBytes,
                .setQuirkU64 = vSetQuirkU64,
                .update = vUpdate,
                .updateU64 = vUpdateU64,
            };
        };
        return .{ .ptr = impl_ptr, .vtable = &gen.vtable };
    }

    pub inline fn checksumU64(self: HasherU64) u64 {
        return self.vtable.checksumU64(self.ptr);
    }
    pub inline fn getQuirk(self: HasherU64, key: u32) u64 {
        return self.vtable.getQuirk(self.ptr, key);
    }
    pub inline fn getQuirkU64(self: HasherU64, key: u32) u64 {
        return self.vtable.getQuirkU64(self.ptr, key);
    }
    pub inline fn setQuirk(self: HasherU64, key: u32, val: u64) Status {
        return self.vtable.setQuirk(self.ptr, key, val);
    }
    pub inline fn setQuirkBytes(self: HasherU64, key: u32, val: []const u8) Status {
        return self.vtable.setQuirkBytes(self.ptr, key, val);
    }
    pub inline fn setQuirkU64(self: HasherU64, key: u32, val: u64) Status {
        return self.vtable.setQuirkU64(self.ptr, key, val);
    }
    pub inline fn update(self: HasherU64, x: []const u8) void {
        self.vtable.update(self.ptr, x);
    }
    pub inline fn updateU64(self: HasherU64, x: []const u8) u64 {
        return self.vtable.updateU64(self.ptr, x);
    }
};

pub const HasherBitvec256 = struct {
    ptr: *anyopaque,
    vtable: *const VTable,

    pub const VTable = struct {
        checksumBitvec256: *const fn (*const anyopaque) Bitvec256,
        getQuirk: *const fn (*const anyopaque, u32) u64,
        getQuirkU64: *const fn (*const anyopaque, u32) u64,
        setQuirk: *const fn (*anyopaque, u32, u64) Status,
        setQuirkBytes: *const fn (*anyopaque, u32, []const u8) Status,
        setQuirkU64: *const fn (*anyopaque, u32, u64) Status,
        update: *const fn (*anyopaque, []const u8) void,
        updateBitvec256: *const fn (*anyopaque, []const u8) Bitvec256,
    };

    pub fn from(impl_ptr: anytype) HasherBitvec256 {
        const Ptr = @TypeOf(impl_ptr);
        const T = @typeInfo(Ptr).pointer.child;
        const gen = struct {
            fn vChecksumBitvec256(p: *const anyopaque) Bitvec256 {
                return @as(*const T, @ptrCast(@alignCast(p))).checksumBitvec256();
            }
            fn vGetQuirk(p: *const anyopaque, k: u32) u64 {
                return @as(*const T, @ptrCast(@alignCast(p))).getQuirk(k);
            }
            fn vGetQuirkU64(p: *const anyopaque, k: u32) u64 {
                return @as(*const T, @ptrCast(@alignCast(p))).getQuirkU64(k);
            }
            fn vSetQuirk(p: *anyopaque, k: u32, v: u64) Status {
                return @as(*T, @ptrCast(@alignCast(p))).setQuirk(k, v);
            }
            fn vSetQuirkBytes(p: *anyopaque, k: u32, v: []const u8) Status {
                return @as(*T, @ptrCast(@alignCast(p))).setQuirkBytes(k, v);
            }
            fn vSetQuirkU64(p: *anyopaque, k: u32, v: u64) Status {
                return @as(*T, @ptrCast(@alignCast(p))).setQuirkU64(k, v);
            }
            fn vUpdate(p: *anyopaque, x: []const u8) void {
                @as(*T, @ptrCast(@alignCast(p))).update(x);
            }
            fn vUpdateBitvec256(p: *anyopaque, x: []const u8) Bitvec256 {
                return @as(*T, @ptrCast(@alignCast(p))).updateBitvec256(x);
            }
            const vtable = VTable{
                .checksumBitvec256 = vChecksumBitvec256,
                .getQuirk = vGetQuirk,
                .getQuirkU64 = vGetQuirkU64,
                .setQuirk = vSetQuirk,
                .setQuirkBytes = vSetQuirkBytes,
                .setQuirkU64 = vSetQuirkU64,
                .update = vUpdate,
                .updateBitvec256 = vUpdateBitvec256,
            };
        };
        return .{ .ptr = impl_ptr, .vtable = &gen.vtable };
    }

    pub inline fn checksumBitvec256(self: HasherBitvec256) Bitvec256 {
        return self.vtable.checksumBitvec256(self.ptr);
    }
    pub inline fn getQuirk(self: HasherBitvec256, key: u32) u64 {
        return self.vtable.getQuirk(self.ptr, key);
    }
    pub inline fn getQuirkU64(self: HasherBitvec256, key: u32) u64 {
        return self.vtable.getQuirkU64(self.ptr, key);
    }
    pub inline fn setQuirk(self: HasherBitvec256, key: u32, val: u64) Status {
        return self.vtable.setQuirk(self.ptr, key, val);
    }
    pub inline fn setQuirkBytes(self: HasherBitvec256, key: u32, val: []const u8) Status {
        return self.vtable.setQuirkBytes(self.ptr, key, val);
    }
    pub inline fn setQuirkU64(self: HasherBitvec256, key: u32, val: u64) Status {
        return self.vtable.setQuirkU64(self.ptr, key, val);
    }
    pub inline fn update(self: HasherBitvec256, x: []const u8) void {
        self.vtable.update(self.ptr, x);
    }
    pub inline fn updateBitvec256(self: HasherBitvec256, x: []const u8) Bitvec256 {
        return self.vtable.updateBitvec256(self.ptr, x);
    }
};

pub const IoTransformer = struct {
    ptr: *anyopaque,
    vtable: *const VTable,

    pub const VTable = struct {
        dstHistoryRetainLength: *const fn (*const anyopaque) OptionalU63,
        getQuirk: *const fn (*const anyopaque, u32) u64,
        getQuirkU64: *const fn (*const anyopaque, u32) u64,
        setQuirk: *const fn (*anyopaque, u32, u64) Status,
        setQuirkBytes: *const fn (*anyopaque, u32, []const u8) Status,
        setQuirkU64: *const fn (*anyopaque, u32, u64) Status,
        transformIo: *const fn (*anyopaque, *IoBuffer, *IoBuffer, []u8) Status,
        workbufLen: *const fn (*const anyopaque) RangeIIU64,
    };

    pub fn from(impl_ptr: anytype) IoTransformer {
        const Ptr = @TypeOf(impl_ptr);
        const T = @typeInfo(Ptr).pointer.child;
        const gen = struct {
            fn vDstHistoryRetainLength(p: *const anyopaque) OptionalU63 {
                return @as(*const T, @ptrCast(@alignCast(p))).dstHistoryRetainLength();
            }
            fn vGetQuirk(p: *const anyopaque, k: u32) u64 {
                return @as(*const T, @ptrCast(@alignCast(p))).getQuirk(k);
            }
            fn vGetQuirkU64(p: *const anyopaque, k: u32) u64 {
                return @as(*const T, @ptrCast(@alignCast(p))).getQuirkU64(k);
            }
            fn vSetQuirk(p: *anyopaque, k: u32, v: u64) Status {
                return @as(*T, @ptrCast(@alignCast(p))).setQuirk(k, v);
            }
            fn vSetQuirkBytes(p: *anyopaque, k: u32, v: []const u8) Status {
                return @as(*T, @ptrCast(@alignCast(p))).setQuirkBytes(k, v);
            }
            fn vSetQuirkU64(p: *anyopaque, k: u32, v: u64) Status {
                return @as(*T, @ptrCast(@alignCast(p))).setQuirkU64(k, v);
            }
            fn vTransformIo(p: *anyopaque, dst: *IoBuffer, src: *IoBuffer, workbuf: []u8) Status {
                return @as(*T, @ptrCast(@alignCast(p))).transformIo(dst, src, workbuf);
            }
            fn vWorkbufLen(p: *const anyopaque) RangeIIU64 {
                return @as(*const T, @ptrCast(@alignCast(p))).workbufLen();
            }
            const vtable = VTable{
                .dstHistoryRetainLength = vDstHistoryRetainLength,
                .getQuirk = vGetQuirk,
                .getQuirkU64 = vGetQuirkU64,
                .setQuirk = vSetQuirk,
                .setQuirkBytes = vSetQuirkBytes,
                .setQuirkU64 = vSetQuirkU64,
                .transformIo = vTransformIo,
                .workbufLen = vWorkbufLen,
            };
        };
        return .{ .ptr = impl_ptr, .vtable = &gen.vtable };
    }

    pub inline fn dstHistoryRetainLength(self: IoTransformer) OptionalU63 {
        return self.vtable.dstHistoryRetainLength(self.ptr);
    }
    pub inline fn getQuirk(self: IoTransformer, key: u32) u64 {
        return self.vtable.getQuirk(self.ptr, key);
    }
    pub inline fn getQuirkU64(self: IoTransformer, key: u32) u64 {
        return self.vtable.getQuirkU64(self.ptr, key);
    }
    pub inline fn setQuirk(self: IoTransformer, key: u32, val: u64) Status {
        return self.vtable.setQuirk(self.ptr, key, val);
    }
    pub inline fn setQuirkBytes(self: IoTransformer, key: u32, val: []const u8) Status {
        return self.vtable.setQuirkBytes(self.ptr, key, val);
    }
    pub inline fn setQuirkU64(self: IoTransformer, key: u32, val: u64) Status {
        return self.vtable.setQuirkU64(self.ptr, key, val);
    }
    pub inline fn transformIo(self: IoTransformer, dst: *IoBuffer, src: *IoBuffer, workbuf: []u8) Status {
        return self.vtable.transformIo(self.ptr, dst, src, workbuf);
    }
    pub inline fn workbufLen(self: IoTransformer) RangeIIU64 {
        return self.vtable.workbufLen(self.ptr);
    }
};

pub const TokenDecoder = struct {
    ptr: *anyopaque,
    vtable: *const VTable,

    pub const VTable = struct {
        decodeTokens: *const fn (*anyopaque, *TokenBuffer, *IoBuffer, []u8) Status,
        getQuirk: *const fn (*const anyopaque, u32) u64,
        getQuirkU64: *const fn (*const anyopaque, u32) u64,
        setQuirk: *const fn (*anyopaque, u32, u64) Status,
        setQuirkBytes: *const fn (*anyopaque, u32, []const u8) Status,
        setQuirkU64: *const fn (*anyopaque, u32, u64) Status,
        workbufLen: *const fn (*const anyopaque) RangeIIU64,
    };

    pub fn from(impl_ptr: anytype) TokenDecoder {
        const Ptr = @TypeOf(impl_ptr);
        const T = @typeInfo(Ptr).pointer.child;
        const gen = struct {
            fn vDecodeTokens(p: *anyopaque, dst: *TokenBuffer, src: *IoBuffer, workbuf: []u8) Status {
                return @as(*T, @ptrCast(@alignCast(p))).decodeTokens(dst, src, workbuf);
            }
            fn vGetQuirk(p: *const anyopaque, k: u32) u64 {
                return @as(*const T, @ptrCast(@alignCast(p))).getQuirk(k);
            }
            fn vGetQuirkU64(p: *const anyopaque, k: u32) u64 {
                return @as(*const T, @ptrCast(@alignCast(p))).getQuirkU64(k);
            }
            fn vSetQuirk(p: *anyopaque, k: u32, v: u64) Status {
                return @as(*T, @ptrCast(@alignCast(p))).setQuirk(k, v);
            }
            fn vSetQuirkBytes(p: *anyopaque, k: u32, v: []const u8) Status {
                return @as(*T, @ptrCast(@alignCast(p))).setQuirkBytes(k, v);
            }
            fn vSetQuirkU64(p: *anyopaque, k: u32, v: u64) Status {
                return @as(*T, @ptrCast(@alignCast(p))).setQuirkU64(k, v);
            }
            fn vWorkbufLen(p: *const anyopaque) RangeIIU64 {
                return @as(*const T, @ptrCast(@alignCast(p))).workbufLen();
            }
            const vtable = VTable{
                .decodeTokens = vDecodeTokens,
                .getQuirk = vGetQuirk,
                .getQuirkU64 = vGetQuirkU64,
                .setQuirk = vSetQuirk,
                .setQuirkBytes = vSetQuirkBytes,
                .setQuirkU64 = vSetQuirkU64,
                .workbufLen = vWorkbufLen,
            };
        };
        return .{ .ptr = impl_ptr, .vtable = &gen.vtable };
    }

    pub inline fn decodeTokens(self: TokenDecoder, dst: *TokenBuffer, src: *IoBuffer, workbuf: []u8) Status {
        return self.vtable.decodeTokens(self.ptr, dst, src, workbuf);
    }
    pub inline fn getQuirk(self: TokenDecoder, key: u32) u64 {
        return self.vtable.getQuirk(self.ptr, key);
    }
    pub inline fn getQuirkU64(self: TokenDecoder, key: u32) u64 {
        return self.vtable.getQuirkU64(self.ptr, key);
    }
    pub inline fn setQuirk(self: TokenDecoder, key: u32, val: u64) Status {
        return self.vtable.setQuirk(self.ptr, key, val);
    }
    pub inline fn setQuirkBytes(self: TokenDecoder, key: u32, val: []const u8) Status {
        return self.vtable.setQuirkBytes(self.ptr, key, val);
    }
    pub inline fn setQuirkU64(self: TokenDecoder, key: u32, val: u64) Status {
        return self.vtable.setQuirkU64(self.ptr, key, val);
    }
    pub inline fn workbufLen(self: TokenDecoder) RangeIIU64 {
        return self.vtable.workbufLen(self.ptr);
    }
};

pub const ImageDecoder = struct {
    ptr: *anyopaque,
    vtable: *const VTable,

    pub const VTable = struct {
        decodeFrame: *const fn (*anyopaque, *PixelBuffer, *IoBuffer, PixelBlend, []u8, ?*const DecodeFrameOptions) Status,
        decodeFrameConfig: *const fn (*anyopaque, ?*FrameConfig, *IoBuffer) Status,
        decodeImageConfig: *const fn (*anyopaque, ?*ImageConfig, *IoBuffer) Status,
        frameDirtyRect: *const fn (*const anyopaque) RectIEU32,
        getQuirk: *const fn (*const anyopaque, u32) u64,
        getQuirkU64: *const fn (*const anyopaque, u32) u64,
        numAnimationLoops: *const fn (*const anyopaque) u32,
        numDecodedFrameConfigs: *const fn (*const anyopaque) u64,
        numDecodedFrames: *const fn (*const anyopaque) u64,
        restartFrame: *const fn (*anyopaque, u64, u64) Status,
        setQuirk: *const fn (*anyopaque, u32, u64) Status,
        setQuirkBytes: *const fn (*anyopaque, u32, []const u8) Status,
        setQuirkU64: *const fn (*anyopaque, u32, u64) Status,
        setReportMetadata: *const fn (*anyopaque, u32, bool) void,
        tellMeMore: *const fn (*anyopaque, ?*IoBuffer, ?*MoreInformation, ?*IoBuffer) Status,
        workbufLen: *const fn (*const anyopaque) RangeIIU64,
    };

    pub fn from(impl_ptr: anytype) ImageDecoder {
        const Ptr = @TypeOf(impl_ptr);
        const T = @typeInfo(Ptr).pointer.child;
        const gen = struct {
            fn vDecodeFrame(p: *anyopaque, dst: *PixelBuffer, src: *IoBuffer, blend: PixelBlend, workbuf: []u8, opts: ?*const DecodeFrameOptions) Status {
                return @as(*T, @ptrCast(@alignCast(p))).decodeFrame(dst, src, blend, workbuf, opts);
            }
            fn vDecodeFrameConfig(p: *anyopaque, dst: ?*FrameConfig, src: *IoBuffer) Status {
                return @as(*T, @ptrCast(@alignCast(p))).decodeFrameConfig(dst, src);
            }
            fn vDecodeImageConfig(p: *anyopaque, dst: ?*ImageConfig, src: *IoBuffer) Status {
                return @as(*T, @ptrCast(@alignCast(p))).decodeImageConfig(dst, src);
            }
            fn vFrameDirtyRect(p: *const anyopaque) RectIEU32 {
                return @as(*const T, @ptrCast(@alignCast(p))).frameDirtyRect();
            }
            fn vGetQuirk(p: *const anyopaque, k: u32) u64 {
                return @as(*const T, @ptrCast(@alignCast(p))).getQuirk(k);
            }
            fn vGetQuirkU64(p: *const anyopaque, k: u32) u64 {
                return @as(*const T, @ptrCast(@alignCast(p))).getQuirkU64(k);
            }
            fn vNumAnimationLoops(p: *const anyopaque) u32 {
                return @as(*const T, @ptrCast(@alignCast(p))).numAnimationLoops();
            }
            fn vNumDecodedFrameConfigs(p: *const anyopaque) u64 {
                return @as(*const T, @ptrCast(@alignCast(p))).numDecodedFrameConfigs();
            }
            fn vNumDecodedFrames(p: *const anyopaque) u64 {
                return @as(*const T, @ptrCast(@alignCast(p))).numDecodedFrames();
            }
            fn vRestartFrame(p: *anyopaque, idx: u64, pos: u64) Status {
                return @as(*T, @ptrCast(@alignCast(p))).restartFrame(idx, pos);
            }
            fn vSetQuirk(p: *anyopaque, k: u32, v: u64) Status {
                return @as(*T, @ptrCast(@alignCast(p))).setQuirk(k, v);
            }
            fn vSetQuirkBytes(p: *anyopaque, k: u32, v: []const u8) Status {
                return @as(*T, @ptrCast(@alignCast(p))).setQuirkBytes(k, v);
            }
            fn vSetQuirkU64(p: *anyopaque, k: u32, v: u64) Status {
                return @as(*T, @ptrCast(@alignCast(p))).setQuirkU64(k, v);
            }
            fn vSetReportMetadata(p: *anyopaque, fourcc: u32, report: bool) void {
                @as(*T, @ptrCast(@alignCast(p))).setReportMetadata(fourcc, report);
            }
            fn vTellMeMore(p: *anyopaque, dst: ?*IoBuffer, minfo: ?*MoreInformation, src: ?*IoBuffer) Status {
                return @as(*T, @ptrCast(@alignCast(p))).tellMeMore(dst, minfo, src);
            }
            fn vWorkbufLen(p: *const anyopaque) RangeIIU64 {
                return @as(*const T, @ptrCast(@alignCast(p))).workbufLen();
            }
            const vtable = VTable{
                .decodeFrame = vDecodeFrame,
                .decodeFrameConfig = vDecodeFrameConfig,
                .decodeImageConfig = vDecodeImageConfig,
                .frameDirtyRect = vFrameDirtyRect,
                .getQuirk = vGetQuirk,
                .getQuirkU64 = vGetQuirkU64,
                .numAnimationLoops = vNumAnimationLoops,
                .numDecodedFrameConfigs = vNumDecodedFrameConfigs,
                .numDecodedFrames = vNumDecodedFrames,
                .restartFrame = vRestartFrame,
                .setQuirk = vSetQuirk,
                .setQuirkBytes = vSetQuirkBytes,
                .setQuirkU64 = vSetQuirkU64,
                .setReportMetadata = vSetReportMetadata,
                .tellMeMore = vTellMeMore,
                .workbufLen = vWorkbufLen,
            };
        };
        return .{ .ptr = impl_ptr, .vtable = &gen.vtable };
    }

    pub inline fn decodeFrame(self: ImageDecoder, dst: *PixelBuffer, src: *IoBuffer, blend: PixelBlend, workbuf: []u8, opts: ?*const DecodeFrameOptions) Status {
        return self.vtable.decodeFrame(self.ptr, dst, src, blend, workbuf, opts);
    }
    pub inline fn decodeFrameConfig(self: ImageDecoder, dst: ?*FrameConfig, src: *IoBuffer) Status {
        return self.vtable.decodeFrameConfig(self.ptr, dst, src);
    }
    pub inline fn decodeImageConfig(self: ImageDecoder, dst: ?*ImageConfig, src: *IoBuffer) Status {
        return self.vtable.decodeImageConfig(self.ptr, dst, src);
    }
    pub inline fn frameDirtyRect(self: ImageDecoder) RectIEU32 {
        return self.vtable.frameDirtyRect(self.ptr);
    }
    pub inline fn getQuirk(self: ImageDecoder, key: u32) u64 {
        return self.vtable.getQuirk(self.ptr, key);
    }
    pub inline fn getQuirkU64(self: ImageDecoder, key: u32) u64 {
        return self.vtable.getQuirkU64(self.ptr, key);
    }
    pub inline fn numAnimationLoops(self: ImageDecoder) u32 {
        return self.vtable.numAnimationLoops(self.ptr);
    }
    pub inline fn numDecodedFrameConfigs(self: ImageDecoder) u64 {
        return self.vtable.numDecodedFrameConfigs(self.ptr);
    }
    pub inline fn numDecodedFrames(self: ImageDecoder) u64 {
        return self.vtable.numDecodedFrames(self.ptr);
    }
    pub inline fn restartFrame(self: ImageDecoder, index: u64, io_position: u64) Status {
        return self.vtable.restartFrame(self.ptr, index, io_position);
    }
    pub inline fn setQuirk(self: ImageDecoder, key: u32, val: u64) Status {
        return self.vtable.setQuirk(self.ptr, key, val);
    }
    pub inline fn setQuirkBytes(self: ImageDecoder, key: u32, val: []const u8) Status {
        return self.vtable.setQuirkBytes(self.ptr, key, val);
    }
    pub inline fn setQuirkU64(self: ImageDecoder, key: u32, val: u64) Status {
        return self.vtable.setQuirkU64(self.ptr, key, val);
    }
    pub inline fn setReportMetadata(self: ImageDecoder, fourcc: u32, report: bool) void {
        self.vtable.setReportMetadata(self.ptr, fourcc, report);
    }
    pub inline fn tellMeMore(self: ImageDecoder, dst: ?*IoBuffer, minfo: ?*MoreInformation, src: ?*IoBuffer) Status {
        return self.vtable.tellMeMore(self.ptr, dst, minfo, src);
    }
    pub inline fn workbufLen(self: ImageDecoder) RangeIIU64 {
        return self.vtable.workbufLen(self.ptr);
    }
};

// ============================================================================
// Base Utilities (strconv, base16, base64, utf8, magic, ieee754, color)
// ============================================================================

pub const magic = struct {
    const MagicEntry = struct {
        fourcc: i32,
        magic_bytes: []const u8,
    };

    pub fn guessFourcc(prefix_data: []const u8, prefix_closed: bool) i32 {
        const table = [_]MagicEntry{
            .{ .fourcc = -0x30302020, .magic_bytes = "\x00\x00" },
            .{ .fourcc = 0x41425852, .magic_bytes = "\x03\x00\x08\x00" },
            .{ .fourcc = 0x475A2020, .magic_bytes = "\x1F\x8B\x08" },
            .{ .fourcc = 0x5A535444, .magic_bytes = "\x28\xB5\x2F\xFD" },
            .{ .fourcc = 0x584D4C20, .magic_bytes = "\x3C\x3F\x78\x6D\x6C\x20" },
            .{ .fourcc = 0x41425853, .magic_bytes = "\x41\x42\x58\x00" },
            .{ .fourcc = 0x425A3220, .magic_bytes = "\x42\x5A\x68" },
            .{ .fourcc = 0x424D5020, .magic_bytes = "\x42\x4D" },
            .{ .fourcc = 0x47494620, .magic_bytes = "\x47\x49\x46\x38" },
            .{ .fourcc = 0x54494646, .magic_bytes = "\x49\x49\x2A\x00" },
            .{ .fourcc = 0x4C5A4950, .magic_bytes = "\x4C\x5A\x49\x50\x01" },
            .{ .fourcc = 0x54494646, .magic_bytes = "\x4D\x4D\x00\x2A" },
            .{ .fourcc = 0x45544332, .magic_bytes = "\x50\x4B\x4D\x20" },
            .{ .fourcc = 0x4E50424D, .magic_bytes = "\x50\x35\x09" },
            .{ .fourcc = 0x4E50424D, .magic_bytes = "\x50\x35\x0A" },
            .{ .fourcc = 0x4E50424D, .magic_bytes = "\x50\x35\x0D" },
            .{ .fourcc = 0x4E50424D, .magic_bytes = "\x50\x35\x20" },
            .{ .fourcc = 0x4E50424D, .magic_bytes = "\x50\x36\x09" },
            .{ .fourcc = 0x4E50424D, .magic_bytes = "\x50\x36\x0A" },
            .{ .fourcc = 0x4E50424D, .magic_bytes = "\x50\x36\x0D" },
            .{ .fourcc = 0x4E50424D, .magic_bytes = "\x50\x36\x20" },
            .{ .fourcc = -0x52494646, .magic_bytes = "\x52\x49\x46\x46" },
            .{ .fourcc = 0x4C5A4D41, .magic_bytes = "\x5D\x00\x10\x00\x00" },
            .{ .fourcc = 0x4C5A4D41, .magic_bytes = "\x5D\x00\x00" },
            .{ .fourcc = 0x4E494520, .magic_bytes = "\x6E\xC3\xAF" },
            .{ .fourcc = 0x514F4920, .magic_bytes = "\x71\x6F\x69\x66" },
            .{ .fourcc = 0x5A4C4942, .magic_bytes = "\x78\x9C" },
            .{ .fourcc = 0x504E4720, .magic_bytes = "\x89\x50\x4E\x47" },
            .{ .fourcc = 0x54482020, .magic_bytes = "\xC3\xBE\xFE" },
            .{ .fourcc = 0x585A2020, .magic_bytes = "\xFD\x37\x7A\x58\x5A" },
            .{ .fourcc = 0x484E534D, .magic_bytes = "\xFE\xD6" },
            .{ .fourcc = 0x484E534D, .magic_bytes = "\xFE\xD7" },
            .{ .fourcc = 0x4A504547, .magic_bytes = "\xFF\xD8" },
        };

        if (prefix_data.len == 0) {
            return if (prefix_closed) 0 else -1;
        }
        const pre_first = prefix_data[0];

        var matched_fourcc: ?i32 = null;
        for (table) |entry| {
            const mag_first = entry.magic_bytes[0];
            if (pre_first < mag_first) break;
            if (pre_first > mag_first) continue;

            const mag_rem = entry.magic_bytes[1..];
            if (mag_rem.len == 0) {
                matched_fourcc = entry.fourcc;
                break;
            }
            const pre_rem = prefix_data[1..];
            if (pre_rem.len < mag_rem.len) {
                if (std.mem.eql(u8, pre_rem, mag_rem[0..pre_rem.len])) {
                    return if (prefix_closed) 0 else -1;
                }
            } else if (std.mem.eql(u8, pre_rem[0..mag_rem.len], mag_rem)) {
                matched_fourcc = entry.fourcc;
                break;
            }
        }

        if (matched_fourcc == null) {
            if (prefix_data.len < 2) {
                return if (prefix_closed) 0 else -1;
            }
            if (prefix_data[1] == 0x00 or prefix_data[1] == 0x01) {
                return guessFourccMaybeTga(prefix_data, prefix_closed);
            }
            return 0;
        }

        var fourcc = matched_fourcc.?;
        if (fourcc < 0) {
            fourcc = -fourcc;
            if (fourcc == 0x52494646) {
                if (prefix_data.len < 12) return if (prefix_closed) 0 else -1;
                if (peekU32BE(prefix_data.ptr + 8) == 0x57454250) return 0x57454250;
            } else if (fourcc == 0x30302020) {
                const tga = guessFourccMaybeTga(prefix_data, prefix_closed);
                if (tga != 0) return tga;
                const ico = guessFourccMaybeIco(prefix_data, prefix_closed);
                if (ico != 0) return ico;
                if (prefix_data.len < 4) return if (prefix_closed) 0 else -1;
                if (prefix_data[2] != 0x00 and (prefix_data[2] >= 0x80 or prefix_data[3] != 0x00)) {
                    return 0x57424D50;
                }
                return 0;
            }
        }
        return fourcc;
    }

    pub fn guessFourccMaybeIco(prefix_data: []const u8, prefix_closed: bool) i32 {
        if (prefix_data.len < 4) {
            return (if (prefix_closed) @as(i32, 0) else -1);
        } else if (@as(i32, prefix_data.ptr[3]) != 0) {
            return 0;
        }
        switch (@as(i32, prefix_data.ptr[2])) {
            1, 2 => {},
            else => {
                return 0;
            },
        }
        if (prefix_data.len < 6) {
            return (if (prefix_closed) @as(i32, 0) else -1);
        } else if ((@as(i32, prefix_data.ptr[4]) == 0) and (@as(i32, prefix_data.ptr[5]) == 0)) {
            return 0;
        }
        if (prefix_data.len < 10) {
            return (if (prefix_closed) @as(i32, 0) else -1);
        } else if (@as(i32, prefix_data.ptr[9]) != 0) {
            return 0;
        }
        return 1229147936;
    }

    pub fn guessFourccMaybeTga(prefix_data: []const u8, prefix_closed: bool) i32 {
        if (prefix_data.len < 3) {
            return (if (prefix_closed) @as(i32, 0) else -1);
        }
        switch (@as(i32, prefix_data.ptr[2])) {
            1, 2, 3, 9, 10, 11 => {},
            else => {
                return 0;
            },
        }
        if (prefix_data.len < 8) {
            return (if (prefix_closed) @as(i32, 0) else -1);
        } else if (@as(i32, prefix_data.ptr[1]) != 0) {
            switch (@as(i32, prefix_data.ptr[7])) {
                15, 16, 24, 32 => {},
                else => {
                    return 0;
                },
            }
        } else if (((((@as(i32, prefix_data.ptr[3]) | @as(i32, prefix_data.ptr[4])) | @as(i32, prefix_data.ptr[5])) | @as(i32, prefix_data.ptr[6])) | @as(i32, prefix_data.ptr[7])) != 0) {
            return 0;
        }
        if (prefix_data.len < 17) {
            return (if (prefix_closed) @as(i32, 0) else -1);
        }
        switch (@as(i32, prefix_data.ptr[16])) {
            1, 8, 15, 16, 24, 32 => {},
            else => {
                return 0;
            },
        }
        return 1413955872;
    }
};

pub const color = struct {
    pub fn colorU32ArgbPremulIsValid(c: ColorU32ArgbPremul) bool {
        const a: u32 = 255 & (c >> 24);
        const r: u32 = 255 & (c >> 16);
        const g: u32 = 255 & (c >> 8);
        const b: u32 = 255 & (c >> 0);
        return ((a >= r) and (a >= g)) and (a >= b);
    }

    pub fn colorU32ArgbPremulAsColorU16Rgb565(c: ColorU32ArgbPremul) u16 {
        const r5: u32 = 63488 & (c >> 8);
        const g6: u32 = 2016 & (c >> 5);
        const b5: u32 = 31 & (c >> 3);
        return @as(u16, @truncate((r5 | g6) | b5));
    }

    pub fn colorU16Rgb565AsColorU32ArgbPremul(rgb_565: u16) ColorU32ArgbPremul {
        const b5: u32 = @as(u32, @bitCast(31 & (@as(i32, rgb_565) >> 0)));
        const b: u32 = (b5 << 3) | (b5 >> 2);
        const g6: u32 = @as(u32, @bitCast(63 & (@as(i32, rgb_565) >> 5)));
        const g: u32 = (g6 << 2) | (g6 >> 4);
        const r5: u32 = @as(u32, @bitCast(31 & (@as(i32, rgb_565) >> 11)));
        const r: u32 = (r5 << 3) | (r5 >> 2);
        return ((4278190080 | (r << 16)) | (g << 8)) | (b << 0);
    }

    pub fn colorU32ArgbPremulAsColorU8Gray(c: ColorU32ArgbPremul) u8 {
        const cr: u32 = 257 *% (255 & (c >> 16));
        const cg: u32 = 257 *% (255 & (c >> 8));
        const cb: u32 = 257 *% (255 & (c >> 0));
        const weighted_average: u32 = (((19595 *% cr) +% (38470 *% cg)) +% (7471 *% cb)) +% 32768;
        return @as(u8, @truncate(weighted_average >> 24));
    }

    pub fn colorU32ArgbPremulAsColorU16AlphaGrayNonpremul(c: ColorU32ArgbPremul) u16 {
        const a: u32 = 255 & (c >> 24);
        if (a == 0) {
            return 0;
        }
        const a16: u32 = a *% 257;
        var cr: u32 = 255 & (c >> 16);
        cr = (cr *% @as(u32, 257 * 65535)) / a16;
        var cg: u32 = 255 & (c >> 8);
        cg = (cg *% @as(u32, 257 * 65535)) / a16;
        var cb: u32 = 255 & (c >> 0);
        cb = (cb *% @as(u32, 257 * 65535)) / a16;
        const weighted_average: u32 = (((19595 *% cr) +% (38470 *% cg)) +% (7471 *% cb)) +% 32768;
        return @as(u16, @truncate((a16 & 65280) | (weighted_average >> 24)));
    }

    pub fn colorU32ArgbPremulAsColorU16Gray(c: ColorU32ArgbPremul) u16 {
        const cr: u32 = 257 *% (255 & (c >> 16));
        const cg: u32 = 257 *% (255 & (c >> 8));
        const cb: u32 = 257 *% (255 & (c >> 0));
        const weighted_average: u32 = (((19595 *% cr) +% (38470 *% cg)) +% (7471 *% cb)) +% 32768;
        return @as(u16, @truncate(weighted_average >> 16));
    }

    pub fn colorU32ArgbNonpremulAsColorU32ArgbPremul(argb_nonpremul: u32) ColorU32ArgbPremul {
        const a: u32 = 255 & (argb_nonpremul >> 24);
        const a16: u32 = a *% @as(u32, 257 * 257);
        var r: u32 = 255 & (argb_nonpremul >> 16);
        r = ((r *% a16) / 65535) >> 8;
        var g: u32 = 255 & (argb_nonpremul >> 8);
        g = ((g *% a16) / 65535) >> 8;
        var b: u32 = 255 & (argb_nonpremul >> 0);
        b = ((b *% a16) / 65535) >> 8;
        return (((a << 24) | (r << 16)) | (g << 8)) | (b << 0);
    }

    pub fn colorU32ArgbPremulAsColorU32ArgbNonpremul(c: ColorU32ArgbPremul) u32 {
        const a: u32 = 255 & (c >> 24);
        if (a == 255) {
            return c;
        } else if (a == 0) {
            return 0;
        }
        const a16: u32 = a *% 257;
        var r: u32 = 255 & (c >> 16);
        r = ((r *% @as(u32, 257 * 65535)) / a16) >> 8;
        var g: u32 = 255 & (c >> 8);
        g = ((g *% @as(u32, 257 * 65535)) / a16) >> 8;
        var b: u32 = 255 & (c >> 0);
        b = ((b *% @as(u32, 257 * 65535)) / a16) >> 8;
        return (((a << 24) | (r << 16)) | (g << 8)) | (b << 0);
    }

    pub fn colorU64ArgbNonpremulAsColorU32ArgbPremul(argb_nonpremul: u64) ColorU32ArgbPremul {
        const a16: u32 = @as(u32, @truncate(65535 & (argb_nonpremul >> 48)));
        var r16: u32 = @as(u32, @truncate(65535 & (argb_nonpremul >> 32)));
        r16 = (r16 *% a16) / 65535;
        var g16: u32 = @as(u32, @truncate(65535 & (argb_nonpremul >> 16)));
        g16 = (g16 *% a16) / 65535;
        var b16: u32 = @as(u32, @truncate(65535 & (argb_nonpremul >> 0)));
        b16 = (b16 *% a16) / 65535;
        return ((((a16 >> 8) << 24) | ((r16 >> 8) << 16)) | ((g16 >> 8) << 8)) | ((b16 >> 8) << 0);
    }

    pub fn colorU32ArgbPremulAsColorU64ArgbNonpremul(c: ColorU32ArgbPremul) u64 {
        const a: u32 = 255 & (c >> 24);
        if (a == 255) {
            const r16: u64 = @as(u64, 257 *% (255 & (c >> 16)));
            const g16: u64 = @as(u64, 257 *% (255 & (c >> 8)));
            const b16: u64 = @as(u64, 257 *% (255 & (c >> 0)));
            return ((18446462598732840960 | (r16 << 32)) | (g16 << 16)) | (b16 << 0);
        } else if (a == 0) {
            return 0;
        }
        const a16: u64 = @as(u64, a *% 257);
        const r: u64 = @as(u64, 255 & (c >> 16));
        const r16_1: u64 = (r *% @as(u64, 257 * 65535)) / a16;
        const g: u64 = @as(u64, 255 & (c >> 8));
        const g16_1: u64 = (g *% @as(u64, 257 * 65535)) / a16;
        const b: u64 = @as(u64, 255 & (c >> 0));
        const b16_1: u64 = (b *% @as(u64, 257 * 65535)) / a16;
        return (((a16 << 48) | (r16_1 << 32)) | (g16_1 << 16)) | (b16_1 << 0);
    }

    pub fn colorU64ArgbPremulAsColorU8Gray(argb_premul: u64) u8 {
        const r16: u32 = @as(u32, @truncate(65535 & (argb_premul >> 32)));
        const g16: u32 = @as(u32, @truncate(65535 & (argb_premul >> 16)));
        const b16: u32 = @as(u32, @truncate(65535 & (argb_premul >> 0)));
        const weighted_average: u32 = (((19595 *% r16) +% (38470 *% g16)) +% (7471 *% b16)) +% 32768;
        return @as(u8, @truncate(weighted_average >> 24));
    }

    pub fn colorU64ArgbPremulAsColorU64ArgbNonpremul(argb_premul: u64) u64 {
        const a: u64 = 65535 & (argb_premul >> 48);
        if (a == 65535) {
            return argb_premul;
        } else if (a == 0) {
            return 0;
        }
        var r: u64 = 65535 & (argb_premul >> 32);
        r = (r *% 65535) / a;
        var g: u64 = 65535 & (argb_premul >> 16);
        g = (g *% 65535) / a;
        var b: u64 = 65535 & (argb_premul >> 0);
        b = (b *% 65535) / a;
        return (((a << 48) | (r << 32)) | (g << 16)) | (b << 0);
    }

    pub fn colorU64ArgbNonpremulAsColorU64ArgbPremul(argb_nonpremul: u64) u64 {
        const a: u64 = 65535 & (argb_nonpremul >> 48);
        var r: u64 = 65535 & (argb_nonpremul >> 32);
        r = (r *% a) / 65535;
        var g: u64 = 65535 & (argb_nonpremul >> 16);
        g = (g *% a) / 65535;
        var b: u64 = 65535 & (argb_nonpremul >> 0);
        b = (b *% a) / 65535;
        return (((a << 48) | (r << 32)) | (g << 16)) | (b << 0);
    }

    pub fn colorU64ArgbNonpremulAsColorU8Gray(argb_nonpremul: u64) u8 {
        const a16: u32 = @as(u32, @truncate(65535 & (argb_nonpremul >> 48)));
        var r16: u32 = @as(u32, @truncate(65535 & (argb_nonpremul >> 32)));
        r16 = (r16 *% a16) / 65535;
        var g16: u32 = @as(u32, @truncate(65535 & (argb_nonpremul >> 16)));
        g16 = (g16 *% a16) / 65535;
        var b16: u32 = @as(u32, @truncate(65535 & (argb_nonpremul >> 0)));
        b16 = (b16 *% a16) / 65535;
        const weighted_average: u32 = (((19595 *% r16) +% (38470 *% g16)) +% (7471 *% b16)) +% 32768;
        return @as(u8, @truncate(weighted_average >> 24));
    }

    pub fn colorU32AsColorU64(c: u32) u64 {
        const a16: u64 = @as(u64, 257 *% (255 & (c >> 24)));
        const r16: u64 = @as(u64, 257 *% (255 & (c >> 16)));
        const g16: u64 = @as(u64, 257 *% (255 & (c >> 8)));
        const b16: u64 = @as(u64, 257 *% (255 & (c >> 0)));
        return (((a16 << 48) | (r16 << 32)) | (g16 << 16)) | (b16 << 0);
    }

    pub fn colorU64AsColorU32(c: u64) u32 {
        const a: u32 = @as(u32, @truncate(255 & (c >> 56)));
        const r: u32 = @as(u32, @truncate(255 & (c >> 40)));
        const g: u32 = @as(u32, @truncate(255 & (c >> 24)));
        const b: u32 = @as(u32, @truncate(255 & (c >> 8)));
        return (((a << 24) | (r << 16)) | (g << 8)) | (b << 0);
    }

    pub fn colorYccBt601frAsColorU32(yy: u8, cb: u8, cr: u8) ColorU32ArgbPremul {
        const yy32: u32 = ((@as(u32, yy)) << 16) | @as(u32, @as(i32, 1) << 15);
        const cb32: u32 = (@as(u32, cb)) -% 128;
        const cr32: u32 = (@as(u32, cr)) -% 128;
        var rr32: u32 = yy32 +% (91881 *% cr32);
        var gg32: u32 = (yy32 -% (22554 *% cb32)) -% (46802 *% cr32);
        var bb32: u32 = yy32 +% (116130 *% cb32);
        if ((rr32 >> 24) != 0) {
            rr32 = ~(@as(u32, @bitCast((@as(i32, @bitCast(rr32))) >> 31)));
        }
        if ((gg32 >> 24) != 0) {
            gg32 = ~(@as(u32, @bitCast((@as(i32, @bitCast(gg32))) >> 31)));
        }
        if ((bb32 >> 24) != 0) {
            bb32 = ~(@as(u32, @bitCast((@as(i32, @bitCast(bb32))) >> 31)));
        }
        return ((4278190080 | ((16711680 & rr32) >> 0)) | ((16711680 & gg32) >> 8)) | ((16711680 & bb32) >> 16);
    }

    pub fn colorYccBt601frAsColorU32Abgr(yy: u8, cb: u8, cr: u8) u32 {
        const yy32: u32 = ((@as(u32, yy)) << 16) | @as(u32, @as(i32, 1) << 15);
        const cb32: u32 = (@as(u32, cb)) -% 128;
        const cr32: u32 = (@as(u32, cr)) -% 128;
        var rr32: u32 = yy32 +% (91881 *% cr32);
        var gg32: u32 = (yy32 -% (22554 *% cb32)) -% (46802 *% cr32);
        var bb32: u32 = yy32 +% (116130 *% cb32);
        if ((rr32 >> 24) != 0) {
            rr32 = ~(@as(u32, @bitCast((@as(i32, @bitCast(rr32))) >> 31)));
        }
        if ((gg32 >> 24) != 0) {
            gg32 = ~(@as(u32, @bitCast((@as(i32, @bitCast(gg32))) >> 31)));
        }
        if ((bb32 >> 24) != 0) {
            bb32 = ~(@as(u32, @bitCast((@as(i32, @bitCast(bb32))) >> 31)));
        }
        return ((4278190080 | ((16711680 & bb32) >> 0)) | ((16711680 & gg32) >> 8)) | ((16711680 & rr32) >> 16);
    }

    pub fn colorYccBt601srAsColorU32(yy: u8, cb: u8, cr: u8) ColorU32ArgbPremul {
        const y0: i32 = (@as(i32, yy) * 19077) >> 8;
        const rr: i32 = (@as(i32, cr) * 26149) >> 8;
        const gb: i32 = (@as(i32, cb) * 6419) >> 8;
        const gr: i32 = (@as(i32, cr) * 13320) >> 8;
        const bb: i32 = (@as(i32, cb) * 33050) >> 8;
        const r1: i32 = (y0 + rr) - 14234;
        const g1: i32 = ((y0 - gb) - gr) + 8708;
        const b1: i32 = (y0 + bb) - 17685;
        const r: u32 = (if (r1 < 0) 0 else (if (r1 > 16320) 255 else (@as(u32, @bitCast(r1)) >> 6)));
        const g: u32 = (if (g1 < 0) 0 else (if (g1 > 16320) 255 else (@as(u32, @bitCast(g1)) >> 6)));
        const b: u32 = (if (b1 < 0) 0 else (if (b1 > 16320) 255 else (@as(u32, @bitCast(b1)) >> 6)));
        return ((4278190080 | (r << 16)) | (g << 8)) | b;
    }

    pub fn colorYccBt601srAsColorU32Abgr(yy: u8, cb: u8, cr: u8) u32 {
        const y0: i32 = (@as(i32, yy) * 19077) >> 8;
        const rr: i32 = (@as(i32, cr) * 26149) >> 8;
        const gb: i32 = (@as(i32, cb) * 6419) >> 8;
        const gr: i32 = (@as(i32, cr) * 13320) >> 8;
        const bb: i32 = (@as(i32, cb) * 33050) >> 8;
        const r1: i32 = (y0 + rr) - 14234;
        const g1: i32 = ((y0 - gb) - gr) + 8708;
        const b1: i32 = (y0 + bb) - 17685;
        const r: u32 = (if (r1 < 0) 0 else (if (r1 > 16320) 255 else (@as(u32, @bitCast(r1)) >> 6)));
        const g: u32 = (if (g1 < 0) 0 else (if (g1 > 16320) 255 else (@as(u32, @bitCast(g1)) >> 6)));
        const b: u32 = (if (b1 < 0) 0 else (if (b1 > 16320) 255 else (@as(u32, @bitCast(b1)) >> 6)));
        return ((4278190080 | (b << 16)) | (g << 8)) | r;
    }

    pub fn colorSwapU32ArgbAbgr(u: u32) u32 {
        const o: u32 = @as(u32, @truncate(@as(u64, u) & 4278255360));
        const r: u32 = @as(u32, @truncate(@as(u64, u) & 16711680));
        const b: u32 = @as(u32, @truncate(@as(u64, u) & 255));
        return (o | (r >> 16)) | (b << 16);
    }

    pub fn colorSwapU64ArgbAbgr(u: u64) u64 {
        const o: u64 = u & 18446462603027742720;
        const r: u64 = u & 281470681743360;
        const b: u64 = u & 65535;
        return (o | (r >> 32)) | (b << 32);
    }

    pub fn pixelPaletteClosestElement(palette_slice: []u8, palette_format: PixelFormat, c: ColorU32ArgbPremul) u8 {
        var n: usize = palette_slice.len / 4;
        if (n > @as(usize, @divTrunc(1024, 4))) {
            n = @as(usize, @divTrunc(1024, 4));
        }
        var best_index: usize = 0;
        var best_score: u64 = 18446744073709551615;
        const ca: u32 = 257 *% (255 & (c >> 24));
        const cr: u32 = 257 *% (255 & (c >> 16));
        const cg: u32 = 257 *% (255 & (c >> 8));
        const cb: u32 = 257 *% (255 & (c >> 0));
        switch (palette_format.repr) {
            2164523016, 2181300232, 2198077448 => __swp_1: {
                {
                    const nonpremul: bool = palette_format.repr == 2164523016;
                    var i: usize = 0;
                    {
                        i = 0;
                        while (i < n) : (i +%= 1) {
                            var pb: u32 = 257 *% (@as(u32, palette_slice.ptr[(4 *% i) +% 0]));
                            var pg: u32 = 257 *% (@as(u32, palette_slice.ptr[(4 *% i) +% 1]));
                            var pr: u32 = 257 *% (@as(u32, palette_slice.ptr[(4 *% i) +% 2]));
                            var pa: u32 = 257 *% (@as(u32, palette_slice.ptr[(4 *% i) +% 3]));
                            if (nonpremul and (pa != 65535)) {
                                pb = (pb *% pa) / 65535;
                                pg = (pg *% pa) / 65535;
                                pr = (pr *% pa) / 65535;
                            }
                            pb -%= cb;
                            pg -%= cg;
                            pr -%= cr;
                            pa -%= ca;
                            const score: u64 = (((@as(u64, pb *% pb)) +% (@as(u64, pg *% pg))) +% (@as(u64, pr *% pr))) +% (@as(u64, pa *% pa));
                            if (best_score > score) {
                                best_score = score;
                                best_index = i;
                            }
                        }
                    }
                    break :__swp_1;
                }
            },
            else => {},
        }
        return @as(u8, @truncate(best_index));
    }
};

pub fn multiplyU64(x: u64, y: u64) MultiplyU64Output {
    const z: u128 = (@as(u128, x)) *% (@as(u128, y));
    var o: MultiplyU64Output = .{};
    o.lo = @as(u64, @truncate(z));
    o.hi = @as(u64, @truncate(z >> 64));
    return o;
}

pub fn packU8x8leAsU64(a0: u8, a1: u8, a2: u8, a3: u8, a4: u8, a5: u8, a6: u8, a7: u8) u64 {
    return ((((((((@as(u64, a0)) << 0) | ((@as(u64, a1)) << 8)) | ((@as(u64, a2)) << 16)) | ((@as(u64, a3)) << 24)) | ((@as(u64, a4)) << 32)) | ((@as(u64, a5)) << 40)) | ((@as(u64, a6)) << 48)) | ((@as(u64, a7)) << 56);
}

pub fn packU16x4leAsU64(a0: u16, a1: u16, a2: u16, a3: u16) u64 {
    return ((((@as(u64, a0)) << 0) | ((@as(u64, a1)) << 16)) | ((@as(u64, a2)) << 32)) | ((@as(u64, a3)) << 48);
}

pub fn packU32x2leAsU64(a0: u32, a1: u32) u64 {
    return ((@as(u64, a0)) << 0) | ((@as(u64, a1)) << 32);
}

pub fn tableFlattenedLength(width: usize, height: usize, stride: usize) usize {
    if (height == 0) {
        return 0;
    }
    return ((height -% 1) *% stride) +% width;
}

pub fn nullPixelConfig() PixelConfig {
    var ret: PixelConfig = .{};
    ret.state.pixfmt.repr = 0;
    ret.state.pixsub.repr = 0;
    ret.state.width = 0;
    ret.state.height = 0;
    return ret;
}

pub fn nullImageConfig() ImageConfig {
    var ret: ImageConfig = .{};
    ret.pixcfg = nullPixelConfig();
    ret.state.first_frame_io_position = 0;
    ret.state.first_frame_is_opaque = false;
    return ret;
}

pub fn nullFrameConfig() FrameConfig {
    var ret: FrameConfig = .{};
    ret.state.bounds = makeRectIeU32(0, 0, 0, 0);
    ret.state.duration = 0;
    ret.state.index = 0;
    ret.state.io_position = 0;
    ret.state.disposal = 0;
    ret.state.opaque_within_bounds = false;
    ret.state.overwrite_instead_of_blend = false;
    return ret;
}

pub fn nullPixelBuffer() PixelBuffer {
    var ret: PixelBuffer = .{};
    ret.pixcfg = nullPixelConfig();
    ret.state.planes[0] = TableU8{};
    ret.state.planes[1] = TableU8{};
    ret.state.planes[2] = TableU8{};
    ret.state.planes[3] = TableU8{};
    return ret;
}

pub fn utilityDemakePixelBlend(a: PixelBlend) u8 {
    return a;
}

// ============================================================================
// Internal Lookup Tables & Pixel Swizzler Implementation
// ============================================================================

const low_bits_mask__u8: [8]u8 = .{ 0, 1, 3, 7, 15, 31, 63, 127 };
const low_bits_mask__u16: [16]u16 = .{ 0, 1, 3, 7, 15, 31, 63, 127, 255, 511, 1023, 2047, 4095, 8191, 16383, 32767 };
pub const low_bits_mask__u32: [32]u32 = .{
    0,     1,      3,      7,      15,      31,      63,      127,     255,      511,      1023,     2047,      4095,      8191,      16383,      32767,
    65535, 131071, 262143, 524287, 1048575, 2097151, 4194303, 8388607, 16777215, 33554431, 67108863, 134217727, 268435455, 536870911, 1073741823, 2147483647,
};
pub const low_bits_mask__u64: [64]u64 = .{
    0,               1,               3,                7,                15,               31,               63,                127,               255,               511,                1023,               2047,               4095,                8191,                16383,               32767,
    65535,           131071,          262143,           524287,           1048575,          2097151,          4194303,           8388607,           16777215,          33554431,           67108863,           134217727,          268435455,           536870911,           1073741823,          2147483647,
    4294967295,      8589934591,      17179869183,      34359738367,      68719476735,      137438953471,     274877906943,      549755813887,      1099511627775,     2199023255551,      4398046511103,      8796093022207,      17592186044415,      35184372088831,      70368744177663,      140737488355327,
    281474976710655, 562949953421311, 1125899906842623, 2251799813685247, 4503599627370495, 9007199254740991, 18014398509481983, 36028797018963967, 72057594037927935, 144115188075855871, 288230376151711743, 576460752303423487, 1152921504606846975, 2305843009213693951, 4611686018427387903, 9223372036854775807,
};
const pixel_format__bits_per_channel: [16]u32 = .{ 0, 1, 2, 3, 4, 5, 6, 7, 8, 10, 12, 16, 24, 32, 48, 64 };

fn privIterateTotalAdvance(total_len: usize, iter_len: usize, iter_advance: usize) usize {
    if (total_len >= iter_len) {
        const n: usize = total_len -% iter_len;
        return ((n / iter_advance) *% iter_advance) +% iter_advance;
    }
    return 0;
}

pub fn privSliceU8CopyFromSlice(dst: []u8, src: []const u8) u64 {
    const len: usize = (if (dst.len < src.len) dst.len else src.len);
    if (len > 0) {
        @memmove(dst.ptr[0..len], src.ptr[0..len]);
    }
    return len;
}

pub fn privTableU8RowU32(t: TableU8, y: u32) []u8 {
    if (@as(usize, @intCast(y)) < t.height) {
        return (t.ptr + (t.stride *% @as(usize, @intCast(y))))[0..t.width];
    }
    return &.{};
}

fn privRangeIiU32GetMinIncl(r: *const RangeIIU32) u32 {
    return r.min_incl;
}

fn privRangeIiU32GetMaxIncl(r: *const RangeIIU32) u32 {
    return r.max_incl;
}

fn privRangeIeU32GetMinIncl(r: *const RangeIEU32) u32 {
    return r.min_incl;
}

fn privRangeIeU32GetMaxExcl(r: *const RangeIEU32) u32 {
    return r.max_excl;
}

pub fn privRangeIiU64GetMinIncl(r: *const RangeIIU64) u64 {
    return r.min_incl;
}

pub fn privRangeIiU64GetMaxIncl(r: *const RangeIIU64) u64 {
    return r.max_incl;
}

fn privRangeIeU64GetMinIncl(r: *const RangeIEU64) u64 {
    return r.min_incl;
}

fn privRangeIeU64GetMaxExcl(r: *const RangeIEU64) u64 {
    return r.max_excl;
}

pub fn privIoCountSince(mark: u64, index: u64) u64 {
    if (index >= mark) {
        return index -% mark;
    }
    return 0;
}

pub fn privIoReaderLimit(ptr_io2_r: *[*]const u8, iop_r: [*]const u8, limit: u64) void {
    if ((byteDistance(ptr_io2_r.*, iop_r)) > limit) {
        ptr_io2_r.* = iop_r + @as(usize, @intCast(limit));
    }
}

pub fn privIoReaderLimitedCopyU32ToSlice(ptr_iop_r: *[*]const u8, io2_r: [*]const u8, length: u32, dst: []u8) u32 {
    const iop_r: [*]const u8 = ptr_iop_r.*;
    var n: usize = dst.len;
    if (n > @as(usize, @intCast(length))) {
        n = @as(usize, @intCast(length));
    }
    if (n > (byteDistance(io2_r, iop_r))) {
        n = byteDistance(io2_r, iop_r);
    }
    if (n > 0) {
        @memmove(dst.ptr[0..n], iop_r[0..n]);
        ptr_iop_r.* += n;
    }
    return @as(u32, @truncate(n));
}

pub fn privIoReaderMatch7(arg_iop_r: [*]const u8, io2_r: [*]const u8, r: *IoBuffer, arg_a: u64) u32 {
    var iop_r: [*]const u8 = arg_iop_r;
    var a: u64 = arg_a;
    var n: u32 = @as(u32, @truncate(a & 7));
    a >>= 8;
    if ((ptrDiffU8(io2_r, iop_r)) >= 8) {
        const x: u64 = peekU64LE(iop_r);
        const shift: u32 = 8 *% (8 -% n);
        return @as(u32, @bitCast((if ((a << @intCast(shift)) == (x << @intCast(shift))) @as(i32, 0) else 2)));
    }
    while (n > 0) : (n -%= 1) {
        if (@intFromPtr(iop_r) >= @intFromPtr(io2_r)) {
            return @as(u32, @bitCast((if (r.meta.closed) @as(i32, 2) else 1)));
        } else if (@as(i32, iop_r[0]) != @as(i32, @as(u8, @truncate(a)))) {
            return 2;
        }
        iop_r += 1;
        a >>= 8;
    }
    return 0;
}

pub fn privIoWriterCopyFromSlice(ptr_iop_w: *[*]u8, io2_w: [*]u8, src: []const u8) u64 {
    const iop_w: [*]u8 = ptr_iop_w.*;
    var n: usize = src.len;
    if (n > (byteDistance(io2_w, iop_w))) {
        n = byteDistance(io2_w, iop_w);
    }
    if (n > 0) {
        @memmove(iop_w[0..n], src.ptr[0..n]);
        ptr_iop_w.* += n;
    }
    return n;
}

fn privIoWriterLimit(ptr_io2_w: *[*]u8, iop_w: [*]u8, limit: u64) void {
    if ((byteDistance(ptr_io2_w.*, iop_w)) > limit) {
        ptr_io2_w.* = iop_w + @as(usize, @intCast(limit));
    }
}

pub fn privIoWriterLimitedCopyU32FromHistory(ptr_iop_w: *[*]u8, io0_w: [*]u8, io2_w: [*]u8, arg_length: u32, distance: u32) u32 {
    var length: u32 = arg_length;
    if (!(distance != 0)) {
        return 0;
    }
    var p: [*]u8 = ptr_iop_w.*;
    if (byteDistance(p, io0_w) < @as(usize, @intCast(distance))) {
        return 0;
    }
    var q: [*]u8 = p - @as(usize, @intCast(distance));
    var n: usize = byteDistance(io2_w, p);
    if (@as(usize, @intCast(length)) > n) {
        length = @as(u32, @truncate(n));
    } else {
        n = @as(usize, @intCast(length));
    }
    while (n >= 3) : (n -%= 3) {
        const previous_1 = p;
        p += 1;
        previous_1[0] = q[0];
        q += 1;
        const previous_2 = p;
        p += 1;
        previous_2[0] = q[0];
        q += 1;
        const previous_3 = p;
        p += 1;
        previous_3[0] = q[0];
        q += 1;
    }
    while (n != 0) : (n -%= 1) {
        const previous_4 = p;
        p += 1;
        previous_4[0] = q[0];
        q += 1;
    }
    ptr_iop_w.* = p;
    return length;
}

pub fn privIoWriterLimitedCopyU32FromHistoryFast(ptr_iop_w: *[*]u8, io0_w: [*]u8, io2_w: [*]u8, length: u32, distance: u32) u32 {
    _ = io0_w;
    _ = io2_w;
    var p: [*]u8 = ptr_iop_w.*;
    var q: [*]u8 = p - @as(usize, @intCast(distance));
    var n: u32 = length;
    while (n >= 3) : (n -%= 3) {
        const previous_1 = p;
        p += 1;
        previous_1[0] = q[0];
        q += 1;
        const previous_2 = p;
        p += 1;
        previous_2[0] = q[0];
        q += 1;
        const previous_3 = p;
        p += 1;
        previous_3[0] = q[0];
        q += 1;
    }
    while (n != 0) : (n -%= 1) {
        const previous_4 = p;
        p += 1;
        previous_4[0] = q[0];
        q += 1;
    }
    ptr_iop_w.* = p;
    return length;
}

pub fn privIoWriterLimitedCopyU32FromHistoryFastReturnCusp(ptr_iop_w: *[*]u8, io0_w: [*]u8, io2_w: [*]u8, length: u32, distance: u32) u32 {
    _ = io0_w;
    _ = io2_w;
    var p: [*]u8 = ptr_iop_w.*;
    var q: [*]u8 = p - @as(usize, @intCast(distance));
    var n: u32 = length;
    while (n >= 3) : (n -%= 3) {
        const previous_1 = p;
        p += 1;
        previous_1[0] = q[0];
        q += 1;
        const previous_2 = p;
        p += 1;
        previous_2[0] = q[0];
        q += 1;
        const previous_3 = p;
        p += 1;
        previous_3[0] = q[0];
        q += 1;
    }
    while (n != 0) : (n -%= 1) {
        const previous_4 = p;
        p += 1;
        previous_4[0] = q[0];
        q += 1;
    }
    ptr_iop_w.* = p;
    return @as(u32, peekU16LE(q - 1));
}

pub fn privIoWriterLimitedCopyU32FromHistory8ByteChunksDistance1Fast(ptr_iop_w: *[*]u8, io0_w: [*]u8, io2_w: [*]u8, length: u32, distance: u32) u32 {
    _ = io0_w;
    _ = io2_w;
    _ = distance;
    var p: [*]u8 = ptr_iop_w.*;
    var x: u64 = @as(u64, (p - 1)[0]);
    x |= x << 8;
    x |= x << 16;
    x |= x << 32;
    var n: u32 = length;
    while (true) {
        pokeU64LE(p, x);
        if (n <= 8) {
            p += @as(usize, @intCast(n));
            break;
        }
        p += 8;
        n -%= 8;
    }
    ptr_iop_w.* = p;
    return length;
}

fn privIoWriterLimitedCopyU32FromHistory8ByteChunksDistance1FastReturnCusp(ptr_iop_w: *[*]u8, io0_w: [*]u8, io2_w: [*]u8, length: u32, distance: u32) u32 {
    _ = io0_w;
    _ = io2_w;
    var p: [*]u8 = ptr_iop_w.*;
    var q: [*]u8 = p - @as(usize, @intCast(distance));
    var x: u64 = @as(u64, (p - 1)[0]);
    x |= x << 8;
    x |= x << 16;
    x |= x << 32;
    var n: u32 = length;
    while (true) {
        pokeU64LE(p, x);
        if (n <= 8) {
            p += @as(usize, @intCast(n));
            q += @as(usize, @intCast(n));
            break;
        }
        p += 8;
        q += 8;
        n -%= 8;
    }
    ptr_iop_w.* = p;
    return @as(u32, peekU16LE(q - 1));
}

pub fn privIoWriterLimitedCopyU32FromHistory8ByteChunksFast(ptr_iop_w: *[*]u8, io0_w: [*]u8, io2_w: [*]u8, length: u32, distance: u32) u32 {
    _ = io0_w;
    _ = io2_w;
    var p: [*]u8 = ptr_iop_w.*;
    var q: [*]u8 = p - @as(usize, @intCast(distance));
    var n: u32 = length;
    while (true) {
        @memcpy(p[0..8], q[0..8]);
        if (n <= 8) {
            p += @as(usize, @intCast(n));
            break;
        }
        p += 8;
        q += 8;
        n -%= 8;
    }
    ptr_iop_w.* = p;
    return length;
}

pub fn privIoWriterLimitedCopyU32FromHistory8ByteChunksFastReturnCusp(ptr_iop_w: *[*]u8, io0_w: [*]u8, io2_w: [*]u8, length: u32, distance: u32) u32 {
    _ = io0_w;
    _ = io2_w;
    var p: [*]u8 = ptr_iop_w.*;
    var q: [*]u8 = p - @as(usize, @intCast(distance));
    var n: u32 = length;
    while (true) {
        @memcpy(p[0..8], q[0..8]);
        if (n <= 8) {
            p += @as(usize, @intCast(n));
            q += @as(usize, @intCast(n));
            break;
        }
        p += 8;
        q += 8;
        n -%= 8;
    }
    ptr_iop_w.* = p;
    return @as(u32, peekU16LE(q - 1));
}

pub fn privIoWriterLimitedCopyU32FromReader(ptr_iop_w: *[*]u8, io2_w: [*]u8, length: u32, ptr_iop_r: *[*]const u8, io2_r: [*]const u8) u32 {
    const iop_w: [*]u8 = ptr_iop_w.*;
    var n: usize = @as(usize, @intCast(length));
    if (n > (byteDistance(io2_w, iop_w))) {
        n = byteDistance(io2_w, iop_w);
    }
    const iop_r: [*]const u8 = ptr_iop_r.*;
    if (n > (byteDistance(io2_r, iop_r))) {
        n = byteDistance(io2_r, iop_r);
    }
    if (n > 0) {
        @memmove(iop_w[0..n], iop_r[0..n]);
        ptr_iop_w.* += n;
        ptr_iop_r.* += n;
    }
    return @as(u32, @truncate(n));
}

pub fn privIoWriterLimitedCopyU32FromSlice(ptr_iop_w: *[*]u8, io2_w: [*]u8, length: u32, src: []const u8) u32 {
    const iop_w: [*]u8 = ptr_iop_w.*;
    var n: usize = src.len;
    if (n > @as(usize, @intCast(length))) {
        n = @as(usize, @intCast(length));
    }
    if (n > (byteDistance(io2_w, iop_w))) {
        n = byteDistance(io2_w, iop_w);
    }
    if (n > 0) {
        @memmove(iop_w[0..n], src.ptr[0..n]);
        ptr_iop_w.* += n;
    }
    return @as(u32, @truncate(n));
}

pub fn privIoWriterSet(b: *IoBuffer, ptr_iop_w: *[*]u8, ptr_io0_w: *[*]u8, ptr_io1_w: *[*]u8, ptr_io2_w: *[*]u8, data: []u8, history_position: u64) *IoBuffer {
    b.data = data;
    b.meta.wi = 0;
    b.meta.ri = 0;
    b.meta.pos = history_position;
    b.meta.closed = false;
    ptr_iop_w.* = data.ptr;
    ptr_io0_w.* = data.ptr;
    ptr_io1_w.* = data.ptr;
    ptr_io2_w.* = data.ptr + data.len;
    return b;
}
