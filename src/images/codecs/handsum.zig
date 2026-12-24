// Copyright 2017 The Wuffs Authors. SPDX-License-Identifier: Apache-2.0 OR MIT

const std = @import("std");
const base = @import("../base.zig");
const DecodeFrameOptions = base.DecodeFrameOptions;
const FrameConfig = base.FrameConfig;
const ImageConfig = base.ImageConfig;
const ImageDecoder = base.ImageDecoder;
const InitializeOptions = base.InitializeOptions;
const IoBuffer = base.IoBuffer;
const MAGIC_DISABLED = base.MAGIC_DISABLED;
const MAGIC_OK = base.MAGIC_OK;
const MoreInformation = base.MoreInformation;
const PixelBlend = base.PixelBlend;
const PixelBuffer = base.PixelBuffer;
const PixelFormat = base.PixelFormat;
const PixelSwizzler = base.PixelSwizzler;
const RangeIIU64 = base.RangeIIU64;
const RectIEU32 = base.RectIEU32;
const Status = base.Status;
const TableU8 = base.TableU8;
const byteDistance = base.byteDistance;
const color = base.color;
const emptyConstPtr = base.emptyConstPtr;
const makePixelFormat = base.makePixelFormat;
const makeRangeIiU64 = base.makeRangeIiU64;
const makeRectIeU32 = base.makeRectIeU32;
const peekU24BE = base.peekU24BE;
const privIoReaderLimitedCopyU32ToSlice = base.privIoReaderLimitedCopyU32ToSlice;
const privTableU8RowU32 = base.privTableU8RowU32;
const ptrDiffU8 = base.ptrDiffU8;
const statusReprEql = base.statusReprEql;
const subsliceJ = base.subsliceJ;

pub const error_bad_header: Status = .{ .repr = "#handsum: bad header" };
pub const error_truncated_input: Status = .{ .repr = "#handsum: truncated input" };
pub const DECODER_WORKBUF_LEN_MAX_INCL_WORST_CASE = 0;
pub const FIXED_POINT_INV_SQRT_2 = 46341;
pub const FIXED_POINT_HALF = 32768;
pub const FIXED_POINT_INV_2_SQRT_2 = 23170;
const PAYLOAD_SIZES: [4][4]u8 = .{
    .{ 30, 48, 80, 96 },
    .{ 0, 0, 0, 0 },
    .{ 45, 72, 120, 144 },
    .{ 69, 96, 144, 168 },
};
const NUM_COEFFS: [4]u32 = .{ 15, 6, 10, 3 };
const CLAMP_7: [32]u8 = .{
    0, 1, 2, 3, 4, 5, 6, 7, 7, 7, 7, 7, 7, 7, 7, 7,
    0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0,
};
const ZIGZAG: [2][15]u8 = .{
    .{ 0, 1, 5, 10, 6, 2, 3, 7, 11, 15, 20, 16, 12, 8, 4 },
    .{ 0, 1, 4, 8, 5, 2, 3, 6, 9, 12, 0, 0, 0, 0, 0 },
};
const CUBE_ROOT: [256]u8 = .{
    0,   0,   1,   1,   1,   2,   2,   2,   3,   3,   3,   4,   4,   4,   5,   5,
    6,   6,   6,   7,   7,   7,   8,   8,   9,   9,   9,   10,  10,  11,  11,  11,
    12,  12,  13,  13,  13,  14,  14,  15,  15,  15,  16,  16,  17,  17,  18,  18,
    19,  19,  19,  20,  20,  21,  21,  22,  22,  23,  23,  24,  24,  25,  25,  26,
    26,  27,  27,  28,  29,  29,  30,  30,  31,  31,  32,  33,  33,  34,  34,  35,
    36,  36,  37,  38,  38,  39,  40,  40,  41,  42,  43,  43,  44,  45,  46,  47,
    47,  48,  49,  50,  51,  52,  53,  54,  55,  56,  57,  58,  59,  60,  61,  63,
    64,  65,  67,  68,  70,  72,  73,  75,  77,  79,  82,  85,  88,  91,  96,  103,
    128, 153, 160, 165, 168, 171, 174, 177, 179, 181, 183, 184, 186, 188, 189, 191,
    192, 193, 195, 196, 197, 198, 199, 200, 201, 202, 203, 204, 205, 206, 207, 208,
    209, 209, 210, 211, 212, 213, 213, 214, 215, 216, 216, 217, 218, 218, 219, 220,
    220, 221, 222, 222, 223, 223, 224, 225, 225, 226, 226, 227, 227, 228, 229, 229,
    230, 230, 231, 231, 232, 232, 233, 233, 234, 234, 235, 235, 236, 236, 237, 237,
    237, 238, 238, 239, 239, 240, 240, 241, 241, 241, 242, 242, 243, 243, 243, 244,
    244, 245, 245, 245, 246, 246, 247, 247, 247, 248, 248, 249, 249, 249, 250, 250,
    250, 251, 251, 252, 252, 252, 253, 253, 253, 254, 254, 254, 255, 255, 255, 255,
};
const SMOOTHING_PAIRS_16X16: [56]u8 = .{
    7,   8,   23,  24,  39,  40,  55,  56,  71,  72,  87,  88,  103, 104, 112, 128,
    113, 129, 114, 130, 115, 131, 116, 132, 117, 133, 118, 134, 121, 137, 122, 138,
    123, 139, 124, 140, 125, 141, 126, 142, 127, 143, 151, 152, 167, 168, 183, 184,
    199, 200, 215, 216, 231, 232, 247, 248,
};
const SMOOTHING_PAIRS_8X8: [24]u8 = .{
    3,  4,  11, 12, 19, 20, 24, 32, 25, 33, 26, 34, 29, 37, 30, 38,
    31, 39, 43, 44, 51, 52, 59, 60,
};
const COSINES: [32]u32 = .{
    65536,      64277,      60547,      54491,      46341,      36410,      25080,      12785,      0, 4294954511, 4294942216, 4294930886, 4294920955, 4294912805, 4294906749, 4294903019,
    4294901760, 4294903019, 4294906749, 4294912805, 4294920955, 4294930886, 4294942216, 4294954511, 0, 12785,      25080,      36410,      46341,      54491,      60547,      64277,
};
const BIAS_AND_CLAMP: [1024]u8 = .{
    128, 129, 130, 131, 132, 133, 134, 135, 136, 137, 138, 139, 140, 141, 142, 143,
    144, 145, 146, 147, 148, 149, 150, 151, 152, 153, 154, 155, 156, 157, 158, 159,
    160, 161, 162, 163, 164, 165, 166, 167, 168, 169, 170, 171, 172, 173, 174, 175,
    176, 177, 178, 179, 180, 181, 182, 183, 184, 185, 186, 187, 188, 189, 190, 191,
    192, 193, 194, 195, 196, 197, 198, 199, 200, 201, 202, 203, 204, 205, 206, 207,
    208, 209, 210, 211, 212, 213, 214, 215, 216, 217, 218, 219, 220, 221, 222, 223,
    224, 225, 226, 227, 228, 229, 230, 231, 232, 233, 234, 235, 236, 237, 238, 239,
    240, 241, 242, 243, 244, 245, 246, 247, 248, 249, 250, 251, 252, 253, 254, 255,
    255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255,
    255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255,
    255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255,
    255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255,
    255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255,
    255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255,
    255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255,
    255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255,
    255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255,
    255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255,
    255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255,
    255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255,
    255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255,
    255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255,
    255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255,
    255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255,
    255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255,
    255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255,
    255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255,
    255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255,
    255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255,
    255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255,
    255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255,
    255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255,
    0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,
    0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,
    0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,
    0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,
    0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,
    0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,
    0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,
    0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,
    0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,
    0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,
    0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,
    0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,
    0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,
    0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,
    0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,
    0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,
    0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,
    0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,
    0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,
    0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,
    0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,
    0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,
    0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,
    0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,
    0,   1,   2,   3,   4,   5,   6,   7,   8,   9,   10,  11,  12,  13,  14,  15,
    16,  17,  18,  19,  20,  21,  22,  23,  24,  25,  26,  27,  28,  29,  30,  31,
    32,  33,  34,  35,  36,  37,  38,  39,  40,  41,  42,  43,  44,  45,  46,  47,
    48,  49,  50,  51,  52,  53,  54,  55,  56,  57,  58,  59,  60,  61,  62,  63,
    64,  65,  66,  67,  68,  69,  70,  71,  72,  73,  74,  75,  76,  77,  78,  79,
    80,  81,  82,  83,  84,  85,  86,  87,  88,  89,  90,  91,  92,  93,  94,  95,
    96,  97,  98,  99,  100, 101, 102, 103, 104, 105, 106, 107, 108, 109, 110, 111,
    112, 113, 114, 115, 116, 117, 118, 119, 120, 121, 122, 123, 124, 125, 126, 127,
};

