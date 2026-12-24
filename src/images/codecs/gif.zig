// Copyright 2017 The Wuffs Authors. SPDX-License-Identifier: Apache-2.0 OR MIT

const std = @import("std");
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
const low_bits_mask__u32 = base.low_bits_mask__u32;
const makePixelFormat = base.makePixelFormat;
const makeRangeIiU64 = base.makeRangeIiU64;
const makeRectIeU32 = base.makeRectIeU32;
const peekU16LE = base.peekU16LE;
const peekU24BE = base.peekU24BE;
const peekU32LE = base.peekU32LE;
const peekU48LE = base.peekU48LE;
const peekU8 = base.peekU8;
const privIoCountSince = base.privIoCountSince;
const privIoReaderLimitedCopyU32ToSlice = base.privIoReaderLimitedCopyU32ToSlice;
const privIoReaderSet = base.privIoReaderSet;
const privSliceU8CopyFromSlice = base.privSliceU8CopyFromSlice;
const privTableU8RowU32 = base.privTableU8RowU32;
const ptrDiffU8 = base.ptrDiffU8;
const statusReprEql = base.statusReprEql;
const subsliceI = base.subsliceI;
const subsliceIJ = base.subsliceIJ;
const subsliceJ = base.subsliceJ;

pub const error_bad_lzw_code: Status = .{ .repr = "#gif: bad LZW code" };
pub const error_bad_extension_label: Status = .{ .repr = "#gif: bad extension label" };
pub const error_bad_frame_size: Status = .{ .repr = "#gif: bad frame size" };
pub const error_bad_graphic_control: Status = .{ .repr = "#gif: bad graphic control" };
pub const error_bad_header: Status = .{ .repr = "#gif: bad header" };
pub const error_bad_literal_width: Status = .{ .repr = "#gif: bad literal width" };
pub const error_bad_palette: Status = .{ .repr = "#gif: bad palette" };
pub const error_truncated_input: Status = .{ .repr = "#gif: truncated input" };
pub const error_internal_error_inconsistent_i_o: Status = .{ .repr = "#gif: internal error: inconsistent I/O" };
pub const DECODER_WORKBUF_LEN_MAX_INCL_WORST_CASE = 0;
pub const QUIRK_DELAY_NUM_DECODED_FRAMES = 983928832;
pub const QUIRK_FIRST_FRAME_LOCAL_PALETTE_MEANS_BLACK_BACKGROUND = 983928833;
pub const QUIRK_HONOR_BACKGROUND_COLOR = 983928834;
pub const QUIRK_IGNORE_TOO_MUCH_PIXEL_DATA = 983928835;
pub const QUIRK_IMAGE_BOUNDS_ARE_STRICT = 983928836;
pub const QUIRK_REJECT_EMPTY_FRAME = 983928837;
pub const QUIRK_REJECT_EMPTY_PALETTE = 983928838;
pub const QUIRKS_BASE = 983928832;
pub const QUIRKS_COUNT = 7;
const INTERLACE_START: [5]u32 = .{ 4294967295, 1, 2, 4, 0 };
const INTERLACE_DELTA: [5]u8 = .{ 1, 2, 4, 8, 8 };
const INTERLACE_COUNT: [5]u8 = .{ 0, 1, 2, 4, 8 };
const ANIMEXTS1DOT0: [11]u8 = .{ 65, 78, 73, 77, 69, 88, 84, 83, 49, 46, 48 };
const NETSCAPE2DOT0: [11]u8 = .{ 78, 69, 84, 83, 67, 65, 80, 69, 50, 46, 48 };
const ICCRGBG1012: [11]u8 = .{ 73, 67, 67, 82, 71, 66, 71, 49, 48, 49, 50 };
const XMPDATAXMP: [11]u8 = .{ 88, 77, 80, 32, 68, 97, 116, 97, 88, 77, 80 };

