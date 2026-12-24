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
const makeOptionalU63 = base.makeOptionalU63;
const makeRangeIiU64 = base.makeRangeIiU64;
const peekU32BE = base.peekU32BE;
const pokeU8 = base.pokeU8;
const privSliceU8CopyFromSlice = base.privSliceU8CopyFromSlice;
const statusReprEql = base.statusReprEql;

pub const error_bad_huffman_code_over_subscribed: Status = .{ .repr = "#bzip2: bad Huffman code (over-subscribed)" };
pub const error_bad_huffman_code_under_subscribed: Status = .{ .repr = "#bzip2: bad Huffman code (under-subscribed)" };
pub const error_bad_block_header: Status = .{ .repr = "#bzip2: bad block header" };
pub const error_bad_block_length: Status = .{ .repr = "#bzip2: bad block length" };
pub const error_bad_checksum: Status = .{ .repr = "#bzip2: bad checksum" };
pub const error_bad_header: Status = .{ .repr = "#bzip2: bad header" };
pub const error_bad_number_of_sections: Status = .{ .repr = "#bzip2: bad number of sections" };
pub const error_truncated_input: Status = .{ .repr = "#bzip2: truncated input" };
pub const error_unsupported_block_randomization: Status = .{ .repr = "#bzip2: unsupported block randomization" };
pub const error_internal_error_inconsistent_huffman_decoder_state: Status = .{ .repr = "#bzip2: internal error: inconsistent Huffman decoder state" };
pub const DECODER_DST_HISTORY_RETAIN_LENGTH_MAX_INCL_WORST_CASE = 0;
pub const DECODER_WORKBUF_LEN_MAX_INCL_WORST_CASE = 0;
const CLAMP_NO_MORE_THAN_5: [8]u8 = .{ 0, 1, 2, 3, 4, 5, 5, 5 };
const REV_CRC32_TABLE: [256]u32 = .{
    0,          79764919,   159529838,  222504665,  319059676,  398814059,  445009330,  507990021,  638119352,  583659535,  797628118,  726387553,  890018660,  835552979,  1015980042, 944750013,
    1276238704, 1221641927, 1167319070, 1095957929, 1595256236, 1540665371, 1452775106, 1381403509, 1780037320, 1859660671, 1671105958, 1733955601, 2031960084, 2111593891, 1889500026, 1952343757,
    2552477408, 2632100695, 2443283854, 2506133561, 2334638140, 2414271883, 2191915858, 2254759653, 3190512472, 3135915759, 3081330742, 3009969537, 2905550212, 2850959411, 2762807018, 2691435357,
    3560074640, 3505614887, 3719321342, 3648080713, 3342211916, 3287746299, 3467911202, 3396681109, 4063920168, 4143685023, 4223187782, 4286162673, 3779000052, 3858754371, 3904687514, 3967668269,
    881225847,  809987520,  1023691545, 969234094,  662832811,  591600412,  771767749,  717299826,  311336399,  374308984,  453813921,  533576470,  25881363,   88864420,   134795389,  214552010,
    2023205639, 2086057648, 1897238633, 1976864222, 1804852699, 1867694188, 1645340341, 1724971778, 1587496639, 1516133128, 1461550545, 1406951526, 1302016099, 1230646740, 1142491917, 1087903418,
    2896545431, 2825181984, 2770861561, 2716262478, 3215044683, 3143675388, 3055782693, 3001194130, 2326604591, 2389456536, 2200899649, 2280525302, 2578013683, 2640855108, 2418763421, 2498394922,
    3769900519, 3832873040, 3912640137, 3992402750, 4088425275, 4151408268, 4197601365, 4277358050, 3334271071, 3263032808, 3476998961, 3422541446, 3585640067, 3514407732, 3694837229, 3640369242,
    1762451694, 1842216281, 1619975040, 1682949687, 2047383090, 2127137669, 1938468188, 2001449195, 1325665622, 1271206113, 1183200824, 1111960463, 1543535498, 1489069629, 1434599652, 1363369299,
    622672798,  568075817,  748617968,  677256519,  907627842,  853037301,  1067152940, 995781531,  51762726,   131386257,  177728840,  240578815,  269590778,  349224269,  429104020,  491947555,
    4046411278, 4126034873, 4172115296, 4234965207, 3794477266, 3874110821, 3953728444, 4016571915, 3609705398, 3555108353, 3735388376, 3664026991, 3290680682, 3236090077, 3449943556, 3378572211,
    3174993278, 3120533705, 3032266256, 2961025959, 2923101090, 2868635157, 2813903052, 2742672763, 2604032198, 2683796849, 2461293480, 2524268063, 2284983834, 2364738477, 2175806836, 2238787779,
    1569362073, 1498123566, 1409854455, 1355396672, 1317987909, 1246755826, 1192025387, 1137557660, 2072149281, 2135122070, 1912620623, 1992383480, 1753615357, 1816598090, 1627664531, 1707420964,
    295390185,  358241886,  404320391,  483945776,  43990325,   106832002,  186451547,  266083308,  932423249,  861060070,  1041341759, 986742920,  613929101,  542559546,  756411363,  701822548,
    3316196985, 3244833742, 3425377559, 3370778784, 3601682597, 3530312978, 3744426955, 3689838204, 3819031489, 3881883254, 3928223919, 4007849240, 4037393693, 4100235434, 4180117107, 4259748804,
    2310601993, 2373574846, 2151335527, 2231098320, 2596047829, 2659030626, 2470359227, 2550115596, 2947551409, 2876312838, 2788305887, 2733848168, 3165939309, 3094707162, 3040238851, 2985771188,
};

