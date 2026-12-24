// Copyright 2017 The Wuffs Authors. SPDX-License-Identifier: Apache-2.0 OR MIT

const std = @import("std");
const crc32 = @import("crc32.zig");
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
const peekU16LE = base.peekU16LE;
const peekU32LE = base.peekU32LE;
const privIoCountSince = base.privIoCountSince;
const privIoSince = base.privIoSince;
const ptrDiffU8 = base.ptrDiffU8;
const statusReprEql = base.statusReprEql;

pub const error_bad_checksum: Status = .{ .repr = "#gzip: bad checksum" };
pub const error_bad_compression_method: Status = .{ .repr = "#gzip: bad compression method" };
pub const error_bad_encoding_flags: Status = .{ .repr = "#gzip: bad encoding flags" };
pub const error_bad_header: Status = .{ .repr = "#gzip: bad header" };
pub const error_truncated_input: Status = .{ .repr = "#gzip: truncated input" };
pub const DECODER_DST_HISTORY_RETAIN_LENGTH_MAX_INCL_WORST_CASE = 0;
pub const DECODER_WORKBUF_LEN_MAX_INCL_WORST_CASE = 1;

pub const Decoder = struct {
    state: struct {
        magic: u32 = 0,
        active_coroutine: u32 = 0,
        ignore_checksum: bool = false,
        p_transform_io: u32 = 0,
        p_do_transform_io: u32 = 0,
    } = .{},
    buffers: struct {
        checksum: crc32.IeeeHasher = .{},
        flate: deflate.Decoder = .{},
        s_do_transform_io: struct {
            flags: u8 = 0,
            checksum_have: u32 = 0,
            decoded_length_have: u32 = 0,
            checksum_want: u32 = 0,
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
            const z_1: Status = self.buffers.flate.initialize(options);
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
        return makeOptionalU63(true, 0);
    }

    pub fn workbufLen(self: *const Decoder) RangeIIU64 {
        if ((self.state.magic != MAGIC_OK) and (self.state.magic != MAGIC_DISABLED)) {
            return RangeIIU64{};
        }
        return makeRangeIiU64(1, 1);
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
        var t_0: u8 = 0;
        var t_1: u8 = 0;
        var t_2: u8 = 0;
        var t_3: u8 = 0;
        var t_4: u16 = 0;
        var t_5: u8 = 0;
        var t_6: u8 = 0;
        var t_7: Status = .{};
        var t_8: u32 = 0;
        var t_9: u32 = 0;
        var status: Status = Status.ok;
        var c8: u8 = 0;
        var flags: u8 = 0;
        var xlen: u16 = 0;
        var mark: u64 = 0;
        var checksum_have: u32 = 0;
        var decoded_length_have: u32 = 0;
        var v_status: Status = Status.ok;
        var checksum_want: u32 = 0;
        var decoded_length_want: u32 = 0;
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
        if (resume_point != 0) {
            flags = self.buffers.s_do_transform_io.flags;
            checksum_have = self.buffers.s_do_transform_io.checksum_have;
            decoded_length_have = self.buffers.s_do_transform_io.decoded_length_have;
            checksum_want = self.buffers.s_do_transform_io.checksum_want;
        }
        sw: switch (resume_point) {
            0 => {
                resume_point = 1;
                continue :sw 1;
            },
            1 => {
                if (src_ptr == src_end) {
                    status = Status.suspension_short_read;
                    continue :sw 1001;
                }
                t_0 = src_ptr[0];
                src_ptr += 1;
                c8 = t_0;
                if (@as(u32, c8) != 31) {
                    status = error_bad_header;
                    continue :sw 1002;
                }
                resume_point = 2;
                continue :sw 2;
            },
            2 => {
                if (src_ptr == src_end) {
                    status = Status.suspension_short_read;
                    continue :sw 1001;
                }
                t_1 = src_ptr[0];
                src_ptr += 1;
                c8 = t_1;
                if (@as(u32, c8) != 139) {
                    status = error_bad_header;
                    continue :sw 1002;
                }
                resume_point = 3;
                continue :sw 3;
            },
            3 => {
                if (src_ptr == src_end) {
                    status = Status.suspension_short_read;
                    continue :sw 1001;
                }
                t_2 = src_ptr[0];
                src_ptr += 1;
                c8 = t_2;
                if (@as(u32, c8) != 8) {
                    status = error_bad_compression_method;
                    continue :sw 1002;
                }
                resume_point = 4;
                continue :sw 4;
            },
            4 => {
                if (src_ptr == src_end) {
                    status = Status.suspension_short_read;
                    continue :sw 1001;
                }
                t_3 = src_ptr[0];
                src_ptr += 1;
                flags = t_3;
                self.buffers.s_do_transform_io.scratch = 6;
                resume_point = 5;
                continue :sw 5;
            },
            5 => {
                if (self.buffers.s_do_transform_io.scratch > (byteDistance(src_end, src_ptr))) {
                    self.buffers.s_do_transform_io.scratch -%= byteDistance(src_end, src_ptr);
                    src_ptr = src_end;
                    status = Status.suspension_short_read;
                    continue :sw 1001;
                }
                src_ptr += @as(usize, @intCast(self.buffers.s_do_transform_io.scratch));
                if (@as(u32, @as(u8, @truncate(@as(u32, flags) & 4))) != 0) continue :sw 1003 else continue :sw 1004;
            },
            6 => {
                if (ptrDiffU8(src_end, src_ptr) >= 2) continue :sw 1005 else continue :sw 1007;
            },
            7 => {
                while (true) {
                    if (src_ptr == src_end) {
                        status = Status.suspension_short_read;
                        continue :sw 1001;
                    }
                    const scratch: *u64 = &self.buffers.s_do_transform_io.scratch;
                    var num_bits_4: u32 = @as(u32, @truncate(scratch.* >> 56));
                    scratch.* <<= 8;
                    scratch.* >>= 8;
                    scratch.* |= (@as(u64, src_ptr[0])) << @intCast(num_bits_4);
                    src_ptr += 1;
                    if (num_bits_4 == 8) {
                        t_4 = @as(u16, @truncate(scratch.*));
                        break;
                    }
                    num_bits_4 +%= 8;
                    scratch.* |= (@as(u64, num_bits_4)) << 56;
                }
                continue :sw 1006;
            },
            8 => {
                if (self.buffers.s_do_transform_io.scratch > (byteDistance(src_end, src_ptr))) {
                    self.buffers.s_do_transform_io.scratch -%= byteDistance(src_end, src_ptr);
                    src_ptr = src_end;
                    status = Status.suspension_short_read;
                    continue :sw 1001;
                }
                src_ptr += @as(usize, @intCast(self.buffers.s_do_transform_io.scratch));
                continue :sw 1004;
            },
            9 => {
                if (src_ptr == src_end) {
                    status = Status.suspension_short_read;
                    continue :sw 1001;
                }
                t_5 = src_ptr[0];
                src_ptr += 1;
                c8 = t_5;
                if (@as(u32, c8) == 0) {
                    continue :sw 1009;
                }
                continue :sw 1011;
            },
            10 => {
                if (src_ptr == src_end) {
                    status = Status.suspension_short_read;
                    continue :sw 1001;
                }
                t_6 = src_ptr[0];
                src_ptr += 1;
                c8 = t_6;
                if (@as(u32, c8) == 0) {
                    continue :sw 1013;
                }
                continue :sw 1015;
            },
            11 => {
                if (self.buffers.s_do_transform_io.scratch > (byteDistance(src_end, src_ptr))) {
                    self.buffers.s_do_transform_io.scratch -%= byteDistance(src_end, src_ptr);
                    src_ptr = src_end;
                    status = Status.suspension_short_read;
                    continue :sw 1001;
                }
                src_ptr += @as(usize, @intCast(self.buffers.s_do_transform_io.scratch));
                continue :sw 1017;
            },
            12 => continue :sw 1019,
            13 => {
                if (ptrDiffU8(src_end, src_ptr) >= 4) continue :sw 1021 else continue :sw 1023;
            },
            14 => {
                while (true) {
                    if (src_ptr == src_end) {
                        status = Status.suspension_short_read;
                        continue :sw 1001;
                    }
                    const scratch_1: *u64 = &self.buffers.s_do_transform_io.scratch;
                    var num_bits_8: u32 = @as(u32, @truncate(scratch_1.* >> 56));
                    scratch_1.* <<= 8;
                    scratch_1.* >>= 8;
                    scratch_1.* |= (@as(u64, src_ptr[0])) << @intCast(num_bits_8);
                    src_ptr += 1;
                    if (num_bits_8 == 24) {
                        t_8 = @as(u32, @truncate(scratch_1.*));
                        break;
                    }
                    num_bits_8 +%= 8;
                    scratch_1.* |= (@as(u64, num_bits_8)) << 56;
                }
                continue :sw 1022;
            },
            15 => {
                if (ptrDiffU8(src_end, src_ptr) >= 4) continue :sw 1024 else continue :sw 1026;
            },
            16 => {
                while (true) {
                    if (src_ptr == src_end) {
                        status = Status.suspension_short_read;
                        continue :sw 1001;
                    }
                    const scratch_2: *u64 = &self.buffers.s_do_transform_io.scratch;
                    var num_bits_9: u32 = @as(u32, @truncate(scratch_2.* >> 56));
                    scratch_2.* <<= 8;
                    scratch_2.* >>= 8;
                    scratch_2.* |= (@as(u64, src_ptr[0])) << @intCast(num_bits_9);
                    src_ptr += 1;
                    if (num_bits_9 == 24) {
                        t_9 = @as(u32, @truncate(scratch_2.*));
                        break;
                    }
                    num_bits_9 +%= 8;
                    scratch_2.* |= (@as(u64, num_bits_9)) << 56;
                }
                continue :sw 1025;
            },
            1001 => {
                self.state.p_do_transform_io = if (status.isSuspension()) resume_point else 0;
                self.buffers.s_do_transform_io.flags = flags;
                self.buffers.s_do_transform_io.checksum_have = checksum_have;
                self.buffers.s_do_transform_io.decoded_length_have = decoded_length_have;
                self.buffers.s_do_transform_io.checksum_want = checksum_want;
                continue :sw 1002;
            },
            1002 => {
                dst.meta.wi = byteDistance(dst_ptr, dst.data.ptr);
                src.meta.ri = byteDistance(src_ptr, src.data.ptr);
                return status;
            },
            1003 => {
                resume_point = 6;
                continue :sw 6;
            },
            1004 => {
                if (@as(u32, @as(u8, @truncate(@as(u32, flags) & 8))) != 0) continue :sw 1011 else continue :sw 1009;
            },
            1005 => {
                {
                    t_4 = peekU16LE(src_ptr);
                    src_ptr += 2;
                }
                continue :sw 1006;
            },
            1006 => {
                xlen = t_4;
                self.buffers.s_do_transform_io.scratch = @as(u64, @as(u32, xlen));
                resume_point = 8;
                continue :sw 8;
            },
            1007 => {
                self.buffers.s_do_transform_io.scratch = 0;
                resume_point = 7;
                continue :sw 7;
            },
            1009 => {
                if (@as(u32, @as(u8, @truncate(@as(u32, flags) & 16))) != 0) continue :sw 1015 else continue :sw 1013;
            },
            1011 => {
                resume_point = 9;
                continue :sw 9;
            },
            1013 => {
                if (@as(u32, @as(u8, @truncate(@as(u32, flags) & 2))) != 0) continue :sw 1016 else continue :sw 1017;
            },
            1015 => {
                resume_point = 10;
                continue :sw 10;
            },
            1016 => {
                self.buffers.s_do_transform_io.scratch = 2;
                resume_point = 11;
                continue :sw 11;
            },
            1017 => {
                if (@as(u32, @as(u8, @truncate(@as(u32, flags) & 224))) != 0) {
                    status = error_bad_encoding_flags;
                    continue :sw 1002;
                }
                continue :sw 1019;
            },
            1018 => {
                resume_point = 13;
                continue :sw 13;
            },
            1019 => {
                mark = byteDistance(dst_ptr, dst_base);
                {
                    dst.meta.wi = byteDistance(dst_ptr, dst.data.ptr);
                    src.meta.ri = byteDistance(src_ptr, src.data.ptr);
                    t_7 = self.buffers.flate.transformIo(dst, src, workbuf);
                    v_status = t_7;
                    dst_ptr = dst.data.ptr + dst.meta.wi;
                    src_ptr = src.data.ptr + src.meta.ri;
                }
                if (!self.state.ignore_checksum) {
                    checksum_have = self.buffers.checksum.updateU32(privIoSince(mark, byteDistance(dst_ptr, dst_base), dst_base));
                    decoded_length_have +%= @as(u32, @truncate(privIoCountSince(mark, byteDistance(dst_ptr, dst_base))));
                }
                if (v_status.isOk()) {
                    continue :sw 1018;
                }
                status = v_status;
                if (status.isOk()) {
                    continue :sw 1020;
                } else if (!status.isSuspension()) {
                    continue :sw 1002;
                }
                resume_point = 12;
                continue :sw 1001;
            },
            1020 => {
                self.state.p_do_transform_io = 0;
                continue :sw 1002;
            },
            1021 => {
                {
                    t_8 = peekU32LE(src_ptr);
                    src_ptr += 4;
                }
                continue :sw 1022;
            },
            1022 => {
                checksum_want = t_8;
                resume_point = 15;
                continue :sw 15;
            },
            1023 => {
                self.buffers.s_do_transform_io.scratch = 0;
                resume_point = 14;
                continue :sw 14;
            },
            1024 => {
                {
                    t_9 = peekU32LE(src_ptr);
                    src_ptr += 4;
                }
                continue :sw 1025;
            },
            1025 => {
                decoded_length_want = t_9;
                if (!self.state.ignore_checksum and ((checksum_have != checksum_want) or (decoded_length_have != decoded_length_want))) {
                    status = error_bad_checksum;
                    continue :sw 1002;
                }
                continue :sw 1020;
            },
            1026 => {
                self.buffers.s_do_transform_io.scratch = 0;
                resume_point = 16;
                continue :sw 16;
            },
            else => unreachable,
        }
    }
};
