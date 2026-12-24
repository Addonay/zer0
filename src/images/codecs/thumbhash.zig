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
const peekU16LE = base.peekU16LE;
const peekU24LE = base.peekU24LE;
const privTableU8RowU32 = base.privTableU8RowU32;
const ptrDiffU8 = base.ptrDiffU8;
const statusReprEql = base.statusReprEql;
const subsliceJ = base.subsliceJ;

pub const error_bad_header: Status = .{ .repr = "#thumbhash: bad header" };
pub const error_truncated_input: Status = .{ .repr = "#thumbhash: truncated input" };
pub const QUIRK_JUST_RAW_THUMBHASH = 1712283648;
pub const DECODER_WORKBUF_LEN_MAX_INCL_WORST_CASE = 0;
pub const QUIRKS_BASE = 1712283648;
const DIMENSIONS_FROM_DIMENSION_CODES: [8]u8 = .{ 0, 14, 18, 19, 23, 26, 27, 32 };
const CUMULATIVE_DIMENSIONS: [8]u8 = .{ 0, 0, 14, 32, 51, 74, 100, 127 };
const DIMENSION_CODES_FROM_HAS_ALPHA_AND_L_COUNT: [2][8]u8 = .{
    .{ 23, 23, 23, 23, 39, 71, 103, 119 },
    .{ 55, 55, 55, 55, 87, 119, 118, 116 },
};
const FROM_4_BITS_TO_PLUS_MINUS_1_00: [16]u16 = .{ 49152, 51337, 53521, 55706, 57890, 60075, 62259, 64444, 1092, 3277, 5461, 7646, 9830, 12015, 14199, 16384 };
const FROM_4_BITS_TO_PLUS_MINUS_1_25: [16]u16 = .{ 45056, 47787, 50517, 53248, 55979, 58709, 61440, 64171, 1365, 4096, 6827, 9557, 12288, 15019, 17749, 20480 };
const COSINES: [159][6]u16 = .{
    .{ 16281, 15973, 15465, 14761, 13873, 12810 },
    .{ 15465, 12810, 8717, 3646, 63702, 58427 },
    .{ 13873, 7109, 63702, 55321, 50071, 49563 },
    .{ 11585, 0, 53951, 49152, 53951, 0 },
    .{ 8717, 58427, 49255, 55321, 5411, 15973 },
    .{ 5411, 52726, 51663, 3646, 16281, 7109 },
    .{ 1834, 49563, 60125, 14761, 8717, 52726 },
    .{ 63702, 49563, 5411, 14761, 56819, 52726 },
    .{ 60125, 52726, 13873, 3646, 49255, 7109 },
    .{ 56819, 58427, 16281, 55321, 60125, 15973 },
    .{ 53951, 0, 11585, 49152, 11585, 0 },
    .{ 51663, 7109, 1834, 55321, 15465, 49563 },
    .{ 50071, 12810, 56819, 3646, 1834, 58427 },
    .{ 49255, 15973, 50071, 14761, 51663, 12810 },
    .{ 16322, 16135, 15826, 15396, 14849, 14189 },
    .{ 15826, 14189, 11585, 8192, 4240, 0 },
    .{ 14849, 10531, 4240, 62691, 56139, 51347 },
    .{ 13421, 5604, 61296, 52985, 49214, 51347 },
    .{ 11585, 0, 53951, 49152, 53951, 0 },
    .{ 9397, 59932, 49710, 52985, 1428, 14189 },
    .{ 6924, 55005, 49710, 62691, 13421, 14189 },
    .{ 4240, 51347, 53951, 8192, 15826, 0 },
    .{ 1428, 49401, 61296, 15396, 6924, 51347 },
    .{ 64108, 49401, 4240, 15396, 58612, 51347 },
    .{ 61296, 51347, 11585, 8192, 49710, 0 },
    .{ 58612, 55005, 15826, 62691, 52115, 14189 },
    .{ 56139, 59932, 15826, 52985, 64108, 14189 },
    .{ 53951, 0, 11585, 49152, 11585, 0 },
    .{ 52115, 5604, 4240, 52985, 16322, 51347 },
    .{ 50687, 10531, 61296, 62691, 9397, 51347 },
    .{ 49710, 14189, 53951, 8192, 61296, 0 },
    .{ 49214, 16135, 49710, 15396, 50687, 14189 },
    .{ 16328, 16161, 15883, 15496, 15004, 14409 },
    .{ 15883, 14409, 12054, 8961, 5320, 1353 },
    .{ 15004, 11097, 5320, 64183, 57738, 52607 },
    .{ 13716, 6581, 62839, 54439, 49653, 50040 },
    .{ 12054, 1353, 55473, 49375, 51820, 61514 },
    .{ 10063, 61514, 50532, 51127, 62839, 11097 },
    .{ 7798, 56575, 49208, 58955, 10063, 16161 },
    .{ 5320, 52607, 51820, 4022, 16328, 6581 },
    .{ 2697, 50040, 57738, 12929, 12054, 56575 },
    .{ 0, 49152, 0, 16384, 0, 49152 },
    .{ 62839, 50040, 7798, 12929, 53482, 56575 },
    .{ 60216, 52607, 13716, 4022, 49208, 6581 },
    .{ 57738, 56575, 16328, 58955, 55473, 16161 },
    .{ 55473, 61514, 15004, 51127, 2697, 11097 },
    .{ 53482, 1353, 10063, 49375, 13716, 61514 },
    .{ 51820, 6581, 2697, 54439, 15883, 50040 },
    .{ 50532, 11097, 60216, 64183, 7798, 52607 },
    .{ 49653, 14409, 53482, 8961, 60216, 1353 },
    .{ 49208, 16161, 49653, 15496, 50532, 14409 },
    .{ 16346, 16231, 16041, 15776, 15438, 15028 },
    .{ 16041, 15028, 13385, 11183, 8513, 5487 },
    .{ 15438, 12709, 8513, 3333, 63305, 57998 },
    .{ 14547, 9448, 2231, 60049, 53562, 49760 },
    .{ 13385, 5487, 61116, 52827, 49190, 51537 },
    .{ 11974, 1118, 55196, 49305, 52151, 62203 },
    .{ 10340, 62203, 50989, 50508, 61116, 9448 },
    .{ 8513, 57998, 49190, 56088, 6527, 16231 },
    .{ 6527, 54353, 50098, 64418, 14547, 12709 },
    .{ 4420, 51537, 53562, 7538, 16041, 1118 },
    .{ 2231, 49760, 59009, 13999, 10340, 54353 },
    .{ 0, 49152, 0, 16384, 0, 49152 },
    .{ 63305, 49760, 6527, 13999, 55196, 54353 },
    .{ 61116, 51537, 11974, 7538, 49495, 1118 },
    .{ 59009, 54353, 15438, 64418, 50989, 12709 },
    .{ 57023, 57998, 16346, 56088, 59009, 16231 },
    .{ 55196, 62203, 14547, 50508, 4420, 9448 },
    .{ 53562, 1118, 10340, 49305, 13385, 62203 },
    .{ 52151, 5487, 4420, 52827, 16346, 51537 },
    .{ 50989, 9448, 63305, 60049, 11974, 49760 },
    .{ 50098, 12709, 57023, 3333, 2231, 57998 },
    .{ 49495, 15028, 52151, 11183, 57023, 5487 },
    .{ 49190, 16231, 49495, 15776, 50098, 15028 },
    .{ 16354, 16265, 16116, 15908, 15642, 15319 },
    .{ 16116, 15319, 14021, 12264, 10104, 7614 },
    .{ 15642, 13484, 10104, 5810, 989, 61615 },
    .{ 14941, 10865, 4874, 63561, 57060, 52052 },
    .{ 14021, 7614, 64547, 56229, 50595, 49271 },
    .{ 12897, 3921, 58812, 51029, 49420, 54671 },
    .{ 11585, 0, 53951, 49152, 53951, 0 },
    .{ 10104, 61615, 50595, 51029, 62583, 10865 },
    .{ 8476, 57922, 49182, 56229, 6724, 16265 },
    .{ 6724, 54671, 49894, 63561, 14021, 13484 },
    .{ 4874, 52052, 52639, 5810, 16354, 3921 },
    .{ 2953, 50217, 57060, 12264, 12897, 57922 },
    .{ 989, 49271, 62583, 15908, 4874, 50217 },
    .{ 64547, 49271, 2953, 15908, 60662, 50217 },
    .{ 62583, 50217, 8476, 12264, 52639, 57922 },
    .{ 60662, 52052, 12897, 5810, 49182, 3921 },
    .{ 58812, 54671, 15642, 63561, 51515, 13484 },
    .{ 57060, 57922, 16354, 56229, 58812, 16265 },
    .{ 55432, 61615, 14941, 51029, 2953, 10865 },
    .{ 53951, 0, 11585, 49152, 11585, 0 },
    .{ 52639, 3921, 6724, 51029, 16116, 54671 },
    .{ 51515, 7614, 989, 56229, 14941, 49271 },
    .{ 50595, 10865, 60662, 63561, 8476, 52052 },
    .{ 49894, 13484, 55432, 5810, 64547, 61615 },
    .{ 49420, 15319, 51515, 12264, 55432, 7614 },
    .{ 49182, 16265, 49420, 15908, 49894, 15319 },
    .{ 16356, 16273, 16135, 15942, 15696, 15396 },
    .{ 16135, 15396, 14189, 12551, 10531, 8192 },
    .{ 15696, 13689, 10531, 6489, 1902, 62691 },
    .{ 15044, 11243, 5604, 64583, 58183, 52985 },
    .{ 14189, 8192, 0, 57344, 51347, 49152 },
    .{ 13142, 4699, 59932, 51847, 49180, 52985 },
    .{ 11917, 953, 55005, 49263, 52394, 62691 },
    .{ 10531, 62691, 51347, 50140, 59932, 8192 },
    .{ 9003, 59047, 49401, 54293, 3778, 15396 },
    .{ 7353, 55752, 49401, 60837, 11917, 15396 },
    .{ 5604, 52985, 51347, 2845, 16135, 8192 },
    .{ 3778, 50895, 55005, 9784, 15044, 62691 },
    .{ 1902, 49594, 59932, 14641, 9003, 52985 },
    .{ 0, 49152, 0, 16384, 0, 49152 },
    .{ 63634, 49594, 5604, 14641, 56533, 52985 },
    .{ 61758, 50895, 10531, 9784, 50492, 62691 },
    .{ 59932, 52985, 14189, 2845, 49401, 8192 },
    .{ 58183, 55752, 16135, 60837, 53619, 15396 },
    .{ 56533, 59047, 16135, 54293, 61758, 15396 },
    .{ 55005, 62691, 14189, 50140, 5604, 8192 },
    .{ 53619, 953, 10531, 49263, 13142, 62691 },
    .{ 52394, 4699, 5604, 51847, 16356, 52985 },
    .{ 51347, 8192, 0, 57344, 14189, 49152 },
    .{ 50492, 11243, 59932, 64583, 7353, 52985 },
    .{ 49840, 13689, 55005, 6489, 63634, 62691 },
    .{ 49401, 15396, 51347, 12551, 55005, 8192 },
    .{ 49180, 16273, 49401, 15942, 49840, 15396 },
    .{ 16364, 16305, 16207, 16069, 15893, 15679 },
    .{ 16207, 15679, 14811, 13623, 12140, 10394 },
    .{ 15893, 14449, 12140, 9102, 5520, 1606 },
    .{ 15426, 12665, 8423, 3196, 63132, 57813 },
    .{ 14811, 10394, 3981, 62340, 55776, 51087 },
    .{ 14053, 7723, 64732, 56434, 50725, 49231 },
    .{ 13160, 4756, 60016, 51913, 49172, 52871 },
    .{ 12140, 1606, 55776, 49467, 51483, 60780 },
    .{ 11003, 63930, 52376, 49467, 57113, 4756 },
    .{ 9760, 60780, 50110, 51913, 64732, 12665 },
    .{ 8423, 57813, 49172, 56434, 7005, 16305 },
    .{ 7005, 55142, 49643, 62340, 13160, 14449 },
    .{ 5520, 52871, 51483, 3196, 16207, 7723 },
    .{ 3981, 51087, 54533, 9102, 15426, 63930 },
    .{ 2404, 49857, 58531, 13623, 11003, 55142 },
    .{ 804, 49231, 63132, 16069, 3981, 49857 },
    .{ 64732, 49231, 2404, 16069, 61555, 49857 },
    .{ 63132, 49857, 7005, 13623, 54533, 55142 },
    .{ 61555, 51087, 11003, 9102, 50110, 63930 },
    .{ 60016, 52871, 14053, 3196, 49329, 7723 },
    .{ 58531, 55142, 15893, 62340, 52376, 14449 },
    .{ 57113, 57813, 16364, 56434, 58531, 16305 },
    .{ 55776, 60780, 15426, 51913, 804, 12665 },
    .{ 54533, 63930, 13160, 49467, 8423, 4756 },
    .{ 53396, 1606, 9760, 49467, 14053, 60780 },
    .{ 52376, 4756, 5520, 51913, 16364, 52871 },
    .{ 51483, 7723, 804, 56434, 14811, 49231 },
    .{ 50725, 10394, 61555, 62340, 9760, 51087 },
    .{ 50110, 12665, 57113, 3196, 2404, 57813 },
    .{ 49643, 14449, 53396, 9102, 60016, 1606 },
    .{ 49329, 15679, 50725, 13623, 53396, 10394 },
    .{ 49172, 16305, 49329, 16069, 49643, 15679 },
};

