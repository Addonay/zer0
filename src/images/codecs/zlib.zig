// Copyright 2017 The Wuffs Authors. SPDX-License-Identifier: Apache-2.0 OR MIT

const std = @import("std");
const adler32 = @import("adler32.zig");
const deflate = @import("deflate.zig");
const base = @import("../base.zig");
const InitializeOptions = base.InitializeOptions;
const IoBuffer = base.IoBuffer;
const IoTransformer = base.IoTransformer;
const MAGIC_DISABLED = base.MAGIC_DISABLED;
const MAGIC_OK = base.MAGIC_OK;
const OptionalU63 = base.OptionalU63;
const RangeIIU64 = base.RangeIIU64;
const Status = base.Status;
const byteDistance = base.byteDistance;
const emptyConstPtr = base.emptyConstPtr;
const emptyMutPtr = base.emptyMutPtr;
const makeOptionalU63 = base.makeOptionalU63;
const makeRangeIiU64 = base.makeRangeIiU64;
const peekU16BE = base.peekU16BE;
const peekU32BE = base.peekU32BE;
const privIoSince = base.privIoSince;
const ptrDiffU8 = base.ptrDiffU8;
const statusReprEql = base.statusReprEql;

pub const note_dictionary_required: Status = .{ .repr = "@zlib: dictionary required" };
pub const error_bad_checksum: Status = .{ .repr = "#zlib: bad checksum" };
pub const error_bad_compression_method: Status = .{ .repr = "#zlib: bad compression method" };
pub const error_bad_compression_window_size: Status = .{ .repr = "#zlib: bad compression window size" };
pub const error_bad_parity_check: Status = .{ .repr = "#zlib: bad parity check" };
pub const error_incorrect_dictionary: Status = .{ .repr = "#zlib: incorrect dictionary" };
pub const error_truncated_input: Status = .{ .repr = "#zlib: truncated input" };
pub const QUIRK_JUST_RAW_DEFLATE = 2056083456;
pub const DECODER_DST_HISTORY_RETAIN_LENGTH_MAX_INCL_WORST_CASE = 0;
pub const DECODER_WORKBUF_LEN_MAX_INCL_WORST_CASE = 1;
pub const QUIRKS_BASE = 2056083456;
pub const QUIRKS_COUNT = 1;

