// Copyright 2017 The Wuffs Authors. SPDX-License-Identifier: Apache-2.0 OR MIT

const std = @import("std");
const vp8 = @import("vp8.zig");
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
const makePixelBlend = base.makePixelBlend;
const makePixelFormat = base.makePixelFormat;
const makeRangeIiU64 = base.makeRangeIiU64;
const makeRectIeU32 = base.makeRectIeU32;
const peekU24LE = base.peekU24LE;
const peekU32LE = base.peekU32LE;
const pokeU32LE = base.pokeU32LE;
const privIoCountSince = base.privIoCountSince;
const privIoReaderLimit = base.privIoReaderLimit;
const privIoReaderLimitedCopyU32ToSlice = base.privIoReaderLimitedCopyU32ToSlice;
const privRangeIiU64GetMaxIncl = base.privRangeIiU64GetMaxIncl;
const privRangeIiU64GetMinIncl = base.privRangeIiU64GetMinIncl;
const privTableU8RowU32 = base.privTableU8RowU32;
const ptrDiffU8 = base.ptrDiffU8;
const statusReprEql = base.statusReprEql;
const subsliceI = base.subsliceI;
const subsliceIJ = base.subsliceIJ;
const subsliceJ = base.subsliceJ;

pub const error_bad_alph_vp8l_combination: Status = .{ .repr = "#webp: bad ALPH+VP8L combination" };
pub const error_bad_huffman_code_over_subscribed: Status = .{ .repr = "#webp: bad Huffman code (over-subscribed)" };
pub const error_bad_huffman_code_under_subscribed: Status = .{ .repr = "#webp: bad Huffman code (under-subscribed)" };
pub const error_bad_huffman_code: Status = .{ .repr = "#webp: bad Huffman code" };
pub const error_bad_vp8x_chunk: Status = .{ .repr = "#webp: bad VP8X chunk" };
pub const error_bad_back_reference: Status = .{ .repr = "#webp: bad back-reference" };
pub const error_bad_chunk_order: Status = .{ .repr = "#webp: bad chunk order" };
pub const error_bad_color_cache: Status = .{ .repr = "#webp: bad color cache" };
pub const error_bad_header: Status = .{ .repr = "#webp: bad header" };
pub const error_bad_transform: Status = .{ .repr = "#webp: bad transform" };
pub const error_short_chunk: Status = .{ .repr = "#webp: short chunk" };
pub const error_truncated_input: Status = .{ .repr = "#webp: truncated input" };
pub const error_unsupported_webp_file: Status = .{ .repr = "#webp: unsupported WebP file" };
pub const error_unsupported_number_of_huffman_groups: Status = .{ .repr = "#webp: unsupported number of Huffman groups" };
pub const error_internal_error_inconsistent_huffman_code: Status = .{ .repr = "#webp: internal error: inconsistent Huffman code" };
pub const error_internal_error_inconsistent_dst_buffer: Status = .{ .repr = "#webp: internal error: inconsistent dst buffer" };
pub const error_internal_error_inconsistent_n_bits: Status = .{ .repr = "#webp: internal error: inconsistent n_bits" };
pub const DECODER_WORKBUF_LEN_MAX_INCL_WORST_CASE = 1275068416;
const CODE_LENGTH_CODE_ORDER: [19]u8 = .{
    17, 18, 0,  1, 2, 3, 4, 5, 16, 6, 7, 8, 9, 10, 11, 12,
    13, 14, 15,
};
const REPEAT_N_BITS: [4]u8 = .{ 2, 3, 7, 0 };
const REPEAT_COUNTS: [4]u8 = .{ 3, 3, 11, 0 };
const HUFFMAN_TABLE_BASE_OFFSETS: [5]u16 = .{ 1612, 0, 511, 1022, 1533 };
const DISTANCE_MAP: [120]u8 = .{
    24,  7,   23,  25, 40,  6,   39,  41,  22,  26,  38,  42,  56,  5,   55, 57,
    21,  27,  54,  58, 37,  43,  72,  4,   71,  73,  20,  28,  53,  59,  70, 74,
    36,  44,  88,  69, 75,  52,  60,  3,   87,  89,  19,  29,  86,  90,  35, 45,
    68,  76,  85,  91, 51,  61,  104, 2,   103, 105, 18,  30,  102, 106, 34, 46,
    84,  92,  67,  77, 101, 107, 50,  62,  120, 1,   119, 121, 83,  93,  17, 31,
    100, 108, 66,  78, 118, 122, 33,  47,  117, 123, 49,  63,  99,  109, 82, 94,
    0,   116, 124, 65, 79,  16,  32,  98,  110, 48,  115, 125, 81,  95,  64, 114,
    126, 97,  111, 80, 113, 127, 96,  112,
};

