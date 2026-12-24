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
const bulkLoadHostEndian = base.bulkLoadHostEndian;
const bulkMemset = base.bulkMemset;
const bulkSaveHostEndian = base.bulkSaveHostEndian;
const byteDistance = base.byteDistance;
const emptyConstPtr = base.emptyConstPtr;
const makePixelFormat = base.makePixelFormat;
const makeRangeIiU64 = base.makeRangeIiU64;
const makeRectIeU32 = base.makeRectIeU32;
const peekU16BE = base.peekU16BE;
const peekU16LE = base.peekU16LE;
const peekU32LE = base.peekU32LE;
const peekU64BE = base.peekU64BE;
const peekU8 = base.peekU8;
const privIoReaderSet = base.privIoReaderSet;
const privSliceU8CopyFromSlice = base.privSliceU8CopyFromSlice;
const privTableU8RowU32 = base.privTableU8RowU32;
const ptrDiffU8 = base.ptrDiffU8;
const statusReprEql = base.statusReprEql;
const subsliceI = base.subsliceI;
const subsliceIJ = base.subsliceIJ;
const subsliceJ = base.subsliceJ;

pub const error_bad_dht_marker: Status = .{ .repr = "#jpeg: bad DHT marker" };
pub const error_bad_dqt_marker: Status = .{ .repr = "#jpeg: bad DQT marker" };
pub const error_bad_dri_marker: Status = .{ .repr = "#jpeg: bad DRI marker" };
pub const error_bad_sof_marker: Status = .{ .repr = "#jpeg: bad SOF marker" };
pub const error_bad_sos_marker: Status = .{ .repr = "#jpeg: bad SOS marker" };
pub const error_bad_header: Status = .{ .repr = "#jpeg: bad header" };
pub const error_bad_marker: Status = .{ .repr = "#jpeg: bad marker" };
pub const error_bad_scan_count: Status = .{ .repr = "#jpeg: bad scan count" };
pub const error_missing_huffman_table: Status = .{ .repr = "#jpeg: missing Huffman table" };
pub const error_missing_quantization_table: Status = .{ .repr = "#jpeg: missing Quantization table" };
pub const error_rejected_progressive_jpeg: Status = .{ .repr = "#jpeg: rejected progressive JPEG" };
pub const error_short_sos_bitstream: Status = .{ .repr = "#jpeg: short SOS bitstream" };
pub const error_truncated_input: Status = .{ .repr = "#jpeg: truncated input" };
pub const error_unsupported_arithmetic_coding: Status = .{ .repr = "#jpeg: unsupported arithmetic coding" };
pub const error_unsupported_color_model: Status = .{ .repr = "#jpeg: unsupported color model" };
pub const error_unsupported_fractional_sampling: Status = .{ .repr = "#jpeg: unsupported fractional sampling" };
pub const error_unsupported_hierarchical_coding: Status = .{ .repr = "#jpeg: unsupported hierarchical coding" };
pub const error_unsupported_implicit_height: Status = .{ .repr = "#jpeg: unsupported implicit height" };
pub const error_unsupported_lossless_coding: Status = .{ .repr = "#jpeg: unsupported lossless coding" };
pub const error_unsupported_marker: Status = .{ .repr = "#jpeg: unsupported marker" };
pub const error_unsupported_precision_12_bits: Status = .{ .repr = "#jpeg: unsupported precision (12 bits)" };
pub const error_unsupported_precision_16_bits: Status = .{ .repr = "#jpeg: unsupported precision (16 bits)" };
pub const error_unsupported_precision: Status = .{ .repr = "#jpeg: unsupported precision" };
pub const error_unsupported_scan_count: Status = .{ .repr = "#jpeg: unsupported scan count" };
pub const error_internal_error_inconsistent_decoder_state: Status = .{ .repr = "#jpeg: internal error: inconsistent decoder state" };
pub const DECODER_WORKBUF_LEN_MAX_INCL_WORST_CASE = 51552191232;
pub const QUIRK_REJECT_PROGRESSIVE_JPEGS = 1162824704;
pub const QUIRKS_BASE = 1162824704;
const UNZIG: [80]u8 = .{
    0,  0,  1,  8,  16, 9,  2,  3,  10, 17, 24, 32, 25, 18, 11, 4,
    5,  12, 19, 26, 33, 40, 48, 41, 34, 27, 20, 13, 6,  7,  14, 21,
    28, 35, 42, 49, 56, 57, 50, 43, 36, 29, 22, 15, 23, 30, 37, 44,
    51, 58, 59, 52, 45, 38, 31, 39, 46, 53, 60, 61, 54, 47, 55, 62,
    63, 63, 63, 63, 63, 63, 63, 63, 63, 63, 63, 63, 63, 63, 63, 63,
};
const BIAS_AND_CLAMP: [1024]u8 = .{
    128, 129, 130, 131, 132, 133, 134, 135, 136, 137, 138, 139, 140, 141, 142, 143,
    144, 145, 146, 147, 148, 149, 150, 151, 152, 153, 154, 155, 156, 157, 158, 159,
    160, 161, 162, 163, 164, 165, 166, 167, 168, 169, 170, 171, 172, 173, 174, 175,
    176, 177, 178, 179, 180, 181, 182, 183, 184, 185, 186, 187, 188, 189, 190, 191,
    192, 193, 194, 195, 196, 197, 198, 199, 200, 201, 202, 203, 204, 205, 206, 207,
    208, 209, 210, 211, 212, 213, 214, 215, 216, 217, 218, 219, 220, 221, 222, 223,
    224, 225, 226, 227, 228, 229, 230, 231, 232, 233, 234, 235, 236, 237, 238, 239,
    240, 241, 242, 243, 244, 245, 246, 247, 248, 249, 250, 251, 252, 253, 254, 255,
    255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255,
    255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255,
    255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255,
    255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255,
    255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255,
    255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255,
    255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255,
    255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255,
    255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255,
    255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255,
    255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255,
    255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255,
    255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255,
    255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255,
    255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255,
    255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255,
    255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255,
    255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255,
    255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255,
    255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255,
    255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255,
    255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255,
    255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255,
    255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255, 255,
    0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,
    0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,
    0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,
    0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,
    0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,
    0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,
    0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,
    0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,
    0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,
    0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,
    0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,
    0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,
    0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,
    0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,
    0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,
    0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,
    0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,
    0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,
    0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,
    0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,
    0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,
    0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,
    0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,
    0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,
    0,   1,   2,   3,   4,   5,   6,   7,   8,   9,   10,  11,  12,  13,  14,  15,
    16,  17,  18,  19,  20,  21,  22,  23,  24,  25,  26,  27,  28,  29,  30,  31,
    32,  33,  34,  35,  36,  37,  38,  39,  40,  41,  42,  43,  44,  45,  46,  47,
    48,  49,  50,  51,  52,  53,  54,  55,  56,  57,  58,  59,  60,  61,  62,  63,
    64,  65,  66,  67,  68,  69,  70,  71,  72,  73,  74,  75,  76,  77,  78,  79,
    80,  81,  82,  83,  84,  85,  86,  87,  88,  89,  90,  91,  92,  93,  94,  95,
    96,  97,  98,  99,  100, 101, 102, 103, 104, 105, 106, 107, 108, 109, 110, 111,
    112, 113, 114, 115, 116, 117, 118, 119, 120, 121, 122, 123, 124, 125, 126, 127,
};
const EXTEND: [16]u16 = .{ 0, 65535, 65533, 65529, 65521, 65505, 65473, 65409, 65281, 65025, 64513, 63489, 61441, 57345, 49153, 32769 };
const DEFAULT_HUFF_TABLE_DC_LUMA: [29]u8 = .{
    0, 0, 1, 5, 1, 1, 1, 1, 1, 1, 0, 0,  0,  0, 0, 0,
    0, 0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11,
};
const DEFAULT_HUFF_TABLE_DC_CHROMA: [29]u8 = .{
    1, 0, 3, 1, 1, 1, 1, 1, 1, 1, 1, 1,  0,  0, 0, 0,
    0, 0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11,
};
const DEFAULT_HUFF_TABLE_AC_LUMA: [179]u8 = .{
    16,  0,   2,   1,   3,   3,   2,   4,   3,   5,   5,   4,   4,   0,   0,   1,
    125, 1,   2,   3,   0,   4,   17,  5,   18,  33,  49,  65,  6,   19,  81,  97,
    7,   34,  113, 20,  50,  129, 145, 161, 8,   35,  66,  177, 193, 21,  82,  209,
    240, 36,  51,  98,  114, 130, 9,   10,  22,  23,  24,  25,  26,  37,  38,  39,
    40,  41,  42,  52,  53,  54,  55,  56,  57,  58,  67,  68,  69,  70,  71,  72,
    73,  74,  83,  84,  85,  86,  87,  88,  89,  90,  99,  100, 101, 102, 103, 104,
    105, 106, 115, 116, 117, 118, 119, 120, 121, 122, 131, 132, 133, 134, 135, 136,
    137, 138, 146, 147, 148, 149, 150, 151, 152, 153, 154, 162, 163, 164, 165, 166,
    167, 168, 169, 170, 178, 179, 180, 181, 182, 183, 184, 185, 186, 194, 195, 196,
    197, 198, 199, 200, 201, 202, 210, 211, 212, 213, 214, 215, 216, 217, 218, 225,
    226, 227, 228, 229, 230, 231, 232, 233, 234, 241, 242, 243, 244, 245, 246, 247,
    248, 249, 250,
};
const DEFAULT_HUFF_TABLE_AC_CHROMA: [179]u8 = .{
    17,  0,   2,   1,   2,   4,   4,   3,   4,   7,   5,   4,   4,   0,   1,   2,
    119, 0,   1,   2,   3,   17,  4,   5,   33,  49,  6,   18,  65,  81,  7,   97,
    113, 19,  34,  50,  129, 8,   20,  66,  145, 161, 177, 193, 9,   35,  51,  82,
    240, 21,  98,  114, 209, 10,  22,  36,  52,  225, 37,  241, 23,  24,  25,  26,
    38,  39,  40,  41,  42,  53,  54,  55,  56,  57,  58,  67,  68,  69,  70,  71,
    72,  73,  74,  83,  84,  85,  86,  87,  88,  89,  90,  99,  100, 101, 102, 103,
    104, 105, 106, 115, 116, 117, 118, 119, 120, 121, 122, 130, 131, 132, 133, 134,
    135, 136, 137, 138, 146, 147, 148, 149, 150, 151, 152, 153, 154, 162, 163, 164,
    165, 166, 167, 168, 169, 170, 178, 179, 180, 181, 182, 183, 184, 185, 186, 194,
    195, 196, 197, 198, 199, 200, 201, 202, 210, 211, 212, 213, 214, 215, 216, 217,
    218, 226, 227, 228, 229, 230, 231, 232, 233, 234, 242, 243, 244, 245, 246, 247,
    248, 249, 250,
};

