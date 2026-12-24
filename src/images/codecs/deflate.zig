// Copyright 2017 The Wuffs Authors. SPDX-License-Identifier: Apache-2.0 OR MIT

const std = @import("std");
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
const low_bits_mask__u32 = base.low_bits_mask__u32;
const low_bits_mask__u64 = base.low_bits_mask__u64;
const makeOptionalU63 = base.makeOptionalU63;
const makeRangeIiU64 = base.makeRangeIiU64;
const peekU32LE = base.peekU32LE;
const peekU64LE = base.peekU64LE;
const peekU8 = base.peekU8;
const pokeU8 = base.pokeU8;
const privIoCountSince = base.privIoCountSince;
const privIoSince = base.privIoSince;
const privIoWriterLimitedCopyU32FromHistory = base.privIoWriterLimitedCopyU32FromHistory;
const privIoWriterLimitedCopyU32FromHistory8ByteChunksDistance1Fast = base.privIoWriterLimitedCopyU32FromHistory8ByteChunksDistance1Fast;
const privIoWriterLimitedCopyU32FromHistory8ByteChunksFast = base.privIoWriterLimitedCopyU32FromHistory8ByteChunksFast;
const privIoWriterLimitedCopyU32FromHistoryFast = base.privIoWriterLimitedCopyU32FromHistoryFast;
const privIoWriterLimitedCopyU32FromReader = base.privIoWriterLimitedCopyU32FromReader;
const privIoWriterLimitedCopyU32FromSlice = base.privIoWriterLimitedCopyU32FromSlice;
const privSliceU8CopyFromSlice = base.privSliceU8CopyFromSlice;
const ptrDiffU8 = base.ptrDiffU8;
const sliceSuffix = base.sliceSuffix;
const statusReprEql = base.statusReprEql;
const subsliceI = base.subsliceI;

pub const error_bad_huffman_code_over_subscribed: Status = .{ .repr = "#deflate: bad Huffman code (over-subscribed)" };
pub const error_bad_huffman_code_under_subscribed: Status = .{ .repr = "#deflate: bad Huffman code (under-subscribed)" };
pub const error_bad_huffman_code_length_count: Status = .{ .repr = "#deflate: bad Huffman code length count" };
pub const error_bad_huffman_code_length_repetition: Status = .{ .repr = "#deflate: bad Huffman code length repetition" };
pub const error_bad_huffman_code: Status = .{ .repr = "#deflate: bad Huffman code" };
pub const error_bad_huffman_minimum_code_length: Status = .{ .repr = "#deflate: bad Huffman minimum code length" };
pub const error_bad_block: Status = .{ .repr = "#deflate: bad block" };
pub const error_bad_distance: Status = .{ .repr = "#deflate: bad distance" };
pub const error_bad_distance_code_count: Status = .{ .repr = "#deflate: bad distance code count" };
pub const error_bad_literal_length_code_count: Status = .{ .repr = "#deflate: bad literal/length code count" };
pub const error_inconsistent_stored_block_length: Status = .{ .repr = "#deflate: inconsistent stored block length" };
pub const error_missing_end_of_block_code: Status = .{ .repr = "#deflate: missing end-of-block code" };
pub const error_no_huffman_codes: Status = .{ .repr = "#deflate: no Huffman codes" };
pub const error_truncated_input: Status = .{ .repr = "#deflate: truncated input" };
pub const error_internal_error_inconsistent_huffman_decoder_state: Status = .{ .repr = "#deflate: internal error: inconsistent Huffman decoder state" };
pub const error_internal_error_inconsistent_i_o: Status = .{ .repr = "#deflate: internal error: inconsistent I/O" };
pub const error_internal_error_inconsistent_distance: Status = .{ .repr = "#deflate: internal error: inconsistent distance" };
pub const error_internal_error_inconsistent_n_bits: Status = .{ .repr = "#deflate: internal error: inconsistent n_bits" };
pub const DECODER_DST_HISTORY_RETAIN_LENGTH_MAX_INCL_WORST_CASE = 0;
pub const DECODER_WORKBUF_LEN_MAX_INCL_WORST_CASE = 1;
const CODE_ORDER: [19]u8 = .{
    16, 17, 18, 0, 8, 7, 9, 6, 10, 5, 11, 4, 12, 3, 13, 2,
    14, 1,  15,
};
const REVERSE8: [256]u8 = .{
    0,  128, 64, 192, 32, 160, 96,  224, 16, 144, 80, 208, 48, 176, 112, 240,
    8,  136, 72, 200, 40, 168, 104, 232, 24, 152, 88, 216, 56, 184, 120, 248,
    4,  132, 68, 196, 36, 164, 100, 228, 20, 148, 84, 212, 52, 180, 116, 244,
    12, 140, 76, 204, 44, 172, 108, 236, 28, 156, 92, 220, 60, 188, 124, 252,
    2,  130, 66, 194, 34, 162, 98,  226, 18, 146, 82, 210, 50, 178, 114, 242,
    10, 138, 74, 202, 42, 170, 106, 234, 26, 154, 90, 218, 58, 186, 122, 250,
    6,  134, 70, 198, 38, 166, 102, 230, 22, 150, 86, 214, 54, 182, 118, 246,
    14, 142, 78, 206, 46, 174, 110, 238, 30, 158, 94, 222, 62, 190, 126, 254,
    1,  129, 65, 193, 33, 161, 97,  225, 17, 145, 81, 209, 49, 177, 113, 241,
    9,  137, 73, 201, 41, 169, 105, 233, 25, 153, 89, 217, 57, 185, 121, 249,
    5,  133, 69, 197, 37, 165, 101, 229, 21, 149, 85, 213, 53, 181, 117, 245,
    13, 141, 77, 205, 45, 173, 109, 237, 29, 157, 93, 221, 61, 189, 125, 253,
    3,  131, 67, 195, 35, 163, 99,  227, 19, 147, 83, 211, 51, 179, 115, 243,
    11, 139, 75, 203, 43, 171, 107, 235, 27, 155, 91, 219, 59, 187, 123, 251,
    7,  135, 71, 199, 39, 167, 103, 231, 23, 151, 87, 215, 55, 183, 119, 247,
    15, 143, 79, 207, 47, 175, 111, 239, 31, 159, 95, 223, 63, 191, 127, 255,
};
const LCODE_MAGIC_NUMBERS: [32]u32 = .{
    1073741824, 1073742080, 1073742336, 1073742592, 1073742848, 1073743104, 1073743360, 1073743616, 1073743888, 1073744400, 1073744912, 1073745424, 1073745952, 1073746976, 1073748000, 1073749024,
    1073750064, 1073752112, 1073754160, 1073756208, 1073758272, 1073762368, 1073766464, 1073770560, 1073774672, 1073782864, 1073791056, 1073799248, 1073807104, 134217728,  134217728,  134217728,
};
const DCODE_MAGIC_NUMBERS: [32]u32 = .{
    1073741824, 1073742080, 1073742336, 1073742592, 1073742864, 1073743376, 1073743904, 1073744928, 1073745968, 1073748016, 1073750080, 1073754176, 1073758288, 1073766480, 1073774688, 1073791072,
    1073807472, 1073840240, 1073873024, 1073938560, 1074004112, 1074135184, 1074266272, 1074528416, 1074790576, 1075314864, 1075839168, 1076887744, 1077936336, 1080033488, 134217728,  134217728,
};

