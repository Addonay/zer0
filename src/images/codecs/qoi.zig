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
const bulkMemset = base.bulkMemset;
const byteDistance = base.byteDistance;
const emptyConstPtr = base.emptyConstPtr;
const makePixelFormat = base.makePixelFormat;
const makeRangeIiU64 = base.makeRangeIiU64;
const makeRectIeU32 = base.makeRectIeU32;
const peekU32BE = base.peekU32BE;
const peekU32LE = base.peekU32LE;
const peekU64BE = base.peekU64BE;
const privTableU8RowU32 = base.privTableU8RowU32;
const ptrDiffU8 = base.ptrDiffU8;
const statusReprEql = base.statusReprEql;
const subsliceI = base.subsliceI;
const subsliceJ = base.subsliceJ;

pub const error_bad_footer: Status = .{ .repr = "#qoi: bad footer" };
pub const error_bad_header: Status = .{ .repr = "#qoi: bad header" };
pub const error_truncated_input: Status = .{ .repr = "#qoi: truncated input" };
pub const DECODER_WORKBUF_LEN_MAX_INCL_WORST_CASE = 0;

pub const Decoder = struct {
    state: struct {
        magic: u32 = 0,
        active_coroutine: u32 = 0,
        pixfmt: u32 = 0,
        width: u32 = 0,
        height: u32 = 0,
        remaining_pixels_times_4: u64 = 0,
        call_sequence: u8 = 0,
        buffer_index: u32 = 0,
        dst_x: u32 = 0,
        dst_y: u32 = 0,
        swizzler: PixelSwizzler = .{},
        p_decode_image_config: u32 = 0,
        p_do_decode_image_config: u32 = 0,
        p_decode_frame_config: u32 = 0,
        p_do_decode_frame_config: u32 = 0,
        p_decode_frame: u32 = 0,
        p_do_decode_frame: u32 = 0,
        p_from_src_to_buffer: u32 = 0,
    } = .{},
    buffers: struct {
        pixel: [4]u8 = @splat(0),
        cache: [256]u8 = @splat(0),
        buffer: [8196]u8 = @splat(0),
        s_do_decode_image_config: struct {
            scratch: u64 = 0,
        } = .{},
        s_do_decode_frame: struct {
            scratch: u64 = 0,
        } = .{},
        s_from_src_to_buffer: struct {
            dg: u8 = 0,
            bi: u32 = 0,
            bk: u32 = 0,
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
                    var num_bits_1: u32 = @as(u32, @truncate(scratch_1.* & 255));
                    scratch_1.* >>= 8;
                    scratch_1.* <<= 8;
                    scratch_1.* |= (@as(u64, src_ptr[0])) << @intCast(56 -% num_bits_1);
                    src_ptr += 1;
                    if (num_bits_1 == 24) {
                        t_1 = @as(u32, @truncate(scratch_1.* >> 32));
                        break;
                    }
                    num_bits_1 +%= 8;
                    scratch_1.* |= @as(u64, num_bits_1);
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
                    var num_bits_2: u32 = @as(u32, @truncate(scratch_2.* & 255));
                    scratch_2.* >>= 8;
                    scratch_2.* <<= 8;
                    scratch_2.* |= (@as(u64, src_ptr[0])) << @intCast(56 -% num_bits_2);
                    src_ptr += 1;
                    if (num_bits_2 == 24) {
                        t_2 = @as(u32, @truncate(scratch_2.* >> 32));
                        break;
                    }
                    num_bits_2 +%= 8;
                    scratch_2.* |= @as(u64, num_bits_2);
                }
                continue :sw 1010;
            },
            7 => {
                if (src_ptr == src_end) {
                    status = Status.suspension_short_read;
                    continue :sw 1005;
                }
                t_3 = @as(u32, src_ptr[0]);
                src_ptr += 1;
                v_a = t_3;
                if (v_a == 3) {
                    self.state.pixfmt = 2415954056;
                } else if (v_a == 4) {
                    self.state.pixfmt = 2164295816;
                } else {
                    status = error_bad_header;
                    continue :sw 1001;
                }
                resume_point = 8;
                continue :sw 8;
            },
            8 => {
                if (src_ptr == src_end) {
                    status = Status.suspension_short_read;
                    continue :sw 1005;
                }
                src_ptr += 1;
                if (dst != null) {
                    dst.?.set(self.state.pixfmt, 0, self.state.width, self.state.height, 14, self.state.pixfmt == 2415954056);
                }
                self.state.call_sequence = 32;
                self.state.p_do_decode_image_config = 0;
                continue :sw 1001;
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
                if (v_a != 1718185841) {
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
                    t_1 = peekU32BE(src_ptr);
                    src_ptr += 4;
                }
                continue :sw 1007;
            },
            1007 => {
                v_a = t_1;
                if (v_a > 16777215) {
                    status = Status.error_unsupported_image_dimension;
                    continue :sw 1001;
                }
                self.state.width = v_a;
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
                    t_2 = peekU32BE(src_ptr);
                    src_ptr += 4;
                }
                continue :sw 1010;
            },
            1010 => {
                v_a = t_2;
                if (v_a > 16777215) {
                    status = Status.error_unsupported_image_dimension;
                    continue :sw 1001;
                }
                self.state.height = v_a;
                resume_point = 7;
                continue :sw 7;
            },
            1011 => {
                self.buffers.s_do_decode_image_config.scratch = 0;
                resume_point = 6;
                continue :sw 6;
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
                    dst.?.set(makeRectIeU32(0, 0, self.state.width, self.state.height), 0, 0, 14, 0, self.state.pixfmt == 2415954056, false, pixfmt.defaultBackgroundColor());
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
                    if (14 != (src.meta.pos +| (byteDistance(src_ptr, src_base)))) {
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
        var t_0: u64 = 0;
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
            2 => {
                status = self.fromSrcToBuffer(src);
                src_ptr = src.data.ptr + src.meta.ri;
                if (!status.isOk()) {
                    continue :sw 1007;
                }
                if (self.state.remaining_pixels_times_4 < (@as(u64, self.state.buffer_index))) {
                    status = Status.error_too_much_data;
                    continue :sw 1009;
                }
                self.state.remaining_pixels_times_4 -%= @as(u64, self.state.buffer_index);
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
            3 => {
                if (ptrDiffU8(src_end, src_ptr) >= 8) continue :sw 1013 else continue :sw 1015;
            },
            4 => {
                while (true) {
                    if (src_ptr == src_end) {
                        status = Status.suspension_short_read;
                        continue :sw 1007;
                    }
                    const scratch: *u64 = &self.buffers.s_do_decode_frame.scratch;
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
                continue :sw 1014;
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
                self.buffers.pixel[0] = 0;
                self.buffers.pixel[1] = 0;
                self.buffers.pixel[2] = 0;
                self.buffers.pixel[3] = 255;
                bulkMemset(self.buffers.cache[0..].ptr, 256, 0);
                self.state.remaining_pixels_times_4 = ((@as(u64, self.state.width)) *% (@as(u64, self.state.height))) *% 4;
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
                resume_point = 3;
                continue :sw 3;
            },
            1011 => {
                if (self.state.remaining_pixels_times_4 > 0) continue :sw 1012 else continue :sw 1010;
            },
            1012 => {
                src.meta.ri = byteDistance(src_ptr, src.data.ptr);
                resume_point = 2;
                continue :sw 2;
            },
            1013 => {
                {
                    t_0 = peekU64BE(src_ptr);
                    src_ptr += 8;
                }
                continue :sw 1014;
            },
            1014 => {
                c64 = t_0;
                if (c64 != 1) {
                    status = error_bad_footer;
                    continue :sw 1009;
                }
                self.state.call_sequence = 96;
                continue :sw 1008;
            },
            1015 => {
                self.buffers.s_do_decode_frame.scratch = 0;
                resume_point = 4;
                continue :sw 4;
            },
            else => unreachable,
        }
    }

    fn fromSrcToBuffer(self: *Decoder, src: *IoBuffer) Status {
        var t_0: u8 = 0;
        var t_1: u8 = 0;
        var t_2: u8 = 0;
        var t_3: u8 = 0;
        var t_4: u8 = 0;
        var t_5: u8 = 0;
        var t_6: u8 = 0;
        var t_7: u8 = 0;
        var t_8: u8 = 0;
        var status: Status = Status.ok;
        var c8: u8 = 0;
        var dg: u8 = 0;
        var bi: u32 = 0;
        var bj: u32 = 0;
        var bk: u32 = 0;
        var ci: u32 = 0;
        var hash4: u32 = 0;
        var src_ptr: [*]const u8 = emptyConstPtr(u8);
        var src_base: [*]const u8 = emptyConstPtr(u8);
        var src_start: [*]const u8 = emptyConstPtr(u8);
        var src_end: [*]const u8 = emptyConstPtr(u8);
        src_base = src.data.ptr;
        src_start = src_base + src.meta.ri;
        src_ptr = src_start;
        src_end = src_base + src.meta.wi;
        var resume_point: u32 = self.state.p_from_src_to_buffer;
        if (resume_point != 0) {
            dg = self.buffers.s_from_src_to_buffer.dg;
            bi = self.buffers.s_from_src_to_buffer.bi;
            bk = self.buffers.s_from_src_to_buffer.bk;
        }
        sw: switch (resume_point) {
            0 => {
                bk = 7936;
                if (self.state.remaining_pixels_times_4 < 7936) {
                    bk = @as(u32, @truncate(self.state.remaining_pixels_times_4));
                }
                continue :sw 1002;
            },
            1 => {
                if (src_ptr == src_end) {
                    status = Status.suspension_short_read;
                    continue :sw 1004;
                }
                t_0 = src_ptr[0];
                src_ptr += 1;
                c8 = t_0;
                if (@as(u32, c8) == 254) continue :sw 1005 else continue :sw 1007;
            },
            2 => {
                if (src_ptr == src_end) {
                    status = Status.suspension_short_read;
                    continue :sw 1004;
                }
                t_1 = src_ptr[0];
                src_ptr += 1;
                self.buffers.pixel[2] = t_1;
                resume_point = 3;
                continue :sw 3;
            },
            3 => {
                if (src_ptr == src_end) {
                    status = Status.suspension_short_read;
                    continue :sw 1004;
                }
                t_2 = src_ptr[0];
                src_ptr += 1;
                self.buffers.pixel[1] = t_2;
                resume_point = 4;
                continue :sw 4;
            },
            4 => {
                if (src_ptr == src_end) {
                    status = Status.suspension_short_read;
                    continue :sw 1004;
                }
                t_3 = src_ptr[0];
                src_ptr += 1;
                self.buffers.pixel[0] = t_3;
                continue :sw 1006;
            },
            5 => {
                if (src_ptr == src_end) {
                    status = Status.suspension_short_read;
                    continue :sw 1004;
                }
                t_4 = src_ptr[0];
                src_ptr += 1;
                self.buffers.pixel[2] = t_4;
                resume_point = 6;
                continue :sw 6;
            },
            6 => {
                if (src_ptr == src_end) {
                    status = Status.suspension_short_read;
                    continue :sw 1004;
                }
                t_5 = src_ptr[0];
                src_ptr += 1;
                self.buffers.pixel[1] = t_5;
                resume_point = 7;
                continue :sw 7;
            },
            7 => {
                if (src_ptr == src_end) {
                    status = Status.suspension_short_read;
                    continue :sw 1004;
                }
                t_6 = src_ptr[0];
                src_ptr += 1;
                self.buffers.pixel[0] = t_6;
                resume_point = 8;
                continue :sw 8;
            },
            8 => {
                if (src_ptr == src_end) {
                    status = Status.suspension_short_read;
                    continue :sw 1004;
                }
                t_7 = src_ptr[0];
                src_ptr += 1;
                self.buffers.pixel[3] = t_7;
                continue :sw 1006;
            },
            9 => {
                if (src_ptr == src_end) {
                    status = Status.suspension_short_read;
                    continue :sw 1004;
                }
                t_8 = src_ptr[0];
                src_ptr += 1;
                c8 = t_8;
                self.buffers.pixel[2] +%= @as(u8, @bitCast(@as(i8, @truncate(@as(i32, @as(u8, @truncate(@as(u32, dg) +% 248))) + @as(i32, @as(u8, @truncate(15 & @as(u32, @as(u8, @bitCast(@as(i8, @truncate(@as(i32, c8) >> 4))))))))))));
                self.buffers.pixel[1] +%= dg;
                self.buffers.pixel[0] +%= @as(u8, @bitCast(@as(i8, @truncate(@as(i32, @as(u8, @truncate(@as(u32, dg) +% 248))) + @as(i32, @as(u8, @truncate(15 & @as(u32, c8))))))));
                continue :sw 1006;
            },
            1001 => {
                self.state.buffer_index = bi;
                self.state.p_from_src_to_buffer = 0;
                continue :sw 1021;
            },
            1002 => {
                if (bi < bk) continue :sw 1003 else continue :sw 1001;
            },
            1003 => {
                resume_point = 1;
                continue :sw 1;
            },
            1004 => {
                self.state.p_from_src_to_buffer = if (status.isSuspension()) resume_point else 0;
                self.buffers.s_from_src_to_buffer.dg = dg;
                self.buffers.s_from_src_to_buffer.bi = bi;
                self.buffers.s_from_src_to_buffer.bk = bk;
                continue :sw 1021;
            },
            1005 => {
                resume_point = 2;
                continue :sw 2;
            },
            1006 => {
                hash4 = 4 *% (63 & (((((@as(u32, self.buffers.pixel[2])) *% 3) +% ((@as(u32, self.buffers.pixel[1])) *% 5)) +% ((@as(u32, self.buffers.pixel[0])) *% 7)) +% ((@as(u32, self.buffers.pixel[3])) *% 11)));
                self.buffers.cache[@intCast(hash4)] = self.buffers.pixel[0];
                self.buffers.cache[@as(usize, @intCast(hash4 +% 1))] = self.buffers.pixel[1];
                self.buffers.cache[@as(usize, @intCast(hash4 +% 2))] = self.buffers.pixel[2];
                self.buffers.cache[@as(usize, @intCast(hash4 +% 3))] = self.buffers.pixel[3];
                self.buffers.buffer[@intCast(bi)] = self.buffers.pixel[0];
                self.buffers.buffer[@as(usize, @intCast(bi +% 1))] = self.buffers.pixel[1];
                self.buffers.buffer[@as(usize, @intCast(bi +% 2))] = self.buffers.pixel[2];
                self.buffers.buffer[@as(usize, @intCast(bi +% 3))] = self.buffers.pixel[3];
                bi +%= 4;
                continue :sw 1002;
            },
            1007 => {
                if (@as(u32, c8) == 255) continue :sw 1008 else continue :sw 1010;
            },
            1008 => {
                resume_point = 5;
                continue :sw 5;
            },
            1010 => {
                if (@as(u32, @as(u8, @bitCast(@as(i8, @truncate(@as(i32, c8) >> 6))))) == 0) continue :sw 1011 else continue :sw 1013;
            },
            1011 => {
                {
                    ci = 4 *% (@as(u32, @as(u8, @truncate(@as(u32, c8) & 63))));
                    self.buffers.pixel[0] = self.buffers.cache[@intCast(ci)];
                    self.buffers.pixel[1] = self.buffers.cache[@as(usize, @intCast(ci +% 1))];
                    self.buffers.pixel[2] = self.buffers.cache[@as(usize, @intCast(ci +% 2))];
                    self.buffers.pixel[3] = self.buffers.cache[@as(usize, @intCast(ci +% 3))];
                    self.buffers.buffer[@intCast(bi)] = self.buffers.pixel[0];
                    self.buffers.buffer[@as(usize, @intCast(bi +% 1))] = self.buffers.pixel[1];
                    self.buffers.buffer[@as(usize, @intCast(bi +% 2))] = self.buffers.pixel[2];
                    self.buffers.buffer[@as(usize, @intCast(bi +% 3))] = self.buffers.pixel[3];
                    bi +%= 4;
                    continue :sw 1002;
                }
                continue :sw 1006;
            },
            1013 => {
                if (@as(u32, @as(u8, @bitCast(@as(i8, @truncate(@as(i32, c8) >> 6))))) == 1) continue :sw 1014 else continue :sw 1016;
            },
            1014 => {
                {
                    self.buffers.pixel[2] +%= @as(u8, @truncate(@as(u32, @as(u8, @truncate(@as(u32, @as(u8, @bitCast(@as(i8, @truncate(@as(i32, c8) >> 4))))) & 3))) +% 254));
                    self.buffers.pixel[1] +%= @as(u8, @truncate(@as(u32, @as(u8, @truncate(@as(u32, @as(u8, @bitCast(@as(i8, @truncate(@as(i32, c8) >> 2))))) & 3))) +% 254));
                    self.buffers.pixel[0] +%= @as(u8, @truncate(@as(u32, @as(u8, @truncate(@as(u32, c8) & 3))) +% 254));
                }
                continue :sw 1006;
            },
            1016 => {
                if (@as(u32, @as(u8, @bitCast(@as(i8, @truncate(@as(i32, c8) >> 6))))) == 2) continue :sw 1017 else continue :sw 1019;
            },
            1017 => {
                dg = @as(u8, @truncate(@as(u32, @as(u8, @truncate(@as(u32, c8) & 63))) +% 224));
                resume_point = 9;
                continue :sw 9;
            },
            1019 => {
                {
                    bj = bi +% (4 *% (63 & (1 +% (@as(u32, c8)))));
                    while (bi < bj) {
                        self.buffers.buffer[@intCast(bi)] = self.buffers.pixel[0];
                        self.buffers.buffer[@as(usize, @intCast(bi +% 1))] = self.buffers.pixel[1];
                        self.buffers.buffer[@as(usize, @intCast(bi +% 2))] = self.buffers.pixel[2];
                        self.buffers.buffer[@as(usize, @intCast(bi +% 3))] = self.buffers.pixel[3];
                        bi +%= 4;
                    }
                    continue :sw 1002;
                }
                continue :sw 1006;
            },
            1021 => {
                src.meta.ri = byteDistance(src_ptr, src.data.ptr);
                return status;
            },
            else => unreachable,
        }
    }

    fn fromBufferToDst(self: *Decoder, dst: *PixelBuffer) Status {
        var dst_pixfmt: PixelFormat = .{};
        var dst_bits_per_pixel: u32 = 0;
        var v_dst_bytes_per_pixel: u32 = 0;
        var dst_bytes_per_row: u64 = 0;
        var tab: TableU8 = .{};
        var bi: u32 = 0;
        var rem_x: u32 = 0;
        var v_dst: []u8 = &.{};
        var v_src: []u8 = &.{};
        var src_length: u32 = 0;
        var i: u64 = 0;
        dst_pixfmt = dst.pixelFormat();
        dst_bits_per_pixel = dst_pixfmt.bitsPerPixel();
        if ((dst_bits_per_pixel & 7) != 0) {
            return Status.error_unsupported_option;
        }
        v_dst_bytes_per_pixel = dst_bits_per_pixel / 8;
        dst_bytes_per_row = @as(u64, self.state.width *% v_dst_bytes_per_pixel);
        tab = dst.plane(0);
        while (bi < self.state.buffer_index) {
            if (self.state.width <= self.state.dst_x) {
                self.state.dst_x = 0;
                self.state.dst_y +%= 1;
                if (self.state.dst_y >= self.state.height) {
                    break;
                }
                rem_x = self.state.width;
            } else {
                rem_x = self.state.width -% self.state.dst_x;
            }
            v_src = self.buffers.buffer[@as(usize, @intCast(bi))..@as(usize, @intCast(self.state.buffer_index))];
            if ((@as(u64, 4 *% rem_x)) < v_src.len) {
                v_src = subsliceJ(v_src, @as(u64, 4 *% rem_x));
            }
            src_length = @as(u32, @truncate(v_src.len));
            bi +%= src_length;
            v_dst = privTableU8RowU32(tab, self.state.dst_y);
            if (dst_bytes_per_row < v_dst.len) {
                v_dst = subsliceJ(v_dst, dst_bytes_per_row);
            }
            i = (@as(u64, self.state.dst_x)) *% (@as(u64, v_dst_bytes_per_pixel));
            self.state.dst_x +%= src_length / 4;
            if (i < v_dst.len) {
                _ = self.state.swizzler.swizzleInterleavedFromSlice(subsliceI(v_dst, i), dst.palette(), v_src);
            }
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
        if ((a_index != 0) or (io_position != 14)) {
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