pub const Decoder = struct {
    state: struct {
        call_load_mcu_blocks_for_single_component: *const @TypeOf(loadMcuBlocksForSingleComponentDefault) = loadMcuBlocksForSingleComponentDefault,
        call_decode_mcu: *const @TypeOf(decodeMcuDefault) = decodeMcuDefault,
        magic: u32 = 0,
        active_coroutine: u32 = 0,
        width: u32 = 0,
        height: u32 = 0,
        width_in_mcus: u32 = 0,
        height_in_mcus: u32 = 0,
        call_sequence: u8 = 0,
        test_only_interrupt_decode_mcu: bool = false,
        is_jfif: bool = false,
        is_adobe: u8 = 0,
        ycc_model: u8 = 0,
        sof_marker: u8 = 0,
        next_restart_marker: u8 = 0,
        max_incl_components_h: u8 = 0,
        max_incl_components_v: u8 = 0,
        num_components: u32 = 0,
        components_c: [4]u8 = @splat(0),
        components_h: [4]u8 = @splat(0),
        components_v: [4]u8 = @splat(0),
        components_tq: [4]u8 = @splat(0),
        components_workbuf_widths: [4]u32 = @splat(0),
        components_workbuf_heights: [4]u32 = @splat(0),
        components_workbuf_offsets: [9]u64 = @splat(0),
        scan_count: u32 = 0,
        scan_num_components: u32 = 0,
        scan_comps_cselector: [4]u8 = @splat(0),
        scan_comps_td: [4]u8 = @splat(0),
        scan_comps_ta: [4]u8 = @splat(0),
        scan_ss: u8 = 0,
        scan_se: u8 = 0,
        scan_ah: u8 = 0,
        scan_al: u8 = 0,
        scan_width_in_mcus: u32 = 0,
        scan_height_in_mcus: u32 = 0,
        scan_comps_bx_offset: [16]u8 = @splat(0),
        scan_comps_by_offset: [16]u8 = @splat(0),
        mcu_num_blocks: u32 = 0,
        mcu_current_block: u32 = 0,
        mcu_zig_index: u32 = 0,
        mcu_blocks_sselector: [16]u8 = @splat(0),
        mcu_blocks_offset: [10]u64 = @splat(0),
        mcu_blocks_mx_mul: [10]u32 = @splat(0),
        mcu_blocks_my_mul: [10]u32 = @splat(0),
        mcu_blocks_dc_hselector: [10]u8 = @splat(0),
        mcu_blocks_ac_hselector: [10]u8 = @splat(0),
        mcu_previous_dc_values: [4]u16 = @splat(0),
        block_smoothing_lowest_scan_al: [4][10]u8 = @splat(@splat(0)),
        block_smoothing_dc_values: [5][5]u16 = @splat(@splat(0)),
        block_smoothing_mx_max_incl: u32 = 0,
        block_smoothing_my_max_incl: u32 = 0,
        restart_interval: u16 = 0,
        saved_restart_interval: u16 = 0,
        restarts_remaining: u16 = 0,
        eob_run: u16 = 0,
        frame_config_io_position: u64 = 0,
        payload_length: u32 = 0,
        seen_dqt: [4]bool = std.mem.zeroes([4]bool),
        saved_seen_dqt: [4]bool = std.mem.zeroes([4]bool),
        seen_dht: [8]bool = std.mem.zeroes([8]bool),
        bitstream_bits: u64 = 0,
        bitstream_n_bits: u32 = 0,
        bitstream_ri: u32 = 0,
        bitstream_wi: u32 = 0,
        bitstream_is_closed: bool = false,
        expect_multiple_scans: bool = false,
        use_lower_quality: bool = false,
        reject_progressive_jpegs: bool = false,
        swizzle_immediately: bool = false,
        swizzle_immediately_status: Status = .{},
        swizzle_immediately_b_offsets: [10]u32 = @splat(0),
        swizzle_immediately_c_offsets: [5]u32 = @splat(0),
        bitstream_padding: u32 = 0,
        quant_tables: [4][64]u16 = @splat(@splat(0)),
        saved_quant_tables: [4][64]u16 = @splat(@splat(0)),
        huff_tables_symbols: [8][256]u8 = @splat(@splat(0)),
        huff_tables_slow: [8][16]u32 = @splat(@splat(0)),
        huff_tables_fast: [8][256]u16 = @splat(@splat(0)),
        swizzler: PixelSwizzler = .{},
        p_decode_image_config: u32 = 0,
        p_do_decode_image_config: u32 = 0,
        p_decode_dqt: u32 = 0,
        p_decode_dri: u32 = 0,
        p_decode_appn: u32 = 0,
        p_decode_sof: u32 = 0,
        p_decode_frame_config: u32 = 0,
        p_do_decode_frame_config: u32 = 0,
        p_decode_frame: u32 = 0,
        p_do_decode_frame: u32 = 0,
        p_decode_dht: u32 = 0,
        p_decode_sos: u32 = 0,
        p_prepare_scan: u32 = 0,
        p_skip_past_the_next_restart_marker: u32 = 0,
    } = .{},
    buffers: struct {
        bitstream_buffer: [2048]u8 = @splat(0),
        mcu_blocks: [10][64]u16 = @splat(@splat(0)),
        swizzle_immediately_buffer: [640]u8 = @splat(0),
        swizzle_ycck_scratch_buffer_2k: [2048]u8 = @splat(0),
        dht_temp_counts: [16]u8 = @splat(0),
        dht_temp_bit_lengths: [256]u8 = @splat(0),
        dht_temp_bit_strings: [256]u16 = @splat(0),
        dst_palette: [1024]u8 = @splat(0),
        s_do_decode_image_config: struct {
            v_marker: u8 = 0,
            scratch: u64 = 0,
        } = .{},
        s_decode_dqt: struct {
            v_q: u8 = 0,
            i: u32 = 0,
        } = .{},
        s_decode_dri: struct {
            scratch: u64 = 0,
        } = .{},
        s_decode_appn: struct {
            scratch: u64 = 0,
        } = .{},
        s_decode_sof: struct {
            i: u32 = 0,
            scratch: u64 = 0,
        } = .{},
        s_do_decode_frame: struct {
            v_marker: u8 = 0,
            scratch: u64 = 0,
        } = .{},
        s_decode_dht: struct {
            v_tc4_th: u8 = 0,
            v_total_count: u32 = 0,
            i: u32 = 0,
        } = .{},
        s_decode_sos: struct {
            v_my: u32 = 0,
            v_mx: u32 = 0,
        } = .{},
        s_prepare_scan: struct {
            i: u32 = 0,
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
        self.state.call_load_mcu_blocks_for_single_component = loadMcuBlocksForSingleComponentDefault;
        self.state.call_decode_mcu = decodeMcuDefault;
        self.state.magic = MAGIC_OK;
        return Status.ok;
    }

    fn decodeIdct(self: *Decoder, dst_buffer: []u8, dst_stride: u64, q: u32) void {
        self.decodeIdctDefault(dst_buffer, dst_stride, q);
        return;
    }

    fn decodeIdctDefault(self: *Decoder, arg_dst_buffer: []u8, dst_stride: u64, q: u32) void {
        var dst_buffer: []u8 = arg_dst_buffer;
        var bq0: u32 = 0;
        var bq2: u32 = 0;
        var bq4: u32 = 0;
        var bq6: u32 = 0;
        var ca: u32 = 0;
        var cb2: u32 = 0;
        var cb6: u32 = 0;
        var ccp: u32 = 0;
        var ccm: u32 = 0;
        var cd0: u32 = 0;
        var cd1: u32 = 0;
        var cd2: u32 = 0;
        var cd3: u32 = 0;
        var bq1: u32 = 0;
        var bq3: u32 = 0;
        var bq5: u32 = 0;
        var bq7: u32 = 0;
        var ci51: u32 = 0;
        var ci53: u32 = 0;
        var ci71: u32 = 0;
        var ci73: u32 = 0;
        var cj: u32 = 0;
        var ck1: u32 = 0;
        var ck3: u32 = 0;
        var ck5: u32 = 0;
        var ck7: u32 = 0;
        var cl51: u32 = 0;
        var cl73: u32 = 0;
        var in0: u32 = 0;
        var in2: u32 = 0;
        var in4: u32 = 0;
        var in6: u32 = 0;
        var ra: u32 = 0;
        var rb2: u32 = 0;
        var rb6: u32 = 0;
        var rcp: u32 = 0;
        var rcm: u32 = 0;
        var rd0: u32 = 0;
        var rd1: u32 = 0;
        var rd2: u32 = 0;
        var rd3: u32 = 0;
        var in1: u32 = 0;
        var in3: u32 = 0;
        var in5: u32 = 0;
        var in7: u32 = 0;
        var ri51: u32 = 0;
        var ri53: u32 = 0;
        var ri71: u32 = 0;
        var ri73: u32 = 0;
        var rj: u32 = 0;
        var rk1: u32 = 0;
        var rk3: u32 = 0;
        var rk5: u32 = 0;
        var rk7: u32 = 0;
        var rl51: u32 = 0;
        var rl73: u32 = 0;
        var intermediate: [64]u32 = @splat(0);
        if (8 > dst_stride) {
            return;
        }
        if (0 == @as(u32, @bitCast((((((@as(i32, self.buffers.mcu_blocks[0][8]) | @as(i32, self.buffers.mcu_blocks[0][16])) | @as(i32, self.buffers.mcu_blocks[0][24])) | @as(i32, self.buffers.mcu_blocks[0][32])) | @as(i32, self.buffers.mcu_blocks[0][40])) | @as(i32, self.buffers.mcu_blocks[0][48])) | @as(i32, self.buffers.mcu_blocks[0][56])))) {
            intermediate[0] = ((@as(u32, @bitCast(@as(i32, @as(i16, @bitCast(self.buffers.mcu_blocks[0][0])))))) *% (@as(u32, self.state.quant_tables[@intCast(q)][0]))) << 2;
            intermediate[8] = intermediate[0];
            intermediate[16] = intermediate[0];
            intermediate[24] = intermediate[0];
            intermediate[32] = intermediate[0];
            intermediate[40] = intermediate[0];
            intermediate[48] = intermediate[0];
            intermediate[56] = intermediate[0];
        } else {
            bq2 = (@as(u32, @bitCast(@as(i32, @as(i16, @bitCast(self.buffers.mcu_blocks[0][16])))))) *% (@as(u32, self.state.quant_tables[@intCast(q)][16]));
            bq6 = (@as(u32, @bitCast(@as(i32, @as(i16, @bitCast(self.buffers.mcu_blocks[0][48])))))) *% (@as(u32, self.state.quant_tables[@intCast(q)][48]));
            ca = (bq2 +% bq6) *% 4433;
            cb2 = ca +% (bq2 *% 6270);
            cb6 = ca -% (bq6 *% 15137);
            bq0 = (@as(u32, @bitCast(@as(i32, @as(i16, @bitCast(self.buffers.mcu_blocks[0][0])))))) *% (@as(u32, self.state.quant_tables[@intCast(q)][0]));
            bq4 = (@as(u32, @bitCast(@as(i32, @as(i16, @bitCast(self.buffers.mcu_blocks[0][32])))))) *% (@as(u32, self.state.quant_tables[@intCast(q)][32]));
            ccp = (bq0 +% bq4) << 13;
            ccm = (bq0 -% bq4) << 13;
            cd0 = ccp +% cb2;
            cd1 = ccm +% cb6;
            cd2 = ccm -% cb6;
            cd3 = ccp -% cb2;
            bq1 = (@as(u32, @bitCast(@as(i32, @as(i16, @bitCast(self.buffers.mcu_blocks[0][8])))))) *% (@as(u32, self.state.quant_tables[@intCast(q)][8]));
            bq3 = (@as(u32, @bitCast(@as(i32, @as(i16, @bitCast(self.buffers.mcu_blocks[0][24])))))) *% (@as(u32, self.state.quant_tables[@intCast(q)][24]));
            bq5 = (@as(u32, @bitCast(@as(i32, @as(i16, @bitCast(self.buffers.mcu_blocks[0][40])))))) *% (@as(u32, self.state.quant_tables[@intCast(q)][40]));
            bq7 = (@as(u32, @bitCast(@as(i32, @as(i16, @bitCast(self.buffers.mcu_blocks[0][56])))))) *% (@as(u32, self.state.quant_tables[@intCast(q)][56]));
            ci51 = bq5 +% bq1;
            ci53 = bq5 +% bq3;
            ci71 = bq7 +% bq1;
            ci73 = bq7 +% bq3;
            cj = (ci73 +% ci51) *% 9633;
            ck1 = bq1 *% 12299;
            ck3 = bq3 *% 25172;
            ck5 = bq5 *% 16819;
            ck7 = bq7 *% 2446;
            ci51 *%= 4294964100;
            ci53 *%= 4294946301;
            ci71 *%= 4294959923;
            ci73 *%= 4294951227;
            cl51 = ci51 +% cj;
            cl73 = ci73 +% cj;
            ck1 +%= ci71 +% cl51;
            ck3 +%= ci53 +% cl73;
            ck5 +%= ci53 +% cl51;
            ck7 +%= ci71 +% cl73;
            intermediate[0] = @as(u32, @bitCast((@as(i32, @bitCast((cd0 +% ck1) +% 1024))) >> 11));
            intermediate[56] = @as(u32, @bitCast((@as(i32, @bitCast((cd0 -% ck1) +% 1024))) >> 11));
            intermediate[8] = @as(u32, @bitCast((@as(i32, @bitCast((cd1 +% ck3) +% 1024))) >> 11));
            intermediate[48] = @as(u32, @bitCast((@as(i32, @bitCast((cd1 -% ck3) +% 1024))) >> 11));
            intermediate[16] = @as(u32, @bitCast((@as(i32, @bitCast((cd2 +% ck5) +% 1024))) >> 11));
            intermediate[40] = @as(u32, @bitCast((@as(i32, @bitCast((cd2 -% ck5) +% 1024))) >> 11));
            intermediate[24] = @as(u32, @bitCast((@as(i32, @bitCast((cd3 +% ck7) +% 1024))) >> 11));
            intermediate[32] = @as(u32, @bitCast((@as(i32, @bitCast((cd3 -% ck7) +% 1024))) >> 11));
        }
        if (0 == @as(u32, @bitCast((((((@as(i32, self.buffers.mcu_blocks[0][9]) | @as(i32, self.buffers.mcu_blocks[0][17])) | @as(i32, self.buffers.mcu_blocks[0][25])) | @as(i32, self.buffers.mcu_blocks[0][33])) | @as(i32, self.buffers.mcu_blocks[0][41])) | @as(i32, self.buffers.mcu_blocks[0][49])) | @as(i32, self.buffers.mcu_blocks[0][57])))) {
            intermediate[1] = ((@as(u32, @bitCast(@as(i32, @as(i16, @bitCast(self.buffers.mcu_blocks[0][1])))))) *% (@as(u32, self.state.quant_tables[@intCast(q)][1]))) << 2;
            intermediate[9] = intermediate[1];
            intermediate[17] = intermediate[1];
            intermediate[25] = intermediate[1];
            intermediate[33] = intermediate[1];
            intermediate[41] = intermediate[1];
            intermediate[49] = intermediate[1];
            intermediate[57] = intermediate[1];
        } else {
            bq2 = (@as(u32, @bitCast(@as(i32, @as(i16, @bitCast(self.buffers.mcu_blocks[0][17])))))) *% (@as(u32, self.state.quant_tables[@intCast(q)][17]));
            bq6 = (@as(u32, @bitCast(@as(i32, @as(i16, @bitCast(self.buffers.mcu_blocks[0][49])))))) *% (@as(u32, self.state.quant_tables[@intCast(q)][49]));
            ca = (bq2 +% bq6) *% 4433;
            cb2 = ca +% (bq2 *% 6270);
            cb6 = ca -% (bq6 *% 15137);
            bq0 = (@as(u32, @bitCast(@as(i32, @as(i16, @bitCast(self.buffers.mcu_blocks[0][1])))))) *% (@as(u32, self.state.quant_tables[@intCast(q)][1]));
            bq4 = (@as(u32, @bitCast(@as(i32, @as(i16, @bitCast(self.buffers.mcu_blocks[0][33])))))) *% (@as(u32, self.state.quant_tables[@intCast(q)][33]));
            ccp = (bq0 +% bq4) << 13;
            ccm = (bq0 -% bq4) << 13;
            cd0 = ccp +% cb2;
            cd1 = ccm +% cb6;
            cd2 = ccm -% cb6;
            cd3 = ccp -% cb2;
            bq1 = (@as(u32, @bitCast(@as(i32, @as(i16, @bitCast(self.buffers.mcu_blocks[0][9])))))) *% (@as(u32, self.state.quant_tables[@intCast(q)][9]));
            bq3 = (@as(u32, @bitCast(@as(i32, @as(i16, @bitCast(self.buffers.mcu_blocks[0][25])))))) *% (@as(u32, self.state.quant_tables[@intCast(q)][25]));
            bq5 = (@as(u32, @bitCast(@as(i32, @as(i16, @bitCast(self.buffers.mcu_blocks[0][41])))))) *% (@as(u32, self.state.quant_tables[@intCast(q)][41]));
            bq7 = (@as(u32, @bitCast(@as(i32, @as(i16, @bitCast(self.buffers.mcu_blocks[0][57])))))) *% (@as(u32, self.state.quant_tables[@intCast(q)][57]));
            ci51 = bq5 +% bq1;
            ci53 = bq5 +% bq3;
            ci71 = bq7 +% bq1;
            ci73 = bq7 +% bq3;
            cj = (ci73 +% ci51) *% 9633;
            ck1 = bq1 *% 12299;
            ck3 = bq3 *% 25172;
            ck5 = bq5 *% 16819;
            ck7 = bq7 *% 2446;
            ci51 *%= 4294964100;
            ci53 *%= 4294946301;
            ci71 *%= 4294959923;
            ci73 *%= 4294951227;
            cl51 = ci51 +% cj;
            cl73 = ci73 +% cj;
            ck1 +%= ci71 +% cl51;
            ck3 +%= ci53 +% cl73;
            ck5 +%= ci53 +% cl51;
            ck7 +%= ci71 +% cl73;
            intermediate[1] = @as(u32, @bitCast((@as(i32, @bitCast((cd0 +% ck1) +% 1024))) >> 11));
            intermediate[57] = @as(u32, @bitCast((@as(i32, @bitCast((cd0 -% ck1) +% 1024))) >> 11));
            intermediate[9] = @as(u32, @bitCast((@as(i32, @bitCast((cd1 +% ck3) +% 1024))) >> 11));
            intermediate[49] = @as(u32, @bitCast((@as(i32, @bitCast((cd1 -% ck3) +% 1024))) >> 11));
            intermediate[17] = @as(u32, @bitCast((@as(i32, @bitCast((cd2 +% ck5) +% 1024))) >> 11));
            intermediate[41] = @as(u32, @bitCast((@as(i32, @bitCast((cd2 -% ck5) +% 1024))) >> 11));
            intermediate[25] = @as(u32, @bitCast((@as(i32, @bitCast((cd3 +% ck7) +% 1024))) >> 11));
            intermediate[33] = @as(u32, @bitCast((@as(i32, @bitCast((cd3 -% ck7) +% 1024))) >> 11));
        }
        if (0 == @as(u32, @bitCast((((((@as(i32, self.buffers.mcu_blocks[0][10]) | @as(i32, self.buffers.mcu_blocks[0][18])) | @as(i32, self.buffers.mcu_blocks[0][26])) | @as(i32, self.buffers.mcu_blocks[0][34])) | @as(i32, self.buffers.mcu_blocks[0][42])) | @as(i32, self.buffers.mcu_blocks[0][50])) | @as(i32, self.buffers.mcu_blocks[0][58])))) {
            intermediate[2] = ((@as(u32, @bitCast(@as(i32, @as(i16, @bitCast(self.buffers.mcu_blocks[0][2])))))) *% (@as(u32, self.state.quant_tables[@intCast(q)][2]))) << 2;
            intermediate[10] = intermediate[2];
            intermediate[18] = intermediate[2];
            intermediate[26] = intermediate[2];
            intermediate[34] = intermediate[2];
            intermediate[42] = intermediate[2];
            intermediate[50] = intermediate[2];
            intermediate[58] = intermediate[2];
        } else {
            bq2 = (@as(u32, @bitCast(@as(i32, @as(i16, @bitCast(self.buffers.mcu_blocks[0][18])))))) *% (@as(u32, self.state.quant_tables[@intCast(q)][18]));
            bq6 = (@as(u32, @bitCast(@as(i32, @as(i16, @bitCast(self.buffers.mcu_blocks[0][50])))))) *% (@as(u32, self.state.quant_tables[@intCast(q)][50]));
            ca = (bq2 +% bq6) *% 4433;
            cb2 = ca +% (bq2 *% 6270);
            cb6 = ca -% (bq6 *% 15137);
            bq0 = (@as(u32, @bitCast(@as(i32, @as(i16, @bitCast(self.buffers.mcu_blocks[0][2])))))) *% (@as(u32, self.state.quant_tables[@intCast(q)][2]));
            bq4 = (@as(u32, @bitCast(@as(i32, @as(i16, @bitCast(self.buffers.mcu_blocks[0][34])))))) *% (@as(u32, self.state.quant_tables[@intCast(q)][34]));
            ccp = (bq0 +% bq4) << 13;
            ccm = (bq0 -% bq4) << 13;
            cd0 = ccp +% cb2;
            cd1 = ccm +% cb6;
            cd2 = ccm -% cb6;
            cd3 = ccp -% cb2;
            bq1 = (@as(u32, @bitCast(@as(i32, @as(i16, @bitCast(self.buffers.mcu_blocks[0][10])))))) *% (@as(u32, self.state.quant_tables[@intCast(q)][10]));
            bq3 = (@as(u32, @bitCast(@as(i32, @as(i16, @bitCast(self.buffers.mcu_blocks[0][26])))))) *% (@as(u32, self.state.quant_tables[@intCast(q)][26]));
            bq5 = (@as(u32, @bitCast(@as(i32, @as(i16, @bitCast(self.buffers.mcu_blocks[0][42])))))) *% (@as(u32, self.state.quant_tables[@intCast(q)][42]));
            bq7 = (@as(u32, @bitCast(@as(i32, @as(i16, @bitCast(self.buffers.mcu_blocks[0][58])))))) *% (@as(u32, self.state.quant_tables[@intCast(q)][58]));
            ci51 = bq5 +% bq1;
            ci53 = bq5 +% bq3;
            ci71 = bq7 +% bq1;
            ci73 = bq7 +% bq3;
            cj = (ci73 +% ci51) *% 9633;
            ck1 = bq1 *% 12299;
            ck3 = bq3 *% 25172;
            ck5 = bq5 *% 16819;
            ck7 = bq7 *% 2446;
            ci51 *%= 4294964100;
            ci53 *%= 4294946301;
            ci71 *%= 4294959923;
            ci73 *%= 4294951227;
            cl51 = ci51 +% cj;
            cl73 = ci73 +% cj;
            ck1 +%= ci71 +% cl51;
            ck3 +%= ci53 +% cl73;
            ck5 +%= ci53 +% cl51;
            ck7 +%= ci71 +% cl73;
            intermediate[2] = @as(u32, @bitCast((@as(i32, @bitCast((cd0 +% ck1) +% 1024))) >> 11));
            intermediate[58] = @as(u32, @bitCast((@as(i32, @bitCast((cd0 -% ck1) +% 1024))) >> 11));
            intermediate[10] = @as(u32, @bitCast((@as(i32, @bitCast((cd1 +% ck3) +% 1024))) >> 11));
            intermediate[50] = @as(u32, @bitCast((@as(i32, @bitCast((cd1 -% ck3) +% 1024))) >> 11));
            intermediate[18] = @as(u32, @bitCast((@as(i32, @bitCast((cd2 +% ck5) +% 1024))) >> 11));
            intermediate[42] = @as(u32, @bitCast((@as(i32, @bitCast((cd2 -% ck5) +% 1024))) >> 11));
            intermediate[26] = @as(u32, @bitCast((@as(i32, @bitCast((cd3 +% ck7) +% 1024))) >> 11));
            intermediate[34] = @as(u32, @bitCast((@as(i32, @bitCast((cd3 -% ck7) +% 1024))) >> 11));
        }
        if (0 == @as(u32, @bitCast((((((@as(i32, self.buffers.mcu_blocks[0][11]) | @as(i32, self.buffers.mcu_blocks[0][19])) | @as(i32, self.buffers.mcu_blocks[0][27])) | @as(i32, self.buffers.mcu_blocks[0][35])) | @as(i32, self.buffers.mcu_blocks[0][43])) | @as(i32, self.buffers.mcu_blocks[0][51])) | @as(i32, self.buffers.mcu_blocks[0][59])))) {
            intermediate[3] = ((@as(u32, @bitCast(@as(i32, @as(i16, @bitCast(self.buffers.mcu_blocks[0][3])))))) *% (@as(u32, self.state.quant_tables[@intCast(q)][3]))) << 2;
            intermediate[11] = intermediate[3];
            intermediate[19] = intermediate[3];
            intermediate[27] = intermediate[3];
            intermediate[35] = intermediate[3];
            intermediate[43] = intermediate[3];
            intermediate[51] = intermediate[3];
            intermediate[59] = intermediate[3];
        } else {
            bq2 = (@as(u32, @bitCast(@as(i32, @as(i16, @bitCast(self.buffers.mcu_blocks[0][19])))))) *% (@as(u32, self.state.quant_tables[@intCast(q)][19]));
            bq6 = (@as(u32, @bitCast(@as(i32, @as(i16, @bitCast(self.buffers.mcu_blocks[0][51])))))) *% (@as(u32, self.state.quant_tables[@intCast(q)][51]));
            ca = (bq2 +% bq6) *% 4433;
            cb2 = ca +% (bq2 *% 6270);
            cb6 = ca -% (bq6 *% 15137);
            bq0 = (@as(u32, @bitCast(@as(i32, @as(i16, @bitCast(self.buffers.mcu_blocks[0][3])))))) *% (@as(u32, self.state.quant_tables[@intCast(q)][3]));
            bq4 = (@as(u32, @bitCast(@as(i32, @as(i16, @bitCast(self.buffers.mcu_blocks[0][35])))))) *% (@as(u32, self.state.quant_tables[@intCast(q)][35]));
            ccp = (bq0 +% bq4) << 13;
            ccm = (bq0 -% bq4) << 13;
            cd0 = ccp +% cb2;
            cd1 = ccm +% cb6;
            cd2 = ccm -% cb6;
            cd3 = ccp -% cb2;
            bq1 = (@as(u32, @bitCast(@as(i32, @as(i16, @bitCast(self.buffers.mcu_blocks[0][11])))))) *% (@as(u32, self.state.quant_tables[@intCast(q)][11]));
            bq3 = (@as(u32, @bitCast(@as(i32, @as(i16, @bitCast(self.buffers.mcu_blocks[0][27])))))) *% (@as(u32, self.state.quant_tables[@intCast(q)][27]));
            bq5 = (@as(u32, @bitCast(@as(i32, @as(i16, @bitCast(self.buffers.mcu_blocks[0][43])))))) *% (@as(u32, self.state.quant_tables[@intCast(q)][43]));
            bq7 = (@as(u32, @bitCast(@as(i32, @as(i16, @bitCast(self.buffers.mcu_blocks[0][59])))))) *% (@as(u32, self.state.quant_tables[@intCast(q)][59]));
            ci51 = bq5 +% bq1;
            ci53 = bq5 +% bq3;
            ci71 = bq7 +% bq1;
            ci73 = bq7 +% bq3;
            cj = (ci73 +% ci51) *% 9633;
            ck1 = bq1 *% 12299;
            ck3 = bq3 *% 25172;
            ck5 = bq5 *% 16819;
            ck7 = bq7 *% 2446;
            ci51 *%= 4294964100;
            ci53 *%= 4294946301;
            ci71 *%= 4294959923;
            ci73 *%= 4294951227;
            cl51 = ci51 +% cj;
            cl73 = ci73 +% cj;
            ck1 +%= ci71 +% cl51;
            ck3 +%= ci53 +% cl73;
            ck5 +%= ci53 +% cl51;
            ck7 +%= ci71 +% cl73;
            intermediate[3] = @as(u32, @bitCast((@as(i32, @bitCast((cd0 +% ck1) +% 1024))) >> 11));
            intermediate[59] = @as(u32, @bitCast((@as(i32, @bitCast((cd0 -% ck1) +% 1024))) >> 11));
            intermediate[11] = @as(u32, @bitCast((@as(i32, @bitCast((cd1 +% ck3) +% 1024))) >> 11));
            intermediate[51] = @as(u32, @bitCast((@as(i32, @bitCast((cd1 -% ck3) +% 1024))) >> 11));
            intermediate[19] = @as(u32, @bitCast((@as(i32, @bitCast((cd2 +% ck5) +% 1024))) >> 11));
            intermediate[43] = @as(u32, @bitCast((@as(i32, @bitCast((cd2 -% ck5) +% 1024))) >> 11));
            intermediate[27] = @as(u32, @bitCast((@as(i32, @bitCast((cd3 +% ck7) +% 1024))) >> 11));
            intermediate[35] = @as(u32, @bitCast((@as(i32, @bitCast((cd3 -% ck7) +% 1024))) >> 11));
        }
        if (0 == @as(u32, @bitCast((((((@as(i32, self.buffers.mcu_blocks[0][12]) | @as(i32, self.buffers.mcu_blocks[0][20])) | @as(i32, self.buffers.mcu_blocks[0][28])) | @as(i32, self.buffers.mcu_blocks[0][36])) | @as(i32, self.buffers.mcu_blocks[0][44])) | @as(i32, self.buffers.mcu_blocks[0][52])) | @as(i32, self.buffers.mcu_blocks[0][60])))) {
            intermediate[4] = ((@as(u32, @bitCast(@as(i32, @as(i16, @bitCast(self.buffers.mcu_blocks[0][4])))))) *% (@as(u32, self.state.quant_tables[@intCast(q)][4]))) << 2;
            intermediate[12] = intermediate[4];
            intermediate[20] = intermediate[4];
            intermediate[28] = intermediate[4];
            intermediate[36] = intermediate[4];
            intermediate[44] = intermediate[4];
            intermediate[52] = intermediate[4];
            intermediate[60] = intermediate[4];
        } else {
            bq2 = (@as(u32, @bitCast(@as(i32, @as(i16, @bitCast(self.buffers.mcu_blocks[0][20])))))) *% (@as(u32, self.state.quant_tables[@intCast(q)][20]));
            bq6 = (@as(u32, @bitCast(@as(i32, @as(i16, @bitCast(self.buffers.mcu_blocks[0][52])))))) *% (@as(u32, self.state.quant_tables[@intCast(q)][52]));
            ca = (bq2 +% bq6) *% 4433;
            cb2 = ca +% (bq2 *% 6270);
            cb6 = ca -% (bq6 *% 15137);
            bq0 = (@as(u32, @bitCast(@as(i32, @as(i16, @bitCast(self.buffers.mcu_blocks[0][4])))))) *% (@as(u32, self.state.quant_tables[@intCast(q)][4]));
            bq4 = (@as(u32, @bitCast(@as(i32, @as(i16, @bitCast(self.buffers.mcu_blocks[0][36])))))) *% (@as(u32, self.state.quant_tables[@intCast(q)][36]));
            ccp = (bq0 +% bq4) << 13;
            ccm = (bq0 -% bq4) << 13;
            cd0 = ccp +% cb2;
            cd1 = ccm +% cb6;
            cd2 = ccm -% cb6;
            cd3 = ccp -% cb2;
            bq1 = (@as(u32, @bitCast(@as(i32, @as(i16, @bitCast(self.buffers.mcu_blocks[0][12])))))) *% (@as(u32, self.state.quant_tables[@intCast(q)][12]));
            bq3 = (@as(u32, @bitCast(@as(i32, @as(i16, @bitCast(self.buffers.mcu_blocks[0][28])))))) *% (@as(u32, self.state.quant_tables[@intCast(q)][28]));
            bq5 = (@as(u32, @bitCast(@as(i32, @as(i16, @bitCast(self.buffers.mcu_blocks[0][44])))))) *% (@as(u32, self.state.quant_tables[@intCast(q)][44]));
            bq7 = (@as(u32, @bitCast(@as(i32, @as(i16, @bitCast(self.buffers.mcu_blocks[0][60])))))) *% (@as(u32, self.state.quant_tables[@intCast(q)][60]));
            ci51 = bq5 +% bq1;
            ci53 = bq5 +% bq3;
            ci71 = bq7 +% bq1;
            ci73 = bq7 +% bq3;
            cj = (ci73 +% ci51) *% 9633;
            ck1 = bq1 *% 12299;
            ck3 = bq3 *% 25172;
            ck5 = bq5 *% 16819;
            ck7 = bq7 *% 2446;
            ci51 *%= 4294964100;
            ci53 *%= 4294946301;
            ci71 *%= 4294959923;
            ci73 *%= 4294951227;
            cl51 = ci51 +% cj;
            cl73 = ci73 +% cj;
            ck1 +%= ci71 +% cl51;
            ck3 +%= ci53 +% cl73;
            ck5 +%= ci53 +% cl51;
            ck7 +%= ci71 +% cl73;
            intermediate[4] = @as(u32, @bitCast((@as(i32, @bitCast((cd0 +% ck1) +% 1024))) >> 11));
            intermediate[60] = @as(u32, @bitCast((@as(i32, @bitCast((cd0 -% ck1) +% 1024))) >> 11));
            intermediate[12] = @as(u32, @bitCast((@as(i32, @bitCast((cd1 +% ck3) +% 1024))) >> 11));
            intermediate[52] = @as(u32, @bitCast((@as(i32, @bitCast((cd1 -% ck3) +% 1024))) >> 11));
            intermediate[20] = @as(u32, @bitCast((@as(i32, @bitCast((cd2 +% ck5) +% 1024))) >> 11));
            intermediate[44] = @as(u32, @bitCast((@as(i32, @bitCast((cd2 -% ck5) +% 1024))) >> 11));
            intermediate[28] = @as(u32, @bitCast((@as(i32, @bitCast((cd3 +% ck7) +% 1024))) >> 11));
            intermediate[36] = @as(u32, @bitCast((@as(i32, @bitCast((cd3 -% ck7) +% 1024))) >> 11));
        }
        if (0 == @as(u32, @bitCast((((((@as(i32, self.buffers.mcu_blocks[0][13]) | @as(i32, self.buffers.mcu_blocks[0][21])) | @as(i32, self.buffers.mcu_blocks[0][29])) | @as(i32, self.buffers.mcu_blocks[0][37])) | @as(i32, self.buffers.mcu_blocks[0][45])) | @as(i32, self.buffers.mcu_blocks[0][53])) | @as(i32, self.buffers.mcu_blocks[0][61])))) {
            intermediate[5] = ((@as(u32, @bitCast(@as(i32, @as(i16, @bitCast(self.buffers.mcu_blocks[0][5])))))) *% (@as(u32, self.state.quant_tables[@intCast(q)][5]))) << 2;
            intermediate[13] = intermediate[5];
            intermediate[21] = intermediate[5];
            intermediate[29] = intermediate[5];
            intermediate[37] = intermediate[5];
            intermediate[45] = intermediate[5];
            intermediate[53] = intermediate[5];
            intermediate[61] = intermediate[5];
        } else {
            bq2 = (@as(u32, @bitCast(@as(i32, @as(i16, @bitCast(self.buffers.mcu_blocks[0][21])))))) *% (@as(u32, self.state.quant_tables[@intCast(q)][21]));
            bq6 = (@as(u32, @bitCast(@as(i32, @as(i16, @bitCast(self.buffers.mcu_blocks[0][53])))))) *% (@as(u32, self.state.quant_tables[@intCast(q)][53]));
            ca = (bq2 +% bq6) *% 4433;
            cb2 = ca +% (bq2 *% 6270);
            cb6 = ca -% (bq6 *% 15137);
            bq0 = (@as(u32, @bitCast(@as(i32, @as(i16, @bitCast(self.buffers.mcu_blocks[0][5])))))) *% (@as(u32, self.state.quant_tables[@intCast(q)][5]));
            bq4 = (@as(u32, @bitCast(@as(i32, @as(i16, @bitCast(self.buffers.mcu_blocks[0][37])))))) *% (@as(u32, self.state.quant_tables[@intCast(q)][37]));
            ccp = (bq0 +% bq4) << 13;
            ccm = (bq0 -% bq4) << 13;
            cd0 = ccp +% cb2;
            cd1 = ccm +% cb6;
            cd2 = ccm -% cb6;
            cd3 = ccp -% cb2;
            bq1 = (@as(u32, @bitCast(@as(i32, @as(i16, @bitCast(self.buffers.mcu_blocks[0][13])))))) *% (@as(u32, self.state.quant_tables[@intCast(q)][13]));
            bq3 = (@as(u32, @bitCast(@as(i32, @as(i16, @bitCast(self.buffers.mcu_blocks[0][29])))))) *% (@as(u32, self.state.quant_tables[@intCast(q)][29]));
            bq5 = (@as(u32, @bitCast(@as(i32, @as(i16, @bitCast(self.buffers.mcu_blocks[0][45])))))) *% (@as(u32, self.state.quant_tables[@intCast(q)][45]));
            bq7 = (@as(u32, @bitCast(@as(i32, @as(i16, @bitCast(self.buffers.mcu_blocks[0][61])))))) *% (@as(u32, self.state.quant_tables[@intCast(q)][61]));
            ci51 = bq5 +% bq1;
            ci53 = bq5 +% bq3;
            ci71 = bq7 +% bq1;
            ci73 = bq7 +% bq3;
            cj = (ci73 +% ci51) *% 9633;
            ck1 = bq1 *% 12299;
            ck3 = bq3 *% 25172;
            ck5 = bq5 *% 16819;
            ck7 = bq7 *% 2446;
            ci51 *%= 4294964100;
            ci53 *%= 4294946301;
            ci71 *%= 4294959923;
            ci73 *%= 4294951227;
            cl51 = ci51 +% cj;
            cl73 = ci73 +% cj;
            ck1 +%= ci71 +% cl51;
            ck3 +%= ci53 +% cl73;
            ck5 +%= ci53 +% cl51;
            ck7 +%= ci71 +% cl73;
            intermediate[5] = @as(u32, @bitCast((@as(i32, @bitCast((cd0 +% ck1) +% 1024))) >> 11));
            intermediate[61] = @as(u32, @bitCast((@as(i32, @bitCast((cd0 -% ck1) +% 1024))) >> 11));
            intermediate[13] = @as(u32, @bitCast((@as(i32, @bitCast((cd1 +% ck3) +% 1024))) >> 11));
            intermediate[53] = @as(u32, @bitCast((@as(i32, @bitCast((cd1 -% ck3) +% 1024))) >> 11));
            intermediate[21] = @as(u32, @bitCast((@as(i32, @bitCast((cd2 +% ck5) +% 1024))) >> 11));
            intermediate[45] = @as(u32, @bitCast((@as(i32, @bitCast((cd2 -% ck5) +% 1024))) >> 11));
            intermediate[29] = @as(u32, @bitCast((@as(i32, @bitCast((cd3 +% ck7) +% 1024))) >> 11));
            intermediate[37] = @as(u32, @bitCast((@as(i32, @bitCast((cd3 -% ck7) +% 1024))) >> 11));
        }
        if (0 == @as(u32, @bitCast((((((@as(i32, self.buffers.mcu_blocks[0][14]) | @as(i32, self.buffers.mcu_blocks[0][22])) | @as(i32, self.buffers.mcu_blocks[0][30])) | @as(i32, self.buffers.mcu_blocks[0][38])) | @as(i32, self.buffers.mcu_blocks[0][46])) | @as(i32, self.buffers.mcu_blocks[0][54])) | @as(i32, self.buffers.mcu_blocks[0][62])))) {
            intermediate[6] = ((@as(u32, @bitCast(@as(i32, @as(i16, @bitCast(self.buffers.mcu_blocks[0][6])))))) *% (@as(u32, self.state.quant_tables[@intCast(q)][6]))) << 2;
            intermediate[14] = intermediate[6];
            intermediate[22] = intermediate[6];
            intermediate[30] = intermediate[6];
            intermediate[38] = intermediate[6];
            intermediate[46] = intermediate[6];
            intermediate[54] = intermediate[6];
            intermediate[62] = intermediate[6];
        } else {
            bq2 = (@as(u32, @bitCast(@as(i32, @as(i16, @bitCast(self.buffers.mcu_blocks[0][22])))))) *% (@as(u32, self.state.quant_tables[@intCast(q)][22]));
            bq6 = (@as(u32, @bitCast(@as(i32, @as(i16, @bitCast(self.buffers.mcu_blocks[0][54])))))) *% (@as(u32, self.state.quant_tables[@intCast(q)][54]));
            ca = (bq2 +% bq6) *% 4433;
            cb2 = ca +% (bq2 *% 6270);
            cb6 = ca -% (bq6 *% 15137);
            bq0 = (@as(u32, @bitCast(@as(i32, @as(i16, @bitCast(self.buffers.mcu_blocks[0][6])))))) *% (@as(u32, self.state.quant_tables[@intCast(q)][6]));
            bq4 = (@as(u32, @bitCast(@as(i32, @as(i16, @bitCast(self.buffers.mcu_blocks[0][38])))))) *% (@as(u32, self.state.quant_tables[@intCast(q)][38]));
            ccp = (bq0 +% bq4) << 13;
            ccm = (bq0 -% bq4) << 13;
            cd0 = ccp +% cb2;
            cd1 = ccm +% cb6;
            cd2 = ccm -% cb6;
            cd3 = ccp -% cb2;
            bq1 = (@as(u32, @bitCast(@as(i32, @as(i16, @bitCast(self.buffers.mcu_blocks[0][14])))))) *% (@as(u32, self.state.quant_tables[@intCast(q)][14]));
            bq3 = (@as(u32, @bitCast(@as(i32, @as(i16, @bitCast(self.buffers.mcu_blocks[0][30])))))) *% (@as(u32, self.state.quant_tables[@intCast(q)][30]));
            bq5 = (@as(u32, @bitCast(@as(i32, @as(i16, @bitCast(self.buffers.mcu_blocks[0][46])))))) *% (@as(u32, self.state.quant_tables[@intCast(q)][46]));
            bq7 = (@as(u32, @bitCast(@as(i32, @as(i16, @bitCast(self.buffers.mcu_blocks[0][62])))))) *% (@as(u32, self.state.quant_tables[@intCast(q)][62]));
            ci51 = bq5 +% bq1;
            ci53 = bq5 +% bq3;
            ci71 = bq7 +% bq1;
            ci73 = bq7 +% bq3;
            cj = (ci73 +% ci51) *% 9633;
            ck1 = bq1 *% 12299;
            ck3 = bq3 *% 25172;
            ck5 = bq5 *% 16819;
            ck7 = bq7 *% 2446;
            ci51 *%= 4294964100;
            ci53 *%= 4294946301;
            ci71 *%= 4294959923;
            ci73 *%= 4294951227;
            cl51 = ci51 +% cj;
            cl73 = ci73 +% cj;
            ck1 +%= ci71 +% cl51;
            ck3 +%= ci53 +% cl73;
            ck5 +%= ci53 +% cl51;
            ck7 +%= ci71 +% cl73;
            intermediate[6] = @as(u32, @bitCast((@as(i32, @bitCast((cd0 +% ck1) +% 1024))) >> 11));
            intermediate[62] = @as(u32, @bitCast((@as(i32, @bitCast((cd0 -% ck1) +% 1024))) >> 11));
            intermediate[14] = @as(u32, @bitCast((@as(i32, @bitCast((cd1 +% ck3) +% 1024))) >> 11));
            intermediate[54] = @as(u32, @bitCast((@as(i32, @bitCast((cd1 -% ck3) +% 1024))) >> 11));
            intermediate[22] = @as(u32, @bitCast((@as(i32, @bitCast((cd2 +% ck5) +% 1024))) >> 11));
            intermediate[46] = @as(u32, @bitCast((@as(i32, @bitCast((cd2 -% ck5) +% 1024))) >> 11));
            intermediate[30] = @as(u32, @bitCast((@as(i32, @bitCast((cd3 +% ck7) +% 1024))) >> 11));
            intermediate[38] = @as(u32, @bitCast((@as(i32, @bitCast((cd3 -% ck7) +% 1024))) >> 11));
        }
        if (0 == @as(u32, @bitCast((((((@as(i32, self.buffers.mcu_blocks[0][15]) | @as(i32, self.buffers.mcu_blocks[0][23])) | @as(i32, self.buffers.mcu_blocks[0][31])) | @as(i32, self.buffers.mcu_blocks[0][39])) | @as(i32, self.buffers.mcu_blocks[0][47])) | @as(i32, self.buffers.mcu_blocks[0][55])) | @as(i32, self.buffers.mcu_blocks[0][63])))) {
            intermediate[7] = ((@as(u32, @bitCast(@as(i32, @as(i16, @bitCast(self.buffers.mcu_blocks[0][7])))))) *% (@as(u32, self.state.quant_tables[@intCast(q)][7]))) << 2;
            intermediate[15] = intermediate[7];
            intermediate[23] = intermediate[7];
            intermediate[31] = intermediate[7];
            intermediate[39] = intermediate[7];
            intermediate[47] = intermediate[7];
            intermediate[55] = intermediate[7];
            intermediate[63] = intermediate[7];
        } else {
            bq2 = (@as(u32, @bitCast(@as(i32, @as(i16, @bitCast(self.buffers.mcu_blocks[0][23])))))) *% (@as(u32, self.state.quant_tables[@intCast(q)][23]));
            bq6 = (@as(u32, @bitCast(@as(i32, @as(i16, @bitCast(self.buffers.mcu_blocks[0][55])))))) *% (@as(u32, self.state.quant_tables[@intCast(q)][55]));
            ca = (bq2 +% bq6) *% 4433;
            cb2 = ca +% (bq2 *% 6270);
            cb6 = ca -% (bq6 *% 15137);
            bq0 = (@as(u32, @bitCast(@as(i32, @as(i16, @bitCast(self.buffers.mcu_blocks[0][7])))))) *% (@as(u32, self.state.quant_tables[@intCast(q)][7]));
            bq4 = (@as(u32, @bitCast(@as(i32, @as(i16, @bitCast(self.buffers.mcu_blocks[0][39])))))) *% (@as(u32, self.state.quant_tables[@intCast(q)][39]));
            ccp = (bq0 +% bq4) << 13;
            ccm = (bq0 -% bq4) << 13;
            cd0 = ccp +% cb2;
            cd1 = ccm +% cb6;
            cd2 = ccm -% cb6;
            cd3 = ccp -% cb2;
            bq1 = (@as(u32, @bitCast(@as(i32, @as(i16, @bitCast(self.buffers.mcu_blocks[0][15])))))) *% (@as(u32, self.state.quant_tables[@intCast(q)][15]));
            bq3 = (@as(u32, @bitCast(@as(i32, @as(i16, @bitCast(self.buffers.mcu_blocks[0][31])))))) *% (@as(u32, self.state.quant_tables[@intCast(q)][31]));
            bq5 = (@as(u32, @bitCast(@as(i32, @as(i16, @bitCast(self.buffers.mcu_blocks[0][47])))))) *% (@as(u32, self.state.quant_tables[@intCast(q)][47]));
            bq7 = (@as(u32, @bitCast(@as(i32, @as(i16, @bitCast(self.buffers.mcu_blocks[0][63])))))) *% (@as(u32, self.state.quant_tables[@intCast(q)][63]));
            ci51 = bq5 +% bq1;
            ci53 = bq5 +% bq3;
            ci71 = bq7 +% bq1;
            ci73 = bq7 +% bq3;
            cj = (ci73 +% ci51) *% 9633;
            ck1 = bq1 *% 12299;
            ck3 = bq3 *% 25172;
            ck5 = bq5 *% 16819;
            ck7 = bq7 *% 2446;
            ci51 *%= 4294964100;
            ci53 *%= 4294946301;
            ci71 *%= 4294959923;
            ci73 *%= 4294951227;
            cl51 = ci51 +% cj;
            cl73 = ci73 +% cj;
            ck1 +%= ci71 +% cl51;
            ck3 +%= ci53 +% cl73;
            ck5 +%= ci53 +% cl51;
            ck7 +%= ci71 +% cl73;
            intermediate[7] = @as(u32, @bitCast((@as(i32, @bitCast((cd0 +% ck1) +% 1024))) >> 11));
            intermediate[63] = @as(u32, @bitCast((@as(i32, @bitCast((cd0 -% ck1) +% 1024))) >> 11));
            intermediate[15] = @as(u32, @bitCast((@as(i32, @bitCast((cd1 +% ck3) +% 1024))) >> 11));
            intermediate[55] = @as(u32, @bitCast((@as(i32, @bitCast((cd1 -% ck3) +% 1024))) >> 11));
            intermediate[23] = @as(u32, @bitCast((@as(i32, @bitCast((cd2 +% ck5) +% 1024))) >> 11));
            intermediate[47] = @as(u32, @bitCast((@as(i32, @bitCast((cd2 -% ck5) +% 1024))) >> 11));
            intermediate[31] = @as(u32, @bitCast((@as(i32, @bitCast((cd3 +% ck7) +% 1024))) >> 11));
            intermediate[39] = @as(u32, @bitCast((@as(i32, @bitCast((cd3 -% ck7) +% 1024))) >> 11));
        }
        if (0 == ((((((intermediate[1] | intermediate[2]) | intermediate[3]) | intermediate[4]) | intermediate[5]) | intermediate[6]) | intermediate[7])) {
            if (dst_stride > dst_buffer.len) {
                return;
            }
            dst_buffer.ptr[0] = BIAS_AND_CLAMP[@as(usize, @intCast(((intermediate[0] +% 16) >> 5) & 1023))];
            dst_buffer.ptr[1] = dst_buffer.ptr[0];
            dst_buffer.ptr[2] = dst_buffer.ptr[0];
            dst_buffer.ptr[3] = dst_buffer.ptr[0];
            dst_buffer.ptr[4] = dst_buffer.ptr[0];
            dst_buffer.ptr[5] = dst_buffer.ptr[0];
            dst_buffer.ptr[6] = dst_buffer.ptr[0];
            dst_buffer.ptr[7] = dst_buffer.ptr[0];
            dst_buffer = subsliceI(dst_buffer, dst_stride);
        } else {
            in2 = intermediate[2];
            in6 = intermediate[6];
            ra = (in2 +% in6) *% 4433;
            rb2 = ra +% (in2 *% 6270);
            rb6 = ra -% (in6 *% 15137);
            in0 = intermediate[0];
            in4 = intermediate[4];
            rcp = (in0 +% in4) << 13;
            rcm = (in0 -% in4) << 13;
            rd0 = rcp +% rb2;
            rd1 = rcm +% rb6;
            rd2 = rcm -% rb6;
            rd3 = rcp -% rb2;
            in1 = intermediate[1];
            in3 = intermediate[3];
            in5 = intermediate[5];
            in7 = intermediate[7];
            ri51 = in5 +% in1;
            ri53 = in5 +% in3;
            ri71 = in7 +% in1;
            ri73 = in7 +% in3;
            rj = (ri73 +% ri51) *% 9633;
            rk1 = in1 *% 12299;
            rk3 = in3 *% 25172;
            rk5 = in5 *% 16819;
            rk7 = in7 *% 2446;
            ri51 *%= 4294964100;
            ri53 *%= 4294946301;
            ri71 *%= 4294959923;
            ri73 *%= 4294951227;
            rl51 = ri51 +% rj;
            rl73 = ri73 +% rj;
            rk1 +%= ri71 +% rl51;
            rk3 +%= ri53 +% rl73;
            rk5 +%= ri53 +% rl51;
            rk7 +%= ri71 +% rl73;
            if (dst_stride > dst_buffer.len) {
                return;
            }
            dst_buffer.ptr[0] = BIAS_AND_CLAMP[@as(usize, @intCast((((rd0 +% rk1) +% 131072) >> 18) & 1023))];
            dst_buffer.ptr[7] = BIAS_AND_CLAMP[@as(usize, @intCast((((rd0 -% rk1) +% 131072) >> 18) & 1023))];
            dst_buffer.ptr[1] = BIAS_AND_CLAMP[@as(usize, @intCast((((rd1 +% rk3) +% 131072) >> 18) & 1023))];
            dst_buffer.ptr[6] = BIAS_AND_CLAMP[@as(usize, @intCast((((rd1 -% rk3) +% 131072) >> 18) & 1023))];
            dst_buffer.ptr[2] = BIAS_AND_CLAMP[@as(usize, @intCast((((rd2 +% rk5) +% 131072) >> 18) & 1023))];
            dst_buffer.ptr[5] = BIAS_AND_CLAMP[@as(usize, @intCast((((rd2 -% rk5) +% 131072) >> 18) & 1023))];
            dst_buffer.ptr[3] = BIAS_AND_CLAMP[@as(usize, @intCast((((rd3 +% rk7) +% 131072) >> 18) & 1023))];
            dst_buffer.ptr[4] = BIAS_AND_CLAMP[@as(usize, @intCast((((rd3 -% rk7) +% 131072) >> 18) & 1023))];
            dst_buffer = subsliceI(dst_buffer, dst_stride);
        }
        if (0 == ((((((intermediate[9] | intermediate[10]) | intermediate[11]) | intermediate[12]) | intermediate[13]) | intermediate[14]) | intermediate[15])) {
            if (dst_stride > dst_buffer.len) {
                return;
            }
            dst_buffer.ptr[0] = BIAS_AND_CLAMP[@as(usize, @intCast(((intermediate[8] +% 16) >> 5) & 1023))];
            dst_buffer.ptr[1] = dst_buffer.ptr[0];
            dst_buffer.ptr[2] = dst_buffer.ptr[0];
            dst_buffer.ptr[3] = dst_buffer.ptr[0];
            dst_buffer.ptr[4] = dst_buffer.ptr[0];
            dst_buffer.ptr[5] = dst_buffer.ptr[0];
            dst_buffer.ptr[6] = dst_buffer.ptr[0];
            dst_buffer.ptr[7] = dst_buffer.ptr[0];
            dst_buffer = subsliceI(dst_buffer, dst_stride);
        } else {
            in2 = intermediate[10];
            in6 = intermediate[14];
            ra = (in2 +% in6) *% 4433;
            rb2 = ra +% (in2 *% 6270);
            rb6 = ra -% (in6 *% 15137);
            in0 = intermediate[8];
            in4 = intermediate[12];
            rcp = (in0 +% in4) << 13;
            rcm = (in0 -% in4) << 13;
            rd0 = rcp +% rb2;
            rd1 = rcm +% rb6;
            rd2 = rcm -% rb6;
            rd3 = rcp -% rb2;
            in1 = intermediate[9];
            in3 = intermediate[11];
            in5 = intermediate[13];
            in7 = intermediate[15];
            ri51 = in5 +% in1;
            ri53 = in5 +% in3;
            ri71 = in7 +% in1;
            ri73 = in7 +% in3;
            rj = (ri73 +% ri51) *% 9633;
            rk1 = in1 *% 12299;
            rk3 = in3 *% 25172;
            rk5 = in5 *% 16819;
            rk7 = in7 *% 2446;
            ri51 *%= 4294964100;
            ri53 *%= 4294946301;
            ri71 *%= 4294959923;
            ri73 *%= 4294951227;
            rl51 = ri51 +% rj;
            rl73 = ri73 +% rj;
            rk1 +%= ri71 +% rl51;
            rk3 +%= ri53 +% rl73;
            rk5 +%= ri53 +% rl51;
            rk7 +%= ri71 +% rl73;
            if (dst_stride > dst_buffer.len) {
                return;
            }
            dst_buffer.ptr[0] = BIAS_AND_CLAMP[@as(usize, @intCast((((rd0 +% rk1) +% 131072) >> 18) & 1023))];
            dst_buffer.ptr[7] = BIAS_AND_CLAMP[@as(usize, @intCast((((rd0 -% rk1) +% 131072) >> 18) & 1023))];
            dst_buffer.ptr[1] = BIAS_AND_CLAMP[@as(usize, @intCast((((rd1 +% rk3) +% 131072) >> 18) & 1023))];
            dst_buffer.ptr[6] = BIAS_AND_CLAMP[@as(usize, @intCast((((rd1 -% rk3) +% 131072) >> 18) & 1023))];
            dst_buffer.ptr[2] = BIAS_AND_CLAMP[@as(usize, @intCast((((rd2 +% rk5) +% 131072) >> 18) & 1023))];
            dst_buffer.ptr[5] = BIAS_AND_CLAMP[@as(usize, @intCast((((rd2 -% rk5) +% 131072) >> 18) & 1023))];
            dst_buffer.ptr[3] = BIAS_AND_CLAMP[@as(usize, @intCast((((rd3 +% rk7) +% 131072) >> 18) & 1023))];
            dst_buffer.ptr[4] = BIAS_AND_CLAMP[@as(usize, @intCast((((rd3 -% rk7) +% 131072) >> 18) & 1023))];
            dst_buffer = subsliceI(dst_buffer, dst_stride);
        }
        if (0 == ((((((intermediate[17] | intermediate[18]) | intermediate[19]) | intermediate[20]) | intermediate[21]) | intermediate[22]) | intermediate[23])) {
            if (dst_stride > dst_buffer.len) {
                return;
            }
            dst_buffer.ptr[0] = BIAS_AND_CLAMP[@as(usize, @intCast(((intermediate[16] +% 16) >> 5) & 1023))];
            dst_buffer.ptr[1] = dst_buffer.ptr[0];
            dst_buffer.ptr[2] = dst_buffer.ptr[0];
            dst_buffer.ptr[3] = dst_buffer.ptr[0];
            dst_buffer.ptr[4] = dst_buffer.ptr[0];
            dst_buffer.ptr[5] = dst_buffer.ptr[0];
            dst_buffer.ptr[6] = dst_buffer.ptr[0];
            dst_buffer.ptr[7] = dst_buffer.ptr[0];
            dst_buffer = subsliceI(dst_buffer, dst_stride);
        } else {
            in2 = intermediate[18];
            in6 = intermediate[22];
            ra = (in2 +% in6) *% 4433;
            rb2 = ra +% (in2 *% 6270);
            rb6 = ra -% (in6 *% 15137);
            in0 = intermediate[16];
            in4 = intermediate[20];
            rcp = (in0 +% in4) << 13;
            rcm = (in0 -% in4) << 13;
            rd0 = rcp +% rb2;
            rd1 = rcm +% rb6;
            rd2 = rcm -% rb6;
            rd3 = rcp -% rb2;
            in1 = intermediate[17];
            in3 = intermediate[19];
            in5 = intermediate[21];
            in7 = intermediate[23];
            ri51 = in5 +% in1;
            ri53 = in5 +% in3;
            ri71 = in7 +% in1;
            ri73 = in7 +% in3;
            rj = (ri73 +% ri51) *% 9633;
            rk1 = in1 *% 12299;
            rk3 = in3 *% 25172;
            rk5 = in5 *% 16819;
            rk7 = in7 *% 2446;
            ri51 *%= 4294964100;
            ri53 *%= 4294946301;
            ri71 *%= 4294959923;
            ri73 *%= 4294951227;
            rl51 = ri51 +% rj;
            rl73 = ri73 +% rj;
            rk1 +%= ri71 +% rl51;
            rk3 +%= ri53 +% rl73;
            rk5 +%= ri53 +% rl51;
            rk7 +%= ri71 +% rl73;
            if (dst_stride > dst_buffer.len) {
                return;
            }
            dst_buffer.ptr[0] = BIAS_AND_CLAMP[@as(usize, @intCast((((rd0 +% rk1) +% 131072) >> 18) & 1023))];
            dst_buffer.ptr[7] = BIAS_AND_CLAMP[@as(usize, @intCast((((rd0 -% rk1) +% 131072) >> 18) & 1023))];
            dst_buffer.ptr[1] = BIAS_AND_CLAMP[@as(usize, @intCast((((rd1 +% rk3) +% 131072) >> 18) & 1023))];
            dst_buffer.ptr[6] = BIAS_AND_CLAMP[@as(usize, @intCast((((rd1 -% rk3) +% 131072) >> 18) & 1023))];
            dst_buffer.ptr[2] = BIAS_AND_CLAMP[@as(usize, @intCast((((rd2 +% rk5) +% 131072) >> 18) & 1023))];
            dst_buffer.ptr[5] = BIAS_AND_CLAMP[@as(usize, @intCast((((rd2 -% rk5) +% 131072) >> 18) & 1023))];
            dst_buffer.ptr[3] = BIAS_AND_CLAMP[@as(usize, @intCast((((rd3 +% rk7) +% 131072) >> 18) & 1023))];
            dst_buffer.ptr[4] = BIAS_AND_CLAMP[@as(usize, @intCast((((rd3 -% rk7) +% 131072) >> 18) & 1023))];
            dst_buffer = subsliceI(dst_buffer, dst_stride);
        }
        if (0 == ((((((intermediate[25] | intermediate[26]) | intermediate[27]) | intermediate[28]) | intermediate[29]) | intermediate[30]) | intermediate[31])) {
            if (dst_stride > dst_buffer.len) {
                return;
            }
            dst_buffer.ptr[0] = BIAS_AND_CLAMP[@as(usize, @intCast(((intermediate[24] +% 16) >> 5) & 1023))];
            dst_buffer.ptr[1] = dst_buffer.ptr[0];
            dst_buffer.ptr[2] = dst_buffer.ptr[0];
            dst_buffer.ptr[3] = dst_buffer.ptr[0];
            dst_buffer.ptr[4] = dst_buffer.ptr[0];
            dst_buffer.ptr[5] = dst_buffer.ptr[0];
            dst_buffer.ptr[6] = dst_buffer.ptr[0];
            dst_buffer.ptr[7] = dst_buffer.ptr[0];
            dst_buffer = subsliceI(dst_buffer, dst_stride);
        } else {
            in2 = intermediate[26];
            in6 = intermediate[30];
            ra = (in2 +% in6) *% 4433;
            rb2 = ra +% (in2 *% 6270);
            rb6 = ra -% (in6 *% 15137);
            in0 = intermediate[24];
            in4 = intermediate[28];
            rcp = (in0 +% in4) << 13;
            rcm = (in0 -% in4) << 13;
            rd0 = rcp +% rb2;
            rd1 = rcm +% rb6;
            rd2 = rcm -% rb6;
            rd3 = rcp -% rb2;
            in1 = intermediate[25];
            in3 = intermediate[27];
            in5 = intermediate[29];
            in7 = intermediate[31];
            ri51 = in5 +% in1;
            ri53 = in5 +% in3;
            ri71 = in7 +% in1;
            ri73 = in7 +% in3;
            rj = (ri73 +% ri51) *% 9633;
            rk1 = in1 *% 12299;
            rk3 = in3 *% 25172;
            rk5 = in5 *% 16819;
            rk7 = in7 *% 2446;
            ri51 *%= 4294964100;
            ri53 *%= 4294946301;
            ri71 *%= 4294959923;
            ri73 *%= 4294951227;
            rl51 = ri51 +% rj;
            rl73 = ri73 +% rj;
            rk1 +%= ri71 +% rl51;
            rk3 +%= ri53 +% rl73;
            rk5 +%= ri53 +% rl51;
            rk7 +%= ri71 +% rl73;
            if (dst_stride > dst_buffer.len) {
                return;
            }
            dst_buffer.ptr[0] = BIAS_AND_CLAMP[@as(usize, @intCast((((rd0 +% rk1) +% 131072) >> 18) & 1023))];
            dst_buffer.ptr[7] = BIAS_AND_CLAMP[@as(usize, @intCast((((rd0 -% rk1) +% 131072) >> 18) & 1023))];
            dst_buffer.ptr[1] = BIAS_AND_CLAMP[@as(usize, @intCast((((rd1 +% rk3) +% 131072) >> 18) & 1023))];
            dst_buffer.ptr[6] = BIAS_AND_CLAMP[@as(usize, @intCast((((rd1 -% rk3) +% 131072) >> 18) & 1023))];
            dst_buffer.ptr[2] = BIAS_AND_CLAMP[@as(usize, @intCast((((rd2 +% rk5) +% 131072) >> 18) & 1023))];
            dst_buffer.ptr[5] = BIAS_AND_CLAMP[@as(usize, @intCast((((rd2 -% rk5) +% 131072) >> 18) & 1023))];
            dst_buffer.ptr[3] = BIAS_AND_CLAMP[@as(usize, @intCast((((rd3 +% rk7) +% 131072) >> 18) & 1023))];
            dst_buffer.ptr[4] = BIAS_AND_CLAMP[@as(usize, @intCast((((rd3 -% rk7) +% 131072) >> 18) & 1023))];
            dst_buffer = subsliceI(dst_buffer, dst_stride);
        }
        if (0 == ((((((intermediate[33] | intermediate[34]) | intermediate[35]) | intermediate[36]) | intermediate[37]) | intermediate[38]) | intermediate[39])) {
            if (dst_stride > dst_buffer.len) {
                return;
            }
            dst_buffer.ptr[0] = BIAS_AND_CLAMP[@as(usize, @intCast(((intermediate[32] +% 16) >> 5) & 1023))];
            dst_buffer.ptr[1] = dst_buffer.ptr[0];
            dst_buffer.ptr[2] = dst_buffer.ptr[0];
            dst_buffer.ptr[3] = dst_buffer.ptr[0];
            dst_buffer.ptr[4] = dst_buffer.ptr[0];
            dst_buffer.ptr[5] = dst_buffer.ptr[0];
            dst_buffer.ptr[6] = dst_buffer.ptr[0];
            dst_buffer.ptr[7] = dst_buffer.ptr[0];
            dst_buffer = subsliceI(dst_buffer, dst_stride);
        } else {
            in2 = intermediate[34];
            in6 = intermediate[38];
            ra = (in2 +% in6) *% 4433;
            rb2 = ra +% (in2 *% 6270);
            rb6 = ra -% (in6 *% 15137);
            in0 = intermediate[32];
            in4 = intermediate[36];
            rcp = (in0 +% in4) << 13;
            rcm = (in0 -% in4) << 13;
            rd0 = rcp +% rb2;
            rd1 = rcm +% rb6;
            rd2 = rcm -% rb6;
            rd3 = rcp -% rb2;
            in1 = intermediate[33];
            in3 = intermediate[35];
            in5 = intermediate[37];
            in7 = intermediate[39];
            ri51 = in5 +% in1;
            ri53 = in5 +% in3;
            ri71 = in7 +% in1;
            ri73 = in7 +% in3;
            rj = (ri73 +% ri51) *% 9633;
            rk1 = in1 *% 12299;
            rk3 = in3 *% 25172;
            rk5 = in5 *% 16819;
            rk7 = in7 *% 2446;
            ri51 *%= 4294964100;
            ri53 *%= 4294946301;
            ri71 *%= 4294959923;
            ri73 *%= 4294951227;
            rl51 = ri51 +% rj;
            rl73 = ri73 +% rj;
            rk1 +%= ri71 +% rl51;
            rk3 +%= ri53 +% rl73;
            rk5 +%= ri53 +% rl51;
            rk7 +%= ri71 +% rl73;
            if (dst_stride > dst_buffer.len) {
                return;
            }
            dst_buffer.ptr[0] = BIAS_AND_CLAMP[@as(usize, @intCast((((rd0 +% rk1) +% 131072) >> 18) & 1023))];
            dst_buffer.ptr[7] = BIAS_AND_CLAMP[@as(usize, @intCast((((rd0 -% rk1) +% 131072) >> 18) & 1023))];
            dst_buffer.ptr[1] = BIAS_AND_CLAMP[@as(usize, @intCast((((rd1 +% rk3) +% 131072) >> 18) & 1023))];
            dst_buffer.ptr[6] = BIAS_AND_CLAMP[@as(usize, @intCast((((rd1 -% rk3) +% 131072) >> 18) & 1023))];
            dst_buffer.ptr[2] = BIAS_AND_CLAMP[@as(usize, @intCast((((rd2 +% rk5) +% 131072) >> 18) & 1023))];
            dst_buffer.ptr[5] = BIAS_AND_CLAMP[@as(usize, @intCast((((rd2 -% rk5) +% 131072) >> 18) & 1023))];
            dst_buffer.ptr[3] = BIAS_AND_CLAMP[@as(usize, @intCast((((rd3 +% rk7) +% 131072) >> 18) & 1023))];
            dst_buffer.ptr[4] = BIAS_AND_CLAMP[@as(usize, @intCast((((rd3 -% rk7) +% 131072) >> 18) & 1023))];
            dst_buffer = subsliceI(dst_buffer, dst_stride);
        }
        if (0 == ((((((intermediate[41] | intermediate[42]) | intermediate[43]) | intermediate[44]) | intermediate[45]) | intermediate[46]) | intermediate[47])) {
            if (dst_stride > dst_buffer.len) {
                return;
            }
            dst_buffer.ptr[0] = BIAS_AND_CLAMP[@as(usize, @intCast(((intermediate[40] +% 16) >> 5) & 1023))];
            dst_buffer.ptr[1] = dst_buffer.ptr[0];
            dst_buffer.ptr[2] = dst_buffer.ptr[0];
            dst_buffer.ptr[3] = dst_buffer.ptr[0];
            dst_buffer.ptr[4] = dst_buffer.ptr[0];
            dst_buffer.ptr[5] = dst_buffer.ptr[0];
            dst_buffer.ptr[6] = dst_buffer.ptr[0];
            dst_buffer.ptr[7] = dst_buffer.ptr[0];
            dst_buffer = subsliceI(dst_buffer, dst_stride);
        } else {
            in2 = intermediate[42];
            in6 = intermediate[46];
            ra = (in2 +% in6) *% 4433;
            rb2 = ra +% (in2 *% 6270);
            rb6 = ra -% (in6 *% 15137);
            in0 = intermediate[40];
            in4 = intermediate[44];
            rcp = (in0 +% in4) << 13;
            rcm = (in0 -% in4) << 13;
            rd0 = rcp +% rb2;
            rd1 = rcm +% rb6;
            rd2 = rcm -% rb6;
            rd3 = rcp -% rb2;
            in1 = intermediate[41];
            in3 = intermediate[43];
            in5 = intermediate[45];
            in7 = intermediate[47];
            ri51 = in5 +% in1;
            ri53 = in5 +% in3;
            ri71 = in7 +% in1;
            ri73 = in7 +% in3;
            rj = (ri73 +% ri51) *% 9633;
            rk1 = in1 *% 12299;
            rk3 = in3 *% 25172;
            rk5 = in5 *% 16819;
            rk7 = in7 *% 2446;
            ri51 *%= 4294964100;
            ri53 *%= 4294946301;
            ri71 *%= 4294959923;
            ri73 *%= 4294951227;
            rl51 = ri51 +% rj;
            rl73 = ri73 +% rj;
            rk1 +%= ri71 +% rl51;
            rk3 +%= ri53 +% rl73;
            rk5 +%= ri53 +% rl51;
            rk7 +%= ri71 +% rl73;
            if (dst_stride > dst_buffer.len) {
                return;
            }
            dst_buffer.ptr[0] = BIAS_AND_CLAMP[@as(usize, @intCast((((rd0 +% rk1) +% 131072) >> 18) & 1023))];
            dst_buffer.ptr[7] = BIAS_AND_CLAMP[@as(usize, @intCast((((rd0 -% rk1) +% 131072) >> 18) & 1023))];
            dst_buffer.ptr[1] = BIAS_AND_CLAMP[@as(usize, @intCast((((rd1 +% rk3) +% 131072) >> 18) & 1023))];
            dst_buffer.ptr[6] = BIAS_AND_CLAMP[@as(usize, @intCast((((rd1 -% rk3) +% 131072) >> 18) & 1023))];
            dst_buffer.ptr[2] = BIAS_AND_CLAMP[@as(usize, @intCast((((rd2 +% rk5) +% 131072) >> 18) & 1023))];
            dst_buffer.ptr[5] = BIAS_AND_CLAMP[@as(usize, @intCast((((rd2 -% rk5) +% 131072) >> 18) & 1023))];
            dst_buffer.ptr[3] = BIAS_AND_CLAMP[@as(usize, @intCast((((rd3 +% rk7) +% 131072) >> 18) & 1023))];
            dst_buffer.ptr[4] = BIAS_AND_CLAMP[@as(usize, @intCast((((rd3 -% rk7) +% 131072) >> 18) & 1023))];
            dst_buffer = subsliceI(dst_buffer, dst_stride);
        }
        if (0 == ((((((intermediate[49] | intermediate[50]) | intermediate[51]) | intermediate[52]) | intermediate[53]) | intermediate[54]) | intermediate[55])) {
            if (dst_stride > dst_buffer.len) {
                return;
            }
            dst_buffer.ptr[0] = BIAS_AND_CLAMP[@as(usize, @intCast(((intermediate[48] +% 16) >> 5) & 1023))];
            dst_buffer.ptr[1] = dst_buffer.ptr[0];
            dst_buffer.ptr[2] = dst_buffer.ptr[0];
            dst_buffer.ptr[3] = dst_buffer.ptr[0];
            dst_buffer.ptr[4] = dst_buffer.ptr[0];
            dst_buffer.ptr[5] = dst_buffer.ptr[0];
            dst_buffer.ptr[6] = dst_buffer.ptr[0];
            dst_buffer.ptr[7] = dst_buffer.ptr[0];
            dst_buffer = subsliceI(dst_buffer, dst_stride);
        } else {
            in2 = intermediate[50];
            in6 = intermediate[54];
            ra = (in2 +% in6) *% 4433;
            rb2 = ra +% (in2 *% 6270);
            rb6 = ra -% (in6 *% 15137);
            in0 = intermediate[48];
            in4 = intermediate[52];
            rcp = (in0 +% in4) << 13;
            rcm = (in0 -% in4) << 13;
            rd0 = rcp +% rb2;
            rd1 = rcm +% rb6;
            rd2 = rcm -% rb6;
            rd3 = rcp -% rb2;
            in1 = intermediate[49];
            in3 = intermediate[51];
            in5 = intermediate[53];
            in7 = intermediate[55];
            ri51 = in5 +% in1;
            ri53 = in5 +% in3;
            ri71 = in7 +% in1;
            ri73 = in7 +% in3;
            rj = (ri73 +% ri51) *% 9633;
            rk1 = in1 *% 12299;
            rk3 = in3 *% 25172;
            rk5 = in5 *% 16819;
            rk7 = in7 *% 2446;
            ri51 *%= 4294964100;
            ri53 *%= 4294946301;
            ri71 *%= 4294959923;
            ri73 *%= 4294951227;
            rl51 = ri51 +% rj;
            rl73 = ri73 +% rj;
            rk1 +%= ri71 +% rl51;
            rk3 +%= ri53 +% rl73;
            rk5 +%= ri53 +% rl51;
            rk7 +%= ri71 +% rl73;
            if (dst_stride > dst_buffer.len) {
                return;
            }
            dst_buffer.ptr[0] = BIAS_AND_CLAMP[@as(usize, @intCast((((rd0 +% rk1) +% 131072) >> 18) & 1023))];
            dst_buffer.ptr[7] = BIAS_AND_CLAMP[@as(usize, @intCast((((rd0 -% rk1) +% 131072) >> 18) & 1023))];
            dst_buffer.ptr[1] = BIAS_AND_CLAMP[@as(usize, @intCast((((rd1 +% rk3) +% 131072) >> 18) & 1023))];
            dst_buffer.ptr[6] = BIAS_AND_CLAMP[@as(usize, @intCast((((rd1 -% rk3) +% 131072) >> 18) & 1023))];
            dst_buffer.ptr[2] = BIAS_AND_CLAMP[@as(usize, @intCast((((rd2 +% rk5) +% 131072) >> 18) & 1023))];
            dst_buffer.ptr[5] = BIAS_AND_CLAMP[@as(usize, @intCast((((rd2 -% rk5) +% 131072) >> 18) & 1023))];
            dst_buffer.ptr[3] = BIAS_AND_CLAMP[@as(usize, @intCast((((rd3 +% rk7) +% 131072) >> 18) & 1023))];
            dst_buffer.ptr[4] = BIAS_AND_CLAMP[@as(usize, @intCast((((rd3 -% rk7) +% 131072) >> 18) & 1023))];
            dst_buffer = subsliceI(dst_buffer, dst_stride);
        }
        if (0 == ((((((intermediate[57] | intermediate[58]) | intermediate[59]) | intermediate[60]) | intermediate[61]) | intermediate[62]) | intermediate[63])) {
            if (8 > dst_buffer.len) {
                return;
            }
            dst_buffer.ptr[0] = BIAS_AND_CLAMP[@as(usize, @intCast(((intermediate[56] +% 16) >> 5) & 1023))];
            dst_buffer.ptr[1] = dst_buffer.ptr[0];
            dst_buffer.ptr[2] = dst_buffer.ptr[0];
            dst_buffer.ptr[3] = dst_buffer.ptr[0];
            dst_buffer.ptr[4] = dst_buffer.ptr[0];
            dst_buffer.ptr[5] = dst_buffer.ptr[0];
            dst_buffer.ptr[6] = dst_buffer.ptr[0];
            dst_buffer.ptr[7] = dst_buffer.ptr[0];
        } else {
            in2 = intermediate[58];
            in6 = intermediate[62];
            ra = (in2 +% in6) *% 4433;
            rb2 = ra +% (in2 *% 6270);
            rb6 = ra -% (in6 *% 15137);
            in0 = intermediate[56];
            in4 = intermediate[60];
            rcp = (in0 +% in4) << 13;
            rcm = (in0 -% in4) << 13;
            rd0 = rcp +% rb2;
            rd1 = rcm +% rb6;
            rd2 = rcm -% rb6;
            rd3 = rcp -% rb2;
            in1 = intermediate[57];
            in3 = intermediate[59];
            in5 = intermediate[61];
            in7 = intermediate[63];
            ri51 = in5 +% in1;
            ri53 = in5 +% in3;
            ri71 = in7 +% in1;
            ri73 = in7 +% in3;
            rj = (ri73 +% ri51) *% 9633;
            rk1 = in1 *% 12299;
            rk3 = in3 *% 25172;
            rk5 = in5 *% 16819;
            rk7 = in7 *% 2446;
            ri51 *%= 4294964100;
            ri53 *%= 4294946301;
            ri71 *%= 4294959923;
            ri73 *%= 4294951227;
            rl51 = ri51 +% rj;
            rl73 = ri73 +% rj;
            rk1 +%= ri71 +% rl51;
            rk3 +%= ri53 +% rl73;
            rk5 +%= ri53 +% rl51;
            rk7 +%= ri71 +% rl73;
            if (8 > dst_buffer.len) {
                return;
            }
            dst_buffer.ptr[0] = BIAS_AND_CLAMP[@as(usize, @intCast((((rd0 +% rk1) +% 131072) >> 18) & 1023))];
            dst_buffer.ptr[7] = BIAS_AND_CLAMP[@as(usize, @intCast((((rd0 -% rk1) +% 131072) >> 18) & 1023))];
            dst_buffer.ptr[1] = BIAS_AND_CLAMP[@as(usize, @intCast((((rd1 +% rk3) +% 131072) >> 18) & 1023))];
            dst_buffer.ptr[6] = BIAS_AND_CLAMP[@as(usize, @intCast((((rd1 -% rk3) +% 131072) >> 18) & 1023))];
            dst_buffer.ptr[2] = BIAS_AND_CLAMP[@as(usize, @intCast((((rd2 +% rk5) +% 131072) >> 18) & 1023))];
            dst_buffer.ptr[5] = BIAS_AND_CLAMP[@as(usize, @intCast((((rd2 -% rk5) +% 131072) >> 18) & 1023))];
            dst_buffer.ptr[3] = BIAS_AND_CLAMP[@as(usize, @intCast((((rd3 +% rk7) +% 131072) >> 18) & 1023))];
            dst_buffer.ptr[4] = BIAS_AND_CLAMP[@as(usize, @intCast((((rd3 -% rk7) +% 131072) >> 18) & 1023))];
        }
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
        if (key == 4) {
            if (self.state.use_lower_quality) {
                return 18446744073709551615;
            }
        } else if (key == 1162824704) {
            if (self.state.reject_progressive_jpegs) {
                return 1;
            }
        }
        return 0;
    }

    pub fn setQuirkU64(self: *Decoder, key: u32, value: u64) Status {
        if (self.state.magic != MAGIC_OK) {
            return if (self.state.magic == MAGIC_DISABLED) Status.error_disabled_by_previous_error else Status.error_initialize_not_called;
        }
        if (key == 4) {
            self.state.use_lower_quality = value >= 9223372036854775808;
            return Status.ok;
        } else if (key == 1162824704) {
            self.state.reject_progressive_jpegs = value != 0;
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
        var t_3: u8 = 0;
        var t_4: u32 = 0;
        var status: Status = Status.ok;
        var c8: u8 = 0;
        var v_marker: u8 = 0;
        var pixfmt: u32 = 0;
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
            v_marker = self.buffers.s_do_decode_image_config.v_marker;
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
                c8 = t_0;
                if (@as(u32, c8) != 255) {
                    status = error_bad_header;
                    continue :sw 1001;
                }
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
                c8 = t_1;
                if (@as(u32, c8) != 216) {
                    status = error_bad_header;
                    continue :sw 1001;
                }
                continue :sw 1006;
            },
            3 => {
                if (src_ptr == src_end) {
                    status = Status.suspension_short_read;
                    continue :sw 1002;
                }
                t_2 = src_ptr[0];
                src_ptr += 1;
                c8 = t_2;
                if (@as(u32, c8) == 255) {
                    continue :sw 1008;
                }
                continue :sw 1006;
            },
            4 => {
                if (src_ptr == src_end) {
                    status = Status.suspension_short_read;
                    continue :sw 1002;
                }
                t_3 = src_ptr[0];
                src_ptr += 1;
                c8 = t_3;
                if (@as(u32, c8) != 255) {
                    v_marker = c8;
                    continue :sw 1007;
                }
                continue :sw 1008;
            },
            5 => {
                if (ptrDiffU8(src_end, src_ptr) >= 2) continue :sw 1015 else continue :sw 1017;
            },
            6 => {
                while (true) {
                    if (src_ptr == src_end) {
                        status = Status.suspension_short_read;
                        continue :sw 1002;
                    }
                    const scratch: *u64 = &self.buffers.s_do_decode_image_config.scratch;
                    var num_bits_4: u32 = @as(u32, @truncate(scratch.* & 255));
                    scratch.* >>= 8;
                    scratch.* <<= 8;
                    scratch.* |= (@as(u64, src_ptr[0])) << @intCast(56 -% num_bits_4);
                    src_ptr += 1;
                    if (num_bits_4 == 8) {
                        t_4 = @as(u32, @truncate(scratch.* >> 48));
                        break;
                    }
                    num_bits_4 +%= 8;
                    scratch.* |= @as(u64, num_bits_4);
                }
                continue :sw 1016;
            },
            7 => {
                status = self.decodeSof(src);
                src_ptr = src.data.ptr + src.meta.ri;
                if (!status.isOk()) {
                    continue :sw 1002;
                }
                self.state.frame_config_io_position = src.meta.pos +| (byteDistance(src_ptr, src_base));
                if (dst != null) {
                    pixfmt = 536870920;
                    if (self.state.num_components > 1) {
                        pixfmt = 2415954056;
                    }
                    dst.?.set(pixfmt, 0, self.state.width, self.state.height, self.state.frame_config_io_position, true);
                }
                self.state.call_sequence = 32;
                self.state.p_do_decode_image_config = 0;
                continue :sw 1001;
            },
            8 => {
                status = self.decodeDht(src);
                src_ptr = src.data.ptr + src.meta.ri;
                if (!status.isOk()) {
                    continue :sw 1002;
                }
                continue :sw 1006;
            },
            9 => {
                status = self.decodeDqt(src);
                src_ptr = src.data.ptr + src.meta.ri;
                if (!status.isOk()) {
                    continue :sw 1002;
                }
                continue :sw 1006;
            },
            10 => {
                status = self.decodeDri(src);
                src_ptr = src.data.ptr + src.meta.ri;
                if (!status.isOk()) {
                    continue :sw 1002;
                }
                continue :sw 1006;
            },
            11 => {
                status = self.decodeAppn(src, v_marker);
                src_ptr = src.data.ptr + src.meta.ri;
                if (!status.isOk()) {
                    continue :sw 1002;
                }
                continue :sw 1006;
            },
            12 => {
                if (self.buffers.s_do_decode_image_config.scratch > (byteDistance(src_end, src_ptr))) {
                    self.buffers.s_do_decode_image_config.scratch -%= byteDistance(src_end, src_ptr);
                    src_ptr = src_end;
                    status = Status.suspension_short_read;
                    continue :sw 1002;
                }
                src_ptr += @as(usize, @intCast(self.buffers.s_do_decode_image_config.scratch));
                self.state.payload_length = 0;
                continue :sw 1006;
            },
            1001 => {
                src.meta.ri = byteDistance(src_ptr, src.data.ptr);
                return status;
            },
            1002 => {
                self.state.p_do_decode_image_config = if (status.isSuspension()) resume_point else 0;
                self.buffers.s_do_decode_image_config.v_marker = v_marker;
                continue :sw 1001;
            },
            1006 => {
                resume_point = 3;
                continue :sw 3;
            },
            1007 => {
                if (@as(u32, v_marker) == 0) continue :sw 1009 else continue :sw 1011;
            },
            1008 => {
                resume_point = 4;
                continue :sw 4;
            },
            1009 => {
                {
                    continue :sw 1006;
                }
                continue :sw 1010;
            },
            1010 => {
                if (@as(u32, v_marker) < 192) continue :sw 1018 else continue :sw 1020;
            },
            1011 => {
                if ((208 <= @as(u32, v_marker)) and (@as(u32, v_marker) <= 217)) continue :sw 1012 else continue :sw 1014;
            },
            1012 => {
                {
                    if (@as(u32, v_marker) <= 215) {
                        continue :sw 1006;
                    }
                }
                continue :sw 1010;
            },
            1014 => {
                resume_point = 5;
                continue :sw 5;
            },
            1015 => {
                {
                    t_4 = @as(u32, peekU16BE(src_ptr));
                    src_ptr += 2;
                }
                continue :sw 1016;
            },
            1016 => {
                self.state.payload_length = t_4;
                if (self.state.payload_length < 2) {
                    if ((@as(u32, v_marker) == 254) or ((224 <= @as(u32, v_marker)) and (@as(u32, v_marker) < 240))) {
                        continue :sw 1006;
                    }
                    status = error_bad_marker;
                    continue :sw 1001;
                }
                self.state.payload_length -%= 2;
                continue :sw 1010;
            },
            1017 => {
                self.buffers.s_do_decode_image_config.scratch = 0;
                resume_point = 6;
                continue :sw 6;
            },
            1018 => {
                {
                    status = error_unsupported_marker;
                    continue :sw 1001;
                }
                continue :sw 1019;
            },
            1019 => {
                self.buffers.s_do_decode_image_config.scratch = @as(u64, self.state.payload_length);
                resume_point = 12;
                continue :sw 12;
            },
            1020 => {
                if (@as(u32, v_marker) < 208) continue :sw 1021 else continue :sw 1023;
            },
            1021 => {
                if (@as(u32, v_marker) <= 194) continue :sw 1024 else continue :sw 1026;
            },
            1023 => {
                if (@as(u32, v_marker) < 224) continue :sw 1033 else continue :sw 1035;
            },
            1024 => {
                if ((@as(u32, v_marker) == 194) and self.state.reject_progressive_jpegs) {
                    status = error_rejected_progressive_jpeg;
                    continue :sw 1001;
                } else if (@as(u32, self.state.sof_marker) != 0) {
                    status = error_bad_sof_marker;
                    continue :sw 1001;
                } else if (@as(u32, v_marker) == 192) {
                    if (((self.state.seen_dht[2] or self.state.seen_dht[3]) or self.state.seen_dht[6]) or self.state.seen_dht[7]) {
                        status = error_bad_sof_marker;
                        continue :sw 1001;
                    }
                }
                self.state.sof_marker = v_marker;
                src.meta.ri = byteDistance(src_ptr, src.data.ptr);
                resume_point = 7;
                continue :sw 7;
            },
            1026 => {
                if (@as(u32, v_marker) == 195) continue :sw 1027 else continue :sw 1029;
            },
            1027 => {
                {
                    status = error_unsupported_lossless_coding;
                    continue :sw 1001;
                }
                continue :sw 1019;
            },
            1029 => {
                if (@as(u32, v_marker) == 196) continue :sw 1030 else continue :sw 1032;
            },
            1030 => {
                src.meta.ri = byteDistance(src_ptr, src.data.ptr);
                resume_point = 8;
                continue :sw 8;
            },
            1032 => {
                if ((197 <= @as(u32, v_marker)) and (@as(u32, v_marker) <= 199)) {
                    status = error_unsupported_hierarchical_coding;
                    continue :sw 1001;
                } else if (@as(u32, v_marker) == 200) {
                    status = error_unsupported_marker;
                    continue :sw 1001;
                } else {
                    status = error_unsupported_arithmetic_coding;
                    continue :sw 1001;
                }
                continue :sw 1019;
            },
            1033 => {
                if (@as(u32, v_marker) < 218) continue :sw 1036 else continue :sw 1038;
            },
            1035 => {
                if (@as(u32, v_marker) < 240) continue :sw 1048 else continue :sw 1050;
            },
            1036 => {
                {
                    status = error_bad_marker;
                    continue :sw 1001;
                }
                continue :sw 1019;
            },
            1038 => {
                if (@as(u32, v_marker) == 218) continue :sw 1039 else continue :sw 1041;
            },
            1039 => {
                {
                    status = error_bad_sos_marker;
                    continue :sw 1001;
                }
                continue :sw 1019;
            },
            1041 => {
                if (@as(u32, v_marker) == 219) continue :sw 1042 else continue :sw 1044;
            },
            1042 => {
                src.meta.ri = byteDistance(src_ptr, src.data.ptr);
                resume_point = 9;
                continue :sw 9;
            },
            1044 => {
                if (@as(u32, v_marker) == 221) continue :sw 1045 else continue :sw 1047;
            },
            1045 => {
                src.meta.ri = byteDistance(src_ptr, src.data.ptr);
                resume_point = 10;
                continue :sw 10;
            },
            1047 => {
                {
                    status = error_unsupported_marker;
                    continue :sw 1001;
                }
                continue :sw 1019;
            },
            1048 => {
                src.meta.ri = byteDistance(src_ptr, src.data.ptr);
                resume_point = 11;
                continue :sw 11;
            },
            1050 => {
                {
                    if (@as(u32, v_marker) == 254) {} else {
                        status = error_unsupported_marker;
                        continue :sw 1001;
                    }
                }
                continue :sw 1019;
            },
            else => unreachable,
        }
    }

    fn decodeDqt(self: *Decoder, src: *IoBuffer) Status {
        var t_0: u8 = 0;
        var t_1: u16 = 0;
        var status: Status = Status.ok;
        var c8: u8 = 0;
        var v_q: u8 = 0;
        var i: u32 = 0;
        var src_ptr: [*]const u8 = emptyConstPtr(u8);
        var src_base: [*]const u8 = emptyConstPtr(u8);
        var src_start: [*]const u8 = emptyConstPtr(u8);
        var src_end: [*]const u8 = emptyConstPtr(u8);
        src_base = src.data.ptr;
        src_start = src_base + src.meta.ri;
        src_ptr = src_start;
        src_end = src_base + src.meta.wi;
        var resume_point: u32 = self.state.p_decode_dqt;
        if (resume_point != 0) {
            v_q = self.buffers.s_decode_dqt.v_q;
            i = self.buffers.s_decode_dqt.i;
        }
        sw: switch (resume_point) {
            0 => continue :sw 1002,
            1 => {
                if (src_ptr == src_end) {
                    status = Status.suspension_short_read;
                    continue :sw 1004;
                }
                t_0 = src_ptr[0];
                src_ptr += 1;
                c8 = t_0;
                if (@as(u32, @as(u8, @truncate(@as(u32, c8) & 15))) > 3) {
                    status = error_bad_dqt_marker;
                    continue :sw 1005;
                }
                v_q = @as(u8, @truncate(@as(u32, c8) & 15));
                if (@as(u32, @as(u8, @bitCast(@as(i8, @truncate(@as(i32, c8) >> 4))))) == 1) {
                    status = error_unsupported_precision;
                    continue :sw 1005;
                } else if ((@as(u32, @as(u8, @bitCast(@as(i8, @truncate(@as(i32, c8) >> 4))))) > 1) or (self.state.payload_length < 64)) {
                    status = error_bad_dqt_marker;
                    continue :sw 1005;
                }
                self.state.payload_length -%= 64;
                i = 0;
                continue :sw 1007;
            },
            2 => {
                if (src_ptr == src_end) {
                    status = Status.suspension_short_read;
                    continue :sw 1004;
                }
                t_1 = @as(u16, src_ptr[0]);
                src_ptr += 1;
                self.state.quant_tables[@intCast(v_q)][@as(usize, @intCast(UNZIG[@intCast(i)]))] = t_1;
                continue :sw 1007;
            },
            1002 => {
                if (self.state.payload_length > 0) continue :sw 1003 else continue :sw 1009;
            },
            1003 => {
                self.state.payload_length -%= 1;
                resume_point = 1;
                continue :sw 1;
            },
            1004 => {
                self.state.p_decode_dqt = if (status.isSuspension()) resume_point else 0;
                self.buffers.s_decode_dqt.v_q = v_q;
                self.buffers.s_decode_dqt.i = i;
                continue :sw 1005;
            },
            1005 => {
                src.meta.ri = byteDistance(src_ptr, src.data.ptr);
                return status;
            },
            1006 => {
                self.state.seen_dqt[@intCast(v_q)] = true;
                if (@as(u32, self.state.sof_marker) == 0) {
                    i = 0;
                    while (i < 64) {
                        self.state.saved_quant_tables[@intCast(v_q)][@intCast(i)] = self.state.quant_tables[@intCast(v_q)][@intCast(i)];
                        i +%= 1;
                    }
                    self.state.saved_seen_dqt[@intCast(v_q)] = true;
                }
                continue :sw 1002;
            },
            1007 => {
                if (i < 64) continue :sw 1008 else continue :sw 1006;
            },
            1008 => {
                i +%= 1;
                resume_point = 2;
                continue :sw 2;
            },
            1009 => {
                self.state.p_decode_dqt = 0;
                continue :sw 1005;
            },
            else => unreachable,
        }
    }

    fn decodeDri(self: *Decoder, src: *IoBuffer) Status {
        var t_0: u16 = 0;
        var status: Status = Status.ok;
        var src_ptr: [*]const u8 = emptyConstPtr(u8);
        var src_base: [*]const u8 = emptyConstPtr(u8);
        var src_start: [*]const u8 = emptyConstPtr(u8);
        var src_end: [*]const u8 = emptyConstPtr(u8);
        src_base = src.data.ptr;
        src_start = src_base + src.meta.ri;
        src_ptr = src_start;
        src_end = src_base + src.meta.wi;
        var resume_point: u32 = self.state.p_decode_dri;
        sw: switch (resume_point) {
            0 => {
                if (self.state.payload_length != 2) {
                    status = error_bad_dri_marker;
                    continue :sw 1001;
                }
                self.state.payload_length = 0;
                resume_point = 1;
                continue :sw 1;
            },
            1 => {
                if (ptrDiffU8(src_end, src_ptr) >= 2) continue :sw 1002 else continue :sw 1004;
            },
            2 => {
                while (true) {
                    if (src_ptr == src_end) {
                        status = Status.suspension_short_read;
                        continue :sw 1005;
                    }
                    const scratch: *u64 = &self.buffers.s_decode_dri.scratch;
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
                continue :sw 1003;
            },
            1001 => {
                src.meta.ri = byteDistance(src_ptr, src.data.ptr);
                return status;
            },
            1002 => {
                {
                    t_0 = peekU16BE(src_ptr);
                    src_ptr += 2;
                }
                continue :sw 1003;
            },
            1003 => {
                self.state.restart_interval = t_0;
                if (@as(u32, self.state.sof_marker) == 0) {
                    self.state.saved_restart_interval = self.state.restart_interval;
                }
                self.state.p_decode_dri = 0;
                continue :sw 1001;
            },
            1004 => {
                self.buffers.s_decode_dri.scratch = 0;
                resume_point = 2;
                continue :sw 2;
            },
            1005 => {
                self.state.p_decode_dri = if (status.isSuspension()) resume_point else 0;
                continue :sw 1001;
            },
            else => unreachable,
        }
    }

    fn decodeAppn(self: *Decoder, src: *IoBuffer, marker: u8) Status {
        var t_0: u32 = 0;
        var t_1: u8 = 0;
        var t_2: u32 = 0;
        var t_3: u32 = 0;
        var t_4: u32 = 0;
        var status: Status = Status.ok;
        var c8: u8 = 0;
        var c32: u32 = 0;
        var src_ptr: [*]const u8 = emptyConstPtr(u8);
        var src_base: [*]const u8 = emptyConstPtr(u8);
        var src_start: [*]const u8 = emptyConstPtr(u8);
        var src_end: [*]const u8 = emptyConstPtr(u8);
        src_base = src.data.ptr;
        src_start = src_base + src.meta.ri;
        src_ptr = src_start;
        src_end = src_base + src.meta.wi;
        var resume_point: u32 = self.state.p_decode_appn;
        sw: switch (resume_point) {
            0 => continue :sw 1001,
            1 => {
                if (ptrDiffU8(src_end, src_ptr) >= 4) continue :sw 1009 else continue :sw 1011;
            },
            2 => {
                while (true) {
                    if (src_ptr == src_end) {
                        status = Status.suspension_short_read;
                        continue :sw 1012;
                    }
                    const scratch: *u64 = &self.buffers.s_decode_appn.scratch;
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
                continue :sw 1010;
            },
            3 => {
                if (src_ptr == src_end) {
                    status = Status.suspension_short_read;
                    continue :sw 1012;
                }
                t_1 = src_ptr[0];
                src_ptr += 1;
                c8 = t_1;
                self.state.is_jfif = @as(u32, c8) == 0;
                continue :sw 1002;
            },
            4 => {
                if (ptrDiffU8(src_end, src_ptr) >= 4) continue :sw 1017 else continue :sw 1019;
            },
            5 => {
                while (true) {
                    if (src_ptr == src_end) {
                        status = Status.suspension_short_read;
                        continue :sw 1012;
                    }
                    const scratch_1: *u64 = &self.buffers.s_decode_appn.scratch;
                    var num_bits_2: u32 = @as(u32, @truncate(scratch_1.* >> 56));
                    scratch_1.* <<= 8;
                    scratch_1.* >>= 8;
                    scratch_1.* |= (@as(u64, src_ptr[0])) << @intCast(num_bits_2);
                    src_ptr += 1;
                    if (num_bits_2 == 24) {
                        t_2 = @as(u32, @truncate(scratch_1.*));
                        break;
                    }
                    num_bits_2 +%= 8;
                    scratch_1.* |= (@as(u64, num_bits_2)) << 56;
                }
                continue :sw 1018;
            },
            6 => {
                if (ptrDiffU8(src_end, src_ptr) >= 4) continue :sw 1020 else continue :sw 1022;
            },
            7 => {
                while (true) {
                    if (src_ptr == src_end) {
                        status = Status.suspension_short_read;
                        continue :sw 1012;
                    }
                    const scratch_2: *u64 = &self.buffers.s_decode_appn.scratch;
                    var num_bits_3: u32 = @as(u32, @truncate(scratch_2.* >> 56));
                    scratch_2.* <<= 8;
                    scratch_2.* >>= 8;
                    scratch_2.* |= (@as(u64, src_ptr[0])) << @intCast(num_bits_3);
                    src_ptr += 1;
                    if (num_bits_3 == 24) {
                        t_3 = @as(u32, @truncate(scratch_2.*));
                        break;
                    }
                    num_bits_3 +%= 8;
                    scratch_2.* |= (@as(u64, num_bits_3)) << 56;
                }
                continue :sw 1021;
            },
            8 => {
                if (ptrDiffU8(src_end, src_ptr) >= 4) continue :sw 1023 else continue :sw 1025;
            },
            9 => {
                while (true) {
                    if (src_ptr == src_end) {
                        status = Status.suspension_short_read;
                        continue :sw 1012;
                    }
                    const scratch_3: *u64 = &self.buffers.s_decode_appn.scratch;
                    var num_bits_4: u32 = @as(u32, @truncate(scratch_3.* >> 56));
                    scratch_3.* <<= 8;
                    scratch_3.* >>= 8;
                    scratch_3.* |= (@as(u64, src_ptr[0])) << @intCast(num_bits_4);
                    src_ptr += 1;
                    if (num_bits_4 == 24) {
                        t_4 = @as(u32, @truncate(scratch_3.*));
                        break;
                    }
                    num_bits_4 +%= 8;
                    scratch_3.* |= (@as(u64, num_bits_4)) << 56;
                }
                continue :sw 1024;
            },
            10 => {
                if (self.buffers.s_decode_appn.scratch > (byteDistance(src_end, src_ptr))) {
                    self.buffers.s_decode_appn.scratch -%= byteDistance(src_end, src_ptr);
                    src_ptr = src_end;
                    status = Status.suspension_short_read;
                    continue :sw 1012;
                }
                src_ptr += @as(usize, @intCast(self.buffers.s_decode_appn.scratch));
                self.state.payload_length = 0;
                self.state.p_decode_appn = 0;
                continue :sw 1027;
            },
            1001 => {
                if (@as(u32, marker) == 224) continue :sw 1004 else continue :sw 1006;
            },
            1002 => continue :sw 1003,
            1003 => {
                self.buffers.s_decode_appn.scratch = @as(u64, self.state.payload_length);
                resume_point = 10;
                continue :sw 10;
            },
            1004 => {
                if (self.state.payload_length >= 5) continue :sw 1007 else continue :sw 1002;
            },
            1006 => {
                if (@as(u32, marker) == 238) continue :sw 1013 else continue :sw 1002;
            },
            1007 => {
                self.state.payload_length -%= 5;
                resume_point = 1;
                continue :sw 1;
            },
            1009 => {
                {
                    t_0 = peekU32LE(src_ptr);
                    src_ptr += 4;
                }
                continue :sw 1010;
            },
            1010 => {
                c32 = t_0;
                if (c32 != 1179207242) {
                    self.state.payload_length = 65535 & (self.state.payload_length +% 1);
                    continue :sw 1003;
                }
                resume_point = 3;
                continue :sw 3;
            },
            1011 => {
                self.buffers.s_decode_appn.scratch = 0;
                resume_point = 2;
                continue :sw 2;
            },
            1012 => {
                self.state.p_decode_appn = if (status.isSuspension()) resume_point else 0;
                continue :sw 1027;
            },
            1013 => {
                if (self.state.payload_length >= 12) continue :sw 1015 else continue :sw 1002;
            },
            1015 => {
                self.state.payload_length -%= 12;
                resume_point = 4;
                continue :sw 4;
            },
            1017 => {
                {
                    t_2 = peekU32LE(src_ptr);
                    src_ptr += 4;
                }
                continue :sw 1018;
            },
            1018 => {
                c32 = t_2;
                if (c32 != 1651467329) {
                    self.state.payload_length = 65535 & (self.state.payload_length +% 8);
                    continue :sw 1003;
                }
                resume_point = 6;
                continue :sw 6;
            },
            1019 => {
                self.buffers.s_decode_appn.scratch = 0;
                resume_point = 5;
                continue :sw 5;
            },
            1020 => {
                {
                    t_3 = peekU32LE(src_ptr);
                    src_ptr += 4;
                }
                continue :sw 1021;
            },
            1021 => {
                c32 = t_3;
                if ((255 & c32) != 101) {
                    self.state.payload_length = 65535 & (self.state.payload_length +% 4);
                    continue :sw 1003;
                }
                resume_point = 8;
                continue :sw 8;
            },
            1022 => {
                self.buffers.s_decode_appn.scratch = 0;
                resume_point = 7;
                continue :sw 7;
            },
            1023 => {
                {
                    t_4 = peekU32LE(src_ptr);
                    src_ptr += 4;
                }
                continue :sw 1024;
            },
            1024 => {
                c32 = t_4;
                if ((c32 >> 24) == 0) {
                    self.state.is_adobe = 1;
                } else {
                    self.state.is_adobe = 2;
                }
                continue :sw 1002;
            },
            1025 => {
                self.buffers.s_decode_appn.scratch = 0;
                resume_point = 9;
                continue :sw 9;
            },
            1027 => {
                src.meta.ri = byteDistance(src_ptr, src.data.ptr);
                return status;
            },
            else => unreachable,
        }
    }

    fn decodeSof(self: *Decoder, src: *IoBuffer) Status {
        var t_0: u8 = 0;
        var t_1: u32 = 0;
        var t_2: u32 = 0;
        var t_3: u8 = 0;
        var t_4: u8 = 0;
        var t_5: u8 = 0;
        var t_6: u8 = 0;
        var status: Status = Status.ok;
        var c8: u8 = 0;
        var comp_h: u8 = 0;
        var comp_v: u8 = 0;
        var i: u32 = 0;
        var j: u32 = 0;
        var has_h24: bool = false;
        var has_h3: bool = false;
        var has_v24: bool = false;
        var has_v3: bool = false;
        var upper_bound: u32 = 0;
        var wh0: u64 = 0;
        var wh1: u64 = 0;
        var wh2: u64 = 0;
        var wh3: u64 = 0;
        var progressive: u64 = 0;
        var src_ptr: [*]const u8 = emptyConstPtr(u8);
        var src_base: [*]const u8 = emptyConstPtr(u8);
        var src_start: [*]const u8 = emptyConstPtr(u8);
        var src_end: [*]const u8 = emptyConstPtr(u8);
        src_base = src.data.ptr;
        src_start = src_base + src.meta.ri;
        src_ptr = src_start;
        src_end = src_base + src.meta.wi;
        var resume_point: u32 = self.state.p_decode_sof;
        if (resume_point != 0) {
            i = self.buffers.s_decode_sof.i;
        }
        sw: switch (resume_point) {
            0 => {
                if (self.state.payload_length < 6) {
                    status = error_bad_sof_marker;
                    continue :sw 1001;
                }
                self.state.payload_length -%= 6;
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
                c8 = t_0;
                if (@as(u32, c8) == 8) {} else if (@as(u32, c8) == 12) {
                    status = error_unsupported_precision_12_bits;
                    continue :sw 1001;
                } else if (@as(u32, c8) == 16) {
                    status = error_unsupported_precision_16_bits;
                    continue :sw 1001;
                } else {
                    status = error_unsupported_precision;
                    continue :sw 1001;
                }
                resume_point = 2;
                continue :sw 2;
            },
            2 => {
                if (ptrDiffU8(src_end, src_ptr) >= 2) continue :sw 1003 else continue :sw 1005;
            },
            3 => {
                while (true) {
                    if (src_ptr == src_end) {
                        status = Status.suspension_short_read;
                        continue :sw 1002;
                    }
                    const scratch: *u64 = &self.buffers.s_decode_sof.scratch;
                    var num_bits_1: u32 = @as(u32, @truncate(scratch.* & 255));
                    scratch.* >>= 8;
                    scratch.* <<= 8;
                    scratch.* |= (@as(u64, src_ptr[0])) << @intCast(56 -% num_bits_1);
                    src_ptr += 1;
                    if (num_bits_1 == 8) {
                        t_1 = @as(u32, @truncate(scratch.* >> 48));
                        break;
                    }
                    num_bits_1 +%= 8;
                    scratch.* |= @as(u64, num_bits_1);
                }
                continue :sw 1004;
            },
            4 => {
                if (ptrDiffU8(src_end, src_ptr) >= 2) continue :sw 1006 else continue :sw 1008;
            },
            5 => {
                while (true) {
                    if (src_ptr == src_end) {
                        status = Status.suspension_short_read;
                        continue :sw 1002;
                    }
                    const scratch_1: *u64 = &self.buffers.s_decode_sof.scratch;
                    var num_bits_2: u32 = @as(u32, @truncate(scratch_1.* & 255));
                    scratch_1.* >>= 8;
                    scratch_1.* <<= 8;
                    scratch_1.* |= (@as(u64, src_ptr[0])) << @intCast(56 -% num_bits_2);
                    src_ptr += 1;
                    if (num_bits_2 == 8) {
                        t_2 = @as(u32, @truncate(scratch_1.* >> 48));
                        break;
                    }
                    num_bits_2 +%= 8;
                    scratch_1.* |= @as(u64, num_bits_2);
                }
                continue :sw 1007;
            },
            6 => {
                if (src_ptr == src_end) {
                    status = Status.suspension_short_read;
                    continue :sw 1002;
                }
                t_3 = src_ptr[0];
                src_ptr += 1;
                c8 = t_3;
                if ((@as(u32, c8) == 0) or (@as(u32, c8) > 4)) {
                    status = error_bad_sof_marker;
                    continue :sw 1001;
                } else if (@as(u32, c8) == 2) {
                    status = error_unsupported_color_model;
                    continue :sw 1001;
                }
                self.state.num_components = @as(u32, c8);
                if (self.state.payload_length != (3 *% self.state.num_components)) {
                    status = error_bad_sof_marker;
                    continue :sw 1001;
                }
                self.state.payload_length = 0;
                i = 0;
                continue :sw 1010;
            },
            7 => {
                if (src_ptr == src_end) {
                    status = Status.suspension_short_read;
                    continue :sw 1002;
                }
                t_4 = src_ptr[0];
                src_ptr += 1;
                self.state.components_c[@intCast(i)] = t_4;
                resume_point = 8;
                continue :sw 8;
            },
            8 => {
                if (src_ptr == src_end) {
                    status = Status.suspension_short_read;
                    continue :sw 1002;
                }
                t_5 = src_ptr[0];
                src_ptr += 1;
                c8 = t_5;
                comp_h = @as(u8, @bitCast(@as(i8, @truncate(@as(i32, c8) >> 4))));
                comp_v = @as(u8, @truncate(@as(u32, c8) & 15));
                if ((((@as(u32, comp_h) == 0) or (@as(u32, comp_h) > 4)) or (@as(u32, comp_v) == 0)) or (@as(u32, comp_v) > 4)) {
                    status = error_bad_sof_marker;
                    continue :sw 1001;
                }
                self.state.components_h[@intCast(i)] = comp_h;
                if (@as(i32, self.state.max_incl_components_h) < @as(i32, self.state.components_h[@intCast(i)])) {
                    self.state.max_incl_components_h = self.state.components_h[@intCast(i)];
                }
                self.state.components_v[@intCast(i)] = comp_v;
                if (@as(i32, self.state.max_incl_components_v) < @as(i32, self.state.components_v[@intCast(i)])) {
                    self.state.max_incl_components_v = self.state.components_v[@intCast(i)];
                }
                resume_point = 9;
                continue :sw 9;
            },
            9 => {
                if (src_ptr == src_end) {
                    status = Status.suspension_short_read;
                    continue :sw 1002;
                }
                t_6 = src_ptr[0];
                src_ptr += 1;
                c8 = t_6;
                if (@as(u32, c8) >= 4) {
                    status = error_bad_sof_marker;
                    continue :sw 1001;
                }
                self.state.components_tq[@intCast(i)] = c8;
                j = 0;
                while (j < i) {
                    if (@as(i32, self.state.components_c[@intCast(j)]) == @as(i32, self.state.components_c[@intCast(i)])) {
                        status = error_bad_sof_marker;
                        continue :sw 1001;
                    }
                    j +%= 1;
                }
                i +%= 1;
                continue :sw 1010;
            },
            1001 => {
                src.meta.ri = byteDistance(src_ptr, src.data.ptr);
                return status;
            },
            1002 => {
                self.state.p_decode_sof = if (status.isSuspension()) resume_point else 0;
                self.buffers.s_decode_sof.i = i;
                continue :sw 1001;
            },
            1003 => {
                {
                    t_1 = @as(u32, peekU16BE(src_ptr));
                    src_ptr += 2;
                }
                continue :sw 1004;
            },
            1004 => {
                self.state.height = t_1;
                if (self.state.height == 0) {
                    status = error_unsupported_implicit_height;
                    continue :sw 1001;
                }
                resume_point = 4;
                continue :sw 4;
            },
            1005 => {
                self.buffers.s_decode_sof.scratch = 0;
                resume_point = 3;
                continue :sw 3;
            },
            1006 => {
                {
                    t_2 = @as(u32, peekU16BE(src_ptr));
                    src_ptr += 2;
                }
                continue :sw 1007;
            },
            1007 => {
                self.state.width = t_2;
                if (self.state.width == 0) {
                    status = Status.error_unsupported_image_dimension;
                    continue :sw 1001;
                }
                resume_point = 6;
                continue :sw 6;
            },
            1008 => {
                self.buffers.s_decode_sof.scratch = 0;
                resume_point = 5;
                continue :sw 5;
            },
            1009 => {
                if (self.state.num_components == 1) {
                    self.state.max_incl_components_h = 1;
                    self.state.max_incl_components_v = 1;
                    self.state.components_h[0] = 1;
                    self.state.components_v[0] = 1;
                } else {
                    has_h24 = false;
                    has_h3 = false;
                    has_v24 = false;
                    has_v3 = false;
                    i = 0;
                    while (i < self.state.num_components) {
                        has_h24 = (has_h24 or (@as(u32, self.state.components_h[@intCast(i)]) == 2)) or (@as(u32, self.state.components_h[@intCast(i)]) == 4);
                        has_h3 = has_h3 or (@as(u32, self.state.components_h[@intCast(i)]) == 3);
                        has_v24 = (has_v24 or (@as(u32, self.state.components_v[@intCast(i)]) == 2)) or (@as(u32, self.state.components_v[@intCast(i)]) == 4);
                        has_v3 = has_v3 or (@as(u32, self.state.components_v[@intCast(i)]) == 3);
                        i +%= 1;
                    }
                    if ((has_h24 and has_h3) or (has_v24 and has_v3)) {
                        status = error_unsupported_fractional_sampling;
                        continue :sw 1001;
                    }
                    self.state.ycc_model = 0;
                    if (self.state.num_components == 4) {
                        if (@as(u32, self.state.is_adobe) < 2) {
                            self.state.ycc_model = 128;
                        }
                    } else if (!self.state.is_jfif) {
                        if ((@as(u32, self.state.is_adobe) == 1) or ((((@as(u32, self.state.is_adobe) < 1) and (@as(u32, self.state.components_c[0]) == 82)) and (@as(u32, self.state.components_c[1]) == 71)) and (@as(u32, self.state.components_c[2]) == 66))) {
                            self.state.ycc_model = 64;
                        }
                    }
                }
                self.state.width_in_mcus = self.quantizeDimension(self.state.width, 1, self.state.max_incl_components_h);
                self.state.height_in_mcus = self.quantizeDimension(self.state.height, 1, self.state.max_incl_components_v);
                upper_bound = 65544;
                self.state.components_workbuf_widths[0] = @as(u32, @min(upper_bound, (8 *% self.state.width_in_mcus) *% (@as(u32, self.state.components_h[0]))));
                self.state.components_workbuf_widths[1] = @as(u32, @min(upper_bound, (8 *% self.state.width_in_mcus) *% (@as(u32, self.state.components_h[1]))));
                self.state.components_workbuf_widths[2] = @as(u32, @min(upper_bound, (8 *% self.state.width_in_mcus) *% (@as(u32, self.state.components_h[2]))));
                self.state.components_workbuf_widths[3] = @as(u32, @min(upper_bound, (8 *% self.state.width_in_mcus) *% (@as(u32, self.state.components_h[3]))));
                self.state.components_workbuf_heights[0] = @as(u32, @min(upper_bound, (8 *% self.state.height_in_mcus) *% (@as(u32, self.state.components_v[0]))));
                self.state.components_workbuf_heights[1] = @as(u32, @min(upper_bound, (8 *% self.state.height_in_mcus) *% (@as(u32, self.state.components_v[1]))));
                self.state.components_workbuf_heights[2] = @as(u32, @min(upper_bound, (8 *% self.state.height_in_mcus) *% (@as(u32, self.state.components_v[2]))));
                self.state.components_workbuf_heights[3] = @as(u32, @min(upper_bound, (8 *% self.state.height_in_mcus) *% (@as(u32, self.state.components_v[3]))));
                wh0 = (@as(u64, self.state.components_workbuf_widths[0])) *% (@as(u64, self.state.components_workbuf_heights[0]));
                wh1 = (@as(u64, self.state.components_workbuf_widths[1])) *% (@as(u64, self.state.components_workbuf_heights[1]));
                wh2 = (@as(u64, self.state.components_workbuf_widths[2])) *% (@as(u64, self.state.components_workbuf_heights[2]));
                wh3 = (@as(u64, self.state.components_workbuf_widths[3])) *% (@as(u64, self.state.components_workbuf_heights[3]));
                progressive = 0;
                if (@as(u32, self.state.sof_marker) >= 194) {
                    progressive = 2;
                    i = 0;
                    while (i < 4) {
                        j = 0;
                        while (j < 10) {
                            self.state.block_smoothing_lowest_scan_al[@intCast(i)][@intCast(j)] = 16;
                            j +%= 1;
                        }
                        i +%= 1;
                    }
                }
                self.state.components_workbuf_offsets[0] = 0;
                self.state.components_workbuf_offsets[1] = self.state.components_workbuf_offsets[0] +% wh0;
                self.state.components_workbuf_offsets[2] = self.state.components_workbuf_offsets[1] +% wh1;
                self.state.components_workbuf_offsets[3] = self.state.components_workbuf_offsets[2] +% wh2;
                self.state.components_workbuf_offsets[4] = self.state.components_workbuf_offsets[3] +% wh3;
                self.state.components_workbuf_offsets[5] = self.state.components_workbuf_offsets[4] +% (wh0 *% progressive);
                self.state.components_workbuf_offsets[6] = self.state.components_workbuf_offsets[5] +% (wh1 *% progressive);
                self.state.components_workbuf_offsets[7] = self.state.components_workbuf_offsets[6] +% (wh2 *% progressive);
                self.state.components_workbuf_offsets[8] = self.state.components_workbuf_offsets[7] +% (wh3 *% progressive);
                self.state.p_decode_sof = 0;
                continue :sw 1001;
            },
            1010 => {
                if (i < self.state.num_components) continue :sw 1011 else continue :sw 1009;
            },
            1011 => {
                resume_point = 7;
                continue :sw 7;
            },
            else => unreachable,
        }
    }

    fn quantizeDimension(self: *const Decoder, a_width: u32, h: u8, max_incl_h: u8) u32 {
        _ = self;
        var ratio: u32 = 0;
        ratio = 0;
        if (@as(u32, h) > 0) {
            ratio = @as(u32, @as(u8, @bitCast(@as(i8, @truncate(@divTrunc(@as(i32, max_incl_h), @as(i32, h)))))));
        }
        if (ratio == 1) {
            return (a_width +% 7) / 8;
        } else if (ratio == 2) {
            return (a_width +% 15) / 16;
        } else if (ratio == 3) {
            return (a_width +% 23) / 24;
        }
        return (a_width +% 31) / 32;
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
                    dst.?.set(makeRectIeU32(0, 0, self.state.width, self.state.height), 0, 0, self.state.frame_config_io_position, 0, true, false, 4278190080);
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
        var ddf_status: Status = Status.ok;
        var swizzle_status: Status = Status.ok;
        var scan_count: u32 = 0;
        var resume_point: u32 = self.state.p_decode_frame;
        sw: switch (resume_point) {
            0, 1 => continue :sw 1002,
            1002 => {
                scan_count = self.state.scan_count;
                {
                    t_0 = self.doDecodeFrame(dst, src, blend, workbuf, opts);
                    ddf_status = t_0;
                }
                if ((statusReprEql(ddf_status.repr, Status.suspension_short_read.repr)) and src.meta.closed) {
                    ddf_status = error_truncated_input;
                }
                if (!self.state.swizzle_immediately and (ddf_status.isError() or (scan_count < self.state.scan_count))) {
                    if (@as(u32, self.state.sof_marker) >= 194) {
                        self.applyProgressiveIdct(workbuf);
                    }
                    if (self.state.num_components == 1) {
                        swizzle_status = self.swizzleGray(dst, workbuf, 0, 4294967295, 0, 4294967295, @as(u64, self.state.components_workbuf_widths[0]));
                    } else {
                        swizzle_status = self.swizzleColorful(dst, workbuf, 0, 4294967295, 0, 4294967295);
                    }
                    if (ddf_status.isError()) {
                        status = ddf_status;
                        continue :sw 1003;
                    } else if (swizzle_status.isError()) {
                        status = swizzle_status;
                        continue :sw 1003;
                    }
                }
                status = ddf_status;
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
        _ = opts;
        var t_0: u8 = 0;
        var t_1: u8 = 0;
        var t_2: u32 = 0;
        var status: Status = Status.ok;
        var pixfmt: u32 = 0;
        var v_status: Status = Status.ok;
        var c8: u8 = 0;
        var v_marker: u8 = 0;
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
            v_marker = self.buffers.s_do_decode_frame.v_marker;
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
                if (src_ptr == src_end) {
                    status = Status.suspension_short_read;
                    continue :sw 1007;
                }
                t_0 = src_ptr[0];
                src_ptr += 1;
                c8 = t_0;
                if (@as(u32, c8) == 255) {
                    continue :sw 1015;
                }
                continue :sw 1013;
            },
            3 => {
                if (src_ptr == src_end) {
                    status = Status.suspension_short_read;
                    continue :sw 1007;
                }
                t_1 = src_ptr[0];
                src_ptr += 1;
                c8 = t_1;
                if (@as(u32, c8) != 255) {
                    v_marker = c8;
                    continue :sw 1014;
                }
                continue :sw 1015;
            },
            4 => {
                if (ptrDiffU8(src_end, src_ptr) >= 2) continue :sw 1022 else continue :sw 1024;
            },
            5 => {
                while (true) {
                    if (src_ptr == src_end) {
                        status = Status.suspension_short_read;
                        continue :sw 1007;
                    }
                    const scratch: *u64 = &self.buffers.s_do_decode_frame.scratch;
                    var num_bits_2: u32 = @as(u32, @truncate(scratch.* & 255));
                    scratch.* >>= 8;
                    scratch.* <<= 8;
                    scratch.* |= (@as(u64, src_ptr[0])) << @intCast(56 -% num_bits_2);
                    src_ptr += 1;
                    if (num_bits_2 == 8) {
                        t_2 = @as(u32, @truncate(scratch.* >> 48));
                        break;
                    }
                    num_bits_2 +%= 8;
                    scratch.* |= @as(u64, num_bits_2);
                }
                continue :sw 1023;
            },
            6 => {
                status = self.decodeDht(src);
                src_ptr = src.data.ptr + src.meta.ri;
                if (!status.isOk()) {
                    continue :sw 1007;
                }
                continue :sw 1013;
            },
            7 => {
                status = self.decodeSos(dst, src, workbuf);
                src_ptr = src.data.ptr + src.meta.ri;
                if (!status.isOk()) {
                    continue :sw 1007;
                }
                continue :sw 1013;
            },
            8 => {
                status = self.decodeDqt(src);
                src_ptr = src.data.ptr + src.meta.ri;
                if (!status.isOk()) {
                    continue :sw 1007;
                }
                continue :sw 1013;
            },
            9 => {
                status = self.decodeDri(src);
                src_ptr = src.data.ptr + src.meta.ri;
                if (!status.isOk()) {
                    continue :sw 1007;
                }
                continue :sw 1013;
            },
            10 => {
                if (self.buffers.s_do_decode_frame.scratch > (byteDistance(src_end, src_ptr))) {
                    self.buffers.s_do_decode_frame.scratch -%= byteDistance(src_end, src_ptr);
                    src_ptr = src_end;
                    status = Status.suspension_short_read;
                    continue :sw 1007;
                }
                src_ptr += @as(usize, @intCast(self.buffers.s_do_decode_frame.scratch));
                self.state.payload_length = 0;
                continue :sw 1013;
            },
            1002 => {
                pixfmt = 536870920;
                if (self.state.num_components > 1) {
                    pixfmt = 2415954056;
                }
                v_status = self.state.swizzler.prepare(dst.pixelFormat(), dst.paletteOrElse(self.buffers.dst_palette[0..1024]), makePixelFormat(pixfmt), &.{}, blend);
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
                self.state.swizzle_immediately = false;
                if (self.state.components_workbuf_offsets[8] > workbuf.len) {
                    if ((@as(u32, self.state.sof_marker) >= 194) or !self.state.use_lower_quality) {
                        status = Status.error_bad_workbuf_length;
                        continue :sw 1009;
                    }
                    self.state.swizzle_immediately = true;
                    self.state.swizzle_immediately_status = Status.ok;
                } else if (self.state.components_workbuf_offsets[4] < self.state.components_workbuf_offsets[8]) {
                    bulkMemset((workbuf.ptr + @as(usize, @intCast(self.state.components_workbuf_offsets[4]))), self.state.components_workbuf_offsets[8] -% self.state.components_workbuf_offsets[4], 0);
                }
                if (self.state.components_workbuf_offsets[4] <= workbuf.len) {
                    bulkMemset(workbuf.ptr, self.state.components_workbuf_offsets[4], 128);
                }
                continue :sw 1013;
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
                self.buffers.s_do_decode_frame.v_marker = v_marker;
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
                self.state.call_sequence = 96;
                continue :sw 1008;
            },
            1013 => {
                resume_point = 2;
                continue :sw 2;
            },
            1014 => {
                if (@as(u32, v_marker) == 0) continue :sw 1016 else continue :sw 1018;
            },
            1015 => {
                resume_point = 3;
                continue :sw 3;
            },
            1016 => {
                {
                    continue :sw 1013;
                }
                continue :sw 1017;
            },
            1017 => {
                if (@as(u32, v_marker) < 192) continue :sw 1025 else continue :sw 1027;
            },
            1018 => {
                if ((208 <= @as(u32, v_marker)) and (@as(u32, v_marker) <= 217)) continue :sw 1019 else continue :sw 1021;
            },
            1019 => {
                {
                    if (@as(u32, v_marker) <= 215) {
                        continue :sw 1013;
                    }
                }
                continue :sw 1017;
            },
            1021 => {
                resume_point = 4;
                continue :sw 4;
            },
            1022 => {
                {
                    t_2 = @as(u32, peekU16BE(src_ptr));
                    src_ptr += 2;
                }
                continue :sw 1023;
            },
            1023 => {
                self.state.payload_length = t_2;
                if (self.state.payload_length < 2) {
                    status = error_bad_marker;
                    continue :sw 1009;
                }
                self.state.payload_length -%= 2;
                continue :sw 1017;
            },
            1024 => {
                self.buffers.s_do_decode_frame.scratch = 0;
                resume_point = 5;
                continue :sw 5;
            },
            1025 => {
                {
                    status = error_unsupported_marker;
                    continue :sw 1009;
                }
                continue :sw 1026;
            },
            1026 => {
                self.buffers.s_do_decode_frame.scratch = @as(u64, self.state.payload_length);
                resume_point = 10;
                continue :sw 10;
            },
            1027 => {
                if (@as(u32, v_marker) < 208) continue :sw 1028 else continue :sw 1030;
            },
            1028 => {
                if (@as(u32, v_marker) == 196) continue :sw 1031 else continue :sw 1033;
            },
            1030 => {
                if (@as(u32, v_marker) < 224) continue :sw 1034 else continue :sw 1036;
            },
            1031 => {
                src.meta.ri = byteDistance(src_ptr, src.data.ptr);
                resume_point = 6;
                continue :sw 6;
            },
            1033 => {
                if (@as(u32, v_marker) == 200) {
                    status = error_unsupported_marker;
                    continue :sw 1009;
                }
                status = error_bad_sof_marker;
                continue :sw 1009;
            },
            1034 => {
                if (@as(u32, v_marker) < 217) continue :sw 1037 else continue :sw 1039;
            },
            1036 => {
                if (@as(u32, v_marker) < 240) {} else {
                    if (@as(u32, v_marker) == 254) {} else {
                        status = error_unsupported_marker;
                        continue :sw 1009;
                    }
                }
                continue :sw 1026;
            },
            1037 => {
                {
                    status = error_bad_marker;
                    continue :sw 1009;
                }
                continue :sw 1026;
            },
            1039 => {
                if (@as(u32, v_marker) == 217) continue :sw 1040 else continue :sw 1042;
            },
            1040 => {
                {
                    continue :sw 1010;
                }
                continue :sw 1026;
            },
            1042 => {
                if (@as(u32, v_marker) == 218) continue :sw 1043 else continue :sw 1045;
            },
            1043 => {
                src.meta.ri = byteDistance(src_ptr, src.data.ptr);
                resume_point = 7;
                continue :sw 7;
            },
            1045 => {
                if (@as(u32, v_marker) == 219) continue :sw 1046 else continue :sw 1048;
            },
            1046 => {
                src.meta.ri = byteDistance(src_ptr, src.data.ptr);
                resume_point = 8;
                continue :sw 8;
            },
            1048 => {
                if (@as(u32, v_marker) == 221) continue :sw 1049 else continue :sw 1051;
            },
            1049 => {
                src.meta.ri = byteDistance(src_ptr, src.data.ptr);
                resume_point = 9;
                continue :sw 9;
            },
            1051 => {
                {
                    status = error_unsupported_marker;
                    continue :sw 1009;
                }
                continue :sw 1026;
            },
            else => unreachable,
        }
    }

    fn decodeDht(self: *Decoder, src: *IoBuffer) Status {
        var t_0: u8 = 0;
        var t_1: u8 = 0;
        var t_2: u8 = 0;
        var status: Status = Status.ok;
        var c8: u8 = 0;
        var tc: u8 = 0;
        var th: u8 = 0;
        var v_tc4_th: u8 = 0;
        var working_total_count: u32 = 0;
        var v_total_count: u32 = 0;
        var i: u32 = 0;
        var failed: bool = false;
        var src_ptr: [*]const u8 = emptyConstPtr(u8);
        var src_base: [*]const u8 = emptyConstPtr(u8);
        var src_start: [*]const u8 = emptyConstPtr(u8);
        var src_end: [*]const u8 = emptyConstPtr(u8);
        src_base = src.data.ptr;
        src_start = src_base + src.meta.ri;
        src_ptr = src_start;
        src_end = src_base + src.meta.wi;
        var resume_point: u32 = self.state.p_decode_dht;
        if (resume_point != 0) {
            v_tc4_th = self.buffers.s_decode_dht.v_tc4_th;
            v_total_count = self.buffers.s_decode_dht.v_total_count;
            i = self.buffers.s_decode_dht.i;
        }
        sw: switch (resume_point) {
            0 => continue :sw 1002,
            1 => {
                if (src_ptr == src_end) {
                    status = Status.suspension_short_read;
                    continue :sw 1005;
                }
                t_0 = src_ptr[0];
                src_ptr += 1;
                c8 = t_0;
                if ((@as(u32, @as(u8, @bitCast(@as(i8, @truncate(@as(i32, c8) >> 4))))) > 1) or (@as(u32, @as(u8, @truncate(@as(u32, c8) & 15))) > 3)) {
                    status = error_bad_dht_marker;
                    continue :sw 1004;
                }
                tc = @as(u8, @bitCast(@as(i8, @truncate(@as(i32, c8) >> 4))));
                th = @as(u8, @truncate(@as(u32, c8) & 15));
                v_tc4_th = @as(u8, @bitCast(@as(i8, @truncate(@as(i32, @as(u8, @truncate(@as(u32, tc) *% 4))) | @as(i32, th)))));
                if ((@as(u32, self.state.sof_marker) == 192) and (@as(u32, @as(u8, @truncate(@as(u32, v_tc4_th) & 3))) > 1)) {
                    status = error_bad_dht_marker;
                    continue :sw 1004;
                }
                i = 0;
                continue :sw 1007;
            },
            2 => {
                if (src_ptr == src_end) {
                    status = Status.suspension_short_read;
                    continue :sw 1005;
                }
                t_1 = src_ptr[0];
                src_ptr += 1;
                self.buffers.dht_temp_counts[@intCast(i)] = t_1;
                i +%= 1;
                continue :sw 1007;
            },
            3 => {
                if (src_ptr == src_end) {
                    status = Status.suspension_short_read;
                    continue :sw 1005;
                }
                t_2 = src_ptr[0];
                src_ptr += 1;
                self.state.huff_tables_symbols[@intCast(v_tc4_th)][@intCast(i)] = t_2;
                i +%= 1;
                continue :sw 1010;
            },
            1002 => {
                if (self.state.payload_length > 0) continue :sw 1003 else continue :sw 1012;
            },
            1003 => {
                if (self.state.payload_length < 17) {
                    status = error_bad_dht_marker;
                    continue :sw 1004;
                }
                self.state.payload_length -%= 17;
                resume_point = 1;
                continue :sw 1;
            },
            1004 => {
                src.meta.ri = byteDistance(src_ptr, src.data.ptr);
                return status;
            },
            1005 => {
                self.state.p_decode_dht = if (status.isSuspension()) resume_point else 0;
                self.buffers.s_decode_dht.v_tc4_th = v_tc4_th;
                self.buffers.s_decode_dht.v_total_count = v_total_count;
                self.buffers.s_decode_dht.i = i;
                continue :sw 1004;
            },
            1006 => {
                working_total_count = 0;
                i = 0;
                while (i < 16) {
                    working_total_count = (working_total_count +% (@as(u32, self.buffers.dht_temp_counts[@intCast(i)]))) & 65535;
                    i +%= 1;
                }
                if ((working_total_count <= 0) or (256 < working_total_count)) {
                    status = error_bad_dht_marker;
                    continue :sw 1004;
                }
                v_total_count = working_total_count;
                if (self.state.payload_length < v_total_count) {
                    status = error_bad_dht_marker;
                    continue :sw 1004;
                }
                self.state.payload_length -%= v_total_count;
                i = 0;
                continue :sw 1010;
            },
            1007 => {
                if (i < 16) continue :sw 1008 else continue :sw 1006;
            },
            1008 => {
                resume_point = 2;
                continue :sw 2;
            },
            1009 => {
                while (i < 256) {
                    self.state.huff_tables_symbols[@intCast(v_tc4_th)][@intCast(i)] = 0;
                    i +%= 1;
                }
                if (@as(u32, @as(u8, @truncate(@as(u32, v_tc4_th) & 4))) == 0) {
                    i = 0;
                    while (i < v_total_count) {
                        if (@as(u32, self.state.huff_tables_symbols[@intCast(v_tc4_th)][@intCast(i)]) > 15) {
                            status = error_bad_dht_marker;
                            continue :sw 1004;
                        }
                        i +%= 1;
                    }
                }
                failed = self.calculateHuffTables(v_tc4_th, v_total_count);
                if (failed) {
                    status = error_bad_dht_marker;
                    continue :sw 1004;
                }
                self.state.seen_dht[@intCast(v_tc4_th)] = true;
                continue :sw 1002;
            },
            1010 => {
                if (i < v_total_count) continue :sw 1011 else continue :sw 1009;
            },
            1011 => {
                resume_point = 3;
                continue :sw 3;
            },
            1012 => {
                self.state.p_decode_dht = 0;
                continue :sw 1004;
            },
            else => unreachable,
        }
    }

    fn calculateHuffTables(self: *Decoder, tc4_th: u8, total_count: u32) bool {
        var i: u32 = 0;
        var j: u8 = 0;
        var k: u8 = 0;
        var bit_length_minus_one: u32 = 0;
        var bit_length: u8 = 0;
        var bit_string: u32 = 0;
        var slow: u32 = 0;
        var prefix: u8 = 0;
        var fast: u16 = 0;
        var reps: u32 = 0;
        i = 0;
        k = 0;
        bit_length_minus_one = 0;
        while (i < total_count) {
            while (@as(i32, k) >= @as(i32, self.buffers.dht_temp_counts[@intCast(bit_length_minus_one)])) {
                k = 0;
                bit_length_minus_one = (bit_length_minus_one +% 1) & 15;
            }
            k +%= 1;
            self.buffers.dht_temp_bit_lengths[@intCast(i)] = @as(u8, @truncate(bit_length_minus_one +% 1));
            i +%= 1;
        }
        bit_length = 0;
        bit_string = 0;
        i = 0;
        while (i < total_count) {
            while (@as(i32, bit_length) < @as(i32, self.buffers.dht_temp_bit_lengths[@intCast(i)])) {
                if (@as(u32, bit_length) >= 16) {
                    return true;
                }
                bit_length +%= 1;
                bit_string <<= 1;
            }
            self.buffers.dht_temp_bit_strings[@intCast(i)] = @as(u16, @truncate(bit_string));
            bit_string +%= 1;
            if ((bit_string >> @intCast(@as(i32, bit_length))) > 0) {
                return true;
            }
            i +%= 1;
        }
        k = 0;
        bit_length_minus_one = 0;
        while (true) {
            if (@as(u32, self.buffers.dht_temp_counts[@intCast(bit_length_minus_one)]) == 0) {
                self.state.huff_tables_slow[@intCast(tc4_th)][@intCast(bit_length_minus_one)] = 0;
            } else {
                slow = 255 & ((@as(u32, k)) -% (@as(u32, self.buffers.dht_temp_bit_strings[@intCast(k)])));
                k +%= self.buffers.dht_temp_counts[@intCast(bit_length_minus_one)];
                self.state.huff_tables_slow[@intCast(tc4_th)][@intCast(bit_length_minus_one)] = slow | (((@as(u32, self.buffers.dht_temp_bit_strings[@as(usize, @intCast(@as(u8, @truncate(@as(u32, k) -% 1))))])) +% 1) << 8);
            }
            bit_length_minus_one = (bit_length_minus_one +% 1) & 15;
            if (bit_length_minus_one == 0) {
                break;
            }
        }
        i = 0;
        while (i < 256) {
            self.state.huff_tables_fast[@intCast(tc4_th)][@intCast(i)] = 65535;
            i +%= 1;
        }
        j = 0;
        bit_length_minus_one = 0;
        while (bit_length_minus_one < 8) {
            k = 0;
            while (@as(i32, k) < @as(i32, self.buffers.dht_temp_counts[@intCast(bit_length_minus_one)])) {
                prefix = @as(u8, @truncate((@as(u32, self.buffers.dht_temp_bit_strings[@intCast(j)])) << @intCast(7 -% bit_length_minus_one)));
                fast = @as(u16, @truncate(((bit_length_minus_one +% 1) << 8) | (@as(u32, self.state.huff_tables_symbols[@intCast(tc4_th)][@intCast(j)]))));
                reps = @as(u32, 1) << @intCast(7 -% bit_length_minus_one);
                while (reps > 0) {
                    self.state.huff_tables_fast[@intCast(tc4_th)][@intCast(prefix)] = fast;
                    prefix +%= 1;
                    reps -%= 1;
                }
                k +%= 1;
                j +%= 1;
            }
            bit_length_minus_one +%= 1;
        }
        return false;
    }

    fn decodeSos(self: *Decoder, dst: *PixelBuffer, src: *IoBuffer, workbuf: []u8) Status {
        var status: Status = Status.ok;
        var v_my: u32 = 0;
        var v_mx: u32 = 0;
        var decode_mcu_result: u32 = 0;
        var bitstream_length: u32 = 0;
        var resume_point: u32 = self.state.p_decode_sos;
        if (resume_point != 0) {
            v_my = self.buffers.s_decode_sos.v_my;
            v_mx = self.buffers.s_decode_sos.v_mx;
        }
        sw: switch (resume_point) {
            0 => {
                if (self.state.scan_count >= 32) {
                    status = error_unsupported_scan_count;
                    continue :sw 1001;
                } else if ((self.state.scan_count > 0) and !self.state.expect_multiple_scans) {
                    status = error_bad_scan_count;
                    continue :sw 1001;
                }
                resume_point = 1;
                continue :sw 1;
            },
            1 => {
                status = self.prepareScan(src);
                if (!status.isOk()) {
                    continue :sw 1002;
                }
                self.state.next_restart_marker = 0;
                self.state.mcu_previous_dc_values[0] = 0;
                self.state.mcu_previous_dc_values[1] = 0;
                self.state.mcu_previous_dc_values[2] = 0;
                self.state.mcu_previous_dc_values[3] = 0;
                self.state.restarts_remaining = self.state.restart_interval;
                self.state.eob_run = 0;
                self.state.bitstream_bits = 0;
                self.state.bitstream_n_bits = 0;
                self.state.bitstream_ri = 0;
                self.state.bitstream_wi = 0;
                self.state.bitstream_padding = 12345;
                self.fillBitstream(src);
                v_my = 0;
                continue :sw 1004;
            },
            2 => continue :sw 1013,
            3 => {
                status = self.skipPastTheNextRestartMarker(src);
                if (!status.isOk()) {
                    continue :sw 1002;
                }
                self.state.mcu_previous_dc_values[0] = 0;
                self.state.mcu_previous_dc_values[1] = 0;
                self.state.mcu_previous_dc_values[2] = 0;
                self.state.mcu_previous_dc_values[3] = 0;
                self.state.restarts_remaining = self.state.restart_interval;
                self.state.eob_run = 0;
                self.state.bitstream_bits = 0;
                self.state.bitstream_n_bits = 0;
                self.state.bitstream_ri = 0;
                self.state.bitstream_wi = 0;
                self.state.bitstream_padding = 12345;
                continue :sw 1015;
            },
            1001 => return status,
            1002 => {
                self.state.p_decode_sos = if (status.isSuspension()) resume_point else 0;
                self.buffers.s_decode_sos.v_my = v_my;
                self.buffers.s_decode_sos.v_mx = v_mx;
                continue :sw 1001;
            },
            1003 => {
                self.state.scan_count +|= 1;
                continue :sw 1011;
            },
            1004 => {
                if (v_my < self.state.scan_height_in_mcus) continue :sw 1005 else continue :sw 1003;
            },
            1005 => {
                v_mx = 0;
                continue :sw 1007;
            },
            1006 => {
                v_my +%= 1;
                continue :sw 1004;
            },
            1007 => {
                if (v_mx < self.state.scan_width_in_mcus) continue :sw 1008 else continue :sw 1006;
            },
            1008 => {
                self.state.mcu_current_block = 0;
                self.state.mcu_zig_index = @as(u32, self.state.scan_ss);
                if (@as(u32, self.state.sof_marker) >= 194) {
                    self.loadMcuBlocks(v_mx, v_my, workbuf);
                }
                continue :sw 1010;
            },
            1009 => {
                if (@as(u32, self.state.sof_marker) >= 194) {
                    self.saveMcuBlocks(v_mx, v_my, workbuf);
                }
                if (@as(u32, self.state.restarts_remaining) > 0) continue :sw 1014 else continue :sw 1015;
            },
            1010 => {
                decode_mcu_result = self.decodeMcu(dst, workbuf, v_mx, v_my);
                if (decode_mcu_result == 0) {
                    continue :sw 1009;
                } else if (decode_mcu_result == 1) {} else if (decode_mcu_result == 2) {
                    status = error_internal_error_inconsistent_decoder_state;
                    continue :sw 1001;
                } else {
                    status = self.state.swizzle_immediately_status;
                    if (status.isError()) {
                        continue :sw 1001;
                    } else if (status.isSuspension()) {
                        status = Status.error_cannot_return_a_suspension;
                        continue :sw 1001;
                    }
                    continue :sw 1011;
                }
                continue :sw 1013;
            },
            1011 => {
                self.state.p_decode_sos = 0;
                continue :sw 1001;
            },
            1013 => {
                bitstream_length = self.state.bitstream_wi -% self.state.bitstream_ri;
                self.fillBitstream(src);
                if (bitstream_length < (self.state.bitstream_wi -% self.state.bitstream_ri)) {
                    continue :sw 1010;
                } else if (self.state.bitstream_padding == 0) {
                    status = error_short_sos_bitstream;
                    continue :sw 1001;
                } else if (src.meta.closed and !self.state.bitstream_is_closed) {
                    if (self.state.bitstream_wi < 1024) {
                        bulkMemset(self.buffers.bitstream_buffer[@as(usize, @intCast(self.state.bitstream_wi))..].ptr, 264, 0);
                        self.state.bitstream_wi +%= 264;
                        self.state.bitstream_is_closed = true;
                    }
                    continue :sw 1010;
                }
                status = Status.suspension_short_read;
                resume_point = 2;
                continue :sw 1002;
            },
            1014 => {
                self.state.restarts_remaining -%= 1;
                if (@as(u32, self.state.restarts_remaining) == 0) continue :sw 1016 else continue :sw 1015;
            },
            1015 => {
                v_mx +%= 1;
                continue :sw 1007;
            },
            1016 => {
                resume_point = 3;
                continue :sw 3;
            },
            else => unreachable,
        }
    }

    fn prepareScan(self: *Decoder, src: *IoBuffer) Status {
        var t_0: u8 = 0;
        var t_1: u8 = 0;
        var t_2: u8 = 0;
        var t_3: u8 = 0;
        var t_4: u8 = 0;
        var t_5: u8 = 0;
        var status: Status = Status.ok;
        var c8: u8 = 0;
        var i: u32 = 0;
        var j: u32 = 0;
        var j_max_incl: u32 = 0;
        var failed: bool = false;
        var src_ptr: [*]const u8 = emptyConstPtr(u8);
        var src_base: [*]const u8 = emptyConstPtr(u8);
        var src_start: [*]const u8 = emptyConstPtr(u8);
        var src_end: [*]const u8 = emptyConstPtr(u8);
        src_base = src.data.ptr;
        src_start = src_base + src.meta.ri;
        src_ptr = src_start;
        src_end = src_base + src.meta.wi;
        var resume_point: u32 = self.state.p_prepare_scan;
        if (resume_point != 0) {
            i = self.buffers.s_prepare_scan.i;
        }
        sw: switch (resume_point) {
            0 => {
                if ((self.state.payload_length < 6) or (self.state.payload_length > 12)) {
                    status = error_bad_sos_marker;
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
                c8 = t_0;
                if ((@as(u32, c8) < 1) or (@as(u32, c8) > 4)) {
                    status = error_bad_sos_marker;
                    continue :sw 1001;
                }
                self.state.scan_num_components = @as(u32, c8);
                if ((self.state.scan_num_components > self.state.num_components) or (self.state.payload_length != (4 +% (2 *% self.state.scan_num_components)))) {
                    status = error_bad_sos_marker;
                    continue :sw 1001;
                }
                self.state.payload_length = 0;
                i = 0;
                continue :sw 1004;
            },
            2 => {
                if (src_ptr == src_end) {
                    status = Status.suspension_short_read;
                    continue :sw 1002;
                }
                t_1 = src_ptr[0];
                src_ptr += 1;
                c8 = t_1;
                j = 0;
                while (true) {
                    if (j >= self.state.num_components) {
                        status = error_bad_sos_marker;
                        continue :sw 1001;
                    }
                    if (@as(i32, c8) == @as(i32, self.state.components_c[@intCast(j)])) {
                        if (!(self.state.seen_dqt[@as(usize, @intCast(self.state.components_tq[@intCast(j)]))])) {
                            status = error_missing_quantization_table;
                            continue :sw 1001;
                        }
                        self.state.scan_comps_cselector[@intCast(i)] = @as(u8, @truncate(j));
                        break;
                    }
                    j +%= 1;
                }
                j = 0;
                while (j < i) {
                    if (@as(i32, self.state.scan_comps_cselector[@intCast(i)]) == @as(i32, self.state.scan_comps_cselector[@intCast(j)])) {
                        status = error_bad_sos_marker;
                        continue :sw 1001;
                    }
                    j +%= 1;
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
                c8 = t_2;
                if ((@as(u32, @as(u8, @bitCast(@as(i8, @truncate(@as(i32, c8) >> 4))))) > 3) or (@as(u32, @as(u8, @truncate(@as(u32, c8) & 15))) > 3)) {
                    status = error_bad_sos_marker;
                    continue :sw 1001;
                }
                self.state.scan_comps_td[@intCast(i)] = @as(u8, @bitCast(@as(i8, @truncate(@as(i32, c8) >> 4))));
                self.state.scan_comps_ta[@intCast(i)] = @as(u8, @truncate(@as(u32, c8) & 15));
                if (@as(u32, self.state.sof_marker) == 192) {
                    if ((@as(u32, self.state.scan_comps_td[@intCast(i)]) > 1) or (@as(u32, self.state.scan_comps_ta[@intCast(i)]) > 1)) {
                        status = error_bad_sos_marker;
                        continue :sw 1001;
                    }
                }
                i +%= 1;
                continue :sw 1004;
            },
            4 => {
                if (self.buffers.s_prepare_scan.scratch > (byteDistance(src_end, src_ptr))) {
                    self.buffers.s_prepare_scan.scratch -%= byteDistance(src_end, src_ptr);
                    src_ptr = src_end;
                    status = Status.suspension_short_read;
                    continue :sw 1002;
                }
                src_ptr += @as(usize, @intCast(self.buffers.s_prepare_scan.scratch));
                self.state.scan_ss = 0;
                self.state.scan_se = 63;
                self.state.scan_ah = 0;
                self.state.scan_al = 0;
                continue :sw 1007;
            },
            5 => {
                if (src_ptr == src_end) {
                    status = Status.suspension_short_read;
                    continue :sw 1002;
                }
                t_3 = src_ptr[0];
                src_ptr += 1;
                c8 = t_3;
                if (@as(u32, c8) > 63) {
                    status = error_bad_sos_marker;
                    continue :sw 1001;
                }
                self.state.scan_ss = c8;
                resume_point = 6;
                continue :sw 6;
            },
            6 => {
                if (src_ptr == src_end) {
                    status = Status.suspension_short_read;
                    continue :sw 1002;
                }
                t_4 = src_ptr[0];
                src_ptr += 1;
                c8 = t_4;
                if ((@as(u32, c8) > 63) or (@as(i32, c8) < @as(i32, self.state.scan_ss))) {
                    status = error_bad_sos_marker;
                    continue :sw 1001;
                }
                self.state.scan_se = c8;
                resume_point = 7;
                continue :sw 7;
            },
            7 => {
                if (src_ptr == src_end) {
                    status = Status.suspension_short_read;
                    continue :sw 1002;
                }
                t_5 = src_ptr[0];
                src_ptr += 1;
                c8 = t_5;
                if ((@as(u32, @as(u8, @bitCast(@as(i8, @truncate(@as(i32, c8) >> 4))))) > 14) or (@as(u32, @as(u8, @truncate(@as(u32, c8) & 15))) > 13)) {
                    status = error_bad_sos_marker;
                    continue :sw 1001;
                }
                self.state.scan_ah = @as(u8, @bitCast(@as(i8, @truncate(@as(i32, c8) >> 4))));
                self.state.scan_al = @as(u8, @truncate(@as(u32, c8) & 15));
                if (@as(u32, self.state.scan_ah) > 0) {
                    if (@as(i32, @as(u8, @truncate(@as(u32, self.state.scan_ah) -% 1))) != @as(i32, self.state.scan_al)) {
                        status = error_bad_sos_marker;
                        continue :sw 1001;
                    }
                }
                if (@as(u32, self.state.scan_ss) == 0) {
                    if (@as(u32, self.state.scan_se) != 0) {
                        status = error_bad_sos_marker;
                        continue :sw 1001;
                    } else if (@as(u32, self.state.scan_ah) == 0) {
                        self.state.call_decode_mcu = decodeMcuProgressiveDcHighBits;
                    } else {
                        self.state.call_decode_mcu = decodeMcuProgressiveDcLowBit;
                    }
                } else {
                    if (self.state.scan_num_components != 1) {
                        status = error_bad_sos_marker;
                        continue :sw 1001;
                    } else if (@as(u32, self.state.scan_ah) == 0) {
                        self.state.call_decode_mcu = decodeMcuProgressiveAcHighBits;
                    } else {
                        self.state.call_decode_mcu = decodeMcuProgressiveAcLowBit;
                    }
                }
                continue :sw 1007;
            },
            8 => {
                status = self.useDefaultHuffmanTable(self.state.scan_comps_td[@intCast(i)]);
                if (!status.isOk()) {
                    continue :sw 1002;
                }
                continue :sw 1013;
            },
            9 => {
                status = self.useDefaultHuffmanTable(@as(u8, @truncate(4 | @as(u32, self.state.scan_comps_ta[@intCast(i)]))));
                if (!status.isOk()) {
                    continue :sw 1002;
                }
                continue :sw 1015;
            },
            1001 => {
                src.meta.ri = byteDistance(src_ptr, src.data.ptr);
                return status;
            },
            1002 => {
                self.state.p_prepare_scan = if (status.isSuspension()) resume_point else 0;
                self.buffers.s_prepare_scan.i = i;
                continue :sw 1001;
            },
            1003 => {
                if (self.state.scan_count == 0) {
                    self.state.expect_multiple_scans = (@as(u32, self.state.sof_marker) >= 194) or (self.state.scan_num_components < self.state.num_components);
                }
                if (@as(u32, self.state.sof_marker) < 194) continue :sw 1006 else continue :sw 1008;
            },
            1004 => {
                if (i < self.state.scan_num_components) continue :sw 1005 else continue :sw 1003;
            },
            1005 => {
                resume_point = 2;
                continue :sw 2;
            },
            1006 => {
                self.buffers.s_prepare_scan.scratch = 3;
                resume_point = 4;
                continue :sw 4;
            },
            1007 => {
                i = 0;
                continue :sw 1010;
            },
            1008 => {
                resume_point = 5;
                continue :sw 5;
            },
            1009 => {
                if (self.state.scan_num_components == 1) {
                    self.calculateSingleComponentScanFields();
                } else {
                    failed = self.calculateMultipleComponentScanFields();
                    if (failed) {
                        status = error_bad_sos_marker;
                        continue :sw 1001;
                    }
                }
                self.state.p_prepare_scan = 0;
                continue :sw 1001;
            },
            1010 => {
                if (i < self.state.scan_num_components) continue :sw 1011 else continue :sw 1009;
            },
            1011 => {
                if ((@as(u32, self.state.scan_ss) == 0) and !(self.state.seen_dht[@as(usize, @intCast(self.state.scan_comps_td[@intCast(i)]))])) continue :sw 1012 else continue :sw 1013;
            },
            1012 => {
                resume_point = 8;
                continue :sw 8;
            },
            1013 => {
                if ((@as(u32, self.state.scan_se) != 0) and !(self.state.seen_dht[@as(usize, @intCast(@as(u8, @truncate(4 | @as(u32, self.state.scan_comps_ta[@intCast(i)])))))])) continue :sw 1014 else continue :sw 1015;
            },
            1014 => {
                resume_point = 9;
                continue :sw 9;
            },
            1015 => {
                j = @as(u32, self.state.scan_ss);
                j_max_incl = @as(u32, @as(u8, @min(self.state.scan_se, 9)));
                while (j <= j_max_incl) {
                    self.state.block_smoothing_lowest_scan_al[@as(usize, @intCast(self.state.scan_comps_cselector[@intCast(i)]))][@intCast(j)] = self.state.scan_al;
                    j +%= 1;
                }
                i +%= 1;
                continue :sw 1010;
            },
            else => unreachable,
        }
    }

    fn useDefaultHuffmanTable(self: *Decoder, tc4_th: u8) Status {
        var status: Status = .{};
        var data: []u8 = &.{};
        var u_r: IoBuffer = .{};
        var v_r: ?*IoBuffer = null;
        var r_ptr: [*]const u8 = emptyConstPtr(u8);
        var r_base: [*]const u8 = emptyConstPtr(u8);
        var r_start: [*]const u8 = emptyConstPtr(u8);
        var r_end: [*]const u8 = emptyConstPtr(u8);
        var v_status: Status = .{};
        var o_0_v_r: ?*IoBuffer = null;
        var o_0_iop_v_r: [*]const u8 = emptyConstPtr(u8);
        var o_0_io0_v_r: [*]const u8 = emptyConstPtr(u8);
        var o_0_io1_v_r: [*]const u8 = emptyConstPtr(u8);
        var o_0_io2_v_r: [*]const u8 = emptyConstPtr(u8);
        var t_0: Status = .{};
        sw: switch (@as(u32, 900)) {
            900 => {
                status = Status.ok;
                data = &.{};
                u_r = IoBuffer{};
                v_r = &u_r;
                r_ptr = emptyConstPtr(u8);
                r_base = emptyConstPtr(u8);
                r_start = emptyConstPtr(u8);
                r_end = emptyConstPtr(u8);
                v_status = Status.ok;
                if (@as(u32, tc4_th) == 0) {
                    data = @constCast(@as([*]const u8, &DEFAULT_HUFF_TABLE_DC_LUMA))[0..29];
                } else if (@as(u32, tc4_th) == 1) {
                    data = @constCast(@as([*]const u8, &DEFAULT_HUFF_TABLE_DC_CHROMA))[0..29];
                } else if (@as(u32, tc4_th) == 4) {
                    data = @constCast(@as([*]const u8, &DEFAULT_HUFF_TABLE_AC_LUMA))[0..179];
                } else if (@as(u32, tc4_th) == 5) {
                    data = @constCast(@as([*]const u8, &DEFAULT_HUFF_TABLE_AC_CHROMA))[0..179];
                } else {
                    status = error_missing_huffman_table;
                    continue :sw 1000;
                }
                {
                    o_0_v_r = v_r;
                    o_0_iop_v_r = r_ptr;
                    o_0_io0_v_r = r_base;
                    o_0_io1_v_r = r_start;
                    o_0_io2_v_r = r_end;
                    v_r = privIoReaderSet(&u_r, &r_ptr, &r_base, &r_start, &r_end, data, 0);
                    self.state.payload_length = @as(u32, @truncate(data.len & 65535));
                    {
                        t_0 = self.decodeDht(v_r.?);
                        v_status = t_0;
                    }
                    v_r = o_0_v_r;
                    r_ptr = o_0_iop_v_r;
                    r_base = o_0_io0_v_r;
                    r_start = o_0_io1_v_r;
                    r_end = o_0_io2_v_r;
                }
                status = v_status;
                if (status.isError()) {
                    continue :sw 1000;
                } else if (status.isSuspension()) {
                    status = Status.error_cannot_return_a_suspension;
                    continue :sw 1000;
                }
                continue :sw 1000;
            },
            1000 => return status,
            else => unreachable,
        }
    }

    fn calculateSingleComponentScanFields(self: *Decoder) void {
        var v_csel: u8 = 0;
        self.state.scan_comps_bx_offset[0] = 0;
        self.state.scan_comps_by_offset[0] = 0;
        self.state.mcu_num_blocks = 1;
        self.state.mcu_blocks_sselector[0] = 0;
        v_csel = self.state.scan_comps_cselector[0];
        self.state.mcu_blocks_offset[0] = self.state.components_workbuf_offsets[@intCast(v_csel)];
        self.state.mcu_blocks_mx_mul[0] = 8;
        self.state.mcu_blocks_my_mul[0] = 8 *% self.state.components_workbuf_widths[@intCast(v_csel)];
        self.state.mcu_blocks_dc_hselector[0] = self.state.scan_comps_td[0];
        self.state.mcu_blocks_ac_hselector[0] = @as(u8, @truncate(4 | @as(u32, self.state.scan_comps_ta[0])));
        self.state.scan_width_in_mcus = self.quantizeDimension(self.state.width, self.state.components_h[@intCast(v_csel)], self.state.max_incl_components_h);
        self.state.scan_height_in_mcus = self.quantizeDimension(self.state.height, self.state.components_v[@intCast(v_csel)], self.state.max_incl_components_v);
        return;
    }

    fn calculateMultipleComponentScanFields(self: *Decoder) bool {
        var i: u32 = 0;
        var v_h: u32 = 0;
        var v: u32 = 0;
        var hv: u32 = 0;
        var total_hv: u32 = 0;
        var v_b: u32 = 0;
        var bx_offset: u32 = 0;
        var by_offset: u32 = 0;
        var sibo: u32 = 0;
        var ssel: u8 = 0;
        var v_csel: u8 = 0;
        total_hv = 0;
        i = 0;
        v_b = 0;
        bx_offset = 0;
        by_offset = 0;
        while (i < self.state.scan_num_components) {
            v_h = @as(u32, self.state.components_h[@as(usize, @intCast(self.state.scan_comps_cselector[@intCast(i)]))]);
            v = @as(u32, self.state.components_v[@as(usize, @intCast(self.state.scan_comps_cselector[@intCast(i)]))]);
            hv = (@as(u32, self.state.components_h[@as(usize, @intCast(self.state.scan_comps_cselector[@intCast(i)]))])) *% (@as(u32, self.state.components_v[@as(usize, @intCast(self.state.scan_comps_cselector[@intCast(i)]))]));
            self.state.swizzle_immediately_c_offsets[@intCast(i)] = 64 *% total_hv;
            total_hv +%= hv;
            while (hv > 0) {
                self.state.scan_comps_bx_offset[@as(usize, @intCast(v_b & 15))] = @as(u8, @truncate(bx_offset & 3));
                self.state.scan_comps_by_offset[@as(usize, @intCast(v_b & 15))] = @as(u8, @truncate(by_offset & 3));
                self.state.mcu_blocks_sselector[@as(usize, @intCast(v_b & 15))] = @as(u8, @truncate(i));
                v_b +%= 1;
                bx_offset +%= 1;
                if (bx_offset == v_h) {
                    bx_offset = 0;
                    by_offset +%= 1;
                    if (by_offset == v) {
                        by_offset = 0;
                    }
                }
                hv -%= 1;
            }
            i +%= 1;
        }
        if (total_hv > 10) {
            return true;
        }
        self.state.mcu_num_blocks = total_hv;
        self.state.swizzle_immediately_c_offsets[@intCast(self.state.scan_num_components)] = 64 *% total_hv;
        v_b = 0;
        while (v_b < self.state.mcu_num_blocks) {
            ssel = self.state.mcu_blocks_sselector[@intCast(v_b)];
            v_csel = self.state.scan_comps_cselector[@intCast(ssel)];
            self.state.mcu_blocks_offset[@intCast(v_b)] = (self.state.components_workbuf_offsets[@intCast(v_csel)] +% (8 *% (@as(u64, self.state.scan_comps_bx_offset[@intCast(v_b)])))) +% ((8 *% (@as(u64, self.state.scan_comps_by_offset[@intCast(v_b)]))) *% (@as(u64, self.state.components_workbuf_widths[@intCast(v_csel)])));
            self.state.mcu_blocks_mx_mul[@intCast(v_b)] = 8 *% (@as(u32, self.state.components_h[@intCast(v_csel)]));
            self.state.mcu_blocks_my_mul[@intCast(v_b)] = (8 *% (@as(u32, self.state.components_v[@intCast(v_csel)]))) *% self.state.components_workbuf_widths[@intCast(v_csel)];
            self.state.mcu_blocks_dc_hselector[@intCast(v_b)] = self.state.scan_comps_td[@intCast(ssel)];
            self.state.mcu_blocks_ac_hselector[@intCast(v_b)] = @as(u8, @truncate(4 | @as(u32, self.state.scan_comps_ta[@intCast(ssel)])));
            sibo = self.state.swizzle_immediately_c_offsets[@intCast(v_csel)] +% ((8 *% (@as(u32, self.state.scan_comps_bx_offset[@intCast(v_b)]))) +% ((64 *% (@as(u32, self.state.scan_comps_by_offset[@intCast(v_b)]))) *% (@as(u32, self.state.components_h[@intCast(v_csel)]))));
            self.state.swizzle_immediately_b_offsets[@intCast(v_b)] = @as(u32, @min(sibo, 576));
            v_b +%= 1;
        }
        self.state.scan_width_in_mcus = self.state.width_in_mcus;
        self.state.scan_height_in_mcus = self.state.height_in_mcus;
        return false;
    }

    fn fillBitstream(self: *Decoder, src: *IoBuffer) void {
        var wi: u32 = 0;
        var c8: u8 = 0;
        var new_wi: u32 = 0;
        var src_ptr: [*]const u8 = emptyConstPtr(u8);
        var src_base: [*]const u8 = emptyConstPtr(u8);
        var src_start: [*]const u8 = emptyConstPtr(u8);
        var src_end: [*]const u8 = emptyConstPtr(u8);
        src_base = src.data.ptr;
        src_start = src_base + src.meta.ri;
        src_ptr = src_start;
        src_end = src_base + src.meta.wi;
        if (self.state.bitstream_ri <= 0) {} else if (self.state.bitstream_ri >= self.state.bitstream_wi) {
            self.state.bitstream_ri = 0;
            self.state.bitstream_wi = 0;
        } else {
            wi = self.state.bitstream_wi -% self.state.bitstream_ri;
            _ = privSliceU8CopyFromSlice(self.buffers.bitstream_buffer[0..2048], self.buffers.bitstream_buffer[@as(usize, @intCast(self.state.bitstream_ri))..@as(usize, @intCast(self.state.bitstream_wi))]);
            self.state.bitstream_ri = 0;
            self.state.bitstream_wi = wi;
        }
        wi = self.state.bitstream_wi;
        while ((wi < 2048) and ((byteDistance(src_end, src_ptr)) > 0)) {
            c8 = peekU8(src_ptr);
            if (@as(u32, c8) < 255) {
                self.buffers.bitstream_buffer[@intCast(wi)] = c8;
                wi +%= 1;
                src_ptr += 1;
                continue;
            } else if ((byteDistance(src_end, src_ptr)) <= 1) {
                break;
            }
            c8 = src_ptr[1];
            if (@as(u32, c8) == 0) {
                self.buffers.bitstream_buffer[@intCast(wi)] = 255;
                wi +%= 1;
                src_ptr += 2;
                continue;
            } else if (@as(u32, c8) < 255) {
                break;
            }
            src_ptr += 1;
        }
        if ((byteDistance(src_end, src_ptr)) > 1) {
            if ((@as(u32, peekU8(src_ptr)) >= 255) and (@as(u32, @as(u16, @bitCast(@as(i16, @truncate(@as(i32, peekU16LE(src_ptr)) >> 8))))) > 0)) {
                new_wi = @as(u32, @min(wi, 1784)) +% 264;
                new_wi = @as(u32, @min(new_wi, wi +% self.state.bitstream_padding));
                if (wi < new_wi) {
                    self.state.bitstream_padding -|= new_wi -% wi;
                    bulkMemset(self.buffers.bitstream_buffer[@as(usize, @intCast(wi))..].ptr, @as(usize, @intCast(new_wi -% wi)), 0);
                    wi = new_wi;
                }
            }
        }
        self.state.bitstream_wi = wi;
        src.meta.ri = byteDistance(src_ptr, src.data.ptr);
        return;
    }

    fn loadMcuBlocksForSingleComponent(self: *Decoder, mx: u32, my: u32, workbuf: []u8, csel: u32) void {
        self.state.call_load_mcu_blocks_for_single_component(self, mx, my, workbuf, csel);
        return;
    }

    fn loadMcuBlocksForSingleComponentDefault(self: *Decoder, mx: u32, my: u32, workbuf: []u8, csel: u32) void {
        var stride16: u64 = 0;
        var v_offset: u64 = 0;
        stride16 = @as(u64, self.state.components_workbuf_widths[@intCast(csel)] *% 16);
        v_offset = (self.state.components_workbuf_offsets[@as(usize, @intCast(csel | 4))] +% ((@as(u64, mx)) *% 128)) +% ((@as(u64, my)) *% stride16);
        if (v_offset <= workbuf.len) {
            bulkLoadHostEndian(&self.buffers.mcu_blocks[0], 1 *% 128, subsliceI(workbuf, v_offset));
        }
        return;
    }

    fn loadMcuBlocks(self: *Decoder, mx: u32, my: u32, workbuf: []u8) void {
        var v_b: u32 = 0;
        var v_csel: u8 = 0;
        var v_h: u64 = 0;
        var v: u64 = 0;
        var stride16: u64 = 0;
        var v_offset: u64 = 0;
        v_h = 1;
        v = 1;
        v_b = 0;
        while (v_b < self.state.mcu_num_blocks) {
            v_csel = self.state.scan_comps_cselector[@as(usize, @intCast(self.state.mcu_blocks_sselector[@intCast(v_b)]))];
            if (self.state.scan_num_components > 1) {
                v_h = @as(u64, self.state.components_h[@intCast(v_csel)]);
                v = @as(u64, self.state.components_v[@intCast(v_csel)]);
            }
            stride16 = @as(u64, self.state.components_workbuf_widths[@intCast(v_csel)] *% 16);
            v_offset = (self.state.components_workbuf_offsets[@as(usize, @intCast(@as(u8, @truncate(@as(u32, v_csel) | 4))))] +% (((v_h *% (@as(u64, mx))) +% (@as(u64, self.state.scan_comps_bx_offset[@intCast(v_b)]))) *% 128)) +% (((v *% (@as(u64, my))) +% (@as(u64, self.state.scan_comps_by_offset[@intCast(v_b)]))) *% stride16);
            if (v_offset <= workbuf.len) {
                bulkLoadHostEndian(&self.buffers.mcu_blocks[@intCast(v_b)], 1 *% 128, subsliceI(workbuf, v_offset));
            }
            v_b +%= 1;
        }
        return;
    }

    fn saveMcuBlocks(self: *Decoder, mx: u32, my: u32, workbuf: []u8) void {
        var v_b: u32 = 0;
        var v_csel: u8 = 0;
        var v_h: u64 = 0;
        var v: u64 = 0;
        var stride16: u64 = 0;
        var v_offset: u64 = 0;
        v_h = 1;
        v = 1;
        v_b = 0;
        while (v_b < self.state.mcu_num_blocks) {
            v_csel = self.state.scan_comps_cselector[@as(usize, @intCast(self.state.mcu_blocks_sselector[@intCast(v_b)]))];
            if (self.state.scan_num_components > 1) {
                v_h = @as(u64, self.state.components_h[@intCast(v_csel)]);
                v = @as(u64, self.state.components_v[@intCast(v_csel)]);
            }
            stride16 = @as(u64, self.state.components_workbuf_widths[@intCast(v_csel)] *% 16);
            v_offset = (self.state.components_workbuf_offsets[@as(usize, @intCast(@as(u8, @truncate(@as(u32, v_csel) | 4))))] +% (((v_h *% (@as(u64, mx))) +% (@as(u64, self.state.scan_comps_bx_offset[@intCast(v_b)]))) *% 128)) +% (((v *% (@as(u64, my))) +% (@as(u64, self.state.scan_comps_by_offset[@intCast(v_b)]))) *% stride16);
            if (v_offset <= workbuf.len) {
                bulkSaveHostEndian(&self.buffers.mcu_blocks[@intCast(v_b)], 1 *% 128, subsliceI(workbuf, v_offset));
            }
            v_b +%= 1;
        }
        return;
    }

    fn skipPastTheNextRestartMarker(self: *Decoder, src: *IoBuffer) Status {
        var status: Status = Status.ok;
        var c8: u8 = 0;
        var src_ptr: [*]const u8 = emptyConstPtr(u8);
        var src_base: [*]const u8 = emptyConstPtr(u8);
        var src_start: [*]const u8 = emptyConstPtr(u8);
        var src_end: [*]const u8 = emptyConstPtr(u8);
        src_base = src.data.ptr;
        src_start = src_base + src.meta.ri;
        src_ptr = src_start;
        src_end = src_base + src.meta.wi;
        var resume_point: u32 = self.state.p_skip_past_the_next_restart_marker;
        sw: switch (resume_point) {
            0, 1 => continue :sw 1002,
            1001 => {
                self.state.next_restart_marker = @as(u8, @truncate(@as(u32, @as(u8, @truncate(@as(u32, self.state.next_restart_marker) +% 1))) & 7));
                continue :sw 1006;
            },
            1002 => {
                if ((byteDistance(src_end, src_ptr)) < 2) continue :sw 1003 else continue :sw 1005;
            },
            1003 => {
                status = Status.suspension_short_read;
                resume_point = 1;
                self.state.p_skip_past_the_next_restart_marker = if (status.isSuspension()) resume_point else 0;
                continue :sw 1007;
            },
            1005 => {
                if (@as(u32, peekU8(src_ptr)) < 255) {
                    src_ptr += 1;
                    continue :sw 1002;
                }
                c8 = @as(u8, @truncate(@as(u16, @bitCast(@as(i16, @truncate(@as(i32, peekU16LE(src_ptr)) >> 8))))));
                if (@as(u32, c8) < 192) {
                    src_ptr += 2;
                    continue :sw 1002;
                } else if ((@as(u32, c8) < 208) or (215 < @as(u32, c8))) {
                    continue :sw 1001;
                }
                c8 &= 7;
                if ((@as(i32, self.state.next_restart_marker) == @as(i32, @as(u8, @truncate(@as(u32, @as(u8, @truncate(@as(u32, c8) +% 1))) & 7)))) or (@as(i32, self.state.next_restart_marker) == @as(i32, @as(u8, @truncate(@as(u32, @as(u8, @truncate(@as(u32, c8) +% 2))) & 7))))) {
                    continue :sw 1001;
                } else if ((@as(i32, self.state.next_restart_marker) == @as(i32, @as(u8, @truncate(@as(u32, @as(u8, @truncate(@as(u32, c8) +% 7))) & 7)))) or (@as(i32, self.state.next_restart_marker) == @as(i32, @as(u8, @truncate(@as(u32, @as(u8, @truncate(@as(u32, c8) +% 6))) & 7))))) {
                    src_ptr += 2;
                    continue :sw 1002;
                } else {
                    src_ptr += 2;
                    continue :sw 1001;
                }
                continue :sw 1002;
            },
            1006 => {
                self.state.p_skip_past_the_next_restart_marker = 0;
                continue :sw 1007;
            },
            1007 => {
                src.meta.ri = byteDistance(src_ptr, src.data.ptr);
                return status;
            },
            else => unreachable,
        }
    }

    fn applyProgressiveIdct(self: *Decoder, workbuf: []u8) void {
        var v_csel: u32 = 0;
        var block_smoothing_applicable: bool = false;
        var scan_width_in_mcus: u32 = 0;
        var scan_height_in_mcus: u32 = 0;
        var mcu_blocks_mx_mul_0: u32 = 0;
        var mcu_blocks_my_mul_0: u32 = 0;
        var v_my: u32 = 0;
        var v_mx: u32 = 0;
        var v_stride: u64 = 0;
        var v_offset: u64 = 0;
        var stashed_mcu_blocks_0: [128]u8 = @splat(0);
        bulkSaveHostEndian(&self.buffers.mcu_blocks[0], 1 *% 128, @as([*]u8, &stashed_mcu_blocks_0)[0..128]);
        block_smoothing_applicable = true;
        v_csel = 0;
        while (v_csel < self.state.num_components) {
            if ((@as(u32, self.state.block_smoothing_lowest_scan_al[@intCast(v_csel)][0]) >= 16) or self.topLeftQuantsHasZero(@as(u32, self.state.components_tq[@intCast(v_csel)]))) {
                block_smoothing_applicable = false;
            }
            v_csel +%= 1;
        }
        v_csel = 0;
        while (v_csel < self.state.num_components) {
            scan_width_in_mcus = self.quantizeDimension(self.state.width, self.state.components_h[@intCast(v_csel)], self.state.max_incl_components_h);
            scan_height_in_mcus = self.quantizeDimension(self.state.height, self.state.components_v[@intCast(v_csel)], self.state.max_incl_components_v);
            mcu_blocks_mx_mul_0 = 8;
            mcu_blocks_my_mul_0 = 8 *% self.state.components_workbuf_widths[@intCast(v_csel)];
            if (block_smoothing_applicable and (0 != @as(u32, @bitCast((((((((@as(i32, self.state.block_smoothing_lowest_scan_al[@intCast(v_csel)][1]) | @as(i32, self.state.block_smoothing_lowest_scan_al[@intCast(v_csel)][2])) | @as(i32, self.state.block_smoothing_lowest_scan_al[@intCast(v_csel)][3])) | @as(i32, self.state.block_smoothing_lowest_scan_al[@intCast(v_csel)][4])) | @as(i32, self.state.block_smoothing_lowest_scan_al[@intCast(v_csel)][5])) | @as(i32, self.state.block_smoothing_lowest_scan_al[@intCast(v_csel)][6])) | @as(i32, self.state.block_smoothing_lowest_scan_al[@intCast(v_csel)][8])) | @as(i32, self.state.block_smoothing_lowest_scan_al[@intCast(v_csel)][8])) | @as(i32, self.state.block_smoothing_lowest_scan_al[@intCast(v_csel)][9]))))) {
                self.state.call_load_mcu_blocks_for_single_component = loadMcuBlocksForSingleComponentSmooth;
                self.state.block_smoothing_mx_max_incl = scan_width_in_mcus -| 1;
                self.state.block_smoothing_my_max_incl = scan_height_in_mcus -| 1;
            } else {
                self.state.call_load_mcu_blocks_for_single_component = loadMcuBlocksForSingleComponentDefault;
            }
            v_my = 0;
            while (v_my < scan_height_in_mcus) {
                v_mx = 0;
                while (v_mx < scan_width_in_mcus) {
                    self.loadMcuBlocksForSingleComponent(v_mx, v_my, workbuf, v_csel);
                    v_stride = @as(u64, self.state.components_workbuf_widths[@intCast(v_csel)]);
                    v_offset = (self.state.components_workbuf_offsets[@intCast(v_csel)] +% ((@as(u64, mcu_blocks_mx_mul_0)) *% (@as(u64, v_mx)))) +% ((@as(u64, mcu_blocks_my_mul_0)) *% (@as(u64, v_my)));
                    if (v_offset <= workbuf.len) {
                        self.decodeIdct(subsliceI(workbuf, v_offset), v_stride, @as(u32, self.state.components_tq[@intCast(v_csel)]));
                    }
                    v_mx +%= 1;
                }
                v_my +%= 1;
            }
            v_csel +%= 1;
        }
        bulkLoadHostEndian(&self.buffers.mcu_blocks[0], 1 *% 128, @as([*]u8, &stashed_mcu_blocks_0)[0..128]);
        return;
    }

    fn swizzleGray(self: *Decoder, dst: *PixelBuffer, arg_workbuf: []u8, x0: u32, x1: u32, y0: u32, y1: u32, stride: u64) Status {
        var workbuf: []u8 = arg_workbuf;
        var dst_pixfmt: PixelFormat = .{};
        var dst_bits_per_pixel: u32 = 0;
        var v_dst_bytes_per_pixel: u32 = 0;
        var v_x0: u64 = 0;
        var v_x1: u64 = 0;
        var tab: TableU8 = .{};
        var v_dst: []u8 = &.{};
        var y: u32 = 0;
        var v_y1: u32 = 0;
        dst_pixfmt = dst.pixelFormat();
        dst_bits_per_pixel = dst_pixfmt.bitsPerPixel();
        if ((dst_bits_per_pixel & 7) != 0) {
            return Status.error_unsupported_option;
        }
        v_dst_bytes_per_pixel = dst_bits_per_pixel / 8;
        v_x0 = @as(u64, v_dst_bytes_per_pixel *% @as(u32, @min(x0, self.state.width)));
        v_x1 = @as(u64, v_dst_bytes_per_pixel *% @as(u32, @min(x1, self.state.width)));
        tab = dst.plane(0);
        y = y0;
        v_y1 = @as(u32, @min(y1, self.state.height));
        while (y < v_y1) {
            v_dst = privTableU8RowU32(tab, y);
            if (v_x1 < v_dst.len) {
                v_dst = subsliceJ(v_dst, v_x1);
            }
            if (v_x0 < v_dst.len) {
                v_dst = subsliceI(v_dst, v_x0);
            } else {
                v_dst = &.{};
            }
            _ = self.state.swizzler.swizzleInterleavedFromSlice(v_dst, dst.paletteOrElse(self.buffers.dst_palette[0..1024]), workbuf);
            if (stride <= workbuf.len) {
                workbuf = subsliceI(workbuf, stride);
            } else {
                workbuf = &.{};
            }
            y +%= 1;
        }
        return Status.ok;
    }

    fn swizzleColorful(self: *Decoder, dst: *PixelBuffer, workbuf: []u8, x0: u32, x1: u32, y0: u32, y1: u32) Status {
        var i: u64 = 0;
        var j: u64 = 0;
        var src0: []u8 = &.{};
        var src1: []u8 = &.{};
        var src2: []u8 = &.{};
        var src3: []u8 = &.{};
        var width0: u32 = 0;
        var width1: u32 = 0;
        var width2: u32 = 0;
        var width3: u32 = 0;
        var height0: u32 = 0;
        var height1: u32 = 0;
        var height2: u32 = 0;
        var height3: u32 = 0;
        var ycc_upsampling: u8 = 0;
        var v_status: Status = Status.ok;
        if (self.state.swizzle_immediately) {
            i = @as(u64, self.state.swizzle_immediately_c_offsets[0]);
            j = @as(u64, self.state.swizzle_immediately_c_offsets[1]);
            if ((i <= j) and (j <= 640)) {
                src0 = self.buffers.swizzle_immediately_buffer[@intCast(i)..@intCast(j)];
                width0 = 8 *% (@as(u32, self.state.components_h[0]));
                height0 = 8 *% (@as(u32, self.state.components_v[0]));
            }
            i = @as(u64, self.state.swizzle_immediately_c_offsets[1]);
            j = @as(u64, self.state.swizzle_immediately_c_offsets[2]);
            if ((i <= j) and (j <= 640)) {
                src1 = self.buffers.swizzle_immediately_buffer[@intCast(i)..@intCast(j)];
                width1 = 8 *% (@as(u32, self.state.components_h[1]));
                height1 = 8 *% (@as(u32, self.state.components_v[1]));
            }
            i = @as(u64, self.state.swizzle_immediately_c_offsets[2]);
            j = @as(u64, self.state.swizzle_immediately_c_offsets[3]);
            if ((i <= j) and (j <= 640)) {
                src2 = self.buffers.swizzle_immediately_buffer[@intCast(i)..@intCast(j)];
                width2 = 8 *% (@as(u32, self.state.components_h[2]));
                height2 = 8 *% (@as(u32, self.state.components_v[2]));
            }
            i = @as(u64, self.state.swizzle_immediately_c_offsets[3]);
            j = @as(u64, self.state.swizzle_immediately_c_offsets[4]);
            if ((i <= j) and (j <= 640)) {
                src3 = self.buffers.swizzle_immediately_buffer[@intCast(i)..@intCast(j)];
                width3 = 8 *% (@as(u32, self.state.components_h[3]));
                height3 = 8 *% (@as(u32, self.state.components_v[3]));
            }
        } else {
            if ((self.state.components_workbuf_offsets[0] <= self.state.components_workbuf_offsets[1]) and (self.state.components_workbuf_offsets[1] <= workbuf.len)) {
                src0 = subsliceIJ(workbuf, self.state.components_workbuf_offsets[0], self.state.components_workbuf_offsets[1]);
                width0 = self.state.components_workbuf_widths[0];
                height0 = self.state.components_workbuf_heights[0];
            }
            if ((self.state.components_workbuf_offsets[1] <= self.state.components_workbuf_offsets[2]) and (self.state.components_workbuf_offsets[2] <= workbuf.len)) {
                src1 = subsliceIJ(workbuf, self.state.components_workbuf_offsets[1], self.state.components_workbuf_offsets[2]);
                width1 = self.state.components_workbuf_widths[1];
                height1 = self.state.components_workbuf_heights[1];
            }
            if ((self.state.components_workbuf_offsets[2] <= self.state.components_workbuf_offsets[3]) and (self.state.components_workbuf_offsets[3] <= workbuf.len)) {
                src2 = subsliceIJ(workbuf, self.state.components_workbuf_offsets[2], self.state.components_workbuf_offsets[3]);
                width2 = self.state.components_workbuf_widths[2];
                height2 = self.state.components_workbuf_heights[2];
            }
            if ((self.state.components_workbuf_offsets[3] <= self.state.components_workbuf_offsets[4]) and (self.state.components_workbuf_offsets[4] <= workbuf.len)) {
                src3 = subsliceIJ(workbuf, self.state.components_workbuf_offsets[3], self.state.components_workbuf_offsets[4]);
                width3 = self.state.components_workbuf_widths[3];
                height3 = self.state.components_workbuf_heights[3];
            }
        }
        ycc_upsampling = 0;
        if (!self.state.use_lower_quality) {
            ycc_upsampling = 1;
        }
        v_status = self.state.swizzler.swizzleYcck(dst, dst.paletteOrElse(self.buffers.dst_palette[0..1024]), x0 & 65535, @as(u32, @min(x1, self.state.width)), y0 & 65535, @as(u32, @min(y1, self.state.height)), src0, src1, src2, src3, width0, width1, width2, width3, height0, height1, height2, height3, width0, width1, width2, width3, self.state.components_h[0], self.state.components_h[1], self.state.components_h[2], self.state.components_h[3], self.state.components_v[0], self.state.components_v[1], self.state.components_v[2], self.state.components_v[3], self.state.ycc_model, ycc_upsampling, self.buffers.swizzle_ycck_scratch_buffer_2k[0..2048]);
        return v_status.ensureNotSuspension();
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
        var i: u32 = 0;
        var j: u32 = 0;
        if (@as(u32, self.state.call_sequence) < 32) {
            return Status.error_bad_call_sequence;
        }
        if (a_index != 0) {
            return Status.error_bad_argument;
        }
        self.state.call_sequence = 40;
        self.state.bitstream_is_closed = false;
        self.state.expect_multiple_scans = false;
        self.state.frame_config_io_position = io_position;
        self.state.scan_count = 0;
        self.state.restart_interval = self.state.saved_restart_interval;
        i = 0;
        while (i < 4) {
            self.state.seen_dqt[@intCast(i)] = self.state.saved_seen_dqt[@intCast(i)];
            j = 0;
            while (j < 64) {
                self.state.quant_tables[@intCast(i)][@intCast(j)] = self.state.saved_quant_tables[@intCast(i)][@intCast(j)];
                j +%= 1;
            }
            i +%= 1;
        }
        i = 0;
        while (i < 4) {
            j = 0;
            while (j < 10) {
                self.state.block_smoothing_lowest_scan_al[@intCast(i)][@intCast(j)] = 16;
                j +%= 1;
            }
            i +%= 1;
        }
        i = 0;
        while (i < 8) {
            self.state.seen_dht[@intCast(i)] = false;
            i +%= 1;
        }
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
        if (self.state.use_lower_quality and (@as(u32, self.state.sof_marker) < 194)) {
            return makeRangeIiU64(0, self.state.components_workbuf_offsets[8]);
        }
        return makeRangeIiU64(self.state.components_workbuf_offsets[8], self.state.components_workbuf_offsets[8]);
    }

    fn topLeftQuantsHasZero(self: *const Decoder, q: u32) bool {
        return (((((((((@as(u32, self.state.quant_tables[@intCast(q)][0]) == 0) or (@as(u32, self.state.quant_tables[@intCast(q)][1]) == 0)) or (@as(u32, self.state.quant_tables[@intCast(q)][2]) == 0)) or (@as(u32, self.state.quant_tables[@intCast(q)][3]) == 0)) or (@as(u32, self.state.quant_tables[@intCast(q)][8]) == 0)) or (@as(u32, self.state.quant_tables[@intCast(q)][9]) == 0)) or (@as(u32, self.state.quant_tables[@intCast(q)][10]) == 0)) or (@as(u32, self.state.quant_tables[@intCast(q)][16]) == 0)) or (@as(u32, self.state.quant_tables[@intCast(q)][17]) == 0)) or (@as(u32, self.state.quant_tables[@intCast(q)][24]) == 0);
    }

    fn loadMcuBlocksForSingleComponentSmooth(self: *Decoder, mx: u32, my: u32, workbuf: []u8, csel: u32) void {
        var stride16: u64 = 0;
        var v_offset: u64 = 0;
        var dx: u32 = 0;
        var dy: u32 = 0;
        var v_mx: u32 = 0;
        var v_my: u32 = 0;
        var v_q: u8 = 0;
        var q_00: u32 = 0;
        var q_xy: u32 = 0;
        var al: u8 = 0;
        var scratch: u32 = 0;
        var limit: u32 = 0;
        stride16 = @as(u64, self.state.components_workbuf_widths[@intCast(csel)] *% 16);
        v_offset = (self.state.components_workbuf_offsets[@as(usize, @intCast(csel | 4))] +% ((@as(u64, mx)) *% 128)) +% ((@as(u64, my)) *% stride16);
        if (v_offset <= workbuf.len) {
            bulkLoadHostEndian(&self.buffers.mcu_blocks[0], 1 *% 128, subsliceI(workbuf, v_offset));
        }
        dy = 0;
        while (dy < 5) {
            v_my = @as(u32, @min(self.state.block_smoothing_my_max_incl, (my +% dy) -| 2));
            dx = 0;
            while (dx < 5) {
                v_mx = @as(u32, @min(self.state.block_smoothing_mx_max_incl, (mx +% dx) -| 2));
                v_offset = (self.state.components_workbuf_offsets[@as(usize, @intCast(csel | 4))] +% ((@as(u64, v_mx)) *% 128)) +% ((@as(u64, v_my)) *% stride16);
                if (v_offset <= workbuf.len) {
                    bulkLoadHostEndian(self.state.block_smoothing_dc_values[@intCast(dy)][@as(usize, @intCast(dx))..].ptr, 1 *% 2, subsliceI(workbuf, v_offset));
                }
                dx +%= 1;
            }
            dy +%= 1;
        }
        v_q = self.state.components_tq[@intCast(csel)];
        q_00 = @as(u32, self.state.quant_tables[@intCast(v_q)][0]);
        if (q_00 <= 0) {
            return;
        }
        if (0 != (((((((((16 & @as(u32, self.state.block_smoothing_lowest_scan_al[@intCast(csel)][1])) & @as(u32, self.state.block_smoothing_lowest_scan_al[@intCast(csel)][2])) & @as(u32, self.state.block_smoothing_lowest_scan_al[@intCast(csel)][3])) & @as(u32, self.state.block_smoothing_lowest_scan_al[@intCast(csel)][4])) & @as(u32, self.state.block_smoothing_lowest_scan_al[@intCast(csel)][5])) & @as(u32, self.state.block_smoothing_lowest_scan_al[@intCast(csel)][6])) & @as(u32, self.state.block_smoothing_lowest_scan_al[@intCast(csel)][7])) & @as(u32, self.state.block_smoothing_lowest_scan_al[@intCast(csel)][8])) & @as(u32, self.state.block_smoothing_lowest_scan_al[@intCast(csel)][9]))) {
            scratch = 0;
            scratch +%= 4294967294 *% (@as(u32, @bitCast(@as(i32, @as(i16, @bitCast(self.state.block_smoothing_dc_values[0][0]))))));
            scratch +%= 4294967290 *% (@as(u32, @bitCast(@as(i32, @as(i16, @bitCast(self.state.block_smoothing_dc_values[0][1]))))));
            scratch +%= 4294967288 *% (@as(u32, @bitCast(@as(i32, @as(i16, @bitCast(self.state.block_smoothing_dc_values[0][2]))))));
            scratch +%= 4294967290 *% (@as(u32, @bitCast(@as(i32, @as(i16, @bitCast(self.state.block_smoothing_dc_values[0][3]))))));
            scratch +%= 4294967294 *% (@as(u32, @bitCast(@as(i32, @as(i16, @bitCast(self.state.block_smoothing_dc_values[0][4]))))));
            scratch +%= 4294967290 *% (@as(u32, @bitCast(@as(i32, @as(i16, @bitCast(self.state.block_smoothing_dc_values[1][0]))))));
            scratch +%= 6 *% (@as(u32, @bitCast(@as(i32, @as(i16, @bitCast(self.state.block_smoothing_dc_values[1][1]))))));
            scratch +%= 42 *% (@as(u32, @bitCast(@as(i32, @as(i16, @bitCast(self.state.block_smoothing_dc_values[1][2]))))));
            scratch +%= 6 *% (@as(u32, @bitCast(@as(i32, @as(i16, @bitCast(self.state.block_smoothing_dc_values[1][3]))))));
            scratch +%= 4294967290 *% (@as(u32, @bitCast(@as(i32, @as(i16, @bitCast(self.state.block_smoothing_dc_values[1][4]))))));
            scratch +%= 4294967288 *% (@as(u32, @bitCast(@as(i32, @as(i16, @bitCast(self.state.block_smoothing_dc_values[2][0]))))));
            scratch +%= 42 *% (@as(u32, @bitCast(@as(i32, @as(i16, @bitCast(self.state.block_smoothing_dc_values[2][1]))))));
            scratch +%= 152 *% (@as(u32, @bitCast(@as(i32, @as(i16, @bitCast(self.state.block_smoothing_dc_values[2][2]))))));
            scratch +%= 42 *% (@as(u32, @bitCast(@as(i32, @as(i16, @bitCast(self.state.block_smoothing_dc_values[2][3]))))));
            scratch +%= 4294967288 *% (@as(u32, @bitCast(@as(i32, @as(i16, @bitCast(self.state.block_smoothing_dc_values[2][4]))))));
            scratch +%= 4294967290 *% (@as(u32, @bitCast(@as(i32, @as(i16, @bitCast(self.state.block_smoothing_dc_values[3][0]))))));
            scratch +%= 6 *% (@as(u32, @bitCast(@as(i32, @as(i16, @bitCast(self.state.block_smoothing_dc_values[3][1]))))));
            scratch +%= 42 *% (@as(u32, @bitCast(@as(i32, @as(i16, @bitCast(self.state.block_smoothing_dc_values[3][2]))))));
            scratch +%= 6 *% (@as(u32, @bitCast(@as(i32, @as(i16, @bitCast(self.state.block_smoothing_dc_values[3][3]))))));
            scratch +%= 4294967290 *% (@as(u32, @bitCast(@as(i32, @as(i16, @bitCast(self.state.block_smoothing_dc_values[3][4]))))));
            scratch +%= 4294967294 *% (@as(u32, @bitCast(@as(i32, @as(i16, @bitCast(self.state.block_smoothing_dc_values[4][0]))))));
            scratch +%= 4294967290 *% (@as(u32, @bitCast(@as(i32, @as(i16, @bitCast(self.state.block_smoothing_dc_values[4][1]))))));
            scratch +%= 4294967288 *% (@as(u32, @bitCast(@as(i32, @as(i16, @bitCast(self.state.block_smoothing_dc_values[4][2]))))));
            scratch +%= 4294967290 *% (@as(u32, @bitCast(@as(i32, @as(i16, @bitCast(self.state.block_smoothing_dc_values[4][3]))))));
            scratch +%= 4294967294 *% (@as(u32, @bitCast(@as(i32, @as(i16, @bitCast(self.state.block_smoothing_dc_values[4][4]))))));
            if (scratch < 2147483648) {
                scratch = 0 +% (((0 +% scratch) +% 128) / 256);
            } else {
                scratch = 0 -% (((0 -% scratch) +% 128) / 256);
            }
            self.buffers.mcu_blocks[0][0] = @as(u16, @truncate(scratch));
            q_xy = @as(u32, self.state.quant_tables[@intCast(v_q)][1]);
            if ((q_xy > 0) and (@as(u32, self.buffers.mcu_blocks[0][1]) == 0)) {
                scratch = 0;
                scratch +%= 4294967295 *% (@as(u32, @bitCast(@as(i32, @as(i16, @bitCast(self.state.block_smoothing_dc_values[0][0]))))));
                scratch +%= 4294967295 *% (@as(u32, @bitCast(@as(i32, @as(i16, @bitCast(self.state.block_smoothing_dc_values[0][1]))))));
                scratch +%= 1 *% (@as(u32, @bitCast(@as(i32, @as(i16, @bitCast(self.state.block_smoothing_dc_values[0][3]))))));
                scratch +%= 1 *% (@as(u32, @bitCast(@as(i32, @as(i16, @bitCast(self.state.block_smoothing_dc_values[0][4]))))));
                scratch +%= 4294967293 *% (@as(u32, @bitCast(@as(i32, @as(i16, @bitCast(self.state.block_smoothing_dc_values[1][0]))))));
                scratch +%= 13 *% (@as(u32, @bitCast(@as(i32, @as(i16, @bitCast(self.state.block_smoothing_dc_values[1][1]))))));
                scratch +%= 4294967283 *% (@as(u32, @bitCast(@as(i32, @as(i16, @bitCast(self.state.block_smoothing_dc_values[1][3]))))));
                scratch +%= 3 *% (@as(u32, @bitCast(@as(i32, @as(i16, @bitCast(self.state.block_smoothing_dc_values[1][4]))))));
                scratch +%= 4294967293 *% (@as(u32, @bitCast(@as(i32, @as(i16, @bitCast(self.state.block_smoothing_dc_values[2][0]))))));
                scratch +%= 38 *% (@as(u32, @bitCast(@as(i32, @as(i16, @bitCast(self.state.block_smoothing_dc_values[2][1]))))));
                scratch +%= 4294967258 *% (@as(u32, @bitCast(@as(i32, @as(i16, @bitCast(self.state.block_smoothing_dc_values[2][3]))))));
                scratch +%= 3 *% (@as(u32, @bitCast(@as(i32, @as(i16, @bitCast(self.state.block_smoothing_dc_values[2][4]))))));
                scratch +%= 4294967293 *% (@as(u32, @bitCast(@as(i32, @as(i16, @bitCast(self.state.block_smoothing_dc_values[3][0]))))));
                scratch +%= 13 *% (@as(u32, @bitCast(@as(i32, @as(i16, @bitCast(self.state.block_smoothing_dc_values[3][1]))))));
                scratch +%= 4294967283 *% (@as(u32, @bitCast(@as(i32, @as(i16, @bitCast(self.state.block_smoothing_dc_values[3][3]))))));
                scratch +%= 3 *% (@as(u32, @bitCast(@as(i32, @as(i16, @bitCast(self.state.block_smoothing_dc_values[3][4]))))));
                scratch +%= 4294967295 *% (@as(u32, @bitCast(@as(i32, @as(i16, @bitCast(self.state.block_smoothing_dc_values[4][0]))))));
                scratch +%= 4294967295 *% (@as(u32, @bitCast(@as(i32, @as(i16, @bitCast(self.state.block_smoothing_dc_values[4][1]))))));
                scratch +%= 1 *% (@as(u32, @bitCast(@as(i32, @as(i16, @bitCast(self.state.block_smoothing_dc_values[4][3]))))));
                scratch +%= 1 *% (@as(u32, @bitCast(@as(i32, @as(i16, @bitCast(self.state.block_smoothing_dc_values[4][4]))))));
                scratch *%= q_00;
                if (scratch < 2147483648) {
                    scratch = 0 +% (((0 +% scratch) +% (q_xy << 7)) / (q_xy << 8));
                } else {
                    scratch = 0 -% (((0 -% scratch) +% (q_xy << 7)) / (q_xy << 8));
                }
                self.buffers.mcu_blocks[0][1] = @as(u16, @truncate(scratch));
            }
            q_xy = @as(u32, self.state.quant_tables[@intCast(v_q)][2]);
            if ((q_xy > 0) and (@as(u32, self.buffers.mcu_blocks[0][2]) == 0)) {
                scratch = 0;
                scratch +%= 2 *% (@as(u32, @bitCast(@as(i32, @as(i16, @bitCast(self.state.block_smoothing_dc_values[1][1]))))));
                scratch +%= 4294967291 *% (@as(u32, @bitCast(@as(i32, @as(i16, @bitCast(self.state.block_smoothing_dc_values[1][2]))))));
                scratch +%= 2 *% (@as(u32, @bitCast(@as(i32, @as(i16, @bitCast(self.state.block_smoothing_dc_values[1][3]))))));
                scratch +%= 1 *% (@as(u32, @bitCast(@as(i32, @as(i16, @bitCast(self.state.block_smoothing_dc_values[2][0]))))));
                scratch +%= 7 *% (@as(u32, @bitCast(@as(i32, @as(i16, @bitCast(self.state.block_smoothing_dc_values[2][1]))))));
                scratch +%= 4294967282 *% (@as(u32, @bitCast(@as(i32, @as(i16, @bitCast(self.state.block_smoothing_dc_values[2][2]))))));
                scratch +%= 7 *% (@as(u32, @bitCast(@as(i32, @as(i16, @bitCast(self.state.block_smoothing_dc_values[2][3]))))));
                scratch +%= 1 *% (@as(u32, @bitCast(@as(i32, @as(i16, @bitCast(self.state.block_smoothing_dc_values[2][4]))))));
                scratch +%= 2 *% (@as(u32, @bitCast(@as(i32, @as(i16, @bitCast(self.state.block_smoothing_dc_values[3][1]))))));
                scratch +%= 4294967291 *% (@as(u32, @bitCast(@as(i32, @as(i16, @bitCast(self.state.block_smoothing_dc_values[3][2]))))));
                scratch +%= 2 *% (@as(u32, @bitCast(@as(i32, @as(i16, @bitCast(self.state.block_smoothing_dc_values[3][3]))))));
                scratch *%= q_00;
                if (scratch < 2147483648) {
                    scratch = 0 +% (((0 +% scratch) +% (q_xy << 7)) / (q_xy << 8));
                } else {
                    scratch = 0 -% (((0 -% scratch) +% (q_xy << 7)) / (q_xy << 8));
                }
                self.buffers.mcu_blocks[0][2] = @as(u16, @truncate(scratch));
            }
            q_xy = @as(u32, self.state.quant_tables[@intCast(v_q)][3]);
            if ((q_xy > 0) and (@as(u32, self.buffers.mcu_blocks[0][3]) == 0)) {
                scratch = 0;
                scratch +%= 1 *% (@as(u32, @bitCast(@as(i32, @as(i16, @bitCast(self.state.block_smoothing_dc_values[1][1]))))));
                scratch +%= 4294967295 *% (@as(u32, @bitCast(@as(i32, @as(i16, @bitCast(self.state.block_smoothing_dc_values[1][3]))))));
                scratch +%= 2 *% (@as(u32, @bitCast(@as(i32, @as(i16, @bitCast(self.state.block_smoothing_dc_values[2][1]))))));
                scratch +%= 4294967294 *% (@as(u32, @bitCast(@as(i32, @as(i16, @bitCast(self.state.block_smoothing_dc_values[2][3]))))));
                scratch +%= 1 *% (@as(u32, @bitCast(@as(i32, @as(i16, @bitCast(self.state.block_smoothing_dc_values[3][1]))))));
                scratch +%= 4294967295 *% (@as(u32, @bitCast(@as(i32, @as(i16, @bitCast(self.state.block_smoothing_dc_values[3][3]))))));
                scratch *%= q_00;
                if (scratch < 2147483648) {
                    scratch = 0 +% (((0 +% scratch) +% (q_xy << 7)) / (q_xy << 8));
                } else {
                    scratch = 0 -% (((0 -% scratch) +% (q_xy << 7)) / (q_xy << 8));
                }
                self.buffers.mcu_blocks[0][3] = @as(u16, @truncate(scratch));
            }
            q_xy = @as(u32, self.state.quant_tables[@intCast(v_q)][8]);
            if ((q_xy > 0) and (@as(u32, self.buffers.mcu_blocks[0][8]) == 0)) {
                scratch = 0;
                scratch +%= 4294967295 *% (@as(u32, @bitCast(@as(i32, @as(i16, @bitCast(self.state.block_smoothing_dc_values[0][0]))))));
                scratch +%= 4294967293 *% (@as(u32, @bitCast(@as(i32, @as(i16, @bitCast(self.state.block_smoothing_dc_values[0][1]))))));
                scratch +%= 4294967293 *% (@as(u32, @bitCast(@as(i32, @as(i16, @bitCast(self.state.block_smoothing_dc_values[0][2]))))));
                scratch +%= 4294967293 *% (@as(u32, @bitCast(@as(i32, @as(i16, @bitCast(self.state.block_smoothing_dc_values[0][3]))))));
                scratch +%= 4294967295 *% (@as(u32, @bitCast(@as(i32, @as(i16, @bitCast(self.state.block_smoothing_dc_values[0][4]))))));
                scratch +%= 4294967295 *% (@as(u32, @bitCast(@as(i32, @as(i16, @bitCast(self.state.block_smoothing_dc_values[1][0]))))));
                scratch +%= 13 *% (@as(u32, @bitCast(@as(i32, @as(i16, @bitCast(self.state.block_smoothing_dc_values[1][1]))))));
                scratch +%= 38 *% (@as(u32, @bitCast(@as(i32, @as(i16, @bitCast(self.state.block_smoothing_dc_values[1][2]))))));
                scratch +%= 13 *% (@as(u32, @bitCast(@as(i32, @as(i16, @bitCast(self.state.block_smoothing_dc_values[1][3]))))));
                scratch +%= 4294967295 *% (@as(u32, @bitCast(@as(i32, @as(i16, @bitCast(self.state.block_smoothing_dc_values[1][4]))))));
                scratch +%= 1 *% (@as(u32, @bitCast(@as(i32, @as(i16, @bitCast(self.state.block_smoothing_dc_values[3][0]))))));
                scratch +%= 4294967283 *% (@as(u32, @bitCast(@as(i32, @as(i16, @bitCast(self.state.block_smoothing_dc_values[3][1]))))));
                scratch +%= 4294967258 *% (@as(u32, @bitCast(@as(i32, @as(i16, @bitCast(self.state.block_smoothing_dc_values[3][2]))))));
                scratch +%= 4294967283 *% (@as(u32, @bitCast(@as(i32, @as(i16, @bitCast(self.state.block_smoothing_dc_values[3][3]))))));
                scratch +%= 1 *% (@as(u32, @bitCast(@as(i32, @as(i16, @bitCast(self.state.block_smoothing_dc_values[3][4]))))));
                scratch +%= 1 *% (@as(u32, @bitCast(@as(i32, @as(i16, @bitCast(self.state.block_smoothing_dc_values[4][0]))))));
                scratch +%= 3 *% (@as(u32, @bitCast(@as(i32, @as(i16, @bitCast(self.state.block_smoothing_dc_values[4][1]))))));
                scratch +%= 3 *% (@as(u32, @bitCast(@as(i32, @as(i16, @bitCast(self.state.block_smoothing_dc_values[4][2]))))));
                scratch +%= 3 *% (@as(u32, @bitCast(@as(i32, @as(i16, @bitCast(self.state.block_smoothing_dc_values[4][3]))))));
                scratch +%= 1 *% (@as(u32, @bitCast(@as(i32, @as(i16, @bitCast(self.state.block_smoothing_dc_values[4][4]))))));
                scratch *%= q_00;
                if (scratch < 2147483648) {
                    scratch = 0 +% (((0 +% scratch) +% (q_xy << 7)) / (q_xy << 8));
                } else {
                    scratch = 0 -% (((0 -% scratch) +% (q_xy << 7)) / (q_xy << 8));
                }
                self.buffers.mcu_blocks[0][8] = @as(u16, @truncate(scratch));
            }
            q_xy = @as(u32, self.state.quant_tables[@intCast(v_q)][9]);
            if ((q_xy > 0) and (@as(u32, self.buffers.mcu_blocks[0][9]) == 0)) {
                scratch = 0;
                scratch +%= 4294967295 *% (@as(u32, @bitCast(@as(i32, @as(i16, @bitCast(self.state.block_smoothing_dc_values[0][0]))))));
                scratch +%= 1 *% (@as(u32, @bitCast(@as(i32, @as(i16, @bitCast(self.state.block_smoothing_dc_values[0][4]))))));
                scratch +%= 9 *% (@as(u32, @bitCast(@as(i32, @as(i16, @bitCast(self.state.block_smoothing_dc_values[1][1]))))));
                scratch +%= 4294967287 *% (@as(u32, @bitCast(@as(i32, @as(i16, @bitCast(self.state.block_smoothing_dc_values[1][3]))))));
                scratch +%= 4294967287 *% (@as(u32, @bitCast(@as(i32, @as(i16, @bitCast(self.state.block_smoothing_dc_values[3][1]))))));
                scratch +%= 9 *% (@as(u32, @bitCast(@as(i32, @as(i16, @bitCast(self.state.block_smoothing_dc_values[3][3]))))));
                scratch +%= 1 *% (@as(u32, @bitCast(@as(i32, @as(i16, @bitCast(self.state.block_smoothing_dc_values[4][0]))))));
                scratch +%= 4294967295 *% (@as(u32, @bitCast(@as(i32, @as(i16, @bitCast(self.state.block_smoothing_dc_values[4][4]))))));
                scratch *%= q_00;
                if (scratch < 2147483648) {
                    scratch = 0 +% (((0 +% scratch) +% (q_xy << 7)) / (q_xy << 8));
                } else {
                    scratch = 0 -% (((0 -% scratch) +% (q_xy << 7)) / (q_xy << 8));
                }
                self.buffers.mcu_blocks[0][9] = @as(u16, @truncate(scratch));
            }
            q_xy = @as(u32, self.state.quant_tables[@intCast(v_q)][10]);
            if ((q_xy > 0) and (@as(u32, self.buffers.mcu_blocks[0][10]) == 0)) {
                scratch = 0;
                scratch +%= 1 *% (@as(u32, @bitCast(@as(i32, @as(i16, @bitCast(self.state.block_smoothing_dc_values[1][1]))))));
                scratch +%= 4294967293 *% (@as(u32, @bitCast(@as(i32, @as(i16, @bitCast(self.state.block_smoothing_dc_values[1][2]))))));
                scratch +%= 1 *% (@as(u32, @bitCast(@as(i32, @as(i16, @bitCast(self.state.block_smoothing_dc_values[1][3]))))));
                scratch +%= 4294967295 *% (@as(u32, @bitCast(@as(i32, @as(i16, @bitCast(self.state.block_smoothing_dc_values[3][1]))))));
                scratch +%= 3 *% (@as(u32, @bitCast(@as(i32, @as(i16, @bitCast(self.state.block_smoothing_dc_values[3][2]))))));
                scratch +%= 4294967295 *% (@as(u32, @bitCast(@as(i32, @as(i16, @bitCast(self.state.block_smoothing_dc_values[3][3]))))));
                scratch *%= q_00;
                if (scratch < 2147483648) {
                    scratch = 0 +% (((0 +% scratch) +% (q_xy << 7)) / (q_xy << 8));
                } else {
                    scratch = 0 -% (((0 -% scratch) +% (q_xy << 7)) / (q_xy << 8));
                }
                self.buffers.mcu_blocks[0][10] = @as(u16, @truncate(scratch));
            }
            q_xy = @as(u32, self.state.quant_tables[@intCast(v_q)][16]);
            if ((q_xy > 0) and (@as(u32, self.buffers.mcu_blocks[0][16]) == 0)) {
                scratch = 0;
                scratch +%= 1 *% (@as(u32, @bitCast(@as(i32, @as(i16, @bitCast(self.state.block_smoothing_dc_values[0][2]))))));
                scratch +%= 2 *% (@as(u32, @bitCast(@as(i32, @as(i16, @bitCast(self.state.block_smoothing_dc_values[1][1]))))));
                scratch +%= 7 *% (@as(u32, @bitCast(@as(i32, @as(i16, @bitCast(self.state.block_smoothing_dc_values[1][2]))))));
                scratch +%= 2 *% (@as(u32, @bitCast(@as(i32, @as(i16, @bitCast(self.state.block_smoothing_dc_values[1][3]))))));
                scratch +%= 4294967291 *% (@as(u32, @bitCast(@as(i32, @as(i16, @bitCast(self.state.block_smoothing_dc_values[2][1]))))));
                scratch +%= 4294967282 *% (@as(u32, @bitCast(@as(i32, @as(i16, @bitCast(self.state.block_smoothing_dc_values[2][2]))))));
                scratch +%= 4294967291 *% (@as(u32, @bitCast(@as(i32, @as(i16, @bitCast(self.state.block_smoothing_dc_values[2][3]))))));
                scratch +%= 2 *% (@as(u32, @bitCast(@as(i32, @as(i16, @bitCast(self.state.block_smoothing_dc_values[3][1]))))));
                scratch +%= 7 *% (@as(u32, @bitCast(@as(i32, @as(i16, @bitCast(self.state.block_smoothing_dc_values[3][2]))))));
                scratch +%= 2 *% (@as(u32, @bitCast(@as(i32, @as(i16, @bitCast(self.state.block_smoothing_dc_values[3][3]))))));
                scratch +%= 1 *% (@as(u32, @bitCast(@as(i32, @as(i16, @bitCast(self.state.block_smoothing_dc_values[4][2]))))));
                scratch *%= q_00;
                if (scratch < 2147483648) {
                    scratch = 0 +% (((0 +% scratch) +% (q_xy << 7)) / (q_xy << 8));
                } else {
                    scratch = 0 -% (((0 -% scratch) +% (q_xy << 7)) / (q_xy << 8));
                }
                self.buffers.mcu_blocks[0][16] = @as(u16, @truncate(scratch));
            }
            q_xy = @as(u32, self.state.quant_tables[@intCast(v_q)][17]);
            if ((q_xy > 0) and (@as(u32, self.buffers.mcu_blocks[0][17]) == 0)) {
                scratch = 0;
                scratch +%= 1 *% (@as(u32, @bitCast(@as(i32, @as(i16, @bitCast(self.state.block_smoothing_dc_values[1][1]))))));
                scratch +%= 4294967295 *% (@as(u32, @bitCast(@as(i32, @as(i16, @bitCast(self.state.block_smoothing_dc_values[1][3]))))));
                scratch +%= 4294967293 *% (@as(u32, @bitCast(@as(i32, @as(i16, @bitCast(self.state.block_smoothing_dc_values[2][1]))))));
                scratch +%= 3 *% (@as(u32, @bitCast(@as(i32, @as(i16, @bitCast(self.state.block_smoothing_dc_values[2][3]))))));
                scratch +%= 1 *% (@as(u32, @bitCast(@as(i32, @as(i16, @bitCast(self.state.block_smoothing_dc_values[3][1]))))));
                scratch +%= 4294967295 *% (@as(u32, @bitCast(@as(i32, @as(i16, @bitCast(self.state.block_smoothing_dc_values[3][3]))))));
                scratch *%= q_00;
                if (scratch < 2147483648) {
                    scratch = 0 +% (((0 +% scratch) +% (q_xy << 7)) / (q_xy << 8));
                } else {
                    scratch = 0 -% (((0 -% scratch) +% (q_xy << 7)) / (q_xy << 8));
                }
                self.buffers.mcu_blocks[0][17] = @as(u16, @truncate(scratch));
            }
            q_xy = @as(u32, self.state.quant_tables[@intCast(v_q)][24]);
            if ((q_xy > 0) and (@as(u32, self.buffers.mcu_blocks[0][24]) == 0)) {
                scratch = 0;
                scratch +%= 1 *% (@as(u32, @bitCast(@as(i32, @as(i16, @bitCast(self.state.block_smoothing_dc_values[1][1]))))));
                scratch +%= 2 *% (@as(u32, @bitCast(@as(i32, @as(i16, @bitCast(self.state.block_smoothing_dc_values[1][2]))))));
                scratch +%= 1 *% (@as(u32, @bitCast(@as(i32, @as(i16, @bitCast(self.state.block_smoothing_dc_values[1][3]))))));
                scratch +%= 4294967295 *% (@as(u32, @bitCast(@as(i32, @as(i16, @bitCast(self.state.block_smoothing_dc_values[3][1]))))));
                scratch +%= 4294967294 *% (@as(u32, @bitCast(@as(i32, @as(i16, @bitCast(self.state.block_smoothing_dc_values[3][2]))))));
                scratch +%= 4294967295 *% (@as(u32, @bitCast(@as(i32, @as(i16, @bitCast(self.state.block_smoothing_dc_values[3][3]))))));
                scratch *%= q_00;
                if (scratch < 2147483648) {
                    scratch = 0 +% (((0 +% scratch) +% (q_xy << 7)) / (q_xy << 8));
                } else {
                    scratch = 0 -% (((0 -% scratch) +% (q_xy << 7)) / (q_xy << 8));
                }
                self.buffers.mcu_blocks[0][24] = @as(u16, @truncate(scratch));
            }
        } else {
            al = self.state.block_smoothing_lowest_scan_al[@intCast(csel)][1];
            q_xy = @as(u32, self.state.quant_tables[@intCast(v_q)][1]);
            if (((@as(u32, al) > 0) and (q_xy > 0)) and (@as(u32, self.buffers.mcu_blocks[0][1]) == 0)) {
                limit = (@as(u32, 1) << @intCast(@as(i32, al))) -% 1;
                scratch = 0;
                scratch +%= 4294967289 *% (@as(u32, @bitCast(@as(i32, @as(i16, @bitCast(self.state.block_smoothing_dc_values[2][0]))))));
                scratch +%= 50 *% (@as(u32, @bitCast(@as(i32, @as(i16, @bitCast(self.state.block_smoothing_dc_values[2][1]))))));
                scratch +%= 4294967246 *% (@as(u32, @bitCast(@as(i32, @as(i16, @bitCast(self.state.block_smoothing_dc_values[2][3]))))));
                scratch +%= 7 *% (@as(u32, @bitCast(@as(i32, @as(i16, @bitCast(self.state.block_smoothing_dc_values[2][4]))))));
                scratch *%= q_00;
                if (scratch < 2147483648) {
                    scratch = 0 +% @as(u32, @min(limit, ((0 +% scratch) +% (q_xy << 7)) / (q_xy << 8)));
                } else {
                    scratch = 0 -% @as(u32, @min(limit, ((0 -% scratch) +% (q_xy << 7)) / (q_xy << 8)));
                }
                self.buffers.mcu_blocks[0][1] = @as(u16, @truncate(scratch));
            }
            al = self.state.block_smoothing_lowest_scan_al[@intCast(csel)][5];
            q_xy = @as(u32, self.state.quant_tables[@intCast(v_q)][2]);
            if (((@as(u32, al) > 0) and (q_xy > 0)) and (@as(u32, self.buffers.mcu_blocks[0][2]) == 0)) {
                limit = (@as(u32, 1) << @intCast(@as(i32, al))) -% 1;
                scratch = 0;
                scratch +%= 4294967295 *% (@as(u32, @bitCast(@as(i32, @as(i16, @bitCast(self.state.block_smoothing_dc_values[2][0]))))));
                scratch +%= 13 *% (@as(u32, @bitCast(@as(i32, @as(i16, @bitCast(self.state.block_smoothing_dc_values[2][1]))))));
                scratch +%= 4294967272 *% (@as(u32, @bitCast(@as(i32, @as(i16, @bitCast(self.state.block_smoothing_dc_values[2][2]))))));
                scratch +%= 13 *% (@as(u32, @bitCast(@as(i32, @as(i16, @bitCast(self.state.block_smoothing_dc_values[2][3]))))));
                scratch +%= 4294967295 *% (@as(u32, @bitCast(@as(i32, @as(i16, @bitCast(self.state.block_smoothing_dc_values[2][4]))))));
                scratch *%= q_00;
                if (scratch < 2147483648) {
                    scratch = 0 +% @as(u32, @min(limit, ((0 +% scratch) +% (q_xy << 7)) / (q_xy << 8)));
                } else {
                    scratch = 0 -% @as(u32, @min(limit, ((0 -% scratch) +% (q_xy << 7)) / (q_xy << 8)));
                }
                self.buffers.mcu_blocks[0][2] = @as(u16, @truncate(scratch));
            }
            al = self.state.block_smoothing_lowest_scan_al[@intCast(csel)][2];
            q_xy = @as(u32, self.state.quant_tables[@intCast(v_q)][8]);
            if (((@as(u32, al) > 0) and (q_xy > 0)) and (@as(u32, self.buffers.mcu_blocks[0][8]) == 0)) {
                limit = (@as(u32, 1) << @intCast(@as(i32, al))) -% 1;
                scratch = 0;
                scratch +%= 4294967289 *% (@as(u32, @bitCast(@as(i32, @as(i16, @bitCast(self.state.block_smoothing_dc_values[0][2]))))));
                scratch +%= 50 *% (@as(u32, @bitCast(@as(i32, @as(i16, @bitCast(self.state.block_smoothing_dc_values[1][2]))))));
                scratch +%= 4294967246 *% (@as(u32, @bitCast(@as(i32, @as(i16, @bitCast(self.state.block_smoothing_dc_values[3][2]))))));
                scratch +%= 7 *% (@as(u32, @bitCast(@as(i32, @as(i16, @bitCast(self.state.block_smoothing_dc_values[4][2]))))));
                scratch *%= q_00;
                if (scratch < 2147483648) {
                    scratch = 0 +% @as(u32, @min(limit, ((0 +% scratch) +% (q_xy << 7)) / (q_xy << 8)));
                } else {
                    scratch = 0 -% @as(u32, @min(limit, ((0 -% scratch) +% (q_xy << 7)) / (q_xy << 8)));
                }
                self.buffers.mcu_blocks[0][8] = @as(u16, @truncate(scratch));
            }
            al = self.state.block_smoothing_lowest_scan_al[@intCast(csel)][4];
            q_xy = @as(u32, self.state.quant_tables[@intCast(v_q)][9]);
            if (((@as(u32, al) > 0) and (q_xy > 0)) and (@as(u32, self.buffers.mcu_blocks[0][9]) == 0)) {
                limit = (@as(u32, 1) << @intCast(@as(i32, al))) -% 1;
                scratch = 0;
                scratch +%= 4294967295 *% (@as(u32, @bitCast(@as(i32, @as(i16, @bitCast(self.state.block_smoothing_dc_values[0][1]))))));
                scratch +%= 1 *% (@as(u32, @bitCast(@as(i32, @as(i16, @bitCast(self.state.block_smoothing_dc_values[0][3]))))));
                scratch +%= 4294967295 *% (@as(u32, @bitCast(@as(i32, @as(i16, @bitCast(self.state.block_smoothing_dc_values[1][0]))))));
                scratch +%= 10 *% (@as(u32, @bitCast(@as(i32, @as(i16, @bitCast(self.state.block_smoothing_dc_values[1][1]))))));
                scratch +%= 4294967286 *% (@as(u32, @bitCast(@as(i32, @as(i16, @bitCast(self.state.block_smoothing_dc_values[1][3]))))));
                scratch +%= 1 *% (@as(u32, @bitCast(@as(i32, @as(i16, @bitCast(self.state.block_smoothing_dc_values[1][4]))))));
                scratch +%= 1 *% (@as(u32, @bitCast(@as(i32, @as(i16, @bitCast(self.state.block_smoothing_dc_values[3][0]))))));
                scratch +%= 4294967286 *% (@as(u32, @bitCast(@as(i32, @as(i16, @bitCast(self.state.block_smoothing_dc_values[3][1]))))));
                scratch +%= 10 *% (@as(u32, @bitCast(@as(i32, @as(i16, @bitCast(self.state.block_smoothing_dc_values[3][3]))))));
                scratch +%= 4294967295 *% (@as(u32, @bitCast(@as(i32, @as(i16, @bitCast(self.state.block_smoothing_dc_values[3][4]))))));
                scratch +%= 1 *% (@as(u32, @bitCast(@as(i32, @as(i16, @bitCast(self.state.block_smoothing_dc_values[4][1]))))));
                scratch +%= 4294967295 *% (@as(u32, @bitCast(@as(i32, @as(i16, @bitCast(self.state.block_smoothing_dc_values[4][3]))))));
                scratch *%= q_00;
                if (scratch < 2147483648) {
                    scratch = 0 +% @as(u32, @min(limit, ((0 +% scratch) +% (q_xy << 7)) / (q_xy << 8)));
                } else {
                    scratch = 0 -% @as(u32, @min(limit, ((0 -% scratch) +% (q_xy << 7)) / (q_xy << 8)));
                }
                self.buffers.mcu_blocks[0][9] = @as(u16, @truncate(scratch));
            }
            al = self.state.block_smoothing_lowest_scan_al[@intCast(csel)][3];
            q_xy = @as(u32, self.state.quant_tables[@intCast(v_q)][16]);
            if (((@as(u32, al) > 0) and (q_xy > 0)) and (@as(u32, self.buffers.mcu_blocks[0][16]) == 0)) {
                limit = (@as(u32, 1) << @intCast(@as(i32, al))) -% 1;
                scratch = 0;
                scratch +%= 4294967295 *% (@as(u32, @bitCast(@as(i32, @as(i16, @bitCast(self.state.block_smoothing_dc_values[0][2]))))));
                scratch +%= 13 *% (@as(u32, @bitCast(@as(i32, @as(i16, @bitCast(self.state.block_smoothing_dc_values[1][2]))))));
                scratch +%= 4294967272 *% (@as(u32, @bitCast(@as(i32, @as(i16, @bitCast(self.state.block_smoothing_dc_values[2][2]))))));
                scratch +%= 13 *% (@as(u32, @bitCast(@as(i32, @as(i16, @bitCast(self.state.block_smoothing_dc_values[3][2]))))));
                scratch +%= 4294967295 *% (@as(u32, @bitCast(@as(i32, @as(i16, @bitCast(self.state.block_smoothing_dc_values[4][2]))))));
                scratch *%= q_00;
                if (scratch < 2147483648) {
                    scratch = 0 +% @as(u32, @min(limit, ((0 +% scratch) +% (q_xy << 7)) / (q_xy << 8)));
                } else {
                    scratch = 0 -% @as(u32, @min(limit, ((0 -% scratch) +% (q_xy << 7)) / (q_xy << 8)));
                }
                self.buffers.mcu_blocks[0][16] = @as(u16, @truncate(scratch));
            }
        }
        return;
    }

    fn decodeMcu(self: *Decoder, dst: *PixelBuffer, workbuf: []u8, mx: u32, my: u32) u32 {
        return self.state.call_decode_mcu(self, dst, workbuf, mx, my);
    }

    fn decodeMcuDefault(self: *Decoder, dst: *PixelBuffer, workbuf: []u8, mx: u32, my: u32) u32 {
        var ret: u32 = 0;
        var v_bits: u64 = 0;
        var n_bits: u32 = 0;
        var v_csel: u8 = 0;
        var u_r: IoBuffer = .{};
        var v_r: ?*IoBuffer = null;
        var r_ptr: [*]const u8 = emptyConstPtr(u8);
        var r_base: [*]const u8 = emptyConstPtr(u8);
        var r_start: [*]const u8 = emptyConstPtr(u8);
        var r_end: [*]const u8 = emptyConstPtr(u8);
        var pos: u32 = 0;
        var dc_h: u8 = 0;
        var dc_symbol: u32 = 0;
        var dc_ht_fast: u32 = 0;
        var dc_bl: u32 = 0;
        var dc_code: u32 = 0;
        var dc_blm1: u32 = 0;
        var dc_ht_slow: u32 = 0;
        var dc_value: u16 = 0;
        var dc_extend: u16 = 0;
        var ac_huff_table_fast: [*]const u16 = emptyConstPtr(u16);
        var ac_h: u8 = 0;
        var ac_symbol: u32 = 0;
        var ac_ht_fast: u32 = 0;
        var ac_bl: u32 = 0;
        var ac_code: u32 = 0;
        var ac_blm1: u32 = 0;
        var ac_ht_slow: u32 = 0;
        var ac_value: u16 = 0;
        var ac_extend: u16 = 0;
        var ac_rrrr: u32 = 0;
        var ac_ssss: u32 = 0;
        var z: u32 = 0;
        var mcb: u32 = 0;
        var v_stride: u64 = 0;
        var v_offset: u64 = 0;
        var o_0_v_r: ?*IoBuffer = null;
        var o_0_iop_v_r: [*]const u8 = emptyConstPtr(u8);
        var o_0_io0_v_r: [*]const u8 = emptyConstPtr(u8);
        var o_0_io1_v_r: [*]const u8 = emptyConstPtr(u8);
        var o_0_io2_v_r: [*]const u8 = emptyConstPtr(u8);
        sw: switch (@as(u32, 900)) {
            900 => {
                ret = 0;
                v_bits = 0;
                n_bits = 0;
                v_csel = 0;
                u_r = IoBuffer{};
                v_r = &u_r;
                r_ptr = emptyConstPtr(u8);
                r_base = emptyConstPtr(u8);
                r_start = emptyConstPtr(u8);
                r_end = emptyConstPtr(u8);
                pos = 0;
                dc_h = 0;
                dc_symbol = 0;
                dc_ht_fast = 0;
                dc_bl = 0;
                dc_code = 0;
                dc_blm1 = 0;
                dc_ht_slow = 0;
                dc_value = 0;
                dc_extend = 0;
                ac_huff_table_fast = emptyConstPtr(u16);
                ac_h = 0;
                ac_symbol = 0;
                ac_ht_fast = 0;
                ac_bl = 0;
                ac_code = 0;
                ac_blm1 = 0;
                ac_ht_slow = 0;
                ac_value = 0;
                ac_extend = 0;
                ac_rrrr = 0;
                ac_ssss = 0;
                z = 0;
                mcb = 0;
                v_stride = 0;
                v_offset = 0;
                v_bits = self.state.bitstream_bits;
                n_bits = self.state.bitstream_n_bits;
                if (self.state.bitstream_ri > self.state.bitstream_wi) {
                    return 2;
                }
                o_0_v_r = v_r;
                o_0_iop_v_r = r_ptr;
                o_0_io0_v_r = r_base;
                o_0_io1_v_r = r_start;
                o_0_io2_v_r = r_end;
                v_r = privIoReaderSet(&u_r, &r_ptr, &r_base, &r_start, &r_end, self.buffers.bitstream_buffer[@as(usize, @intCast(self.state.bitstream_ri))..@as(usize, @intCast(self.state.bitstream_wi))], @as(u64, self.state.bitstream_ri));
                while (self.state.mcu_current_block < self.state.mcu_num_blocks) {
                    while (self.state.mcu_zig_index <= 0) {
                        bulkMemset(&self.buffers.mcu_blocks[0], 1 *% 128, 0);
                        if ((byteDistance(r_end, r_ptr)) < 264) {
                            ret = 1;
                            continue :sw 1000;
                        }
                        v_bits |= peekU64BE(r_ptr) >> @intCast(n_bits & 63);
                        r_ptr += @as(usize, @intCast((63 -% (n_bits & 63)) >> 3));
                        n_bits |= 56;
                        dc_h = self.state.mcu_blocks_dc_hselector[@intCast(self.state.mcu_current_block)];
                        dc_ht_fast = @as(u32, self.state.huff_tables_fast[@intCast(dc_h)][@as(usize, @intCast(v_bits >> 56))]);
                        dc_bl = dc_ht_fast >> 8;
                        if (n_bits >= dc_bl) {
                            dc_symbol = 15 & dc_ht_fast;
                            dc_extend = EXTEND[@intCast(dc_symbol)];
                            v_bits <<= @intCast(dc_bl & 63);
                            n_bits -%= dc_bl;
                        } else {
                            dc_code = @as(u32, @truncate(v_bits >> 55));
                            dc_blm1 = 8;
                            v_bits <<= 9;
                            n_bits -%= 9;
                            while (true) {
                                dc_ht_slow = self.state.huff_tables_slow[@intCast(dc_h)][@intCast(dc_blm1)];
                                if (dc_code < (dc_ht_slow >> 8)) {
                                    dc_symbol = 15 & (@as(u32, self.state.huff_tables_symbols[@intCast(dc_h)][@as(usize, @intCast(255 & (dc_code +% dc_ht_slow)))]));
                                    dc_extend = EXTEND[@intCast(dc_symbol)];
                                    break;
                                }
                                dc_code = (dc_code << 1) | (@as(u32, @truncate(v_bits >> 63)));
                                v_bits <<= 1;
                                n_bits -%= 1;
                                dc_blm1 = (dc_blm1 +% 1) & 15;
                                if (dc_blm1 == 0) {
                                    dc_symbol = 0;
                                    dc_extend = EXTEND[@intCast(dc_symbol)];
                                    break;
                                }
                            }
                        }
                        dc_value = @as(u16, @truncate((v_bits >> 32) >> @intCast(32 -% dc_symbol)));
                        dc_value +%= @as(u16, @bitCast(@as(i16, @truncate(@as(i32, dc_extend) & @as(i32, @as(u16, @truncate(@as(u32, @as(u16, @truncate(@as(u64, @bitCast((@as(i64, @bitCast(v_bits))) >> 63))))) ^ 65535)))))));
                        v_bits <<= @intCast(dc_symbol);
                        n_bits -%= dc_symbol;
                        v_csel = self.state.scan_comps_cselector[@as(usize, @intCast(self.state.mcu_blocks_sselector[@intCast(self.state.mcu_current_block)]))];
                        self.state.mcu_previous_dc_values[@intCast(v_csel)] +%= dc_value;
                        self.buffers.mcu_blocks[0][0] = self.state.mcu_previous_dc_values[@intCast(v_csel)];
                        self.state.mcu_zig_index = 1;
                        break;
                    }
                    if ((byteDistance(r_end, r_ptr)) < 264) {
                        ret = 1;
                        continue :sw 1000;
                    }
                    if (n_bits < 16) {
                        v_bits |= peekU64BE(r_ptr) >> @intCast(n_bits & 63);
                    }
                    z = 1;
                    self.state.mcu_zig_index = 0;
                    ac_h = self.state.mcu_blocks_ac_hselector[@intCast(self.state.mcu_current_block)];
                    ac_huff_table_fast = self.state.huff_tables_fast[@intCast(ac_h)][0..].ptr;
                    while (z < 64) {
                        ac_ht_fast = @as(u32, ac_huff_table_fast[@as(usize, @intCast(v_bits >> 56))]);
                        if ((byteDistance(r_end, r_ptr)) < 8) {
                            ret = 2;
                            continue :sw 1000;
                        }
                        v_bits |= peekU64BE(r_ptr) >> @intCast(n_bits & 63);
                        r_ptr += @as(usize, @intCast((63 -% (n_bits & 63)) >> 3));
                        n_bits |= 56;
                        ac_bl = ac_ht_fast >> 8;
                        if (n_bits >= ac_bl) {
                            ac_symbol = 255 & ac_ht_fast;
                            v_bits <<= @intCast(ac_bl & 63);
                            n_bits -%= ac_bl;
                        } else {
                            ac_code = @as(u32, @truncate(v_bits >> 55));
                            ac_blm1 = 8;
                            v_bits <<= 9;
                            n_bits -%= 9;
                            while (true) {
                                ac_ht_slow = self.state.huff_tables_slow[@intCast(ac_h)][@intCast(ac_blm1)];
                                if (ac_code < (ac_ht_slow >> 8)) {
                                    ac_symbol = @as(u32, self.state.huff_tables_symbols[@intCast(ac_h)][@as(usize, @intCast(255 & (ac_code +% ac_ht_slow)))]);
                                    break;
                                }
                                ac_code = (ac_code << 1) | (@as(u32, @truncate(v_bits >> 63)));
                                v_bits <<= 1;
                                n_bits -%= 1;
                                ac_blm1 = (ac_blm1 +% 1) & 15;
                                if (ac_blm1 == 0) {
                                    ac_symbol = 0;
                                    break;
                                }
                            }
                        }
                        ac_rrrr = ac_symbol >> 4;
                        z +%= ac_rrrr +% 1;
                        ac_ssss = ac_symbol & 15;
                        ac_extend = EXTEND[@intCast(ac_ssss)];
                        if (ac_ssss > 0) {
                            ac_value = @as(u16, @truncate(v_bits >> @intCast(64 -% ac_ssss)));
                            ac_value +%= @as(u16, @bitCast(@as(i16, @truncate(@as(i32, ac_extend) & @as(i32, @as(u16, @truncate(@as(u32, @as(u16, @truncate(@as(u64, @bitCast((@as(i64, @bitCast(v_bits))) >> 63))))) ^ 65535)))))));
                            v_bits <<= @intCast(ac_ssss);
                            n_bits -%= ac_ssss;
                            self.buffers.mcu_blocks[0][@as(usize, @intCast(UNZIG[@intCast(z)]))] = ac_value;
                        } else if (ac_rrrr < 15) {
                            break;
                        }
                    }
                    mcb = self.state.mcu_current_block;
                    self.state.mcu_current_block +%= 1;
                    if (self.state.test_only_interrupt_decode_mcu) {
                        continue :sw 1000;
                    }
                    if (!self.state.swizzle_immediately) {
                        v_csel = self.state.scan_comps_cselector[@as(usize, @intCast(self.state.mcu_blocks_sselector[@intCast(mcb)]))];
                        v_stride = @as(u64, self.state.components_workbuf_widths[@intCast(v_csel)]);
                        v_offset = (self.state.mcu_blocks_offset[@intCast(mcb)] +% ((@as(u64, self.state.mcu_blocks_mx_mul[@intCast(mcb)])) *% (@as(u64, mx)))) +% ((@as(u64, self.state.mcu_blocks_my_mul[@intCast(mcb)])) *% (@as(u64, my)));
                        if (v_offset <= workbuf.len) {
                            self.decodeIdct(subsliceI(workbuf, v_offset), v_stride, @as(u32, self.state.components_tq[@intCast(v_csel)]));
                        }
                    } else if (self.state.num_components == 1) {
                        self.decodeIdct(self.buffers.swizzle_immediately_buffer[0..64], 8, @as(u32, self.state.components_tq[@intCast(v_csel)]));
                        self.state.swizzle_immediately_status = self.swizzleGray(dst, self.buffers.swizzle_immediately_buffer[0..64], mx *% 8, (mx +% 1) *% 8, my *% 8, (my +% 1) *% 8, 8);
                        if (!self.state.swizzle_immediately_status.isOk()) {
                            ret = 3;
                            continue :sw 1000;
                        }
                        break;
                    } else {
                        v_csel = self.state.scan_comps_cselector[@as(usize, @intCast(self.state.mcu_blocks_sselector[@intCast(mcb)]))];
                        v_stride = 8 *% (@as(u64, self.state.components_h[@intCast(v_csel)]));
                        self.decodeIdct(self.buffers.swizzle_immediately_buffer[@as(usize, @intCast(self.state.swizzle_immediately_b_offsets[@intCast(mcb)]))..640], v_stride, @as(u32, self.state.components_tq[@intCast(v_csel)]));
                        if (self.state.mcu_current_block < self.state.mcu_num_blocks) {
                            continue;
                        }
                        self.state.swizzle_immediately_status = self.swizzleColorful(dst, &.{}, (mx *% 8) *% (@as(u32, self.state.max_incl_components_h)), ((mx +% 1) *% 8) *% (@as(u32, self.state.max_incl_components_h)), (my *% 8) *% (@as(u32, self.state.max_incl_components_v)), ((my +% 1) *% 8) *% (@as(u32, self.state.max_incl_components_v)));
                        if (!self.state.swizzle_immediately_status.isOk()) {
                            ret = 3;
                            continue :sw 1000;
                        }
                        break;
                    }
                }
                self.state.mcu_current_block = 0;
                continue :sw 1000;
            },
            1000 => {
                pos = @as(u32, @truncate((if (v_r != null) v_r.?.meta.pos else 0) +| (byteDistance(r_ptr, r_base))));
                if (pos > self.state.bitstream_wi) {
                    ret = 2;
                } else {
                    self.state.bitstream_ri = pos;
                }
                v_r = o_0_v_r;
                r_ptr = o_0_iop_v_r;
                r_base = o_0_io0_v_r;
                r_start = o_0_io1_v_r;
                r_end = o_0_io2_v_r;
                self.state.bitstream_bits = v_bits;
                self.state.bitstream_n_bits = n_bits;
                return ret;
            },
            else => unreachable,
        }
    }

    fn decodeMcuProgressiveAcHighBits(self: *Decoder, dst: *PixelBuffer, workbuf: []u8, mx: u32, my: u32) u32 {
        _ = dst;
        _ = workbuf;
        _ = mx;
        _ = my;
        var ret: u32 = 0;
        var v_bits: u64 = 0;
        var n_bits: u32 = 0;
        var u_r: IoBuffer = .{};
        var v_r: ?*IoBuffer = null;
        var r_ptr: [*]const u8 = emptyConstPtr(u8);
        var r_base: [*]const u8 = emptyConstPtr(u8);
        var r_start: [*]const u8 = emptyConstPtr(u8);
        var r_end: [*]const u8 = emptyConstPtr(u8);
        var pos: u32 = 0;
        var ac_huff_table_fast: [*]const u16 = emptyConstPtr(u16);
        var ac_h: u8 = 0;
        var ac_symbol: u32 = 0;
        var ac_ht_fast: u32 = 0;
        var ac_bl: u32 = 0;
        var ac_code: u32 = 0;
        var ac_blm1: u32 = 0;
        var ac_ht_slow: u32 = 0;
        var ac_value: u16 = 0;
        var ac_extend: u16 = 0;
        var ac_rrrr: u32 = 0;
        var ac_ssss: u32 = 0;
        var z: u32 = 0;
        var o_0_v_r: ?*IoBuffer = null;
        var o_0_iop_v_r: [*]const u8 = emptyConstPtr(u8);
        var o_0_io0_v_r: [*]const u8 = emptyConstPtr(u8);
        var o_0_io1_v_r: [*]const u8 = emptyConstPtr(u8);
        var o_0_io2_v_r: [*]const u8 = emptyConstPtr(u8);
        sw: switch (@as(u32, 900)) {
            900 => {
                ret = 0;
                v_bits = 0;
                n_bits = 0;
                u_r = IoBuffer{};
                v_r = &u_r;
                r_ptr = emptyConstPtr(u8);
                r_base = emptyConstPtr(u8);
                r_start = emptyConstPtr(u8);
                r_end = emptyConstPtr(u8);
                pos = 0;
                ac_huff_table_fast = emptyConstPtr(u16);
                ac_h = 0;
                ac_symbol = 0;
                ac_ht_fast = 0;
                ac_bl = 0;
                ac_code = 0;
                ac_blm1 = 0;
                ac_ht_slow = 0;
                ac_value = 0;
                ac_extend = 0;
                ac_rrrr = 0;
                ac_ssss = 0;
                z = 0;
                if (@as(u32, self.state.eob_run) > 0) {
                    self.state.eob_run -%= 1;
                    return 0;
                }
                v_bits = self.state.bitstream_bits;
                n_bits = self.state.bitstream_n_bits;
                if (self.state.bitstream_ri > self.state.bitstream_wi) {
                    return 2;
                }
                o_0_v_r = v_r;
                o_0_iop_v_r = r_ptr;
                o_0_io0_v_r = r_base;
                o_0_io1_v_r = r_start;
                o_0_io2_v_r = r_end;
                v_r = privIoReaderSet(&u_r, &r_ptr, &r_base, &r_start, &r_end, self.buffers.bitstream_buffer[@as(usize, @intCast(self.state.bitstream_ri))..@as(usize, @intCast(self.state.bitstream_wi))], @as(u64, self.state.bitstream_ri));
                if ((byteDistance(r_end, r_ptr)) < 264) {
                    ret = 1;
                    continue :sw 1000;
                }
                if (n_bits < 16) {
                    v_bits |= peekU64BE(r_ptr) >> @intCast(n_bits & 63);
                }
                z = self.state.mcu_zig_index;
                self.state.mcu_zig_index = 0;
                ac_h = self.state.mcu_blocks_ac_hselector[0];
                ac_huff_table_fast = self.state.huff_tables_fast[@intCast(ac_h)][0..].ptr;
                while (z <= (@as(u32, self.state.scan_se))) {
                    ac_ht_fast = @as(u32, ac_huff_table_fast[@as(usize, @intCast(v_bits >> 56))]);
                    if ((byteDistance(r_end, r_ptr)) < 8) {
                        ret = 2;
                        continue :sw 1000;
                    }
                    v_bits |= peekU64BE(r_ptr) >> @intCast(n_bits & 63);
                    r_ptr += @as(usize, @intCast((63 -% (n_bits & 63)) >> 3));
                    n_bits |= 56;
                    ac_bl = ac_ht_fast >> 8;
                    if (n_bits >= ac_bl) {
                        ac_symbol = 255 & ac_ht_fast;
                        v_bits <<= @intCast(ac_bl & 63);
                        n_bits -%= ac_bl;
                    } else {
                        ac_code = @as(u32, @truncate(v_bits >> 55));
                        ac_blm1 = 8;
                        v_bits <<= 9;
                        n_bits -%= 9;
                        while (true) {
                            ac_ht_slow = self.state.huff_tables_slow[@intCast(ac_h)][@intCast(ac_blm1)];
                            if (ac_code < (ac_ht_slow >> 8)) {
                                ac_symbol = @as(u32, self.state.huff_tables_symbols[@intCast(ac_h)][@as(usize, @intCast(255 & (ac_code +% ac_ht_slow)))]);
                                break;
                            }
                            ac_code = (ac_code << 1) | (@as(u32, @truncate(v_bits >> 63)));
                            v_bits <<= 1;
                            n_bits -%= 1;
                            ac_blm1 = (ac_blm1 +% 1) & 15;
                            if (ac_blm1 == 0) {
                                ac_symbol = 0;
                                break;
                            }
                        }
                    }
                    ac_rrrr = ac_symbol >> 4;
                    z +%= ac_rrrr +% 1;
                    ac_ssss = ac_symbol & 15;
                    ac_extend = EXTEND[@intCast(ac_ssss)];
                    if (ac_ssss > 0) {
                        ac_value = @as(u16, @truncate(v_bits >> @intCast(64 -% ac_ssss)));
                        ac_value +%= @as(u16, @bitCast(@as(i16, @truncate(@as(i32, ac_extend) & @as(i32, @as(u16, @truncate(@as(u32, @as(u16, @truncate(@as(u64, @bitCast((@as(i64, @bitCast(v_bits))) >> 63))))) ^ 65535)))))));
                        v_bits <<= @intCast(ac_ssss);
                        n_bits -%= ac_ssss;
                        self.buffers.mcu_blocks[0][@as(usize, @intCast(UNZIG[@intCast(z)]))] = @as(u16, @bitCast(@as(i16, @truncate(@as(i32, ac_value) << @intCast(@as(i32, self.state.scan_al))))));
                    } else if (ac_rrrr < 15) {
                        self.state.eob_run = @as(u16, @truncate(@as(u32, @as(u16, @bitCast(@as(i16, @truncate(@as(i32, 1) << @intCast(ac_rrrr)))))) -% 1));
                        if (ac_rrrr > 0) {
                            self.state.eob_run +%= @as(u16, @truncate(v_bits >> @intCast(64 -% ac_rrrr)));
                            v_bits <<= @intCast(ac_rrrr);
                            n_bits -%= ac_rrrr;
                        }
                        break;
                    }
                }
                continue :sw 1000;
            },
            1000 => {
                pos = @as(u32, @truncate((if (v_r != null) v_r.?.meta.pos else 0) +| (byteDistance(r_ptr, r_base))));
                if (pos > self.state.bitstream_wi) {
                    ret = 2;
                } else {
                    self.state.bitstream_ri = pos;
                }
                v_r = o_0_v_r;
                r_ptr = o_0_iop_v_r;
                r_base = o_0_io0_v_r;
                r_start = o_0_io1_v_r;
                r_end = o_0_io2_v_r;
                self.state.bitstream_bits = v_bits;
                self.state.bitstream_n_bits = n_bits;
                return ret;
            },
            else => unreachable,
        }
    }

    fn decodeMcuProgressiveAcLowBit(self: *Decoder, dst: *PixelBuffer, workbuf: []u8, mx: u32, my: u32) u32 {
        _ = dst;
        _ = workbuf;
        _ = mx;
        _ = my;
        var ret: u32 = 0;
        var v_bits: u64 = 0;
        var n_bits: u32 = 0;
        var one_lshift_scan_al: u16 = 0;
        var u_r: IoBuffer = .{};
        var v_r: ?*IoBuffer = null;
        var r_ptr: [*]const u8 = emptyConstPtr(u8);
        var r_base: [*]const u8 = emptyConstPtr(u8);
        var r_start: [*]const u8 = emptyConstPtr(u8);
        var r_end: [*]const u8 = emptyConstPtr(u8);
        var pos: u32 = 0;
        var ac_huff_table_fast: [*]const u16 = emptyConstPtr(u16);
        var ac_h: u8 = 0;
        var ac_symbol: u32 = 0;
        var ac_ht_fast: u32 = 0;
        var ac_bl: u32 = 0;
        var ac_code: u32 = 0;
        var ac_blm1: u32 = 0;
        var ac_ht_slow: u32 = 0;
        var ac_value: u16 = 0;
        var ac_rrrr: u32 = 0;
        var ac_ssss: u32 = 0;
        var unzig: u8 = 0;
        var bit: bool = false;
        var o_0_v_r: ?*IoBuffer = null;
        var o_0_iop_v_r: [*]const u8 = emptyConstPtr(u8);
        var o_0_io0_v_r: [*]const u8 = emptyConstPtr(u8);
        var o_0_io1_v_r: [*]const u8 = emptyConstPtr(u8);
        var o_0_io2_v_r: [*]const u8 = emptyConstPtr(u8);
        sw: switch (@as(u32, 900)) {
            900 => {
                ret = 0;
                v_bits = 0;
                n_bits = 0;
                one_lshift_scan_al = 0;
                u_r = IoBuffer{};
                v_r = &u_r;
                r_ptr = emptyConstPtr(u8);
                r_base = emptyConstPtr(u8);
                r_start = emptyConstPtr(u8);
                r_end = emptyConstPtr(u8);
                pos = 0;
                ac_huff_table_fast = emptyConstPtr(u16);
                ac_h = 0;
                ac_symbol = 0;
                ac_ht_fast = 0;
                ac_bl = 0;
                ac_code = 0;
                ac_blm1 = 0;
                ac_ht_slow = 0;
                ac_value = 0;
                ac_rrrr = 0;
                ac_ssss = 0;
                unzig = 0;
                bit = false;
                v_bits = self.state.bitstream_bits;
                n_bits = self.state.bitstream_n_bits;
                one_lshift_scan_al = @as(u16, @bitCast(@as(i16, @truncate(@as(i32, 1) << @intCast(@as(i32, self.state.scan_al))))));
                if (self.state.bitstream_ri > self.state.bitstream_wi) {
                    return 2;
                }
                o_0_v_r = v_r;
                o_0_iop_v_r = r_ptr;
                o_0_io0_v_r = r_base;
                o_0_io1_v_r = r_start;
                o_0_io2_v_r = r_end;
                v_r = privIoReaderSet(&u_r, &r_ptr, &r_base, &r_start, &r_end, self.buffers.bitstream_buffer[@as(usize, @intCast(self.state.bitstream_ri))..@as(usize, @intCast(self.state.bitstream_wi))], @as(u64, self.state.bitstream_ri));
                continue :sw 1003;
            },
            1001 => continue :sw 1006,
            1003 => {
                if ((byteDistance(r_end, r_ptr)) < 264) {
                    ret = 1;
                    continue :sw 1006;
                }
                while (true) {
                    if (@as(u32, self.state.eob_run) > 0) {
                        break;
                    }
                    ac_h = self.state.mcu_blocks_ac_hselector[0];
                    ac_huff_table_fast = self.state.huff_tables_fast[@intCast(ac_h)][0..].ptr;
                    while (true) {
                        if ((byteDistance(r_end, r_ptr)) < 8) {
                            ret = 2;
                            continue :sw 1006;
                        }
                        v_bits |= peekU64BE(r_ptr) >> @intCast(n_bits & 63);
                        r_ptr += @as(usize, @intCast((63 -% (n_bits & 63)) >> 3));
                        n_bits |= 56;
                        ac_ht_fast = @as(u32, ac_huff_table_fast[@as(usize, @intCast(v_bits >> 56))]);
                        ac_bl = ac_ht_fast >> 8;
                        if (n_bits >= ac_bl) {
                            ac_symbol = 255 & ac_ht_fast;
                            v_bits <<= @intCast(ac_bl & 63);
                            n_bits -%= ac_bl;
                        } else {
                            ac_code = @as(u32, @truncate(v_bits >> 55));
                            ac_blm1 = 8;
                            v_bits <<= 9;
                            n_bits -%= 9;
                            while (true) {
                                ac_ht_slow = self.state.huff_tables_slow[@intCast(ac_h)][@intCast(ac_blm1)];
                                if (ac_code < (ac_ht_slow >> 8)) {
                                    ac_symbol = @as(u32, self.state.huff_tables_symbols[@intCast(ac_h)][@as(usize, @intCast(255 & (ac_code +% ac_ht_slow)))]);
                                    break;
                                }
                                ac_code = (ac_code << 1) | (@as(u32, @truncate(v_bits >> 63)));
                                v_bits <<= 1;
                                n_bits -%= 1;
                                ac_blm1 = (ac_blm1 +% 1) & 15;
                                if (ac_blm1 == 0) {
                                    ac_symbol = 0;
                                    break;
                                }
                            }
                        }
                        ac_rrrr = ac_symbol >> 4;
                        ac_ssss = ac_symbol & 15;
                        ac_value = 0;
                        if (ac_ssss > 0) {
                            ac_value = @as(u16, @bitCast(@as(i16, @truncate(@as(i32, 1) << @intCast(@as(i32, self.state.scan_al))))));
                            if ((v_bits >> 63) == 0) {
                                ac_value = @as(u16, @bitCast(@as(i16, @truncate(@as(i32, 65535) << @intCast(@as(i32, self.state.scan_al))))));
                            }
                            v_bits <<= 1;
                            n_bits -%= 1;
                        } else if (ac_rrrr < 15) {
                            self.state.eob_run = @as(u16, @bitCast(@as(i16, @truncate(@as(i32, 1) << @intCast(ac_rrrr)))));
                            if (ac_rrrr > 0) {
                                self.state.eob_run +%= @as(u16, @truncate(v_bits >> @intCast(64 -% ac_rrrr)));
                                v_bits <<= @intCast(ac_rrrr);
                                n_bits -%= ac_rrrr;
                            }
                            continue :sw 1007;
                        }
                        while (true) {
                            unzig = UNZIG[@as(usize, @intCast(1 +% self.state.mcu_zig_index))];
                            if (@as(u32, self.buffers.mcu_blocks[0][@intCast(unzig)]) != 0) {
                                if (n_bits == 0) {
                                    if ((byteDistance(r_end, r_ptr)) < 8) {
                                        ret = 2;
                                        continue :sw 1006;
                                    }
                                    v_bits |= peekU64BE(r_ptr) >> @intCast(n_bits & 63);
                                    r_ptr += @as(usize, @intCast((63 -% (n_bits & 63)) >> 3));
                                    n_bits |= 56;
                                }
                                bit = (v_bits >> 63) > 0;
                                v_bits <<= 1;
                                n_bits -%= 1;
                                if (bit) {
                                    if (@as(u32, self.buffers.mcu_blocks[0][@intCast(unzig)]) < 32768) {
                                        self.buffers.mcu_blocks[0][@intCast(unzig)] +%= one_lshift_scan_al;
                                    } else {
                                        self.buffers.mcu_blocks[0][@intCast(unzig)] -%= one_lshift_scan_al;
                                    }
                                }
                            } else if (ac_rrrr <= 0) {
                                break;
                            } else {
                                ac_rrrr -%= 1;
                            }
                            if (self.state.mcu_zig_index >= (@as(u32, self.state.scan_se))) {
                                break;
                            }
                            self.state.mcu_zig_index +%= 1;
                        }
                        if (@as(u32, ac_value) != 0) {
                            self.buffers.mcu_blocks[0][@as(usize, @intCast(UNZIG[@as(usize, @intCast(1 +% self.state.mcu_zig_index))]))] = ac_value;
                        }
                        if (self.state.mcu_zig_index >= (@as(u32, self.state.scan_se))) {
                            break;
                        }
                        self.state.mcu_zig_index +%= 1;
                    }
                    continue :sw 1001;
                }
                continue :sw 1007;
            },
            1006 => {
                pos = @as(u32, @truncate((if (v_r != null) v_r.?.meta.pos else 0) +| (byteDistance(r_ptr, r_base))));
                if (pos > self.state.bitstream_wi) {
                    ret = 2;
                } else {
                    self.state.bitstream_ri = pos;
                }
                v_r = o_0_v_r;
                r_ptr = o_0_iop_v_r;
                r_base = o_0_io0_v_r;
                r_start = o_0_io1_v_r;
                r_end = o_0_io2_v_r;
                self.state.bitstream_bits = v_bits;
                self.state.bitstream_n_bits = n_bits;
                return ret;
            },
            1007 => {
                if (@as(u32, self.state.eob_run) <= 0) {
                    ret = 2;
                    continue :sw 1006;
                }
                while (true) {
                    unzig = UNZIG[@as(usize, @intCast(1 +% self.state.mcu_zig_index))];
                    if (@as(u32, self.buffers.mcu_blocks[0][@intCast(unzig)]) != 0) {
                        if (n_bits == 0) {
                            if ((byteDistance(r_end, r_ptr)) < 8) {
                                ret = 2;
                                continue :sw 1006;
                            }
                            v_bits |= peekU64BE(r_ptr) >> @intCast(n_bits & 63);
                            r_ptr += @as(usize, @intCast((63 -% (n_bits & 63)) >> 3));
                            n_bits |= 56;
                        }
                        bit = (v_bits >> 63) > 0;
                        v_bits <<= 1;
                        n_bits -%= 1;
                        if (bit) {
                            if (@as(u32, self.buffers.mcu_blocks[0][@intCast(unzig)]) < 32768) {
                                self.buffers.mcu_blocks[0][@intCast(unzig)] +%= one_lshift_scan_al;
                            } else {
                                self.buffers.mcu_blocks[0][@intCast(unzig)] -%= one_lshift_scan_al;
                            }
                        }
                    }
                    if (self.state.mcu_zig_index >= (@as(u32, self.state.scan_se))) {
                        break;
                    }
                    self.state.mcu_zig_index +%= 1;
                }
                self.state.eob_run -%= 1;
                continue :sw 1001;
            },
            else => unreachable,
        }
    }

    fn decodeMcuProgressiveDcHighBits(self: *Decoder, dst: *PixelBuffer, workbuf: []u8, mx: u32, my: u32) u32 {
        _ = dst;
        _ = workbuf;
        _ = mx;
        _ = my;
        var ret: u32 = 0;
        var v_bits: u64 = 0;
        var n_bits: u32 = 0;
        var v_csel: u8 = 0;
        var u_r: IoBuffer = .{};
        var v_r: ?*IoBuffer = null;
        var r_ptr: [*]const u8 = emptyConstPtr(u8);
        var r_base: [*]const u8 = emptyConstPtr(u8);
        var r_start: [*]const u8 = emptyConstPtr(u8);
        var r_end: [*]const u8 = emptyConstPtr(u8);
        var pos: u32 = 0;
        var dc_h: u8 = 0;
        var dc_symbol: u32 = 0;
        var dc_ht_fast: u32 = 0;
        var dc_bl: u32 = 0;
        var dc_code: u32 = 0;
        var dc_blm1: u32 = 0;
        var dc_ht_slow: u32 = 0;
        var dc_value: u16 = 0;
        var dc_extend: u16 = 0;
        var o_0_v_r: ?*IoBuffer = null;
        var o_0_iop_v_r: [*]const u8 = emptyConstPtr(u8);
        var o_0_io0_v_r: [*]const u8 = emptyConstPtr(u8);
        var o_0_io1_v_r: [*]const u8 = emptyConstPtr(u8);
        var o_0_io2_v_r: [*]const u8 = emptyConstPtr(u8);
        sw: switch (@as(u32, 900)) {
            900 => {
                ret = 0;
                v_bits = 0;
                n_bits = 0;
                v_csel = 0;
                u_r = IoBuffer{};
                v_r = &u_r;
                r_ptr = emptyConstPtr(u8);
                r_base = emptyConstPtr(u8);
                r_start = emptyConstPtr(u8);
                r_end = emptyConstPtr(u8);
                pos = 0;
                dc_h = 0;
                dc_symbol = 0;
                dc_ht_fast = 0;
                dc_bl = 0;
                dc_code = 0;
                dc_blm1 = 0;
                dc_ht_slow = 0;
                dc_value = 0;
                dc_extend = 0;
                v_bits = self.state.bitstream_bits;
                n_bits = self.state.bitstream_n_bits;
                if (self.state.bitstream_ri > self.state.bitstream_wi) {
                    return 2;
                }
                o_0_v_r = v_r;
                o_0_iop_v_r = r_ptr;
                o_0_io0_v_r = r_base;
                o_0_io1_v_r = r_start;
                o_0_io2_v_r = r_end;
                v_r = privIoReaderSet(&u_r, &r_ptr, &r_base, &r_start, &r_end, self.buffers.bitstream_buffer[@as(usize, @intCast(self.state.bitstream_ri))..@as(usize, @intCast(self.state.bitstream_wi))], @as(u64, self.state.bitstream_ri));
                while (self.state.mcu_current_block < self.state.mcu_num_blocks) {
                    if ((byteDistance(r_end, r_ptr)) < 264) {
                        ret = 1;
                        continue :sw 1000;
                    }
                    if ((byteDistance(r_end, r_ptr)) < 8) {
                        ret = 2;
                        continue :sw 1000;
                    }
                    v_bits |= peekU64BE(r_ptr) >> @intCast(n_bits & 63);
                    r_ptr += @as(usize, @intCast((63 -% (n_bits & 63)) >> 3));
                    n_bits |= 56;
                    dc_h = self.state.mcu_blocks_dc_hselector[@intCast(self.state.mcu_current_block)];
                    dc_ht_fast = @as(u32, self.state.huff_tables_fast[@intCast(dc_h)][@as(usize, @intCast(v_bits >> 56))]);
                    dc_bl = dc_ht_fast >> 8;
                    if (n_bits >= dc_bl) {
                        dc_symbol = 15 & dc_ht_fast;
                        dc_extend = EXTEND[@intCast(dc_symbol)];
                        v_bits <<= @intCast(dc_bl & 63);
                        n_bits -%= dc_bl;
                    } else {
                        dc_code = @as(u32, @truncate(v_bits >> 55));
                        dc_blm1 = 8;
                        v_bits <<= 9;
                        n_bits -%= 9;
                        while (true) {
                            dc_ht_slow = self.state.huff_tables_slow[@intCast(dc_h)][@intCast(dc_blm1)];
                            if (dc_code < (dc_ht_slow >> 8)) {
                                dc_symbol = 15 & (@as(u32, self.state.huff_tables_symbols[@intCast(dc_h)][@as(usize, @intCast(255 & (dc_code +% dc_ht_slow)))]));
                                dc_extend = EXTEND[@intCast(dc_symbol)];
                                break;
                            }
                            dc_code = (dc_code << 1) | (@as(u32, @truncate(v_bits >> 63)));
                            v_bits <<= 1;
                            n_bits -%= 1;
                            dc_blm1 = (dc_blm1 +% 1) & 15;
                            if (dc_blm1 == 0) {
                                dc_symbol = 0;
                                dc_extend = EXTEND[@intCast(dc_symbol)];
                                break;
                            }
                        }
                    }
                    dc_value = @as(u16, @truncate((v_bits >> 32) >> @intCast(32 -% dc_symbol)));
                    dc_value +%= @as(u16, @bitCast(@as(i16, @truncate(@as(i32, dc_extend) & @as(i32, @as(u16, @truncate(@as(u32, @as(u16, @truncate(@as(u64, @bitCast((@as(i64, @bitCast(v_bits))) >> 63))))) ^ 65535)))))));
                    v_bits <<= @intCast(dc_symbol);
                    n_bits -%= dc_symbol;
                    v_csel = self.state.scan_comps_cselector[@as(usize, @intCast(self.state.mcu_blocks_sselector[@intCast(self.state.mcu_current_block)]))];
                    self.state.mcu_previous_dc_values[@intCast(v_csel)] +%= dc_value;
                    self.buffers.mcu_blocks[@intCast(self.state.mcu_current_block)][0] = @as(u16, @bitCast(@as(i16, @truncate(@as(i32, self.state.mcu_previous_dc_values[@intCast(v_csel)]) << @intCast(@as(i32, self.state.scan_al))))));
                    self.state.mcu_current_block +%= 1;
                }
                self.state.mcu_current_block = 0;
                continue :sw 1000;
            },
            1000 => {
                pos = @as(u32, @truncate((if (v_r != null) v_r.?.meta.pos else 0) +| (byteDistance(r_ptr, r_base))));
                if (pos > self.state.bitstream_wi) {
                    ret = 2;
                } else {
                    self.state.bitstream_ri = pos;
                }
                v_r = o_0_v_r;
                r_ptr = o_0_iop_v_r;
                r_base = o_0_io0_v_r;
                r_start = o_0_io1_v_r;
                r_end = o_0_io2_v_r;
                self.state.bitstream_bits = v_bits;
                self.state.bitstream_n_bits = n_bits;
                return ret;
            },
            else => unreachable,
        }
    }

    fn decodeMcuProgressiveDcLowBit(self: *Decoder, dst: *PixelBuffer, workbuf: []u8, mx: u32, my: u32) u32 {
        _ = dst;
        _ = workbuf;
        _ = mx;
        _ = my;
        var ret: u32 = 0;
        var v_bits: u64 = 0;
        var n_bits: u32 = 0;
        var one_lshift_scan_al: u16 = 0;
        var u_r: IoBuffer = .{};
        var v_r: ?*IoBuffer = null;
        var r_ptr: [*]const u8 = emptyConstPtr(u8);
        var r_base: [*]const u8 = emptyConstPtr(u8);
        var r_start: [*]const u8 = emptyConstPtr(u8);
        var r_end: [*]const u8 = emptyConstPtr(u8);
        var pos: u32 = 0;
        var o_0_v_r: ?*IoBuffer = null;
        var o_0_iop_v_r: [*]const u8 = emptyConstPtr(u8);
        var o_0_io0_v_r: [*]const u8 = emptyConstPtr(u8);
        var o_0_io1_v_r: [*]const u8 = emptyConstPtr(u8);
        var o_0_io2_v_r: [*]const u8 = emptyConstPtr(u8);
        sw: switch (@as(u32, 900)) {
            900 => {
                ret = 0;
                v_bits = 0;
                n_bits = 0;
                one_lshift_scan_al = 0;
                u_r = IoBuffer{};
                v_r = &u_r;
                r_ptr = emptyConstPtr(u8);
                r_base = emptyConstPtr(u8);
                r_start = emptyConstPtr(u8);
                r_end = emptyConstPtr(u8);
                pos = 0;
                v_bits = self.state.bitstream_bits;
                n_bits = self.state.bitstream_n_bits;
                one_lshift_scan_al = @as(u16, @bitCast(@as(i16, @truncate(@as(i32, 1) << @intCast(@as(i32, self.state.scan_al))))));
                if (self.state.bitstream_ri > self.state.bitstream_wi) {
                    return 2;
                }
                o_0_v_r = v_r;
                o_0_iop_v_r = r_ptr;
                o_0_io0_v_r = r_base;
                o_0_io1_v_r = r_start;
                o_0_io2_v_r = r_end;
                v_r = privIoReaderSet(&u_r, &r_ptr, &r_base, &r_start, &r_end, self.buffers.bitstream_buffer[@as(usize, @intCast(self.state.bitstream_ri))..@as(usize, @intCast(self.state.bitstream_wi))], @as(u64, self.state.bitstream_ri));
                while (self.state.mcu_current_block < self.state.mcu_num_blocks) {
                    if ((byteDistance(r_end, r_ptr)) < 264) {
                        ret = 1;
                        continue :sw 1000;
                    }
                    if ((byteDistance(r_end, r_ptr)) < 8) {
                        ret = 2;
                        continue :sw 1000;
                    }
                    v_bits |= peekU64BE(r_ptr) >> @intCast(n_bits & 63);
                    r_ptr += @as(usize, @intCast((63 -% (n_bits & 63)) >> 3));
                    n_bits |= 56;
                    if ((v_bits >> 63) != 0) {
                        self.buffers.mcu_blocks[@intCast(self.state.mcu_current_block)][0] |= one_lshift_scan_al;
                    }
                    v_bits <<= 1;
                    n_bits -%= 1;
                    self.state.mcu_current_block +%= 1;
                }
                self.state.mcu_current_block = 0;
                continue :sw 1000;
            },
            1000 => {
                pos = @as(u32, @truncate((if (v_r != null) v_r.?.meta.pos else 0) +| (byteDistance(r_ptr, r_base))));
                if (pos > self.state.bitstream_wi) {
                    ret = 2;
                } else {
                    self.state.bitstream_ri = pos;
                }
                v_r = o_0_v_r;
                r_ptr = o_0_iop_v_r;
                r_base = o_0_io0_v_r;
                r_start = o_0_io1_v_r;
                r_end = o_0_io2_v_r;
                self.state.bitstream_bits = v_bits;
                self.state.bitstream_n_bits = n_bits;
                return ret;
            },
            else => unreachable,
        }
    }
};
