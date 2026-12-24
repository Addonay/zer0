// Copyright 2017 The Wuffs Authors. SPDX-License-Identifier: Apache-2.0 OR MIT

const std = @import("std");
const crc32 = @import("crc32.zig");
const zlib = @import("zlib.zig");
const base = @import("../base.zig");
const DecodeFrameOptions = base.DecodeFrameOptions;
const Flicks = base.Flicks;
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
const emptyMutPtr = base.emptyMutPtr;
const makePixelFormat = base.makePixelFormat;
const makeRangeIiU64 = base.makeRangeIiU64;
const makeRectIeU32 = base.makeRectIeU32;
const peekU16BE = base.peekU16BE;
const peekU24BE = base.peekU24BE;
const peekU32BE = base.peekU32BE;
const peekU32LE = base.peekU32LE;
const peekU48BE = base.peekU48BE;
const peekU64LE = base.peekU64LE;
const peekU8 = base.peekU8;
const pokeU16LE = base.pokeU16LE;
const pokeU8 = base.pokeU8;
const privIoCountSince = base.privIoCountSince;
const privIoReaderLimit = base.privIoReaderLimit;
const privIoSince = base.privIoSince;
const privIoWriterSet = base.privIoWriterSet;
const privTableU8RowU32 = base.privTableU8RowU32;
const ptrDiffU8 = base.ptrDiffU8;
const statusReprEql = base.statusReprEql;
const subsliceI = base.subsliceI;
const subsliceIJ = base.subsliceIJ;
const subsliceJ = base.subsliceJ;

pub const error_bad_animation_sequence_number: Status = .{ .repr = "#png: bad animation sequence number" };
pub const error_bad_checksum: Status = .{ .repr = "#png: bad checksum" };
pub const error_bad_chunk: Status = .{ .repr = "#png: bad chunk" };
pub const error_bad_filter: Status = .{ .repr = "#png: bad filter" };
pub const error_bad_header: Status = .{ .repr = "#png: bad header" };
pub const error_bad_text_chunk_not_latin_1: Status = .{ .repr = "#png: bad text chunk (not Latin-1)" };
pub const error_missing_palette: Status = .{ .repr = "#png: missing palette" };
pub const error_truncated_input: Status = .{ .repr = "#png: truncated input" };
pub const error_unsupported_cgbi_extension: Status = .{ .repr = "#png: unsupported CgBI extension" };
pub const error_unsupported_png_compression_method: Status = .{ .repr = "#png: unsupported PNG compression method" };
pub const error_unsupported_png_file: Status = .{ .repr = "#png: unsupported PNG file" };
pub const error_internal_error_inconsistent_i_o: Status = .{ .repr = "#png: internal error: inconsistent I/O" };
pub const error_internal_error_inconsistent_chunk_type: Status = .{ .repr = "#png: internal error: inconsistent chunk type" };
pub const error_internal_error_inconsistent_workbuf_length: Status = .{ .repr = "#png: internal error: inconsistent workbuf length" };
pub const error_internal_error_zlib_decoder_did_not_exhaust_its_input: Status = .{ .repr = "#png: internal error: zlib decoder did not exhaust its input" };
pub const DECODER_WORKBUF_LEN_MAX_INCL_WORST_CASE = 2251799562027015;
pub const DECODER_SRC_IO_BUFFER_LENGTH_MIN_INCL = 8;
pub const ANCILLARY_BIT = 32;
const INTERLACING: [8][6]u8 = .{
    .{ 0, 0, 0, 0, 0, 0 },
    .{ 3, 7, 0, 3, 7, 0 },
    .{ 3, 3, 4, 3, 7, 0 },
    .{ 2, 3, 0, 3, 3, 4 },
    .{ 2, 1, 2, 2, 3, 0 },
    .{ 1, 1, 0, 2, 1, 2 },
    .{ 1, 0, 1, 1, 1, 0 },
    .{ 0, 0, 0, 1, 0, 1 },
};
const LOW_BIT_DEPTH_MULTIPLIERS: [8]u8 = .{ 0, 255, 85, 0, 17, 0, 0, 0 };
const LOW_BIT_DEPTH_NUM_PACKS: [8]u8 = .{ 0, 8, 4, 0, 2, 0, 0, 0 };
const NUM_CHANNELS: [8]u8 = .{ 1, 0, 3, 1, 2, 0, 4, 0 };
const LATIN_1: [256]u16 = .{
    0,     0,     0,     0,     0,     0,     0,     0,     0,     0,     10,    0,     0,     0,     0,     0,
    0,     0,     0,     0,     0,     0,     0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
    32,    33,    34,    35,    36,    37,    38,    39,    40,    41,    42,    43,    44,    45,    46,    47,
    48,    49,    50,    51,    52,    53,    54,    55,    56,    57,    58,    59,    60,    61,    62,    63,
    64,    65,    66,    67,    68,    69,    70,    71,    72,    73,    74,    75,    76,    77,    78,    79,
    80,    81,    82,    83,    84,    85,    86,    87,    88,    89,    90,    91,    92,    93,    94,    95,
    96,    97,    98,    99,    100,   101,   102,   103,   104,   105,   106,   107,   108,   109,   110,   111,
    112,   113,   114,   115,   116,   117,   118,   119,   120,   121,   122,   123,   124,   125,   126,   0,
    0,     0,     0,     0,     0,     0,     0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
    0,     0,     0,     0,     0,     0,     0,     0,     0,     0,     0,     0,     0,     0,     0,     0,
    0,     41410, 41666, 41922, 42178, 42434, 42690, 42946, 43202, 43458, 43714, 43970, 44226, 44482, 44738, 44994,
    45250, 45506, 45762, 46018, 46274, 46530, 46786, 47042, 47298, 47554, 47810, 48066, 48322, 48578, 48834, 49090,
    32963, 33219, 33475, 33731, 33987, 34243, 34499, 34755, 35011, 35267, 35523, 35779, 36035, 36291, 36547, 36803,
    37059, 37315, 37571, 37827, 38083, 38339, 38595, 38851, 39107, 39363, 39619, 39875, 40131, 40387, 40643, 40899,
    41155, 41411, 41667, 41923, 42179, 42435, 42691, 42947, 43203, 43459, 43715, 43971, 44227, 44483, 44739, 44995,
    45251, 45507, 45763, 46019, 46275, 46531, 46787, 47043, 47299, 47555, 47811, 48067, 48323, 48579, 48835, 49091,
};

