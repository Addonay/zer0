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
const peekU16BE = base.peekU16BE;
const peekU32BE = base.peekU32BE;
const peekU32LE = base.peekU32LE;
const peekU64LE = base.peekU64LE;
const peekU8 = base.peekU8;
const pokeU8 = base.pokeU8;
const privIoCountSince = base.privIoCountSince;
const privIoSince = base.privIoSince;
const privIoWriterLimitedCopyU32FromHistory = base.privIoWriterLimitedCopyU32FromHistory;
const privIoWriterLimitedCopyU32FromHistory8ByteChunksFastReturnCusp = base.privIoWriterLimitedCopyU32FromHistory8ByteChunksFastReturnCusp;
const privIoWriterLimitedCopyU32FromHistoryFastReturnCusp = base.privIoWriterLimitedCopyU32FromHistoryFastReturnCusp;
const privIoWriterLimitedCopyU32FromReader = base.privIoWriterLimitedCopyU32FromReader;
const privIoWriterLimitedCopyU32FromSlice = base.privIoWriterLimitedCopyU32FromSlice;
const privIoWriterSet = base.privIoWriterSet;
const privSliceU8CopyFromSlice = base.privSliceU8CopyFromSlice;
const ptrDiffU8 = base.ptrDiffU8;
const sliceSuffix = base.sliceSuffix;
const statusReprEql = base.statusReprEql;
const subsliceI = base.subsliceI;
const subsliceIJ = base.subsliceIJ;
const subsliceJ = base.subsliceJ;

pub const error_bad_lzma2_header: Status = .{ .repr = "#lzma: bad LZMA2 header" };
pub const error_bad_bitstream_trailer: Status = .{ .repr = "#lzma: bad bitstream trailer" };
pub const error_bad_code: Status = .{ .repr = "#lzma: bad code" };
pub const error_bad_decoded_length: Status = .{ .repr = "#lzma: bad decoded length" };
pub const error_bad_distance: Status = .{ .repr = "#lzma: bad distance" };
pub const error_bad_header: Status = .{ .repr = "#lzma: bad header" };
pub const error_truncated_input: Status = .{ .repr = "#lzma: truncated input" };
pub const error_unsupported_decoded_length: Status = .{ .repr = "#lzma: unsupported decoded length" };
pub const error_unsupported_properties: Status = .{ .repr = "#lzma: unsupported properties" };
pub const error_internal_error_inconsistent_i_o: Status = .{ .repr = "#lzma: internal error: inconsistent I/O" };
pub const error_internal_error_inconsistent_dictionary_state: Status = .{ .repr = "#lzma: internal error: inconsistent dictionary state" };
pub const DECODER_DST_HISTORY_RETAIN_LENGTH_MAX_INCL_WORST_CASE = 0;
pub const DECODER_WORKBUF_LEN_MAX_INCL_WORST_CASE = 4294967568;
pub const QUIRK_ALLOW_NON_ZERO_INITIAL_BYTE = 1290294272;
pub const QUIRK_FORMAT_EXTENSION = 1290294273;
pub const QUIRKS_BASE = 1290294272;
const STATE_TRANSITION_LITERAL: [12]u8 = .{ 0, 0, 0, 0, 1, 2, 3, 4, 5, 6, 4, 5 };
const STATE_TRANSITION_MATCH: [12]u8 = .{ 7, 7, 7, 7, 7, 7, 7, 10, 10, 10, 10, 10 };
const STATE_TRANSITION_LONGREP: [12]u8 = .{ 8, 8, 8, 8, 8, 8, 8, 11, 11, 11, 11, 11 };
const STATE_TRANSITION_SHORTREP: [12]u8 = .{ 9, 9, 9, 9, 9, 9, 9, 11, 11, 11, 11, 11 };
const CLAMP_NO_MORE_THAN_3: [8]u8 = .{ 0, 1, 2, 3, 3, 3, 3, 3 };

