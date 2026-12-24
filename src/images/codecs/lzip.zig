// Copyright 2017 The Wuffs Authors. SPDX-License-Identifier: Apache-2.0 OR MIT

const std = @import("std");
const crc32 = @import("crc32.zig");
const lzma = @import("lzma.zig");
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
const peekU32LE = base.peekU32LE;
const peekU40LE = base.peekU40LE;
const peekU64LE = base.peekU64LE;
const privIoCountSince = base.privIoCountSince;
const privIoSince = base.privIoSince;
const ptrDiffU8 = base.ptrDiffU8;
const statusReprEql = base.statusReprEql;

pub const error_bad_checksum: Status = .{ .repr = "#lzip: bad checksum" };
pub const error_bad_footer: Status = .{ .repr = "#lzip: bad footer" };
pub const error_bad_header: Status = .{ .repr = "#lzip: bad header" };
pub const error_truncated_input: Status = .{ .repr = "#lzip: truncated input" };
pub const DECODER_DST_HISTORY_RETAIN_LENGTH_MAX_INCL_WORST_CASE = 0;
pub const DECODER_WORKBUF_LEN_MAX_INCL_WORST_CASE = 4294967568;

pub const Decoder = struct {
    state: struct {
        magic: u32 = 0,
        active_coroutine: u32 = 0,
        ignore_checksum: bool = false,
        dsize_have: u64 = 0,
        ssize_have: u64 = 0,
        p_transform_io: u32 = 0,
        p_do_transform_io: u32 = 0,
    } = .{},
    buffers: struct {
        crc32: crc32.IeeeHasher = .{},
        lzma: lzma.Decoder = .{},
        s_do_transform_io: struct {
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
            const z: Status = self.buffers.crc32.initialize(options);
            if (z.repr != null) {
                return z;
            }
        }
        {
            const z_1: Status = self.buffers.lzma.initialize(options);
            if (z_1.repr != null) {
                return z_1;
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
        if ((key == 2) and self.state.ignore_checksum) {
            return 1;
        }
        return 0;
    }

    pub fn setQuirkU64(self: *Decoder, key: u32, value: u64) Status {
        if (self.state.magic != MAGIC_OK) {
            return if (self.state.magic == MAGIC_DISABLED) Status.error_disabled_by_previous_error else Status.error_initialize_not_called;
        }
        if (key == 2) {
            self.state.ignore_checksum = value > 0;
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

    pub fn dstHistoryRetainLength(self: *const Decoder) OptionalU63 {
        if ((self.state.magic != MAGIC_OK) and (self.state.magic != MAGIC_DISABLED)) {
            return makeOptionalU63(false, 0);
        }
        return self.buffers.lzma.dstHistoryRetainLength();
    }

    pub fn workbufLen(self: *const Decoder) RangeIIU64 {
        if ((self.state.magic != MAGIC_OK) and (self.state.magic != MAGIC_DISABLED)) {
            return RangeIIU64{};
        }
        return self.buffers.lzma.workbufLen();
    }

    pub fn transformIo(self: *Decoder, dst: *IoBuffer, src: *IoBuffer, workbuf: []u8) Status {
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
        var resume_point: u32 = self.state.p_transform_io;
        sw: switch (resume_point) {
            0, 1 => continue :sw 1002,
            1002 => {
                {
                    t_0 = self.doTransformIo(dst, src, workbuf);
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

    fn doTransformIo(self: *Decoder, dst: *IoBuffer, src: *IoBuffer, workbuf: []u8) Status {
        var t_0: u64 = 0;
        var t_1: u8 = 0;
        var t_2: Status = .{};
        var t_3: u32 = 0;
        var t_4: u64 = 0;
        var t_5: u64 = 0;
        var status: Status = Status.ok;
        var c8: u8 = 0;
        var c32: u32 = 0;
        var c64: u64 = 0;
        var dmark: u64 = 0;
        var smark: u64 = 0;
        var v_status: Status = Status.ok;
        var checksum_want: u32 = 0;
        var checksum_have: u32 = 0;
        var size_want: u64 = 0;
        var dst_ptr: [*]u8 = emptyMutPtr(u8);
        var dst_base: [*]u8 = emptyMutPtr(u8);
        var dst_start: [*]u8 = emptyMutPtr(u8);
        var dst_end: [*]u8 = emptyMutPtr(u8);
        dst_base = dst.data.ptr;
        dst_start = dst_base + dst.meta.wi;
        dst_ptr = dst_start;
        dst_end = dst_base + dst.data.len;
        if (dst.meta.closed) {
            dst_end = dst_ptr;
        }
        var src_ptr: [*]const u8 = emptyConstPtr(u8);
        var src_base: [*]const u8 = emptyConstPtr(u8);
        var src_start: [*]const u8 = emptyConstPtr(u8);
        var src_end: [*]const u8 = emptyConstPtr(u8);
        src_base = src.data.ptr;
        src_start = src_base + src.meta.ri;
        src_ptr = src_start;
        src_end = src_base + src.meta.wi;
        var resume_point: u32 = self.state.p_do_transform_io;
        sw: switch (resume_point) {
            0 => continue :sw 1002,
            1 => {
                if (ptrDiffU8(src_end, src_ptr) >= 5) continue :sw 1003 else continue :sw 1005;
            },
            2 => {
                while (true) {
                    if (src_ptr == src_end) {
                        status = Status.suspension_short_read;
                        continue :sw 1006;
                    }
                    const scratch: *u64 = &self.buffers.s_do_transform_io.scratch;
                    var num_bits_0: u32 = @as(u32, @truncate(scratch.* >> 56));
                    scratch.* <<= 8;
                    scratch.* >>= 8;
                    scratch.* |= (@as(u64, src_ptr[0])) << @intCast(num_bits_0);
                    src_ptr += 1;
                    if (num_bits_0 == 32) {
                        t_0 = scratch.*;
                        break;
                    }
                    num_bits_0 +%= 8;
                    scratch.* |= (@as(u64, num_bits_0)) << 56;
                }
                continue :sw 1004;
            },
            3 => {
                if (src_ptr == src_end) {
                    status = Status.suspension_short_read;
                    continue :sw 1006;
                }
                t_1 = src_ptr[0];
                src_ptr += 1;
                c8 = t_1;
                v_status = self.buffers.lzma.setQuirkU64(1290294273, 1 | ((@as(u64, c8)) << 8));
                if (!v_status.isOk()) {
                    if (statusReprEql(v_status.repr, Status.error_bad_argument.repr)) {
                        status = error_bad_header;
                        continue :sw 1007;
                    }
                    status = v_status;
                    if (status.isError()) {
                        continue :sw 1007;
                    } else if (status.isSuspension()) {
                        status = Status.error_cannot_return_a_suspension;
                        continue :sw 1007;
                    }
                    continue :sw 1008;
                }
                self.state.ssize_have = 0;
                self.state.dsize_have = 0;
                _ = self.buffers.lzma.setQuirkU64(1290294272, 1);
                continue :sw 1010;
            },
            4 => continue :sw 1010,
            5 => {
                if (ptrDiffU8(src_end, src_ptr) >= 4) continue :sw 1011 else continue :sw 1013;
            },
            6 => {
                while (true) {
                    if (src_ptr == src_end) {
                        status = Status.suspension_short_read;
                        continue :sw 1006;
                    }
                    const scratch_1: *u64 = &self.buffers.s_do_transform_io.scratch;
                    var num_bits_3: u32 = @as(u32, @truncate(scratch_1.* >> 56));
                    scratch_1.* <<= 8;
                    scratch_1.* >>= 8;
                    scratch_1.* |= (@as(u64, src_ptr[0])) << @intCast(num_bits_3);
                    src_ptr += 1;
                    if (num_bits_3 == 24) {
                        t_3 = @as(u32, @truncate(scratch_1.*));
                        break;
                    }
                    num_bits_3 +%= 8;
                    scratch_1.* |= (@as(u64, num_bits_3)) << 56;
                }
                continue :sw 1012;
            },
            7 => {
                if (ptrDiffU8(src_end, src_ptr) >= 8) continue :sw 1014 else continue :sw 1016;
            },
            8 => {
                while (true) {
                    if (src_ptr == src_end) {
                        status = Status.suspension_short_read;
                        continue :sw 1006;
                    }
                    const scratch_2: *u64 = &self.buffers.s_do_transform_io.scratch;
                    var num_bits_4: u32 = @as(u32, @truncate(scratch_2.* >> 56));
                    scratch_2.* <<= 8;
                    scratch_2.* >>= 8;
                    scratch_2.* |= (@as(u64, src_ptr[0])) << @intCast(num_bits_4);
                    src_ptr += 1;
                    if (num_bits_4 == 56) {
                        t_4 = scratch_2.*;
                        break;
                    }
                    num_bits_4 +%= 8;
                    scratch_2.* |= (@as(u64, num_bits_4)) << 56;
                }
                continue :sw 1015;
            },
            9 => {
                if (ptrDiffU8(src_end, src_ptr) >= 8) continue :sw 1017 else continue :sw 1019;
            },
            10 => {
                while (true) {
                    if (src_ptr == src_end) {
                        status = Status.suspension_short_read;
                        continue :sw 1006;
                    }
                    const scratch_3: *u64 = &self.buffers.s_do_transform_io.scratch;
                    var num_bits_5: u32 = @as(u32, @truncate(scratch_3.* >> 56));
                    scratch_3.* <<= 8;
                    scratch_3.* >>= 8;
                    scratch_3.* |= (@as(u64, src_ptr[0])) << @intCast(num_bits_5);
                    src_ptr += 1;
                    if (num_bits_5 == 56) {
                        t_5 = scratch_3.*;
                        break;
                    }
                    num_bits_5 +%= 8;
                    scratch_3.* |= (@as(u64, num_bits_5)) << 56;
                }
                continue :sw 1018;
            },
            11 => continue :sw 1021,
            1002 => {
                resume_point = 1;
                continue :sw 1;
            },
            1003 => {
                {
                    t_0 = peekU40LE(src_ptr);
                    src_ptr += 5;
                }
                continue :sw 1004;
            },
            1004 => {
                c64 = t_0;
                if (c64 != 5641951820) {
                    status = error_bad_header;
                    continue :sw 1007;
                }
                resume_point = 3;
                continue :sw 3;
            },
            1005 => {
                self.buffers.s_do_transform_io.scratch = 0;
                resume_point = 2;
                continue :sw 2;
            },
            1006 => {
                self.state.p_do_transform_io = if (status.isSuspension()) resume_point else 0;
                continue :sw 1007;
            },
            1007 => {
                dst.meta.wi = byteDistance(dst_ptr, dst.data.ptr);
                src.meta.ri = byteDistance(src_ptr, src.data.ptr);
                return status;
            },
            1008 => {
                self.state.p_do_transform_io = 0;
                continue :sw 1007;
            },
            1009 => {
                resume_point = 5;
                continue :sw 5;
            },
            1010 => {
                dmark = byteDistance(dst_ptr, dst_base);
                smark = byteDistance(src_ptr, src_base);
                {
                    dst.meta.wi = byteDistance(dst_ptr, dst.data.ptr);
                    src.meta.ri = byteDistance(src_ptr, src.data.ptr);
                    t_2 = self.buffers.lzma.transformIo(dst, src, workbuf);
                    v_status = t_2;
                    dst_ptr = dst.data.ptr + dst.meta.wi;
                    src_ptr = src.data.ptr + src.meta.ri;
                }
                self.state.ssize_have +%= privIoCountSince(smark, byteDistance(src_ptr, src_base));
                self.state.dsize_have +%= privIoCountSince(dmark, byteDistance(dst_ptr, dst_base));
                if (!self.state.ignore_checksum) {
                    self.buffers.crc32.update(privIoSince(dmark, byteDistance(dst_ptr, dst_base), dst_base));
                }
                if (v_status.isOk()) {
                    continue :sw 1009;
                }
                status = v_status;
                if (status.isOk()) {
                    continue :sw 1008;
                } else if (!status.isSuspension()) {
                    continue :sw 1007;
                }
                resume_point = 4;
                continue :sw 1006;
            },
            1011 => {
                {
                    t_3 = peekU32LE(src_ptr);
                    src_ptr += 4;
                }
                continue :sw 1012;
            },
            1012 => {
                checksum_want = t_3;
                if (!self.state.ignore_checksum) {
                    checksum_have = self.buffers.crc32.checksumU32();
                    if (checksum_have != checksum_want) {
                        status = error_bad_checksum;
                        continue :sw 1007;
                    }
                }
                resume_point = 7;
                continue :sw 7;
            },
            1013 => {
                self.buffers.s_do_transform_io.scratch = 0;
                resume_point = 6;
                continue :sw 6;
            },
            1014 => {
                {
                    t_4 = peekU64LE(src_ptr);
                    src_ptr += 8;
                }
                continue :sw 1015;
            },
            1015 => {
                size_want = t_4;
                if (self.state.dsize_have != size_want) {
                    status = error_bad_footer;
                    continue :sw 1007;
                }
                resume_point = 9;
                continue :sw 9;
            },
            1016 => {
                self.buffers.s_do_transform_io.scratch = 0;
                resume_point = 8;
                continue :sw 8;
            },
            1017 => {
                {
                    t_5 = peekU64LE(src_ptr);
                    src_ptr += 8;
                }
                continue :sw 1018;
            },
            1018 => {
                size_want = t_5;
                if ((size_want < 26) or (2251799813685248 < size_want)) {
                    status = error_bad_footer;
                    continue :sw 1007;
                } else if (self.state.ssize_have != (size_want -% 26)) {
                    status = error_bad_footer;
                    continue :sw 1007;
                }
                continue :sw 1021;
            },
            1019 => {
                self.buffers.s_do_transform_io.scratch = 0;
                resume_point = 10;
                continue :sw 10;
            },
            1020 => {
                c32 = peekU32LE(src_ptr);
                if (c32 != 1346984524) {
                    continue :sw 1008;
                }
                _ = self.buffers.crc32.initialize(2);
                _ = self.buffers.lzma.initialize(2);
                continue :sw 1002;
            },
            1021 => {
                if ((byteDistance(src_end, src_ptr)) < 4) continue :sw 1022 else continue :sw 1020;
            },
            1022 => {
                if (src.meta.closed) {
                    continue :sw 1008;
                }
                status = Status.suspension_short_read;
                resume_point = 11;
                continue :sw 1006;
            },
            else => unreachable,
        }
    }
};