pub const Decoder = struct {
    state: struct {
        magic: u32 = 0,
        active_coroutine: u32 = 0,
        bits: u32 = 0,
        n_bits: u32 = 0,
        transformed_history_count: u64 = 0,
        history_index: u32 = 0,
        n_huffs_bits: [2]u32 = @splat(0),
        end_of_block: bool = false,
        p_transform_io: u32 = 0,
        p_do_transform_io: u32 = 0,
        p_decode_blocks: u32 = 0,
        p_decode_uncompressed: u32 = 0,
        p_init_dynamic_huffman: u32 = 0,
        p_decode_huffman_slow: u32 = 0,
    } = .{},
    buffers: struct {
        huffs: [2][1024]u32 = @splat(@splat(0)),
        history: [33025]u8 = @splat(0),
        code_lengths: [320]u8 = @splat(0),
        s_decode_blocks: struct {
            final: u32 = 0,
        } = .{},
        s_decode_uncompressed: struct {
            v_length: u32 = 0,
            scratch: u64 = 0,
        } = .{},
        s_init_dynamic_huffman: struct {
            v_bits: u32 = 0,
            n_bits: u32 = 0,
            n_lit: u32 = 0,
            n_dist: u32 = 0,
            n_clen: u32 = 0,
            i: u32 = 0,
            mask: u32 = 0,
            n_extra_bits: u32 = 0,
            rep_symbol: u8 = 0,
            rep_count: u32 = 0,
        } = .{},
        s_decode_huffman_slow: struct {
            v_bits: u32 = 0,
            n_bits: u32 = 0,
            table_entry_n_bits: u32 = 0,
            lmask: u32 = 0,
            dmask: u32 = 0,
            redir_top: u32 = 0,
            redir_mask: u32 = 0,
            v_length: u32 = 0,
            dist_minus_1: u32 = 0,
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
        self.state.magic = MAGIC_OK;
        return Status.ok;
    }

    pub fn addHistory(self: *Decoder, hist: []const u8) void {
        if (self.state.magic != MAGIC_OK) {
            return;
        }
        var v_s: []const u8 = &.{};
        var n_copied: u64 = 0;
        var already_full: u32 = 0;
        v_s = hist;
        if (v_s.len >= 32768) {
            v_s = sliceSuffix(v_s, 32768);
            _ = privSliceU8CopyFromSlice(self.buffers.history[0..32768], v_s);
            self.state.history_index = 32768;
        } else {
            n_copied = privSliceU8CopyFromSlice(self.buffers.history[@as(usize, @intCast(self.state.history_index & 32767))..32768], v_s);
            if (n_copied < v_s.len) {
                v_s = subsliceI(v_s, n_copied);
                n_copied = privSliceU8CopyFromSlice(self.buffers.history[0..32768], v_s);
                self.state.history_index = (@as(u32, @truncate(n_copied & 32767))) +% 32768;
            } else {
                already_full = 0;
                if (self.state.history_index >= 32768) {
                    already_full = 32768;
                }
                self.state.history_index = ((self.state.history_index & 32767) +% (@as(u32, @truncate(n_copied & 32767)))) +% already_full;
            }
        }
        _ = privSliceU8CopyFromSlice(self.buffers.history[32768..33025], self.buffers.history[0..33025]);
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
        _ = workbuf;
        var t_0: Status = .{};
        var status: Status = Status.ok;
        var mark: u64 = 0;
        var v_status: Status = Status.ok;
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
        var resume_point: u32 = self.state.p_do_transform_io;
        sw: switch (resume_point) {
            0, 1 => continue :sw 1002,
            1002 => {
                mark = byteDistance(dst_ptr, dst_base);
                {
                    if (dst != null) {
                        dst.?.meta.wi = byteDistance(dst_ptr, dst.?.data.ptr);
                    }
                    t_0 = self.decodeBlocks(dst, src);
                    v_status = t_0;
                    if (dst != null) {
                        dst_ptr = dst.?.data.ptr + dst.?.meta.wi;
                    }
                }
                if (!v_status.isSuspension()) {
                    status = v_status;
                    if (status.isError()) {
                        continue :sw 1003;
                    } else if (status.isSuspension()) {
                        status = Status.error_cannot_return_a_suspension;
                        continue :sw 1003;
                    }
                    continue :sw 1004;
                }
                self.state.transformed_history_count +|= privIoCountSince(mark, byteDistance(dst_ptr, dst_base));
                self.addHistory(privIoSince(mark, byteDistance(dst_ptr, dst_base), dst_base));
                status = v_status;
                if (status.isOk()) {
                    continue :sw 1004;
                } else if (!status.isSuspension()) {
                    continue :sw 1003;
                }
                resume_point = 1;
                self.state.p_do_transform_io = if (status.isSuspension()) resume_point else 0;
                continue :sw 1003;
            },
            1003 => {
                if (dst != null) {
                    dst.?.meta.wi = byteDistance(dst_ptr, dst.?.data.ptr);
                }
                return status;
            },
            1004 => {
                self.state.p_do_transform_io = 0;
                continue :sw 1003;
            },
            else => unreachable,
        }
    }

    fn decodeBlocks(self: *Decoder, dst: ?*IoBuffer, src: ?*IoBuffer) Status {
        var t_0: u32 = 0;
        var status: Status = Status.ok;
        var final: u32 = 0;
        var b0: u32 = 0;
        var v_type: u32 = 0;
        var v_status: Status = Status.ok;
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
        var resume_point: u32 = self.state.p_decode_blocks;
        if (resume_point != 0) {
            final = self.buffers.s_decode_blocks.final;
        }
        sw: switch (resume_point) {
            0 => continue :sw 1003,
            1 => {
                if (src_ptr == src_end) {
                    status = Status.suspension_short_read;
                    continue :sw 1008;
                }
                t_0 = @as(u32, src_ptr[0]);
                src_ptr += 1;
                b0 = t_0;
                self.state.bits |= b0 << @intCast(self.state.n_bits & 3);
                self.state.n_bits = (self.state.n_bits & 3) +% 8;
                continue :sw 1006;
            },
            2 => {
                status = self.decodeUncompressed(dst, src);
                if (src != null) {
                    src_ptr = src.?.data.ptr + src.?.meta.ri;
                }
                if (!status.isOk()) {
                    continue :sw 1008;
                }
                continue :sw 1003;
            },
            3 => {
                status = self.initDynamicHuffman(src);
                if (src != null) {
                    src_ptr = src.?.data.ptr + src.?.meta.ri;
                }
                if (!status.isOk()) {
                    continue :sw 1008;
                }
                continue :sw 1010;
            },
            4 => {
                status = self.decodeHuffmanSlow(dst, src);
                if (src != null) {
                    src_ptr = src.?.data.ptr + src.?.meta.ri;
                }
                if (!status.isOk()) {
                    continue :sw 1008;
                }
                if (self.state.end_of_block) {
                    continue :sw 1003;
                }
                continue :sw 1021;
            },
            1003 => {
                if (final == 0) continue :sw 1006 else continue :sw 1016;
            },
            1005 => {
                final = self.state.bits & 1;
                v_type = (self.state.bits >> 1) & 3;
                self.state.bits >>= 3;
                self.state.n_bits -%= 3;
                if (v_type == 0) continue :sw 1009 else continue :sw 1011;
            },
            1006 => {
                if (self.state.n_bits < 3) continue :sw 1007 else continue :sw 1005;
            },
            1007 => {
                resume_point = 1;
                continue :sw 1;
            },
            1008 => {
                self.state.p_decode_blocks = if (status.isSuspension()) resume_point else 0;
                self.buffers.s_decode_blocks.final = final;
                continue :sw 1015;
            },
            1009 => {
                if (src != null) {
                    src.?.meta.ri = byteDistance(src_ptr, src.?.data.ptr);
                }
                resume_point = 2;
                continue :sw 2;
            },
            1010 => {
                self.state.end_of_block = false;
                continue :sw 1021;
            },
            1011 => {
                if (v_type == 1) continue :sw 1012 else continue :sw 1014;
            },
            1012 => {
                {
                    v_status = self.initFixedHuffman();
                    if (!v_status.isOk()) {
                        status = v_status;
                        if (status.isError()) {
                            continue :sw 1015;
                        } else if (status.isSuspension()) {
                            status = Status.error_cannot_return_a_suspension;
                            continue :sw 1015;
                        }
                        continue :sw 1016;
                    }
                }
                continue :sw 1010;
            },
            1014 => {
                if (v_type == 2) continue :sw 1017 else continue :sw 1019;
            },
            1015 => {
                if (src != null) {
                    src.?.meta.ri = byteDistance(src_ptr, src.?.data.ptr);
                }
                return status;
            },
            1016 => {
                self.state.p_decode_blocks = 0;
                continue :sw 1015;
            },
            1017 => {
                if (src != null) {
                    src.?.meta.ri = byteDistance(src_ptr, src.?.data.ptr);
                }
                resume_point = 3;
                continue :sw 3;
            },
            1019 => {
                {
                    status = error_bad_block;
                    continue :sw 1015;
                }
                continue :sw 1010;
            },
            1021 => {
                if (@sizeOf(*anyopaque) == 4) {
                    if (src != null) {
                        src.?.meta.ri = byteDistance(src_ptr, src.?.data.ptr);
                    }
                    v_status = self.decodeHuffmanFast32(dst, src);
                    if (src != null) {
                        src_ptr = src.?.data.ptr + src.?.meta.ri;
                    }
                } else {
                    if (src != null) {
                        src.?.meta.ri = byteDistance(src_ptr, src.?.data.ptr);
                    }
                    v_status = self.decodeHuffmanFast64(dst, src);
                    if (src != null) {
                        src_ptr = src.?.data.ptr + src.?.meta.ri;
                    }
                }
                if (v_status.isError()) {
                    status = v_status;
                    continue :sw 1015;
                }
                if (self.state.end_of_block) {
                    continue :sw 1003;
                }
                if (src != null) {
                    src.?.meta.ri = byteDistance(src_ptr, src.?.data.ptr);
                }
                resume_point = 4;
                continue :sw 4;
            },
            else => unreachable,
        }
    }

    fn decodeUncompressed(self: *Decoder, dst: ?*IoBuffer, src: ?*IoBuffer) Status {
        var t_0: u32 = 0;
        var status: Status = Status.ok;
        var v_length: u32 = 0;
        var n_copied: u32 = 0;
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
        var resume_point: u32 = self.state.p_decode_uncompressed;
        if (resume_point != 0) {
            v_length = self.buffers.s_decode_uncompressed.v_length;
        }
        sw: switch (resume_point) {
            0 => {
                if ((self.state.n_bits >= 8) or ((self.state.bits >> @intCast(self.state.n_bits & 7)) != 0)) {
                    status = error_internal_error_inconsistent_n_bits;
                    continue :sw 1001;
                }
                self.state.n_bits = 0;
                self.state.bits = 0;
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
                    const scratch: *u64 = &self.buffers.s_decode_uncompressed.scratch;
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
            3, 4 => continue :sw 1007,
            1001 => {
                if (dst != null) {
                    dst.?.meta.wi = byteDistance(dst_ptr, dst.?.data.ptr);
                }
                if (src != null) {
                    src.?.meta.ri = byteDistance(src_ptr, src.?.data.ptr);
                }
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
                v_length = t_0;
                if (((v_length & 65535) +% (v_length >> @intCast(32 -% 16))) != 65535) {
                    status = error_inconsistent_stored_block_length;
                    continue :sw 1001;
                }
                v_length = v_length & 65535;
                continue :sw 1007;
            },
            1004 => {
                self.buffers.s_decode_uncompressed.scratch = 0;
                resume_point = 2;
                continue :sw 2;
            },
            1005 => {
                self.state.p_decode_uncompressed = if (status.isSuspension()) resume_point else 0;
                self.buffers.s_decode_uncompressed.v_length = v_length;
                continue :sw 1001;
            },
            1007 => {
                n_copied = privIoWriterLimitedCopyU32FromReader(&dst_ptr, dst_end, v_length, &src_ptr, src_end);
                if (v_length <= n_copied) {
                    status = Status.ok;
                    continue :sw 1008;
                }
                v_length -%= n_copied;
                if (dst_end == dst_ptr) continue :sw 1009 else continue :sw 1011;
            },
            1008 => {
                self.state.p_decode_uncompressed = 0;
                continue :sw 1001;
            },
            1009 => {
                status = Status.suspension_short_write;
                resume_point = 3;
                continue :sw 1005;
            },
            1011 => {
                status = Status.suspension_short_read;
                resume_point = 4;
                continue :sw 1005;
            },
            else => unreachable,
        }
    }

    fn initFixedHuffman(self: *Decoder) Status {
        var i: u32 = 0;
        var v_status: Status = Status.ok;
        while (i < 144) {
            self.buffers.code_lengths[@intCast(i)] = 8;
            i +%= 1;
        }
        while (i < 256) {
            self.buffers.code_lengths[@intCast(i)] = 9;
            i +%= 1;
        }
        while (i < 280) {
            self.buffers.code_lengths[@intCast(i)] = 7;
            i +%= 1;
        }
        while (i < 288) {
            self.buffers.code_lengths[@intCast(i)] = 8;
            i +%= 1;
        }
        while (i < 320) {
            self.buffers.code_lengths[@intCast(i)] = 5;
            i +%= 1;
        }
        v_status = self.initHuff(0, 0, 288, 257);
        if (v_status.isError()) {
            return v_status;
        }
        v_status = self.initHuff(1, 288, 320, 0);
        if (v_status.isError()) {
            return v_status;
        }
        return Status.ok;
    }

    fn initDynamicHuffman(self: *Decoder, src: ?*IoBuffer) Status {
        var t_0: u32 = 0;
        var t_1: u32 = 0;
        var t_2: u32 = 0;
        var t_3: u32 = 0;
        var status: Status = Status.ok;
        var v_bits: u32 = 0;
        var n_bits: u32 = 0;
        var b0: u32 = 0;
        var n_lit: u32 = 0;
        var n_dist: u32 = 0;
        var n_clen: u32 = 0;
        var i: u32 = 0;
        var b1: u32 = 0;
        var v_status: Status = Status.ok;
        var mask: u32 = 0;
        var table_entry: u32 = 0;
        var table_entry_n_bits: u32 = 0;
        var b2: u32 = 0;
        var n_extra_bits: u32 = 0;
        var rep_symbol: u8 = 0;
        var rep_count: u32 = 0;
        var b3: u32 = 0;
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
        var resume_point: u32 = self.state.p_init_dynamic_huffman;
        if (resume_point != 0) {
            v_bits = self.buffers.s_init_dynamic_huffman.v_bits;
            n_bits = self.buffers.s_init_dynamic_huffman.n_bits;
            n_lit = self.buffers.s_init_dynamic_huffman.n_lit;
            n_dist = self.buffers.s_init_dynamic_huffman.n_dist;
            n_clen = self.buffers.s_init_dynamic_huffman.n_clen;
            i = self.buffers.s_init_dynamic_huffman.i;
            mask = self.buffers.s_init_dynamic_huffman.mask;
            n_extra_bits = self.buffers.s_init_dynamic_huffman.n_extra_bits;
            rep_symbol = self.buffers.s_init_dynamic_huffman.rep_symbol;
            rep_count = self.buffers.s_init_dynamic_huffman.rep_count;
        }
        sw: switch (resume_point) {
            0 => {
                v_bits = self.state.bits;
                n_bits = self.state.n_bits;
                continue :sw 1002;
            },
            1 => {
                if (src_ptr == src_end) {
                    status = Status.suspension_short_read;
                    continue :sw 1004;
                }
                t_0 = @as(u32, src_ptr[0]);
                src_ptr += 1;
                b0 = t_0;
                v_bits |= b0 << @intCast(n_bits);
                n_bits +%= 8;
                continue :sw 1002;
            },
            2 => {
                if (src_ptr == src_end) {
                    status = Status.suspension_short_read;
                    continue :sw 1004;
                }
                t_1 = @as(u32, src_ptr[0]);
                src_ptr += 1;
                b1 = t_1;
                v_bits |= b1 << @intCast(n_bits);
                n_bits +%= 8;
                continue :sw 1010;
            },
            3 => {
                if (src_ptr == src_end) {
                    status = Status.suspension_short_read;
                    continue :sw 1004;
                }
                t_2 = @as(u32, src_ptr[0]);
                src_ptr += 1;
                b2 = t_2;
                v_bits |= b2 << @intCast(n_bits);
                n_bits +%= 8;
                continue :sw 1016;
            },
            4 => {
                if (src_ptr == src_end) {
                    status = Status.suspension_short_read;
                    continue :sw 1004;
                }
                t_3 = @as(u32, src_ptr[0]);
                src_ptr += 1;
                b3 = t_3;
                v_bits |= b3 << @intCast(n_bits);
                n_bits +%= 8;
                continue :sw 1018;
            },
            1001 => {
                n_lit = (v_bits & 31) +% 257;
                if (n_lit > 286) {
                    status = error_bad_literal_length_code_count;
                    continue :sw 1005;
                }
                v_bits >>= 5;
                n_dist = (v_bits & 31) +% 1;
                if (n_dist > 30) {
                    status = error_bad_distance_code_count;
                    continue :sw 1005;
                }
                v_bits >>= 5;
                n_clen = (v_bits & 15) +% 4;
                v_bits >>= 4;
                n_bits -%= 14;
                i = 0;
                continue :sw 1007;
            },
            1002 => {
                if (n_bits < 14) continue :sw 1003 else continue :sw 1001;
            },
            1003 => {
                resume_point = 1;
                continue :sw 1;
            },
            1004 => {
                self.state.p_init_dynamic_huffman = if (status.isSuspension()) resume_point else 0;
                self.buffers.s_init_dynamic_huffman.v_bits = v_bits;
                self.buffers.s_init_dynamic_huffman.n_bits = n_bits;
                self.buffers.s_init_dynamic_huffman.n_lit = n_lit;
                self.buffers.s_init_dynamic_huffman.n_dist = n_dist;
                self.buffers.s_init_dynamic_huffman.n_clen = n_clen;
                self.buffers.s_init_dynamic_huffman.i = i;
                self.buffers.s_init_dynamic_huffman.mask = mask;
                self.buffers.s_init_dynamic_huffman.n_extra_bits = n_extra_bits;
                self.buffers.s_init_dynamic_huffman.rep_symbol = rep_symbol;
                self.buffers.s_init_dynamic_huffman.rep_count = rep_count;
                continue :sw 1005;
            },
            1005 => {
                if (src != null) {
                    src.?.meta.ri = byteDistance(src_ptr, src.?.data.ptr);
                }
                return status;
            },
            1006 => {
                while (i < 19) {
                    self.buffers.code_lengths[@as(usize, @intCast(CODE_ORDER[@intCast(i)]))] = 0;
                    i +%= 1;
                }
                v_status = self.initHuff(0, 0, 19, 4095);
                if (v_status.isError()) {
                    status = v_status;
                    continue :sw 1005;
                }
                mask = (@as(u32, 1) << @intCast(self.state.n_huffs_bits[0])) -% 1;
                i = 0;
                continue :sw 1013;
            },
            1007 => {
                if (i < n_clen) continue :sw 1010 else continue :sw 1006;
            },
            1009 => {
                self.buffers.code_lengths[@as(usize, @intCast(CODE_ORDER[@intCast(i)]))] = @as(u8, @truncate(v_bits & 7));
                v_bits >>= 3;
                n_bits -%= 3;
                i +%= 1;
                continue :sw 1007;
            },
            1010 => {
                if (n_bits < 3) continue :sw 1011 else continue :sw 1009;
            },
            1011 => {
                resume_point = 2;
                continue :sw 2;
            },
            1012 => {
                if (i != (n_lit +% n_dist)) {
                    status = error_bad_huffman_code_length_count;
                    continue :sw 1005;
                }
                if (@as(u32, self.buffers.code_lengths[256]) == 0) {
                    status = error_missing_end_of_block_code;
                    continue :sw 1005;
                }
                v_status = self.initHuff(0, 0, n_lit, 257);
                if (v_status.isError()) {
                    status = v_status;
                    continue :sw 1005;
                }
                v_status = self.initHuff(1, n_lit, n_lit +% n_dist, 0);
                if (v_status.isError()) {
                    status = v_status;
                    continue :sw 1005;
                }
                self.state.bits = v_bits;
                self.state.n_bits = n_bits;
                self.state.p_init_dynamic_huffman = 0;
                continue :sw 1005;
            },
            1013 => {
                if (i < (n_lit +% n_dist)) continue :sw 1016 else continue :sw 1012;
            },
            1015 => {
                if ((table_entry >> 24) != 128) {
                    status = error_internal_error_inconsistent_huffman_decoder_state;
                    continue :sw 1005;
                }
                table_entry = (table_entry >> 8) & 255;
                if (table_entry < 16) {
                    self.buffers.code_lengths[@intCast(i)] = @as(u8, @truncate(table_entry));
                    i +%= 1;
                    continue :sw 1013;
                }
                n_extra_bits = 0;
                rep_symbol = 0;
                rep_count = 0;
                if (table_entry == 16) {
                    n_extra_bits = 2;
                    if (i <= 0) {
                        status = error_bad_huffman_code_length_repetition;
                        continue :sw 1005;
                    }
                    rep_symbol = @as(u8, @truncate(@as(u32, self.buffers.code_lengths[@as(usize, @intCast(i -% 1))]) & 15));
                    rep_count = 3;
                } else if (table_entry == 17) {
                    n_extra_bits = 3;
                    rep_symbol = 0;
                    rep_count = 3;
                } else if (table_entry == 18) {
                    n_extra_bits = 7;
                    rep_symbol = 0;
                    rep_count = 11;
                } else {
                    status = error_internal_error_inconsistent_huffman_decoder_state;
                    continue :sw 1005;
                }
                continue :sw 1018;
            },
            1016 => {
                table_entry = self.buffers.huffs[0][@as(usize, @intCast(v_bits & mask))];
                table_entry_n_bits = table_entry & 15;
                if (n_bits >= table_entry_n_bits) {
                    v_bits >>= @intCast(table_entry_n_bits);
                    n_bits -%= table_entry_n_bits;
                    continue :sw 1015;
                }
                resume_point = 3;
                continue :sw 3;
            },
            1017 => {
                rep_count +%= v_bits & (low_bits_mask__u32[@intCast(n_extra_bits)]);
                v_bits >>= @intCast(n_extra_bits);
                n_bits -%= n_extra_bits;
                while (rep_count > 0) {
                    if (i >= (n_lit +% n_dist)) {
                        status = error_bad_huffman_code_length_count;
                        continue :sw 1005;
                    }
                    self.buffers.code_lengths[@intCast(i)] = rep_symbol;
                    i +%= 1;
                    rep_count -%= 1;
                }
                continue :sw 1013;
            },
            1018 => {
                if (n_bits < n_extra_bits) continue :sw 1019 else continue :sw 1017;
            },
            1019 => {
                resume_point = 4;
                continue :sw 4;
            },
            else => unreachable,
        }
    }

    fn initHuff(self: *Decoder, which: u32, n_codes0: u32, n_codes1: u32, base_symbol: u32) Status {
        var counts: [16]u16 = @splat(0);
        var i: u32 = 0;
        var remaining: u32 = 0;
        var offsets: [16]u16 = @splat(0);
        var n_symbols: u32 = 0;
        var count: u32 = 0;
        var symbols: [320]u16 = @splat(0);
        var min_cl: u32 = 0;
        var max_cl: u32 = 0;
        var initial_high_bits: u32 = 0;
        var prev_cl: u32 = 0;
        var prev_redirect_key: u32 = 0;
        var top: u32 = 0;
        var next_top: u32 = 0;
        var code: u32 = 0;
        var v_key: u32 = 0;
        var v_value: u32 = 0;
        var cl: u32 = 0;
        var redirect_key: u32 = 0;
        var j: u32 = 0;
        var reversed_key: u32 = 0;
        var symbol: u32 = 0;
        var high_bits: u32 = 0;
        var delta: u32 = 0;
        i = n_codes0;
        while (i < n_codes1) {
            if (@as(u32, counts[@as(usize, @intCast(@as(u8, @truncate(@as(u32, self.buffers.code_lengths[@intCast(i)]) & 15))))]) >= 320) {
                return error_internal_error_inconsistent_huffman_decoder_state;
            }
            counts[@as(usize, @intCast(@as(u8, @truncate(@as(u32, self.buffers.code_lengths[@intCast(i)]) & 15))))] +%= 1;
            i +%= 1;
        }
        if (((@as(u32, counts[0])) +% n_codes0) == n_codes1) {
            if (which == 1) {
                self.state.n_huffs_bits[1] = 0;
                self.buffers.huffs[1][0] = 134217729;
                return Status.ok;
            }
            return error_no_huffman_codes;
        }
        remaining = 1;
        i = 1;
        while (i <= 15) {
            if (remaining > 1073741824) {
                return error_internal_error_inconsistent_huffman_decoder_state;
            }
            remaining <<= 1;
            if (remaining < (@as(u32, counts[@intCast(i)]))) {
                return error_bad_huffman_code_over_subscribed;
            }
            remaining -%= @as(u32, counts[@intCast(i)]);
            i +%= 1;
        }
        if (remaining != 0) {
            if ((@as(u32, counts[1]) != 1) or ((((@as(u32, counts[0])) +% n_codes0) +% 1) != n_codes1)) {} else if (base_symbol == 0) {
                i = 0;
                while (i <= 29) {
                    if (@as(u32, self.buffers.code_lengths[@as(usize, @intCast(n_codes0 +% i))]) == 1) {
                        self.state.n_huffs_bits[1] = 1;
                        self.buffers.huffs[1][0] = DCODE_MAGIC_NUMBERS[@intCast(i)] | 1;
                        self.buffers.huffs[1][1] = 134217729;
                        return Status.ok;
                    }
                    i +%= 1;
                }
            } else if (base_symbol == 257) {
                self.state.n_huffs_bits[0] = 1;
                self.buffers.huffs[0][0] = 536870913;
                self.buffers.huffs[0][1] = 134217729;
                return Status.ok;
            }
            return error_bad_huffman_code_under_subscribed;
        }
        i = 1;
        while (i <= 15) {
            offsets[@intCast(i)] = @as(u16, @truncate(n_symbols));
            count = @as(u32, counts[@intCast(i)]);
            if (n_symbols > (320 -% count)) {
                return error_internal_error_inconsistent_huffman_decoder_state;
            }
            n_symbols = n_symbols +% count;
            i +%= 1;
        }
        if (n_symbols > 288) {
            return error_internal_error_inconsistent_huffman_decoder_state;
        }
        i = n_codes0;
        while (i < n_codes1) {
            if (i < n_codes0) {
                return error_internal_error_inconsistent_huffman_decoder_state;
            }
            if (@as(u32, self.buffers.code_lengths[@intCast(i)]) != 0) {
                if (@as(u32, offsets[@as(usize, @intCast(@as(u8, @truncate(@as(u32, self.buffers.code_lengths[@intCast(i)]) & 15))))]) >= 320) {
                    return error_internal_error_inconsistent_huffman_decoder_state;
                }
                symbols[@as(usize, @intCast(offsets[@as(usize, @intCast(@as(u8, @truncate(@as(u32, self.buffers.code_lengths[@intCast(i)]) & 15))))]))] = @as(u16, @truncate(i -% n_codes0));
                offsets[@as(usize, @intCast(@as(u8, @truncate(@as(u32, self.buffers.code_lengths[@intCast(i)]) & 15))))] +%= 1;
            }
            i +%= 1;
        }
        min_cl = 1;
        while (true) {
            if (@as(u32, counts[@intCast(min_cl)]) != 0) {
                break;
            }
            if (min_cl >= 9) {
                return error_bad_huffman_minimum_code_length;
            }
            min_cl +%= 1;
        }
        max_cl = 15;
        while (true) {
            if (@as(u32, counts[@intCast(max_cl)]) != 0) {
                break;
            }
            if (max_cl <= 1) {
                return error_no_huffman_codes;
            }
            max_cl -%= 1;
        }
        if (max_cl <= 9) {
            self.state.n_huffs_bits[@intCast(which)] = max_cl;
        } else {
            self.state.n_huffs_bits[@intCast(which)] = 9;
        }
        i = 0;
        if ((n_symbols != (@as(u32, offsets[@intCast(max_cl)]))) or (n_symbols != (@as(u32, offsets[15])))) {
            return error_internal_error_inconsistent_huffman_decoder_state;
        }
        if ((n_codes0 +% (@as(u32, symbols[0]))) >= 320) {
            return error_internal_error_inconsistent_huffman_decoder_state;
        }
        initial_high_bits = 512;
        if (max_cl < 9) {
            initial_high_bits = @as(u32, 1) << @intCast(max_cl);
        }
        prev_cl = @as(u32, @as(u8, @truncate(@as(u32, self.buffers.code_lengths[@as(usize, @intCast(n_codes0 +% (@as(u32, symbols[0]))))]) & 15)));
        prev_redirect_key = 4294967295;
        top = 0;
        next_top = 512;
        code = 0;
        v_key = 0;
        v_value = 0;
        while (true) {
            if ((n_codes0 +% (@as(u32, symbols[@intCast(i)]))) >= 320) {
                return error_internal_error_inconsistent_huffman_decoder_state;
            }
            cl = @as(u32, @as(u8, @truncate(@as(u32, self.buffers.code_lengths[@as(usize, @intCast(n_codes0 +% (@as(u32, symbols[@intCast(i)]))))]) & 15)));
            if (cl > prev_cl) {
                code <<= @intCast(cl -% prev_cl);
                if (code >= 32768) {
                    return error_internal_error_inconsistent_huffman_decoder_state;
                }
            }
            prev_cl = cl;
            v_key = code;
            if (cl > 9) {
                cl -%= 9;
                redirect_key = (v_key >> @intCast(cl)) & 511;
                v_key = v_key & (low_bits_mask__u32[@intCast(cl)]);
                if (prev_redirect_key != redirect_key) {
                    prev_redirect_key = redirect_key;
                    remaining = @as(u32, 1) << @intCast(cl);
                    j = prev_cl;
                    while (j <= 15) {
                        if (remaining <= (@as(u32, counts[@intCast(j)]))) {
                            break;
                        }
                        remaining -%= @as(u32, counts[@intCast(j)]);
                        if (remaining > 1073741824) {
                            return error_internal_error_inconsistent_huffman_decoder_state;
                        }
                        remaining <<= 1;
                        j +%= 1;
                    }
                    if ((j <= 9) or (15 < j)) {
                        return error_internal_error_inconsistent_huffman_decoder_state;
                    }
                    j -%= 9;
                    initial_high_bits = @as(u32, 1) << @intCast(j);
                    top = next_top;
                    if ((top +% (@as(u32, 1) << @intCast(j))) > 1024) {
                        return error_internal_error_inconsistent_huffman_decoder_state;
                    }
                    next_top = top +% (@as(u32, 1) << @intCast(j));
                    redirect_key = (@as(u32, REVERSE8[@as(usize, @intCast(redirect_key >> 1))])) | ((redirect_key & 1) << 8);
                    self.buffers.huffs[@intCast(which)][@intCast(redirect_key)] = (268435465 | (top << 8)) | (j << 4);
                }
            }
            if ((v_key >= 512) or (@as(u32, counts[@intCast(prev_cl)]) <= 0)) {
                return error_internal_error_inconsistent_huffman_decoder_state;
            }
            counts[@intCast(prev_cl)] -%= 1;
            reversed_key = (@as(u32, REVERSE8[@as(usize, @intCast(v_key >> 1))])) | ((v_key & 1) << 8);
            reversed_key >>= @intCast(9 -% cl);
            symbol = @as(u32, symbols[@intCast(i)]);
            if (symbol == 256) {
                v_value = 536870912 | cl;
            } else if ((symbol < 256) and (which == 0)) {
                v_value = (2147483648 | (symbol << 8)) | cl;
            } else if (symbol >= base_symbol) {
                symbol -%= base_symbol;
                if (which == 0) {
                    v_value = LCODE_MAGIC_NUMBERS[@as(usize, @intCast(symbol & 31))] | cl;
                } else {
                    v_value = DCODE_MAGIC_NUMBERS[@as(usize, @intCast(symbol & 31))] | cl;
                }
            } else {
                return error_internal_error_inconsistent_huffman_decoder_state;
            }
            high_bits = initial_high_bits;
            delta = @as(u32, 1) << @intCast(cl);
            while (high_bits >= delta) {
                high_bits -%= delta;
                if ((top +% ((high_bits | reversed_key) & 511)) >= 1024) {
                    return error_internal_error_inconsistent_huffman_decoder_state;
                }
                self.buffers.huffs[@intCast(which)][@as(usize, @intCast(top +% ((high_bits | reversed_key) & 511)))] = v_value;
            }
            i +%= 1;
            if (i >= n_symbols) {
                break;
            }
            code +%= 1;
            if (code >= 32768) {
                return error_internal_error_inconsistent_huffman_decoder_state;
            }
        }
        return Status.ok;
    }

    fn decodeHuffmanFast32(self: *Decoder, dst: ?*IoBuffer, src: ?*IoBuffer) Status {
        var status: Status = .{};
        var v_bits: u32 = 0;
        var n_bits: u32 = 0;
        var table_entry: u32 = 0;
        var table_entry_n_bits: u32 = 0;
        var lmask: u32 = 0;
        var dmask: u32 = 0;
        var redir_top: u32 = 0;
        var redir_mask: u32 = 0;
        var v_length: u32 = 0;
        var dist_minus_1: u32 = 0;
        var hlen: u32 = 0;
        var hdist: u32 = 0;
        var hdist_adjustment: u32 = 0;
        var dst_ptr: [*]u8 = emptyMutPtr(u8);
        var dst_base: [*]u8 = emptyMutPtr(u8);
        var dst_start: [*]u8 = emptyMutPtr(u8);
        var dst_end: [*]u8 = emptyMutPtr(u8);
        var src_ptr: [*]const u8 = emptyConstPtr(u8);
        var src_base: [*]const u8 = emptyConstPtr(u8);
        var src_start: [*]const u8 = emptyConstPtr(u8);
        var src_end: [*]const u8 = emptyConstPtr(u8);
        sw: switch (@as(u32, 900)) {
            900 => {
                status = Status.ok;
                v_bits = 0;
                n_bits = 0;
                table_entry = 0;
                table_entry_n_bits = 0;
                lmask = 0;
                dmask = 0;
                redir_top = 0;
                redir_mask = 0;
                v_length = 0;
                dist_minus_1 = 0;
                hlen = 0;
                hdist = 0;
                hdist_adjustment = 0;
                dst_ptr = emptyMutPtr(u8);
                dst_base = emptyMutPtr(u8);
                dst_start = emptyMutPtr(u8);
                dst_end = emptyMutPtr(u8);
                if (dst != null) {
                    dst_base = dst.?.data.ptr;
                    dst_start = dst_base + dst.?.meta.wi;
                    dst_ptr = dst_start;
                    dst_end = dst_base + dst.?.data.len;
                    if (dst.?.meta.closed) {
                        dst_end = dst_ptr;
                    }
                }
                src_ptr = emptyConstPtr(u8);
                src_base = emptyConstPtr(u8);
                src_start = emptyConstPtr(u8);
                src_end = emptyConstPtr(u8);
                if (src != null) {
                    src_base = src.?.data.ptr;
                    src_start = src_base + src.?.meta.ri;
                    src_ptr = src_start;
                    src_end = src_base + src.?.meta.wi;
                }
                if ((self.state.n_bits >= 8) or ((self.state.bits >> @intCast(self.state.n_bits & 7)) != 0)) {
                    status = error_internal_error_inconsistent_n_bits;
                    continue :sw 1000;
                }
                v_bits = self.state.bits;
                n_bits = self.state.n_bits;
                lmask = (@as(u32, 1) << @intCast(self.state.n_huffs_bits[0])) -% 1;
                dmask = (@as(u32, 1) << @intCast(self.state.n_huffs_bits[1])) -% 1;
                if (self.state.transformed_history_count < (if (dst != null) dst.?.meta.pos else 0)) {
                    status = Status.error_bad_i_o_position;
                    continue :sw 1000;
                }
                hdist_adjustment = @as(u32, @truncate(self.state.transformed_history_count -% (if (dst != null) dst.?.meta.pos else 0)));
                continue :sw 1001;
            },
            1000 => {
                if (dst != null) {
                    dst.?.meta.wi = byteDistance(dst_ptr, dst.?.data.ptr);
                }
                if (src != null) {
                    src.?.meta.ri = byteDistance(src_ptr, src.?.data.ptr);
                }
                return status;
            },
            1001 => {
                while (((byteDistance(dst_end, dst_ptr)) >= 266) and ((byteDistance(src_end, src_ptr)) >= 12)) {
                    if (n_bits < 15) {
                        v_bits |= (@as(u32, peekU8(src_ptr))) << @intCast(n_bits);
                        src_ptr += 1;
                        n_bits +%= 8;
                        v_bits |= (@as(u32, peekU8(src_ptr))) << @intCast(n_bits);
                        src_ptr += 1;
                        n_bits +%= 8;
                    } else {}
                    table_entry = self.buffers.huffs[0][@as(usize, @intCast(v_bits & lmask))];
                    table_entry_n_bits = table_entry & 15;
                    v_bits >>= @intCast(table_entry_n_bits);
                    n_bits -%= table_entry_n_bits;
                    if ((table_entry >> 31) != 0) {
                        pokeU8(dst_ptr, @as(u8, @truncate(table_entry >> 8)));
                        dst_ptr += 1;
                        continue;
                    } else if ((table_entry >> 30) != 0) {} else if ((table_entry >> 29) != 0) {
                        self.state.end_of_block = true;
                        break;
                    } else if ((table_entry >> 28) != 0) {
                        if (n_bits < 15) {
                            v_bits |= (@as(u32, peekU8(src_ptr))) << @intCast(n_bits);
                            src_ptr += 1;
                            n_bits +%= 8;
                            v_bits |= (@as(u32, peekU8(src_ptr))) << @intCast(n_bits);
                            src_ptr += 1;
                            n_bits +%= 8;
                        } else {}
                        redir_top = (table_entry >> 8) & 65535;
                        redir_mask = (@as(u32, 1) << @intCast((table_entry >> 4) & 15)) -% 1;
                        table_entry = self.buffers.huffs[0][@as(usize, @intCast((redir_top +% (v_bits & redir_mask)) & 1023))];
                        table_entry_n_bits = table_entry & 15;
                        v_bits >>= @intCast(table_entry_n_bits);
                        n_bits -%= table_entry_n_bits;
                        if ((table_entry >> 31) != 0) {
                            pokeU8(dst_ptr, @as(u8, @truncate(table_entry >> 8)));
                            dst_ptr += 1;
                            continue;
                        } else if ((table_entry >> 30) != 0) {} else if ((table_entry >> 29) != 0) {
                            self.state.end_of_block = true;
                            break;
                        } else if ((table_entry >> 28) != 0) {
                            status = error_internal_error_inconsistent_huffman_decoder_state;
                            continue :sw 1000;
                        } else if ((table_entry >> 27) != 0) {
                            status = error_bad_huffman_code;
                            continue :sw 1000;
                        } else {
                            status = error_internal_error_inconsistent_huffman_decoder_state;
                            continue :sw 1000;
                        }
                    } else if ((table_entry >> 27) != 0) {
                        status = error_bad_huffman_code;
                        continue :sw 1000;
                    } else {
                        status = error_internal_error_inconsistent_huffman_decoder_state;
                        continue :sw 1000;
                    }
                    v_length = ((table_entry >> 8) & 255) +% 3;
                    table_entry_n_bits = (table_entry >> 4) & 15;
                    if (table_entry_n_bits > 0) {
                        if (n_bits < 15) {
                            v_bits |= (@as(u32, peekU8(src_ptr))) << @intCast(n_bits);
                            src_ptr += 1;
                            n_bits +%= 8;
                            v_bits |= (@as(u32, peekU8(src_ptr))) << @intCast(n_bits);
                            src_ptr += 1;
                            n_bits +%= 8;
                        } else {}
                        v_length = (((v_length +% 253) +% (v_bits & (low_bits_mask__u32[@intCast(table_entry_n_bits)]))) & 255) +% 3;
                        v_bits >>= @intCast(table_entry_n_bits);
                        n_bits -%= table_entry_n_bits;
                    } else {}
                    if (n_bits < 15) {
                        v_bits |= (@as(u32, peekU8(src_ptr))) << @intCast(n_bits);
                        src_ptr += 1;
                        n_bits +%= 8;
                        v_bits |= (@as(u32, peekU8(src_ptr))) << @intCast(n_bits);
                        src_ptr += 1;
                        n_bits +%= 8;
                    } else {}
                    table_entry = self.buffers.huffs[1][@as(usize, @intCast(v_bits & dmask))];
                    table_entry_n_bits = table_entry & 15;
                    v_bits >>= @intCast(table_entry_n_bits);
                    n_bits -%= table_entry_n_bits;
                    if ((table_entry >> 28) == 1) {
                        if (n_bits < 15) {
                            v_bits |= (@as(u32, peekU8(src_ptr))) << @intCast(n_bits);
                            src_ptr += 1;
                            n_bits +%= 8;
                            v_bits |= (@as(u32, peekU8(src_ptr))) << @intCast(n_bits);
                            src_ptr += 1;
                            n_bits +%= 8;
                        } else {}
                        redir_top = (table_entry >> 8) & 65535;
                        redir_mask = (@as(u32, 1) << @intCast((table_entry >> 4) & 15)) -% 1;
                        table_entry = self.buffers.huffs[1][@as(usize, @intCast((redir_top +% (v_bits & redir_mask)) & 1023))];
                        table_entry_n_bits = table_entry & 15;
                        v_bits >>= @intCast(table_entry_n_bits);
                        n_bits -%= table_entry_n_bits;
                    } else {}
                    if ((table_entry >> 24) != 64) {
                        if ((table_entry >> 24) == 8) {
                            status = error_bad_huffman_code;
                            continue :sw 1000;
                        }
                        status = error_internal_error_inconsistent_huffman_decoder_state;
                        continue :sw 1000;
                    }
                    dist_minus_1 = (table_entry >> 8) & 32767;
                    table_entry_n_bits = (table_entry >> 4) & 15;
                    if (n_bits < table_entry_n_bits) {
                        v_bits |= (@as(u32, peekU8(src_ptr))) << @intCast(n_bits);
                        src_ptr += 1;
                        n_bits +%= 8;
                        v_bits |= (@as(u32, peekU8(src_ptr))) << @intCast(n_bits);
                        src_ptr += 1;
                        n_bits +%= 8;
                    }
                    dist_minus_1 = (dist_minus_1 +% (v_bits & (low_bits_mask__u32[@intCast(table_entry_n_bits)]))) & 32767;
                    v_bits >>= @intCast(table_entry_n_bits);
                    n_bits -%= table_entry_n_bits;
                    if ((@as(u64, dist_minus_1 +% 1)) > (byteDistance(dst_ptr, dst_base))) {
                        hlen = 0;
                        hdist = @as(u32, @truncate((@as(u64, dist_minus_1 +% 1)) -% (byteDistance(dst_ptr, dst_base))));
                        if (v_length > hdist) {
                            v_length -%= hdist;
                            hlen = hdist;
                        } else {
                            hlen = v_length;
                            v_length = 0;
                        }
                        hdist +%= hdist_adjustment;
                        if (self.state.history_index < hdist) {
                            status = error_bad_distance;
                            continue :sw 1000;
                        }
                        _ = privIoWriterLimitedCopyU32FromSlice(&dst_ptr, dst_end, hlen, self.buffers.history[@as(usize, @intCast((self.state.history_index -% hdist) & 32767))..33025]);
                        if (v_length == 0) {
                            continue :sw 1001;
                        }
                        if ((((@as(u64, dist_minus_1 +% 1)) > (byteDistance(dst_ptr, dst_base))) or ((@as(u64, v_length)) > (byteDistance(dst_end, dst_ptr)))) or ((@as(u64, v_length +% 8)) > (byteDistance(dst_end, dst_ptr)))) {
                            status = error_internal_error_inconsistent_distance;
                            continue :sw 1000;
                        }
                    }
                    if ((dist_minus_1 +% 1) >= 8) {
                        _ = privIoWriterLimitedCopyU32FromHistory8ByteChunksFast(&dst_ptr, dst_base, dst_end, v_length, dist_minus_1 +% 1);
                    } else {
                        _ = privIoWriterLimitedCopyU32FromHistoryFast(&dst_ptr, dst_base, dst_end, v_length, dist_minus_1 +% 1);
                    }
                }
                while (n_bits >= 8) {
                    n_bits -%= 8;
                    if (@intFromPtr(src_ptr) > @intFromPtr(src_start)) {
                        src_ptr -= 1;
                    } else {
                        status = error_internal_error_inconsistent_i_o;
                        continue :sw 1000;
                    }
                }
                self.state.bits = v_bits & ((@as(u32, 1) << @intCast(n_bits)) -% 1);
                self.state.n_bits = n_bits;
                if ((self.state.n_bits >= 8) or ((self.state.bits >> @intCast(self.state.n_bits)) != 0)) {
                    status = error_internal_error_inconsistent_n_bits;
                    continue :sw 1000;
                }
                continue :sw 1000;
            },
            else => unreachable,
        }
    }

    fn decodeHuffmanFast64(self: *Decoder, dst: ?*IoBuffer, src: ?*IoBuffer) Status {
        return self.decodeHuffmanFast64Default(dst, src);
    }

    fn decodeHuffmanFast64Default(self: *Decoder, dst: ?*IoBuffer, src: ?*IoBuffer) Status {
        var status: Status = .{};
        var v_bits: u64 = 0;
        var n_bits: u32 = 0;
        var table_entry: u32 = 0;
        var table_entry_n_bits: u32 = 0;
        var lmask: u64 = 0;
        var dmask: u64 = 0;
        var redir_top: u32 = 0;
        var redir_mask: u32 = 0;
        var v_length: u32 = 0;
        var dist_minus_1: u32 = 0;
        var hlen: u32 = 0;
        var hdist: u32 = 0;
        var hdist_adjustment: u32 = 0;
        var dst_ptr: [*]u8 = emptyMutPtr(u8);
        var dst_base: [*]u8 = emptyMutPtr(u8);
        var dst_start: [*]u8 = emptyMutPtr(u8);
        var dst_end: [*]u8 = emptyMutPtr(u8);
        var src_ptr: [*]const u8 = emptyConstPtr(u8);
        var src_base: [*]const u8 = emptyConstPtr(u8);
        var src_start: [*]const u8 = emptyConstPtr(u8);
        var src_end: [*]const u8 = emptyConstPtr(u8);
        sw: switch (@as(u32, 900)) {
            900 => {
                status = Status.ok;
                v_bits = 0;
                n_bits = 0;
                table_entry = 0;
                table_entry_n_bits = 0;
                lmask = 0;
                dmask = 0;
                redir_top = 0;
                redir_mask = 0;
                v_length = 0;
                dist_minus_1 = 0;
                hlen = 0;
                hdist = 0;
                hdist_adjustment = 0;
                dst_ptr = emptyMutPtr(u8);
                dst_base = emptyMutPtr(u8);
                dst_start = emptyMutPtr(u8);
                dst_end = emptyMutPtr(u8);
                if (dst != null) {
                    dst_base = dst.?.data.ptr;
                    dst_start = dst_base + dst.?.meta.wi;
                    dst_ptr = dst_start;
                    dst_end = dst_base + dst.?.data.len;
                    if (dst.?.meta.closed) {
                        dst_end = dst_ptr;
                    }
                }
                src_ptr = emptyConstPtr(u8);
                src_base = emptyConstPtr(u8);
                src_start = emptyConstPtr(u8);
                src_end = emptyConstPtr(u8);
                if (src != null) {
                    src_base = src.?.data.ptr;
                    src_start = src_base + src.?.meta.ri;
                    src_ptr = src_start;
                    src_end = src_base + src.?.meta.wi;
                }
                if ((self.state.n_bits >= 8) or ((self.state.bits >> @intCast(self.state.n_bits & 7)) != 0)) {
                    status = error_internal_error_inconsistent_n_bits;
                    continue :sw 1000;
                }
                v_bits = @as(u64, self.state.bits);
                n_bits = self.state.n_bits;
                lmask = (@as(u64, 1) << @intCast(self.state.n_huffs_bits[0])) -% 1;
                dmask = (@as(u64, 1) << @intCast(self.state.n_huffs_bits[1])) -% 1;
                if (self.state.transformed_history_count < (if (dst != null) dst.?.meta.pos else 0)) {
                    status = Status.error_bad_i_o_position;
                    continue :sw 1000;
                }
                hdist_adjustment = @as(u32, @truncate(self.state.transformed_history_count -% (if (dst != null) dst.?.meta.pos else 0)));
                continue :sw 1001;
            },
            1000 => {
                if (dst != null) {
                    dst.?.meta.wi = byteDistance(dst_ptr, dst.?.data.ptr);
                }
                if (src != null) {
                    src.?.meta.ri = byteDistance(src_ptr, src.?.data.ptr);
                }
                return status;
            },
            1001 => {
                while (((byteDistance(dst_end, dst_ptr)) >= 266) and ((byteDistance(src_end, src_ptr)) >= 8)) {
                    v_bits |= peekU64LE(src_ptr) << @intCast(n_bits & 63);
                    src_ptr += @as(usize, @intCast((63 -% (n_bits & 63)) >> 3));
                    n_bits |= 56;
                    table_entry = self.buffers.huffs[0][@as(usize, @intCast(v_bits & lmask))];
                    table_entry_n_bits = table_entry & 15;
                    v_bits >>= @intCast(table_entry_n_bits);
                    n_bits -%= table_entry_n_bits;
                    if ((table_entry >> 31) != 0) {
                        pokeU8(dst_ptr, @as(u8, @truncate(table_entry >> 8)));
                        dst_ptr += 1;
                        continue;
                    } else if ((table_entry >> 30) != 0) {} else if ((table_entry >> 29) != 0) {
                        self.state.end_of_block = true;
                        break;
                    } else if ((table_entry >> 28) != 0) {
                        redir_top = (table_entry >> 8) & 65535;
                        redir_mask = (@as(u32, 1) << @intCast((table_entry >> 4) & 15)) -% 1;
                        table_entry = self.buffers.huffs[0][@as(usize, @intCast((redir_top +% ((@as(u32, @truncate(v_bits))) & redir_mask)) & 1023))];
                        table_entry_n_bits = table_entry & 15;
                        v_bits >>= @intCast(table_entry_n_bits);
                        n_bits -%= table_entry_n_bits;
                        if ((table_entry >> 31) != 0) {
                            pokeU8(dst_ptr, @as(u8, @truncate(table_entry >> 8)));
                            dst_ptr += 1;
                            continue;
                        } else if ((table_entry >> 30) != 0) {} else if ((table_entry >> 29) != 0) {
                            self.state.end_of_block = true;
                            break;
                        } else if ((table_entry >> 28) != 0) {
                            status = error_internal_error_inconsistent_huffman_decoder_state;
                            continue :sw 1000;
                        } else if ((table_entry >> 27) != 0) {
                            status = error_bad_huffman_code;
                            continue :sw 1000;
                        } else {
                            status = error_internal_error_inconsistent_huffman_decoder_state;
                            continue :sw 1000;
                        }
                    } else if ((table_entry >> 27) != 0) {
                        status = error_bad_huffman_code;
                        continue :sw 1000;
                    } else {
                        status = error_internal_error_inconsistent_huffman_decoder_state;
                        continue :sw 1000;
                    }
                    v_length = ((table_entry >> 8) & 255) +% 3;
                    table_entry_n_bits = (table_entry >> 4) & 15;
                    if (table_entry_n_bits > 0) {
                        v_length = (((v_length +% 253) +% (@as(u32, @truncate(v_bits & (low_bits_mask__u64[@intCast(table_entry_n_bits)]))))) & 255) +% 3;
                        v_bits >>= @intCast(table_entry_n_bits);
                        n_bits -%= table_entry_n_bits;
                    }
                    table_entry = self.buffers.huffs[1][@as(usize, @intCast(v_bits & dmask))];
                    table_entry_n_bits = table_entry & 15;
                    v_bits >>= @intCast(table_entry_n_bits);
                    n_bits -%= table_entry_n_bits;
                    if ((table_entry >> 28) == 1) {
                        redir_top = (table_entry >> 8) & 65535;
                        redir_mask = (@as(u32, 1) << @intCast((table_entry >> 4) & 15)) -% 1;
                        table_entry = self.buffers.huffs[1][@as(usize, @intCast((redir_top +% ((@as(u32, @truncate(v_bits))) & redir_mask)) & 1023))];
                        table_entry_n_bits = table_entry & 15;
                        v_bits >>= @intCast(table_entry_n_bits);
                        n_bits -%= table_entry_n_bits;
                    }
                    if ((table_entry >> 24) != 64) {
                        if ((table_entry >> 24) == 8) {
                            status = error_bad_huffman_code;
                            continue :sw 1000;
                        }
                        status = error_internal_error_inconsistent_huffman_decoder_state;
                        continue :sw 1000;
                    }
                    dist_minus_1 = (table_entry >> 8) & 32767;
                    table_entry_n_bits = (table_entry >> 4) & 15;
                    dist_minus_1 = (dist_minus_1 +% (@as(u32, @truncate(v_bits & (low_bits_mask__u64[@intCast(table_entry_n_bits)]))))) & 32767;
                    v_bits >>= @intCast(table_entry_n_bits);
                    n_bits -%= table_entry_n_bits;
                    if ((@as(u64, dist_minus_1 +% 1)) > (byteDistance(dst_ptr, dst_base))) {
                        hlen = 0;
                        hdist = @as(u32, @truncate((@as(u64, dist_minus_1 +% 1)) -% (byteDistance(dst_ptr, dst_base))));
                        if (v_length > hdist) {
                            v_length -%= hdist;
                            hlen = hdist;
                        } else {
                            hlen = v_length;
                            v_length = 0;
                        }
                        hdist +%= hdist_adjustment;
                        if (self.state.history_index < hdist) {
                            status = error_bad_distance;
                            continue :sw 1000;
                        }
                        _ = privIoWriterLimitedCopyU32FromSlice(&dst_ptr, dst_end, hlen, self.buffers.history[@as(usize, @intCast((self.state.history_index -% hdist) & 32767))..33025]);
                        if (v_length == 0) {
                            continue :sw 1001;
                        }
                        if ((((@as(u64, dist_minus_1 +% 1)) > (byteDistance(dst_ptr, dst_base))) or ((@as(u64, v_length)) > (byteDistance(dst_end, dst_ptr)))) or ((@as(u64, v_length +% 8)) > (byteDistance(dst_end, dst_ptr)))) {
                            status = error_internal_error_inconsistent_distance;
                            continue :sw 1000;
                        }
                    }
                    if ((dist_minus_1 +% 1) >= 8) {
                        _ = privIoWriterLimitedCopyU32FromHistory8ByteChunksFast(&dst_ptr, dst_base, dst_end, v_length, dist_minus_1 +% 1);
                    } else if ((dist_minus_1 +% 1) == 1) {
                        _ = privIoWriterLimitedCopyU32FromHistory8ByteChunksDistance1Fast(&dst_ptr, dst_base, dst_end, v_length, dist_minus_1 +% 1);
                    } else {
                        _ = privIoWriterLimitedCopyU32FromHistoryFast(&dst_ptr, dst_base, dst_end, v_length, dist_minus_1 +% 1);
                    }
                }
                if (n_bits > 63) {
                    status = error_internal_error_inconsistent_n_bits;
                    continue :sw 1000;
                }
                while (n_bits >= 8) {
                    n_bits -%= 8;
                    if (@intFromPtr(src_ptr) > @intFromPtr(src_start)) {
                        src_ptr -= 1;
                    } else {
                        status = error_internal_error_inconsistent_i_o;
                        continue :sw 1000;
                    }
                }
                self.state.bits = @as(u32, @truncate(v_bits & ((@as(u64, 1) << @intCast(n_bits)) -% 1)));
                self.state.n_bits = n_bits;
                if ((self.state.n_bits >= 8) or ((self.state.bits >> @intCast(self.state.n_bits)) != 0)) {
                    status = error_internal_error_inconsistent_n_bits;
                    continue :sw 1000;
                }
                continue :sw 1000;
            },
            else => unreachable,
        }
    }

    fn decodeHuffmanSlow(self: *Decoder, dst: ?*IoBuffer, src: ?*IoBuffer) Status {
        var t_0: u32 = 0;
        var t_1: u32 = 0;
        var t_2: u32 = 0;
        var t_3: u32 = 0;
        var t_4: u32 = 0;
        var t_5: u32 = 0;
        var status: Status = Status.ok;
        var v_bits: u32 = 0;
        var n_bits: u32 = 0;
        var table_entry: u32 = 0;
        var table_entry_n_bits: u32 = 0;
        var lmask: u32 = 0;
        var dmask: u32 = 0;
        var b0: u32 = 0;
        var redir_top: u32 = 0;
        var redir_mask: u32 = 0;
        var b1: u32 = 0;
        var v_length: u32 = 0;
        var b2: u32 = 0;
        var b3: u32 = 0;
        var b4: u32 = 0;
        var dist_minus_1: u32 = 0;
        var b5: u32 = 0;
        var n_copied: u32 = 0;
        var hlen: u32 = 0;
        var hdist: u32 = 0;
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
        var resume_point: u32 = self.state.p_decode_huffman_slow;
        if (resume_point != 0) {
            v_bits = self.buffers.s_decode_huffman_slow.v_bits;
            n_bits = self.buffers.s_decode_huffman_slow.n_bits;
            table_entry_n_bits = self.buffers.s_decode_huffman_slow.table_entry_n_bits;
            lmask = self.buffers.s_decode_huffman_slow.lmask;
            dmask = self.buffers.s_decode_huffman_slow.dmask;
            redir_top = self.buffers.s_decode_huffman_slow.redir_top;
            redir_mask = self.buffers.s_decode_huffman_slow.redir_mask;
            v_length = self.buffers.s_decode_huffman_slow.v_length;
            dist_minus_1 = self.buffers.s_decode_huffman_slow.dist_minus_1;
        }
        sw: switch (resume_point) {
            0 => {
                if ((self.state.n_bits >= 8) or ((self.state.bits >> @intCast(self.state.n_bits & 7)) != 0)) {
                    status = error_internal_error_inconsistent_n_bits;
                    continue :sw 1001;
                }
                v_bits = self.state.bits;
                n_bits = self.state.n_bits;
                lmask = (@as(u32, 1) << @intCast(self.state.n_huffs_bits[0])) -% 1;
                dmask = (@as(u32, 1) << @intCast(self.state.n_huffs_bits[1])) -% 1;
                continue :sw 1004;
            },
            1 => {
                if (src_ptr == src_end) {
                    status = Status.suspension_short_read;
                    continue :sw 1008;
                }
                t_0 = @as(u32, src_ptr[0]);
                src_ptr += 1;
                b0 = t_0;
                v_bits |= b0 << @intCast(n_bits);
                n_bits +%= 8;
                continue :sw 1007;
            },
            2 => {
                if (dst_ptr == dst_end) {
                    status = Status.suspension_short_write;
                    continue :sw 1008;
                }
                dst_ptr[0] = @as(u8, @truncate(self.buffers.s_decode_huffman_slow.scratch));
                dst_ptr += 1;
                continue :sw 1004;
            },
            3 => {
                if (src_ptr == src_end) {
                    status = Status.suspension_short_read;
                    continue :sw 1008;
                }
                t_1 = @as(u32, src_ptr[0]);
                src_ptr += 1;
                b1 = t_1;
                v_bits |= b1 << @intCast(n_bits);
                n_bits +%= 8;
                continue :sw 1022;
            },
            4 => {
                if (dst_ptr == dst_end) {
                    status = Status.suspension_short_write;
                    continue :sw 1008;
                }
                dst_ptr[0] = @as(u8, @truncate(self.buffers.s_decode_huffman_slow.scratch));
                dst_ptr += 1;
                continue :sw 1004;
            },
            5 => {
                if (src_ptr == src_end) {
                    status = Status.suspension_short_read;
                    continue :sw 1008;
                }
                t_2 = @as(u32, src_ptr[0]);
                src_ptr += 1;
                b2 = t_2;
                v_bits |= b2 << @intCast(n_bits);
                n_bits +%= 8;
                continue :sw 1029;
            },
            6 => {
                if (src_ptr == src_end) {
                    status = Status.suspension_short_read;
                    continue :sw 1008;
                }
                t_3 = @as(u32, src_ptr[0]);
                src_ptr += 1;
                b3 = t_3;
                v_bits |= b3 << @intCast(n_bits);
                n_bits +%= 8;
                continue :sw 1032;
            },
            7 => {
                if (src_ptr == src_end) {
                    status = Status.suspension_short_read;
                    continue :sw 1008;
                }
                t_4 = @as(u32, src_ptr[0]);
                src_ptr += 1;
                b4 = t_4;
                v_bits |= b4 << @intCast(n_bits);
                n_bits +%= 8;
                continue :sw 1036;
            },
            8 => {
                if (src_ptr == src_end) {
                    status = Status.suspension_short_read;
                    continue :sw 1008;
                }
                t_5 = @as(u32, src_ptr[0]);
                src_ptr += 1;
                b5 = t_5;
                v_bits |= b5 << @intCast(n_bits);
                n_bits +%= 8;
                continue :sw 1040;
            },
            9, 10 => continue :sw 1043,
            1001 => {
                if (dst != null) {
                    dst.?.meta.wi = byteDistance(dst_ptr, dst.?.data.ptr);
                }
                if (src != null) {
                    src.?.meta.ri = byteDistance(src_ptr, src.?.data.ptr);
                }
                return status;
            },
            1003 => {
                self.state.bits = v_bits;
                self.state.n_bits = n_bits;
                if ((self.state.n_bits >= 8) or ((self.state.bits >> @intCast(self.state.n_bits & 7)) != 0)) {
                    status = error_internal_error_inconsistent_n_bits;
                    continue :sw 1001;
                }
                continue :sw 1048;
            },
            1004 => {
                if (!(self.state.p_decode_huffman_slow != 0)) continue :sw 1007 else continue :sw 1003;
            },
            1006 => {
                if ((table_entry >> 31) != 0) continue :sw 1009 else continue :sw 1011;
            },
            1007 => {
                table_entry = self.buffers.huffs[0][@as(usize, @intCast(v_bits & lmask))];
                table_entry_n_bits = table_entry & 15;
                if (n_bits >= table_entry_n_bits) {
                    v_bits >>= @intCast(table_entry_n_bits);
                    n_bits -%= table_entry_n_bits;
                    continue :sw 1006;
                }
                resume_point = 1;
                continue :sw 1;
            },
            1008 => {
                self.state.p_decode_huffman_slow = if (status.isSuspension()) resume_point else 0;
                self.buffers.s_decode_huffman_slow.v_bits = v_bits;
                self.buffers.s_decode_huffman_slow.n_bits = n_bits;
                self.buffers.s_decode_huffman_slow.table_entry_n_bits = table_entry_n_bits;
                self.buffers.s_decode_huffman_slow.lmask = lmask;
                self.buffers.s_decode_huffman_slow.dmask = dmask;
                self.buffers.s_decode_huffman_slow.redir_top = redir_top;
                self.buffers.s_decode_huffman_slow.redir_mask = redir_mask;
                self.buffers.s_decode_huffman_slow.v_length = v_length;
                self.buffers.s_decode_huffman_slow.dist_minus_1 = dist_minus_1;
                continue :sw 1001;
            },
            1009 => {
                self.buffers.s_decode_huffman_slow.scratch = @as(u64, @as(u8, @truncate(table_entry >> 8)));
                resume_point = 2;
                continue :sw 2;
            },
            1010 => {
                v_length = ((table_entry >> 8) & 255) +% 3;
                table_entry_n_bits = (table_entry >> 4) & 15;
                if (table_entry_n_bits > 0) continue :sw 1029 else continue :sw 1032;
            },
            1011 => {
                if ((table_entry >> 30) != 0) continue :sw 1010 else continue :sw 1014;
            },
            1014 => {
                if ((table_entry >> 29) != 0) continue :sw 1015 else continue :sw 1017;
            },
            1015 => {
                {
                    self.state.end_of_block = true;
                    continue :sw 1003;
                }
                continue :sw 1010;
            },
            1017 => {
                if ((table_entry >> 28) != 0) continue :sw 1018 else continue :sw 1020;
            },
            1018 => {
                redir_top = (table_entry >> 8) & 65535;
                redir_mask = (@as(u32, 1) << @intCast((table_entry >> 4) & 15)) -% 1;
                continue :sw 1022;
            },
            1020 => {
                if ((table_entry >> 27) != 0) {
                    status = error_bad_huffman_code;
                    continue :sw 1001;
                } else {
                    status = error_internal_error_inconsistent_huffman_decoder_state;
                    continue :sw 1001;
                }
                continue :sw 1010;
            },
            1021 => {
                if ((table_entry >> 31) != 0) continue :sw 1023 else continue :sw 1025;
            },
            1022 => {
                table_entry = self.buffers.huffs[0][@as(usize, @intCast((redir_top +% (v_bits & redir_mask)) & 1023))];
                table_entry_n_bits = table_entry & 15;
                if (n_bits >= table_entry_n_bits) {
                    v_bits >>= @intCast(table_entry_n_bits);
                    n_bits -%= table_entry_n_bits;
                    continue :sw 1021;
                }
                resume_point = 3;
                continue :sw 3;
            },
            1023 => {
                self.buffers.s_decode_huffman_slow.scratch = @as(u64, @as(u8, @truncate(table_entry >> 8)));
                resume_point = 4;
                continue :sw 4;
            },
            1025 => {
                if ((table_entry >> 30) != 0) {} else if ((table_entry >> 29) != 0) {
                    self.state.end_of_block = true;
                    continue :sw 1003;
                } else if ((table_entry >> 28) != 0) {
                    status = error_internal_error_inconsistent_huffman_decoder_state;
                    continue :sw 1001;
                } else if ((table_entry >> 27) != 0) {
                    status = error_bad_huffman_code;
                    continue :sw 1001;
                } else {
                    status = error_internal_error_inconsistent_huffman_decoder_state;
                    continue :sw 1001;
                }
                continue :sw 1010;
            },
            1028 => {
                v_length = (((v_length +% 253) +% (v_bits & (low_bits_mask__u32[@intCast(table_entry_n_bits)]))) & 255) +% 3;
                v_bits >>= @intCast(table_entry_n_bits);
                n_bits -%= table_entry_n_bits;
                continue :sw 1032;
            },
            1029 => {
                if (n_bits < table_entry_n_bits) continue :sw 1030 else continue :sw 1028;
            },
            1030 => {
                resume_point = 5;
                continue :sw 5;
            },
            1031 => {
                if ((table_entry >> 28) == 1) continue :sw 1033 else continue :sw 1034;
            },
            1032 => {
                table_entry = self.buffers.huffs[1][@as(usize, @intCast(v_bits & dmask))];
                table_entry_n_bits = table_entry & 15;
                if (n_bits >= table_entry_n_bits) {
                    v_bits >>= @intCast(table_entry_n_bits);
                    n_bits -%= table_entry_n_bits;
                    continue :sw 1031;
                }
                resume_point = 6;
                continue :sw 6;
            },
            1033 => {
                redir_top = (table_entry >> 8) & 65535;
                redir_mask = (@as(u32, 1) << @intCast((table_entry >> 4) & 15)) -% 1;
                continue :sw 1036;
            },
            1034 => {
                if ((table_entry >> 24) != 64) {
                    if ((table_entry >> 24) == 8) {
                        status = error_bad_huffman_code;
                        continue :sw 1001;
                    }
                    status = error_internal_error_inconsistent_huffman_decoder_state;
                    continue :sw 1001;
                }
                dist_minus_1 = (table_entry >> 8) & 32767;
                table_entry_n_bits = (table_entry >> 4) & 15;
                if (table_entry_n_bits > 0) continue :sw 1040 else continue :sw 1043;
            },
            1036 => {
                table_entry = self.buffers.huffs[1][@as(usize, @intCast((redir_top +% (v_bits & redir_mask)) & 1023))];
                table_entry_n_bits = table_entry & 15;
                if (n_bits >= table_entry_n_bits) {
                    v_bits >>= @intCast(table_entry_n_bits);
                    n_bits -%= table_entry_n_bits;
                    continue :sw 1034;
                }
                resume_point = 7;
                continue :sw 7;
            },
            1039 => {
                dist_minus_1 = (dist_minus_1 +% (v_bits & (low_bits_mask__u32[@intCast(table_entry_n_bits)]))) & 32767;
                v_bits >>= @intCast(table_entry_n_bits);
                n_bits -%= table_entry_n_bits;
                continue :sw 1043;
            },
            1040 => {
                if (n_bits < table_entry_n_bits) continue :sw 1041 else continue :sw 1039;
            },
            1041 => {
                resume_point = 8;
                continue :sw 8;
            },
            1043 => {
                if ((@as(u64, dist_minus_1 +% 1)) > (byteDistance(dst_ptr, dst_base))) continue :sw 1044 else continue :sw 1045;
            },
            1044 => {
                hdist = @as(u32, @truncate((@as(u64, dist_minus_1 +% 1)) -% (byteDistance(dst_ptr, dst_base))));
                if (hdist < v_length) {
                    hlen = hdist;
                } else {
                    hlen = v_length;
                }
                hdist +%= @as(u32, @truncate(self.state.transformed_history_count -% (if (dst != null) dst.?.meta.pos else 0)));
                if (self.state.history_index < hdist) {
                    status = error_bad_distance;
                    continue :sw 1001;
                }
                n_copied = privIoWriterLimitedCopyU32FromSlice(&dst_ptr, dst_end, hlen, self.buffers.history[@as(usize, @intCast((self.state.history_index -% hdist) & 32767))..33025]);
                if (n_copied < hlen) continue :sw 1046 else continue :sw 1047;
            },
            1045 => {
                n_copied = privIoWriterLimitedCopyU32FromHistory(&dst_ptr, dst_base, dst_end, v_length, dist_minus_1 +% 1);
                if (v_length <= n_copied) {
                    continue :sw 1004;
                }
                v_length -%= n_copied;
                status = Status.suspension_short_write;
                resume_point = 10;
                continue :sw 1008;
            },
            1046 => {
                v_length -%= n_copied;
                status = Status.suspension_short_write;
                resume_point = 9;
                continue :sw 1008;
            },
            1047 => {
                v_length -%= hlen;
                if (v_length == 0) {
                    continue :sw 1004;
                }
                continue :sw 1045;
            },
            1048 => {
                self.state.p_decode_huffman_slow = 0;
                continue :sw 1001;
            },
            else => unreachable,
        }
    }
};
