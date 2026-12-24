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
const peekU16LE = base.peekU16LE;
const peekU24LE = base.peekU24LE;
const peekU32BE = base.peekU32BE;
const peekU32LE = base.peekU32LE;
const peekU8 = base.peekU8;
const privTableU8RowU32 = base.privTableU8RowU32;
const ptrDiffU8 = base.ptrDiffU8;
const statusReprEql = base.statusReprEql;
const subsliceI = base.subsliceI;
const subsliceJ = base.subsliceJ;

pub const error_bad_header: Status = .{ .repr = "#bmp: bad header" };
pub const error_bad_rle_compression: Status = .{ .repr = "#bmp: bad RLE compression" };
pub const error_truncated_input: Status = .{ .repr = "#bmp: truncated input" };
pub const error_unsupported_bmp_file: Status = .{ .repr = "#bmp: unsupported BMP file" };
pub const note_internal_note_short_read: Status = .{ .repr = "@bmp: internal note: short read" };
pub const DECODER_WORKBUF_LEN_MAX_INCL_WORST_CASE = 0;
pub const COMPRESSION_NONE = 0;
pub const COMPRESSION_RLE8 = 1;
pub const COMPRESSION_RLE4 = 2;
pub const COMPRESSION_BITFIELDS = 3;
pub const COMPRESSION_JPEG = 4;
pub const COMPRESSION_PNG = 5;
pub const COMPRESSION_ALPHABITFIELDS = 6;
pub const COMPRESSION_LOW_BIT_DEPTH = 256;
pub const RLE_STATE_NEUTRAL = 0;
pub const RLE_STATE_RUN = 1;
pub const RLE_STATE_ESCAPE = 2;
pub const RLE_STATE_LITERAL = 3;
pub const RLE_STATE_DELTA_X = 4;
pub const RLE_STATE_DELTA_Y = 5;