pub const Decoder = struct {
    state: struct {
        magic: u32 = 0,
        active_coroutine: u32 = 0,
        bad_call_sequence: bool = false,
        header_complete: bool = false,
        got_dictionary: bool = false,
        want_dictionary: bool = false,
        quirks: [1]bool = std.mem.zeroes([1]bool),
        ignore_checksum: bool = false,
        dict_id_have: u32 = 0,
        dict_id_want: u32 = 0,
        p_transform_io: u32 = 0,
        p_do_transform_io: u32 = 0,
    } = .{},
    buffers: struct {
        checksum: adler32.Hasher = .{},
        dict_id_hasher: adler32.Hasher = .{},
        flate: deflate.Decoder = .{},
        s_do_transform_io: struct {
            checksum_have: u32 = 0,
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

    pub inline fn ioTransformer(self: *Decoder) IoTransformer {
        return IoTransformer.from(self);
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
        {
            const z: Status = self.buffers.checksum.initialize(options);
            if (z.repr != null) {
                return z;
            }
        }
        {
            const z_1: Status = self.buffers.dict_id_hasher.initialize(options);
            if (z_1.repr != null) {
                return z_1;
            }
        }
        {
            const z_2: Status = self.buffers.flate.initialize(options);
            if (z_2.repr != null) {
                return z_2;
            }
        }
        self.state.magic = MAGIC_OK;
        return Status.ok;
    }

    pub fn dictionaryId(self: *const Decoder) u32 {
        if ((self.state.magic != MAGIC_OK) and (self.state.magic != MAGIC_DISABLED)) {
            return 0;
        }
        return self.state.dict_id_want;
    }

    pub fn addDictionary(self: *Decoder, dict: []const u8) void {
        if (self.state.magic != MAGIC_OK) {
            return;
        }
        if (self.state.header_complete) {
            self.state.bad_call_sequence = true;
        } else {
            self.state.dict_id_have = self.buffers.dict_id_hasher.updateU32(dict);
            self.buffers.flate.addHistory(dict);
        }
        self.state.got_dictionary = true;
        return;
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
        var v_key: u32 = 0;
        if ((key == 2) and self.state.ignore_checksum) {
            return 1;
        } else if (key >= 2056083456) {
            v_key = key -% 2056083456;
            if (v_key < 1) {
                if (self.state.quirks[@intCast(v_key)]) {
                    return 1;
                }
            }
        }
        return 0;
    }

    pub fn setQuirkU64(self: *Decoder, arg_key: u32, value: u64) Status {
        var key: u32 = arg_key;
        if (self.state.magic != MAGIC_OK) {
            return if (self.state.magic == MAGIC_DISABLED) Status.error_disabled_by_previous_error else Status.error_initialize_not_called;
        }
        if (self.state.header_complete) {
            self.state.bad_call_sequence = true;
            return Status.error_bad_call_sequence;
        } else if (key == 2) {
            self.state.ignore_checksum = value > 0;
            return Status.ok;
        } else if (key >= 2056083456) {
            key -%= 2056083456;
            if (key < 1) {
                self.state.quirks[@intCast(key)] = value > 0;
                return Status.ok;
            }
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

    pub fn dstHistoryRetainLength(self: *const Decoder) OptionalU63 {
        if ((self.state.magic != MAGIC_OK) and (self.state.magic != MAGIC_DISABLED)) {
            return makeOptionalU63(false, 0);
        }
        return makeOptionalU63(true, 0);
    }

    pub fn workbufLen(self: *const Decoder) RangeIIU64 {
        if ((self.state.magic != MAGIC_OK) and (self.state.magic != MAGIC_DISABLED)) {
            return RangeIIU64{};
        }
        return makeRangeIiU64(1, 1);
    }

    pub fn transformIo(self: *Decoder, dst: ?*IoBuffer, src: ?*IoBuffer, workbuf: []u8) Status {
        var t_0: Status = .{};
        if (self.state.magic != MAGIC_OK) {
            return if (self.state.magic == MAGIC_DISABLED) Status.error_disabled_by_previous_error else Status.error_initialize_not_called;
        }
        if (dst == null or src == null) {
            self.state.magic = MAGIC_DISABLED;
            return Status.error_bad_argument;
        }
        if ((self.state.active_coroutine != 0) and (self.state.active_coroutine != 1)) {
            self.state.magic = MAGIC_DISABLED;
            return Status.error_interleaved_coroutine_calls;
        }
        self.state.active_coroutine = 0;
        var status: Status = Status.ok;
        var v_status: Status = Status.ok;
        var resume_point: u32 = self.state.p_transform_io;
        sw: switch (resume_point) {
            0, 1 => continue :sw 1002,
            1002 => {
                {
                    t_0 = self.doTransformIo(dst, src, workbuf);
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
                self.state.p_transform_io = if (status.isSuspension()) resume_point else 0;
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
                self.state.p_transform_io = 0;
                continue :sw 1003;
            },
            else => unreachable,
        }
    }

    fn doTransformIo(self: *Decoder, dst: ?*IoBuffer, src: ?*IoBuffer, workbuf: []u8) Status {
        var t_0: u16 = 0;
        var t_1: u32 = 0;
        var t_2: Status = .{};
        var t_3: u32 = 0;
        var status: Status = Status.ok;
        var v_x: u16 = 0;
        var checksum_have: u32 = 0;
        var v_status: Status = Status.ok;
        var checksum_want: u32 = 0;
        var mark: u64 = 0;
        var dst_ptr: [*]u8 = emptyMutPtr(u8);
        var dst_base: [*]u8 = emptyMutPtr(u8);
        var dst_start: [*]u8 = emptyMutPtr(u8);
        var dst_end: [*]u8 = emptyMutPtr(u8);
        if (dst != null) {
            dst_base = dst.?.data.ptr;
            dst_start = dst_base + dst.?.meta.wi;
            dst_ptr = dst_start;
            dst_end = dst_base + dst.?.data.len;
            if (dst.?.meta.closed) {
                dst_end = dst_ptr;
            }
        }
        var src_ptr: [*]const u8 = emptyConstPtr(u8);
        var src_base: [*]const u8 = emptyConstPtr(u8);
        var src_start: [*]const u8 = emptyConstPtr(u8);
        var src_end: [*]const u8 = emptyConstPtr(u8);
        if (src != null) {
            src_base = src.?.data.ptr;
            src_start = src_base + src.?.meta.ri;
            src_ptr = src_start;
            src_end = src_base + src.?.meta.wi;
        }
        var resume_point: u32 = self.state.p_do_transform_io;
        if (resume_point != 0) {
            checksum_have = self.buffers.s_do_transform_io.checksum_have;
        }
        sw: switch (resume_point) {
            0 => {
                if (self.state.bad_call_sequence) continue :sw 1001 else continue :sw 1003;
            },
            1 => {
                if (ptrDiffU8(src_end, src_ptr) >= 2) continue :sw 1011 else continue :sw 1013;
            },
            2 => {
                while (true) {
                    if (src_ptr == src_end) {
                        status = Status.suspension_short_read;
                        continue :sw 1014;
                    }
                    const scratch: *u64 = &self.buffers.s_do_transform_io.scratch;
                    var num_bits_0: u32 = @as(u32, @truncate(scratch.* & 255));
                    scratch.* >>= 8;
                    scratch.* <<= 8;
                    scratch.* |= (@as(u64, src_ptr[0])) << @intCast(56 -% num_bits_0);
                    src_ptr += 1;
                    if (num_bits_0 == 8) {
                        t_0 = @as(u16, @truncate(scratch.* >> 48));
                        break;
                    }
                    num_bits_0 +%= 8;
                    scratch.* |= @as(u64, num_bits_0);
                }
                continue :sw 1012;
            },
            3 => {
                if (ptrDiffU8(src_end, src_ptr) >= 4) continue :sw 1018 else continue :sw 1020;
            },
            4 => {
                while (true) {
                    if (src_ptr == src_end) {
                        status = Status.suspension_short_read;
                        continue :sw 1014;
                    }
                    const scratch_1: *u64 = &self.buffers.s_do_transform_io.scratch;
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
                continue :sw 1019;
            },
            5 => continue :sw 1023,
            6 => {
                if (ptrDiffU8(src_end, src_ptr) >= 4) continue :sw 1026 else continue :sw 1028;
            },
            7 => {
                while (true) {
                    if (src_ptr == src_end) {
                        status = Status.suspension_short_read;
                        continue :sw 1014;
                    }
                    const scratch_2: *u64 = &self.buffers.s_do_transform_io.scratch;
                    var num_bits_3: u32 = @as(u32, @truncate(scratch_2.* & 255));
                    scratch_2.* >>= 8;
                    scratch_2.* <<= 8;
                    scratch_2.* |= (@as(u64, src_ptr[0])) << @intCast(56 -% num_bits_3);
                    src_ptr += 1;
                    if (num_bits_3 == 24) {
                        t_3 = @as(u32, @truncate(scratch_2.* >> 32));
                        break;
                    }
                    num_bits_3 +%= 8;
                    scratch_2.* |= @as(u64, num_bits_3);
                }
                continue :sw 1027;
            },
            1001 => {
                {
                    status = Status.error_bad_call_sequence;
                    continue :sw 1004;
                }
                continue :sw 1002;
            },
            1002 => {
                self.state.header_complete = true;
                continue :sw 1023;
            },
            1003 => {
                if (self.state.quirks[0]) continue :sw 1002 else continue :sw 1007;
            },
            1004 => {
                if (dst != null) {
                    dst.?.meta.wi = byteDistance(dst_ptr, dst.?.data.ptr);
                }
                if (src != null) {
                    src.?.meta.ri = byteDistance(src_ptr, src.?.data.ptr);
                }
                return status;
            },
            1007 => {
                if (!self.state.want_dictionary) continue :sw 1008 else continue :sw 1010;
            },
            1008 => {
                resume_point = 1;
                continue :sw 1;
            },
            1010 => {
                if (self.state.dict_id_have != self.state.dict_id_want) {
                    if (self.state.got_dictionary) {
                        status = error_incorrect_dictionary;
                        continue :sw 1004;
                    }
                    status = note_dictionary_required;
                    continue :sw 1021;
                }
                continue :sw 1002;
            },
            1011 => {
                {
                    t_0 = peekU16BE(src_ptr);
                    src_ptr += 2;
                }
                continue :sw 1012;
            },
            1012 => {
                v_x = t_0;
                if (@as(u32, @as(u16, @truncate(@as(u32, @as(u16, @bitCast(@as(i16, @truncate(@as(i32, v_x) >> 8))))) & 15))) != 8) {
                    status = error_bad_compression_method;
                    continue :sw 1004;
                }
                if (@as(u32, @as(u16, @bitCast(@as(i16, @truncate(@as(i32, v_x) >> 12))))) > 7) {
                    status = error_bad_compression_window_size;
                    continue :sw 1004;
                }
                if (@as(u32, @as(u16, @truncate(@as(u32, v_x) % 31))) != 0) {
                    status = error_bad_parity_check;
                    continue :sw 1004;
                }
                self.state.want_dictionary = @as(u32, @as(u16, @truncate(@as(u32, v_x) & 32))) != 0;
                if (self.state.want_dictionary) continue :sw 1015 else continue :sw 1017;
            },
            1013 => {
                self.buffers.s_do_transform_io.scratch = 0;
                resume_point = 2;
                continue :sw 2;
            },
            1014 => {
                self.state.p_do_transform_io = if (status.isSuspension()) resume_point else 0;
                self.buffers.s_do_transform_io.checksum_have = checksum_have;
                continue :sw 1004;
            },
            1015 => {
                self.state.dict_id_have = 1;
                resume_point = 3;
                continue :sw 3;
            },
            1017 => {
                if (self.state.got_dictionary) {
                    status = error_incorrect_dictionary;
                    continue :sw 1004;
                }
                continue :sw 1002;
            },
            1018 => {
                {
                    t_1 = peekU32BE(src_ptr);
                    src_ptr += 4;
                }
                continue :sw 1019;
            },
            1019 => {
                self.state.dict_id_want = t_1;
                status = note_dictionary_required;
                continue :sw 1021;
            },
            1020 => {
                self.buffers.s_do_transform_io.scratch = 0;
                resume_point = 4;
                continue :sw 4;
            },
            1021 => {
                self.state.p_do_transform_io = 0;
                continue :sw 1004;
            },
            1022 => {
                if (!self.state.quirks[0]) continue :sw 1024 else continue :sw 1021;
            },
            1023 => {
                mark = byteDistance(dst_ptr, dst_base);
                {
                    if (dst != null) {
                        dst.?.meta.wi = byteDistance(dst_ptr, dst.?.data.ptr);
                    }
                    if (src != null) {
                        src.?.meta.ri = byteDistance(src_ptr, src.?.data.ptr);
                    }
                    t_2 = self.buffers.flate.transformIo(dst, src, workbuf);
                    v_status = t_2;
                    if (dst != null) {
                        dst_ptr = dst.?.data.ptr + dst.?.meta.wi;
                    }
                    if (src != null) {
                        src_ptr = src.?.data.ptr + src.?.meta.ri;
                    }
                }
                if (!self.state.ignore_checksum and !self.state.quirks[0]) {
                    checksum_have = self.buffers.checksum.updateU32(privIoSince(mark, byteDistance(dst_ptr, dst_base), dst_base));
                }
                if (v_status.isOk()) {
                    continue :sw 1022;
                }
                status = v_status;
                if (status.isOk()) {
                    continue :sw 1021;
                } else if (!status.isSuspension()) {
                    continue :sw 1004;
                }
                resume_point = 5;
                continue :sw 1014;
            },
            1024 => {
                resume_point = 6;
                continue :sw 6;
            },
            1026 => {
                {
                    t_3 = peekU32BE(src_ptr);
                    src_ptr += 4;
                }
                continue :sw 1027;
            },
            1027 => {
                checksum_want = t_3;
                if (!self.state.ignore_checksum and (checksum_have != checksum_want)) {
                    status = error_bad_checksum;
                    continue :sw 1004;
                }
                continue :sw 1021;
            },
            1028 => {
                self.buffers.s_do_transform_io.scratch = 0;
                resume_point = 7;
                continue :sw 7;
            },
            else => unreachable,
        }
    }
};
