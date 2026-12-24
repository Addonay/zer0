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
const emptyConstPtr = base.emptyConstPtr;
const makePixelFormat = base.makePixelFormat;
const makeRangeIiU64 = base.makeRangeIiU64;
const makeRectIeU32 = base.makeRectIeU32;
const peekU16BE = base.peekU16BE;
const peekU32LE = base.peekU32LE;
const peekU64BE = base.peekU64BE;
const privTableU8RowU32 = base.privTableU8RowU32;
const ptrDiffU8 = base.ptrDiffU8;
const statusReprEql = base.statusReprEql;
const subsliceI = base.subsliceI;
const subsliceJ = base.subsliceJ;

pub const error_bad_header: Status = .{ .repr = "#etc2: bad header" };
pub const error_truncated_input: Status = .{ .repr = "#etc2: truncated input" };
pub const DECODER_WORKBUF_LEN_MAX_INCL_WORST_CASE = 0;
const DIFFS: [8]u32 = .{ 0, 1, 2, 3, 4294967292, 4294967293, 4294967294, 4294967295 };
const MODIFIERS: [16][4]u32 = .{
    .{ 2, 8, 4294967294, 4294967288 },
    .{ 5, 17, 4294967291, 4294967279 },
    .{ 9, 29, 4294967287, 4294967267 },
    .{ 13, 42, 4294967283, 4294967254 },
    .{ 18, 60, 4294967278, 4294967236 },
    .{ 24, 80, 4294967272, 4294967216 },
    .{ 33, 106, 4294967263, 4294967190 },
    .{ 47, 183, 4294967249, 4294967113 },
    .{ 0, 8, 0, 4294967288 },
    .{ 0, 17, 0, 4294967279 },
    .{ 0, 29, 0, 4294967267 },
    .{ 0, 42, 0, 4294967254 },
    .{ 0, 60, 0, 4294967236 },
    .{ 0, 80, 0, 4294967216 },
    .{ 0, 106, 0, 4294967190 },
    .{ 0, 183, 0, 4294967113 },
};
const T_H_MODIFIERS: [8]u8 = .{ 3, 6, 11, 16, 23, 32, 41, 64 };
const ALPHA_MODIFIERS: [16][8]u32 = .{
    .{ 4294967293, 4294967290, 4294967287, 4294967281, 2, 5, 8, 14 },
    .{ 4294967293, 4294967289, 4294967286, 4294967283, 2, 6, 9, 12 },
    .{ 4294967294, 4294967291, 4294967288, 4294967283, 1, 4, 7, 12 },
    .{ 4294967294, 4294967292, 4294967290, 4294967283, 1, 3, 5, 12 },
    .{ 4294967293, 4294967290, 4294967288, 4294967284, 2, 5, 7, 11 },
    .{ 4294967293, 4294967289, 4294967287, 4294967285, 2, 6, 8, 10 },
    .{ 4294967292, 4294967289, 4294967288, 4294967285, 3, 6, 7, 10 },
    .{ 4294967293, 4294967291, 4294967288, 4294967285, 2, 4, 7, 10 },
    .{ 4294967294, 4294967290, 4294967288, 4294967286, 1, 5, 7, 9 },
    .{ 4294967294, 4294967291, 4294967288, 4294967286, 1, 4, 7, 9 },
    .{ 4294967294, 4294967292, 4294967288, 4294967286, 1, 3, 7, 9 },
    .{ 4294967294, 4294967291, 4294967289, 4294967286, 1, 4, 6, 9 },
    .{ 4294967293, 4294967292, 4294967289, 4294967286, 2, 3, 6, 9 },
    .{ 4294967295, 4294967294, 4294967293, 4294967286, 0, 1, 2, 9 },
    .{ 4294967292, 4294967290, 4294967288, 4294967287, 3, 5, 7, 8 },
    .{ 4294967293, 4294967291, 4294967289, 4294967287, 2, 4, 6, 8 },
};
const CLAMP: [1024]u8 = .{
    0,   1,   2,   3,   4,   5,   6,   7,   8,   9,   10,  11,  12,  13,  14,  15,
    16,  17,  18,  19,  20,  21,  22,  23,  24,  25,  26,  27,  28,  29,  30,  31,
    32,  33,  34,  35,  36,  37,  38,  39,  40,  41,  42,  43,  44,  45,  46,  47,
    48,  49,  50,  51,  52,  53,  54,  55,  56,  57,  58,  59,  60,  61,  62,  63,
    64,  65,  66,  67,  68,  69,  70,  71,  72,  73,  74,  75,  76,  77,  78,  79,
    80,  81,  82,  83,  84,  85,  86,  87,  88,  89,  90,  91,  92,  93,  94,  95,
    96,  97,  98,  99,  100, 101, 102, 103, 104, 105, 106, 107, 108, 109, 110, 111,
    112, 113, 114, 115, 116, 117, 118, 119, 120, 121, 122, 123, 124, 125, 126, 127,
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
    0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,
    0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,
    0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,
    0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,
    0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,
    0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,
    0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,
    0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,
};