pub const Decoder = struct {
    state: struct {
        magic: u32 = 0,
        active_coroutine: u32 = 0,
        width: u32 = 0,
        height: u32 = 0,
        call_sequence: u8 = 0,
        top_down: bool = false,
        pad_per_row: u32 = 0,
        src_pixfmt: u32 = 0,
        io_redirect_fourcc: u32 = 0,
        io_redirect_pos: u64 = 0,
        frame_config_io_position: u64 = 0,
        bitmap_info_len: u32 = 0,
        padding: u32 = 0,
        bits_per_pixel: u32 = 0,
        compression: u32 = 0,
        channel_masks: [4]u32 = @splat(0),
        channel_shifts: [4]u8 = @splat(0),
        channel_num_bits: [4]u8 = @splat(0),
        dst_x: u32 = 0,
        dst_y: u32 = 0,
        dst_y_inc: u32 = 0,
        pending_pad: u32 = 0,
        rle_state: u32 = 0,
        rle_length: u32 = 0,
        rle_delta_x: u8 = 0,
        rle_padded: bool = false,
        swizzler: PixelSwizzler = .{},
        p_decode_image_config: u32 = 0,
        p_do_decode_image_config: u32 = 0,
        p_decode_frame_config: u32 = 0,
        p_do_decode_frame_config: u32 = 0,
        p_decode_frame: u32 = 0,
        p_do_decode_frame: u32 = 0,
        p_tell_me_more: u32 = 0,
        p_read_palette: u32 = 0,
    } = .{},
    buffers: struct {
        scratch: [2048]u8 = @splat(0),
        src_palette: [1024]u8 = @splat(0),
        s_do_decode_image_config: struct {
            scratch: u64 = 0,
        } = .{},
        s_do_decode_frame: struct {
            scratch: u64 = 0,
        } = .{},
        s_read_palette: struct {
            i: u32 = 0,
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
        var t_2: u32 = 0;
        var t_3: u32 = 0;
        var t_4: u32 = 0;
        var t_5: u32 = 0;
        var t_6: u32 = 0;
        var t_7: u32 = 0;
        var t_8: u32 = 0;
        var t_9: u32 = 0;
        var t_10: u32 = 0;
        var t_11: u32 = 0;
        var t_12: u32 = 0;
        var t_13: u32 = 0;
        var t_14: u32 = 0;
        var t_15: u32 = 0;
        var t_16: u32 = 0;
        var t_17: u32 = 0;
        var t_18: u32 = 0;
        var t_19: u32 = 0;
        var status: Status = Status.ok;
        var v_magic: u32 = 0;
        var v_width: u32 = 0;
        var v_height: u32 = 0;
        var planes: u32 = 0;
        var v_n: u32 = 0;
        var dst_pixfmt: u32 = 0;
        var byte_width: u32 = 0;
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
                if ((@as(u32, self.state.call_sequence) != 0) or (self.state.io_redirect_fourcc == 1)) {
                    status = Status.error_bad_call_sequence;
                    continue :sw 1001;
                } else if (self.state.io_redirect_fourcc != 0) {
                    status = Status.note_i_o_redirect;
                    continue :sw 1002;
                }
                resume_point = 1;
                continue :sw 1;
            },
            1 => {
                if (ptrDiffU8(src_end, src_ptr) >= 2) continue :sw 1003 else continue :sw 1005;
            },
            2 => {
                while (true) {
                    if (src_ptr == src_end) {
                        status = Status.suspension_short_read;
                        continue :sw 1006;
                    }
                    const scratch: *u64 = &self.buffers.s_do_decode_image_config.scratch;
                    var num_bits_0: u32 = @as(u32, @truncate(scratch.* >> 56));
                    scratch.* <<= 8;
                    scratch.* >>= 8;
                    scratch.* |= (@as(u64, src_ptr[0])) << @intCast(num_bits_0);
                    src_ptr += 1;
                    if (num_bits_0 == 8) {
                        t_0 = @as(u32, @truncate(scratch.*));
                        break;
                    }
                    num_bits_0 +%= 8;
                    scratch.* |= (@as(u64, num_bits_0)) << 56;
                }
                continue :sw 1004;
            },
            3 => {
                if (self.buffers.s_do_decode_image_config.scratch > (byteDistance(src_end, src_ptr))) {
                    self.buffers.s_do_decode_image_config.scratch -%= byteDistance(src_end, src_ptr);
                    src_ptr = src_end;
                    status = Status.suspension_short_read;
                    continue :sw 1006;
                }
                src_ptr += @as(usize, @intCast(self.buffers.s_do_decode_image_config.scratch));
                resume_point = 4;
                continue :sw 4;
            },
            4 => {
                if (ptrDiffU8(src_end, src_ptr) >= 4) continue :sw 1007 else continue :sw 1009;
            },
            5 => {
                while (true) {
                    if (src_ptr == src_end) {
                        status = Status.suspension_short_read;
                        continue :sw 1006;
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
                continue :sw 1008;
            },
            6 => {
                if (ptrDiffU8(src_end, src_ptr) >= 4) continue :sw 1010 else continue :sw 1012;
            },
            7 => {
                while (true) {
                    if (src_ptr == src_end) {
                        status = Status.suspension_short_read;
                        continue :sw 1006;
                    }
                    const scratch_2: *u64 = &self.buffers.s_do_decode_image_config.scratch;
                    var num_bits_2: u32 = @as(u32, @truncate(scratch_2.* >> 56));
                    scratch_2.* <<= 8;
                    scratch_2.* >>= 8;
                    scratch_2.* |= (@as(u64, src_ptr[0])) << @intCast(num_bits_2);
                    src_ptr += 1;
                    if (num_bits_2 == 24) {
                        t_2 = @as(u32, @truncate(scratch_2.*));
                        break;
                    }
                    num_bits_2 +%= 8;
                    scratch_2.* |= (@as(u64, num_bits_2)) << 56;
                }
                continue :sw 1011;
            },
            8 => {
                if (ptrDiffU8(src_end, src_ptr) >= 2) continue :sw 1016 else continue :sw 1018;
            },
            9 => {
                while (true) {
                    if (src_ptr == src_end) {
                        status = Status.suspension_short_read;
                        continue :sw 1006;
                    }
                    const scratch_3: *u64 = &self.buffers.s_do_decode_image_config.scratch;
                    var num_bits_3: u32 = @as(u32, @truncate(scratch_3.* >> 56));
                    scratch_3.* <<= 8;
                    scratch_3.* >>= 8;
                    scratch_3.* |= (@as(u64, src_ptr[0])) << @intCast(num_bits_3);
                    src_ptr += 1;
                    if (num_bits_3 == 8) {
                        t_3 = @as(u32, @truncate(scratch_3.*));
                        break;
                    }
                    num_bits_3 +%= 8;
                    scratch_3.* |= (@as(u64, num_bits_3)) << 56;
                }
                continue :sw 1017;
            },
            10 => {
                if (ptrDiffU8(src_end, src_ptr) >= 2) continue :sw 1019 else continue :sw 1021;
            },
            11 => {
                while (true) {
                    if (src_ptr == src_end) {
                        status = Status.suspension_short_read;
                        continue :sw 1006;
                    }
                    const scratch_4: *u64 = &self.buffers.s_do_decode_image_config.scratch;
                    var num_bits_4: u32 = @as(u32, @truncate(scratch_4.* >> 56));
                    scratch_4.* <<= 8;
                    scratch_4.* >>= 8;
                    scratch_4.* |= (@as(u64, src_ptr[0])) << @intCast(num_bits_4);
                    src_ptr += 1;
                    if (num_bits_4 == 8) {
                        t_4 = @as(u32, @truncate(scratch_4.*));
                        break;
                    }
                    num_bits_4 +%= 8;
                    scratch_4.* |= (@as(u64, num_bits_4)) << 56;
                }
                continue :sw 1020;
            },
            12 => {
                if (ptrDiffU8(src_end, src_ptr) >= 2) continue :sw 1022 else continue :sw 1024;
            },
            13 => {
                while (true) {
                    if (src_ptr == src_end) {
                        status = Status.suspension_short_read;
                        continue :sw 1006;
                    }
                    const scratch_5: *u64 = &self.buffers.s_do_decode_image_config.scratch;
                    var num_bits_5: u32 = @as(u32, @truncate(scratch_5.* >> 56));
                    scratch_5.* <<= 8;
                    scratch_5.* >>= 8;
                    scratch_5.* |= (@as(u64, src_ptr[0])) << @intCast(num_bits_5);
                    src_ptr += 1;
                    if (num_bits_5 == 8) {
                        t_5 = @as(u32, @truncate(scratch_5.*));
                        break;
                    }
                    num_bits_5 +%= 8;
                    scratch_5.* |= (@as(u64, num_bits_5)) << 56;
                }
                continue :sw 1023;
            },
            14 => {
                if (ptrDiffU8(src_end, src_ptr) >= 2) continue :sw 1025 else continue :sw 1027;
            },
            15 => {
                while (true) {
                    if (src_ptr == src_end) {
                        status = Status.suspension_short_read;
                        continue :sw 1006;
                    }
                    const scratch_6: *u64 = &self.buffers.s_do_decode_image_config.scratch;
                    var num_bits_6: u32 = @as(u32, @truncate(scratch_6.* >> 56));
                    scratch_6.* <<= 8;
                    scratch_6.* >>= 8;
                    scratch_6.* |= (@as(u64, src_ptr[0])) << @intCast(num_bits_6);
                    src_ptr += 1;
                    if (num_bits_6 == 8) {
                        t_6 = @as(u32, @truncate(scratch_6.*));
                        break;
                    }
                    num_bits_6 +%= 8;
                    scratch_6.* |= (@as(u64, num_bits_6)) << 56;
                }
                continue :sw 1026;
            },
            16 => {
                if (ptrDiffU8(src_end, src_ptr) >= 4) continue :sw 1031 else continue :sw 1033;
            },
            17 => {
                while (true) {
                    if (src_ptr == src_end) {
                        status = Status.suspension_short_read;
                        continue :sw 1006;
                    }
                    const scratch_7: *u64 = &self.buffers.s_do_decode_image_config.scratch;
                    var num_bits_7: u32 = @as(u32, @truncate(scratch_7.* >> 56));
                    scratch_7.* <<= 8;
                    scratch_7.* >>= 8;
                    scratch_7.* |= (@as(u64, src_ptr[0])) << @intCast(num_bits_7);
                    src_ptr += 1;
                    if (num_bits_7 == 24) {
                        t_7 = @as(u32, @truncate(scratch_7.*));
                        break;
                    }
                    num_bits_7 +%= 8;
                    scratch_7.* |= (@as(u64, num_bits_7)) << 56;
                }
                continue :sw 1032;
            },
            18 => {
                if (ptrDiffU8(src_end, src_ptr) >= 4) continue :sw 1034 else continue :sw 1036;
            },
            19 => {
                while (true) {
                    if (src_ptr == src_end) {
                        status = Status.suspension_short_read;
                        continue :sw 1006;
                    }
                    const scratch_8: *u64 = &self.buffers.s_do_decode_image_config.scratch;
                    var num_bits_8: u32 = @as(u32, @truncate(scratch_8.* >> 56));
                    scratch_8.* <<= 8;
                    scratch_8.* >>= 8;
                    scratch_8.* |= (@as(u64, src_ptr[0])) << @intCast(num_bits_8);
                    src_ptr += 1;
                    if (num_bits_8 == 24) {
                        t_8 = @as(u32, @truncate(scratch_8.*));
                        break;
                    }
                    num_bits_8 +%= 8;
                    scratch_8.* |= (@as(u64, num_bits_8)) << 56;
                }
                continue :sw 1035;
            },
            20 => {
                if (ptrDiffU8(src_end, src_ptr) >= 2) continue :sw 1037 else continue :sw 1039;
            },
            21 => {
                while (true) {
                    if (src_ptr == src_end) {
                        status = Status.suspension_short_read;
                        continue :sw 1006;
                    }
                    const scratch_9: *u64 = &self.buffers.s_do_decode_image_config.scratch;
                    var num_bits_9: u32 = @as(u32, @truncate(scratch_9.* >> 56));
                    scratch_9.* <<= 8;
                    scratch_9.* >>= 8;
                    scratch_9.* |= (@as(u64, src_ptr[0])) << @intCast(num_bits_9);
                    src_ptr += 1;
                    if (num_bits_9 == 8) {
                        t_9 = @as(u32, @truncate(scratch_9.*));
                        break;
                    }
                    num_bits_9 +%= 8;
                    scratch_9.* |= (@as(u64, num_bits_9)) << 56;
                }
                continue :sw 1038;
            },
            22 => {
                if (ptrDiffU8(src_end, src_ptr) >= 2) continue :sw 1040 else continue :sw 1042;
            },
            23 => {
                while (true) {
                    if (src_ptr == src_end) {
                        status = Status.suspension_short_read;
                        continue :sw 1006;
                    }
                    const scratch_10: *u64 = &self.buffers.s_do_decode_image_config.scratch;
                    var num_bits_10: u32 = @as(u32, @truncate(scratch_10.* >> 56));
                    scratch_10.* <<= 8;
                    scratch_10.* >>= 8;
                    scratch_10.* |= (@as(u64, src_ptr[0])) << @intCast(num_bits_10);
                    src_ptr += 1;
                    if (num_bits_10 == 8) {
                        t_10 = @as(u32, @truncate(scratch_10.*));
                        break;
                    }
                    num_bits_10 +%= 8;
                    scratch_10.* |= (@as(u64, num_bits_10)) << 56;
                }
                continue :sw 1041;
            },
            24 => {
                if (ptrDiffU8(src_end, src_ptr) >= 4) continue :sw 1043 else continue :sw 1045;
            },
            25 => {
                while (true) {
                    if (src_ptr == src_end) {
                        status = Status.suspension_short_read;
                        continue :sw 1006;
                    }
                    const scratch_11: *u64 = &self.buffers.s_do_decode_image_config.scratch;
                    var num_bits_11: u32 = @as(u32, @truncate(scratch_11.* >> 56));
                    scratch_11.* <<= 8;
                    scratch_11.* >>= 8;
                    scratch_11.* |= (@as(u64, src_ptr[0])) << @intCast(num_bits_11);
                    src_ptr += 1;
                    if (num_bits_11 == 24) {
                        t_11 = @as(u32, @truncate(scratch_11.*));
                        break;
                    }
                    num_bits_11 +%= 8;
                    scratch_11.* |= (@as(u64, num_bits_11)) << 56;
                }
                continue :sw 1044;
            },
            26 => {
                if (ptrDiffU8(src_end, src_ptr) >= 4) continue :sw 1046 else continue :sw 1048;
            },
            27 => {
                while (true) {
                    if (src_ptr == src_end) {
                        status = Status.suspension_short_read;
                        continue :sw 1006;
                    }
                    const scratch_12: *u64 = &self.buffers.s_do_decode_image_config.scratch;
                    var num_bits_12: u32 = @as(u32, @truncate(scratch_12.* >> 56));
                    scratch_12.* <<= 8;
                    scratch_12.* >>= 8;
                    scratch_12.* |= (@as(u64, src_ptr[0])) << @intCast(num_bits_12);
                    src_ptr += 1;
                    if (num_bits_12 == 24) {
                        t_12 = @as(u32, @truncate(scratch_12.*));
                        break;
                    }
                    num_bits_12 +%= 8;
                    scratch_12.* |= (@as(u64, num_bits_12)) << 56;
                }
                continue :sw 1047;
            },
            28 => {
                if (ptrDiffU8(src_end, src_ptr) >= 2) continue :sw 1049 else continue :sw 1051;
            },
            29 => {
                while (true) {
                    if (src_ptr == src_end) {
                        status = Status.suspension_short_read;
                        continue :sw 1006;
                    }
                    const scratch_13: *u64 = &self.buffers.s_do_decode_image_config.scratch;
                    var num_bits_13: u32 = @as(u32, @truncate(scratch_13.* >> 56));
                    scratch_13.* <<= 8;
                    scratch_13.* >>= 8;
                    scratch_13.* |= (@as(u64, src_ptr[0])) << @intCast(num_bits_13);
                    src_ptr += 1;
                    if (num_bits_13 == 8) {
                        t_13 = @as(u32, @truncate(scratch_13.*));
                        break;
                    }
                    num_bits_13 +%= 8;
                    scratch_13.* |= (@as(u64, num_bits_13)) << 56;
                }
                continue :sw 1050;
            },
            30 => {
                if (ptrDiffU8(src_end, src_ptr) >= 2) continue :sw 1052 else continue :sw 1054;
            },
            31 => {
                while (true) {
                    if (src_ptr == src_end) {
                        status = Status.suspension_short_read;
                        continue :sw 1006;
                    }
                    const scratch_14: *u64 = &self.buffers.s_do_decode_image_config.scratch;
                    var num_bits_14: u32 = @as(u32, @truncate(scratch_14.* >> 56));
                    scratch_14.* <<= 8;
                    scratch_14.* >>= 8;
                    scratch_14.* |= (@as(u64, src_ptr[0])) << @intCast(num_bits_14);
                    src_ptr += 1;
                    if (num_bits_14 == 8) {
                        t_14 = @as(u32, @truncate(scratch_14.*));
                        break;
                    }
                    num_bits_14 +%= 8;
                    scratch_14.* |= (@as(u64, num_bits_14)) << 56;
                }
                continue :sw 1053;
            },
            32 => {
                if (ptrDiffU8(src_end, src_ptr) >= 4) continue :sw 1055 else continue :sw 1057;
            },
            33 => {
                while (true) {
                    if (src_ptr == src_end) {
                        status = Status.suspension_short_read;
                        continue :sw 1006;
                    }
                    const scratch_15: *u64 = &self.buffers.s_do_decode_image_config.scratch;
                    var num_bits_15: u32 = @as(u32, @truncate(scratch_15.* >> 56));
                    scratch_15.* <<= 8;
                    scratch_15.* >>= 8;
                    scratch_15.* |= (@as(u64, src_ptr[0])) << @intCast(num_bits_15);
                    src_ptr += 1;
                    if (num_bits_15 == 24) {
                        t_15 = @as(u32, @truncate(scratch_15.*));
                        break;
                    }
                    num_bits_15 +%= 8;
                    scratch_15.* |= (@as(u64, num_bits_15)) << 56;
                }
                continue :sw 1056;
            },
            34 => {
                if (self.buffers.s_do_decode_image_config.scratch > (byteDistance(src_end, src_ptr))) {
                    self.buffers.s_do_decode_image_config.scratch -%= byteDistance(src_end, src_ptr);
                    src_ptr = src_end;
                    status = Status.suspension_short_read;
                    continue :sw 1006;
                }
                src_ptr += @as(usize, @intCast(self.buffers.s_do_decode_image_config.scratch));
                if (self.state.bitmap_info_len == 40) {
                    if (self.state.bits_per_pixel >= 16) {
                        if (self.state.padding >= 16) {
                            self.state.bitmap_info_len = 56;
                            self.state.padding -%= 16;
                        } else if (self.state.padding >= 12) {
                            self.state.bitmap_info_len = 52;
                            self.state.padding -%= 12;
                        }
                    }
                } else if (((((self.state.bitmap_info_len != 52) and (self.state.bitmap_info_len != 56)) and (self.state.bitmap_info_len != 64)) and (self.state.bitmap_info_len != 108)) and (self.state.bitmap_info_len != 124)) {
                    status = error_unsupported_bmp_file;
                    continue :sw 1001;
                }
                if (self.state.compression == 6) {
                    self.state.compression = 3;
                }
                if (self.state.compression == 3) continue :sw 1058 else continue :sw 1060;
            },
            35 => {
                if (ptrDiffU8(src_end, src_ptr) >= 4) continue :sw 1063 else continue :sw 1065;
            },
            36 => {
                while (true) {
                    if (src_ptr == src_end) {
                        status = Status.suspension_short_read;
                        continue :sw 1006;
                    }
                    const scratch_16: *u64 = &self.buffers.s_do_decode_image_config.scratch;
                    var num_bits_16: u32 = @as(u32, @truncate(scratch_16.* >> 56));
                    scratch_16.* <<= 8;
                    scratch_16.* >>= 8;
                    scratch_16.* |= (@as(u64, src_ptr[0])) << @intCast(num_bits_16);
                    src_ptr += 1;
                    if (num_bits_16 == 24) {
                        t_16 = @as(u32, @truncate(scratch_16.*));
                        break;
                    }
                    num_bits_16 +%= 8;
                    scratch_16.* |= (@as(u64, num_bits_16)) << 56;
                }
                continue :sw 1064;
            },
            37 => {
                if (ptrDiffU8(src_end, src_ptr) >= 4) continue :sw 1066 else continue :sw 1068;
            },
            38 => {
                while (true) {
                    if (src_ptr == src_end) {
                        status = Status.suspension_short_read;
                        continue :sw 1006;
                    }
                    const scratch_17: *u64 = &self.buffers.s_do_decode_image_config.scratch;
                    var num_bits_17: u32 = @as(u32, @truncate(scratch_17.* >> 56));
                    scratch_17.* <<= 8;
                    scratch_17.* >>= 8;
                    scratch_17.* |= (@as(u64, src_ptr[0])) << @intCast(num_bits_17);
                    src_ptr += 1;
                    if (num_bits_17 == 24) {
                        t_17 = @as(u32, @truncate(scratch_17.*));
                        break;
                    }
                    num_bits_17 +%= 8;
                    scratch_17.* |= (@as(u64, num_bits_17)) << 56;
                }
                continue :sw 1067;
            },
            39 => {
                if (ptrDiffU8(src_end, src_ptr) >= 4) continue :sw 1069 else continue :sw 1071;
            },
            40 => {
                while (true) {
                    if (src_ptr == src_end) {
                        status = Status.suspension_short_read;
                        continue :sw 1006;
                    }
                    const scratch_18: *u64 = &self.buffers.s_do_decode_image_config.scratch;
                    var num_bits_18: u32 = @as(u32, @truncate(scratch_18.* >> 56));
                    scratch_18.* <<= 8;
                    scratch_18.* >>= 8;
                    scratch_18.* |= (@as(u64, src_ptr[0])) << @intCast(num_bits_18);
                    src_ptr += 1;
                    if (num_bits_18 == 24) {
                        t_18 = @as(u32, @truncate(scratch_18.*));
                        break;
                    }
                    num_bits_18 +%= 8;
                    scratch_18.* |= (@as(u64, num_bits_18)) << 56;
                }
                continue :sw 1070;
            },
            41 => {
                if (ptrDiffU8(src_end, src_ptr) >= 4) continue :sw 1074 else continue :sw 1076;
            },
            42 => {
                while (true) {
                    if (src_ptr == src_end) {
                        status = Status.suspension_short_read;
                        continue :sw 1006;
                    }
                    const scratch_19: *u64 = &self.buffers.s_do_decode_image_config.scratch;
                    var num_bits_19: u32 = @as(u32, @truncate(scratch_19.* >> 56));
                    scratch_19.* <<= 8;
                    scratch_19.* >>= 8;
                    scratch_19.* |= (@as(u64, src_ptr[0])) << @intCast(num_bits_19);
                    src_ptr += 1;
                    if (num_bits_19 == 24) {
                        t_19 = @as(u32, @truncate(scratch_19.*));
                        break;
                    }
                    num_bits_19 +%= 8;
                    scratch_19.* |= (@as(u64, num_bits_19)) << 56;
                }
                continue :sw 1075;
            },
            43 => {
                if (self.buffers.s_do_decode_image_config.scratch > (byteDistance(src_end, src_ptr))) {
                    self.buffers.s_do_decode_image_config.scratch -%= byteDistance(src_end, src_ptr);
                    src_ptr = src_end;
                    status = Status.suspension_short_read;
                    continue :sw 1006;
                }
                src_ptr += @as(usize, @intCast(self.buffers.s_do_decode_image_config.scratch));
                continue :sw 1073;
            },
            44 => {
                status = self.processMasks();
                if (!status.isOk()) {
                    continue :sw 1006;
                }
                continue :sw 1014;
            },
            45 => {
                if (self.buffers.s_do_decode_image_config.scratch > (byteDistance(src_end, src_ptr))) {
                    self.buffers.s_do_decode_image_config.scratch -%= byteDistance(src_end, src_ptr);
                    src_ptr = src_end;
                    status = Status.suspension_short_read;
                    continue :sw 1006;
                }
                src_ptr += @as(usize, @intCast(self.buffers.s_do_decode_image_config.scratch));
                continue :sw 1014;
            },
            46 => {
                status = self.readPalette(src);
                src_ptr = src.data.ptr + src.meta.ri;
                if (!status.isOk()) {
                    continue :sw 1006;
                }
                continue :sw 1081;
            },
            47 => {
                status = self.processMasks();
                if (!status.isOk()) {
                    continue :sw 1006;
                }
                self.state.src_pixfmt = 2164308923;
                continue :sw 1085;
            },
            1001 => {
                src.meta.ri = byteDistance(src_ptr, src.data.ptr);
                return status;
            },
            1002 => {
                self.state.p_do_decode_image_config = 0;
                continue :sw 1001;
            },
            1003 => {
                {
                    t_0 = @as(u32, peekU16LE(src_ptr));
                    src_ptr += 2;
                }
                continue :sw 1004;
            },
            1004 => {
                v_magic = t_0;
                if (v_magic != 19778) {
                    status = error_bad_header;
                    continue :sw 1001;
                }
                self.buffers.s_do_decode_image_config.scratch = 8;
                resume_point = 3;
                continue :sw 3;
            },
            1005 => {
                self.buffers.s_do_decode_image_config.scratch = 0;
                resume_point = 2;
                continue :sw 2;
            },
            1006 => {
                self.state.p_do_decode_image_config = if (status.isSuspension()) resume_point else 0;
                continue :sw 1001;
            },
            1007 => {
                {
                    t_1 = peekU32LE(src_ptr);
                    src_ptr += 4;
                }
                continue :sw 1008;
            },
            1008 => {
                self.state.padding = t_1;
                if (self.state.padding < 14) {
                    status = error_bad_header;
                    continue :sw 1001;
                }
                self.state.padding -%= 14;
                self.state.io_redirect_pos = (@as(u64, self.state.padding)) +| (src.meta.pos +| (byteDistance(src_ptr, src_base)));
                resume_point = 6;
                continue :sw 6;
            },
            1009 => {
                self.buffers.s_do_decode_image_config.scratch = 0;
                resume_point = 5;
                continue :sw 5;
            },
            1010 => {
                {
                    t_2 = peekU32LE(src_ptr);
                    src_ptr += 4;
                }
                continue :sw 1011;
            },
            1011 => {
                self.state.bitmap_info_len = t_2;
                if (self.state.padding < self.state.bitmap_info_len) {
                    status = error_bad_header;
                    continue :sw 1001;
                }
                self.state.padding -%= self.state.bitmap_info_len;
                if (self.state.bitmap_info_len == 12) continue :sw 1013 else continue :sw 1015;
            },
            1012 => {
                self.buffers.s_do_decode_image_config.scratch = 0;
                resume_point = 7;
                continue :sw 7;
            },
            1013 => {
                resume_point = 8;
                continue :sw 8;
            },
            1014 => {
                if (self.state.compression != 3) continue :sw 1080 else continue :sw 1081;
            },
            1015 => {
                if (self.state.bitmap_info_len == 16) continue :sw 1028 else continue :sw 1030;
            },
            1016 => {
                {
                    t_3 = @as(u32, peekU16LE(src_ptr));
                    src_ptr += 2;
                }
                continue :sw 1017;
            },
            1017 => {
                self.state.width = t_3;
                resume_point = 10;
                continue :sw 10;
            },
            1018 => {
                self.buffers.s_do_decode_image_config.scratch = 0;
                resume_point = 9;
                continue :sw 9;
            },
            1019 => {
                {
                    t_4 = @as(u32, peekU16LE(src_ptr));
                    src_ptr += 2;
                }
                continue :sw 1020;
            },
            1020 => {
                self.state.height = t_4;
                resume_point = 12;
                continue :sw 12;
            },
            1021 => {
                self.buffers.s_do_decode_image_config.scratch = 0;
                resume_point = 11;
                continue :sw 11;
            },
            1022 => {
                {
                    t_5 = @as(u32, peekU16LE(src_ptr));
                    src_ptr += 2;
                }
                continue :sw 1023;
            },
            1023 => {
                planes = t_5;
                if (planes != 1) {
                    status = error_unsupported_bmp_file;
                    continue :sw 1001;
                }
                resume_point = 14;
                continue :sw 14;
            },
            1024 => {
                self.buffers.s_do_decode_image_config.scratch = 0;
                resume_point = 13;
                continue :sw 13;
            },
            1025 => {
                {
                    t_6 = @as(u32, peekU16LE(src_ptr));
                    src_ptr += 2;
                }
                continue :sw 1026;
            },
            1026 => {
                self.state.bits_per_pixel = t_6;
                continue :sw 1014;
            },
            1027 => {
                self.buffers.s_do_decode_image_config.scratch = 0;
                resume_point = 15;
                continue :sw 15;
            },
            1028 => {
                resume_point = 16;
                continue :sw 16;
            },
            1030 => {
                resume_point = 24;
                continue :sw 24;
            },
            1031 => {
                {
                    t_7 = peekU32LE(src_ptr);
                    src_ptr += 4;
                }
                continue :sw 1032;
            },
            1032 => {
                v_width = t_7;
                if (v_width > 2147483647) {
                    status = error_bad_header;
                    continue :sw 1001;
                } else if (v_width > 16777215) {
                    status = Status.error_unsupported_image_dimension;
                    continue :sw 1001;
                }
                self.state.width = v_width;
                resume_point = 18;
                continue :sw 18;
            },
            1033 => {
                self.buffers.s_do_decode_image_config.scratch = 0;
                resume_point = 17;
                continue :sw 17;
            },
            1034 => {
                {
                    t_8 = peekU32LE(src_ptr);
                    src_ptr += 4;
                }
                continue :sw 1035;
            },
            1035 => {
                v_height = t_8;
                if (v_height > 2147483647) {
                    status = error_bad_header;
                    continue :sw 1001;
                } else if (v_height > 16777215) {
                    status = Status.error_unsupported_image_dimension;
                    continue :sw 1001;
                }
                self.state.height = v_height;
                resume_point = 20;
                continue :sw 20;
            },
            1036 => {
                self.buffers.s_do_decode_image_config.scratch = 0;
                resume_point = 19;
                continue :sw 19;
            },
            1037 => {
                {
                    t_9 = @as(u32, peekU16LE(src_ptr));
                    src_ptr += 2;
                }
                continue :sw 1038;
            },
            1038 => {
                planes = t_9;
                if (planes != 1) {
                    status = error_unsupported_bmp_file;
                    continue :sw 1001;
                }
                resume_point = 22;
                continue :sw 22;
            },
            1039 => {
                self.buffers.s_do_decode_image_config.scratch = 0;
                resume_point = 21;
                continue :sw 21;
            },
            1040 => {
                {
                    t_10 = @as(u32, peekU16LE(src_ptr));
                    src_ptr += 2;
                }
                continue :sw 1041;
            },
            1041 => {
                self.state.bits_per_pixel = t_10;
                continue :sw 1014;
            },
            1042 => {
                self.buffers.s_do_decode_image_config.scratch = 0;
                resume_point = 23;
                continue :sw 23;
            },
            1043 => {
                {
                    t_11 = peekU32LE(src_ptr);
                    src_ptr += 4;
                }
                continue :sw 1044;
            },
            1044 => {
                v_width = t_11;
                if (v_width > 2147483647) {
                    status = error_bad_header;
                    continue :sw 1001;
                } else if (v_width > 16777215) {
                    status = Status.error_unsupported_image_dimension;
                    continue :sw 1001;
                }
                self.state.width = v_width;
                resume_point = 26;
                continue :sw 26;
            },
            1045 => {
                self.buffers.s_do_decode_image_config.scratch = 0;
                resume_point = 25;
                continue :sw 25;
            },
            1046 => {
                {
                    t_12 = peekU32LE(src_ptr);
                    src_ptr += 4;
                }
                continue :sw 1047;
            },
            1047 => {
                v_height = t_12;
                if (v_height == 2147483648) {
                    status = error_bad_header;
                    continue :sw 1001;
                } else if (v_height > 2147483648) {
                    v_height = 0 -% v_height;
                    if (v_height > 16777215) {
                        status = Status.error_unsupported_image_dimension;
                        continue :sw 1001;
                    }
                    self.state.height = v_height;
                    self.state.top_down = true;
                } else if (v_height > 16777215) {
                    status = Status.error_unsupported_image_dimension;
                    continue :sw 1001;
                } else {
                    self.state.height = v_height;
                }
                resume_point = 28;
                continue :sw 28;
            },
            1048 => {
                self.buffers.s_do_decode_image_config.scratch = 0;
                resume_point = 27;
                continue :sw 27;
            },
            1049 => {
                {
                    t_13 = @as(u32, peekU16LE(src_ptr));
                    src_ptr += 2;
                }
                continue :sw 1050;
            },
            1050 => {
                planes = t_13;
                if (planes != 1) {
                    status = error_unsupported_bmp_file;
                    continue :sw 1001;
                }
                resume_point = 30;
                continue :sw 30;
            },
            1051 => {
                self.buffers.s_do_decode_image_config.scratch = 0;
                resume_point = 29;
                continue :sw 29;
            },
            1052 => {
                {
                    t_14 = @as(u32, peekU16LE(src_ptr));
                    src_ptr += 2;
                }
                continue :sw 1053;
            },
            1053 => {
                self.state.bits_per_pixel = t_14;
                resume_point = 32;
                continue :sw 32;
            },
            1054 => {
                self.buffers.s_do_decode_image_config.scratch = 0;
                resume_point = 31;
                continue :sw 31;
            },
            1055 => {
                {
                    t_15 = peekU32LE(src_ptr);
                    src_ptr += 4;
                }
                continue :sw 1056;
            },
            1056 => {
                self.state.compression = t_15;
                if (self.state.bits_per_pixel == 0) {
                    if (self.state.compression == 4) {
                        self.state.io_redirect_fourcc = 1246774599;
                        status = Status.note_i_o_redirect;
                        continue :sw 1002;
                    } else if (self.state.compression == 5) {
                        self.state.io_redirect_fourcc = 1347307296;
                        status = Status.note_i_o_redirect;
                        continue :sw 1002;
                    }
                    status = error_unsupported_bmp_file;
                    continue :sw 1001;
                }
                self.buffers.s_do_decode_image_config.scratch = 20;
                resume_point = 34;
                continue :sw 34;
            },
            1057 => {
                self.buffers.s_do_decode_image_config.scratch = 0;
                resume_point = 33;
                continue :sw 33;
            },
            1058 => {
                if (self.state.bitmap_info_len >= 52) continue :sw 1061 else continue :sw 1014;
            },
            1060 => {
                if (self.state.bitmap_info_len >= 40) continue :sw 1077 else continue :sw 1079;
            },
            1061 => {
                resume_point = 35;
                continue :sw 35;
            },
            1063 => {
                {
                    t_16 = peekU32LE(src_ptr);
                    src_ptr += 4;
                }
                continue :sw 1064;
            },
            1064 => {
                self.state.channel_masks[2] = t_16;
                resume_point = 37;
                continue :sw 37;
            },
            1065 => {
                self.buffers.s_do_decode_image_config.scratch = 0;
                resume_point = 36;
                continue :sw 36;
            },
            1066 => {
                {
                    t_17 = peekU32LE(src_ptr);
                    src_ptr += 4;
                }
                continue :sw 1067;
            },
            1067 => {
                self.state.channel_masks[1] = t_17;
                resume_point = 39;
                continue :sw 39;
            },
            1068 => {
                self.buffers.s_do_decode_image_config.scratch = 0;
                resume_point = 38;
                continue :sw 38;
            },
            1069 => {
                {
                    t_18 = peekU32LE(src_ptr);
                    src_ptr += 4;
                }
                continue :sw 1070;
            },
            1070 => {
                self.state.channel_masks[0] = t_18;
                if (self.state.bitmap_info_len >= 56) continue :sw 1072 else continue :sw 1073;
            },
            1071 => {
                self.buffers.s_do_decode_image_config.scratch = 0;
                resume_point = 40;
                continue :sw 40;
            },
            1072 => {
                resume_point = 41;
                continue :sw 41;
            },
            1073 => {
                if (((self.state.channel_masks[0] == 255) and (self.state.channel_masks[1] == 65280)) and (self.state.channel_masks[2] == 16711680)) {
                    if (self.state.bits_per_pixel == 24) {
                        self.state.compression = 0;
                    } else if (self.state.bits_per_pixel == 32) {
                        if ((self.state.channel_masks[3] == 0) or (self.state.channel_masks[3] == 4278190080)) {
                            self.state.compression = 0;
                        }
                    }
                }
                resume_point = 44;
                continue :sw 44;
            },
            1074 => {
                {
                    t_19 = peekU32LE(src_ptr);
                    src_ptr += 4;
                }
                continue :sw 1075;
            },
            1075 => {
                self.state.channel_masks[3] = t_19;
                self.buffers.s_do_decode_image_config.scratch = @as(u64, self.state.bitmap_info_len -% 56);
                resume_point = 43;
                continue :sw 43;
            },
            1076 => {
                self.buffers.s_do_decode_image_config.scratch = 0;
                resume_point = 42;
                continue :sw 42;
            },
            1077 => {
                v_n = self.state.bitmap_info_len -% 40;
                self.buffers.s_do_decode_image_config.scratch = @as(u64, v_n);
                resume_point = 45;
                continue :sw 45;
            },
            1079 => {
                {
                    status = error_unsupported_bmp_file;
                    continue :sw 1001;
                }
                continue :sw 1014;
            },
            1080 => {
                if (self.state.bits_per_pixel < 16) continue :sw 1082 else continue :sw 1081;
            },
            1081 => {
                if (self.state.compression == 0) continue :sw 1084 else continue :sw 1086;
            },
            1082 => {
                src.meta.ri = byteDistance(src_ptr, src.data.ptr);
                resume_point = 46;
                continue :sw 46;
            },
            1084 => {
                if (((self.state.bits_per_pixel == 1) or (self.state.bits_per_pixel == 2)) or (self.state.bits_per_pixel == 4)) continue :sw 1087 else continue :sw 1089;
            },
            1085 => {
                if ((((((self.state.bitmap_info_len < 40) or (self.state.bitmap_info_len == 64)) and (self.state.bits_per_pixel != 1)) and (self.state.bits_per_pixel != 4)) and (self.state.bits_per_pixel != 8)) and (self.state.bits_per_pixel != 24)) {
                    status = error_bad_header;
                    continue :sw 1001;
                }
                if (self.state.bits_per_pixel == 1) {
                    byte_width = (self.state.width >> 3) +% (((self.state.width & 7) +% 7) >> 3);
                    self.state.pad_per_row = (4 -% (byte_width & 3)) & 3;
                } else if (self.state.bits_per_pixel == 2) {
                    byte_width = (self.state.width >> 2) +% (((self.state.width & 3) +% 3) >> 2);
                    self.state.pad_per_row = (4 -% (byte_width & 3)) & 3;
                } else if (self.state.bits_per_pixel == 4) {
                    byte_width = (self.state.width >> 1) +% (self.state.width & 1);
                    self.state.pad_per_row = (4 -% (byte_width & 3)) & 3;
                } else if (self.state.bits_per_pixel == 8) {
                    self.state.pad_per_row = (4 -% (self.state.width & 3)) & 3;
                } else if (self.state.bits_per_pixel == 16) {
                    self.state.pad_per_row = (self.state.width & 1) *% 2;
                } else if (self.state.bits_per_pixel == 24) {
                    self.state.pad_per_row = self.state.width & 3;
                } else if (self.state.bits_per_pixel == 32) {
                    self.state.pad_per_row = 0;
                }
                self.state.frame_config_io_position = src.meta.pos +| (byteDistance(src_ptr, src_base));
                if (dst != null) {
                    dst_pixfmt = 2164295816;
                    if ((((@as(u32, self.state.channel_num_bits[0]) > 8) or (@as(u32, self.state.channel_num_bits[1]) > 8)) or (@as(u32, self.state.channel_num_bits[2]) > 8)) or (@as(u32, self.state.channel_num_bits[3]) > 8)) {
                        dst_pixfmt = 2164308923;
                    } else if ((((self.state.src_pixfmt == 2198077448) or (self.state.src_pixfmt == 2147485832)) or (self.state.src_pixfmt == 2415954056)) or ((self.state.src_pixfmt == 2164308923) and (self.state.channel_masks[3] == 0))) {
                        dst_pixfmt = 2415954056;
                    }
                    dst.?.set(dst_pixfmt, 0, self.state.width, self.state.height, self.state.frame_config_io_position, self.state.channel_masks[3] == 0);
                }
                self.state.call_sequence = 32;
                continue :sw 1002;
            },
            1086 => {
                if (self.state.compression == 1) {
                    if (self.state.bits_per_pixel == 8) {
                        self.state.src_pixfmt = 2198077448;
                    } else {
                        status = error_unsupported_bmp_file;
                        continue :sw 1001;
                    }
                } else if (self.state.compression == 2) {
                    if (self.state.bits_per_pixel == 4) {
                        self.state.src_pixfmt = 2198077448;
                    } else {
                        status = error_unsupported_bmp_file;
                        continue :sw 1001;
                    }
                } else if (self.state.compression == 3) {
                    if ((self.state.bits_per_pixel == 16) or (self.state.bits_per_pixel == 32)) {
                        self.state.src_pixfmt = 2164308923;
                    } else {
                        status = error_unsupported_bmp_file;
                        continue :sw 1001;
                    }
                } else {
                    status = error_unsupported_bmp_file;
                    continue :sw 1001;
                }
                continue :sw 1085;
            },
            1087 => {
                {
                    self.state.src_pixfmt = 2198077448;
                    self.state.compression = 256;
                }
                continue :sw 1085;
            },
            1089 => {
                if (self.state.bits_per_pixel == 8) continue :sw 1090 else continue :sw 1092;
            },
            1090 => {
                {
                    self.state.src_pixfmt = 2198077448;
                }
                continue :sw 1085;
            },
            1092 => {
                if (self.state.bits_per_pixel == 16) continue :sw 1093 else continue :sw 1095;
            },
            1093 => {
                self.state.compression = 3;
                self.state.channel_masks[0] = 31;
                self.state.channel_masks[1] = 992;
                self.state.channel_masks[2] = 31744;
                self.state.channel_masks[3] = 0;
                resume_point = 47;
                continue :sw 47;
            },
            1095 => {
                if (self.state.bits_per_pixel == 24) {
                    self.state.src_pixfmt = 2147485832;
                } else if (self.state.bits_per_pixel == 32) {
                    if (self.state.channel_masks[3] == 0) {
                        self.state.src_pixfmt = 2415954056;
                    } else {
                        self.state.src_pixfmt = 2164295816;
                    }
                } else {
                    status = error_unsupported_bmp_file;
                    continue :sw 1001;
                }
                continue :sw 1085;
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
                    pixfmt = makePixelFormat(self.state.src_pixfmt);
                    dst.?.set(makeRectIeU32(0, 0, self.state.width, self.state.height), 0, 0, self.state.frame_config_io_position, 0, true, false, pixfmt.defaultBackgroundColor());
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
                    if (self.state.frame_config_io_position != (src.meta.pos +| (byteDistance(src_ptr, src_base)))) {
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
        var src_ptr: [*]const u8 = emptyConstPtr(u8);
        var src_base: [*]const u8 = emptyConstPtr(u8);
        var src_start: [*]const u8 = emptyConstPtr(u8);
        var src_end: [*]const u8 = emptyConstPtr(u8);
        src_base = src.data.ptr;
        src_start = src_base + src.meta.ri;
        src_ptr = src_start;
        src_end = src_base + src.meta.wi;
        var resume_point: u32 = self.state.p_do_decode_frame;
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
            2 => {
                if (self.buffers.s_do_decode_frame.scratch > (byteDistance(src_end, src_ptr))) {
                    self.buffers.s_do_decode_frame.scratch -%= byteDistance(src_end, src_ptr);
                    src_ptr = src_end;
                    status = Status.suspension_short_read;
                    continue :sw 1007;
                }
                src_ptr += @as(usize, @intCast(self.buffers.s_do_decode_frame.scratch));
                if ((self.state.width > 0) and (self.state.height > 0)) continue :sw 1009 else continue :sw 1010;
            },
            3 => continue :sw 1013,
            4 => {
                if (self.buffers.s_do_decode_frame.scratch > (byteDistance(src_end, src_ptr))) {
                    self.buffers.s_do_decode_frame.scratch -%= byteDistance(src_end, src_ptr);
                    src_ptr = src_end;
                    status = Status.suspension_short_read;
                    continue :sw 1007;
                }
                src_ptr += @as(usize, @intCast(self.buffers.s_do_decode_frame.scratch));
                self.state.pending_pad = 0;
                continue :sw 1010;
            },
            1002 => {
                self.buffers.s_do_decode_frame.scratch = @as(u64, self.state.padding);
                resume_point = 2;
                continue :sw 2;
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
                continue :sw 1011;
            },
            1008 => {
                self.state.p_do_decode_frame = 0;
                continue :sw 1011;
            },
            1009 => {
                self.state.dst_x = 0;
                if (self.state.top_down) {
                    self.state.dst_y = 0;
                    self.state.dst_y_inc = 1;
                } else {
                    self.state.dst_y = self.state.height -% 1;
                    self.state.dst_y_inc = 4294967295;
                }
                v_status = self.state.swizzler.prepare(dst.pixelFormat(), dst.paletteOrElse(self.buffers.scratch[1024..2048]), makePixelFormat(self.state.src_pixfmt), self.buffers.src_palette[0..1024], blend);
                if (!v_status.isOk()) {
                    status = v_status;
                    if (status.isError()) {
                        continue :sw 1011;
                    } else if (status.isSuspension()) {
                        status = Status.error_cannot_return_a_suspension;
                        continue :sw 1011;
                    }
                    continue :sw 1008;
                }
                continue :sw 1013;
            },
            1010 => {
                self.state.call_sequence = 96;
                continue :sw 1008;
            },
            1011 => {
                src.meta.ri = byteDistance(src_ptr, src.data.ptr);
                return status;
            },
            1012 => {
                self.buffers.s_do_decode_frame.scratch = @as(u64, self.state.pending_pad);
                resume_point = 4;
                continue :sw 4;
            },
            1013 => {
                if (self.state.compression == 0) {
                    src.meta.ri = byteDistance(src_ptr, src.data.ptr);
                    v_status = self.swizzleNone(dst, src);
                    src_ptr = src.data.ptr + src.meta.ri;
                } else if (self.state.compression < 3) {
                    src.meta.ri = byteDistance(src_ptr, src.data.ptr);
                    v_status = self.swizzleRle(dst, src);
                    src_ptr = src.data.ptr + src.meta.ri;
                } else if (self.state.compression == 3) {
                    src.meta.ri = byteDistance(src_ptr, src.data.ptr);
                    v_status = self.swizzleBitfields(dst, src);
                    src_ptr = src.data.ptr + src.meta.ri;
                } else {
                    src.meta.ri = byteDistance(src_ptr, src.data.ptr);
                    v_status = self.swizzleLowBitDepth(dst, src);
                    src_ptr = src.data.ptr + src.meta.ri;
                }
                if (v_status.isOk()) {
                    continue :sw 1012;
                } else if (!statusReprEql(v_status.repr, note_internal_note_short_read.repr)) {
                    status = v_status;
                    if (status.isError()) {
                        continue :sw 1011;
                    } else if (status.isSuspension()) {
                        status = Status.error_cannot_return_a_suspension;
                        continue :sw 1011;
                    }
                    continue :sw 1008;
                }
                status = Status.suspension_short_read;
                resume_point = 3;
                continue :sw 1007;
            },
            else => unreachable,
        }
    }

    fn swizzleNone(self: *Decoder, dst: *PixelBuffer, src: *IoBuffer) Status {
        var status: Status = .{};
        var dst_pixfmt: PixelFormat = .{};
        var dst_bits_per_pixel: u32 = 0;
        var v_dst_bytes_per_pixel: u32 = 0;
        var dst_bytes_per_row: u64 = 0;
        var src_bytes_per_pixel: u32 = 0;
        var dst_palette: []u8 = &.{};
        var tab: TableU8 = .{};
        var v_dst: []u8 = &.{};
        var i: u64 = 0;
        var j: u64 = 0;
        var v_n: u64 = 0;
        var src_ptr: [*]const u8 = emptyConstPtr(u8);
        var src_base: [*]const u8 = emptyConstPtr(u8);
        var src_start: [*]const u8 = emptyConstPtr(u8);
        var src_end: [*]const u8 = emptyConstPtr(u8);
        sw: switch (@as(u32, 900)) {
            900 => {
                status = Status.ok;
                dst_pixfmt = .{};
                dst_bits_per_pixel = 0;
                v_dst_bytes_per_pixel = 0;
                dst_bytes_per_row = 0;
                src_bytes_per_pixel = 0;
                dst_palette = &.{};
                tab = .{};
                v_dst = &.{};
                i = 0;
                j = 0;
                v_n = 0;
                src_ptr = emptyConstPtr(u8);
                src_base = emptyConstPtr(u8);
                src_start = emptyConstPtr(u8);
                src_end = emptyConstPtr(u8);
                src_base = src.data.ptr;
                src_start = src_base + src.meta.ri;
                src_ptr = src_start;
                src_end = src_base + src.meta.wi;
                dst_pixfmt = dst.pixelFormat();
                dst_bits_per_pixel = dst_pixfmt.bitsPerPixel();
                if ((dst_bits_per_pixel & 7) != 0) {
                    status = Status.error_unsupported_option;
                    continue :sw 1000;
                }
                v_dst_bytes_per_pixel = dst_bits_per_pixel / 8;
                dst_bytes_per_row = @as(u64, self.state.width *% v_dst_bytes_per_pixel);
                dst_palette = dst.paletteOrElse(self.buffers.scratch[1024..2048]);
                tab = dst.plane(0);
                continue :sw 1001;
            },
            1000 => {
                src.meta.ri = byteDistance(src_ptr, src.data.ptr);
                return status;
            },
            1001 => {
                while (true) {
                    while (self.state.pending_pad > 0) {
                        if (src_end == src_ptr) {
                            status = note_internal_note_short_read;
                            continue :sw 1000;
                        }
                        self.state.pending_pad -%= 1;
                        src_ptr += 1;
                    }
                    while (true) {
                        if (self.state.dst_x == self.state.width) {
                            self.state.dst_x = 0;
                            self.state.dst_y +%= self.state.dst_y_inc;
                            if (self.state.dst_y >= self.state.height) {
                                if (self.state.height > 0) {
                                    self.state.pending_pad = self.state.pad_per_row;
                                }
                                continue :sw 1003;
                            } else if (self.state.pad_per_row != 0) {
                                self.state.pending_pad = self.state.pad_per_row;
                                continue :sw 1001;
                            }
                        }
                        v_dst = privTableU8RowU32(tab, self.state.dst_y);
                        if (dst_bytes_per_row < v_dst.len) {
                            v_dst = subsliceJ(v_dst, dst_bytes_per_row);
                        }
                        i = (@as(u64, self.state.dst_x)) *% (@as(u64, v_dst_bytes_per_pixel));
                        if (i >= v_dst.len) {
                            if (self.state.bits_per_pixel > 32) {
                                status = error_unsupported_bmp_file;
                                continue :sw 1000;
                            }
                            src_bytes_per_pixel = self.state.bits_per_pixel / 8;
                            if (src_bytes_per_pixel == 0) {
                                status = error_unsupported_bmp_file;
                                continue :sw 1000;
                            }
                            v_n = (byteDistance(src_end, src_ptr)) / (@as(u64, src_bytes_per_pixel));
                            v_n = @as(u64, @min(v_n, @as(u64, self.state.width -% self.state.dst_x)));
                            j = v_n;
                            while (j >= 8) {
                                if ((byteDistance(src_end, src_ptr)) >= (@as(u64, src_bytes_per_pixel *% 8))) {
                                    src_ptr += @as(usize, @intCast(src_bytes_per_pixel *% 8));
                                }
                                j -%= 8;
                            }
                            while (j > 0) {
                                if ((byteDistance(src_end, src_ptr)) >= (@as(u64, src_bytes_per_pixel))) {
                                    src_ptr += @as(usize, @intCast(src_bytes_per_pixel));
                                }
                                j -%= 1;
                            }
                        } else {
                            v_n = self.state.swizzler.swizzleInterleavedFromReader(subsliceI(v_dst, i), dst_palette, &src_ptr, src_end);
                        }
                        if (v_n == 0) {
                            status = note_internal_note_short_read;
                            continue :sw 1000;
                        }
                        self.state.dst_x +|= @as(u32, @truncate(v_n));
                    }
                }
                continue :sw 1003;
            },
            1003 => {
                status = Status.ok;
                continue :sw 1000;
            },
            else => unreachable,
        }
    }

    fn swizzleRle(self: *Decoder, dst: *PixelBuffer, src: *IoBuffer) Status {
        var status: Status = .{};
        var dst_pixfmt: PixelFormat = .{};
        var dst_bits_per_pixel: u32 = 0;
        var v_dst_bytes_per_pixel: u32 = 0;
        var dst_bytes_per_row: u64 = 0;
        var dst_palette: []u8 = &.{};
        var tab: TableU8 = .{};
        var v_row: []u8 = &.{};
        var v_dst: []u8 = &.{};
        var i: u64 = 0;
        var v_n: u64 = 0;
        var p0: u32 = 0;
        var code: u8 = 0;
        var indexes: [2]u8 = @splat(0);
        var rle_state: u32 = 0;
        var chunk_bits: u32 = 0;
        var chunk_count: u32 = 0;
        var src_ptr: [*]const u8 = emptyConstPtr(u8);
        var src_base: [*]const u8 = emptyConstPtr(u8);
        var src_start: [*]const u8 = emptyConstPtr(u8);
        var src_end: [*]const u8 = emptyConstPtr(u8);
        sw: switch (@as(u32, 900)) {
            900 => {
                status = Status.ok;
                dst_pixfmt = .{};
                dst_bits_per_pixel = 0;
                v_dst_bytes_per_pixel = 0;
                dst_bytes_per_row = 0;
                dst_palette = &.{};
                tab = .{};
                v_row = &.{};
                v_dst = &.{};
                i = 0;
                v_n = 0;
                p0 = 0;
                code = 0;
                indexes = std.mem.zeroes([2]u8);
                rle_state = 0;
                chunk_bits = 0;
                chunk_count = 0;
                src_ptr = emptyConstPtr(u8);
                src_base = emptyConstPtr(u8);
                src_start = emptyConstPtr(u8);
                src_end = emptyConstPtr(u8);
                src_base = src.data.ptr;
                src_start = src_base + src.meta.ri;
                src_ptr = src_start;
                src_end = src_base + src.meta.wi;
                dst_pixfmt = dst.pixelFormat();
                dst_bits_per_pixel = dst_pixfmt.bitsPerPixel();
                if ((dst_bits_per_pixel & 7) != 0) {
                    status = Status.error_unsupported_option;
                    continue :sw 1000;
                }
                v_dst_bytes_per_pixel = dst_bits_per_pixel / 8;
                dst_bytes_per_row = @as(u64, self.state.width *% v_dst_bytes_per_pixel);
                dst_palette = dst.paletteOrElse(self.buffers.scratch[1024..2048]);
                tab = dst.plane(0);
                rle_state = self.state.rle_state;
                continue :sw 1003;
            },
            1000 => {
                src.meta.ri = byteDistance(src_ptr, src.data.ptr);
                return status;
            },
            1003 => {
                v_row = privTableU8RowU32(tab, self.state.dst_y);
                if (dst_bytes_per_row < v_row.len) {
                    v_row = subsliceJ(v_row, dst_bytes_per_row);
                }
                continue :sw 1004;
            },
            1004 => {
                while (true) {
                    i = (@as(u64, self.state.dst_x)) *% (@as(u64, v_dst_bytes_per_pixel));
                    if (i <= v_row.len) {
                        v_dst = subsliceI(v_row, i);
                    } else {
                        v_dst = &.{};
                    }
                    while (true) {
                        if (rle_state == 0) {
                            if ((byteDistance(src_end, src_ptr)) < 1) {
                                break;
                            }
                            code = peekU8(src_ptr);
                            src_ptr += 1;
                            if (@as(u32, code) == 0) {
                                rle_state = 2;
                                continue;
                            }
                            self.state.rle_length = @as(u32, code);
                            rle_state = 1;
                            continue;
                        } else if (rle_state == 1) {
                            if ((byteDistance(src_end, src_ptr)) < 1) {
                                break;
                            }
                            code = peekU8(src_ptr);
                            src_ptr += 1;
                            if (self.state.bits_per_pixel == 8) {
                                p0 = 0;
                                while (p0 < self.state.rle_length) {
                                    self.buffers.scratch[@intCast(p0)] = code;
                                    p0 +%= 1;
                                }
                            } else {
                                indexes[0] = @as(u8, @bitCast(@as(i8, @truncate(@as(i32, code) >> 4))));
                                indexes[1] = @as(u8, @truncate(@as(u32, code) & 15));
                                p0 = 0;
                                while (p0 < self.state.rle_length) {
                                    self.buffers.scratch[@intCast(p0)] = indexes[0];
                                    self.buffers.scratch[@as(usize, @intCast(p0 +% 1))] = indexes[1];
                                    p0 +%= 2;
                                }
                            }
                            _ = self.state.swizzler.swizzleInterleavedFromSlice(v_dst, dst_palette, self.buffers.scratch[0..@as(usize, @intCast(self.state.rle_length))]);
                            self.state.dst_x +|= self.state.rle_length;
                            rle_state = 0;
                            continue :sw 1004;
                        } else if (rle_state == 2) {
                            if ((byteDistance(src_end, src_ptr)) < 1) {
                                break;
                            }
                            code = peekU8(src_ptr);
                            src_ptr += 1;
                            if (@as(u32, code) < 2) {
                                if ((self.state.dst_y >= self.state.height) and (@as(u32, code) == 0)) {
                                    status = error_bad_rle_compression;
                                    continue :sw 1000;
                                }
                                _ = self.state.swizzler.swizzleInterleavedTransparentBlack(v_dst, dst_palette, 18446744073709551615);
                                self.state.dst_x = 0;
                                self.state.dst_y +%= self.state.dst_y_inc;
                                if (@as(u32, code) > 0) {
                                    continue :sw 1005;
                                }
                                rle_state = 0;
                                continue :sw 1003;
                            } else if (@as(u32, code) == 2) {
                                rle_state = 4;
                                continue;
                            }
                            self.state.rle_length = @as(u32, code);
                            self.state.rle_padded = (self.state.bits_per_pixel == 8) and (@as(u32, @as(u8, @truncate(@as(u32, code) & 1))) != 0);
                            rle_state = 3;
                            continue;
                        } else if (rle_state == 3) {
                            if (self.state.bits_per_pixel == 8) {
                                v_n = self.state.swizzler.limitedSwizzleU32InterleavedFromReader(self.state.rle_length, v_dst, dst_palette, &src_ptr, src_end);
                                self.state.dst_x +|= @as(u32, @truncate(v_n));
                                self.state.rle_length -|= @as(u32, @truncate(v_n));
                            } else {
                                chunk_count = (self.state.rle_length +% 3) / 4;
                                p0 = 0;
                                while ((chunk_count > 0) and ((byteDistance(src_end, src_ptr)) >= 2)) {
                                    chunk_bits = @as(u32, peekU16BE(src_ptr));
                                    src_ptr += 2;
                                    self.buffers.scratch[@intCast(p0)] = @as(u8, @truncate(15 & (chunk_bits >> 12)));
                                    self.buffers.scratch[@as(usize, @intCast(p0 +% 1))] = @as(u8, @truncate(15 & (chunk_bits >> 8)));
                                    self.buffers.scratch[@as(usize, @intCast(p0 +% 2))] = @as(u8, @truncate(15 & (chunk_bits >> 4)));
                                    self.buffers.scratch[@as(usize, @intCast(p0 +% 3))] = @as(u8, @truncate(15 & chunk_bits));
                                    p0 = (p0 & 255) +% 4;
                                    chunk_count -%= 1;
                                }
                                p0 = @as(u32, @min(p0, self.state.rle_length));
                                _ = self.state.swizzler.swizzleInterleavedFromSlice(v_dst, dst_palette, self.buffers.scratch[0..@as(usize, @intCast(p0))]);
                                self.state.dst_x +|= p0;
                                self.state.rle_length -|= p0;
                            }
                            if (self.state.rle_length > 0) {
                                break;
                            }
                            if (self.state.rle_padded) {
                                if ((byteDistance(src_end, src_ptr)) < 1) {
                                    break;
                                }
                                src_ptr += 1;
                                self.state.rle_padded = false;
                            }
                            rle_state = 0;
                            continue :sw 1004;
                        } else if (rle_state == 4) {
                            if ((byteDistance(src_end, src_ptr)) < 1) {
                                break;
                            }
                            self.state.rle_delta_x = peekU8(src_ptr);
                            src_ptr += 1;
                            rle_state = 5;
                            continue;
                        }
                        if ((byteDistance(src_end, src_ptr)) < 1) {
                            break;
                        }
                        code = peekU8(src_ptr);
                        src_ptr += 1;
                        if (@as(u32, self.state.rle_delta_x) > 0) {
                            _ = self.state.swizzler.swizzleInterleavedTransparentBlack(v_dst, dst_palette, @as(u64, self.state.rle_delta_x));
                            self.state.dst_x +|= @as(u32, self.state.rle_delta_x);
                            self.state.rle_delta_x = 0;
                            if (self.state.dst_x > self.state.width) {
                                status = error_bad_rle_compression;
                                continue :sw 1000;
                            }
                        }
                        if (@as(u32, code) > 0) {
                            code -%= 1;
                            while (true) {
                                self.state.dst_y +%= self.state.dst_y_inc;
                                if (self.state.dst_y >= self.state.height) {
                                    status = error_bad_rle_compression;
                                    continue :sw 1000;
                                }
                                v_row = privTableU8RowU32(tab, self.state.dst_y);
                                if (dst_bytes_per_row < v_row.len) {
                                    v_row = subsliceJ(v_row, dst_bytes_per_row);
                                }
                                if (@as(u32, code) <= 0) {
                                    _ = self.state.swizzler.swizzleInterleavedTransparentBlack(v_row, dst_palette, @as(u64, self.state.dst_x));
                                    break;
                                }
                                _ = self.state.swizzler.swizzleInterleavedTransparentBlack(v_row, dst_palette, 18446744073709551615);
                                code -%= 1;
                            }
                        }
                        rle_state = 0;
                        continue :sw 1004;
                    }
                    self.state.rle_state = rle_state;
                    status = note_internal_note_short_read;
                    continue :sw 1000;
                }
                continue :sw 1003;
            },
            1005 => {
                while (self.state.dst_y < self.state.height) {
                    v_row = privTableU8RowU32(tab, self.state.dst_y);
                    if (dst_bytes_per_row < v_row.len) {
                        v_row = subsliceJ(v_row, dst_bytes_per_row);
                    }
                    _ = self.state.swizzler.swizzleInterleavedTransparentBlack(v_row, dst_palette, 18446744073709551615);
                    self.state.dst_y +%= self.state.dst_y_inc;
                }
                status = Status.ok;
                continue :sw 1000;
            },
            else => unreachable,
        }
    }

    fn swizzleBitfields(self: *Decoder, dst: *PixelBuffer, src: *IoBuffer) Status {
        var status: Status = .{};
        var dst_pixfmt: PixelFormat = .{};
        var dst_bits_per_pixel: u32 = 0;
        var v_dst_bytes_per_pixel: u32 = 0;
        var dst_bytes_per_row: u64 = 0;
        var dst_palette: []u8 = &.{};
        var tab: TableU8 = .{};
        var v_dst: []u8 = &.{};
        var i: u64 = 0;
        var v_n: u64 = 0;
        var p0: u32 = 0;
        var p1: u32 = 0;
        var p1_temp: u32 = 0;
        var num_bits: u32 = 0;
        var c: u32 = 0;
        var c32: u32 = 0;
        var channel: u32 = 0;
        var src_ptr: [*]const u8 = emptyConstPtr(u8);
        var src_base: [*]const u8 = emptyConstPtr(u8);
        var src_start: [*]const u8 = emptyConstPtr(u8);
        var src_end: [*]const u8 = emptyConstPtr(u8);
        sw: switch (@as(u32, 900)) {
            900 => {
                status = Status.ok;
                dst_pixfmt = .{};
                dst_bits_per_pixel = 0;
                v_dst_bytes_per_pixel = 0;
                dst_bytes_per_row = 0;
                dst_palette = &.{};
                tab = .{};
                v_dst = &.{};
                i = 0;
                v_n = 0;
                p0 = 0;
                p1 = 0;
                p1_temp = 0;
                num_bits = 0;
                c = 0;
                c32 = 0;
                channel = 0;
                src_ptr = emptyConstPtr(u8);
                src_base = emptyConstPtr(u8);
                src_start = emptyConstPtr(u8);
                src_end = emptyConstPtr(u8);
                src_base = src.data.ptr;
                src_start = src_base + src.meta.ri;
                src_ptr = src_start;
                src_end = src_base + src.meta.wi;
                dst_pixfmt = dst.pixelFormat();
                dst_bits_per_pixel = dst_pixfmt.bitsPerPixel();
                if ((dst_bits_per_pixel & 7) != 0) {
                    status = Status.error_unsupported_option;
                    continue :sw 1000;
                }
                v_dst_bytes_per_pixel = dst_bits_per_pixel / 8;
                dst_bytes_per_row = @as(u64, self.state.width *% v_dst_bytes_per_pixel);
                dst_palette = dst.paletteOrElse(self.buffers.scratch[1024..2048]);
                tab = dst.plane(0);
                continue :sw 1001;
            },
            1000 => {
                src.meta.ri = byteDistance(src_ptr, src.data.ptr);
                return status;
            },
            1001 => {
                while (true) {
                    while (self.state.pending_pad > 0) {
                        if (src_end == src_ptr) {
                            status = note_internal_note_short_read;
                            continue :sw 1000;
                        }
                        self.state.pending_pad -%= 1;
                        src_ptr += 1;
                    }
                    while (true) {
                        if (self.state.dst_x == self.state.width) {
                            self.state.dst_x = 0;
                            self.state.dst_y +%= self.state.dst_y_inc;
                            if (self.state.dst_y >= self.state.height) {
                                if (self.state.height > 0) {
                                    self.state.pending_pad = self.state.pad_per_row;
                                }
                                continue :sw 1003;
                            } else if (self.state.pad_per_row != 0) {
                                self.state.pending_pad = self.state.pad_per_row;
                                continue :sw 1001;
                            }
                        }
                        p1_temp = self.state.width -% self.state.dst_x;
                        p1 = @as(u32, @min(p1_temp, 256));
                        p0 = 0;
                        while (p0 < p1) {
                            if (self.state.bits_per_pixel == 16) {
                                if ((byteDistance(src_end, src_ptr)) < 2) {
                                    break;
                                }
                                c32 = @as(u32, peekU16LE(src_ptr));
                                src_ptr += 2;
                            } else {
                                if ((byteDistance(src_end, src_ptr)) < 4) {
                                    break;
                                }
                                c32 = peekU32LE(src_ptr);
                                src_ptr += 4;
                            }
                            channel = 0;
                            while (channel < 4) {
                                if (@as(u32, self.state.channel_num_bits[@intCast(channel)]) == 0) {
                                    self.buffers.scratch[@as(usize, @intCast((8 *% p0) +% (2 *% channel)))] = 255;
                                    self.buffers.scratch[@as(usize, @intCast(((8 *% p0) +% (2 *% channel)) +% 1))] = 255;
                                } else {
                                    c = (c32 & self.state.channel_masks[@intCast(channel)]) >> @intCast(@as(i32, self.state.channel_shifts[@intCast(channel)]));
                                    num_bits = @as(u32, self.state.channel_num_bits[@intCast(channel)]);
                                    while (num_bits < 16) {
                                        c |= c << @intCast(num_bits);
                                        num_bits *%= 2;
                                    }
                                    c >>= @intCast(num_bits -% 16);
                                    self.buffers.scratch[@as(usize, @intCast((8 *% p0) +% (2 *% channel)))] = @as(u8, @truncate(c));
                                    self.buffers.scratch[@as(usize, @intCast(((8 *% p0) +% (2 *% channel)) +% 1))] = @as(u8, @truncate(c >> 8));
                                }
                                channel +%= 1;
                            }
                            p0 +%= 1;
                        }
                        v_dst = privTableU8RowU32(tab, self.state.dst_y);
                        if (dst_bytes_per_row < v_dst.len) {
                            v_dst = subsliceJ(v_dst, dst_bytes_per_row);
                        }
                        i = (@as(u64, self.state.dst_x)) *% (@as(u64, v_dst_bytes_per_pixel));
                        if (i >= v_dst.len) {
                            v_n = @as(u64, p0);
                        } else {
                            v_n = self.state.swizzler.swizzleInterleavedFromSlice(subsliceI(v_dst, i), dst_palette, self.buffers.scratch[0..@as(usize, @intCast(8 *% p0))]);
                        }
                        if (v_n == 0) {
                            status = note_internal_note_short_read;
                            continue :sw 1000;
                        }
                        self.state.dst_x +|= @as(u32, @truncate(v_n));
                    }
                }
                continue :sw 1003;
            },
            1003 => {
                status = Status.ok;
                continue :sw 1000;
            },
            else => unreachable,
        }
    }

    fn swizzleLowBitDepth(self: *Decoder, dst: *PixelBuffer, src: *IoBuffer) Status {
        var status: Status = .{};
        var dst_pixfmt: PixelFormat = .{};
        var dst_bits_per_pixel: u32 = 0;
        var v_dst_bytes_per_pixel: u32 = 0;
        var dst_bytes_per_row: u64 = 0;
        var dst_palette: []u8 = &.{};
        var tab: TableU8 = .{};
        var v_dst: []u8 = &.{};
        var i: u64 = 0;
        var v_n: u64 = 0;
        var p0: u32 = 0;
        var chunk_bits: u32 = 0;
        var chunk_count: u32 = 0;
        var pixels_per_chunk: u32 = 0;
        var src_ptr: [*]const u8 = emptyConstPtr(u8);
        var src_base: [*]const u8 = emptyConstPtr(u8);
        var src_start: [*]const u8 = emptyConstPtr(u8);
        var src_end: [*]const u8 = emptyConstPtr(u8);
        sw: switch (@as(u32, 900)) {
            900 => {
                status = Status.ok;
                dst_pixfmt = .{};
                dst_bits_per_pixel = 0;
                v_dst_bytes_per_pixel = 0;
                dst_bytes_per_row = 0;
                dst_palette = &.{};
                tab = .{};
                v_dst = &.{};
                i = 0;
                v_n = 0;
                p0 = 0;
                chunk_bits = 0;
                chunk_count = 0;
                pixels_per_chunk = 0;
                src_ptr = emptyConstPtr(u8);
                src_base = emptyConstPtr(u8);
                src_start = emptyConstPtr(u8);
                src_end = emptyConstPtr(u8);
                src_base = src.data.ptr;
                src_start = src_base + src.meta.ri;
                src_ptr = src_start;
                src_end = src_base + src.meta.wi;
                dst_pixfmt = dst.pixelFormat();
                dst_bits_per_pixel = dst_pixfmt.bitsPerPixel();
                if ((dst_bits_per_pixel & 7) != 0) {
                    status = Status.error_unsupported_option;
                    continue :sw 1000;
                }
                v_dst_bytes_per_pixel = dst_bits_per_pixel / 8;
                dst_bytes_per_row = @as(u64, self.state.width *% v_dst_bytes_per_pixel);
                dst_palette = dst.paletteOrElse(self.buffers.scratch[1024..2048]);
                tab = dst.plane(0);
                while (true) {
                    if (self.state.dst_x == self.state.width) {
                        self.state.dst_x = 0;
                        self.state.dst_y +%= self.state.dst_y_inc;
                        if (self.state.dst_y >= self.state.height) {
                            break;
                        }
                    }
                    v_dst = privTableU8RowU32(tab, self.state.dst_y);
                    if (dst_bytes_per_row < v_dst.len) {
                        v_dst = subsliceJ(v_dst, dst_bytes_per_row);
                    }
                    i = (@as(u64, self.state.dst_x)) *% (@as(u64, v_dst_bytes_per_pixel));
                    if (i >= v_dst.len) {
                        if (self.state.bits_per_pixel == 1) {
                            chunk_count = ((self.state.width -| self.state.dst_x) +% 31) / 32;
                            pixels_per_chunk = 32;
                        } else if (self.state.bits_per_pixel == 2) {
                            chunk_count = ((self.state.width -| self.state.dst_x) +% 15) / 16;
                            pixels_per_chunk = 16;
                        } else {
                            chunk_count = ((self.state.width -| self.state.dst_x) +% 7) / 8;
                            pixels_per_chunk = 8;
                        }
                        while ((chunk_count >= 64) and ((byteDistance(src_end, src_ptr)) >= 256)) {
                            src_ptr += 256;
                            self.state.dst_x = @as(u32, @min(self.state.width, self.state.dst_x +% (pixels_per_chunk *% 64)));
                            chunk_count -%= 64;
                        }
                        while ((chunk_count >= 8) and ((byteDistance(src_end, src_ptr)) >= 32)) {
                            src_ptr += 32;
                            self.state.dst_x = @as(u32, @min(self.state.width, self.state.dst_x +% (pixels_per_chunk *% 8)));
                            chunk_count -%= 8;
                        }
                        while (chunk_count > 0) {
                            if ((byteDistance(src_end, src_ptr)) < 4) {
                                status = note_internal_note_short_read;
                                continue :sw 1000;
                            }
                            src_ptr += 4;
                            self.state.dst_x = @as(u32, @min(self.state.width, self.state.dst_x +% pixels_per_chunk));
                            chunk_count -%= 1;
                        }
                        continue;
                    }
                    v_dst = subsliceI(v_dst, i);
                    p0 = 0;
                    if (self.state.bits_per_pixel == 1) {
                        chunk_count = ((self.state.width -| self.state.dst_x) +% 31) / 32;
                        chunk_count = @as(u32, @min(chunk_count, 16));
                        while ((chunk_count > 0) and ((byteDistance(src_end, src_ptr)) >= 4)) {
                            chunk_bits = peekU32BE(src_ptr);
                            src_ptr += 4;
                            self.buffers.scratch[@intCast(p0)] = @as(u8, @truncate(1 & (chunk_bits >> 31)));
                            self.buffers.scratch[@as(usize, @intCast(p0 +% 1))] = @as(u8, @truncate(1 & (chunk_bits >> 30)));
                            self.buffers.scratch[@as(usize, @intCast(p0 +% 2))] = @as(u8, @truncate(1 & (chunk_bits >> 29)));
                            self.buffers.scratch[@as(usize, @intCast(p0 +% 3))] = @as(u8, @truncate(1 & (chunk_bits >> 28)));
                            self.buffers.scratch[@as(usize, @intCast(p0 +% 4))] = @as(u8, @truncate(1 & (chunk_bits >> 27)));
                            self.buffers.scratch[@as(usize, @intCast(p0 +% 5))] = @as(u8, @truncate(1 & (chunk_bits >> 26)));
                            self.buffers.scratch[@as(usize, @intCast(p0 +% 6))] = @as(u8, @truncate(1 & (chunk_bits >> 25)));
                            self.buffers.scratch[@as(usize, @intCast(p0 +% 7))] = @as(u8, @truncate(1 & (chunk_bits >> 24)));
                            self.buffers.scratch[@as(usize, @intCast(p0 +% 8))] = @as(u8, @truncate(1 & (chunk_bits >> 23)));
                            self.buffers.scratch[@as(usize, @intCast(p0 +% 9))] = @as(u8, @truncate(1 & (chunk_bits >> 22)));
                            self.buffers.scratch[@as(usize, @intCast(p0 +% 10))] = @as(u8, @truncate(1 & (chunk_bits >> 21)));
                            self.buffers.scratch[@as(usize, @intCast(p0 +% 11))] = @as(u8, @truncate(1 & (chunk_bits >> 20)));
                            self.buffers.scratch[@as(usize, @intCast(p0 +% 12))] = @as(u8, @truncate(1 & (chunk_bits >> 19)));
                            self.buffers.scratch[@as(usize, @intCast(p0 +% 13))] = @as(u8, @truncate(1 & (chunk_bits >> 18)));
                            self.buffers.scratch[@as(usize, @intCast(p0 +% 14))] = @as(u8, @truncate(1 & (chunk_bits >> 17)));
                            self.buffers.scratch[@as(usize, @intCast(p0 +% 15))] = @as(u8, @truncate(1 & (chunk_bits >> 16)));
                            self.buffers.scratch[@as(usize, @intCast(p0 +% 16))] = @as(u8, @truncate(1 & (chunk_bits >> 15)));
                            self.buffers.scratch[@as(usize, @intCast(p0 +% 17))] = @as(u8, @truncate(1 & (chunk_bits >> 14)));
                            self.buffers.scratch[@as(usize, @intCast(p0 +% 18))] = @as(u8, @truncate(1 & (chunk_bits >> 13)));
                            self.buffers.scratch[@as(usize, @intCast(p0 +% 19))] = @as(u8, @truncate(1 & (chunk_bits >> 12)));
                            self.buffers.scratch[@as(usize, @intCast(p0 +% 20))] = @as(u8, @truncate(1 & (chunk_bits >> 11)));
                            self.buffers.scratch[@as(usize, @intCast(p0 +% 21))] = @as(u8, @truncate(1 & (chunk_bits >> 10)));
                            self.buffers.scratch[@as(usize, @intCast(p0 +% 22))] = @as(u8, @truncate(1 & (chunk_bits >> 9)));
                            self.buffers.scratch[@as(usize, @intCast(p0 +% 23))] = @as(u8, @truncate(1 & (chunk_bits >> 8)));
                            self.buffers.scratch[@as(usize, @intCast(p0 +% 24))] = @as(u8, @truncate(1 & (chunk_bits >> 7)));
                            self.buffers.scratch[@as(usize, @intCast(p0 +% 25))] = @as(u8, @truncate(1 & (chunk_bits >> 6)));
                            self.buffers.scratch[@as(usize, @intCast(p0 +% 26))] = @as(u8, @truncate(1 & (chunk_bits >> 5)));
                            self.buffers.scratch[@as(usize, @intCast(p0 +% 27))] = @as(u8, @truncate(1 & (chunk_bits >> 4)));
                            self.buffers.scratch[@as(usize, @intCast(p0 +% 28))] = @as(u8, @truncate(1 & (chunk_bits >> 3)));
                            self.buffers.scratch[@as(usize, @intCast(p0 +% 29))] = @as(u8, @truncate(1 & (chunk_bits >> 2)));
                            self.buffers.scratch[@as(usize, @intCast(p0 +% 30))] = @as(u8, @truncate(1 & (chunk_bits >> 1)));
                            self.buffers.scratch[@as(usize, @intCast(p0 +% 31))] = @as(u8, @truncate(1 & chunk_bits));
                            p0 = (p0 & 511) +% 32;
                            chunk_count -%= 1;
                        }
                    } else if (self.state.bits_per_pixel == 2) {
                        chunk_count = ((self.state.width -| self.state.dst_x) +% 15) / 16;
                        chunk_count = @as(u32, @min(chunk_count, 32));
                        while ((chunk_count > 0) and ((byteDistance(src_end, src_ptr)) >= 4)) {
                            chunk_bits = peekU32BE(src_ptr);
                            src_ptr += 4;
                            self.buffers.scratch[@intCast(p0)] = @as(u8, @truncate(3 & (chunk_bits >> 30)));
                            self.buffers.scratch[@as(usize, @intCast(p0 +% 1))] = @as(u8, @truncate(3 & (chunk_bits >> 28)));
                            self.buffers.scratch[@as(usize, @intCast(p0 +% 2))] = @as(u8, @truncate(3 & (chunk_bits >> 26)));
                            self.buffers.scratch[@as(usize, @intCast(p0 +% 3))] = @as(u8, @truncate(3 & (chunk_bits >> 24)));
                            self.buffers.scratch[@as(usize, @intCast(p0 +% 4))] = @as(u8, @truncate(3 & (chunk_bits >> 22)));
                            self.buffers.scratch[@as(usize, @intCast(p0 +% 5))] = @as(u8, @truncate(3 & (chunk_bits >> 20)));
                            self.buffers.scratch[@as(usize, @intCast(p0 +% 6))] = @as(u8, @truncate(3 & (chunk_bits >> 18)));
                            self.buffers.scratch[@as(usize, @intCast(p0 +% 7))] = @as(u8, @truncate(3 & (chunk_bits >> 16)));
                            self.buffers.scratch[@as(usize, @intCast(p0 +% 8))] = @as(u8, @truncate(3 & (chunk_bits >> 14)));
                            self.buffers.scratch[@as(usize, @intCast(p0 +% 9))] = @as(u8, @truncate(3 & (chunk_bits >> 12)));
                            self.buffers.scratch[@as(usize, @intCast(p0 +% 10))] = @as(u8, @truncate(3 & (chunk_bits >> 10)));
                            self.buffers.scratch[@as(usize, @intCast(p0 +% 11))] = @as(u8, @truncate(3 & (chunk_bits >> 8)));
                            self.buffers.scratch[@as(usize, @intCast(p0 +% 12))] = @as(u8, @truncate(3 & (chunk_bits >> 6)));
                            self.buffers.scratch[@as(usize, @intCast(p0 +% 13))] = @as(u8, @truncate(3 & (chunk_bits >> 4)));
                            self.buffers.scratch[@as(usize, @intCast(p0 +% 14))] = @as(u8, @truncate(3 & (chunk_bits >> 2)));
                            self.buffers.scratch[@as(usize, @intCast(p0 +% 15))] = @as(u8, @truncate(3 & chunk_bits));
                            p0 = (p0 & 511) +% 16;
                            chunk_count -%= 1;
                        }
                    } else {
                        chunk_count = ((self.state.width -| self.state.dst_x) +% 7) / 8;
                        chunk_count = @as(u32, @min(chunk_count, 64));
                        while ((chunk_count > 0) and ((byteDistance(src_end, src_ptr)) >= 4)) {
                            chunk_bits = peekU32BE(src_ptr);
                            src_ptr += 4;
                            self.buffers.scratch[@intCast(p0)] = @as(u8, @truncate(15 & (chunk_bits >> 28)));
                            self.buffers.scratch[@as(usize, @intCast(p0 +% 1))] = @as(u8, @truncate(15 & (chunk_bits >> 24)));
                            self.buffers.scratch[@as(usize, @intCast(p0 +% 2))] = @as(u8, @truncate(15 & (chunk_bits >> 20)));
                            self.buffers.scratch[@as(usize, @intCast(p0 +% 3))] = @as(u8, @truncate(15 & (chunk_bits >> 16)));
                            self.buffers.scratch[@as(usize, @intCast(p0 +% 4))] = @as(u8, @truncate(15 & (chunk_bits >> 12)));
                            self.buffers.scratch[@as(usize, @intCast(p0 +% 5))] = @as(u8, @truncate(15 & (chunk_bits >> 8)));
                            self.buffers.scratch[@as(usize, @intCast(p0 +% 6))] = @as(u8, @truncate(15 & (chunk_bits >> 4)));
                            self.buffers.scratch[@as(usize, @intCast(p0 +% 7))] = @as(u8, @truncate(15 & chunk_bits));
                            p0 = (p0 & 511) +% 8;
                            chunk_count -%= 1;
                        }
                    }
                    p0 = @as(u32, @min(p0, self.state.width -| self.state.dst_x));
                    v_n = self.state.swizzler.swizzleInterleavedFromSlice(v_dst, dst_palette, self.buffers.scratch[0..@as(usize, @intCast(p0))]);
                    if (v_n == 0) {
                        status = note_internal_note_short_read;
                        continue :sw 1000;
                    }
                    self.state.dst_x +|= @as(u32, @truncate(v_n));
                }
                status = Status.ok;
                continue :sw 1000;
            },
            1000 => {
                src.meta.ri = byteDistance(src_ptr, src.data.ptr);
                return status;
            },
            else => unreachable,
        }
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
        if (a_index != 0) {
            return Status.error_bad_argument;
        }
        self.state.call_sequence = 40;
        self.state.frame_config_io_position = io_position;
        return Status.ok;
    }

    pub fn setReportMetadata(self: *Decoder, fourcc: u32, report: bool) void {
        _ = self;
        _ = fourcc;
        _ = report;
        return;
    }

    pub fn tellMeMore(self: *Decoder, dst: ?*IoBuffer, minfo: ?*MoreInformation, src: ?*IoBuffer) Status {
        var t_0: Status = .{};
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
        var status: Status = Status.ok;
        var v_status: Status = Status.ok;
        var resume_point: u32 = self.state.p_tell_me_more;
        sw: switch (resume_point) {
            0, 1 => continue :sw 1002,
            1002 => {
                {
                    t_0 = self.doTellMeMore(dst, minfo, src);
                    v_status = t_0;
                }
                if ((statusReprEql(v_status.repr, Status.suspension_short_read.repr)) and ((src != null) and src.?.meta.closed)) {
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
                self.state.p_tell_me_more = if (status.isSuspension()) resume_point else 0;
                self.state.active_coroutine = if (status.isSuspension()) 4 else 0;
                continue :sw 1003;
            },
            1003 => {
                if (status.isError()) {
                    self.state.magic = MAGIC_DISABLED;
                }
                return status;
            },
            1004 => {
                self.state.p_tell_me_more = 0;
                continue :sw 1003;
            },
            else => unreachable,
        }
    }

    fn doTellMeMore(self: *Decoder, dst: ?*IoBuffer, minfo: ?*MoreInformation, src: ?*IoBuffer) Status {
        _ = dst;
        _ = src;
        var status: Status = .{};
        sw: switch (@as(u32, 900)) {
            900 => {
                status = Status.ok;
                if (self.state.io_redirect_fourcc <= 1) {
                    status = Status.error_no_more_information;
                    continue :sw 1000;
                }
                if (minfo != null) {
                    minfo.?.set(1, self.state.io_redirect_fourcc, 0, self.state.io_redirect_pos, 18446744073709551615);
                }
                self.state.io_redirect_fourcc = 1;
                continue :sw 1000;
            },
            1000 => return status,
            else => unreachable,
        }
    }

    pub fn workbufLen(self: *const Decoder) RangeIIU64 {
        if ((self.state.magic != MAGIC_OK) and (self.state.magic != MAGIC_DISABLED)) {
            return RangeIIU64{};
        }
        return makeRangeIiU64(0, 0);
    }

    fn readPalette(self: *Decoder, src: *IoBuffer) Status {
        var t_0: u32 = 0;
        var t_1: u32 = 0;
        var status: Status = Status.ok;
        var i: u32 = 0;
        var argb: u32 = 0;
        var src_ptr: [*]const u8 = emptyConstPtr(u8);
        var src_base: [*]const u8 = emptyConstPtr(u8);
        var src_start: [*]const u8 = emptyConstPtr(u8);
        var src_end: [*]const u8 = emptyConstPtr(u8);
        src_base = src.data.ptr;
        src_start = src_base + src.meta.ri;
        src_ptr = src_start;
        src_end = src_base + src.meta.wi;
        var resume_point: u32 = self.state.p_read_palette;
        if (resume_point != 0) {
            i = self.buffers.s_read_palette.i;
        }
        sw: switch (resume_point) {
            0 => {
                if (self.state.bitmap_info_len == 12) continue :sw 1005 else continue :sw 1012;
            },
            1 => {
                if (ptrDiffU8(src_end, src_ptr) >= 3) continue :sw 1007 else continue :sw 1009;
            },
            2 => {
                while (true) {
                    if (src_ptr == src_end) {
                        status = Status.suspension_short_read;
                        continue :sw 1010;
                    }
                    const scratch: *u64 = &self.buffers.s_read_palette.scratch;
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
                continue :sw 1008;
            },
            3 => {
                if (ptrDiffU8(src_end, src_ptr) >= 4) continue :sw 1014 else continue :sw 1016;
            },
            4 => {
                while (true) {
                    if (src_ptr == src_end) {
                        status = Status.suspension_short_read;
                        continue :sw 1010;
                    }
                    const scratch_1: *u64 = &self.buffers.s_read_palette.scratch;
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
                continue :sw 1015;
            },
            1002 => {
                while (i < 256) {
                    self.buffers.src_palette[@as(usize, @intCast(4 *% i))] = 0;
                    self.buffers.src_palette[@as(usize, @intCast((4 *% i) +% 1))] = 0;
                    self.buffers.src_palette[@as(usize, @intCast((4 *% i) +% 2))] = 0;
                    self.buffers.src_palette[@as(usize, @intCast((4 *% i) +% 3))] = 255;
                    i +%= 1;
                }
                self.state.p_read_palette = 0;
                continue :sw 1018;
            },
            1005 => {
                if ((i < 256) and (self.state.padding >= 3)) continue :sw 1006 else continue :sw 1002;
            },
            1006 => {
                self.state.padding -%= 3;
                resume_point = 1;
                continue :sw 1;
            },
            1007 => {
                {
                    t_0 = peekU24LE(src_ptr);
                    src_ptr += 3;
                }
                continue :sw 1008;
            },
            1008 => {
                argb = t_0;
                argb |= 4278190080;
                self.buffers.src_palette[@as(usize, @intCast(4 *% i))] = @as(u8, @truncate(argb));
                self.buffers.src_palette[@as(usize, @intCast((4 *% i) +% 1))] = @as(u8, @truncate(argb >> 8));
                self.buffers.src_palette[@as(usize, @intCast((4 *% i) +% 2))] = @as(u8, @truncate(argb >> 16));
                self.buffers.src_palette[@as(usize, @intCast((4 *% i) +% 3))] = @as(u8, @truncate(argb >> 24));
                i +%= 1;
                continue :sw 1005;
            },
            1009 => {
                self.buffers.s_read_palette.scratch = 0;
                resume_point = 2;
                continue :sw 2;
            },
            1010 => {
                self.state.p_read_palette = if (status.isSuspension()) resume_point else 0;
                self.buffers.s_read_palette.i = i;
                continue :sw 1018;
            },
            1012 => {
                if ((i < 256) and (self.state.padding >= 4)) continue :sw 1013 else continue :sw 1002;
            },
            1013 => {
                self.state.padding -%= 4;
                resume_point = 3;
                continue :sw 3;
            },
            1014 => {
                {
                    t_1 = peekU32LE(src_ptr);
                    src_ptr += 4;
                }
                continue :sw 1015;
            },
            1015 => {
                argb = t_1;
                argb |= 4278190080;
                self.buffers.src_palette[@as(usize, @intCast(4 *% i))] = @as(u8, @truncate(argb));
                self.buffers.src_palette[@as(usize, @intCast((4 *% i) +% 1))] = @as(u8, @truncate(argb >> 8));
                self.buffers.src_palette[@as(usize, @intCast((4 *% i) +% 2))] = @as(u8, @truncate(argb >> 16));
                self.buffers.src_palette[@as(usize, @intCast((4 *% i) +% 3))] = @as(u8, @truncate(argb >> 24));
                i +%= 1;
                continue :sw 1012;
            },
            1016 => {
                self.buffers.s_read_palette.scratch = 0;
                resume_point = 4;
                continue :sw 4;
            },
            1018 => {
                src.meta.ri = byteDistance(src_ptr, src.data.ptr);
                return status;
            },
            else => unreachable,
        }
    }

    fn processMasks(self: *Decoder) Status {
        var status: Status = .{};
        var i: u32 = 0;
        var mask: u32 = 0;
        var v_n: u32 = 0;
        sw: switch (@as(u32, 900)) {
            900 => {
                status = Status.ok;
                i = 0;
                mask = 0;
                v_n = 0;
                while (i < 4) {
                    mask = self.state.channel_masks[@intCast(i)];
                    if (mask != 0) {
                        v_n = 0;
                        while ((mask & 1) == 0) {
                            v_n +%= 1;
                            mask >>= 1;
                        }
                        self.state.channel_shifts[@intCast(i)] = @as(u8, @truncate(v_n & 31));
                        v_n = 0;
                        while ((mask & 1) == 1) {
                            v_n +%= 1;
                            mask >>= 1;
                        }
                        if ((mask != 0) or (v_n > 32)) {
                            status = error_bad_header;
                            continue :sw 1000;
                        }
                        self.state.channel_num_bits[@intCast(i)] = @as(u8, @truncate(v_n));
                    } else if (i != 3) {
                        status = error_bad_header;
                        continue :sw 1000;
                    }
                    i +%= 1;
                }
                continue :sw 1000;
            },
            1000 => return status,
            else => unreachable,
        }
    }
};
