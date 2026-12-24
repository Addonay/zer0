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
const privTableU8RowU32 = base.privTableU8RowU32;
const statusReprEql = base.statusReprEql;
const subsliceI = base.subsliceI;
const subsliceJ = base.subsliceJ;

pub const error_bad_header: Status = .{ .repr = "#netpbm: bad header" };
pub const error_truncated_input: Status = .{ .repr = "#netpbm: truncated input" };
pub const error_unsupported_netpbm_file: Status = .{ .repr = "#netpbm: unsupported Netpbm file" };
pub const note_internal_note_short_read: Status = .{ .repr = "@netpbm: internal note: short read" };
pub const DECODER_WORKBUF_LEN_MAX_INCL_WORST_CASE = 0;

pub const Decoder = struct {
    state: struct {
        magic: u32 = 0,
        active_coroutine: u32 = 0,
        pixfmt: u32 = 0,
        width: u32 = 0,
        height: u32 = 0,
        max_value: u32 = 0,
        call_sequence: u8 = 0,
        frame_config_io_position: u64 = 0,
        dst_x: u32 = 0,
        dst_y: u32 = 0,
        swizzler: PixelSwizzler = .{},
        p_decode_image_config: u32 = 0,
        p_do_decode_image_config: u32 = 0,
        p_decode_frame_config: u32 = 0,
        p_do_decode_frame_config: u32 = 0,
        p_decode_frame: u32 = 0,
        p_do_decode_frame: u32 = 0,
    } = .{},
    buffers: struct {
        buffer: [8]u8 = @splat(0),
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
        var t_0: u8 = 0;
        var t_1: u8 = 0;
        var t_2: u8 = 0;
        var t_3: u8 = 0;
        var t_4: u8 = 0;
        var t_5: u8 = 0;
        var t_6: u8 = 0;
        var t_7: u8 = 0;
        var t_8: u8 = 0;
        var t_9: u8 = 0;
        var t_10: u8 = 0;
        var t_11: u8 = 0;
        var status: Status = Status.ok;
        var c8: u8 = 0;
        var v_n: u32 = 0;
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
                if (src_ptr == src_end) {
                    status = Status.suspension_short_read;
                    continue :sw 1002;
                }
                t_0 = src_ptr[0];
                src_ptr += 1;
                c8 = t_0;
                if (@as(u32, c8) != 80) {
                    status = error_bad_header;
                    continue :sw 1001;
                }
                resume_point = 2;
                continue :sw 2;
            },
            2 => {
                if (src_ptr == src_end) {
                    status = Status.suspension_short_read;
                    continue :sw 1002;
                }
                t_1 = src_ptr[0];
                src_ptr += 1;
                c8 = t_1;
                if ((@as(u32, c8) < 49) or (55 < @as(u32, c8))) {
                    status = error_bad_header;
                    continue :sw 1001;
                } else if (@as(u32, c8) == 53) {
                    self.state.pixfmt = 536870920;
                } else if (@as(u32, c8) == 54) {
                    self.state.pixfmt = 2684356744;
                } else {
                    status = error_unsupported_netpbm_file;
                    continue :sw 1001;
                }
                resume_point = 3;
                continue :sw 3;
            },
            3 => {
                if (src_ptr == src_end) {
                    status = Status.suspension_short_read;
                    continue :sw 1002;
                }
                t_2 = src_ptr[0];
                src_ptr += 1;
                c8 = t_2;
                if ((((@as(u32, c8) != 32) and (@as(u32, c8) != 9)) and (@as(u32, c8) != 10)) and (@as(u32, c8) != 13)) {
                    status = error_bad_header;
                    continue :sw 1001;
                }
                continue :sw 1004;
            },
            4 => {
                if (src_ptr == src_end) {
                    status = Status.suspension_short_read;
                    continue :sw 1002;
                }
                t_3 = src_ptr[0];
                src_ptr += 1;
                c8 = t_3;
                if ((((@as(u32, c8) == 32) or (@as(u32, c8) == 9)) or (@as(u32, c8) == 10)) or (@as(u32, c8) == 13)) continue :sw 1005 else continue :sw 1007;
            },
            5 => {
                if (src_ptr == src_end) {
                    status = Status.suspension_short_read;
                    continue :sw 1002;
                }
                t_4 = src_ptr[0];
                src_ptr += 1;
                c8 = t_4;
                if (@as(u32, c8) == 10) {
                    continue :sw 1004;
                }
                continue :sw 1012;
            },
            6 => {
                if (src_ptr == src_end) {
                    status = Status.suspension_short_read;
                    continue :sw 1002;
                }
                t_5 = src_ptr[0];
                src_ptr += 1;
                c8 = t_5;
                if ((((@as(u32, c8) == 32) or (@as(u32, c8) == 9)) or (@as(u32, c8) == 10)) or (@as(u32, c8) == 13)) {
                    continue :sw 1016;
                } else if ((@as(u32, c8) < 48) or (57 < @as(u32, c8))) {
                    status = error_bad_header;
                    continue :sw 1001;
                }
                v_n = (10 *% self.state.width) +% (@as(u32, @as(u8, @truncate(@as(u32, c8) -% 48))));
                if (v_n > 16777215) {
                    status = error_unsupported_netpbm_file;
                    continue :sw 1001;
                }
                self.state.width = v_n;
                continue :sw 1014;
            },
            7 => {
                if (src_ptr == src_end) {
                    status = Status.suspension_short_read;
                    continue :sw 1002;
                }
                t_6 = src_ptr[0];
                src_ptr += 1;
                c8 = t_6;
                if ((((@as(u32, c8) == 32) or (@as(u32, c8) == 9)) or (@as(u32, c8) == 10)) or (@as(u32, c8) == 13)) continue :sw 1017 else continue :sw 1019;
            },
            8 => {
                if (src_ptr == src_end) {
                    status = Status.suspension_short_read;
                    continue :sw 1002;
                }
                t_7 = src_ptr[0];
                src_ptr += 1;
                c8 = t_7;
                if (@as(u32, c8) == 10) {
                    continue :sw 1016;
                }
                continue :sw 1024;
            },
            9 => {
                if (src_ptr == src_end) {
                    status = Status.suspension_short_read;
                    continue :sw 1002;
                }
                t_8 = src_ptr[0];
                src_ptr += 1;
                c8 = t_8;
                if ((((@as(u32, c8) == 32) or (@as(u32, c8) == 9)) or (@as(u32, c8) == 10)) or (@as(u32, c8) == 13)) {
                    continue :sw 1028;
                } else if ((@as(u32, c8) < 48) or (57 < @as(u32, c8))) {
                    status = error_bad_header;
                    continue :sw 1001;
                }
                v_n = (10 *% self.state.height) +% (@as(u32, @as(u8, @truncate(@as(u32, c8) -% 48))));
                if (v_n > 16777215) {
                    status = error_unsupported_netpbm_file;
                    continue :sw 1001;
                }
                self.state.height = v_n;
                continue :sw 1026;
            },
            10 => {
                if (src_ptr == src_end) {
                    status = Status.suspension_short_read;
                    continue :sw 1002;
                }
                t_9 = src_ptr[0];
                src_ptr += 1;
                c8 = t_9;
                if ((((@as(u32, c8) == 32) or (@as(u32, c8) == 9)) or (@as(u32, c8) == 10)) or (@as(u32, c8) == 13)) continue :sw 1029 else continue :sw 1031;
            },
            11 => {
                if (src_ptr == src_end) {
                    status = Status.suspension_short_read;
                    continue :sw 1002;
                }
                t_10 = src_ptr[0];
                src_ptr += 1;
                c8 = t_10;
                if (@as(u32, c8) == 10) {
                    continue :sw 1028;
                }
                continue :sw 1036;
            },
            12 => {
                if (src_ptr == src_end) {
                    status = Status.suspension_short_read;
                    continue :sw 1002;
                }
                t_11 = src_ptr[0];
                src_ptr += 1;
                c8 = t_11;
                if ((((@as(u32, c8) == 32) or (@as(u32, c8) == 9)) or (@as(u32, c8) == 10)) or (@as(u32, c8) == 13)) {
                    continue :sw 1037;
                } else if ((@as(u32, c8) < 48) or (57 < @as(u32, c8))) {
                    status = error_bad_header;
                    continue :sw 1001;
                }
                v_n = (10 *% self.state.max_value) +% (@as(u32, @as(u8, @truncate(@as(u32, c8) -% 48))));
                if (v_n > 16777215) {
                    status = error_unsupported_netpbm_file;
                    continue :sw 1001;
                }
                self.state.max_value = v_n;
                continue :sw 1038;
            },
            1001 => {
                src.meta.ri = byteDistance(src_ptr, src.data.ptr);
                return status;
            },
            1002 => {
                self.state.p_do_decode_image_config = if (status.isSuspension()) resume_point else 0;
                continue :sw 1001;
            },
            1004 => {
                resume_point = 4;
                continue :sw 4;
            },
            1005 => {
                {
                    continue :sw 1004;
                }
                continue :sw 1006;
            },
            1006 => {
                self.state.width = @as(u32, @as(u8, @truncate(@as(u32, c8) -% 48)));
                continue :sw 1014;
            },
            1007 => {
                if (@as(u32, c8) == 35) continue :sw 1012 else continue :sw 1010;
            },
            1010 => {
                if ((@as(u32, c8) < 48) or (57 < @as(u32, c8))) {
                    status = error_bad_header;
                    continue :sw 1001;
                }
                continue :sw 1006;
            },
            1012 => {
                resume_point = 5;
                continue :sw 5;
            },
            1014 => {
                resume_point = 6;
                continue :sw 6;
            },
            1016 => {
                resume_point = 7;
                continue :sw 7;
            },
            1017 => {
                {
                    continue :sw 1016;
                }
                continue :sw 1018;
            },
            1018 => {
                self.state.height = @as(u32, @as(u8, @truncate(@as(u32, c8) -% 48)));
                continue :sw 1026;
            },
            1019 => {
                if (@as(u32, c8) == 35) continue :sw 1024 else continue :sw 1022;
            },
            1022 => {
                if ((@as(u32, c8) < 48) or (57 < @as(u32, c8))) {
                    status = error_bad_header;
                    continue :sw 1001;
                }
                continue :sw 1018;
            },
            1024 => {
                resume_point = 8;
                continue :sw 8;
            },
            1026 => {
                resume_point = 9;
                continue :sw 9;
            },
            1028 => {
                resume_point = 10;
                continue :sw 10;
            },
            1029 => {
                {
                    continue :sw 1028;
                }
                continue :sw 1030;
            },
            1030 => {
                self.state.max_value = @as(u32, @as(u8, @truncate(@as(u32, c8) -% 48)));
                continue :sw 1038;
            },
            1031 => {
                if (@as(u32, c8) == 35) continue :sw 1036 else continue :sw 1034;
            },
            1034 => {
                if ((@as(u32, c8) < 48) or (57 < @as(u32, c8))) {
                    status = error_bad_header;
                    continue :sw 1001;
                }
                continue :sw 1030;
            },
            1036 => {
                resume_point = 11;
                continue :sw 11;
            },
            1037 => {
                if (self.state.max_value == 255) {} else if (self.state.max_value == 65535) {
                    if (self.state.pixfmt == 536870920) {
                        self.state.pixfmt = 537919499;
                    } else if (self.state.pixfmt == 2684356744) {
                        self.state.pixfmt = 2164308923;
                    }
                } else {
                    status = error_unsupported_netpbm_file;
                    continue :sw 1001;
                }
                self.state.frame_config_io_position = src.meta.pos +| (byteDistance(src_ptr, src_base));
                if (dst != null) {
                    dst.?.set(self.state.pixfmt, 0, self.state.width, self.state.height, self.state.frame_config_io_position, false);
                }
                self.state.call_sequence = 32;
                self.state.p_do_decode_image_config = 0;
                continue :sw 1001;
            },
            1038 => {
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
                    dst.?.set(makeRectIeU32(0, 0, self.state.width, self.state.height), 0, 0, self.state.frame_config_io_position, 0, false, false, 4278190080);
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
            2 => continue :sw 1011,
            1002 => {
                self.state.dst_x = 0;
                self.state.dst_y = 0;
                self.buffers.buffer[6] = 255;
                self.buffers.buffer[7] = 255;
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
                if (self.state.pixfmt != 2164308923) {
                    v_status = self.swizzleEasy(dst, src);
                } else {
                    v_status = self.swizzleHard(dst, src);
                }
                if (v_status.isOk()) {
                    continue :sw 1010;
                } else if (!statusReprEql(v_status.repr, note_internal_note_short_read.repr)) {
                    status = v_status;
                    if (status.isError()) {
                        continue :sw 1009;
                    } else if (status.isSuspension()) {
                        status = Status.error_cannot_return_a_suspension;
                        continue :sw 1009;
                    }
                    continue :sw 1008;
                }
                status = Status.suspension_short_read;
                resume_point = 2;
                continue :sw 1007;
            },
            else => unreachable,
        }
    }

    fn swizzleEasy(self: *Decoder, dst: *PixelBuffer, src: *IoBuffer) Status {
        var status: Status = .{};
        var dst_pixfmt: PixelFormat = .{};
        var dst_bits_per_pixel: u32 = 0;
        var v_dst_bytes_per_pixel: u32 = 0;
        var dst_bytes_per_row: u64 = 0;
        var src_bytes_per_pixel: u32 = 0;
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
                tab = dst.plane(0);
                while (true) {
                    if (self.state.dst_x == self.state.width) {
                        self.state.dst_x = 0;
                        self.state.dst_y +%= 1;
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
                        src_bytes_per_pixel = 1;
                        if (self.state.pixfmt == 2684356744) {
                            src_bytes_per_pixel = 3;
                        } else if (self.state.pixfmt == 537919499) {
                            src_bytes_per_pixel = 2;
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
                        v_n = self.state.swizzler.swizzleInterleavedFromReader(subsliceI(v_dst, i), dst.palette(), &src_ptr, src_end);
                    }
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

    fn swizzleHard(self: *Decoder, dst: *PixelBuffer, src: *IoBuffer) Status {
        var status: Status = .{};
        var dst_pixfmt: PixelFormat = .{};
        var dst_bits_per_pixel: u32 = 0;
        var v_dst_bytes_per_pixel: u64 = 0;
        var tab: TableU8 = .{};
        var v_dst: []u8 = &.{};
        var i: u64 = 0;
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
                tab = .{};
                v_dst = &.{};
                i = 0;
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
                v_dst_bytes_per_pixel = @as(u64, dst_bits_per_pixel / 8);
                tab = dst.plane(0);
                while (self.state.dst_y < self.state.height) {
                    v_dst = privTableU8RowU32(tab, self.state.dst_y);
                    i = (@as(u64, self.state.dst_x)) *% v_dst_bytes_per_pixel;
                    if (i <= v_dst.len) {
                        v_dst = subsliceI(v_dst, i);
                    }
                    while (true) {
                        if (self.state.dst_x >= self.state.width) {
                            self.state.dst_x = 0;
                            self.state.dst_y +%= 1;
                            break;
                        }
                        if ((byteDistance(src_end, src_ptr)) < 6) {
                            status = note_internal_note_short_read;
                            continue :sw 1000;
                        }
                        self.buffers.buffer[5] = src_ptr[0];
                        self.buffers.buffer[4] = src_ptr[1];
                        self.buffers.buffer[3] = src_ptr[2];
                        self.buffers.buffer[2] = src_ptr[3];
                        self.buffers.buffer[1] = src_ptr[4];
                        self.buffers.buffer[0] = src_ptr[5];
                        src_ptr += 6;
                        _ = self.state.swizzler.swizzleInterleavedFromSlice(v_dst, dst.palette(), self.buffers.buffer[0..8]);
                        if (v_dst_bytes_per_pixel <= v_dst.len) {
                            v_dst = subsliceI(v_dst, v_dst_bytes_per_pixel);
                        }
                        self.state.dst_x +%= 1;
                    }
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
        if ((a_index != 0) or (io_position != self.state.frame_config_io_position)) {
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
