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
const peekU32LE = base.peekU32LE;
const peekU8 = base.peekU8;
const privIoSince = base.privIoSince;
const privTableU8RowU32 = base.privTableU8RowU32;
const ptrDiffU8 = base.ptrDiffU8;
const statusReprEql = base.statusReprEql;
const subsliceI = base.subsliceI;

pub const error_bad_header: Status = .{ .repr = "#targa: bad header" };
pub const error_bad_run_length_encoding: Status = .{ .repr = "#targa: bad run length encoding" };
pub const error_truncated_input: Status = .{ .repr = "#targa: truncated input" };
pub const error_unsupported_targa_file: Status = .{ .repr = "#targa: unsupported TARGA file" };
pub const DECODER_WORKBUF_LEN_MAX_INCL_WORST_CASE = 0;

pub const Decoder = struct {
    state: struct {
        magic: u32 = 0,
        active_coroutine: u32 = 0,
        width: u32 = 0,
        height: u32 = 0,
        call_sequence: u8 = 0,
        header_id_length: u8 = 0,
        header_color_map_type: u8 = 0,
        header_image_type: u8 = 0,
        header_color_map_first_entry_index: u16 = 0,
        header_color_map_length: u16 = 0,
        header_color_map_entry_size: u8 = 0,
        header_pixel_depth: u8 = 0,
        header_image_descriptor: u8 = 0,
        is_opaque: bool = false,
        scratch_bytes_per_pixel: u32 = 0,
        src_bytes_per_pixel: u32 = 0,
        src_pixfmt: u32 = 0,
        frame_config_io_position: u64 = 0,
        swizzler: PixelSwizzler = .{},
        p_decode_image_config: u32 = 0,
        p_do_decode_image_config: u32 = 0,
        p_decode_frame_config: u32 = 0,
        p_do_decode_frame_config: u32 = 0,
        p_decode_frame: u32 = 0,
        p_do_decode_frame: u32 = 0,
    } = .{},
    buffers: struct {
        dst_palette: [1024]u8 = @splat(0),
        src_palette: [1024]u8 = @splat(0),
        scratch: [4]u8 = @splat(0),
        s_do_decode_image_config: struct {
            i: u32 = 0,
            scratch: u64 = 0,
        } = .{},
        s_do_decode_frame: struct {
            v_dst_bytes_per_pixel: u64 = 0,
            dst_x: u32 = 0,
            dst_y: u32 = 0,
            mark: u64 = 0,
            num_pixels32: u32 = 0,
            lit_length: u32 = 0,
            run_length: u32 = 0,
            num_dst_bytes: u64 = 0,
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
        var t_0: u8 = 0;
        var t_1: u8 = 0;
        var t_2: u8 = 0;
        var t_3: u16 = 0;
        var t_4: u16 = 0;
        var t_5: u8 = 0;
        var t_6: u32 = 0;
        var t_7: u32 = 0;
        var t_8: u8 = 0;
        var t_9: u8 = 0;
        var t_10: u32 = 0;
        var t_11: u32 = 0;
        var t_12: u32 = 0;
        var status: Status = Status.ok;
        var c32: u32 = 0;
        var c5: u32 = 0;
        var i: u32 = 0;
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
            i = self.buffers.s_do_decode_image_config.i;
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
                if (src_ptr == src_end) {
                    status = Status.suspension_short_read;
                    continue :sw 1002;
                }
                t_0 = src_ptr[0];
                src_ptr += 1;
                self.state.header_id_length = t_0;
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
                self.state.header_color_map_type = t_1;
                if (@as(u32, self.state.header_color_map_type) > 1) {
                    status = error_bad_header;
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
                self.state.header_image_type = t_2;
                if ((((((@as(u32, self.state.header_image_type) == 1) or (@as(u32, self.state.header_image_type) == 2)) or (@as(u32, self.state.header_image_type) == 3)) or (@as(u32, self.state.header_image_type) == 9)) or (@as(u32, self.state.header_image_type) == 10)) or (@as(u32, self.state.header_image_type) == 11)) {} else {
                    status = error_bad_header;
                    continue :sw 1001;
                }
                resume_point = 4;
                continue :sw 4;
            },
            4 => {
                if (ptrDiffU8(src_end, src_ptr) >= 2) continue :sw 1003 else continue :sw 1005;
            },
            5 => {
                while (true) {
                    if (src_ptr == src_end) {
                        status = Status.suspension_short_read;
                        continue :sw 1002;
                    }
                    const scratch: *u64 = &self.buffers.s_do_decode_image_config.scratch;
                    var num_bits_3: u32 = @as(u32, @truncate(scratch.* >> 56));
                    scratch.* <<= 8;
                    scratch.* >>= 8;
                    scratch.* |= (@as(u64, src_ptr[0])) << @intCast(num_bits_3);
                    src_ptr += 1;
                    if (num_bits_3 == 8) {
                        t_3 = @as(u16, @truncate(scratch.*));
                        break;
                    }
                    num_bits_3 +%= 8;
                    scratch.* |= (@as(u64, num_bits_3)) << 56;
                }
                continue :sw 1004;
            },
            6 => {
                if (ptrDiffU8(src_end, src_ptr) >= 2) continue :sw 1006 else continue :sw 1008;
            },
            7 => {
                while (true) {
                    if (src_ptr == src_end) {
                        status = Status.suspension_short_read;
                        continue :sw 1002;
                    }
                    const scratch_1: *u64 = &self.buffers.s_do_decode_image_config.scratch;
                    var num_bits_4: u32 = @as(u32, @truncate(scratch_1.* >> 56));
                    scratch_1.* <<= 8;
                    scratch_1.* >>= 8;
                    scratch_1.* |= (@as(u64, src_ptr[0])) << @intCast(num_bits_4);
                    src_ptr += 1;
                    if (num_bits_4 == 8) {
                        t_4 = @as(u16, @truncate(scratch_1.*));
                        break;
                    }
                    num_bits_4 +%= 8;
                    scratch_1.* |= (@as(u64, num_bits_4)) << 56;
                }
                continue :sw 1007;
            },
            8 => {
                if (src_ptr == src_end) {
                    status = Status.suspension_short_read;
                    continue :sw 1002;
                }
                t_5 = src_ptr[0];
                src_ptr += 1;
                self.state.header_color_map_entry_size = t_5;
                if (@as(u32, self.state.header_color_map_type) != 0) {
                    if ((@as(u32, self.state.header_color_map_first_entry_index) != 0) or (@as(u32, self.state.header_color_map_length) > 256)) {
                        status = error_unsupported_targa_file;
                        continue :sw 1001;
                    } else if ((((@as(u32, self.state.header_color_map_entry_size) != 15) and (@as(u32, self.state.header_color_map_entry_size) != 16)) and (@as(u32, self.state.header_color_map_entry_size) != 24)) and (@as(u32, self.state.header_color_map_entry_size) != 32)) {
                        status = error_bad_header;
                        continue :sw 1001;
                    }
                } else {
                    if (((@as(u32, self.state.header_color_map_first_entry_index) != 0) or (@as(u32, self.state.header_color_map_length) != 0)) or (@as(u32, self.state.header_color_map_entry_size) != 0)) {
                        status = error_bad_header;
                        continue :sw 1001;
                    }
                }
                self.buffers.s_do_decode_image_config.scratch = 4;
                resume_point = 9;
                continue :sw 9;
            },
            9 => {
                if (self.buffers.s_do_decode_image_config.scratch > (byteDistance(src_end, src_ptr))) {
                    self.buffers.s_do_decode_image_config.scratch -%= byteDistance(src_end, src_ptr);
                    src_ptr = src_end;
                    status = Status.suspension_short_read;
                    continue :sw 1002;
                }
                src_ptr += @as(usize, @intCast(self.buffers.s_do_decode_image_config.scratch));
                resume_point = 10;
                continue :sw 10;
            },
            10 => {
                if (ptrDiffU8(src_end, src_ptr) >= 2) continue :sw 1009 else continue :sw 1011;
            },
            11 => {
                while (true) {
                    if (src_ptr == src_end) {
                        status = Status.suspension_short_read;
                        continue :sw 1002;
                    }
                    const scratch_2: *u64 = &self.buffers.s_do_decode_image_config.scratch;
                    var num_bits_6: u32 = @as(u32, @truncate(scratch_2.* >> 56));
                    scratch_2.* <<= 8;
                    scratch_2.* >>= 8;
                    scratch_2.* |= (@as(u64, src_ptr[0])) << @intCast(num_bits_6);
                    src_ptr += 1;
                    if (num_bits_6 == 8) {
                        t_6 = @as(u32, @truncate(scratch_2.*));
                        break;
                    }
                    num_bits_6 +%= 8;
                    scratch_2.* |= (@as(u64, num_bits_6)) << 56;
                }
                continue :sw 1010;
            },
            12 => {
                if (ptrDiffU8(src_end, src_ptr) >= 2) continue :sw 1012 else continue :sw 1014;
            },
            13 => {
                while (true) {
                    if (src_ptr == src_end) {
                        status = Status.suspension_short_read;
                        continue :sw 1002;
                    }
                    const scratch_3: *u64 = &self.buffers.s_do_decode_image_config.scratch;
                    var num_bits_7: u32 = @as(u32, @truncate(scratch_3.* >> 56));
                    scratch_3.* <<= 8;
                    scratch_3.* >>= 8;
                    scratch_3.* |= (@as(u64, src_ptr[0])) << @intCast(num_bits_7);
                    src_ptr += 1;
                    if (num_bits_7 == 8) {
                        t_7 = @as(u32, @truncate(scratch_3.*));
                        break;
                    }
                    num_bits_7 +%= 8;
                    scratch_3.* |= (@as(u64, num_bits_7)) << 56;
                }
                continue :sw 1013;
            },
            14 => {
                if (src_ptr == src_end) {
                    status = Status.suspension_short_read;
                    continue :sw 1002;
                }
                t_8 = src_ptr[0];
                src_ptr += 1;
                self.state.header_pixel_depth = t_8;
                if ((((((@as(u32, self.state.header_pixel_depth) != 1) and (@as(u32, self.state.header_pixel_depth) != 8)) and (@as(u32, self.state.header_pixel_depth) != 15)) and (@as(u32, self.state.header_pixel_depth) != 16)) and (@as(u32, self.state.header_pixel_depth) != 24)) and (@as(u32, self.state.header_pixel_depth) != 32)) {
                    status = error_bad_header;
                    continue :sw 1001;
                }
                if (@as(u32, @as(u8, @truncate(@as(u32, self.state.header_image_type) | 8))) == 9) {
                    self.state.scratch_bytes_per_pixel = 1;
                    self.state.src_bytes_per_pixel = 1;
                    self.state.src_pixfmt = 2164523016;
                    self.state.is_opaque = (@as(u32, self.state.header_color_map_entry_size) == 15) or (@as(u32, self.state.header_color_map_entry_size) == 24);
                } else if (@as(u32, @as(u8, @truncate(@as(u32, self.state.header_image_type) | 8))) == 10) {
                    if ((@as(u32, self.state.header_pixel_depth) == 15) or (@as(u32, self.state.header_pixel_depth) == 16)) {
                        self.state.scratch_bytes_per_pixel = 4;
                        self.state.src_bytes_per_pixel = 0;
                        self.state.src_pixfmt = 2164295816;
                    } else if (@as(u32, self.state.header_pixel_depth) == 24) {
                        self.state.scratch_bytes_per_pixel = 3;
                        self.state.src_bytes_per_pixel = 3;
                        self.state.src_pixfmt = 2147485832;
                        self.state.is_opaque = true;
                    } else if (@as(u32, self.state.header_pixel_depth) == 32) {
                        self.state.scratch_bytes_per_pixel = 4;
                        self.state.src_bytes_per_pixel = 4;
                        self.state.src_pixfmt = 2164295816;
                    } else {
                        status = error_unsupported_targa_file;
                        continue :sw 1001;
                    }
                } else {
                    if (@as(u32, self.state.header_pixel_depth) == 8) {
                        self.state.scratch_bytes_per_pixel = 1;
                        self.state.src_bytes_per_pixel = 1;
                        self.state.src_pixfmt = 536870920;
                        self.state.is_opaque = true;
                    } else {
                        status = error_unsupported_targa_file;
                        continue :sw 1001;
                    }
                }
                resume_point = 15;
                continue :sw 15;
            },
            15 => {
                if (src_ptr == src_end) {
                    status = Status.suspension_short_read;
                    continue :sw 1002;
                }
                t_9 = src_ptr[0];
                src_ptr += 1;
                self.state.header_image_descriptor = t_9;
                if (@as(u32, @as(u8, @truncate(@as(u32, self.state.header_image_descriptor) & 16))) != 0) {
                    status = error_unsupported_targa_file;
                    continue :sw 1001;
                }
                self.buffers.s_do_decode_image_config.scratch = @as(u64, @as(u32, self.state.header_id_length));
                resume_point = 16;
                continue :sw 16;
            },
            16 => {
                if (self.buffers.s_do_decode_image_config.scratch > (byteDistance(src_end, src_ptr))) {
                    self.buffers.s_do_decode_image_config.scratch -%= byteDistance(src_end, src_ptr);
                    src_ptr = src_end;
                    status = Status.suspension_short_read;
                    continue :sw 1002;
                }
                src_ptr += @as(usize, @intCast(self.buffers.s_do_decode_image_config.scratch));
                if (@as(u32, self.state.header_color_map_type) != 0) continue :sw 1018 else continue :sw 1016;
            },
            17 => {
                if (ptrDiffU8(src_end, src_ptr) >= 3) continue :sw 1023 else continue :sw 1025;
            },
            18 => {
                while (true) {
                    if (src_ptr == src_end) {
                        status = Status.suspension_short_read;
                        continue :sw 1002;
                    }
                    const scratch_4: *u64 = &self.buffers.s_do_decode_image_config.scratch;
                    var num_bits_10: u32 = @as(u32, @truncate(scratch_4.* >> 56));
                    scratch_4.* <<= 8;
                    scratch_4.* >>= 8;
                    scratch_4.* |= (@as(u64, src_ptr[0])) << @intCast(num_bits_10);
                    src_ptr += 1;
                    if (num_bits_10 == 16) {
                        t_10 = @as(u32, @truncate(scratch_4.*));
                        break;
                    }
                    num_bits_10 +%= 8;
                    scratch_4.* |= (@as(u64, num_bits_10)) << 56;
                }
                continue :sw 1024;
            },
            19 => {
                if (ptrDiffU8(src_end, src_ptr) >= 4) continue :sw 1029 else continue :sw 1031;
            },
            20 => {
                while (true) {
                    if (src_ptr == src_end) {
                        status = Status.suspension_short_read;
                        continue :sw 1002;
                    }
                    const scratch_5: *u64 = &self.buffers.s_do_decode_image_config.scratch;
                    var num_bits_11: u32 = @as(u32, @truncate(scratch_5.* >> 56));
                    scratch_5.* <<= 8;
                    scratch_5.* >>= 8;
                    scratch_5.* |= (@as(u64, src_ptr[0])) << @intCast(num_bits_11);
                    src_ptr += 1;
                    if (num_bits_11 == 24) {
                        t_11 = @as(u32, @truncate(scratch_5.*));
                        break;
                    }
                    num_bits_11 +%= 8;
                    scratch_5.* |= (@as(u64, num_bits_11)) << 56;
                }
                continue :sw 1030;
            },
            21 => {
                if (ptrDiffU8(src_end, src_ptr) >= 2) continue :sw 1032 else continue :sw 1034;
            },
            22 => {
                while (true) {
                    if (src_ptr == src_end) {
                        status = Status.suspension_short_read;
                        continue :sw 1002;
                    }
                    const scratch_6: *u64 = &self.buffers.s_do_decode_image_config.scratch;
                    var num_bits_12: u32 = @as(u32, @truncate(scratch_6.* >> 56));
                    scratch_6.* <<= 8;
                    scratch_6.* >>= 8;
                    scratch_6.* |= (@as(u64, src_ptr[0])) << @intCast(num_bits_12);
                    src_ptr += 1;
                    if (num_bits_12 == 8) {
                        t_12 = @as(u32, @truncate(scratch_6.*));
                        break;
                    }
                    num_bits_12 +%= 8;
                    scratch_6.* |= (@as(u64, num_bits_12)) << 56;
                }
                continue :sw 1033;
            },
            1001 => {
                src.meta.ri = byteDistance(src_ptr, src.data.ptr);
                return status;
            },
            1002 => {
                self.state.p_do_decode_image_config = if (status.isSuspension()) resume_point else 0;
                self.buffers.s_do_decode_image_config.i = i;
                continue :sw 1001;
            },
            1003 => {
                {
                    t_3 = peekU16LE(src_ptr);
                    src_ptr += 2;
                }
                continue :sw 1004;
            },
            1004 => {
                self.state.header_color_map_first_entry_index = t_3;
                resume_point = 6;
                continue :sw 6;
            },
            1005 => {
                self.buffers.s_do_decode_image_config.scratch = 0;
                resume_point = 5;
                continue :sw 5;
            },
            1006 => {
                {
                    t_4 = peekU16LE(src_ptr);
                    src_ptr += 2;
                }
                continue :sw 1007;
            },
            1007 => {
                self.state.header_color_map_length = t_4;
                resume_point = 8;
                continue :sw 8;
            },
            1008 => {
                self.buffers.s_do_decode_image_config.scratch = 0;
                resume_point = 7;
                continue :sw 7;
            },
            1009 => {
                {
                    t_6 = @as(u32, peekU16LE(src_ptr));
                    src_ptr += 2;
                }
                continue :sw 1010;
            },
            1010 => {
                self.state.width = t_6;
                resume_point = 12;
                continue :sw 12;
            },
            1011 => {
                self.buffers.s_do_decode_image_config.scratch = 0;
                resume_point = 11;
                continue :sw 11;
            },
            1012 => {
                {
                    t_7 = @as(u32, peekU16LE(src_ptr));
                    src_ptr += 2;
                }
                continue :sw 1013;
            },
            1013 => {
                self.state.height = t_7;
                resume_point = 14;
                continue :sw 14;
            },
            1014 => {
                self.buffers.s_do_decode_image_config.scratch = 0;
                resume_point = 13;
                continue :sw 13;
            },
            1016 => {
                self.state.frame_config_io_position = src.meta.pos +| (byteDistance(src_ptr, src_base));
                if (dst != null) {
                    dst.?.set(self.state.src_pixfmt, 0, self.state.width, self.state.height, self.state.frame_config_io_position, self.state.is_opaque);
                }
                self.state.call_sequence = 32;
                self.state.p_do_decode_image_config = 0;
                continue :sw 1001;
            },
            1017 => {
                while (i < 256) {
                    self.buffers.src_palette[@as(usize, @intCast(i *% 4))] = 0;
                    self.buffers.src_palette[@as(usize, @intCast((i *% 4) +% 1))] = 0;
                    self.buffers.src_palette[@as(usize, @intCast((i *% 4) +% 2))] = 0;
                    self.buffers.src_palette[@as(usize, @intCast((i *% 4) +% 3))] = 255;
                    i +%= 1;
                }
                continue :sw 1016;
            },
            1018 => {
                if (i < (@as(u32, self.state.header_color_map_length))) continue :sw 1019 else continue :sw 1017;
            },
            1019 => {
                if (@as(u32, self.state.header_color_map_entry_size) == 24) continue :sw 1020 else continue :sw 1022;
            },
            1020 => {
                resume_point = 17;
                continue :sw 17;
            },
            1021 => {
                i +%= 1;
                continue :sw 1018;
            },
            1022 => {
                if (@as(u32, self.state.header_color_map_entry_size) == 32) continue :sw 1026 else continue :sw 1028;
            },
            1023 => {
                {
                    t_10 = peekU24LE(src_ptr);
                    src_ptr += 3;
                }
                continue :sw 1024;
            },
            1024 => {
                c32 = t_10;
                self.buffers.src_palette[@as(usize, @intCast((i & 255) *% 4))] = @as(u8, @truncate(c32));
                self.buffers.src_palette[@as(usize, @intCast(((i & 255) *% 4) +% 1))] = @as(u8, @truncate(c32 >> 8));
                self.buffers.src_palette[@as(usize, @intCast(((i & 255) *% 4) +% 2))] = @as(u8, @truncate(c32 >> 16));
                self.buffers.src_palette[@as(usize, @intCast(((i & 255) *% 4) +% 3))] = 255;
                continue :sw 1021;
            },
            1025 => {
                self.buffers.s_do_decode_image_config.scratch = 0;
                resume_point = 18;
                continue :sw 18;
            },
            1026 => {
                resume_point = 19;
                continue :sw 19;
            },
            1028 => {
                resume_point = 21;
                continue :sw 21;
            },
            1029 => {
                {
                    t_11 = peekU32LE(src_ptr);
                    src_ptr += 4;
                }
                continue :sw 1030;
            },
            1030 => {
                c32 = t_11;
                self.buffers.src_palette[@as(usize, @intCast((i & 255) *% 4))] = @as(u8, @truncate(c32));
                self.buffers.src_palette[@as(usize, @intCast(((i & 255) *% 4) +% 1))] = @as(u8, @truncate(c32 >> 8));
                self.buffers.src_palette[@as(usize, @intCast(((i & 255) *% 4) +% 2))] = @as(u8, @truncate(c32 >> 16));
                self.buffers.src_palette[@as(usize, @intCast(((i & 255) *% 4) +% 3))] = @as(u8, @truncate(c32 >> 24));
                continue :sw 1021;
            },
            1031 => {
                self.buffers.s_do_decode_image_config.scratch = 0;
                resume_point = 20;
                continue :sw 20;
            },
            1032 => {
                {
                    t_12 = @as(u32, peekU16LE(src_ptr));
                    src_ptr += 2;
                }
                continue :sw 1033;
            },
            1033 => {
                c32 = t_12;
                c5 = 31 & c32;
                self.buffers.src_palette[@as(usize, @intCast((i & 255) *% 4))] = @as(u8, @truncate((c5 << 3) | (c5 >> 2)));
                c5 = 31 & (c32 >> 5);
                self.buffers.src_palette[@as(usize, @intCast(((i & 255) *% 4) +% 1))] = @as(u8, @truncate((c5 << 3) | (c5 >> 2)));
                c5 = 31 & (c32 >> 10);
                self.buffers.src_palette[@as(usize, @intCast(((i & 255) *% 4) +% 2))] = @as(u8, @truncate((c5 << 3) | (c5 >> 2)));
                self.buffers.src_palette[@as(usize, @intCast(((i & 255) *% 4) +% 3))] = 255;
                continue :sw 1021;
            },
            1034 => {
                self.buffers.s_do_decode_image_config.scratch = 0;
                resume_point = 22;
                continue :sw 22;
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
                    dst.?.set(makeRectIeU32(0, 0, self.state.width, self.state.height), 0, 0, self.state.frame_config_io_position, 0, self.state.is_opaque, false, pixfmt.defaultBackgroundColor());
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
        var dst_pixfmt: PixelFormat = .{};
        var dst_bits_per_pixel: u32 = 0;
        var v_dst_bytes_per_pixel: u64 = 0;
        var dst_x: u32 = 0;
        var dst_y: u32 = 0;
        var tab: TableU8 = .{};
        var dst_palette: []u8 = &.{};
        var v_dst: []u8 = &.{};
        var dst_start: u64 = 0;
        var src_palette: []u8 = &.{};
        var mark: u64 = 0;
        var num_pixels64: u64 = 0;
        var num_pixels32: u32 = 0;
        var lit_length: u32 = 0;
        var run_length: u32 = 0;
        var num_dst_bytes: u64 = 0;
        var num_src_bytes: u32 = 0;
        var c32: u32 = 0;
        var c5: u32 = 0;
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
            v_dst_bytes_per_pixel = self.buffers.s_do_decode_frame.v_dst_bytes_per_pixel;
            dst_x = self.buffers.s_do_decode_frame.dst_x;
            dst_y = self.buffers.s_do_decode_frame.dst_y;
            mark = self.buffers.s_do_decode_frame.mark;
            num_pixels32 = self.buffers.s_do_decode_frame.num_pixels32;
            lit_length = self.buffers.s_do_decode_frame.lit_length;
            run_length = self.buffers.s_do_decode_frame.run_length;
            num_dst_bytes = self.buffers.s_do_decode_frame.num_dst_bytes;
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
            2 => {
                if (self.buffers.s_do_decode_frame.scratch > (byteDistance(src_end, src_ptr))) {
                    self.buffers.s_do_decode_frame.scratch -%= byteDistance(src_end, src_ptr);
                    src_ptr = src_end;
                    status = Status.suspension_short_read;
                    continue :sw 1007;
                }
                src_ptr += @as(usize, @intCast(self.buffers.s_do_decode_frame.scratch));
                _ = self.state.swizzler.swizzleInterleavedFromSlice(v_dst, dst_palette, privIoSince(mark, byteDistance(src_ptr, src_base), src_base));
                if (num_dst_bytes <= v_dst.len) {
                    v_dst = subsliceI(v_dst, num_dst_bytes);
                } else {
                    v_dst = &.{};
                }
                dst_x +%= num_pixels32;
                lit_length = (lit_length -% num_pixels32) & 65535;
                if (lit_length > 0) continue :sw 1025 else continue :sw 1017;
            },
            3, 4 => continue :sw 1012,
            5, 6 => continue :sw 1012,
            7, 8 => continue :sw 1012,
            9, 10 => continue :sw 1012,
            1002 => {
                if (@as(u32, self.state.header_color_map_type) != 0) {
                    src_palette = self.buffers.src_palette[0..1024];
                }
                v_status = self.state.swizzler.prepare(dst.pixelFormat(), dst.paletteOrElse(self.buffers.dst_palette[0..1024]), makePixelFormat(self.state.src_pixfmt), src_palette, blend);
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
                dst_pixfmt = dst.pixelFormat();
                dst_bits_per_pixel = dst_pixfmt.bitsPerPixel();
                if ((dst_bits_per_pixel & 7) != 0) {
                    status = Status.error_unsupported_option;
                    continue :sw 1009;
                }
                v_dst_bytes_per_pixel = @as(u64, dst_bits_per_pixel / 8);
                if (@as(u32, @as(u8, @truncate(@as(u32, self.state.header_image_descriptor) & 32))) == 0) {
                    dst_y = self.state.height -% 1;
                }
                if (@as(u32, @as(u8, @truncate(@as(u32, self.state.header_image_type) & 8))) == 0) {
                    lit_length = self.state.width;
                }
                continue :sw 1012;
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
                self.buffers.s_do_decode_frame.v_dst_bytes_per_pixel = v_dst_bytes_per_pixel;
                self.buffers.s_do_decode_frame.dst_x = dst_x;
                self.buffers.s_do_decode_frame.dst_y = dst_y;
                self.buffers.s_do_decode_frame.mark = mark;
                self.buffers.s_do_decode_frame.num_pixels32 = num_pixels32;
                self.buffers.s_do_decode_frame.lit_length = lit_length;
                self.buffers.s_do_decode_frame.run_length = run_length;
                self.buffers.s_do_decode_frame.num_dst_bytes = num_dst_bytes;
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
            1011 => {
                self.state.call_sequence = 96;
                continue :sw 1008;
            },
            1012 => {
                tab = dst.plane(0);
                dst_palette = dst.paletteOrElse(self.buffers.dst_palette[0..1024]);
                continue :sw 1014;
            },
            1014 => {
                if (dst_y < self.state.height) continue :sw 1015 else continue :sw 1011;
            },
            1015 => {
                v_dst = privTableU8RowU32(tab, dst_y);
                dst_start = (@as(u64, dst_x)) *% v_dst_bytes_per_pixel;
                if (dst_start <= v_dst.len) {
                    v_dst = subsliceI(v_dst, dst_start);
                } else {
                    v_dst = &.{};
                }
                continue :sw 1017;
            },
            1016 => {
                dst_x = 0;
                if (@as(u32, @as(u8, @truncate(@as(u32, self.state.header_image_descriptor) & 32))) == 0) {
                    dst_y -%= 1;
                } else {
                    dst_y +%= 1;
                }
                if (@as(u32, @as(u8, @truncate(@as(u32, self.state.header_image_type) & 8))) == 0) {
                    lit_length = self.state.width;
                }
                continue :sw 1014;
            },
            1017 => {
                if (dst_x < self.state.width) continue :sw 1018 else continue :sw 1016;
            },
            1018 => {
                if (self.state.src_bytes_per_pixel > 0) continue :sw 1019 else continue :sw 1021;
            },
            1019 => {
                if (lit_length > 0) continue :sw 1022 else continue :sw 1024;
            },
            1021 => {
                if (lit_length > 0) continue :sw 1047 else continue :sw 1049;
            },
            1022 => {
                mark = byteDistance(src_ptr, src_base);
                num_pixels64 = (byteDistance(src_end, src_ptr)) / (@as(u64, self.state.src_bytes_per_pixel));
                num_pixels32 = @as(u32, @truncate(@as(u64, @min(num_pixels64, @as(u64, lit_length)))));
                num_dst_bytes = (@as(u64, num_pixels32)) *% v_dst_bytes_per_pixel;
                num_src_bytes = num_pixels32 *% self.state.src_bytes_per_pixel;
                self.buffers.s_do_decode_frame.scratch = @as(u64, num_src_bytes);
                resume_point = 2;
                continue :sw 2;
            },
            1024 => {
                if (run_length > 0) continue :sw 1027 else continue :sw 1029;
            },
            1025 => {
                status = Status.suspension_short_read;
                resume_point = 3;
                continue :sw 1007;
            },
            1027 => {
                {
                    run_length -%= 1;
                    _ = self.state.swizzler.swizzleInterleavedFromSlice(v_dst, dst_palette, self.buffers.scratch[0..@as(usize, @intCast(self.state.scratch_bytes_per_pixel))]);
                    if (v_dst_bytes_per_pixel <= v_dst.len) {
                        v_dst = subsliceI(v_dst, v_dst_bytes_per_pixel);
                    }
                    dst_x +%= 1;
                }
                continue :sw 1017;
            },
            1029 => {
                if (src_end == src_ptr) continue :sw 1030 else continue :sw 1031;
            },
            1030 => {
                status = Status.suspension_short_read;
                resume_point = 4;
                continue :sw 1007;
            },
            1031 => {
                if ((@as(u32, peekU8(src_ptr))) < 128) continue :sw 1032 else continue :sw 1034;
            },
            1032 => {
                {
                    lit_length = (@as(u32, peekU8(src_ptr))) +% 1;
                    src_ptr += 1;
                    if ((lit_length +% dst_x) > self.state.width) {
                        status = error_bad_run_length_encoding;
                        continue :sw 1009;
                    }
                }
                continue :sw 1017;
            },
            1034 => {
                if (self.state.src_bytes_per_pixel == 1) continue :sw 1035 else continue :sw 1037;
            },
            1035 => {
                if ((byteDistance(src_end, src_ptr)) < 2) continue :sw 1038 else continue :sw 1039;
            },
            1036 => {
                if ((run_length +% dst_x) > self.state.width) {
                    status = error_bad_run_length_encoding;
                    continue :sw 1009;
                }
                continue :sw 1017;
            },
            1037 => {
                if (self.state.src_bytes_per_pixel == 3) continue :sw 1040 else continue :sw 1042;
            },
            1038 => {
                status = Status.suspension_short_read;
                resume_point = 5;
                continue :sw 1007;
            },
            1039 => {
                run_length = ((@as(u32, peekU8(src_ptr))) & 127) +% 1;
                src_ptr += 1;
                self.buffers.scratch[0] = peekU8(src_ptr);
                src_ptr += 1;
                continue :sw 1036;
            },
            1040 => {
                if ((byteDistance(src_end, src_ptr)) < 4) continue :sw 1043 else continue :sw 1044;
            },
            1042 => {
                if ((byteDistance(src_end, src_ptr)) < 5) continue :sw 1045 else continue :sw 1046;
            },
            1043 => {
                status = Status.suspension_short_read;
                resume_point = 6;
                continue :sw 1007;
            },
            1044 => {
                run_length = ((@as(u32, peekU8(src_ptr))) & 127) +% 1;
                src_ptr += 1;
                self.buffers.scratch[0] = peekU8(src_ptr);
                src_ptr += 1;
                self.buffers.scratch[1] = peekU8(src_ptr);
                src_ptr += 1;
                self.buffers.scratch[2] = peekU8(src_ptr);
                src_ptr += 1;
                continue :sw 1036;
            },
            1045 => {
                status = Status.suspension_short_read;
                resume_point = 7;
                continue :sw 1007;
            },
            1046 => {
                run_length = ((@as(u32, peekU8(src_ptr))) & 127) +% 1;
                src_ptr += 1;
                self.buffers.scratch[0] = peekU8(src_ptr);
                src_ptr += 1;
                self.buffers.scratch[1] = peekU8(src_ptr);
                src_ptr += 1;
                self.buffers.scratch[2] = peekU8(src_ptr);
                src_ptr += 1;
                self.buffers.scratch[3] = peekU8(src_ptr);
                src_ptr += 1;
                continue :sw 1036;
            },
            1047 => {
                if ((byteDistance(src_end, src_ptr)) < 2) continue :sw 1050 else continue :sw 1051;
            },
            1049 => {
                if (run_length > 0) continue :sw 1052 else continue :sw 1054;
            },
            1050 => {
                status = Status.suspension_short_read;
                resume_point = 8;
                continue :sw 1007;
            },
            1051 => {
                c32 = @as(u32, peekU16LE(src_ptr));
                src_ptr += 2;
                c5 = 31 & c32;
                self.buffers.scratch[0] = @as(u8, @truncate((c5 << 3) | (c5 >> 2)));
                c5 = 31 & (c32 >> 5);
                self.buffers.scratch[1] = @as(u8, @truncate((c5 << 3) | (c5 >> 2)));
                c5 = 31 & (c32 >> 10);
                self.buffers.scratch[2] = @as(u8, @truncate((c5 << 3) | (c5 >> 2)));
                self.buffers.scratch[3] = 255;
                _ = self.state.swizzler.swizzleInterleavedFromSlice(v_dst, dst_palette, self.buffers.scratch[0..4]);
                if (v_dst_bytes_per_pixel <= v_dst.len) {
                    v_dst = subsliceI(v_dst, v_dst_bytes_per_pixel);
                }
                dst_x +%= 1;
                lit_length -%= 1;
                continue :sw 1017;
            },
            1052 => {
                {
                    run_length -%= 1;
                    _ = self.state.swizzler.swizzleInterleavedFromSlice(v_dst, dst_palette, self.buffers.scratch[0..@as(usize, @intCast(self.state.scratch_bytes_per_pixel))]);
                    if (v_dst_bytes_per_pixel <= v_dst.len) {
                        v_dst = subsliceI(v_dst, v_dst_bytes_per_pixel);
                    }
                    dst_x +%= 1;
                }
                continue :sw 1017;
            },
            1054 => {
                if (src_end == src_ptr) continue :sw 1055 else continue :sw 1056;
            },
            1055 => {
                status = Status.suspension_short_read;
                resume_point = 9;
                continue :sw 1007;
            },
            1056 => {
                if ((@as(u32, peekU8(src_ptr))) < 128) continue :sw 1057 else continue :sw 1059;
            },
            1057 => {
                {
                    lit_length = (@as(u32, peekU8(src_ptr))) +% 1;
                    src_ptr += 1;
                    if ((lit_length +% dst_x) > self.state.width) {
                        status = error_bad_run_length_encoding;
                        continue :sw 1009;
                    }
                }
                continue :sw 1017;
            },
            1059 => {
                if ((byteDistance(src_end, src_ptr)) < 3) continue :sw 1060 else continue :sw 1061;
            },
            1060 => {
                status = Status.suspension_short_read;
                resume_point = 10;
                continue :sw 1007;
            },
            1061 => {
                run_length = ((@as(u32, peekU8(src_ptr))) & 127) +% 1;
                src_ptr += 1;
                c32 = @as(u32, peekU16LE(src_ptr));
                src_ptr += 2;
                c5 = 31 & c32;
                self.buffers.scratch[0] = @as(u8, @truncate((c5 << 3) | (c5 >> 2)));
                c5 = 31 & (c32 >> 5);
                self.buffers.scratch[1] = @as(u8, @truncate((c5 << 3) | (c5 >> 2)));
                c5 = 31 & (c32 >> 10);
                self.buffers.scratch[2] = @as(u8, @truncate((c5 << 3) | (c5 >> 2)));
                self.buffers.scratch[3] = 255;
                if ((run_length +% dst_x) > self.state.width) {
                    status = error_bad_run_length_encoding;
                    continue :sw 1009;
                }
                continue :sw 1017;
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