pub const Decoder = struct {
    state: struct {
        call_from_colors_to_buffer: *const @TypeOf(fromColorsToBufferDefault) = fromColorsToBufferDefault,
        magic: u32 = 0,
        active_coroutine: u32 = 0,
        pixfmt: u32 = 0,
        width: u32 = 0,
        height: u32 = 0,
        call_sequence: u8 = 0,
        srgb: bool = false,
        num_buffered_blocks: u32 = 0,
        dst_x: u32 = 0,
        dst_y: u32 = 0,
        swizzler: PixelSwizzler = .{},
        p_decode_image_config: u32 = 0,
        p_do_decode_image_config: u32 = 0,
        p_decode_frame_config: u32 = 0,
        p_do_decode_frame_config: u32 = 0,
        p_decode_frame: u32 = 0,
        p_do_decode_frame: u32 = 0,
        p_from_src_to_colors: u32 = 0,
    } = .{},
    buffers: struct {
        colors: [2][64]u64 = @splat(@splat(0)),
        buffer: [4096]u8 = @splat(0),
        s_do_decode_image_config: struct {
            rounded_up_width: u16 = 0,
            rounded_up_height: u16 = 0,
            scratch: u64 = 0,
        } = .{},
        s_do_decode_frame: struct {
            remaining: u32 = 0,
        } = .{},
        s_from_src_to_colors: struct {
            bi: u32 = 0,
            scratch: u64 = 0,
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
        self.state.call_from_colors_to_buffer = fromColorsToBufferDefault;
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
        var t_1: u32 = 0;
        var t_2: u16 = 0;
        var t_3: u16 = 0;
        var t_4: u32 = 0;
        var t_5: u32 = 0;
        var status: Status = Status.ok;
        var c32: u32 = 0;
        var i: u32 = 0;
        var rounded_up_width: u16 = 0;
        var rounded_up_height: u16 = 0;
        var src_ptr: [*]const u8 = emptyConstPtr(u8);
        var src_base: [*]const u8 = emptyConstPtr(u8);
        var src_start: [*]const u8 = emptyConstPtr(u8);
        var src_end: [*]const u8 = emptyConstPtr(u8);
        src_base = src.data.ptr;
        src_start = src_base + src.meta.ri;
        src_ptr = src_start;
        src_end = src_base + src.meta.wi;
        var resume_point: u32 = self.state.p_do_decode_image_config;
        if (resume_point != 0) {
            rounded_up_width = self.buffers.s_do_decode_image_config.rounded_up_width;
            rounded_up_height = self.buffers.s_do_decode_image_config.rounded_up_height;
        }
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
                if (ptrDiffU8(src_end, src_ptr) >= 4) continue :sw 1002 else continue :sw 1004;
            },
            2 => {
                while (true) {
                    if (src_ptr == src_end) {
                        status = Status.suspension_short_read;
                        continue :sw 1005;
                    }
                    const scratch: *u64 = &self.buffers.s_do_decode_image_config.scratch;
                    var num_bits_0: u32 = @as(u32, @truncate(scratch.* >> 56));
                    scratch.* <<= 8;
                    scratch.* >>= 8;
                    scratch.* |= (@as(u64, src_ptr[0])) << @intCast(num_bits_0);
                    src_ptr += 1;
                    if (num_bits_0 == 24) {
                        t_0 = @as(u32, @truncate(scratch.*));
                        break;
                    }
                    num_bits_0 +%= 8;
                    scratch.* |= (@as(u64, num_bits_0)) << 56;
                }
                continue :sw 1003;
            },
            3 => {
                if (ptrDiffU8(src_end, src_ptr) >= 4) continue :sw 1006 else continue :sw 1008;
            },
            4 => {
                while (true) {
                    if (src_ptr == src_end) {
                        status = Status.suspension_short_read;
                        continue :sw 1005;
                    }
                    const scratch_1: *u64 = &self.buffers.s_do_decode_image_config.scratch;
                    var num_bits_1: u32 = @as(u32, @truncate(scratch_1.* >> 56));
                    scratch_1.* <<= 8;
                    scratch_1.* >>= 8;
                    scratch_1.* |= (@as(u64, src_ptr[0])) << @intCast(num_bits_1);
                    src_ptr += 1;
                    if (num_bits_1 == 24) {
                        t_1 = @as(u32, @truncate(scratch_1.*));
                        break;
                    }
                    num_bits_1 +%= 8;
                    scratch_1.* |= (@as(u64, num_bits_1)) << 56;
                }
                continue :sw 1007;
            },
            5 => {
                if (ptrDiffU8(src_end, src_ptr) >= 2) continue :sw 1009 else continue :sw 1011;
            },
            6 => {
                while (true) {
                    if (src_ptr == src_end) {
                        status = Status.suspension_short_read;
                        continue :sw 1005;
                    }
                    const scratch_2: *u64 = &self.buffers.s_do_decode_image_config.scratch;
                    var num_bits_2: u32 = @as(u32, @truncate(scratch_2.* & 255));
                    scratch_2.* >>= 8;
                    scratch_2.* <<= 8;
                    scratch_2.* |= (@as(u64, src_ptr[0])) << @intCast(56 -% num_bits_2);
                    src_ptr += 1;
                    if (num_bits_2 == 8) {
                        t_2 = @as(u16, @truncate(scratch_2.* >> 48));
                        break;
                    }
                    num_bits_2 +%= 8;
                    scratch_2.* |= @as(u64, num_bits_2);
                }
                continue :sw 1010;
            },
            7 => {
                if (ptrDiffU8(src_end, src_ptr) >= 2) continue :sw 1012 else continue :sw 1014;
            },
            8 => {
                while (true) {
                    if (src_ptr == src_end) {
                        status = Status.suspension_short_read;
                        continue :sw 1005;
                    }
                    const scratch_3: *u64 = &self.buffers.s_do_decode_image_config.scratch;
                    var num_bits_3: u32 = @as(u32, @truncate(scratch_3.* & 255));
                    scratch_3.* >>= 8;
                    scratch_3.* <<= 8;
                    scratch_3.* |= (@as(u64, src_ptr[0])) << @intCast(56 -% num_bits_3);
                    src_ptr += 1;
                    if (num_bits_3 == 8) {
                        t_3 = @as(u16, @truncate(scratch_3.* >> 48));
                        break;
                    }
                    num_bits_3 +%= 8;
                    scratch_3.* |= @as(u64, num_bits_3);
                }
                continue :sw 1013;
            },
            9 => {
                if (ptrDiffU8(src_end, src_ptr) >= 2) continue :sw 1015 else continue :sw 1017;
            },
            10 => {
                while (true) {
                    if (src_ptr == src_end) {
                        status = Status.suspension_short_read;
                        continue :sw 1005;
                    }
                    const scratch_4: *u64 = &self.buffers.s_do_decode_image_config.scratch;
                    var num_bits_4: u32 = @as(u32, @truncate(scratch_4.* & 255));
                    scratch_4.* >>= 8;
                    scratch_4.* <<= 8;
                    scratch_4.* |= (@as(u64, src_ptr[0])) << @intCast(56 -% num_bits_4);
                    src_ptr += 1;
                    if (num_bits_4 == 8) {
                        t_4 = @as(u32, @truncate(scratch_4.* >> 48));
                        break;
                    }
                    num_bits_4 +%= 8;
                    scratch_4.* |= @as(u64, num_bits_4);
                }
                continue :sw 1016;
            },
            11 => {
                if (ptrDiffU8(src_end, src_ptr) >= 2) continue :sw 1018 else continue :sw 1020;
            },
            12 => {
                while (true) {
                    if (src_ptr == src_end) {
                        status = Status.suspension_short_read;
                        continue :sw 1005;
                    }
                    const scratch_5: *u64 = &self.buffers.s_do_decode_image_config.scratch;
                    var num_bits_5: u32 = @as(u32, @truncate(scratch_5.* & 255));
                    scratch_5.* >>= 8;
                    scratch_5.* <<= 8;
                    scratch_5.* |= (@as(u64, src_ptr[0])) << @intCast(56 -% num_bits_5);
                    src_ptr += 1;
                    if (num_bits_5 == 8) {
                        t_5 = @as(u32, @truncate(scratch_5.* >> 48));
                        break;
                    }
                    num_bits_5 +%= 8;
                    scratch_5.* |= @as(u64, num_bits_5);
                }
                continue :sw 1019;
            },
            1001 => {
                src.meta.ri = byteDistance(src_ptr, src.data.ptr);
                return status;
            },
            1002 => {
                {
                    t_0 = peekU32LE(src_ptr);
                    src_ptr += 4;
                }
                continue :sw 1003;
            },
            1003 => {
                c32 = t_0;
                if (c32 != 541936464) {
                    status = error_bad_header;
                    continue :sw 1001;
                }
                resume_point = 3;
                continue :sw 3;
            },
            1004 => {
                self.buffers.s_do_decode_image_config.scratch = 0;
                resume_point = 2;
                continue :sw 2;
            },
            1005 => {
                self.state.p_do_decode_image_config = if (status.isSuspension()) resume_point else 0;
                self.buffers.s_do_decode_image_config.rounded_up_width = rounded_up_width;
                self.buffers.s_do_decode_image_config.rounded_up_height = rounded_up_height;
                continue :sw 1001;
            },
            1006 => {
                {
                    t_1 = peekU32LE(src_ptr);
                    src_ptr += 4;
                }
                continue :sw 1007;
            },
            1007 => {
                c32 = t_1;
                if (((c32 == 12337) or (c32 == 16789554)) or (c32 == 151007282)) {
                    self.state.pixfmt = 2415954056;
                } else if ((c32 == 50343986) or (c32 == 167784498)) {
                    self.state.pixfmt = 2164295816;
                } else if ((c32 == 67121202) or (c32 == 184561714)) {
                    self.state.pixfmt = 2197850248;
                } else if (c32 == 83898418) {
                    self.state.pixfmt = 536870923;
                    self.state.call_from_colors_to_buffer = fromColorsToBufferR11u;
                } else if (c32 == 100675634) {
                    self.state.pixfmt = 2164308923;
                    self.state.call_from_colors_to_buffer = fromColorsToBufferRg11u;
                } else if (c32 == 117452850) {
                    self.state.pixfmt = 536870923;
                    self.state.call_from_colors_to_buffer = fromColorsToBufferR11s;
                } else if (c32 == 134230066) {
                    self.state.pixfmt = 2164308923;
                    self.state.call_from_colors_to_buffer = fromColorsToBufferRg11s;
                } else {
                    status = error_bad_header;
                    continue :sw 1001;
                }
                self.state.srgb = (c32 >> 24) >= 9;
                if (self.state.pixfmt == 2164308923) {
                    i = 0;
                    while (i <= 4088) {
                        self.buffers.buffer[@intCast(i)] = 0;
                        self.buffers.buffer[@as(usize, @intCast(i +% 1))] = 0;
                        self.buffers.buffer[@as(usize, @intCast(i +% 6))] = 255;
                        self.buffers.buffer[@as(usize, @intCast(i +% 7))] = 255;
                        i +%= 8;
                    }
                }
                resume_point = 5;
                continue :sw 5;
            },
            1008 => {
                self.buffers.s_do_decode_image_config.scratch = 0;
                resume_point = 4;
                continue :sw 4;
            },
            1009 => {
                {
                    t_2 = peekU16BE(src_ptr);
                    src_ptr += 2;
                }
                continue :sw 1010;
            },
            1010 => {
                rounded_up_width = t_2;
                resume_point = 7;
                continue :sw 7;
            },
            1011 => {
                self.buffers.s_do_decode_image_config.scratch = 0;
                resume_point = 6;
                continue :sw 6;
            },
            1012 => {
                {
                    t_3 = peekU16BE(src_ptr);
                    src_ptr += 2;
                }
                continue :sw 1013;
            },
            1013 => {
                rounded_up_height = t_3;
                resume_point = 9;
                continue :sw 9;
            },
            1014 => {
                self.buffers.s_do_decode_image_config.scratch = 0;
                resume_point = 8;
                continue :sw 8;
            },
            1015 => {
                {
                    t_4 = @as(u32, peekU16BE(src_ptr));
                    src_ptr += 2;
                }
                continue :sw 1016;
            },
            1016 => {
                c32 = t_4;
                if (((c32 +% 3) & 4294967292) != (@as(u32, rounded_up_width))) {
                    status = error_bad_header;
                    continue :sw 1001;
                }
                self.state.width = c32;
                resume_point = 11;
                continue :sw 11;
            },
            1017 => {
                self.buffers.s_do_decode_image_config.scratch = 0;
                resume_point = 10;
                continue :sw 10;
            },
            1018 => {
                {
                    t_5 = @as(u32, peekU16BE(src_ptr));
                    src_ptr += 2;
                }
                continue :sw 1019;
            },
            1019 => {
                c32 = t_5;
                if (((c32 +% 3) & 4294967292) != (@as(u32, rounded_up_height))) {
                    status = error_bad_header;
                    continue :sw 1001;
                }
                self.state.height = c32;
                if (dst != null) {
                    dst.?.set(self.state.pixfmt, 0, self.state.width, self.state.height, 16, self.state.pixfmt == 2415954056);
                }
                self.state.call_sequence = 32;
                self.state.p_do_decode_image_config = 0;
                continue :sw 1001;
            },
            1020 => {
                self.buffers.s_do_decode_image_config.scratch = 0;
                resume_point = 12;
                continue :sw 12;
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
        var pixfmt: PixelFormat = .{};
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
                    pixfmt = makePixelFormat(self.state.pixfmt);
                    dst.?.set(makeRectIeU32(0, 0, self.state.width, self.state.height), 0, 0, 16, 0, self.state.pixfmt == 2415954056, false, pixfmt.defaultBackgroundColor());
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
                    if (16 != (src.meta.pos +| (byteDistance(src_ptr, src_base)))) {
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
        var remaining: u32 = 0;
        var max_nbb: u32 = 0;
        var v_status: Status = Status.ok;
        var resume_point: u32 = self.state.p_do_decode_frame;
        if (resume_point != 0) {
            remaining = self.buffers.s_do_decode_frame.remaining;
        }
        sw: switch (resume_point) {
            0 => {
                if (@as(u32, self.state.call_sequence) == 64) continue :sw 1002 else continue :sw 1003;
            },
            1 => {
                status = self.doDecodeFrameConfig(null, src);
                if (!status.isOk()) {
                    continue :sw 1007;
                }
                continue :sw 1002;
            },
            2 => {
                status = self.fromSrcToColors(src);
                if (!status.isOk()) {
                    continue :sw 1007;
                }
                self.fromColorsToBuffer();
                if (self.state.pixfmt == 2164295816) {
                    self.fromAlphasToBuffer();
                }
                v_status = self.fromBufferToDst(dst);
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
            1002 => {
                v_status = self.state.swizzler.prepare(dst.pixelFormat(), dst.palette(), makePixelFormat(self.state.pixfmt), &.{}, blend);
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
                self.state.dst_x = 0;
                self.state.dst_y = 0;
                remaining = ((self.state.width +% 3) / 4) *% ((self.state.height +% 3) / 4);
                continue :sw 1011;
            },
            1003 => {
                if (@as(u32, self.state.call_sequence) < 64) continue :sw 1004 else continue :sw 1006;
            },
            1004 => {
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
                self.buffers.s_do_decode_frame.remaining = remaining;
                continue :sw 1009;
            },
            1008 => {
                self.state.p_do_decode_frame = 0;
                continue :sw 1009;
            },
            1009 => return status,
            1010 => {
                self.state.call_sequence = 96;
                continue :sw 1008;
            },
            1011 => {
                if (remaining > 0) continue :sw 1012 else continue :sw 1010;
            },
            1012 => {
                max_nbb = 64;
                if ((self.state.pixfmt == 536870923) or (self.state.pixfmt == 2164308923)) {
                    max_nbb = 32;
                }
                self.state.num_buffered_blocks = @as(u32, @min(remaining, max_nbb));
                if (remaining < self.state.num_buffered_blocks) {
                    status = Status.error_too_much_data;
                    continue :sw 1009;
                }
                remaining -%= self.state.num_buffered_blocks;
                resume_point = 2;
                continue :sw 2;
            },
            else => unreachable,
        }
    }

    fn fromSrcToColors(self: *Decoder, src: *IoBuffer) Status {
        var t_0: u64 = 0;
        var t_1: u64 = 0;
        var status: Status = Status.ok;
        var bi: u32 = 0;
        var src_ptr: [*]const u8 = emptyConstPtr(u8);
        var src_base: [*]const u8 = emptyConstPtr(u8);
        var src_start: [*]const u8 = emptyConstPtr(u8);
        var src_end: [*]const u8 = emptyConstPtr(u8);
        src_base = src.data.ptr;
        src_start = src_base + src.meta.ri;
        src_ptr = src_start;
        src_end = src_base + src.meta.wi;
        var resume_point: u32 = self.state.p_from_src_to_colors;
        if (resume_point != 0) {
            bi = self.buffers.s_from_src_to_colors.bi;
        }
        sw: switch (resume_point) {
            0 => continue :sw 1002,
            1 => {
                if (ptrDiffU8(src_end, src_ptr) >= 8) continue :sw 1006 else continue :sw 1008;
            },
            2 => {
                while (true) {
                    if (src_ptr == src_end) {
                        status = Status.suspension_short_read;
                        continue :sw 1009;
                    }
                    const scratch: *u64 = &self.buffers.s_from_src_to_colors.scratch;
                    var num_bits_0: u32 = @as(u32, @truncate(scratch.* & 255));
                    scratch.* >>= 8;
                    scratch.* <<= 8;
                    scratch.* |= (@as(u64, src_ptr[0])) << @intCast(56 -% num_bits_0);
                    src_ptr += 1;
                    if (num_bits_0 == 56) {
                        t_0 = scratch.* >> 0;
                        break;
                    }
                    num_bits_0 +%= 8;
                    scratch.* |= @as(u64, num_bits_0);
                }
                continue :sw 1007;
            },
            3 => {
                if (ptrDiffU8(src_end, src_ptr) >= 8) continue :sw 1010 else continue :sw 1012;
            },
            4 => {
                while (true) {
                    if (src_ptr == src_end) {
                        status = Status.suspension_short_read;
                        continue :sw 1009;
                    }
                    const scratch_1: *u64 = &self.buffers.s_from_src_to_colors.scratch;
                    var num_bits_1: u32 = @as(u32, @truncate(scratch_1.* & 255));
                    scratch_1.* >>= 8;
                    scratch_1.* <<= 8;
                    scratch_1.* |= (@as(u64, src_ptr[0])) << @intCast(56 -% num_bits_1);
                    src_ptr += 1;
                    if (num_bits_1 == 56) {
                        t_1 = scratch_1.* >> 0;
                        break;
                    }
                    num_bits_1 +%= 8;
                    scratch_1.* |= @as(u64, num_bits_1);
                }
                continue :sw 1011;
            },
            1002 => {
                if (bi < self.state.num_buffered_blocks) continue :sw 1003 else continue :sw 1013;
            },
            1003 => {
                if ((self.state.pixfmt == 2164295816) or (self.state.pixfmt == 2164308923)) continue :sw 1004 else continue :sw 1005;
            },
            1004 => {
                resume_point = 1;
                continue :sw 1;
            },
            1005 => {
                resume_point = 3;
                continue :sw 3;
            },
            1006 => {
                {
                    t_0 = peekU64BE(src_ptr);
                    src_ptr += 8;
                }
                continue :sw 1007;
            },
            1007 => {
                self.buffers.colors[0][@intCast(bi)] = t_0;
                continue :sw 1005;
            },
            1008 => {
                self.buffers.s_from_src_to_colors.scratch = 0;
                resume_point = 2;
                continue :sw 2;
            },
            1009 => {
                self.state.p_from_src_to_colors = if (status.isSuspension()) resume_point else 0;
                self.buffers.s_from_src_to_colors.bi = bi;
                continue :sw 1014;
            },
            1010 => {
                {
                    t_1 = peekU64BE(src_ptr);
                    src_ptr += 8;
                }
                continue :sw 1011;
            },
            1011 => {
                self.buffers.colors[1][@intCast(bi)] = t_1;
                bi +%= 1;
                continue :sw 1002;
            },
            1012 => {
                self.buffers.s_from_src_to_colors.scratch = 0;
                resume_point = 4;
                continue :sw 4;
            },
            1013 => {
                self.state.p_from_src_to_colors = 0;
                continue :sw 1014;
            },
            1014 => {
                src.meta.ri = byteDistance(src_ptr, src.data.ptr);
                return status;
            },
            else => unreachable,
        }
    }

    fn fromColorsToBuffer(self: *Decoder) void {
        self.state.call_from_colors_to_buffer(self);
        return;
    }

    fn fromColorsToBufferDefault(self: *Decoder) void {
        var bi: u32 = 0;
        var v_color: u64 = 0;
        var r0: u32 = 0;
        var r1: u32 = 0;
        var g0: u32 = 0;
        var g1: u32 = 0;
        var b0: u32 = 0;
        var b1: u32 = 0;
        var diff: bool = false;
        var tran: bool = false;
        var v_flip: bool = false;
        while (bi < self.state.num_buffered_blocks) {
            v_color = self.buffers.colors[1][@intCast(bi)];
            diff = (v_color & 8589934592) != 0;
            tran = !diff and (self.state.pixfmt == 2197850248);
            if (!diff and (self.state.pixfmt != 2197850248)) {
                r0 = @as(u32, @truncate(15 & (v_color >> 60)));
                r0 = (r0 << 4) | r0;
                r1 = @as(u32, @truncate(15 & (v_color >> 56)));
                r1 = (r1 << 4) | r1;
                g0 = @as(u32, @truncate(15 & (v_color >> 52)));
                g0 = (g0 << 4) | g0;
                g1 = @as(u32, @truncate(15 & (v_color >> 48)));
                g1 = (g1 << 4) | g1;
                b0 = @as(u32, @truncate(15 & (v_color >> 44)));
                b0 = (b0 << 4) | b0;
                b1 = @as(u32, @truncate(15 & (v_color >> 40)));
                b1 = (b1 << 4) | b1;
            } else {
                r0 = @as(u32, @truncate(31 & (v_color >> 59)));
                r1 = r0 +% DIFFS[@as(usize, @intCast(7 & (v_color >> 56)))];
                if ((r1 >> 5) != 0) {
                    self.decodeTMode(v_color, 16 *% bi, tran);
                    bi +%= 1;
                    continue;
                }
                r0 = (r0 << 3) | (r0 >> 2);
                r1 = (r1 << 3) | (r1 >> 2);
                g0 = @as(u32, @truncate(31 & (v_color >> 51)));
                g1 = g0 +% DIFFS[@as(usize, @intCast(7 & (v_color >> 48)))];
                if ((g1 >> 5) != 0) {
                    self.decodeHMode(v_color, 16 *% bi, tran);
                    bi +%= 1;
                    continue;
                }
                g0 = (g0 << 3) | (g0 >> 2);
                g1 = (g1 << 3) | (g1 >> 2);
                b0 = @as(u32, @truncate(31 & (v_color >> 43)));
                b1 = b0 +% DIFFS[@as(usize, @intCast(7 & (v_color >> 40)))];
                if ((b1 >> 5) != 0) {
                    self.decodePlanarMode(v_color, 16 *% bi);
                    bi +%= 1;
                    continue;
                }
                b0 = (b0 << 3) | (b0 >> 2);
                b1 = (b1 << 3) | (b1 >> 2);
            }
            v_flip = (v_color & 4294967296) != 0;
            self.decodeHalfBlock((@as(u32, @truncate(v_color))), 16 *% bi, @as(u32, @truncate((v_color >> 37) & 7)), r0, g0, b0, v_flip, tran, false);
            self.decodeHalfBlock((@as(u32, @truncate(v_color))), 16 *% bi, @as(u32, @truncate((v_color >> 34) & 7)), r1, g1, b1, v_flip, tran, true);
            bi +%= 1;
        }
        return;
    }

    fn decodeTMode(self: *Decoder, bits: u64, offset: u32, transparent: bool) void {
        var v_r: [4]u8 = @splat(0);
        var v_g: [4]u8 = @splat(0);
        var v_b: [4]u8 = @splat(0);
        var v_a: [4]u8 = @splat(0);
        var v_which: u32 = 0;
        var delta: u32 = 0;
        var y: u32 = 0;
        var v_x: u32 = 0;
        var x4y: u32 = 0;
        var v_index: u32 = 0;
        var o: u32 = 0;
        v_r[0] = @as(u8, @bitCast(@as(i8, @truncate(@as(i32, @as(u8, @truncate(12 & (bits >> 57)))) | @as(i32, @as(u8, @truncate(3 & (bits >> 56))))))));
        v_r[0] = @as(u8, @bitCast(@as(i8, @truncate(@as(i32, @as(u8, @bitCast(@as(i8, @truncate(@as(i32, v_r[0]) << 4))))) | @as(i32, v_r[0])))));
        v_g[0] = @as(u8, @truncate(15 & (bits >> 52)));
        v_g[0] = @as(u8, @bitCast(@as(i8, @truncate(@as(i32, @as(u8, @bitCast(@as(i8, @truncate(@as(i32, v_g[0]) << 4))))) | @as(i32, v_g[0])))));
        v_b[0] = @as(u8, @truncate(15 & (bits >> 48)));
        v_b[0] = @as(u8, @bitCast(@as(i8, @truncate(@as(i32, @as(u8, @bitCast(@as(i8, @truncate(@as(i32, v_b[0]) << 4))))) | @as(i32, v_b[0])))));
        v_a[0] = 255;
        v_r[2] = @as(u8, @truncate(15 & (bits >> 44)));
        v_r[2] = @as(u8, @bitCast(@as(i8, @truncate(@as(i32, @as(u8, @bitCast(@as(i8, @truncate(@as(i32, v_r[2]) << 4))))) | @as(i32, v_r[2])))));
        v_g[2] = @as(u8, @truncate(15 & (bits >> 40)));
        v_g[2] = @as(u8, @bitCast(@as(i8, @truncate(@as(i32, @as(u8, @bitCast(@as(i8, @truncate(@as(i32, v_g[2]) << 4))))) | @as(i32, v_g[2])))));
        v_b[2] = @as(u8, @truncate(15 & (bits >> 36)));
        v_b[2] = @as(u8, @bitCast(@as(i8, @truncate(@as(i32, @as(u8, @bitCast(@as(i8, @truncate(@as(i32, v_b[2]) << 4))))) | @as(i32, v_b[2])))));
        v_a[2] = 255;
        v_which = (@as(u32, @truncate(6 & (bits >> 33)))) | (@as(u32, @truncate(1 & (bits >> 32))));
        delta = @as(u32, T_H_MODIFIERS[@intCast(v_which)]);
        v_r[1] = CLAMP[@as(usize, @intCast(((@as(u32, v_r[2])) +% delta) & 1023))];
        v_g[1] = CLAMP[@as(usize, @intCast(((@as(u32, v_g[2])) +% delta) & 1023))];
        v_b[1] = CLAMP[@as(usize, @intCast(((@as(u32, v_b[2])) +% delta) & 1023))];
        v_a[1] = 255;
        v_r[3] = CLAMP[@as(usize, @intCast(((@as(u32, v_r[2])) -% delta) & 1023))];
        v_g[3] = CLAMP[@as(usize, @intCast(((@as(u32, v_g[2])) -% delta) & 1023))];
        v_b[3] = CLAMP[@as(usize, @intCast(((@as(u32, v_b[2])) -% delta) & 1023))];
        v_a[3] = 255;
        if (transparent) {
            v_r[2] = 0;
            v_g[2] = 0;
            v_b[2] = 0;
            v_a[2] = 0;
        }
        while (y < 4) {
            v_x = 0;
            while (v_x < 4) {
                x4y = (v_x *% 4) | y;
                v_index = (@as(u32, @truncate((bits >> @intCast(x4y)) & 1))) | (@as(u32, @truncate((bits >> @intCast(x4y +% 15)) & 2)));
                o = (offset +% (v_x *% 4)) +% (y *% 1024);
                self.buffers.buffer[@intCast(o)] = v_b[@intCast(v_index)];
                self.buffers.buffer[@as(usize, @intCast(o +% 1))] = v_g[@intCast(v_index)];
                self.buffers.buffer[@as(usize, @intCast(o +% 2))] = v_r[@intCast(v_index)];
                self.buffers.buffer[@as(usize, @intCast(o +% 3))] = v_a[@intCast(v_index)];
                v_x +%= 1;
            }
            y +%= 1;
        }
        return;
    }

    fn decodeHMode(self: *Decoder, bits: u64, offset: u32, transparent: bool) void {
        var v_r: [4]u8 = @splat(0);
        var v_g: [4]u8 = @splat(0);
        var v_b: [4]u8 = @splat(0);
        var v_a: [4]u8 = @splat(0);
        var rgb0: u32 = 0;
        var rgb2: u32 = 0;
        var v_which: u32 = 0;
        var delta: u32 = 0;
        var y: u32 = 0;
        var v_x: u32 = 0;
        var x4y: u32 = 0;
        var v_index: u32 = 0;
        var o: u32 = 0;
        v_r[0] = @as(u8, @truncate(15 & (bits >> 59)));
        v_r[0] = @as(u8, @bitCast(@as(i8, @truncate(@as(i32, @as(u8, @bitCast(@as(i8, @truncate(@as(i32, v_r[0]) << 4))))) | @as(i32, v_r[0])))));
        v_g[0] = @as(u8, @bitCast(@as(i8, @truncate(@as(i32, @as(u8, @truncate(14 & (bits >> 55)))) | @as(i32, @as(u8, @truncate(1 & (bits >> 52))))))));
        v_g[0] = @as(u8, @bitCast(@as(i8, @truncate(@as(i32, @as(u8, @bitCast(@as(i8, @truncate(@as(i32, v_g[0]) << 4))))) | @as(i32, v_g[0])))));
        v_b[0] = @as(u8, @bitCast(@as(i8, @truncate(@as(i32, @as(u8, @truncate(8 & (bits >> 48)))) | @as(i32, @as(u8, @truncate(7 & (bits >> 47))))))));
        v_b[0] = @as(u8, @bitCast(@as(i8, @truncate(@as(i32, @as(u8, @bitCast(@as(i8, @truncate(@as(i32, v_b[0]) << 4))))) | @as(i32, v_b[0])))));
        v_r[2] = @as(u8, @truncate(15 & (bits >> 43)));
        v_r[2] = @as(u8, @bitCast(@as(i8, @truncate(@as(i32, @as(u8, @bitCast(@as(i8, @truncate(@as(i32, v_r[2]) << 4))))) | @as(i32, v_r[2])))));
        v_g[2] = @as(u8, @truncate(15 & (bits >> 39)));
        v_g[2] = @as(u8, @bitCast(@as(i8, @truncate(@as(i32, @as(u8, @bitCast(@as(i8, @truncate(@as(i32, v_g[2]) << 4))))) | @as(i32, v_g[2])))));
        v_b[2] = @as(u8, @truncate(15 & (bits >> 35)));
        v_b[2] = @as(u8, @bitCast(@as(i8, @truncate(@as(i32, @as(u8, @bitCast(@as(i8, @truncate(@as(i32, v_b[2]) << 4))))) | @as(i32, v_b[2])))));
        rgb0 = (((@as(u32, v_r[0])) << 16) | ((@as(u32, v_g[0])) << 8)) | (@as(u32, v_b[0]));
        rgb2 = (((@as(u32, v_r[2])) << 16) | ((@as(u32, v_g[2])) << 8)) | (@as(u32, v_b[2]));
        v_which = (@as(u32, @truncate(4 & (bits >> 32)))) | (@as(u32, @truncate(2 & (bits >> 31))));
        if (rgb0 >= rgb2) {
            v_which |= 1;
        }
        delta = @as(u32, T_H_MODIFIERS[@intCast(v_which)]);
        v_r[1] = CLAMP[@as(usize, @intCast(((@as(u32, v_r[0])) -% delta) & 1023))];
        v_g[1] = CLAMP[@as(usize, @intCast(((@as(u32, v_g[0])) -% delta) & 1023))];
        v_b[1] = CLAMP[@as(usize, @intCast(((@as(u32, v_b[0])) -% delta) & 1023))];
        v_a[1] = 255;
        v_r[0] = CLAMP[@as(usize, @intCast(((@as(u32, v_r[0])) +% delta) & 1023))];
        v_g[0] = CLAMP[@as(usize, @intCast(((@as(u32, v_g[0])) +% delta) & 1023))];
        v_b[0] = CLAMP[@as(usize, @intCast(((@as(u32, v_b[0])) +% delta) & 1023))];
        v_a[0] = 255;
        v_r[3] = CLAMP[@as(usize, @intCast(((@as(u32, v_r[2])) -% delta) & 1023))];
        v_g[3] = CLAMP[@as(usize, @intCast(((@as(u32, v_g[2])) -% delta) & 1023))];
        v_b[3] = CLAMP[@as(usize, @intCast(((@as(u32, v_b[2])) -% delta) & 1023))];
        v_a[3] = 255;
        v_r[2] = CLAMP[@as(usize, @intCast(((@as(u32, v_r[2])) +% delta) & 1023))];
        v_g[2] = CLAMP[@as(usize, @intCast(((@as(u32, v_g[2])) +% delta) & 1023))];
        v_b[2] = CLAMP[@as(usize, @intCast(((@as(u32, v_b[2])) +% delta) & 1023))];
        v_a[2] = 255;
        if (transparent) {
            v_r[2] = 0;
            v_g[2] = 0;
            v_b[2] = 0;
            v_a[2] = 0;
        }
        while (y < 4) {
            v_x = 0;
            while (v_x < 4) {
                x4y = (v_x *% 4) | y;
                v_index = (@as(u32, @truncate((bits >> @intCast(x4y)) & 1))) | (@as(u32, @truncate((bits >> @intCast(x4y +% 15)) & 2)));
                o = (offset +% (v_x *% 4)) +% (y *% 1024);
                self.buffers.buffer[@intCast(o)] = v_b[@intCast(v_index)];
                self.buffers.buffer[@as(usize, @intCast(o +% 1))] = v_g[@intCast(v_index)];
                self.buffers.buffer[@as(usize, @intCast(o +% 2))] = v_r[@intCast(v_index)];
                self.buffers.buffer[@as(usize, @intCast(o +% 3))] = v_a[@intCast(v_index)];
                v_x +%= 1;
            }
            y +%= 1;
        }
        return;
    }

    fn decodePlanarMode(self: *Decoder, bits: u64, offset: u32) void {
        var ro: u32 = 0;
        var go: u32 = 0;
        var bo: u32 = 0;
        var rh: u32 = 0;
        var gh: u32 = 0;
        var bh: u32 = 0;
        var rv: u32 = 0;
        var gv: u32 = 0;
        var bv: u32 = 0;
        var y: u32 = 0;
        var v_x: u32 = 0;
        var o: u32 = 0;
        var rp: u32 = 0;
        var gp: u32 = 0;
        var bp: u32 = 0;
        ro = @as(u32, @truncate(63 & (bits >> 57)));
        ro = (ro << 2) | (ro >> 4);
        go = (@as(u32, @truncate(64 & (bits >> 50)))) | (@as(u32, @truncate(63 & (bits >> 49))));
        go = (go << 1) | (go >> 6);
        bo = ((@as(u32, @truncate(32 & (bits >> 43)))) | (@as(u32, @truncate(24 & (bits >> 40))))) | (@as(u32, @truncate(7 & (bits >> 39))));
        bo = (bo << 2) | (bo >> 4);
        rh = (@as(u32, @truncate(62 & (bits >> 33)))) | (@as(u32, @truncate(1 & (bits >> 32))));
        rh = (rh << 2) | (rh >> 4);
        gh = @as(u32, @truncate(127 & (bits >> 25)));
        gh = (gh << 1) | (gh >> 6);
        bh = @as(u32, @truncate(63 & (bits >> 19)));
        bh = (bh << 2) | (bh >> 4);
        rv = @as(u32, @truncate(63 & (bits >> 13)));
        rv = (rv << 2) | (rv >> 4);
        gv = @as(u32, @truncate(127 & (bits >> 6)));
        gv = (gv << 1) | (gv >> 6);
        bv = @as(u32, @truncate(63 & bits));
        bv = (bv << 2) | (bv >> 4);
        rh -%= ro;
        gh -%= go;
        bh -%= bo;
        rv -%= ro;
        gv -%= go;
        bv -%= bo;
        ro *%= 4;
        go *%= 4;
        bo *%= 4;
        while (y < 4) {
            v_x = 0;
            while (v_x < 4) {
                o = (offset +% (v_x *% 4)) +% (y *% 1024);
                bp = ((v_x *% bh) +% (y *% bv)) +% bo;
                self.buffers.buffer[@intCast(o)] = CLAMP[@as(usize, @intCast(((bp +% 2) / 4) & 1023))];
                gp = ((v_x *% gh) +% (y *% gv)) +% go;
                self.buffers.buffer[@as(usize, @intCast(o +% 1))] = CLAMP[@as(usize, @intCast(((gp +% 2) / 4) & 1023))];
                rp = ((v_x *% rh) +% (y *% rv)) +% ro;
                self.buffers.buffer[@as(usize, @intCast(o +% 2))] = CLAMP[@as(usize, @intCast(((rp +% 2) / 4) & 1023))];
                v_x +%= 1;
                self.buffers.buffer[@as(usize, @intCast(o +% 3))] = 255;
            }
            y +%= 1;
        }
        return;
    }

    fn decodeHalfBlock(self: *Decoder, bits: u32, offset: u32, which: u32, r: u32, g: u32, b: u32, flip: bool, transparent: bool, second: bool) void {
        var v_which: u32 = 0;
        var v_x0: u32 = 0;
        var v_y0: u32 = 0;
        var v_x: u32 = 0;
        var y: u32 = 0;
        var i: u32 = 0;
        var x4y: u32 = 0;
        var v_index: u32 = 0;
        var modif: u32 = 0;
        var o: u32 = 0;
        v_which = which;
        if (transparent) {
            v_which |= 8;
        }
        if (!second) {} else if (flip) {
            v_y0 = 2;
        } else {
            v_x0 = 2;
        }
        while (i < 8) {
            if (flip) {
                v_x = (v_x0 +% (i / 2)) & 3;
                y = v_y0 +% (i & 1);
            } else {
                v_x = v_x0 +% (i / 4);
                y = (v_y0 +% i) & 3;
            }
            x4y = (v_x *% 4) | y;
            v_index = ((bits >> @intCast(x4y)) & 1) | ((bits >> @intCast(x4y +% 15)) & 2);
            modif = MODIFIERS[@intCast(v_which)][@intCast(v_index)];
            o = (offset +% (v_x *% 4)) +% (y *% 1024);
            if (transparent and (v_index == 2)) {
                self.buffers.buffer[@intCast(o)] = 0;
                self.buffers.buffer[@as(usize, @intCast(o +% 1))] = 0;
                self.buffers.buffer[@as(usize, @intCast(o +% 2))] = 0;
                self.buffers.buffer[@as(usize, @intCast(o +% 3))] = 0;
            } else {
                self.buffers.buffer[@intCast(o)] = CLAMP[@as(usize, @intCast((b +% modif) & 1023))];
                self.buffers.buffer[@as(usize, @intCast(o +% 1))] = CLAMP[@as(usize, @intCast((g +% modif) & 1023))];
                self.buffers.buffer[@as(usize, @intCast(o +% 2))] = CLAMP[@as(usize, @intCast((r +% modif) & 1023))];
                self.buffers.buffer[@as(usize, @intCast(o +% 3))] = 255;
            }
            i +%= 1;
        }
        return;
    }

    fn fromAlphasToBuffer(self: *Decoder) void {
        var bi: u32 = 0;
        var alpha: u64 = 0;
        var a0: u32 = 0;
        var multiplier: u32 = 0;
        var v_which: u32 = 0;
        var v_offset: u32 = 0;
        var y: u32 = 0;
        var v_x: u32 = 0;
        var shift: u32 = 0;
        var delta: u32 = 0;
        var o: u32 = 0;
        while (bi < self.state.num_buffered_blocks) {
            alpha = self.buffers.colors[0][@intCast(bi)];
            a0 = @as(u32, @truncate(alpha >> 56));
            multiplier = @as(u32, @truncate((alpha >> 52) & 15));
            v_which = @as(u32, @truncate((alpha >> 48) & 15));
            v_offset = 16 *% bi;
            y = 0;
            while (y < 4) {
                v_x = 0;
                while (v_x < 4) {
                    shift = (((v_x ^ 3) *% 4) | (y ^ 3)) *% 3;
                    delta = multiplier *% ALPHA_MODIFIERS[@intCast(v_which)][@as(usize, @intCast(7 & (alpha >> @intCast(shift))))];
                    o = (v_offset +% (v_x *% 4)) +% (y *% 1024);
                    self.buffers.buffer[@as(usize, @intCast(o +% 3))] = CLAMP[@as(usize, @intCast((a0 +% delta) & 1023))];
                    v_x +%= 1;
                }
                y +%= 1;
            }
            bi +%= 1;
        }
        return;
    }

    fn fromColorsToBufferR11u(self: *Decoder) void {
        self.fromColorsToBufferUnsigned(1, 2, 0);
        return;
    }

    fn fromColorsToBufferR11s(self: *Decoder) void {
        self.fromColorsToBufferSigned(1, 2, 0);
        return;
    }

    fn fromColorsToBufferRg11u(self: *Decoder) void {
        self.fromColorsToBufferUnsigned(0, 8, 4);
        self.fromColorsToBufferUnsigned(1, 8, 2);
        return;
    }

    fn fromColorsToBufferRg11s(self: *Decoder) void {
        self.fromColorsToBufferSigned(0, 8, 4);
        self.fromColorsToBufferSigned(1, 8, 2);
        return;
    }

    fn fromColorsToBufferUnsigned(self: *Decoder, input: u32, dst_bytes_per_pixel: u32, offset_adjustment: u32) void {
        var nbb: u32 = 0;
        var bi: u32 = 0;
        var v_color: u64 = 0;
        var c0: u32 = 0;
        var multiplier: u32 = 0;
        var v_which: u32 = 0;
        var v_offset: u32 = 0;
        var y: u32 = 0;
        var v_x: u32 = 0;
        var shift: u32 = 0;
        var delta: u32 = 0;
        var c11: u32 = 0;
        var c16: u32 = 0;
        var o: u32 = 0;
        nbb = @as(u32, @min(self.state.num_buffered_blocks, 32));
        while (bi < nbb) {
            v_color = self.buffers.colors[@intCast(input)][@intCast(bi)];
            c0 = ((@as(u32, @truncate(v_color >> 56))) *% 8) +% 4;
            multiplier = @as(u32, @truncate((v_color >> 52) & 15));
            multiplier *%= 8;
            if (multiplier == 0) {
                multiplier = 1;
            }
            v_which = @as(u32, @truncate((v_color >> 48) & 15));
            v_offset = ((4 *% dst_bytes_per_pixel) *% bi) +% offset_adjustment;
            y = 0;
            while (y < 4) {
                v_x = 0;
                while (v_x < 4) {
                    shift = (((v_x ^ 3) *% 4) | (y ^ 3)) *% 3;
                    delta = multiplier *% ALPHA_MODIFIERS[@intCast(v_which)][@as(usize, @intCast(7 & (v_color >> @intCast(shift))))];
                    c11 = c0 +% delta;
                    if (c11 >= 2147483648) {
                        c11 = 0;
                    } else if (c11 > 2047) {
                        c11 = 2047;
                    }
                    c16 = (c11 << 5) | (c11 >> 6);
                    o = (v_offset +% (v_x *% dst_bytes_per_pixel)) +% (y *% 1024);
                    self.buffers.buffer[@intCast(o)] = @as(u8, @truncate(c16));
                    self.buffers.buffer[@as(usize, @intCast(o +% 1))] = @as(u8, @truncate(c16 >> 8));
                    v_x +%= 1;
                }
                y +%= 1;
            }
            bi +%= 1;
        }
        return;
    }

    fn fromColorsToBufferSigned(self: *Decoder, input: u32, dst_bytes_per_pixel: u32, offset_adjustment: u32) void {
        var nbb: u32 = 0;
        var bi: u32 = 0;
        var v_color: u64 = 0;
        var c0: u32 = 0;
        var multiplier: u32 = 0;
        var v_which: u32 = 0;
        var v_offset: u32 = 0;
        var y: u32 = 0;
        var v_x: u32 = 0;
        var shift: u32 = 0;
        var delta: u32 = 0;
        var c11: u32 = 0;
        var c16: u32 = 0;
        var o: u32 = 0;
        nbb = @as(u32, @min(self.state.num_buffered_blocks, 32));
        while (bi < nbb) {
            v_color = self.buffers.colors[@intCast(input)][@intCast(bi)];
            c0 = (@as(u32, @truncate(v_color >> 56))) *% 8;
            if (c0 < 1024) {} else if (c0 == 1024) {
                c0 = 4294966280;
            } else {
                c0 -%= 2048;
            }
            multiplier = @as(u32, @truncate((v_color >> 52) & 15));
            multiplier *%= 8;
            if (multiplier == 0) {
                multiplier = 1;
            }
            v_which = @as(u32, @truncate((v_color >> 48) & 15));
            v_offset = ((4 *% dst_bytes_per_pixel) *% bi) +% offset_adjustment;
            y = 0;
            while (y < 4) {
                v_x = 0;
                while (v_x < 4) {
                    shift = (((v_x ^ 3) *% 4) | (y ^ 3)) *% 3;
                    delta = multiplier *% ALPHA_MODIFIERS[@intCast(v_which)][@as(usize, @intCast(7 & (v_color >> @intCast(shift))))];
                    c11 = c0 +% delta;
                    if (c11 <= 1023) {} else if (c11 < 2147483648) {
                        c11 = 1023;
                    } else if (c11 < 4294966273) {
                        c11 = 4294966273;
                    }
                    if (c11 < 2147483648) {
                        c16 = (c11 << 5) | (c11 >> 5);
                    } else {
                        c11 = 0 -% c11;
                        c16 = (c11 << 5) | (c11 >> 5);
                        c16 = 0 -% c16;
                    }
                    c16 ^= 32768;
                    o = (v_offset +% (v_x *% dst_bytes_per_pixel)) +% (y *% 1024);
                    self.buffers.buffer[@intCast(o)] = @as(u8, @truncate(c16));
                    self.buffers.buffer[@as(usize, @intCast(o +% 1))] = @as(u8, @truncate(c16 >> 8));
                    v_x +%= 1;
                }
                y +%= 1;
            }
            bi +%= 1;
        }
        return;
    }

    fn fromBufferToDst(self: *Decoder, dst: *PixelBuffer) Status {
        var src_bytes_per_pixel: u32 = 0;
        var dst_pixfmt: PixelFormat = .{};
        var dst_bits_per_pixel: u32 = 0;
        var v_dst_bytes_per_pixel: u32 = 0;
        var dst_bytes_per_row: u64 = 0;
        var tab: TableU8 = .{};
        var bi: u32 = 0;
        var rem_x: u32 = 0;
        var dy: u32 = 0;
        var v_dst: []u8 = &.{};
        var v_src: []u8 = &.{};
        var si: u32 = 0;
        var sj: u32 = 0;
        var i: u64 = 0;
        var num_src_pixels: u32 = 0;
        if (self.state.pixfmt == 536870923) {
            src_bytes_per_pixel = 2;
        } else if (self.state.pixfmt == 2164308923) {
            src_bytes_per_pixel = 8;
        } else {
            src_bytes_per_pixel = 4;
        }
        dst_pixfmt = dst.pixelFormat();
        dst_bits_per_pixel = dst_pixfmt.bitsPerPixel();
        if ((dst_bits_per_pixel & 7) != 0) {
            return Status.error_unsupported_option;
        }
        v_dst_bytes_per_pixel = dst_bits_per_pixel / 8;
        dst_bytes_per_row = @as(u64, self.state.width *% v_dst_bytes_per_pixel);
        tab = dst.plane(0);
        while (bi < self.state.num_buffered_blocks) {
            if (self.state.width <= self.state.dst_x) {
                self.state.dst_x = 0;
                self.state.dst_y +%= 4;
                if (self.state.dst_y >= self.state.height) {
                    break;
                }
                rem_x = self.state.width;
            } else {
                rem_x = self.state.width -% self.state.dst_x;
            }
            dy = 0;
            while (dy < 4) {
                if (src_bytes_per_pixel == 4) {
                    si = (1024 *% dy) +% (16 *% bi);
                    sj = (1024 *% dy) +% 1024;
                } else if (src_bytes_per_pixel < 4) {
                    si = (1024 *% dy) +% (8 *% bi);
                    sj = (1024 *% dy) +% 256;
                } else {
                    si = (1024 *% dy) +% (32 *% (bi & 31));
                    sj = (1024 *% dy) +% 1024;
                }
                if (si < sj) {
                    v_src = self.buffers.buffer[@as(usize, @intCast(si))..@as(usize, @intCast(sj))];
                }
                if ((@as(u64, src_bytes_per_pixel *% rem_x)) < v_src.len) {
                    v_src = subsliceJ(v_src, @as(u64, src_bytes_per_pixel *% rem_x));
                }
                if ((self.state.dst_y +% dy) >= self.state.height) {
                    break;
                }
                v_dst = privTableU8RowU32(tab, self.state.dst_y +% dy);
                if (dst_bytes_per_row < v_dst.len) {
                    v_dst = subsliceJ(v_dst, dst_bytes_per_row);
                }
                i = (@as(u64, self.state.dst_x)) *% (@as(u64, v_dst_bytes_per_pixel));
                if (i < v_dst.len) {
                    _ = self.state.swizzler.swizzleInterleavedFromSlice(subsliceI(v_dst, i), dst.palette(), v_src);
                }
                dy +%= 1;
            }
            num_src_pixels = (@as(u32, @truncate(v_src.len))) / src_bytes_per_pixel;
            self.state.dst_x +%= num_src_pixels;
            bi +%= (num_src_pixels +% 3) / 4;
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
        if ((a_index != 0) or (io_position != 16)) {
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