pub const Decoder = struct {
    state: struct {
        magic: u32 = 0,
        active_coroutine: u32 = 0,
        width: u32 = 0,
        height: u32 = 0,
        call_sequence: u8 = 0,
        report_metadata_iccp: bool = false,
        report_metadata_xmp: bool = false,
        metadata_fourcc: u32 = 0,
        metadata_io_position: u64 = 0,
        quirks: [7]bool = std.mem.zeroes([7]bool),
        delayed_num_decoded_frames: bool = false,
        seen_header: bool = false,
        ignored_but_affects_benchmarks: bool = false,
        has_global_palette: bool = false,
        interlace: u8 = 0,
        seen_num_animation_loops_value: bool = false,
        num_animation_loops_value: u32 = 0,
        background_color_u32_argb_premul: u32 = 0,
        black_color_u32_argb_premul: u32 = 0,
        gc_has_transparent_index: bool = false,
        gc_transparent_index: u8 = 0,
        gc_disposal: u8 = 0,
        gc_duration: u64 = 0,
        frame_config_io_position: u64 = 0,
        num_decoded_frame_configs_value: u64 = 0,
        num_decoded_frames_value: u64 = 0,
        frame_rect_x0: u32 = 0,
        frame_rect_y0: u32 = 0,
        frame_rect_x1: u32 = 0,
        frame_rect_y1: u32 = 0,
        dst_x: u32 = 0,
        dst_y: u32 = 0,
        dirty_max_excl_y: u32 = 0,
        compressed_ri: u64 = 0,
        compressed_wi: u64 = 0,
        swizzler: PixelSwizzler = .{},
        lzw_pending_literal_width_plus_one: u32 = 0,
        lzw_literal_width: u32 = 0,
        lzw_clear_code: u32 = 0,
        lzw_end_code: u32 = 0,
        lzw_save_code: u32 = 0,
        lzw_prev_code: u32 = 0,
        lzw_width: u32 = 0,
        lzw_bits: u32 = 0,
        lzw_n_bits: u32 = 0,
        lzw_output_ri: u32 = 0,
        lzw_output_wi: u32 = 0,
        lzw_read_from_return_value: u32 = 0,
        lzw_prefixes: [4096]u16 = @splat(0),
        p_decode_image_config: u32 = 0,
        p_do_decode_image_config: u32 = 0,
        p_tell_me_more: u32 = 0,
        p_do_tell_me_more: u32 = 0,
        p_decode_frame_config: u32 = 0,
        p_do_decode_frame_config: u32 = 0,
        p_skip_frame: u32 = 0,
        p_decode_frame: u32 = 0,
        p_do_decode_frame: u32 = 0,
        p_decode_up_to_id_part1: u32 = 0,
        p_decode_header: u32 = 0,
        p_decode_lsd: u32 = 0,
        p_decode_extension: u32 = 0,
        p_skip_blocks: u32 = 0,
        p_decode_ae: u32 = 0,
        p_decode_gc: u32 = 0,
        p_decode_id_part0: u32 = 0,
        p_decode_id_part1: u32 = 0,
        p_decode_id_part2: u32 = 0,
    } = .{},
    buffers: struct {
        compressed: [4096]u8 = @splat(0),
        palettes: [2][1024]u8 = @splat(@splat(0)),
        dst_palette: [1024]u8 = @splat(0),
        lzw_suffixes: [4096][8]u8 = @splat(@splat(0)),
        lzw_lm1s: [4096]u16 = @splat(0),
        lzw_output: [8199]u8 = @splat(0),
        s_do_decode_frame_config: struct {
            background_color: u32 = 0,
        } = .{},
        s_skip_frame: struct {
            scratch: u64 = 0,
        } = .{},
        s_decode_header: struct {
            scratch: u64 = 0,
        } = .{},
        s_decode_lsd: struct {
            flags: u8 = 0,
            background_color_index: u8 = 0,
            num_palette_entries: u32 = 0,
            i: u32 = 0,
            scratch: u64 = 0,
        } = .{},
        s_skip_blocks: struct {
            scratch: u64 = 0,
        } = .{},
        s_decode_ae: struct {
            block_size: u8 = 0,
            is_animexts: bool = false,
            is_netscape: bool = false,
            is_iccp: bool = false,
            is_xmp: bool = false,
            scratch: u64 = 0,
        } = .{},
        s_decode_gc: struct {
            scratch: u64 = 0,
        } = .{},
        s_decode_id_part0: struct {
            scratch: u64 = 0,
        } = .{},
        s_decode_id_part1: struct {
            which_palette: u8 = 0,
            num_palette_entries: u32 = 0,
            i: u32 = 0,
            scratch: u64 = 0,
        } = .{},
        s_decode_id_part2: struct {
            block_size: u64 = 0,
            need_block_size: bool = false,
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
        if ((self.state.magic != MAGIC_OK) and (self.state.magic != MAGIC_DISABLED)) {
            return 0;
        }
        var v_key: u32 = 0;
        if (key >= 983928832) {
            v_key = key -% 983928832;
            if (v_key < 7) {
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
        if ((@as(u32, self.state.call_sequence) == 0) and (key >= 983928832)) {
            key -%= 983928832;
            if (key < 7) {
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
        var status: Status = Status.ok;
        var ffio: bool = false;
        var resume_point: u32 = self.state.p_do_decode_image_config;
        sw: switch (resume_point) {
            0 => {
                if (@as(u32, self.state.call_sequence) != 0) continue :sw 1001 else continue :sw 1003;
            },
            1 => {
                status = self.decodeHeader(src);
                if (!status.isOk()) {
                    continue :sw 1007;
                }
                resume_point = 2;
                continue :sw 2;
            },
            2 => {
                status = self.decodeLsd(src);
                if (!status.isOk()) {
                    continue :sw 1007;
                }
                self.state.seen_header = true;
                continue :sw 1002;
            },
            3 => {
                status = self.decodeUpToIdPart1(src);
                if (!status.isOk()) {
                    continue :sw 1007;
                }
                ffio = !self.state.gc_has_transparent_index;
                if (!self.state.quirks[2]) {
                    ffio = (((ffio and (self.state.frame_rect_x0 == 0)) and (self.state.frame_rect_y0 == 0)) and (self.state.frame_rect_x1 == self.state.width)) and (self.state.frame_rect_y1 == self.state.height);
                } else if (ffio) {
                    self.state.black_color_u32_argb_premul = 4278190080;
                }
                if (self.state.background_color_u32_argb_premul == 77) {
                    self.state.background_color_u32_argb_premul = self.state.black_color_u32_argb_premul;
                }
                if (dst != null) {
                    dst.?.set(2198077448, 0, self.state.width, self.state.height, self.state.frame_config_io_position, ffio);
                }
                if (@as(u32, self.state.call_sequence) == 0) {
                    self.state.call_sequence = 32;
                }
                self.state.p_do_decode_image_config = 0;
                continue :sw 1004;
            },
            1001 => {
                {
                    status = Status.error_bad_call_sequence;
                    continue :sw 1004;
                }
                continue :sw 1002;
            },
            1002 => {
                resume_point = 3;
                continue :sw 3;
            },
            1003 => {
                if (!self.state.seen_header) continue :sw 1005 else continue :sw 1002;
            },
            1004 => return status,
            1005 => {
                resume_point = 1;
                continue :sw 1;
            },
            1007 => {
                self.state.p_do_decode_image_config = if (status.isSuspension()) resume_point else 0;
                continue :sw 1004;
            },
            else => unreachable,
        }
    }

    pub fn setReportMetadata(self: *Decoder, fourcc: u32, report: bool) void {
        if (self.state.magic != MAGIC_OK) {
            return;
        }
        if (fourcc == 1229144912) {
            self.state.report_metadata_iccp = report;
        } else if (fourcc == 1481461792) {
            self.state.report_metadata_xmp = report;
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
        if ((self.state.active_coroutine != 0) and (self.state.active_coroutine != 2)) {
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
                self.state.p_tell_me_more = 0;
                continue :sw 1003;
            },
            else => unreachable,
        }
    }

    fn doTellMeMore(self: *Decoder, dst: ?*IoBuffer, minfo: ?*MoreInformation, src: ?*IoBuffer) Status {
        _ = dst;
        var status: Status = Status.ok;
        var chunk_length: u64 = 0;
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
                continue :sw 1005;
            },
            1, 2 => continue :sw 1005,
            3 => continue :sw 1005,
            1001 => {
                if (src != null) {
                    src.?.meta.ri = byteDistance(src_ptr, src.?.data.ptr);
                }
                return status;
            },
            1002 => {
                if (minfo != null) {
                    minfo.?.set(3, self.state.metadata_fourcc, 0, self.state.metadata_io_position, self.state.metadata_io_position);
                }
                self.state.call_sequence &= 239;
                self.state.metadata_fourcc = 0;
                self.state.metadata_io_position = 0;
                status = Status.ok;
                continue :sw 1008;
            },
            1004 => {
                chunk_length = @as(u64, peekU8(src_ptr));
                if (chunk_length <= 0) {
                    src_ptr += 1;
                    continue :sw 1002;
                }
                if (self.state.metadata_fourcc == 1481461792) {
                    chunk_length +%= 1;
                } else {
                    src_ptr += 1;
                }
                self.state.metadata_io_position = ((if (src != null) src.?.meta.pos else 0) +| (byteDistance(src_ptr, src_base))) +| chunk_length;
                if (minfo != null) {
                    minfo.?.set(3, self.state.metadata_fourcc, 0, (if (src != null) src.?.meta.pos else 0) +| (byteDistance(src_ptr, src_base)), self.state.metadata_io_position);
                }
                status = Status.suspension_even_more_information;
                resume_point = 3;
                continue :sw 1009;
            },
            1005 => {
                if (((if (src != null) src.?.meta.pos else 0) +| (byteDistance(src_ptr, src_base))) != self.state.metadata_io_position) continue :sw 1006 else continue :sw 1007;
            },
            1006 => {
                if (minfo != null) {
                    minfo.?.set(2, 0, self.state.metadata_io_position, 0, 0);
                }
                status = Status.suspension_mispositioned_read;
                resume_point = 1;
                continue :sw 1009;
            },
            1007 => {
                if (src_end == src_ptr) continue :sw 1010 else continue :sw 1004;
            },
            1008 => {
                self.state.p_do_tell_me_more = 0;
                continue :sw 1001;
            },
            1009 => {
                self.state.p_do_tell_me_more = if (status.isSuspension()) resume_point else 0;
                continue :sw 1001;
            },
            1010 => {
                if (minfo != null) {
                    minfo.?.set(0, 0, 0, 0, 0);
                }
                status = Status.suspension_short_read;
                resume_point = 2;
                continue :sw 1009;
            },
            else => unreachable,
        }
    }

    pub fn numAnimationLoops(self: *const Decoder) u32 {
        if ((self.state.magic != MAGIC_OK) and (self.state.magic != MAGIC_DISABLED)) {
            return 0;
        }
        if (self.state.seen_num_animation_loops_value) {
            return self.state.num_animation_loops_value;
        }
        if (self.state.num_decoded_frame_configs_value > 1) {
            return 1;
        }
        return 0;
    }

    pub fn numDecodedFrameConfigs(self: *const Decoder) u64 {
        if ((self.state.magic != MAGIC_OK) and (self.state.magic != MAGIC_DISABLED)) {
            return 0;
        }
        return self.state.num_decoded_frame_configs_value;
    }

    pub fn numDecodedFrames(self: *const Decoder) u64 {
        if ((self.state.magic != MAGIC_OK) and (self.state.magic != MAGIC_DISABLED)) {
            return 0;
        }
        return self.state.num_decoded_frames_value;
    }

    pub fn frameDirtyRect(self: *const Decoder) RectIEU32 {
        if ((self.state.magic != MAGIC_OK) and (self.state.magic != MAGIC_DISABLED)) {
            return RectIEU32{};
        }
        return makeRectIeU32(@as(u32, @min(self.state.frame_rect_x0, self.state.width)), @as(u32, @min(self.state.frame_rect_y0, self.state.height)), @as(u32, @min(self.state.frame_rect_x1, self.state.width)), @as(u32, @min(self.state.dirty_max_excl_y, self.state.height)));
    }

    pub fn workbufLen(self: *const Decoder) RangeIIU64 {
        if ((self.state.magic != MAGIC_OK) and (self.state.magic != MAGIC_DISABLED)) {
            return RangeIIU64{};
        }
        return makeRangeIiU64(0, 0);
    }

    pub fn restartFrame(self: *Decoder, a_index: u64, io_position: u64) Status {
        if (self.state.magic != MAGIC_OK) {
            return if (self.state.magic == MAGIC_DISABLED) Status.error_disabled_by_previous_error else Status.error_initialize_not_called;
        }
        if (@as(u32, self.state.call_sequence) < 32) {
            return Status.error_bad_call_sequence;
        } else if (io_position == 0) {
            return Status.error_bad_argument;
        }
        self.state.delayed_num_decoded_frames = false;
        self.state.frame_config_io_position = io_position;
        self.state.num_decoded_frame_configs_value = a_index;
        self.state.num_decoded_frames_value = a_index;
        self.resetGc();
        self.state.call_sequence = 40;
        return Status.ok;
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
        var status: Status = Status.ok;
        var background_color: u32 = 0;
        var flags: u8 = 0;
        var src_ptr: [*]const u8 = emptyConstPtr(u8);
        var src_base: [*]const u8 = emptyConstPtr(u8);
        var src_start: [*]const u8 = emptyConstPtr(u8);
        var src_end: [*]const u8 = emptyConstPtr(u8);
        src_base = src.data.ptr;
        src_start = src_base + src.meta.ri;
        src_ptr = src_start;
        src_end = src_base + src.meta.wi;
        var resume_point: u32 = self.state.p_do_decode_frame_config;
        if (resume_point != 0) {
            background_color = self.buffers.s_do_decode_frame_config.background_color;
        }
        sw: switch (resume_point) {
            0 => {
                self.state.dirty_max_excl_y = 0;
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
                if (@as(u32, self.state.call_sequence) >= 96) {
                    status = Status.note_end_of_data;
                    continue :sw 1018;
                }
                continue :sw 1002;
            },
            3 => {
                status = self.decodeUpToIdPart1(src);
                src_ptr = src.data.ptr + src.meta.ri;
                if (!status.isOk()) {
                    continue :sw 1011;
                }
                if (@as(u32, self.state.call_sequence) >= 96) {
                    status = Status.note_end_of_data;
                    continue :sw 1018;
                }
                continue :sw 1020;
            },
            4 => continue :sw 1026,
            1001 => {
                {
                    status = Status.error_bad_call_sequence;
                    continue :sw 1004;
                }
                continue :sw 1002;
            },
            1002 => {
                if ((self.state.num_decoded_frame_configs_value > 0) or (@as(u32, self.state.call_sequence) == 40)) continue :sw 1019 else continue :sw 1020;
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
                self.buffers.s_do_decode_frame_config.background_color = background_color;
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
                src.meta.ri = byteDistance(src_ptr, src.data.ptr);
                resume_point = 3;
                continue :sw 3;
            },
            1020 => {
                background_color = self.state.black_color_u32_argb_premul;
                if (!self.state.gc_has_transparent_index) continue :sw 1021 else continue :sw 1022;
            },
            1021 => {
                background_color = self.state.background_color_u32_argb_premul;
                if (self.state.quirks[1] and (self.state.num_decoded_frame_configs_value == 0)) continue :sw 1026 else continue :sw 1022;
            },
            1022 => {
                if (dst != null) {
                    dst.?.set(makeRectIeU32(@as(u32, @min(self.state.frame_rect_x0, self.state.width)), @as(u32, @min(self.state.frame_rect_y0, self.state.height)), @as(u32, @min(self.state.frame_rect_x1, self.state.width)), @as(u32, @min(self.state.frame_rect_y1, self.state.height))), @as(Flicks, @bitCast(self.state.gc_duration)), self.state.num_decoded_frame_configs_value, self.state.frame_config_io_position, self.state.gc_disposal, !self.state.gc_has_transparent_index, false, background_color);
                }
                self.state.num_decoded_frame_configs_value +|= 1;
                self.state.call_sequence = 64;
                continue :sw 1018;
            },
            1025 => {
                flags = peekU8(src_ptr);
                if (@as(u32, @as(u8, @truncate(@as(u32, flags) & 128))) != 0) {
                    background_color = self.state.black_color_u32_argb_premul;
                }
                continue :sw 1022;
            },
            1026 => {
                if (src_end == src_ptr) continue :sw 1027 else continue :sw 1025;
            },
            1027 => {
                status = Status.suspension_short_read;
                resume_point = 4;
                continue :sw 1011;
            },
            else => unreachable,
        }
    }

    fn skipFrame(self: *Decoder, src: *IoBuffer) Status {
        var t_0: u8 = 0;
        var t_1: u8 = 0;
        var status: Status = Status.ok;
        var flags: u8 = 0;
        var lw: u8 = 0;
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
                flags = t_0;
                if (@as(u32, @as(u8, @truncate(@as(u32, flags) & 128))) != 0) continue :sw 1002 else continue :sw 1003;
            },
            2 => {
                if (self.buffers.s_skip_frame.scratch > (byteDistance(src_end, src_ptr))) {
                    self.buffers.s_skip_frame.scratch -%= byteDistance(src_end, src_ptr);
                    src_ptr = src_end;
                    status = Status.suspension_short_read;
                    continue :sw 1001;
                }
                src_ptr += @as(usize, @intCast(self.buffers.s_skip_frame.scratch));
                continue :sw 1003;
            },
            3 => {
                if (src_ptr == src_end) {
                    status = Status.suspension_short_read;
                    continue :sw 1001;
                }
                t_1 = src_ptr[0];
                src_ptr += 1;
                lw = t_1;
                if (@as(u32, lw) > 8) {
                    status = error_bad_literal_width;
                    continue :sw 1004;
                }
                src.meta.ri = byteDistance(src_ptr, src.data.ptr);
                resume_point = 4;
                continue :sw 4;
            },
            4 => {
                status = self.skipBlocks(src);
                src_ptr = src.data.ptr + src.meta.ri;
                if (!status.isOk()) {
                    continue :sw 1001;
                }
                if (self.state.quirks[0]) {
                    self.state.delayed_num_decoded_frames = true;
                } else {
                    self.state.num_decoded_frames_value +|= 1;
                }
                self.resetGc();
                self.state.call_sequence = 32;
                self.state.p_skip_frame = 0;
                continue :sw 1004;
            },
            1001 => {
                self.state.p_skip_frame = if (status.isSuspension()) resume_point else 0;
                continue :sw 1004;
            },
            1002 => {
                self.buffers.s_skip_frame.scratch = @as(u64, @as(u32, 3) << @intCast(@as(i32, @as(u8, @truncate(1 +% @as(u32, @as(u8, @truncate(@as(u32, flags) & 7))))))));
                resume_point = 2;
                continue :sw 2;
            },
            1003 => {
                resume_point = 3;
                continue :sw 3;
            },
            1004 => {
                src.meta.ri = byteDistance(src_ptr, src.data.ptr);
                return status;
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
        var status: Status = Status.ok;
        var resume_point: u32 = self.state.p_do_decode_frame;
        sw: switch (resume_point) {
            0 => {
                if (@as(u32, self.state.call_sequence) == 64) continue :sw 1002 else continue :sw 1003;
            },
            1 => {
                status = self.doDecodeFrameConfig(null, src);
                if (!status.isOk()) {
                    continue :sw 1007;
                }
                continue :sw 1002;
            },
            2 => {
                status = self.decodeIdPart1(dst, src, blend);
                if (!status.isOk()) {
                    continue :sw 1007;
                }
                resume_point = 3;
                continue :sw 3;
            },
            3 => {
                status = self.decodeIdPart2(dst, src, workbuf);
                if (!status.isOk()) {
                    continue :sw 1007;
                }
                self.state.num_decoded_frames_value +|= 1;
                self.resetGc();
                self.state.call_sequence = 32;
                continue :sw 1008;
            },
            1002 => {
                if (self.state.quirks[5] and ((self.state.frame_rect_x0 == self.state.frame_rect_x1) or (self.state.frame_rect_y0 == self.state.frame_rect_y1))) {
                    status = error_bad_frame_size;
                    continue :sw 1009;
                }
                resume_point = 2;
                continue :sw 2;
            },
            1003 => {
                if (@as(u32, self.state.call_sequence) < 64) continue :sw 1004 else continue :sw 1006;
            },
            1004 => {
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
                continue :sw 1009;
            },
            1008 => {
                self.state.p_do_decode_frame = 0;
                continue :sw 1009;
            },
            1009 => return status,
            else => unreachable,
        }
    }

    fn resetGc(self: *Decoder) void {
        self.state.gc_has_transparent_index = false;
        self.state.gc_transparent_index = 0;
        self.state.gc_disposal = 0;
        self.state.gc_duration = 0;
        return;
    }

    fn decodeUpToIdPart1(self: *Decoder, src: *IoBuffer) Status {
        var t_0: u8 = 0;
        var status: Status = Status.ok;
        var block_type: u8 = 0;
        var src_ptr: [*]const u8 = emptyConstPtr(u8);
        var src_base: [*]const u8 = emptyConstPtr(u8);
        var src_start: [*]const u8 = emptyConstPtr(u8);
        var src_end: [*]const u8 = emptyConstPtr(u8);
        src_base = src.data.ptr;
        src_start = src_base + src.meta.ri;
        src_ptr = src_start;
        src_end = src_base + src.meta.wi;
        var resume_point: u32 = self.state.p_decode_up_to_id_part1;
        sw: switch (resume_point) {
            0 => {
                if ((self.state.frame_config_io_position == 0) or (self.state.num_decoded_frame_configs_value > 0)) {
                    self.state.frame_config_io_position = src.meta.pos +| (byteDistance(src_ptr, src_base));
                }
                continue :sw 1002;
            },
            1 => {
                if (src_ptr == src_end) {
                    status = Status.suspension_short_read;
                    continue :sw 1003;
                }
                t_0 = src_ptr[0];
                src_ptr += 1;
                block_type = t_0;
                if (@as(u32, block_type) == 33) continue :sw 1004 else continue :sw 1006;
            },
            2 => {
                status = self.decodeExtension(src);
                src_ptr = src.data.ptr + src.meta.ri;
                if (!status.isOk()) {
                    continue :sw 1003;
                }
                continue :sw 1002;
            },
            3 => {
                status = self.decodeIdPart0(src);
                src_ptr = src.data.ptr + src.meta.ri;
                if (!status.isOk()) {
                    continue :sw 1003;
                }
                continue :sw 1010;
            },
            1002 => {
                resume_point = 1;
                continue :sw 1;
            },
            1003 => {
                self.state.p_decode_up_to_id_part1 = if (status.isSuspension()) resume_point else 0;
                continue :sw 1011;
            },
            1004 => {
                src.meta.ri = byteDistance(src_ptr, src.data.ptr);
                resume_point = 2;
                continue :sw 2;
            },
            1006 => {
                if (@as(u32, block_type) == 44) continue :sw 1007 else continue :sw 1009;
            },
            1007 => {
                if (self.state.delayed_num_decoded_frames) {
                    self.state.delayed_num_decoded_frames = false;
                    self.state.num_decoded_frames_value +|= 1;
                }
                src.meta.ri = byteDistance(src_ptr, src.data.ptr);
                resume_point = 3;
                continue :sw 3;
            },
            1009 => {
                {
                    if (self.state.delayed_num_decoded_frames) {
                        self.state.delayed_num_decoded_frames = false;
                        self.state.num_decoded_frames_value +|= 1;
                    }
                    self.state.call_sequence = 96;
                    continue :sw 1010;
                }
                continue :sw 1002;
            },
            1010 => {
                self.state.p_decode_up_to_id_part1 = 0;
                continue :sw 1011;
            },
            1011 => {
                src.meta.ri = byteDistance(src_ptr, src.data.ptr);
                return status;
            },
            else => unreachable,
        }
    }

    fn decodeHeader(self: *Decoder, src: *IoBuffer) Status {
        var t_0: u64 = 0;
        var status: Status = Status.ok;
        var c48: u64 = 0;
        var src_ptr: [*]const u8 = emptyConstPtr(u8);
        var src_base: [*]const u8 = emptyConstPtr(u8);
        var src_start: [*]const u8 = emptyConstPtr(u8);
        var src_end: [*]const u8 = emptyConstPtr(u8);
        src_base = src.data.ptr;
        src_start = src_base + src.meta.ri;
        src_ptr = src_start;
        src_end = src_base + src.meta.wi;
        var resume_point: u32 = self.state.p_decode_header;
        sw: switch (resume_point) {
            0 => {
                resume_point = 1;
                continue :sw 1;
            },
            1 => {
                if (ptrDiffU8(src_end, src_ptr) >= 6) continue :sw 1001 else continue :sw 1003;
            },
            2 => {
                while (true) {
                    if (src_ptr == src_end) {
                        status = Status.suspension_short_read;
                        continue :sw 1004;
                    }
                    const scratch: *u64 = &self.buffers.s_decode_header.scratch;
                    var num_bits_0: u32 = @as(u32, @truncate(scratch.* >> 56));
                    scratch.* <<= 8;
                    scratch.* >>= 8;
                    scratch.* |= (@as(u64, src_ptr[0])) << @intCast(num_bits_0);
                    src_ptr += 1;
                    if (num_bits_0 == 40) {
                        t_0 = scratch.*;
                        break;
                    }
                    num_bits_0 +%= 8;
                    scratch.* |= (@as(u64, num_bits_0)) << 56;
                }
                continue :sw 1002;
            },
            1001 => {
                {
                    t_0 = peekU48LE(src_ptr);
                    src_ptr += 6;
                }
                continue :sw 1002;
            },
            1002 => {
                c48 = t_0;
                if ((c48 != 106889795225927) and (c48 != 106898385160519)) {
                    status = error_bad_header;
                    continue :sw 1005;
                }
                self.state.p_decode_header = 0;
                continue :sw 1005;
            },
            1003 => {
                self.buffers.s_decode_header.scratch = 0;
                resume_point = 2;
                continue :sw 2;
            },
            1004 => {
                self.state.p_decode_header = if (status.isSuspension()) resume_point else 0;
                continue :sw 1005;
            },
            1005 => {
                src.meta.ri = byteDistance(src_ptr, src.data.ptr);
                return status;
            },
            else => unreachable,
        }
    }

    fn decodeLsd(self: *Decoder, src: *IoBuffer) Status {
        var t_0: u32 = 0;
        var t_1: u32 = 0;
        var t_2: u8 = 0;
        var t_3: u8 = 0;
        var t_4: u32 = 0;
        var status: Status = Status.ok;
        var flags: u8 = 0;
        var background_color_index: u8 = 0;
        var num_palette_entries: u32 = 0;
        var i: u32 = 0;
        var j: u32 = 0;
        var argb: u32 = 0;
        var src_ptr: [*]const u8 = emptyConstPtr(u8);
        var src_base: [*]const u8 = emptyConstPtr(u8);
        var src_start: [*]const u8 = emptyConstPtr(u8);
        var src_end: [*]const u8 = emptyConstPtr(u8);
        src_base = src.data.ptr;
        src_start = src_base + src.meta.ri;
        src_ptr = src_start;
        src_end = src_base + src.meta.wi;
        var resume_point: u32 = self.state.p_decode_lsd;
        if (resume_point != 0) {
            flags = self.buffers.s_decode_lsd.flags;
            background_color_index = self.buffers.s_decode_lsd.background_color_index;
            num_palette_entries = self.buffers.s_decode_lsd.num_palette_entries;
            i = self.buffers.s_decode_lsd.i;
        }
        sw: switch (resume_point) {
            0 => {
                resume_point = 1;
                continue :sw 1;
            },
            1 => {
                if (ptrDiffU8(src_end, src_ptr) >= 2) continue :sw 1001 else continue :sw 1003;
            },
            2 => {
                while (true) {
                    if (src_ptr == src_end) {
                        status = Status.suspension_short_read;
                        continue :sw 1004;
                    }
                    const scratch: *u64 = &self.buffers.s_decode_lsd.scratch;
                    var num_bits_0: u32 = @as(u32, @truncate(scratch.* >> 56));
                    scratch.* <<= 8;
                    scratch.* >>= 8;
                    scratch.* |= (@as(u64, src_ptr[0])) << @intCast(num_bits_0);
                    src_ptr += 1;
                    if (num_bits_0 == 8) {
                        t_0 = @as(u32, @truncate(scratch.*));
                        break;
                    }
                    num_bits_0 +%= 8;
                    scratch.* |= (@as(u64, num_bits_0)) << 56;
                }
                continue :sw 1002;
            },
            3 => {
                if (ptrDiffU8(src_end, src_ptr) >= 2) continue :sw 1005 else continue :sw 1007;
            },
            4 => {
                while (true) {
                    if (src_ptr == src_end) {
                        status = Status.suspension_short_read;
                        continue :sw 1004;
                    }
                    const scratch_1: *u64 = &self.buffers.s_decode_lsd.scratch;
                    var num_bits_1: u32 = @as(u32, @truncate(scratch_1.* >> 56));
                    scratch_1.* <<= 8;
                    scratch_1.* >>= 8;
                    scratch_1.* |= (@as(u64, src_ptr[0])) << @intCast(num_bits_1);
                    src_ptr += 1;
                    if (num_bits_1 == 8) {
                        t_1 = @as(u32, @truncate(scratch_1.*));
                        break;
                    }
                    num_bits_1 +%= 8;
                    scratch_1.* |= (@as(u64, num_bits_1)) << 56;
                }
                continue :sw 1006;
            },
            5 => {
                if (src_ptr == src_end) {
                    status = Status.suspension_short_read;
                    continue :sw 1004;
                }
                t_2 = src_ptr[0];
                src_ptr += 1;
                flags = t_2;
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
                background_color_index = t_3;
                resume_point = 7;
                continue :sw 7;
            },
            7 => {
                if (src_ptr == src_end) {
                    status = Status.suspension_short_read;
                    continue :sw 1004;
                }
                src_ptr += 1;
                i = 0;
                self.state.has_global_palette = @as(u32, @as(u8, @truncate(@as(u32, flags) & 128))) != 0;
                if (self.state.has_global_palette) continue :sw 1008 else continue :sw 1009;
            },
            8 => {
                if (ptrDiffU8(src_end, src_ptr) >= 3) continue :sw 1013 else continue :sw 1015;
            },
            9 => {
                while (true) {
                    if (src_ptr == src_end) {
                        status = Status.suspension_short_read;
                        continue :sw 1004;
                    }
                    const scratch_2: *u64 = &self.buffers.s_decode_lsd.scratch;
                    var num_bits_4: u32 = @as(u32, @truncate(scratch_2.* & 255));
                    scratch_2.* >>= 8;
                    scratch_2.* <<= 8;
                    scratch_2.* |= (@as(u64, src_ptr[0])) << @intCast(56 -% num_bits_4);
                    src_ptr += 1;
                    if (num_bits_4 == 16) {
                        t_4 = @as(u32, @truncate(scratch_2.* >> 40));
                        break;
                    }
                    num_bits_4 +%= 8;
                    scratch_2.* |= @as(u64, num_bits_4);
                }
                continue :sw 1014;
            },
            1001 => {
                {
                    t_0 = @as(u32, peekU16LE(src_ptr));
                    src_ptr += 2;
                }
                continue :sw 1002;
            },
            1002 => {
                self.state.width = t_0;
                resume_point = 3;
                continue :sw 3;
            },
            1003 => {
                self.buffers.s_decode_lsd.scratch = 0;
                resume_point = 2;
                continue :sw 2;
            },
            1004 => {
                self.state.p_decode_lsd = if (status.isSuspension()) resume_point else 0;
                self.buffers.s_decode_lsd.flags = flags;
                self.buffers.s_decode_lsd.background_color_index = background_color_index;
                self.buffers.s_decode_lsd.num_palette_entries = num_palette_entries;
                self.buffers.s_decode_lsd.i = i;
                continue :sw 1017;
            },
            1005 => {
                {
                    t_1 = @as(u32, peekU16LE(src_ptr));
                    src_ptr += 2;
                }
                continue :sw 1006;
            },
            1006 => {
                self.state.height = t_1;
                resume_point = 5;
                continue :sw 5;
            },
            1007 => {
                self.buffers.s_decode_lsd.scratch = 0;
                resume_point = 4;
                continue :sw 4;
            },
            1008 => {
                num_palette_entries = @as(u32, 1) << @intCast(@as(i32, @as(u8, @truncate(1 +% @as(u32, @as(u8, @truncate(@as(u32, flags) & 7)))))));
                continue :sw 1011;
            },
            1009 => {
                while (i < 256) {
                    self.buffers.palettes[0][@as(usize, @intCast(4 *% i))] = 0;
                    self.buffers.palettes[0][@as(usize, @intCast((4 *% i) +% 1))] = 0;
                    self.buffers.palettes[0][@as(usize, @intCast((4 *% i) +% 2))] = 0;
                    self.buffers.palettes[0][@as(usize, @intCast((4 *% i) +% 3))] = 255;
                    i +%= 1;
                }
                self.state.p_decode_lsd = 0;
                continue :sw 1017;
            },
            1010 => {
                if (self.state.quirks[2]) {
                    if ((@as(u32, background_color_index) != 0) and ((@as(u32, background_color_index)) < num_palette_entries)) {
                        j = 4 *% (@as(u32, background_color_index));
                        self.state.background_color_u32_argb_premul = (((@as(u32, self.buffers.palettes[0][@intCast(j)])) | ((@as(u32, self.buffers.palettes[0][@as(usize, @intCast(j +% 1))])) << 8)) | ((@as(u32, self.buffers.palettes[0][@as(usize, @intCast(j +% 2))])) << 16)) | ((@as(u32, self.buffers.palettes[0][@as(usize, @intCast(j +% 3))])) << 24);
                    } else {
                        self.state.background_color_u32_argb_premul = 77;
                    }
                }
                continue :sw 1009;
            },
            1011 => {
                if (i < num_palette_entries) continue :sw 1012 else continue :sw 1010;
            },
            1012 => {
                resume_point = 8;
                continue :sw 8;
            },
            1013 => {
                {
                    t_4 = peekU24BE(src_ptr);
                    src_ptr += 3;
                }
                continue :sw 1014;
            },
            1014 => {
                argb = t_4;
                argb |= 4278190080;
                self.buffers.palettes[0][@as(usize, @intCast(4 *% i))] = @as(u8, @truncate(argb));
                self.buffers.palettes[0][@as(usize, @intCast((4 *% i) +% 1))] = @as(u8, @truncate(argb >> 8));
                self.buffers.palettes[0][@as(usize, @intCast((4 *% i) +% 2))] = @as(u8, @truncate(argb >> 16));
                self.buffers.palettes[0][@as(usize, @intCast((4 *% i) +% 3))] = @as(u8, @truncate(argb >> 24));
                i +%= 1;
                continue :sw 1011;
            },
            1015 => {
                self.buffers.s_decode_lsd.scratch = 0;
                resume_point = 9;
                continue :sw 9;
            },
            1017 => {
                src.meta.ri = byteDistance(src_ptr, src.data.ptr);
                return status;
            },
            else => unreachable,
        }
    }

    fn decodeExtension(self: *Decoder, src: *IoBuffer) Status {
        var t_0: u8 = 0;
        var status: Status = Status.ok;
        var label: u8 = 0;
        var src_ptr: [*]const u8 = emptyConstPtr(u8);
        var src_base: [*]const u8 = emptyConstPtr(u8);
        var src_start: [*]const u8 = emptyConstPtr(u8);
        var src_end: [*]const u8 = emptyConstPtr(u8);
        src_base = src.data.ptr;
        src_start = src_base + src.meta.ri;
        src_ptr = src_start;
        src_end = src_base + src.meta.wi;
        var resume_point: u32 = self.state.p_decode_extension;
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
                label = t_0;
                if (@as(u32, label) == 249) continue :sw 1002 else continue :sw 1004;
            },
            2 => {
                status = self.decodeGc(src);
                src_ptr = src.data.ptr + src.meta.ri;
                if (!status.isOk()) {
                    continue :sw 1001;
                }
                status = Status.ok;
                continue :sw 1005;
            },
            3 => {
                status = self.decodeAe(src);
                src_ptr = src.data.ptr + src.meta.ri;
                if (!status.isOk()) {
                    continue :sw 1001;
                }
                status = Status.ok;
                continue :sw 1005;
            },
            4 => {
                status = self.skipBlocks(src);
                src_ptr = src.data.ptr + src.meta.ri;
                if (!status.isOk()) {
                    continue :sw 1001;
                }
                continue :sw 1005;
            },
            1001 => {
                self.state.p_decode_extension = if (status.isSuspension()) resume_point else 0;
                continue :sw 1008;
            },
            1002 => {
                src.meta.ri = byteDistance(src_ptr, src.data.ptr);
                resume_point = 2;
                continue :sw 2;
            },
            1003 => {
                src.meta.ri = byteDistance(src_ptr, src.data.ptr);
                resume_point = 4;
                continue :sw 4;
            },
            1004 => {
                if (@as(u32, label) == 255) continue :sw 1006 else continue :sw 1003;
            },
            1005 => {
                self.state.p_decode_extension = 0;
                continue :sw 1008;
            },
            1006 => {
                src.meta.ri = byteDistance(src_ptr, src.data.ptr);
                resume_point = 3;
                continue :sw 3;
            },
            1008 => {
                src.meta.ri = byteDistance(src_ptr, src.data.ptr);
                return status;
            },
            else => unreachable,
        }
    }

    fn skipBlocks(self: *Decoder, src: *IoBuffer) Status {
        var t_0: u8 = 0;
        var status: Status = Status.ok;
        var block_size: u8 = 0;
        var src_ptr: [*]const u8 = emptyConstPtr(u8);
        var src_base: [*]const u8 = emptyConstPtr(u8);
        var src_start: [*]const u8 = emptyConstPtr(u8);
        var src_end: [*]const u8 = emptyConstPtr(u8);
        src_base = src.data.ptr;
        src_start = src_base + src.meta.ri;
        src_ptr = src_start;
        src_end = src_base + src.meta.wi;
        var resume_point: u32 = self.state.p_skip_blocks;
        sw: switch (resume_point) {
            0 => continue :sw 1002,
            1 => {
                if (src_ptr == src_end) {
                    status = Status.suspension_short_read;
                    continue :sw 1003;
                }
                t_0 = src_ptr[0];
                src_ptr += 1;
                block_size = t_0;
                if (@as(u32, block_size) == 0) {
                    status = Status.ok;
                    continue :sw 1004;
                }
                self.buffers.s_skip_blocks.scratch = @as(u64, @as(u32, block_size));
                resume_point = 2;
                continue :sw 2;
            },
            2 => {
                if (self.buffers.s_skip_blocks.scratch > (byteDistance(src_end, src_ptr))) {
                    self.buffers.s_skip_blocks.scratch -%= byteDistance(src_end, src_ptr);
                    src_ptr = src_end;
                    status = Status.suspension_short_read;
                    continue :sw 1003;
                }
                src_ptr += @as(usize, @intCast(self.buffers.s_skip_blocks.scratch));
                continue :sw 1002;
            },
            1002 => {
                resume_point = 1;
                continue :sw 1;
            },
            1003 => {
                self.state.p_skip_blocks = if (status.isSuspension()) resume_point else 0;
                continue :sw 1005;
            },
            1004 => {
                self.state.p_skip_blocks = 0;
                continue :sw 1005;
            },
            1005 => {
                src.meta.ri = byteDistance(src_ptr, src.data.ptr);
                return status;
            },
            else => unreachable,
        }
    }

    fn decodeAe(self: *Decoder, src: *IoBuffer) Status {
        var t_0: u8 = 0;
        var t_1: u8 = 0;
        var t_2: u8 = 0;
        var t_3: u8 = 0;
        var t_4: u32 = 0;
        var status: Status = Status.ok;
        var c8: u8 = 0;
        var block_size: u8 = 0;
        var is_animexts: bool = false;
        var is_netscape: bool = false;
        var is_iccp: bool = false;
        var is_xmp: bool = false;
        var src_ptr: [*]const u8 = emptyConstPtr(u8);
        var src_base: [*]const u8 = emptyConstPtr(u8);
        var src_start: [*]const u8 = emptyConstPtr(u8);
        var src_end: [*]const u8 = emptyConstPtr(u8);
        src_base = src.data.ptr;
        src_start = src_base + src.meta.ri;
        src_ptr = src_start;
        src_end = src_base + src.meta.wi;
        var resume_point: u32 = self.state.p_decode_ae;
        if (resume_point != 0) {
            block_size = self.buffers.s_decode_ae.block_size;
            is_animexts = self.buffers.s_decode_ae.is_animexts;
            is_netscape = self.buffers.s_decode_ae.is_netscape;
            is_iccp = self.buffers.s_decode_ae.is_iccp;
            is_xmp = self.buffers.s_decode_ae.is_xmp;
        }
        sw: switch (resume_point) {
            0 => continue :sw 1001,
            1 => {
                if (src_ptr == src_end) {
                    status = Status.suspension_short_read;
                    continue :sw 1005;
                }
                t_0 = src_ptr[0];
                src_ptr += 1;
                block_size = t_0;
                if (@as(u32, block_size) == 0) {
                    status = Status.ok;
                    continue :sw 1004;
                }
                if (@as(u32, block_size) != 11) continue :sw 1006 else continue :sw 1007;
            },
            2 => {
                if (self.buffers.s_decode_ae.scratch > (byteDistance(src_end, src_ptr))) {
                    self.buffers.s_decode_ae.scratch -%= byteDistance(src_end, src_ptr);
                    src_ptr = src_end;
                    status = Status.suspension_short_read;
                    continue :sw 1005;
                }
                src_ptr += @as(usize, @intCast(self.buffers.s_decode_ae.scratch));
                continue :sw 1003;
            },
            3 => {
                if (src_ptr == src_end) {
                    status = Status.suspension_short_read;
                    continue :sw 1005;
                }
                t_1 = src_ptr[0];
                src_ptr += 1;
                c8 = t_1;
                is_animexts = is_animexts and (@as(i32, c8) == @as(i32, ANIMEXTS1DOT0[@intCast(block_size)]));
                is_netscape = is_netscape and (@as(i32, c8) == @as(i32, NETSCAPE2DOT0[@intCast(block_size)]));
                is_iccp = is_iccp and (@as(i32, c8) == @as(i32, ICCRGBG1012[@intCast(block_size)]));
                is_xmp = is_xmp and (@as(i32, c8) == @as(i32, XMPDATAXMP[@intCast(block_size)]));
                block_size +%= 1;
                continue :sw 1009;
            },
            4 => {
                if (src_ptr == src_end) {
                    status = Status.suspension_short_read;
                    continue :sw 1005;
                }
                t_2 = src_ptr[0];
                src_ptr += 1;
                block_size = t_2;
                if (@as(u32, block_size) != 3) continue :sw 1014 else continue :sw 1015;
            },
            5 => {
                if (self.buffers.s_decode_ae.scratch > (byteDistance(src_end, src_ptr))) {
                    self.buffers.s_decode_ae.scratch -%= byteDistance(src_end, src_ptr);
                    src_ptr = src_end;
                    status = Status.suspension_short_read;
                    continue :sw 1005;
                }
                src_ptr += @as(usize, @intCast(self.buffers.s_decode_ae.scratch));
                continue :sw 1003;
            },
            6 => {
                if (src_ptr == src_end) {
                    status = Status.suspension_short_read;
                    continue :sw 1005;
                }
                t_3 = src_ptr[0];
                src_ptr += 1;
                c8 = t_3;
                if (@as(u32, c8) != 1) continue :sw 1016 else continue :sw 1017;
            },
            7 => {
                if (self.buffers.s_decode_ae.scratch > (byteDistance(src_end, src_ptr))) {
                    self.buffers.s_decode_ae.scratch -%= byteDistance(src_end, src_ptr);
                    src_ptr = src_end;
                    status = Status.suspension_short_read;
                    continue :sw 1005;
                }
                src_ptr += @as(usize, @intCast(self.buffers.s_decode_ae.scratch));
                continue :sw 1003;
            },
            8 => {
                if (ptrDiffU8(src_end, src_ptr) >= 2) continue :sw 1018 else continue :sw 1020;
            },
            9 => {
                while (true) {
                    if (src_ptr == src_end) {
                        status = Status.suspension_short_read;
                        continue :sw 1005;
                    }
                    const scratch: *u64 = &self.buffers.s_decode_ae.scratch;
                    var num_bits_4: u32 = @as(u32, @truncate(scratch.* >> 56));
                    scratch.* <<= 8;
                    scratch.* >>= 8;
                    scratch.* |= (@as(u64, src_ptr[0])) << @intCast(num_bits_4);
                    src_ptr += 1;
                    if (num_bits_4 == 8) {
                        t_4 = @as(u32, @truncate(scratch.*));
                        break;
                    }
                    num_bits_4 +%= 8;
                    scratch.* |= (@as(u64, num_bits_4)) << 56;
                }
                continue :sw 1019;
            },
            10 => {
                status = self.skipBlocks(src);
                src_ptr = src.data.ptr + src.meta.ri;
                if (!status.isOk()) {
                    continue :sw 1005;
                }
                continue :sw 1004;
            },
            1001 => {
                if (self.state.metadata_fourcc != 0) {
                    status = Status.note_metadata_reported;
                    continue :sw 1004;
                }
                resume_point = 1;
                continue :sw 1;
            },
            1002 => continue :sw 1003,
            1003 => {
                src.meta.ri = byteDistance(src_ptr, src.data.ptr);
                resume_point = 10;
                continue :sw 10;
            },
            1004 => {
                self.state.p_decode_ae = 0;
                continue :sw 1021;
            },
            1005 => {
                self.state.p_decode_ae = if (status.isSuspension()) resume_point else 0;
                self.buffers.s_decode_ae.block_size = block_size;
                self.buffers.s_decode_ae.is_animexts = is_animexts;
                self.buffers.s_decode_ae.is_netscape = is_netscape;
                self.buffers.s_decode_ae.is_iccp = is_iccp;
                self.buffers.s_decode_ae.is_xmp = is_xmp;
                continue :sw 1021;
            },
            1006 => {
                self.buffers.s_decode_ae.scratch = @as(u64, @as(u32, block_size));
                resume_point = 2;
                continue :sw 2;
            },
            1007 => {
                is_animexts = true;
                is_netscape = true;
                is_iccp = true;
                is_xmp = true;
                block_size = 0;
                continue :sw 1009;
            },
            1008 => {
                if (is_animexts or is_netscape) continue :sw 1011 else continue :sw 1013;
            },
            1009 => {
                if (@as(u32, block_size) < 11) continue :sw 1010 else continue :sw 1008;
            },
            1010 => {
                resume_point = 3;
                continue :sw 3;
            },
            1011 => {
                resume_point = 4;
                continue :sw 4;
            },
            1013 => {
                if (@as(u32, self.state.call_sequence) >= 32) {} else if (is_iccp and self.state.report_metadata_iccp) {
                    self.state.metadata_fourcc = 1229144912;
                    self.state.metadata_io_position = src.meta.pos +| (byteDistance(src_ptr, src_base));
                    self.state.call_sequence = 16;
                    status = Status.note_metadata_reported;
                    continue :sw 1004;
                } else if (is_xmp and self.state.report_metadata_xmp) {
                    self.state.metadata_fourcc = 1481461792;
                    self.state.metadata_io_position = src.meta.pos +| (byteDistance(src_ptr, src_base));
                    self.state.call_sequence = 16;
                    status = Status.note_metadata_reported;
                    continue :sw 1004;
                }
                continue :sw 1002;
            },
            1014 => {
                self.buffers.s_decode_ae.scratch = @as(u64, @as(u32, block_size));
                resume_point = 5;
                continue :sw 5;
            },
            1015 => {
                resume_point = 6;
                continue :sw 6;
            },
            1016 => {
                self.buffers.s_decode_ae.scratch = 2;
                resume_point = 7;
                continue :sw 7;
            },
            1017 => {
                resume_point = 8;
                continue :sw 8;
            },
            1018 => {
                {
                    t_4 = @as(u32, peekU16LE(src_ptr));
                    src_ptr += 2;
                }
                continue :sw 1019;
            },
            1019 => {
                self.state.num_animation_loops_value = t_4;
                self.state.seen_num_animation_loops_value = true;
                if ((0 < self.state.num_animation_loops_value) and (self.state.num_animation_loops_value <= 65535)) {
                    self.state.num_animation_loops_value +%= 1;
                }
                continue :sw 1002;
            },
            1020 => {
                self.buffers.s_decode_ae.scratch = 0;
                resume_point = 9;
                continue :sw 9;
            },
            1021 => {
                src.meta.ri = byteDistance(src_ptr, src.data.ptr);
                return status;
            },
            else => unreachable,
        }
    }

    fn decodeGc(self: *Decoder, src: *IoBuffer) Status {
        var t_0: u8 = 0;
        var t_1: u8 = 0;
        var t_2: u16 = 0;
        var t_3: u8 = 0;
        var t_4: u8 = 0;
        var status: Status = Status.ok;
        var c8: u8 = 0;
        var flags: u8 = 0;
        var gc_duration_centiseconds: u16 = 0;
        var src_ptr: [*]const u8 = emptyConstPtr(u8);
        var src_base: [*]const u8 = emptyConstPtr(u8);
        var src_start: [*]const u8 = emptyConstPtr(u8);
        var src_end: [*]const u8 = emptyConstPtr(u8);
        src_base = src.data.ptr;
        src_start = src_base + src.meta.ri;
        src_ptr = src_start;
        src_end = src_base + src.meta.wi;
        var resume_point: u32 = self.state.p_decode_gc;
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
                if (@as(u32, c8) != 4) {
                    status = error_bad_graphic_control;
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
                flags = t_1;
                self.state.gc_has_transparent_index = @as(u32, @as(u8, @truncate(@as(u32, flags) & 1))) != 0;
                flags = @as(u8, @truncate(@as(u32, @as(u8, @bitCast(@as(i8, @truncate(@as(i32, flags) >> 2))))) & 7));
                if (@as(u32, flags) == 2) {
                    self.state.gc_disposal = 1;
                } else if ((@as(u32, flags) == 3) or (@as(u32, flags) == 4)) {
                    self.state.gc_disposal = 2;
                } else {
                    self.state.gc_disposal = 0;
                }
                resume_point = 3;
                continue :sw 3;
            },
            3 => {
                if (ptrDiffU8(src_end, src_ptr) >= 2) continue :sw 1003 else continue :sw 1005;
            },
            4 => {
                while (true) {
                    if (src_ptr == src_end) {
                        status = Status.suspension_short_read;
                        continue :sw 1001;
                    }
                    const scratch: *u64 = &self.buffers.s_decode_gc.scratch;
                    var num_bits_2: u32 = @as(u32, @truncate(scratch.* >> 56));
                    scratch.* <<= 8;
                    scratch.* >>= 8;
                    scratch.* |= (@as(u64, src_ptr[0])) << @intCast(num_bits_2);
                    src_ptr += 1;
                    if (num_bits_2 == 8) {
                        t_2 = @as(u16, @truncate(scratch.*));
                        break;
                    }
                    num_bits_2 +%= 8;
                    scratch.* |= (@as(u64, num_bits_2)) << 56;
                }
                continue :sw 1004;
            },
            5 => {
                if (src_ptr == src_end) {
                    status = Status.suspension_short_read;
                    continue :sw 1001;
                }
                t_3 = src_ptr[0];
                src_ptr += 1;
                self.state.gc_transparent_index = t_3;
                resume_point = 6;
                continue :sw 6;
            },
            6 => {
                if (src_ptr == src_end) {
                    status = Status.suspension_short_read;
                    continue :sw 1001;
                }
                t_4 = src_ptr[0];
                src_ptr += 1;
                c8 = t_4;
                if (@as(u32, c8) != 0) {
                    status = error_bad_graphic_control;
                    continue :sw 1002;
                }
                self.state.p_decode_gc = 0;
                continue :sw 1002;
            },
            1001 => {
                self.state.p_decode_gc = if (status.isSuspension()) resume_point else 0;
                continue :sw 1002;
            },
            1002 => {
                src.meta.ri = byteDistance(src_ptr, src.data.ptr);
                return status;
            },
            1003 => {
                {
                    t_2 = peekU16LE(src_ptr);
                    src_ptr += 2;
                }
                continue :sw 1004;
            },
            1004 => {
                gc_duration_centiseconds = t_2;
                self.state.gc_duration = (@as(u64, gc_duration_centiseconds)) *% 7056000;
                resume_point = 5;
                continue :sw 5;
            },
            1005 => {
                self.buffers.s_decode_gc.scratch = 0;
                resume_point = 4;
                continue :sw 4;
            },
            else => unreachable,
        }
    }

    fn decodeIdPart0(self: *Decoder, src: *IoBuffer) Status {
        var t_0: u32 = 0;
        var t_1: u32 = 0;
        var t_2: u32 = 0;
        var t_3: u32 = 0;
        var status: Status = Status.ok;
        var src_ptr: [*]const u8 = emptyConstPtr(u8);
        var src_base: [*]const u8 = emptyConstPtr(u8);
        var src_start: [*]const u8 = emptyConstPtr(u8);
        var src_end: [*]const u8 = emptyConstPtr(u8);
        src_base = src.data.ptr;
        src_start = src_base + src.meta.ri;
        src_ptr = src_start;
        src_end = src_base + src.meta.wi;
        var resume_point: u32 = self.state.p_decode_id_part0;
        sw: switch (resume_point) {
            0 => {
                resume_point = 1;
                continue :sw 1;
            },
            1 => {
                if (ptrDiffU8(src_end, src_ptr) >= 2) continue :sw 1001 else continue :sw 1003;
            },
            2 => {
                while (true) {
                    if (src_ptr == src_end) {
                        status = Status.suspension_short_read;
                        continue :sw 1004;
                    }
                    const scratch: *u64 = &self.buffers.s_decode_id_part0.scratch;
                    var num_bits_0: u32 = @as(u32, @truncate(scratch.* >> 56));
                    scratch.* <<= 8;
                    scratch.* >>= 8;
                    scratch.* |= (@as(u64, src_ptr[0])) << @intCast(num_bits_0);
                    src_ptr += 1;
                    if (num_bits_0 == 8) {
                        t_0 = @as(u32, @truncate(scratch.*));
                        break;
                    }
                    num_bits_0 +%= 8;
                    scratch.* |= (@as(u64, num_bits_0)) << 56;
                }
                continue :sw 1002;
            },
            3 => {
                if (ptrDiffU8(src_end, src_ptr) >= 2) continue :sw 1005 else continue :sw 1007;
            },
            4 => {
                while (true) {
                    if (src_ptr == src_end) {
                        status = Status.suspension_short_read;
                        continue :sw 1004;
                    }
                    const scratch_1: *u64 = &self.buffers.s_decode_id_part0.scratch;
                    var num_bits_1: u32 = @as(u32, @truncate(scratch_1.* >> 56));
                    scratch_1.* <<= 8;
                    scratch_1.* >>= 8;
                    scratch_1.* |= (@as(u64, src_ptr[0])) << @intCast(num_bits_1);
                    src_ptr += 1;
                    if (num_bits_1 == 8) {
                        t_1 = @as(u32, @truncate(scratch_1.*));
                        break;
                    }
                    num_bits_1 +%= 8;
                    scratch_1.* |= (@as(u64, num_bits_1)) << 56;
                }
                continue :sw 1006;
            },
            5 => {
                if (ptrDiffU8(src_end, src_ptr) >= 2) continue :sw 1008 else continue :sw 1010;
            },
            6 => {
                while (true) {
                    if (src_ptr == src_end) {
                        status = Status.suspension_short_read;
                        continue :sw 1004;
                    }
                    const scratch_2: *u64 = &self.buffers.s_decode_id_part0.scratch;
                    var num_bits_2: u32 = @as(u32, @truncate(scratch_2.* >> 56));
                    scratch_2.* <<= 8;
                    scratch_2.* >>= 8;
                    scratch_2.* |= (@as(u64, src_ptr[0])) << @intCast(num_bits_2);
                    src_ptr += 1;
                    if (num_bits_2 == 8) {
                        t_2 = @as(u32, @truncate(scratch_2.*));
                        break;
                    }
                    num_bits_2 +%= 8;
                    scratch_2.* |= (@as(u64, num_bits_2)) << 56;
                }
                continue :sw 1009;
            },
            7 => {
                if (ptrDiffU8(src_end, src_ptr) >= 2) continue :sw 1011 else continue :sw 1013;
            },
            8 => {
                while (true) {
                    if (src_ptr == src_end) {
                        status = Status.suspension_short_read;
                        continue :sw 1004;
                    }
                    const scratch_3: *u64 = &self.buffers.s_decode_id_part0.scratch;
                    var num_bits_3: u32 = @as(u32, @truncate(scratch_3.* >> 56));
                    scratch_3.* <<= 8;
                    scratch_3.* >>= 8;
                    scratch_3.* |= (@as(u64, src_ptr[0])) << @intCast(num_bits_3);
                    src_ptr += 1;
                    if (num_bits_3 == 8) {
                        t_3 = @as(u32, @truncate(scratch_3.*));
                        break;
                    }
                    num_bits_3 +%= 8;
                    scratch_3.* |= (@as(u64, num_bits_3)) << 56;
                }
                continue :sw 1012;
            },
            1001 => {
                {
                    t_0 = @as(u32, peekU16LE(src_ptr));
                    src_ptr += 2;
                }
                continue :sw 1002;
            },
            1002 => {
                self.state.frame_rect_x0 = t_0;
                resume_point = 3;
                continue :sw 3;
            },
            1003 => {
                self.buffers.s_decode_id_part0.scratch = 0;
                resume_point = 2;
                continue :sw 2;
            },
            1004 => {
                self.state.p_decode_id_part0 = if (status.isSuspension()) resume_point else 0;
                continue :sw 1015;
            },
            1005 => {
                {
                    t_1 = @as(u32, peekU16LE(src_ptr));
                    src_ptr += 2;
                }
                continue :sw 1006;
            },
            1006 => {
                self.state.frame_rect_y0 = t_1;
                resume_point = 5;
                continue :sw 5;
            },
            1007 => {
                self.buffers.s_decode_id_part0.scratch = 0;
                resume_point = 4;
                continue :sw 4;
            },
            1008 => {
                {
                    t_2 = @as(u32, peekU16LE(src_ptr));
                    src_ptr += 2;
                }
                continue :sw 1009;
            },
            1009 => {
                self.state.frame_rect_x1 = t_2;
                self.state.frame_rect_x1 +%= self.state.frame_rect_x0;
                resume_point = 7;
                continue :sw 7;
            },
            1010 => {
                self.buffers.s_decode_id_part0.scratch = 0;
                resume_point = 6;
                continue :sw 6;
            },
            1011 => {
                {
                    t_3 = @as(u32, peekU16LE(src_ptr));
                    src_ptr += 2;
                }
                continue :sw 1012;
            },
            1012 => {
                self.state.frame_rect_y1 = t_3;
                self.state.frame_rect_y1 +%= self.state.frame_rect_y0;
                self.state.dst_x = self.state.frame_rect_x0;
                self.state.dst_y = self.state.frame_rect_y0;
                if ((self.state.num_decoded_frame_configs_value == 0) and !self.state.quirks[4]) {
                    self.state.width = @as(u32, @max(self.state.width, self.state.frame_rect_x1));
                    self.state.height = @as(u32, @max(self.state.height, self.state.frame_rect_y1));
                }
                self.state.p_decode_id_part0 = 0;
                continue :sw 1015;
            },
            1013 => {
                self.buffers.s_decode_id_part0.scratch = 0;
                resume_point = 8;
                continue :sw 8;
            },
            1015 => {
                src.meta.ri = byteDistance(src_ptr, src.data.ptr);
                return status;
            },
            else => unreachable,
        }
    }

    fn decodeIdPart1(self: *Decoder, dst: *PixelBuffer, src: *IoBuffer, blend: PixelBlend) Status {
        var t_0: u8 = 0;
        var t_1: u32 = 0;
        var t_2: u8 = 0;
        var status: Status = Status.ok;
        var flags: u8 = 0;
        var which_palette: u8 = 0;
        var num_palette_entries: u32 = 0;
        var i: u32 = 0;
        var argb: u32 = 0;
        var v_status: Status = Status.ok;
        var lw: u8 = 0;
        var src_ptr: [*]const u8 = emptyConstPtr(u8);
        var src_base: [*]const u8 = emptyConstPtr(u8);
        var src_start: [*]const u8 = emptyConstPtr(u8);
        var src_end: [*]const u8 = emptyConstPtr(u8);
        src_base = src.data.ptr;
        src_start = src_base + src.meta.ri;
        src_ptr = src_start;
        src_end = src_base + src.meta.wi;
        var resume_point: u32 = self.state.p_decode_id_part1;
        if (resume_point != 0) {
            which_palette = self.buffers.s_decode_id_part1.which_palette;
            num_palette_entries = self.buffers.s_decode_id_part1.num_palette_entries;
            i = self.buffers.s_decode_id_part1.i;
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
                flags = t_0;
                if (@as(u32, @as(u8, @truncate(@as(u32, flags) & 64))) != 0) {
                    self.state.interlace = 4;
                } else {
                    self.state.interlace = 0;
                }
                which_palette = 1;
                if (@as(u32, @as(u8, @truncate(@as(u32, flags) & 128))) != 0) continue :sw 1002 else continue :sw 1004;
            },
            2 => {
                if (ptrDiffU8(src_end, src_ptr) >= 3) continue :sw 1008 else continue :sw 1010;
            },
            3 => {
                while (true) {
                    if (src_ptr == src_end) {
                        status = Status.suspension_short_read;
                        continue :sw 1001;
                    }
                    const scratch: *u64 = &self.buffers.s_decode_id_part1.scratch;
                    var num_bits_1: u32 = @as(u32, @truncate(scratch.* & 255));
                    scratch.* >>= 8;
                    scratch.* <<= 8;
                    scratch.* |= (@as(u64, src_ptr[0])) << @intCast(56 -% num_bits_1);
                    src_ptr += 1;
                    if (num_bits_1 == 16) {
                        t_1 = @as(u32, @truncate(scratch.* >> 40));
                        break;
                    }
                    num_bits_1 +%= 8;
                    scratch.* |= @as(u64, num_bits_1);
                }
                continue :sw 1009;
            },
            4 => {
                if (src_ptr == src_end) {
                    status = Status.suspension_short_read;
                    continue :sw 1001;
                }
                t_2 = src_ptr[0];
                src_ptr += 1;
                lw = t_2;
                if (@as(u32, lw) > 8) {
                    status = error_bad_literal_width;
                    continue :sw 1011;
                }
                self.state.lzw_pending_literal_width_plus_one = @as(u32, @as(u8, @truncate(1 +% @as(u32, lw))));
                self.state.ignored_but_affects_benchmarks = true;
                continue :sw 1012;
            },
            1001 => {
                self.state.p_decode_id_part1 = if (status.isSuspension()) resume_point else 0;
                self.buffers.s_decode_id_part1.which_palette = which_palette;
                self.buffers.s_decode_id_part1.num_palette_entries = num_palette_entries;
                self.buffers.s_decode_id_part1.i = i;
                continue :sw 1011;
            },
            1002 => {
                num_palette_entries = @as(u32, 1) << @intCast(@as(i32, @as(u8, @truncate(1 +% @as(u32, @as(u8, @truncate(@as(u32, flags) & 7)))))));
                i = 0;
                continue :sw 1006;
            },
            1003 => {
                if (self.state.gc_has_transparent_index) {
                    self.buffers.palettes[1][@as(usize, @intCast(4 *% (@as(u32, self.state.gc_transparent_index))))] = 0;
                    self.buffers.palettes[1][@as(usize, @intCast((4 *% (@as(u32, self.state.gc_transparent_index))) +% 1))] = 0;
                    self.buffers.palettes[1][@as(usize, @intCast((4 *% (@as(u32, self.state.gc_transparent_index))) +% 2))] = 0;
                    self.buffers.palettes[1][@as(usize, @intCast((4 *% (@as(u32, self.state.gc_transparent_index))) +% 3))] = 0;
                }
                v_status = self.state.swizzler.prepare(dst.pixelFormat(), dst.paletteOrElse(self.buffers.dst_palette[0..1024]), makePixelFormat(2198077448), @as([*]u8, &self.buffers.palettes[@intCast(which_palette)])[0..1024], blend);
                if (!v_status.isOk()) {
                    status = v_status;
                    if (status.isError()) {
                        continue :sw 1011;
                    } else if (status.isSuspension()) {
                        status = Status.error_cannot_return_a_suspension;
                        continue :sw 1011;
                    }
                    continue :sw 1012;
                }
                if (self.state.ignored_but_affects_benchmarks) {}
                resume_point = 4;
                continue :sw 4;
            },
            1004 => {
                if (self.state.quirks[6] and !self.state.has_global_palette) {
                    status = error_bad_palette;
                    continue :sw 1011;
                } else if (self.state.gc_has_transparent_index) {
                    _ = privSliceU8CopyFromSlice(@as([*]u8, &self.buffers.palettes[1])[0..1024], @as([*]u8, &self.buffers.palettes[0])[0..1024]);
                } else {
                    which_palette = 0;
                }
                continue :sw 1003;
            },
            1005 => {
                while (i < 256) {
                    self.buffers.palettes[1][@as(usize, @intCast(4 *% i))] = 0;
                    self.buffers.palettes[1][@as(usize, @intCast((4 *% i) +% 1))] = 0;
                    self.buffers.palettes[1][@as(usize, @intCast((4 *% i) +% 2))] = 0;
                    self.buffers.palettes[1][@as(usize, @intCast((4 *% i) +% 3))] = 255;
                    i +%= 1;
                }
                continue :sw 1003;
            },
            1006 => {
                if (i < num_palette_entries) continue :sw 1007 else continue :sw 1005;
            },
            1007 => {
                resume_point = 2;
                continue :sw 2;
            },
            1008 => {
                {
                    t_1 = peekU24BE(src_ptr);
                    src_ptr += 3;
                }
                continue :sw 1009;
            },
            1009 => {
                argb = t_1;
                argb |= 4278190080;
                self.buffers.palettes[1][@as(usize, @intCast(4 *% i))] = @as(u8, @truncate(argb));
                self.buffers.palettes[1][@as(usize, @intCast((4 *% i) +% 1))] = @as(u8, @truncate(argb >> 8));
                self.buffers.palettes[1][@as(usize, @intCast((4 *% i) +% 2))] = @as(u8, @truncate(argb >> 16));
                self.buffers.palettes[1][@as(usize, @intCast((4 *% i) +% 3))] = @as(u8, @truncate(argb >> 24));
                i +%= 1;
                continue :sw 1006;
            },
            1010 => {
                self.buffers.s_decode_id_part1.scratch = 0;
                resume_point = 3;
                continue :sw 3;
            },
            1011 => {
                src.meta.ri = byteDistance(src_ptr, src.data.ptr);
                return status;
            },
            1012 => {
                self.state.p_decode_id_part1 = 0;
                continue :sw 1011;
            },
            else => unreachable,
        }
    }

    fn decodeIdPart2(self: *Decoder, dst: *PixelBuffer, src: *IoBuffer, workbuf: []u8) Status {
        _ = workbuf;
        var t_0: u64 = 0;
        var o_0_v_r: ?*IoBuffer = null;
        var o_0_iop_v_r: [*]const u8 = emptyConstPtr(u8);
        var o_0_io0_v_r: [*]const u8 = emptyConstPtr(u8);
        var o_0_io1_v_r: [*]const u8 = emptyConstPtr(u8);
        var o_0_io2_v_r: [*]const u8 = emptyConstPtr(u8);
        var status: Status = Status.ok;
        var block_size: u64 = 0;
        var need_block_size: bool = false;
        var n_copied: u32 = 0;
        var n_compressed: u64 = 0;
        var u_r: IoBuffer = IoBuffer{};
        var v_r: *IoBuffer = &u_r;
        var r_ptr: [*]const u8 = emptyConstPtr(u8);
        var r_base: [*]const u8 = emptyConstPtr(u8);
        var r_start: [*]const u8 = emptyConstPtr(u8);
        var r_end: [*]const u8 = emptyConstPtr(u8);
        var mark: u64 = 0;
        var copy_status: Status = Status.ok;
        var src_ptr: [*]const u8 = emptyConstPtr(u8);
        var src_base: [*]const u8 = emptyConstPtr(u8);
        var src_start: [*]const u8 = emptyConstPtr(u8);
        var src_end: [*]const u8 = emptyConstPtr(u8);
        src_base = src.data.ptr;
        src_start = src_base + src.meta.ri;
        src_ptr = src_start;
        src_end = src_base + src.meta.wi;
        var resume_point: u32 = self.state.p_decode_id_part2;
        if (resume_point != 0) {
            block_size = self.buffers.s_decode_id_part2.block_size;
            need_block_size = self.buffers.s_decode_id_part2.need_block_size;
        }
        sw: switch (resume_point) {
            0 => {
                self.lzwInit();
                need_block_size = true;
                continue :sw 1003;
            },
            1 => {
                if (src_ptr == src_end) {
                    status = Status.suspension_short_read;
                    continue :sw 1006;
                }
                t_0 = @as(u64, src_ptr[0]);
                src_ptr += 1;
                block_size = t_0;
                continue :sw 1005;
            },
            2 => continue :sw 1008,
            3 => {
                if (self.buffers.s_decode_id_part2.scratch > (byteDistance(src_end, src_ptr))) {
                    self.buffers.s_decode_id_part2.scratch -%= byteDistance(src_end, src_ptr);
                    src_ptr = src_end;
                    status = Status.suspension_short_read;
                    continue :sw 1006;
                }
                src_ptr += @as(usize, @intCast(self.buffers.s_decode_id_part2.scratch));
                src.meta.ri = byteDistance(src_ptr, src.data.ptr);
                resume_point = 4;
                continue :sw 4;
            },
            4 => {
                status = self.skipBlocks(src);
                src_ptr = src.data.ptr + src.meta.ri;
                if (!status.isOk()) {
                    continue :sw 1006;
                }
                continue :sw 1019;
            },
            5 => {
                if (self.buffers.s_decode_id_part2.scratch > (byteDistance(src_end, src_ptr))) {
                    self.buffers.s_decode_id_part2.scratch -%= byteDistance(src_end, src_ptr);
                    src_ptr = src_end;
                    status = Status.suspension_short_read;
                    continue :sw 1006;
                }
                src_ptr += @as(usize, @intCast(self.buffers.s_decode_id_part2.scratch));
                src.meta.ri = byteDistance(src_ptr, src.data.ptr);
                resume_point = 6;
                continue :sw 6;
            },
            6 => {
                status = self.skipBlocks(src);
                src_ptr = src.data.ptr + src.meta.ri;
                if (!status.isOk()) {
                    continue :sw 1006;
                }
                continue :sw 1019;
            },
            1003 => {
                if (need_block_size) continue :sw 1004 else continue :sw 1005;
            },
            1004 => {
                need_block_size = false;
                resume_point = 1;
                continue :sw 1;
            },
            1005 => {
                if (block_size == 0) {
                    continue :sw 1019;
                }
                continue :sw 1008;
            },
            1006 => {
                self.state.p_decode_id_part2 = if (status.isSuspension()) resume_point else 0;
                self.buffers.s_decode_id_part2.block_size = block_size;
                self.buffers.s_decode_id_part2.need_block_size = need_block_size;
                continue :sw 1011;
            },
            1007 => {
                if (self.state.compressed_ri == self.state.compressed_wi) {
                    self.state.compressed_ri = 0;
                    self.state.compressed_wi = 0;
                }
                while (self.state.compressed_wi <= 3841) {
                    n_compressed = @as(u64, @min(block_size, byteDistance(src_end, src_ptr)));
                    if (n_compressed <= 0) {
                        break;
                    }
                    n_copied = privIoReaderLimitedCopyU32ToSlice(&src_ptr, src_end, @as(u32, @truncate(n_compressed)), self.buffers.compressed[@intCast(self.state.compressed_wi)..4096]);
                    self.state.compressed_wi +|= @as(u64, n_copied);
                    block_size -|= @as(u64, n_copied);
                    if (block_size > 0) {
                        break;
                    }
                    if (src_end == src_ptr) {
                        need_block_size = true;
                        break;
                    }
                    block_size = @as(u64, peekU8(src_ptr));
                    src_ptr += 1;
                }
                continue :sw 1013;
            },
            1008 => {
                if (src_end == src_ptr) continue :sw 1009 else continue :sw 1007;
            },
            1009 => {
                status = Status.suspension_short_read;
                resume_point = 2;
                continue :sw 1006;
            },
            1010 => {
                self.state.p_decode_id_part2 = 0;
                continue :sw 1011;
            },
            1011 => {
                src.meta.ri = byteDistance(src_ptr, src.data.ptr);
                return status;
            },
            1013 => {
                if ((self.state.compressed_ri > self.state.compressed_wi) or (self.state.compressed_wi > 4096)) {
                    status = error_internal_error_inconsistent_i_o;
                    continue :sw 1011;
                }
                {
                    o_0_v_r = v_r;
                    o_0_iop_v_r = r_ptr;
                    o_0_io0_v_r = r_base;
                    o_0_io1_v_r = r_start;
                    o_0_io2_v_r = r_end;
                    v_r = privIoReaderSet(&u_r, &r_ptr, &r_base, &r_start, &r_end, self.buffers.compressed[@intCast(self.state.compressed_ri)..@intCast(self.state.compressed_wi)], 0);
                    mark = byteDistance(r_ptr, r_base);
                    u_r.meta.ri = byteDistance(r_ptr, u_r.data.ptr);
                    self.lzwReadFrom(v_r);
                    r_ptr = u_r.data.ptr + u_r.meta.ri;
                    self.state.compressed_ri +|= privIoCountSince(mark, byteDistance(r_ptr, r_base));
                    v_r = o_0_v_r.?;
                    r_ptr = o_0_iop_v_r;
                    r_base = o_0_io0_v_r;
                    r_start = o_0_io1_v_r;
                    r_end = o_0_io2_v_r;
                }
                if (self.state.lzw_output_ri < self.state.lzw_output_wi) {
                    copy_status = self.copyToImageBuffer(dst, self.buffers.lzw_output[@as(usize, @intCast(self.state.lzw_output_ri))..@as(usize, @intCast(self.state.lzw_output_wi))]);
                    if (copy_status.isError()) {
                        status = copy_status;
                        continue :sw 1011;
                    }
                    self.state.lzw_output_ri = 0;
                    self.state.lzw_output_wi = 0;
                }
                if (self.state.lzw_read_from_return_value == 0) continue :sw 1014 else continue :sw 1016;
            },
            1014 => {
                self.state.ignored_but_affects_benchmarks = false;
                if (need_block_size or (block_size > 0)) continue :sw 1017 else continue :sw 1019;
            },
            1015 => {
                status = error_internal_error_inconsistent_i_o;
                continue :sw 1011;
            },
            1016 => {
                if (self.state.lzw_read_from_return_value == 1) continue :sw 1020 else continue :sw 1022;
            },
            1017 => {
                self.buffers.s_decode_id_part2.scratch = @as(u64, @as(u32, @truncate(block_size)));
                resume_point = 3;
                continue :sw 3;
            },
            1019 => {
                self.state.compressed_ri = 0;
                self.state.compressed_wi = 0;
                if (((self.state.dst_y < self.state.frame_rect_y1) and (self.state.frame_rect_x0 != self.state.frame_rect_x1)) and (self.state.frame_rect_y0 != self.state.frame_rect_y1)) {
                    status = Status.error_not_enough_data;
                    continue :sw 1011;
                }
                continue :sw 1010;
            },
            1020 => {
                {
                    continue :sw 1013;
                }
                continue :sw 1015;
            },
            1022 => {
                if (self.state.lzw_read_from_return_value == 2) continue :sw 1023 else continue :sw 1025;
            },
            1023 => {
                {
                    continue :sw 1003;
                }
                continue :sw 1015;
            },
            1025 => {
                if ((self.state.quirks[3] and (self.state.dst_y >= self.state.frame_rect_y1)) and (@as(u32, self.state.interlace) == 0)) continue :sw 1026 else continue :sw 1028;
            },
            1026 => {
                if (need_block_size or (block_size > 0)) continue :sw 1029 else continue :sw 1019;
            },
            1028 => {
                if (self.state.lzw_read_from_return_value == 3) {
                    status = error_truncated_input;
                    continue :sw 1011;
                } else if (self.state.lzw_read_from_return_value == 4) {
                    status = error_bad_lzw_code;
                    continue :sw 1011;
                }
                continue :sw 1015;
            },
            1029 => {
                self.buffers.s_decode_id_part2.scratch = @as(u64, @as(u32, @truncate(block_size)));
                resume_point = 5;
                continue :sw 5;
            },
            else => unreachable,
        }
    }

    fn copyToImageBuffer(self: *Decoder, pb: *PixelBuffer, src: []const u8) Status {
        var v_dst: []u8 = &.{};
        var v_src: []const u8 = &.{};
        var width_in_bytes: u64 = 0;
        var v_n: u64 = 0;
        var src_ri: u64 = 0;
        var pixfmt: PixelFormat = .{};
        var bytes_per_pixel: u32 = 0;
        var bits_per_pixel: u32 = 0;
        var tab: TableU8 = .{};
        var i: u64 = 0;
        var j: u64 = 0;
        var replicate_y0: u32 = 0;
        var replicate_y1: u32 = 0;
        var replicate_dst: []u8 = &.{};
        var replicate_src: []u8 = &.{};
        pixfmt = pb.pixelFormat();
        bits_per_pixel = pixfmt.bitsPerPixel();
        if ((bits_per_pixel & 7) != 0) {
            return Status.error_unsupported_option;
        }
        bytes_per_pixel = bits_per_pixel >> 3;
        width_in_bytes = @as(u64, self.state.width *% bytes_per_pixel);
        tab = pb.plane(0);
        while (src_ri < src.len) {
            v_src = subsliceI(src, src_ri);
            if (self.state.dst_y >= self.state.frame_rect_y1) {
                if (self.state.quirks[3]) {
                    return Status.ok;
                }
                return Status.error_too_much_data;
            }
            v_dst = privTableU8RowU32(tab, self.state.dst_y);
            if (self.state.dst_y >= self.state.height) {
                v_dst = subsliceJ(v_dst, 0);
            } else if (width_in_bytes < v_dst.len) {
                v_dst = subsliceJ(v_dst, width_in_bytes);
            }
            i = (@as(u64, self.state.dst_x)) *% (@as(u64, bytes_per_pixel));
            if (i < v_dst.len) {
                j = (@as(u64, self.state.frame_rect_x1)) *% (@as(u64, bytes_per_pixel));
                if ((i <= j) and (j <= v_dst.len)) {
                    v_dst = subsliceIJ(v_dst, i, j);
                } else {
                    v_dst = subsliceI(v_dst, i);
                }
                v_n = self.state.swizzler.swizzleInterleavedFromSlice(v_dst, self.buffers.dst_palette[0..1024], v_src);
                src_ri +|= v_n;
                self.state.dst_x +|= @as(u32, @truncate(v_n));
                self.state.dirty_max_excl_y = @as(u32, @max(self.state.dirty_max_excl_y, self.state.dst_y +| 1));
            }
            if (self.state.frame_rect_x1 <= self.state.dst_x) {
                self.state.dst_x = self.state.frame_rect_x0;
                if (@as(u32, self.state.interlace) == 0) {
                    self.state.dst_y +|= 1;
                    continue;
                }
                if (((self.state.num_decoded_frames_value == 0) and !self.state.gc_has_transparent_index) and (@as(u32, self.state.interlace) > 1)) {
                    replicate_src = privTableU8RowU32(tab, self.state.dst_y);
                    replicate_y0 = self.state.dst_y +| 1;
                    replicate_y1 = self.state.dst_y +| (@as(u32, INTERLACE_COUNT[@intCast(self.state.interlace)]));
                    replicate_y1 = @as(u32, @min(replicate_y1, self.state.frame_rect_y1));
                    while (replicate_y0 < replicate_y1) {
                        replicate_dst = privTableU8RowU32(tab, replicate_y0);
                        _ = privSliceU8CopyFromSlice(replicate_dst, replicate_src);
                        replicate_y0 +%= 1;
                    }
                    self.state.dirty_max_excl_y = @as(u32, @max(self.state.dirty_max_excl_y, replicate_y1));
                }
                self.state.dst_y +|= @as(u32, INTERLACE_DELTA[@intCast(self.state.interlace)]);
                while ((@as(u32, self.state.interlace) > 0) and (self.state.dst_y >= self.state.frame_rect_y1)) {
                    self.state.interlace -%= 1;
                    self.state.dst_y = self.state.frame_rect_y0 +| INTERLACE_START[@intCast(self.state.interlace)];
                }
                continue;
            }
            if (src.len == src_ri) {
                break;
            } else if (src.len < src_ri) {
                return error_internal_error_inconsistent_i_o;
            }
            v_n = @as(u64, self.state.frame_rect_x1 -% self.state.dst_x);
            v_n = @as(u64, @min(v_n, src.len -% src_ri));
            src_ri +|= v_n;
            self.state.dst_x +|= @as(u32, @truncate(v_n));
            if (self.state.frame_rect_x1 <= self.state.dst_x) {
                self.state.dst_x = self.state.frame_rect_x0;
                self.state.dst_y +|= @as(u32, INTERLACE_DELTA[@intCast(self.state.interlace)]);
                while ((@as(u32, self.state.interlace) > 0) and (self.state.dst_y >= self.state.frame_rect_y1)) {
                    self.state.interlace -%= 1;
                    self.state.dst_y = self.state.frame_rect_y0 +| INTERLACE_START[@intCast(self.state.interlace)];
                }
                continue;
            }
            if (src_ri != src.len) {
                return error_internal_error_inconsistent_i_o;
            }
            break;
        }
        return Status.ok;
    }

    fn lzwInit(self: *Decoder) void {
        var i: u32 = 0;
        self.state.lzw_literal_width = 8;
        if (self.state.lzw_pending_literal_width_plus_one > 0) {
            self.state.lzw_literal_width = self.state.lzw_pending_literal_width_plus_one -% 1;
        }
        self.state.lzw_clear_code = @as(u32, 1) << @intCast(self.state.lzw_literal_width);
        self.state.lzw_end_code = self.state.lzw_clear_code +% 1;
        self.state.lzw_save_code = self.state.lzw_end_code;
        self.state.lzw_prev_code = self.state.lzw_end_code;
        self.state.lzw_width = self.state.lzw_literal_width +% 1;
        self.state.lzw_bits = 0;
        self.state.lzw_n_bits = 0;
        self.state.lzw_output_ri = 0;
        self.state.lzw_output_wi = 0;
        i = 0;
        while (i < self.state.lzw_clear_code) {
            self.buffers.lzw_lm1s[@intCast(i)] = 0;
            self.buffers.lzw_suffixes[@intCast(i)][0] = @as(u8, @truncate(i));
            i +%= 1;
        }
        return;
    }

    fn lzwReadFrom(self: *Decoder, src: *IoBuffer) void {
        var clear_code: u32 = 0;
        var end_code: u32 = 0;
        var save_code: u32 = 0;
        var prev_code: u32 = 0;
        var v_width: u32 = 0;
        var v_bits: u32 = 0;
        var n_bits: u32 = 0;
        var output_wi: u32 = 0;
        var code: u32 = 0;
        var c: u32 = 0;
        var o: u32 = 0;
        var steps: u32 = 0;
        var first_byte: u8 = 0;
        var lm1_b: u16 = 0;
        var lm1_a: u16 = 0;
        var src_ptr: [*]const u8 = emptyConstPtr(u8);
        var src_base: [*]const u8 = emptyConstPtr(u8);
        var src_start: [*]const u8 = emptyConstPtr(u8);
        var src_end: [*]const u8 = emptyConstPtr(u8);
        src_base = src.data.ptr;
        src_start = src_base + src.meta.ri;
        src_ptr = src_start;
        src_end = src_base + src.meta.wi;
        clear_code = self.state.lzw_clear_code;
        end_code = self.state.lzw_end_code;
        save_code = self.state.lzw_save_code;
        prev_code = self.state.lzw_prev_code;
        v_width = self.state.lzw_width;
        v_bits = self.state.lzw_bits;
        n_bits = self.state.lzw_n_bits;
        output_wi = self.state.lzw_output_wi;
        while (true) {
            if (n_bits < v_width) {
                if ((byteDistance(src_end, src_ptr)) >= 4) {
                    v_bits |= peekU32LE(src_ptr) << @intCast(n_bits);
                    src_ptr += @as(usize, @intCast((31 -% n_bits) >> 3));
                    n_bits |= 24;
                } else if (src_end == src_ptr) {
                    if (src.meta.closed) {
                        self.state.lzw_read_from_return_value = 3;
                    } else {
                        self.state.lzw_read_from_return_value = 2;
                    }
                    break;
                } else {
                    v_bits |= (@as(u32, peekU8(src_ptr))) << @intCast(n_bits);
                    src_ptr += 1;
                    n_bits +%= 8;
                    if (n_bits >= v_width) {} else if (src_end == src_ptr) {
                        if (src.meta.closed) {
                            self.state.lzw_read_from_return_value = 3;
                        } else {
                            self.state.lzw_read_from_return_value = 2;
                        }
                        break;
                    } else {
                        v_bits |= (@as(u32, peekU8(src_ptr))) << @intCast(n_bits);
                        src_ptr += 1;
                        n_bits +%= 8;
                        if (n_bits < v_width) {
                            self.state.lzw_read_from_return_value = 5;
                            break;
                        }
                    }
                }
            }
            code = v_bits & (low_bits_mask__u32[@intCast(v_width)]);
            v_bits >>= @intCast(v_width);
            n_bits -%= v_width;
            if (code < clear_code) {
                self.buffers.lzw_output[@intCast(output_wi)] = @as(u8, @truncate(code));
                output_wi = (output_wi +% 1) & 8191;
                if (save_code <= 4095) {
                    lm1_a = @as(u16, @truncate(@as(u32, @as(u16, @truncate(@as(u32, self.buffers.lzw_lm1s[@intCast(prev_code)]) +% 1))) & 4095));
                    self.buffers.lzw_lm1s[@intCast(save_code)] = lm1_a;
                    if (@as(u32, @as(u16, @truncate(@as(u32, lm1_a) % 8))) != 0) {
                        self.state.lzw_prefixes[@intCast(save_code)] = self.state.lzw_prefixes[@intCast(prev_code)];
                        self.buffers.lzw_suffixes[save_code] = self.buffers.lzw_suffixes[prev_code];
                        self.buffers.lzw_suffixes[@intCast(save_code)][@as(usize, @intCast(@as(u16, @truncate(@as(u32, lm1_a) % 8))))] = @as(u8, @truncate(code));
                    } else {
                        self.state.lzw_prefixes[@intCast(save_code)] = @as(u16, @truncate(prev_code));
                        self.buffers.lzw_suffixes[@intCast(save_code)][0] = @as(u8, @truncate(code));
                    }
                    save_code +%= 1;
                    if (v_width < 12) {
                        v_width +%= 1 & (save_code >> @intCast(v_width));
                    }
                    prev_code = code;
                }
            } else if (code <= end_code) {
                if (code == end_code) {
                    self.state.lzw_read_from_return_value = 0;
                    break;
                }
                save_code = end_code;
                prev_code = end_code;
                v_width = self.state.lzw_literal_width +% 1;
            } else if (code <= save_code) {
                c = code;
                if (code == save_code) {
                    c = prev_code;
                }
                o = (output_wi +% ((@as(u32, self.buffers.lzw_lm1s[@intCast(c)])) & 4294967288)) & 8191;
                output_wi = ((output_wi +% 1) +% (@as(u32, self.buffers.lzw_lm1s[@intCast(c)]))) & 8191;
                steps = (@as(u32, self.buffers.lzw_lm1s[@intCast(c)])) >> 3;
                while (true) {
                    @memcpy((@as([*]u8, &self.buffers.lzw_output) + @as(usize, @intCast(o)))[0..8], self.buffers.lzw_suffixes[@intCast(c)][0..8]);
                    if (steps <= 0) {
                        break;
                    }
                    steps -%= 1;
                    o = (o -% 8) & 8191;
                    c = @as(u32, self.state.lzw_prefixes[@intCast(c)]);
                }
                first_byte = self.buffers.lzw_suffixes[@intCast(c)][0];
                if (code == save_code) {
                    self.buffers.lzw_output[@intCast(output_wi)] = first_byte;
                    output_wi = (output_wi +% 1) & 8191;
                }
                if (save_code <= 4095) {
                    lm1_b = @as(u16, @truncate(@as(u32, @as(u16, @truncate(@as(u32, self.buffers.lzw_lm1s[@intCast(prev_code)]) +% 1))) & 4095));
                    self.buffers.lzw_lm1s[@intCast(save_code)] = lm1_b;
                    if (@as(u32, @as(u16, @truncate(@as(u32, lm1_b) % 8))) != 0) {
                        self.state.lzw_prefixes[@intCast(save_code)] = self.state.lzw_prefixes[@intCast(prev_code)];
                        self.buffers.lzw_suffixes[save_code] = self.buffers.lzw_suffixes[prev_code];
                        self.buffers.lzw_suffixes[@intCast(save_code)][@as(usize, @intCast(@as(u16, @truncate(@as(u32, lm1_b) % 8))))] = first_byte;
                    } else {
                        self.state.lzw_prefixes[@intCast(save_code)] = @as(u16, @truncate(prev_code));
                        self.buffers.lzw_suffixes[@intCast(save_code)][0] = first_byte;
                    }
                    save_code +%= 1;
                    if (v_width < 12) {
                        v_width +%= 1 & (save_code >> @intCast(v_width));
                    }
                    prev_code = code;
                }
            } else {
                self.state.lzw_read_from_return_value = 4;
                break;
            }
            if (output_wi > 4095) {
                self.state.lzw_read_from_return_value = 1;
                break;
            }
        }
        if (self.state.lzw_read_from_return_value != 2) {
            while (n_bits >= 8) {
                n_bits -%= 8;
                if (@intFromPtr(src_ptr) > @intFromPtr(src_start)) {
                    src_ptr -= 1;
                } else {
                    self.state.lzw_read_from_return_value = 5;
                    break;
                }
            }
        }
        self.state.lzw_save_code = save_code;
        self.state.lzw_prev_code = prev_code;
        self.state.lzw_width = v_width;
        self.state.lzw_bits = v_bits;
        self.state.lzw_n_bits = n_bits;
        self.state.lzw_output_wi = output_wi;
        src.meta.ri = byteDistance(src_ptr, src.data.ptr);
        return;
    }
};