pub const Decoder = struct {
    state: struct {
        magic: u32 = 0,
        active_coroutine: u32 = 0,
        width: u32 = 0,
        height: u32 = 0,
        call_sequence: u8 = 0,
        code_length_code_lengths: [19]u8 = @splat(0),
        sub_chunk_has_padding: bool = false,
        variant: u8 = 0,
        vp8x_header_flags: u8 = 0,
        vp8x_alph_flags: u8 = 0,
        frame_config_io_position: u64 = 0,
        riff_chunk_length: u32 = 0,
        rcl_remaining: u32 = 0,
        sub_chunk_length: u32 = 0,
        sub_chunk_type: u32 = 0,
        bits: u32 = 0,
        n_bits: u32 = 0,
        seen_transform: [4]bool = std.mem.zeroes([4]bool),
        transform_type: [4]u8 = @splat(0),
        transform_tile_size_log2: [4]u8 = @splat(0),
        n_transforms: u32 = 0,
        color_cache_bits: u32 = 0,
        overall_color_cache_bits: u32 = 0,
        overall_tile_size_log2: u32 = 0,
        overall_n_huffman_groups: u32 = 0,
        ht_n_symbols: u32 = 0,
        ht_code_lengths_remaining: u32 = 0,
        color_indexing_palette_size: u32 = 0,
        color_indexing_width: u32 = 0,
        workbuf_offset_for_transform: [4]u32 = @splat(0),
        workbuf_offset_for_color_indexing: u32 = 0,
        swizzler: PixelSwizzler = .{},
        p_decode_alph: u32 = 0,
        p_decode_alph_limited: u32 = 0,
        p_decode_huffman_groups: u32 = 0,
        p_decode_huffman_tree: u32 = 0,
        p_decode_huffman_tree_simple: u32 = 0,
        p_decode_code_length_code_lengths: u32 = 0,
        p_build_code_lengths: u32 = 0,
        p_decode_pixels_slow: u32 = 0,
        p_do_decode_frame_vp8l: u32 = 0,
        p_decode_transform: u32 = 0,
        p_decode_color_cache_parameters: u32 = 0,
        p_decode_hg_table: u32 = 0,
        p_decode_pixels: u32 = 0,
        p_decode_image_config: u32 = 0,
        p_do_decode_image_config: u32 = 0,
        p_do_decode_image_config_limited: u32 = 0,
        p_do_decode_image_config_limited_vp8l: u32 = 0,
        p_do_decode_image_config_limited_vp8x: u32 = 0,
        p_decode_frame_config: u32 = 0,
        p_do_decode_frame_config: u32 = 0,
        p_decode_frame: u32 = 0,
        p_do_decode_frame: u32 = 0,
    } = .{},
    buffers: struct {
        vp8: vp8.Decoder = .{},
        palette: [1024]u8 = @splat(0),
        color_cache: [2048]u32 = @splat(0),
        codes: [2328]u16 = @splat(0),
        code_lengths: [2328]u16 = @splat(0),
        code_lengths_huffman_nodes: [37]u16 = @splat(0),
        huffman_nodes: [256][6267]u16 = @splat(@splat(0)),
        s_decode_huffman_groups: struct {
            v_hg: u32 = 0,
            v_ht: u32 = 0,
        } = .{},
        s_decode_huffman_tree_simple: struct {
            use_second_symbol: u32 = 0,
            first_symbol_n_bits: u32 = 0,
            symbol0: u32 = 0,
            base_offset: u32 = 0,
        } = .{},
        s_decode_code_length_code_lengths: struct {
            n_codes: u32 = 0,
            i: u32 = 0,
        } = .{},
        s_build_code_lengths: struct {
            length_n_bits: u32 = 0,
            prev_code_length: u16 = 0,
            v_s: u32 = 0,
            s_max: u32 = 0,
            node: u16 = 0,
            repeat_value: u16 = 0,
            repeat_n_bits: u32 = 0,
        } = .{},
        s_decode_pixels_slow: struct {
            p: u64 = 0,
            p_max: u64 = 0,
            v_tile_size_log2: u32 = 0,
            width_in_tiles: u32 = 0,
            v_x: u32 = 0,
            y: u32 = 0,
            v_hg: u32 = 0,
            node: u16 = 0,
            v_color: u32 = 0,
            back_ref_len_n_bits: u32 = 0,
            back_ref_len_minus_1: u32 = 0,
            back_ref_dist_n_bits: u32 = 0,
            back_ref_dist_premap_minus_1: u32 = 0,
            color_cache_p: u64 = 0,
        } = .{},
        s_do_decode_frame_vp8l: struct {
            v_width: u32 = 0,
        } = .{},
        s_decode_transform: struct {
            transform_type: u32 = 0,
            v_tile_size_log2: u32 = 0,
        } = .{},
        s_decode_hg_table: struct {
            v_tile_size_log2: u32 = 0,
        } = .{},
        s_do_decode_image_config: struct {
            scratch: u64 = 0,
        } = .{},
        s_do_decode_image_config_limited: struct {
            scratch: u64 = 0,
        } = .{},
        s_do_decode_image_config_limited_vp8l: struct {
            scratch: u64 = 0,
        } = .{},
        s_do_decode_image_config_limited_vp8x: struct {
            scratch: u64 = 0,
        } = .{},
        s_do_decode_frame: struct {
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
        {
            const z: Status = self.buffers.vp8.initialize(options);
            if (z.repr != null) {
                return z;
            }
        }
        self.state.magic = MAGIC_OK;
        return Status.ok;
    }

    fn decodeAlph(self: *Decoder, src: *IoBuffer, workbuf: []u8) Status {
        var o_0_closed_a_src: bool = false;
        var o_0_io2_a_src: [*]const u8 = emptyConstPtr(u8);
        var t_0: Status = .{};
        var status: Status = Status.ok;
        var r_mark: u64 = 0;
        var v_status: Status = Status.ok;
        var src_ptr: [*]const u8 = emptyConstPtr(u8);
        var src_base: [*]const u8 = emptyConstPtr(u8);
        var src_start: [*]const u8 = emptyConstPtr(u8);
        var src_end: [*]const u8 = emptyConstPtr(u8);
        src_base = src.data.ptr;
        src_start = src_base + src.meta.ri;
        src_ptr = src_start;
        src_end = src_base + src.meta.wi;
        var resume_point: u32 = self.state.p_decode_alph;
        sw: switch (resume_point) {
            0, 1 => continue :sw 1002,
            1002 => {
                {
                    o_0_closed_a_src = src.meta.closed;
                    o_0_io2_a_src = src_end;
                    privIoReaderLimit(&src_end, src_ptr, @as(u64, self.state.sub_chunk_length));
                    {
                        const n: usize = byteDistance(src_end, src.data.ptr);
                        src.meta.closed = src.meta.closed and (src.meta.wi <= n);
                        src.meta.wi = n;
                    }
                    r_mark = byteDistance(src_ptr, src_base);
                    {
                        src.meta.ri = byteDistance(src_ptr, src.data.ptr);
                        t_0 = self.decodeAlphLimited(src, workbuf);
                        v_status = t_0;
                        src_ptr = src.data.ptr + src.meta.ri;
                    }
                    self.state.sub_chunk_length -|= @as(u32, @truncate(privIoCountSince(r_mark, byteDistance(src_ptr, src_base))));
                    src_end = o_0_io2_a_src;
                    src.meta.closed = o_0_closed_a_src;
                    src.meta.wi = byteDistance(src_end, src.data.ptr);
                }
                if (v_status.isOk()) {
                    continue :sw 1004;
                } else if (!v_status.isSuspension()) {
                    status = v_status;
                    if (status.isError()) {
                        continue :sw 1003;
                    } else if (status.isSuspension()) {
                        status = Status.error_cannot_return_a_suspension;
                        continue :sw 1003;
                    }
                    continue :sw 1004;
                } else if ((statusReprEql(v_status.repr, Status.suspension_short_read.repr)) and (self.state.sub_chunk_length == 0)) {
                    status = error_short_chunk;
                    continue :sw 1003;
                }
                status = v_status;
                if (status.isOk()) {
                    continue :sw 1004;
                } else if (!status.isSuspension()) {
                    continue :sw 1003;
                }
                resume_point = 1;
                self.state.p_decode_alph = if (status.isSuspension()) resume_point else 0;
                continue :sw 1003;
            },
            1003 => {
                src.meta.ri = byteDistance(src_ptr, src.data.ptr);
                return status;
            },
            1004 => {
                self.state.p_decode_alph = 0;
                continue :sw 1003;
            },
            else => unreachable,
        }
    }

    fn decodeAlphLimited(self: *Decoder, src: *IoBuffer, workbuf: []u8) Status {
        var t_0: u8 = 0;
        var status: Status = Status.ok;
        var v_n: u64 = 0;
        var src_ptr: [*]const u8 = emptyConstPtr(u8);
        var src_base: [*]const u8 = emptyConstPtr(u8);
        var src_start: [*]const u8 = emptyConstPtr(u8);
        var src_end: [*]const u8 = emptyConstPtr(u8);
        src_base = src.data.ptr;
        src_start = src_base + src.meta.ri;
        src_ptr = src_start;
        src_end = src_base + src.meta.wi;
        var resume_point: u32 = self.state.p_decode_alph_limited;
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
                self.state.vp8x_alph_flags = t_0;
                if (@as(u32, @as(u8, @truncate(@as(u32, self.state.vp8x_alph_flags) & 3))) == 0) continue :sw 1002 else continue :sw 1004;
            },
            2 => {
                status = self.doDecodeFrameVp8l(null, src, makePixelBlend(0), workbuf, null);
                src_ptr = src.data.ptr + src.meta.ri;
                if (!status.isOk()) {
                    continue :sw 1001;
                }
                v_n = @as(u64, (self.state.width *% self.state.height) *% 4);
                if (v_n <= workbuf.len) {
                    self.compactAlph(subsliceJ(workbuf, v_n));
                }
                continue :sw 1003;
            },
            1001 => {
                self.state.p_decode_alph_limited = if (status.isSuspension()) resume_point else 0;
                continue :sw 1008;
            },
            1002 => {
                {
                    _ = privIoReaderLimitedCopyU32ToSlice(&src_ptr, src_end, self.state.width *% self.state.height, workbuf);
                }
                continue :sw 1003;
            },
            1003 => {
                self.state.vp8x_alph_flags |= 2;
                v_n = @as(u64, self.state.width *% self.state.height);
                if (v_n <= workbuf.len) {
                    if (@as(u32, @as(u8, @truncate(@as(u32, self.state.vp8x_alph_flags) & 12))) == 4) {
                        self.filterAlphHorizontal(subsliceJ(workbuf, v_n));
                    } else if (@as(u32, @as(u8, @truncate(@as(u32, self.state.vp8x_alph_flags) & 12))) == 8) {
                        self.filterAlphVertical(subsliceJ(workbuf, v_n));
                    } else if (@as(u32, @as(u8, @truncate(@as(u32, self.state.vp8x_alph_flags) & 12))) == 12) {
                        self.filterAlphGradient(subsliceJ(workbuf, v_n));
                    }
                }
                self.state.p_decode_alph_limited = 0;
                continue :sw 1008;
            },
            1004 => {
                if (@as(u32, @as(u8, @truncate(@as(u32, self.state.vp8x_alph_flags) & 3))) == 1) continue :sw 1005 else continue :sw 1007;
            },
            1005 => {
                src.meta.ri = byteDistance(src_ptr, src.data.ptr);
                resume_point = 2;
                continue :sw 2;
            },
            1007 => {
                {
                    status = error_bad_vp8x_chunk;
                    continue :sw 1008;
                }
                continue :sw 1003;
            },
            1008 => {
                src.meta.ri = byteDistance(src_ptr, src.data.ptr);
                return status;
            },
            else => unreachable,
        }
    }

    fn compactAlph(self: *Decoder, s: []u8) void {
        _ = self;
        var i: u64 = 0;
        var j: u64 = 0;
        if (s.len > 1073741824) {
            return;
        }
        i = 0;
        j = 1;
        while ((i < s.len) and (j < s.len)) {
            s.ptr[@intCast(i)] = s.ptr[@intCast(j)];
            i +%= 1;
            j +%= 4;
        }
        return;
    }

    fn filterAlphHorizontal(self: *Decoder, s: []u8) void {
        var y: u32 = 0;
        var v_x: u32 = 0;
        var i: u64 = 0;
        var pred: u8 = 0;
        y = 0;
        while (y < self.state.height) {
            pred = 0;
            if (y > 0) {
                i = @as(u64, (y -% 1) *% self.state.width);
                if (i >= s.len) {
                    break;
                }
                pred = s.ptr[@intCast(i)];
            }
            v_x = 0;
            while (v_x < self.state.width) {
                i = @as(u64, (y *% self.state.width) +% v_x);
                if (i >= s.len) {
                    break;
                }
                s.ptr[@intCast(i)] +%= pred;
                pred = s.ptr[@intCast(i)];
                v_x +%= 1;
            }
            y +%= 1;
        }
        return;
    }

    fn filterAlphVertical(self: *Decoder, s: []u8) void {
        var y: u32 = 0;
        var v_x: u32 = 0;
        var i: u64 = 0;
        var pred: u8 = 0;
        v_x = 0;
        while (v_x < self.state.width) {
            pred = 0;
            if (v_x > 0) {
                i = @as(u64, v_x -% 1);
                if (i >= s.len) {
                    break;
                }
                pred = s.ptr[@intCast(i)];
            }
            y = 0;
            while (y < self.state.height) {
                i = @as(u64, (y *% self.state.width) +% v_x);
                if (i >= s.len) {
                    break;
                }
                s.ptr[@intCast(i)] +%= pred;
                pred = s.ptr[@intCast(i)];
                y +%= 1;
            }
            v_x +%= 1;
        }
        return;
    }

    fn filterAlphGradient(self: *Decoder, s: []u8) void {
        var y: u32 = 0;
        var v_x: u32 = 0;
        var i: u64 = 0;
        var pred: u8 = 0;
        var grad: u32 = 0;
        var v_l: u8 = 0;
        var v_t: u8 = 0;
        var v_tl: u8 = 0;
        v_x = 0;
        while (v_x < self.state.width) {
            i = @as(u64, v_x);
            if (i >= s.len) {
                break;
            }
            s.ptr[@intCast(i)] +%= pred;
            pred = s.ptr[@intCast(i)];
            v_x +%= 1;
        }
        y = 1;
        while (y < self.state.height) {
            i = @as(u64, (y -% 1) *% self.state.width);
            if (i >= s.len) {
                break;
            }
            v_t = s.ptr[@intCast(i)];
            v_tl = v_t;
            v_l = v_t;
            v_x = 0;
            while (v_x < self.state.width) {
                i = @as(u64, ((y -% 1) *% self.state.width) +% v_x);
                if (i >= s.len) {
                    break;
                }
                v_t = s.ptr[@intCast(i)];
                i = @as(u64, (y *% self.state.width) +% v_x);
                if (i >= s.len) {
                    break;
                }
                grad = ((@as(u32, v_l)) +% (@as(u32, v_t))) -% (@as(u32, v_tl));
                if (grad > 2147483647) {
                    grad = 0;
                } else if (grad > 255) {
                    grad = 255;
                }
                v_l = @as(u8, @bitCast(@as(i8, @truncate(@as(i32, s.ptr[@intCast(i)]) + @as(i32, @as(u8, @truncate(grad)))))));
                s.ptr[@intCast(i)] = v_l;
                v_tl = v_t;
                v_x +%= 1;
            }
            y +%= 1;
        }
        return;
    }

    fn decodeHuffmanGroups(self: *Decoder, src: *IoBuffer, n_huffman_groups: u32) Status {
        var status: Status = Status.ok;
        var v_hg: u32 = 0;
        var v_ht: u32 = 0;
        var resume_point: u32 = self.state.p_decode_huffman_groups;
        if (resume_point != 0) {
            v_hg = self.buffers.s_decode_huffman_groups.v_hg;
            v_ht = self.buffers.s_decode_huffman_groups.v_ht;
        }
        sw: switch (resume_point) {
            0 => {
                v_hg = 0;
                continue :sw 1002;
            },
            1 => {
                status = self.decodeHuffmanTree(src, v_hg, v_ht);
                if (!status.isOk()) {
                    continue :sw 1007;
                }
                v_ht +%= 1;
                continue :sw 1005;
            },
            1002 => {
                if (v_hg < n_huffman_groups) continue :sw 1003 else continue :sw 1008;
            },
            1003 => {
                v_ht = 0;
                continue :sw 1005;
            },
            1004 => {
                v_hg +%= 1;
                continue :sw 1002;
            },
            1005 => {
                if (v_ht < 5) continue :sw 1006 else continue :sw 1004;
            },
            1006 => {
                resume_point = 1;
                continue :sw 1;
            },
            1007 => {
                self.state.p_decode_huffman_groups = if (status.isSuspension()) resume_point else 0;
                self.buffers.s_decode_huffman_groups.v_hg = v_hg;
                self.buffers.s_decode_huffman_groups.v_ht = v_ht;
                continue :sw 1009;
            },
            1008 => {
                self.state.p_decode_huffman_groups = 0;
                continue :sw 1009;
            },
            1009 => return status,
            else => unreachable,
        }
    }

    fn decodeHuffmanTree(self: *Decoder, src: *IoBuffer, hg: u32, ht: u32) Status {
        var t_0: u8 = 0;
        var status: Status = Status.ok;
        var c8: u8 = 0;
        var use_simple: u32 = 0;
        var v_status: Status = Status.ok;
        var src_ptr: [*]const u8 = emptyConstPtr(u8);
        var src_base: [*]const u8 = emptyConstPtr(u8);
        var src_start: [*]const u8 = emptyConstPtr(u8);
        var src_end: [*]const u8 = emptyConstPtr(u8);
        src_base = src.data.ptr;
        src_start = src_base + src.meta.ri;
        src_ptr = src_start;
        src_end = src_base + src.meta.wi;
        var resume_point: u32 = self.state.p_decode_huffman_tree;
        sw: switch (resume_point) {
            0 => {
                if (ht >= 4) {
                    self.state.ht_n_symbols = 40;
                } else if (ht > 0) {
                    self.state.ht_n_symbols = 256;
                } else if (self.state.color_cache_bits == 0) {
                    self.state.ht_n_symbols = 280;
                } else {
                    self.state.ht_n_symbols = 280 +% (@as(u32, 1) << @intCast(self.state.color_cache_bits));
                }
                if (self.state.n_bits < 1) continue :sw 1001 else continue :sw 1002;
            },
            1 => {
                if (src_ptr == src_end) {
                    status = Status.suspension_short_read;
                    continue :sw 1003;
                }
                t_0 = src_ptr[0];
                src_ptr += 1;
                c8 = t_0;
                self.state.bits = @as(u32, c8);
                self.state.n_bits = 8;
                continue :sw 1002;
            },
            2 => {
                status = self.decodeHuffmanTreeSimple(src, hg, ht);
                src_ptr = src.data.ptr + src.meta.ri;
                if (!status.isOk()) {
                    continue :sw 1003;
                }
                continue :sw 1008;
            },
            3 => {
                status = self.decodeCodeLengthCodeLengths(src);
                src_ptr = src.data.ptr + src.meta.ri;
                if (!status.isOk()) {
                    continue :sw 1003;
                }
                v_status = self.buildCodeLengthsHuffmanNodes();
                if (!v_status.isOk()) {
                    status = v_status;
                    if (status.isError()) {
                        continue :sw 1007;
                    } else if (status.isSuspension()) {
                        status = Status.error_cannot_return_a_suspension;
                        continue :sw 1007;
                    }
                    continue :sw 1008;
                }
                src.meta.ri = byteDistance(src_ptr, src.data.ptr);
                resume_point = 4;
                continue :sw 4;
            },
            4 => {
                status = self.buildCodeLengths(src);
                src_ptr = src.data.ptr + src.meta.ri;
                if (!status.isOk()) {
                    continue :sw 1003;
                }
                v_status = self.buildHuffmanNodes(hg, ht);
                if (!v_status.isOk()) {
                    status = v_status;
                    if (status.isError()) {
                        continue :sw 1007;
                    } else if (status.isSuspension()) {
                        status = Status.error_cannot_return_a_suspension;
                        continue :sw 1007;
                    }
                    continue :sw 1008;
                }
                continue :sw 1008;
            },
            1001 => {
                resume_point = 1;
                continue :sw 1;
            },
            1002 => {
                use_simple = self.state.bits & 1;
                self.state.bits >>= 1;
                self.state.n_bits -%= 1;
                if (use_simple != 0) continue :sw 1004 else continue :sw 1006;
            },
            1003 => {
                self.state.p_decode_huffman_tree = if (status.isSuspension()) resume_point else 0;
                continue :sw 1007;
            },
            1004 => {
                src.meta.ri = byteDistance(src_ptr, src.data.ptr);
                resume_point = 2;
                continue :sw 2;
            },
            1006 => {
                src.meta.ri = byteDistance(src_ptr, src.data.ptr);
                resume_point = 3;
                continue :sw 3;
            },
            1007 => {
                src.meta.ri = byteDistance(src_ptr, src.data.ptr);
                return status;
            },
            1008 => {
                self.state.p_decode_huffman_tree = 0;
                continue :sw 1007;
            },
            else => unreachable,
        }
    }

    fn decodeHuffmanTreeSimple(self: *Decoder, src: *IoBuffer, hg: u32, ht: u32) Status {
        var t_0: u8 = 0;
        var t_1: u8 = 0;
        var t_2: u8 = 0;
        var status: Status = Status.ok;
        var c8: u8 = 0;
        var use_second_symbol: u32 = 0;
        var first_symbol_n_bits: u32 = 0;
        var symbol0: u32 = 0;
        var symbol1: u32 = 0;
        var base_offset: u32 = 0;
        var src_ptr: [*]const u8 = emptyConstPtr(u8);
        var src_base: [*]const u8 = emptyConstPtr(u8);
        var src_start: [*]const u8 = emptyConstPtr(u8);
        var src_end: [*]const u8 = emptyConstPtr(u8);
        src_base = src.data.ptr;
        src_start = src_base + src.meta.ri;
        src_ptr = src_start;
        src_end = src_base + src.meta.wi;
        var resume_point: u32 = self.state.p_decode_huffman_tree_simple;
        if (resume_point != 0) {
            use_second_symbol = self.buffers.s_decode_huffman_tree_simple.use_second_symbol;
            first_symbol_n_bits = self.buffers.s_decode_huffman_tree_simple.first_symbol_n_bits;
            symbol0 = self.buffers.s_decode_huffman_tree_simple.symbol0;
            base_offset = self.buffers.s_decode_huffman_tree_simple.base_offset;
        }
        sw: switch (resume_point) {
            0 => {
                if (self.state.n_bits < 2) continue :sw 1001 else continue :sw 1002;
            },
            1 => {
                if (src_ptr == src_end) {
                    status = Status.suspension_short_read;
                    continue :sw 1003;
                }
                t_0 = src_ptr[0];
                src_ptr += 1;
                c8 = t_0;
                if (self.state.n_bits >= 2) {
                    status = error_internal_error_inconsistent_n_bits;
                    continue :sw 1004;
                }
                self.state.bits |= (@as(u32, c8)) << @intCast(self.state.n_bits);
                self.state.n_bits +%= 8;
                continue :sw 1002;
            },
            2 => {
                if (src_ptr == src_end) {
                    status = Status.suspension_short_read;
                    continue :sw 1003;
                }
                t_1 = src_ptr[0];
                src_ptr += 1;
                c8 = t_1;
                if (self.state.n_bits >= first_symbol_n_bits) {
                    status = error_internal_error_inconsistent_n_bits;
                    continue :sw 1004;
                }
                self.state.bits |= (@as(u32, c8)) << @intCast(self.state.n_bits);
                self.state.n_bits +%= 8;
                continue :sw 1006;
            },
            3 => {
                if (src_ptr == src_end) {
                    status = Status.suspension_short_read;
                    continue :sw 1003;
                }
                t_2 = src_ptr[0];
                src_ptr += 1;
                c8 = t_2;
                if (self.state.n_bits >= 8) {
                    status = error_internal_error_inconsistent_n_bits;
                    continue :sw 1004;
                }
                self.state.bits |= (@as(u32, c8)) << @intCast(self.state.n_bits);
                self.state.n_bits +%= 8;
                continue :sw 1011;
            },
            1001 => {
                resume_point = 1;
                continue :sw 1;
            },
            1002 => {
                use_second_symbol = self.state.bits & 1;
                first_symbol_n_bits = (((self.state.bits & 2) >> 1) *% 7) +% 1;
                self.state.bits >>= 2;
                self.state.n_bits -%= 2;
                if (self.state.n_bits < first_symbol_n_bits) continue :sw 1005 else continue :sw 1006;
            },
            1003 => {
                self.state.p_decode_huffman_tree_simple = if (status.isSuspension()) resume_point else 0;
                self.buffers.s_decode_huffman_tree_simple.use_second_symbol = use_second_symbol;
                self.buffers.s_decode_huffman_tree_simple.first_symbol_n_bits = first_symbol_n_bits;
                self.buffers.s_decode_huffman_tree_simple.symbol0 = symbol0;
                self.buffers.s_decode_huffman_tree_simple.base_offset = base_offset;
                continue :sw 1004;
            },
            1004 => {
                src.meta.ri = byteDistance(src_ptr, src.data.ptr);
                return status;
            },
            1005 => {
                resume_point = 2;
                continue :sw 2;
            },
            1006 => {
                symbol0 = self.state.bits & ((@as(u32, 1) << @intCast(first_symbol_n_bits)) -% 1);
                self.state.bits >>= @intCast(first_symbol_n_bits);
                self.state.n_bits -%= first_symbol_n_bits;
                base_offset = @as(u32, HUFFMAN_TABLE_BASE_OFFSETS[@intCast(ht)]);
                if (use_second_symbol != 0) continue :sw 1007 else continue :sw 1009;
            },
            1007 => {
                if (self.state.n_bits < 8) continue :sw 1010 else continue :sw 1011;
            },
            1009 => {
                {
                    self.buffers.huffman_nodes[@intCast(hg)][@intCast(base_offset)] = @as(u16, @truncate(symbol0 | 32768));
                }
                continue :sw 1012;
            },
            1010 => {
                resume_point = 3;
                continue :sw 3;
            },
            1011 => {
                symbol1 = self.state.bits & 255;
                self.state.bits >>= 8;
                self.state.n_bits -%= 8;
                self.buffers.huffman_nodes[@intCast(hg)][@intCast(base_offset)] = @as(u16, @truncate(base_offset +% 1));
                self.buffers.huffman_nodes[@intCast(hg)][@as(usize, @intCast(base_offset +% 1))] = @as(u16, @truncate(symbol0 | 32768));
                self.buffers.huffman_nodes[@intCast(hg)][@as(usize, @intCast(base_offset +% 2))] = @as(u16, @truncate(symbol1 | 32768));
                continue :sw 1012;
            },
            1012 => {
                self.state.p_decode_huffman_tree_simple = 0;
                continue :sw 1004;
            },
            else => unreachable,
        }
    }

    fn decodeCodeLengthCodeLengths(self: *Decoder, src: *IoBuffer) Status {
        var t_0: u8 = 0;
        var t_1: u8 = 0;
        var status: Status = Status.ok;
        var c8: u8 = 0;
        var n_codes: u32 = 0;
        var i: u32 = 0;
        var src_ptr: [*]const u8 = emptyConstPtr(u8);
        var src_base: [*]const u8 = emptyConstPtr(u8);
        var src_start: [*]const u8 = emptyConstPtr(u8);
        var src_end: [*]const u8 = emptyConstPtr(u8);
        src_base = src.data.ptr;
        src_start = src_base + src.meta.ri;
        src_ptr = src_start;
        src_end = src_base + src.meta.wi;
        var resume_point: u32 = self.state.p_decode_code_length_code_lengths;
        if (resume_point != 0) {
            n_codes = self.buffers.s_decode_code_length_code_lengths.n_codes;
            i = self.buffers.s_decode_code_length_code_lengths.i;
        }
        sw: switch (resume_point) {
            0 => {
                if (self.state.n_bits < 4) continue :sw 1001 else continue :sw 1002;
            },
            1 => {
                if (src_ptr == src_end) {
                    status = Status.suspension_short_read;
                    continue :sw 1003;
                }
                t_0 = src_ptr[0];
                src_ptr += 1;
                c8 = t_0;
                if (self.state.n_bits >= 4) {
                    status = error_internal_error_inconsistent_n_bits;
                    continue :sw 1004;
                }
                self.state.bits |= (@as(u32, c8)) << @intCast(self.state.n_bits);
                self.state.n_bits +%= 8;
                continue :sw 1002;
            },
            2 => {
                if (src_ptr == src_end) {
                    status = Status.suspension_short_read;
                    continue :sw 1003;
                }
                t_1 = src_ptr[0];
                src_ptr += 1;
                c8 = t_1;
                if (self.state.n_bits >= 3) {
                    status = error_internal_error_inconsistent_n_bits;
                    continue :sw 1004;
                }
                self.state.bits |= (@as(u32, c8)) << @intCast(self.state.n_bits);
                self.state.n_bits +%= 8;
                continue :sw 1009;
            },
            1001 => {
                resume_point = 1;
                continue :sw 1;
            },
            1002 => {
                n_codes = (self.state.bits & 15) +% 4;
                self.state.bits >>= 4;
                self.state.n_bits -%= 4;
                i = 0;
                continue :sw 1006;
            },
            1003 => {
                self.state.p_decode_code_length_code_lengths = if (status.isSuspension()) resume_point else 0;
                self.buffers.s_decode_code_length_code_lengths.n_codes = n_codes;
                self.buffers.s_decode_code_length_code_lengths.i = i;
                continue :sw 1004;
            },
            1004 => {
                src.meta.ri = byteDistance(src_ptr, src.data.ptr);
                return status;
            },
            1005 => {
                while (i < 19) {
                    self.state.code_length_code_lengths[@as(usize, @intCast(CODE_LENGTH_CODE_ORDER[@intCast(i)]))] = 0;
                    i +%= 1;
                }
                self.state.p_decode_code_length_code_lengths = 0;
                continue :sw 1004;
            },
            1006 => {
                if (i < n_codes) continue :sw 1007 else continue :sw 1005;
            },
            1007 => {
                if (self.state.n_bits < 3) continue :sw 1008 else continue :sw 1009;
            },
            1008 => {
                resume_point = 2;
                continue :sw 2;
            },
            1009 => {
                self.state.code_length_code_lengths[@as(usize, @intCast(CODE_LENGTH_CODE_ORDER[@intCast(i)]))] = @as(u8, @truncate(self.state.bits & 7));
                self.state.bits >>= 3;
                self.state.n_bits -%= 3;
                i +%= 1;
                continue :sw 1006;
            },
            else => unreachable,
        }
    }

    fn buildCodeLengthsHuffmanNodes(self: *Decoder) Status {
        var code_bits: u32 = 0;
        var code_len: u32 = 0;
        var symbol: u32 = 0;
        var histogram: [8]u32 = @splat(0);
        var n_used_symbols: u32 = 0;
        var last_used_symbol: u32 = 0;
        var subscription_weight: u32 = 0;
        var subscription_total: u32 = 0;
        var curr_code: u32 = 0;
        var next_codes: [9]u32 = @splat(0);
        var n_branches: u32 = 0;
        var v_h: u32 = 0;
        var children: u32 = 0;
        var node: u16 = 0;
        symbol = 0;
        while (symbol < 19) {
            code_len = @as(u32, self.state.code_length_code_lengths[@intCast(symbol)]);
            if (code_len != 0) {
                histogram[@intCast(code_len)] +%= 1;
                n_used_symbols +%= 1;
                last_used_symbol = symbol;
            }
            symbol +%= 1;
        }
        if (n_used_symbols < 1) {
            return error_bad_huffman_code;
        } else if (n_used_symbols == 1) {
            self.buffers.code_lengths_huffman_nodes[0] = @as(u16, @truncate(last_used_symbol | 32768));
            return Status.ok;
        }
        subscription_weight = 16384;
        code_len = 1;
        while (true) {
            curr_code = (curr_code +% histogram[@intCast(code_len)]) << 1;
            next_codes[@as(usize, @intCast(code_len +% 1))] = curr_code;
            subscription_total +%= subscription_weight *% histogram[@intCast(code_len)];
            subscription_weight >>= 1;
            if (code_len >= 7) {
                break;
            }
            code_len +%= 1;
        }
        if (subscription_total > 32768) {
            return error_bad_huffman_code_over_subscribed;
        } else if (subscription_total < 32768) {
            return error_bad_huffman_code_under_subscribed;
        }
        self.buffers.code_lengths_huffman_nodes[0] = 0;
        symbol = 0;
        while (symbol < 19) {
            code_len = @as(u32, self.state.code_length_code_lengths[@intCast(symbol)]);
            if (code_len > 0) {
                code_bits = next_codes[@intCast(code_len)];
                next_codes[@intCast(code_len)] +%= 1;
                code_bits <<= @intCast(32 -% code_len);
                v_h = 0;
                while (code_len > 0) {
                    node = self.buffers.code_lengths_huffman_nodes[@intCast(v_h)];
                    if (@as(u32, node) == 0) {
                        children = 1 +% (2 *% n_branches);
                        children = @as(u32, @min(children, 35));
                        self.buffers.code_lengths_huffman_nodes[@intCast(v_h)] = @as(u16, @truncate(children));
                        self.buffers.code_lengths_huffman_nodes[@intCast(children)] = 0;
                        self.buffers.code_lengths_huffman_nodes[@as(usize, @intCast(children +% 1))] = 0;
                        v_h = children +% (code_bits >> 31);
                        n_branches +%= 1;
                    } else {
                        children = @as(u32, node);
                        v_h = @as(u32, @min(children, 35)) +% (code_bits >> 31);
                    }
                    code_bits <<= 1;
                    code_len -%= 1;
                }
                self.buffers.code_lengths_huffman_nodes[@intCast(v_h)] = @as(u16, @truncate(symbol | 32768));
            }
            symbol +%= 1;
        }
        return Status.ok;
    }

    fn buildHuffmanNodes(self: *Decoder, hg: u32, ht: u32) Status {
        var base_offset: u32 = 0;
        var code_bits: u32 = 0;
        var code_len: u32 = 0;
        var symbol: u32 = 0;
        var histogram: [16]u32 = @splat(0);
        var n_used_symbols: u32 = 0;
        var last_used_symbol: u32 = 0;
        var subscription_weight: u32 = 0;
        var subscription_total: u32 = 0;
        var curr_code: u32 = 0;
        var next_codes: [17]u32 = @splat(0);
        var n_branches: u32 = 0;
        var v_h: u32 = 0;
        var children: u32 = 0;
        var node: u16 = 0;
        base_offset = @as(u32, HUFFMAN_TABLE_BASE_OFFSETS[@intCast(ht)]);
        symbol = 0;
        while (symbol < self.state.ht_n_symbols) {
            code_len = @as(u32, @as(u16, @truncate(@as(u32, self.buffers.code_lengths[@intCast(symbol)]) & 15)));
            if (code_len != 0) {
                histogram[@intCast(code_len)] +%= 1;
                n_used_symbols +%= 1;
                last_used_symbol = symbol;
            }
            symbol +%= 1;
        }
        if (n_used_symbols < 1) {
            return error_bad_huffman_code;
        } else if (n_used_symbols == 1) {
            self.buffers.huffman_nodes[@intCast(hg)][@intCast(base_offset)] = @as(u16, @truncate(last_used_symbol | 32768));
            return Status.ok;
        }
        subscription_weight = 16384;
        code_len = 1;
        while (true) {
            curr_code = (curr_code +% histogram[@intCast(code_len)]) << 1;
            next_codes[@as(usize, @intCast(code_len +% 1))] = curr_code;
            subscription_total +%= subscription_weight *% histogram[@intCast(code_len)];
            subscription_weight >>= 1;
            if (code_len >= 15) {
                break;
            }
            code_len +%= 1;
        }
        if (subscription_total > 32768) {
            return error_bad_huffman_code_over_subscribed;
        } else if (subscription_total < 32768) {
            return error_bad_huffman_code_under_subscribed;
        }
        self.buffers.huffman_nodes[@intCast(hg)][@intCast(base_offset)] = 0;
        symbol = 0;
        while (symbol < self.state.ht_n_symbols) {
            code_len = @as(u32, @as(u16, @truncate(@as(u32, self.buffers.code_lengths[@intCast(symbol)]) & 15)));
            if (code_len != 0) {
                code_bits = next_codes[@intCast(code_len)];
                next_codes[@intCast(code_len)] +%= 1;
                code_bits <<= @intCast(32 -% code_len);
                v_h = base_offset;
                while (code_len > 0) {
                    node = self.buffers.huffman_nodes[@intCast(hg)][@intCast(v_h)];
                    if (@as(u32, node) == 0) {
                        children = base_offset +% (1 +% (2 *% n_branches));
                        children = @as(u32, @min(children, 6265));
                        self.buffers.huffman_nodes[@intCast(hg)][@intCast(v_h)] = @as(u16, @truncate(children));
                        self.buffers.huffman_nodes[@intCast(hg)][@intCast(children)] = 0;
                        self.buffers.huffman_nodes[@intCast(hg)][@as(usize, @intCast(children +% 1))] = 0;
                        v_h = children +% (code_bits >> 31);
                        n_branches +%= 1;
                    } else {
                        children = @as(u32, node);
                        v_h = @as(u32, @min(children, 6265)) +% (code_bits >> 31);
                    }
                    code_bits <<= 1;
                    code_len -%= 1;
                }
                self.buffers.huffman_nodes[@intCast(hg)][@intCast(v_h)] = @as(u16, @truncate(symbol | 32768));
            }
            symbol +%= 1;
        }
        return Status.ok;
    }

    fn buildCodeLengths(self: *Decoder, src: *IoBuffer) Status {
        var t_0: u8 = 0;
        var t_1: u8 = 0;
        var t_2: u8 = 0;
        var t_3: u8 = 0;
        var t_4: u8 = 0;
        var status: Status = Status.ok;
        var c8: u8 = 0;
        var use_length: u32 = 0;
        var length_n_bits: u32 = 0;
        var v_length: u32 = 0;
        var prev_code_length: u16 = 0;
        var v_h: u32 = 0;
        var v_s: u32 = 0;
        var s_max: u32 = 0;
        var node: u16 = 0;
        var symbol: u32 = 0;
        var repeat_value: u16 = 0;
        var repeat_n_bits: u32 = 0;
        var src_ptr: [*]const u8 = emptyConstPtr(u8);
        var src_base: [*]const u8 = emptyConstPtr(u8);
        var src_start: [*]const u8 = emptyConstPtr(u8);
        var src_end: [*]const u8 = emptyConstPtr(u8);
        src_base = src.data.ptr;
        src_start = src_base + src.meta.ri;
        src_ptr = src_start;
        src_end = src_base + src.meta.wi;
        var resume_point: u32 = self.state.p_build_code_lengths;
        if (resume_point != 0) {
            length_n_bits = self.buffers.s_build_code_lengths.length_n_bits;
            prev_code_length = self.buffers.s_build_code_lengths.prev_code_length;
            v_s = self.buffers.s_build_code_lengths.v_s;
            s_max = self.buffers.s_build_code_lengths.s_max;
            node = self.buffers.s_build_code_lengths.node;
            repeat_value = self.buffers.s_build_code_lengths.repeat_value;
            repeat_n_bits = self.buffers.s_build_code_lengths.repeat_n_bits;
        }
        sw: switch (resume_point) {
            0 => {
                if (self.state.n_bits < 1) continue :sw 1001 else continue :sw 1002;
            },
            1 => {
                if (src_ptr == src_end) {
                    status = Status.suspension_short_read;
                    continue :sw 1003;
                }
                t_0 = src_ptr[0];
                src_ptr += 1;
                c8 = t_0;
                self.state.bits = @as(u32, c8);
                self.state.n_bits = 8;
                continue :sw 1002;
            },
            2 => {
                if (src_ptr == src_end) {
                    status = Status.suspension_short_read;
                    continue :sw 1003;
                }
                t_1 = src_ptr[0];
                src_ptr += 1;
                c8 = t_1;
                if (self.state.n_bits >= 3) {
                    status = error_internal_error_inconsistent_n_bits;
                    continue :sw 1008;
                }
                self.state.bits |= (@as(u32, c8)) << @intCast(self.state.n_bits);
                self.state.n_bits +%= 8;
                continue :sw 1007;
            },
            3 => {
                if (src_ptr == src_end) {
                    status = Status.suspension_short_read;
                    continue :sw 1003;
                }
                t_2 = src_ptr[0];
                src_ptr += 1;
                c8 = t_2;
                if (self.state.n_bits >= length_n_bits) {
                    status = error_internal_error_inconsistent_n_bits;
                    continue :sw 1008;
                }
                self.state.bits |= (@as(u32, c8)) << @intCast(self.state.n_bits);
                self.state.n_bits +%= 8;
                continue :sw 1010;
            },
            4 => {
                if (src_ptr == src_end) {
                    status = Status.suspension_short_read;
                    continue :sw 1003;
                }
                t_3 = src_ptr[0];
                src_ptr += 1;
                c8 = t_3;
                self.state.bits = @as(u32, c8);
                self.state.n_bits = 8;
                continue :sw 1018;
            },
            5 => {
                if (src_ptr == src_end) {
                    status = Status.suspension_short_read;
                    continue :sw 1003;
                }
                t_4 = src_ptr[0];
                src_ptr += 1;
                c8 = t_4;
                if (self.state.n_bits >= repeat_n_bits) {
                    status = error_internal_error_inconsistent_n_bits;
                    continue :sw 1008;
                }
                self.state.bits |= (@as(u32, c8)) << @intCast(self.state.n_bits);
                self.state.n_bits +%= 8;
                continue :sw 1020;
            },
            1001 => {
                resume_point = 1;
                continue :sw 1;
            },
            1002 => {
                use_length = self.state.bits & 1;
                self.state.bits >>= 1;
                self.state.n_bits -%= 1;
                self.state.ht_code_lengths_remaining = self.state.ht_n_symbols;
                if (use_length != 0) continue :sw 1004 else continue :sw 1005;
            },
            1003 => {
                self.state.p_build_code_lengths = if (status.isSuspension()) resume_point else 0;
                self.buffers.s_build_code_lengths.length_n_bits = length_n_bits;
                self.buffers.s_build_code_lengths.prev_code_length = prev_code_length;
                self.buffers.s_build_code_lengths.v_s = v_s;
                self.buffers.s_build_code_lengths.s_max = s_max;
                self.buffers.s_build_code_lengths.node = node;
                self.buffers.s_build_code_lengths.repeat_value = repeat_value;
                self.buffers.s_build_code_lengths.repeat_n_bits = repeat_n_bits;
                continue :sw 1008;
            },
            1004 => {
                if (self.state.n_bits < 3) continue :sw 1006 else continue :sw 1007;
            },
            1005 => {
                prev_code_length = 8;
                continue :sw 1013;
            },
            1006 => {
                resume_point = 2;
                continue :sw 2;
            },
            1007 => {
                length_n_bits = ((self.state.bits & 7) *% 2) +% 2;
                self.state.bits >>= 3;
                self.state.n_bits -%= 3;
                continue :sw 1010;
            },
            1008 => {
                src.meta.ri = byteDistance(src_ptr, src.data.ptr);
                return status;
            },
            1009 => {
                v_length = (self.state.bits & ((@as(u32, 1) << @intCast(length_n_bits)) -% 1)) +% 2;
                self.state.bits >>= @intCast(length_n_bits);
                self.state.n_bits -%= length_n_bits;
                if (v_length > self.state.ht_n_symbols) {
                    status = error_bad_huffman_code;
                    continue :sw 1008;
                }
                self.state.ht_code_lengths_remaining = v_length;
                continue :sw 1005;
            },
            1010 => {
                if (self.state.n_bits < length_n_bits) continue :sw 1011 else continue :sw 1009;
            },
            1011 => {
                resume_point = 3;
                continue :sw 3;
            },
            1013 => {
                if (v_s < self.state.ht_n_symbols) continue :sw 1014 else continue :sw 1021;
            },
            1014 => {
                if (self.state.ht_code_lengths_remaining <= 0) {
                    while (v_s < self.state.ht_n_symbols) {
                        self.buffers.code_lengths[@intCast(v_s)] = 0;
                        v_s +%= 1;
                    }
                    continue :sw 1021;
                }
                self.state.ht_code_lengths_remaining -%= 1;
                v_h = 0;
                continue :sw 1016;
            },
            1015 => {
                symbol = @as(u32, @as(u16, @truncate(@as(u32, node) & 32767)));
                if (symbol == 0) {
                    self.buffers.code_lengths[@intCast(v_s)] = 0;
                    v_s +%= 1;
                    continue :sw 1013;
                } else if (symbol < 16) {
                    prev_code_length = @as(u16, @truncate(symbol));
                    self.buffers.code_lengths[@intCast(v_s)] = prev_code_length;
                    v_s +%= 1;
                    continue :sw 1013;
                } else if (symbol == 16) {
                    repeat_value = prev_code_length;
                } else {
                    repeat_value = 0;
                }
                repeat_n_bits = @as(u32, REPEAT_N_BITS[@as(usize, @intCast(symbol & 3))]);
                s_max = (@as(u32, REPEAT_COUNTS[@as(usize, @intCast(symbol & 3))])) +% v_s;
                if (self.state.n_bits < repeat_n_bits) continue :sw 1019 else continue :sw 1020;
            },
            1016 => {
                node = self.buffers.code_lengths_huffman_nodes[@intCast(v_h)];
                if (@as(u32, node) >= 32768) {
                    continue :sw 1015;
                } else if (@as(u32, node) > 35) {
                    status = error_internal_error_inconsistent_huffman_code;
                    continue :sw 1008;
                }
                if (self.state.n_bits < 1) continue :sw 1017 else continue :sw 1018;
            },
            1017 => {
                resume_point = 4;
                continue :sw 4;
            },
            1018 => {
                v_h = (@as(u32, node)) +% (self.state.bits & 1);
                self.state.bits >>= 1;
                self.state.n_bits -%= 1;
                continue :sw 1016;
            },
            1019 => {
                resume_point = 5;
                continue :sw 5;
            },
            1020 => {
                s_max +%= self.state.bits & ((@as(u32, 1) << @intCast(repeat_n_bits)) -% 1);
                self.state.bits >>= @intCast(repeat_n_bits);
                self.state.n_bits -%= repeat_n_bits;
                if (s_max > self.state.ht_n_symbols) {
                    status = error_bad_huffman_code;
                    continue :sw 1008;
                }
                while (v_s < s_max) {
                    self.buffers.code_lengths[@intCast(v_s)] = repeat_value;
                    v_s +%= 1;
                }
                continue :sw 1013;
            },
            1021 => {
                self.state.p_build_code_lengths = 0;
                continue :sw 1008;
            },
            else => unreachable,
        }
    }

    fn decodePixelsSlow(self: *Decoder, dst: []u8, src: *IoBuffer, a_width: u32, a_height: u32, tile_data: []const u8, tile_size_log2: u32) Status {
        var t_0: u8 = 0;
        var t_1: u8 = 0;
        var t_2: u8 = 0;
        var t_3: u8 = 0;
        var t_4: u8 = 0;
        var t_5: u8 = 0;
        var t_6: u8 = 0;
        var status: Status = Status.ok;
        var c8: u8 = 0;
        var p: u64 = 0;
        var p_max: u64 = 0;
        var v_tile_size_log2: u32 = 0;
        var width_in_tiles: u32 = 0;
        var v_x: u32 = 0;
        var y: u32 = 0;
        var i: u32 = 0;
        var v_hg: u32 = 0;
        var v_h: u32 = 0;
        var node: u16 = 0;
        var pixel_g: u32 = 0;
        var v_color: u32 = 0;
        var dst_pixel: []u8 = &.{};
        var back_ref_len_n_bits: u32 = 0;
        var back_ref_len_minus_1: u32 = 0;
        var back_ref_dist_n_bits: u32 = 0;
        var back_ref_dist_sym: u32 = 0;
        var back_ref_dist_premap_minus_1: u32 = 0;
        var back_ref_dist_minus_1: u32 = 0;
        var dm: u32 = 0;
        var dx: u32 = 0;
        var dy: u32 = 0;
        var p_end: u64 = 0;
        var dist4: u64 = 0;
        var v_q: u64 = 0;
        var color_cache_pixels: []u8 = &.{};
        var color_cache_p: u64 = 0;
        var color_cache_shift: u32 = 0;
        var src_ptr: [*]const u8 = emptyConstPtr(u8);
        var src_base: [*]const u8 = emptyConstPtr(u8);
        var src_start: [*]const u8 = emptyConstPtr(u8);
        var src_end: [*]const u8 = emptyConstPtr(u8);
        src_base = src.data.ptr;
        src_start = src_base + src.meta.ri;
        src_ptr = src_start;
        src_end = src_base + src.meta.wi;
        var resume_point: u32 = self.state.p_decode_pixels_slow;
        if (resume_point != 0) {
            p = self.buffers.s_decode_pixels_slow.p;
            p_max = self.buffers.s_decode_pixels_slow.p_max;
            v_tile_size_log2 = self.buffers.s_decode_pixels_slow.v_tile_size_log2;
            width_in_tiles = self.buffers.s_decode_pixels_slow.width_in_tiles;
            v_x = self.buffers.s_decode_pixels_slow.v_x;
            y = self.buffers.s_decode_pixels_slow.y;
            v_hg = self.buffers.s_decode_pixels_slow.v_hg;
            node = self.buffers.s_decode_pixels_slow.node;
            v_color = self.buffers.s_decode_pixels_slow.v_color;
            back_ref_len_n_bits = self.buffers.s_decode_pixels_slow.back_ref_len_n_bits;
            back_ref_len_minus_1 = self.buffers.s_decode_pixels_slow.back_ref_len_minus_1;
            back_ref_dist_n_bits = self.buffers.s_decode_pixels_slow.back_ref_dist_n_bits;
            back_ref_dist_premap_minus_1 = self.buffers.s_decode_pixels_slow.back_ref_dist_premap_minus_1;
            color_cache_p = self.buffers.s_decode_pixels_slow.color_cache_p;
        }
        sw: switch (resume_point) {
            0 => {
                p_max = @as(u64, (4 *% a_width) *% a_height);
                if (dst.len < p_max) {
                    status = error_internal_error_inconsistent_dst_buffer;
                    continue :sw 1001;
                }
                if (tile_size_log2 != 0) {
                    v_tile_size_log2 = tile_size_log2;
                    width_in_tiles = (a_width +% ((@as(u32, 1) << @intCast(v_tile_size_log2)) -% 1)) >> @intCast(v_tile_size_log2);
                } else {
                    v_tile_size_log2 = 31;
                    width_in_tiles = 1;
                }
                continue :sw 1003;
            },
            1 => {
                if (src_ptr == src_end) {
                    status = Status.suspension_short_read;
                    continue :sw 1009;
                }
                t_0 = src_ptr[0];
                src_ptr += 1;
                c8 = t_0;
                self.state.bits = @as(u32, c8);
                self.state.n_bits = 8;
                continue :sw 1008;
            },
            2 => {
                if (src_ptr == src_end) {
                    status = Status.suspension_short_read;
                    continue :sw 1009;
                }
                t_1 = src_ptr[0];
                src_ptr += 1;
                c8 = t_1;
                self.state.bits = @as(u32, c8);
                self.state.n_bits = 8;
                continue :sw 1016;
            },
            3 => {
                if (src_ptr == src_end) {
                    status = Status.suspension_short_read;
                    continue :sw 1009;
                }
                t_2 = src_ptr[0];
                src_ptr += 1;
                c8 = t_2;
                self.state.bits = @as(u32, c8);
                self.state.n_bits = 8;
                continue :sw 1020;
            },
            4 => {
                if (src_ptr == src_end) {
                    status = Status.suspension_short_read;
                    continue :sw 1009;
                }
                t_3 = src_ptr[0];
                src_ptr += 1;
                c8 = t_3;
                self.state.bits = @as(u32, c8);
                self.state.n_bits = 8;
                continue :sw 1024;
            },
            5 => {
                if (src_ptr == src_end) {
                    status = Status.suspension_short_read;
                    continue :sw 1009;
                }
                t_4 = src_ptr[0];
                src_ptr += 1;
                c8 = t_4;
                if (self.state.n_bits >= back_ref_len_n_bits) {
                    status = error_internal_error_inconsistent_n_bits;
                    continue :sw 1001;
                }
                self.state.bits |= (@as(u32, c8)) << @intCast(self.state.n_bits);
                self.state.n_bits +%= 8;
                continue :sw 1032;
            },
            6 => {
                if (src_ptr == src_end) {
                    status = Status.suspension_short_read;
                    continue :sw 1009;
                }
                t_5 = src_ptr[0];
                src_ptr += 1;
                c8 = t_5;
                self.state.bits = @as(u32, c8);
                self.state.n_bits = 8;
                continue :sw 1037;
            },
            7 => {
                if (src_ptr == src_end) {
                    status = Status.suspension_short_read;
                    continue :sw 1009;
                }
                t_6 = src_ptr[0];
                src_ptr += 1;
                c8 = t_6;
                if (self.state.n_bits >= back_ref_dist_n_bits) {
                    status = error_internal_error_inconsistent_n_bits;
                    continue :sw 1001;
                }
                self.state.bits |= (@as(u32, c8)) << @intCast(self.state.n_bits);
                self.state.n_bits +%= 8;
                continue :sw 1044;
            },
            1001 => {
                src.meta.ri = byteDistance(src_ptr, src.data.ptr);
                return status;
            },
            1003 => {
                if (p < p_max) continue :sw 1004 else continue :sw 1046;
            },
            1004 => {
                i = ((((y >> @intCast(v_tile_size_log2)) *% width_in_tiles) +% (v_x >> @intCast(v_tile_size_log2))) *% 4) +% 1;
                if ((@as(u64, i)) < tile_data.len) {
                    v_hg = @as(u32, tile_data.ptr[@as(usize, @intCast(@as(u64, i)))]);
                }
                v_h = @as(u32, HUFFMAN_TABLE_BASE_OFFSETS[0]);
                continue :sw 1006;
            },
            1005 => {
                pixel_g = @as(u32, @as(u16, @truncate(@as(u32, node) & 32767)));
                if (pixel_g < 256) continue :sw 1010 else continue :sw 1012;
            },
            1006 => {
                node = self.buffers.huffman_nodes[@intCast(v_hg)][@intCast(v_h)];
                if (@as(u32, node) >= 32768) {
                    continue :sw 1005;
                } else if (@as(u32, node) > 6265) {
                    status = error_internal_error_inconsistent_huffman_code;
                    continue :sw 1001;
                }
                if (self.state.n_bits < 1) continue :sw 1007 else continue :sw 1008;
            },
            1007 => {
                resume_point = 1;
                continue :sw 1;
            },
            1008 => {
                v_h = (@as(u32, node)) +% (self.state.bits & 1);
                self.state.bits >>= 1;
                self.state.n_bits -%= 1;
                continue :sw 1006;
            },
            1009 => {
                self.state.p_decode_pixels_slow = if (status.isSuspension()) resume_point else 0;
                self.buffers.s_decode_pixels_slow.p = p;
                self.buffers.s_decode_pixels_slow.p_max = p_max;
                self.buffers.s_decode_pixels_slow.v_tile_size_log2 = v_tile_size_log2;
                self.buffers.s_decode_pixels_slow.width_in_tiles = width_in_tiles;
                self.buffers.s_decode_pixels_slow.v_x = v_x;
                self.buffers.s_decode_pixels_slow.y = y;
                self.buffers.s_decode_pixels_slow.v_hg = v_hg;
                self.buffers.s_decode_pixels_slow.node = node;
                self.buffers.s_decode_pixels_slow.v_color = v_color;
                self.buffers.s_decode_pixels_slow.back_ref_len_n_bits = back_ref_len_n_bits;
                self.buffers.s_decode_pixels_slow.back_ref_len_minus_1 = back_ref_len_minus_1;
                self.buffers.s_decode_pixels_slow.back_ref_dist_n_bits = back_ref_dist_n_bits;
                self.buffers.s_decode_pixels_slow.back_ref_dist_premap_minus_1 = back_ref_dist_premap_minus_1;
                self.buffers.s_decode_pixels_slow.color_cache_p = color_cache_p;
                continue :sw 1001;
            },
            1010 => {
                v_color = pixel_g << 8;
                v_h = @as(u32, HUFFMAN_TABLE_BASE_OFFSETS[1]);
                continue :sw 1014;
            },
            1011 => {
                if (p > dst.len) {
                    status = error_internal_error_inconsistent_dst_buffer;
                    continue :sw 1001;
                }
                dst_pixel = subsliceI(dst, p);
                if (dst_pixel.len < 4) {
                    status = error_internal_error_inconsistent_dst_buffer;
                    continue :sw 1001;
                }
                pokeU32LE(dst_pixel.ptr, v_color);
                p +%= 4;
                v_x +%= 1;
                if (v_x == a_width) {
                    v_x = 0;
                    y +%= 1;
                }
                continue :sw 1003;
            },
            1012 => {
                if (pixel_g < 280) continue :sw 1025 else continue :sw 1027;
            },
            1013 => {
                v_color |= (@as(u32, @as(u16, @truncate(@as(u32, node) & 255)))) << 16;
                v_h = @as(u32, HUFFMAN_TABLE_BASE_OFFSETS[2]);
                continue :sw 1018;
            },
            1014 => {
                node = self.buffers.huffman_nodes[@intCast(v_hg)][@intCast(v_h)];
                if (@as(u32, node) >= 32768) {
                    continue :sw 1013;
                }
                if (self.state.n_bits < 1) continue :sw 1015 else continue :sw 1016;
            },
            1015 => {
                resume_point = 2;
                continue :sw 2;
            },
            1016 => {
                v_h = ((@as(u32, node)) & 4095) +% (self.state.bits & 1);
                self.state.bits >>= 1;
                self.state.n_bits -%= 1;
                continue :sw 1014;
            },
            1017 => {
                v_color |= @as(u32, @as(u16, @truncate(@as(u32, node) & 255)));
                v_h = @as(u32, HUFFMAN_TABLE_BASE_OFFSETS[3]);
                continue :sw 1022;
            },
            1018 => {
                node = self.buffers.huffman_nodes[@intCast(v_hg)][@intCast(v_h)];
                if (@as(u32, node) >= 32768) {
                    continue :sw 1017;
                }
                if (self.state.n_bits < 1) continue :sw 1019 else continue :sw 1020;
            },
            1019 => {
                resume_point = 3;
                continue :sw 3;
            },
            1020 => {
                v_h = ((@as(u32, node)) & 4095) +% (self.state.bits & 1);
                self.state.bits >>= 1;
                self.state.n_bits -%= 1;
                continue :sw 1018;
            },
            1021 => {
                v_color |= (@as(u32, @as(u16, @truncate(@as(u32, node) & 255)))) << 24;
                continue :sw 1011;
            },
            1022 => {
                node = self.buffers.huffman_nodes[@intCast(v_hg)][@intCast(v_h)];
                if (@as(u32, node) >= 32768) {
                    continue :sw 1021;
                }
                if (self.state.n_bits < 1) continue :sw 1023 else continue :sw 1024;
            },
            1023 => {
                resume_point = 4;
                continue :sw 4;
            },
            1024 => {
                v_h = ((@as(u32, node)) & 4095) +% (self.state.bits & 1);
                self.state.bits >>= 1;
                self.state.n_bits -%= 1;
                continue :sw 1022;
            },
            1025 => {
                if (pixel_g < 260) continue :sw 1028 else continue :sw 1030;
            },
            1027 => {
                {
                    if ((color_cache_p > p) or (p > dst.len)) {
                        status = error_internal_error_inconsistent_dst_buffer;
                        continue :sw 1001;
                    }
                    color_cache_pixels = subsliceIJ(dst, color_cache_p, p);
                    color_cache_p = p;
                    color_cache_shift = (32 -% self.state.color_cache_bits) & 31;
                    while (color_cache_pixels.len >= 4) {
                        v_color = peekU32LE(color_cache_pixels.ptr);
                        self.buffers.color_cache[@as(usize, @intCast(((v_color *% 506832829) >> @intCast(color_cache_shift)) & 2047))] = v_color;
                        color_cache_pixels = subsliceI(color_cache_pixels, 4);
                    }
                    v_color = self.buffers.color_cache[@as(usize, @intCast((pixel_g -% 280) & 2047))];
                }
                continue :sw 1011;
            },
            1028 => {
                {
                    back_ref_len_minus_1 = pixel_g -% 256;
                }
                continue :sw 1029;
            },
            1029 => {
                v_h = @as(u32, HUFFMAN_TABLE_BASE_OFFSETS[4]);
                continue :sw 1035;
            },
            1030 => {
                back_ref_len_n_bits = (pixel_g -% 258) >> 1;
                back_ref_len_minus_1 = (2 +% (pixel_g & 1)) << @intCast(back_ref_len_n_bits);
                continue :sw 1032;
            },
            1031 => {
                back_ref_len_minus_1 +%= self.state.bits & ((@as(u32, 1) << @intCast(back_ref_len_n_bits)) -% 1);
                self.state.bits >>= @intCast(back_ref_len_n_bits);
                self.state.n_bits -%= back_ref_len_n_bits;
                continue :sw 1029;
            },
            1032 => {
                if (self.state.n_bits < back_ref_len_n_bits) continue :sw 1033 else continue :sw 1031;
            },
            1033 => {
                resume_point = 5;
                continue :sw 5;
            },
            1034 => {
                back_ref_dist_sym = @as(u32, @as(u16, @truncate(@as(u32, node) & 32767)));
                if (back_ref_dist_sym < 4) continue :sw 1038 else continue :sw 1040;
            },
            1035 => {
                node = self.buffers.huffman_nodes[@intCast(v_hg)][@intCast(v_h)];
                if (@as(u32, node) >= 32768) {
                    continue :sw 1034;
                }
                if (self.state.n_bits < 1) continue :sw 1036 else continue :sw 1037;
            },
            1036 => {
                resume_point = 6;
                continue :sw 6;
            },
            1037 => {
                v_h = ((@as(u32, node)) & 4095) +% (self.state.bits & 1);
                self.state.bits >>= 1;
                self.state.n_bits -%= 1;
                continue :sw 1035;
            },
            1038 => {
                {
                    back_ref_dist_premap_minus_1 = back_ref_dist_sym;
                }
                continue :sw 1039;
            },
            1039 => {
                if (back_ref_dist_premap_minus_1 >= 120) {
                    back_ref_dist_minus_1 = back_ref_dist_premap_minus_1 -% 120;
                } else {
                    dm = @as(u32, DISTANCE_MAP[@intCast(back_ref_dist_premap_minus_1)]);
                    dy = dm >> 4;
                    dx = 7 -% (dm & 15);
                    back_ref_dist_minus_1 = (a_width *% dy) +% dx;
                }
                p_end = p +% (@as(u64, (back_ref_len_minus_1 +% 1) *% 4));
                dist4 = ((@as(u64, back_ref_dist_minus_1)) *% 4) +% 4;
                if (((p_end > p_max) or (p_end > dst.len)) or (p < dist4)) {
                    status = error_bad_back_reference;
                    continue :sw 1001;
                }
                v_q = p -% dist4;
                while ((v_q < p) and (p < p_end)) {
                    dst.ptr[@intCast(p)] = dst.ptr[@intCast(v_q)];
                    p +%= 1;
                    v_q +%= 1;
                }
                v_x +%= back_ref_len_minus_1 +% 1;
                while (v_x >= a_width) {
                    v_x -%= a_width;
                    y +%= 1;
                }
                continue :sw 1003;
            },
            1040 => {
                if (back_ref_dist_sym < 40) continue :sw 1041 else continue :sw 1039;
            },
            1041 => {
                back_ref_dist_n_bits = (back_ref_dist_sym -% 2) >> 1;
                back_ref_dist_premap_minus_1 = (2 +% (back_ref_dist_sym & 1)) << @intCast(back_ref_dist_n_bits);
                continue :sw 1044;
            },
            1043 => {
                back_ref_dist_premap_minus_1 +%= self.state.bits & ((@as(u32, 1) << @intCast(back_ref_dist_n_bits)) -% 1);
                self.state.bits >>= @intCast(back_ref_dist_n_bits);
                self.state.n_bits -%= back_ref_dist_n_bits;
                continue :sw 1039;
            },
            1044 => {
                if (self.state.n_bits < back_ref_dist_n_bits) continue :sw 1045 else continue :sw 1043;
            },
            1045 => {
                resume_point = 7;
                continue :sw 7;
            },
            1046 => {
                self.state.p_decode_pixels_slow = 0;
                continue :sw 1001;
            },
            else => unreachable,
        }
    }

    fn applyTransformPredictor(self: *Decoder, arg_pix: []u8, a_width: u32, tile_data: []const u8) void {
        var pix: []u8 = arg_pix;
        var w4: u64 = 0;
        var prev_row: []u8 = &.{};
        var curr_row: []u8 = &.{};
        var v_tile_size_log2: u32 = 0;
        var tiles_per_row: u32 = 0;
        var mask: u32 = 0;
        var y: u32 = 0;
        var v_x: u32 = 0;
        var v_t: u64 = 0;
        var v_tile_data: []const u8 = &.{};
        var v_mode: u8 = 0;
        var l0: u32 = 0;
        var l1: u32 = 0;
        var l2: u32 = 0;
        var l3: u32 = 0;
        var c0: u32 = 0;
        var c1: u32 = 0;
        var c2: u32 = 0;
        var c3: u32 = 0;
        var t0: u32 = 0;
        var t1: u32 = 0;
        var t2: u32 = 0;
        var t3: u32 = 0;
        var sum_l: u32 = 0;
        var sum_t: u32 = 0;
        if ((a_width <= 0) or (self.state.height <= 0)) {
            return;
        }
        w4 = @as(u64, a_width *% 4);
        curr_row = &.{};
        if (w4 <= pix.len) {
            curr_row = subsliceJ(pix, w4);
        }
        if (curr_row.len >= 4) {
            curr_row.ptr[3] +%= 255;
        }
        while (curr_row.len >= 8) {
            curr_row.ptr[4] +%= curr_row.ptr[0];
            curr_row.ptr[5] +%= curr_row.ptr[1];
            curr_row.ptr[6] +%= curr_row.ptr[2];
            curr_row.ptr[7] +%= curr_row.ptr[3];
            curr_row = subsliceI(curr_row, 4);
        }
        v_tile_size_log2 = @as(u32, self.state.transform_tile_size_log2[0]);
        tiles_per_row = (a_width +% ((@as(u32, 1) << @intCast(v_tile_size_log2)) -% 1)) >> @intCast(v_tile_size_log2);
        mask = (@as(u32, 1) << @intCast(v_tile_size_log2)) -% 1;
        y = 1;
        while (y < self.state.height) {
            v_t = @as(u64, (4 *% (y >> @intCast(v_tile_size_log2))) *% tiles_per_row);
            v_tile_data = &.{};
            if (v_t <= tile_data.len) {
                v_tile_data = subsliceI(tile_data, v_t);
                if (v_tile_data.len >= 4) {
                    v_mode = @as(u8, @truncate(@as(u32, v_tile_data.ptr[1]) & 15));
                    v_tile_data = subsliceI(v_tile_data, 4);
                }
            }
            if (w4 <= pix.len) {
                prev_row = pix;
                pix = subsliceI(pix, w4);
                curr_row = pix;
            }
            if ((prev_row.len >= 4) and (curr_row.len >= 4)) {
                curr_row.ptr[0] +%= prev_row.ptr[0];
                curr_row.ptr[1] +%= prev_row.ptr[1];
                curr_row.ptr[2] +%= prev_row.ptr[2];
                curr_row.ptr[3] +%= prev_row.ptr[3];
            }
            v_x = 1;
            while (v_x < a_width) {
                if (((v_x & mask) == 0) and (v_tile_data.len >= 4)) {
                    v_mode = @as(u8, @truncate(@as(u32, v_tile_data.ptr[1]) & 15));
                    v_tile_data = subsliceI(v_tile_data, 4);
                }
                if ((prev_row.len < 12) or (curr_row.len < 8)) {
                    break;
                }
                if (@as(u32, v_mode) == 0) {
                    curr_row.ptr[7] +%= 255;
                } else if (@as(u32, v_mode) == 1) {
                    curr_row.ptr[4] +%= curr_row.ptr[0];
                    curr_row.ptr[5] +%= curr_row.ptr[1];
                    curr_row.ptr[6] +%= curr_row.ptr[2];
                    curr_row.ptr[7] +%= curr_row.ptr[3];
                } else if (@as(u32, v_mode) == 2) {
                    curr_row.ptr[4] +%= prev_row.ptr[4];
                    curr_row.ptr[5] +%= prev_row.ptr[5];
                    curr_row.ptr[6] +%= prev_row.ptr[6];
                    curr_row.ptr[7] +%= prev_row.ptr[7];
                } else if (@as(u32, v_mode) == 3) {
                    curr_row.ptr[4] +%= prev_row.ptr[8];
                    curr_row.ptr[5] +%= prev_row.ptr[9];
                    curr_row.ptr[6] +%= prev_row.ptr[10];
                    curr_row.ptr[7] +%= prev_row.ptr[11];
                } else if (@as(u32, v_mode) == 4) {
                    curr_row.ptr[4] +%= prev_row.ptr[0];
                    curr_row.ptr[5] +%= prev_row.ptr[1];
                    curr_row.ptr[6] +%= prev_row.ptr[2];
                    curr_row.ptr[7] +%= prev_row.ptr[3];
                } else if (@as(u32, v_mode) == 5) {
                    l0 = ((@as(u32, curr_row.ptr[0])) +% (@as(u32, prev_row.ptr[8]))) / 2;
                    l1 = ((@as(u32, curr_row.ptr[1])) +% (@as(u32, prev_row.ptr[9]))) / 2;
                    l2 = ((@as(u32, curr_row.ptr[2])) +% (@as(u32, prev_row.ptr[10]))) / 2;
                    l3 = ((@as(u32, curr_row.ptr[3])) +% (@as(u32, prev_row.ptr[11]))) / 2;
                    curr_row.ptr[4] +%= @as(u8, @truncate((l0 +% (@as(u32, prev_row.ptr[4]))) / 2));
                    curr_row.ptr[5] +%= @as(u8, @truncate((l1 +% (@as(u32, prev_row.ptr[5]))) / 2));
                    curr_row.ptr[6] +%= @as(u8, @truncate((l2 +% (@as(u32, prev_row.ptr[6]))) / 2));
                    curr_row.ptr[7] +%= @as(u8, @truncate((l3 +% (@as(u32, prev_row.ptr[7]))) / 2));
                } else if (@as(u32, v_mode) == 6) {
                    curr_row.ptr[4] +%= @as(u8, @truncate(((@as(u32, curr_row.ptr[0])) +% (@as(u32, prev_row.ptr[0]))) / 2));
                    curr_row.ptr[5] +%= @as(u8, @truncate(((@as(u32, curr_row.ptr[1])) +% (@as(u32, prev_row.ptr[1]))) / 2));
                    curr_row.ptr[6] +%= @as(u8, @truncate(((@as(u32, curr_row.ptr[2])) +% (@as(u32, prev_row.ptr[2]))) / 2));
                    curr_row.ptr[7] +%= @as(u8, @truncate(((@as(u32, curr_row.ptr[3])) +% (@as(u32, prev_row.ptr[3]))) / 2));
                } else if (@as(u32, v_mode) == 7) {
                    curr_row.ptr[4] +%= @as(u8, @truncate(((@as(u32, curr_row.ptr[0])) +% (@as(u32, prev_row.ptr[4]))) / 2));
                    curr_row.ptr[5] +%= @as(u8, @truncate(((@as(u32, curr_row.ptr[1])) +% (@as(u32, prev_row.ptr[5]))) / 2));
                    curr_row.ptr[6] +%= @as(u8, @truncate(((@as(u32, curr_row.ptr[2])) +% (@as(u32, prev_row.ptr[6]))) / 2));
                    curr_row.ptr[7] +%= @as(u8, @truncate(((@as(u32, curr_row.ptr[3])) +% (@as(u32, prev_row.ptr[7]))) / 2));
                } else if (@as(u32, v_mode) == 8) {
                    curr_row.ptr[4] +%= @as(u8, @truncate(((@as(u32, prev_row.ptr[0])) +% (@as(u32, prev_row.ptr[4]))) / 2));
                    curr_row.ptr[5] +%= @as(u8, @truncate(((@as(u32, prev_row.ptr[1])) +% (@as(u32, prev_row.ptr[5]))) / 2));
                    curr_row.ptr[6] +%= @as(u8, @truncate(((@as(u32, prev_row.ptr[2])) +% (@as(u32, prev_row.ptr[6]))) / 2));
                    curr_row.ptr[7] +%= @as(u8, @truncate(((@as(u32, prev_row.ptr[3])) +% (@as(u32, prev_row.ptr[7]))) / 2));
                } else if (@as(u32, v_mode) == 9) {
                    curr_row.ptr[4] +%= @as(u8, @truncate(((@as(u32, prev_row.ptr[4])) +% (@as(u32, prev_row.ptr[8]))) / 2));
                    curr_row.ptr[5] +%= @as(u8, @truncate(((@as(u32, prev_row.ptr[5])) +% (@as(u32, prev_row.ptr[9]))) / 2));
                    curr_row.ptr[6] +%= @as(u8, @truncate(((@as(u32, prev_row.ptr[6])) +% (@as(u32, prev_row.ptr[10]))) / 2));
                    curr_row.ptr[7] +%= @as(u8, @truncate(((@as(u32, prev_row.ptr[7])) +% (@as(u32, prev_row.ptr[11]))) / 2));
                } else if (@as(u32, v_mode) == 10) {
                    l0 = ((@as(u32, curr_row.ptr[0])) +% (@as(u32, prev_row.ptr[0]))) / 2;
                    l1 = ((@as(u32, curr_row.ptr[1])) +% (@as(u32, prev_row.ptr[1]))) / 2;
                    l2 = ((@as(u32, curr_row.ptr[2])) +% (@as(u32, prev_row.ptr[2]))) / 2;
                    l3 = ((@as(u32, curr_row.ptr[3])) +% (@as(u32, prev_row.ptr[3]))) / 2;
                    t0 = ((@as(u32, prev_row.ptr[4])) +% (@as(u32, prev_row.ptr[8]))) / 2;
                    t1 = ((@as(u32, prev_row.ptr[5])) +% (@as(u32, prev_row.ptr[9]))) / 2;
                    t2 = ((@as(u32, prev_row.ptr[6])) +% (@as(u32, prev_row.ptr[10]))) / 2;
                    t3 = ((@as(u32, prev_row.ptr[7])) +% (@as(u32, prev_row.ptr[11]))) / 2;
                    curr_row.ptr[4] +%= @as(u8, @truncate((l0 +% t0) / 2));
                    curr_row.ptr[5] +%= @as(u8, @truncate((l1 +% t1) / 2));
                    curr_row.ptr[6] +%= @as(u8, @truncate((l2 +% t2) / 2));
                    curr_row.ptr[7] +%= @as(u8, @truncate((l3 +% t3) / 2));
                } else if (@as(u32, v_mode) == 11) {
                    l0 = @as(u32, curr_row.ptr[0]);
                    l1 = @as(u32, curr_row.ptr[1]);
                    l2 = @as(u32, curr_row.ptr[2]);
                    l3 = @as(u32, curr_row.ptr[3]);
                    c0 = @as(u32, prev_row.ptr[0]);
                    c1 = @as(u32, prev_row.ptr[1]);
                    c2 = @as(u32, prev_row.ptr[2]);
                    c3 = @as(u32, prev_row.ptr[3]);
                    t0 = @as(u32, prev_row.ptr[4]);
                    t1 = @as(u32, prev_row.ptr[5]);
                    t2 = @as(u32, prev_row.ptr[6]);
                    t3 = @as(u32, prev_row.ptr[7]);
                    sum_l = ((self.absoluteDifference(c0, t0) +% self.absoluteDifference(c1, t1)) +% self.absoluteDifference(c2, t2)) +% self.absoluteDifference(c3, t3);
                    sum_t = ((self.absoluteDifference(c0, l0) +% self.absoluteDifference(c1, l1)) +% self.absoluteDifference(c2, l2)) +% self.absoluteDifference(c3, l3);
                    if (sum_l < sum_t) {
                        curr_row.ptr[4] +%= @as(u8, @truncate(l0));
                        curr_row.ptr[5] +%= @as(u8, @truncate(l1));
                        curr_row.ptr[6] +%= @as(u8, @truncate(l2));
                        curr_row.ptr[7] +%= @as(u8, @truncate(l3));
                    } else {
                        curr_row.ptr[4] +%= @as(u8, @truncate(t0));
                        curr_row.ptr[5] +%= @as(u8, @truncate(t1));
                        curr_row.ptr[6] +%= @as(u8, @truncate(t2));
                        curr_row.ptr[7] +%= @as(u8, @truncate(t3));
                    }
                } else if (@as(u32, v_mode) == 12) {
                    curr_row.ptr[4] +%= self.mode12(curr_row.ptr[0], prev_row.ptr[4], prev_row.ptr[0]);
                    curr_row.ptr[5] +%= self.mode12(curr_row.ptr[1], prev_row.ptr[5], prev_row.ptr[1]);
                    curr_row.ptr[6] +%= self.mode12(curr_row.ptr[2], prev_row.ptr[6], prev_row.ptr[2]);
                    curr_row.ptr[7] +%= self.mode12(curr_row.ptr[3], prev_row.ptr[7], prev_row.ptr[3]);
                } else if (@as(u32, v_mode) == 13) {
                    curr_row.ptr[4] +%= self.mode13(curr_row.ptr[0], prev_row.ptr[4], prev_row.ptr[0]);
                    curr_row.ptr[5] +%= self.mode13(curr_row.ptr[1], prev_row.ptr[5], prev_row.ptr[1]);
                    curr_row.ptr[6] +%= self.mode13(curr_row.ptr[2], prev_row.ptr[6], prev_row.ptr[2]);
                    curr_row.ptr[7] +%= self.mode13(curr_row.ptr[3], prev_row.ptr[7], prev_row.ptr[3]);
                }
                curr_row = subsliceI(curr_row, 4);
                prev_row = subsliceI(prev_row, 4);
                v_x +%= 1;
            }
            y +%= 1;
        }
        return;
    }

    fn absoluteDifference(self: *const Decoder, a: u32, b: u32) u32 {
        _ = self;
        if (a < b) {
            return b -% a;
        }
        return a -% b;
    }

    fn mode12(self: *const Decoder, l: u8, t: u8, tl: u8) u8 {
        _ = self;
        var v: u32 = 0;
        v = ((@as(u32, l)) +% (@as(u32, t))) -% (@as(u32, tl));
        if (v < 256) {
            return @as(u8, @truncate(v));
        } else if (v < 512) {
            return 255;
        }
        return 0;
    }

    fn mode13(self: *const Decoder, l: u8, t: u8, tl: u8) u8 {
        _ = self;
        var v_x: u32 = 0;
        var y: u32 = 0;
        var z: u32 = 0;
        var v: u32 = 0;
        v_x = ((@as(u32, l)) +% (@as(u32, t))) / 2;
        y = @as(u32, tl);
        z = v_x -% y;
        v = v_x +% (@as(u32, @bitCast((@as(i32, @bitCast(z +% (z >> 31)))) >> 1)));
        if (v < 256) {
            return @as(u8, @truncate(v));
        } else if (v < 512) {
            return 255;
        }
        return 0;
    }

    fn applyTransformCrossColor(self: *Decoder, arg_pix: []u8, a_width: u32, tile_data: []const u8) void {
        var pix: []u8 = arg_pix;
        var v_tile_size_log2: u32 = 0;
        var tiles_per_row: u32 = 0;
        var mask: u32 = 0;
        var y: u32 = 0;
        var v_x: u32 = 0;
        var v_t: u64 = 0;
        var v_tile_data: []const u8 = &.{};
        var g2r: u32 = 0;
        var g2b: u32 = 0;
        var r2b: u32 = 0;
        var v_b: u8 = 0;
        var v_g: u8 = 0;
        var v_r: u8 = 0;
        v_tile_size_log2 = @as(u32, self.state.transform_tile_size_log2[1]);
        tiles_per_row = (a_width +% ((@as(u32, 1) << @intCast(v_tile_size_log2)) -% 1)) >> @intCast(v_tile_size_log2);
        mask = (@as(u32, 1) << @intCast(v_tile_size_log2)) -% 1;
        y = 0;
        while (y < self.state.height) {
            v_t = @as(u64, (4 *% (y >> @intCast(v_tile_size_log2))) *% tiles_per_row);
            v_tile_data = &.{};
            if (v_t <= tile_data.len) {
                v_tile_data = subsliceI(tile_data, v_t);
            }
            v_x = 0;
            while (v_x < a_width) {
                if (((v_x & mask) == 0) and (v_tile_data.len >= 4)) {
                    g2r = @as(u32, @bitCast(@as(i32, @as(i8, @bitCast(v_tile_data.ptr[0])))));
                    g2b = @as(u32, @bitCast(@as(i32, @as(i8, @bitCast(v_tile_data.ptr[1])))));
                    r2b = @as(u32, @bitCast(@as(i32, @as(i8, @bitCast(v_tile_data.ptr[2])))));
                    v_tile_data = subsliceI(v_tile_data, 4);
                }
                if (pix.len >= 4) {
                    v_b = pix.ptr[0];
                    v_g = pix.ptr[1];
                    v_r = pix.ptr[2];
                    v_r +%= @as(u8, @truncate(((@as(u32, @bitCast(@as(i32, @as(i8, @bitCast(v_g)))))) *% g2r) >> 5));
                    v_b +%= @as(u8, @truncate(((@as(u32, @bitCast(@as(i32, @as(i8, @bitCast(v_g)))))) *% g2b) >> 5));
                    v_b +%= @as(u8, @truncate(((@as(u32, @bitCast(@as(i32, @as(i8, @bitCast(v_r)))))) *% r2b) >> 5));
                    pix.ptr[0] = v_b;
                    pix.ptr[2] = v_r;
                    pix = subsliceI(pix, 4);
                }
                v_x +%= 1;
            }
            y +%= 1;
        }
        return;
    }

    fn applyTransformSubtractGreen(self: *Decoder, pix: []u8) void {
        _ = self;
        var p: []u8 = &.{};
        var v_g: u8 = 0;
        {
            const i_slice_p: []u8 = pix;
            p.ptr = i_slice_p.ptr;
            p.len = 4;
            const i_end0_p: [*]const u8 = p.ptr + (((i_slice_p.len -% byteDistance(p.ptr, i_slice_p.ptr)) / 4) *% 4);
            while (@intFromPtr(p.ptr) < @intFromPtr(i_end0_p)) {
                v_g = p.ptr[1];
                p.ptr[0] +%= v_g;
                p.ptr[2] +%= v_g;
                p.ptr += 4;
            }
            p.len = 0;
        }
        return;
    }

    fn applyTransformColorIndexing(self: *Decoder, pix: []u8, a_width: u32) void {
        var v_tile_size_log2: u32 = 0;
        var bits_per_pixel: u32 = 0;
        var x_mask: u32 = 0;
        var s_mask: u32 = 0;
        var src_index: u64 = 0;
        var y: u32 = 0;
        var di: u64 = 0;
        var dj: u64 = 0;
        var v_dst: []u8 = &.{};
        var v_x: u32 = 0;
        var v_s: u32 = 0;
        var p: u32 = 0;
        var p0: u8 = 0;
        var p1: u8 = 0;
        var p2: u8 = 0;
        var p3: u8 = 0;
        v_tile_size_log2 = @as(u32, self.state.transform_tile_size_log2[3]);
        if (v_tile_size_log2 == 0) {
            {
                const i_slice_dst: []u8 = pix;
                v_dst.ptr = i_slice_dst.ptr;
                v_dst.len = 4;
                const i_end0_dst: [*]const u8 = v_dst.ptr + (((i_slice_dst.len -% byteDistance(v_dst.ptr, i_slice_dst.ptr)) / 4) *% 4);
                while (@intFromPtr(v_dst.ptr) < @intFromPtr(i_end0_dst)) {
                    p = (@as(u32, v_dst.ptr[1])) *% 4;
                    p0 = self.buffers.palette[@intCast(p)];
                    p1 = self.buffers.palette[@as(usize, @intCast(p +% 1))];
                    p2 = self.buffers.palette[@as(usize, @intCast(p +% 2))];
                    p3 = self.buffers.palette[@as(usize, @intCast(p +% 3))];
                    v_dst.ptr[0] = p0;
                    v_dst.ptr[1] = p1;
                    v_dst.ptr[2] = p2;
                    v_dst.ptr[3] = p3;
                    v_dst.ptr += 4;
                }
                v_dst.len = 0;
            }
            return;
        }
        bits_per_pixel = @as(u32, 8) >> @intCast(v_tile_size_log2);
        x_mask = (@as(u32, 1) << @intCast(v_tile_size_log2)) -% 1;
        s_mask = (@as(u32, 1) << @intCast(bits_per_pixel)) -% 1;
        src_index = @as(u64, self.state.workbuf_offset_for_color_indexing +% 1);
        y = 0;
        while (y < self.state.height) {
            di = @as(u64, (4 *% y) *% a_width);
            dj = @as(u64, (4 *% (y +% 1)) *% a_width);
            if ((di > dj) or (dj > pix.len)) {
                break;
            }
            v_dst = subsliceIJ(pix, di, dj);
            v_x = 0;
            while (v_dst.len >= 4) {
                if (((v_x & x_mask) == 0) and (src_index < pix.len)) {
                    v_s = @as(u32, pix.ptr[@intCast(src_index)]);
                    src_index +%= 4;
                }
                p = (v_s & s_mask) *% 4;
                v_s >>= @intCast(bits_per_pixel);
                p0 = self.buffers.palette[@intCast(p)];
                p1 = self.buffers.palette[@as(usize, @intCast(p +% 1))];
                p2 = self.buffers.palette[@as(usize, @intCast(p +% 2))];
                p3 = self.buffers.palette[@as(usize, @intCast(p +% 3))];
                v_dst.ptr[0] = p0;
                v_dst.ptr[1] = p1;
                v_dst.ptr[2] = p2;
                v_dst.ptr[3] = p3;
                v_dst = subsliceI(v_dst, 4);
                v_x +%= 1;
            }
            y +%= 1;
        }
        return;
    }

    fn doDecodeFrameVp8l(self: *Decoder, dst: ?*PixelBuffer, src: *IoBuffer, blend: PixelBlend, workbuf: []u8, opts: ?*const DecodeFrameOptions) Status {
        _ = opts;
        var t_0: u8 = 0;
        var t_1: Status = .{};
        var status: Status = Status.ok;
        var c8: u8 = 0;
        var has_more: u32 = 0;
        var v_width: u32 = 0;
        var v_dst: []u8 = &.{};
        var v_tile_data: []u8 = &.{};
        var v_status: Status = Status.ok;
        var v_pix: []u8 = &.{};
        var v_which: u32 = 0;
        var transform_type: u32 = 0;
        var ti: u64 = 0;
        var tj: u64 = 0;
        var src_ptr: [*]const u8 = emptyConstPtr(u8);
        var src_base: [*]const u8 = emptyConstPtr(u8);
        var src_start: [*]const u8 = emptyConstPtr(u8);
        var src_end: [*]const u8 = emptyConstPtr(u8);
        src_base = src.data.ptr;
        src_start = src_base + src.meta.ri;
        src_ptr = src_start;
        src_end = src_base + src.meta.wi;
        var resume_point: u32 = self.state.p_do_decode_frame_vp8l;
        if (resume_point != 0) {
            v_width = self.buffers.s_do_decode_frame_vp8l.v_width;
        }
        sw: switch (resume_point) {
            0 => {
                self.state.seen_transform[0] = false;
                self.state.seen_transform[1] = false;
                self.state.seen_transform[2] = false;
                self.state.seen_transform[3] = false;
                self.state.n_transforms = 0;
                continue :sw 1002;
            },
            1 => {
                if (src_ptr == src_end) {
                    status = Status.suspension_short_read;
                    continue :sw 1005;
                }
                t_0 = src_ptr[0];
                src_ptr += 1;
                c8 = t_0;
                self.state.bits = @as(u32, c8);
                self.state.n_bits = 8;
                continue :sw 1004;
            },
            2 => {
                status = self.decodeTransform(src, workbuf);
                src_ptr = src.data.ptr + src.meta.ri;
                if (!status.isOk()) {
                    continue :sw 1005;
                }
                continue :sw 1002;
            },
            3 => {
                status = self.decodeColorCacheParameters(src);
                src_ptr = src.data.ptr + src.meta.ri;
                if (!status.isOk()) {
                    continue :sw 1005;
                }
                self.state.overall_color_cache_bits = self.state.color_cache_bits;
                src.meta.ri = byteDistance(src_ptr, src.data.ptr);
                resume_point = 4;
                continue :sw 4;
            },
            4 => {
                status = self.decodeHgTable(src, v_width, workbuf);
                src_ptr = src.data.ptr + src.meta.ri;
                if (!status.isOk()) {
                    continue :sw 1005;
                }
                self.state.color_cache_bits = self.state.overall_color_cache_bits;
                src.meta.ri = byteDistance(src_ptr, src.data.ptr);
                resume_point = 5;
                continue :sw 5;
            },
            5 => {
                status = self.decodeHuffmanGroups(src, self.state.overall_n_huffman_groups);
                src_ptr = src.data.ptr + src.meta.ri;
                if (!status.isOk()) {
                    continue :sw 1005;
                }
                continue :sw 1007;
            },
            6 => continue :sw 1007,
            1001 => {
                v_width = self.state.width;
                if (self.state.seen_transform[3]) {
                    v_width = self.state.color_indexing_width;
                }
                src.meta.ri = byteDistance(src_ptr, src.data.ptr);
                resume_point = 3;
                continue :sw 3;
            },
            1002 => {
                if (self.state.n_bits < 1) continue :sw 1003 else continue :sw 1004;
            },
            1003 => {
                resume_point = 1;
                continue :sw 1;
            },
            1004 => {
                has_more = self.state.bits & 1;
                self.state.bits >>= 1;
                self.state.n_bits -%= 1;
                if (has_more == 0) {
                    continue :sw 1001;
                }
                src.meta.ri = byteDistance(src_ptr, src.data.ptr);
                resume_point = 2;
                continue :sw 2;
            },
            1005 => {
                self.state.p_do_decode_frame_vp8l = if (status.isSuspension()) resume_point else 0;
                self.buffers.s_do_decode_frame_vp8l.v_width = v_width;
                continue :sw 1008;
            },
            1006 => {
                if ((@as(u64, self.state.workbuf_offset_for_transform[0])) > workbuf.len) {
                    status = Status.error_bad_workbuf_length;
                    continue :sw 1008;
                }
                v_pix = subsliceJ(workbuf, @as(u64, self.state.workbuf_offset_for_transform[0]));
                v_width = self.state.width;
                if (self.state.seen_transform[3] and ((@as(u64, self.state.workbuf_offset_for_color_indexing)) <= v_pix.len)) {
                    v_pix = subsliceI(v_pix, @as(u64, self.state.workbuf_offset_for_color_indexing));
                    v_width = self.state.color_indexing_width;
                }
                v_which = self.state.n_transforms;
                while (v_which > 0) {
                    v_which -%= 1;
                    transform_type = @as(u32, self.state.transform_type[@intCast(v_which)]);
                    v_tile_data = &.{};
                    if (transform_type < 2) {
                        ti = @as(u64, self.state.workbuf_offset_for_transform[@as(usize, @intCast(transform_type +% 1))]);
                        tj = @as(u64, self.state.workbuf_offset_for_transform[@as(usize, @intCast(transform_type +% 2))]);
                        if ((ti <= tj) and (tj <= workbuf.len)) {
                            v_tile_data = subsliceIJ(workbuf, ti, tj);
                        }
                    }
                    if (transform_type == 0) {
                        self.applyTransformPredictor(v_pix, v_width, v_tile_data);
                    } else if (transform_type == 1) {
                        self.applyTransformCrossColor(v_pix, v_width, v_tile_data);
                    } else if (transform_type == 2) {
                        self.applyTransformSubtractGreen(v_pix);
                    } else if ((@as(u64, self.state.workbuf_offset_for_transform[0])) <= workbuf.len) {
                        v_pix = subsliceJ(workbuf, @as(u64, self.state.workbuf_offset_for_transform[0]));
                        v_width = self.state.width;
                        self.applyTransformColorIndexing(v_pix, v_width);
                    }
                }
                v_status = self.swizzle(dst, v_pix, blend);
                if (!v_status.isOk()) {
                    status = v_status;
                    if (status.isError()) {
                        continue :sw 1008;
                    } else if (status.isSuspension()) {
                        status = Status.error_cannot_return_a_suspension;
                        continue :sw 1008;
                    }
                    continue :sw 1009;
                }
                self.state.call_sequence = 96;
                continue :sw 1009;
            },
            1007 => {
                if ((((@as(u64, self.state.workbuf_offset_for_color_indexing)) > (@as(u64, self.state.workbuf_offset_for_transform[0]))) or ((@as(u64, self.state.workbuf_offset_for_transform[0])) > (@as(u64, self.state.workbuf_offset_for_transform[1])))) or ((@as(u64, self.state.workbuf_offset_for_transform[1])) > workbuf.len)) {
                    status = Status.error_bad_workbuf_length;
                    continue :sw 1008;
                }
                v_dst = subsliceIJ(workbuf, @as(u64, self.state.workbuf_offset_for_color_indexing), @as(u64, self.state.workbuf_offset_for_transform[0]));
                v_tile_data = subsliceIJ(workbuf, @as(u64, self.state.workbuf_offset_for_transform[0]), @as(u64, self.state.workbuf_offset_for_transform[1]));
                {
                    src.meta.ri = byteDistance(src_ptr, src.data.ptr);
                    t_1 = self.decodePixels(v_dst, src, v_width, self.state.height, v_tile_data, self.state.overall_tile_size_log2);
                    v_status = t_1;
                    src_ptr = src.data.ptr + src.meta.ri;
                }
                if (v_status.isOk()) {
                    continue :sw 1006;
                }
                status = v_status;
                if (status.isOk()) {
                    continue :sw 1009;
                } else if (!status.isSuspension()) {
                    continue :sw 1008;
                }
                resume_point = 6;
                continue :sw 1005;
            },
            1008 => {
                src.meta.ri = byteDistance(src_ptr, src.data.ptr);
                return status;
            },
            1009 => {
                self.state.p_do_decode_frame_vp8l = 0;
                continue :sw 1008;
            },
            else => unreachable,
        }
    }

    fn decodeTransform(self: *Decoder, src: *IoBuffer, workbuf: []u8) Status {
        var t_0: u8 = 0;
        var t_1: u8 = 0;
        var t_2: Status = .{};
        var t_3: u8 = 0;
        var status: Status = Status.ok;
        var v_status: Status = Status.ok;
        var c8: u8 = 0;
        var transform_type: u32 = 0;
        var v_tile_size_log2: u32 = 0;
        var v_width: u32 = 0;
        var p: []u8 = &.{};
        var src_ptr: [*]const u8 = emptyConstPtr(u8);
        var src_base: [*]const u8 = emptyConstPtr(u8);
        var src_start: [*]const u8 = emptyConstPtr(u8);
        var src_end: [*]const u8 = emptyConstPtr(u8);
        src_base = src.data.ptr;
        src_start = src_base + src.meta.ri;
        src_ptr = src_start;
        src_end = src_base + src.meta.wi;
        var resume_point: u32 = self.state.p_decode_transform;
        if (resume_point != 0) {
            transform_type = self.buffers.s_decode_transform.transform_type;
            v_tile_size_log2 = self.buffers.s_decode_transform.v_tile_size_log2;
        }
        sw: switch (resume_point) {
            0 => {
                if (self.state.n_bits < 2) continue :sw 1001 else continue :sw 1002;
            },
            1 => {
                if (src_ptr == src_end) {
                    status = Status.suspension_short_read;
                    continue :sw 1003;
                }
                t_0 = src_ptr[0];
                src_ptr += 1;
                c8 = t_0;
                if (self.state.n_bits >= 2) {
                    status = error_internal_error_inconsistent_n_bits;
                    continue :sw 1004;
                }
                self.state.bits |= (@as(u32, c8)) << @intCast(self.state.n_bits);
                self.state.n_bits +%= 8;
                continue :sw 1002;
            },
            2 => {
                if (src_ptr == src_end) {
                    status = Status.suspension_short_read;
                    continue :sw 1003;
                }
                t_1 = src_ptr[0];
                src_ptr += 1;
                c8 = t_1;
                if (self.state.n_bits >= 3) {
                    status = error_internal_error_inconsistent_n_bits;
                    continue :sw 1004;
                }
                self.state.bits |= (@as(u32, c8)) << @intCast(self.state.n_bits);
                self.state.n_bits +%= 8;
                continue :sw 1009;
            },
            3 => {
                status = self.decodeColorCacheParameters(src);
                src_ptr = src.data.ptr + src.meta.ri;
                if (!status.isOk()) {
                    continue :sw 1003;
                }
                src.meta.ri = byteDistance(src_ptr, src.data.ptr);
                resume_point = 4;
                continue :sw 4;
            },
            4 => {
                status = self.decodeHuffmanGroups(src, 1);
                src_ptr = src.data.ptr + src.meta.ri;
                if (!status.isOk()) {
                    continue :sw 1003;
                }
                continue :sw 1011;
            },
            5 => continue :sw 1011,
            6 => {
                if (src_ptr == src_end) {
                    status = Status.suspension_short_read;
                    continue :sw 1003;
                }
                t_3 = src_ptr[0];
                src_ptr += 1;
                c8 = t_3;
                if (self.state.n_bits >= 8) {
                    status = error_internal_error_inconsistent_n_bits;
                    continue :sw 1004;
                }
                self.state.bits |= (@as(u32, c8)) << @intCast(self.state.n_bits);
                self.state.n_bits +%= 8;
                continue :sw 1017;
            },
            7 => {
                status = self.decodeColorCacheParameters(src);
                src_ptr = src.data.ptr + src.meta.ri;
                if (!status.isOk()) {
                    continue :sw 1003;
                }
                src.meta.ri = byteDistance(src_ptr, src.data.ptr);
                resume_point = 8;
                continue :sw 8;
            },
            8 => {
                status = self.decodeHuffmanGroups(src, 1);
                src_ptr = src.data.ptr + src.meta.ri;
                if (!status.isOk()) {
                    continue :sw 1003;
                }
                src.meta.ri = byteDistance(src_ptr, src.data.ptr);
                resume_point = 9;
                continue :sw 9;
            },
            9 => {
                status = self.decodePixels(self.buffers.palette[0..@as(usize, @intCast(4 *% self.state.color_indexing_palette_size))], src, self.state.color_indexing_palette_size, 1, &.{}, 0);
                src_ptr = src.data.ptr + src.meta.ri;
                if (!status.isOk()) {
                    continue :sw 1003;
                }
                bulkMemset(self.buffers.palette[@as(usize, @intCast(4 *% self.state.color_indexing_palette_size))..].ptr, @as(usize, @intCast(1024 -% (4 *% self.state.color_indexing_palette_size))), 0);
                p = self.buffers.palette[0..@as(usize, @intCast(4 *% self.state.color_indexing_palette_size))];
                while (p.len >= 8) {
                    p.ptr[4] +%= p.ptr[0];
                    p.ptr[5] +%= p.ptr[1];
                    p.ptr[6] +%= p.ptr[2];
                    p.ptr[7] +%= p.ptr[3];
                    p = subsliceI(p, 4);
                }
                continue :sw 1012;
            },
            1001 => {
                resume_point = 1;
                continue :sw 1;
            },
            1002 => {
                transform_type = self.state.bits & 3;
                self.state.bits >>= 2;
                self.state.n_bits -%= 2;
                if (self.state.seen_transform[@intCast(transform_type)] or (self.state.n_transforms >= 4)) {
                    status = error_bad_transform;
                    continue :sw 1004;
                }
                self.state.seen_transform[@intCast(transform_type)] = true;
                self.state.transform_type[@intCast(self.state.n_transforms)] = @as(u8, @truncate(transform_type));
                self.state.n_transforms +%= 1;
                if (transform_type < 2) continue :sw 1005 else continue :sw 1007;
            },
            1003 => {
                self.state.p_decode_transform = if (status.isSuspension()) resume_point else 0;
                self.buffers.s_decode_transform.transform_type = transform_type;
                self.buffers.s_decode_transform.v_tile_size_log2 = v_tile_size_log2;
                continue :sw 1004;
            },
            1004 => {
                src.meta.ri = byteDistance(src_ptr, src.data.ptr);
                return status;
            },
            1005 => {
                if (self.state.n_bits < 3) continue :sw 1008 else continue :sw 1009;
            },
            1007 => {
                if (transform_type == 2) continue :sw 1012 else continue :sw 1015;
            },
            1008 => {
                resume_point = 2;
                continue :sw 2;
            },
            1009 => {
                v_tile_size_log2 = (self.state.bits & 7) +% 2;
                self.state.transform_tile_size_log2[@intCast(transform_type)] = @as(u8, @truncate(v_tile_size_log2));
                self.state.bits >>= 3;
                self.state.n_bits -%= 3;
                src.meta.ri = byteDistance(src_ptr, src.data.ptr);
                resume_point = 3;
                continue :sw 3;
            },
            1011 => {
                v_width = self.state.width;
                if (self.state.seen_transform[3]) {
                    v_width = self.state.color_indexing_width;
                }
                if (((@as(u64, self.state.workbuf_offset_for_transform[@as(usize, @intCast(transform_type +% 1))])) > (@as(u64, self.state.workbuf_offset_for_transform[@as(usize, @intCast(transform_type +% 2))]))) or ((@as(u64, self.state.workbuf_offset_for_transform[@as(usize, @intCast(transform_type +% 2))])) > workbuf.len)) {
                    status = Status.error_bad_workbuf_length;
                    continue :sw 1004;
                }
                {
                    src.meta.ri = byteDistance(src_ptr, src.data.ptr);
                    t_2 = self.decodePixels(subsliceIJ(workbuf, @as(u64, self.state.workbuf_offset_for_transform[@as(usize, @intCast(transform_type +% 1))]), @as(u64, self.state.workbuf_offset_for_transform[@as(usize, @intCast(transform_type +% 2))])), src, (v_width +% ((@as(u32, 1) << @intCast(v_tile_size_log2)) -% 1)) >> @intCast(v_tile_size_log2), (self.state.height +% ((@as(u32, 1) << @intCast(v_tile_size_log2)) -% 1)) >> @intCast(v_tile_size_log2), &.{}, 0);
                    v_status = t_2;
                    src_ptr = src.data.ptr + src.meta.ri;
                }
                if (v_status.isOk()) {
                    continue :sw 1012;
                }
                status = v_status;
                if (status.isOk()) {
                    continue :sw 1012;
                } else if (!status.isSuspension()) {
                    continue :sw 1004;
                }
                resume_point = 5;
                continue :sw 1003;
            },
            1012 => {
                self.state.p_decode_transform = 0;
                continue :sw 1004;
            },
            1015 => {
                if (self.state.n_bits < 8) continue :sw 1016 else continue :sw 1017;
            },
            1016 => {
                resume_point = 6;
                continue :sw 6;
            },
            1017 => {
                self.state.color_indexing_palette_size = (self.state.bits & 255) +% 1;
                self.state.bits >>= 8;
                self.state.n_bits -%= 8;
                if (self.state.color_indexing_palette_size <= 2) {
                    self.state.color_indexing_width = (self.state.width +% 7) / 8;
                    self.state.transform_tile_size_log2[3] = 3;
                } else if (self.state.color_indexing_palette_size <= 4) {
                    self.state.color_indexing_width = (self.state.width +% 3) / 4;
                    self.state.transform_tile_size_log2[3] = 2;
                } else if (self.state.color_indexing_palette_size <= 16) {
                    self.state.color_indexing_width = (self.state.width +% 1) / 2;
                    self.state.transform_tile_size_log2[3] = 1;
                } else {
                    self.state.color_indexing_width = self.state.width;
                    self.state.transform_tile_size_log2[3] = 0;
                }
                if (self.state.width >= self.state.color_indexing_width) {
                    self.state.workbuf_offset_for_color_indexing = (4 *% (self.state.width -% self.state.color_indexing_width)) *% self.state.height;
                }
                src.meta.ri = byteDistance(src_ptr, src.data.ptr);
                resume_point = 7;
                continue :sw 7;
            },
            else => unreachable,
        }
    }

    fn decodeColorCacheParameters(self: *Decoder, src: *IoBuffer) Status {
        var t_0: u8 = 0;
        var t_1: u8 = 0;
        var status: Status = Status.ok;
        var c8: u8 = 0;
        var use_color_cache: u32 = 0;
        var color_cache_bits: u32 = 0;
        var src_ptr: [*]const u8 = emptyConstPtr(u8);
        var src_base: [*]const u8 = emptyConstPtr(u8);
        var src_start: [*]const u8 = emptyConstPtr(u8);
        var src_end: [*]const u8 = emptyConstPtr(u8);
        src_base = src.data.ptr;
        src_start = src_base + src.meta.ri;
        src_ptr = src_start;
        src_end = src_base + src.meta.wi;
        var resume_point: u32 = self.state.p_decode_color_cache_parameters;
        sw: switch (resume_point) {
            0 => {
                if (self.state.n_bits < 1) continue :sw 1001 else continue :sw 1002;
            },
            1 => {
                if (src_ptr == src_end) {
                    status = Status.suspension_short_read;
                    continue :sw 1003;
                }
                t_0 = src_ptr[0];
                src_ptr += 1;
                c8 = t_0;
                self.state.bits = @as(u32, c8);
                self.state.n_bits = 8;
                continue :sw 1002;
            },
            2 => {
                if (src_ptr == src_end) {
                    status = Status.suspension_short_read;
                    continue :sw 1003;
                }
                t_1 = src_ptr[0];
                src_ptr += 1;
                c8 = t_1;
                if (self.state.n_bits >= 4) {
                    status = error_internal_error_inconsistent_n_bits;
                    continue :sw 1008;
                }
                self.state.bits |= (@as(u32, c8)) << @intCast(self.state.n_bits);
                self.state.n_bits +%= 8;
                continue :sw 1007;
            },
            1001 => {
                resume_point = 1;
                continue :sw 1;
            },
            1002 => {
                use_color_cache = self.state.bits & 1;
                self.state.bits >>= 1;
                self.state.n_bits -%= 1;
                self.state.color_cache_bits = 0;
                if (use_color_cache != 0) continue :sw 1004 else continue :sw 1009;
            },
            1003 => {
                self.state.p_decode_color_cache_parameters = if (status.isSuspension()) resume_point else 0;
                continue :sw 1008;
            },
            1004 => {
                if (self.state.n_bits < 4) continue :sw 1006 else continue :sw 1007;
            },
            1006 => {
                resume_point = 2;
                continue :sw 2;
            },
            1007 => {
                color_cache_bits = self.state.bits & 15;
                self.state.bits >>= 4;
                self.state.n_bits -%= 4;
                if ((color_cache_bits < 1) or (11 < color_cache_bits)) {
                    status = error_bad_color_cache;
                    continue :sw 1008;
                }
                self.state.color_cache_bits = color_cache_bits;
                continue :sw 1009;
            },
            1008 => {
                src.meta.ri = byteDistance(src_ptr, src.data.ptr);
                return status;
            },
            1009 => {
                self.state.p_decode_color_cache_parameters = 0;
                continue :sw 1008;
            },
            else => unreachable,
        }
    }

    fn decodeHgTable(self: *Decoder, src: *IoBuffer, a_width: u32, workbuf: []u8) Status {
        var t_0: u8 = 0;
        var t_1: u8 = 0;
        var t_2: Status = .{};
        var status: Status = Status.ok;
        var v_status: Status = Status.ok;
        var c8: u8 = 0;
        var use_hg_table: u32 = 0;
        var v_tile_size_log2: u32 = 0;
        var hg_pixels: []u8 = &.{};
        var v_n: u64 = 0;
        var p: []u8 = &.{};
        var hg_plus_1: u32 = 0;
        var src_ptr: [*]const u8 = emptyConstPtr(u8);
        var src_base: [*]const u8 = emptyConstPtr(u8);
        var src_start: [*]const u8 = emptyConstPtr(u8);
        var src_end: [*]const u8 = emptyConstPtr(u8);
        src_base = src.data.ptr;
        src_start = src_base + src.meta.ri;
        src_ptr = src_start;
        src_end = src_base + src.meta.wi;
        var resume_point: u32 = self.state.p_decode_hg_table;
        if (resume_point != 0) {
            v_tile_size_log2 = self.buffers.s_decode_hg_table.v_tile_size_log2;
        }
        sw: switch (resume_point) {
            0 => {
                if (self.state.n_bits < 1) continue :sw 1001 else continue :sw 1002;
            },
            1 => {
                if (src_ptr == src_end) {
                    status = Status.suspension_short_read;
                    continue :sw 1003;
                }
                t_0 = src_ptr[0];
                src_ptr += 1;
                c8 = t_0;
                self.state.bits = @as(u32, c8);
                self.state.n_bits = 8;
                continue :sw 1002;
            },
            2 => {
                if (src_ptr == src_end) {
                    status = Status.suspension_short_read;
                    continue :sw 1003;
                }
                t_1 = src_ptr[0];
                src_ptr += 1;
                c8 = t_1;
                if (self.state.n_bits >= 3) {
                    status = error_internal_error_inconsistent_n_bits;
                    continue :sw 1004;
                }
                self.state.bits |= (@as(u32, c8)) << @intCast(self.state.n_bits);
                self.state.n_bits +%= 8;
                continue :sw 1007;
            },
            3 => {
                status = self.decodeColorCacheParameters(src);
                src_ptr = src.data.ptr + src.meta.ri;
                if (!status.isOk()) {
                    continue :sw 1003;
                }
                src.meta.ri = byteDistance(src_ptr, src.data.ptr);
                resume_point = 4;
                continue :sw 4;
            },
            4 => {
                status = self.decodeHuffmanGroups(src, 1);
                src_ptr = src.data.ptr + src.meta.ri;
                if (!status.isOk()) {
                    continue :sw 1003;
                }
                continue :sw 1009;
            },
            5 => continue :sw 1009,
            1001 => {
                resume_point = 1;
                continue :sw 1;
            },
            1002 => {
                use_hg_table = self.state.bits & 1;
                self.state.bits >>= 1;
                self.state.n_bits -%= 1;
                if (use_hg_table == 0) {
                    self.state.overall_n_huffman_groups = 1;
                    self.state.overall_tile_size_log2 = 0;
                    if (((@as(u64, self.state.workbuf_offset_for_transform[0])) > (@as(u64, self.state.workbuf_offset_for_transform[1]))) or ((@as(u64, self.state.workbuf_offset_for_transform[1])) > workbuf.len)) {
                        status = Status.error_bad_workbuf_length;
                        continue :sw 1004;
                    }
                    hg_pixels = subsliceIJ(workbuf, @as(u64, self.state.workbuf_offset_for_transform[0]), @as(u64, self.state.workbuf_offset_for_transform[1]));
                    if (hg_pixels.len >= 4) {
                        hg_pixels.ptr[0] = 0;
                        hg_pixels.ptr[1] = 0;
                        hg_pixels.ptr[2] = 0;
                        hg_pixels.ptr[3] = 0;
                    }
                    status = Status.ok;
                    continue :sw 1005;
                }
                if (self.state.n_bits < 3) continue :sw 1006 else continue :sw 1007;
            },
            1003 => {
                self.state.p_decode_hg_table = if (status.isSuspension()) resume_point else 0;
                self.buffers.s_decode_hg_table.v_tile_size_log2 = v_tile_size_log2;
                continue :sw 1004;
            },
            1004 => {
                src.meta.ri = byteDistance(src_ptr, src.data.ptr);
                return status;
            },
            1005 => {
                self.state.p_decode_hg_table = 0;
                continue :sw 1004;
            },
            1006 => {
                resume_point = 2;
                continue :sw 2;
            },
            1007 => {
                v_tile_size_log2 = (self.state.bits & 7) +% 2;
                self.state.bits >>= 3;
                self.state.n_bits -%= 3;
                self.state.overall_tile_size_log2 = v_tile_size_log2;
                src.meta.ri = byteDistance(src_ptr, src.data.ptr);
                resume_point = 3;
                continue :sw 3;
            },
            1008 => {
                self.state.overall_n_huffman_groups = 1;
                if (((@as(u64, self.state.workbuf_offset_for_transform[0])) > (@as(u64, self.state.workbuf_offset_for_transform[1]))) or ((@as(u64, self.state.workbuf_offset_for_transform[1])) > workbuf.len)) {
                    status = Status.error_bad_workbuf_length;
                    continue :sw 1004;
                }
                hg_pixels = subsliceIJ(workbuf, @as(u64, self.state.workbuf_offset_for_transform[0]), @as(u64, self.state.workbuf_offset_for_transform[1]));
                v_n = @as(u64, (((a_width +% ((@as(u32, 1) << @intCast(v_tile_size_log2)) -% 1)) >> @intCast(v_tile_size_log2)) *% ((self.state.height +% ((@as(u32, 1) << @intCast(v_tile_size_log2)) -% 1)) >> @intCast(v_tile_size_log2))) *% 4);
                if (v_n > hg_pixels.len) {
                    status = Status.error_bad_workbuf_length;
                    continue :sw 1004;
                }
                p = subsliceJ(hg_pixels, v_n);
                while (p.len >= 4) {
                    if (@as(u32, p.ptr[2]) != 0) {
                        status = error_unsupported_number_of_huffman_groups;
                        continue :sw 1004;
                    }
                    hg_plus_1 = (@as(u32, p.ptr[1])) +% 1;
                    if (self.state.overall_n_huffman_groups < hg_plus_1) {
                        self.state.overall_n_huffman_groups = hg_plus_1;
                    }
                    p = subsliceI(p, 4);
                }
                continue :sw 1005;
            },
            1009 => {
                if (((@as(u64, self.state.workbuf_offset_for_transform[0])) > (@as(u64, self.state.workbuf_offset_for_transform[1]))) or ((@as(u64, self.state.workbuf_offset_for_transform[1])) > workbuf.len)) {
                    status = Status.error_bad_workbuf_length;
                    continue :sw 1004;
                }
                {
                    src.meta.ri = byteDistance(src_ptr, src.data.ptr);
                    t_2 = self.decodePixels(subsliceIJ(workbuf, @as(u64, self.state.workbuf_offset_for_transform[0]), @as(u64, self.state.workbuf_offset_for_transform[1])), src, (a_width +% ((@as(u32, 1) << @intCast(v_tile_size_log2)) -% 1)) >> @intCast(v_tile_size_log2), (self.state.height +% ((@as(u32, 1) << @intCast(v_tile_size_log2)) -% 1)) >> @intCast(v_tile_size_log2), &.{}, 0);
                    v_status = t_2;
                    src_ptr = src.data.ptr + src.meta.ri;
                }
                if (v_status.isOk()) {
                    continue :sw 1008;
                }
                status = v_status;
                if (status.isOk()) {
                    continue :sw 1005;
                } else if (!status.isSuspension()) {
                    continue :sw 1004;
                }
                resume_point = 5;
                continue :sw 1003;
            },
            else => unreachable,
        }
    }

    fn decodePixels(self: *Decoder, dst: []u8, src: *IoBuffer, a_width: u32, a_height: u32, tile_data: []const u8, tile_size_log2: u32) Status {
        var status: Status = Status.ok;
        var i: u32 = 0;
        var v_n: u32 = 0;
        var resume_point: u32 = self.state.p_decode_pixels;
        sw: switch (resume_point) {
            0 => {
                i = 0;
                v_n = @as(u32, 1) << @intCast(self.state.color_cache_bits);
                while (i < v_n) {
                    self.buffers.color_cache[@intCast(i)] = 0;
                    i +%= 1;
                }
                resume_point = 1;
                continue :sw 1;
            },
            1 => {
                status = self.decodePixelsSlow(dst, src, a_width, a_height, tile_data, tile_size_log2);
                if (!status.isOk()) {
                    continue :sw 1001;
                }
                self.state.p_decode_pixels = 0;
                continue :sw 1003;
            },
            1001 => {
                self.state.p_decode_pixels = if (status.isSuspension()) resume_point else 0;
                continue :sw 1003;
            },
            1003 => return status,
            else => unreachable,
        }
    }

    fn swizzle(self: *Decoder, dst: ?*PixelBuffer, arg_src: []const u8, blend: PixelBlend) Status {
        var src: []const u8 = arg_src;
        var v_status: Status = Status.ok;
        var dst_pixfmt: PixelFormat = .{};
        var dst_bits_per_pixel: u32 = 0;
        var v_dst_bytes_per_pixel: u32 = 0;
        var dst_bytes_per_row: u64 = 0;
        var dst_palette: []u8 = &.{};
        var tab: TableU8 = .{};
        var src_bytes_per_row: u64 = 0;
        var v_dst: []u8 = &.{};
        var y: u32 = 0;
        if (dst == null) {
            return Status.ok;
        }
        v_status = self.state.swizzler.prepare(dst.?.pixelFormat(), dst.?.paletteOrElse(self.buffers.palette[0..1024]), makePixelFormat(2164295816), &.{}, blend);
        if (!v_status.isOk()) {
            return v_status.ensureNotSuspension();
        }
        dst_pixfmt = dst.?.pixelFormat();
        dst_bits_per_pixel = dst_pixfmt.bitsPerPixel();
        if ((dst_bits_per_pixel & 7) != 0) {
            return Status.error_unsupported_option;
        }
        v_dst_bytes_per_pixel = dst_bits_per_pixel / 8;
        dst_bytes_per_row = @as(u64, self.state.width *% v_dst_bytes_per_pixel);
        dst_palette = dst.?.paletteOrElse(self.buffers.palette[0..1024]);
        tab = dst.?.plane(0);
        src_bytes_per_row = @as(u64, self.state.width *% 4);
        while (src_bytes_per_row <= src.len) {
            v_dst = privTableU8RowU32(tab, y);
            if (dst_bytes_per_row < v_dst.len) {
                v_dst = subsliceJ(v_dst, dst_bytes_per_row);
            }
            _ = self.state.swizzler.swizzleInterleavedFromSlice(v_dst, dst_palette, subsliceJ(src, src_bytes_per_row));
            src = subsliceI(src, src_bytes_per_row);
            y +%= 1;
        }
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
        var o_0_closed_a_src: bool = false;
        var o_0_io2_a_src: [*]const u8 = emptyConstPtr(u8);
        var t_2: Status = .{};
        var status: Status = Status.ok;
        var c32: u32 = 0;
        var r_mark: u64 = 0;
        var v_status: Status = Status.ok;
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
            5 => continue :sw 1010,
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
                c32 = t_0;
                if (c32 != 1179011410) {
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
                self.state.riff_chunk_length = t_1;
                if ((self.state.riff_chunk_length & 1) != 0) {
                    status = error_bad_header;
                    continue :sw 1001;
                }
                self.state.rcl_remaining = self.state.riff_chunk_length;
                continue :sw 1010;
            },
            1008 => {
                self.buffers.s_do_decode_image_config.scratch = 0;
                resume_point = 4;
                continue :sw 4;
            },
            1009 => {
                self.state.frame_config_io_position = src.meta.pos +| (byteDistance(src_ptr, src_base));
                if ((@as(u32, self.state.variant) != 1) and (dst != null)) {
                    dst.?.set(2164295816, 0, self.state.width, self.state.height, self.state.frame_config_io_position, false);
                }
                self.state.call_sequence = 32;
                continue :sw 1011;
            },
            1010 => {
                {
                    o_0_closed_a_src = src.meta.closed;
                    o_0_io2_a_src = src_end;
                    privIoReaderLimit(&src_end, src_ptr, @as(u64, self.state.rcl_remaining));
                    {
                        const n: usize = byteDistance(src_end, src.data.ptr);
                        src.meta.closed = src.meta.closed and (src.meta.wi <= n);
                        src.meta.wi = n;
                    }
                    r_mark = byteDistance(src_ptr, src_base);
                    {
                        src.meta.ri = byteDistance(src_ptr, src.data.ptr);
                        t_2 = self.doDecodeImageConfigLimited(dst, src);
                        v_status = t_2;
                        src_ptr = src.data.ptr + src.meta.ri;
                    }
                    self.state.rcl_remaining -|= @as(u32, @truncate(privIoCountSince(r_mark, byteDistance(src_ptr, src_base))));
                    src_end = o_0_io2_a_src;
                    src.meta.closed = o_0_closed_a_src;
                    src.meta.wi = byteDistance(src_end, src.data.ptr);
                }
                if (v_status.isOk()) {
                    continue :sw 1009;
                } else if (!v_status.isSuspension()) {
                    status = v_status;
                    if (status.isError()) {
                        continue :sw 1001;
                    } else if (status.isSuspension()) {
                        status = Status.error_cannot_return_a_suspension;
                        continue :sw 1001;
                    }
                    continue :sw 1011;
                } else if ((statusReprEql(v_status.repr, Status.suspension_short_read.repr)) and (self.state.rcl_remaining == 0)) {
                    status = error_short_chunk;
                    continue :sw 1001;
                }
                status = v_status;
                if (status.isOk()) {
                    continue :sw 1011;
                } else if (!status.isSuspension()) {
                    continue :sw 1001;
                }
                resume_point = 5;
                continue :sw 1005;
            },
            1011 => {
                self.state.p_do_decode_image_config = 0;
                continue :sw 1001;
            },
            else => unreachable,
        }
    }

    fn doDecodeImageConfigLimited(self: *Decoder, dst: ?*ImageConfig, src: *IoBuffer) Status {
        var t_0: u32 = 0;
        var t_1: u32 = 0;
        var t_2: u32 = 0;
        var o_0_closed_a_src: bool = false;
        var o_0_io2_a_src: [*]const u8 = emptyConstPtr(u8);
        var status: Status = Status.ok;
        var c32: u32 = 0;
        var r_mark: u64 = 0;
        var v_status: Status = Status.ok;
        var src_ptr: [*]const u8 = emptyConstPtr(u8);
        var src_base: [*]const u8 = emptyConstPtr(u8);
        var src_start: [*]const u8 = emptyConstPtr(u8);
        var src_end: [*]const u8 = emptyConstPtr(u8);
        src_base = src.data.ptr;
        src_start = src_base + src.meta.ri;
        src_ptr = src_start;
        src_end = src_base + src.meta.wi;
        var resume_point: u32 = self.state.p_do_decode_image_config_limited;
        sw: switch (resume_point) {
            0 => {
                resume_point = 1;
                continue :sw 1;
            },
            1 => {
                if (ptrDiffU8(src_end, src_ptr) >= 4) continue :sw 1001 else continue :sw 1003;
            },
            2 => {
                while (true) {
                    if (src_ptr == src_end) {
                        status = Status.suspension_short_read;
                        continue :sw 1004;
                    }
                    const scratch: *u64 = &self.buffers.s_do_decode_image_config_limited.scratch;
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
                continue :sw 1002;
            },
            3 => {
                if (ptrDiffU8(src_end, src_ptr) >= 4) continue :sw 1006 else continue :sw 1008;
            },
            4 => {
                while (true) {
                    if (src_ptr == src_end) {
                        status = Status.suspension_short_read;
                        continue :sw 1004;
                    }
                    const scratch_1: *u64 = &self.buffers.s_do_decode_image_config_limited.scratch;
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
                        continue :sw 1004;
                    }
                    const scratch_2: *u64 = &self.buffers.s_do_decode_image_config_limited.scratch;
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
            7 => continue :sw 1013,
            1001 => {
                {
                    t_0 = peekU32LE(src_ptr);
                    src_ptr += 4;
                }
                continue :sw 1002;
            },
            1002 => {
                c32 = t_0;
                if (c32 != 1346520407) {
                    status = error_bad_header;
                    continue :sw 1005;
                }
                resume_point = 3;
                continue :sw 3;
            },
            1003 => {
                self.buffers.s_do_decode_image_config_limited.scratch = 0;
                resume_point = 2;
                continue :sw 2;
            },
            1004 => {
                self.state.p_do_decode_image_config_limited = if (status.isSuspension()) resume_point else 0;
                continue :sw 1005;
            },
            1005 => {
                src.meta.ri = byteDistance(src_ptr, src.data.ptr);
                return status;
            },
            1006 => {
                {
                    t_1 = peekU32LE(src_ptr);
                    src_ptr += 4;
                }
                continue :sw 1007;
            },
            1007 => {
                c32 = t_1;
                if (c32 == 540561494) {
                    self.state.variant = 1;
                } else if (c32 == 1278758998) {
                    self.state.variant = 2;
                } else if (c32 == 1480085590) {
                    self.state.variant = 4;
                } else {
                    status = error_bad_header;
                    continue :sw 1005;
                }
                resume_point = 5;
                continue :sw 5;
            },
            1008 => {
                self.buffers.s_do_decode_image_config_limited.scratch = 0;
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
                self.state.sub_chunk_length = t_2;
                self.state.sub_chunk_has_padding = (self.state.sub_chunk_length & 1) != 0;
                if (@as(u32, self.state.variant) == 1) {
                    _ = self.buffers.vp8.setQuirkU64(5, ((@as(u64, self.state.sub_chunk_length)) << 1) | 1);
                } else if (@as(u32, self.state.variant) == 2) {} else if (self.state.sub_chunk_length != 10) {
                    status = error_bad_header;
                    continue :sw 1005;
                }
                continue :sw 1013;
            },
            1011 => {
                self.buffers.s_do_decode_image_config_limited.scratch = 0;
                resume_point = 6;
                continue :sw 6;
            },
            1013 => {
                {
                    o_0_closed_a_src = src.meta.closed;
                    o_0_io2_a_src = src_end;
                    privIoReaderLimit(&src_end, src_ptr, @as(u64, self.state.sub_chunk_length));
                    {
                        const n: usize = byteDistance(src_end, src.data.ptr);
                        src.meta.closed = src.meta.closed and (src.meta.wi <= n);
                        src.meta.wi = n;
                    }
                    r_mark = byteDistance(src_ptr, src_base);
                    if (@as(u32, self.state.variant) == 1) {
                        {
                            src.meta.ri = byteDistance(src_ptr, src.data.ptr);
                            const t_3: Status = self.buffers.vp8.decodeImageConfig(dst, src);
                            v_status = t_3;
                            src_ptr = src.data.ptr + src.meta.ri;
                        }
                    } else if (@as(u32, self.state.variant) == 2) {
                        {
                            src.meta.ri = byteDistance(src_ptr, src.data.ptr);
                            const t_4: Status = self.doDecodeImageConfigLimitedVp8l(src);
                            v_status = t_4;
                            src_ptr = src.data.ptr + src.meta.ri;
                        }
                    } else {
                        {
                            src.meta.ri = byteDistance(src_ptr, src.data.ptr);
                            const t_5: Status = self.doDecodeImageConfigLimitedVp8x(src);
                            v_status = t_5;
                            src_ptr = src.data.ptr + src.meta.ri;
                        }
                    }
                    self.state.sub_chunk_length -|= @as(u32, @truncate(privIoCountSince(r_mark, byteDistance(src_ptr, src_base))));
                    src_end = o_0_io2_a_src;
                    src.meta.closed = o_0_closed_a_src;
                    src.meta.wi = byteDistance(src_end, src.data.ptr);
                }
                if (v_status.isOk()) {
                    continue :sw 1014;
                } else if (!v_status.isSuspension()) {
                    status = v_status;
                    if (status.isError()) {
                        continue :sw 1005;
                    } else if (status.isSuspension()) {
                        status = Status.error_cannot_return_a_suspension;
                        continue :sw 1005;
                    }
                    continue :sw 1014;
                } else if ((statusReprEql(v_status.repr, Status.suspension_short_read.repr)) and (self.state.sub_chunk_length == 0)) {
                    status = error_short_chunk;
                    continue :sw 1005;
                }
                status = v_status;
                if (status.isOk()) {
                    continue :sw 1014;
                } else if (!status.isSuspension()) {
                    continue :sw 1005;
                }
                resume_point = 7;
                continue :sw 1004;
            },
            1014 => {
                self.state.p_do_decode_image_config_limited = 0;
                continue :sw 1005;
            },
            else => unreachable,
        }
    }

    fn doDecodeImageConfigLimitedVp8l(self: *Decoder, src: *IoBuffer) Status {
        var t_0: u32 = 0;
        var t_1: u32 = 0;
        var status: Status = Status.ok;
        var c32: u32 = 0;
        var transform_size: u32 = 0;
        var src_ptr: [*]const u8 = emptyConstPtr(u8);
        var src_base: [*]const u8 = emptyConstPtr(u8);
        var src_start: [*]const u8 = emptyConstPtr(u8);
        var src_end: [*]const u8 = emptyConstPtr(u8);
        src_base = src.data.ptr;
        src_start = src_base + src.meta.ri;
        src_ptr = src_start;
        src_end = src_base + src.meta.wi;
        var resume_point: u32 = self.state.p_do_decode_image_config_limited_vp8l;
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
                t_0 = @as(u32, src_ptr[0]);
                src_ptr += 1;
                c32 = t_0;
                if (c32 != 47) {
                    status = error_bad_header;
                    continue :sw 1002;
                }
                resume_point = 2;
                continue :sw 2;
            },
            2 => {
                if (ptrDiffU8(src_end, src_ptr) >= 4) continue :sw 1003 else continue :sw 1005;
            },
            3 => {
                while (true) {
                    if (src_ptr == src_end) {
                        status = Status.suspension_short_read;
                        continue :sw 1001;
                    }
                    const scratch: *u64 = &self.buffers.s_do_decode_image_config_limited_vp8l.scratch;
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
                continue :sw 1004;
            },
            1001 => {
                self.state.p_do_decode_image_config_limited_vp8l = if (status.isSuspension()) resume_point else 0;
                continue :sw 1002;
            },
            1002 => {
                src.meta.ri = byteDistance(src_ptr, src.data.ptr);
                return status;
            },
            1003 => {
                {
                    t_1 = peekU32LE(src_ptr);
                    src_ptr += 4;
                }
                continue :sw 1004;
            },
            1004 => {
                c32 = t_1;
                self.state.width = (c32 & 16383) +% 1;
                c32 >>= 14;
                self.state.height = (c32 & 16383) +% 1;
                c32 >>= 14;
                c32 >>= 1;
                if (c32 != 0) {
                    status = error_bad_header;
                    continue :sw 1002;
                }
                transform_size = (4 *% ((self.state.width +% 3) >> 2)) *% ((self.state.height +% 3) >> 2);
                self.state.workbuf_offset_for_transform[0] = ((4 *% self.state.width) *% self.state.height) +% 0;
                self.state.workbuf_offset_for_transform[1] = ((4 *% self.state.width) *% self.state.height) +% transform_size;
                self.state.workbuf_offset_for_transform[2] = ((4 *% self.state.width) *% self.state.height) +% (2 *% transform_size);
                self.state.workbuf_offset_for_transform[3] = ((4 *% self.state.width) *% self.state.height) +% (3 *% transform_size);
                self.state.p_do_decode_image_config_limited_vp8l = 0;
                continue :sw 1002;
            },
            1005 => {
                self.buffers.s_do_decode_image_config_limited_vp8l.scratch = 0;
                resume_point = 3;
                continue :sw 3;
            },
            else => unreachable,
        }
    }

    fn doDecodeImageConfigLimitedVp8x(self: *Decoder, src: *IoBuffer) Status {
        var t_0: u32 = 0;
        var t_1: u32 = 0;
        var t_2: u32 = 0;
        var status: Status = Status.ok;
        var c32: u32 = 0;
        var transform_size: u32 = 0;
        var v_status: Status = Status.ok;
        var src_ptr: [*]const u8 = emptyConstPtr(u8);
        var src_base: [*]const u8 = emptyConstPtr(u8);
        var src_start: [*]const u8 = emptyConstPtr(u8);
        var src_end: [*]const u8 = emptyConstPtr(u8);
        src_base = src.data.ptr;
        src_start = src_base + src.meta.ri;
        src_ptr = src_start;
        src_end = src_base + src.meta.wi;
        var resume_point: u32 = self.state.p_do_decode_image_config_limited_vp8x;
        sw: switch (resume_point) {
            0 => {
                resume_point = 1;
                continue :sw 1;
            },
            1 => {
                if (ptrDiffU8(src_end, src_ptr) >= 4) continue :sw 1001 else continue :sw 1003;
            },
            2 => {
                while (true) {
                    if (src_ptr == src_end) {
                        status = Status.suspension_short_read;
                        continue :sw 1004;
                    }
                    const scratch: *u64 = &self.buffers.s_do_decode_image_config_limited_vp8x.scratch;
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
                continue :sw 1002;
            },
            3 => {
                if (ptrDiffU8(src_end, src_ptr) >= 3) continue :sw 1006 else continue :sw 1008;
            },
            4 => {
                while (true) {
                    if (src_ptr == src_end) {
                        status = Status.suspension_short_read;
                        continue :sw 1004;
                    }
                    const scratch_1: *u64 = &self.buffers.s_do_decode_image_config_limited_vp8x.scratch;
                    var num_bits_1: u32 = @as(u32, @truncate(scratch_1.* >> 56));
                    scratch_1.* <<= 8;
                    scratch_1.* >>= 8;
                    scratch_1.* |= (@as(u64, src_ptr[0])) << @intCast(num_bits_1);
                    src_ptr += 1;
                    if (num_bits_1 == 16) {
                        t_1 = @as(u32, @truncate(scratch_1.*));
                        break;
                    }
                    num_bits_1 +%= 8;
                    scratch_1.* |= (@as(u64, num_bits_1)) << 56;
                }
                continue :sw 1007;
            },
            5 => {
                if (ptrDiffU8(src_end, src_ptr) >= 3) continue :sw 1009 else continue :sw 1011;
            },
            6 => {
                while (true) {
                    if (src_ptr == src_end) {
                        status = Status.suspension_short_read;
                        continue :sw 1004;
                    }
                    const scratch_2: *u64 = &self.buffers.s_do_decode_image_config_limited_vp8x.scratch;
                    var num_bits_2: u32 = @as(u32, @truncate(scratch_2.* >> 56));
                    scratch_2.* <<= 8;
                    scratch_2.* >>= 8;
                    scratch_2.* |= (@as(u64, src_ptr[0])) << @intCast(num_bits_2);
                    src_ptr += 1;
                    if (num_bits_2 == 16) {
                        t_2 = @as(u32, @truncate(scratch_2.*));
                        break;
                    }
                    num_bits_2 +%= 8;
                    scratch_2.* |= (@as(u64, num_bits_2)) << 56;
                }
                continue :sw 1010;
            },
            1001 => {
                {
                    t_0 = peekU32LE(src_ptr);
                    src_ptr += 4;
                }
                continue :sw 1002;
            },
            1002 => {
                c32 = t_0;
                if ((c32 & 4294967233) != 0) {
                    status = error_unsupported_webp_file;
                    continue :sw 1005;
                }
                self.state.vp8x_header_flags = @as(u8, @truncate(c32 | 1));
                resume_point = 3;
                continue :sw 3;
            },
            1003 => {
                self.buffers.s_do_decode_image_config_limited_vp8x.scratch = 0;
                resume_point = 2;
                continue :sw 2;
            },
            1004 => {
                self.state.p_do_decode_image_config_limited_vp8x = if (status.isSuspension()) resume_point else 0;
                continue :sw 1005;
            },
            1005 => {
                src.meta.ri = byteDistance(src_ptr, src.data.ptr);
                return status;
            },
            1006 => {
                {
                    t_1 = peekU24LE(src_ptr);
                    src_ptr += 3;
                }
                continue :sw 1007;
            },
            1007 => {
                c32 = t_1;
                if (c32 >= 16383) {
                    status = error_unsupported_webp_file;
                    continue :sw 1005;
                }
                self.state.width = (c32 & 16383) +% 1;
                resume_point = 5;
                continue :sw 5;
            },
            1008 => {
                self.buffers.s_do_decode_image_config_limited_vp8x.scratch = 0;
                resume_point = 4;
                continue :sw 4;
            },
            1009 => {
                {
                    t_2 = peekU24LE(src_ptr);
                    src_ptr += 3;
                }
                continue :sw 1010;
            },
            1010 => {
                c32 = t_2;
                if (c32 >= 16383) {
                    status = error_unsupported_webp_file;
                    continue :sw 1005;
                }
                self.state.height = (c32 & 16383) +% 1;
                transform_size = (4 *% ((self.state.width +% 3) >> 2)) *% ((self.state.height +% 3) >> 2);
                self.state.workbuf_offset_for_transform[0] = ((4 *% self.state.width) *% self.state.height) +% 0;
                self.state.workbuf_offset_for_transform[1] = ((4 *% self.state.width) *% self.state.height) +% transform_size;
                self.state.workbuf_offset_for_transform[2] = ((4 *% self.state.width) *% self.state.height) +% (2 *% transform_size);
                self.state.workbuf_offset_for_transform[3] = ((4 *% self.state.width) *% self.state.height) +% (3 *% transform_size);
                v_status = self.buffers.vp8.setQuirkU64(5, ((@as(u64, self.state.riff_chunk_length)) << 1) | 1);
                if (!v_status.isOk()) {
                    status = error_unsupported_webp_file;
                    continue :sw 1005;
                }
                v_status = self.buffers.vp8.setQuirkU64(1836840961, (@as(u64, self.state.width)) | ((@as(u64, self.state.height)) << 32));
                if (!v_status.isOk()) {
                    status = error_unsupported_webp_file;
                    continue :sw 1005;
                }
                self.state.p_do_decode_image_config_limited_vp8x = 0;
                continue :sw 1005;
            },
            1011 => {
                self.buffers.s_do_decode_image_config_limited_vp8x.scratch = 0;
                resume_point = 6;
                continue :sw 6;
            },
            else => unreachable,
        }
    }

    pub fn decodeFrameConfig(self: *Decoder, dst: ?*FrameConfig, src: *IoBuffer) Status {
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
                if (@as(u32, self.state.variant) == 1) {
                    {
                        const t_0: Status = self.buffers.vp8.decodeFrameConfig(dst, src);
                        v_status = t_0;
                    }
                } else {
                    {
                        const t_1: Status = self.doDecodeFrameConfig(dst, src);
                        v_status = t_1;
                    }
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
                if ((@as(u32, self.state.variant) != 1) and (dst != null)) {
                    dst.?.set(makeRectIeU32(0, 0, self.state.width, self.state.height), 0, 0, self.state.frame_config_io_position, 0, false, false, 0);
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
        var t_0: u32 = 0;
        var t_1: u32 = 0;
        var o_0_closed_a_src: bool = false;
        var o_0_io2_a_src: [*]const u8 = emptyConstPtr(u8);
        var status: Status = Status.ok;
        var r_mark: u64 = 0;
        var v_status: Status = Status.ok;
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
                if (@as(u32, self.state.call_sequence) == 64) continue :sw 1010 else continue :sw 1003;
            },
            1 => {
                status = self.doDecodeFrameConfig(null, src);
                src_ptr = src.data.ptr + src.meta.ri;
                if (!status.isOk()) {
                    continue :sw 1007;
                }
                continue :sw 1010;
            },
            2 => {
                if (ptrDiffU8(src_end, src_ptr) >= 4) continue :sw 1012 else continue :sw 1014;
            },
            3 => {
                while (true) {
                    if (src_ptr == src_end) {
                        status = Status.suspension_short_read;
                        continue :sw 1007;
                    }
                    const scratch: *u64 = &self.buffers.s_do_decode_frame.scratch;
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
                continue :sw 1013;
            },
            4 => {
                if (ptrDiffU8(src_end, src_ptr) >= 4) continue :sw 1015 else continue :sw 1017;
            },
            5 => {
                while (true) {
                    if (src_ptr == src_end) {
                        status = Status.suspension_short_read;
                        continue :sw 1007;
                    }
                    const scratch_1: *u64 = &self.buffers.s_do_decode_frame.scratch;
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
                continue :sw 1016;
            },
            6 => {
                status = self.decodeAlph(src, workbuf);
                src_ptr = src.data.ptr + src.meta.ri;
                if (!status.isOk()) {
                    continue :sw 1007;
                }
                _ = self.buffers.vp8.setQuirkU64(1836840960, 1);
                continue :sw 1020;
            },
            7 => {
                if (self.buffers.s_do_decode_frame.scratch > (byteDistance(src_end, src_ptr))) {
                    self.buffers.s_do_decode_frame.scratch -%= byteDistance(src_end, src_ptr);
                    src_ptr = src_end;
                    status = Status.suspension_short_read;
                    continue :sw 1007;
                }
                src_ptr += @as(usize, @intCast(self.buffers.s_do_decode_frame.scratch));
                if (self.state.sub_chunk_has_padding) continue :sw 1031 else continue :sw 1010;
            },
            8 => {
                if (src_ptr == src_end) {
                    status = Status.suspension_short_read;
                    continue :sw 1007;
                }
                src_ptr += 1;
                continue :sw 1010;
            },
            9 => continue :sw 1034,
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
                continue :sw 1010;
            },
            1007 => {
                self.state.p_do_decode_frame = if (status.isSuspension()) resume_point else 0;
                continue :sw 1018;
            },
            1008 => {
                self.state.p_do_decode_frame = 0;
                continue :sw 1018;
            },
            1010 => {
                if (@as(u32, @as(u8, @truncate(@as(u32, self.state.variant) & 3))) == 0) continue :sw 1011 else continue :sw 1034;
            },
            1011 => {
                resume_point = 2;
                continue :sw 2;
            },
            1012 => {
                {
                    t_0 = peekU32LE(src_ptr);
                    src_ptr += 4;
                }
                continue :sw 1013;
            },
            1013 => {
                self.state.sub_chunk_type = t_0;
                resume_point = 4;
                continue :sw 4;
            },
            1014 => {
                self.buffers.s_do_decode_frame.scratch = 0;
                resume_point = 3;
                continue :sw 3;
            },
            1015 => {
                {
                    t_1 = peekU32LE(src_ptr);
                    src_ptr += 4;
                }
                continue :sw 1016;
            },
            1016 => {
                self.state.sub_chunk_length = t_1;
                self.state.sub_chunk_has_padding = (self.state.sub_chunk_length & 1) != 0;
                if (self.state.sub_chunk_length > 2147483647) {
                    status = error_unsupported_webp_file;
                    continue :sw 1018;
                }
                if (self.state.sub_chunk_type == 1346585417) continue :sw 1019 else continue :sw 1021;
            },
            1017 => {
                self.buffers.s_do_decode_frame.scratch = 0;
                resume_point = 5;
                continue :sw 5;
            },
            1018 => {
                src.meta.ri = byteDistance(src_ptr, src.data.ptr);
                return status;
            },
            1019 => {
                {
                    if (@as(u32, self.state.variant) > 4) {
                        status = error_bad_chunk_order;
                        continue :sw 1018;
                    } else if (@as(u32, @as(u8, @truncate(@as(u32, self.state.vp8x_header_flags) & 32))) == 0) {
                        status = error_bad_vp8x_chunk;
                        continue :sw 1018;
                    }
                    self.state.variant = 8;
                }
                continue :sw 1020;
            },
            1020 => {
                self.buffers.s_do_decode_frame.scratch = @as(u64, self.state.sub_chunk_length);
                resume_point = 7;
                continue :sw 7;
            },
            1021 => {
                if (self.state.sub_chunk_type == 1296649793) continue :sw 1022 else continue :sw 1024;
            },
            1022 => {
                {
                    if (@as(u32, self.state.variant) > 8) {
                        status = error_bad_chunk_order;
                        continue :sw 1018;
                    } else if (@as(u32, @as(u8, @truncate(@as(u32, self.state.vp8x_header_flags) & 2))) == 0) {
                        status = error_bad_vp8x_chunk;
                        continue :sw 1018;
                    }
                    self.state.variant = 16;
                }
                continue :sw 1020;
            },
            1024 => {
                if (self.state.sub_chunk_type == 1179471425) continue :sw 1025 else continue :sw 1027;
            },
            1025 => {
                {
                    if (@as(u32, self.state.variant) > 16) {
                        status = error_bad_chunk_order;
                        continue :sw 1018;
                    } else if (@as(u32, @as(u8, @truncate(@as(u32, self.state.vp8x_header_flags) & 2))) == 0) {
                        status = error_bad_vp8x_chunk;
                        continue :sw 1018;
                    }
                    self.state.variant = 32;
                }
                continue :sw 1020;
            },
            1027 => {
                if (self.state.sub_chunk_type == 1213221953) continue :sw 1028 else continue :sw 1030;
            },
            1028 => {
                if (@as(u32, self.state.variant) > 32) {
                    status = error_bad_chunk_order;
                    continue :sw 1018;
                } else if (@as(u32, @as(u8, @truncate(@as(u32, self.state.vp8x_header_flags) & 16))) == 0) {
                    status = error_bad_vp8x_chunk;
                    continue :sw 1018;
                }
                self.state.variant = 64;
                src.meta.ri = byteDistance(src_ptr, src.data.ptr);
                resume_point = 6;
                continue :sw 6;
            },
            1030 => {
                if (self.state.sub_chunk_type == 540561494) {
                    _ = self.buffers.vp8.setQuirkU64(5, ((@as(u64, self.state.sub_chunk_length)) << 1) | 1);
                    self.state.variant = 129;
                    continue :sw 1034;
                } else if (self.state.sub_chunk_type == 1278758998) {
                    if (@as(u32, @as(u8, @truncate(@as(u32, self.state.vp8x_header_flags) & 16))) != 0) {
                        status = error_bad_alph_vp8l_combination;
                        continue :sw 1018;
                    }
                    self.state.variant = 130;
                    continue :sw 1034;
                } else if (self.state.sub_chunk_type == 542133592) {
                    if (@as(u32, @as(u8, @truncate(@as(u32, self.state.vp8x_header_flags) & 4))) == 0) {
                        status = error_bad_vp8x_chunk;
                        continue :sw 1018;
                    }
                } else if (self.state.sub_chunk_type == 1179211845) {
                    if (@as(u32, @as(u8, @truncate(@as(u32, self.state.vp8x_header_flags) & 8))) == 0) {
                        status = error_bad_vp8x_chunk;
                        continue :sw 1018;
                    }
                }
                continue :sw 1020;
            },
            1031 => {
                resume_point = 8;
                continue :sw 8;
            },
            1034 => {
                {
                    o_0_closed_a_src = src.meta.closed;
                    o_0_io2_a_src = src_end;
                    privIoReaderLimit(&src_end, src_ptr, @as(u64, self.state.sub_chunk_length));
                    {
                        const n: usize = byteDistance(src_end, src.data.ptr);
                        src.meta.closed = src.meta.closed and (src.meta.wi <= n);
                        src.meta.wi = n;
                    }
                    r_mark = byteDistance(src_ptr, src_base);
                    if (@as(u32, @as(u8, @truncate(@as(u32, self.state.variant) & 1))) != 0) {
                        {
                            src.meta.ri = byteDistance(src_ptr, src.data.ptr);
                            const t_2: Status = self.buffers.vp8.decodeFrame(dst, src, blend, workbuf, opts);
                            v_status = t_2;
                            src_ptr = src.data.ptr + src.meta.ri;
                        }
                    } else {
                        {
                            src.meta.ri = byteDistance(src_ptr, src.data.ptr);
                            const t_3: Status = self.doDecodeFrameVp8l(dst, src, blend, workbuf, opts);
                            v_status = t_3;
                            src_ptr = src.data.ptr + src.meta.ri;
                        }
                    }
                    self.state.sub_chunk_length -|= @as(u32, @truncate(privIoCountSince(r_mark, byteDistance(src_ptr, src_base))));
                    src_end = o_0_io2_a_src;
                    src.meta.closed = o_0_closed_a_src;
                    src.meta.wi = byteDistance(src_end, src.data.ptr);
                }
                if (v_status.isOk()) {
                    continue :sw 1008;
                } else if (!v_status.isSuspension()) {
                    status = v_status;
                    if (status.isError()) {
                        continue :sw 1018;
                    } else if (status.isSuspension()) {
                        status = Status.error_cannot_return_a_suspension;
                        continue :sw 1018;
                    }
                    continue :sw 1008;
                } else if ((statusReprEql(v_status.repr, Status.suspension_short_read.repr)) and (self.state.sub_chunk_length == 0)) {
                    status = error_short_chunk;
                    continue :sw 1018;
                }
                status = v_status;
                if (status.isOk()) {
                    continue :sw 1008;
                } else if (!status.isSuspension()) {
                    continue :sw 1018;
                }
                resume_point = 9;
                continue :sw 1007;
            },
            else => unreachable,
        }
    }

    pub fn frameDirtyRect(self: *const Decoder) RectIEU32 {
        if ((self.state.magic != MAGIC_OK) and (self.state.magic != MAGIC_DISABLED)) {
            return RectIEU32{};
        }
        if (@as(u32, self.state.variant) == 1) {
            return self.buffers.vp8.frameDirtyRect();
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
        if (@as(u32, self.state.variant) == 1) {
            return self.buffers.vp8.numDecodedFrameConfigs();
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
        if (@as(u32, self.state.variant) == 1) {
            return self.buffers.vp8.numDecodedFrames();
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
        var v_status: Status = Status.ok;
        if (@as(u32, self.state.variant) == 1) {
            v_status = self.buffers.vp8.restartFrame(a_index, io_position);
            return v_status.ensureNotSuspension();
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
        var v_r: RangeIIU64 = .{};
        var v_s: RangeIIU64 = .{};
        if (@as(u32, self.state.variant) == 1) {
            return self.buffers.vp8.workbufLen();
        }
        v_r = makeRangeIiU64((@as(u64, self.state.workbuf_offset_for_transform[3])), @as(u64, self.state.workbuf_offset_for_transform[3]));
        if (@as(u32, self.state.variant) != 2) {
            v_s = self.buffers.vp8.workbufLen();
            if (v_s.isEmpty()) {
                return v_s;
            }
            v_r = makeRangeIiU64(@as(u64, @max(privRangeIiU64GetMinIncl(&v_s), privRangeIiU64GetMinIncl(&v_r))), @as(u64, @max(privRangeIiU64GetMaxIncl(&v_s), privRangeIiU64GetMaxIncl(&v_r))));
        }
        return v_r;
    }
};