pub const Decoder = struct {
    state: struct {
        magic: u32 = 0,
        active_coroutine: u32 = 0,
        bits: u32 = 0,
        n_bits: u32 = 0,
        max_incl_block_size: u32 = 0,
        block_size: u32 = 0,
        decode_huffman_finished: bool = false,
        decode_huffman_which: u8 = 0,
        decode_huffman_ticks: u32 = 0,
        decode_huffman_section: u32 = 0,
        decode_huffman_run_shift: u32 = 0,
        flush_pointer: u32 = 0,
        flush_repeat_count: u32 = 0,
        flush_prev: u8 = 0,
        ignore_checksum: bool = false,
        final_checksum_have: u32 = 0,
        block_checksum_have: u32 = 0,
        block_checksum_want: u32 = 0,
        original_pointer: u32 = 0,
        num_symbols: u32 = 0,
        num_huffman_codes: u32 = 0,
        num_sections: u32 = 0,
        code_lengths_bitmask: u32 = 0,
        p_transform_io: u32 = 0,
        p_do_transform_io: u32 = 0,
        p_prepare_block: u32 = 0,
        p_read_code_lengths: u32 = 0,
        p_flush_slow: u32 = 0,
        p_decode_huffman_slow: u32 = 0,
    } = .{},
    buffers: struct {
        scratch: u32 = 0,
        letter_counts: [256]u32 = @splat(0),
        presence: [256]u8 = @splat(0),
        mtft: [256]u8 = @splat(0),
        huffman_selectors: [32768]u8 = @splat(0),
        huffman_trees: [6][257][2]u16 = std.mem.zeroes([6][257][2]u16),
        huffman_tables: [6][256]u16 = @splat(@splat(0)),
        bwt: [1048576]u32 = @splat(0),
        s_do_transform_io: struct {
            i: u32 = 0,
            tag: u64 = 0,
            final_checksum_want: u32 = 0,
        } = .{},
        s_prepare_block: struct {
            i: u32 = 0,
            selector: u32 = 0,
        } = .{},
        s_read_code_lengths: struct {
            i: u32 = 0,
            code_length: u32 = 0,
        } = .{},
        s_flush_slow: struct {
            flush_pointer: u32 = 0,
            flush_repeat_count: u32 = 0,
            flush_prev: u8 = 0,
            block_checksum_have: u32 = 0,
            block_size: u32 = 0,
            v_curr: u8 = 0,
            scratch: u64 = 0,
        } = .{},
        s_decode_huffman_slow: struct {
            node_index: u32 = 0,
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
        return makeRangeIiU64(0, 0);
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
        _ = workbuf;
        var t_0: u8 = 0;
        var t_1: u8 = 0;
        var t_2: u8 = 0;
        var t_3: u8 = 0;
        var t_4: u8 = 0;
        var t_5: u8 = 0;
        var status: Status = Status.ok;
        var c8: u8 = 0;
        var i: u32 = 0;
        var tag: u64 = 0;
        var v_status: Status = Status.ok;
        var final_checksum_want: u32 = 0;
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
            i = self.buffers.s_do_transform_io.i;
            tag = self.buffers.s_do_transform_io.tag;
            final_checksum_want = self.buffers.s_do_transform_io.final_checksum_want;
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
                if (@as(u32, c8) != 66) {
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
                if (@as(u32, c8) != 90) {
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
                if (@as(u32, c8) != 104) {
                    status = error_bad_header;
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
                c8 = t_3;
                if ((@as(u32, c8) < 49) or (57 < @as(u32, c8))) {
                    status = error_bad_header;
                    continue :sw 1002;
                }
                self.state.max_incl_block_size = (@as(u32, @as(u8, @truncate(@as(u32, c8) -% 48)))) *% 100000;
                continue :sw 1004;
            },
            5 => {
                if (src_ptr == src_end) {
                    status = Status.suspension_short_read;
                    continue :sw 1001;
                }
                t_4 = src_ptr[0];
                src_ptr += 1;
                c8 = t_4;
                self.state.bits = (@as(u32, c8)) << 24;
                self.state.n_bits = 8;
                continue :sw 1009;
            },
            6 => {
                status = self.prepareBlock(src);
                src_ptr = src.data.ptr + src.meta.ri;
                if (!status.isOk()) {
                    continue :sw 1001;
                }
                self.state.block_size = 0;
                self.state.decode_huffman_finished = false;
                self.state.decode_huffman_which = CLAMP_NO_MORE_THAN_5[@as(usize, @intCast(@as(u8, @truncate(@as(u32, self.buffers.huffman_selectors[0]) & 7))))];
                self.state.decode_huffman_ticks = 50;
                self.state.decode_huffman_section = 0;
                self.state.decode_huffman_run_shift = 0;
                continue :sw 1011;
            },
            7 => {
                status = self.decodeHuffmanSlow(src);
                src_ptr = src.data.ptr + src.meta.ri;
                if (!status.isOk()) {
                    continue :sw 1001;
                }
                continue :sw 1011;
            },
            8 => {
                status = self.flushSlow(dst);
                if (!status.isOk()) {
                    continue :sw 1001;
                }
                continue :sw 1014;
            },
            9 => {
                if (src_ptr == src_end) {
                    status = Status.suspension_short_read;
                    continue :sw 1001;
                }
                t_5 = src_ptr[0];
                src_ptr += 1;
                c8 = t_5;
                self.state.bits = (@as(u32, c8)) << 24;
                self.state.n_bits = 8;
                continue :sw 1020;
            },
            1001 => {
                self.state.p_do_transform_io = if (status.isSuspension()) resume_point else 0;
                self.buffers.s_do_transform_io.i = i;
                self.buffers.s_do_transform_io.tag = tag;
                self.buffers.s_do_transform_io.final_checksum_want = final_checksum_want;
                continue :sw 1002;
            },
            1002 => {
                src.meta.ri = byteDistance(src_ptr, src.data.ptr);
                return status;
            },
            1003 => {
                final_checksum_want = 0;
                i = 0;
                continue :sw 1017;
            },
            1004 => {
                tag = 0;
                i = 0;
                continue :sw 1006;
            },
            1005 => {
                if (tag == 25779555029136) {
                    continue :sw 1003;
                } else if (tag != 54156738319193) {
                    status = error_bad_block_header;
                    continue :sw 1002;
                }
                src.meta.ri = byteDistance(src_ptr, src.data.ptr);
                resume_point = 6;
                continue :sw 6;
            },
            1006 => {
                if (i < 48) continue :sw 1007 else continue :sw 1005;
            },
            1007 => {
                if (self.state.n_bits <= 0) continue :sw 1008 else continue :sw 1009;
            },
            1008 => {
                resume_point = 5;
                continue :sw 5;
            },
            1009 => {
                tag <<= 1;
                tag |= @as(u64, self.state.bits >> 31);
                self.state.bits <<= 1;
                self.state.n_bits -%= 1;
                i +%= 1;
                continue :sw 1006;
            },
            1010 => {
                self.invertBwt();
                self.state.block_checksum_have = 4294967295;
                if (self.state.original_pointer >= self.state.block_size) {
                    status = error_bad_block_length;
                    continue :sw 1002;
                }
                self.state.flush_pointer = self.buffers.bwt[@intCast(self.state.original_pointer)] >> 12;
                self.state.flush_repeat_count = 0;
                self.state.flush_prev = 0;
                continue :sw 1014;
            },
            1011 => {
                if (!self.state.decode_huffman_finished) continue :sw 1012 else continue :sw 1010;
            },
            1012 => {
                src.meta.ri = byteDistance(src_ptr, src.data.ptr);
                v_status = self.decodeHuffmanFast(src);
                src_ptr = src.data.ptr + src.meta.ri;
                if (v_status.isError()) {
                    status = v_status;
                    continue :sw 1002;
                } else if (self.state.decode_huffman_finished) {
                    continue :sw 1010;
                }
                src.meta.ri = byteDistance(src_ptr, src.data.ptr);
                resume_point = 7;
                continue :sw 7;
            },
            1013 => {
                self.state.block_checksum_have ^= 4294967295;
                if (!self.state.ignore_checksum and (self.state.block_checksum_have != self.state.block_checksum_want)) {
                    status = error_bad_checksum;
                    continue :sw 1002;
                }
                self.state.final_checksum_have = self.state.block_checksum_have ^ ((self.state.final_checksum_have >> 31) | (self.state.final_checksum_have << 1));
                continue :sw 1004;
            },
            1014 => {
                if (self.state.block_size > 0) continue :sw 1015 else continue :sw 1013;
            },
            1015 => {
                self.flushFast(dst);
                if (self.state.block_size <= 0) {
                    continue :sw 1013;
                }
                resume_point = 8;
                continue :sw 8;
            },
            1016 => {
                if (!self.state.ignore_checksum and (self.state.final_checksum_have != final_checksum_want)) {
                    status = error_bad_checksum;
                    continue :sw 1002;
                }
                self.state.p_do_transform_io = 0;
                continue :sw 1002;
            },
            1017 => {
                if (i < 32) continue :sw 1018 else continue :sw 1016;
            },
            1018 => {
                if (self.state.n_bits <= 0) continue :sw 1019 else continue :sw 1020;
            },
            1019 => {
                resume_point = 9;
                continue :sw 9;
            },
            1020 => {
                final_checksum_want <<= 1;
                final_checksum_want |= self.state.bits >> 31;
                self.state.bits <<= 1;
                self.state.n_bits -%= 1;
                i +%= 1;
                continue :sw 1017;
            },
            else => unreachable,
        }
    }

    fn prepareBlock(self: *Decoder, src: *IoBuffer) Status {
        var t_0: u8 = 0;
        var t_1: u8 = 0;
        var t_2: u8 = 0;
        var t_3: u8 = 0;
        var t_4: u8 = 0;
        var t_5: u8 = 0;
        var t_6: u8 = 0;
        var t_7: u8 = 0;
        var status: Status = Status.ok;
        var c8: u8 = 0;
        var i: u32 = 0;
        var j: u32 = 0;
        var selector: u32 = 0;
        var sel_ff: u32 = 0;
        var movee: u8 = 0;
        var v_status: Status = Status.ok;
        var src_ptr: [*]const u8 = emptyConstPtr(u8);
        var src_base: [*]const u8 = emptyConstPtr(u8);
        var src_start: [*]const u8 = emptyConstPtr(u8);
        var src_end: [*]const u8 = emptyConstPtr(u8);
        src_base = src.data.ptr;
        src_start = src_base + src.meta.ri;
        src_ptr = src_start;
        src_end = src_base + src.meta.wi;
        var resume_point: u32 = self.state.p_prepare_block;
        if (resume_point != 0) {
            i = self.buffers.s_prepare_block.i;
            selector = self.buffers.s_prepare_block.selector;
        }
        sw: switch (resume_point) {
            0 => {
                self.state.block_checksum_want = 0;
                i = 0;
                continue :sw 1002;
            },
            1 => {
                if (src_ptr == src_end) {
                    status = Status.suspension_short_read;
                    continue :sw 1006;
                }
                t_0 = src_ptr[0];
                src_ptr += 1;
                c8 = t_0;
                self.state.bits = (@as(u32, c8)) << 24;
                self.state.n_bits = 8;
                continue :sw 1005;
            },
            2 => {
                if (src_ptr == src_end) {
                    status = Status.suspension_short_read;
                    continue :sw 1006;
                }
                t_1 = src_ptr[0];
                src_ptr += 1;
                c8 = t_1;
                self.state.bits = (@as(u32, c8)) << 24;
                self.state.n_bits = 8;
                continue :sw 1008;
            },
            3 => {
                if (src_ptr == src_end) {
                    status = Status.suspension_short_read;
                    continue :sw 1006;
                }
                t_2 = src_ptr[0];
                src_ptr += 1;
                c8 = t_2;
                self.state.bits = (@as(u32, c8)) << 24;
                self.state.n_bits = 8;
                continue :sw 1014;
            },
            4 => {
                if (src_ptr == src_end) {
                    status = Status.suspension_short_read;
                    continue :sw 1006;
                }
                t_3 = src_ptr[0];
                src_ptr += 1;
                c8 = t_3;
                self.state.bits = (@as(u32, c8)) << 24;
                self.state.n_bits = 8;
                continue :sw 1019;
            },
            5 => {
                if (src_ptr == src_end) {
                    status = Status.suspension_short_read;
                    continue :sw 1006;
                }
                t_4 = src_ptr[0];
                src_ptr += 1;
                c8 = t_4;
                self.state.bits = (@as(u32, c8)) << 24;
                self.state.n_bits = 8;
                continue :sw 1026;
            },
            6 => {
                if (src_ptr == src_end) {
                    status = Status.suspension_short_read;
                    continue :sw 1006;
                }
                t_5 = src_ptr[0];
                src_ptr += 1;
                c8 = t_5;
                self.state.bits = (@as(u32, c8)) << 24;
                self.state.n_bits = 8;
                continue :sw 1031;
            },
            7 => {
                if (src_ptr == src_end) {
                    status = Status.suspension_short_read;
                    continue :sw 1006;
                }
                t_6 = src_ptr[0];
                src_ptr += 1;
                c8 = t_6;
                self.state.bits = (@as(u32, c8)) << 24;
                self.state.n_bits = 8;
                continue :sw 1036;
            },
            8 => {
                if (src_ptr == src_end) {
                    status = Status.suspension_short_read;
                    continue :sw 1006;
                }
                t_7 = src_ptr[0];
                src_ptr += 1;
                c8 = t_7;
                self.state.bits = (@as(u32, c8)) << 24;
                self.state.n_bits = 8;
                continue :sw 1043;
            },
            9 => {
                status = self.readCodeLengths(src);
                src_ptr = src.data.ptr + src.meta.ri;
                if (!status.isOk()) {
                    continue :sw 1006;
                }
                v_status = self.buildHuffmanTree(i);
                if (v_status.isError()) {
                    status = v_status;
                    continue :sw 1009;
                }
                self.buildHuffmanTable(i);
                i +%= 1;
                continue :sw 1045;
            },
            1001 => {
                if (self.state.n_bits <= 0) continue :sw 1007 else continue :sw 1008;
            },
            1002 => {
                if (i < 32) continue :sw 1003 else continue :sw 1001;
            },
            1003 => {
                if (self.state.n_bits <= 0) continue :sw 1004 else continue :sw 1005;
            },
            1004 => {
                resume_point = 1;
                continue :sw 1;
            },
            1005 => {
                self.state.block_checksum_want <<= 1;
                self.state.block_checksum_want |= self.state.bits >> 31;
                self.state.bits <<= 1;
                self.state.n_bits -%= 1;
                i +%= 1;
                continue :sw 1002;
            },
            1006 => {
                self.state.p_prepare_block = if (status.isSuspension()) resume_point else 0;
                self.buffers.s_prepare_block.i = i;
                self.buffers.s_prepare_block.selector = selector;
                continue :sw 1009;
            },
            1007 => {
                resume_point = 2;
                continue :sw 2;
            },
            1008 => {
                if ((self.state.bits >> 31) != 0) {
                    status = error_unsupported_block_randomization;
                    continue :sw 1009;
                }
                self.state.bits <<= 1;
                self.state.n_bits -%= 1;
                self.state.original_pointer = 0;
                i = 0;
                continue :sw 1011;
            },
            1009 => {
                src.meta.ri = byteDistance(src_ptr, src.data.ptr);
                return status;
            },
            1010 => {
                i = 0;
                while (i < 256) {
                    self.buffers.presence[@intCast(i)] = 0;
                    i +%= 1;
                }
                i = 0;
                continue :sw 1016;
            },
            1011 => {
                if (i < 24) continue :sw 1012 else continue :sw 1010;
            },
            1012 => {
                if (self.state.n_bits <= 0) continue :sw 1013 else continue :sw 1014;
            },
            1013 => {
                resume_point = 3;
                continue :sw 3;
            },
            1014 => {
                self.state.original_pointer <<= 1;
                self.state.original_pointer |= self.state.bits >> 31;
                self.state.bits <<= 1;
                self.state.n_bits -%= 1;
                i +%= 1;
                continue :sw 1011;
            },
            1015 => {
                self.buffers.scratch = 0;
                i = 0;
                continue :sw 1021;
            },
            1016 => {
                if (i < 256) continue :sw 1017 else continue :sw 1015;
            },
            1017 => {
                if (self.state.n_bits <= 0) continue :sw 1018 else continue :sw 1019;
            },
            1018 => {
                resume_point = 4;
                continue :sw 4;
            },
            1019 => {
                if ((self.state.bits >> 31) != 0) {
                    self.buffers.presence[@intCast(i)] = 1;
                }
                self.state.bits <<= 1;
                self.state.n_bits -%= 1;
                i +%= 16;
                continue :sw 1016;
            },
            1020 => {
                if ((self.buffers.scratch < 1) or (256 < self.buffers.scratch)) {
                    status = error_bad_block_header;
                    continue :sw 1009;
                }
                self.state.num_symbols = self.buffers.scratch +% 2;
                self.buffers.scratch = 0;
                i = 0;
                continue :sw 1028;
            },
            1021 => {
                if (i < 256) continue :sw 1022 else continue :sw 1020;
            },
            1022 => {
                if (@as(u32, self.buffers.presence[@intCast(i)]) == 0) {
                    i +%= 16;
                    continue :sw 1021;
                }
                continue :sw 1024;
            },
            1024 => {
                if (self.state.n_bits <= 0) continue :sw 1025 else continue :sw 1026;
            },
            1025 => {
                resume_point = 5;
                continue :sw 5;
            },
            1026 => {
                self.buffers.scratch +%= self.state.bits >> 31;
                self.buffers.presence[@as(usize, @intCast(i & 255))] = @as(u8, @truncate(self.state.bits >> 31));
                self.state.bits <<= 1;
                self.state.n_bits -%= 1;
                i +%= 1;
                if ((i & 15) == 0) {
                    continue :sw 1021;
                }
                continue :sw 1024;
            },
            1027 => {
                if ((self.buffers.scratch < 2) or (6 < self.buffers.scratch)) {
                    status = error_bad_block_header;
                    continue :sw 1009;
                }
                self.state.num_huffman_codes = self.buffers.scratch;
                self.buffers.scratch = 0;
                i = 0;
                continue :sw 1033;
            },
            1028 => {
                if (i < 3) continue :sw 1029 else continue :sw 1027;
            },
            1029 => {
                if (self.state.n_bits <= 0) continue :sw 1030 else continue :sw 1031;
            },
            1030 => {
                resume_point = 6;
                continue :sw 6;
            },
            1031 => {
                self.buffers.scratch <<= 1;
                self.buffers.scratch |= self.state.bits >> 31;
                self.state.bits <<= 1;
                self.state.n_bits -%= 1;
                i +%= 1;
                continue :sw 1028;
            },
            1032 => {
                if ((self.buffers.scratch < 1) or (18001 < self.buffers.scratch)) {
                    status = error_bad_block_header;
                    continue :sw 1009;
                }
                self.state.num_sections = self.buffers.scratch;
                i = 0;
                while (i < self.state.num_huffman_codes) {
                    self.buffers.mtft[@intCast(i)] = @as(u8, @truncate(i));
                    i +%= 1;
                }
                i = 0;
                continue :sw 1038;
            },
            1033 => {
                if (i < 15) continue :sw 1034 else continue :sw 1032;
            },
            1034 => {
                if (self.state.n_bits <= 0) continue :sw 1035 else continue :sw 1036;
            },
            1035 => {
                resume_point = 7;
                continue :sw 7;
            },
            1036 => {
                self.buffers.scratch <<= 1;
                self.buffers.scratch |= self.state.bits >> 31;
                self.state.bits <<= 1;
                self.state.n_bits -%= 1;
                i +%= 1;
                continue :sw 1033;
            },
            1037 => {
                i = 0;
                continue :sw 1045;
            },
            1038 => {
                if (i < self.state.num_sections) continue :sw 1039 else continue :sw 1037;
            },
            1039 => {
                selector = 0;
                continue :sw 1041;
            },
            1040 => {
                if (selector == 0) {
                    self.buffers.huffman_selectors[@intCast(i)] = self.buffers.mtft[0];
                } else {
                    sel_ff = selector & 255;
                    movee = self.buffers.mtft[@intCast(sel_ff)];
                    _ = privSliceU8CopyFromSlice(self.buffers.mtft[1..@as(usize, @intCast(1 +% sel_ff))], self.buffers.mtft[0..@as(usize, @intCast(sel_ff))]);
                    self.buffers.mtft[0] = movee;
                    self.buffers.huffman_selectors[@intCast(i)] = movee;
                }
                i +%= 1;
                continue :sw 1038;
            },
            1041 => {
                if (self.state.n_bits <= 0) continue :sw 1042 else continue :sw 1043;
            },
            1042 => {
                resume_point = 8;
                continue :sw 8;
            },
            1043 => {
                if ((self.state.bits >> 31) == 0) {
                    self.state.bits <<= 1;
                    self.state.n_bits -%= 1;
                    continue :sw 1040;
                }
                self.state.bits <<= 1;
                self.state.n_bits -%= 1;
                selector +%= 1;
                if (selector >= self.state.num_huffman_codes) {
                    status = error_bad_block_header;
                    continue :sw 1009;
                }
                continue :sw 1041;
            },
            1044 => {
                i = 0;
                j = 0;
                while (i < 256) {
                    if (@as(u32, self.buffers.presence[@intCast(i)]) != 0) {
                        self.buffers.mtft[@as(usize, @intCast(j & 255))] = @as(u8, @truncate(i));
                        j +%= 1;
                    }
                    i +%= 1;
                }
                i = 0;
                while (i < 256) {
                    self.buffers.letter_counts[@intCast(i)] = 0;
                    i +%= 1;
                }
                self.state.p_prepare_block = 0;
                continue :sw 1009;
            },
            1045 => {
                if (i < self.state.num_huffman_codes) continue :sw 1046 else continue :sw 1044;
            },
            1046 => {
                src.meta.ri = byteDistance(src_ptr, src.data.ptr);
                resume_point = 9;
                continue :sw 9;
            },
            else => unreachable,
        }
    }

    fn readCodeLengths(self: *Decoder, src: *IoBuffer) Status {
        var t_0: u8 = 0;
        var t_1: u8 = 0;
        var t_2: u8 = 0;
        var status: Status = Status.ok;
        var c8: u8 = 0;
        var i: u32 = 0;
        var code_length: u32 = 0;
        var src_ptr: [*]const u8 = emptyConstPtr(u8);
        var src_base: [*]const u8 = emptyConstPtr(u8);
        var src_start: [*]const u8 = emptyConstPtr(u8);
        var src_end: [*]const u8 = emptyConstPtr(u8);
        src_base = src.data.ptr;
        src_start = src_base + src.meta.ri;
        src_ptr = src_start;
        src_end = src_base + src.meta.wi;
        var resume_point: u32 = self.state.p_read_code_lengths;
        if (resume_point != 0) {
            i = self.buffers.s_read_code_lengths.i;
            code_length = self.buffers.s_read_code_lengths.code_length;
        }
        sw: switch (resume_point) {
            0 => {
                self.state.code_lengths_bitmask = 0;
                i = 0;
                continue :sw 1002;
            },
            1 => {
                if (src_ptr == src_end) {
                    status = Status.suspension_short_read;
                    continue :sw 1006;
                }
                t_0 = src_ptr[0];
                src_ptr += 1;
                c8 = t_0;
                self.state.bits = (@as(u32, c8)) << 24;
                self.state.n_bits = 8;
                continue :sw 1005;
            },
            2 => {
                if (src_ptr == src_end) {
                    status = Status.suspension_short_read;
                    continue :sw 1006;
                }
                t_1 = src_ptr[0];
                src_ptr += 1;
                c8 = t_1;
                self.state.bits = (@as(u32, c8)) << 24;
                self.state.n_bits = 8;
                continue :sw 1014;
            },
            3 => {
                if (src_ptr == src_end) {
                    status = Status.suspension_short_read;
                    continue :sw 1006;
                }
                t_2 = src_ptr[0];
                src_ptr += 1;
                c8 = t_2;
                self.state.bits = (@as(u32, c8)) << 24;
                self.state.n_bits = 8;
                continue :sw 1016;
            },
            1001 => {
                i = 0;
                continue :sw 1008;
            },
            1002 => {
                if (i < 5) continue :sw 1003 else continue :sw 1001;
            },
            1003 => {
                if (self.state.n_bits <= 0) continue :sw 1004 else continue :sw 1005;
            },
            1004 => {
                resume_point = 1;
                continue :sw 1;
            },
            1005 => {
                code_length <<= 1;
                code_length |= self.state.bits >> 31;
                self.state.bits <<= 1;
                self.state.n_bits -%= 1;
                i +%= 1;
                continue :sw 1002;
            },
            1006 => {
                self.state.p_read_code_lengths = if (status.isSuspension()) resume_point else 0;
                self.buffers.s_read_code_lengths.i = i;
                self.buffers.s_read_code_lengths.code_length = code_length;
                continue :sw 1012;
            },
            1008 => {
                if (i < self.state.num_symbols) continue :sw 1011 else continue :sw 1017;
            },
            1010 => {
                self.state.code_lengths_bitmask |= @as(u32, 1) << @intCast(code_length & 31);
                self.buffers.bwt[@intCast(i)] = code_length;
                i +%= 1;
                continue :sw 1008;
            },
            1011 => {
                if ((code_length < 1) or (20 < code_length)) {
                    status = error_bad_block_header;
                    continue :sw 1012;
                }
                if (self.state.n_bits <= 0) continue :sw 1013 else continue :sw 1014;
            },
            1012 => {
                src.meta.ri = byteDistance(src_ptr, src.data.ptr);
                return status;
            },
            1013 => {
                resume_point = 2;
                continue :sw 2;
            },
            1014 => {
                if ((self.state.bits >> 31) == 0) {
                    self.state.bits <<= 1;
                    self.state.n_bits -%= 1;
                    continue :sw 1010;
                }
                self.state.bits <<= 1;
                self.state.n_bits -%= 1;
                if (self.state.n_bits <= 0) continue :sw 1015 else continue :sw 1016;
            },
            1015 => {
                resume_point = 3;
                continue :sw 3;
            },
            1016 => {
                if ((self.state.bits >> 31) == 0) {
                    code_length +%= 1;
                } else {
                    code_length -%= 1;
                }
                self.state.bits <<= 1;
                self.state.n_bits -%= 1;
                continue :sw 1011;
            },
            1017 => {
                self.state.p_read_code_lengths = 0;
                continue :sw 1012;
            },
            else => unreachable,
        }
    }

    fn buildHuffmanTree(self: *Decoder, which: u32) Status {
        var code_length: u32 = 0;
        var symbol_index: u32 = 0;
        var num_branch_nodes: u32 = 0;
        var stack_height: u32 = 0;
        var stack_values: [21]u32 = @splat(0);
        var node_index: u32 = 0;
        var leaf_value: u16 = 0;
        self.buffers.huffman_trees[@intCast(which)][0][0] = 0;
        self.buffers.huffman_trees[@intCast(which)][0][1] = 0;
        num_branch_nodes = 1;
        stack_height = 1;
        stack_values[0] = 0;
        code_length = 1;
        while (code_length <= 20) {
            if ((self.state.code_lengths_bitmask & (@as(u32, 1) << @intCast(code_length))) == 0) {
                code_length +%= 1;
                continue;
            }
            symbol_index = 0;
            while (symbol_index < self.state.num_symbols) {
                if (self.buffers.bwt[@intCast(symbol_index)] != code_length) {
                    symbol_index +%= 1;
                    continue;
                }
                while (true) {
                    if (stack_height <= 0) {
                        return error_bad_huffman_code_over_subscribed;
                    } else if (stack_height >= code_length) {
                        break;
                    }
                    node_index = stack_values[@as(usize, @intCast(stack_height -% 1))];
                    if (@as(u32, self.buffers.huffman_trees[@intCast(which)][@intCast(node_index)][0]) == 0) {
                        self.buffers.huffman_trees[@intCast(which)][@intCast(node_index)][0] = @as(u16, @truncate(num_branch_nodes));
                    } else {
                        self.buffers.huffman_trees[@intCast(which)][@intCast(node_index)][1] = @as(u16, @truncate(num_branch_nodes));
                    }
                    if (num_branch_nodes >= 257) {
                        return error_bad_huffman_code_under_subscribed;
                    }
                    stack_values[@intCast(stack_height)] = num_branch_nodes;
                    self.buffers.huffman_trees[@intCast(which)][@intCast(num_branch_nodes)][0] = 0;
                    self.buffers.huffman_trees[@intCast(which)][@intCast(num_branch_nodes)][1] = 0;
                    num_branch_nodes +%= 1;
                    stack_height +%= 1;
                }
                node_index = stack_values[@as(usize, @intCast(stack_height -% 1))];
                if (symbol_index < 2) {
                    leaf_value = @as(u16, @truncate(769 +% symbol_index));
                } else if ((symbol_index +% 1) < self.state.num_symbols) {
                    leaf_value = @as(u16, @truncate(511 +% symbol_index));
                } else {
                    leaf_value = 768;
                }
                if (@as(u32, self.buffers.huffman_trees[@intCast(which)][@intCast(node_index)][0]) == 0) {
                    self.buffers.huffman_trees[@intCast(which)][@intCast(node_index)][0] = leaf_value;
                } else {
                    self.buffers.huffman_trees[@intCast(which)][@intCast(node_index)][1] = leaf_value;
                    stack_height -%= 1;
                    while (stack_height > 0) {
                        node_index = stack_values[@as(usize, @intCast(stack_height -% 1))];
                        if (@as(u32, self.buffers.huffman_trees[@intCast(which)][@intCast(node_index)][1]) == 0) {
                            break;
                        }
                        stack_height -%= 1;
                    }
                }
                symbol_index +%= 1;
            }
            code_length +%= 1;
        }
        if (stack_height != 0) {
            return error_bad_huffman_code_under_subscribed;
        }
        return Status.ok;
    }

    fn buildHuffmanTable(self: *Decoder, which: u32) void {
        var i: u32 = 0;
        var v_bits: u32 = 0;
        var n_bits: u16 = 0;
        var child: u16 = 0;
        while (i < 256) {
            v_bits = i << 24;
            n_bits = 0;
            child = 0;
            while ((@as(u32, child) < 257) and (@as(u32, n_bits) < 8)) {
                child = self.buffers.huffman_trees[@intCast(which)][@intCast(child)][@as(usize, @intCast(v_bits >> 31))];
                v_bits <<= 1;
                n_bits +%= 1;
            }
            self.buffers.huffman_tables[@intCast(which)][@intCast(i)] = @as(u16, @bitCast(@as(i16, @truncate(@as(i32, child) | @as(i32, @as(u16, @bitCast(@as(i16, @truncate(@as(i32, n_bits) << 12)))))))));
            i +%= 1;
        }
        return;
    }

    fn invertBwt(self: *Decoder) void {
        var i: u32 = 0;
        var letter: u32 = 0;
        var sum: u32 = 0;
        var old_sum: u32 = 0;
        sum = 0;
        i = 0;
        while (i < 256) {
            old_sum = sum;
            sum +%= self.buffers.letter_counts[@intCast(i)];
            self.buffers.letter_counts[@intCast(i)] = old_sum;
            i +%= 1;
        }
        i = 0;
        while (i < self.state.block_size) {
            letter = self.buffers.bwt[@intCast(i)] & 255;
            self.buffers.bwt[@as(usize, @intCast(self.buffers.letter_counts[@intCast(letter)] & 1048575))] |= i << 12;
            self.buffers.letter_counts[@intCast(letter)] +%= 1;
            i +%= 1;
        }
        return;
    }

    fn flushFast(self: *Decoder, dst: *IoBuffer) void {
        var flush_pointer: u32 = 0;
        var flush_repeat_count: u32 = 0;
        var flush_prev: u8 = 0;
        var block_checksum_have: u32 = 0;
        var block_size: u32 = 0;
        var entry: u32 = 0;
        var v_curr: u8 = 0;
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
        flush_pointer = self.state.flush_pointer;
        flush_repeat_count = self.state.flush_repeat_count;
        flush_prev = self.state.flush_prev;
        block_checksum_have = self.state.block_checksum_have;
        block_size = self.state.block_size;
        while ((block_size > 0) and ((byteDistance(dst_end, dst_ptr)) >= 255)) {
            if (flush_repeat_count < 4) {
                entry = self.buffers.bwt[@intCast(flush_pointer)];
                v_curr = @as(u8, @truncate(entry));
                flush_pointer = entry >> 12;
                if (@as(i32, v_curr) == @as(i32, flush_prev)) {
                    flush_repeat_count +%= 1;
                } else {
                    flush_repeat_count = 1;
                }
                block_checksum_have = REV_CRC32_TABLE[@as(usize, @intCast(@as(u8, @bitCast(@as(i8, @truncate(@as(i32, @as(u8, @truncate(block_checksum_have >> 24))) ^ @as(i32, v_curr)))))))] ^ (block_checksum_have << 8);
                pokeU8(dst_ptr, v_curr);
                dst_ptr += 1;
                flush_prev = v_curr;
                block_size -%= 1;
            } else {
                entry = self.buffers.bwt[@intCast(flush_pointer)];
                v_curr = @as(u8, @truncate(entry));
                flush_pointer = entry >> 12;
                flush_repeat_count = @as(u32, v_curr);
                while (flush_repeat_count > 0) {
                    block_checksum_have = REV_CRC32_TABLE[@as(usize, @intCast(@as(u8, @bitCast(@as(i8, @truncate(@as(i32, @as(u8, @truncate(block_checksum_have >> 24))) ^ @as(i32, flush_prev)))))))] ^ (block_checksum_have << 8);
                    if ((byteDistance(dst_end, dst_ptr)) > 0) {
                        pokeU8(dst_ptr, flush_prev);
                        dst_ptr += 1;
                    }
                    flush_repeat_count -%= 1;
                }
                flush_repeat_count = 0;
                flush_prev = v_curr;
                block_size -%= 1;
            }
        }
        self.state.flush_pointer = flush_pointer;
        self.state.flush_repeat_count = flush_repeat_count;
        self.state.flush_prev = flush_prev;
        self.state.block_checksum_have = block_checksum_have;
        if (block_size <= 900000) {
            self.state.block_size = block_size;
        }
        dst.meta.wi = byteDistance(dst_ptr, dst.data.ptr);
        return;
    }

    fn flushSlow(self: *Decoder, dst: *IoBuffer) Status {
        var status: Status = Status.ok;
        var flush_pointer: u32 = 0;
        var flush_repeat_count: u32 = 0;
        var flush_prev: u8 = 0;
        var block_checksum_have: u32 = 0;
        var block_size: u32 = 0;
        var entry: u32 = 0;
        var v_curr: u8 = 0;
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
        var resume_point: u32 = self.state.p_flush_slow;
        if (resume_point != 0) {
            flush_pointer = self.buffers.s_flush_slow.flush_pointer;
            flush_repeat_count = self.buffers.s_flush_slow.flush_repeat_count;
            flush_prev = self.buffers.s_flush_slow.flush_prev;
            block_checksum_have = self.buffers.s_flush_slow.block_checksum_have;
            block_size = self.buffers.s_flush_slow.block_size;
            v_curr = self.buffers.s_flush_slow.v_curr;
        }
        sw: switch (resume_point) {
            0 => {
                flush_pointer = self.state.flush_pointer;
                flush_repeat_count = self.state.flush_repeat_count;
                flush_prev = self.state.flush_prev;
                block_checksum_have = self.state.block_checksum_have;
                block_size = self.state.block_size;
                continue :sw 1002;
            },
            1 => {
                if (dst_ptr == dst_end) {
                    status = Status.suspension_short_write;
                    continue :sw 1007;
                }
                dst_ptr[0] = @as(u8, @truncate(self.buffers.s_flush_slow.scratch));
                dst_ptr += 1;
                flush_prev = v_curr;
                block_size -%= 1;
                continue :sw 1002;
            },
            2 => {
                if (dst_ptr == dst_end) {
                    status = Status.suspension_short_write;
                    continue :sw 1007;
                }
                dst_ptr[0] = @as(u8, @truncate(self.buffers.s_flush_slow.scratch));
                dst_ptr += 1;
                flush_repeat_count -%= 1;
                continue :sw 1009;
            },
            1001 => {
                self.state.flush_pointer = flush_pointer;
                self.state.flush_repeat_count = flush_repeat_count;
                self.state.flush_prev = flush_prev;
                self.state.block_checksum_have = block_checksum_have;
                if (block_size <= 900000) {
                    self.state.block_size = block_size;
                }
                self.state.p_flush_slow = 0;
                continue :sw 1012;
            },
            1002 => {
                if ((block_size > 0) and !(self.state.p_flush_slow != 0)) continue :sw 1003 else continue :sw 1001;
            },
            1003 => {
                if (flush_repeat_count < 4) continue :sw 1004 else continue :sw 1006;
            },
            1004 => {
                entry = self.buffers.bwt[@intCast(flush_pointer)];
                v_curr = @as(u8, @truncate(entry));
                flush_pointer = entry >> 12;
                if (@as(i32, v_curr) == @as(i32, flush_prev)) {
                    flush_repeat_count +%= 1;
                } else {
                    flush_repeat_count = 1;
                }
                block_checksum_have = REV_CRC32_TABLE[@as(usize, @intCast(@as(u8, @bitCast(@as(i8, @truncate(@as(i32, @as(u8, @truncate(block_checksum_have >> 24))) ^ @as(i32, v_curr)))))))] ^ (block_checksum_have << 8);
                self.buffers.s_flush_slow.scratch = @as(u64, v_curr);
                resume_point = 1;
                continue :sw 1;
            },
            1006 => {
                entry = self.buffers.bwt[@intCast(flush_pointer)];
                v_curr = @as(u8, @truncate(entry));
                flush_pointer = entry >> 12;
                flush_repeat_count = @as(u32, v_curr);
                continue :sw 1009;
            },
            1007 => {
                self.state.p_flush_slow = if (status.isSuspension()) resume_point else 0;
                self.buffers.s_flush_slow.flush_pointer = flush_pointer;
                self.buffers.s_flush_slow.flush_repeat_count = flush_repeat_count;
                self.buffers.s_flush_slow.flush_prev = flush_prev;
                self.buffers.s_flush_slow.block_checksum_have = block_checksum_have;
                self.buffers.s_flush_slow.block_size = block_size;
                self.buffers.s_flush_slow.v_curr = v_curr;
                continue :sw 1012;
            },
            1008 => {
                flush_repeat_count = 0;
                flush_prev = v_curr;
                block_size -%= 1;
                continue :sw 1002;
            },
            1009 => {
                if (flush_repeat_count > 0) continue :sw 1010 else continue :sw 1008;
            },
            1010 => {
                block_checksum_have = REV_CRC32_TABLE[@as(usize, @intCast(@as(u8, @bitCast(@as(i8, @truncate(@as(i32, @as(u8, @truncate(block_checksum_have >> 24))) ^ @as(i32, flush_prev)))))))] ^ (block_checksum_have << 8);
                self.buffers.s_flush_slow.scratch = @as(u64, flush_prev);
                resume_point = 2;
                continue :sw 2;
            },
            1012 => {
                dst.meta.wi = byteDistance(dst_ptr, dst.data.ptr);
                return status;
            },
            else => unreachable,
        }
    }

    fn decodeHuffmanFast(self: *Decoder, src: *IoBuffer) Status {
        var status: Status = .{};
        var v_bits: u32 = 0;
        var n_bits: u32 = 0;
        var block_size: u32 = 0;
        var v_which: u8 = 0;
        var ticks: u32 = 0;
        var section: u32 = 0;
        var run_shift: u32 = 0;
        var table_entry: u16 = 0;
        var child: u16 = 0;
        var child_ff: u32 = 0;
        var i: u32 = 0;
        var j: u32 = 0;
        var output: u32 = 0;
        var run: u32 = 0;
        var mtft0: u32 = 0;
        var src_ptr: [*]const u8 = emptyConstPtr(u8);
        var src_base: [*]const u8 = emptyConstPtr(u8);
        var src_start: [*]const u8 = emptyConstPtr(u8);
        var src_end: [*]const u8 = emptyConstPtr(u8);
        sw: switch (@as(u32, 900)) {
            900 => {
                status = Status.ok;
                v_bits = 0;
                n_bits = 0;
                block_size = 0;
                v_which = 0;
                ticks = 0;
                section = 0;
                run_shift = 0;
                table_entry = 0;
                child = 0;
                child_ff = 0;
                i = 0;
                j = 0;
                output = 0;
                run = 0;
                mtft0 = 0;
                src_ptr = emptyConstPtr(u8);
                src_base = emptyConstPtr(u8);
                src_start = emptyConstPtr(u8);
                src_end = emptyConstPtr(u8);
                src_base = src.data.ptr;
                src_start = src_base + src.meta.ri;
                src_ptr = src_start;
                src_end = src_base + src.meta.wi;
                v_bits = self.state.bits;
                n_bits = self.state.n_bits;
                block_size = self.state.block_size;
                v_which = self.state.decode_huffman_which;
                ticks = self.state.decode_huffman_ticks;
                section = self.state.decode_huffman_section;
                run_shift = self.state.decode_huffman_run_shift;
                while ((byteDistance(src_end, src_ptr)) >= 4) {
                    if (ticks > 0) {
                        ticks -%= 1;
                    } else {
                        ticks = 49;
                        section +%= 1;
                        if (section >= self.state.num_sections) {
                            status = error_bad_number_of_sections;
                            continue :sw 1000;
                        }
                        v_which = CLAMP_NO_MORE_THAN_5[@as(usize, @intCast(@as(u8, @truncate(@as(u32, self.buffers.huffman_selectors[@as(usize, @intCast(section & 32767))]) & 7))))];
                    }
                    v_bits |= peekU32BE(src_ptr) >> @intCast(n_bits);
                    src_ptr += @as(usize, @intCast((31 -% n_bits) >> 3));
                    n_bits |= 24;
                    table_entry = self.buffers.huffman_tables[@intCast(v_which)][@as(usize, @intCast(v_bits >> 24))];
                    v_bits <<= @intCast(@as(i32, @as(u16, @bitCast(@as(i16, @truncate(@as(i32, table_entry) >> 12))))));
                    n_bits -%= @as(u32, @as(u16, @bitCast(@as(i16, @truncate(@as(i32, table_entry) >> 12)))));
                    child = @as(u16, @truncate(@as(u32, table_entry) & 1023));
                    while (@as(u32, child) < 257) {
                        child = self.buffers.huffman_trees[@intCast(v_which)][@intCast(child)][@as(usize, @intCast(v_bits >> 31))];
                        v_bits <<= 1;
                        if (n_bits <= 0) {
                            status = error_internal_error_inconsistent_huffman_decoder_state;
                            continue :sw 1000;
                        }
                        n_bits -%= 1;
                    }
                    if (@as(u32, child) < 768) {
                        child_ff = @as(u32, @as(u16, @truncate(@as(u32, child) & 255)));
                        output = @as(u32, self.buffers.mtft[@intCast(child_ff)]);
                        _ = privSliceU8CopyFromSlice(self.buffers.mtft[1..@as(usize, @intCast(1 +% child_ff))], self.buffers.mtft[0..@as(usize, @intCast(child_ff))]);
                        self.buffers.mtft[0] = @as(u8, @truncate(output));
                        self.buffers.letter_counts[@intCast(output)] +%= 1;
                        self.buffers.bwt[@intCast(block_size)] = output;
                        if (block_size >= self.state.max_incl_block_size) {
                            status = error_bad_block_length;
                            continue :sw 1000;
                        }
                        block_size +%= 1;
                        run_shift = 0;
                        continue;
                    } else if (@as(u32, child) == 768) {
                        self.state.decode_huffman_finished = true;
                        break;
                    }
                    if (run_shift >= 23) {
                        status = error_bad_block_length;
                        continue :sw 1000;
                    }
                    run = ((@as(u32, child)) & 3) << @intCast(run_shift);
                    run_shift +%= 1;
                    i = block_size;
                    j = run +% block_size;
                    if (j > self.state.max_incl_block_size) {
                        status = error_bad_block_length;
                        continue :sw 1000;
                    }
                    block_size = j;
                    mtft0 = @as(u32, self.buffers.mtft[0]);
                    self.buffers.letter_counts[@intCast(mtft0)] +%= run;
                    while (i < j) {
                        self.buffers.bwt[@intCast(i)] = mtft0;
                        i +%= 1;
                    }
                }
                self.state.bits = v_bits;
                self.state.n_bits = n_bits;
                self.state.block_size = block_size;
                self.state.decode_huffman_which = v_which;
                self.state.decode_huffman_ticks = ticks;
                self.state.decode_huffman_section = section;
                self.state.decode_huffman_run_shift = run_shift;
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

    fn decodeHuffmanSlow(self: *Decoder, src: *IoBuffer) Status {
        var t_0: u8 = 0;
        var status: Status = Status.ok;
        var c8: u8 = 0;
        var node_index: u32 = 0;
        var child: u16 = 0;
        var child_ff: u32 = 0;
        var i: u32 = 0;
        var j: u32 = 0;
        var output: u32 = 0;
        var run: u32 = 0;
        var mtft0: u32 = 0;
        var src_ptr: [*]const u8 = emptyConstPtr(u8);
        var src_base: [*]const u8 = emptyConstPtr(u8);
        var src_start: [*]const u8 = emptyConstPtr(u8);
        var src_end: [*]const u8 = emptyConstPtr(u8);
        src_base = src.data.ptr;
        src_start = src_base + src.meta.ri;
        src_ptr = src_start;
        src_end = src_base + src.meta.wi;
        var resume_point: u32 = self.state.p_decode_huffman_slow;
        if (resume_point != 0) {
            node_index = self.buffers.s_decode_huffman_slow.node_index;
        }
        sw: switch (resume_point) {
            0 => continue :sw 1002,
            1 => {
                if (src_ptr == src_end) {
                    status = Status.suspension_short_read;
                    continue :sw 1009;
                }
                t_0 = src_ptr[0];
                src_ptr += 1;
                c8 = t_0;
                self.state.bits = (@as(u32, c8)) << 24;
                self.state.n_bits = 8;
                continue :sw 1008;
            },
            1002 => {
                if (!(self.state.p_decode_huffman_slow != 0)) continue :sw 1003 else continue :sw 1011;
            },
            1003 => {
                if (self.state.decode_huffman_ticks > 0) {
                    self.state.decode_huffman_ticks -%= 1;
                } else {
                    self.state.decode_huffman_ticks = 49;
                    self.state.decode_huffman_section +%= 1;
                    if (self.state.decode_huffman_section >= self.state.num_sections) {
                        status = error_bad_number_of_sections;
                        continue :sw 1004;
                    }
                    self.state.decode_huffman_which = CLAMP_NO_MORE_THAN_5[@as(usize, @intCast(@as(u8, @truncate(@as(u32, self.buffers.huffman_selectors[@as(usize, @intCast(self.state.decode_huffman_section & 32767))]) & 7))))];
                }
                node_index = 0;
                continue :sw 1006;
            },
            1004 => {
                src.meta.ri = byteDistance(src_ptr, src.data.ptr);
                return status;
            },
            1006 => {
                if (self.state.n_bits <= 0) continue :sw 1007 else continue :sw 1008;
            },
            1007 => {
                resume_point = 1;
                continue :sw 1;
            },
            1008 => {
                child = self.buffers.huffman_trees[@intCast(self.state.decode_huffman_which)][@intCast(node_index)][@as(usize, @intCast(self.state.bits >> 31))];
                self.state.bits <<= 1;
                self.state.n_bits -%= 1;
                if (@as(u32, child) < 257) {
                    node_index = @as(u32, child);
                    continue :sw 1006;
                } else if (@as(u32, child) < 768) {
                    child_ff = @as(u32, @as(u16, @truncate(@as(u32, child) & 255)));
                    output = @as(u32, self.buffers.mtft[@intCast(child_ff)]);
                    _ = privSliceU8CopyFromSlice(self.buffers.mtft[1..@as(usize, @intCast(1 +% child_ff))], self.buffers.mtft[0..@as(usize, @intCast(child_ff))]);
                    self.buffers.mtft[0] = @as(u8, @truncate(output));
                    self.buffers.letter_counts[@intCast(output)] +%= 1;
                    self.buffers.bwt[@intCast(self.state.block_size)] = output;
                    if (self.state.block_size >= self.state.max_incl_block_size) {
                        status = error_bad_block_length;
                        continue :sw 1004;
                    }
                    self.state.block_size +%= 1;
                    self.state.decode_huffman_run_shift = 0;
                    continue :sw 1002;
                } else if (@as(u32, child) == 768) {
                    self.state.decode_huffman_finished = true;
                    continue :sw 1011;
                }
                if (self.state.decode_huffman_run_shift >= 23) {
                    status = error_bad_block_length;
                    continue :sw 1004;
                }
                run = ((@as(u32, child)) & 3) << @intCast(self.state.decode_huffman_run_shift);
                self.state.decode_huffman_run_shift +%= 1;
                i = self.state.block_size;
                j = run +% self.state.block_size;
                if (j > self.state.max_incl_block_size) {
                    status = error_bad_block_length;
                    continue :sw 1004;
                }
                self.state.block_size = j;
                mtft0 = @as(u32, self.buffers.mtft[0]);
                self.buffers.letter_counts[@intCast(mtft0)] +%= run;
                while (i < j) {
                    self.buffers.bwt[@intCast(i)] = mtft0;
                    i +%= 1;
                }
                continue :sw 1002;
            },
            1009 => {
                self.state.p_decode_huffman_slow = if (status.isSuspension()) resume_point else 0;
                self.buffers.s_decode_huffman_slow.node_index = node_index;
                continue :sw 1004;
            },
            1011 => {
                self.state.p_decode_huffman_slow = 0;
                continue :sw 1004;
            },
            else => unreachable,
        }
    }
};