pub const Decoder = struct {
    state: struct {
        magic: u32 = 0,
        active_coroutine: u32 = 0,
        width: u32 = 0,
        height: u32 = 0,
        color: u32 = 0,
        quality: u32 = 0,
        call_sequence: u8 = 0,
        bit_offset: u16 = 0,
        coeffs: [25]u16 = @splat(0),
        swizzler: PixelSwizzler = .{},
        p_decode_image_config: u32 = 0,
        p_do_decode_image_config: u32 = 0,
        p_decode_frame_config: u32 = 0,
        p_do_decode_frame_config: u32 = 0,
        p_decode_frame: u32 = 0,
        p_do_decode_frame: u32 = 0,
    } = .{},
    buffers: struct {
        bits: [256]u8 = @splat(0),
        buffers: [2][16][64]u8 = std.mem.zeroes([2][16][64]u8),
        s_do_decode_image_config: struct {
            scratch: u64 = 0,
        } = .{},
        s_do_decode_frame: struct {
            num_read: u32 = 0,
        } = .{},
    } = .{},

    pub fn init() Decoder {
        var self: Decoder = .{};
        _ = self.initialize(InitializeOptions.ALREADY_ZEROED);
        return self;
    }

    pub fn reset(self: *Decoder) void {
        _ = self.initialize(InitializeOptions.DEFAULT);
    }

    pub fn alloc(allocator: std.mem.Allocator) std.mem.Allocator.Error!*Decoder {
        const self = try allocator.create(Decoder);
        self.* = .{};
        _ = self.initialize(InitializeOptions.ALREADY_ZEROED);
        return self;
    }

    pub fn destroy(self: *Decoder, allocator: std.mem.Allocator) void {
        allocator.destroy(self);
    }

    pub inline fn imageDecoder(self: *Decoder) ImageDecoder {
        return ImageDecoder.from(self);
    }

    pub fn initialize(self: *Decoder, arg_options: u32) Status {
        var options = arg_options;
        if ((options & InitializeOptions.ALREADY_ZEROED) != 0) {
            if (self.state.magic != 0) {
                return Status.error_initialize_falsely_claimed_already_zeroed;
            }
        } else {
            if ((options & InitializeOptions.LEAVE_INTERNAL_BUFFERS_UNINITIALIZED) == 0) {
                self.* = .{};
                options |= InitializeOptions.ALREADY_ZEROED;
            } else {
                self.state = .{};
            }
        }
        self.state.magic = MAGIC_OK;
        return Status.ok;
    }

    pub fn getQuirk(self: *const Decoder, key: u32) u64 {
        if ((self.state.magic != MAGIC_OK) and (self.state.magic != MAGIC_DISABLED)) {
            return 0;
        }
        return self.getQuirkU64(key);
    }

    pub fn setQuirk(self: *Decoder, key: u32, value: u64) Status {
        if (self.state.magic != MAGIC_OK) {
            return if (self.state.magic == MAGIC_DISABLED) Status.error_disabled_by_previous_error else Status.error_initialize_not_called;
        }
        return self.setQuirkU64(key, value).ensureNotSuspension();
    }

    pub fn getQuirkU64(self: *const Decoder, key: u32) u64 {
        _ = key;
        if ((self.state.magic != MAGIC_OK) and (self.state.magic != MAGIC_DISABLED)) {
            return 0;
        }
        return 0;
    }

    pub fn setQuirkU64(self: *Decoder, key: u32, value: u64) Status {
        _ = key;
        _ = value;
        if (self.state.magic != MAGIC_OK) {
            return if (self.state.magic == MAGIC_DISABLED) Status.error_disabled_by_previous_error else Status.error_initialize_not_called;
        }
        return Status.error_unsupported_option;
    }

    pub fn setQuirkBytes(self: *Decoder, key: u32, value: []const u8) Status {
        _ = key;
        _ = value;
        if (self.state.magic != MAGIC_OK) {
            return if (self.state.magic == MAGIC_DISABLED) Status.error_disabled_by_previous_error else Status.error_initialize_not_called;
        }
        return Status.error_unsupported_option;
    }

    pub fn decodeImageConfig(self: *Decoder, dst: ?*ImageConfig, src: *IoBuffer) Status {
        var t_0: Status = .{};
        if (self.state.magic != MAGIC_OK) {
            return if (self.state.magic == MAGIC_DISABLED) Status.error_disabled_by_previous_error else Status.error_initialize_not_called;
        }
        if ((self.state.active_coroutine != 0) and (self.state.active_coroutine != 1)) {
            self.state.magic = MAGIC_DISABLED;
            return Status.error_interleaved_coroutine_calls;
        }
        self.state.active_coroutine = 0;
        var status: Status = Status.ok;
        var v_status: Status = Status.ok;
        var resume_point: u32 = self.state.p_decode_image_config;
        sw: switch (resume_point) {
            0, 1 => continue :sw 1002,
            1002 => {
                {
                    t_0 = self.doDecodeImageConfig(dst, src);
                    v_status = t_0;
                }
                if ((statusReprEql(v_status.repr, Status.suspension_short_read.repr)) and src.meta.closed) {
                    status = error_truncated_input;
                    continue :sw 1003;
                }
                status = v_status;
                if (status.isOk()) {
                    continue :sw 1004;
                } else if (!status.isSuspension()) {
                    continue :sw 1003;
                }
                resume_point = 1;
                self.state.p_decode_image_config = if (status.isSuspension()) resume_point else 0;
                self.state.active_coroutine = if (status.isSuspension()) 1 else 0;
                continue :sw 1003;
            },
            1003 => {
                if (status.isError()) {
                    self.state.magic = MAGIC_DISABLED;
                }
                return status;
            },
            1004 => {
                self.state.p_decode_image_config = 0;
                continue :sw 1003;
            },
            else => unreachable,
        }
    }

    fn doDecodeImageConfig(self: *Decoder, dst: ?*ImageConfig, src: *IoBuffer) Status {
        var t_0: u32 = 0;
        var status: Status = Status.ok;
        var c32: u32 = 0;
        var pixfmt: u32 = 0;
        var src_ptr: [*]const u8 = emptyConstPtr(u8);
        var src_base: [*]const u8 = emptyConstPtr(u8);
        var src_start: [*]const u8 = emptyConstPtr(u8);
        var src_end: [*]const u8 = emptyConstPtr(u8);
        src_base = src.data.ptr;
        src_start = src_base + src.meta.ri;
        src_ptr = src_start;
        src_end = src_base + src.meta.wi;
        var resume_point: u32 = self.state.p_do_decode_image_config;
        sw: switch (resume_point) {
            0 => {
                if (@as(u32, self.state.call_sequence) != 0) {
                    status = Status.error_bad_call_sequence;
                    continue :sw 1001;
                }
                resume_point = 1;
                continue :sw 1;
            },
            1 => {
                if (ptrDiffU8(src_end, src_ptr) >= 3) continue :sw 1002 else continue :sw 1004;
            },
            2 => {
                while (true) {
                    if (src_ptr == src_end) {
                        status = Status.suspension_short_read;
                        continue :sw 1005;
                    }
                    const scratch: *u64 = &self.buffers.s_do_decode_image_config.scratch;
                    var num_bits_0: u32 = @as(u32, @truncate(scratch.* & 255));
                    scratch.* >>= 8;
                    scratch.* <<= 8;
                    scratch.* |= (@as(u64, src_ptr[0])) << @intCast(56 -% num_bits_0);
                    src_ptr += 1;
                    if (num_bits_0 == 16) {
                        t_0 = @as(u32, @truncate(scratch.* >> 40));
                        break;
                    }
                    num_bits_0 +%= 8;
                    scratch.* |= @as(u64, num_bits_0);
                }
                continue :sw 1003;
            },
            1001 => {
                src.meta.ri = byteDistance(src_ptr, src.data.ptr);
                return status;
            },
            1002 => {
                {
                    t_0 = peekU24BE(src_ptr);
                    src_ptr += 3;
                }
                continue :sw 1003;
            },
            1003 => {
                c32 = t_0;
                if ((c32 >> 9) != 32619) {
                    status = error_bad_header;
                    continue :sw 1001;
                }
                self.state.color = (c32 >> 7) & 3;
                if (self.state.color == 1) {
                    status = error_bad_header;
                    continue :sw 1001;
                }
                self.state.quality = (c32 >> 5) & 3;
                if ((c32 & 31) == 31) {
                    status = error_bad_header;
                    continue :sw 1001;
                } else if ((c32 & 16) == 0) {
                    self.state.width = 16;
                    self.state.height = (c32 & 15) +% 1;
                } else {
                    self.state.width = (c32 & 15) +% 1;
                    self.state.height = 16;
                }
                if (dst != null) {
                    pixfmt = 536870920;
                    if (self.state.color == 2) {
                        pixfmt = 2415954056;
                    } else if (self.state.color > 2) {
                        pixfmt = 2164295816;
                    }
                    dst.?.set(pixfmt, 0, self.state.width, self.state.height, 3, self.state.color < 3);
                }
                self.state.call_sequence = 32;
                self.state.p_do_decode_image_config = 0;
                continue :sw 1001;
            },
            1004 => {
                self.buffers.s_do_decode_image_config.scratch = 0;
                resume_point = 2;
                continue :sw 2;
            },
            1005 => {
                self.state.p_do_decode_image_config = if (status.isSuspension()) resume_point else 0;
                continue :sw 1001;
            },
            else => unreachable,
        }
    }

    pub fn decodeFrameConfig(self: *Decoder, dst: ?*FrameConfig, src: *IoBuffer) Status {
        var t_0: Status = .{};
        if (self.state.magic != MAGIC_OK) {
            return if (self.state.magic == MAGIC_DISABLED) Status.error_disabled_by_previous_error else Status.error_initialize_not_called;
        }
        if ((self.state.active_coroutine != 0) and (self.state.active_coroutine != 2)) {
            self.state.magic = MAGIC_DISABLED;
            return Status.error_interleaved_coroutine_calls;
        }
        self.state.active_coroutine = 0;
        var status: Status = Status.ok;
        var v_status: Status = Status.ok;
        var resume_point: u32 = self.state.p_decode_frame_config;
        sw: switch (resume_point) {
            0, 1 => continue :sw 1002,
            1002 => {
                {
                    t_0 = self.doDecodeFrameConfig(dst, src);
                    v_status = t_0;
                }
                if ((statusReprEql(v_status.repr, Status.suspension_short_read.repr)) and src.meta.closed) {
                    status = error_truncated_input;
                    continue :sw 1003;
                }
                status = v_status;
                if (status.isOk()) {
                    continue :sw 1004;
                } else if (!status.isSuspension()) {
                    continue :sw 1003;
                }
                resume_point = 1;
                self.state.p_decode_frame_config = if (status.isSuspension()) resume_point else 0;
                self.state.active_coroutine = if (status.isSuspension()) 2 else 0;
                continue :sw 1003;
            },
            1003 => {
                if (status.isError()) {
                    self.state.magic = MAGIC_DISABLED;
                }
                return status;
            },
            1004 => {
                self.state.p_decode_frame_config = 0;
                continue :sw 1003;
            },
            else => unreachable,
        }
    }

    fn doDecodeFrameConfig(self: *Decoder, dst: ?*FrameConfig, src: *IoBuffer) Status {
        var status: Status = Status.ok;
        var opaque_within_bounds: bool = false;
        var background_color: u32 = 0;
        var src_ptr: [*]const u8 = emptyConstPtr(u8);
        var src_base: [*]const u8 = emptyConstPtr(u8);
        var src_start: [*]const u8 = emptyConstPtr(u8);
        var src_end: [*]const u8 = emptyConstPtr(u8);
        src_base = src.data.ptr;
        src_start = src_base + src.meta.ri;
        src_ptr = src_start;
        src_end = src_base + src.meta.wi;
        var resume_point: u32 = self.state.p_do_decode_frame_config;
        sw: switch (resume_point) {
            0 => {
                if (@as(u32, self.state.call_sequence) == 32) continue :sw 1002 else continue :sw 1003;
            },
            1 => {
                status = self.doDecodeImageConfig(null, src);
                src_ptr = src.data.ptr + src.meta.ri;
                if (!status.isOk()) {
                    continue :sw 1007;
                }
                continue :sw 1002;
            },
            1002 => {
                if (dst != null) {
                    opaque_within_bounds = false;
                    background_color = 0;
                    if (self.state.color < 3) {
                        opaque_within_bounds = true;
                        background_color = 4278190080;
                    }
                    dst.?.set(makeRectIeU32(0, 0, self.state.width, self.state.height), 0, 0, 3, 0, opaque_within_bounds, false, background_color);
                }
                self.state.call_sequence = 64;
                continue :sw 1009;
            },
            1003 => {
                if (@as(u32, self.state.call_sequence) < 32) continue :sw 1004 else continue :sw 1006;
            },
            1004 => {
                src.meta.ri = byteDistance(src_ptr, src.data.ptr);
                resume_point = 1;
                continue :sw 1;
            },
            1006 => {
                if (@as(u32, self.state.call_sequence) == 40) {
                    if (3 != (src.meta.pos +| (byteDistance(src_ptr, src_base)))) {
                        status = Status.error_bad_restart;
                        continue :sw 1008;
                    }
                } else if (@as(u32, self.state.call_sequence) == 64) {
                    self.state.call_sequence = 96;
                    status = Status.note_end_of_data;
                    continue :sw 1009;
                } else {
                    status = Status.note_end_of_data;
                    continue :sw 1009;
                }
                continue :sw 1002;
            },
            1007 => {
                self.state.p_do_decode_frame_config = if (status.isSuspension()) resume_point else 0;
                continue :sw 1008;
            },
            1008 => {
                src.meta.ri = byteDistance(src_ptr, src.data.ptr);
                return status;
            },
            1009 => {
                self.state.p_do_decode_frame_config = 0;
                continue :sw 1008;
            },
            else => unreachable,
        }
    }

    pub fn decodeFrame(self: *Decoder, dst: *PixelBuffer, src: *IoBuffer, blend: PixelBlend, workbuf: []u8, opts: ?*const DecodeFrameOptions) Status {
        var t_0: Status = .{};
        if (self.state.magic != MAGIC_OK) {
            return if (self.state.magic == MAGIC_DISABLED) Status.error_disabled_by_previous_error else Status.error_initialize_not_called;
        }
        if ((self.state.active_coroutine != 0) and (self.state.active_coroutine != 3)) {
            self.state.magic = MAGIC_DISABLED;
            return Status.error_interleaved_coroutine_calls;
        }
        self.state.active_coroutine = 0;
        var status: Status = Status.ok;
        var v_status: Status = Status.ok;
        var resume_point: u32 = self.state.p_decode_frame;
        sw: switch (resume_point) {
            0, 1 => continue :sw 1002,
            1002 => {
                {
                    t_0 = self.doDecodeFrame(dst, src, blend, workbuf, opts);
                    v_status = t_0;
                }
                if ((statusReprEql(v_status.repr, Status.suspension_short_read.repr)) and src.meta.closed) {
                    status = error_truncated_input;
                    continue :sw 1003;
                }
                status = v_status;
                if (status.isOk()) {
                    continue :sw 1004;
                } else if (!status.isSuspension()) {
                    continue :sw 1003;
                }
                resume_point = 1;
                self.state.p_decode_frame = if (status.isSuspension()) resume_point else 0;
                self.state.active_coroutine = if (status.isSuspension()) 3 else 0;
                continue :sw 1003;
            },
            1003 => {
                if (status.isError()) {
                    self.state.magic = MAGIC_DISABLED;
                }
                return status;
            },
            1004 => {
                self.state.p_decode_frame = 0;
                continue :sw 1003;
            },
            else => unreachable,
        }
    }

    fn doDecodeFrame(self: *Decoder, dst: *PixelBuffer, src: *IoBuffer, blend: PixelBlend, workbuf: []u8, opts: ?*const DecodeFrameOptions) Status {
        _ = workbuf;
        _ = opts;
        var status: Status = Status.ok;
        var pixfmt: u32 = 0;
        var v_status: Status = Status.ok;
        var num_read: u32 = 0;
        var payload_size: u32 = 0;
        var v_which: u32 = 0;
        var src_ptr: [*]const u8 = emptyConstPtr(u8);
        var src_base: [*]const u8 = emptyConstPtr(u8);
        var src_start: [*]const u8 = emptyConstPtr(u8);
        var src_end: [*]const u8 = emptyConstPtr(u8);
        src_base = src.data.ptr;
        src_start = src_base + src.meta.ri;
        src_ptr = src_start;
        src_end = src_base + src.meta.wi;
        var resume_point: u32 = self.state.p_do_decode_frame;
        if (resume_point != 0) {
            num_read = self.buffers.s_do_decode_frame.num_read;
        }
        sw: switch (resume_point) {
            0 => {
                if (@as(u32, self.state.call_sequence) == 64) continue :sw 1002 else continue :sw 1003;
            },
            1 => {
                status = self.doDecodeFrameConfig(null, src);
                src_ptr = src.data.ptr + src.meta.ri;
                if (!status.isOk()) {
                    continue :sw 1007;
                }
                continue :sw 1002;
            },
            2 => continue :sw 1011,
            1002 => {
                pixfmt = 536870920;
                if (self.state.color == 2) {
                    pixfmt = 2415954056;
                } else if (self.state.color > 2) {
                    pixfmt = 2164295816;
                }
                v_status = self.state.swizzler.prepare(dst.pixelFormat(), dst.palette(), makePixelFormat(pixfmt), &.{}, blend);
                if (!v_status.isOk()) {
                    status = v_status;
                    if (status.isError()) {
                        continue :sw 1009;
                    } else if (status.isSuspension()) {
                        status = Status.error_cannot_return_a_suspension;
                        continue :sw 1009;
                    }
                    continue :sw 1008;
                }
                continue :sw 1011;
            },
            1003 => {
                if (@as(u32, self.state.call_sequence) < 64) continue :sw 1004 else continue :sw 1006;
            },
            1004 => {
                src.meta.ri = byteDistance(src_ptr, src.data.ptr);
                resume_point = 1;
                continue :sw 1;
            },
            1006 => {
                {
                    status = Status.note_end_of_data;
                    continue :sw 1008;
                }
                continue :sw 1002;
            },
            1007 => {
                self.state.p_do_decode_frame = if (status.isSuspension()) resume_point else 0;
                self.buffers.s_do_decode_frame.num_read = num_read;
                continue :sw 1009;
            },
            1008 => {
                self.state.p_do_decode_frame = 0;
                continue :sw 1009;
            },
            1009 => {
                src.meta.ri = byteDistance(src_ptr, src.data.ptr);
                return status;
            },
            1010 => {
                self.state.bit_offset = 0;
                if (self.state.quality == 0) {
                    self.decodeBlockQ0(0, 0, 0);
                    self.decodeBlockQ0(0, 0, 32);
                    self.decodeBlockQ0(0, 8, 0);
                    self.decodeBlockQ0(0, 8, 32);
                    if (self.state.color != 0) {
                        self.decodeBlockQ0(1, 0, 1);
                        self.decodeBlockQ0(1, 0, 2);
                    }
                } else if (self.state.quality < 3) {
                    self.decodeBlockQ1(0, 0, 0);
                    self.decodeBlockQ1(0, 0, 32);
                    self.decodeBlockQ1(0, 8, 0);
                    self.decodeBlockQ1(0, 8, 32);
                    if (self.state.color != 0) {
                        self.decodeBlockQ1(1, 0, 1);
                        self.decodeBlockQ1(1, 0, 2);
                    }
                } else {
                    self.decodeBlockQ3(0, 0, 0);
                    self.decodeBlockQ3(0, 0, 32);
                    self.decodeBlockQ3(0, 8, 0);
                    self.decodeBlockQ3(0, 8, 32);
                    if (self.state.color != 0) {
                        self.decodeBlockQ3(1, 0, 1);
                        self.decodeBlockQ3(1, 0, 2);
                    }
                }
                if (self.state.color < 3) {
                    self.setBlock0xff(1, 0, 3);
                } else {
                    self.decodeBlockQ3(1, 0, 3);
                }
                self.smoothSeams16x16();
                if (self.state.color != 0) {
                    self.scaleAndBiasChromaDown();
                    self.upsampleChromaAndAlpha();
                    self.convertYccaToBgra();
                }
                v_which = 0;
                if (self.state.width < 16) {
                    v_which = 1;
                    self.scaleHorizontal();
                } else if (self.state.height < 16) {
                    v_which = 1;
                    self.scaleVertical();
                }
                if (self.state.color == 0) {
                    self.convertYxxxToY(v_which);
                }
                v_status = self.fromPixelsToDst(dst, v_which);
                if (!v_status.isOk()) {
                    status = v_status;
                    if (status.isError()) {
                        continue :sw 1009;
                    } else if (status.isSuspension()) {
                        status = Status.error_cannot_return_a_suspension;
                        continue :sw 1009;
                    }
                    continue :sw 1008;
                }
                self.state.call_sequence = 96;
                continue :sw 1008;
            },
            1011 => {
                payload_size = @as(u32, PAYLOAD_SIZES[@intCast(self.state.color)][@intCast(self.state.quality)]);
                if (num_read >= payload_size) {
                    continue :sw 1010;
                }
                num_read +%= privIoReaderLimitedCopyU32ToSlice(&src_ptr, src_end, payload_size -% num_read, self.buffers.bits[@as(usize, @intCast(num_read))..256]);
                if (num_read < payload_size) continue :sw 1012 else continue :sw 1011;
            },
            1012 => {
                status = Status.suspension_short_read;
                resume_point = 2;
                continue :sw 1007;
            },
            else => unreachable,
        }
    }

    fn decodeZigzagCoeffs(self: *Decoder) void {
        var dcm: u16 = 0;
        var dcn: u16 = 0;
        var acm: u16 = 0;
        var acn: u16 = 0;
        var z: u32 = 0;
        var num_coeffs: u32 = 0;
        var bo: u32 = 0;
        var nibble: u8 = 0;
        var i: u32 = 0;
        dcm = 136;
        dcn = 1024;
        acm = 64;
        acn = 512;
        z = 0;
        if (self.state.quality != 0) {
            dcm = 68;
            dcn = 512;
            acm = 32;
            acn = 256;
            z = 1;
        }
        num_coeffs = NUM_COEFFS[@intCast(self.state.quality)];
        bo = @as(u32, self.state.bit_offset);
        nibble = @as(u8, @truncate(@as(u32, @as(u8, @bitCast(@as(i8, @truncate(@as(i32, self.buffers.bits[@as(usize, @intCast((bo >> 3) & 255))]) >> @intCast(bo & 4)))))) & 15));
        self.state.coeffs[0] = @as(u16, @bitCast(@as(i16, @truncate(@as(i32, @as(u16, @bitCast(@as(i16, @truncate(@as(i32, @as(u16, nibble)) * @as(i32, dcm)))))) - @as(i32, dcn)))));
        bo +%= 4;
        i = 1;
        while (i < num_coeffs) {
            nibble = @as(u8, @truncate(@as(u32, @as(u8, @bitCast(@as(i8, @truncate(@as(i32, self.buffers.bits[@as(usize, @intCast((bo >> 3) & 255))]) >> @intCast(bo & 4)))))) & 15));
            self.state.coeffs[@as(usize, @intCast(ZIGZAG[@intCast(z)][@intCast(i)]))] = @as(u16, @bitCast(@as(i16, @truncate(@as(i32, @as(u16, @bitCast(@as(i16, @truncate(@as(i32, @as(u16, nibble)) * @as(i32, acm)))))) - @as(i32, acn)))));
            bo +%= 4;
            i +%= 1;
        }
        self.state.bit_offset = @as(u16, @truncate(bo));
        return;
    }

    fn decodeBlockQ0(self: *Decoder, which: u32, y_offset: u32, x_offset: u32) void {
        var y: u32 = 0;
        var v_x: u32 = 0;
        var v: u32 = 0;
        var u: u32 = 0;
        var alphas_sum_32: u64 = 0;
        var half_alpha_v_16: u64 = 0;
        var half_alpha_u_16: u64 = 0;
        var alphas_16: u64 = 0;
        var c_32: u64 = 0;
        var c_16: u64 = 0;
        var result_0: u64 = 0;
        self.decodeZigzagCoeffs();
        y = 0;
        while (y < 8) {
            v_x = 0;
            while (v_x < 8) {
                alphas_sum_32 = 0;
                v = 0;
                while (v < 5) {
                    half_alpha_v_16 = 23170;
                    if (v != 0) {
                        half_alpha_v_16 = 32768;
                    }
                    u = 0;
                    while (u < 5) {
                        half_alpha_u_16 = 23170;
                        if (u != 0) {
                            half_alpha_u_16 = 32768;
                        }
                        alphas_16 = @as(u64, @bitCast((@as(i64, @bitCast((half_alpha_v_16 *% half_alpha_u_16) +% 32768))) >> 16));
                        c_32 = (@as(u64, @bitCast(@as(i64, @as(i32, @bitCast(COSINES[@as(usize, @intCast((((2 *% v_x) +% 1) *% u) & 31))])))))) *% (@as(u64, @bitCast(@as(i64, @as(i32, @bitCast(COSINES[@as(usize, @intCast((((2 *% y) +% 1) *% v) & 31))]))))));
                        c_16 = @as(u64, @bitCast((@as(i64, @bitCast(c_32 +% 32768))) >> 16));
                        alphas_sum_32 +%= (alphas_16 *% c_16) *% (@as(u64, @bitCast(@as(i64, @as(i16, @bitCast(self.state.coeffs[@as(usize, @intCast((5 *% v) +% u))]))))));
                        u +%= 1;
                    }
                    v +%= 1;
                }
                result_0 = @as(u64, @bitCast((@as(i64, @bitCast(alphas_sum_32 +% 2147483648))) >> 32));
                self.buffers.buffers[@intCast(which)][@as(usize, @intCast(y_offset +% y))][@as(usize, @intCast(x_offset +% (4 *% v_x)))] = BIAS_AND_CLAMP[@as(usize, @intCast(result_0 & 1023))];
                v_x +%= 1;
            }
            y +%= 1;
        }
        return;
    }

    fn decodeBlockQ1(self: *Decoder, which: u32, y_offset: u32, x_offset: u32) void {
        var i: u32 = 0;
        i = 0;
        while (i < 4) {
            self.decodeZigzagCoeffs();
            self.decodeTileQ1(which, y_offset +% ((i & 2) << 1), x_offset +% ((i & 1) << 4));
            i +%= 1;
        }
        self.smoothSeams8x8(which, y_offset, x_offset);
        return;
    }

    fn decodeTileQ1(self: *Decoder, which: u32, y_offset: u32, x_offset: u32) void {
        var y: u32 = 0;
        var v_x: u32 = 0;
        var v: u32 = 0;
        var u: u32 = 0;
        var alphas_sum_32: u64 = 0;
        var half_alpha_v_16: u64 = 0;
        var half_alpha_u_16: u64 = 0;
        var alphas_16: u64 = 0;
        var c_32: u64 = 0;
        var c_16: u64 = 0;
        var result_0: u64 = 0;
        y = 0;
        while (y < 4) {
            v_x = 0;
            while (v_x < 4) {
                alphas_sum_32 = 0;
                v = 0;
                while (v < 4) {
                    half_alpha_v_16 = 32768;
                    if (v != 0) {
                        half_alpha_v_16 = 46341;
                    }
                    u = 0;
                    while (u < 4) {
                        half_alpha_u_16 = 32768;
                        if (u != 0) {
                            half_alpha_u_16 = 46341;
                        }
                        alphas_16 = @as(u64, @bitCast((@as(i64, @bitCast((half_alpha_v_16 *% half_alpha_u_16) +% 32768))) >> 16));
                        c_32 = (@as(u64, @bitCast(@as(i64, @as(i32, @bitCast(COSINES[@as(usize, @intCast((((4 *% v_x) +% 2) *% u) & 31))])))))) *% (@as(u64, @bitCast(@as(i64, @as(i32, @bitCast(COSINES[@as(usize, @intCast((((4 *% y) +% 2) *% v) & 31))]))))));
                        c_16 = @as(u64, @bitCast((@as(i64, @bitCast(c_32 +% 32768))) >> 16));
                        alphas_sum_32 +%= (alphas_16 *% c_16) *% (@as(u64, @bitCast(@as(i64, @as(i16, @bitCast(self.state.coeffs[@as(usize, @intCast((4 *% v) +% u))]))))));
                        u +%= 1;
                    }
                    v +%= 1;
                }
                result_0 = @as(u64, @bitCast((@as(i64, @bitCast(alphas_sum_32 +% 2147483648))) >> 32));
                self.buffers.buffers[@intCast(which)][@as(usize, @intCast(y_offset +% y))][@as(usize, @intCast(x_offset +% (4 *% v_x)))] = BIAS_AND_CLAMP[@as(usize, @intCast(result_0 & 1023))];
                v_x +%= 1;
            }
            y +%= 1;
        }
        return;
    }

    fn decodeBlockQ3(self: *Decoder, which: u32, y_offset: u32, x_offset: u32) void {
        var bo: u32 = 0;
        var y: u32 = 0;
        var v_x: u32 = 0;
        var dct0: u32 = 0;
        var dct1: u32 = 0;
        var dct2: u32 = 0;
        var v00: u8 = 0;
        var v01: u8 = 0;
        var v10: u8 = 0;
        var v11: u8 = 0;
        var v0: u32 = 0;
        var v1: u32 = 0;
        var v8: u32 = 0;
        var v9: u32 = 0;
        bo = @as(u32, self.state.bit_offset);
        y = 0;
        while (y < 7) {
            v_x = 0;
            while (v_x < 7) {
                dct0 = ((@as(u32, @as(u8, @truncate(@as(u32, @as(u8, @bitCast(@as(i8, @truncate(@as(i32, self.buffers.bits[@as(usize, @intCast((bo >> 3) & 255))]) >> @intCast(bo & 4)))))) & 15)))) *% 34) -% 256;
                bo +%= 4;
                dct1 = ((@as(u32, @as(u8, @truncate(@as(u32, @as(u8, @bitCast(@as(i8, @truncate(@as(i32, self.buffers.bits[@as(usize, @intCast((bo >> 3) & 255))]) >> @intCast(bo & 4)))))) & 15)))) *% 16) -% 128;
                bo +%= 4;
                dct2 = ((@as(u32, @as(u8, @truncate(@as(u32, @as(u8, @bitCast(@as(i8, @truncate(@as(i32, self.buffers.bits[@as(usize, @intCast((bo >> 3) & 255))]) >> @intCast(bo & 4)))))) & 15)))) *% 16) -% 128;
                bo +%= 4;
                v00 = BIAS_AND_CLAMP[@as(usize, @intCast(((((dct0 +% dct1) +% dct2) +% 1) >> 1) & 1023))];
                v01 = BIAS_AND_CLAMP[@as(usize, @intCast(((((dct0 -% dct1) +% dct2) +% 1) >> 1) & 1023))];
                v10 = BIAS_AND_CLAMP[@as(usize, @intCast(((((dct0 +% dct1) -% dct2) +% 1) >> 1) & 1023))];
                v11 = BIAS_AND_CLAMP[@as(usize, @intCast(((((dct0 -% dct1) -% dct2) +% 1) >> 1) & 1023))];
                self.buffers.buffers[@intCast(which)][@as(usize, @intCast(y_offset +% y))][@as(usize, @intCast(x_offset +% (4 *% v_x)))] = v00;
                self.buffers.buffers[@intCast(which)][@as(usize, @intCast(y_offset +% y))][@as(usize, @intCast((x_offset +% (4 *% v_x)) +% 4))] = v01;
                self.buffers.buffers[@intCast(which)][@as(usize, @intCast((y_offset +% y) +% 1))][@as(usize, @intCast(x_offset +% (4 *% v_x)))] = v10;
                self.buffers.buffers[@intCast(which)][@as(usize, @intCast((y_offset +% y) +% 1))][@as(usize, @intCast((x_offset +% (4 *% v_x)) +% 4))] = v11;
                v_x +%= 2;
            }
            y +%= 2;
        }
        self.state.bit_offset = @as(u16, @truncate(bo));
        y = 1;
        while (y < 7) {
            v_x = 1;
            while (v_x < 7) {
                v0 = @as(u32, self.buffers.buffers[@intCast(which)][@as(usize, @intCast(y_offset +% y))][@as(usize, @intCast(x_offset +% (4 *% v_x)))]);
                v1 = @as(u32, self.buffers.buffers[@intCast(which)][@as(usize, @intCast(y_offset +% y))][@as(usize, @intCast((x_offset +% (4 *% v_x)) +% 4))]);
                v9 = @as(u32, self.buffers.buffers[@intCast(which)][@as(usize, @intCast((y_offset +% y) +% 1))][@as(usize, @intCast((x_offset +% (4 *% v_x)) +% 4))]);
                v8 = @as(u32, self.buffers.buffers[@intCast(which)][@as(usize, @intCast((y_offset +% y) +% 1))][@as(usize, @intCast(x_offset +% (4 *% v_x)))]);
                self.buffers.buffers[@intCast(which)][@as(usize, @intCast(y_offset +% y))][@as(usize, @intCast(x_offset +% (4 *% v_x)))] = @as(u8, @truncate((((((9 *% v0) +% (3 *% v1)) +% v9) +% (3 *% v8)) +% 8) / 16));
                self.buffers.buffers[@intCast(which)][@as(usize, @intCast(y_offset +% y))][@as(usize, @intCast((x_offset +% (4 *% v_x)) +% 4))] = @as(u8, @truncate((((((9 *% v1) +% (3 *% v9)) +% v8) +% (3 *% v0)) +% 8) / 16));
                self.buffers.buffers[@intCast(which)][@as(usize, @intCast((y_offset +% y) +% 1))][@as(usize, @intCast((x_offset +% (4 *% v_x)) +% 4))] = @as(u8, @truncate((((((9 *% v9) +% (3 *% v8)) +% v0) +% (3 *% v1)) +% 8) / 16));
                self.buffers.buffers[@intCast(which)][@as(usize, @intCast((y_offset +% y) +% 1))][@as(usize, @intCast(x_offset +% (4 *% v_x)))] = @as(u8, @truncate((((((9 *% v8) +% (3 *% v0)) +% v1) +% (3 *% v9)) +% 8) / 16));
                v_x +%= 2;
            }
            v0 = @as(u32, self.buffers.buffers[@intCast(which)][@intCast(y_offset)][@as(usize, @intCast(x_offset +% (4 *% y)))]);
            v1 = @as(u32, self.buffers.buffers[@intCast(which)][@intCast(y_offset)][@as(usize, @intCast((x_offset +% (4 *% y)) +% 4))]);
            self.buffers.buffers[@intCast(which)][@intCast(y_offset)][@as(usize, @intCast(x_offset +% (4 *% y)))] = @as(u8, @truncate((((3 *% v0) +% v1) +% 2) / 4));
            self.buffers.buffers[@intCast(which)][@intCast(y_offset)][@as(usize, @intCast((x_offset +% (4 *% y)) +% 4))] = @as(u8, @truncate((((3 *% v1) +% v0) +% 2) / 4));
            v0 = @as(u32, self.buffers.buffers[@intCast(which)][@as(usize, @intCast(y_offset +% 7))][@as(usize, @intCast(x_offset +% (4 *% y)))]);
            v1 = @as(u32, self.buffers.buffers[@intCast(which)][@as(usize, @intCast(y_offset +% 7))][@as(usize, @intCast((x_offset +% (4 *% y)) +% 4))]);
            self.buffers.buffers[@intCast(which)][@as(usize, @intCast(y_offset +% 7))][@as(usize, @intCast(x_offset +% (4 *% y)))] = @as(u8, @truncate((((3 *% v0) +% v1) +% 2) / 4));
            self.buffers.buffers[@intCast(which)][@as(usize, @intCast(y_offset +% 7))][@as(usize, @intCast((x_offset +% (4 *% y)) +% 4))] = @as(u8, @truncate((((3 *% v1) +% v0) +% 2) / 4));
            v0 = @as(u32, self.buffers.buffers[@intCast(which)][@as(usize, @intCast(y_offset +% y))][@intCast(x_offset)]);
            v1 = @as(u32, self.buffers.buffers[@intCast(which)][@as(usize, @intCast((y_offset +% y) +% 1))][@intCast(x_offset)]);
            self.buffers.buffers[@intCast(which)][@as(usize, @intCast(y_offset +% y))][@intCast(x_offset)] = @as(u8, @truncate((((3 *% v0) +% v1) +% 2) / 4));
            self.buffers.buffers[@intCast(which)][@as(usize, @intCast((y_offset +% y) +% 1))][@intCast(x_offset)] = @as(u8, @truncate((((3 *% v1) +% v0) +% 2) / 4));
            v0 = @as(u32, self.buffers.buffers[@intCast(which)][@as(usize, @intCast(y_offset +% y))][@as(usize, @intCast(x_offset +% 28))]);
            v1 = @as(u32, self.buffers.buffers[@intCast(which)][@as(usize, @intCast((y_offset +% y) +% 1))][@as(usize, @intCast(x_offset +% 28))]);
            self.buffers.buffers[@intCast(which)][@as(usize, @intCast(y_offset +% y))][@as(usize, @intCast(x_offset +% 28))] = @as(u8, @truncate((((3 *% v0) +% v1) +% 2) / 4));
            self.buffers.buffers[@intCast(which)][@as(usize, @intCast((y_offset +% y) +% 1))][@as(usize, @intCast(x_offset +% 28))] = @as(u8, @truncate((((3 *% v1) +% v0) +% 2) / 4));
            y +%= 2;
        }
        return;
    }

    fn setBlock0xff(self: *Decoder, which: u32, y_offset: u32, x_offset: u32) void {
        var y: u32 = 0;
        var v_x: u32 = 0;
        y = 0;
        while (y < 7) {
            v_x = 0;
            while (v_x < 7) {
                self.buffers.buffers[@intCast(which)][@as(usize, @intCast(y_offset +% y))][@as(usize, @intCast(x_offset +% (4 *% v_x)))] = 255;
                v_x +%= 1;
            }
            y +%= 1;
        }
        return;
    }

    fn smoothSeams16x16(self: *Decoder) void {
        var i: u32 = 0;
        var p0: u8 = 0;
        var p1: u8 = 0;
        var v_y0: u32 = 0;
        var v_y1: u32 = 0;
        var v_x0: u32 = 0;
        var v_x1: u32 = 0;
        var v0: u32 = 0;
        var v1: u32 = 0;
        var w0: u32 = 0;
        var w1: u32 = 0;
        var v77: u32 = 0;
        var v78: u32 = 0;
        var v88: u32 = 0;
        var v87: u32 = 0;
        var w77: u32 = 0;
        var w78: u32 = 0;
        var w88: u32 = 0;
        var w87: u32 = 0;
        i = 0;
        while (i <= 54) {
            p0 = SMOOTHING_PAIRS_16X16[@intCast(i)];
            p1 = SMOOTHING_PAIRS_16X16[@as(usize, @intCast(i +% 1))];
            v_y0 = @as(u32, @as(u8, @bitCast(@as(i8, @truncate(@as(i32, p0) >> 4)))));
            v_y1 = @as(u32, @as(u8, @bitCast(@as(i8, @truncate(@as(i32, p1) >> 4)))));
            v_x0 = (@as(u32, @as(u8, @truncate(@as(u32, p0) & 15)))) << 2;
            v_x1 = (@as(u32, @as(u8, @truncate(@as(u32, p1) & 15)))) << 2;
            v0 = @as(u32, self.buffers.buffers[0][@intCast(v_y0)][@intCast(v_x0)]);
            v1 = @as(u32, self.buffers.buffers[0][@intCast(v_y1)][@intCast(v_x1)]);
            w0 = (((3 *% v0) +% v1) +% 2) / 4;
            w1 = (((3 *% v1) +% v0) +% 2) / 4;
            self.buffers.buffers[0][@intCast(v_y0)][@intCast(v_x0)] = @as(u8, @truncate(w0));
            self.buffers.buffers[0][@intCast(v_y1)][@intCast(v_x1)] = @as(u8, @truncate(w1));
            i +%= 2;
        }
        v77 = @as(u32, self.buffers.buffers[0][7][28]);
        v78 = @as(u32, self.buffers.buffers[0][7][32]);
        v88 = @as(u32, self.buffers.buffers[0][8][32]);
        v87 = @as(u32, self.buffers.buffers[0][8][28]);
        w77 = (((((9 *% v77) +% (3 *% v78)) +% v88) +% (3 *% v87)) +% 8) / 16;
        w78 = (((((9 *% v78) +% (3 *% v88)) +% v87) +% (3 *% v77)) +% 8) / 16;
        w88 = (((((9 *% v88) +% (3 *% v87)) +% v77) +% (3 *% v78)) +% 8) / 16;
        w87 = (((((9 *% v87) +% (3 *% v77)) +% v78) +% (3 *% v88)) +% 8) / 16;
        self.buffers.buffers[0][7][28] = @as(u8, @truncate(w77));
        self.buffers.buffers[0][7][32] = @as(u8, @truncate(w78));
        self.buffers.buffers[0][8][32] = @as(u8, @truncate(w88));
        self.buffers.buffers[0][8][28] = @as(u8, @truncate(w87));
        return;
    }

    fn smoothSeams8x8(self: *Decoder, which: u32, y_offset: u32, x_offset: u32) void {
        var i: u32 = 0;
        var p0: u8 = 0;
        var p1: u8 = 0;
        var v_y0: u32 = 0;
        var v_y1: u32 = 0;
        var v_x0: u32 = 0;
        var v_x1: u32 = 0;
        var v0: u32 = 0;
        var v1: u32 = 0;
        var w0: u32 = 0;
        var w1: u32 = 0;
        var v33: u32 = 0;
        var v34: u32 = 0;
        var v44: u32 = 0;
        var v43: u32 = 0;
        var w33: u32 = 0;
        var w34: u32 = 0;
        var w44: u32 = 0;
        var w43: u32 = 0;
        i = 0;
        while (i <= 22) {
            p0 = SMOOTHING_PAIRS_8X8[@intCast(i)];
            p1 = SMOOTHING_PAIRS_8X8[@as(usize, @intCast(i +% 1))];
            v_y0 = y_offset +% (@as(u32, @as(u8, @bitCast(@as(i8, @truncate(@as(i32, p0) >> 3))))));
            v_y1 = y_offset +% (@as(u32, @as(u8, @bitCast(@as(i8, @truncate(@as(i32, p1) >> 3))))));
            v_x0 = x_offset +% ((@as(u32, @as(u8, @truncate(@as(u32, p0) & 7)))) << 2);
            v_x1 = x_offset +% ((@as(u32, @as(u8, @truncate(@as(u32, p1) & 7)))) << 2);
            v0 = @as(u32, self.buffers.buffers[@intCast(which)][@intCast(v_y0)][@intCast(v_x0)]);
            v1 = @as(u32, self.buffers.buffers[@intCast(which)][@intCast(v_y1)][@intCast(v_x1)]);
            w0 = (((3 *% v0) +% v1) +% 2) / 4;
            w1 = (((3 *% v1) +% v0) +% 2) / 4;
            self.buffers.buffers[@intCast(which)][@intCast(v_y0)][@intCast(v_x0)] = @as(u8, @truncate(w0));
            self.buffers.buffers[@intCast(which)][@intCast(v_y1)][@intCast(v_x1)] = @as(u8, @truncate(w1));
            i +%= 2;
        }
        v33 = @as(u32, self.buffers.buffers[@intCast(which)][@as(usize, @intCast(y_offset +% 3))][@as(usize, @intCast(x_offset +% 12))]);
        v34 = @as(u32, self.buffers.buffers[@intCast(which)][@as(usize, @intCast(y_offset +% 3))][@as(usize, @intCast(x_offset +% 16))]);
        v44 = @as(u32, self.buffers.buffers[@intCast(which)][@as(usize, @intCast(y_offset +% 4))][@as(usize, @intCast(x_offset +% 16))]);
        v43 = @as(u32, self.buffers.buffers[@intCast(which)][@as(usize, @intCast(y_offset +% 4))][@as(usize, @intCast(x_offset +% 12))]);
        w33 = (((((9 *% v33) +% (3 *% v34)) +% v44) +% (3 *% v43)) +% 8) / 16;
        w34 = (((((9 *% v34) +% (3 *% v44)) +% v43) +% (3 *% v33)) +% 8) / 16;
        w44 = (((((9 *% v44) +% (3 *% v43)) +% v33) +% (3 *% v34)) +% 8) / 16;
        w43 = (((((9 *% v43) +% (3 *% v33)) +% v34) +% (3 *% v44)) +% 8) / 16;
        self.buffers.buffers[@intCast(which)][@as(usize, @intCast(y_offset +% 3))][@as(usize, @intCast(x_offset +% 12))] = @as(u8, @truncate(w33));
        self.buffers.buffers[@intCast(which)][@as(usize, @intCast(y_offset +% 3))][@as(usize, @intCast(x_offset +% 16))] = @as(u8, @truncate(w34));
        self.buffers.buffers[@intCast(which)][@as(usize, @intCast(y_offset +% 4))][@as(usize, @intCast(x_offset +% 16))] = @as(u8, @truncate(w44));
        self.buffers.buffers[@intCast(which)][@as(usize, @intCast(y_offset +% 4))][@as(usize, @intCast(x_offset +% 12))] = @as(u8, @truncate(w43));
        return;
    }

    fn scaleAndBiasChromaDown(self: *Decoder) void {
        var y: u32 = 0;
        var v_x: u32 = 0;
        y = 0;
        while (y < 8) {
            v_x = 0;
            while (v_x < 8) {
                self.buffers.buffers[1][@intCast(y)][@as(usize, @intCast((4 *% v_x) +% 1))] = @as(u8, @truncate(60 +% @as(u32, @as(u8, @bitCast(@as(i8, @truncate(@as(i32, self.buffers.buffers[1][@intCast(y)][@as(usize, @intCast((4 *% v_x) +% 1))]) >> 1)))))));
                self.buffers.buffers[1][@intCast(y)][@as(usize, @intCast((4 *% v_x) +% 2))] = @as(u8, @truncate(60 +% @as(u32, @as(u8, @bitCast(@as(i8, @truncate(@as(i32, self.buffers.buffers[1][@intCast(y)][@as(usize, @intCast((4 *% v_x) +% 2))]) >> 1)))))));
                v_x +%= 1;
            }
            y +%= 1;
        }
        return;
    }

    fn upsampleChromaAndAlpha(self: *Decoder) void {
        var y: u32 = 0;
        var dy: u32 = 0;
        var v_y0: u32 = 0;
        var v_y1: u32 = 0;
        var v_x: u32 = 0;
        var dx: u32 = 0;
        var v_x0: u32 = 0;
        var v_x1: u32 = 0;
        y = 0;
        while (y < 16) {
            dy = ((y & 1) *% 2) -% 1;
            v_y0 = y >> 1;
            v_y1 = @as(u32, CLAMP_7[@as(usize, @intCast((v_y0 +% dy) & 31))]);
            v_x = 0;
            while (v_x < 16) {
                dx = ((v_x & 1) *% 2) -% 1;
                v_x0 = v_x >> 1;
                v_x1 = @as(u32, CLAMP_7[@as(usize, @intCast((v_x0 +% dx) & 31))]);
                self.buffers.buffers[0][@intCast(y)][@as(usize, @intCast((4 *% v_x) +% 1))] = @as(u8, @truncate(((((((@as(u32, self.buffers.buffers[1][@intCast(v_y0)][@as(usize, @intCast((4 *% v_x0) +% 1))])) *% 9) +% ((@as(u32, self.buffers.buffers[1][@intCast(v_y0)][@as(usize, @intCast((4 *% v_x1) +% 1))])) *% 3)) +% ((@as(u32, self.buffers.buffers[1][@intCast(v_y1)][@as(usize, @intCast((4 *% v_x0) +% 1))])) *% 3)) +% (@as(u32, self.buffers.buffers[1][@intCast(v_y1)][@as(usize, @intCast((4 *% v_x1) +% 1))]))) +% 8) / 16));
                self.buffers.buffers[0][@intCast(y)][@as(usize, @intCast((4 *% v_x) +% 2))] = @as(u8, @truncate(((((((@as(u32, self.buffers.buffers[1][@intCast(v_y0)][@as(usize, @intCast((4 *% v_x0) +% 2))])) *% 9) +% ((@as(u32, self.buffers.buffers[1][@intCast(v_y0)][@as(usize, @intCast((4 *% v_x1) +% 2))])) *% 3)) +% ((@as(u32, self.buffers.buffers[1][@intCast(v_y1)][@as(usize, @intCast((4 *% v_x0) +% 2))])) *% 3)) +% (@as(u32, self.buffers.buffers[1][@intCast(v_y1)][@as(usize, @intCast((4 *% v_x1) +% 2))]))) +% 8) / 16));
                self.buffers.buffers[0][@intCast(y)][@as(usize, @intCast((4 *% v_x) +% 3))] = @as(u8, @truncate(((((((@as(u32, self.buffers.buffers[1][@intCast(v_y0)][@as(usize, @intCast((4 *% v_x0) +% 3))])) *% 9) +% ((@as(u32, self.buffers.buffers[1][@intCast(v_y0)][@as(usize, @intCast((4 *% v_x1) +% 3))])) *% 3)) +% ((@as(u32, self.buffers.buffers[1][@intCast(v_y1)][@as(usize, @intCast((4 *% v_x0) +% 3))])) *% 3)) +% (@as(u32, self.buffers.buffers[1][@intCast(v_y1)][@as(usize, @intCast((4 *% v_x1) +% 3))]))) +% 8) / 16));
                v_x +%= 1;
            }
            y +%= 1;
        }
        if (self.state.color < 3) {
            return;
        }
        y = 0;
        while (y < 16) {
            v_x = 0;
            while (v_x < 16) {
                self.buffers.buffers[0][@intCast(y)][@as(usize, @intCast((4 *% v_x) +% 3))] = CUBE_ROOT[@as(usize, @intCast(self.buffers.buffers[0][@intCast(y)][@as(usize, @intCast((4 *% v_x) +% 3))]))];
                v_x +%= 1;
            }
            y +%= 1;
        }
        return;
    }

    fn convertYxxxToY(self: *Decoder, which: u32) void {
        var y: u32 = 0;
        var v_x: u32 = 0;
        y = 0;
        while (y < 16) {
            v_x = 1;
            while (v_x < 16) {
                self.buffers.buffers[@intCast(which)][@intCast(y)][@intCast(v_x)] = self.buffers.buffers[@intCast(which)][@intCast(y)][@as(usize, @intCast(4 *% v_x))];
                v_x +%= 1;
            }
            y +%= 1;
        }
        return;
    }

    fn convertYccaToBgra(self: *Decoder) void {
        var y: u32 = 0;
        var v_x: u32 = 0;
        var yy1: u32 = 0;
        var cb1: u32 = 0;
        var cr1: u32 = 0;
        var v_r: u32 = 0;
        var v_g: u32 = 0;
        var v_b: u32 = 0;
        y = 0;
        while (y < 16) {
            v_x = 0;
            while (v_x < 16) {
                yy1 = (@as(u32, self.buffers.buffers[0][@intCast(y)][@as(usize, @intCast(4 *% v_x))])) *% 65793;
                cb1 = (@as(u32, self.buffers.buffers[0][@intCast(y)][@as(usize, @intCast((4 *% v_x) +% 1))])) -% 128;
                cr1 = (@as(u32, self.buffers.buffers[0][@intCast(y)][@as(usize, @intCast((4 *% v_x) +% 2))])) -% 128;
                v_r = yy1 +% (91881 *% cr1);
                if ((v_r & 4278190080) == 0) {
                    v_r >>= 16;
                } else {
                    v_r = 4294967295 ^ (@as(u32, @bitCast((@as(i32, @bitCast(v_r))) >> 31)));
                }
                v_g = yy1 -% ((22554 *% cb1) +% (46802 *% cr1));
                if ((v_g & 4278190080) == 0) {
                    v_g >>= 16;
                } else {
                    v_g = 4294967295 ^ (@as(u32, @bitCast((@as(i32, @bitCast(v_g))) >> 31)));
                }
                v_b = yy1 +% (116130 *% cb1);
                if ((v_b & 4278190080) == 0) {
                    v_b >>= 16;
                } else {
                    v_b = 4294967295 ^ (@as(u32, @bitCast((@as(i32, @bitCast(v_b))) >> 31)));
                }
                self.buffers.buffers[0][@intCast(y)][@as(usize, @intCast(4 *% v_x))] = @as(u8, @truncate(v_b));
                self.buffers.buffers[0][@intCast(y)][@as(usize, @intCast((4 *% v_x) +% 1))] = @as(u8, @truncate(v_g));
                self.buffers.buffers[0][@intCast(y)][@as(usize, @intCast((4 *% v_x) +% 2))] = @as(u8, @truncate(v_r));
                v_x +%= 1;
            }
            y +%= 1;
        }
        return;
    }

    fn scaleHorizontal(self: *Decoder) void {
        var y: u32 = 0;
        var dstx: u32 = 0;
        var srcx: u32 = 0;
        var acc0: u32 = 0;
        var acc1: u32 = 0;
        var acc2: u32 = 0;
        var acc3: u32 = 0;
        var s0: u32 = 0;
        var s1: u32 = 0;
        var s2: u32 = 0;
        var s3: u32 = 0;
        var remainder: u32 = 0;
        var partial: u32 = 0;
        y = 0;
        while (y < 16) {
            dstx = 0;
            srcx = 0;
            acc0 = 0;
            acc1 = 0;
            acc2 = 0;
            acc3 = 0;
            remainder = 16;
            while (srcx < 16) {
                s0 = @as(u32, self.buffers.buffers[0][@intCast(y)][@as(usize, @intCast(4 *% srcx))]);
                s1 = @as(u32, self.buffers.buffers[0][@intCast(y)][@as(usize, @intCast((4 *% srcx) +% 1))]);
                s2 = @as(u32, self.buffers.buffers[0][@intCast(y)][@as(usize, @intCast((4 *% srcx) +% 2))]);
                s3 = @as(u32, self.buffers.buffers[0][@intCast(y)][@as(usize, @intCast((4 *% srcx) +% 3))]);
                if (remainder > self.state.width) {
                    remainder -%= self.state.width;
                    acc0 +%= self.state.width *% s0;
                    acc1 +%= self.state.width *% s1;
                    acc2 +%= self.state.width *% s2;
                    acc3 +%= self.state.width *% s3;
                } else {
                    acc0 +%= remainder *% s0;
                    acc1 +%= remainder *% s1;
                    acc2 +%= remainder *% s2;
                    acc3 +%= remainder *% s3;
                    self.buffers.buffers[1][@intCast(y)][@as(usize, @intCast(4 *% dstx))] = @as(u8, @truncate((acc0 +% 8) / 16));
                    self.buffers.buffers[1][@intCast(y)][@as(usize, @intCast((4 *% dstx) +% 1))] = @as(u8, @truncate((acc1 +% 8) / 16));
                    self.buffers.buffers[1][@intCast(y)][@as(usize, @intCast((4 *% dstx) +% 2))] = @as(u8, @truncate((acc2 +% 8) / 16));
                    self.buffers.buffers[1][@intCast(y)][@as(usize, @intCast((4 *% dstx) +% 3))] = @as(u8, @truncate((acc3 +% 8) / 16));
                    dstx = (dstx +% 1) & 15;
                    partial = self.state.width -% remainder;
                    acc0 = partial *% s0;
                    acc1 = partial *% s1;
                    acc2 = partial *% s2;
                    acc3 = partial *% s3;
                    remainder = 16 -% partial;
                }
                srcx +%= 1;
            }
            y +%= 1;
        }
        return;
    }

    fn scaleVertical(self: *Decoder) void {
        var v_x: u32 = 0;
        var dsty: u32 = 0;
        var srcy: u32 = 0;
        var acc0: u32 = 0;
        var acc1: u32 = 0;
        var acc2: u32 = 0;
        var acc3: u32 = 0;
        var s0: u32 = 0;
        var s1: u32 = 0;
        var s2: u32 = 0;
        var s3: u32 = 0;
        var remainder: u32 = 0;
        var partial: u32 = 0;
        v_x = 0;
        while (v_x < 16) {
            dsty = 0;
            srcy = 0;
            acc0 = 0;
            acc1 = 0;
            acc2 = 0;
            acc3 = 0;
            remainder = 16;
            while (srcy < 16) {
                s0 = @as(u32, self.buffers.buffers[0][@intCast(srcy)][@as(usize, @intCast(4 *% v_x))]);
                s1 = @as(u32, self.buffers.buffers[0][@intCast(srcy)][@as(usize, @intCast((4 *% v_x) +% 1))]);
                s2 = @as(u32, self.buffers.buffers[0][@intCast(srcy)][@as(usize, @intCast((4 *% v_x) +% 2))]);
                s3 = @as(u32, self.buffers.buffers[0][@intCast(srcy)][@as(usize, @intCast((4 *% v_x) +% 3))]);
                if (remainder > self.state.height) {
                    remainder -%= self.state.height;
                    acc0 +%= self.state.height *% s0;
                    acc1 +%= self.state.height *% s1;
                    acc2 +%= self.state.height *% s2;
                    acc3 +%= self.state.height *% s3;
                } else {
                    acc0 +%= remainder *% s0;
                    acc1 +%= remainder *% s1;
                    acc2 +%= remainder *% s2;
                    acc3 +%= remainder *% s3;
                    self.buffers.buffers[1][@intCast(dsty)][@as(usize, @intCast(4 *% v_x))] = @as(u8, @truncate((acc0 +% 8) / 16));
                    self.buffers.buffers[1][@intCast(dsty)][@as(usize, @intCast((4 *% v_x) +% 1))] = @as(u8, @truncate((acc1 +% 8) / 16));
                    self.buffers.buffers[1][@intCast(dsty)][@as(usize, @intCast((4 *% v_x) +% 2))] = @as(u8, @truncate((acc2 +% 8) / 16));
                    self.buffers.buffers[1][@intCast(dsty)][@as(usize, @intCast((4 *% v_x) +% 3))] = @as(u8, @truncate((acc3 +% 8) / 16));
                    dsty = (dsty +% 1) & 15;
                    partial = self.state.height -% remainder;
                    acc0 = partial *% s0;
                    acc1 = partial *% s1;
                    acc2 = partial *% s2;
                    acc3 = partial *% s3;
                    remainder = 16 -% partial;
                }
                srcy +%= 1;
            }
            v_x +%= 1;
        }
        return;
    }

    fn fromPixelsToDst(self: *Decoder, dst: *PixelBuffer, which: u32) Status {
        var dst_pixfmt: PixelFormat = .{};
        var dst_bits_per_pixel: u32 = 0;
        var v_dst_bytes_per_pixel: u32 = 0;
        var dst_bytes_per_row: u64 = 0;
        var tab: TableU8 = .{};
        var y: u32 = 0;
        var v_dst: []u8 = &.{};
        var src_bytes_per_pixel: u32 = 0;
        var v_src: []u8 = &.{};
        dst_pixfmt = dst.pixelFormat();
        dst_bits_per_pixel = dst_pixfmt.bitsPerPixel();
        if ((dst_bits_per_pixel & 7) != 0) {
            return Status.error_unsupported_option;
        }
        v_dst_bytes_per_pixel = dst_bits_per_pixel / 8;
        dst_bytes_per_row = @as(u64, self.state.width *% v_dst_bytes_per_pixel);
        tab = dst.plane(0);
        src_bytes_per_pixel = 1;
        if (self.state.color != 0) {
            src_bytes_per_pixel = 4;
        }
        while (y < self.state.height) {
            v_src = @as([*]u8, &self.buffers.buffers[@intCast(which)][@intCast(y)])[0..@as(usize, @intCast(self.state.width *% src_bytes_per_pixel))];
            v_dst = privTableU8RowU32(tab, y);
            if (dst_bytes_per_row < v_dst.len) {
                v_dst = subsliceJ(v_dst, dst_bytes_per_row);
            }
            _ = self.state.swizzler.swizzleInterleavedFromSlice(v_dst, dst.palette(), v_src);
            y +%= 1;
        }
        return Status.ok;
    }

    pub fn frameDirtyRect(self: *const Decoder) RectIEU32 {
        if ((self.state.magic != MAGIC_OK) and (self.state.magic != MAGIC_DISABLED)) {
            return RectIEU32{};
        }
        return makeRectIeU32(0, 0, self.state.width, self.state.height);
    }

    pub fn numAnimationLoops(self: *const Decoder) u32 {
        if ((self.state.magic != MAGIC_OK) and (self.state.magic != MAGIC_DISABLED)) {
            return 0;
        }
        return 0;
    }

    pub fn numDecodedFrameConfigs(self: *const Decoder) u64 {
        if ((self.state.magic != MAGIC_OK) and (self.state.magic != MAGIC_DISABLED)) {
            return 0;
        }
        if (@as(u32, self.state.call_sequence) > 32) {
            return 1;
        }
        return 0;
    }

    pub fn numDecodedFrames(self: *const Decoder) u64 {
        if ((self.state.magic != MAGIC_OK) and (self.state.magic != MAGIC_DISABLED)) {
            return 0;
        }
        if (@as(u32, self.state.call_sequence) > 64) {
            return 1;
        }
        return 0;
    }

    pub fn restartFrame(self: *Decoder, a_index: u64, io_position: u64) Status {
        if (self.state.magic != MAGIC_OK) {
            return if (self.state.magic == MAGIC_DISABLED) Status.error_disabled_by_previous_error else Status.error_initialize_not_called;
        }
        if (@as(u32, self.state.call_sequence) < 32) {
            return Status.error_bad_call_sequence;
        }
        if ((a_index != 0) or (io_position != 3)) {
            return Status.error_bad_argument;
        }
        self.state.call_sequence = 40;
        return Status.ok;
    }

    pub fn setReportMetadata(self: *Decoder, fourcc: u32, report: bool) void {
        _ = self;
        _ = fourcc;
        _ = report;
        return;
    }

    pub fn tellMeMore(self: *Decoder, dst: ?*IoBuffer, minfo: ?*MoreInformation, src: ?*IoBuffer) Status {
        _ = minfo;
        var status: Status = .{};
        if (self.state.magic != MAGIC_OK) {
            return if (self.state.magic == MAGIC_DISABLED) Status.error_disabled_by_previous_error else Status.error_initialize_not_called;
        }
        if (dst == null or src == null) {
            self.state.magic = MAGIC_DISABLED;
            return Status.error_bad_argument;
        }
        if ((self.state.active_coroutine != 0) and (self.state.active_coroutine != 4)) {
            self.state.magic = MAGIC_DISABLED;
            return Status.error_interleaved_coroutine_calls;
        }
        self.state.active_coroutine = 0;
        status = Status.ok;
        status = Status.error_no_more_information;
        if (status.isError()) {
            self.state.magic = MAGIC_DISABLED;
        }
        return status;
    }

    pub fn workbufLen(self: *const Decoder) RangeIIU64 {
        if ((self.state.magic != MAGIC_OK) and (self.state.magic != MAGIC_DISABLED)) {
            return RangeIIU64{};
        }
        return makeRangeIiU64(0, 0);
    }
};
