// Copyright 2017 The Wuffs Authors. SPDX-License-Identifier: Apache-2.0 OR MIT

const std = @import("std");
const base = @import("../base.zig");
const DecodeFrameOptions = base.DecodeFrameOptions;
const Flicks = base.Flicks;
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
const peekU32LE = base.peekU32LE;
const peekU64LE = base.peekU64LE;
const privTableU8RowU32 = base.privTableU8RowU32;
const ptrDiffU8 = base.ptrDiffU8;
const statusReprEql = base.statusReprEql;
const subsliceI = base.subsliceI;
const subsliceJ = base.subsliceJ;

pub const error_bad_frame: Status = .{ .repr = "#nie: bad frame" };
pub const error_bad_header: Status = .{ .repr = "#nie: bad header" };
pub const error_truncated_input: Status = .{ .repr = "#nie: truncated input" };
pub const error_unsupported_restart_frame_index: Status = .{ .repr = "#nie: unsupported restart frame index" };
pub const note_internal_note_short_read: Status = .{ .repr = "@nie: internal note: short read" };
pub const DECODER_WORKBUF_LEN_MAX_INCL_WORST_CASE = 0;

pub const Decoder = struct {
    state: struct {
        magic: u32 = 0,
        active_coroutine: u32 = 0,
        pixfmt: u32 = 0,
        width: u32 = 0,
        height: u32 = 0,
        call_sequence: u8 = 0,
        animated: bool = false,
        nie_config: u32 = 0,
        num_animation_loops_value: u32 = 0,
        prev_duration: u64 = 0,
        curr_duration: u64 = 0,
        num_decoded_frame_configs_value: u64 = 0,
        num_decoded_frames_value: u64 = 0,
        dst_x: u32 = 0,
        dst_y: u32 = 0,
        swizzler: PixelSwizzler = .{},
        p_decode_image_config: u32 = 0,
        p_do_decode_image_config: u32 = 0,
        p_decode_frame_config: u32 = 0,
        p_do_decode_frame_config: u32 = 0,
        p_decode_animation_info: u32 = 0,
        p_skip_frame: u32 = 0,
        p_decode_frame: u32 = 0,
        p_do_decode_frame: u32 = 0,
    } = .{},
    buffers: struct {
        s_do_decode_image_config: struct {
            scratch: u64 = 0,
        } = .{},
        s_decode_animation_info: struct {
            scratch: u64 = 0,
        } = .{},
        s_skip_frame: struct {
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
        var status: Status = Status.ok;
        var v_a: u32 = 0;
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
                if (ptrDiffU8(src_end, src_ptr) >= 4) continue :sw 1009 else continue :sw 1011;
            },
            6 => {
                while (true) {
                    if (src_ptr == src_end) {
                        status = Status.suspension_short_read;
                        continue :sw 1005;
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
                continue :sw 1010;
            },
            7 => {
                if (ptrDiffU8(src_end, src_ptr) >= 4) continue :sw 1012 else continue :sw 1014;
            },
            8 => {
                while (true) {
                    if (src_ptr == src_end) {
                        status = Status.suspension_short_read;
                        continue :sw 1005;
                    }
                    const scratch_3: *u64 = &self.buffers.s_do_decode_image_config.scratch;
                    var num_bits_3: u32 = @as(u32, @truncate(scratch_3.* >> 56));
                    scratch_3.* <<= 8;
                    scratch_3.* >>= 8;
                    scratch_3.* |= (@as(u64, src_ptr[0])) << @intCast(num_bits_3);
                    src_ptr += 1;
                    if (num_bits_3 == 24) {
                        t_3 = @as(u32, @truncate(scratch_3.*));
                        break;
                    }
                    num_bits_3 +%= 8;
                    scratch_3.* |= (@as(u64, num_bits_3)) << 56;
                }
                continue :sw 1013;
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
                v_a = t_0;
                if (v_a == 1102037870) {
                    self.state.animated = true;
                } else if (v_a == 1169146734) {
                    self.state.animated = false;
                } else {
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
                v_a = t_1;
                if (v_a == 879649535) {
                    self.state.pixfmt = 2164295816;
                } else if (v_a == 946758399) {
                    self.state.pixfmt = 2164308923;
                } else if (v_a == 879780607) {
                    self.state.pixfmt = 2181073032;
                } else if (v_a == 946889471) {
                    self.state.pixfmt = 2181086139;
                } else {
                    status = error_bad_header;
                    continue :sw 1001;
                }
                self.state.nie_config = v_a;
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
                    t_2 = peekU32LE(src_ptr);
                    src_ptr += 4;
                }
                continue :sw 1010;
            },
            1010 => {
                v_a = t_2;
                if (v_a > 2147483647) {
                    status = error_bad_header;
                    continue :sw 1001;
                } else if (v_a > 16777215) {
                    status = Status.error_unsupported_image_dimension;
                    continue :sw 1001;
                }
                self.state.width = v_a;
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
                    t_3 = peekU32LE(src_ptr);
                    src_ptr += 4;
                }
                continue :sw 1013;
            },
            1013 => {
                v_a = t_3;
                if (v_a > 2147483647) {
                    status = error_bad_header;
                    continue :sw 1001;
                } else if (v_a > 16777215) {
                    status = Status.error_unsupported_image_dimension;
                    continue :sw 1001;
                }
                self.state.height = v_a;
                if (dst != null) {
                    dst.?.set(self.state.pixfmt, 0, self.state.width, self.state.height, 16, false);
                }
                self.state.call_sequence = 32;
                self.state.p_do_decode_image_config = 0;
                continue :sw 1001;
            },
            1014 => {
                self.buffers.s_do_decode_image_config.scratch = 0;
                resume_point = 8;
                continue :sw 8;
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
        var v_io_position: u64 = 0;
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
            2 => {
                status = self.skipFrame(src);
                src_ptr = src.data.ptr + src.meta.ri;
                if (!status.isOk()) {
                    continue :sw 1007;
                }
                continue :sw 1002;
            },
            3 => {
                status = self.decodeAnimationInfo(src);
                src_ptr = src.data.ptr + src.meta.ri;
                if (!status.isOk()) {
                    continue :sw 1007;
                }
                continue :sw 1017;
            },
            1002 => {
                if (self.state.animated) continue :sw 1016 else continue :sw 1017;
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
                if (@as(u32, self.state.call_sequence) == 40) continue :sw 1008 else continue :sw 1010;
            },
            1007 => {
                self.state.p_do_decode_frame_config = if (status.isSuspension()) resume_point else 0;
                continue :sw 1011;
            },
            1008 => {
                {
                    if (16 != (src.meta.pos +| (byteDistance(src_ptr, src_base)))) {
                        status = Status.error_bad_restart;
                        continue :sw 1011;
                    }
                }
                continue :sw 1002;
            },
            1010 => {
                if (@as(u32, self.state.call_sequence) == 64) continue :sw 1012 else continue :sw 1014;
            },
            1011 => {
                src.meta.ri = byteDistance(src_ptr, src.data.ptr);
                return status;
            },
            1012 => {
                src.meta.ri = byteDistance(src_ptr, src.data.ptr);
                resume_point = 2;
                continue :sw 2;
            },
            1014 => {
                {
                    status = Status.note_end_of_data;
                    continue :sw 1015;
                }
                continue :sw 1002;
            },
            1015 => {
                self.state.p_do_decode_frame_config = 0;
                continue :sw 1011;
            },
            1016 => {
                src.meta.ri = byteDistance(src_ptr, src.data.ptr);
                resume_point = 3;
                continue :sw 3;
            },
            1017 => {
                if (dst != null) {
                    v_io_position = src.meta.pos +| (byteDistance(src_ptr, src_base));
                    if (self.state.animated) {
                        v_io_position -|= 24;
                    }
                    pixfmt = makePixelFormat(self.state.pixfmt);
                    dst.?.set(makeRectIeU32(0, 0, self.state.width, self.state.height), @as(Flicks, @bitCast(self.state.curr_duration -| self.state.prev_duration)), self.state.num_decoded_frame_configs_value, v_io_position, 0, false, false, pixfmt.defaultBackgroundColor());
                }
                self.state.num_decoded_frame_configs_value +|= 1;
                self.state.call_sequence = 64;
                continue :sw 1015;
            },
            else => unreachable,
        }
    }

    fn decodeAnimationInfo(self: *Decoder, src: *IoBuffer) Status {
        var t_0: u64 = 0;
        var t_1: u32 = 0;
        var t_2: u32 = 0;
        var t_3: u32 = 0;
        var t_4: u32 = 0;
        var status: Status = Status.ok;
        var c32: u32 = 0;
        var c64: u64 = 0;
        var src_ptr: [*]const u8 = emptyConstPtr(u8);
        var src_base: [*]const u8 = emptyConstPtr(u8);
        var src_start: [*]const u8 = emptyConstPtr(u8);
        var src_end: [*]const u8 = emptyConstPtr(u8);
        src_base = src.data.ptr;
        src_start = src_base + src.meta.ri;
        src_ptr = src_start;
        src_end = src_base + src.meta.wi;
        var resume_point: u32 = self.state.p_decode_animation_info;
        sw: switch (resume_point) {
            0 => {
                resume_point = 1;
                continue :sw 1;
            },
            1 => {
                if (ptrDiffU8(src_end, src_ptr) >= 8) continue :sw 1001 else continue :sw 1003;
            },
            2 => {
                while (true) {
                    if (src_ptr == src_end) {
                        status = Status.suspension_short_read;
                        continue :sw 1004;
                    }
                    const scratch: *u64 = &self.buffers.s_decode_animation_info.scratch;
                    var num_bits_0: u32 = @as(u32, @truncate(scratch.* >> 56));
                    scratch.* <<= 8;
                    scratch.* >>= 8;
                    scratch.* |= (@as(u64, src_ptr[0])) << @intCast(num_bits_0);
                    src_ptr += 1;
                    if (num_bits_0 == 56) {
                        t_0 = scratch.*;
                        break;
                    }
                    num_bits_0 +%= 8;
                    scratch.* |= (@as(u64, num_bits_0)) << 56;
                }
                continue :sw 1002;
            },
            3 => {
                if (ptrDiffU8(src_end, src_ptr) >= 4) continue :sw 1007 else continue :sw 1009;
            },
            4 => {
                while (true) {
                    if (src_ptr == src_end) {
                        status = Status.suspension_short_read;
                        continue :sw 1004;
                    }
                    const scratch_1: *u64 = &self.buffers.s_decode_animation_info.scratch;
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
            5 => {
                if (ptrDiffU8(src_end, src_ptr) >= 4) continue :sw 1010 else continue :sw 1012;
            },
            6 => {
                while (true) {
                    if (src_ptr == src_end) {
                        status = Status.suspension_short_read;
                        continue :sw 1004;
                    }
                    const scratch_2: *u64 = &self.buffers.s_decode_animation_info.scratch;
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
            7 => {
                if (ptrDiffU8(src_end, src_ptr) >= 4) continue :sw 1013 else continue :sw 1015;
            },
            8 => {
                while (true) {
                    if (src_ptr == src_end) {
                        status = Status.suspension_short_read;
                        continue :sw 1004;
                    }
                    const scratch_3: *u64 = &self.buffers.s_decode_animation_info.scratch;
                    var num_bits_3: u32 = @as(u32, @truncate(scratch_3.* >> 56));
                    scratch_3.* <<= 8;
                    scratch_3.* >>= 8;
                    scratch_3.* |= (@as(u64, src_ptr[0])) << @intCast(num_bits_3);
                    src_ptr += 1;
                    if (num_bits_3 == 24) {
                        t_3 = @as(u32, @truncate(scratch_3.*));
                        break;
                    }
                    num_bits_3 +%= 8;
                    scratch_3.* |= (@as(u64, num_bits_3)) << 56;
                }
                continue :sw 1014;
            },
            9 => {
                if (ptrDiffU8(src_end, src_ptr) >= 4) continue :sw 1016 else continue :sw 1018;
            },
            10 => {
                while (true) {
                    if (src_ptr == src_end) {
                        status = Status.suspension_short_read;
                        continue :sw 1004;
                    }
                    const scratch_4: *u64 = &self.buffers.s_decode_animation_info.scratch;
                    var num_bits_4: u32 = @as(u32, @truncate(scratch_4.* >> 56));
                    scratch_4.* <<= 8;
                    scratch_4.* >>= 8;
                    scratch_4.* |= (@as(u64, src_ptr[0])) << @intCast(num_bits_4);
                    src_ptr += 1;
                    if (num_bits_4 == 24) {
                        t_4 = @as(u32, @truncate(scratch_4.*));
                        break;
                    }
                    num_bits_4 +%= 8;
                    scratch_4.* |= (@as(u64, num_bits_4)) << 56;
                }
                continue :sw 1017;
            },
            1001 => {
                {
                    t_0 = peekU64LE(src_ptr);
                    src_ptr += 8;
                }
                continue :sw 1002;
            },
            1002 => {
                c64 = t_0;
                if (c64 < 9223372036854775808) {
                    if (c64 < self.state.curr_duration) {
                        status = error_bad_frame;
                        continue :sw 1005;
                    }
                    self.state.prev_duration = self.state.curr_duration;
                    self.state.curr_duration = c64;
                } else if ((c64 >> 32) == 2147483648) {
                    self.state.call_sequence = 96;
                    self.state.num_animation_loops_value = @as(u32, @truncate(c64));
                    status = Status.note_end_of_data;
                    continue :sw 1006;
                } else {
                    status = error_bad_frame;
                    continue :sw 1005;
                }
                resume_point = 3;
                continue :sw 3;
            },
            1003 => {
                self.buffers.s_decode_animation_info.scratch = 0;
                resume_point = 2;
                continue :sw 2;
            },
            1004 => {
                self.state.p_decode_animation_info = if (status.isSuspension()) resume_point else 0;
                continue :sw 1005;
            },
            1005 => {
                src.meta.ri = byteDistance(src_ptr, src.data.ptr);
                return status;
            },
            1006 => {
                self.state.p_decode_animation_info = 0;
                continue :sw 1005;
            },
            1007 => {
                {
                    t_1 = peekU32LE(src_ptr);
                    src_ptr += 4;
                }
                continue :sw 1008;
            },
            1008 => {
                c32 = t_1;
                if (c32 != 1169146734) {
                    status = error_bad_frame;
                    continue :sw 1005;
                }
                resume_point = 5;
                continue :sw 5;
            },
            1009 => {
                self.buffers.s_decode_animation_info.scratch = 0;
                resume_point = 4;
                continue :sw 4;
            },
            1010 => {
                {
                    t_2 = peekU32LE(src_ptr);
                    src_ptr += 4;
                }
                continue :sw 1011;
            },
            1011 => {
                c32 = t_2;
                if (c32 != self.state.nie_config) {
                    status = error_bad_frame;
                    continue :sw 1005;
                }
                resume_point = 7;
                continue :sw 7;
            },
            1012 => {
                self.buffers.s_decode_animation_info.scratch = 0;
                resume_point = 6;
                continue :sw 6;
            },
            1013 => {
                {
                    t_3 = peekU32LE(src_ptr);
                    src_ptr += 4;
                }
                continue :sw 1014;
            },
            1014 => {
                c32 = t_3;
                if (c32 != self.state.width) {
                    status = error_bad_frame;
                    continue :sw 1005;
                }
                resume_point = 9;
                continue :sw 9;
            },
            1015 => {
                self.buffers.s_decode_animation_info.scratch = 0;
                resume_point = 8;
                continue :sw 8;
            },
            1016 => {
                {
                    t_4 = peekU32LE(src_ptr);
                    src_ptr += 4;
                }
                continue :sw 1017;
            },
            1017 => {
                c32 = t_4;
                if (c32 != self.state.height) {
                    status = error_bad_frame;
                    continue :sw 1005;
                }
                continue :sw 1006;
            },
            1018 => {
                self.buffers.s_decode_animation_info.scratch = 0;
                resume_point = 10;
                continue :sw 10;
            },
            else => unreachable,
        }
    }

    fn skipFrame(self: *Decoder, src: *IoBuffer) Status {
        var status: Status = Status.ok;
        var src_bytes_per_pixel: u64 = 0;
        var src_ptr: [*]const u8 = emptyConstPtr(u8);
        var src_base: [*]const u8 = emptyConstPtr(u8);
        var src_start: [*]const u8 = emptyConstPtr(u8);
        var src_end: [*]const u8 = emptyConstPtr(u8);
        src_base = src.data.ptr;
        src_start = src_base + src.meta.ri;
        src_ptr = src_start;
        src_end = src_base + src.meta.wi;
        var resume_point: u32 = self.state.p_skip_frame;
        sw: switch (resume_point) {
            0 => {
                if ((self.state.pixfmt == 2164308923) or (self.state.pixfmt == 2181086139)) {
                    src_bytes_per_pixel = 8;
                } else {
                    src_bytes_per_pixel = 4;
                }
                self.buffers.s_skip_frame.scratch = (src_bytes_per_pixel *% (@as(u64, self.state.width))) *% (@as(u64, self.state.height));
                resume_point = 1;
                continue :sw 1;
            },
            1 => {
                if (self.buffers.s_skip_frame.scratch > (byteDistance(src_end, src_ptr))) {
                    self.buffers.s_skip_frame.scratch -%= byteDistance(src_end, src_ptr);
                    src_ptr = src_end;
                    status = Status.suspension_short_read;
                    continue :sw 1001;
                }
                src_ptr += @as(usize, @intCast(self.buffers.s_skip_frame.scratch));
                if (self.state.animated) {
                    self.state.num_decoded_frames_value +|= 1;
                    self.state.call_sequence = 32;
                } else {
                    self.state.num_decoded_frames_value +|= 1;
                    self.state.call_sequence = 96;
                    status = Status.note_end_of_data;
                    continue :sw 1002;
                }
                continue :sw 1002;
            },
            1001 => {
                self.state.p_skip_frame = if (status.isSuspension()) resume_point else 0;
                continue :sw 1003;
            },
            1002 => {
                self.state.p_skip_frame = 0;
                continue :sw 1003;
            },
            1003 => {
                src.meta.ri = byteDistance(src_ptr, src.data.ptr);
                return status;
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
        var c64: u64 = 0;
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
            2 => continue :sw 1011,
            3 => continue :sw 1016,
            1002 => {
                self.state.dst_x = 0;
                self.state.dst_y = 0;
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
                if (self.state.animated) continue :sw 1016 else continue :sw 1014;
            },
            1011 => {
                src.meta.ri = byteDistance(src_ptr, src.data.ptr);
                v_status = self.swizzle(dst, src);
                src_ptr = src.data.ptr + src.meta.ri;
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
            1014 => {
                {
                    self.state.num_decoded_frames_value +|= 1;
                    self.state.call_sequence = 96;
                }
                continue :sw 1008;
            },
            1015 => {
                c64 = peekU64LE(src_ptr);
                if ((c64 >> 32) == 2147483648) {
                    self.state.num_animation_loops_value = @as(u32, @truncate(c64));
                }
                self.state.num_decoded_frames_value +|= 1;
                self.state.call_sequence = 32;
                continue :sw 1008;
            },
            1016 => {
                if ((byteDistance(src_end, src_ptr)) < 8) continue :sw 1017 else continue :sw 1015;
            },
            1017 => {
                status = Status.suspension_short_read;
                resume_point = 3;
                continue :sw 1007;
            },
            else => unreachable,
        }
    }

    fn swizzle(self: *Decoder, dst: *PixelBuffer, src: *IoBuffer) Status {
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
                        src_bytes_per_pixel = 4;
                        if ((self.state.pixfmt == 2164308923) or (self.state.pixfmt == 2181086139)) {
                            src_bytes_per_pixel = 8;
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
        return self.state.num_animation_loops_value;
    }

    pub fn numDecodedFrameConfigs(self: *const Decoder) u64 {
        if ((self.state.magic != MAGIC_OK) and (self.state.magic != MAGIC_DISABLED)) {
            return 0;
        }
        return self.state.num_decoded_frame_configs_value;
    }

    pub fn numDecodedFrames(self: *const Decoder) u64 {
        if ((self.state.magic != MAGIC_OK) and (self.state.magic != MAGIC_DISABLED)) {
            return 0;
        }
        return self.state.num_decoded_frames_value;
    }

    pub fn restartFrame(self: *Decoder, a_index: u64, io_position: u64) Status {
        if (self.state.magic != MAGIC_OK) {
            return if (self.state.magic == MAGIC_DISABLED) Status.error_disabled_by_previous_error else Status.error_initialize_not_called;
        }
        if (@as(u32, self.state.call_sequence) < 32) {
            return Status.error_bad_call_sequence;
        }
        if (a_index != 0) {
            return error_unsupported_restart_frame_index;
        } else if (io_position != 16) {
            return Status.error_bad_argument;
        }
        self.state.num_animation_loops_value = 0;
        self.state.prev_duration = 0;
        self.state.curr_duration = 0;
        self.state.num_decoded_frame_configs_value = 0;
        self.state.num_decoded_frames_value = 0;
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