pub const Decoder = struct {
    state: struct {
        magic: u32 = 0,
        active_coroutine: u32 = 0,
        lc: u32 = 0,
        lp: u32 = 0,
        pb: u32 = 0,
        format_extension: u32 = 0,
        dict_size: u32 = 0,
        dict_workbuf_index: u32 = 0,
        dict_seen: u32 = 0,
        decoded_length: u64 = 0,
        lzma2_encoded_length_have: u64 = 0,
        lzma2_encoded_length_want: u64 = 0,
        lzma2_need_prob_reset: bool = false,
        lzma2_need_properties: bool = false,
        lzma2_need_dict_reset: bool = false,
        prev_lzma2_chunk_was_uncompressed: bool = false,
        allow_non_zero_initial_byte: bool = false,
        end_of_chunk: bool = false,
        stashed_bytes: [2]u8 = @splat(0),
        stashed_bits: u32 = 0,
        stashed_range: u32 = 0,
        stashed_state: u32 = 0,
        stashed_rep0: u32 = 0,
        stashed_rep1: u32 = 0,
        stashed_rep2: u32 = 0,
        stashed_rep3: u32 = 0,
        stashed_pos: u64 = 0,
        stashed_pos_end: u64 = 0,
        p_decode_bitstream_slow: u32 = 0,
        p_transform_io: u32 = 0,
        p_do_transform_io: u32 = 0,
        p_decode_bitstream: u32 = 0,
        p_update_stashed_bytes: u32 = 0,
        p_decode_optional_end_of_stream: u32 = 0,
    } = .{},
    buffers: struct {
        probs_ao00: [192]u16 = @splat(0),
        probs_ao20: [12]u16 = @splat(0),
        probs_ao40: [12]u16 = @splat(0),
        probs_ao41: [192]u16 = @splat(0),
        probs_ao60: [12]u16 = @splat(0),
        probs_ao63: [12]u16 = @splat(0),
        probs_match_len_low: [16][8]u16 = @splat(@splat(0)),
        probs_match_len_mid: [16][8]u16 = @splat(@splat(0)),
        probs_match_len_high: [1][256]u16 = @splat(@splat(0)),
        probs_longrep_len_low: [16][8]u16 = @splat(@splat(0)),
        probs_longrep_len_mid: [16][8]u16 = @splat(@splat(0)),
        probs_longrep_len_high: [1][256]u16 = @splat(@splat(0)),
        probs_slot: [4][64]u16 = @splat(@splat(0)),
        probs_small_dist: [128]u16 = @splat(0),
        probs_large_dist: [16]u16 = @splat(0),
        probs_lit: [16][768]u16 = @splat(@splat(0)),
        s_decode_bitstream_slow: struct {
            v_bits: u32 = 0,
            range: u32 = 0,
            v_state: u32 = 0,
            rep0: u32 = 0,
            rep1: u32 = 0,
            rep2: u32 = 0,
            rep3: u32 = 0,
            rep: u32 = 0,
            pos: u64 = 0,
            pos_end: u64 = 0,
            lc: u32 = 0,
            lp_mask: u64 = 0,
            pb_mask: u64 = 0,
            tree_node: u32 = 0,
            prev_byte: u8 = 0,
            match_byte: u32 = 0,
            len_state: u32 = 0,
            slot: u32 = 0,
            len: u32 = 0,
            lanl_offset: u32 = 0,
            num_extra_bits: u32 = 0,
            dist_extra_bits: u32 = 0,
            i: u32 = 0,
            index_lit: u32 = 0,
            index_len: u32 = 0,
            index_small_dist_base: u32 = 0,
            index_small_dist_extra: u32 = 0,
            index_large_dist: u32 = 0,
            dist: u32 = 0,
            scratch: u64 = 0,
        } = .{},
        s_do_transform_io: struct {
            header_byte: u8 = 0,
            v_length: u32 = 0,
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

    fn decodeBitstreamFast(self: *Decoder, dst: *IoBuffer, src: *IoBuffer, workbuf: []u8) Status {
        var status: Status = .{};
        var c8: u8 = 0;
        var v_bits: u32 = 0;
        var range: u32 = 0;
        var v_state: u32 = 0;
        var rep0: u32 = 0;
        var rep1: u32 = 0;
        var rep2: u32 = 0;
        var rep3: u32 = 0;
        var reptmp: u32 = 0;
        var rep: u32 = 0;
        var pos: u64 = 0;
        var pos_end: u64 = 0;
        var lc: u32 = 0;
        var lp_mask: u64 = 0;
        var pb_mask: u64 = 0;
        var v_prob: u32 = 0;
        var threshold: u32 = 0;
        var tree_node: u32 = 0;
        var prev_byte: u8 = 0;
        var match_byte: u32 = 0;
        var match_cusp: u32 = 0;
        var len_state: u32 = 0;
        var slot: u32 = 0;
        var len: u32 = 0;
        var lanl_offset: u32 = 0;
        var lanl_old_offset: u32 = 0;
        var lanl_index: u32 = 0;
        var num_extra_bits: u32 = 0;
        var dist_extra_bits: u32 = 0;
        var high_bit_was_on: u32 = 0;
        var i: u32 = 0;
        var index_ao00: u32 = 0;
        var index_ao41: u32 = 0;
        var index_lit: u32 = 0;
        var index_len: u32 = 0;
        var index_small_dist_base: u32 = 0;
        var index_small_dist_extra: u32 = 0;
        var index_small_dist: u32 = 0;
        var index_large_dist: u32 = 0;
        var dist: u32 = 0;
        var adj_dist: u32 = 0;
        var wb_index: u64 = 0;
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
                c8 = 0;
                v_bits = 0;
                range = 0;
                v_state = 0;
                rep0 = 0;
                rep1 = 0;
                rep2 = 0;
                rep3 = 0;
                reptmp = 0;
                rep = 0;
                pos = 0;
                pos_end = 0;
                lc = 0;
                lp_mask = 0;
                pb_mask = 0;
                v_prob = 0;
                threshold = 0;
                tree_node = 0;
                prev_byte = 0;
                match_byte = 0;
                match_cusp = 0;
                len_state = 0;
                slot = 0;
                len = 0;
                lanl_offset = 0;
                lanl_old_offset = 0;
                lanl_index = 0;
                num_extra_bits = 0;
                dist_extra_bits = 0;
                high_bit_was_on = 0;
                i = 0;
                index_ao00 = 0;
                index_ao41 = 0;
                index_lit = 0;
                index_len = 0;
                index_small_dist_base = 0;
                index_small_dist_extra = 0;
                index_small_dist = 0;
                index_large_dist = 0;
                dist = 0;
                adj_dist = 0;
                wb_index = 0;
                dst_ptr = emptyMutPtr(u8);
                dst_base = emptyMutPtr(u8);
                dst_start = emptyMutPtr(u8);
                dst_end = emptyMutPtr(u8);
                dst_base = dst.data.ptr;
                dst_start = dst_base + dst.meta.wi;
                dst_ptr = dst_start;
                dst_end = dst_base + dst.data.len;
                if (dst.meta.closed) {
                    dst_end = dst_ptr;
                }
                src_ptr = emptyConstPtr(u8);
                src_base = emptyConstPtr(u8);
                src_start = emptyConstPtr(u8);
                src_end = emptyConstPtr(u8);
                src_base = src.data.ptr;
                src_start = src_base + src.meta.ri;
                src_ptr = src_start;
                src_end = src_base + src.meta.wi;
                prev_byte = self.state.stashed_bytes[0];
                match_byte = @as(u32, self.state.stashed_bytes[1]);
                v_bits = self.state.stashed_bits;
                range = self.state.stashed_range;
                v_state = self.state.stashed_state;
                rep0 = self.state.stashed_rep0;
                rep1 = self.state.stashed_rep1;
                rep2 = self.state.stashed_rep2;
                rep3 = self.state.stashed_rep3;
                pos = self.state.stashed_pos;
                pos_end = self.state.stashed_pos_end;
                lc = self.state.lc;
                lp_mask = (@as(u64, 1) << @intCast(self.state.lp)) -% 1;
                pb_mask = (@as(u64, 1) << @intCast(self.state.pb)) -% 1;
                while (((byteDistance(dst_end, dst_ptr)) >= 282) and ((byteDistance(src_end, src_ptr)) >= 48)) {
                    if (pos >= pos_end) {
                        self.state.end_of_chunk = true;
                        break;
                    }
                    index_ao00 = (v_state << 4) | (@as(u32, @truncate(pos & pb_mask)));
                    v_prob = @as(u32, self.buffers.probs_ao00[@intCast(index_ao00)]);
                    threshold = (range >> 11) *% v_prob;
                    if (v_bits < threshold) {
                        range = threshold;
                        v_prob +%= (2048 -% v_prob) >> 5;
                        self.buffers.probs_ao00[@intCast(index_ao00)] = @as(u16, @truncate(v_prob));
                        if ((range >> 24) == 0) {
                            c8 = peekU8(src_ptr);
                            src_ptr += 1;
                            v_bits = (v_bits << 8) | (@as(u32, c8));
                            range <<= 8;
                        }
                        index_lit = 15 & (((@as(u32, @truncate(pos & lp_mask))) << @intCast(lc)) | ((@as(u32, prev_byte)) >> @intCast(8 -% lc)));
                        lanl_offset = 0;
                        if (v_state >= 7) {
                            lanl_offset = 256;
                        }
                        tree_node = 1;
                        while (tree_node < 256) {
                            match_byte <<= 1;
                            lanl_old_offset = lanl_offset;
                            lanl_offset &= match_byte;
                            lanl_index = (lanl_offset +% lanl_old_offset) +% tree_node;
                            v_prob = @as(u32, self.buffers.probs_lit[@intCast(index_lit)][@intCast(lanl_index)]);
                            threshold = (range >> 11) *% v_prob;
                            if (v_bits < threshold) {
                                lanl_offset = (lanl_offset ^ lanl_old_offset) & 256;
                                range = threshold;
                                v_prob +%= (2048 -% v_prob) >> 5;
                                self.buffers.probs_lit[@intCast(index_lit)][@intCast(lanl_index)] = @as(u16, @truncate(v_prob));
                                tree_node = tree_node << 1;
                            } else {
                                v_bits -%= threshold;
                                range -%= threshold;
                                v_prob -%= v_prob >> 5;
                                self.buffers.probs_lit[@intCast(index_lit)][@intCast(lanl_index)] = @as(u16, @truncate(v_prob));
                                tree_node = (tree_node << 1) | 1;
                            }
                            if ((range >> 24) == 0) {
                                if (src_end == src_ptr) {
                                    status = error_internal_error_inconsistent_i_o;
                                    continue :sw 1000;
                                }
                                c8 = peekU8(src_ptr);
                                src_ptr += 1;
                                v_bits = (v_bits << 8) | (@as(u32, c8));
                                range <<= 8;
                            }
                        }
                        prev_byte = @as(u8, @truncate(tree_node));
                        pokeU8(dst_ptr, prev_byte);
                        dst_ptr += 1;
                        pos +%= 1;
                        v_state = @as(u32, STATE_TRANSITION_LITERAL[@intCast(v_state)]);
                        continue;
                    }
                    v_bits -%= threshold;
                    range -%= threshold;
                    v_prob -%= v_prob >> 5;
                    self.buffers.probs_ao00[@intCast(index_ao00)] = @as(u16, @truncate(v_prob));
                    if ((range >> 24) == 0) {
                        c8 = peekU8(src_ptr);
                        src_ptr += 1;
                        v_bits = (v_bits << 8) | (@as(u32, c8));
                        range <<= 8;
                    } else {}
                    __do_1: {
                        v_prob = @as(u32, self.buffers.probs_ao20[@intCast(v_state)]);
                        threshold = (range >> 11) *% v_prob;
                        if (v_bits < threshold) {
                            range = threshold;
                            v_prob +%= (2048 -% v_prob) >> 5;
                            self.buffers.probs_ao20[@intCast(v_state)] = @as(u16, @truncate(v_prob));
                            if ((range >> 24) == 0) {
                                c8 = peekU8(src_ptr);
                                src_ptr += 1;
                                v_bits = (v_bits << 8) | (@as(u32, c8));
                                range <<= 8;
                            } else {}
                            __do_2: {
                                v_prob = @as(u32, self.buffers.probs_match_len_low[0][0]);
                                threshold = (range >> 11) *% v_prob;
                                if (v_bits < threshold) {
                                    range = threshold;
                                    v_prob +%= (2048 -% v_prob) >> 5;
                                    self.buffers.probs_match_len_low[0][0] = @as(u16, @truncate(v_prob));
                                    if ((range >> 24) == 0) {
                                        c8 = peekU8(src_ptr);
                                        src_ptr += 1;
                                        v_bits = (v_bits << 8) | (@as(u32, c8));
                                        range <<= 8;
                                    }
                                    index_len = @as(u32, @truncate(pos & pb_mask));
                                    tree_node = 1;
                                    while (tree_node < 8) {
                                        v_prob = @as(u32, self.buffers.probs_match_len_low[@intCast(index_len)][@intCast(tree_node)]);
                                        threshold = (range >> 11) *% v_prob;
                                        if (v_bits < threshold) {
                                            range = threshold;
                                            v_prob +%= (2048 -% v_prob) >> 5;
                                            self.buffers.probs_match_len_low[@intCast(index_len)][@intCast(tree_node)] = @as(u16, @truncate(v_prob));
                                            tree_node = tree_node << 1;
                                        } else {
                                            v_bits -%= threshold;
                                            range -%= threshold;
                                            v_prob -%= v_prob >> 5;
                                            self.buffers.probs_match_len_low[@intCast(index_len)][@intCast(tree_node)] = @as(u16, @truncate(v_prob));
                                            tree_node = (tree_node << 1) | 1;
                                        }
                                        if ((range >> 24) == 0) {
                                            if (src_end == src_ptr) {
                                                status = error_internal_error_inconsistent_i_o;
                                                continue :sw 1000;
                                            }
                                            c8 = peekU8(src_ptr);
                                            src_ptr += 1;
                                            v_bits = (v_bits << 8) | (@as(u32, c8));
                                            range <<= 8;
                                        }
                                    }
                                    len_state = @as(u32, CLAMP_NO_MORE_THAN_3[@as(usize, @intCast(tree_node & 7))]);
                                    len = (tree_node & 7) +% 2;
                                    break :__do_2;
                                }
                                v_bits -%= threshold;
                                range -%= threshold;
                                v_prob -%= v_prob >> 5;
                                self.buffers.probs_match_len_low[0][0] = @as(u16, @truncate(v_prob));
                                if ((range >> 24) == 0) {
                                    if (src_end == src_ptr) {
                                        status = error_internal_error_inconsistent_i_o;
                                        continue :sw 1000;
                                    }
                                    c8 = peekU8(src_ptr);
                                    src_ptr += 1;
                                    v_bits = (v_bits << 8) | (@as(u32, c8));
                                    range <<= 8;
                                }
                                v_prob = @as(u32, self.buffers.probs_match_len_mid[0][0]);
                                threshold = (range >> 11) *% v_prob;
                                if (v_bits < threshold) {
                                    range = threshold;
                                    v_prob +%= (2048 -% v_prob) >> 5;
                                    self.buffers.probs_match_len_mid[0][0] = @as(u16, @truncate(v_prob));
                                    if ((range >> 24) == 0) {
                                        if (src_end == src_ptr) {
                                            status = error_internal_error_inconsistent_i_o;
                                            continue :sw 1000;
                                        }
                                        c8 = peekU8(src_ptr);
                                        src_ptr += 1;
                                        v_bits = (v_bits << 8) | (@as(u32, c8));
                                        range <<= 8;
                                    }
                                    index_len = @as(u32, @truncate(pos & pb_mask));
                                    tree_node = 1;
                                    while (tree_node < 8) {
                                        v_prob = @as(u32, self.buffers.probs_match_len_mid[@intCast(index_len)][@intCast(tree_node)]);
                                        threshold = (range >> 11) *% v_prob;
                                        if (v_bits < threshold) {
                                            range = threshold;
                                            v_prob +%= (2048 -% v_prob) >> 5;
                                            self.buffers.probs_match_len_mid[@intCast(index_len)][@intCast(tree_node)] = @as(u16, @truncate(v_prob));
                                            tree_node = tree_node << 1;
                                        } else {
                                            v_bits -%= threshold;
                                            range -%= threshold;
                                            v_prob -%= v_prob >> 5;
                                            self.buffers.probs_match_len_mid[@intCast(index_len)][@intCast(tree_node)] = @as(u16, @truncate(v_prob));
                                            tree_node = (tree_node << 1) | 1;
                                        }
                                        if ((range >> 24) == 0) {
                                            if (src_end == src_ptr) {
                                                status = error_internal_error_inconsistent_i_o;
                                                continue :sw 1000;
                                            }
                                            c8 = peekU8(src_ptr);
                                            src_ptr += 1;
                                            v_bits = (v_bits << 8) | (@as(u32, c8));
                                            range <<= 8;
                                        }
                                    }
                                    len = (tree_node & 7) +% 10;
                                    len_state = 3;
                                    break :__do_2;
                                }
                                v_bits -%= threshold;
                                range -%= threshold;
                                v_prob -%= v_prob >> 5;
                                self.buffers.probs_match_len_mid[0][0] = @as(u16, @truncate(v_prob));
                                if ((range >> 24) == 0) {
                                    if (src_end == src_ptr) {
                                        status = error_internal_error_inconsistent_i_o;
                                        continue :sw 1000;
                                    }
                                    c8 = peekU8(src_ptr);
                                    src_ptr += 1;
                                    v_bits = (v_bits << 8) | (@as(u32, c8));
                                    range <<= 8;
                                }
                                tree_node = 1;
                                while (tree_node < 256) {
                                    v_prob = @as(u32, self.buffers.probs_match_len_high[0][@intCast(tree_node)]);
                                    threshold = (range >> 11) *% v_prob;
                                    if (v_bits < threshold) {
                                        range = threshold;
                                        v_prob +%= (2048 -% v_prob) >> 5;
                                        self.buffers.probs_match_len_high[0][@intCast(tree_node)] = @as(u16, @truncate(v_prob));
                                        tree_node = tree_node << 1;
                                    } else {
                                        v_bits -%= threshold;
                                        range -%= threshold;
                                        v_prob -%= v_prob >> 5;
                                        self.buffers.probs_match_len_high[0][@intCast(tree_node)] = @as(u16, @truncate(v_prob));
                                        tree_node = (tree_node << 1) | 1;
                                    }
                                    if ((range >> 24) == 0) {
                                        if (src_end == src_ptr) {
                                            status = error_internal_error_inconsistent_i_o;
                                            continue :sw 1000;
                                        }
                                        c8 = peekU8(src_ptr);
                                        src_ptr += 1;
                                        v_bits = (v_bits << 8) | (@as(u32, c8));
                                        range <<= 8;
                                    }
                                }
                                len = (tree_node & 255) +% 18;
                                len_state = 3;
                            }
                            slot = 1;
                            while (slot < 64) {
                                v_prob = @as(u32, self.buffers.probs_slot[@intCast(len_state)][@intCast(slot)]);
                                threshold = (range >> 11) *% v_prob;
                                if (v_bits < threshold) {
                                    range = threshold;
                                    v_prob +%= (2048 -% v_prob) >> 5;
                                    self.buffers.probs_slot[@intCast(len_state)][@intCast(slot)] = @as(u16, @truncate(v_prob));
                                    slot = slot << 1;
                                } else {
                                    v_bits -%= threshold;
                                    range -%= threshold;
                                    v_prob -%= v_prob >> 5;
                                    self.buffers.probs_slot[@intCast(len_state)][@intCast(slot)] = @as(u16, @truncate(v_prob));
                                    slot = (slot << 1) | 1;
                                }
                                if ((range >> 24) == 0) {
                                    if (src_end == src_ptr) {
                                        status = error_internal_error_inconsistent_i_o;
                                        continue :sw 1000;
                                    }
                                    c8 = peekU8(src_ptr);
                                    src_ptr += 1;
                                    v_bits = (v_bits << 8) | (@as(u32, c8));
                                    range <<= 8;
                                }
                            }
                            slot &= 63;
                            rep = slot;
                            if (slot < 4) {} else if (slot < 14) {
                                num_extra_bits = (slot >> 1) -% 1;
                                rep = (2 | (slot & 1)) << @intCast(num_extra_bits);
                                index_small_dist_base = rep -% slot;
                                index_small_dist_extra = 1;
                                dist_extra_bits = 0;
                                i = 0;
                                while (i < num_extra_bits) {
                                    index_small_dist = (index_small_dist_base +% index_small_dist_extra) & 127;
                                    v_prob = @as(u32, self.buffers.probs_small_dist[@intCast(index_small_dist)]);
                                    threshold = (range >> 11) *% v_prob;
                                    if (v_bits < threshold) {
                                        range = threshold;
                                        v_prob +%= (2048 -% v_prob) >> 5;
                                        self.buffers.probs_small_dist[@intCast(index_small_dist)] = @as(u16, @truncate(v_prob));
                                        index_small_dist_extra = index_small_dist_extra << 1;
                                        i +%= 1;
                                    } else {
                                        v_bits -%= threshold;
                                        range -%= threshold;
                                        v_prob -%= v_prob >> 5;
                                        self.buffers.probs_small_dist[@intCast(index_small_dist)] = @as(u16, @truncate(v_prob));
                                        index_small_dist_extra = (index_small_dist_extra << 1) | 1;
                                        dist_extra_bits |= @as(u32, 1) << @intCast(i);
                                        i +%= 1;
                                    }
                                    if ((range >> 24) == 0) {
                                        if (src_end == src_ptr) {
                                            status = error_internal_error_inconsistent_i_o;
                                            continue :sw 1000;
                                        }
                                        c8 = peekU8(src_ptr);
                                        src_ptr += 1;
                                        v_bits = (v_bits << 8) | (@as(u32, c8));
                                        range <<= 8;
                                    }
                                }
                                rep +%= dist_extra_bits;
                            } else {
                                num_extra_bits = (slot >> 1) -% 1;
                                rep = (2 | (slot & 1)) << @intCast(num_extra_bits);
                                dist_extra_bits = 0;
                                while (true) {
                                    range >>= 1;
                                    v_bits -%= range;
                                    high_bit_was_on = 0 -% (v_bits >> 31);
                                    v_bits +%= range & high_bit_was_on;
                                    dist_extra_bits = (dist_extra_bits << 1) | ((high_bit_was_on +% 1) & 1);
                                    if ((range >> 24) == 0) {
                                        if (src_end == src_ptr) {
                                            status = error_internal_error_inconsistent_i_o;
                                            continue :sw 1000;
                                        }
                                        c8 = peekU8(src_ptr);
                                        src_ptr += 1;
                                        v_bits = (v_bits << 8) | (@as(u32, c8));
                                        range <<= 8;
                                    }
                                    num_extra_bits -%= 1;
                                    if (num_extra_bits <= 4) {
                                        break;
                                    }
                                }
                                dist_extra_bits <<= 4;
                                index_large_dist = 1;
                                while (true) {
                                    v_prob = @as(u32, self.buffers.probs_large_dist[@intCast(index_large_dist)]);
                                    threshold = (range >> 11) *% v_prob;
                                    if (v_bits < threshold) {
                                        range = threshold;
                                        v_prob +%= (2048 -% v_prob) >> 5;
                                        self.buffers.probs_large_dist[@intCast(index_large_dist)] = @as(u16, @truncate(v_prob));
                                        index_large_dist = 15 & (index_large_dist << 1);
                                    } else {
                                        v_bits -%= threshold;
                                        range -%= threshold;
                                        v_prob -%= v_prob >> 5;
                                        self.buffers.probs_large_dist[@intCast(index_large_dist)] = @as(u16, @truncate(v_prob));
                                        index_large_dist = 15 & ((index_large_dist << 1) | 1);
                                        dist_extra_bits |= @as(u32, 1) << @intCast(4 -% num_extra_bits);
                                    }
                                    if ((range >> 24) == 0) {
                                        if (src_end == src_ptr) {
                                            status = error_internal_error_inconsistent_i_o;
                                            continue :sw 1000;
                                        }
                                        c8 = peekU8(src_ptr);
                                        src_ptr += 1;
                                        v_bits = (v_bits << 8) | (@as(u32, c8));
                                        range <<= 8;
                                    }
                                    num_extra_bits -%= 1;
                                    if (num_extra_bits <= 0) {
                                        break;
                                    }
                                }
                                rep +%= dist_extra_bits;
                            }
                            if (rep >= 4294967295) {
                                self.state.end_of_chunk = true;
                                continue :sw 1001;
                            }
                            rep3 = rep2;
                            rep2 = rep1;
                            rep1 = rep0;
                            rep0 = rep;
                            v_state = @as(u32, STATE_TRANSITION_MATCH[@intCast(v_state)]);
                            break :__do_1;
                        }
                        v_bits -%= threshold;
                        range -%= threshold;
                        v_prob -%= v_prob >> 5;
                        self.buffers.probs_ao20[@intCast(v_state)] = @as(u16, @truncate(v_prob));
                        if ((range >> 24) == 0) {
                            c8 = peekU8(src_ptr);
                            src_ptr += 1;
                            v_bits = (v_bits << 8) | (@as(u32, c8));
                            range <<= 8;
                        } else {}
                        v_prob = @as(u32, self.buffers.probs_ao40[@intCast(v_state)]);
                        threshold = (range >> 11) *% v_prob;
                        if (v_bits < threshold) {
                            range = threshold;
                            v_prob +%= (2048 -% v_prob) >> 5;
                            self.buffers.probs_ao40[@intCast(v_state)] = @as(u16, @truncate(v_prob));
                            if ((range >> 24) == 0) {
                                c8 = peekU8(src_ptr);
                                src_ptr += 1;
                                v_bits = (v_bits << 8) | (@as(u32, c8));
                                range <<= 8;
                            } else {}
                            index_ao41 = (v_state << 4) | (@as(u32, @truncate(pos & pb_mask)));
                            v_prob = @as(u32, self.buffers.probs_ao41[@intCast(index_ao41)]);
                            threshold = (range >> 11) *% v_prob;
                            if (v_bits < threshold) {
                                range = threshold;
                                v_prob +%= (2048 -% v_prob) >> 5;
                                self.buffers.probs_ao41[@intCast(index_ao41)] = @as(u16, @truncate(v_prob));
                                if ((range >> 24) == 0) {
                                    c8 = peekU8(src_ptr);
                                    src_ptr += 1;
                                    v_bits = (v_bits << 8) | (@as(u32, c8));
                                    range <<= 8;
                                }
                                len = 1;
                                v_state = @as(u32, STATE_TRANSITION_SHORTREP[@intCast(v_state)]);
                                break :__do_1;
                            }
                            v_bits -%= threshold;
                            range -%= threshold;
                            v_prob -%= v_prob >> 5;
                            self.buffers.probs_ao41[@intCast(index_ao41)] = @as(u16, @truncate(v_prob));
                            if ((range >> 24) == 0) {
                                c8 = peekU8(src_ptr);
                                src_ptr += 1;
                                v_bits = (v_bits << 8) | (@as(u32, c8));
                                range <<= 8;
                            }
                        } else {
                            v_bits -%= threshold;
                            range -%= threshold;
                            v_prob -%= v_prob >> 5;
                            self.buffers.probs_ao40[@intCast(v_state)] = @as(u16, @truncate(v_prob));
                            if ((range >> 24) == 0) {
                                c8 = peekU8(src_ptr);
                                src_ptr += 1;
                                v_bits = (v_bits << 8) | (@as(u32, c8));
                                range <<= 8;
                            } else {}
                            v_prob = @as(u32, self.buffers.probs_ao60[@intCast(v_state)]);
                            threshold = (range >> 11) *% v_prob;
                            if (v_bits < threshold) {
                                range = threshold;
                                v_prob +%= (2048 -% v_prob) >> 5;
                                self.buffers.probs_ao60[@intCast(v_state)] = @as(u16, @truncate(v_prob));
                                if ((range >> 24) == 0) {
                                    c8 = peekU8(src_ptr);
                                    src_ptr += 1;
                                    v_bits = (v_bits << 8) | (@as(u32, c8));
                                    range <<= 8;
                                }
                                reptmp = rep1;
                                rep1 = rep0;
                                rep0 = reptmp;
                            } else {
                                v_bits -%= threshold;
                                range -%= threshold;
                                v_prob -%= v_prob >> 5;
                                self.buffers.probs_ao60[@intCast(v_state)] = @as(u16, @truncate(v_prob));
                                if ((range >> 24) == 0) {
                                    c8 = peekU8(src_ptr);
                                    src_ptr += 1;
                                    v_bits = (v_bits << 8) | (@as(u32, c8));
                                    range <<= 8;
                                } else {}
                                v_prob = @as(u32, self.buffers.probs_ao63[@intCast(v_state)]);
                                threshold = (range >> 11) *% v_prob;
                                if (v_bits < threshold) {
                                    range = threshold;
                                    v_prob +%= (2048 -% v_prob) >> 5;
                                    self.buffers.probs_ao63[@intCast(v_state)] = @as(u16, @truncate(v_prob));
                                    if ((range >> 24) == 0) {
                                        c8 = peekU8(src_ptr);
                                        src_ptr += 1;
                                        v_bits = (v_bits << 8) | (@as(u32, c8));
                                        range <<= 8;
                                    }
                                    reptmp = rep2;
                                    rep2 = rep1;
                                    rep1 = rep0;
                                    rep0 = reptmp;
                                } else {
                                    v_bits -%= threshold;
                                    range -%= threshold;
                                    v_prob -%= v_prob >> 5;
                                    self.buffers.probs_ao63[@intCast(v_state)] = @as(u16, @truncate(v_prob));
                                    if ((range >> 24) == 0) {
                                        c8 = peekU8(src_ptr);
                                        src_ptr += 1;
                                        v_bits = (v_bits << 8) | (@as(u32, c8));
                                        range <<= 8;
                                    }
                                    reptmp = rep3;
                                    rep3 = rep2;
                                    rep2 = rep1;
                                    rep1 = rep0;
                                    rep0 = reptmp;
                                }
                            }
                        }
                        __do_3: {
                            v_prob = @as(u32, self.buffers.probs_longrep_len_low[0][0]);
                            threshold = (range >> 11) *% v_prob;
                            if (v_bits < threshold) {
                                range = threshold;
                                v_prob +%= (2048 -% v_prob) >> 5;
                                self.buffers.probs_longrep_len_low[0][0] = @as(u16, @truncate(v_prob));
                                if ((range >> 24) == 0) {
                                    if (src_end == src_ptr) {
                                        status = error_internal_error_inconsistent_i_o;
                                        continue :sw 1000;
                                    }
                                    c8 = peekU8(src_ptr);
                                    src_ptr += 1;
                                    v_bits = (v_bits << 8) | (@as(u32, c8));
                                    range <<= 8;
                                }
                                index_len = @as(u32, @truncate(pos & pb_mask));
                                tree_node = 1;
                                while (tree_node < 8) {
                                    v_prob = @as(u32, self.buffers.probs_longrep_len_low[@intCast(index_len)][@intCast(tree_node)]);
                                    threshold = (range >> 11) *% v_prob;
                                    if (v_bits < threshold) {
                                        range = threshold;
                                        v_prob +%= (2048 -% v_prob) >> 5;
                                        self.buffers.probs_longrep_len_low[@intCast(index_len)][@intCast(tree_node)] = @as(u16, @truncate(v_prob));
                                        tree_node = tree_node << 1;
                                    } else {
                                        v_bits -%= threshold;
                                        range -%= threshold;
                                        v_prob -%= v_prob >> 5;
                                        self.buffers.probs_longrep_len_low[@intCast(index_len)][@intCast(tree_node)] = @as(u16, @truncate(v_prob));
                                        tree_node = (tree_node << 1) | 1;
                                    }
                                    if ((range >> 24) == 0) {
                                        if (src_end == src_ptr) {
                                            status = error_internal_error_inconsistent_i_o;
                                            continue :sw 1000;
                                        }
                                        c8 = peekU8(src_ptr);
                                        src_ptr += 1;
                                        v_bits = (v_bits << 8) | (@as(u32, c8));
                                        range <<= 8;
                                    }
                                }
                                len = (tree_node & 7) +% 2;
                                v_state = @as(u32, STATE_TRANSITION_LONGREP[@intCast(v_state)]);
                                break :__do_3;
                            }
                            v_bits -%= threshold;
                            range -%= threshold;
                            v_prob -%= v_prob >> 5;
                            self.buffers.probs_longrep_len_low[0][0] = @as(u16, @truncate(v_prob));
                            if ((range >> 24) == 0) {
                                if (src_end == src_ptr) {
                                    status = error_internal_error_inconsistent_i_o;
                                    continue :sw 1000;
                                }
                                c8 = peekU8(src_ptr);
                                src_ptr += 1;
                                v_bits = (v_bits << 8) | (@as(u32, c8));
                                range <<= 8;
                            }
                            v_prob = @as(u32, self.buffers.probs_longrep_len_mid[0][0]);
                            threshold = (range >> 11) *% v_prob;
                            if (v_bits < threshold) {
                                range = threshold;
                                v_prob +%= (2048 -% v_prob) >> 5;
                                self.buffers.probs_longrep_len_mid[0][0] = @as(u16, @truncate(v_prob));
                                if ((range >> 24) == 0) {
                                    if (src_end == src_ptr) {
                                        status = error_internal_error_inconsistent_i_o;
                                        continue :sw 1000;
                                    }
                                    c8 = peekU8(src_ptr);
                                    src_ptr += 1;
                                    v_bits = (v_bits << 8) | (@as(u32, c8));
                                    range <<= 8;
                                }
                                index_len = @as(u32, @truncate(pos & pb_mask));
                                tree_node = 1;
                                while (tree_node < 8) {
                                    v_prob = @as(u32, self.buffers.probs_longrep_len_mid[@intCast(index_len)][@intCast(tree_node)]);
                                    threshold = (range >> 11) *% v_prob;
                                    if (v_bits < threshold) {
                                        range = threshold;
                                        v_prob +%= (2048 -% v_prob) >> 5;
                                        self.buffers.probs_longrep_len_mid[@intCast(index_len)][@intCast(tree_node)] = @as(u16, @truncate(v_prob));
                                        tree_node = tree_node << 1;
                                    } else {
                                        v_bits -%= threshold;
                                        range -%= threshold;
                                        v_prob -%= v_prob >> 5;
                                        self.buffers.probs_longrep_len_mid[@intCast(index_len)][@intCast(tree_node)] = @as(u16, @truncate(v_prob));
                                        tree_node = (tree_node << 1) | 1;
                                    }
                                    if ((range >> 24) == 0) {
                                        if (src_end == src_ptr) {
                                            status = error_internal_error_inconsistent_i_o;
                                            continue :sw 1000;
                                        }
                                        c8 = peekU8(src_ptr);
                                        src_ptr += 1;
                                        v_bits = (v_bits << 8) | (@as(u32, c8));
                                        range <<= 8;
                                    }
                                }
                                len = (tree_node & 7) +% 10;
                                v_state = @as(u32, STATE_TRANSITION_LONGREP[@intCast(v_state)]);
                                break :__do_3;
                            }
                            v_bits -%= threshold;
                            range -%= threshold;
                            v_prob -%= v_prob >> 5;
                            self.buffers.probs_longrep_len_mid[0][0] = @as(u16, @truncate(v_prob));
                            if ((range >> 24) == 0) {
                                if (src_end == src_ptr) {
                                    status = error_internal_error_inconsistent_i_o;
                                    continue :sw 1000;
                                }
                                c8 = peekU8(src_ptr);
                                src_ptr += 1;
                                v_bits = (v_bits << 8) | (@as(u32, c8));
                                range <<= 8;
                            }
                            tree_node = 1;
                            while (tree_node < 256) {
                                v_prob = @as(u32, self.buffers.probs_longrep_len_high[0][@intCast(tree_node)]);
                                threshold = (range >> 11) *% v_prob;
                                if (v_bits < threshold) {
                                    range = threshold;
                                    v_prob +%= (2048 -% v_prob) >> 5;
                                    self.buffers.probs_longrep_len_high[0][@intCast(tree_node)] = @as(u16, @truncate(v_prob));
                                    tree_node = tree_node << 1;
                                } else {
                                    v_bits -%= threshold;
                                    range -%= threshold;
                                    v_prob -%= v_prob >> 5;
                                    self.buffers.probs_longrep_len_high[0][@intCast(tree_node)] = @as(u16, @truncate(v_prob));
                                    tree_node = (tree_node << 1) | 1;
                                }
                                if ((range >> 24) == 0) {
                                    if (src_end == src_ptr) {
                                        status = error_internal_error_inconsistent_i_o;
                                        continue :sw 1000;
                                    }
                                    c8 = peekU8(src_ptr);
                                    src_ptr += 1;
                                    v_bits = (v_bits << 8) | (@as(u32, c8));
                                    range <<= 8;
                                }
                            }
                            len = (tree_node & 255) +% 18;
                            v_state = @as(u32, STATE_TRANSITION_LONGREP[@intCast(v_state)]);
                        }
                    }
                    dist = rep0 +% 1;
                    if (((@as(u64, dist)) > pos) or ((@as(u64, dist)) > (@as(u64, self.state.dict_size)))) {
                        status = error_bad_distance;
                        continue :sw 1000;
                    }
                    pos +%= @as(u64, len);
                    if ((@as(u64, dist)) > (byteDistance(dst_ptr, dst_base))) {
                        adj_dist = @as(u32, @truncate((@as(u64, dist)) -% (byteDistance(dst_ptr, dst_base))));
                        if (adj_dist > self.state.dict_seen) {
                            status = error_bad_distance;
                            continue :sw 1000;
                        }
                        wb_index = (@as(u64, self.state.dict_workbuf_index)) -% (@as(u64, adj_dist));
                        while (wb_index >= 9223372036854775808) {
                            wb_index +%= @as(u64, self.state.dict_size);
                        }
                        if (wb_index >= workbuf.len) {
                            status = error_internal_error_inconsistent_dictionary_state;
                            continue :sw 1000;
                        }
                        if (len < adj_dist) {
                            _ = privIoWriterLimitedCopyU32FromSlice(&dst_ptr, dst_end, len +% 1, subsliceI(workbuf, wb_index));
                            if (!(@intFromPtr(dst_ptr) > @intFromPtr(dst_start))) {
                                status = error_internal_error_inconsistent_dictionary_state;
                                continue :sw 1000;
                            }
                            match_byte = @as(u32, (dst_ptr - 1)[0]);
                            dst_ptr -= 1;
                            if (!(@intFromPtr(dst_ptr) > @intFromPtr(dst_start))) {
                                status = error_internal_error_inconsistent_dictionary_state;
                                continue :sw 1000;
                            }
                            prev_byte = (dst_ptr - 1)[0];
                            continue;
                        } else if (len == adj_dist) {
                            _ = privIoWriterLimitedCopyU32FromSlice(&dst_ptr, dst_end, len, subsliceI(workbuf, wb_index));
                            _ = privIoWriterLimitedCopyU32FromHistory(&dst_ptr, dst_base, dst_end, 1, dist);
                            if (!(@intFromPtr(dst_ptr) > @intFromPtr(dst_start))) {
                                status = error_internal_error_inconsistent_dictionary_state;
                                continue :sw 1000;
                            }
                            match_byte = @as(u32, (dst_ptr - 1)[0]);
                            dst_ptr -= 1;
                            if (!(@intFromPtr(dst_ptr) > @intFromPtr(dst_start))) {
                                status = error_internal_error_inconsistent_dictionary_state;
                                continue :sw 1000;
                            }
                            prev_byte = (dst_ptr - 1)[0];
                            continue;
                        }
                        _ = privIoWriterLimitedCopyU32FromSlice(&dst_ptr, dst_end, adj_dist, subsliceI(workbuf, wb_index));
                        len -%= adj_dist;
                        if ((((@as(u64, len)) > (byteDistance(dst_end, dst_ptr))) or ((@as(u64, len +% 8)) > (byteDistance(dst_end, dst_ptr)))) or ((@as(u64, dist)) > (byteDistance(dst_ptr, dst_base)))) {
                            status = error_internal_error_inconsistent_dictionary_state;
                            continue :sw 1000;
                        }
                    }
                    if (dist >= 8) {
                        match_cusp = privIoWriterLimitedCopyU32FromHistory8ByteChunksFastReturnCusp(&dst_ptr, dst_base, dst_end, len, dist);
                        match_byte = match_cusp >> 8;
                        prev_byte = @as(u8, @truncate(match_cusp));
                    } else {
                        match_cusp = privIoWriterLimitedCopyU32FromHistoryFastReturnCusp(&dst_ptr, dst_base, dst_end, len, dist);
                        match_byte = match_cusp >> 8;
                        prev_byte = @as(u8, @truncate(match_cusp));
                    }
                }
                continue :sw 1001;
            },
            1000 => {
                dst.meta.wi = byteDistance(dst_ptr, dst.data.ptr);
                src.meta.ri = byteDistance(src_ptr, src.data.ptr);
                return status;
            },
            1001 => {
                self.state.stashed_bytes[0] = prev_byte;
                self.state.stashed_bytes[1] = @as(u8, @truncate(match_byte));
                self.state.stashed_bits = v_bits;
                self.state.stashed_range = range;
                self.state.stashed_state = v_state;
                self.state.stashed_rep0 = rep0;
                self.state.stashed_rep1 = rep1;
                self.state.stashed_rep2 = rep2;
                self.state.stashed_rep3 = rep3;
                self.state.stashed_pos = pos;
                self.state.stashed_pos_end = pos_end;
                continue :sw 1000;
            },
            else => unreachable,
        }
    }

    fn decodeBitstreamSlow(self: *Decoder, dst: *IoBuffer, src: *IoBuffer, workbuf: []u8) Status {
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
        var t_12: u8 = 0;
        var t_13: u8 = 0;
        var t_14: u8 = 0;
        var t_15: u8 = 0;
        var t_16: u8 = 0;
        var t_17: u8 = 0;
        var t_18: u8 = 0;
        var t_19: u8 = 0;
        var t_20: u8 = 0;
        var t_21: u8 = 0;
        var t_22: u8 = 0;
        var t_23: u8 = 0;
        var t_24: u8 = 0;
        var t_25: u8 = 0;
        var t_26: u8 = 0;
        var t_27: u8 = 0;
        var t_28: u8 = 0;
        var t_29: u8 = 0;
        var t_30: u8 = 0;
        var t_31: u8 = 0;
        var status: Status = Status.ok;
        var c8: u8 = 0;
        var v_bits: u32 = 0;
        var range: u32 = 0;
        var v_state: u32 = 0;
        var rep0: u32 = 0;
        var rep1: u32 = 0;
        var rep2: u32 = 0;
        var rep3: u32 = 0;
        var reptmp: u32 = 0;
        var rep: u32 = 0;
        var pos: u64 = 0;
        var pos_end: u64 = 0;
        var lc: u32 = 0;
        var lp_mask: u64 = 0;
        var pb_mask: u64 = 0;
        var v_prob: u32 = 0;
        var threshold: u32 = 0;
        var tree_node: u32 = 0;
        var prev_byte: u8 = 0;
        var match_byte: u32 = 0;
        var match_cusp: u32 = 0;
        var len_state: u32 = 0;
        var slot: u32 = 0;
        var len: u32 = 0;
        var lanl_offset: u32 = 0;
        var lanl_old_offset: u32 = 0;
        var lanl_index: u32 = 0;
        var num_extra_bits: u32 = 0;
        var dist_extra_bits: u32 = 0;
        var high_bit_was_on: u32 = 0;
        var i: u32 = 0;
        var index_ao00: u32 = 0;
        var index_ao41: u32 = 0;
        var index_lit: u32 = 0;
        var index_len: u32 = 0;
        var index_small_dist_base: u32 = 0;
        var index_small_dist_extra: u32 = 0;
        var index_small_dist: u32 = 0;
        var index_large_dist: u32 = 0;
        var dist: u32 = 0;
        var adj_dist: u32 = 0;
        var wb_index: u64 = 0;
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
        var resume_point: u32 = self.state.p_decode_bitstream_slow;
        if (resume_point != 0) {
            v_bits = self.buffers.s_decode_bitstream_slow.v_bits;
            range = self.buffers.s_decode_bitstream_slow.range;
            v_state = self.buffers.s_decode_bitstream_slow.v_state;
            rep0 = self.buffers.s_decode_bitstream_slow.rep0;
            rep1 = self.buffers.s_decode_bitstream_slow.rep1;
            rep2 = self.buffers.s_decode_bitstream_slow.rep2;
            rep3 = self.buffers.s_decode_bitstream_slow.rep3;
            rep = self.buffers.s_decode_bitstream_slow.rep;
            pos = self.buffers.s_decode_bitstream_slow.pos;
            pos_end = self.buffers.s_decode_bitstream_slow.pos_end;
            lc = self.buffers.s_decode_bitstream_slow.lc;
            lp_mask = self.buffers.s_decode_bitstream_slow.lp_mask;
            pb_mask = self.buffers.s_decode_bitstream_slow.pb_mask;
            tree_node = self.buffers.s_decode_bitstream_slow.tree_node;
            prev_byte = self.buffers.s_decode_bitstream_slow.prev_byte;
            match_byte = self.buffers.s_decode_bitstream_slow.match_byte;
            len_state = self.buffers.s_decode_bitstream_slow.len_state;
            slot = self.buffers.s_decode_bitstream_slow.slot;
            len = self.buffers.s_decode_bitstream_slow.len;
            lanl_offset = self.buffers.s_decode_bitstream_slow.lanl_offset;
            num_extra_bits = self.buffers.s_decode_bitstream_slow.num_extra_bits;
            dist_extra_bits = self.buffers.s_decode_bitstream_slow.dist_extra_bits;
            i = self.buffers.s_decode_bitstream_slow.i;
            index_lit = self.buffers.s_decode_bitstream_slow.index_lit;
            index_len = self.buffers.s_decode_bitstream_slow.index_len;
            index_small_dist_base = self.buffers.s_decode_bitstream_slow.index_small_dist_base;
            index_small_dist_extra = self.buffers.s_decode_bitstream_slow.index_small_dist_extra;
            index_large_dist = self.buffers.s_decode_bitstream_slow.index_large_dist;
            dist = self.buffers.s_decode_bitstream_slow.dist;
        }
        sw: switch (resume_point) {
            0 => {
                prev_byte = self.state.stashed_bytes[0];
                match_byte = @as(u32, self.state.stashed_bytes[1]);
                v_bits = self.state.stashed_bits;
                range = self.state.stashed_range;
                v_state = self.state.stashed_state;
                rep0 = self.state.stashed_rep0;
                rep1 = self.state.stashed_rep1;
                rep2 = self.state.stashed_rep2;
                rep3 = self.state.stashed_rep3;
                pos = self.state.stashed_pos;
                pos_end = self.state.stashed_pos_end;
                lc = self.state.lc;
                lp_mask = (@as(u64, 1) << @intCast(self.state.lp)) -% 1;
                pb_mask = (@as(u64, 1) << @intCast(self.state.pb)) -% 1;
                continue :sw 1002;
            },
            1 => {
                if (src_ptr == src_end) {
                    status = Status.suspension_short_read;
                    continue :sw 1008;
                }
                t_0 = src_ptr[0];
                src_ptr += 1;
                c8 = t_0;
                v_bits = (v_bits << 8) | (@as(u32, c8));
                range <<= 8;
                continue :sw 1007;
            },
            2 => {
                if (src_ptr == src_end) {
                    status = Status.suspension_short_read;
                    continue :sw 1008;
                }
                t_1 = src_ptr[0];
                src_ptr += 1;
                c8 = t_1;
                v_bits = (v_bits << 8) | (@as(u32, c8));
                range <<= 8;
                continue :sw 1013;
            },
            3 => {
                if (src_ptr == src_end) {
                    status = Status.suspension_short_read;
                    continue :sw 1008;
                }
                t_2 = src_ptr[0];
                src_ptr += 1;
                c8 = t_2;
                v_bits = (v_bits << 8) | (@as(u32, c8));
                range <<= 8;
                continue :sw 1018;
            },
            4 => {
                if (dst_ptr == dst_end) {
                    status = Status.suspension_short_write;
                    continue :sw 1008;
                }
                dst_ptr[0] = @as(u8, @truncate(self.buffers.s_decode_bitstream_slow.scratch));
                dst_ptr += 1;
                pos +%= 1;
                v_state = @as(u32, STATE_TRANSITION_LITERAL[@intCast(v_state)]);
                continue :sw 1002;
            },
            5 => {
                if (src_ptr == src_end) {
                    status = Status.suspension_short_read;
                    continue :sw 1008;
                }
                t_3 = src_ptr[0];
                src_ptr += 1;
                c8 = t_3;
                v_bits = (v_bits << 8) | (@as(u32, c8));
                range <<= 8;
                continue :sw 1024;
            },
            6 => {
                if (src_ptr == src_end) {
                    status = Status.suspension_short_read;
                    continue :sw 1008;
                }
                t_4 = src_ptr[0];
                src_ptr += 1;
                c8 = t_4;
                v_bits = (v_bits << 8) | (@as(u32, c8));
                range <<= 8;
                continue :sw 1031;
            },
            7 => {
                if (src_ptr == src_end) {
                    status = Status.suspension_short_read;
                    continue :sw 1008;
                }
                t_5 = src_ptr[0];
                src_ptr += 1;
                c8 = t_5;
                v_bits = (v_bits << 8) | (@as(u32, c8));
                range <<= 8;
                continue :sw 1037;
            },
            8 => {
                if (src_ptr == src_end) {
                    status = Status.suspension_short_read;
                    continue :sw 1008;
                }
                t_6 = src_ptr[0];
                src_ptr += 1;
                c8 = t_6;
                v_bits = (v_bits << 8) | (@as(u32, c8));
                range <<= 8;
                continue :sw 1039;
            },
            9 => {
                if (src_ptr == src_end) {
                    status = Status.suspension_short_read;
                    continue :sw 1008;
                }
                t_7 = src_ptr[0];
                src_ptr += 1;
                c8 = t_7;
                v_bits = (v_bits << 8) | (@as(u32, c8));
                range <<= 8;
                continue :sw 1044;
            },
            10 => {
                if (src_ptr == src_end) {
                    status = Status.suspension_short_read;
                    continue :sw 1008;
                }
                t_8 = src_ptr[0];
                src_ptr += 1;
                c8 = t_8;
                v_bits = (v_bits << 8) | (@as(u32, c8));
                range <<= 8;
                continue :sw 1048;
            },
            11 => {
                if (src_ptr == src_end) {
                    status = Status.suspension_short_read;
                    continue :sw 1008;
                }
                t_9 = src_ptr[0];
                src_ptr += 1;
                c8 = t_9;
                v_bits = (v_bits << 8) | (@as(u32, c8));
                range <<= 8;
                continue :sw 1050;
            },
            12 => {
                if (src_ptr == src_end) {
                    status = Status.suspension_short_read;
                    continue :sw 1008;
                }
                t_10 = src_ptr[0];
                src_ptr += 1;
                c8 = t_10;
                v_bits = (v_bits << 8) | (@as(u32, c8));
                range <<= 8;
                continue :sw 1055;
            },
            13 => {
                if (src_ptr == src_end) {
                    status = Status.suspension_short_read;
                    continue :sw 1008;
                }
                t_11 = src_ptr[0];
                src_ptr += 1;
                c8 = t_11;
                v_bits = (v_bits << 8) | (@as(u32, c8));
                range <<= 8;
                continue :sw 1057;
            },
            14 => {
                if (src_ptr == src_end) {
                    status = Status.suspension_short_read;
                    continue :sw 1008;
                }
                t_12 = src_ptr[0];
                src_ptr += 1;
                c8 = t_12;
                v_bits = (v_bits << 8) | (@as(u32, c8));
                range <<= 8;
                continue :sw 1062;
            },
            15 => {
                if (src_ptr == src_end) {
                    status = Status.suspension_short_read;
                    continue :sw 1008;
                }
                t_13 = src_ptr[0];
                src_ptr += 1;
                c8 = t_13;
                v_bits = (v_bits << 8) | (@as(u32, c8));
                range <<= 8;
                continue :sw 1073;
            },
            16 => {
                if (src_ptr == src_end) {
                    status = Status.suspension_short_read;
                    continue :sw 1008;
                }
                t_14 = src_ptr[0];
                src_ptr += 1;
                c8 = t_14;
                v_bits = (v_bits << 8) | (@as(u32, c8));
                range <<= 8;
                continue :sw 1080;
            },
            17 => {
                if (src_ptr == src_end) {
                    status = Status.suspension_short_read;
                    continue :sw 1008;
                }
                t_15 = src_ptr[0];
                src_ptr += 1;
                c8 = t_15;
                v_bits = (v_bits << 8) | (@as(u32, c8));
                range <<= 8;
                continue :sw 1084;
            },
            18 => {
                if (src_ptr == src_end) {
                    status = Status.suspension_short_read;
                    continue :sw 1008;
                }
                t_16 = src_ptr[0];
                src_ptr += 1;
                c8 = t_16;
                v_bits = (v_bits << 8) | (@as(u32, c8));
                range <<= 8;
                continue :sw 1087;
            },
            19 => {
                if (src_ptr == src_end) {
                    status = Status.suspension_short_read;
                    continue :sw 1008;
                }
                t_17 = src_ptr[0];
                src_ptr += 1;
                c8 = t_17;
                v_bits = (v_bits << 8) | (@as(u32, c8));
                range <<= 8;
                continue :sw 1092;
            },
            20 => {
                if (src_ptr == src_end) {
                    status = Status.suspension_short_read;
                    continue :sw 1008;
                }
                t_18 = src_ptr[0];
                src_ptr += 1;
                c8 = t_18;
                v_bits = (v_bits << 8) | (@as(u32, c8));
                range <<= 8;
                continue :sw 1096;
            },
            21 => {
                if (src_ptr == src_end) {
                    status = Status.suspension_short_read;
                    continue :sw 1008;
                }
                t_19 = src_ptr[0];
                src_ptr += 1;
                c8 = t_19;
                v_bits = (v_bits << 8) | (@as(u32, c8));
                range <<= 8;
                continue :sw 1115;
            },
            22 => {
                if (src_ptr == src_end) {
                    status = Status.suspension_short_read;
                    continue :sw 1008;
                }
                t_20 = src_ptr[0];
                src_ptr += 1;
                c8 = t_20;
                v_bits = (v_bits << 8) | (@as(u32, c8));
                range <<= 8;
                continue :sw 1100;
            },
            23 => {
                if (src_ptr == src_end) {
                    status = Status.suspension_short_read;
                    continue :sw 1008;
                }
                t_21 = src_ptr[0];
                src_ptr += 1;
                c8 = t_21;
                v_bits = (v_bits << 8) | (@as(u32, c8));
                range <<= 8;
                continue :sw 1105;
            },
            24 => {
                if (src_ptr == src_end) {
                    status = Status.suspension_short_read;
                    continue :sw 1008;
                }
                t_22 = src_ptr[0];
                src_ptr += 1;
                c8 = t_22;
                v_bits = (v_bits << 8) | (@as(u32, c8));
                range <<= 8;
                continue :sw 1107;
            },
            25 => {
                if (src_ptr == src_end) {
                    status = Status.suspension_short_read;
                    continue :sw 1008;
                }
                t_23 = src_ptr[0];
                src_ptr += 1;
                c8 = t_23;
                v_bits = (v_bits << 8) | (@as(u32, c8));
                range <<= 8;
                continue :sw 1112;
            },
            26 => {
                if (src_ptr == src_end) {
                    status = Status.suspension_short_read;
                    continue :sw 1008;
                }
                t_24 = src_ptr[0];
                src_ptr += 1;
                c8 = t_24;
                v_bits = (v_bits << 8) | (@as(u32, c8));
                range <<= 8;
                continue :sw 1114;
            },
            27 => {
                if (src_ptr == src_end) {
                    status = Status.suspension_short_read;
                    continue :sw 1008;
                }
                t_25 = src_ptr[0];
                src_ptr += 1;
                c8 = t_25;
                v_bits = (v_bits << 8) | (@as(u32, c8));
                range <<= 8;
                continue :sw 1121;
            },
            28 => {
                if (src_ptr == src_end) {
                    status = Status.suspension_short_read;
                    continue :sw 1008;
                }
                t_26 = src_ptr[0];
                src_ptr += 1;
                c8 = t_26;
                v_bits = (v_bits << 8) | (@as(u32, c8));
                range <<= 8;
                continue :sw 1123;
            },
            29 => {
                if (src_ptr == src_end) {
                    status = Status.suspension_short_read;
                    continue :sw 1008;
                }
                t_27 = src_ptr[0];
                src_ptr += 1;
                c8 = t_27;
                v_bits = (v_bits << 8) | (@as(u32, c8));
                range <<= 8;
                continue :sw 1128;
            },
            30 => {
                if (src_ptr == src_end) {
                    status = Status.suspension_short_read;
                    continue :sw 1008;
                }
                t_28 = src_ptr[0];
                src_ptr += 1;
                c8 = t_28;
                v_bits = (v_bits << 8) | (@as(u32, c8));
                range <<= 8;
                continue :sw 1132;
            },
            31 => {
                if (src_ptr == src_end) {
                    status = Status.suspension_short_read;
                    continue :sw 1008;
                }
                t_29 = src_ptr[0];
                src_ptr += 1;
                c8 = t_29;
                v_bits = (v_bits << 8) | (@as(u32, c8));
                range <<= 8;
                continue :sw 1134;
            },
            32 => {
                if (src_ptr == src_end) {
                    status = Status.suspension_short_read;
                    continue :sw 1008;
                }
                t_30 = src_ptr[0];
                src_ptr += 1;
                c8 = t_30;
                v_bits = (v_bits << 8) | (@as(u32, c8));
                range <<= 8;
                continue :sw 1139;
            },
            33 => {
                if (src_ptr == src_end) {
                    status = Status.suspension_short_read;
                    continue :sw 1008;
                }
                t_31 = src_ptr[0];
                src_ptr += 1;
                c8 = t_31;
                v_bits = (v_bits << 8) | (@as(u32, c8));
                range <<= 8;
                continue :sw 1141;
            },
            34 => continue :sw 1147,
            1002 => {
                if (!(self.state.p_decode_bitstream_slow != 0)) continue :sw 1003 else continue :sw 1085;
            },
            1003 => {
                if (pos >= pos_end) {
                    self.state.end_of_chunk = true;
                    continue :sw 1085;
                }
                index_ao00 = (v_state << 4) | (@as(u32, @truncate(pos & pb_mask)));
                v_prob = @as(u32, self.buffers.probs_ao00[@intCast(index_ao00)]);
                threshold = (range >> 11) *% v_prob;
                if (v_bits < threshold) continue :sw 1004 else continue :sw 1005;
            },
            1004 => {
                range = threshold;
                v_prob +%= (2048 -% v_prob) >> 5;
                self.buffers.probs_ao00[@intCast(index_ao00)] = @as(u16, @truncate(v_prob));
                if ((range >> 24) == 0) continue :sw 1006 else continue :sw 1007;
            },
            1005 => {
                v_bits -%= threshold;
                range -%= threshold;
                v_prob -%= v_prob >> 5;
                self.buffers.probs_ao00[@intCast(index_ao00)] = @as(u16, @truncate(v_prob));
                if ((range >> 24) == 0) continue :sw 1022 else continue :sw 1024;
            },
            1006 => {
                resume_point = 1;
                continue :sw 1;
            },
            1007 => {
                index_lit = 15 & (((@as(u32, @truncate(pos & lp_mask))) << @intCast(lc)) | ((@as(u32, prev_byte)) >> @intCast(8 -% lc)));
                if (v_state >= 7) continue :sw 1009 else continue :sw 1011;
            },
            1008 => {
                self.state.p_decode_bitstream_slow = if (status.isSuspension()) resume_point else 0;
                self.buffers.s_decode_bitstream_slow.v_bits = v_bits;
                self.buffers.s_decode_bitstream_slow.range = range;
                self.buffers.s_decode_bitstream_slow.v_state = v_state;
                self.buffers.s_decode_bitstream_slow.rep0 = rep0;
                self.buffers.s_decode_bitstream_slow.rep1 = rep1;
                self.buffers.s_decode_bitstream_slow.rep2 = rep2;
                self.buffers.s_decode_bitstream_slow.rep3 = rep3;
                self.buffers.s_decode_bitstream_slow.rep = rep;
                self.buffers.s_decode_bitstream_slow.pos = pos;
                self.buffers.s_decode_bitstream_slow.pos_end = pos_end;
                self.buffers.s_decode_bitstream_slow.lc = lc;
                self.buffers.s_decode_bitstream_slow.lp_mask = lp_mask;
                self.buffers.s_decode_bitstream_slow.pb_mask = pb_mask;
                self.buffers.s_decode_bitstream_slow.tree_node = tree_node;
                self.buffers.s_decode_bitstream_slow.prev_byte = prev_byte;
                self.buffers.s_decode_bitstream_slow.match_byte = match_byte;
                self.buffers.s_decode_bitstream_slow.len_state = len_state;
                self.buffers.s_decode_bitstream_slow.slot = slot;
                self.buffers.s_decode_bitstream_slow.len = len;
                self.buffers.s_decode_bitstream_slow.lanl_offset = lanl_offset;
                self.buffers.s_decode_bitstream_slow.num_extra_bits = num_extra_bits;
                self.buffers.s_decode_bitstream_slow.dist_extra_bits = dist_extra_bits;
                self.buffers.s_decode_bitstream_slow.i = i;
                self.buffers.s_decode_bitstream_slow.index_lit = index_lit;
                self.buffers.s_decode_bitstream_slow.index_len = index_len;
                self.buffers.s_decode_bitstream_slow.index_small_dist_base = index_small_dist_base;
                self.buffers.s_decode_bitstream_slow.index_small_dist_extra = index_small_dist_extra;
                self.buffers.s_decode_bitstream_slow.index_large_dist = index_large_dist;
                self.buffers.s_decode_bitstream_slow.dist = dist;
                continue :sw 1145;
            },
            1009 => {
                lanl_offset = 256;
                tree_node = 1;
                continue :sw 1013;
            },
            1010 => {
                prev_byte = @as(u8, @truncate(tree_node));
                self.buffers.s_decode_bitstream_slow.scratch = @as(u64, prev_byte);
                resume_point = 4;
                continue :sw 4;
            },
            1011 => {
                tree_node = 1;
                continue :sw 1018;
            },
            1013 => {
                if (tree_node < 256) continue :sw 1014 else continue :sw 1010;
            },
            1014 => {
                match_byte <<= 1;
                lanl_old_offset = lanl_offset;
                lanl_offset &= match_byte;
                lanl_index = (lanl_offset +% lanl_old_offset) +% tree_node;
                v_prob = @as(u32, self.buffers.probs_lit[@intCast(index_lit)][@intCast(lanl_index)]);
                threshold = (range >> 11) *% v_prob;
                if (v_bits < threshold) {
                    lanl_offset = (lanl_offset ^ lanl_old_offset) & 256;
                    range = threshold;
                    v_prob +%= (2048 -% v_prob) >> 5;
                    self.buffers.probs_lit[@intCast(index_lit)][@intCast(lanl_index)] = @as(u16, @truncate(v_prob));
                    tree_node = tree_node << 1;
                } else {
                    v_bits -%= threshold;
                    range -%= threshold;
                    v_prob -%= v_prob >> 5;
                    self.buffers.probs_lit[@intCast(index_lit)][@intCast(lanl_index)] = @as(u16, @truncate(v_prob));
                    tree_node = (tree_node << 1) | 1;
                }
                if ((range >> 24) == 0) continue :sw 1015 else continue :sw 1013;
            },
            1015 => {
                resume_point = 2;
                continue :sw 2;
            },
            1018 => {
                if (tree_node < 256) continue :sw 1019 else continue :sw 1010;
            },
            1019 => {
                v_prob = @as(u32, self.buffers.probs_lit[@intCast(index_lit)][@intCast(tree_node)]);
                threshold = (range >> 11) *% v_prob;
                if (v_bits < threshold) {
                    range = threshold;
                    v_prob +%= (2048 -% v_prob) >> 5;
                    self.buffers.probs_lit[@intCast(index_lit)][@intCast(tree_node)] = @as(u16, @truncate(v_prob));
                    tree_node = tree_node << 1;
                } else {
                    v_bits -%= threshold;
                    range -%= threshold;
                    v_prob -%= v_prob >> 5;
                    self.buffers.probs_lit[@intCast(index_lit)][@intCast(tree_node)] = @as(u16, @truncate(v_prob));
                    tree_node = (tree_node << 1) | 1;
                }
                if ((range >> 24) == 0) continue :sw 1020 else continue :sw 1018;
            },
            1020 => {
                resume_point = 3;
                continue :sw 3;
            },
            1022 => {
                resume_point = 5;
                continue :sw 5;
            },
            1024 => {
                v_prob = @as(u32, self.buffers.probs_ao20[@intCast(v_state)]);
                threshold = (range >> 11) *% v_prob;
                if (v_bits < threshold) continue :sw 1027 else continue :sw 1028;
            },
            1025 => continue :sw 1026,
            1026 => {
                dist = rep0 +% 1;
                if (((@as(u64, dist)) > pos) or ((@as(u64, dist)) > (@as(u64, self.state.dict_size)))) {
                    status = error_bad_distance;
                    continue :sw 1145;
                }
                pos +%= @as(u64, len);
                continue :sw 1147;
            },
            1027 => {
                range = threshold;
                v_prob +%= (2048 -% v_prob) >> 5;
                self.buffers.probs_ao20[@intCast(v_state)] = @as(u16, @truncate(v_prob));
                if ((range >> 24) == 0) continue :sw 1029 else continue :sw 1031;
            },
            1028 => {
                v_bits -%= threshold;
                range -%= threshold;
                v_prob -%= v_prob >> 5;
                self.buffers.probs_ao20[@intCast(v_state)] = @as(u16, @truncate(v_prob));
                if ((range >> 24) == 0) continue :sw 1086 else continue :sw 1087;
            },
            1029 => {
                resume_point = 6;
                continue :sw 6;
            },
            1031 => {
                v_prob = @as(u32, self.buffers.probs_match_len_low[0][0]);
                threshold = (range >> 11) *% v_prob;
                if (v_bits < threshold) continue :sw 1034 else continue :sw 1035;
            },
            1033 => {
                slot = 1;
                continue :sw 1062;
            },
            1034 => {
                range = threshold;
                v_prob +%= (2048 -% v_prob) >> 5;
                self.buffers.probs_match_len_low[0][0] = @as(u16, @truncate(v_prob));
                if ((range >> 24) == 0) continue :sw 1036 else continue :sw 1037;
            },
            1035 => {
                v_bits -%= threshold;
                range -%= threshold;
                v_prob -%= v_prob >> 5;
                self.buffers.probs_match_len_low[0][0] = @as(u16, @truncate(v_prob));
                if ((range >> 24) == 0) continue :sw 1043 else continue :sw 1044;
            },
            1036 => {
                resume_point = 7;
                continue :sw 7;
            },
            1037 => {
                index_len = @as(u32, @truncate(pos & pb_mask));
                tree_node = 1;
                continue :sw 1039;
            },
            1038 => {
                len_state = @as(u32, CLAMP_NO_MORE_THAN_3[@as(usize, @intCast(tree_node & 7))]);
                len = (tree_node & 7) +% 2;
                continue :sw 1033;
            },
            1039 => {
                if (tree_node < 8) continue :sw 1040 else continue :sw 1038;
            },
            1040 => {
                v_prob = @as(u32, self.buffers.probs_match_len_low[@intCast(index_len)][@intCast(tree_node)]);
                threshold = (range >> 11) *% v_prob;
                if (v_bits < threshold) {
                    range = threshold;
                    v_prob +%= (2048 -% v_prob) >> 5;
                    self.buffers.probs_match_len_low[@intCast(index_len)][@intCast(tree_node)] = @as(u16, @truncate(v_prob));
                    tree_node = tree_node << 1;
                } else {
                    v_bits -%= threshold;
                    range -%= threshold;
                    v_prob -%= v_prob >> 5;
                    self.buffers.probs_match_len_low[@intCast(index_len)][@intCast(tree_node)] = @as(u16, @truncate(v_prob));
                    tree_node = (tree_node << 1) | 1;
                }
                if ((range >> 24) == 0) continue :sw 1041 else continue :sw 1039;
            },
            1041 => {
                resume_point = 8;
                continue :sw 8;
            },
            1043 => {
                resume_point = 9;
                continue :sw 9;
            },
            1044 => {
                v_prob = @as(u32, self.buffers.probs_match_len_mid[0][0]);
                threshold = (range >> 11) *% v_prob;
                if (v_bits < threshold) continue :sw 1045 else continue :sw 1046;
            },
            1045 => {
                range = threshold;
                v_prob +%= (2048 -% v_prob) >> 5;
                self.buffers.probs_match_len_mid[0][0] = @as(u16, @truncate(v_prob));
                if ((range >> 24) == 0) continue :sw 1047 else continue :sw 1048;
            },
            1046 => {
                v_bits -%= threshold;
                range -%= threshold;
                v_prob -%= v_prob >> 5;
                self.buffers.probs_match_len_mid[0][0] = @as(u16, @truncate(v_prob));
                if ((range >> 24) == 0) continue :sw 1054 else continue :sw 1055;
            },
            1047 => {
                resume_point = 10;
                continue :sw 10;
            },
            1048 => {
                index_len = @as(u32, @truncate(pos & pb_mask));
                tree_node = 1;
                continue :sw 1050;
            },
            1049 => {
                len = (tree_node & 7) +% 10;
                len_state = 3;
                continue :sw 1033;
            },
            1050 => {
                if (tree_node < 8) continue :sw 1051 else continue :sw 1049;
            },
            1051 => {
                v_prob = @as(u32, self.buffers.probs_match_len_mid[@intCast(index_len)][@intCast(tree_node)]);
                threshold = (range >> 11) *% v_prob;
                if (v_bits < threshold) {
                    range = threshold;
                    v_prob +%= (2048 -% v_prob) >> 5;
                    self.buffers.probs_match_len_mid[@intCast(index_len)][@intCast(tree_node)] = @as(u16, @truncate(v_prob));
                    tree_node = tree_node << 1;
                } else {
                    v_bits -%= threshold;
                    range -%= threshold;
                    v_prob -%= v_prob >> 5;
                    self.buffers.probs_match_len_mid[@intCast(index_len)][@intCast(tree_node)] = @as(u16, @truncate(v_prob));
                    tree_node = (tree_node << 1) | 1;
                }
                if ((range >> 24) == 0) continue :sw 1052 else continue :sw 1050;
            },
            1052 => {
                resume_point = 11;
                continue :sw 11;
            },
            1054 => {
                resume_point = 12;
                continue :sw 12;
            },
            1055 => {
                tree_node = 1;
                continue :sw 1057;
            },
            1056 => {
                len = (tree_node & 255) +% 18;
                len_state = 3;
                continue :sw 1033;
            },
            1057 => {
                if (tree_node < 256) continue :sw 1058 else continue :sw 1056;
            },
            1058 => {
                v_prob = @as(u32, self.buffers.probs_match_len_high[0][@intCast(tree_node)]);
                threshold = (range >> 11) *% v_prob;
                if (v_bits < threshold) {
                    range = threshold;
                    v_prob +%= (2048 -% v_prob) >> 5;
                    self.buffers.probs_match_len_high[0][@intCast(tree_node)] = @as(u16, @truncate(v_prob));
                    tree_node = tree_node << 1;
                } else {
                    v_bits -%= threshold;
                    range -%= threshold;
                    v_prob -%= v_prob >> 5;
                    self.buffers.probs_match_len_high[0][@intCast(tree_node)] = @as(u16, @truncate(v_prob));
                    tree_node = (tree_node << 1) | 1;
                }
                if ((range >> 24) == 0) continue :sw 1059 else continue :sw 1057;
            },
            1059 => {
                resume_point = 13;
                continue :sw 13;
            },
            1061 => {
                slot &= 63;
                rep = slot;
                if (slot < 4) continue :sw 1067 else continue :sw 1068;
            },
            1062 => {
                if (slot < 64) continue :sw 1063 else continue :sw 1061;
            },
            1063 => {
                v_prob = @as(u32, self.buffers.probs_slot[@intCast(len_state)][@intCast(slot)]);
                threshold = (range >> 11) *% v_prob;
                if (v_bits < threshold) {
                    range = threshold;
                    v_prob +%= (2048 -% v_prob) >> 5;
                    self.buffers.probs_slot[@intCast(len_state)][@intCast(slot)] = @as(u16, @truncate(v_prob));
                    slot = slot << 1;
                } else {
                    v_bits -%= threshold;
                    range -%= threshold;
                    v_prob -%= v_prob >> 5;
                    self.buffers.probs_slot[@intCast(len_state)][@intCast(slot)] = @as(u16, @truncate(v_prob));
                    slot = (slot << 1) | 1;
                }
                if ((range >> 24) == 0) continue :sw 1064 else continue :sw 1062;
            },
            1064 => {
                resume_point = 14;
                continue :sw 14;
            },
            1067 => {
                if (rep >= 4294967295) {
                    self.state.end_of_chunk = true;
                    continue :sw 1085;
                }
                rep3 = rep2;
                rep2 = rep1;
                rep1 = rep0;
                rep0 = rep;
                v_state = @as(u32, STATE_TRANSITION_MATCH[@intCast(v_state)]);
                continue :sw 1026;
            },
            1068 => {
                if (slot < 14) continue :sw 1069 else continue :sw 1071;
            },
            1069 => {
                num_extra_bits = (slot >> 1) -% 1;
                rep = (2 | (slot & 1)) << @intCast(num_extra_bits);
                index_small_dist_base = rep -% slot;
                index_small_dist_extra = 1;
                dist_extra_bits = 0;
                i = 0;
                continue :sw 1073;
            },
            1071 => {
                num_extra_bits = (slot >> 1) -% 1;
                rep = (2 | (slot & 1)) << @intCast(num_extra_bits);
                dist_extra_bits = 0;
                continue :sw 1078;
            },
            1072 => {
                rep +%= dist_extra_bits;
                continue :sw 1067;
            },
            1073 => {
                if (i < num_extra_bits) continue :sw 1074 else continue :sw 1072;
            },
            1074 => {
                index_small_dist = (index_small_dist_base +% index_small_dist_extra) & 127;
                v_prob = @as(u32, self.buffers.probs_small_dist[@intCast(index_small_dist)]);
                threshold = (range >> 11) *% v_prob;
                if (v_bits < threshold) {
                    range = threshold;
                    v_prob +%= (2048 -% v_prob) >> 5;
                    self.buffers.probs_small_dist[@intCast(index_small_dist)] = @as(u16, @truncate(v_prob));
                    index_small_dist_extra = index_small_dist_extra << 1;
                    i +%= 1;
                } else {
                    v_bits -%= threshold;
                    range -%= threshold;
                    v_prob -%= v_prob >> 5;
                    self.buffers.probs_small_dist[@intCast(index_small_dist)] = @as(u16, @truncate(v_prob));
                    index_small_dist_extra = (index_small_dist_extra << 1) | 1;
                    dist_extra_bits |= @as(u32, 1) << @intCast(i);
                    i +%= 1;
                }
                if ((range >> 24) == 0) continue :sw 1075 else continue :sw 1073;
            },
            1075 => {
                resume_point = 15;
                continue :sw 15;
            },
            1077 => {
                dist_extra_bits <<= 4;
                index_large_dist = 1;
                continue :sw 1082;
            },
            1078 => {
                range >>= 1;
                v_bits -%= range;
                high_bit_was_on = 0 -% (v_bits >> 31);
                v_bits +%= range & high_bit_was_on;
                dist_extra_bits = (dist_extra_bits << 1) | ((high_bit_was_on +% 1) & 1);
                if ((range >> 24) == 0) continue :sw 1079 else continue :sw 1080;
            },
            1079 => {
                resume_point = 16;
                continue :sw 16;
            },
            1080 => {
                num_extra_bits -%= 1;
                if (num_extra_bits <= 4) {
                    continue :sw 1077;
                }
                continue :sw 1078;
            },
            1081 => {
                rep +%= dist_extra_bits;
                continue :sw 1067;
            },
            1082 => {
                v_prob = @as(u32, self.buffers.probs_large_dist[@intCast(index_large_dist)]);
                threshold = (range >> 11) *% v_prob;
                if (v_bits < threshold) {
                    range = threshold;
                    v_prob +%= (2048 -% v_prob) >> 5;
                    self.buffers.probs_large_dist[@intCast(index_large_dist)] = @as(u16, @truncate(v_prob));
                    index_large_dist = 15 & (index_large_dist << 1);
                } else {
                    v_bits -%= threshold;
                    range -%= threshold;
                    v_prob -%= v_prob >> 5;
                    self.buffers.probs_large_dist[@intCast(index_large_dist)] = @as(u16, @truncate(v_prob));
                    index_large_dist = 15 & ((index_large_dist << 1) | 1);
                    dist_extra_bits |= @as(u32, 1) << @intCast(4 -% num_extra_bits);
                }
                if ((range >> 24) == 0) continue :sw 1083 else continue :sw 1084;
            },
            1083 => {
                resume_point = 17;
                continue :sw 17;
            },
            1084 => {
                num_extra_bits -%= 1;
                if (num_extra_bits <= 0) {
                    continue :sw 1081;
                }
                continue :sw 1082;
            },
            1085 => {
                self.state.stashed_bytes[0] = prev_byte;
                self.state.stashed_bytes[1] = @as(u8, @truncate(match_byte));
                self.state.stashed_bits = v_bits;
                self.state.stashed_range = range;
                self.state.stashed_state = v_state;
                self.state.stashed_rep0 = rep0;
                self.state.stashed_rep1 = rep1;
                self.state.stashed_rep2 = rep2;
                self.state.stashed_rep3 = rep3;
                self.state.stashed_pos = pos;
                self.state.stashed_pos_end = pos_end;
                continue :sw 1149;
            },
            1086 => {
                resume_point = 18;
                continue :sw 18;
            },
            1087 => {
                v_prob = @as(u32, self.buffers.probs_ao40[@intCast(v_state)]);
                threshold = (range >> 11) *% v_prob;
                if (v_bits < threshold) continue :sw 1088 else continue :sw 1090;
            },
            1088 => {
                range = threshold;
                v_prob +%= (2048 -% v_prob) >> 5;
                self.buffers.probs_ao40[@intCast(v_state)] = @as(u16, @truncate(v_prob));
                if ((range >> 24) == 0) continue :sw 1091 else continue :sw 1092;
            },
            1090 => {
                v_bits -%= threshold;
                range -%= threshold;
                v_prob -%= v_prob >> 5;
                self.buffers.probs_ao40[@intCast(v_state)] = @as(u16, @truncate(v_prob));
                if ((range >> 24) == 0) continue :sw 1099 else continue :sw 1100;
            },
            1091 => {
                resume_point = 19;
                continue :sw 19;
            },
            1092 => {
                index_ao41 = (v_state << 4) | (@as(u32, @truncate(pos & pb_mask)));
                v_prob = @as(u32, self.buffers.probs_ao41[@intCast(index_ao41)]);
                threshold = (range >> 11) *% v_prob;
                if (v_bits < threshold) continue :sw 1093 else continue :sw 1094;
            },
            1093 => {
                range = threshold;
                v_prob +%= (2048 -% v_prob) >> 5;
                self.buffers.probs_ao41[@intCast(index_ao41)] = @as(u16, @truncate(v_prob));
                if ((range >> 24) == 0) continue :sw 1095 else continue :sw 1096;
            },
            1094 => {
                v_bits -%= threshold;
                range -%= threshold;
                v_prob -%= v_prob >> 5;
                self.buffers.probs_ao41[@intCast(index_ao41)] = @as(u16, @truncate(v_prob));
                if ((range >> 24) == 0) continue :sw 1097 else continue :sw 1115;
            },
            1095 => {
                resume_point = 20;
                continue :sw 20;
            },
            1096 => {
                len = 1;
                v_state = @as(u32, STATE_TRANSITION_SHORTREP[@intCast(v_state)]);
                continue :sw 1026;
            },
            1097 => {
                resume_point = 21;
                continue :sw 21;
            },
            1099 => {
                resume_point = 22;
                continue :sw 22;
            },
            1100 => {
                v_prob = @as(u32, self.buffers.probs_ao60[@intCast(v_state)]);
                threshold = (range >> 11) *% v_prob;
                if (v_bits < threshold) continue :sw 1101 else continue :sw 1103;
            },
            1101 => {
                range = threshold;
                v_prob +%= (2048 -% v_prob) >> 5;
                self.buffers.probs_ao60[@intCast(v_state)] = @as(u16, @truncate(v_prob));
                if ((range >> 24) == 0) continue :sw 1104 else continue :sw 1105;
            },
            1103 => {
                v_bits -%= threshold;
                range -%= threshold;
                v_prob -%= v_prob >> 5;
                self.buffers.probs_ao60[@intCast(v_state)] = @as(u16, @truncate(v_prob));
                if ((range >> 24) == 0) continue :sw 1106 else continue :sw 1107;
            },
            1104 => {
                resume_point = 23;
                continue :sw 23;
            },
            1105 => {
                reptmp = rep1;
                rep1 = rep0;
                rep0 = reptmp;
                continue :sw 1115;
            },
            1106 => {
                resume_point = 24;
                continue :sw 24;
            },
            1107 => {
                v_prob = @as(u32, self.buffers.probs_ao63[@intCast(v_state)]);
                threshold = (range >> 11) *% v_prob;
                if (v_bits < threshold) continue :sw 1108 else continue :sw 1110;
            },
            1108 => {
                range = threshold;
                v_prob +%= (2048 -% v_prob) >> 5;
                self.buffers.probs_ao63[@intCast(v_state)] = @as(u16, @truncate(v_prob));
                if ((range >> 24) == 0) continue :sw 1111 else continue :sw 1112;
            },
            1110 => {
                v_bits -%= threshold;
                range -%= threshold;
                v_prob -%= v_prob >> 5;
                self.buffers.probs_ao63[@intCast(v_state)] = @as(u16, @truncate(v_prob));
                if ((range >> 24) == 0) continue :sw 1113 else continue :sw 1114;
            },
            1111 => {
                resume_point = 25;
                continue :sw 25;
            },
            1112 => {
                reptmp = rep2;
                rep2 = rep1;
                rep1 = rep0;
                rep0 = reptmp;
                continue :sw 1115;
            },
            1113 => {
                resume_point = 26;
                continue :sw 26;
            },
            1114 => {
                reptmp = rep3;
                rep3 = rep2;
                rep2 = rep1;
                rep1 = rep0;
                rep0 = reptmp;
                continue :sw 1115;
            },
            1115 => {
                v_prob = @as(u32, self.buffers.probs_longrep_len_low[0][0]);
                threshold = (range >> 11) *% v_prob;
                if (v_bits < threshold) continue :sw 1118 else continue :sw 1119;
            },
            1118 => {
                range = threshold;
                v_prob +%= (2048 -% v_prob) >> 5;
                self.buffers.probs_longrep_len_low[0][0] = @as(u16, @truncate(v_prob));
                if ((range >> 24) == 0) continue :sw 1120 else continue :sw 1121;
            },
            1119 => {
                v_bits -%= threshold;
                range -%= threshold;
                v_prob -%= v_prob >> 5;
                self.buffers.probs_longrep_len_low[0][0] = @as(u16, @truncate(v_prob));
                if ((range >> 24) == 0) continue :sw 1127 else continue :sw 1128;
            },
            1120 => {
                resume_point = 27;
                continue :sw 27;
            },
            1121 => {
                index_len = @as(u32, @truncate(pos & pb_mask));
                tree_node = 1;
                continue :sw 1123;
            },
            1122 => {
                len = (tree_node & 7) +% 2;
                v_state = @as(u32, STATE_TRANSITION_LONGREP[@intCast(v_state)]);
                continue :sw 1025;
            },
            1123 => {
                if (tree_node < 8) continue :sw 1124 else continue :sw 1122;
            },
            1124 => {
                v_prob = @as(u32, self.buffers.probs_longrep_len_low[@intCast(index_len)][@intCast(tree_node)]);
                threshold = (range >> 11) *% v_prob;
                if (v_bits < threshold) {
                    range = threshold;
                    v_prob +%= (2048 -% v_prob) >> 5;
                    self.buffers.probs_longrep_len_low[@intCast(index_len)][@intCast(tree_node)] = @as(u16, @truncate(v_prob));
                    tree_node = tree_node << 1;
                } else {
                    v_bits -%= threshold;
                    range -%= threshold;
                    v_prob -%= v_prob >> 5;
                    self.buffers.probs_longrep_len_low[@intCast(index_len)][@intCast(tree_node)] = @as(u16, @truncate(v_prob));
                    tree_node = (tree_node << 1) | 1;
                }
                if ((range >> 24) == 0) continue :sw 1125 else continue :sw 1123;
            },
            1125 => {
                resume_point = 28;
                continue :sw 28;
            },
            1127 => {
                resume_point = 29;
                continue :sw 29;
            },
            1128 => {
                v_prob = @as(u32, self.buffers.probs_longrep_len_mid[0][0]);
                threshold = (range >> 11) *% v_prob;
                if (v_bits < threshold) continue :sw 1129 else continue :sw 1130;
            },
            1129 => {
                range = threshold;
                v_prob +%= (2048 -% v_prob) >> 5;
                self.buffers.probs_longrep_len_mid[0][0] = @as(u16, @truncate(v_prob));
                if ((range >> 24) == 0) continue :sw 1131 else continue :sw 1132;
            },
            1130 => {
                v_bits -%= threshold;
                range -%= threshold;
                v_prob -%= v_prob >> 5;
                self.buffers.probs_longrep_len_mid[0][0] = @as(u16, @truncate(v_prob));
                if ((range >> 24) == 0) continue :sw 1138 else continue :sw 1139;
            },
            1131 => {
                resume_point = 30;
                continue :sw 30;
            },
            1132 => {
                index_len = @as(u32, @truncate(pos & pb_mask));
                tree_node = 1;
                continue :sw 1134;
            },
            1133 => {
                len = (tree_node & 7) +% 10;
                v_state = @as(u32, STATE_TRANSITION_LONGREP[@intCast(v_state)]);
                continue :sw 1025;
            },
            1134 => {
                if (tree_node < 8) continue :sw 1135 else continue :sw 1133;
            },
            1135 => {
                v_prob = @as(u32, self.buffers.probs_longrep_len_mid[@intCast(index_len)][@intCast(tree_node)]);
                threshold = (range >> 11) *% v_prob;
                if (v_bits < threshold) {
                    range = threshold;
                    v_prob +%= (2048 -% v_prob) >> 5;
                    self.buffers.probs_longrep_len_mid[@intCast(index_len)][@intCast(tree_node)] = @as(u16, @truncate(v_prob));
                    tree_node = tree_node << 1;
                } else {
                    v_bits -%= threshold;
                    range -%= threshold;
                    v_prob -%= v_prob >> 5;
                    self.buffers.probs_longrep_len_mid[@intCast(index_len)][@intCast(tree_node)] = @as(u16, @truncate(v_prob));
                    tree_node = (tree_node << 1) | 1;
                }
                if ((range >> 24) == 0) continue :sw 1136 else continue :sw 1134;
            },
            1136 => {
                resume_point = 31;
                continue :sw 31;
            },
            1138 => {
                resume_point = 32;
                continue :sw 32;
            },
            1139 => {
                tree_node = 1;
                continue :sw 1141;
            },
            1140 => {
                len = (tree_node & 255) +% 18;
                v_state = @as(u32, STATE_TRANSITION_LONGREP[@intCast(v_state)]);
                continue :sw 1025;
            },
            1141 => {
                if (tree_node < 256) continue :sw 1142 else continue :sw 1140;
            },
            1142 => {
                v_prob = @as(u32, self.buffers.probs_longrep_len_high[0][@intCast(tree_node)]);
                threshold = (range >> 11) *% v_prob;
                if (v_bits < threshold) {
                    range = threshold;
                    v_prob +%= (2048 -% v_prob) >> 5;
                    self.buffers.probs_longrep_len_high[0][@intCast(tree_node)] = @as(u16, @truncate(v_prob));
                    tree_node = tree_node << 1;
                } else {
                    v_bits -%= threshold;
                    range -%= threshold;
                    v_prob -%= v_prob >> 5;
                    self.buffers.probs_longrep_len_high[0][@intCast(tree_node)] = @as(u16, @truncate(v_prob));
                    tree_node = (tree_node << 1) | 1;
                }
                if ((range >> 24) == 0) continue :sw 1143 else continue :sw 1141;
            },
            1143 => {
                resume_point = 33;
                continue :sw 33;
            },
            1145 => {
                dst.meta.wi = byteDistance(dst_ptr, dst.data.ptr);
                src.meta.ri = byteDistance(src_ptr, src.data.ptr);
                return status;
            },
            1146 => {
                if ((@as(u64, dist)) > (byteDistance(dst_ptr, dst_base))) {
                    adj_dist = @as(u32, @truncate((@as(u64, dist)) -% (byteDistance(dst_ptr, dst_base))));
                    if (adj_dist > self.state.dict_seen) {
                        status = error_bad_distance;
                        continue :sw 1145;
                    }
                    wb_index = (@as(u64, self.state.dict_workbuf_index)) -% (@as(u64, adj_dist));
                    while (wb_index >= 9223372036854775808) {
                        wb_index +%= @as(u64, self.state.dict_size);
                    }
                    if (wb_index >= workbuf.len) {
                        status = error_internal_error_inconsistent_dictionary_state;
                        continue :sw 1145;
                    }
                    if (len < adj_dist) {
                        _ = privIoWriterLimitedCopyU32FromSlice(&dst_ptr, dst_end, len +% 1, subsliceI(workbuf, wb_index));
                        if (!(@intFromPtr(dst_ptr) > @intFromPtr(dst_start))) {
                            status = error_internal_error_inconsistent_dictionary_state;
                            continue :sw 1145;
                        }
                        match_byte = @as(u32, (dst_ptr - 1)[0]);
                        dst_ptr -= 1;
                        if (!(@intFromPtr(dst_ptr) > @intFromPtr(dst_start))) {
                            status = error_internal_error_inconsistent_dictionary_state;
                            continue :sw 1145;
                        }
                        prev_byte = (dst_ptr - 1)[0];
                        continue :sw 1002;
                    } else if (len == adj_dist) {
                        _ = privIoWriterLimitedCopyU32FromSlice(&dst_ptr, dst_end, len, subsliceI(workbuf, wb_index));
                        _ = privIoWriterLimitedCopyU32FromHistory(&dst_ptr, dst_base, dst_end, 1, dist);
                        if (!(@intFromPtr(dst_ptr) > @intFromPtr(dst_start))) {
                            status = error_internal_error_inconsistent_dictionary_state;
                            continue :sw 1145;
                        }
                        match_byte = @as(u32, (dst_ptr - 1)[0]);
                        dst_ptr -= 1;
                        if (!(@intFromPtr(dst_ptr) > @intFromPtr(dst_start))) {
                            status = error_internal_error_inconsistent_dictionary_state;
                            continue :sw 1145;
                        }
                        prev_byte = (dst_ptr - 1)[0];
                        continue :sw 1002;
                    }
                    _ = privIoWriterLimitedCopyU32FromSlice(&dst_ptr, dst_end, adj_dist, subsliceI(workbuf, wb_index));
                    len -%= adj_dist;
                    if (((@as(u64, len)) > (byteDistance(dst_end, dst_ptr))) or ((@as(u64, dist)) > (byteDistance(dst_ptr, dst_base)))) {
                        status = error_internal_error_inconsistent_dictionary_state;
                        continue :sw 1145;
                    }
                }
                match_cusp = privIoWriterLimitedCopyU32FromHistoryFastReturnCusp(&dst_ptr, dst_base, dst_end, len, dist);
                match_byte = match_cusp >> 8;
                prev_byte = @as(u8, @truncate(match_cusp));
                continue :sw 1002;
            },
            1147 => {
                if (274 > (byteDistance(dst_end, dst_ptr))) continue :sw 1148 else continue :sw 1146;
            },
            1148 => {
                status = Status.suspension_short_write;
                resume_point = 34;
                continue :sw 1008;
            },
            1149 => {
                self.state.p_decode_bitstream_slow = 0;
                continue :sw 1145;
            },
            else => unreachable,
        }
    }

    fn addHistory(self: *Decoder, hist: []const u8, workbuf: []u8) Status {
        var dict_workbuf_index: u64 = 0;
        var dict_size: u64 = 0;
        var hist_length: u64 = 0;
        var v_s: []const u8 = &.{};
        var n_copied: u64 = 0;
        var v_n: u64 = 0;
        dict_workbuf_index = @as(u64, self.state.dict_workbuf_index);
        dict_size = @as(u64, self.state.dict_size);
        if (hist.len == 0) {
            return Status.ok;
        }
        if (workbuf.len < (dict_size +% 273)) {
            return Status.error_bad_workbuf_length;
        }
        hist_length = hist.len;
        if (hist_length > 4294967295) {
            self.state.dict_seen = 4294967295;
        } else {
            self.state.dict_seen +|= @as(u32, @truncate(hist_length));
        }
        v_s = hist;
        if (v_s.len >= dict_size) {
            v_s = sliceSuffix(v_s, dict_size);
            _ = privSliceU8CopyFromSlice(workbuf, v_s);
            self.state.dict_workbuf_index = 0;
        } else if (dict_workbuf_index > dict_size) {
            return error_internal_error_inconsistent_dictionary_state;
        } else {
            n_copied = privSliceU8CopyFromSlice(subsliceIJ(workbuf, dict_workbuf_index, dict_size), v_s);
            if (n_copied < v_s.len) {
                v_n = privSliceU8CopyFromSlice(workbuf, subsliceI(v_s, n_copied));
                self.state.dict_workbuf_index = @as(u32, @truncate(v_n));
            } else {
                v_n = dict_workbuf_index +% n_copied;
                if (v_n < dict_size) {
                    self.state.dict_workbuf_index = @as(u32, @truncate(v_n));
                } else {
                    self.state.dict_workbuf_index = 0;
                }
            }
        }
        if ((273 > dict_size) or (dict_size > workbuf.len)) {
            return error_internal_error_inconsistent_dictionary_state;
        }
        _ = privSliceU8CopyFromSlice(subsliceI(workbuf, dict_size), subsliceJ(workbuf, 273));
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
        if (key == 1290294272) {
            if (self.state.allow_non_zero_initial_byte) {
                return 1;
            }
        } else if (key == 1290294273) {
            return @as(u64, self.state.format_extension);
        }
        return 0;
    }

    pub fn setQuirkU64(self: *Decoder, key: u32, value: u64) Status {
        if (self.state.magic != MAGIC_OK) {
            return if (self.state.magic == MAGIC_DISABLED) Status.error_disabled_by_previous_error else Status.error_initialize_not_called;
        }
        var v: u32 = 0;
        var v_n: u32 = 0;
        if (key == 1290294272) {
            self.state.allow_non_zero_initial_byte = value > 0;
        } else if (key == 1290294273) {
            if (value == 0) {
                self.state.format_extension = 0;
                return Status.ok;
            } else if ((value & 255) == 1) {
                if ((value >> 8) <= 255) {
                    self.state.format_extension = @as(u32, @truncate(value));
                    v = self.state.format_extension >> 8;
                    v_n = @as(u32, 1) << @intCast(v & 31);
                    v_n -|= (v_n >> 4) *% ((v >> 5) & 7);
                    if ((v_n < 4096) or (536870912 < v_n)) {
                        return Status.error_bad_argument;
                    }
                    self.state.dict_size = v_n;
                    return Status.ok;
                }
            } else if ((value & 255) == 2) {
                if ((value >> 8) <= 40) {
                    self.state.format_extension = @as(u32, @truncate(value));
                    v = self.state.format_extension >> 8;
                    if (v < 40) {
                        self.state.dict_size = (2 | (v & 1)) << @intCast((v >> 1) +% 11);
                    } else {
                        self.state.dict_size = 4294967295;
                    }
                    return Status.ok;
                }
            }
            return Status.error_bad_argument;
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
        var m: u64 = 0;
        if (self.state.dict_size == 0) {
            return makeRangeIiU64(0, 0);
        }
        m = (@as(u64, self.state.dict_size)) +% 273;
        return makeRangeIiU64(m, m);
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
        var mark: u64 = 0;
        var dti_status: Status = Status.ok;
        var ah_status: Status = Status.ok;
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
        var resume_point: u32 = self.state.p_transform_io;
        sw: switch (resume_point) {
            0, 1 => continue :sw 1002,
            1002 => {
                mark = byteDistance(dst_ptr, dst_base);
                {
                    dst.meta.wi = byteDistance(dst_ptr, dst.data.ptr);
                    t_0 = self.doTransformIo(dst, src, workbuf);
                    dti_status = t_0;
                    dst_ptr = dst.data.ptr + dst.meta.wi;
                }
                if (!dti_status.isSuspension()) {
                    status = dti_status;
                    if (status.isError()) {
                        continue :sw 1003;
                    } else if (status.isSuspension()) {
                        status = Status.error_cannot_return_a_suspension;
                        continue :sw 1003;
                    }
                    continue :sw 1004;
                } else if ((statusReprEql(dti_status.repr, Status.suspension_short_read.repr)) and src.meta.closed) {
                    status = error_truncated_input;
                    continue :sw 1003;
                }
                ah_status = self.addHistory(privIoSince(mark, byteDistance(dst_ptr, dst_base), dst_base), workbuf);
                if (ah_status.isError()) {
                    status = ah_status;
                    continue :sw 1003;
                }
                status = dti_status;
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
                dst.meta.wi = byteDistance(dst_ptr, dst.data.ptr);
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
        var t_1: u32 = 0;
        var t_2: u64 = 0;
        var t_3: u8 = 0;
        var t_4: u32 = 0;
        var t_5: u32 = 0;
        var t_6: u32 = 0;
        var t_7: u8 = 0;
        var t_8: u8 = 0;
        var t_9: u32 = 0;
        var t_10: Status = .{};
        var status: Status = Status.ok;
        var header_byte: u8 = 0;
        var c8: u8 = 0;
        var c32: u32 = 0;
        var prop_byte: u8 = 0;
        var lc: u32 = 0;
        var lp: u32 = 0;
        var v_pb: u32 = 0;
        var v_length: u32 = 0;
        var n_copied: u32 = 0;
        var smark: u64 = 0;
        var v_status: Status = Status.ok;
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
            header_byte = self.buffers.s_do_transform_io.header_byte;
            v_length = self.buffers.s_do_transform_io.v_length;
        }
        sw: switch (resume_point) {
            0 => {
                self.state.lzma2_need_prob_reset = true;
                self.state.lzma2_need_properties = true;
                self.state.lzma2_need_dict_reset = true;
                continue :sw 1002;
            },
            1 => {
                if (src_ptr == src_end) {
                    status = Status.suspension_short_read;
                    continue :sw 1006;
                }
                t_0 = src_ptr[0];
                src_ptr += 1;
                prop_byte = t_0;
                if (@as(u32, prop_byte) >= 225) {
                    status = error_bad_header;
                    continue :sw 1007;
                }
                lc = @as(u32, @as(u8, @truncate(@as(u32, prop_byte) % 9)));
                prop_byte /= 9;
                lp = @as(u32, @as(u8, @truncate(@as(u32, prop_byte) % 5)));
                v_pb = @as(u32, @as(u8, @truncate(@as(u32, prop_byte) / 5)));
                if ((lc +% lp) > 4) {
                    status = error_unsupported_properties;
                    continue :sw 1007;
                }
                self.state.lc = @as(u32, @min(lc, 4));
                self.state.lp = lp;
                self.state.pb = v_pb;
                resume_point = 2;
                continue :sw 2;
            },
            2 => {
                if (ptrDiffU8(src_end, src_ptr) >= 4) continue :sw 1008 else continue :sw 1010;
            },
            3 => {
                while (true) {
                    if (src_ptr == src_end) {
                        status = Status.suspension_short_read;
                        continue :sw 1006;
                    }
                    const scratch: *u64 = &self.buffers.s_do_transform_io.scratch;
                    var num_bits_1: u32 = @as(u32, @truncate(scratch.* >> 56));
                    scratch.* <<= 8;
                    scratch.* >>= 8;
                    scratch.* |= (@as(u64, src_ptr[0])) << @intCast(num_bits_1);
                    src_ptr += 1;
                    if (num_bits_1 == 24) {
                        t_1 = @as(u32, @truncate(scratch.*));
                        break;
                    }
                    num_bits_1 +%= 8;
                    scratch.* |= (@as(u64, num_bits_1)) << 56;
                }
                continue :sw 1009;
            },
            4 => {
                if (ptrDiffU8(src_end, src_ptr) >= 8) continue :sw 1011 else continue :sw 1013;
            },
            5 => {
                while (true) {
                    if (src_ptr == src_end) {
                        status = Status.suspension_short_read;
                        continue :sw 1006;
                    }
                    const scratch_1: *u64 = &self.buffers.s_do_transform_io.scratch;
                    var num_bits_2: u32 = @as(u32, @truncate(scratch_1.* >> 56));
                    scratch_1.* <<= 8;
                    scratch_1.* >>= 8;
                    scratch_1.* |= (@as(u64, src_ptr[0])) << @intCast(num_bits_2);
                    src_ptr += 1;
                    if (num_bits_2 == 56) {
                        t_2 = scratch_1.*;
                        break;
                    }
                    num_bits_2 +%= 8;
                    scratch_1.* |= (@as(u64, num_bits_2)) << 56;
                }
                continue :sw 1012;
            },
            6 => continue :sw 1018,
            7 => {
                if (src_ptr == src_end) {
                    status = Status.suspension_short_read;
                    continue :sw 1006;
                }
                t_3 = src_ptr[0];
                src_ptr += 1;
                header_byte = t_3;
                if (@as(u32, header_byte) < 128) continue :sw 1021 else continue :sw 1022;
            },
            8 => {
                if (ptrDiffU8(src_end, src_ptr) >= 2) continue :sw 1023 else continue :sw 1025;
            },
            9 => {
                while (true) {
                    if (src_ptr == src_end) {
                        status = Status.suspension_short_read;
                        continue :sw 1006;
                    }
                    const scratch_2: *u64 = &self.buffers.s_do_transform_io.scratch;
                    var num_bits_4: u32 = @as(u32, @truncate(scratch_2.* & 255));
                    scratch_2.* >>= 8;
                    scratch_2.* <<= 8;
                    scratch_2.* |= (@as(u64, src_ptr[0])) << @intCast(56 -% num_bits_4);
                    src_ptr += 1;
                    if (num_bits_4 == 8) {
                        t_4 = @as(u32, @truncate(scratch_2.* >> 48));
                        break;
                    }
                    num_bits_4 +%= 8;
                    scratch_2.* |= @as(u64, num_bits_4);
                }
                continue :sw 1024;
            },
            10, 11 => continue :sw 1027,
            12 => {
                if (ptrDiffU8(src_end, src_ptr) >= 2) continue :sw 1031 else continue :sw 1033;
            },
            13 => {
                while (true) {
                    if (src_ptr == src_end) {
                        status = Status.suspension_short_read;
                        continue :sw 1006;
                    }
                    const scratch_3: *u64 = &self.buffers.s_do_transform_io.scratch;
                    var num_bits_5: u32 = @as(u32, @truncate(scratch_3.* & 255));
                    scratch_3.* >>= 8;
                    scratch_3.* <<= 8;
                    scratch_3.* |= (@as(u64, src_ptr[0])) << @intCast(56 -% num_bits_5);
                    src_ptr += 1;
                    if (num_bits_5 == 8) {
                        t_5 = @as(u32, @truncate(scratch_3.* >> 48));
                        break;
                    }
                    num_bits_5 +%= 8;
                    scratch_3.* |= @as(u64, num_bits_5);
                }
                continue :sw 1032;
            },
            14 => {
                if (ptrDiffU8(src_end, src_ptr) >= 2) continue :sw 1034 else continue :sw 1036;
            },
            15 => {
                while (true) {
                    if (src_ptr == src_end) {
                        status = Status.suspension_short_read;
                        continue :sw 1006;
                    }
                    const scratch_4: *u64 = &self.buffers.s_do_transform_io.scratch;
                    var num_bits_6: u32 = @as(u32, @truncate(scratch_4.* & 255));
                    scratch_4.* >>= 8;
                    scratch_4.* <<= 8;
                    scratch_4.* |= (@as(u64, src_ptr[0])) << @intCast(56 -% num_bits_6);
                    src_ptr += 1;
                    if (num_bits_6 == 8) {
                        t_6 = @as(u32, @truncate(scratch_4.* >> 48));
                        break;
                    }
                    num_bits_6 +%= 8;
                    scratch_4.* |= @as(u64, num_bits_6);
                }
                continue :sw 1035;
            },
            16 => {
                if (src_ptr == src_end) {
                    status = Status.suspension_short_read;
                    continue :sw 1006;
                }
                t_7 = src_ptr[0];
                src_ptr += 1;
                prop_byte = t_7;
                if (@as(u32, prop_byte) >= 225) {
                    status = error_bad_lzma2_header;
                    continue :sw 1007;
                }
                lc = @as(u32, @as(u8, @truncate(@as(u32, prop_byte) % 9)));
                prop_byte /= 9;
                lp = @as(u32, @as(u8, @truncate(@as(u32, prop_byte) % 5)));
                v_pb = @as(u32, @as(u8, @truncate(@as(u32, prop_byte) / 5)));
                if ((lc +% lp) > 4) {
                    status = error_bad_lzma2_header;
                    continue :sw 1007;
                }
                self.state.lc = @as(u32, @min(lc, 4));
                self.state.lp = lp;
                self.state.pb = v_pb;
                self.state.lzma2_need_properties = false;
                continue :sw 1038;
            },
            17 => {
                status = self.updateStashedBytes(dst, workbuf);
                dst_ptr = dst.data.ptr + dst.meta.wi;
                if (!status.isOk()) {
                    continue :sw 1006;
                }
                continue :sw 1040;
            },
            18 => {
                if (src_ptr == src_end) {
                    status = Status.suspension_short_read;
                    continue :sw 1006;
                }
                t_8 = src_ptr[0];
                src_ptr += 1;
                c8 = t_8;
                if ((@as(u32, c8) != 0) and !self.state.allow_non_zero_initial_byte) {
                    status = error_bad_code;
                    continue :sw 1007;
                }
                resume_point = 19;
                continue :sw 19;
            },
            19 => {
                if (ptrDiffU8(src_end, src_ptr) >= 4) continue :sw 1044 else continue :sw 1046;
            },
            20 => {
                while (true) {
                    if (src_ptr == src_end) {
                        status = Status.suspension_short_read;
                        continue :sw 1006;
                    }
                    const scratch_5: *u64 = &self.buffers.s_do_transform_io.scratch;
                    var num_bits_9: u32 = @as(u32, @truncate(scratch_5.* & 255));
                    scratch_5.* >>= 8;
                    scratch_5.* <<= 8;
                    scratch_5.* |= (@as(u64, src_ptr[0])) << @intCast(56 -% num_bits_9);
                    src_ptr += 1;
                    if (num_bits_9 == 24) {
                        t_9 = @as(u32, @truncate(scratch_5.* >> 32));
                        break;
                    }
                    num_bits_9 +%= 8;
                    scratch_5.* |= @as(u64, num_bits_9);
                }
                continue :sw 1045;
            },
            21 => continue :sw 1048,
            22 => continue :sw 1051,
            23 => {
                status = self.decodeOptionalEndOfStream(src, workbuf);
                src_ptr = src.data.ptr + src.meta.ri;
                if (!status.isOk()) {
                    continue :sw 1006;
                }
                if (self.state.stashed_bits != 0) {
                    status = error_bad_bitstream_trailer;
                    continue :sw 1007;
                }
                continue :sw 1053;
            },
            1002 => {
                if ((self.state.format_extension & 255) == 0) continue :sw 1003 else continue :sw 1005;
            },
            1003 => {
                resume_point = 1;
                continue :sw 1;
            },
            1004 => {
                resume_point = 18;
                continue :sw 18;
            },
            1005 => {
                if ((self.state.format_extension & 255) == 1) continue :sw 1014 else continue :sw 1018;
            },
            1006 => {
                self.state.p_do_transform_io = if (status.isSuspension()) resume_point else 0;
                self.buffers.s_do_transform_io.header_byte = header_byte;
                self.buffers.s_do_transform_io.v_length = v_length;
                continue :sw 1007;
            },
            1007 => {
                dst.meta.wi = byteDistance(dst_ptr, dst.data.ptr);
                src.meta.ri = byteDistance(src_ptr, src.data.ptr);
                return status;
            },
            1008 => {
                {
                    t_1 = peekU32LE(src_ptr);
                    src_ptr += 4;
                }
                continue :sw 1009;
            },
            1009 => {
                c32 = t_1;
                self.state.dict_size = @as(u32, @max(c32, 4096));
                resume_point = 4;
                continue :sw 4;
            },
            1010 => {
                self.buffers.s_do_transform_io.scratch = 0;
                resume_point = 3;
                continue :sw 3;
            },
            1011 => {
                {
                    t_2 = peekU64LE(src_ptr);
                    src_ptr += 8;
                }
                continue :sw 1012;
            },
            1012 => {
                self.state.decoded_length = t_2;
                if ((self.state.decoded_length >= 9223372036854775808) and (self.state.decoded_length != 18446744073709551615)) {
                    status = error_unsupported_decoded_length;
                    continue :sw 1007;
                }
                self.initializeProbs();
                continue :sw 1004;
            },
            1013 => {
                self.buffers.s_do_transform_io.scratch = 0;
                resume_point = 5;
                continue :sw 5;
            },
            1014 => {
                {
                    self.state.lc = 3;
                    self.state.lp = 0;
                    self.state.pb = 2;
                    self.state.decoded_length = 18446744073709551615;
                    self.initializeProbs();
                }
                continue :sw 1004;
            },
            1017 => {
                if (@as(u32, peekU8(src_ptr)) == 0) {
                    src_ptr += 1;
                    continue :sw 1020;
                }
                resume_point = 7;
                continue :sw 7;
            },
            1018 => {
                if (src_end == src_ptr) continue :sw 1019 else continue :sw 1017;
            },
            1019 => {
                status = Status.suspension_short_read;
                resume_point = 6;
                continue :sw 1006;
            },
            1020 => {
                self.state.p_do_transform_io = 0;
                continue :sw 1007;
            },
            1021 => {
                if (@as(u32, header_byte) < 2) {
                    self.state.lzma2_need_prob_reset = true;
                    self.state.lzma2_need_properties = true;
                    self.state.lzma2_need_dict_reset = false;
                    self.initializeDict();
                } else if ((@as(u32, header_byte) > 2) or self.state.lzma2_need_dict_reset) {
                    status = error_bad_lzma2_header;
                    continue :sw 1007;
                }
                self.state.prev_lzma2_chunk_was_uncompressed = true;
                resume_point = 8;
                continue :sw 8;
            },
            1022 => {
                self.state.decoded_length = @as(u64, header_byte);
                resume_point = 12;
                continue :sw 12;
            },
            1023 => {
                {
                    t_4 = @as(u32, peekU16BE(src_ptr));
                    src_ptr += 2;
                }
                continue :sw 1024;
            },
            1024 => {
                c32 = t_4;
                v_length = 1 +% c32;
                continue :sw 1027;
            },
            1025 => {
                self.buffers.s_do_transform_io.scratch = 0;
                resume_point = 9;
                continue :sw 9;
            },
            1027 => {
                n_copied = privIoWriterLimitedCopyU32FromReader(&dst_ptr, dst_end, v_length, &src_ptr, src_end);
                self.state.stashed_pos +|= @as(u64, n_copied);
                if (v_length <= n_copied) {
                    continue :sw 1002;
                }
                v_length -%= n_copied;
                if (dst_end == dst_ptr) continue :sw 1028 else continue :sw 1030;
            },
            1028 => {
                status = Status.suspension_short_write;
                resume_point = 10;
                continue :sw 1006;
            },
            1030 => {
                status = Status.suspension_short_read;
                resume_point = 11;
                continue :sw 1006;
            },
            1031 => {
                {
                    t_5 = @as(u32, peekU16BE(src_ptr));
                    src_ptr += 2;
                }
                continue :sw 1032;
            },
            1032 => {
                c32 = t_5;
                self.state.decoded_length = ((self.state.decoded_length & 31) << 16) +% (@as(u64, 1 +% c32));
                resume_point = 14;
                continue :sw 14;
            },
            1033 => {
                self.buffers.s_do_transform_io.scratch = 0;
                resume_point = 13;
                continue :sw 13;
            },
            1034 => {
                {
                    t_6 = @as(u32, peekU16BE(src_ptr));
                    src_ptr += 2;
                }
                continue :sw 1035;
            },
            1035 => {
                c32 = t_6;
                self.state.lzma2_encoded_length_want = @as(u64, 1 +% c32);
                if (@as(u32, header_byte) >= 160) {
                    self.initializeProbs();
                    self.state.lzma2_need_prob_reset = false;
                }
                if (@as(u32, header_byte) >= 192) continue :sw 1037 else continue :sw 1038;
            },
            1036 => {
                self.buffers.s_do_transform_io.scratch = 0;
                resume_point = 15;
                continue :sw 15;
            },
            1037 => {
                resume_point = 16;
                continue :sw 16;
            },
            1038 => {
                if (@as(u32, header_byte) >= 224) continue :sw 1039 else continue :sw 1041;
            },
            1039 => {
                {
                    self.state.lzma2_need_dict_reset = false;
                    self.initializeDict();
                }
                continue :sw 1040;
            },
            1040 => {
                self.state.prev_lzma2_chunk_was_uncompressed = false;
                if ((self.state.lzma2_need_prob_reset or self.state.lzma2_need_properties) or self.state.lzma2_need_dict_reset) {
                    status = error_bad_lzma2_header;
                    continue :sw 1007;
                }
                continue :sw 1004;
            },
            1041 => {
                if (self.state.prev_lzma2_chunk_was_uncompressed) continue :sw 1042 else continue :sw 1040;
            },
            1042 => {
                dst.meta.wi = byteDistance(dst_ptr, dst.data.ptr);
                resume_point = 17;
                continue :sw 17;
            },
            1044 => {
                {
                    t_9 = peekU32BE(src_ptr);
                    src_ptr += 4;
                }
                continue :sw 1045;
            },
            1045 => {
                self.state.stashed_bits = t_9;
                if (self.state.stashed_bits == 4294967295) {
                    status = error_bad_code;
                    continue :sw 1007;
                }
                self.state.stashed_range = 4294967295;
                self.state.stashed_pos_end = self.state.stashed_pos +| self.state.decoded_length;
                if ((self.state.stashed_pos_end == 18446744073709551615) and (self.state.decoded_length != 18446744073709551615)) {
                    status = error_unsupported_decoded_length;
                    continue :sw 1007;
                }
                self.state.lzma2_encoded_length_have = 5;
                continue :sw 1048;
            },
            1046 => {
                self.buffers.s_do_transform_io.scratch = 0;
                resume_point = 20;
                continue :sw 20;
            },
            1048 => {
                if (workbuf.len < ((@as(u64, self.state.dict_size)) +% 273)) continue :sw 1049 else continue :sw 1051;
            },
            1049 => {
                status = Status.suspension_short_workbuf;
                resume_point = 21;
                continue :sw 1006;
            },
            1050 => {
                if (self.state.decoded_length == 18446744073709551615) continue :sw 1052 else continue :sw 1054;
            },
            1051 => {
                smark = byteDistance(src_ptr, src_base);
                {
                    dst.meta.wi = byteDistance(dst_ptr, dst.data.ptr);
                    src.meta.ri = byteDistance(src_ptr, src.data.ptr);
                    t_10 = self.decodeBitstream(dst, src, workbuf);
                    v_status = t_10;
                    dst_ptr = dst.data.ptr + dst.meta.wi;
                    src_ptr = src.data.ptr + src.meta.ri;
                }
                self.state.lzma2_encoded_length_have +|= privIoCountSince(smark, byteDistance(src_ptr, src_base));
                if (v_status.isOk()) {
                    continue :sw 1050;
                }
                status = v_status;
                if (status.isOk()) {
                    continue :sw 1020;
                } else if (!status.isSuspension()) {
                    continue :sw 1007;
                }
                resume_point = 22;
                continue :sw 1006;
            },
            1052 => {
                {
                    if (self.state.stashed_bits != 0) {
                        status = error_bad_bitstream_trailer;
                        continue :sw 1007;
                    }
                }
                continue :sw 1053;
            },
            1053 => {
                if ((self.state.format_extension & 255) < 2) {
                    continue :sw 1020;
                } else if (self.state.lzma2_encoded_length_have != self.state.lzma2_encoded_length_want) {
                    status = error_bad_lzma2_header;
                    continue :sw 1007;
                }
                continue :sw 1002;
            },
            1054 => {
                if (self.state.stashed_pos != self.state.stashed_pos_end) continue :sw 1055 else continue :sw 1057;
            },
            1055 => {
                {
                    status = error_bad_decoded_length;
                    continue :sw 1007;
                }
                continue :sw 1053;
            },
            1057 => {
                if (self.state.stashed_bits != 0) continue :sw 1058 else continue :sw 1053;
            },
            1058 => {
                src.meta.ri = byteDistance(src_ptr, src.data.ptr);
                resume_point = 23;
                continue :sw 23;
            },
            else => unreachable,
        }
    }

    fn decodeBitstream(self: *Decoder, dst: *IoBuffer, src: *IoBuffer, workbuf: []u8) Status {
        var status: Status = Status.ok;
        var v_status: Status = Status.ok;
        var resume_point: u32 = self.state.p_decode_bitstream;
        sw: switch (resume_point) {
            0 => {
                self.state.end_of_chunk = false;
                continue :sw 1002;
            },
            1 => {
                status = self.decodeBitstreamSlow(dst, src, workbuf);
                if (!status.isOk()) {
                    continue :sw 1004;
                }
                if (self.state.end_of_chunk) {
                    continue :sw 1005;
                }
                continue :sw 1002;
            },
            1002 => {
                v_status = self.decodeBitstreamFast(dst, src, workbuf);
                if (v_status.isError()) {
                    status = v_status;
                    continue :sw 1003;
                }
                if (self.state.end_of_chunk) {
                    continue :sw 1005;
                }
                resume_point = 1;
                continue :sw 1;
            },
            1003 => return status,
            1004 => {
                self.state.p_decode_bitstream = if (status.isSuspension()) resume_point else 0;
                continue :sw 1003;
            },
            1005 => {
                self.state.p_decode_bitstream = 0;
                continue :sw 1003;
            },
            else => unreachable,
        }
    }

    fn updateStashedBytes(self: *Decoder, dst: *IoBuffer, workbuf: []u8) Status {
        var status: Status = Status.ok;
        var dist: u32 = 0;
        var v_which: u32 = 0;
        var adj_dist: u32 = 0;
        var wb_index: u64 = 0;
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
        var resume_point: u32 = self.state.p_update_stashed_bytes;
        sw: switch (resume_point) {
            0, 1 => continue :sw 1002,
            1001 => {
                dist = 1;
                v_which = 0;
                while (v_which < 2) {
                    if ((@as(u64, dist)) <= (byteDistance(dst_ptr, dst_base))) {
                        _ = privIoWriterLimitedCopyU32FromHistory(&dst_ptr, dst_base, dst_end, 1, dist);
                        if (!(@intFromPtr(dst_ptr) > @intFromPtr(dst_start))) {
                            status = error_internal_error_inconsistent_dictionary_state;
                            continue :sw 1005;
                        }
                        self.state.stashed_bytes[@intCast(v_which)] = (dst_ptr - 1)[0];
                        dst_ptr -= 1;
                    } else {
                        adj_dist = @as(u32, @truncate((@as(u64, dist)) -% (byteDistance(dst_ptr, dst_base))));
                        wb_index = (@as(u64, self.state.dict_workbuf_index)) -% (@as(u64, adj_dist));
                        while (wb_index >= 9223372036854775808) {
                            wb_index +%= @as(u64, self.state.dict_size);
                        }
                        if (wb_index >= workbuf.len) {
                            status = error_internal_error_inconsistent_dictionary_state;
                            continue :sw 1005;
                        }
                        self.state.stashed_bytes[@intCast(v_which)] = workbuf.ptr[@intCast(wb_index)];
                    }
                    dist = 1 +% self.state.stashed_rep0;
                    v_which +%= 1;
                }
                continue :sw 1004;
            },
            1002 => {
                if (dst_end == dst_ptr) continue :sw 1003 else continue :sw 1001;
            },
            1003 => {
                status = Status.suspension_short_write;
                resume_point = 1;
                self.state.p_update_stashed_bytes = if (status.isSuspension()) resume_point else 0;
                continue :sw 1005;
            },
            1004 => {
                self.state.p_update_stashed_bytes = 0;
                continue :sw 1005;
            },
            1005 => {
                dst.meta.wi = byteDistance(dst_ptr, dst.data.ptr);
                return status;
            },
            else => unreachable,
        }
    }

    fn decodeOptionalEndOfStream(self: *Decoder, src: *IoBuffer, workbuf: []u8) Status {
        var o_0_v_w: ?*IoBuffer = null;
        var o_0_iop_v_w: [*]u8 = emptyMutPtr(u8);
        var o_0_io0_v_w: [*]u8 = emptyMutPtr(u8);
        var o_0_io1_v_w: [*]u8 = emptyMutPtr(u8);
        var o_0_io2_v_w: [*]u8 = emptyMutPtr(u8);
        var t_0: Status = .{};
        var status: Status = Status.ok;
        var u_w: IoBuffer = IoBuffer{};
        var v_w: *IoBuffer = &u_w;
        var w_ptr: [*]u8 = emptyMutPtr(u8);
        var w_base: [*]u8 = emptyMutPtr(u8);
        var w_start: [*]u8 = emptyMutPtr(u8);
        var w_end: [*]u8 = emptyMutPtr(u8);
        var v_status: Status = Status.ok;
        var resume_point: u32 = self.state.p_decode_optional_end_of_stream;
        sw: switch (resume_point) {
            0 => {
                self.state.stashed_pos_end = 18446744073709551615;
                continue :sw 1002;
            },
            1 => continue :sw 1002,
            1001 => {
                self.state.stashed_pos_end = self.state.stashed_pos;
                continue :sw 1004;
            },
            1002 => {
                {
                    o_0_v_w = v_w;
                    o_0_iop_v_w = w_ptr;
                    o_0_io0_v_w = w_base;
                    o_0_io1_v_w = w_start;
                    o_0_io2_v_w = w_end;
                    v_w = privIoWriterSet(&u_w, &w_ptr, &w_base, &w_start, &w_end, &.{}, 0);
                    {
                        t_0 = self.decodeBitstreamSlow(v_w, src, workbuf);
                        v_status = t_0;
                    }
                    v_w = o_0_v_w.?;
                    w_ptr = o_0_iop_v_w;
                    w_base = o_0_io0_v_w;
                    w_start = o_0_io1_v_w;
                    w_end = o_0_io2_v_w;
                }
                if (v_status.isOk()) {
                    continue :sw 1001;
                } else if (statusReprEql(v_status.repr, Status.suspension_short_write.repr)) {
                    status = error_bad_bitstream_trailer;
                    continue :sw 1003;
                }
                status = v_status;
                if (status.isOk()) {
                    continue :sw 1004;
                } else if (!status.isSuspension()) {
                    continue :sw 1003;
                }
                resume_point = 1;
                self.state.p_decode_optional_end_of_stream = if (status.isSuspension()) resume_point else 0;
                continue :sw 1003;
            },
            1003 => return status,
            1004 => {
                self.state.p_decode_optional_end_of_stream = 0;
                continue :sw 1003;
            },
            else => unreachable,
        }
    }

    fn initializeDict(self: *Decoder) void {
        self.state.dict_workbuf_index = 0;
        self.state.dict_seen = 0;
        self.state.stashed_bytes[0] = 0;
        self.state.stashed_bytes[1] = 0;
        self.state.stashed_pos = 0;
        return;
    }

    fn initializeProbs(self: *Decoder) void {
        var i: u32 = 0;
        var j: u32 = 0;
        i = 0;
        while (i < 192) {
            self.buffers.probs_ao00[@intCast(i)] = 1024;
            i +%= 1;
        }
        i = 0;
        while (i < 12) {
            self.buffers.probs_ao20[@intCast(i)] = 1024;
            i +%= 1;
        }
        i = 0;
        while (i < 12) {
            self.buffers.probs_ao40[@intCast(i)] = 1024;
            i +%= 1;
        }
        i = 0;
        while (i < 192) {
            self.buffers.probs_ao41[@intCast(i)] = 1024;
            i +%= 1;
        }
        i = 0;
        while (i < 12) {
            self.buffers.probs_ao60[@intCast(i)] = 1024;
            i +%= 1;
        }
        i = 0;
        while (i < 12) {
            self.buffers.probs_ao63[@intCast(i)] = 1024;
            i +%= 1;
        }
        i = 0;
        while (i < 16) {
            j = 0;
            while (j < 8) {
                self.buffers.probs_match_len_low[@intCast(i)][@intCast(j)] = 1024;
                j +%= 1;
            }
            i +%= 1;
        }
        i = 0;
        while (i < 16) {
            j = 0;
            while (j < 8) {
                self.buffers.probs_match_len_mid[@intCast(i)][@intCast(j)] = 1024;
                j +%= 1;
            }
            i +%= 1;
        }
        i = 0;
        while (i < 256) {
            self.buffers.probs_match_len_high[0][@intCast(i)] = 1024;
            i +%= 1;
        }
        i = 0;
        while (i < 16) {
            j = 0;
            while (j < 8) {
                self.buffers.probs_longrep_len_low[@intCast(i)][@intCast(j)] = 1024;
                j +%= 1;
            }
            i +%= 1;
        }
        i = 0;
        while (i < 16) {
            j = 0;
            while (j < 8) {
                self.buffers.probs_longrep_len_mid[@intCast(i)][@intCast(j)] = 1024;
                j +%= 1;
            }
            i +%= 1;
        }
        i = 0;
        while (i < 256) {
            self.buffers.probs_longrep_len_high[0][@intCast(i)] = 1024;
            i +%= 1;
        }
        i = 0;
        while (i < 4) {
            j = 0;
            while (j < 64) {
                self.buffers.probs_slot[@intCast(i)][@intCast(j)] = 1024;
                j +%= 1;
            }
            i +%= 1;
        }
        i = 0;
        while (i < 128) {
            self.buffers.probs_small_dist[@intCast(i)] = 1024;
            i +%= 1;
        }
        i = 0;
        while (i < 16) {
            self.buffers.probs_large_dist[@intCast(i)] = 1024;
            i +%= 1;
        }
        i = 0;
        while (i < 16) {
            j = 0;
            while (j < 768) {
                self.buffers.probs_lit[@intCast(i)][@intCast(j)] = 1024;
                j +%= 1;
            }
            i +%= 1;
        }
        self.state.stashed_state = 0;
        self.state.stashed_rep0 = 0;
        self.state.stashed_rep1 = 0;
        self.state.stashed_rep2 = 0;
        self.state.stashed_rep3 = 0;
        return;
    }
};