pub const Decoder = struct {
    state: struct {
        call_filter_and_swizzle: *const @TypeOf(filterAndSwizzleDefault) = filterAndSwizzleDefault,
        call_filter_4: *const @TypeOf(filter4Default) = filter4Default,
        call_filter_3: *const @TypeOf(filter3Default) = filter3Default,
        call_filter_1: *const @TypeOf(filter1Default) = filter1Default,
        magic: u32 = 0,
        active_coroutine: u32 = 0,
        width: u32 = 0,
        height: u32 = 0,
        pass_bytes_per_row: u64 = 0,
        workbuf_wi: u64 = 0,
        workbuf_hist_pos: u64 = 0,
        workbuf_length_min_incl: u64 = 0,
        workbuf_length_max_incl: u64 = 0,
        pass_workbuf_length: u64 = 0,
        call_sequence: u8 = 0,
        report_metadata_chrm: bool = false,
        report_metadata_cicp: bool = false,
        report_metadata_exif: bool = false,
        report_metadata_gama: bool = false,
        report_metadata_iccp: bool = false,
        report_metadata_kvp: bool = false,
        report_metadata_srgb: bool = false,
        ignore_animation: bool = false,
        ignore_checksum: bool = false,
        depth: u8 = 0,
        color_type: u8 = 0,
        filter_distance: u8 = 0,
        interlace_pass: u8 = 0,
        seen_actl: bool = false,
        seen_chrm: bool = false,
        seen_cicp: bool = false,
        seen_fctl: bool = false,
        seen_exif: bool = false,
        seen_gama: bool = false,
        seen_iccp: bool = false,
        seen_idat: bool = false,
        seen_ihdr: bool = false,
        seen_plte: bool = false,
        seen_srgb: bool = false,
        seen_trns: bool = false,
        metadata_is_zlib_compressed: bool = false,
        zlib_is_dirty: bool = false,
        one_row_at_a_time: bool = false,
        oraat_curr_row_workbuf0: u32 = 0,
        oraat_curr_row_workbuf1: u32 = 0,
        oraat_prev_row_workbuf0: u32 = 0,
        oraat_prev_row_workbuf1: u32 = 0,
        oraat_phase: u32 = 0,
        row_strip_y: u32 = 0,
        chunk_type: u32 = 0,
        chunk_type_array: [4]u8 = @splat(0),
        chunk_length: u32 = 0,
        remap_transparency: u64 = 0,
        dst_pixfmt: u32 = 0,
        src_pixfmt: u32 = 0,
        num_animation_frames_value: u32 = 0,
        num_animation_loops_value: u32 = 0,
        num_decoded_frame_configs_value: u32 = 0,
        num_decoded_frames_value: u32 = 0,
        frame_rect_x0: u32 = 0,
        frame_rect_y0: u32 = 0,
        frame_rect_x1: u32 = 0,
        frame_rect_y1: u32 = 0,
        first_rect_x0: u32 = 0,
        first_rect_y0: u32 = 0,
        first_rect_x1: u32 = 0,
        first_rect_y1: u32 = 0,
        frame_config_io_position: u64 = 0,
        first_config_io_position: u64 = 0,
        frame_duration: u64 = 0,
        first_duration: u64 = 0,
        frame_disposal: u8 = 0,
        first_disposal: u8 = 0,
        frame_overwrite_instead_of_blend: bool = false,
        first_overwrite_instead_of_blend: bool = false,
        next_animation_seq_num: u32 = 0,
        metadata_flavor: u32 = 0,
        metadata_fourcc: u32 = 0,
        metadata_x: u64 = 0,
        metadata_y: u64 = 0,
        metadata_z: u64 = 0,
        ztxt_ri: u32 = 0,
        ztxt_wi: u32 = 0,
        ztxt_hist_pos: u64 = 0,
        swizzler: PixelSwizzler = .{},
        p_decode_other_chunk: u32 = 0,
        p_decode_actl: u32 = 0,
        p_decode_chrm: u32 = 0,
        p_decode_cicp: u32 = 0,
        p_decode_fctl: u32 = 0,
        p_decode_gama: u32 = 0,
        p_decode_iccp: u32 = 0,
        p_decode_plte: u32 = 0,
        p_decode_srgb: u32 = 0,
        p_decode_trns: u32 = 0,
        p_tell_me_more: u32 = 0,
        p_do_tell_me_more: u32 = 0,
        p_decode_image_config: u32 = 0,
        p_do_decode_image_config: u32 = 0,
        p_decode_ihdr: u32 = 0,
        p_decode_frame_config: u32 = 0,
        p_do_decode_frame_config: u32 = 0,
        p_skip_frame: u32 = 0,
        p_decode_frame: u32 = 0,
        p_do_decode_frame: u32 = 0,
        p_decode_zlib: u32 = 0,
    } = .{},
    buffers: struct {
        crc32: crc32.IeeeHasher = .{},
        zlib: zlib.Decoder = .{},
        dst_palette: [1024]u8 = @splat(0),
        src_palette: [1024]u8 = @splat(0),
        s_decode_other_chunk: struct {
            scratch: u64 = 0,
        } = .{},
        s_decode_actl: struct {
            scratch: u64 = 0,
        } = .{},
        s_decode_chrm: struct {
            scratch: u64 = 0,
        } = .{},
        s_decode_cicp: struct {
            scratch: u64 = 0,
        } = .{},
        s_decode_fctl: struct {
            v_x0: u32 = 0,
            v_x1: u32 = 0,
            v_y1: u32 = 0,
            scratch: u64 = 0,
        } = .{},
        s_decode_gama: struct {
            scratch: u64 = 0,
        } = .{},
        s_decode_plte: struct {
            num_entries: u32 = 0,
            i: u32 = 0,
            scratch: u64 = 0,
        } = .{},
        s_decode_trns: struct {
            i: u32 = 0,
            v_n: u32 = 0,
            scratch: u64 = 0,
        } = .{},
        s_do_tell_me_more: struct {
            zlib_status: Status = .{},
            scratch: u64 = 0,
        } = .{},
        s_do_decode_image_config: struct {
            checksum_have: u32 = 0,
            scratch: u64 = 0,
        } = .{},
        s_decode_ihdr: struct {
            scratch: u64 = 0,
        } = .{},
        s_do_decode_frame_config: struct {
            scratch: u64 = 0,
        } = .{},
        s_skip_frame: struct {
            scratch: u64 = 0,
        } = .{},
        s_do_decode_frame: struct {
            scratch: u64 = 0,
        } = .{},
        s_decode_zlib: struct {
            workbuf1: u64 = 0,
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
        self.state.call_filter_1 = filter1Default;
        self.state.call_filter_3 = filter3Default;
        self.state.call_filter_4 = filter4Default;
        self.state.call_filter_and_swizzle = filterAndSwizzleDefault;
        {
            const z: Status = self.buffers.crc32.initialize(options);
            if (z.repr != null) {
                return z;
            }
        }
        {
            const z_1: Status = self.buffers.zlib.initialize(options);
            if (z_1.repr != null) {
                return z_1;
            }
        }
        self.state.magic = MAGIC_OK;
        return Status.ok;
    }

    fn decodeOtherChunk(self: *Decoder, src: *IoBuffer, framy: bool) Status {
        var status: Status = Status.ok;
        var src_ptr: [*]const u8 = emptyConstPtr(u8);
        var src_base: [*]const u8 = emptyConstPtr(u8);
        var src_start: [*]const u8 = emptyConstPtr(u8);
        var src_end: [*]const u8 = emptyConstPtr(u8);
        src_base = src.data.ptr;
        src_start = src_base + src.meta.ri;
        src_ptr = src_start;
        src_end = src_base + src.meta.wi;
        var resume_point: u32 = self.state.p_decode_other_chunk;
        sw: switch (resume_point) {
            0 => {
                if ((self.state.chunk_type == 1163152464) and !framy) continue :sw 1001 else continue :sw 1003;
            },
            1 => {
                status = self.decodePlte(src);
                src_ptr = src.data.ptr + src.meta.ri;
                if (!status.isOk()) {
                    continue :sw 1011;
                }
                continue :sw 1005;
            },
            2 => {
                status = self.decodeExif(src);
                src_ptr = src.data.ptr + src.meta.ri;
                if (!status.isOk()) {
                    continue :sw 1011;
                }
                self.state.seen_exif = true;
                continue :sw 1013;
            },
            3 => {
                status = self.decodeActl(src);
                src_ptr = src.data.ptr + src.meta.ri;
                if (!status.isOk()) {
                    continue :sw 1011;
                }
                self.state.seen_actl = true;
                continue :sw 1013;
            },
            4 => {
                status = self.decodeChrm(src);
                src_ptr = src.data.ptr + src.meta.ri;
                if (!status.isOk()) {
                    continue :sw 1011;
                }
                self.state.seen_chrm = true;
                continue :sw 1013;
            },
            5 => {
                status = self.decodeCicp(src);
                src_ptr = src.data.ptr + src.meta.ri;
                if (!status.isOk()) {
                    continue :sw 1011;
                }
                self.state.seen_cicp = true;
                continue :sw 1013;
            },
            6 => {
                status = self.decodeFctl(src);
                src_ptr = src.data.ptr + src.meta.ri;
                if (!status.isOk()) {
                    continue :sw 1011;
                }
                self.state.seen_fctl = true;
                continue :sw 1013;
            },
            7 => {
                status = self.decodeGama(src);
                src_ptr = src.data.ptr + src.meta.ri;
                if (!status.isOk()) {
                    continue :sw 1011;
                }
                self.state.seen_gama = true;
                continue :sw 1013;
            },
            8 => {
                status = self.decodeIccp(src);
                src_ptr = src.data.ptr + src.meta.ri;
                if (!status.isOk()) {
                    continue :sw 1011;
                }
                self.state.seen_iccp = true;
                continue :sw 1013;
            },
            9 => {
                status = self.decodeSrgb(src);
                src_ptr = src.data.ptr + src.meta.ri;
                if (!status.isOk()) {
                    continue :sw 1011;
                }
                self.state.seen_srgb = true;
                continue :sw 1013;
            },
            10 => {
                status = self.decodeTrns(src);
                src_ptr = src.data.ptr + src.meta.ri;
                if (!status.isOk()) {
                    continue :sw 1011;
                }
                continue :sw 1060;
            },
            11 => {
                if (self.buffers.s_decode_other_chunk.scratch > (byteDistance(src_end, src_ptr))) {
                    self.buffers.s_decode_other_chunk.scratch -%= byteDistance(src_end, src_ptr);
                    src_ptr = src_end;
                    status = Status.suspension_short_read;
                    continue :sw 1011;
                }
                src_ptr += @as(usize, @intCast(self.buffers.s_decode_other_chunk.scratch));
                continue :sw 1067;
            },
            1001 => {
                if (self.state.seen_plte) continue :sw 1004 else continue :sw 1006;
            },
            1002 => {
                if (self.state.chunk_type == 1716082789) continue :sw 1012 else continue :sw 1014;
            },
            1003 => {
                if ((self.state.chunk_type & 32) == 0) {
                    if (self.state.chunk_type != 1413563465) {
                        status = error_bad_chunk;
                        continue :sw 1007;
                    }
                }
                continue :sw 1002;
            },
            1004 => {
                {
                    status = error_bad_chunk;
                    continue :sw 1007;
                }
                continue :sw 1005;
            },
            1005 => {
                self.state.seen_plte = true;
                continue :sw 1002;
            },
            1006 => {
                if (@as(u32, self.state.color_type) == 3) continue :sw 1008 else continue :sw 1010;
            },
            1007 => {
                src.meta.ri = byteDistance(src_ptr, src.data.ptr);
                return status;
            },
            1008 => {
                src.meta.ri = byteDistance(src_ptr, src.data.ptr);
                resume_point = 1;
                continue :sw 1;
            },
            1010 => {
                if ((@as(u32, self.state.color_type) == 2) or (@as(u32, self.state.color_type) == 6)) {} else {
                    status = error_bad_chunk;
                    continue :sw 1007;
                }
                continue :sw 1005;
            },
            1011 => {
                self.state.p_decode_other_chunk = if (status.isSuspension()) resume_point else 0;
                continue :sw 1007;
            },
            1012 => {
                if (self.state.report_metadata_exif) continue :sw 1015 else continue :sw 1013;
            },
            1013 => {
                if (self.state.metadata_fourcc == 0) continue :sw 1065 else continue :sw 1067;
            },
            1014 => {
                if (((self.state.chunk_type == 1951945833) or (self.state.chunk_type == 1951942004)) or (self.state.chunk_type == 1951945850)) continue :sw 1017 else continue :sw 1019;
            },
            1015 => {
                if (self.state.seen_exif) {
                    status = error_bad_chunk;
                    continue :sw 1007;
                }
                src.meta.ri = byteDistance(src_ptr, src.data.ptr);
                resume_point = 2;
                continue :sw 2;
            },
            1017 => {
                {
                    if (self.state.report_metadata_kvp) {
                        self.state.metadata_flavor = 4;
                        self.state.metadata_fourcc = 1263947851;
                        self.state.metadata_x = 0;
                        self.state.metadata_y = 0;
                        self.state.metadata_z = 0;
                    }
                }
                continue :sw 1013;
            },
            1019 => {
                if (!framy) continue :sw 1020 else continue :sw 1013;
            },
            1020 => {
                if (self.state.chunk_type == 1280598881) continue :sw 1022 else continue :sw 1024;
            },
            1022 => {
                if (!self.state.ignore_animation) continue :sw 1025 else continue :sw 1013;
            },
            1024 => {
                if (self.state.chunk_type == 1297238115) continue :sw 1027 else continue :sw 1029;
            },
            1025 => {
                if (self.state.seen_actl) {
                    status = error_bad_chunk;
                    continue :sw 1007;
                }
                src.meta.ri = byteDistance(src_ptr, src.data.ptr);
                resume_point = 3;
                continue :sw 3;
            },
            1027 => {
                if (self.state.report_metadata_chrm) continue :sw 1030 else continue :sw 1013;
            },
            1029 => {
                if (self.state.chunk_type == 1346586979) continue :sw 1032 else continue :sw 1034;
            },
            1030 => {
                if (self.state.seen_chrm) {
                    status = error_bad_chunk;
                    continue :sw 1007;
                }
                src.meta.ri = byteDistance(src_ptr, src.data.ptr);
                resume_point = 4;
                continue :sw 4;
            },
            1032 => {
                if (self.state.report_metadata_cicp) continue :sw 1035 else continue :sw 1013;
            },
            1034 => {
                if (self.state.chunk_type == 1280598886) continue :sw 1037 else continue :sw 1039;
            },
            1035 => {
                if (self.state.seen_cicp) {
                    status = error_bad_chunk;
                    continue :sw 1007;
                }
                src.meta.ri = byteDistance(src_ptr, src.data.ptr);
                resume_point = 5;
                continue :sw 5;
            },
            1037 => {
                if (!self.state.ignore_animation) continue :sw 1040 else continue :sw 1013;
            },
            1039 => {
                if (self.state.chunk_type == 1095582055) continue :sw 1042 else continue :sw 1044;
            },
            1040 => {
                if (self.state.seen_fctl) {
                    status = error_bad_chunk;
                    continue :sw 1007;
                }
                src.meta.ri = byteDistance(src_ptr, src.data.ptr);
                resume_point = 6;
                continue :sw 6;
            },
            1042 => {
                if (self.state.report_metadata_gama) continue :sw 1045 else continue :sw 1013;
            },
            1044 => {
                if (self.state.chunk_type == 1346585449) continue :sw 1047 else continue :sw 1049;
            },
            1045 => {
                if (self.state.seen_gama) {
                    status = error_bad_chunk;
                    continue :sw 1007;
                }
                src.meta.ri = byteDistance(src_ptr, src.data.ptr);
                resume_point = 7;
                continue :sw 7;
            },
            1047 => {
                if (self.state.report_metadata_iccp) continue :sw 1050 else continue :sw 1013;
            },
            1049 => {
                if (self.state.chunk_type == 1111970419) continue :sw 1052 else continue :sw 1054;
            },
            1050 => {
                if (self.state.seen_iccp) {
                    status = error_bad_chunk;
                    continue :sw 1007;
                }
                src.meta.ri = byteDistance(src_ptr, src.data.ptr);
                resume_point = 8;
                continue :sw 8;
            },
            1052 => {
                if (self.state.report_metadata_srgb) continue :sw 1055 else continue :sw 1013;
            },
            1054 => {
                if (self.state.chunk_type == 1397641844) continue :sw 1057 else continue :sw 1013;
            },
            1055 => {
                if (self.state.seen_srgb) {
                    status = error_bad_chunk;
                    continue :sw 1007;
                }
                src.meta.ri = byteDistance(src_ptr, src.data.ptr);
                resume_point = 9;
                continue :sw 9;
            },
            1057 => {
                if (self.state.seen_trns or ((@as(u32, self.state.color_type) == 3) and !self.state.seen_plte)) continue :sw 1059 else continue :sw 1061;
            },
            1059 => {
                {
                    status = error_bad_chunk;
                    continue :sw 1007;
                }
                continue :sw 1060;
            },
            1060 => {
                self.state.seen_trns = true;
                continue :sw 1013;
            },
            1061 => {
                if (@as(u32, self.state.color_type) > 3) continue :sw 1060 else continue :sw 1064;
            },
            1064 => {
                src.meta.ri = byteDistance(src_ptr, src.data.ptr);
                resume_point = 10;
                continue :sw 10;
            },
            1065 => {
                self.buffers.s_decode_other_chunk.scratch = @as(u64, self.state.chunk_length);
                resume_point = 11;
                continue :sw 11;
            },
            1067 => {
                self.state.p_decode_other_chunk = 0;
                continue :sw 1007;
            },
            else => unreachable,
        }
    }

    fn decodeActl(self: *Decoder, src: *IoBuffer) Status {
        var t_0: u32 = 0;
        var t_1: u32 = 0;
        var status: Status = Status.ok;
        var src_ptr: [*]const u8 = emptyConstPtr(u8);
        var src_base: [*]const u8 = emptyConstPtr(u8);
        var src_start: [*]const u8 = emptyConstPtr(u8);
        var src_end: [*]const u8 = emptyConstPtr(u8);
        src_base = src.data.ptr;
        src_start = src_base + src.meta.ri;
        src_ptr = src_start;
        src_end = src_base + src.meta.wi;
        var resume_point: u32 = self.state.p_decode_actl;
        sw: switch (resume_point) {
            0 => {
                if (self.state.chunk_length != 8) {
                    status = error_bad_chunk;
                    continue :sw 1001;
                } else if (@as(u32, self.state.interlace_pass) > 0) {
                    status = error_unsupported_png_file;
                    continue :sw 1001;
                }
                self.state.chunk_length = 0;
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
                    const scratch: *u64 = &self.buffers.s_decode_actl.scratch;
                    var num_bits_0: u32 = @as(u32, @truncate(scratch.* & 255));
                    scratch.* >>= 8;
                    scratch.* <<= 8;
                    scratch.* |= (@as(u64, src_ptr[0])) << @intCast(56 -% num_bits_0);
                    src_ptr += 1;
                    if (num_bits_0 == 24) {
                        t_0 = @as(u32, @truncate(scratch.* >> 32));
                        break;
                    }
                    num_bits_0 +%= 8;
                    scratch.* |= @as(u64, num_bits_0);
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
                    const scratch_1: *u64 = &self.buffers.s_decode_actl.scratch;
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
            1001 => {
                src.meta.ri = byteDistance(src_ptr, src.data.ptr);
                return status;
            },
            1002 => {
                {
                    t_0 = peekU32BE(src_ptr);
                    src_ptr += 4;
                }
                continue :sw 1003;
            },
            1003 => {
                self.state.num_animation_frames_value = t_0;
                if (self.state.num_animation_frames_value == 0) {
                    status = error_bad_chunk;
                    continue :sw 1001;
                }
                resume_point = 3;
                continue :sw 3;
            },
            1004 => {
                self.buffers.s_decode_actl.scratch = 0;
                resume_point = 2;
                continue :sw 2;
            },
            1005 => {
                self.state.p_decode_actl = if (status.isSuspension()) resume_point else 0;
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
                self.state.num_animation_loops_value = t_1;
                self.state.p_decode_actl = 0;
                continue :sw 1001;
            },
            1008 => {
                self.buffers.s_decode_actl.scratch = 0;
                resume_point = 4;
                continue :sw 4;
            },
            else => unreachable,
        }
    }

    fn decodeChrm(self: *Decoder, src: *IoBuffer) Status {
        var t_0: u64 = 0;
        var t_1: u64 = 0;
        var t_2: u64 = 0;
        var t_3: u64 = 0;
        var t_4: u64 = 0;
        var t_5: u64 = 0;
        var t_6: u64 = 0;
        var t_7: u64 = 0;
        var status: Status = Status.ok;
        var u: u64 = 0;
        var src_ptr: [*]const u8 = emptyConstPtr(u8);
        var src_base: [*]const u8 = emptyConstPtr(u8);
        var src_start: [*]const u8 = emptyConstPtr(u8);
        var src_end: [*]const u8 = emptyConstPtr(u8);
        src_base = src.data.ptr;
        src_start = src_base + src.meta.ri;
        src_ptr = src_start;
        src_end = src_base + src.meta.wi;
        var resume_point: u32 = self.state.p_decode_chrm;
        sw: switch (resume_point) {
            0 => {
                if (self.state.chunk_length != 32) {
                    status = error_bad_chunk;
                    continue :sw 1001;
                }
                self.state.chunk_length = 0;
                self.state.metadata_flavor = 5;
                self.state.metadata_fourcc = 1128813133;
                self.state.metadata_x = 0;
                self.state.metadata_y = 0;
                self.state.metadata_z = 0;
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
                    const scratch: *u64 = &self.buffers.s_decode_chrm.scratch;
                    var num_bits_0: u32 = @as(u32, @truncate(scratch.* & 255));
                    scratch.* >>= 8;
                    scratch.* <<= 8;
                    scratch.* |= (@as(u64, src_ptr[0])) << @intCast(56 -% num_bits_0);
                    src_ptr += 1;
                    if (num_bits_0 == 24) {
                        t_0 = scratch.* >> 32;
                        break;
                    }
                    num_bits_0 +%= 8;
                    scratch.* |= @as(u64, num_bits_0);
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
                    const scratch_1: *u64 = &self.buffers.s_decode_chrm.scratch;
                    var num_bits_1: u32 = @as(u32, @truncate(scratch_1.* & 255));
                    scratch_1.* >>= 8;
                    scratch_1.* <<= 8;
                    scratch_1.* |= (@as(u64, src_ptr[0])) << @intCast(56 -% num_bits_1);
                    src_ptr += 1;
                    if (num_bits_1 == 24) {
                        t_1 = scratch_1.* >> 32;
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
                    const scratch_2: *u64 = &self.buffers.s_decode_chrm.scratch;
                    var num_bits_2: u32 = @as(u32, @truncate(scratch_2.* & 255));
                    scratch_2.* >>= 8;
                    scratch_2.* <<= 8;
                    scratch_2.* |= (@as(u64, src_ptr[0])) << @intCast(56 -% num_bits_2);
                    src_ptr += 1;
                    if (num_bits_2 == 24) {
                        t_2 = scratch_2.* >> 32;
                        break;
                    }
                    num_bits_2 +%= 8;
                    scratch_2.* |= @as(u64, num_bits_2);
                }
                continue :sw 1010;
            },
            7 => {
                if (ptrDiffU8(src_end, src_ptr) >= 4) continue :sw 1012 else continue :sw 1014;
            },
            8 => {
                while (true) {
                    if (src_ptr == src_end) {
                        status = Status.suspension_short_read;
                        continue :sw 1005;
                    }
                    const scratch_3: *u64 = &self.buffers.s_decode_chrm.scratch;
                    var num_bits_3: u32 = @as(u32, @truncate(scratch_3.* & 255));
                    scratch_3.* >>= 8;
                    scratch_3.* <<= 8;
                    scratch_3.* |= (@as(u64, src_ptr[0])) << @intCast(56 -% num_bits_3);
                    src_ptr += 1;
                    if (num_bits_3 == 24) {
                        t_3 = scratch_3.* >> 32;
                        break;
                    }
                    num_bits_3 +%= 8;
                    scratch_3.* |= @as(u64, num_bits_3);
                }
                continue :sw 1013;
            },
            9 => {
                if (ptrDiffU8(src_end, src_ptr) >= 4) continue :sw 1015 else continue :sw 1017;
            },
            10 => {
                while (true) {
                    if (src_ptr == src_end) {
                        status = Status.suspension_short_read;
                        continue :sw 1005;
                    }
                    const scratch_4: *u64 = &self.buffers.s_decode_chrm.scratch;
                    var num_bits_4: u32 = @as(u32, @truncate(scratch_4.* & 255));
                    scratch_4.* >>= 8;
                    scratch_4.* <<= 8;
                    scratch_4.* |= (@as(u64, src_ptr[0])) << @intCast(56 -% num_bits_4);
                    src_ptr += 1;
                    if (num_bits_4 == 24) {
                        t_4 = scratch_4.* >> 32;
                        break;
                    }
                    num_bits_4 +%= 8;
                    scratch_4.* |= @as(u64, num_bits_4);
                }
                continue :sw 1016;
            },
            11 => {
                if (ptrDiffU8(src_end, src_ptr) >= 4) continue :sw 1018 else continue :sw 1020;
            },
            12 => {
                while (true) {
                    if (src_ptr == src_end) {
                        status = Status.suspension_short_read;
                        continue :sw 1005;
                    }
                    const scratch_5: *u64 = &self.buffers.s_decode_chrm.scratch;
                    var num_bits_5: u32 = @as(u32, @truncate(scratch_5.* & 255));
                    scratch_5.* >>= 8;
                    scratch_5.* <<= 8;
                    scratch_5.* |= (@as(u64, src_ptr[0])) << @intCast(56 -% num_bits_5);
                    src_ptr += 1;
                    if (num_bits_5 == 24) {
                        t_5 = scratch_5.* >> 32;
                        break;
                    }
                    num_bits_5 +%= 8;
                    scratch_5.* |= @as(u64, num_bits_5);
                }
                continue :sw 1019;
            },
            13 => {
                if (ptrDiffU8(src_end, src_ptr) >= 4) continue :sw 1021 else continue :sw 1023;
            },
            14 => {
                while (true) {
                    if (src_ptr == src_end) {
                        status = Status.suspension_short_read;
                        continue :sw 1005;
                    }
                    const scratch_6: *u64 = &self.buffers.s_decode_chrm.scratch;
                    var num_bits_6: u32 = @as(u32, @truncate(scratch_6.* & 255));
                    scratch_6.* >>= 8;
                    scratch_6.* <<= 8;
                    scratch_6.* |= (@as(u64, src_ptr[0])) << @intCast(56 -% num_bits_6);
                    src_ptr += 1;
                    if (num_bits_6 == 24) {
                        t_6 = scratch_6.* >> 32;
                        break;
                    }
                    num_bits_6 +%= 8;
                    scratch_6.* |= @as(u64, num_bits_6);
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
                        continue :sw 1005;
                    }
                    const scratch_7: *u64 = &self.buffers.s_decode_chrm.scratch;
                    var num_bits_7: u32 = @as(u32, @truncate(scratch_7.* & 255));
                    scratch_7.* >>= 8;
                    scratch_7.* <<= 8;
                    scratch_7.* |= (@as(u64, src_ptr[0])) << @intCast(56 -% num_bits_7);
                    src_ptr += 1;
                    if (num_bits_7 == 24) {
                        t_7 = scratch_7.* >> 32;
                        break;
                    }
                    num_bits_7 +%= 8;
                    scratch_7.* |= @as(u64, num_bits_7);
                }
                continue :sw 1025;
            },
            1001 => {
                src.meta.ri = byteDistance(src_ptr, src.data.ptr);
                return status;
            },
            1002 => {
                {
                    t_0 = @as(u64, peekU32BE(src_ptr));
                    src_ptr += 4;
                }
                continue :sw 1003;
            },
            1003 => {
                u = t_0;
                self.state.metadata_x |= 16777215 & u;
                resume_point = 3;
                continue :sw 3;
            },
            1004 => {
                self.buffers.s_decode_chrm.scratch = 0;
                resume_point = 2;
                continue :sw 2;
            },
            1005 => {
                self.state.p_decode_chrm = if (status.isSuspension()) resume_point else 0;
                continue :sw 1001;
            },
            1006 => {
                {
                    t_1 = @as(u64, peekU32BE(src_ptr));
                    src_ptr += 4;
                }
                continue :sw 1007;
            },
            1007 => {
                u = t_1;
                self.state.metadata_x |= (16777215 & u) << 24;
                resume_point = 5;
                continue :sw 5;
            },
            1008 => {
                self.buffers.s_decode_chrm.scratch = 0;
                resume_point = 4;
                continue :sw 4;
            },
            1009 => {
                {
                    t_2 = @as(u64, peekU32BE(src_ptr));
                    src_ptr += 4;
                }
                continue :sw 1010;
            },
            1010 => {
                u = t_2;
                self.state.metadata_x |= (16777215 & u) << 48;
                self.state.metadata_y |= (16777215 & u) >> 16;
                resume_point = 7;
                continue :sw 7;
            },
            1011 => {
                self.buffers.s_decode_chrm.scratch = 0;
                resume_point = 6;
                continue :sw 6;
            },
            1012 => {
                {
                    t_3 = @as(u64, peekU32BE(src_ptr));
                    src_ptr += 4;
                }
                continue :sw 1013;
            },
            1013 => {
                u = t_3;
                self.state.metadata_y |= (16777215 & u) << 8;
                resume_point = 9;
                continue :sw 9;
            },
            1014 => {
                self.buffers.s_decode_chrm.scratch = 0;
                resume_point = 8;
                continue :sw 8;
            },
            1015 => {
                {
                    t_4 = @as(u64, peekU32BE(src_ptr));
                    src_ptr += 4;
                }
                continue :sw 1016;
            },
            1016 => {
                u = t_4;
                self.state.metadata_y |= (16777215 & u) << 32;
                resume_point = 11;
                continue :sw 11;
            },
            1017 => {
                self.buffers.s_decode_chrm.scratch = 0;
                resume_point = 10;
                continue :sw 10;
            },
            1018 => {
                {
                    t_5 = @as(u64, peekU32BE(src_ptr));
                    src_ptr += 4;
                }
                continue :sw 1019;
            },
            1019 => {
                u = t_5;
                self.state.metadata_y |= (16777215 & u) << 56;
                self.state.metadata_z |= (16777215 & u) >> 8;
                resume_point = 13;
                continue :sw 13;
            },
            1020 => {
                self.buffers.s_decode_chrm.scratch = 0;
                resume_point = 12;
                continue :sw 12;
            },
            1021 => {
                {
                    t_6 = @as(u64, peekU32BE(src_ptr));
                    src_ptr += 4;
                }
                continue :sw 1022;
            },
            1022 => {
                u = t_6;
                self.state.metadata_z |= (16777215 & u) << 16;
                resume_point = 15;
                continue :sw 15;
            },
            1023 => {
                self.buffers.s_decode_chrm.scratch = 0;
                resume_point = 14;
                continue :sw 14;
            },
            1024 => {
                {
                    t_7 = @as(u64, peekU32BE(src_ptr));
                    src_ptr += 4;
                }
                continue :sw 1025;
            },
            1025 => {
                u = t_7;
                self.state.metadata_z |= (16777215 & u) << 40;
                self.state.p_decode_chrm = 0;
                continue :sw 1001;
            },
            1026 => {
                self.buffers.s_decode_chrm.scratch = 0;
                resume_point = 16;
                continue :sw 16;
            },
            else => unreachable,
        }
    }

    fn decodeCicp(self: *Decoder, src: *IoBuffer) Status {
        var t_0: u64 = 0;
        var status: Status = Status.ok;
        var src_ptr: [*]const u8 = emptyConstPtr(u8);
        var src_base: [*]const u8 = emptyConstPtr(u8);
        var src_start: [*]const u8 = emptyConstPtr(u8);
        var src_end: [*]const u8 = emptyConstPtr(u8);
        src_base = src.data.ptr;
        src_start = src_base + src.meta.ri;
        src_ptr = src_start;
        src_end = src_base + src.meta.wi;
        var resume_point: u32 = self.state.p_decode_cicp;
        sw: switch (resume_point) {
            0 => {
                if (self.state.chunk_length != 4) {
                    status = error_bad_chunk;
                    continue :sw 1001;
                }
                self.state.chunk_length = 0;
                self.state.metadata_flavor = 5;
                self.state.metadata_fourcc = 1128874832;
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
                    const scratch: *u64 = &self.buffers.s_decode_cicp.scratch;
                    var num_bits_0: u32 = @as(u32, @truncate(scratch.* >> 56));
                    scratch.* <<= 8;
                    scratch.* >>= 8;
                    scratch.* |= (@as(u64, src_ptr[0])) << @intCast(num_bits_0);
                    src_ptr += 1;
                    if (num_bits_0 == 24) {
                        t_0 = scratch.*;
                        break;
                    }
                    num_bits_0 +%= 8;
                    scratch.* |= (@as(u64, num_bits_0)) << 56;
                }
                continue :sw 1003;
            },
            1001 => {
                src.meta.ri = byteDistance(src_ptr, src.data.ptr);
                return status;
            },
            1002 => {
                {
                    t_0 = @as(u64, peekU32LE(src_ptr));
                    src_ptr += 4;
                }
                continue :sw 1003;
            },
            1003 => {
                self.state.metadata_x = t_0;
                self.state.metadata_y = 0;
                self.state.metadata_z = 0;
                self.state.p_decode_cicp = 0;
                continue :sw 1001;
            },
            1004 => {
                self.buffers.s_decode_cicp.scratch = 0;
                resume_point = 2;
                continue :sw 2;
            },
            1005 => {
                self.state.p_decode_cicp = if (status.isSuspension()) resume_point else 0;
                continue :sw 1001;
            },
            else => unreachable,
        }
    }

    fn decodeExif(self: *Decoder, src: *IoBuffer) Status {
        var status: Status = .{};
        var src_ptr: [*]const u8 = emptyConstPtr(u8);
        var src_base: [*]const u8 = emptyConstPtr(u8);
        var src_start: [*]const u8 = emptyConstPtr(u8);
        var src_end: [*]const u8 = emptyConstPtr(u8);
        sw: switch (@as(u32, 900)) {
            900 => {
                status = Status.ok;
                src_ptr = emptyConstPtr(u8);
                src_base = emptyConstPtr(u8);
                src_start = emptyConstPtr(u8);
                src_end = emptyConstPtr(u8);
                src_base = src.data.ptr;
                src_start = src_base + src.meta.ri;
                src_ptr = src_start;
                src_end = src_base + src.meta.wi;
                if (self.state.chunk_length < 4) {
                    status = error_bad_chunk;
                    continue :sw 1000;
                }
                self.state.metadata_flavor = 3;
                self.state.metadata_fourcc = 1163413830;
                self.state.metadata_x = 0;
                self.state.metadata_y = src.meta.pos +| (byteDistance(src_ptr, src_base));
                self.state.metadata_z = self.state.metadata_y +| (@as(u64, self.state.chunk_length));
                self.state.chunk_length = 0;
                continue :sw 1000;
            },
            1000 => {
                src.meta.ri = byteDistance(src_ptr, src.data.ptr);
                return status;
            },
            else => unreachable,
        }
    }

    fn decodeFctl(self: *Decoder, src: *IoBuffer) Status {
        var t_0: u32 = 0;
        var t_1: u32 = 0;
        var t_2: u32 = 0;
        var t_3: u32 = 0;
        var t_4: u32 = 0;
        var t_5: u32 = 0;
        var t_6: u32 = 0;
        var t_7: u32 = 0;
        var t_8: u32 = 0;
        var status: Status = Status.ok;
        var v_x0: u32 = 0;
        var v_y0: u32 = 0;
        var v_x1: u32 = 0;
        var v_y1: u32 = 0;
        var src_ptr: [*]const u8 = emptyConstPtr(u8);
        var src_base: [*]const u8 = emptyConstPtr(u8);
        var src_start: [*]const u8 = emptyConstPtr(u8);
        var src_end: [*]const u8 = emptyConstPtr(u8);
        src_base = src.data.ptr;
        src_start = src_base + src.meta.ri;
        src_ptr = src_start;
        src_end = src_base + src.meta.wi;
        var resume_point: u32 = self.state.p_decode_fctl;
        if (resume_point != 0) {
            v_x0 = self.buffers.s_decode_fctl.v_x0;
            v_x1 = self.buffers.s_decode_fctl.v_x1;
            v_y1 = self.buffers.s_decode_fctl.v_y1;
        }
        sw: switch (resume_point) {
            0 => {
                if (self.state.chunk_length != 26) {
                    status = error_bad_chunk;
                    continue :sw 1001;
                }
                self.state.chunk_length = 0;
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
                    const scratch: *u64 = &self.buffers.s_decode_fctl.scratch;
                    var num_bits_0: u32 = @as(u32, @truncate(scratch.* & 255));
                    scratch.* >>= 8;
                    scratch.* <<= 8;
                    scratch.* |= (@as(u64, src_ptr[0])) << @intCast(56 -% num_bits_0);
                    src_ptr += 1;
                    if (num_bits_0 == 24) {
                        t_0 = @as(u32, @truncate(scratch.* >> 32));
                        break;
                    }
                    num_bits_0 +%= 8;
                    scratch.* |= @as(u64, num_bits_0);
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
                    const scratch_1: *u64 = &self.buffers.s_decode_fctl.scratch;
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
                    const scratch_2: *u64 = &self.buffers.s_decode_fctl.scratch;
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
                if (ptrDiffU8(src_end, src_ptr) >= 4) continue :sw 1012 else continue :sw 1014;
            },
            8 => {
                while (true) {
                    if (src_ptr == src_end) {
                        status = Status.suspension_short_read;
                        continue :sw 1005;
                    }
                    const scratch_3: *u64 = &self.buffers.s_decode_fctl.scratch;
                    var num_bits_3: u32 = @as(u32, @truncate(scratch_3.* & 255));
                    scratch_3.* >>= 8;
                    scratch_3.* <<= 8;
                    scratch_3.* |= (@as(u64, src_ptr[0])) << @intCast(56 -% num_bits_3);
                    src_ptr += 1;
                    if (num_bits_3 == 24) {
                        t_3 = @as(u32, @truncate(scratch_3.* >> 32));
                        break;
                    }
                    num_bits_3 +%= 8;
                    scratch_3.* |= @as(u64, num_bits_3);
                }
                continue :sw 1013;
            },
            9 => {
                if (ptrDiffU8(src_end, src_ptr) >= 4) continue :sw 1015 else continue :sw 1017;
            },
            10 => {
                while (true) {
                    if (src_ptr == src_end) {
                        status = Status.suspension_short_read;
                        continue :sw 1005;
                    }
                    const scratch_4: *u64 = &self.buffers.s_decode_fctl.scratch;
                    var num_bits_4: u32 = @as(u32, @truncate(scratch_4.* & 255));
                    scratch_4.* >>= 8;
                    scratch_4.* <<= 8;
                    scratch_4.* |= (@as(u64, src_ptr[0])) << @intCast(56 -% num_bits_4);
                    src_ptr += 1;
                    if (num_bits_4 == 24) {
                        t_4 = @as(u32, @truncate(scratch_4.* >> 32));
                        break;
                    }
                    num_bits_4 +%= 8;
                    scratch_4.* |= @as(u64, num_bits_4);
                }
                continue :sw 1016;
            },
            11 => {
                if (ptrDiffU8(src_end, src_ptr) >= 2) continue :sw 1018 else continue :sw 1020;
            },
            12 => {
                while (true) {
                    if (src_ptr == src_end) {
                        status = Status.suspension_short_read;
                        continue :sw 1005;
                    }
                    const scratch_5: *u64 = &self.buffers.s_decode_fctl.scratch;
                    var num_bits_5: u32 = @as(u32, @truncate(scratch_5.* & 255));
                    scratch_5.* >>= 8;
                    scratch_5.* <<= 8;
                    scratch_5.* |= (@as(u64, src_ptr[0])) << @intCast(56 -% num_bits_5);
                    src_ptr += 1;
                    if (num_bits_5 == 8) {
                        t_5 = @as(u32, @truncate(scratch_5.* >> 48));
                        break;
                    }
                    num_bits_5 +%= 8;
                    scratch_5.* |= @as(u64, num_bits_5);
                }
                continue :sw 1019;
            },
            13 => {
                if (ptrDiffU8(src_end, src_ptr) >= 2) continue :sw 1021 else continue :sw 1023;
            },
            14 => {
                while (true) {
                    if (src_ptr == src_end) {
                        status = Status.suspension_short_read;
                        continue :sw 1005;
                    }
                    const scratch_6: *u64 = &self.buffers.s_decode_fctl.scratch;
                    var num_bits_6: u32 = @as(u32, @truncate(scratch_6.* & 255));
                    scratch_6.* >>= 8;
                    scratch_6.* <<= 8;
                    scratch_6.* |= (@as(u64, src_ptr[0])) << @intCast(56 -% num_bits_6);
                    src_ptr += 1;
                    if (num_bits_6 == 8) {
                        t_6 = @as(u32, @truncate(scratch_6.* >> 48));
                        break;
                    }
                    num_bits_6 +%= 8;
                    scratch_6.* |= @as(u64, num_bits_6);
                }
                continue :sw 1022;
            },
            15 => {
                if (src_ptr == src_end) {
                    status = Status.suspension_short_read;
                    continue :sw 1005;
                }
                t_7 = @as(u32, src_ptr[0]);
                src_ptr += 1;
                v_x0 = t_7;
                if (v_x0 == 0) {
                    self.state.frame_disposal = 0;
                } else if (v_x0 == 1) {
                    self.state.frame_disposal = 1;
                } else if (v_x0 == 2) {
                    self.state.frame_disposal = 2;
                } else {
                    status = error_bad_chunk;
                    continue :sw 1001;
                }
                resume_point = 16;
                continue :sw 16;
            },
            16 => {
                if (src_ptr == src_end) {
                    status = Status.suspension_short_read;
                    continue :sw 1005;
                }
                t_8 = @as(u32, src_ptr[0]);
                src_ptr += 1;
                v_x0 = t_8;
                if (v_x0 == 0) {
                    self.state.frame_overwrite_instead_of_blend = true;
                } else if (v_x0 == 1) {
                    self.state.frame_overwrite_instead_of_blend = false;
                } else {
                    status = error_bad_chunk;
                    continue :sw 1001;
                }
                if (self.state.num_decoded_frame_configs_value == 0) {
                    self.state.first_rect_x0 = self.state.frame_rect_x0;
                    self.state.first_rect_y0 = self.state.frame_rect_y0;
                    self.state.first_rect_x1 = self.state.frame_rect_x1;
                    self.state.first_rect_y1 = self.state.frame_rect_y1;
                    self.state.first_duration = self.state.frame_duration;
                    self.state.first_disposal = self.state.frame_disposal;
                    self.state.first_overwrite_instead_of_blend = self.state.frame_overwrite_instead_of_blend;
                }
                self.state.p_decode_fctl = 0;
                continue :sw 1001;
            },
            1001 => {
                src.meta.ri = byteDistance(src_ptr, src.data.ptr);
                return status;
            },
            1002 => {
                {
                    t_0 = peekU32BE(src_ptr);
                    src_ptr += 4;
                }
                continue :sw 1003;
            },
            1003 => {
                v_x0 = t_0;
                if (v_x0 != self.state.next_animation_seq_num) {
                    status = error_bad_animation_sequence_number;
                    continue :sw 1001;
                } else if (self.state.next_animation_seq_num >= 4294967295) {
                    status = error_unsupported_png_file;
                    continue :sw 1001;
                }
                self.state.next_animation_seq_num +%= 1;
                resume_point = 3;
                continue :sw 3;
            },
            1004 => {
                self.buffers.s_decode_fctl.scratch = 0;
                resume_point = 2;
                continue :sw 2;
            },
            1005 => {
                self.state.p_decode_fctl = if (status.isSuspension()) resume_point else 0;
                self.buffers.s_decode_fctl.v_x0 = v_x0;
                self.buffers.s_decode_fctl.v_x1 = v_x1;
                self.buffers.s_decode_fctl.v_y1 = v_y1;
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
                v_x1 = t_1;
                resume_point = 5;
                continue :sw 5;
            },
            1008 => {
                self.buffers.s_decode_fctl.scratch = 0;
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
                v_y1 = t_2;
                resume_point = 7;
                continue :sw 7;
            },
            1011 => {
                self.buffers.s_decode_fctl.scratch = 0;
                resume_point = 6;
                continue :sw 6;
            },
            1012 => {
                {
                    t_3 = peekU32BE(src_ptr);
                    src_ptr += 4;
                }
                continue :sw 1013;
            },
            1013 => {
                v_x0 = t_3;
                resume_point = 9;
                continue :sw 9;
            },
            1014 => {
                self.buffers.s_decode_fctl.scratch = 0;
                resume_point = 8;
                continue :sw 8;
            },
            1015 => {
                {
                    t_4 = peekU32BE(src_ptr);
                    src_ptr += 4;
                }
                continue :sw 1016;
            },
            1016 => {
                v_y0 = t_4;
                v_x1 +%= v_x0;
                v_y1 +%= v_y0;
                if ((((((v_x0 >= v_x1) or (v_x0 > self.state.width)) or (v_x1 > self.state.width)) or (v_y0 >= v_y1)) or (v_y0 > self.state.height)) or (v_y1 > self.state.height)) {
                    status = error_bad_chunk;
                    continue :sw 1001;
                }
                self.state.frame_rect_x0 = v_x0;
                self.state.frame_rect_y0 = v_y0;
                self.state.frame_rect_x1 = v_x1;
                self.state.frame_rect_y1 = v_y1;
                resume_point = 11;
                continue :sw 11;
            },
            1017 => {
                self.buffers.s_decode_fctl.scratch = 0;
                resume_point = 10;
                continue :sw 10;
            },
            1018 => {
                {
                    t_5 = @as(u32, peekU16BE(src_ptr));
                    src_ptr += 2;
                }
                continue :sw 1019;
            },
            1019 => {
                v_x0 = t_5;
                resume_point = 13;
                continue :sw 13;
            },
            1020 => {
                self.buffers.s_decode_fctl.scratch = 0;
                resume_point = 12;
                continue :sw 12;
            },
            1021 => {
                {
                    t_6 = @as(u32, peekU16BE(src_ptr));
                    src_ptr += 2;
                }
                continue :sw 1022;
            },
            1022 => {
                v_x1 = t_6;
                if (v_x1 <= 0) {
                    self.state.frame_duration = (@as(u64, v_x0)) *% 7056000;
                } else {
                    self.state.frame_duration = ((@as(u64, v_x0)) *% 705600000) / (@as(u64, v_x1));
                }
                resume_point = 15;
                continue :sw 15;
            },
            1023 => {
                self.buffers.s_decode_fctl.scratch = 0;
                resume_point = 14;
                continue :sw 14;
            },
            else => unreachable,
        }
    }

    fn decodeGama(self: *Decoder, src: *IoBuffer) Status {
        var t_0: u64 = 0;
        var status: Status = Status.ok;
        var src_ptr: [*]const u8 = emptyConstPtr(u8);
        var src_base: [*]const u8 = emptyConstPtr(u8);
        var src_start: [*]const u8 = emptyConstPtr(u8);
        var src_end: [*]const u8 = emptyConstPtr(u8);
        src_base = src.data.ptr;
        src_start = src_base + src.meta.ri;
        src_ptr = src_start;
        src_end = src_base + src.meta.wi;
        var resume_point: u32 = self.state.p_decode_gama;
        sw: switch (resume_point) {
            0 => {
                if (self.state.chunk_length != 4) {
                    status = error_bad_chunk;
                    continue :sw 1001;
                }
                self.state.chunk_length = 0;
                self.state.metadata_flavor = 5;
                self.state.metadata_fourcc = 1195461953;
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
                    const scratch: *u64 = &self.buffers.s_decode_gama.scratch;
                    var num_bits_0: u32 = @as(u32, @truncate(scratch.* & 255));
                    scratch.* >>= 8;
                    scratch.* <<= 8;
                    scratch.* |= (@as(u64, src_ptr[0])) << @intCast(56 -% num_bits_0);
                    src_ptr += 1;
                    if (num_bits_0 == 24) {
                        t_0 = scratch.* >> 32;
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
                    t_0 = @as(u64, peekU32BE(src_ptr));
                    src_ptr += 4;
                }
                continue :sw 1003;
            },
            1003 => {
                self.state.metadata_x = t_0;
                self.state.metadata_y = 0;
                self.state.metadata_z = 0;
                self.state.p_decode_gama = 0;
                continue :sw 1001;
            },
            1004 => {
                self.buffers.s_decode_gama.scratch = 0;
                resume_point = 2;
                continue :sw 2;
            },
            1005 => {
                self.state.p_decode_gama = if (status.isSuspension()) resume_point else 0;
                continue :sw 1001;
            },
            else => unreachable,
        }
    }

    fn decodeIccp(self: *Decoder, src: *IoBuffer) Status {
        var t_0: u8 = 0;
        var t_1: u8 = 0;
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
        var resume_point: u32 = self.state.p_decode_iccp;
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
                if (@as(u32, c8) == 0) {
                    continue :sw 1001;
                }
                continue :sw 1002;
            },
            2 => {
                if (src_ptr == src_end) {
                    status = Status.suspension_short_read;
                    continue :sw 1004;
                }
                t_1 = src_ptr[0];
                src_ptr += 1;
                c8 = t_1;
                if (@as(u32, c8) != 0) {
                    status = error_unsupported_png_compression_method;
                    continue :sw 1003;
                }
                self.state.metadata_is_zlib_compressed = true;
                self.state.metadata_flavor = 4;
                self.state.metadata_fourcc = 1229144912;
                self.state.metadata_x = 0;
                self.state.metadata_y = 0;
                self.state.metadata_z = 0;
                self.state.p_decode_iccp = 0;
                continue :sw 1003;
            },
            1001 => {
                if (self.state.chunk_length <= 0) {
                    status = error_bad_chunk;
                    continue :sw 1003;
                }
                self.state.chunk_length -%= 1;
                resume_point = 2;
                continue :sw 2;
            },
            1002 => {
                if (self.state.chunk_length <= 0) {
                    status = error_bad_chunk;
                    continue :sw 1003;
                }
                self.state.chunk_length -%= 1;
                resume_point = 1;
                continue :sw 1;
            },
            1003 => {
                src.meta.ri = byteDistance(src_ptr, src.data.ptr);
                return status;
            },
            1004 => {
                self.state.p_decode_iccp = if (status.isSuspension()) resume_point else 0;
                continue :sw 1003;
            },
            else => unreachable,
        }
    }

    fn decodePlte(self: *Decoder, src: *IoBuffer) Status {
        var t_0: u32 = 0;
        var status: Status = Status.ok;
        var num_entries: u32 = 0;
        var i: u32 = 0;
        var argb: u32 = 0;
        var src_ptr: [*]const u8 = emptyConstPtr(u8);
        var src_base: [*]const u8 = emptyConstPtr(u8);
        var src_start: [*]const u8 = emptyConstPtr(u8);
        var src_end: [*]const u8 = emptyConstPtr(u8);
        src_base = src.data.ptr;
        src_start = src_base + src.meta.ri;
        src_ptr = src_start;
        src_end = src_base + src.meta.wi;
        var resume_point: u32 = self.state.p_decode_plte;
        if (resume_point != 0) {
            num_entries = self.buffers.s_decode_plte.num_entries;
            i = self.buffers.s_decode_plte.i;
        }
        sw: switch (resume_point) {
            0 => {
                if ((self.state.chunk_length > 768) or ((self.state.chunk_length % 3) != 0)) {
                    status = error_bad_chunk;
                    continue :sw 1001;
                }
                num_entries = self.state.chunk_length / 3;
                self.state.chunk_length = 0;
                continue :sw 1003;
            },
            1 => {
                if (ptrDiffU8(src_end, src_ptr) >= 3) continue :sw 1005 else continue :sw 1007;
            },
            2 => {
                while (true) {
                    if (src_ptr == src_end) {
                        status = Status.suspension_short_read;
                        continue :sw 1008;
                    }
                    const scratch: *u64 = &self.buffers.s_decode_plte.scratch;
                    var num_bits_0: u32 = @as(u32, @truncate(scratch.* & 255));
                    scratch.* >>= 8;
                    scratch.* <<= 8;
                    scratch.* |= (@as(u64, src_ptr[0])) << @intCast(56 -% num_bits_0);
                    src_ptr += 1;
                    if (num_bits_0 == 16) {
                        t_0 = @as(u32, @truncate(scratch.* >> 40));
                        break;
                    }
                    num_bits_0 +%= 8;
                    scratch.* |= @as(u64, num_bits_0);
                }
                continue :sw 1006;
            },
            1001 => {
                src.meta.ri = byteDistance(src_ptr, src.data.ptr);
                return status;
            },
            1002 => {
                while (i < 256) {
                    self.buffers.src_palette[@as(usize, @intCast(4 *% i))] = 0;
                    self.buffers.src_palette[@as(usize, @intCast((4 *% i) +% 1))] = 0;
                    self.buffers.src_palette[@as(usize, @intCast((4 *% i) +% 2))] = 0;
                    self.buffers.src_palette[@as(usize, @intCast((4 *% i) +% 3))] = 255;
                    i +%= 1;
                }
                self.state.p_decode_plte = 0;
                continue :sw 1001;
            },
            1003 => {
                if (i < num_entries) continue :sw 1004 else continue :sw 1002;
            },
            1004 => {
                resume_point = 1;
                continue :sw 1;
            },
            1005 => {
                {
                    t_0 = peekU24BE(src_ptr);
                    src_ptr += 3;
                }
                continue :sw 1006;
            },
            1006 => {
                argb = t_0;
                argb |= 4278190080;
                self.buffers.src_palette[@as(usize, @intCast(4 *% i))] = @as(u8, @truncate(argb));
                self.buffers.src_palette[@as(usize, @intCast((4 *% i) +% 1))] = @as(u8, @truncate(argb >> 8));
                self.buffers.src_palette[@as(usize, @intCast((4 *% i) +% 2))] = @as(u8, @truncate(argb >> 16));
                self.buffers.src_palette[@as(usize, @intCast((4 *% i) +% 3))] = @as(u8, @truncate(argb >> 24));
                i +%= 1;
                continue :sw 1003;
            },
            1007 => {
                self.buffers.s_decode_plte.scratch = 0;
                resume_point = 2;
                continue :sw 2;
            },
            1008 => {
                self.state.p_decode_plte = if (status.isSuspension()) resume_point else 0;
                self.buffers.s_decode_plte.num_entries = num_entries;
                self.buffers.s_decode_plte.i = i;
                continue :sw 1001;
            },
            else => unreachable,
        }
    }

    fn decodeSrgb(self: *Decoder, src: *IoBuffer) Status {
        var t_0: u64 = 0;
        var status: Status = Status.ok;
        var src_ptr: [*]const u8 = emptyConstPtr(u8);
        var src_base: [*]const u8 = emptyConstPtr(u8);
        var src_start: [*]const u8 = emptyConstPtr(u8);
        var src_end: [*]const u8 = emptyConstPtr(u8);
        src_base = src.data.ptr;
        src_start = src_base + src.meta.ri;
        src_ptr = src_start;
        src_end = src_base + src.meta.wi;
        var resume_point: u32 = self.state.p_decode_srgb;
        sw: switch (resume_point) {
            0 => {
                if (self.state.chunk_length != 1) {
                    status = error_bad_chunk;
                    continue :sw 1001;
                }
                self.state.chunk_length = 0;
                self.state.metadata_flavor = 5;
                self.state.metadata_fourcc = 1397901122;
                resume_point = 1;
                continue :sw 1;
            },
            1 => {
                if (src_ptr == src_end) {
                    status = Status.suspension_short_read;
                    continue :sw 1002;
                }
                t_0 = @as(u64, src_ptr[0]);
                src_ptr += 1;
                self.state.metadata_x = t_0;
                self.state.metadata_y = 0;
                self.state.metadata_z = 0;
                self.state.p_decode_srgb = 0;
                continue :sw 1001;
            },
            1001 => {
                src.meta.ri = byteDistance(src_ptr, src.data.ptr);
                return status;
            },
            1002 => {
                self.state.p_decode_srgb = if (status.isSuspension()) resume_point else 0;
                continue :sw 1001;
            },
            else => unreachable,
        }
    }

    fn decodeTrns(self: *Decoder, src: *IoBuffer) Status {
        var t_0: u64 = 0;
        var t_1: u64 = 0;
        var t_2: u8 = 0;
        var status: Status = Status.ok;
        var i: u32 = 0;
        var v_n: u32 = 0;
        var u: u64 = 0;
        var src_ptr: [*]const u8 = emptyConstPtr(u8);
        var src_base: [*]const u8 = emptyConstPtr(u8);
        var src_start: [*]const u8 = emptyConstPtr(u8);
        var src_end: [*]const u8 = emptyConstPtr(u8);
        src_base = src.data.ptr;
        src_start = src_base + src.meta.ri;
        src_ptr = src_start;
        src_end = src_base + src.meta.wi;
        var resume_point: u32 = self.state.p_decode_trns;
        if (resume_point != 0) {
            i = self.buffers.s_decode_trns.i;
            v_n = self.buffers.s_decode_trns.v_n;
        }
        sw: switch (resume_point) {
            0 => {
                if (@as(u32, self.state.color_type) == 0) continue :sw 1001 else continue :sw 1003;
            },
            1 => {
                if (ptrDiffU8(src_end, src_ptr) >= 2) continue :sw 1005 else continue :sw 1007;
            },
            2 => {
                while (true) {
                    if (src_ptr == src_end) {
                        status = Status.suspension_short_read;
                        continue :sw 1008;
                    }
                    const scratch: *u64 = &self.buffers.s_decode_trns.scratch;
                    var num_bits_0: u32 = @as(u32, @truncate(scratch.* & 255));
                    scratch.* >>= 8;
                    scratch.* <<= 8;
                    scratch.* |= (@as(u64, src_ptr[0])) << @intCast(56 -% num_bits_0);
                    src_ptr += 1;
                    if (num_bits_0 == 8) {
                        t_0 = scratch.* >> 48;
                        break;
                    }
                    num_bits_0 +%= 8;
                    scratch.* |= @as(u64, num_bits_0);
                }
                continue :sw 1006;
            },
            3 => {
                if (ptrDiffU8(src_end, src_ptr) >= 6) continue :sw 1012 else continue :sw 1014;
            },
            4 => {
                while (true) {
                    if (src_ptr == src_end) {
                        status = Status.suspension_short_read;
                        continue :sw 1008;
                    }
                    const scratch_1: *u64 = &self.buffers.s_decode_trns.scratch;
                    var num_bits_1: u32 = @as(u32, @truncate(scratch_1.* & 255));
                    scratch_1.* >>= 8;
                    scratch_1.* <<= 8;
                    scratch_1.* |= (@as(u64, src_ptr[0])) << @intCast(56 -% num_bits_1);
                    src_ptr += 1;
                    if (num_bits_1 == 40) {
                        t_1 = scratch_1.* >> 16;
                        break;
                    }
                    num_bits_1 +%= 8;
                    scratch_1.* |= @as(u64, num_bits_1);
                }
                continue :sw 1013;
            },
            5 => {
                if (src_ptr == src_end) {
                    status = Status.suspension_short_read;
                    continue :sw 1008;
                }
                t_2 = src_ptr[0];
                src_ptr += 1;
                self.buffers.src_palette[@as(usize, @intCast((4 *% i) +% 3))] = t_2;
                i +%= 1;
                continue :sw 1019;
            },
            1001 => {
                self.state.call_filter_and_swizzle = filterAndSwizzleTricky;
                if (@as(u32, self.state.depth) <= 8) {
                    self.state.dst_pixfmt = 2164295816;
                    self.state.src_pixfmt = 2164295816;
                } else {
                    self.state.dst_pixfmt = 2164308923;
                    self.state.src_pixfmt = 2164308923;
                }
                if (self.state.chunk_length != 2) {
                    status = error_bad_chunk;
                    continue :sw 1004;
                }
                self.state.chunk_length = 0;
                resume_point = 1;
                continue :sw 1;
            },
            1003 => {
                if (@as(u32, self.state.color_type) == 2) continue :sw 1009 else continue :sw 1011;
            },
            1004 => {
                src.meta.ri = byteDistance(src_ptr, src.data.ptr);
                return status;
            },
            1005 => {
                {
                    t_0 = @as(u64, peekU16BE(src_ptr));
                    src_ptr += 2;
                }
                continue :sw 1006;
            },
            1006 => {
                u = t_0;
                if (@as(u32, self.state.depth) <= 1) {
                    self.state.remap_transparency = ((u & 1) *% 16777215) | 4278190080;
                } else if (@as(u32, self.state.depth) <= 2) {
                    self.state.remap_transparency = ((u & 3) *% 5592405) | 4278190080;
                } else if (@as(u32, self.state.depth) <= 4) {
                    self.state.remap_transparency = ((u & 15) *% 1118481) | 4278190080;
                } else if (@as(u32, self.state.depth) <= 8) {
                    self.state.remap_transparency = ((u & 255) *% 65793) | 4278190080;
                } else {
                    self.state.remap_transparency = (u *% 4295032833) | 18446462598732840960;
                }
                continue :sw 1021;
            },
            1007 => {
                self.buffers.s_decode_trns.scratch = 0;
                resume_point = 2;
                continue :sw 2;
            },
            1008 => {
                self.state.p_decode_trns = if (status.isSuspension()) resume_point else 0;
                self.buffers.s_decode_trns.i = i;
                self.buffers.s_decode_trns.v_n = v_n;
                continue :sw 1004;
            },
            1009 => {
                self.state.call_filter_and_swizzle = filterAndSwizzleTricky;
                if (@as(u32, self.state.depth) <= 8) {
                    self.state.dst_pixfmt = 2164295816;
                    self.state.src_pixfmt = 2164295816;
                } else {
                    self.state.dst_pixfmt = 2164308923;
                    self.state.src_pixfmt = 2164308923;
                }
                if (self.state.chunk_length != 6) {
                    status = error_bad_chunk;
                    continue :sw 1004;
                }
                self.state.chunk_length = 0;
                resume_point = 3;
                continue :sw 3;
            },
            1011 => {
                if (@as(u32, self.state.color_type) == 3) continue :sw 1015 else continue :sw 1017;
            },
            1012 => {
                {
                    t_1 = peekU48BE(src_ptr);
                    src_ptr += 6;
                }
                continue :sw 1013;
            },
            1013 => {
                u = t_1;
                if (@as(u32, self.state.depth) <= 8) {
                    self.state.remap_transparency = (((255 & u) | (65280 & (u >> 8))) | (16711680 & (u >> 16))) | 4278190080;
                } else {
                    self.state.remap_transparency = u | 18446462598732840960;
                }
                continue :sw 1021;
            },
            1014 => {
                self.buffers.s_decode_trns.scratch = 0;
                resume_point = 4;
                continue :sw 4;
            },
            1015 => {
                self.state.dst_pixfmt = 2164523016;
                self.state.src_pixfmt = 2164523016;
                if (self.state.chunk_length > 256) {
                    status = error_bad_chunk;
                    continue :sw 1004;
                }
                v_n = self.state.chunk_length;
                self.state.chunk_length = 0;
                continue :sw 1019;
            },
            1017 => {
                {
                    status = error_bad_chunk;
                    continue :sw 1004;
                }
                continue :sw 1021;
            },
            1019 => {
                if (i < v_n) continue :sw 1020 else continue :sw 1021;
            },
            1020 => {
                resume_point = 5;
                continue :sw 5;
            },
            1021 => {
                self.state.p_decode_trns = 0;
                continue :sw 1004;
            },
            else => unreachable,
        }
    }

    fn filter1(self: *Decoder, curr: []u8) void {
        self.state.call_filter_1(self, curr);
        return;
    }

    fn filter1Default(self: *Decoder, curr: []u8) void {
        var filter_distance: u64 = 0;
        var fa: u8 = 0;
        var i_start: u64 = 0;
        var i: u64 = 0;
        filter_distance = @as(u64, self.state.filter_distance);
        i_start = 0;
        while (i_start < filter_distance) {
            fa = 0;
            i = i_start;
            while (i < curr.len) {
                curr.ptr[@intCast(i)] = @as(u8, @bitCast(@as(i8, @truncate(@as(i32, curr.ptr[@intCast(i)]) + @as(i32, fa)))));
                fa = curr.ptr[@intCast(i)];
                i +%= filter_distance;
            }
            i_start +%= 1;
        }
        return;
    }

    fn filter1Distance3Fallback(self: *Decoder, curr: []u8) void {
        _ = self;
        var v_curr: []u8 = &.{};
        var fa0: u8 = 0;
        var fa1: u8 = 0;
        var fa2: u8 = 0;
        {
            const i_slice_curr: []u8 = curr;
            v_curr.ptr = i_slice_curr.ptr;
            v_curr.len = 3;
            const i_end0_curr: [*]const u8 = v_curr.ptr + (((i_slice_curr.len -% byteDistance(v_curr.ptr, i_slice_curr.ptr)) / 6) *% 6);
            while (@intFromPtr(v_curr.ptr) < @intFromPtr(i_end0_curr)) {
                fa0 = @as(u8, @bitCast(@as(i8, @truncate(@as(i32, fa0) + @as(i32, v_curr.ptr[0])))));
                v_curr.ptr[0] = fa0;
                fa1 = @as(u8, @bitCast(@as(i8, @truncate(@as(i32, fa1) + @as(i32, v_curr.ptr[1])))));
                v_curr.ptr[1] = fa1;
                fa2 = @as(u8, @bitCast(@as(i8, @truncate(@as(i32, fa2) + @as(i32, v_curr.ptr[2])))));
                v_curr.ptr[2] = fa2;
                v_curr.ptr += 3;
                fa0 = @as(u8, @bitCast(@as(i8, @truncate(@as(i32, fa0) + @as(i32, v_curr.ptr[0])))));
                v_curr.ptr[0] = fa0;
                fa1 = @as(u8, @bitCast(@as(i8, @truncate(@as(i32, fa1) + @as(i32, v_curr.ptr[1])))));
                v_curr.ptr[1] = fa1;
                fa2 = @as(u8, @bitCast(@as(i8, @truncate(@as(i32, fa2) + @as(i32, v_curr.ptr[2])))));
                v_curr.ptr[2] = fa2;
                v_curr.ptr += 3;
            }
            v_curr.len = 3;
            const i_end1_curr: [*]const u8 = v_curr.ptr + (((i_slice_curr.len -% byteDistance(v_curr.ptr, i_slice_curr.ptr)) / 3) *% 3);
            while (@intFromPtr(v_curr.ptr) < @intFromPtr(i_end1_curr)) {
                fa0 = @as(u8, @bitCast(@as(i8, @truncate(@as(i32, fa0) + @as(i32, v_curr.ptr[0])))));
                v_curr.ptr[0] = fa0;
                fa1 = @as(u8, @bitCast(@as(i8, @truncate(@as(i32, fa1) + @as(i32, v_curr.ptr[1])))));
                v_curr.ptr[1] = fa1;
                fa2 = @as(u8, @bitCast(@as(i8, @truncate(@as(i32, fa2) + @as(i32, v_curr.ptr[2])))));
                v_curr.ptr[2] = fa2;
                v_curr.ptr += 3;
            }
            v_curr.len = 0;
        }
        return;
    }

    fn filter1Distance4Fallback(self: *Decoder, curr: []u8) void {
        _ = self;
        var v_curr: []u8 = &.{};
        var fa0: u8 = 0;
        var fa1: u8 = 0;
        var fa2: u8 = 0;
        var fa3: u8 = 0;
        {
            const i_slice_curr: []u8 = curr;
            v_curr.ptr = i_slice_curr.ptr;
            v_curr.len = 4;
            const i_end0_curr: [*]const u8 = v_curr.ptr + (((i_slice_curr.len -% byteDistance(v_curr.ptr, i_slice_curr.ptr)) / 4) *% 4);
            while (@intFromPtr(v_curr.ptr) < @intFromPtr(i_end0_curr)) {
                fa0 = @as(u8, @bitCast(@as(i8, @truncate(@as(i32, fa0) + @as(i32, v_curr.ptr[0])))));
                v_curr.ptr[0] = fa0;
                fa1 = @as(u8, @bitCast(@as(i8, @truncate(@as(i32, fa1) + @as(i32, v_curr.ptr[1])))));
                v_curr.ptr[1] = fa1;
                fa2 = @as(u8, @bitCast(@as(i8, @truncate(@as(i32, fa2) + @as(i32, v_curr.ptr[2])))));
                v_curr.ptr[2] = fa2;
                fa3 = @as(u8, @bitCast(@as(i8, @truncate(@as(i32, fa3) + @as(i32, v_curr.ptr[3])))));
                v_curr.ptr[3] = fa3;
                v_curr.ptr += 4;
            }
            v_curr.len = 0;
        }
        return;
    }

    fn filter2(self: *Decoder, curr: []u8, prev: []const u8) void {
        _ = self;
        var v_n: u64 = 0;
        var i: u64 = 0;
        v_n = @as(u64, @min(curr.len, prev.len));
        i = 0;
        while (i < v_n) {
            curr.ptr[@intCast(i)] = @as(u8, @bitCast(@as(i8, @truncate(@as(i32, curr.ptr[@intCast(i)]) + @as(i32, prev.ptr[@intCast(i)])))));
            i +%= 1;
        }
        return;
    }

    fn filter3(self: *Decoder, curr: []u8, prev: []const u8) void {
        self.state.call_filter_3(self, curr, prev);
        return;
    }

    fn filter3Default(self: *Decoder, curr: []u8, prev: []const u8) void {
        var filter_distance: u64 = 0;
        var v_n: u64 = 0;
        var i: u64 = 0;
        filter_distance = @as(u64, self.state.filter_distance);
        if (prev.len == 0) {
            i = filter_distance;
            while (i < curr.len) {
                curr.ptr[@intCast(i)] = @as(u8, @bitCast(@as(i8, @truncate(@as(i32, curr.ptr[@intCast(i)]) + @as(i32, @as(u8, @truncate(@as(u32, curr.ptr[@as(usize, @intCast(i -% filter_distance))]) / 2)))))));
                i +%= 1;
            }
        } else {
            v_n = @as(u64, @min(curr.len, prev.len));
            i = 0;
            while ((i < v_n) and (i < filter_distance)) {
                curr.ptr[@intCast(i)] = @as(u8, @bitCast(@as(i8, @truncate(@as(i32, curr.ptr[@intCast(i)]) + @as(i32, @as(u8, @truncate(@as(u32, prev.ptr[@intCast(i)]) / 2)))))));
                i +%= 1;
            }
            i = filter_distance;
            while (i < v_n) {
                curr.ptr[@intCast(i)] = @as(u8, @bitCast(@as(i8, @truncate(@as(i32, curr.ptr[@intCast(i)]) + @as(i32, @as(u8, @truncate(((@as(u32, curr.ptr[@as(usize, @intCast(i -% filter_distance))])) +% (@as(u32, prev.ptr[@intCast(i)]))) / 2)))))));
                i +%= 1;
            }
        }
        return;
    }

    fn filter3Distance3Fallback(self: *Decoder, curr: []u8, prev: []const u8) void {
        _ = self;
        var v_curr: []u8 = &.{};
        var v_prev: []const u8 = &.{};
        var fa0: u8 = 0;
        var fa1: u8 = 0;
        var fa2: u8 = 0;
        if (prev.len == 0) {
            {
                const i_slice_curr: []u8 = curr;
                v_curr.ptr = i_slice_curr.ptr;
                v_curr.len = 3;
                const i_end0_curr: [*]const u8 = v_curr.ptr + (((i_slice_curr.len -% byteDistance(v_curr.ptr, i_slice_curr.ptr)) / 6) *% 6);
                while (@intFromPtr(v_curr.ptr) < @intFromPtr(i_end0_curr)) {
                    fa0 = @as(u8, @bitCast(@as(i8, @truncate(@as(i32, @as(u8, @truncate(@as(u32, fa0) / 2))) + @as(i32, v_curr.ptr[0])))));
                    v_curr.ptr[0] = fa0;
                    fa1 = @as(u8, @bitCast(@as(i8, @truncate(@as(i32, @as(u8, @truncate(@as(u32, fa1) / 2))) + @as(i32, v_curr.ptr[1])))));
                    v_curr.ptr[1] = fa1;
                    fa2 = @as(u8, @bitCast(@as(i8, @truncate(@as(i32, @as(u8, @truncate(@as(u32, fa2) / 2))) + @as(i32, v_curr.ptr[2])))));
                    v_curr.ptr[2] = fa2;
                    v_curr.ptr += 3;
                    fa0 = @as(u8, @bitCast(@as(i8, @truncate(@as(i32, @as(u8, @truncate(@as(u32, fa0) / 2))) + @as(i32, v_curr.ptr[0])))));
                    v_curr.ptr[0] = fa0;
                    fa1 = @as(u8, @bitCast(@as(i8, @truncate(@as(i32, @as(u8, @truncate(@as(u32, fa1) / 2))) + @as(i32, v_curr.ptr[1])))));
                    v_curr.ptr[1] = fa1;
                    fa2 = @as(u8, @bitCast(@as(i8, @truncate(@as(i32, @as(u8, @truncate(@as(u32, fa2) / 2))) + @as(i32, v_curr.ptr[2])))));
                    v_curr.ptr[2] = fa2;
                    v_curr.ptr += 3;
                }
                v_curr.len = 3;
                const i_end1_curr: [*]const u8 = v_curr.ptr + (((i_slice_curr.len -% byteDistance(v_curr.ptr, i_slice_curr.ptr)) / 3) *% 3);
                while (@intFromPtr(v_curr.ptr) < @intFromPtr(i_end1_curr)) {
                    fa0 = @as(u8, @bitCast(@as(i8, @truncate(@as(i32, @as(u8, @truncate(@as(u32, fa0) / 2))) + @as(i32, v_curr.ptr[0])))));
                    v_curr.ptr[0] = fa0;
                    fa1 = @as(u8, @bitCast(@as(i8, @truncate(@as(i32, @as(u8, @truncate(@as(u32, fa1) / 2))) + @as(i32, v_curr.ptr[1])))));
                    v_curr.ptr[1] = fa1;
                    fa2 = @as(u8, @bitCast(@as(i8, @truncate(@as(i32, @as(u8, @truncate(@as(u32, fa2) / 2))) + @as(i32, v_curr.ptr[2])))));
                    v_curr.ptr[2] = fa2;
                    v_curr.ptr += 3;
                }
                v_curr.len = 0;
            }
        } else {
            {
                var i_slice_curr_1: []u8 = curr;
                v_curr.ptr = i_slice_curr_1.ptr;
                const i_slice_prev: []const u8 = prev;
                v_prev.ptr = i_slice_prev.ptr;
                i_slice_curr_1.len = @min(i_slice_curr_1.len, i_slice_prev.len);
                v_curr.len = 3;
                v_prev.len = 3;
                const i_end0_curr_1: [*]const u8 = v_curr.ptr + (((i_slice_curr_1.len -% byteDistance(v_curr.ptr, i_slice_curr_1.ptr)) / 6) *% 6);
                while (@intFromPtr(v_curr.ptr) < @intFromPtr(i_end0_curr_1)) {
                    fa0 = @as(u8, @bitCast(@as(i8, @truncate(@as(i32, @as(u8, @truncate(((@as(u32, fa0)) +% (@as(u32, v_prev.ptr[0]))) / 2))) + @as(i32, v_curr.ptr[0])))));
                    v_curr.ptr[0] = fa0;
                    fa1 = @as(u8, @bitCast(@as(i8, @truncate(@as(i32, @as(u8, @truncate(((@as(u32, fa1)) +% (@as(u32, v_prev.ptr[1]))) / 2))) + @as(i32, v_curr.ptr[1])))));
                    v_curr.ptr[1] = fa1;
                    fa2 = @as(u8, @bitCast(@as(i8, @truncate(@as(i32, @as(u8, @truncate(((@as(u32, fa2)) +% (@as(u32, v_prev.ptr[2]))) / 2))) + @as(i32, v_curr.ptr[2])))));
                    v_curr.ptr[2] = fa2;
                    v_curr.ptr += 3;
                    v_prev.ptr += 3;
                    fa0 = @as(u8, @bitCast(@as(i8, @truncate(@as(i32, @as(u8, @truncate(((@as(u32, fa0)) +% (@as(u32, v_prev.ptr[0]))) / 2))) + @as(i32, v_curr.ptr[0])))));
                    v_curr.ptr[0] = fa0;
                    fa1 = @as(u8, @bitCast(@as(i8, @truncate(@as(i32, @as(u8, @truncate(((@as(u32, fa1)) +% (@as(u32, v_prev.ptr[1]))) / 2))) + @as(i32, v_curr.ptr[1])))));
                    v_curr.ptr[1] = fa1;
                    fa2 = @as(u8, @bitCast(@as(i8, @truncate(@as(i32, @as(u8, @truncate(((@as(u32, fa2)) +% (@as(u32, v_prev.ptr[2]))) / 2))) + @as(i32, v_curr.ptr[2])))));
                    v_curr.ptr[2] = fa2;
                    v_curr.ptr += 3;
                    v_prev.ptr += 3;
                }
                v_curr.len = 3;
                v_prev.len = 3;
                const i_end1_curr_1: [*]const u8 = v_curr.ptr + (((i_slice_curr_1.len -% byteDistance(v_curr.ptr, i_slice_curr_1.ptr)) / 3) *% 3);
                while (@intFromPtr(v_curr.ptr) < @intFromPtr(i_end1_curr_1)) {
                    fa0 = @as(u8, @bitCast(@as(i8, @truncate(@as(i32, @as(u8, @truncate(((@as(u32, fa0)) +% (@as(u32, v_prev.ptr[0]))) / 2))) + @as(i32, v_curr.ptr[0])))));
                    v_curr.ptr[0] = fa0;
                    fa1 = @as(u8, @bitCast(@as(i8, @truncate(@as(i32, @as(u8, @truncate(((@as(u32, fa1)) +% (@as(u32, v_prev.ptr[1]))) / 2))) + @as(i32, v_curr.ptr[1])))));
                    v_curr.ptr[1] = fa1;
                    fa2 = @as(u8, @bitCast(@as(i8, @truncate(@as(i32, @as(u8, @truncate(((@as(u32, fa2)) +% (@as(u32, v_prev.ptr[2]))) / 2))) + @as(i32, v_curr.ptr[2])))));
                    v_curr.ptr[2] = fa2;
                    v_curr.ptr += 3;
                    v_prev.ptr += 3;
                }
                v_curr.len = 0;
                v_prev.len = 0;
            }
        }
        return;
    }

    fn filter3Distance4Fallback(self: *Decoder, curr: []u8, prev: []const u8) void {
        _ = self;
        var v_curr: []u8 = &.{};
        var v_prev: []const u8 = &.{};
        var fa0: u8 = 0;
        var fa1: u8 = 0;
        var fa2: u8 = 0;
        var fa3: u8 = 0;
        if (prev.len == 0) {
            {
                const i_slice_curr: []u8 = curr;
                v_curr.ptr = i_slice_curr.ptr;
                v_curr.len = 4;
                const i_end0_curr: [*]const u8 = v_curr.ptr + (((i_slice_curr.len -% byteDistance(v_curr.ptr, i_slice_curr.ptr)) / 4) *% 4);
                while (@intFromPtr(v_curr.ptr) < @intFromPtr(i_end0_curr)) {
                    fa0 = @as(u8, @bitCast(@as(i8, @truncate(@as(i32, @as(u8, @truncate(@as(u32, fa0) / 2))) + @as(i32, v_curr.ptr[0])))));
                    v_curr.ptr[0] = fa0;
                    fa1 = @as(u8, @bitCast(@as(i8, @truncate(@as(i32, @as(u8, @truncate(@as(u32, fa1) / 2))) + @as(i32, v_curr.ptr[1])))));
                    v_curr.ptr[1] = fa1;
                    fa2 = @as(u8, @bitCast(@as(i8, @truncate(@as(i32, @as(u8, @truncate(@as(u32, fa2) / 2))) + @as(i32, v_curr.ptr[2])))));
                    v_curr.ptr[2] = fa2;
                    fa3 = @as(u8, @bitCast(@as(i8, @truncate(@as(i32, @as(u8, @truncate(@as(u32, fa3) / 2))) + @as(i32, v_curr.ptr[3])))));
                    v_curr.ptr[3] = fa3;
                    v_curr.ptr += 4;
                }
                v_curr.len = 0;
            }
        } else {
            {
                var i_slice_curr_1: []u8 = curr;
                v_curr.ptr = i_slice_curr_1.ptr;
                const i_slice_prev: []const u8 = prev;
                v_prev.ptr = i_slice_prev.ptr;
                i_slice_curr_1.len = @min(i_slice_curr_1.len, i_slice_prev.len);
                v_curr.len = 4;
                v_prev.len = 4;
                const i_end0_curr_1: [*]const u8 = v_curr.ptr + (((i_slice_curr_1.len -% byteDistance(v_curr.ptr, i_slice_curr_1.ptr)) / 4) *% 4);
                while (@intFromPtr(v_curr.ptr) < @intFromPtr(i_end0_curr_1)) {
                    fa0 = @as(u8, @bitCast(@as(i8, @truncate(@as(i32, @as(u8, @truncate(((@as(u32, fa0)) +% (@as(u32, v_prev.ptr[0]))) / 2))) + @as(i32, v_curr.ptr[0])))));
                    v_curr.ptr[0] = fa0;
                    fa1 = @as(u8, @bitCast(@as(i8, @truncate(@as(i32, @as(u8, @truncate(((@as(u32, fa1)) +% (@as(u32, v_prev.ptr[1]))) / 2))) + @as(i32, v_curr.ptr[1])))));
                    v_curr.ptr[1] = fa1;
                    fa2 = @as(u8, @bitCast(@as(i8, @truncate(@as(i32, @as(u8, @truncate(((@as(u32, fa2)) +% (@as(u32, v_prev.ptr[2]))) / 2))) + @as(i32, v_curr.ptr[2])))));
                    v_curr.ptr[2] = fa2;
                    fa3 = @as(u8, @bitCast(@as(i8, @truncate(@as(i32, @as(u8, @truncate(((@as(u32, fa3)) +% (@as(u32, v_prev.ptr[3]))) / 2))) + @as(i32, v_curr.ptr[3])))));
                    v_curr.ptr[3] = fa3;
                    v_curr.ptr += 4;
                    v_prev.ptr += 4;
                }
                v_curr.len = 0;
                v_prev.len = 0;
            }
        }
        return;
    }

    fn filter4(self: *Decoder, curr: []u8, prev: []const u8) void {
        self.state.call_filter_4(self, curr, prev);
        return;
    }

    fn filter4Default(self: *Decoder, curr: []u8, prev: []const u8) void {
        var filter_distance: u64 = 0;
        var v_n: u64 = 0;
        var i: u64 = 0;
        var fa: u32 = 0;
        var fb: u32 = 0;
        var fc: u32 = 0;
        var pp: u32 = 0;
        var pa: u32 = 0;
        var v_pb: u32 = 0;
        var pc: u32 = 0;
        filter_distance = @as(u64, self.state.filter_distance);
        v_n = @as(u64, @min(curr.len, prev.len));
        i = 0;
        while ((i < v_n) and (i < filter_distance)) {
            curr.ptr[@intCast(i)] = @as(u8, @bitCast(@as(i8, @truncate(@as(i32, curr.ptr[@intCast(i)]) + @as(i32, prev.ptr[@intCast(i)])))));
            i +%= 1;
        }
        i = filter_distance;
        while (i < v_n) {
            fa = @as(u32, curr.ptr[@as(usize, @intCast(i -% filter_distance))]);
            fb = @as(u32, prev.ptr[@intCast(i)]);
            fc = @as(u32, prev.ptr[@as(usize, @intCast(i -% filter_distance))]);
            pp = (fa +% fb) -% fc;
            pa = pp -% fa;
            if (pa >= 2147483648) {
                pa = 0 -% pa;
            }
            v_pb = pp -% fb;
            if (v_pb >= 2147483648) {
                v_pb = 0 -% v_pb;
            }
            pc = pp -% fc;
            if (pc >= 2147483648) {
                pc = 0 -% pc;
            }
            if ((pa <= v_pb) and (pa <= pc)) {} else if (v_pb <= pc) {
                fa = fb;
            } else {
                fa = fc;
            }
            curr.ptr[@intCast(i)] = @as(u8, @bitCast(@as(i8, @truncate(@as(i32, curr.ptr[@intCast(i)]) + @as(i32, @as(u8, @truncate(fa)))))));
            i +%= 1;
        }
        return;
    }

    fn filter4Distance3Fallback(self: *Decoder, curr: []u8, prev: []const u8) void {
        _ = self;
        var v_curr: []u8 = &.{};
        var v_prev: []const u8 = &.{};
        var fa0: u32 = 0;
        var fa1: u32 = 0;
        var fa2: u32 = 0;
        var fb0: u32 = 0;
        var fb1: u32 = 0;
        var fb2: u32 = 0;
        var fc0: u32 = 0;
        var fc1: u32 = 0;
        var fc2: u32 = 0;
        var pp0: u32 = 0;
        var pp1: u32 = 0;
        var pp2: u32 = 0;
        var pa0: u32 = 0;
        var pa1: u32 = 0;
        var pa2: u32 = 0;
        var pb0: u32 = 0;
        var pb1: u32 = 0;
        var pb2: u32 = 0;
        var pc0: u32 = 0;
        var pc1: u32 = 0;
        var pc2: u32 = 0;
        {
            var i_slice_curr: []u8 = curr;
            v_curr.ptr = i_slice_curr.ptr;
            const i_slice_prev: []const u8 = prev;
            v_prev.ptr = i_slice_prev.ptr;
            i_slice_curr.len = @min(i_slice_curr.len, i_slice_prev.len);
            v_curr.len = 3;
            v_prev.len = 3;
            const i_end0_curr: [*]const u8 = v_curr.ptr + (((i_slice_curr.len -% byteDistance(v_curr.ptr, i_slice_curr.ptr)) / 3) *% 3);
            while (@intFromPtr(v_curr.ptr) < @intFromPtr(i_end0_curr)) {
                fb0 = @as(u32, v_prev.ptr[0]);
                pp0 = (fa0 +% fb0) -% fc0;
                pa0 = pp0 -% fa0;
                if (pa0 >= 2147483648) {
                    pa0 = 0 -% pa0;
                }
                pb0 = pp0 -% fb0;
                if (pb0 >= 2147483648) {
                    pb0 = 0 -% pb0;
                }
                pc0 = pp0 -% fc0;
                if (pc0 >= 2147483648) {
                    pc0 = 0 -% pc0;
                }
                if ((pa0 <= pb0) and (pa0 <= pc0)) {} else if (pb0 <= pc0) {
                    fa0 = fb0;
                } else {
                    fa0 = fc0;
                }
                v_curr.ptr[0] = @as(u8, @bitCast(@as(i8, @truncate(@as(i32, v_curr.ptr[0]) + @as(i32, @as(u8, @truncate(fa0)))))));
                fa0 = @as(u32, v_curr.ptr[0]);
                fc0 = fb0;
                fb1 = @as(u32, v_prev.ptr[1]);
                pp1 = (fa1 +% fb1) -% fc1;
                pa1 = pp1 -% fa1;
                if (pa1 >= 2147483648) {
                    pa1 = 0 -% pa1;
                }
                pb1 = pp1 -% fb1;
                if (pb1 >= 2147483648) {
                    pb1 = 0 -% pb1;
                }
                pc1 = pp1 -% fc1;
                if (pc1 >= 2147483648) {
                    pc1 = 0 -% pc1;
                }
                if ((pa1 <= pb1) and (pa1 <= pc1)) {} else if (pb1 <= pc1) {
                    fa1 = fb1;
                } else {
                    fa1 = fc1;
                }
                v_curr.ptr[1] = @as(u8, @bitCast(@as(i8, @truncate(@as(i32, v_curr.ptr[1]) + @as(i32, @as(u8, @truncate(fa1)))))));
                fa1 = @as(u32, v_curr.ptr[1]);
                fc1 = fb1;
                fb2 = @as(u32, v_prev.ptr[2]);
                pp2 = (fa2 +% fb2) -% fc2;
                pa2 = pp2 -% fa2;
                if (pa2 >= 2147483648) {
                    pa2 = 0 -% pa2;
                }
                pb2 = pp2 -% fb2;
                if (pb2 >= 2147483648) {
                    pb2 = 0 -% pb2;
                }
                pc2 = pp2 -% fc2;
                if (pc2 >= 2147483648) {
                    pc2 = 0 -% pc2;
                }
                if ((pa2 <= pb2) and (pa2 <= pc2)) {} else if (pb2 <= pc2) {
                    fa2 = fb2;
                } else {
                    fa2 = fc2;
                }
                v_curr.ptr[2] = @as(u8, @bitCast(@as(i8, @truncate(@as(i32, v_curr.ptr[2]) + @as(i32, @as(u8, @truncate(fa2)))))));
                fa2 = @as(u32, v_curr.ptr[2]);
                fc2 = fb2;
                v_curr.ptr += 3;
                v_prev.ptr += 3;
            }
            v_curr.len = 0;
            v_prev.len = 0;
        }
        return;
    }

    fn filter4Distance4Fallback(self: *Decoder, curr: []u8, prev: []const u8) void {
        _ = self;
        var v_curr: []u8 = &.{};
        var v_prev: []const u8 = &.{};
        var fa0: u32 = 0;
        var fa1: u32 = 0;
        var fa2: u32 = 0;
        var fa3: u32 = 0;
        var fb0: u32 = 0;
        var fb1: u32 = 0;
        var fb2: u32 = 0;
        var fb3: u32 = 0;
        var fc0: u32 = 0;
        var fc1: u32 = 0;
        var fc2: u32 = 0;
        var fc3: u32 = 0;
        var pp0: u32 = 0;
        var pp1: u32 = 0;
        var pp2: u32 = 0;
        var pp3: u32 = 0;
        var pa0: u32 = 0;
        var pa1: u32 = 0;
        var pa2: u32 = 0;
        var pa3: u32 = 0;
        var pb0: u32 = 0;
        var pb1: u32 = 0;
        var pb2: u32 = 0;
        var pb3: u32 = 0;
        var pc0: u32 = 0;
        var pc1: u32 = 0;
        var pc2: u32 = 0;
        var pc3: u32 = 0;
        {
            var i_slice_curr: []u8 = curr;
            v_curr.ptr = i_slice_curr.ptr;
            const i_slice_prev: []const u8 = prev;
            v_prev.ptr = i_slice_prev.ptr;
            i_slice_curr.len = @min(i_slice_curr.len, i_slice_prev.len);
            v_curr.len = 4;
            v_prev.len = 4;
            const i_end0_curr: [*]const u8 = v_curr.ptr + (((i_slice_curr.len -% byteDistance(v_curr.ptr, i_slice_curr.ptr)) / 4) *% 4);
            while (@intFromPtr(v_curr.ptr) < @intFromPtr(i_end0_curr)) {
                fb0 = @as(u32, v_prev.ptr[0]);
                pp0 = (fa0 +% fb0) -% fc0;
                pa0 = pp0 -% fa0;
                if (pa0 >= 2147483648) {
                    pa0 = 0 -% pa0;
                }
                pb0 = pp0 -% fb0;
                if (pb0 >= 2147483648) {
                    pb0 = 0 -% pb0;
                }
                pc0 = pp0 -% fc0;
                if (pc0 >= 2147483648) {
                    pc0 = 0 -% pc0;
                }
                if ((pa0 <= pb0) and (pa0 <= pc0)) {} else if (pb0 <= pc0) {
                    fa0 = fb0;
                } else {
                    fa0 = fc0;
                }
                v_curr.ptr[0] = @as(u8, @bitCast(@as(i8, @truncate(@as(i32, v_curr.ptr[0]) + @as(i32, @as(u8, @truncate(fa0)))))));
                fa0 = @as(u32, v_curr.ptr[0]);
                fc0 = fb0;
                fb1 = @as(u32, v_prev.ptr[1]);
                pp1 = (fa1 +% fb1) -% fc1;
                pa1 = pp1 -% fa1;
                if (pa1 >= 2147483648) {
                    pa1 = 0 -% pa1;
                }
                pb1 = pp1 -% fb1;
                if (pb1 >= 2147483648) {
                    pb1 = 0 -% pb1;
                }
                pc1 = pp1 -% fc1;
                if (pc1 >= 2147483648) {
                    pc1 = 0 -% pc1;
                }
                if ((pa1 <= pb1) and (pa1 <= pc1)) {} else if (pb1 <= pc1) {
                    fa1 = fb1;
                } else {
                    fa1 = fc1;
                }
                v_curr.ptr[1] = @as(u8, @bitCast(@as(i8, @truncate(@as(i32, v_curr.ptr[1]) + @as(i32, @as(u8, @truncate(fa1)))))));
                fa1 = @as(u32, v_curr.ptr[1]);
                fc1 = fb1;
                fb2 = @as(u32, v_prev.ptr[2]);
                pp2 = (fa2 +% fb2) -% fc2;
                pa2 = pp2 -% fa2;
                if (pa2 >= 2147483648) {
                    pa2 = 0 -% pa2;
                }
                pb2 = pp2 -% fb2;
                if (pb2 >= 2147483648) {
                    pb2 = 0 -% pb2;
                }
                pc2 = pp2 -% fc2;
                if (pc2 >= 2147483648) {
                    pc2 = 0 -% pc2;
                }
                if ((pa2 <= pb2) and (pa2 <= pc2)) {} else if (pb2 <= pc2) {
                    fa2 = fb2;
                } else {
                    fa2 = fc2;
                }
                v_curr.ptr[2] = @as(u8, @bitCast(@as(i8, @truncate(@as(i32, v_curr.ptr[2]) + @as(i32, @as(u8, @truncate(fa2)))))));
                fa2 = @as(u32, v_curr.ptr[2]);
                fc2 = fb2;
                fb3 = @as(u32, v_prev.ptr[3]);
                pp3 = (fa3 +% fb3) -% fc3;
                pa3 = pp3 -% fa3;
                if (pa3 >= 2147483648) {
                    pa3 = 0 -% pa3;
                }
                pb3 = pp3 -% fb3;
                if (pb3 >= 2147483648) {
                    pb3 = 0 -% pb3;
                }
                pc3 = pp3 -% fc3;
                if (pc3 >= 2147483648) {
                    pc3 = 0 -% pc3;
                }
                if ((pa3 <= pb3) and (pa3 <= pc3)) {} else if (pb3 <= pc3) {
                    fa3 = fb3;
                } else {
                    fa3 = fc3;
                }
                v_curr.ptr[3] = @as(u8, @bitCast(@as(i8, @truncate(@as(i32, v_curr.ptr[3]) + @as(i32, @as(u8, @truncate(fa3)))))));
                fa3 = @as(u32, v_curr.ptr[3]);
                fc3 = fb3;
                v_curr.ptr += 4;
                v_prev.ptr += 4;
            }
            v_curr.len = 0;
            v_prev.len = 0;
        }
        return;
    }

    pub fn setReportMetadata(self: *Decoder, fourcc: u32, report: bool) void {
        if (self.state.magic != MAGIC_OK) {
            return;
        }
        if (fourcc == 1128813133) {
            self.state.report_metadata_chrm = report;
        } else if (fourcc == 1128874832) {
            self.state.report_metadata_cicp = report;
        } else if (fourcc == 1163413830) {
            self.state.report_metadata_exif = report;
        } else if (fourcc == 1195461953) {
            self.state.report_metadata_gama = report;
        } else if (fourcc == 1229144912) {
            self.state.report_metadata_iccp = report;
        } else if (fourcc == 1263947808) {
            self.state.report_metadata_kvp = report;
        } else if (fourcc == 1397901122) {
            self.state.report_metadata_srgb = report;
        }
        return;
    }

    pub fn tellMeMore(self: *Decoder, dst: ?*IoBuffer, minfo: ?*MoreInformation, src: ?*IoBuffer) Status {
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
        var resume_point: u32 = self.state.p_tell_me_more;
        sw: switch (resume_point) {
            0, 1 => continue :sw 1002,
            1002 => {
                {
                    t_0 = self.doTellMeMore(dst, minfo, src);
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
                self.state.p_tell_me_more = if (status.isSuspension()) resume_point else 0;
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
                self.state.p_tell_me_more = 0;
                continue :sw 1003;
            },
            else => unreachable,
        }
    }

    fn doTellMeMore(self: *Decoder, dst: ?*IoBuffer, minfo: ?*MoreInformation, src: ?*IoBuffer) Status {
        var o_0_closed_a_src: bool = false;
        var o_0_io2_a_src: [*]const u8 = emptyConstPtr(u8);
        var t_0: Status = .{};
        var o_1_closed_a_src: bool = false;
        var o_1_io2_a_src: [*]const u8 = emptyConstPtr(u8);
        var t_1: Status = .{};
        var t_3: u8 = 0;
        var t_4: u8 = 0;
        var t_5: u8 = 0;
        var t_6: u8 = 0;
        var status: Status = Status.ok;
        var c8: u8 = 0;
        var c16: u16 = 0;
        var u_w: IoBuffer = IoBuffer{};
        var v_w: *IoBuffer = &u_w;
        var w_ptr: [*]u8 = emptyMutPtr(u8);
        var w_base: [*]u8 = emptyMutPtr(u8);
        var w_start: [*]u8 = emptyMutPtr(u8);
        var w_end: [*]u8 = emptyMutPtr(u8);
        var num_written: u64 = 0;
        var w_mark: u64 = 0;
        var r_mark: u64 = 0;
        var zlib_status: Status = Status.ok;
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
        var resume_point: u32 = self.state.p_do_tell_me_more;
        if (resume_point != 0) {
            zlib_status = self.buffers.s_do_tell_me_more.zlib_status;
        }
        sw: switch (resume_point) {
            0 => {
                if (@as(u32, @as(u8, @truncate(@as(u32, self.state.call_sequence) & 16))) == 0) {
                    status = Status.error_bad_call_sequence;
                    continue :sw 1001;
                }
                if (self.state.metadata_fourcc == 0) {
                    status = Status.error_no_more_information;
                    continue :sw 1001;
                }
                continue :sw 1002;
            },
            1 => continue :sw 1008,
            2, 3 => continue :sw 1014,
            4, 5 => continue :sw 1014,
            6, 7 => continue :sw 1014,
            8, 9 => continue :sw 1014,
            10, 11 => continue :sw 1014,
            12 => {
                if (src_ptr == src_end) {
                    status = Status.suspension_short_read;
                    continue :sw 1011;
                }
                t_3 = src_ptr[0];
                src_ptr += 1;
                c8 = t_3;
                if (@as(u32, c8) == 0) {
                    self.state.metadata_is_zlib_compressed = false;
                } else if (@as(u32, c8) == 1) {
                    self.state.metadata_is_zlib_compressed = true;
                } else {
                    status = error_bad_chunk;
                    continue :sw 1001;
                }
                resume_point = 13;
                continue :sw 13;
            },
            13 => {
                if (src_ptr == src_end) {
                    status = Status.suspension_short_read;
                    continue :sw 1011;
                }
                t_4 = src_ptr[0];
                src_ptr += 1;
                c8 = t_4;
                if ((@as(u32, c8) != 0) and self.state.metadata_is_zlib_compressed) {
                    status = error_unsupported_png_compression_method;
                    continue :sw 1001;
                }
                self.state.metadata_fourcc -%= 2;
                continue :sw 1085;
            },
            14 => {
                if (src_ptr == src_end) {
                    status = Status.suspension_short_read;
                    continue :sw 1011;
                }
                t_5 = src_ptr[0];
                src_ptr += 1;
                c8 = t_5;
                if (@as(u32, c8) == 0) {
                    continue :sw 1085;
                }
                continue :sw 1088;
            },
            15 => {
                if (src_ptr == src_end) {
                    status = Status.suspension_short_read;
                    continue :sw 1011;
                }
                t_6 = src_ptr[0];
                src_ptr += 1;
                c8 = t_6;
                if (@as(u32, c8) != 0) {
                    status = error_unsupported_png_compression_method;
                    continue :sw 1001;
                }
                self.state.metadata_is_zlib_compressed = true;
                continue :sw 1082;
            },
            16 => {
                if (self.buffers.s_do_tell_me_more.scratch > (byteDistance(src_end, src_ptr))) {
                    self.buffers.s_do_tell_me_more.scratch -%= byteDistance(src_end, src_ptr);
                    src_ptr = src_end;
                    status = Status.suspension_short_read;
                    continue :sw 1011;
                }
                src_ptr += @as(usize, @intCast(self.buffers.s_do_tell_me_more.scratch));
                self.state.metadata_flavor = 0;
                self.state.metadata_fourcc = 0;
                self.state.metadata_x = 0;
                self.state.metadata_y = 0;
                self.state.metadata_z = 0;
                self.state.call_sequence &= 239;
                status = Status.ok;
                continue :sw 1010;
            },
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
                if (self.state.metadata_flavor == 3) continue :sw 1008 else continue :sw 1006;
            },
            1003 => continue :sw 1009,
            1006 => {
                if (self.state.metadata_is_zlib_compressed) {
                    if (self.state.zlib_is_dirty) {
                        _ = self.buffers.zlib.initialize(2);
                        if (self.state.ignore_checksum) {
                            _ = self.buffers.zlib.setQuirkU64(2, 1);
                        }
                    }
                    self.state.zlib_is_dirty = true;
                    self.state.ztxt_hist_pos = 0;
                }
                continue :sw 1014;
            },
            1008 => {
                if (((if (src != null) src.?.meta.pos else 0) +| (byteDistance(src_ptr, src_base))) != self.state.metadata_y) {
                    status = Status.error_bad_i_o_position;
                    continue :sw 1001;
                } else if (minfo != null) {
                    minfo.?.set(self.state.metadata_flavor, self.state.metadata_fourcc, self.state.metadata_x, self.state.metadata_y, self.state.metadata_z);
                }
                if (self.state.metadata_y >= self.state.metadata_z) {
                    continue :sw 1009;
                }
                self.state.metadata_y = self.state.metadata_z;
                status = Status.suspension_even_more_information;
                resume_point = 1;
                continue :sw 1011;
            },
            1009 => {
                if (self.state.chunk_length != 0) {
                    status = error_bad_chunk;
                    continue :sw 1001;
                }
                self.buffers.s_do_tell_me_more.scratch = 4;
                resume_point = 16;
                continue :sw 16;
            },
            1010 => {
                self.state.p_do_tell_me_more = 0;
                continue :sw 1001;
            },
            1011 => {
                self.state.p_do_tell_me_more = if (status.isSuspension()) resume_point else 0;
                self.buffers.s_do_tell_me_more.zlib_status = zlib_status;
                continue :sw 1001;
            },
            1014 => {
                if (minfo != null) {
                    minfo.?.set(self.state.metadata_flavor, self.state.metadata_fourcc, self.state.metadata_x, self.state.metadata_y, self.state.metadata_z);
                }
                if (self.state.metadata_flavor != 4) {
                    continue :sw 1056;
                }
                if (self.state.metadata_is_zlib_compressed) continue :sw 1015 else continue :sw 1017;
            },
            1015 => {
                if (self.state.chunk_type == 1346585449) continue :sw 1018 else continue :sw 1020;
            },
            1017 => {
                if ((self.state.chunk_type == 1951945833) and (self.state.metadata_fourcc == 1263947862)) continue :sw 1052 else continue :sw 1063;
            },
            1018 => {
                {
                    o_0_closed_a_src = src.?.meta.closed;
                    o_0_io2_a_src = src_end;
                    privIoReaderLimit(&src_end, src_ptr, @as(u64, self.state.chunk_length));
                    if (src != null) {
                        const n: usize = byteDistance(src_end, src.?.data.ptr);
                        src.?.meta.closed = src.?.meta.closed and (src.?.meta.wi <= n);
                        src.?.meta.wi = n;
                    }
                    r_mark = byteDistance(src_ptr, src_base);
                    {
                        if (dst != null) {
                            dst.?.meta.wi = byteDistance(dst_ptr, dst.?.data.ptr);
                        }
                        if (src != null) {
                            src.?.meta.ri = byteDistance(src_ptr, src.?.data.ptr);
                        }
                        t_0 = self.buffers.zlib.transformIo(dst, src, &.{});
                        zlib_status = t_0;
                        if (dst != null) {
                            dst_ptr = dst.?.data.ptr + dst.?.meta.wi;
                        }
                        if (src != null) {
                            src_ptr = src.?.data.ptr + src.?.meta.ri;
                        }
                    }
                    self.state.chunk_length -|= @as(u32, @truncate(privIoCountSince(r_mark, byteDistance(src_ptr, src_base))));
                    src_end = o_0_io2_a_src;
                    if (src != null) {
                        src.?.meta.closed = o_0_closed_a_src;
                        src.?.meta.wi = byteDistance(src_end, src.?.data.ptr);
                    }
                }
                if (zlib_status.isOk()) {
                    self.state.metadata_is_zlib_compressed = false;
                    continue :sw 1056;
                } else if (!zlib_status.isSuspension()) {
                    status = zlib_status;
                    if (status.isError()) {
                        continue :sw 1001;
                    } else if (status.isSuspension()) {
                        status = Status.error_cannot_return_a_suspension;
                        continue :sw 1001;
                    }
                    continue :sw 1010;
                }
                status = zlib_status;
                if (status.isOk()) {
                    continue :sw 1010;
                } else if (!status.isSuspension()) {
                    continue :sw 1001;
                }
                resume_point = 2;
                continue :sw 1011;
            },
            1020 => {
                if (self.state.chunk_type == 1951945833) continue :sw 1021 else continue :sw 1023;
            },
            1021 => {
                {
                    o_1_closed_a_src = src.?.meta.closed;
                    o_1_io2_a_src = src_end;
                    privIoReaderLimit(&src_end, src_ptr, @as(u64, self.state.chunk_length));
                    if (src != null) {
                        const n_1: usize = byteDistance(src_end, src.?.data.ptr);
                        src.?.meta.closed = src.?.meta.closed and (src.?.meta.wi <= n_1);
                        src.?.meta.wi = n_1;
                    }
                    r_mark = byteDistance(src_ptr, src_base);
                    {
                        if (dst != null) {
                            dst.?.meta.wi = byteDistance(dst_ptr, dst.?.data.ptr);
                        }
                        if (src != null) {
                            src.?.meta.ri = byteDistance(src_ptr, src.?.data.ptr);
                        }
                        t_1 = self.buffers.zlib.transformIo(dst, src, &.{});
                        zlib_status = t_1;
                        if (dst != null) {
                            dst_ptr = dst.?.data.ptr + dst.?.meta.wi;
                        }
                        if (src != null) {
                            src_ptr = src.?.data.ptr + src.?.meta.ri;
                        }
                    }
                    self.state.chunk_length -|= @as(u32, @truncate(privIoCountSince(r_mark, byteDistance(src_ptr, src_base))));
                    src_end = o_1_io2_a_src;
                    if (src != null) {
                        src.?.meta.closed = o_1_closed_a_src;
                        src.?.meta.wi = byteDistance(src_end, src.?.data.ptr);
                    }
                }
                if (zlib_status.isOk()) {
                    self.state.metadata_is_zlib_compressed = false;
                    continue :sw 1056;
                } else if (!zlib_status.isSuspension()) {
                    status = zlib_status;
                    if (status.isError()) {
                        continue :sw 1001;
                    } else if (status.isSuspension()) {
                        status = Status.error_cannot_return_a_suspension;
                        continue :sw 1001;
                    }
                    continue :sw 1010;
                }
                status = zlib_status;
                if (status.isOk()) {
                    continue :sw 1010;
                } else if (!status.isSuspension()) {
                    continue :sw 1001;
                }
                resume_point = 3;
                continue :sw 1011;
            },
            1023 => {
                if (self.state.chunk_type == 1951945850) continue :sw 1024 else continue :sw 1026;
            },
            1024 => {
                if (self.state.ztxt_ri == self.state.ztxt_wi) {
                    {
                        const o_2_v_w: *IoBuffer = v_w;
                        const o_2_iop_v_w: [*]u8 = w_ptr;
                        const o_2_io0_v_w: [*]u8 = w_base;
                        const o_2_io1_v_w: [*]u8 = w_start;
                        const o_2_io2_v_w: [*]u8 = w_end;
                        v_w = privIoWriterSet(&u_w, &w_ptr, &w_base, &w_start, &w_end, self.buffers.dst_palette[0..1024], self.state.ztxt_hist_pos);
                        {
                            const o_3_closed_a_src: bool = src.?.meta.closed;
                            const o_3_io2_a_src: [*]const u8 = src_end;
                            privIoReaderLimit(&src_end, src_ptr, @as(u64, self.state.chunk_length));
                            if (src != null) {
                                const n_2: usize = byteDistance(src_end, src.?.data.ptr);
                                src.?.meta.closed = src.?.meta.closed and (src.?.meta.wi <= n_2);
                                src.?.meta.wi = n_2;
                            }
                            w_mark = byteDistance(w_ptr, w_base);
                            r_mark = byteDistance(src_ptr, src_base);
                            {
                                u_w.meta.wi = byteDistance(w_ptr, u_w.data.ptr);
                                if (src != null) {
                                    src.?.meta.ri = byteDistance(src_ptr, src.?.data.ptr);
                                }
                                const t_2: Status = self.buffers.zlib.transformIo(v_w, src, &.{});
                                zlib_status = t_2;
                                w_ptr = u_w.data.ptr + u_w.meta.wi;
                                if (src != null) {
                                    src_ptr = src.?.data.ptr + src.?.meta.ri;
                                }
                            }
                            self.state.chunk_length -|= @as(u32, @truncate(privIoCountSince(r_mark, byteDistance(src_ptr, src_base))));
                            num_written = privIoCountSince(w_mark, byteDistance(w_ptr, w_base));
                            src_end = o_3_io2_a_src;
                            if (src != null) {
                                src.?.meta.closed = o_3_closed_a_src;
                                src.?.meta.wi = byteDistance(src_end, src.?.data.ptr);
                            }
                        }
                        v_w = o_2_v_w;
                        w_ptr = o_2_iop_v_w;
                        w_base = o_2_io0_v_w;
                        w_start = o_2_io1_v_w;
                        w_end = o_2_io2_v_w;
                    }
                    if (num_written > 1024) {
                        status = error_internal_error_inconsistent_i_o;
                        continue :sw 1001;
                    }
                    self.state.ztxt_ri = 0;
                    self.state.ztxt_wi = @as(u32, @truncate(num_written));
                    self.state.ztxt_hist_pos +|= num_written;
                }
                continue :sw 1028;
            },
            1026 => {
                {
                    status = error_internal_error_inconsistent_chunk_type;
                    continue :sw 1001;
                }
                continue :sw 1014;
            },
            1027 => {
                if (zlib_status.isOk()) continue :sw 1040 else continue :sw 1042;
            },
            1028 => {
                if (self.state.ztxt_ri < self.state.ztxt_wi) continue :sw 1029 else continue :sw 1027;
            },
            1029 => {
                c16 = LATIN_1[@as(usize, @intCast(self.buffers.dst_palette[@intCast(self.state.ztxt_ri)]))];
                if (@as(u32, c16) == 0) continue :sw 1030 else continue :sw 1032;
            },
            1030 => {
                {
                    status = error_bad_text_chunk_not_latin_1;
                    continue :sw 1001;
                }
                continue :sw 1028;
            },
            1032 => {
                if (@as(u32, c16) <= 127) continue :sw 1033 else continue :sw 1035;
            },
            1033 => {
                if (dst_end == dst_ptr) continue :sw 1036 else continue :sw 1037;
            },
            1035 => {
                if ((byteDistance(dst_end, dst_ptr)) <= 1) continue :sw 1038 else continue :sw 1039;
            },
            1036 => {
                status = Status.suspension_short_write;
                resume_point = 4;
                continue :sw 1011;
            },
            1037 => {
                self.state.ztxt_ri +%= 1;
                pokeU8(dst_ptr, @as(u8, @truncate(c16)));
                dst_ptr += 1;
                continue :sw 1028;
            },
            1038 => {
                status = Status.suspension_short_write;
                resume_point = 5;
                continue :sw 1011;
            },
            1039 => {
                self.state.ztxt_ri +%= 1;
                pokeU16LE(dst_ptr, c16);
                dst_ptr += 2;
                continue :sw 1028;
            },
            1040 => {
                {
                    self.state.metadata_is_zlib_compressed = false;
                    continue :sw 1056;
                }
                continue :sw 1014;
            },
            1042 => {
                if (!zlib_status.isSuspension()) continue :sw 1043 else continue :sw 1045;
            },
            1043 => {
                {
                    status = zlib_status;
                    if (status.isError()) {
                        continue :sw 1001;
                    } else if (status.isSuspension()) {
                        status = Status.error_cannot_return_a_suspension;
                        continue :sw 1001;
                    }
                    continue :sw 1010;
                }
                continue :sw 1014;
            },
            1045 => {
                if (!statusReprEql(zlib_status.repr, Status.suspension_short_write.repr)) continue :sw 1046 else continue :sw 1014;
            },
            1046 => {
                status = zlib_status;
                if (status.isOk()) {
                    continue :sw 1010;
                } else if (!status.isSuspension()) {
                    continue :sw 1001;
                }
                resume_point = 6;
                continue :sw 1011;
            },
            1052 => {
                if (self.state.chunk_length <= 0) continue :sw 1053 else continue :sw 1055;
            },
            1053 => {
                {
                    continue :sw 1056;
                }
                continue :sw 1054;
            },
            1054 => {
                self.state.chunk_length -%= 1;
                c8 = peekU8(src_ptr);
                src_ptr += 1;
                pokeU8(dst_ptr, c8);
                dst_ptr += 1;
                continue :sw 1052;
            },
            1055 => {
                if (src_end == src_ptr) continue :sw 1057 else continue :sw 1059;
            },
            1056 => {
                if (self.state.metadata_fourcc == 1263947851) continue :sw 1079 else continue :sw 1003;
            },
            1057 => {
                status = Status.suspension_short_read;
                resume_point = 7;
                continue :sw 1011;
            },
            1059 => {
                if (dst_end == dst_ptr) continue :sw 1060 else continue :sw 1054;
            },
            1060 => {
                status = Status.suspension_short_write;
                resume_point = 8;
                continue :sw 1011;
            },
            1063 => {
                if (self.state.chunk_length <= 0) continue :sw 1064 else continue :sw 1066;
            },
            1064 => {
                {
                    if (self.state.metadata_fourcc == 1263947851) {
                        status = error_bad_chunk;
                        continue :sw 1001;
                    }
                    continue :sw 1056;
                }
                continue :sw 1065;
            },
            1065 => {
                c8 = peekU8(src_ptr);
                if (@as(u32, c8) == 0) {
                    self.state.chunk_length -%= 1;
                    src_ptr += 1;
                    continue :sw 1056;
                }
                c16 = LATIN_1[@intCast(c8)];
                if ((@as(u32, c16) == 0) or ((@as(u32, c8) == 10) and (self.state.metadata_fourcc == 1263947851))) continue :sw 1069 else continue :sw 1071;
            },
            1066 => {
                if (src_end == src_ptr) continue :sw 1067 else continue :sw 1065;
            },
            1067 => {
                status = Status.suspension_short_read;
                resume_point = 9;
                continue :sw 1011;
            },
            1069 => {
                {
                    status = error_bad_text_chunk_not_latin_1;
                    continue :sw 1001;
                }
                continue :sw 1063;
            },
            1071 => {
                if (@as(u32, c16) <= 127) continue :sw 1072 else continue :sw 1074;
            },
            1072 => {
                if (dst_end == dst_ptr) continue :sw 1075 else continue :sw 1076;
            },
            1074 => {
                if ((byteDistance(dst_end, dst_ptr)) <= 1) continue :sw 1077 else continue :sw 1078;
            },
            1075 => {
                status = Status.suspension_short_write;
                resume_point = 10;
                continue :sw 1011;
            },
            1076 => {
                self.state.chunk_length -%= 1;
                src_ptr += 1;
                pokeU8(dst_ptr, @as(u8, @truncate(c16)));
                dst_ptr += 1;
                continue :sw 1063;
            },
            1077 => {
                status = Status.suspension_short_write;
                resume_point = 11;
                continue :sw 1011;
            },
            1078 => {
                self.state.chunk_length -%= 1;
                src_ptr += 1;
                pokeU16LE(dst_ptr, c16);
                dst_ptr += 2;
                continue :sw 1063;
            },
            1079 => {
                self.state.metadata_fourcc = 1263947862;
                if (self.state.chunk_type == 1951945833) continue :sw 1081 else continue :sw 1083;
            },
            1081 => {
                if (self.state.chunk_length <= 1) {
                    status = error_bad_chunk;
                    continue :sw 1001;
                }
                self.state.chunk_length -%= 2;
                resume_point = 12;
                continue :sw 12;
            },
            1082 => {
                self.state.call_sequence &= 239;
                status = Status.ok;
                continue :sw 1010;
            },
            1083 => {
                if (self.state.chunk_type == 1951945850) continue :sw 1089 else continue :sw 1082;
            },
            1085 => {
                if (self.state.metadata_fourcc != 1263947862) continue :sw 1086 else continue :sw 1082;
            },
            1086 => {
                self.state.metadata_fourcc +%= 1;
                continue :sw 1088;
            },
            1088 => {
                if (self.state.chunk_length <= 0) {
                    status = error_bad_chunk;
                    continue :sw 1001;
                }
                self.state.chunk_length -%= 1;
                resume_point = 14;
                continue :sw 14;
            },
            1089 => {
                if (self.state.chunk_length <= 0) {
                    status = error_bad_chunk;
                    continue :sw 1001;
                }
                self.state.chunk_length -%= 1;
                resume_point = 15;
                continue :sw 15;
            },
            else => unreachable,
        }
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
        if (key == 1) {
            if (self.state.ignore_animation) {
                return 1;
            }
        } else if (key == 2) {
            if (self.state.ignore_checksum) {
                return 1;
            }
        }
        return 0;
    }

    pub fn setQuirkU64(self: *Decoder, key: u32, value: u64) Status {
        if (self.state.magic != MAGIC_OK) {
            return if (self.state.magic == MAGIC_DISABLED) Status.error_disabled_by_previous_error else Status.error_initialize_not_called;
        }
        if (key == 1) {
            self.state.ignore_animation = value > 0;
            return Status.ok;
        } else if (key == 2) {
            self.state.ignore_checksum = value > 0;
            _ = self.buffers.zlib.setQuirkU64(key, value);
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
        if ((self.state.active_coroutine != 0) and (self.state.active_coroutine != 2)) {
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
                self.state.p_decode_image_config = 0;
                continue :sw 1003;
            },
            else => unreachable,
        }
    }

    fn doDecodeImageConfig(self: *Decoder, dst: ?*ImageConfig, src: *IoBuffer) Status {
        var t_0: u64 = 0;
        var t_1: u64 = 0;
        var t_2: Status = .{};
        var t_3: u32 = 0;
        var t_4: Status = .{};
        var t_5: u32 = 0;
        var status: Status = Status.ok;
        var v_magic: u64 = 0;
        var mark: u64 = 0;
        var checksum_have: u32 = 0;
        var checksum_want: u32 = 0;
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
        if (resume_point != 0) {
            checksum_have = self.buffers.s_do_decode_image_config.checksum_have;
        }
        sw: switch (resume_point) {
            0 => {
                if (@as(u32, self.state.call_sequence) != 0) continue :sw 1001 else continue :sw 1003;
            },
            1 => {
                if (ptrDiffU8(src_end, src_ptr) >= 8) continue :sw 1008 else continue :sw 1010;
            },
            2 => {
                while (true) {
                    if (src_ptr == src_end) {
                        status = Status.suspension_short_read;
                        continue :sw 1011;
                    }
                    const scratch: *u64 = &self.buffers.s_do_decode_image_config.scratch;
                    var num_bits_0: u32 = @as(u32, @truncate(scratch.* >> 56));
                    scratch.* <<= 8;
                    scratch.* >>= 8;
                    scratch.* |= (@as(u64, src_ptr[0])) << @intCast(num_bits_0);
                    src_ptr += 1;
                    if (num_bits_0 == 56) {
                        t_0 = scratch.*;
                        break;
                    }
                    num_bits_0 +%= 8;
                    scratch.* |= (@as(u64, num_bits_0)) << 56;
                }
                continue :sw 1009;
            },
            3 => {
                if (ptrDiffU8(src_end, src_ptr) >= 8) continue :sw 1012 else continue :sw 1014;
            },
            4 => {
                while (true) {
                    if (src_ptr == src_end) {
                        status = Status.suspension_short_read;
                        continue :sw 1011;
                    }
                    const scratch_1: *u64 = &self.buffers.s_do_decode_image_config.scratch;
                    var num_bits_1: u32 = @as(u32, @truncate(scratch_1.* >> 56));
                    scratch_1.* <<= 8;
                    scratch_1.* >>= 8;
                    scratch_1.* |= (@as(u64, src_ptr[0])) << @intCast(num_bits_1);
                    src_ptr += 1;
                    if (num_bits_1 == 56) {
                        t_1 = scratch_1.*;
                        break;
                    }
                    num_bits_1 +%= 8;
                    scratch_1.* |= (@as(u64, num_bits_1)) << 56;
                }
                continue :sw 1013;
            },
            5 => continue :sw 1016,
            6 => {
                if (ptrDiffU8(src_end, src_ptr) >= 4) continue :sw 1018 else continue :sw 1020;
            },
            7 => {
                while (true) {
                    if (src_ptr == src_end) {
                        status = Status.suspension_short_read;
                        continue :sw 1011;
                    }
                    const scratch_2: *u64 = &self.buffers.s_do_decode_image_config.scratch;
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
                continue :sw 1019;
            },
            8 => continue :sw 1022,
            9 => continue :sw 1026,
            10 => {
                if (ptrDiffU8(src_end, src_ptr) >= 4) continue :sw 1027 else continue :sw 1029;
            },
            11 => {
                while (true) {
                    if (src_ptr == src_end) {
                        status = Status.suspension_short_read;
                        continue :sw 1011;
                    }
                    const scratch_3: *u64 = &self.buffers.s_do_decode_image_config.scratch;
                    var num_bits_5: u32 = @as(u32, @truncate(scratch_3.* & 255));
                    scratch_3.* >>= 8;
                    scratch_3.* <<= 8;
                    scratch_3.* |= (@as(u64, src_ptr[0])) << @intCast(56 -% num_bits_5);
                    src_ptr += 1;
                    if (num_bits_5 == 24) {
                        t_5 = @as(u32, @truncate(scratch_3.* >> 32));
                        break;
                    }
                    num_bits_5 +%= 8;
                    scratch_3.* |= @as(u64, num_bits_5);
                }
                continue :sw 1028;
            },
            1001 => {
                {
                    status = Status.error_bad_call_sequence;
                    continue :sw 1004;
                }
                continue :sw 1022;
            },
            1003 => {
                if (!self.state.seen_ihdr) continue :sw 1005 else continue :sw 1007;
            },
            1004 => {
                src.meta.ri = byteDistance(src_ptr, src.data.ptr);
                return status;
            },
            1005 => {
                resume_point = 1;
                continue :sw 1;
            },
            1007 => {
                if (self.state.metadata_fourcc != 0) {
                    self.state.call_sequence = 16;
                    status = Status.note_metadata_reported;
                    continue :sw 1017;
                }
                continue :sw 1022;
            },
            1008 => {
                {
                    t_0 = peekU64LE(src_ptr);
                    src_ptr += 8;
                }
                continue :sw 1009;
            },
            1009 => {
                v_magic = t_0;
                if (v_magic != 727905341920923785) {
                    status = error_bad_header;
                    continue :sw 1004;
                }
                resume_point = 3;
                continue :sw 3;
            },
            1010 => {
                self.buffers.s_do_decode_image_config.scratch = 0;
                resume_point = 2;
                continue :sw 2;
            },
            1011 => {
                self.state.p_do_decode_image_config = if (status.isSuspension()) resume_point else 0;
                self.buffers.s_do_decode_image_config.checksum_have = checksum_have;
                continue :sw 1004;
            },
            1012 => {
                {
                    t_1 = peekU64LE(src_ptr);
                    src_ptr += 8;
                }
                continue :sw 1013;
            },
            1013 => {
                v_magic = t_1;
                if (v_magic != 5927942488114331648) {
                    if (v_magic == 5278895250759221248) {
                        status = error_unsupported_cgbi_extension;
                        continue :sw 1004;
                    }
                    status = error_bad_header;
                    continue :sw 1004;
                }
                self.state.chunk_type_array[0] = 73;
                self.state.chunk_type_array[1] = 72;
                self.state.chunk_type_array[2] = 68;
                self.state.chunk_type_array[3] = 82;
                _ = self.buffers.crc32.initialize(2);
                _ = self.buffers.crc32.updateU32(@as([*]u8, &self.state.chunk_type_array)[0..4]);
                continue :sw 1016;
            },
            1014 => {
                self.buffers.s_do_decode_image_config.scratch = 0;
                resume_point = 4;
                continue :sw 4;
            },
            1015 => {
                resume_point = 6;
                continue :sw 6;
            },
            1016 => {
                mark = byteDistance(src_ptr, src_base);
                {
                    src.meta.ri = byteDistance(src_ptr, src.data.ptr);
                    t_2 = self.decodeIhdr(src);
                    v_status = t_2;
                    src_ptr = src.data.ptr + src.meta.ri;
                }
                if (!self.state.ignore_checksum) {
                    checksum_have = self.buffers.crc32.updateU32(privIoSince(mark, byteDistance(src_ptr, src_base), src_base));
                }
                if (v_status.isOk()) {
                    continue :sw 1015;
                }
                status = v_status;
                if (status.isOk()) {
                    continue :sw 1017;
                } else if (!status.isSuspension()) {
                    continue :sw 1004;
                }
                resume_point = 5;
                continue :sw 1011;
            },
            1017 => {
                self.state.p_do_decode_image_config = 0;
                continue :sw 1004;
            },
            1018 => {
                {
                    t_3 = peekU32BE(src_ptr);
                    src_ptr += 4;
                }
                continue :sw 1019;
            },
            1019 => {
                checksum_want = t_3;
                if (!self.state.ignore_checksum and (checksum_have != checksum_want)) {
                    status = error_bad_checksum;
                    continue :sw 1004;
                }
                self.state.seen_ihdr = true;
                continue :sw 1022;
            },
            1020 => {
                self.buffers.s_do_decode_image_config.scratch = 0;
                resume_point = 7;
                continue :sw 7;
            },
            1021 => {
                if ((@as(u32, self.state.color_type) == 3) and !self.state.seen_plte) {
                    status = error_missing_palette;
                    continue :sw 1004;
                }
                self.state.frame_config_io_position = src.meta.pos +| (byteDistance(src_ptr, src_base));
                self.state.first_config_io_position = self.state.frame_config_io_position;
                if (dst != null) {
                    dst.?.set(self.state.dst_pixfmt, 0, self.state.width, self.state.height, self.state.first_config_io_position, (@as(u32, self.state.color_type) <= 3) and !self.state.seen_trns);
                }
                if (!self.state.seen_actl) {
                    self.state.num_animation_frames_value = 1;
                    self.state.first_rect_x0 = 0;
                    self.state.first_rect_y0 = 0;
                    self.state.first_rect_x1 = self.state.width;
                    self.state.first_rect_y1 = self.state.height;
                    self.state.first_duration = 0;
                    self.state.first_disposal = 0;
                    self.state.first_overwrite_instead_of_blend = false;
                }
                self.state.call_sequence = 32;
                continue :sw 1017;
            },
            1022 => {
                if ((byteDistance(src_end, src_ptr)) < 8) continue :sw 1023 else continue :sw 1024;
            },
            1023 => {
                status = Status.suspension_short_read;
                resume_point = 8;
                continue :sw 1011;
            },
            1024 => {
                self.state.chunk_length = peekU32BE(src_ptr);
                self.state.chunk_type = @as(u32, @truncate(peekU64LE(src_ptr) >> 32));
                if (self.state.chunk_type == 1413563465) {
                    if (!self.state.seen_actl or self.state.seen_fctl) {
                        continue :sw 1021;
                    }
                    self.state.seen_idat = true;
                } else if ((self.state.chunk_type == 1413571686) and !self.state.ignore_animation) {
                    if (self.state.seen_idat and self.state.seen_fctl) {
                        continue :sw 1021;
                    }
                    status = error_bad_chunk;
                    continue :sw 1004;
                }
                src_ptr += 8;
                if (!self.state.ignore_checksum and ((self.state.chunk_type & 32) == 0)) {
                    self.state.chunk_type_array[0] = @as(u8, @truncate(self.state.chunk_type));
                    self.state.chunk_type_array[1] = @as(u8, @truncate(self.state.chunk_type >> 8));
                    self.state.chunk_type_array[2] = @as(u8, @truncate(self.state.chunk_type >> 16));
                    self.state.chunk_type_array[3] = @as(u8, @truncate(self.state.chunk_type >> 24));
                    _ = self.buffers.crc32.initialize(2);
                    _ = self.buffers.crc32.updateU32(@as([*]u8, &self.state.chunk_type_array)[0..4]);
                }
                continue :sw 1026;
            },
            1025 => {
                if (self.state.metadata_fourcc != 0) {
                    self.state.call_sequence = 16;
                    status = Status.note_metadata_reported;
                    continue :sw 1017;
                }
                resume_point = 10;
                continue :sw 10;
            },
            1026 => {
                mark = byteDistance(src_ptr, src_base);
                {
                    src.meta.ri = byteDistance(src_ptr, src.data.ptr);
                    t_4 = self.decodeOtherChunk(src, false);
                    v_status = t_4;
                    src_ptr = src.data.ptr + src.meta.ri;
                }
                if (!self.state.ignore_checksum and ((self.state.chunk_type & 32) == 0)) {
                    checksum_have = self.buffers.crc32.updateU32(privIoSince(mark, byteDistance(src_ptr, src_base), src_base));
                }
                if (v_status.isOk()) {
                    continue :sw 1025;
                }
                status = v_status;
                if (status.isOk()) {
                    continue :sw 1017;
                } else if (!status.isSuspension()) {
                    continue :sw 1004;
                }
                resume_point = 9;
                continue :sw 1011;
            },
            1027 => {
                {
                    t_5 = peekU32BE(src_ptr);
                    src_ptr += 4;
                }
                continue :sw 1028;
            },
            1028 => {
                checksum_want = t_5;
                if ((!self.state.ignore_checksum and ((self.state.chunk_type & 32) == 0)) and (checksum_have != checksum_want)) {
                    status = error_bad_checksum;
                    continue :sw 1004;
                }
                continue :sw 1022;
            },
            1029 => {
                self.buffers.s_do_decode_image_config.scratch = 0;
                resume_point = 11;
                continue :sw 11;
            },
            else => unreachable,
        }
    }

    fn decodeIhdr(self: *Decoder, src: *IoBuffer) Status {
        var t_0: u32 = 0;
        var t_1: u32 = 0;
        var t_2: u8 = 0;
        var t_3: u8 = 0;
        var t_4: u8 = 0;
        var t_5: u8 = 0;
        var t_6: u8 = 0;
        var status: Status = Status.ok;
        var a32: u32 = 0;
        var a8: u8 = 0;
        var h64: u64 = 0;
        var m64: u64 = 0;
        var w64: u64 = 0;
        var src_ptr: [*]const u8 = emptyConstPtr(u8);
        var src_base: [*]const u8 = emptyConstPtr(u8);
        var src_start: [*]const u8 = emptyConstPtr(u8);
        var src_end: [*]const u8 = emptyConstPtr(u8);
        src_base = src.data.ptr;
        src_start = src_base + src.meta.ri;
        src_ptr = src_start;
        src_end = src_base + src.meta.wi;
        var resume_point: u32 = self.state.p_decode_ihdr;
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
                    const scratch: *u64 = &self.buffers.s_decode_ihdr.scratch;
                    var num_bits_0: u32 = @as(u32, @truncate(scratch.* & 255));
                    scratch.* >>= 8;
                    scratch.* <<= 8;
                    scratch.* |= (@as(u64, src_ptr[0])) << @intCast(56 -% num_bits_0);
                    src_ptr += 1;
                    if (num_bits_0 == 24) {
                        t_0 = @as(u32, @truncate(scratch.* >> 32));
                        break;
                    }
                    num_bits_0 +%= 8;
                    scratch.* |= @as(u64, num_bits_0);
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
                    const scratch_1: *u64 = &self.buffers.s_decode_ihdr.scratch;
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
                if (src_ptr == src_end) {
                    status = Status.suspension_short_read;
                    continue :sw 1004;
                }
                t_2 = src_ptr[0];
                src_ptr += 1;
                a8 = t_2;
                if (@as(u32, a8) > 16) {
                    status = error_bad_header;
                    continue :sw 1005;
                }
                self.state.depth = a8;
                resume_point = 6;
                continue :sw 6;
            },
            6 => {
                if (src_ptr == src_end) {
                    status = Status.suspension_short_read;
                    continue :sw 1004;
                }
                t_3 = src_ptr[0];
                src_ptr += 1;
                a8 = t_3;
                if (((@as(u32, a8) == 1) or (@as(u32, a8) == 5)) or (@as(u32, a8) > 6)) {
                    status = error_bad_header;
                    continue :sw 1005;
                }
                self.state.color_type = a8;
                resume_point = 7;
                continue :sw 7;
            },
            7 => {
                if (src_ptr == src_end) {
                    status = Status.suspension_short_read;
                    continue :sw 1004;
                }
                t_4 = src_ptr[0];
                src_ptr += 1;
                a8 = t_4;
                if (@as(u32, a8) != 0) {
                    status = error_unsupported_png_compression_method;
                    continue :sw 1005;
                }
                resume_point = 8;
                continue :sw 8;
            },
            8 => {
                if (src_ptr == src_end) {
                    status = Status.suspension_short_read;
                    continue :sw 1004;
                }
                t_5 = src_ptr[0];
                src_ptr += 1;
                a8 = t_5;
                if (@as(u32, a8) != 0) {
                    status = error_bad_header;
                    continue :sw 1005;
                }
                resume_point = 9;
                continue :sw 9;
            },
            9 => {
                if (src_ptr == src_end) {
                    status = Status.suspension_short_read;
                    continue :sw 1004;
                }
                t_6 = src_ptr[0];
                src_ptr += 1;
                a8 = t_6;
                if (@as(u32, a8) == 0) {
                    self.state.interlace_pass = 0;
                } else if (@as(u32, a8) == 1) {
                    self.state.interlace_pass = 1;
                    self.state.call_filter_and_swizzle = filterAndSwizzleTricky;
                } else {
                    status = error_bad_header;
                    continue :sw 1005;
                }
                self.state.filter_distance = 0;
                self.assignFilterDistance();
                if (@as(u32, self.state.filter_distance) == 0) {
                    status = error_bad_header;
                    continue :sw 1005;
                }
                h64 = @as(u64, self.state.height);
                m64 = @as(u64, @min(h64, 2));
                w64 = 1 +% self.calculateBytesPerRow(self.state.width);
                self.state.workbuf_length_min_incl = m64 *% w64;
                self.state.workbuf_length_max_incl = h64 *% w64;
                self.chooseFilterImplementations();
                self.state.p_decode_ihdr = 0;
                continue :sw 1005;
            },
            1001 => {
                {
                    t_0 = peekU32BE(src_ptr);
                    src_ptr += 4;
                }
                continue :sw 1002;
            },
            1002 => {
                a32 = t_0;
                if ((a32 == 0) or (a32 > 2147483647)) {
                    status = error_bad_header;
                    continue :sw 1005;
                } else if (a32 > 16777215) {
                    status = Status.error_unsupported_image_dimension;
                    continue :sw 1005;
                }
                self.state.width = a32;
                resume_point = 3;
                continue :sw 3;
            },
            1003 => {
                self.buffers.s_decode_ihdr.scratch = 0;
                resume_point = 2;
                continue :sw 2;
            },
            1004 => {
                self.state.p_decode_ihdr = if (status.isSuspension()) resume_point else 0;
                continue :sw 1005;
            },
            1005 => {
                src.meta.ri = byteDistance(src_ptr, src.data.ptr);
                return status;
            },
            1006 => {
                {
                    t_1 = peekU32BE(src_ptr);
                    src_ptr += 4;
                }
                continue :sw 1007;
            },
            1007 => {
                a32 = t_1;
                if ((a32 == 0) or (a32 > 2147483647)) {
                    status = error_bad_header;
                    continue :sw 1005;
                } else if (a32 > 16777215) {
                    status = Status.error_unsupported_image_dimension;
                    continue :sw 1005;
                }
                self.state.height = a32;
                resume_point = 5;
                continue :sw 5;
            },
            1008 => {
                self.buffers.s_decode_ihdr.scratch = 0;
                resume_point = 4;
                continue :sw 4;
            },
            else => unreachable,
        }
    }

    fn assignFilterDistance(self: *Decoder) void {
        if (@as(u32, self.state.depth) < 8) {
            if (((@as(u32, self.state.depth) != 1) and (@as(u32, self.state.depth) != 2)) and (@as(u32, self.state.depth) != 4)) {
                return;
            } else if (@as(u32, self.state.color_type) == 0) {
                self.state.dst_pixfmt = 536870920;
                self.state.src_pixfmt = 536870920;
            } else if (@as(u32, self.state.color_type) == 3) {
                self.state.dst_pixfmt = 2198077448;
                self.state.src_pixfmt = 2198077448;
            } else {
                return;
            }
            self.state.filter_distance = 1;
            self.state.call_filter_and_swizzle = filterAndSwizzleTricky;
        } else if (@as(u32, self.state.color_type) == 0) {
            if (@as(u32, self.state.depth) == 8) {
                self.state.dst_pixfmt = 536870920;
                self.state.src_pixfmt = 536870920;
                self.state.filter_distance = 1;
            } else if (@as(u32, self.state.depth) == 16) {
                if (@as(u32, self.state.interlace_pass) == 0) {
                    self.state.dst_pixfmt = 536870923;
                    self.state.src_pixfmt = 537919499;
                } else {
                    self.state.dst_pixfmt = 2164308923;
                    self.state.src_pixfmt = 2164308923;
                }
                self.state.filter_distance = 2;
            }
        } else if (@as(u32, self.state.color_type) == 2) {
            if (@as(u32, self.state.depth) == 8) {
                self.state.dst_pixfmt = 2147485832;
                self.state.src_pixfmt = 2684356744;
                self.state.filter_distance = 3;
            } else if (@as(u32, self.state.depth) == 16) {
                self.state.dst_pixfmt = 2164308923;
                self.state.src_pixfmt = 2164308923;
                self.state.filter_distance = 6;
                self.state.call_filter_and_swizzle = filterAndSwizzleTricky;
            }
        } else if (@as(u32, self.state.color_type) == 3) {
            if (@as(u32, self.state.depth) == 8) {
                self.state.dst_pixfmt = 2198077448;
                self.state.src_pixfmt = 2198077448;
                self.state.filter_distance = 1;
            }
        } else if (@as(u32, self.state.color_type) == 4) {
            if (@as(u32, self.state.depth) == 8) {
                self.state.dst_pixfmt = 553648264;
                self.state.src_pixfmt = 553648264;
                self.state.filter_distance = 2;
            } else if (@as(u32, self.state.depth) == 16) {
                self.state.dst_pixfmt = 2164308923;
                self.state.src_pixfmt = 2164308923;
                self.state.filter_distance = 4;
                self.state.call_filter_and_swizzle = filterAndSwizzleTricky;
            }
        } else if (@as(u32, self.state.color_type) == 6) {
            if (@as(u32, self.state.depth) == 8) {
                self.state.dst_pixfmt = 2164295816;
                self.state.src_pixfmt = 2701166728;
                self.state.filter_distance = 4;
            } else if (@as(u32, self.state.depth) == 16) {
                self.state.dst_pixfmt = 2164308923;
                self.state.src_pixfmt = 2164308923;
                self.state.filter_distance = 8;
                self.state.call_filter_and_swizzle = filterAndSwizzleTricky;
            }
        }
        return;
    }

    fn calculateBytesPerRow(self: *const Decoder, a_width: u32) u64 {
        var bytes_per_channel: u64 = 0;
        if (@as(u32, self.state.depth) == 1) {
            return @as(u64, (a_width +% 7) / 8);
        } else if (@as(u32, self.state.depth) == 2) {
            return @as(u64, (a_width +% 3) / 4);
        } else if (@as(u32, self.state.depth) == 4) {
            return @as(u64, (a_width +% 1) / 2);
        }
        bytes_per_channel = @as(u64, @as(u8, @bitCast(@as(i8, @truncate(@as(i32, self.state.depth) >> 3)))));
        return ((@as(u64, a_width)) *% bytes_per_channel) *% (@as(u64, NUM_CHANNELS[@intCast(self.state.color_type)]));
    }

    fn calculateOraatFields(self: *Decoder) void {
        var v_n: u32 = 0;
        v_n = 1 +% (@as(u32, @truncate(self.state.pass_bytes_per_row)));
        if (self.state.oraat_phase == 0) {
            self.state.oraat_curr_row_workbuf0 = 0;
            self.state.oraat_curr_row_workbuf1 = v_n;
            self.state.oraat_prev_row_workbuf0 = 2 *% v_n;
            self.state.oraat_prev_row_workbuf1 = 2 *% v_n;
            self.state.oraat_phase = 1;
        } else if (self.state.oraat_phase == 1) {
            self.state.oraat_curr_row_workbuf0 = v_n;
            self.state.oraat_curr_row_workbuf1 = 2 *% v_n;
            self.state.oraat_prev_row_workbuf0 = 0 +% 1;
            self.state.oraat_prev_row_workbuf1 = v_n;
            self.state.oraat_phase = 2;
        } else {
            self.state.oraat_curr_row_workbuf0 = 0;
            self.state.oraat_curr_row_workbuf1 = v_n;
            self.state.oraat_prev_row_workbuf0 = v_n +% 1;
            self.state.oraat_prev_row_workbuf1 = 2 *% v_n;
            self.state.oraat_phase = 1;
        }
        return;
    }

    fn chooseFilterImplementations(self: *Decoder) void {
        if (@as(u32, self.state.filter_distance) == 3) {
            self.state.call_filter_1 = filter1Distance3Fallback;
            self.state.call_filter_3 = filter3Distance3Fallback;
            self.state.call_filter_4 = filter4Distance3Fallback;
        } else if (@as(u32, self.state.filter_distance) == 4) {
            self.state.call_filter_1 = filter1Distance4Fallback;
            self.state.call_filter_3 = filter3Distance4Fallback;
            self.state.call_filter_4 = filter4Distance4Fallback;
        }
        return;
    }

    pub fn decodeFrameConfig(self: *Decoder, dst: ?*FrameConfig, src: *IoBuffer) Status {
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
                self.state.p_decode_frame_config = 0;
                continue :sw 1003;
            },
            else => unreachable,
        }
    }

    fn doDecodeFrameConfig(self: *Decoder, dst: ?*FrameConfig, src: *IoBuffer) Status {
        var t_0: u32 = 0;
        var t_1: u32 = 0;
        var t_2: u32 = 0;
        var status: Status = Status.ok;
        var checksum_have: u32 = 0;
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
                if (@as(u32, @as(u8, @truncate(@as(u32, self.state.call_sequence) & 16))) != 0) continue :sw 1001 else continue :sw 1003;
            },
            1 => {
                status = self.doDecodeImageConfig(null, src);
                src_ptr = src.data.ptr + src.meta.ri;
                if (!status.isOk()) {
                    continue :sw 1011;
                }
                continue :sw 1002;
            },
            2 => {
                status = self.skipFrame(src);
                src_ptr = src.data.ptr + src.meta.ri;
                if (!status.isOk()) {
                    continue :sw 1011;
                }
                continue :sw 1002;
            },
            3 => {
                if (ptrDiffU8(src_end, src_ptr) >= 4) continue :sw 1024 else continue :sw 1026;
            },
            4 => {
                while (true) {
                    if (src_ptr == src_end) {
                        status = Status.suspension_short_read;
                        continue :sw 1011;
                    }
                    const scratch: *u64 = &self.buffers.s_do_decode_frame_config.scratch;
                    var num_bits_0: u32 = @as(u32, @truncate(scratch.* & 255));
                    scratch.* >>= 8;
                    scratch.* <<= 8;
                    scratch.* |= (@as(u64, src_ptr[0])) << @intCast(56 -% num_bits_0);
                    src_ptr += 1;
                    if (num_bits_0 == 24) {
                        t_0 = @as(u32, @truncate(scratch.* >> 32));
                        break;
                    }
                    num_bits_0 +%= 8;
                    scratch.* |= @as(u64, num_bits_0);
                }
                continue :sw 1025;
            },
            5 => {
                if (ptrDiffU8(src_end, src_ptr) >= 4) continue :sw 1027 else continue :sw 1029;
            },
            6 => {
                while (true) {
                    if (src_ptr == src_end) {
                        status = Status.suspension_short_read;
                        continue :sw 1011;
                    }
                    const scratch_1: *u64 = &self.buffers.s_do_decode_frame_config.scratch;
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
                continue :sw 1028;
            },
            7 => {
                if (ptrDiffU8(src_end, src_ptr) >= 4) continue :sw 1033 else continue :sw 1035;
            },
            8 => {
                while (true) {
                    if (src_ptr == src_end) {
                        status = Status.suspension_short_read;
                        continue :sw 1011;
                    }
                    const scratch_2: *u64 = &self.buffers.s_do_decode_frame_config.scratch;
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
                continue :sw 1034;
            },
            9 => {
                status = self.decodeFctl(src);
                src_ptr = src.data.ptr + src.meta.ri;
                if (!status.isOk()) {
                    continue :sw 1011;
                }
                self.buffers.s_do_decode_frame_config.scratch = 4;
                resume_point = 10;
                continue :sw 10;
            },
            10 => {
                if (self.buffers.s_do_decode_frame_config.scratch > (byteDistance(src_end, src_ptr))) {
                    self.buffers.s_do_decode_frame_config.scratch -%= byteDistance(src_end, src_ptr);
                    src_ptr = src_end;
                    status = Status.suspension_short_read;
                    continue :sw 1011;
                }
                src_ptr += @as(usize, @intCast(self.buffers.s_do_decode_frame_config.scratch));
                continue :sw 1020;
            },
            11 => {
                status = self.decodeOtherChunk(src, true);
                src_ptr = src.data.ptr + src.meta.ri;
                if (!status.isOk()) {
                    continue :sw 1011;
                }
                if (self.state.metadata_fourcc != 0) {
                    self.state.call_sequence = 48;
                    status = Status.note_metadata_reported;
                    continue :sw 1018;
                }
                self.buffers.s_do_decode_frame_config.scratch = 4;
                resume_point = 12;
                continue :sw 12;
            },
            12 => {
                if (self.buffers.s_do_decode_frame_config.scratch > (byteDistance(src_end, src_ptr))) {
                    self.buffers.s_do_decode_frame_config.scratch -%= byteDistance(src_end, src_ptr);
                    src_ptr = src_end;
                    status = Status.suspension_short_read;
                    continue :sw 1011;
                }
                src_ptr += @as(usize, @intCast(self.buffers.s_do_decode_frame_config.scratch));
                self.state.chunk_length = 0;
                continue :sw 1023;
            },
            1001 => {
                {
                    status = Status.error_bad_call_sequence;
                    continue :sw 1004;
                }
                continue :sw 1002;
            },
            1002 => {
                if (self.state.metadata_fourcc != 0) {
                    self.state.call_sequence = 48;
                    status = Status.note_metadata_reported;
                    continue :sw 1018;
                }
                if (self.state.num_decoded_frame_configs_value == 0) continue :sw 1019 else continue :sw 1023;
            },
            1003 => {
                if (@as(u32, self.state.call_sequence) == 32) continue :sw 1002 else continue :sw 1007;
            },
            1004 => {
                src.meta.ri = byteDistance(src_ptr, src.data.ptr);
                return status;
            },
            1007 => {
                if (@as(u32, self.state.call_sequence) < 32) continue :sw 1008 else continue :sw 1010;
            },
            1008 => {
                src.meta.ri = byteDistance(src_ptr, src.data.ptr);
                resume_point = 1;
                continue :sw 1;
            },
            1010 => {
                if (@as(u32, self.state.call_sequence) == 40) continue :sw 1012 else continue :sw 1014;
            },
            1011 => {
                self.state.p_do_decode_frame_config = if (status.isSuspension()) resume_point else 0;
                continue :sw 1004;
            },
            1012 => {
                {
                    if (self.state.frame_config_io_position != (src.meta.pos +| (byteDistance(src_ptr, src_base)))) {
                        status = Status.error_bad_restart;
                        continue :sw 1004;
                    }
                }
                continue :sw 1002;
            },
            1014 => {
                if (@as(u32, self.state.call_sequence) == 64) continue :sw 1015 else continue :sw 1017;
            },
            1015 => {
                src.meta.ri = byteDistance(src_ptr, src.data.ptr);
                resume_point = 2;
                continue :sw 2;
            },
            1017 => {
                {
                    status = Status.note_end_of_data;
                    continue :sw 1018;
                }
                continue :sw 1002;
            },
            1018 => {
                self.state.p_do_decode_frame_config = 0;
                continue :sw 1004;
            },
            1019 => {
                {
                    self.state.frame_rect_x0 = self.state.first_rect_x0;
                    self.state.frame_rect_y0 = self.state.first_rect_y0;
                    self.state.frame_rect_x1 = self.state.first_rect_x1;
                    self.state.frame_rect_y1 = self.state.first_rect_y1;
                    self.state.frame_config_io_position = self.state.first_config_io_position;
                    self.state.frame_duration = self.state.first_duration;
                    self.state.frame_disposal = self.state.first_disposal;
                    self.state.frame_overwrite_instead_of_blend = self.state.first_overwrite_instead_of_blend;
                }
                continue :sw 1020;
            },
            1020 => {
                if (dst != null) {
                    pixfmt = makePixelFormat(self.state.src_pixfmt);
                    dst.?.set(makeRectIeU32(self.state.frame_rect_x0, self.state.frame_rect_y0, self.state.frame_rect_x1, self.state.frame_rect_y1), @as(Flicks, @bitCast(self.state.frame_duration)), @as(u64, self.state.num_decoded_frame_configs_value), self.state.frame_config_io_position, self.state.frame_disposal, (@as(u32, self.state.color_type) <= 3) and !self.state.seen_trns, self.state.frame_overwrite_instead_of_blend, pixfmt.defaultBackgroundColor());
                }
                self.state.num_decoded_frame_configs_value +|= 1;
                self.state.call_sequence = 64;
                continue :sw 1018;
            },
            1023 => {
                resume_point = 3;
                continue :sw 3;
            },
            1024 => {
                {
                    t_0 = peekU32BE(src_ptr);
                    src_ptr += 4;
                }
                continue :sw 1025;
            },
            1025 => {
                self.state.chunk_length = t_0;
                resume_point = 5;
                continue :sw 5;
            },
            1026 => {
                self.buffers.s_do_decode_frame_config.scratch = 0;
                resume_point = 4;
                continue :sw 4;
            },
            1027 => {
                {
                    t_1 = peekU32LE(src_ptr);
                    src_ptr += 4;
                }
                continue :sw 1028;
            },
            1028 => {
                self.state.chunk_type = t_1;
                if (self.state.chunk_type == 1145980233) continue :sw 1030 else continue :sw 1032;
            },
            1029 => {
                self.buffers.s_do_decode_frame_config.scratch = 0;
                resume_point = 6;
                continue :sw 6;
            },
            1030 => {
                if (self.state.chunk_length != 0) {
                    status = error_bad_chunk;
                    continue :sw 1004;
                }
                resume_point = 7;
                continue :sw 7;
            },
            1031 => {
                src.meta.ri = byteDistance(src_ptr, src.data.ptr);
                resume_point = 11;
                continue :sw 11;
            },
            1032 => {
                if (self.state.ignore_animation) continue :sw 1031 else continue :sw 1038;
            },
            1033 => {
                {
                    t_2 = peekU32LE(src_ptr);
                    src_ptr += 4;
                }
                continue :sw 1034;
            },
            1034 => {
                checksum_have = t_2;
                if (!self.state.ignore_checksum and (checksum_have != 2187346606)) {
                    status = error_bad_checksum;
                    continue :sw 1004;
                }
                self.state.call_sequence = 96;
                status = Status.note_end_of_data;
                continue :sw 1018;
            },
            1035 => {
                self.buffers.s_do_decode_frame_config.scratch = 0;
                resume_point = 8;
                continue :sw 8;
            },
            1038 => {
                if (self.state.chunk_type == 1413571686) continue :sw 1039 else continue :sw 1041;
            },
            1039 => {
                {
                    status = error_bad_chunk;
                    continue :sw 1004;
                }
                continue :sw 1031;
            },
            1041 => {
                if (self.state.chunk_type == 1280598886) continue :sw 1042 else continue :sw 1031;
            },
            1042 => {
                self.state.frame_config_io_position = (src.meta.pos +| (byteDistance(src_ptr, src_base))) -% 8;
                src.meta.ri = byteDistance(src_ptr, src.data.ptr);
                resume_point = 9;
                continue :sw 9;
            },
            else => unreachable,
        }
    }

    fn skipFrame(self: *Decoder, src: *IoBuffer) Status {
        var t_0: u32 = 0;
        var status: Status = Status.ok;
        var seq_num: u32 = 0;
        var src_ptr: [*]const u8 = emptyConstPtr(u8);
        var src_base: [*]const u8 = emptyConstPtr(u8);
        var src_start: [*]const u8 = emptyConstPtr(u8);
        var src_end: [*]const u8 = emptyConstPtr(u8);
        src_base = src.data.ptr;
        src_start = src_base + src.meta.ri;
        src_ptr = src_start;
        src_end = src_base + src.meta.wi;
        var resume_point: u32 = self.state.p_skip_frame;
        sw: switch (resume_point) {
            0 => {
                self.state.chunk_type_array[0] = 0;
                self.state.chunk_type_array[1] = 0;
                self.state.chunk_type_array[2] = 0;
                self.state.chunk_type_array[3] = 0;
                continue :sw 1002;
            },
            1 => continue :sw 1002,
            2 => {
                if (ptrDiffU8(src_end, src_ptr) >= 4) continue :sw 1014 else continue :sw 1016;
            },
            3 => {
                while (true) {
                    if (src_ptr == src_end) {
                        status = Status.suspension_short_read;
                        continue :sw 1007;
                    }
                    const scratch: *u64 = &self.buffers.s_skip_frame.scratch;
                    var num_bits_0: u32 = @as(u32, @truncate(scratch.* & 255));
                    scratch.* >>= 8;
                    scratch.* <<= 8;
                    scratch.* |= (@as(u64, src_ptr[0])) << @intCast(56 -% num_bits_0);
                    src_ptr += 1;
                    if (num_bits_0 == 24) {
                        t_0 = @as(u32, @truncate(scratch.* >> 32));
                        break;
                    }
                    num_bits_0 +%= 8;
                    scratch.* |= @as(u64, num_bits_0);
                }
                continue :sw 1015;
            },
            4 => {
                if (self.buffers.s_skip_frame.scratch > (byteDistance(src_end, src_ptr))) {
                    self.buffers.s_skip_frame.scratch -%= byteDistance(src_end, src_ptr);
                    src_ptr = src_end;
                    status = Status.suspension_short_read;
                    continue :sw 1007;
                }
                src_ptr += @as(usize, @intCast(self.buffers.s_skip_frame.scratch));
                self.state.chunk_length = 0;
                continue :sw 1002;
            },
            5 => {
                if (self.buffers.s_skip_frame.scratch > (byteDistance(src_end, src_ptr))) {
                    self.buffers.s_skip_frame.scratch -%= byteDistance(src_end, src_ptr);
                    src_ptr = src_end;
                    status = Status.suspension_short_read;
                    continue :sw 1007;
                }
                src_ptr += @as(usize, @intCast(self.buffers.s_skip_frame.scratch));
                self.state.chunk_length = 0;
                continue :sw 1002;
            },
            1001 => {
                self.state.num_decoded_frames_value +|= 1;
                self.state.call_sequence = 32;
                continue :sw 1005;
            },
            1002 => {
                if ((byteDistance(src_end, src_ptr)) < 8) continue :sw 1003 else continue :sw 1004;
            },
            1003 => {
                status = Status.suspension_short_read;
                resume_point = 1;
                continue :sw 1007;
            },
            1004 => {
                self.state.chunk_length = peekU32BE(src_ptr);
                self.state.chunk_type = @as(u32, @truncate(peekU64LE(src_ptr) >> 32));
                if (self.state.chunk_type == 1413563465) continue :sw 1008 else continue :sw 1010;
            },
            1005 => {
                self.state.p_skip_frame = 0;
                continue :sw 1006;
            },
            1006 => {
                src.meta.ri = byteDistance(src_ptr, src.data.ptr);
                return status;
            },
            1007 => {
                self.state.p_skip_frame = if (status.isSuspension()) resume_point else 0;
                continue :sw 1006;
            },
            1008 => {
                {
                    if (@as(u32, self.state.chunk_type_array[0]) == 102) {
                        status = error_bad_chunk;
                        continue :sw 1006;
                    }
                    self.state.chunk_type_array[0] = 73;
                    self.state.chunk_type_array[1] = 68;
                    self.state.chunk_type_array[2] = 65;
                    self.state.chunk_type_array[3] = 84;
                }
                continue :sw 1009;
            },
            1009 => {
                self.buffers.s_skip_frame.scratch = (@as(u64, self.state.chunk_length)) +% 12;
                resume_point = 5;
                continue :sw 5;
            },
            1010 => {
                if ((self.state.chunk_type == 1413571686) and !self.state.ignore_animation) continue :sw 1011 else continue :sw 1013;
            },
            1011 => {
                if (@as(u32, self.state.chunk_type_array[0]) == 73) {
                    status = error_bad_chunk;
                    continue :sw 1006;
                }
                self.state.chunk_type_array[0] = 102;
                self.state.chunk_type_array[1] = 100;
                self.state.chunk_type_array[2] = 65;
                self.state.chunk_type_array[3] = 84;
                if (self.state.chunk_length < 4) {
                    status = error_bad_chunk;
                    continue :sw 1006;
                }
                self.state.chunk_length -%= 4;
                src_ptr += 8;
                resume_point = 2;
                continue :sw 2;
            },
            1013 => {
                if (@as(u32, self.state.chunk_type_array[0]) != 0) {
                    continue :sw 1001;
                } else if ((self.state.chunk_type == 1280598886) and !self.state.ignore_animation) {
                    status = error_bad_chunk;
                    continue :sw 1006;
                }
                continue :sw 1009;
            },
            1014 => {
                {
                    t_0 = peekU32BE(src_ptr);
                    src_ptr += 4;
                }
                continue :sw 1015;
            },
            1015 => {
                seq_num = t_0;
                if (seq_num != self.state.next_animation_seq_num) {
                    status = error_bad_animation_sequence_number;
                    continue :sw 1006;
                } else if (self.state.next_animation_seq_num >= 4294967295) {
                    status = error_unsupported_png_file;
                    continue :sw 1006;
                }
                self.state.next_animation_seq_num +%= 1;
                self.buffers.s_skip_frame.scratch = (@as(u64, self.state.chunk_length)) +% 4;
                resume_point = 4;
                continue :sw 4;
            },
            1016 => {
                self.buffers.s_skip_frame.scratch = 0;
                resume_point = 3;
                continue :sw 3;
            },
            else => unreachable,
        }
    }

    pub fn decodeFrame(self: *Decoder, dst: *PixelBuffer, src: *IoBuffer, blend: PixelBlend, workbuf: []u8, opts: ?*const DecodeFrameOptions) Status {
        var t_0: Status = .{};
        if (self.state.magic != MAGIC_OK) {
            return if (self.state.magic == MAGIC_DISABLED) Status.error_disabled_by_previous_error else Status.error_initialize_not_called;
        }
        if ((self.state.active_coroutine != 0) and (self.state.active_coroutine != 4)) {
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
                self.state.active_coroutine = if (status.isSuspension()) 4 else 0;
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
        var t_0: u32 = 0;
        var t_1: Status = .{};
        var status: Status = Status.ok;
        var seq_num: u32 = 0;
        var v_status: Status = Status.ok;
        var pass_width: u32 = 0;
        var pass_height: u32 = 0;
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
                if (@as(u32, @as(u8, @truncate(@as(u32, self.state.call_sequence) & 16))) != 0) continue :sw 1001 else continue :sw 1003;
            },
            1 => {
                status = self.doDecodeFrameConfig(null, src);
                src_ptr = src.data.ptr + src.meta.ri;
                if (!status.isOk()) {
                    continue :sw 1011;
                }
                continue :sw 1013;
            },
            2 => continue :sw 1013,
            3 => {
                if (ptrDiffU8(src_end, src_ptr) >= 4) continue :sw 1025 else continue :sw 1027;
            },
            4 => {
                while (true) {
                    if (src_ptr == src_end) {
                        status = Status.suspension_short_read;
                        continue :sw 1011;
                    }
                    const scratch: *u64 = &self.buffers.s_do_decode_frame.scratch;
                    var num_bits_0: u32 = @as(u32, @truncate(scratch.* & 255));
                    scratch.* >>= 8;
                    scratch.* <<= 8;
                    scratch.* |= (@as(u64, src_ptr[0])) << @intCast(56 -% num_bits_0);
                    src_ptr += 1;
                    if (num_bits_0 == 24) {
                        t_0 = @as(u32, @truncate(scratch.* >> 32));
                        break;
                    }
                    num_bits_0 +%= 8;
                    scratch.* |= @as(u64, num_bits_0);
                }
                continue :sw 1026;
            },
            5 => {
                if (self.buffers.s_do_decode_frame.scratch > (byteDistance(src_end, src_ptr))) {
                    self.buffers.s_do_decode_frame.scratch -%= byteDistance(src_end, src_ptr);
                    src_ptr = src_end;
                    status = Status.suspension_short_read;
                    continue :sw 1011;
                }
                src_ptr += @as(usize, @intCast(self.buffers.s_do_decode_frame.scratch));
                self.state.chunk_length = 0;
                continue :sw 1013;
            },
            6 => continue :sw 1036,
            1001 => {
                {
                    status = Status.error_bad_call_sequence;
                    continue :sw 1004;
                }
                continue :sw 1013;
            },
            1003 => {
                if (@as(u32, self.state.call_sequence) >= 96) continue :sw 1005 else continue :sw 1007;
            },
            1004 => {
                src.meta.ri = byteDistance(src_ptr, src.data.ptr);
                return status;
            },
            1005 => {
                {
                    status = Status.note_end_of_data;
                    continue :sw 1008;
                }
                continue :sw 1013;
            },
            1007 => {
                if (@as(u32, self.state.call_sequence) != 64) continue :sw 1009 else continue :sw 1013;
            },
            1008 => {
                self.state.p_do_decode_frame = 0;
                continue :sw 1004;
            },
            1009 => {
                src.meta.ri = byteDistance(src_ptr, src.data.ptr);
                resume_point = 1;
                continue :sw 1;
            },
            1011 => {
                self.state.p_do_decode_frame = if (status.isSuspension()) resume_point else 0;
                continue :sw 1004;
            },
            1012 => {
                if (self.state.zlib_is_dirty) {
                    _ = self.buffers.zlib.initialize(2);
                    if (self.state.ignore_checksum) {
                        _ = self.buffers.zlib.setQuirkU64(2, 1);
                    }
                }
                self.state.zlib_is_dirty = true;
                v_status = self.state.swizzler.prepare(dst.pixelFormat(), dst.paletteOrElse(self.buffers.dst_palette[0..1024]), makePixelFormat(self.state.src_pixfmt), self.buffers.src_palette[0..1024], blend);
                if (!v_status.isOk()) {
                    status = v_status;
                    if (status.isError()) {
                        continue :sw 1004;
                    } else if (status.isSuspension()) {
                        status = Status.error_cannot_return_a_suspension;
                        continue :sw 1004;
                    }
                    continue :sw 1008;
                }
                self.state.one_row_at_a_time = workbuf.len < self.state.workbuf_length_max_incl;
                self.state.workbuf_hist_pos = 0;
                continue :sw 1029;
            },
            1013 => {
                if ((byteDistance(src_end, src_ptr)) < 8) continue :sw 1014 else continue :sw 1015;
            },
            1014 => {
                status = Status.suspension_short_read;
                resume_point = 2;
                continue :sw 1011;
            },
            1015 => {
                self.state.chunk_length = peekU32BE(src_ptr);
                self.state.chunk_type = @as(u32, @truncate(peekU64LE(src_ptr) >> 32));
                if (self.state.chunk_type == 1413563465) continue :sw 1016 else continue :sw 1018;
            },
            1016 => {
                {
                    self.state.chunk_type_array[0] = 73;
                    self.state.chunk_type_array[1] = 68;
                    self.state.chunk_type_array[2] = 65;
                    self.state.chunk_type_array[3] = 84;
                    src_ptr += 8;
                    if (!self.state.ignore_checksum) {
                        _ = self.buffers.crc32.initialize(2);
                        _ = self.buffers.crc32.updateU32(@as([*]u8, &self.state.chunk_type_array)[0..4]);
                    }
                    continue :sw 1012;
                }
                continue :sw 1017;
            },
            1017 => {
                self.buffers.s_do_decode_frame.scratch = (@as(u64, self.state.chunk_length)) +% 12;
                resume_point = 5;
                continue :sw 5;
            },
            1018 => {
                if (self.state.ignore_animation) continue :sw 1017 else continue :sw 1021;
            },
            1021 => {
                if (self.state.chunk_type == 1413571686) continue :sw 1022 else continue :sw 1024;
            },
            1022 => {
                self.state.chunk_type_array[0] = 102;
                self.state.chunk_type_array[1] = 100;
                self.state.chunk_type_array[2] = 65;
                self.state.chunk_type_array[3] = 84;
                if (self.state.chunk_length < 4) {
                    status = error_bad_chunk;
                    continue :sw 1004;
                }
                self.state.chunk_length -%= 4;
                src_ptr += 8;
                resume_point = 3;
                continue :sw 3;
            },
            1024 => {
                if (self.state.chunk_type == 1280598886) {
                    status = error_bad_chunk;
                    continue :sw 1004;
                }
                continue :sw 1017;
            },
            1025 => {
                {
                    t_0 = peekU32BE(src_ptr);
                    src_ptr += 4;
                }
                continue :sw 1026;
            },
            1026 => {
                seq_num = t_0;
                if (seq_num != self.state.next_animation_seq_num) {
                    status = error_bad_animation_sequence_number;
                    continue :sw 1004;
                } else if (self.state.next_animation_seq_num >= 4294967295) {
                    status = error_unsupported_png_file;
                    continue :sw 1004;
                }
                self.state.next_animation_seq_num +%= 1;
                continue :sw 1012;
            },
            1027 => {
                self.buffers.s_do_decode_frame.scratch = 0;
                resume_point = 4;
                continue :sw 4;
            },
            1028 => {
                self.state.num_decoded_frames_value +|= 1;
                self.state.call_sequence = 32;
                continue :sw 1008;
            },
            1029 => {
                if (@as(u32, self.state.chunk_type_array[0]) == 73) {
                    pass_width = 16777215 & (((@as(u32, INTERLACING[@intCast(self.state.interlace_pass)][1])) +% self.state.width) >> @intCast(@as(i32, INTERLACING[@intCast(self.state.interlace_pass)][0])));
                    pass_height = 16777215 & (((@as(u32, INTERLACING[@intCast(self.state.interlace_pass)][4])) +% self.state.height) >> @intCast(@as(i32, INTERLACING[@intCast(self.state.interlace_pass)][3])));
                    self.state.oraat_phase = 0;
                    self.state.row_strip_y = @as(u32, INTERLACING[@intCast(self.state.interlace_pass)][5]);
                } else {
                    pass_width = 16777215 & (self.state.frame_rect_x1 -% self.state.frame_rect_x0);
                    pass_height = 16777215 & (self.state.frame_rect_y1 -% self.state.frame_rect_y0);
                    self.state.oraat_phase = 0;
                    self.state.row_strip_y = self.state.frame_rect_y0;
                }
                if ((pass_width > 0) and (pass_height > 0)) continue :sw 1030 else continue :sw 1031;
            },
            1030 => {
                self.state.pass_bytes_per_row = self.calculateBytesPerRow(pass_width);
                self.state.pass_workbuf_length = (@as(u64, pass_height)) *% (1 +% self.state.pass_bytes_per_row);
                continue :sw 1033;
            },
            1031 => {
                if ((@as(u32, self.state.interlace_pass) == 0) or (@as(u32, self.state.interlace_pass) >= 7)) {
                    continue :sw 1028;
                }
                self.state.interlace_pass +%= 1;
                continue :sw 1029;
            },
            1033 => {
                if (self.state.row_strip_y < self.state.frame_rect_y1) continue :sw 1034 else continue :sw 1031;
            },
            1034 => {
                if (self.state.one_row_at_a_time) {
                    self.calculateOraatFields();
                }
                continue :sw 1036;
            },
            1035 => {
                v_status = self.filterAndSwizzle(dst, workbuf);
                if (!v_status.isOk()) {
                    status = v_status;
                    if (status.isError()) {
                        continue :sw 1004;
                    } else if (status.isSuspension()) {
                        status = Status.error_cannot_return_a_suspension;
                        continue :sw 1004;
                    }
                    continue :sw 1008;
                }
                continue :sw 1033;
            },
            1036 => {
                {
                    src.meta.ri = byteDistance(src_ptr, src.data.ptr);
                    t_1 = self.decodeZlib(src, workbuf);
                    v_status = t_1;
                    src_ptr = src.data.ptr + src.meta.ri;
                }
                if (v_status.isOk()) {
                    continue :sw 1035;
                } else if (v_status.isError() or ((statusReprEql(v_status.repr, Status.suspension_short_read.repr)) and src.meta.closed)) {
                    if (((@as(u64, self.state.oraat_curr_row_workbuf0)) <= self.state.workbuf_wi) and (self.state.workbuf_wi <= workbuf.len)) {
                        _ = self.filterAndSwizzle(dst, subsliceIJ(workbuf, @as(u64, self.state.oraat_curr_row_workbuf0), self.state.workbuf_wi));
                    }
                    if (statusReprEql(v_status.repr, Status.suspension_short_read.repr)) {
                        status = error_truncated_input;
                        continue :sw 1004;
                    }
                }
                status = v_status;
                if (status.isOk()) {
                    continue :sw 1008;
                } else if (!status.isSuspension()) {
                    continue :sw 1004;
                }
                resume_point = 6;
                continue :sw 1011;
            },
            else => unreachable,
        }
    }

    fn decodeZlib(self: *Decoder, src: *IoBuffer, workbuf: []u8) Status {
        var o_0_v_w: ?*IoBuffer = null;
        var o_0_iop_v_w: [*]u8 = emptyMutPtr(u8);
        var o_0_io0_v_w: [*]u8 = emptyMutPtr(u8);
        var o_0_io1_v_w: [*]u8 = emptyMutPtr(u8);
        var o_0_io2_v_w: [*]u8 = emptyMutPtr(u8);
        var o_1_closed_a_src: bool = false;
        var o_1_io2_a_src: [*]const u8 = emptyConstPtr(u8);
        var t_0: Status = .{};
        var t_1: u32 = 0;
        var t_2: u32 = 0;
        var t_3: u32 = 0;
        var t_4: u32 = 0;
        var t_5: u32 = 0;
        var status: Status = Status.ok;
        var workbuf0: u64 = 0;
        var workbuf1: u64 = 0;
        var u_w: IoBuffer = IoBuffer{};
        var v_w: *IoBuffer = &u_w;
        var w_ptr: [*]u8 = emptyMutPtr(u8);
        var w_base: [*]u8 = emptyMutPtr(u8);
        var w_start: [*]u8 = emptyMutPtr(u8);
        var w_end: [*]u8 = emptyMutPtr(u8);
        var w_mark: u64 = 0;
        var r_mark: u64 = 0;
        var zlib_status: Status = Status.ok;
        var w_count: u64 = 0;
        var checksum_have: u32 = 0;
        var checksum_want: u32 = 0;
        var seq_num: u32 = 0;
        var src_ptr: [*]const u8 = emptyConstPtr(u8);
        var src_base: [*]const u8 = emptyConstPtr(u8);
        var src_start: [*]const u8 = emptyConstPtr(u8);
        var src_end: [*]const u8 = emptyConstPtr(u8);
        src_base = src.data.ptr;
        src_start = src_base + src.meta.ri;
        src_ptr = src_start;
        src_end = src_base + src.meta.wi;
        var resume_point: u32 = self.state.p_decode_zlib;
        if (resume_point != 0) {
            workbuf1 = self.buffers.s_decode_zlib.workbuf1;
        }
        sw: switch (resume_point) {
            0 => {
                if (self.state.one_row_at_a_time) {
                    workbuf0 = @as(u64, self.state.oraat_curr_row_workbuf0);
                    workbuf1 = @as(u64, self.state.oraat_curr_row_workbuf1);
                } else {
                    workbuf0 = 0;
                    workbuf1 = self.state.pass_workbuf_length;
                }
                self.state.workbuf_wi = workbuf0;
                continue :sw 1002;
            },
            1 => {
                if (ptrDiffU8(src_end, src_ptr) >= 4) continue :sw 1007 else continue :sw 1009;
            },
            2 => {
                while (true) {
                    if (src_ptr == src_end) {
                        status = Status.suspension_short_read;
                        continue :sw 1010;
                    }
                    const scratch: *u64 = &self.buffers.s_decode_zlib.scratch;
                    var num_bits_1: u32 = @as(u32, @truncate(scratch.* & 255));
                    scratch.* >>= 8;
                    scratch.* <<= 8;
                    scratch.* |= (@as(u64, src_ptr[0])) << @intCast(56 -% num_bits_1);
                    src_ptr += 1;
                    if (num_bits_1 == 24) {
                        t_1 = @as(u32, @truncate(scratch.* >> 32));
                        break;
                    }
                    num_bits_1 +%= 8;
                    scratch.* |= @as(u64, num_bits_1);
                }
                continue :sw 1008;
            },
            3 => {
                if (ptrDiffU8(src_end, src_ptr) >= 4) continue :sw 1021 else continue :sw 1023;
            },
            4 => {
                while (true) {
                    if (src_ptr == src_end) {
                        status = Status.suspension_short_read;
                        continue :sw 1010;
                    }
                    const scratch_1: *u64 = &self.buffers.s_decode_zlib.scratch;
                    var num_bits_2: u32 = @as(u32, @truncate(scratch_1.* & 255));
                    scratch_1.* >>= 8;
                    scratch_1.* <<= 8;
                    scratch_1.* |= (@as(u64, src_ptr[0])) << @intCast(56 -% num_bits_2);
                    src_ptr += 1;
                    if (num_bits_2 == 24) {
                        t_2 = @as(u32, @truncate(scratch_1.* >> 32));
                        break;
                    }
                    num_bits_2 +%= 8;
                    scratch_1.* |= @as(u64, num_bits_2);
                }
                continue :sw 1022;
            },
            5 => {
                if (ptrDiffU8(src_end, src_ptr) >= 4) continue :sw 1024 else continue :sw 1026;
            },
            6 => {
                while (true) {
                    if (src_ptr == src_end) {
                        status = Status.suspension_short_read;
                        continue :sw 1010;
                    }
                    const scratch_2: *u64 = &self.buffers.s_decode_zlib.scratch;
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
                continue :sw 1025;
            },
            7 => {
                if (ptrDiffU8(src_end, src_ptr) >= 4) continue :sw 1027 else continue :sw 1029;
            },
            8 => {
                while (true) {
                    if (src_ptr == src_end) {
                        status = Status.suspension_short_read;
                        continue :sw 1010;
                    }
                    const scratch_3: *u64 = &self.buffers.s_decode_zlib.scratch;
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
                continue :sw 1028;
            },
            9 => {
                if (ptrDiffU8(src_end, src_ptr) >= 4) continue :sw 1033 else continue :sw 1035;
            },
            10 => {
                while (true) {
                    if (src_ptr == src_end) {
                        status = Status.suspension_short_read;
                        continue :sw 1010;
                    }
                    const scratch_4: *u64 = &self.buffers.s_decode_zlib.scratch;
                    var num_bits_5: u32 = @as(u32, @truncate(scratch_4.* & 255));
                    scratch_4.* >>= 8;
                    scratch_4.* <<= 8;
                    scratch_4.* |= (@as(u64, src_ptr[0])) << @intCast(56 -% num_bits_5);
                    src_ptr += 1;
                    if (num_bits_5 == 24) {
                        t_5 = @as(u32, @truncate(scratch_4.* >> 32));
                        break;
                    }
                    num_bits_5 +%= 8;
                    scratch_4.* |= @as(u64, num_bits_5);
                }
                continue :sw 1034;
            },
            11 => continue :sw 1002,
            1001 => {
                if (self.state.workbuf_wi != workbuf1) {
                    status = Status.error_not_enough_data;
                    continue :sw 1003;
                }
                if ((self.state.oraat_prev_row_workbuf0 == self.state.oraat_prev_row_workbuf1) and (0 < workbuf.len)) {
                    if (@as(u32, workbuf.ptr[0]) == 4) {
                        workbuf.ptr[0] = 1;
                    }
                }
                continue :sw 1017;
            },
            1002 => {
                if ((self.state.workbuf_wi > workbuf1) or (workbuf1 > workbuf.len)) {
                    status = Status.error_bad_workbuf_length;
                    continue :sw 1003;
                }
                {
                    o_0_v_w = v_w;
                    o_0_iop_v_w = w_ptr;
                    o_0_io0_v_w = w_base;
                    o_0_io1_v_w = w_start;
                    o_0_io2_v_w = w_end;
                    v_w = privIoWriterSet(&u_w, &w_ptr, &w_base, &w_start, &w_end, subsliceIJ(workbuf, self.state.workbuf_wi, workbuf1), self.state.workbuf_hist_pos);
                    {
                        o_1_closed_a_src = src.meta.closed;
                        o_1_io2_a_src = src_end;
                        privIoReaderLimit(&src_end, src_ptr, @as(u64, self.state.chunk_length));
                        {
                            const n: usize = byteDistance(src_end, src.data.ptr);
                            src.meta.closed = src.meta.closed and (src.meta.wi <= n);
                            src.meta.wi = n;
                        }
                        w_mark = byteDistance(w_ptr, w_base);
                        r_mark = byteDistance(src_ptr, src_base);
                        {
                            u_w.meta.wi = byteDistance(w_ptr, u_w.data.ptr);
                            src.meta.ri = byteDistance(src_ptr, src.data.ptr);
                            t_0 = self.buffers.zlib.transformIo(v_w, src, &.{});
                            zlib_status = t_0;
                            w_ptr = u_w.data.ptr + u_w.meta.wi;
                            src_ptr = src.data.ptr + src.meta.ri;
                        }
                        if (!self.state.ignore_checksum) {
                            _ = self.buffers.crc32.updateU32(privIoSince(r_mark, byteDistance(src_ptr, src_base), src_base));
                        }
                        self.state.chunk_length -|= @as(u32, @truncate(privIoCountSince(r_mark, byteDistance(src_ptr, src_base))));
                        w_count = privIoCountSince(w_mark, byteDistance(w_ptr, w_base));
                        self.state.workbuf_wi +|= w_count;
                        self.state.workbuf_hist_pos +|= w_count;
                        src_end = o_1_io2_a_src;
                        src.meta.closed = o_1_closed_a_src;
                        src.meta.wi = byteDistance(src_end, src.data.ptr);
                    }
                    v_w = o_0_v_w.?;
                    w_ptr = o_0_iop_v_w;
                    w_base = o_0_io0_v_w;
                    w_start = o_0_io1_v_w;
                    w_end = o_0_io2_v_w;
                }
                if (zlib_status.isOk()) continue :sw 1004 else continue :sw 1006;
            },
            1003 => {
                src.meta.ri = byteDistance(src_ptr, src.data.ptr);
                return status;
            },
            1004 => {
                if (self.state.chunk_length > 0) {
                    status = Status.error_too_much_data;
                    continue :sw 1003;
                }
                resume_point = 1;
                continue :sw 1;
            },
            1005 => {
                status = Status.suspension_short_read;
                resume_point = 11;
                continue :sw 1010;
            },
            1006 => {
                if (statusReprEql(zlib_status.repr, Status.suspension_short_write.repr)) continue :sw 1011 else continue :sw 1013;
            },
            1007 => {
                {
                    t_1 = peekU32BE(src_ptr);
                    src_ptr += 4;
                }
                continue :sw 1008;
            },
            1008 => {
                checksum_want = t_1;
                if (!self.state.ignore_checksum and (@as(u32, self.state.chunk_type_array[0]) == 73)) {
                    checksum_have = self.buffers.crc32.updateU32(&.{});
                    if (checksum_have != checksum_want) {
                        status = error_bad_checksum;
                        continue :sw 1003;
                    }
                }
                continue :sw 1001;
            },
            1009 => {
                self.buffers.s_decode_zlib.scratch = 0;
                resume_point = 2;
                continue :sw 2;
            },
            1010 => {
                self.state.p_decode_zlib = if (status.isSuspension()) resume_point else 0;
                self.buffers.s_decode_zlib.workbuf1 = workbuf1;
                continue :sw 1003;
            },
            1011 => {
                {
                    if ((1 <= @as(u32, self.state.interlace_pass)) and (@as(u32, self.state.interlace_pass) <= 6)) {
                        continue :sw 1001;
                    } else if (self.state.one_row_at_a_time and ((self.state.row_strip_y +% 1) < self.state.frame_rect_y1)) {
                        continue :sw 1001;
                    }
                    status = Status.error_too_much_data;
                    continue :sw 1003;
                }
                continue :sw 1005;
            },
            1013 => {
                if (!statusReprEql(zlib_status.repr, Status.suspension_short_read.repr)) continue :sw 1014 else continue :sw 1016;
            },
            1014 => {
                {
                    status = zlib_status;
                    if (status.isError()) {
                        continue :sw 1003;
                    } else if (status.isSuspension()) {
                        status = Status.error_cannot_return_a_suspension;
                        continue :sw 1003;
                    }
                    continue :sw 1017;
                }
                continue :sw 1005;
            },
            1016 => {
                if (self.state.chunk_length == 0) continue :sw 1018 else continue :sw 1020;
            },
            1017 => {
                self.state.p_decode_zlib = 0;
                continue :sw 1003;
            },
            1018 => {
                resume_point = 3;
                continue :sw 3;
            },
            1020 => {
                if ((byteDistance(src_end, src_ptr)) > 0) {
                    status = error_internal_error_zlib_decoder_did_not_exhaust_its_input;
                    continue :sw 1003;
                }
                continue :sw 1005;
            },
            1021 => {
                {
                    t_2 = peekU32BE(src_ptr);
                    src_ptr += 4;
                }
                continue :sw 1022;
            },
            1022 => {
                checksum_want = t_2;
                if (!self.state.ignore_checksum and (@as(u32, self.state.chunk_type_array[0]) == 73)) {
                    checksum_have = self.buffers.crc32.updateU32(&.{});
                    if (checksum_have != checksum_want) {
                        status = error_bad_checksum;
                        continue :sw 1003;
                    }
                }
                resume_point = 5;
                continue :sw 5;
            },
            1023 => {
                self.buffers.s_decode_zlib.scratch = 0;
                resume_point = 4;
                continue :sw 4;
            },
            1024 => {
                {
                    t_3 = peekU32BE(src_ptr);
                    src_ptr += 4;
                }
                continue :sw 1025;
            },
            1025 => {
                self.state.chunk_length = t_3;
                resume_point = 7;
                continue :sw 7;
            },
            1026 => {
                self.buffers.s_decode_zlib.scratch = 0;
                resume_point = 6;
                continue :sw 6;
            },
            1027 => {
                {
                    t_4 = peekU32LE(src_ptr);
                    src_ptr += 4;
                }
                continue :sw 1028;
            },
            1028 => {
                self.state.chunk_type = t_4;
                if (@as(u32, self.state.chunk_type_array[0]) == 73) continue :sw 1030 else continue :sw 1032;
            },
            1029 => {
                self.buffers.s_decode_zlib.scratch = 0;
                resume_point = 8;
                continue :sw 8;
            },
            1030 => {
                {
                    if (self.state.chunk_type != 1413563465) {
                        status = error_bad_chunk;
                        continue :sw 1003;
                    }
                    if (!self.state.ignore_checksum) {
                        _ = self.buffers.crc32.initialize(2);
                        _ = self.buffers.crc32.updateU32(@as([*]u8, &self.state.chunk_type_array)[0..4]);
                    }
                }
                continue :sw 1002;
            },
            1032 => {
                if ((self.state.chunk_type != 1413571686) or (self.state.chunk_length < 4)) {
                    status = error_bad_chunk;
                    continue :sw 1003;
                }
                self.state.chunk_length -%= 4;
                resume_point = 9;
                continue :sw 9;
            },
            1033 => {
                {
                    t_5 = peekU32BE(src_ptr);
                    src_ptr += 4;
                }
                continue :sw 1034;
            },
            1034 => {
                seq_num = t_5;
                if (seq_num != self.state.next_animation_seq_num) {
                    status = error_bad_animation_sequence_number;
                    continue :sw 1003;
                } else if (self.state.next_animation_seq_num >= 4294967295) {
                    status = error_unsupported_png_file;
                    continue :sw 1003;
                }
                self.state.next_animation_seq_num +%= 1;
                continue :sw 1002;
            },
            1035 => {
                self.buffers.s_decode_zlib.scratch = 0;
                resume_point = 10;
                continue :sw 10;
            },
            else => unreachable,
        }
    }

    pub fn frameDirtyRect(self: *const Decoder) RectIEU32 {
        if ((self.state.magic != MAGIC_OK) and (self.state.magic != MAGIC_DISABLED)) {
            return RectIEU32{};
        }
        return makeRectIeU32(self.state.frame_rect_x0, self.state.frame_rect_y0, self.state.frame_rect_x1, self.state.frame_rect_y1);
    }

    pub fn numAnimationLoops(self: *const Decoder) u32 {
        if ((self.state.magic != MAGIC_OK) and (self.state.magic != MAGIC_DISABLED)) {
            return 0;
        }
        return self.state.num_animation_loops_value;
    }

    pub fn numDecodedFrameConfigs(self: *const Decoder) u64 {
        if ((self.state.magic != MAGIC_OK) and (self.state.magic != MAGIC_DISABLED)) {
            return 0;
        }
        return @as(u64, self.state.num_decoded_frame_configs_value);
    }

    pub fn numDecodedFrames(self: *const Decoder) u64 {
        if ((self.state.magic != MAGIC_OK) and (self.state.magic != MAGIC_DISABLED)) {
            return 0;
        }
        return @as(u64, self.state.num_decoded_frames_value);
    }

    pub fn restartFrame(self: *Decoder, a_index: u64, io_position: u64) Status {
        if (self.state.magic != MAGIC_OK) {
            return if (self.state.magic == MAGIC_DISABLED) Status.error_disabled_by_previous_error else Status.error_initialize_not_called;
        }
        if (@as(u32, self.state.call_sequence) < 32) {
            return Status.error_bad_call_sequence;
        } else if ((a_index >= (@as(u64, self.state.num_animation_frames_value))) or ((a_index == 0) and (io_position != self.state.first_config_io_position))) {
            return Status.error_bad_argument;
        }
        self.state.call_sequence = 40;
        if (@as(u32, self.state.interlace_pass) >= 1) {
            self.state.interlace_pass = 1;
        }
        self.state.frame_config_io_position = io_position;
        self.state.num_decoded_frame_configs_value = @as(u32, @truncate(a_index));
        self.state.num_decoded_frames_value = self.state.num_decoded_frame_configs_value;
        return Status.ok;
    }

    pub fn workbufLen(self: *const Decoder) RangeIIU64 {
        if ((self.state.magic != MAGIC_OK) and (self.state.magic != MAGIC_DISABLED)) {
            return RangeIIU64{};
        }
        return makeRangeIiU64(self.state.workbuf_length_min_incl, self.state.workbuf_length_max_incl);
    }

    fn filterAndSwizzle(self: *Decoder, dst: *PixelBuffer, workbuf: []u8) Status {
        return self.state.call_filter_and_swizzle(self, dst, workbuf);
    }

    fn filterAndSwizzleDefault(self: *Decoder, dst: *PixelBuffer, arg_workbuf: []u8) Status {
        var workbuf: []u8 = arg_workbuf;
        var dst_pixfmt: PixelFormat = .{};
        var dst_bits_per_pixel: u32 = 0;
        var v_dst_bytes_per_pixel: u64 = 0;
        var dst_bytes_per_row0: u64 = 0;
        var dst_bytes_per_row1: u64 = 0;
        var dst_palette: []u8 = &.{};
        var tab: TableU8 = .{};
        var y: u32 = 0;
        var v_y1: u32 = 0;
        var v_dst: []u8 = &.{};
        var filter: u8 = 0;
        var curr_row: []u8 = &.{};
        var prev_row: []u8 = &.{};
        var oraat_curr_row_workbuf0: u64 = 0;
        var oraat_curr_row_workbuf1: u64 = 0;
        var oraat_prev_row_workbuf0: u64 = 0;
        var oraat_prev_row_workbuf1: u64 = 0;
        dst_pixfmt = dst.pixelFormat();
        dst_bits_per_pixel = dst_pixfmt.bitsPerPixel();
        if ((dst_bits_per_pixel & 7) != 0) {
            return Status.error_unsupported_option;
        }
        v_dst_bytes_per_pixel = @as(u64, dst_bits_per_pixel / 8);
        dst_bytes_per_row0 = (@as(u64, self.state.frame_rect_x0)) *% v_dst_bytes_per_pixel;
        dst_bytes_per_row1 = (@as(u64, self.state.frame_rect_x1)) *% v_dst_bytes_per_pixel;
        dst_palette = dst.paletteOrElse(self.buffers.dst_palette[0..1024]);
        tab = dst.plane(0);
        if (dst_bytes_per_row1 < tab.width) {
            tab = tab.subtableIj(0, 0, @intCast(dst_bytes_per_row1), tab.height);
        }
        if (dst_bytes_per_row0 < tab.width) {
            tab = tab.subtableIj(@intCast(dst_bytes_per_row0), 0, tab.width, tab.height);
        } else {
            tab = tab.subtableIj(0, 0, 0, 0);
        }
        y = self.state.row_strip_y;
        v_y1 = self.state.frame_rect_y1;
        if (self.state.one_row_at_a_time) {
            v_y1 = @as(u32, @min(v_y1, y +% 1));
            oraat_curr_row_workbuf0 = @as(u64, self.state.oraat_curr_row_workbuf0);
            oraat_curr_row_workbuf1 = @as(u64, self.state.oraat_curr_row_workbuf1);
            oraat_prev_row_workbuf0 = @as(u64, self.state.oraat_prev_row_workbuf0);
            oraat_prev_row_workbuf1 = @as(u64, self.state.oraat_prev_row_workbuf1);
            if ((((oraat_curr_row_workbuf0 > oraat_curr_row_workbuf1) or (oraat_curr_row_workbuf1 > workbuf.len)) or (oraat_prev_row_workbuf0 > oraat_prev_row_workbuf1)) or (oraat_prev_row_workbuf1 > workbuf.len)) {
                return error_internal_error_inconsistent_workbuf_length;
            }
            prev_row = subsliceIJ(workbuf, oraat_prev_row_workbuf0, oraat_prev_row_workbuf1);
            workbuf = subsliceIJ(workbuf, oraat_curr_row_workbuf0, oraat_curr_row_workbuf1);
        }
        while (y < v_y1) {
            if (self.state.width != 123666) {}
            v_dst = privTableU8RowU32(tab, y);
            if (1 > workbuf.len) {
                return error_internal_error_inconsistent_workbuf_length;
            }
            filter = workbuf.ptr[0];
            workbuf = subsliceI(workbuf, 1);
            if (self.state.pass_bytes_per_row > workbuf.len) {
                return error_internal_error_inconsistent_workbuf_length;
            }
            curr_row = subsliceJ(workbuf, self.state.pass_bytes_per_row);
            workbuf = subsliceI(workbuf, self.state.pass_bytes_per_row);
            if (@as(u32, filter) == 0) {} else if (@as(u32, filter) == 1) {
                self.filter1(curr_row);
            } else if (@as(u32, filter) == 2) {
                self.filter2(curr_row, prev_row);
            } else if (@as(u32, filter) == 3) {
                self.filter3(curr_row, prev_row);
            } else if (@as(u32, filter) == 4) {
                self.filter4(curr_row, prev_row);
            } else {
                return error_bad_filter;
            }
            _ = self.state.swizzler.swizzleInterleavedFromSlice(v_dst, dst_palette, curr_row);
            prev_row = curr_row;
            y +%= 1;
        }
        self.state.row_strip_y = y;
        return Status.ok;
    }

    fn filterAndSwizzleTricky(self: *Decoder, dst: *PixelBuffer, arg_workbuf: []u8) Status {
        var workbuf: []u8 = arg_workbuf;
        var dst_pixfmt: PixelFormat = .{};
        var dst_bits_per_pixel: u32 = 0;
        var v_dst_bytes_per_pixel: u64 = 0;
        var dst_bytes_per_row1: u64 = 0;
        var dst_palette: []u8 = &.{};
        var tab: TableU8 = .{};
        var src_bytes_per_pixel: u64 = 0;
        var v_x: u32 = 0;
        var y: u32 = 0;
        var v_y1: u32 = 0;
        var i: u64 = 0;
        var v_dst: []u8 = &.{};
        var filter: u8 = 0;
        var v_s: []u8 = &.{};
        var curr_row: []u8 = &.{};
        var prev_row: []u8 = &.{};
        var oraat_curr_row_workbuf0: u64 = 0;
        var oraat_curr_row_workbuf1: u64 = 0;
        var oraat_prev_row_workbuf0: u64 = 0;
        var oraat_prev_row_workbuf1: u64 = 0;
        var bits_unpacked: [8]u8 = @splat(0);
        var bits_packed: u8 = 0;
        var packs_remaining: u8 = 0;
        var multiplier: u8 = 0;
        var shift: u8 = 0;
        dst_pixfmt = dst.pixelFormat();
        dst_bits_per_pixel = dst_pixfmt.bitsPerPixel();
        if ((dst_bits_per_pixel & 7) != 0) {
            return Status.error_unsupported_option;
        }
        v_dst_bytes_per_pixel = @as(u64, dst_bits_per_pixel / 8);
        dst_bytes_per_row1 = (@as(u64, self.state.frame_rect_x1)) *% v_dst_bytes_per_pixel;
        dst_palette = dst.paletteOrElse(self.buffers.dst_palette[0..1024]);
        tab = dst.plane(0);
        src_bytes_per_pixel = 1;
        if (@as(u32, self.state.depth) >= 8) {
            src_bytes_per_pixel = (@as(u64, NUM_CHANNELS[@intCast(self.state.color_type)])) *% (@as(u64, @as(u8, @bitCast(@as(i8, @truncate(@as(i32, self.state.depth) >> 3))))));
        }
        y = self.state.row_strip_y;
        v_y1 = self.state.frame_rect_y1;
        if (self.state.one_row_at_a_time) {
            v_y1 = @as(u32, @min(v_y1, y +% 1));
            oraat_curr_row_workbuf0 = @as(u64, self.state.oraat_curr_row_workbuf0);
            oraat_curr_row_workbuf1 = @as(u64, self.state.oraat_curr_row_workbuf1);
            oraat_prev_row_workbuf0 = @as(u64, self.state.oraat_prev_row_workbuf0);
            oraat_prev_row_workbuf1 = @as(u64, self.state.oraat_prev_row_workbuf1);
            if ((((oraat_curr_row_workbuf0 > oraat_curr_row_workbuf1) or (oraat_curr_row_workbuf1 > workbuf.len)) or (oraat_prev_row_workbuf0 > oraat_prev_row_workbuf1)) or (oraat_prev_row_workbuf1 > workbuf.len)) {
                return error_internal_error_inconsistent_workbuf_length;
            }
            prev_row = subsliceIJ(workbuf, oraat_prev_row_workbuf0, oraat_prev_row_workbuf1);
            workbuf = subsliceIJ(workbuf, oraat_curr_row_workbuf0, oraat_curr_row_workbuf1);
        }
        if (self.state.width != 123999) {}
        while (y < v_y1) {
            v_dst = privTableU8RowU32(tab, y);
            if (dst_bytes_per_row1 < v_dst.len) {
                v_dst = subsliceJ(v_dst, dst_bytes_per_row1);
            }
            if (1 > workbuf.len) {
                return error_internal_error_inconsistent_workbuf_length;
            }
            filter = workbuf.ptr[0];
            workbuf = subsliceI(workbuf, 1);
            if (self.state.pass_bytes_per_row > workbuf.len) {
                return error_internal_error_inconsistent_workbuf_length;
            }
            curr_row = subsliceJ(workbuf, self.state.pass_bytes_per_row);
            workbuf = subsliceI(workbuf, self.state.pass_bytes_per_row);
            if (@as(u32, filter) == 0) {} else if (@as(u32, filter) == 1) {
                self.filter1(curr_row);
            } else if (@as(u32, filter) == 2) {
                self.filter2(curr_row, prev_row);
            } else if (@as(u32, filter) == 3) {
                self.filter3(curr_row, prev_row);
            } else if (@as(u32, filter) == 4) {
                self.filter4(curr_row, prev_row);
            } else {
                return error_bad_filter;
            }
            v_s = curr_row;
            if (@as(u32, self.state.chunk_type_array[0]) == 73) {
                v_x = @as(u32, INTERLACING[@intCast(self.state.interlace_pass)][2]);
            } else {
                v_x = self.state.frame_rect_x0;
            }
            if (@as(u32, self.state.depth) == 8) {
                while (v_x < self.state.frame_rect_x1) {
                    i = (@as(u64, v_x)) *% v_dst_bytes_per_pixel;
                    if (i <= v_dst.len) {
                        if ((@as(u32, @truncate(self.state.remap_transparency))) != 0) {
                            if (@as(u32, self.state.color_type) == 0) {
                                if (1 <= v_s.len) {
                                    bits_unpacked[0] = v_s.ptr[0];
                                    bits_unpacked[1] = v_s.ptr[0];
                                    bits_unpacked[2] = v_s.ptr[0];
                                    bits_unpacked[3] = 255;
                                    v_s = subsliceI(v_s, 1);
                                    if ((@as(u32, @truncate(self.state.remap_transparency))) == ((((@as(u32, bits_unpacked[0])) | ((@as(u32, bits_unpacked[1])) << 8)) | ((@as(u32, bits_unpacked[2])) << 16)) | ((@as(u32, bits_unpacked[3])) << 24))) {
                                        bits_unpacked[0] = 0;
                                        bits_unpacked[1] = 0;
                                        bits_unpacked[2] = 0;
                                        bits_unpacked[3] = 0;
                                    }
                                    _ = self.state.swizzler.swizzleInterleavedFromSlice(subsliceI(v_dst, i), dst_palette, @as([*]u8, &bits_unpacked)[0..4]);
                                }
                            } else {
                                if (3 <= v_s.len) {
                                    bits_unpacked[0] = v_s.ptr[2];
                                    bits_unpacked[1] = v_s.ptr[1];
                                    bits_unpacked[2] = v_s.ptr[0];
                                    bits_unpacked[3] = 255;
                                    v_s = subsliceI(v_s, 3);
                                    if ((@as(u32, @truncate(self.state.remap_transparency))) == ((((@as(u32, bits_unpacked[0])) | ((@as(u32, bits_unpacked[1])) << 8)) | ((@as(u32, bits_unpacked[2])) << 16)) | ((@as(u32, bits_unpacked[3])) << 24))) {
                                        bits_unpacked[0] = 0;
                                        bits_unpacked[1] = 0;
                                        bits_unpacked[2] = 0;
                                        bits_unpacked[3] = 0;
                                    }
                                    _ = self.state.swizzler.swizzleInterleavedFromSlice(subsliceI(v_dst, i), dst_palette, @as([*]u8, &bits_unpacked)[0..4]);
                                }
                            }
                        } else if (src_bytes_per_pixel <= v_s.len) {
                            _ = self.state.swizzler.swizzleInterleavedFromSlice(subsliceI(v_dst, i), dst_palette, subsliceJ(v_s, src_bytes_per_pixel));
                            v_s = subsliceI(v_s, src_bytes_per_pixel);
                        }
                    }
                    v_x +%= @as(u32, 1) << @intCast(@as(i32, INTERLACING[@intCast(self.state.interlace_pass)][0]));
                }
            } else if (@as(u32, self.state.depth) < 8) {
                multiplier = 1;
                if (@as(u32, self.state.color_type) == 0) {
                    multiplier = LOW_BIT_DEPTH_MULTIPLIERS[@intCast(self.state.depth)];
                }
                shift = @as(u8, @truncate(@as(u32, @as(u8, @truncate(8 -% @as(u32, self.state.depth)))) & 7));
                packs_remaining = 0;
                while (v_x < self.state.frame_rect_x1) {
                    i = (@as(u64, v_x)) *% v_dst_bytes_per_pixel;
                    if (i <= v_dst.len) {
                        if ((@as(u32, packs_remaining) == 0) and (1 <= v_s.len)) {
                            packs_remaining = LOW_BIT_DEPTH_NUM_PACKS[@intCast(self.state.depth)];
                            bits_packed = v_s.ptr[0];
                            v_s = subsliceI(v_s, 1);
                        }
                        bits_unpacked[0] = @as(u8, @bitCast(@as(i8, @truncate(@as(i32, @as(u8, @bitCast(@as(i8, @truncate(@as(i32, bits_packed) >> @intCast(@as(i32, shift))))))) * @as(i32, multiplier)))));
                        bits_packed = @as(u8, @bitCast(@as(i8, @truncate(@as(i32, bits_packed) << @intCast(@as(i32, self.state.depth))))));
                        packs_remaining = @as(u8, @truncate(@as(u32, packs_remaining) -% 1));
                        if ((@as(u32, @truncate(self.state.remap_transparency))) != 0) {
                            bits_unpacked[1] = bits_unpacked[0];
                            bits_unpacked[2] = bits_unpacked[0];
                            bits_unpacked[3] = 255;
                            if ((@as(u32, @truncate(self.state.remap_transparency))) == ((((@as(u32, bits_unpacked[0])) | ((@as(u32, bits_unpacked[1])) << 8)) | ((@as(u32, bits_unpacked[2])) << 16)) | ((@as(u32, bits_unpacked[3])) << 24))) {
                                bits_unpacked[0] = 0;
                                bits_unpacked[1] = 0;
                                bits_unpacked[2] = 0;
                                bits_unpacked[3] = 0;
                            }
                            _ = self.state.swizzler.swizzleInterleavedFromSlice(subsliceI(v_dst, i), dst_palette, @as([*]u8, &bits_unpacked)[0..4]);
                        } else {
                            _ = self.state.swizzler.swizzleInterleavedFromSlice(subsliceI(v_dst, i), dst_palette, @as([*]u8, &bits_unpacked)[0..1]);
                        }
                    }
                    v_x +%= @as(u32, 1) << @intCast(@as(i32, INTERLACING[@intCast(self.state.interlace_pass)][0]));
                }
            } else {
                while (v_x < self.state.frame_rect_x1) {
                    i = (@as(u64, v_x)) *% v_dst_bytes_per_pixel;
                    if (i <= v_dst.len) {
                        if (@as(u32, self.state.color_type) == 0) {
                            if (2 <= v_s.len) {
                                bits_unpacked[0] = v_s.ptr[1];
                                bits_unpacked[1] = v_s.ptr[0];
                                bits_unpacked[2] = v_s.ptr[1];
                                bits_unpacked[3] = v_s.ptr[0];
                                bits_unpacked[4] = v_s.ptr[1];
                                bits_unpacked[5] = v_s.ptr[0];
                                bits_unpacked[6] = 255;
                                bits_unpacked[7] = 255;
                                v_s = subsliceI(v_s, 2);
                                if (self.state.remap_transparency == ((((((((@as(u64, bits_unpacked[0])) | ((@as(u64, bits_unpacked[1])) << 8)) | ((@as(u64, bits_unpacked[2])) << 16)) | ((@as(u64, bits_unpacked[3])) << 24)) | ((@as(u64, bits_unpacked[4])) << 32)) | ((@as(u64, bits_unpacked[5])) << 40)) | ((@as(u64, bits_unpacked[6])) << 48)) | ((@as(u64, bits_unpacked[7])) << 56))) {
                                    bits_unpacked[0] = 0;
                                    bits_unpacked[1] = 0;
                                    bits_unpacked[2] = 0;
                                    bits_unpacked[3] = 0;
                                    bits_unpacked[4] = 0;
                                    bits_unpacked[5] = 0;
                                    bits_unpacked[6] = 0;
                                    bits_unpacked[7] = 0;
                                }
                            }
                        } else if (@as(u32, self.state.color_type) == 2) {
                            if (6 <= v_s.len) {
                                bits_unpacked[0] = v_s.ptr[5];
                                bits_unpacked[1] = v_s.ptr[4];
                                bits_unpacked[2] = v_s.ptr[3];
                                bits_unpacked[3] = v_s.ptr[2];
                                bits_unpacked[4] = v_s.ptr[1];
                                bits_unpacked[5] = v_s.ptr[0];
                                bits_unpacked[6] = 255;
                                bits_unpacked[7] = 255;
                                v_s = subsliceI(v_s, 6);
                                if (self.state.remap_transparency == ((((((((@as(u64, bits_unpacked[0])) | ((@as(u64, bits_unpacked[1])) << 8)) | ((@as(u64, bits_unpacked[2])) << 16)) | ((@as(u64, bits_unpacked[3])) << 24)) | ((@as(u64, bits_unpacked[4])) << 32)) | ((@as(u64, bits_unpacked[5])) << 40)) | ((@as(u64, bits_unpacked[6])) << 48)) | ((@as(u64, bits_unpacked[7])) << 56))) {
                                    bits_unpacked[0] = 0;
                                    bits_unpacked[1] = 0;
                                    bits_unpacked[2] = 0;
                                    bits_unpacked[3] = 0;
                                    bits_unpacked[4] = 0;
                                    bits_unpacked[5] = 0;
                                    bits_unpacked[6] = 0;
                                    bits_unpacked[7] = 0;
                                }
                            }
                        } else if (@as(u32, self.state.color_type) == 4) {
                            if (4 <= v_s.len) {
                                bits_unpacked[0] = v_s.ptr[1];
                                bits_unpacked[1] = v_s.ptr[0];
                                bits_unpacked[2] = v_s.ptr[1];
                                bits_unpacked[3] = v_s.ptr[0];
                                bits_unpacked[4] = v_s.ptr[1];
                                bits_unpacked[5] = v_s.ptr[0];
                                bits_unpacked[6] = v_s.ptr[3];
                                bits_unpacked[7] = v_s.ptr[2];
                                v_s = subsliceI(v_s, 4);
                            }
                        } else {
                            if (8 <= v_s.len) {
                                bits_unpacked[0] = v_s.ptr[5];
                                bits_unpacked[1] = v_s.ptr[4];
                                bits_unpacked[2] = v_s.ptr[3];
                                bits_unpacked[3] = v_s.ptr[2];
                                bits_unpacked[4] = v_s.ptr[1];
                                bits_unpacked[5] = v_s.ptr[0];
                                bits_unpacked[6] = v_s.ptr[7];
                                bits_unpacked[7] = v_s.ptr[6];
                                v_s = subsliceI(v_s, 8);
                            }
                        }
                        _ = self.state.swizzler.swizzleInterleavedFromSlice(subsliceI(v_dst, i), dst_palette, @as([*]u8, &bits_unpacked)[0..8]);
                    }
                    v_x +%= @as(u32, 1) << @intCast(@as(i32, INTERLACING[@intCast(self.state.interlace_pass)][0]));
                }
            }
            prev_row = curr_row;
            y +%= @as(u32, 1) << @intCast(@as(i32, INTERLACING[@intCast(self.state.interlace_pass)][3]));
        }
        self.state.row_strip_y = y;
        return Status.ok;
    }
};