pub const Decoder = struct {
    state: struct {
        magic: u32 = 0,
        active_coroutine: u32 = 0,
        pixfmt: u32 = 0,
        w_dimension_code: u8 = 0,
        h_dimension_code: u8 = 0,
        call_sequence: u8 = 0,
        frame_config_io_position: u8 = 0,
        l_dc: u64 = 0,
        p_dc: u64 = 0,
        q_dc: u64 = 0,
        dc: u64 = 0,
        quirk_just_raw_thumbhash: bool = false,
        l_scale: u8 = 0,
        p_scale: u8 = 0,
        q_scale: u8 = 0,
        scale: u8 = 0,
        has_alpha: u8 = 0,
        l_count: u8 = 0,
        is_landscape: u8 = 0,
        lx: u32 = 0,
        ly: u32 = 0,
        swizzler: PixelSwizzler = .{},
        p_decode_image_config: u32 = 0,
        p_do_decode_image_config: u32 = 0,
        p_decode_frame_config: u32 = 0,
        p_do_decode_frame_config: u32 = 0,
        p_decode_frame: u32 = 0,
        p_do_decode_frame: u32 = 0,
        p_from_src_to_coeffs: u32 = 0,
    } = .{},
    buffers: struct {
        lac: [32]u32 = @splat(0),
        pac: [8]u32 = @splat(0),
        qac: [8]u32 = @splat(0),
        aac: [16]u32 = @splat(0),
        pixels: [32][128]u8 = @splat(@splat(0)),
        s_do_decode_image_config: struct {
            scratch: u64 = 0,
        } = .{},
        s_from_src_to_coeffs: struct {
            cy: u32 = 0,
            cx: u32 = 0,
            i: u32 = 0,
            has_bits: bool = false,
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
        if ((self.state.magic != MAGIC_OK) and (self.state.magic != MAGIC_DISABLED)) {
            return 0;
        }
        if ((key == 1712283648) and self.state.quirk_just_raw_thumbhash) {
            return 1;
        }
        return 0;
    }

    pub fn setQuirkU64(self: *Decoder, key: u32, value: u64) Status {
        if (self.state.magic != MAGIC_OK) {
            return if (self.state.magic == MAGIC_DISABLED) Status.error_disabled_by_previous_error else Status.error_initialize_not_called;
        }
        if (key == 1712283648) {
            self.state.quirk_just_raw_thumbhash = value > 0;
            return Status.ok;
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
        var t_2: u32 = 0;
        var t_3: u32 = 0;
        var status: Status = Status.ok;
        var c32: u32 = 0;
        var swap: u8 = 0;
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
                if (!self.state.quirk_just_raw_thumbhash) continue :sw 1002 else continue :sw 1003;
            },
            1 => {
                if (ptrDiffU8(src_end, src_ptr) >= 3) continue :sw 1004 else continue :sw 1006;
            },
            2 => {
                while (true) {
                    if (src_ptr == src_end) {
                        status = Status.suspension_short_read;
                        continue :sw 1007;
                    }
                    const scratch: *u64 = &self.buffers.s_do_decode_image_config.scratch;
                    var num_bits_0: u32 = @as(u32, @truncate(scratch.* >> 56));
                    scratch.* <<= 8;
                    scratch.* >>= 8;
                    scratch.* |= (@as(u64, src_ptr[0])) << @intCast(num_bits_0);
                    src_ptr += 1;
                    if (num_bits_0 == 16) {
                        t_0 = @as(u32, @truncate(scratch.*));
                        break;
                    }
                    num_bits_0 +%= 8;
                    scratch.* |= (@as(u64, num_bits_0)) << 56;
                }
                continue :sw 1005;
            },
            3 => {
                if (ptrDiffU8(src_end, src_ptr) >= 3) continue :sw 1008 else continue :sw 1010;
            },
            4 => {
                while (true) {
                    if (src_ptr == src_end) {
                        status = Status.suspension_short_read;
                        continue :sw 1007;
                    }
                    const scratch_1: *u64 = &self.buffers.s_do_decode_image_config.scratch;
                    var num_bits_1: u32 = @as(u32, @truncate(scratch_1.* >> 56));
                    scratch_1.* <<= 8;
                    scratch_1.* >>= 8;
                    scratch_1.* |= (@as(u64, src_ptr[0])) << @intCast(num_bits_1);
                    src_ptr += 1;
                    if (num_bits_1 == 16) {
                        t_1 = @as(u32, @truncate(scratch_1.*));
                        break;
                    }
                    num_bits_1 +%= 8;
                    scratch_1.* |= (@as(u64, num_bits_1)) << 56;
                }
                continue :sw 1009;
            },
            5 => {
                if (ptrDiffU8(src_end, src_ptr) >= 2) continue :sw 1011 else continue :sw 1013;
            },
            6 => {
                while (true) {
                    if (src_ptr == src_end) {
                        status = Status.suspension_short_read;
                        continue :sw 1007;
                    }
                    const scratch_2: *u64 = &self.buffers.s_do_decode_image_config.scratch;
                    var num_bits_2: u32 = @as(u32, @truncate(scratch_2.* >> 56));
                    scratch_2.* <<= 8;
                    scratch_2.* >>= 8;
                    scratch_2.* |= (@as(u64, src_ptr[0])) << @intCast(num_bits_2);
                    src_ptr += 1;
                    if (num_bits_2 == 8) {
                        t_2 = @as(u32, @truncate(scratch_2.*));
                        break;
                    }
                    num_bits_2 +%= 8;
                    scratch_2.* |= (@as(u64, num_bits_2)) << 56;
                }
                continue :sw 1012;
            },
            7 => {
                if (src_ptr == src_end) {
                    status = Status.suspension_short_read;
                    continue :sw 1007;
                }
                t_3 = @as(u32, src_ptr[0]);
                src_ptr += 1;
                c32 = t_3;
                self.state.dc = (@as(u64, c32 & 15)) << 42;
                self.state.scale = @as(u8, @truncate((c32 >> 4) & 15));
                self.state.frame_config_io_position = 9;
                continue :sw 1015;
            },
            1001 => {
                src.meta.ri = byteDistance(src_ptr, src.data.ptr);
                return status;
            },
            1002 => {
                resume_point = 1;
                continue :sw 1;
            },
            1003 => {
                resume_point = 3;
                continue :sw 3;
            },
            1004 => {
                {
                    t_0 = peekU24LE(src_ptr);
                    src_ptr += 3;
                }
                continue :sw 1005;
            },
            1005 => {
                c32 = t_0;
                if (c32 != 16694979) {
                    status = error_bad_header;
                    continue :sw 1001;
                }
                continue :sw 1003;
            },
            1006 => {
                self.buffers.s_do_decode_image_config.scratch = 0;
                resume_point = 2;
                continue :sw 2;
            },
            1007 => {
                self.state.p_do_decode_image_config = if (status.isSuspension()) resume_point else 0;
                continue :sw 1001;
            },
            1008 => {
                {
                    t_1 = peekU24LE(src_ptr);
                    src_ptr += 3;
                }
                continue :sw 1009;
            },
            1009 => {
                c32 = t_1;
                self.state.l_dc = (@as(u64, c32 & 63)) *% 136339441844224;
                self.state.p_dc = ((@as(u64, (c32 >> 6) & 63)) *% 272678883688448) -% 8589384836186112;
                self.state.q_dc = ((@as(u64, (c32 >> 12) & 63)) *% 272678883688448) -% 8589384836186112;
                self.state.l_scale = @as(u8, @truncate((c32 >> 18) & 31));
                self.state.has_alpha = @as(u8, @truncate((c32 >> 23) & 1));
                resume_point = 5;
                continue :sw 5;
            },
            1010 => {
                self.buffers.s_do_decode_image_config.scratch = 0;
                resume_point = 4;
                continue :sw 4;
            },
            1011 => {
                {
                    t_2 = @as(u32, peekU16LE(src_ptr));
                    src_ptr += 2;
                }
                continue :sw 1012;
            },
            1012 => {
                c32 = t_2;
                self.state.l_count = @as(u8, @truncate(c32 & 7));
                self.state.p_scale = @as(u8, @truncate((c32 >> 3) & 63));
                self.state.q_scale = @as(u8, @truncate((c32 >> 9) & 63));
                self.state.is_landscape = @as(u8, @truncate((c32 >> 15) & 1));
                self.state.w_dimension_code = @as(u8, @truncate(@as(u32, @as(u8, @bitCast(@as(i8, @truncate(@as(i32, DIMENSION_CODES_FROM_HAS_ALPHA_AND_L_COUNT[@intCast(self.state.has_alpha)][@intCast(self.state.l_count)]) >> 4))))) & 7));
                self.state.h_dimension_code = @as(u8, @truncate(@as(u32, DIMENSION_CODES_FROM_HAS_ALPHA_AND_L_COUNT[@intCast(self.state.has_alpha)][@intCast(self.state.l_count)]) & 7));
                if (@as(u32, self.state.is_landscape) != 0) {
                    swap = self.state.w_dimension_code;
                    self.state.w_dimension_code = self.state.h_dimension_code;
                    self.state.h_dimension_code = swap;
                }
                if (@as(u32, self.state.is_landscape) != 0) {
                    self.state.lx = @as(u32, @as(u8, @truncate(7 -% @as(u32, @as(u8, @truncate(2 *% @as(u32, self.state.has_alpha)))))));
                    self.state.ly = @as(u32, @as(u8, @max(self.state.l_count, 3)));
                } else {
                    self.state.lx = @as(u32, @as(u8, @max(self.state.l_count, 3)));
                    self.state.ly = @as(u32, @as(u8, @truncate(7 -% @as(u32, @as(u8, @truncate(2 *% @as(u32, self.state.has_alpha)))))));
                }
                self.state.frame_config_io_position = 8;
                if (@as(u32, self.state.has_alpha) != 0) continue :sw 1014 else continue :sw 1015;
            },
            1013 => {
                self.buffers.s_do_decode_image_config.scratch = 0;
                resume_point = 6;
                continue :sw 6;
            },
            1014 => {
                resume_point = 7;
                continue :sw 7;
            },
            1015 => {
                if (self.state.quirk_just_raw_thumbhash) {
                    self.state.frame_config_io_position -%= 3;
                }
                self.state.pixfmt = 2415954056;
                if (@as(u32, self.state.has_alpha) != 0) {
                    self.state.pixfmt = 2164295816;
                }
                if (dst != null) {
                    dst.?.set(self.state.pixfmt, 0, @as(u32, DIMENSIONS_FROM_DIMENSION_CODES[@intCast(self.state.w_dimension_code)]), @as(u32, DIMENSIONS_FROM_DIMENSION_CODES[@intCast(self.state.h_dimension_code)]), @as(u64, self.state.frame_config_io_position), @as(u32, self.state.has_alpha) == 0);
                }
                self.state.call_sequence = 32;
                self.state.p_do_decode_image_config = 0;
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
                    dst.?.set(makeRectIeU32(0, 0, @as(u32, DIMENSIONS_FROM_DIMENSION_CODES[@intCast(self.state.w_dimension_code)]), @as(u32, DIMENSIONS_FROM_DIMENSION_CODES[@intCast(self.state.h_dimension_code)])), 0, 0, @as(u64, self.state.frame_config_io_position), 0, @as(u32, self.state.has_alpha) == 0, false, pixfmt.defaultBackgroundColor());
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
                    if ((@as(u64, self.state.frame_config_io_position)) != (src.meta.pos +| (byteDistance(src_ptr, src_base)))) {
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
        var v_status: Status = Status.ok;
        var resume_point: u32 = self.state.p_do_decode_frame;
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
                status = self.fromSrcToCoeffs(src);
                if (!status.isOk()) {
                    continue :sw 1007;
                }
                self.fromCoeffsToPixels();
                v_status = self.fromPixelsToDst(dst);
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
                resume_point = 2;
                continue :sw 2;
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
                continue :sw 1009;
            },
            1008 => {
                self.state.p_do_decode_frame = 0;
                continue :sw 1009;
            },
            1009 => return status,
            else => unreachable,
        }
    }

    fn fromSrcToCoeffs(self: *Decoder, src: *IoBuffer) Status {
        var t_0: u8 = 0;
        var t_1: u8 = 0;
        var t_2: u8 = 0;
        var t_3: u8 = 0;
        var status: Status = Status.ok;
        var c8: u8 = 0;
        var cy: u32 = 0;
        var cx: u32 = 0;
        var i: u32 = 0;
        var has_bits: bool = false;
        var src_ptr: [*]const u8 = emptyConstPtr(u8);
        var src_base: [*]const u8 = emptyConstPtr(u8);
        var src_start: [*]const u8 = emptyConstPtr(u8);
        var src_end: [*]const u8 = emptyConstPtr(u8);
        src_base = src.data.ptr;
        src_start = src_base + src.meta.ri;
        src_ptr = src_start;
        src_end = src_base + src.meta.wi;
        var resume_point: u32 = self.state.p_from_src_to_coeffs;
        if (resume_point != 0) {
            cy = self.buffers.s_from_src_to_coeffs.cy;
            cx = self.buffers.s_from_src_to_coeffs.cx;
            i = self.buffers.s_from_src_to_coeffs.i;
            has_bits = self.buffers.s_from_src_to_coeffs.has_bits;
        }
        sw: switch (resume_point) {
            0 => {
                i = 0;
                cy = 0;
                continue :sw 1002;
            },
            1 => {
                if (src_ptr == src_end) {
                    status = Status.suspension_short_read;
                    continue :sw 1010;
                }
                t_0 = src_ptr[0];
                src_ptr += 1;
                c8 = t_0;
                continue :sw 1008;
            },
            2 => {
                if (src_ptr == src_end) {
                    status = Status.suspension_short_read;
                    continue :sw 1010;
                }
                t_1 = src_ptr[0];
                src_ptr += 1;
                c8 = t_1;
                continue :sw 1015;
            },
            3 => {
                if (src_ptr == src_end) {
                    status = Status.suspension_short_read;
                    continue :sw 1010;
                }
                t_2 = src_ptr[0];
                src_ptr += 1;
                c8 = t_2;
                continue :sw 1021;
            },
            4 => {
                if (src_ptr == src_end) {
                    status = Status.suspension_short_read;
                    continue :sw 1010;
                }
                t_3 = src_ptr[0];
                src_ptr += 1;
                c8 = t_3;
                continue :sw 1028;
            },
            1001 => {
                i = 0;
                cx = 0;
                continue :sw 1012;
            },
            1002 => {
                if (cy < self.state.ly) continue :sw 1003 else continue :sw 1001;
            },
            1003 => {
                cx = 0;
                if (cy == 0) {
                    cx = 1;
                }
                continue :sw 1005;
            },
            1004 => {
                cy +%= 1;
                continue :sw 1002;
            },
            1005 => {
                if ((cx *% self.state.ly) < (self.state.lx *% (self.state.ly -% cy))) continue :sw 1006 else continue :sw 1004;
            },
            1006 => {
                if (has_bits) continue :sw 1007 else continue :sw 1009;
            },
            1007 => {
                {
                    has_bits = false;
                    c8 >>= 4;
                }
                continue :sw 1008;
            },
            1008 => {
                self.buffers.lac[@as(usize, @intCast(i & 31))] = ((@as(u32, self.state.l_scale)) *% 126) *% (@as(u32, @bitCast(@as(i32, @as(i16, @bitCast(FROM_4_BITS_TO_PLUS_MINUS_1_00[@as(usize, @intCast(@as(u8, @truncate(@as(u32, c8) & 15))))]))))));
                i +%= 1;
                cx +%= 1;
                continue :sw 1005;
            },
            1009 => {
                has_bits = true;
                resume_point = 1;
                continue :sw 1;
            },
            1010 => {
                self.state.p_from_src_to_coeffs = if (status.isSuspension()) resume_point else 0;
                self.buffers.s_from_src_to_coeffs.cy = cy;
                self.buffers.s_from_src_to_coeffs.cx = cx;
                self.buffers.s_from_src_to_coeffs.i = i;
                self.buffers.s_from_src_to_coeffs.has_bits = has_bits;
                continue :sw 1030;
            },
            1011 => {
                i = 0;
                cx = 0;
                continue :sw 1018;
            },
            1012 => {
                if (cx < 5) continue :sw 1013 else continue :sw 1011;
            },
            1013 => {
                if (has_bits) continue :sw 1014 else continue :sw 1016;
            },
            1014 => {
                {
                    has_bits = false;
                    c8 >>= 4;
                }
                continue :sw 1015;
            },
            1015 => {
                self.buffers.pac[@as(usize, @intCast(i & 7))] = ((@as(u32, self.state.p_scale)) *% 62) *% (@as(u32, @bitCast(@as(i32, @as(i16, @bitCast(FROM_4_BITS_TO_PLUS_MINUS_1_25[@as(usize, @intCast(@as(u8, @truncate(@as(u32, c8) & 15))))]))))));
                i +%= 1;
                cx +%= 1;
                continue :sw 1012;
            },
            1016 => {
                has_bits = true;
                resume_point = 2;
                continue :sw 2;
            },
            1017 => {
                if (@as(u32, self.state.has_alpha) == 0) {
                    status = Status.ok;
                    continue :sw 1023;
                }
                i = 0;
                cx = 0;
                continue :sw 1025;
            },
            1018 => {
                if (cx < 5) continue :sw 1019 else continue :sw 1017;
            },
            1019 => {
                if (has_bits) continue :sw 1020 else continue :sw 1022;
            },
            1020 => {
                {
                    has_bits = false;
                    c8 >>= 4;
                }
                continue :sw 1021;
            },
            1021 => {
                self.buffers.qac[@as(usize, @intCast(i & 7))] = ((@as(u32, self.state.q_scale)) *% 62) *% (@as(u32, @bitCast(@as(i32, @as(i16, @bitCast(FROM_4_BITS_TO_PLUS_MINUS_1_25[@as(usize, @intCast(@as(u8, @truncate(@as(u32, c8) & 15))))]))))));
                i +%= 1;
                cx +%= 1;
                continue :sw 1018;
            },
            1022 => {
                has_bits = true;
                resume_point = 3;
                continue :sw 3;
            },
            1023 => {
                self.state.p_from_src_to_coeffs = 0;
                continue :sw 1030;
            },
            1025 => {
                if (cx < 14) continue :sw 1026 else continue :sw 1023;
            },
            1026 => {
                if (has_bits) continue :sw 1027 else continue :sw 1029;
            },
            1027 => {
                {
                    has_bits = false;
                    c8 >>= 4;
                }
                continue :sw 1028;
            },
            1028 => {
                self.buffers.aac[@as(usize, @intCast(i & 15))] = ((@as(u32, self.state.scale)) *% 2) *% (@as(u32, @bitCast(@as(i32, @as(i16, @bitCast(FROM_4_BITS_TO_PLUS_MINUS_1_00[@as(usize, @intCast(@as(u8, @truncate(@as(u32, c8) & 15))))]))))));
                i +%= 1;
                cx +%= 1;
                continue :sw 1025;
            },
            1029 => {
                has_bits = true;
                resume_point = 4;
                continue :sw 4;
            },
            1030 => {
                src.meta.ri = byteDistance(src_ptr, src.data.ptr);
                return status;
            },
            else => unreachable,
        }
    }

    fn fromCoeffsToPixels(self: *Decoder) void {
        var v_h: u32 = 0;
        var v_w: u32 = 0;
        var fy: [8]u32 = @splat(0);
        var fx: [8]u32 = @splat(0);
        var cosines_base_y: u32 = 0;
        var cosines_base_x: u32 = 0;
        var y: u32 = 0;
        var v_x: u32 = 0;
        var f: u32 = 0;
        var v_l: u64 = 0;
        var p: u64 = 0;
        var v_q: u64 = 0;
        var v_b: u64 = 0;
        var v_g: u64 = 0;
        var v_r: u64 = 0;
        var v_a: u64 = 0;
        var i: u32 = 0;
        var cy: u32 = 0;
        var cx: u32 = 0;
        v_h = @as(u32, DIMENSIONS_FROM_DIMENSION_CODES[@intCast(self.state.h_dimension_code)]);
        v_w = @as(u32, DIMENSIONS_FROM_DIMENSION_CODES[@intCast(self.state.w_dimension_code)]);
        fy[0] = 16384;
        fx[0] = 16384;
        v_a = 255;
        y = 0;
        while (y < v_h) {
            cosines_base_y = @as(u32, CUMULATIVE_DIMENSIONS[@intCast(self.state.h_dimension_code)]);
            fy[1] = @as(u32, @bitCast(@as(i32, @as(i16, @bitCast(COSINES[@as(usize, @intCast(cosines_base_y +% y))][0])))));
            fy[2] = @as(u32, @bitCast(@as(i32, @as(i16, @bitCast(COSINES[@as(usize, @intCast(cosines_base_y +% y))][1])))));
            fy[3] = @as(u32, @bitCast(@as(i32, @as(i16, @bitCast(COSINES[@as(usize, @intCast(cosines_base_y +% y))][2])))));
            fy[4] = @as(u32, @bitCast(@as(i32, @as(i16, @bitCast(COSINES[@as(usize, @intCast(cosines_base_y +% y))][3])))));
            fy[5] = @as(u32, @bitCast(@as(i32, @as(i16, @bitCast(COSINES[@as(usize, @intCast(cosines_base_y +% y))][4])))));
            fy[6] = @as(u32, @bitCast(@as(i32, @as(i16, @bitCast(COSINES[@as(usize, @intCast(cosines_base_y +% y))][5])))));
            v_x = 0;
            while (v_x < v_w) {
                cosines_base_x = @as(u32, CUMULATIVE_DIMENSIONS[@intCast(self.state.w_dimension_code)]);
                fx[1] = @as(u32, @bitCast(@as(i32, @as(i16, @bitCast(COSINES[@as(usize, @intCast(cosines_base_x +% v_x))][0])))));
                fx[2] = @as(u32, @bitCast(@as(i32, @as(i16, @bitCast(COSINES[@as(usize, @intCast(cosines_base_x +% v_x))][1])))));
                fx[3] = @as(u32, @bitCast(@as(i32, @as(i16, @bitCast(COSINES[@as(usize, @intCast(cosines_base_x +% v_x))][2])))));
                fx[4] = @as(u32, @bitCast(@as(i32, @as(i16, @bitCast(COSINES[@as(usize, @intCast(cosines_base_x +% v_x))][3])))));
                fx[5] = @as(u32, @bitCast(@as(i32, @as(i16, @bitCast(COSINES[@as(usize, @intCast(cosines_base_x +% v_x))][4])))));
                fx[6] = @as(u32, @bitCast(@as(i32, @as(i16, @bitCast(COSINES[@as(usize, @intCast(cosines_base_x +% v_x))][5])))));
                v_l = self.state.l_dc;
                i = 0;
                cy = 0;
                while (cy < self.state.ly) {
                    cx = 0;
                    if (cy == 0) {
                        cx = 1;
                    }
                    while ((cx *% self.state.ly) < (self.state.lx *% (self.state.ly -% cy))) {
                        f = fx[@as(usize, @intCast(cx & 7))] *% fy[@as(usize, @intCast(cy & 7))];
                        v_l +%= (@as(u64, @bitCast(@as(i64, @as(i32, @bitCast(f)))))) *% (@as(u64, @bitCast(@as(i64, @as(i32, @bitCast(self.buffers.lac[@as(usize, @intCast(i & 31))]))))));
                        i +%= 1;
                        cx +%= 1;
                    }
                    cy +%= 1;
                }
                p = self.state.p_dc;
                v_q = self.state.q_dc;
                i = 0;
                cy = 0;
                while (cy < 3) {
                    cx = 0;
                    if (cy == 0) {
                        cx = 1;
                    }
                    while (cx < (3 -% cy)) {
                        f = fx[@intCast(cx)] *% fy[@intCast(cy)];
                        p +%= (@as(u64, @bitCast(@as(i64, @as(i32, @bitCast(f)))))) *% (@as(u64, @bitCast(@as(i64, @as(i32, @bitCast(self.buffers.pac[@as(usize, @intCast(i & 7))]))))));
                        v_q +%= (@as(u64, @bitCast(@as(i64, @as(i32, @bitCast(f)))))) *% (@as(u64, @bitCast(@as(i64, @as(i32, @bitCast(self.buffers.qac[@as(usize, @intCast(i & 7))]))))));
                        i +%= 1;
                        cx +%= 1;
                    }
                    cy +%= 1;
                }
                v_b = v_l -% (@as(u64, @bitCast(@divTrunc((@as(i64, @bitCast(2 *% p))), 3))));
                v_r = @as(u64, @bitCast((@as(i64, @bitCast(((3 *% v_l) +% v_q) -% v_b))) >> 1));
                v_g = v_r -% v_q;
                if ((v_b >> 63) != 0) {
                    v_b = 0;
                } else if (v_b >= 8589384836185950) {
                    v_b = 255;
                } else {
                    v_b /= 33683862102690;
                }
                if ((v_g >> 63) != 0) {
                    v_g = 0;
                } else if (v_g >= 8589384836185950) {
                    v_g = 255;
                } else {
                    v_g /= 33683862102690;
                }
                if ((v_r >> 63) != 0) {
                    v_r = 0;
                } else if (v_r >= 8589384836185950) {
                    v_r = 255;
                } else {
                    v_r /= 33683862102690;
                }
                if (@as(u32, self.state.has_alpha) != 0) {
                    v_a = self.state.dc;
                    i = 0;
                    cy = 0;
                    while (cy < 5) {
                        cx = 0;
                        if (cy == 0) {
                            cx = 1;
                        }
                        while (cx < (5 -% cy)) {
                            f = fx[@intCast(cx)] *% fy[@intCast(cy)];
                            v_a +%= (@as(u64, @bitCast(@as(i64, @as(i32, @bitCast(f)))))) *% (@as(u64, @bitCast(@as(i64, @as(i32, @bitCast(self.buffers.aac[@as(usize, @intCast(i & 15))]))))));
                            i +%= 1;
                            cx +%= 1;
                        }
                        cy +%= 1;
                    }
                    if ((v_a >> 63) != 0) {
                        v_a = 0;
                    } else if (v_a >= 65970697666500) {
                        v_a = 255;
                    } else {
                        v_a /= 258708618300;
                    }
                }
                self.buffers.pixels[@intCast(y)][@as(usize, @intCast(4 *% v_x))] = @as(u8, @truncate(v_b));
                self.buffers.pixels[@intCast(y)][@as(usize, @intCast((4 *% v_x) +% 1))] = @as(u8, @truncate(v_g));
                self.buffers.pixels[@intCast(y)][@as(usize, @intCast((4 *% v_x) +% 2))] = @as(u8, @truncate(v_r));
                self.buffers.pixels[@intCast(y)][@as(usize, @intCast((4 *% v_x) +% 3))] = @as(u8, @truncate(v_a));
                v_x +%= 1;
            }
            y +%= 1;
        }
        return;
    }

    fn fromPixelsToDst(self: *Decoder, dst: *PixelBuffer) Status {
        var v_h: u32 = 0;
        var v_w: u32 = 0;
        var dst_pixfmt: PixelFormat = .{};
        var dst_bits_per_pixel: u32 = 0;
        var v_dst_bytes_per_pixel: u32 = 0;
        var dst_bytes_per_row: u64 = 0;
        var tab: TableU8 = .{};
        var y: u32 = 0;
        var v_dst: []u8 = &.{};
        var v_src: []u8 = &.{};
        v_h = @as(u32, DIMENSIONS_FROM_DIMENSION_CODES[@intCast(self.state.h_dimension_code)]);
        v_w = @as(u32, DIMENSIONS_FROM_DIMENSION_CODES[@intCast(self.state.w_dimension_code)]);
        dst_pixfmt = dst.pixelFormat();
        dst_bits_per_pixel = dst_pixfmt.bitsPerPixel();
        if ((dst_bits_per_pixel & 7) != 0) {
            return Status.error_unsupported_option;
        }
        v_dst_bytes_per_pixel = dst_bits_per_pixel / 8;
        dst_bytes_per_row = @as(u64, v_w *% v_dst_bytes_per_pixel);
        tab = dst.plane(0);
        while (y < v_h) {
            v_src = @as([*]u8, &self.buffers.pixels[@intCast(y)])[0..@as(usize, @intCast(v_w *% 4))];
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
        return makeRectIeU32(0, 0, @as(u32, DIMENSIONS_FROM_DIMENSION_CODES[@intCast(self.state.w_dimension_code)]), @as(u32, DIMENSIONS_FROM_DIMENSION_CODES[@intCast(self.state.h_dimension_code)]));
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
        if ((a_index != 0) or (io_position != (@as(u64, self.state.frame_config_io_position)))) {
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
