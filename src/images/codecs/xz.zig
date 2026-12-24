// Copyright 2017 The Wuffs Authors. SPDX-License-Identifier: Apache-2.0 OR MIT

const std = @import("std");
const crc32 = @import("crc32.zig");
const crc64 = @import("crc64.zig");
const lzma = @import("lzma.zig");
const sha256 = @import("sha256.zig");
const base = @import("../base.zig");
const Bitvec256 = base.Bitvec256;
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
const peekU16LE = base.peekU16LE;
const peekU32LE = base.peekU32LE;
const peekU48LE = base.peekU48LE;
const peekU64BE = base.peekU64BE;
const peekU64LE = base.peekU64LE;
const peekU8 = base.peekU8;
const privIoCountSince = base.privIoCountSince;
const privIoSince = base.privIoSince;
const privIoWriterCopyFromSlice = base.privIoWriterCopyFromSlice;
const ptrDiffU8 = base.ptrDiffU8;
const sliceU8Writer = base.sliceU8Writer;
const statusReprEql = base.statusReprEql;
const subsliceI = base.subsliceI;

pub const error_bad_bcj_offset: Status = .{ .repr = "#xz: bad BCJ offset" };
pub const error_bad_block_header: Status = .{ .repr = "#xz: bad block header" };
pub const error_bad_checksum: Status = .{ .repr = "#xz: bad checksum" };
pub const error_bad_filter: Status = .{ .repr = "#xz: bad filter" };
pub const error_bad_footer: Status = .{ .repr = "#xz: bad footer" };
pub const error_bad_header: Status = .{ .repr = "#xz: bad header" };
pub const error_bad_header_concatenated_stream: Status = .{ .repr = "#xz: bad header (concatenated stream)" };
pub const error_bad_index: Status = .{ .repr = "#xz: bad index" };
pub const error_bad_padding: Status = .{ .repr = "#xz: bad padding" };
pub const error_truncated_input: Status = .{ .repr = "#xz: truncated input" };
pub const error_unsupported_checksum_algorithm: Status = .{ .repr = "#xz: unsupported checksum algorithm" };
pub const error_unsupported_filter: Status = .{ .repr = "#xz: unsupported filter" };
pub const error_unsupported_filter_combination: Status = .{ .repr = "#xz: unsupported filter combination" };
pub const error_internal_error_inconsistent_bcj_filter_state: Status = .{ .repr = "#xz: internal error: inconsistent BCJ filter state" };
pub const QUIRK_DECODE_STANDALONE_CONCATENATED_STREAMS = 1963655168;
pub const DECODER_DST_HISTORY_RETAIN_LENGTH_MAX_INCL_WORST_CASE = 0;
pub const DECODER_WORKBUF_LEN_MAX_INCL_WORST_CASE = 4294967568;
pub const QUIRKS_BASE = 1963655168;
const FILTER_04_X86_MASK_TO_ALLOWED_STATUS: [8]bool = .{ true, true, true, false, true, false, false, false };
const FILTER_04_X86_MASK_TO_BIT_NUM: [8]u8 = .{ 0, 1, 2, 2, 3, 3, 3, 3 };
const FILTER_04_X86_MASK_TO_XOR_OPERAND: [8]u32 = .{ 4294967295, 16777215, 65535, 65535, 255, 255, 255, 255 };
const FILTER_06_IA64_BRANCH_TABLE: [32]u8 = .{
    0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0,
    4, 4, 6, 6, 0, 0, 7, 7, 4, 4, 0, 0, 4, 4, 0, 0,
};
const CHECKSUM_LENGTH: [4]u8 = .{ 0, 4, 8, 32 };
const ZEROES: [3]u8 = .{ 0, 0, 0 };
const BCJ_OFFSET_ALIGNMENT: [12]u8 = .{ 0, 0, 0, 0, 1, 4, 16, 4, 2, 4, 4, 2 };

pub const Decoder = struct {
    state: struct {
        call_apply_non_final_filters: *const @TypeOf(applyNonFinalFiltersDefault) = applyNonFinalFiltersDefault,
        magic: u32 = 0,
        active_coroutine: u32 = 0,
        filters: [3]u32 = @splat(0),
        num_non_final_filters: u32 = 0,
        checksummer: u8 = 0,
        ignore_checksum: bool = false,
        standalone_format: bool = false,
        lzma_needs_reset: bool = false,
        block_has_compressed_size: bool = false,
        block_has_uncompressed_size: bool = false,
        bcj_undo_index: u8 = 0,
        bcj_pos: u32 = 0,
        bcj_x86_prev_mask: u32 = 0,
        block_compressed_size: u64 = 0,
        block_uncompressed_size: u64 = 0,
        compressed_size_for_index: u64 = 0,
        verification_have_hashed_sizes: [2]u32 = @splat(0),
        verification_want_hashed_sizes: [2]u32 = @splat(0),
        verification_have_total_sizes: [2]u64 = @splat(0),
        verification_want_total_sizes: [2]u64 = @splat(0),
        num_actual_blocks: u64 = 0,
        num_index_blocks: u64 = 0,
        index_block_compressed_size: u64 = 0,
        index_block_uncompressed_size: u64 = 0,
        backwards_size: u64 = 0,
        started_verify_index: bool = false,
        flags: u16 = 0,
        p_transform_io: u32 = 0,
        p_do_transform_io: u32 = 0,
        p_decode_block_header_with_padding: u32 = 0,
        p_decode_block_header_sans_padding: u32 = 0,
        p_verify_index: u32 = 0,
        p_verify_footer: u32 = 0,
    } = .{},
    buffers: struct {
        filter_data: [3][256]u8 = @splat(@splat(0)),
        crc32: crc32.IeeeHasher = .{},
        crc64: crc64.EcmaHasher = .{},
        sha256: sha256.Hasher = .{},
        lzma: lzma.Decoder = .{},
        s_do_transform_io: struct {
            checksum32_have: u32 = 0,
            checksum32_want: u32 = 0,
            checksum256_have: Bitvec256 = .{},
            compressed_size: u64 = 0,
            uncompressed_size: u64 = 0,
            scratch: u64 = 0,
        } = .{},
        s_decode_block_header_with_padding: struct {
            padded_size_have: u64 = 0,
            padded_size_want: u64 = 0,
        } = .{},
        s_decode_block_header_sans_padding: struct {
            flags: u8 = 0,
            filter_id: u8 = 0,
            shift: u32 = 0,
            f: u32 = 0,
            scratch: u64 = 0,
        } = .{},
        s_verify_index: struct {
            shift: u32 = 0,
        } = .{},
        s_verify_footer: struct {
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
        self.state.call_apply_non_final_filters = applyNonFinalFiltersDefault;
        {
            const z: Status = self.buffers.crc32.initialize(options);
            if (z.repr != null) {
                return z;
            }
        }
        {
            const z_1: Status = self.buffers.crc64.initialize(options);
            if (z_1.repr != null) {
                return z_1;
            }
        }
        {
            const z_2: Status = self.buffers.sha256.initialize(options);
            if (z_2.repr != null) {
                return z_2;
            }
        }
        {
            const z_3: Status = self.buffers.lzma.initialize(options);
            if (z_3.repr != null) {
                return z_3;
            }
        }
        self.state.magic = MAGIC_OK;
        return Status.ok;
    }

    fn applyNonFinalFilters(self: *Decoder, dst_slice: []u8) u8 {
        return self.state.call_apply_non_final_filters(self, dst_slice);
    }

    fn applyNonFinalFiltersDefault(self: *Decoder, dst_slice: []u8) u8 {
        var f: u32 = 0;
        var i: u64 = 0;
        var filter_id: u32 = 0;
        var delta_dist: u32 = 0;
        var delta_pos: u32 = 0;
        var c8: u8 = 0;
        if (self.state.num_non_final_filters <= 0) {
            return 0;
        }
        f = self.state.num_non_final_filters -% 1;
        while (true) {
            filter_id = self.state.filters[@intCast(f)] & 127;
            if (filter_id == 3) {
                delta_dist = ((self.state.filters[@intCast(f)] >> 8) & 255) +% 1;
                delta_pos = self.state.filters[@intCast(f)] >> 24;
                i = 0;
                while (i < dst_slice.len) {
                    c8 = dst_slice.ptr[@intCast(i)];
                    c8 +%= self.buffers.filter_data[@intCast(f)][@as(usize, @intCast((delta_dist +% delta_pos) & 255))];
                    self.buffers.filter_data[@intCast(f)][@as(usize, @intCast(delta_pos & 255))] = c8;
                    delta_pos -%= 1;
                    dst_slice.ptr[@intCast(i)] = c8;
                    i +%= 1;
                }
                self.state.filters[@intCast(f)] &= 65535;
                self.state.filters[@intCast(f)] |= delta_pos << 24;
            }
            if (f <= 0) {
                break;
            }
            f -%= 1;
        }
        return 0;
    }

    fn applyFilter04X86(self: *Decoder, dst_slice: []u8) u8 {
        var v_s: []u8 = &.{};
        var p: u32 = 0;
        var i: u64 = 0;
        var prev_pos: u64 = 0;
        var prev_mask: u32 = 0;
        var c8: u8 = 0;
        var v_src: u32 = 0;
        var v_dst: u32 = 0;
        var bit_num: u32 = 0;
        v_s = dst_slice;
        p = self.state.bcj_pos +% 5;
        prev_pos = 18446744073709551615;
        prev_mask = self.state.bcj_x86_prev_mask;
        while (v_s.len >= 5) {
            if (@as(u32, @as(u8, @truncate(@as(u32, v_s.ptr[0]) & 254))) != 232) {
                i +%= 1;
                p +%= 1;
                v_s = subsliceI(v_s, 1);
                continue;
            }
            prev_pos = i -% prev_pos;
            if (prev_pos > 3) {
                prev_mask = 0;
            } else if (prev_pos > 0) {
                prev_mask = (prev_mask << @intCast(prev_pos -% 1)) & 7;
                if (prev_mask != 0) {
                    c8 = v_s.ptr[@as(usize, @intCast(@as(u8, @truncate(4 -% @as(u32, FILTER_04_X86_MASK_TO_BIT_NUM[@as(usize, @intCast(prev_mask & 7))])))))];
                    if ((!(FILTER_04_X86_MASK_TO_ALLOWED_STATUS[@as(usize, @intCast(prev_mask & 7))]) or (@as(u32, c8) == 0)) or (@as(u32, c8) == 255)) {
                        prev_pos = i;
                        prev_mask = (prev_mask << 1) | 1;
                        i +%= 1;
                        p +%= 1;
                        v_s = subsliceI(v_s, 1);
                        continue;
                    }
                }
            }
            prev_pos = i;
            c8 = v_s.ptr[4];
            if ((@as(u32, c8) != 0) and (@as(u32, c8) != 255)) {
                prev_mask = (prev_mask << 1) | 1;
                i +%= 1;
                p +%= 1;
                v_s = subsliceI(v_s, 1);
                continue;
            }
            v_src = (((@as(u32, v_s.ptr[1])) | ((@as(u32, v_s.ptr[2])) << 8)) | ((@as(u32, v_s.ptr[3])) << 16)) | ((@as(u32, v_s.ptr[4])) << 24);
            while (true) {
                v_dst = v_src -% p;
                if (prev_mask == 0) {
                    break;
                }
                bit_num = @as(u32, FILTER_04_X86_MASK_TO_BIT_NUM[@as(usize, @intCast(prev_mask & 7))]);
                c8 = @as(u8, @truncate(v_dst >> @intCast(24 -% (bit_num *% 8))));
                if ((@as(u32, c8) != 0) and (@as(u32, c8) != 255)) {
                    break;
                }
                v_src = v_dst ^ FILTER_04_X86_MASK_TO_XOR_OPERAND[@as(usize, @intCast(prev_mask & 7))];
            }
            v_dst &= 33554431;
            v_dst |= 0 -% (v_dst & 16777216);
            v_s.ptr[1] = @as(u8, @truncate(v_dst));
            v_s.ptr[2] = @as(u8, @truncate(v_dst >> 8));
            v_s.ptr[3] = @as(u8, @truncate(v_dst >> 16));
            v_s.ptr[4] = @as(u8, @truncate(v_dst >> 24));
            i +%= 5;
            p +%= 5;
            v_s = subsliceI(v_s, 5);
        }
        prev_pos = i -% prev_pos;
        if (prev_pos > 3) {
            self.state.bcj_x86_prev_mask = 0;
        } else if (prev_pos > 0) {
            self.state.bcj_x86_prev_mask = prev_mask << @intCast(prev_pos -% 1);
        }
        self.state.bcj_pos = p -% 5;
        return @as(u8, @truncate(v_s.len));
    }

    fn applyFilter05Powerpc(self: *Decoder, dst_slice: []u8) u8 {
        var v_s: []u8 = &.{};
        var p: u32 = 0;
        var v_x: u32 = 0;
        v_s = dst_slice;
        p = self.state.bcj_pos;
        while (v_s.len >= 4) {
            v_x = ((((@as(u32, v_s.ptr[0])) << 24) | ((@as(u32, v_s.ptr[1])) << 16)) | ((@as(u32, v_s.ptr[2])) << 8)) | (@as(u32, v_s.ptr[3]));
            if ((v_x & 4227858435) == 1207959553) {
                v_x = (((v_x & 67108860) -% p) & 67108860) | 1207959553;
                v_s.ptr[0] = @as(u8, @truncate(v_x >> 24));
                v_s.ptr[1] = @as(u8, @truncate(v_x >> 16));
                v_s.ptr[2] = @as(u8, @truncate(v_x >> 8));
                v_s.ptr[3] = @as(u8, @truncate(v_x));
            }
            p +%= 4;
            v_s = subsliceI(v_s, 4);
        }
        self.state.bcj_pos = p;
        return @as(u8, @truncate(v_s.len));
    }

    fn applyFilter06Ia64(self: *Decoder, dst_slice: []u8) u8 {
        var v_s: []u8 = &.{};
        var p: u32 = 0;
        var mask: u32 = 0;
        var slot: u32 = 0;
        var bit_pos: u32 = 0;
        var byte_pos: u32 = 0;
        var bit_res: u32 = 0;
        var v_x: u64 = 0;
        var j: u32 = 0;
        var norm: u64 = 0;
        var addr: u32 = 0;
        v_s = dst_slice;
        p = self.state.bcj_pos;
        while (v_s.len >= 16) {
            mask = @as(u32, FILTER_06_IA64_BRANCH_TABLE[@as(usize, @intCast(@as(u8, @truncate(@as(u32, v_s.ptr[0]) & 31))))]);
            slot = 0;
            while (true) {
                __do_1: {
                    if (((mask >> @intCast(slot)) & 1) == 0) {
                        break :__do_1;
                    }
                    bit_pos = (slot *% 41) +% 5;
                    byte_pos = bit_pos >> 3;
                    bit_res = bit_pos & 7;
                    v_x = 0;
                    j = 0;
                    while (j < 6) {
                        v_x |= (@as(u64, v_s.ptr[@as(usize, @intCast(j +% byte_pos))])) << @intCast(8 *% j);
                        j +%= 1;
                    }
                    norm = v_x >> @intCast(bit_res);
                    if ((((norm >> 37) & 15) != 5) or (((norm >> 9) & 7) != 0)) {
                        break :__do_1;
                    }
                    addr = @as(u32, @truncate((norm >> 13) & 1048575));
                    addr |= (@as(u32, @truncate((norm >> 36) & 1))) << 20;
                    addr <<= 4;
                    addr -%= p;
                    addr >>= 4;
                    norm &= 18446743996400148479;
                    norm |= (@as(u64, addr & 1048575)) << 13;
                    norm |= (@as(u64, addr & 1048576)) << 16;
                    v_x &= (@as(u64, 1) << @intCast(bit_res)) -% 1;
                    v_x |= norm << @intCast(bit_res);
                    j = 0;
                    while (j < 6) {
                        v_s.ptr[@as(usize, @intCast(j +% byte_pos))] = @as(u8, @truncate(v_x >> @intCast(8 *% j)));
                        j +%= 1;
                    }
                }
                if (slot >= 2) {
                    break;
                }
                slot +%= 1;
            }
            p +%= 16;
            v_s = subsliceI(v_s, 16);
        }
        self.state.bcj_pos = p;
        return @as(u8, @truncate(v_s.len));
    }

    fn applyFilter07Arm(self: *Decoder, dst_slice: []u8) u8 {
        var v_s: []u8 = &.{};
        var p: u32 = 0;
        var v_x: u32 = 0;
        v_s = dst_slice;
        p = self.state.bcj_pos +% 8;
        while (v_s.len >= 4) {
            if (@as(u32, v_s.ptr[3]) == 235) {
                v_x = (((@as(u32, v_s.ptr[0])) | ((@as(u32, v_s.ptr[1])) << 8)) | ((@as(u32, v_s.ptr[2])) << 16)) | ((@as(u32, v_s.ptr[3])) << 24);
                v_x = (((v_x & 16777215) << 2) -% p) >> 2;
                v_s.ptr[0] = @as(u8, @truncate(v_x));
                v_s.ptr[1] = @as(u8, @truncate(v_x >> 8));
                v_s.ptr[2] = @as(u8, @truncate(v_x >> 16));
            }
            p +%= 4;
            v_s = subsliceI(v_s, 4);
        }
        self.state.bcj_pos = p -% 8;
        return @as(u8, @truncate(v_s.len));
    }

    fn applyFilter08Armthumb(self: *Decoder, dst_slice: []u8) u8 {
        var v_s: []u8 = &.{};
        var p: u32 = 0;
        var v_x: u32 = 0;
        var y: u32 = 0;
        v_s = dst_slice;
        p = self.state.bcj_pos +% 4;
        while (v_s.len >= 4) {
            v_x = (((@as(u32, v_s.ptr[0])) | ((@as(u32, v_s.ptr[1])) << 8)) | ((@as(u32, v_s.ptr[2])) << 16)) | ((@as(u32, v_s.ptr[3])) << 24);
            if ((v_x & 4160813056) != 4160811008) {
                p +%= 2;
                v_s = subsliceI(v_s, 2);
                continue;
            }
            y = ((((@as(u32, @as(u8, @truncate(@as(u32, v_s.ptr[0]) & 255)))) << 11) | ((@as(u32, @as(u8, @truncate(@as(u32, v_s.ptr[1]) & 7)))) << 19)) | (@as(u32, @as(u8, @truncate(@as(u32, v_s.ptr[2]) & 255))))) | ((@as(u32, @as(u8, @truncate(@as(u32, v_s.ptr[3]) & 7)))) << 8);
            y = ((y << 1) -% p) >> 1;
            v_s.ptr[0] = @as(u8, @truncate(y >> 11));
            v_s.ptr[1] = @as(u8, @truncate(((y >> 19) & 7) | 240));
            v_s.ptr[2] = @as(u8, @truncate(y));
            v_s.ptr[3] = @as(u8, @truncate(((y >> 8) & 7) | 248));
            p +%= 4;
            v_s = subsliceI(v_s, 4);
        }
        self.state.bcj_pos = p -% 4;
        return @as(u8, @truncate(v_s.len));
    }

    fn applyFilter09Sparc(self: *Decoder, dst_slice: []u8) u8 {
        var v_s: []u8 = &.{};
        var p: u32 = 0;
        var v_x: u32 = 0;
        v_s = dst_slice;
        p = self.state.bcj_pos;
        while (v_s.len >= 4) {
            v_x = ((((@as(u32, v_s.ptr[0])) << 24) | ((@as(u32, v_s.ptr[1])) << 16)) | ((@as(u32, v_s.ptr[2])) << 8)) | (@as(u32, v_s.ptr[3]));
            if (((v_x >> 22) == 256) or ((v_x >> 22) == 511)) {
                v_x = ((v_x << 2) -% p) >> 2;
                v_x = ((1073741824 -% (v_x & 4194304)) | 1073741824) | (v_x & 4194303);
                v_s.ptr[0] = @as(u8, @truncate(v_x >> 24));
                v_s.ptr[1] = @as(u8, @truncate(v_x >> 16));
                v_s.ptr[2] = @as(u8, @truncate(v_x >> 8));
                v_s.ptr[3] = @as(u8, @truncate(v_x));
            }
            p +%= 4;
            v_s = subsliceI(v_s, 4);
        }
        self.state.bcj_pos = p;
        return @as(u8, @truncate(v_s.len));
    }

    fn applyFilter0aArm64(self: *Decoder, dst_slice: []u8) u8 {
        var v_s: []u8 = &.{};
        var p: u32 = 0;
        var v_x: u32 = 0;
        var y: u32 = 0;
        v_s = dst_slice;
        p = self.state.bcj_pos;
        while (v_s.len >= 4) {
            v_x = (((@as(u32, v_s.ptr[0])) | ((@as(u32, v_s.ptr[1])) << 8)) | ((@as(u32, v_s.ptr[2])) << 16)) | ((@as(u32, v_s.ptr[3])) << 24);
            if ((v_x >> 26) == 37) {
                y = v_x -% (p >> 2);
                v_x = 2483027968 | (y & 67108863);
                v_s.ptr[0] = @as(u8, @truncate(v_x));
                v_s.ptr[1] = @as(u8, @truncate(v_x >> 8));
                v_s.ptr[2] = @as(u8, @truncate(v_x >> 16));
                v_s.ptr[3] = @as(u8, @truncate(v_x >> 24));
            } else if ((v_x & 2667577344) == 2415919104) {
                y = ((v_x >> 29) & 3) | ((v_x >> 3) & 2097148);
                if (((y +% 131072) & 1835008) == 0) {
                    y -%= p >> 12;
                    v_x &= 2415919135;
                    v_x |= (y & 3) << 29;
                    v_x |= (y & 262140) << 3;
                    v_x |= (0 -% (y & 131072)) & 14680064;
                    v_s.ptr[0] = @as(u8, @truncate(v_x));
                    v_s.ptr[1] = @as(u8, @truncate(v_x >> 8));
                    v_s.ptr[2] = @as(u8, @truncate(v_x >> 16));
                    v_s.ptr[3] = @as(u8, @truncate(v_x >> 24));
                }
            }
            p +%= 4;
            v_s = subsliceI(v_s, 4);
        }
        self.state.bcj_pos = p;
        return @as(u8, @truncate(v_s.len));
    }

    fn applyFilter0bRiscv(self: *Decoder, dst_slice: []u8) u8 {
        var v_s: []u8 = &.{};
        var p: u32 = 0;
        var v_x: u32 = 0;
        var x27: u32 = 0;
        var y: u32 = 0;
        var addr: u32 = 0;
        v_s = dst_slice;
        p = self.state.bcj_pos;
        while (v_s.len >= 8) {
            if (@as(u32, v_s.ptr[0]) == 239) {
                if (@as(u32, @as(u8, @truncate(@as(u32, v_s.ptr[1]) & 13))) != 0) {
                    p +%= 2;
                    v_s = subsliceI(v_s, 2);
                    continue;
                }
                addr = (((@as(u32, @as(u8, @truncate(@as(u32, v_s.ptr[1]) & 240)))) << 13) | ((@as(u32, v_s.ptr[2])) << 9)) | ((@as(u32, v_s.ptr[3])) << 1);
                addr -%= p;
                v_s.ptr[1] = @as(u8, @bitCast(@as(i8, @truncate(@as(i32, @as(u8, @truncate(@as(u32, v_s.ptr[1]) & 15))) | @as(i32, @as(u8, @truncate((addr >> 8) & 240)))))));
                v_s.ptr[2] = @as(u8, @truncate((((addr >> 16) & 15) | ((addr >> 7) & 16)) | ((addr << 4) & 224)));
                v_s.ptr[3] = @as(u8, @truncate(((addr >> 4) & 127) | ((addr >> 13) & 128)));
                p +%= 4;
                v_s = subsliceI(v_s, 4);
                continue;
            } else if (@as(u32, @as(u8, @truncate(@as(u32, v_s.ptr[0]) & 127))) == 23) {
                v_x = (((@as(u32, v_s.ptr[0])) | ((@as(u32, v_s.ptr[1])) << 8)) | ((@as(u32, v_s.ptr[2])) << 16)) | ((@as(u32, v_s.ptr[3])) << 24);
                if ((v_x & 3712) != 0) {
                    y = (((@as(u32, v_s.ptr[4])) | ((@as(u32, v_s.ptr[5])) << 8)) | ((@as(u32, v_s.ptr[6])) << 16)) | ((@as(u32, v_s.ptr[7])) << 24);
                    if ((((v_x << 8) ^ (y -% 3)) & 1015811) != 0) {
                        p +%= 6;
                        v_s = subsliceI(v_s, 6);
                        continue;
                    }
                    addr = (v_x & 4294963200) | (y >> 20);
                    v_x = 279 | (y << 12);
                    v_s.ptr[0] = @as(u8, @truncate(v_x));
                    v_s.ptr[1] = @as(u8, @truncate(v_x >> 8));
                    v_s.ptr[2] = @as(u8, @truncate(v_x >> 16));
                    v_s.ptr[3] = @as(u8, @truncate(v_x >> 24));
                    v_s.ptr[4] = @as(u8, @truncate(addr));
                    v_s.ptr[5] = @as(u8, @truncate(addr >> 8));
                    v_s.ptr[6] = @as(u8, @truncate(addr >> 16));
                    v_s.ptr[7] = @as(u8, @truncate(addr >> 24));
                    p +%= 8;
                    v_s = subsliceI(v_s, 8);
                    continue;
                }
                x27 = v_x >> 27;
                if (((v_x -% 12567) << 18) >= (x27 & 29)) {
                    p +%= 4;
                    v_s = subsliceI(v_s, 4);
                    continue;
                }
                addr = ((((@as(u32, v_s.ptr[4])) << 24) | ((@as(u32, v_s.ptr[5])) << 16)) | ((@as(u32, v_s.ptr[6])) << 8)) | (@as(u32, v_s.ptr[7]));
                addr -%= p;
                y = (v_x >> 12) | (addr << 20);
                v_x = (23 | (x27 << 7)) | ((addr +% 2048) & 4294963200);
                v_s.ptr[0] = @as(u8, @truncate(v_x));
                v_s.ptr[1] = @as(u8, @truncate(v_x >> 8));
                v_s.ptr[2] = @as(u8, @truncate(v_x >> 16));
                v_s.ptr[3] = @as(u8, @truncate(v_x >> 24));
                v_s.ptr[4] = @as(u8, @truncate(y));
                v_s.ptr[5] = @as(u8, @truncate(y >> 8));
                v_s.ptr[6] = @as(u8, @truncate(y >> 16));
                v_s.ptr[7] = @as(u8, @truncate(y >> 24));
                p +%= 8;
                v_s = subsliceI(v_s, 8);
                continue;
            }
            p +%= 2;
            v_s = subsliceI(v_s, 2);
        }
        self.state.bcj_pos = p;
        return @as(u8, @truncate(v_s.len));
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
        if (key == 2) {
            if (self.state.ignore_checksum) {
                return 1;
            }
        } else if (key == 1963655168) {
            if (self.state.standalone_format) {
                return 1;
            }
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
        } else if (key == 1963655168) {
            self.state.standalone_format = value > 0;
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
        var t_1: u64 = 0;
        var t_2: Status = .{};
        var t_3: u32 = 0;
        var t_6: u8 = 0;
        var t_7: u32 = 0;
        var t_8: u64 = 0;
        var t_9: u64 = 0;
        var t_10: u64 = 0;
        var t_11: u64 = 0;
        var t_12: u64 = 0;
        var t_13: Status = .{};
        var t_14: u8 = 0;
        var t_15: u32 = 0;
        var t_16: u32 = 0;
        var t_17: Status = .{};
        var t_18: u16 = 0;
        var status: Status = Status.ok;
        var header_magic: u64 = 0;
        var dmark: u64 = 0;
        var smark: u64 = 0;
        var v_i8: u8 = 0;
        var v_status: Status = Status.ok;
        var checksum32_have: u32 = 0;
        var checksum32_want: u32 = 0;
        var checksum64_have: u64 = 0;
        var checksum64_want: u64 = 0;
        var checksum256_have: Bitvec256 = .{};
        var compressed_size: u64 = 0;
        var uncompressed_size: u64 = 0;
        var hash: u32 = 0;
        var c8: u8 = 0;
        var c32: u32 = 0;
        var footer_magic: u16 = 0;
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
            checksum32_have = self.buffers.s_do_transform_io.checksum32_have;
            checksum32_want = self.buffers.s_do_transform_io.checksum32_want;
            checksum256_have = self.buffers.s_do_transform_io.checksum256_have;
            compressed_size = self.buffers.s_do_transform_io.compressed_size;
            uncompressed_size = self.buffers.s_do_transform_io.uncompressed_size;
        }
        sw: switch (resume_point) {
            0 => continue :sw 1002,
            1 => {
                if (ptrDiffU8(src_end, src_ptr) >= 6) continue :sw 1003 else continue :sw 1005;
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
                    if (num_bits_0 == 40) {
                        t_0 = scratch.*;
                        break;
                    }
                    num_bits_0 +%= 8;
                    scratch.* |= (@as(u64, num_bits_0)) << 56;
                }
                continue :sw 1004;
            },
            3 => {
                if (ptrDiffU8(src_end, src_ptr) >= 6) continue :sw 1008 else continue :sw 1010;
            },
            4 => {
                while (true) {
                    if (src_ptr == src_end) {
                        status = Status.suspension_short_read;
                        continue :sw 1006;
                    }
                    const scratch_1: *u64 = &self.buffers.s_do_transform_io.scratch;
                    var num_bits_1: u32 = @as(u32, @truncate(scratch_1.* >> 56));
                    scratch_1.* <<= 8;
                    scratch_1.* >>= 8;
                    scratch_1.* |= (@as(u64, src_ptr[0])) << @intCast(num_bits_1);
                    src_ptr += 1;
                    if (num_bits_1 == 40) {
                        t_1 = scratch_1.*;
                        break;
                    }
                    num_bits_1 +%= 8;
                    scratch_1.* |= (@as(u64, num_bits_1)) << 56;
                }
                continue :sw 1009;
            },
            5 => continue :sw 1012,
            6 => continue :sw 1018,
            7 => {
                if (ptrDiffU8(src_end, src_ptr) >= 4) continue :sw 1019 else continue :sw 1021;
            },
            8 => {
                while (true) {
                    if (src_ptr == src_end) {
                        status = Status.suspension_short_read;
                        continue :sw 1006;
                    }
                    const scratch_2: *u64 = &self.buffers.s_do_transform_io.scratch;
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
                continue :sw 1020;
            },
            9, 10 => continue :sw 1023,
            11 => {
                if (src_ptr == src_end) {
                    status = Status.suspension_short_read;
                    continue :sw 1006;
                }
                t_6 = src_ptr[0];
                src_ptr += 1;
                c8 = t_6;
                if (@as(u32, c8) != 0) {
                    status = error_bad_padding;
                    continue :sw 1007;
                }
                compressed_size +%= 1;
                continue :sw 1027;
            },
            12 => {
                if (self.buffers.s_do_transform_io.scratch > (byteDistance(src_end, src_ptr))) {
                    self.buffers.s_do_transform_io.scratch -%= byteDistance(src_end, src_ptr);
                    src_ptr = src_end;
                    status = Status.suspension_short_read;
                    continue :sw 1006;
                }
                src_ptr += @as(usize, @intCast(self.buffers.s_do_transform_io.scratch));
                continue :sw 1012;
            },
            13 => {
                if (ptrDiffU8(src_end, src_ptr) >= 4) continue :sw 1035 else continue :sw 1037;
            },
            14 => {
                while (true) {
                    if (src_ptr == src_end) {
                        status = Status.suspension_short_read;
                        continue :sw 1006;
                    }
                    const scratch_3: *u64 = &self.buffers.s_do_transform_io.scratch;
                    var num_bits_7: u32 = @as(u32, @truncate(scratch_3.* >> 56));
                    scratch_3.* <<= 8;
                    scratch_3.* >>= 8;
                    scratch_3.* |= (@as(u64, src_ptr[0])) << @intCast(num_bits_7);
                    src_ptr += 1;
                    if (num_bits_7 == 24) {
                        t_7 = @as(u32, @truncate(scratch_3.*));
                        break;
                    }
                    num_bits_7 +%= 8;
                    scratch_3.* |= (@as(u64, num_bits_7)) << 56;
                }
                continue :sw 1036;
            },
            15 => {
                if (ptrDiffU8(src_end, src_ptr) >= 8) continue :sw 1041 else continue :sw 1043;
            },
            16 => {
                while (true) {
                    if (src_ptr == src_end) {
                        status = Status.suspension_short_read;
                        continue :sw 1006;
                    }
                    const scratch_4: *u64 = &self.buffers.s_do_transform_io.scratch;
                    var num_bits_8: u32 = @as(u32, @truncate(scratch_4.* >> 56));
                    scratch_4.* <<= 8;
                    scratch_4.* >>= 8;
                    scratch_4.* |= (@as(u64, src_ptr[0])) << @intCast(num_bits_8);
                    src_ptr += 1;
                    if (num_bits_8 == 56) {
                        t_8 = scratch_4.*;
                        break;
                    }
                    num_bits_8 +%= 8;
                    scratch_4.* |= (@as(u64, num_bits_8)) << 56;
                }
                continue :sw 1042;
            },
            17 => {
                if (ptrDiffU8(src_end, src_ptr) >= 8) continue :sw 1046 else continue :sw 1048;
            },
            18 => {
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
                    if (num_bits_9 == 56) {
                        t_9 = scratch_5.* >> 0;
                        break;
                    }
                    num_bits_9 +%= 8;
                    scratch_5.* |= @as(u64, num_bits_9);
                }
                continue :sw 1047;
            },
            19 => {
                if (ptrDiffU8(src_end, src_ptr) >= 8) continue :sw 1049 else continue :sw 1051;
            },
            20 => {
                while (true) {
                    if (src_ptr == src_end) {
                        status = Status.suspension_short_read;
                        continue :sw 1006;
                    }
                    const scratch_6: *u64 = &self.buffers.s_do_transform_io.scratch;
                    var num_bits_10: u32 = @as(u32, @truncate(scratch_6.* & 255));
                    scratch_6.* >>= 8;
                    scratch_6.* <<= 8;
                    scratch_6.* |= (@as(u64, src_ptr[0])) << @intCast(56 -% num_bits_10);
                    src_ptr += 1;
                    if (num_bits_10 == 56) {
                        t_10 = scratch_6.* >> 0;
                        break;
                    }
                    num_bits_10 +%= 8;
                    scratch_6.* |= @as(u64, num_bits_10);
                }
                continue :sw 1050;
            },
            21 => {
                if (ptrDiffU8(src_end, src_ptr) >= 8) continue :sw 1052 else continue :sw 1054;
            },
            22 => {
                while (true) {
                    if (src_ptr == src_end) {
                        status = Status.suspension_short_read;
                        continue :sw 1006;
                    }
                    const scratch_7: *u64 = &self.buffers.s_do_transform_io.scratch;
                    var num_bits_11: u32 = @as(u32, @truncate(scratch_7.* & 255));
                    scratch_7.* >>= 8;
                    scratch_7.* <<= 8;
                    scratch_7.* |= (@as(u64, src_ptr[0])) << @intCast(56 -% num_bits_11);
                    src_ptr += 1;
                    if (num_bits_11 == 56) {
                        t_11 = scratch_7.* >> 0;
                        break;
                    }
                    num_bits_11 +%= 8;
                    scratch_7.* |= @as(u64, num_bits_11);
                }
                continue :sw 1053;
            },
            23 => {
                if (ptrDiffU8(src_end, src_ptr) >= 8) continue :sw 1055 else continue :sw 1057;
            },
            24 => {
                while (true) {
                    if (src_ptr == src_end) {
                        status = Status.suspension_short_read;
                        continue :sw 1006;
                    }
                    const scratch_8: *u64 = &self.buffers.s_do_transform_io.scratch;
                    var num_bits_12: u32 = @as(u32, @truncate(scratch_8.* & 255));
                    scratch_8.* >>= 8;
                    scratch_8.* <<= 8;
                    scratch_8.* |= (@as(u64, src_ptr[0])) << @intCast(56 -% num_bits_12);
                    src_ptr += 1;
                    if (num_bits_12 == 56) {
                        t_12 = scratch_8.* >> 0;
                        break;
                    }
                    num_bits_12 +%= 8;
                    scratch_8.* |= @as(u64, num_bits_12);
                }
                continue :sw 1056;
            },
            25 => continue :sw 1059,
            26 => {
                if (src_ptr == src_end) {
                    status = Status.suspension_short_read;
                    continue :sw 1006;
                }
                t_14 = src_ptr[0];
                src_ptr += 1;
                c8 = t_14;
                if (@as(u32, c8) != 0) {
                    status = error_bad_index;
                    continue :sw 1007;
                }
                self.state.backwards_size +%= 1;
                continue :sw 1061;
            },
            27 => {
                if (ptrDiffU8(src_end, src_ptr) >= 4) continue :sw 1063 else continue :sw 1065;
            },
            28 => {
                while (true) {
                    if (src_ptr == src_end) {
                        status = Status.suspension_short_read;
                        continue :sw 1006;
                    }
                    const scratch_9: *u64 = &self.buffers.s_do_transform_io.scratch;
                    var num_bits_15: u32 = @as(u32, @truncate(scratch_9.* >> 56));
                    scratch_9.* <<= 8;
                    scratch_9.* >>= 8;
                    scratch_9.* |= (@as(u64, src_ptr[0])) << @intCast(num_bits_15);
                    src_ptr += 1;
                    if (num_bits_15 == 24) {
                        t_15 = @as(u32, @truncate(scratch_9.*));
                        break;
                    }
                    num_bits_15 +%= 8;
                    scratch_9.* |= (@as(u64, num_bits_15)) << 56;
                }
                continue :sw 1064;
            },
            29 => {
                if (ptrDiffU8(src_end, src_ptr) >= 4) continue :sw 1066 else continue :sw 1068;
            },
            30 => {
                while (true) {
                    if (src_ptr == src_end) {
                        status = Status.suspension_short_read;
                        continue :sw 1006;
                    }
                    const scratch_10: *u64 = &self.buffers.s_do_transform_io.scratch;
                    var num_bits_16: u32 = @as(u32, @truncate(scratch_10.* >> 56));
                    scratch_10.* <<= 8;
                    scratch_10.* >>= 8;
                    scratch_10.* |= (@as(u64, src_ptr[0])) << @intCast(num_bits_16);
                    src_ptr += 1;
                    if (num_bits_16 == 24) {
                        t_16 = @as(u32, @truncate(scratch_10.*));
                        break;
                    }
                    num_bits_16 +%= 8;
                    scratch_10.* |= (@as(u64, num_bits_16)) << 56;
                }
                continue :sw 1067;
            },
            31 => continue :sw 1070,
            32 => {
                if (ptrDiffU8(src_end, src_ptr) >= 2) continue :sw 1071 else continue :sw 1073;
            },
            33 => {
                while (true) {
                    if (src_ptr == src_end) {
                        status = Status.suspension_short_read;
                        continue :sw 1006;
                    }
                    const scratch_11: *u64 = &self.buffers.s_do_transform_io.scratch;
                    var num_bits_18: u32 = @as(u32, @truncate(scratch_11.* >> 56));
                    scratch_11.* <<= 8;
                    scratch_11.* >>= 8;
                    scratch_11.* |= (@as(u64, src_ptr[0])) << @intCast(num_bits_18);
                    src_ptr += 1;
                    if (num_bits_18 == 8) {
                        t_18 = @as(u16, @truncate(scratch_11.*));
                        break;
                    }
                    num_bits_18 +%= 8;
                    scratch_11.* |= (@as(u64, num_bits_18)) << 56;
                }
                continue :sw 1072;
            },
            34 => continue :sw 1077,
            1002 => {
                resume_point = 1;
                continue :sw 1;
            },
            1003 => {
                {
                    t_0 = peekU48LE(src_ptr);
                    src_ptr += 6;
                }
                continue :sw 1004;
            },
            1004 => {
                header_magic = t_0;
                if (header_magic != 388031461373) {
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
                self.buffers.s_do_transform_io.checksum32_have = checksum32_have;
                self.buffers.s_do_transform_io.checksum32_want = checksum32_want;
                self.buffers.s_do_transform_io.checksum256_have = checksum256_have;
                self.buffers.s_do_transform_io.compressed_size = compressed_size;
                self.buffers.s_do_transform_io.uncompressed_size = uncompressed_size;
                continue :sw 1007;
            },
            1007 => {
                dst.meta.wi = byteDistance(dst_ptr, dst.data.ptr);
                src.meta.ri = byteDistance(src_ptr, src.data.ptr);
                return status;
            },
            1008 => {
                {
                    t_1 = peekU48LE(src_ptr);
                    src_ptr += 6;
                }
                continue :sw 1009;
            },
            1009 => {
                header_magic = t_1;
                if (header_magic == 72400582410240) {
                    self.state.checksummer = 0;
                } else if (header_magic == 60327687946496) {
                    self.state.checksummer = 1;
                } else if (header_magic == 77742513456128) {
                    self.state.checksummer = 2;
                } else if (header_magic == 177077137508864) {
                    self.state.checksummer = 3;
                } else if ((header_magic & 61695) != 0) {
                    status = error_bad_header;
                    continue :sw 1007;
                } else {
                    header_magic = 15 & (header_magic >> 8);
                    if ((((header_magic != 0) and (header_magic != 1)) and (header_magic != 4)) and (header_magic != 10)) {
                        status = error_unsupported_checksum_algorithm;
                        continue :sw 1007;
                    }
                    status = error_bad_checksum;
                    continue :sw 1007;
                }
                self.state.flags = @as(u16, @truncate(header_magic));
                self.state.num_actual_blocks = 0;
                continue :sw 1012;
            },
            1010 => {
                self.buffers.s_do_transform_io.scratch = 0;
                resume_point = 4;
                continue :sw 4;
            },
            1011 => {
                self.state.backwards_size = 0;
                if (!self.state.ignore_checksum) {
                    _ = self.buffers.crc32.initialize(2);
                }
                continue :sw 1059;
            },
            1012 => {
                if (src_end == src_ptr) continue :sw 1013 else continue :sw 1015;
            },
            1013 => {
                status = Status.suspension_short_read;
                resume_point = 5;
                continue :sw 1006;
            },
            1015 => {
                if (@as(u32, peekU8(src_ptr)) == 0) {
                    continue :sw 1011;
                }
                self.state.num_actual_blocks +%= 1;
                if (!self.state.ignore_checksum) {
                    _ = self.buffers.crc32.initialize(2);
                }
                self.state.compressed_size_for_index = 4;
                continue :sw 1018;
            },
            1016 => {
                self.state.p_do_transform_io = 0;
                continue :sw 1007;
            },
            1017 => {
                resume_point = 7;
                continue :sw 7;
            },
            1018 => {
                smark = byteDistance(src_ptr, src_base);
                {
                    src.meta.ri = byteDistance(src_ptr, src.data.ptr);
                    t_2 = self.decodeBlockHeaderWithPadding(src);
                    v_status = t_2;
                    src_ptr = src.data.ptr + src.meta.ri;
                }
                self.state.compressed_size_for_index +|= privIoCountSince(smark, byteDistance(src_ptr, src_base));
                if (!self.state.ignore_checksum) {
                    checksum32_have = self.buffers.crc32.updateU32(privIoSince(smark, byteDistance(src_ptr, src_base), src_base));
                }
                if (v_status.isOk()) {
                    continue :sw 1017;
                }
                status = v_status;
                if (status.isOk()) {
                    continue :sw 1016;
                } else if (!status.isSuspension()) {
                    continue :sw 1007;
                }
                resume_point = 6;
                continue :sw 1006;
            },
            1019 => {
                {
                    t_3 = peekU32LE(src_ptr);
                    src_ptr += 4;
                }
                continue :sw 1020;
            },
            1020 => {
                checksum32_want = t_3;
                if (self.state.ignore_checksum) {} else if (checksum32_have != checksum32_want) {
                    status = error_bad_checksum;
                    continue :sw 1007;
                } else {
                    _ = self.buffers.crc32.initialize(2);
                    _ = self.buffers.crc64.initialize(2);
                    _ = self.buffers.sha256.initialize(2);
                }
                compressed_size = 0;
                uncompressed_size = 0;
                continue :sw 1023;
            },
            1021 => {
                self.buffers.s_do_transform_io.scratch = 0;
                resume_point = 8;
                continue :sw 8;
            },
            1022 => {
                if ((self.state.block_has_compressed_size and (self.state.block_compressed_size != compressed_size)) or (self.state.block_has_uncompressed_size and (self.state.block_uncompressed_size != uncompressed_size))) {
                    status = error_bad_block_header;
                    continue :sw 1007;
                }
                self.state.compressed_size_for_index +|= compressed_size;
                self.state.compressed_size_for_index +|= @as(u64, CHECKSUM_LENGTH[@intCast(self.state.checksummer)]);
                self.state.verification_have_total_sizes[0] +%= self.state.compressed_size_for_index;
                hash = @as(u32, @truncate(self.state.compressed_size_for_index ^ (self.state.compressed_size_for_index >> 32)));
                hash *%= 3432918353;
                hash = (hash << 15) | (hash >> 17);
                hash *%= 461845907;
                hash ^= self.state.verification_have_hashed_sizes[0];
                hash = (hash << 13) | (hash >> 19);
                self.state.verification_have_hashed_sizes[0] = (hash *% 5) +% 3864292196;
                self.state.verification_have_total_sizes[1] +%= uncompressed_size;
                hash = @as(u32, @truncate(uncompressed_size ^ (uncompressed_size >> 32)));
                hash *%= 3432918353;
                hash = (hash << 15) | (hash >> 17);
                hash *%= 461845907;
                hash ^= self.state.verification_have_hashed_sizes[1];
                hash = (hash << 13) | (hash >> 19);
                self.state.verification_have_hashed_sizes[1] = (hash *% 5) +% 3864292196;
                continue :sw 1027;
            },
            1023 => {
                if ((@as(u64, self.state.bcj_undo_index)) > (byteDistance(dst_end, dst_ptr))) continue :sw 1024 else continue :sw 1025;
            },
            1024 => {
                status = Status.suspension_short_write;
                resume_point = 9;
                continue :sw 1006;
            },
            1025 => {
                dmark = byteDistance(dst_ptr, dst_base);
                smark = byteDistance(src_ptr, src_base);
                if (self.state.num_non_final_filters == 0) {
                    {
                        dst.meta.wi = byteDistance(dst_ptr, dst.data.ptr);
                        src.meta.ri = byteDistance(src_ptr, src.data.ptr);
                        const t_4: Status = self.buffers.lzma.transformIo(dst, src, workbuf);
                        v_status = t_4;
                        dst_ptr = dst.data.ptr + dst.meta.wi;
                        src_ptr = src.data.ptr + src.meta.ri;
                    }
                } else {
                    if (@as(u32, self.state.bcj_undo_index) > 0) {
                        _ = privIoWriterCopyFromSlice(&dst_ptr, dst_end, @as([*]u8, &self.buffers.filter_data[0])[0..@as(usize, @intCast(self.state.bcj_undo_index))]);
                        self.state.bcj_undo_index = 0;
                    }
                    // The bytes held over for the branch filter are already
                    // in LZMA's dictionary. Keep them out of its next window,
                    // even if the caller supplies a fresh destination buffer.
                    const offset = byteDistance(dst_ptr, dst_base);
                    var window = sliceU8Writer(dst.data[offset..]);
                    window.meta.pos = dst.meta.pos +| offset;
                    window.meta.closed = dst.meta.closed;
                    src.meta.ri = byteDistance(src_ptr, src.data.ptr);
                    v_status = self.buffers.lzma.transformIo(&window, src, workbuf);
                    dst_ptr += window.meta.wi;
                    src_ptr = src.data.ptr + src.meta.ri;
                    self.state.bcj_undo_index = self.applyNonFinalFilters(privIoSince(dmark, byteDistance(dst_ptr, dst_base), dst_base));
                    if ((@as(u32, self.state.bcj_undo_index) > 0) and !v_status.isOk()) {
                        v_i8 = @as(u8, @truncate(@as(u32, self.state.bcj_undo_index) -% 1));
                        while (true) {
                            if (!(@intFromPtr(dst_ptr) > @intFromPtr(dst_start))) {
                                status = error_internal_error_inconsistent_bcj_filter_state;
                                continue :sw 1007;
                            }
                            self.buffers.filter_data[0][@intCast(v_i8)] = (dst_ptr - 1)[0];
                            dst_ptr -= 1;
                            if (@as(u32, v_i8) <= 0) {
                                break;
                            }
                            v_i8 -%= 1;
                        }
                    }
                }
                compressed_size +%= privIoCountSince(smark, byteDistance(src_ptr, src_base));
                uncompressed_size +%= privIoCountSince(dmark, byteDistance(dst_ptr, dst_base));
                if (self.state.ignore_checksum) {} else if (@as(u32, self.state.checksummer) == 1) {
                    self.buffers.crc32.update(privIoSince(dmark, byteDistance(dst_ptr, dst_base), dst_base));
                } else if (@as(u32, self.state.checksummer) == 2) {
                    self.buffers.crc64.update(privIoSince(dmark, byteDistance(dst_ptr, dst_base), dst_base));
                } else if (@as(u32, self.state.checksummer) == 3) {
                    self.buffers.sha256.update(privIoSince(dmark, byteDistance(dst_ptr, dst_base), dst_base));
                }
                if (v_status.isOk()) {
                    continue :sw 1022;
                }
                status = v_status;
                if (status.isOk()) {
                    continue :sw 1016;
                } else if (!status.isSuspension()) {
                    continue :sw 1007;
                }
                resume_point = 10;
                continue :sw 1006;
            },
            1026 => {
                self.state.lzma_needs_reset = true;
                if (self.state.ignore_checksum) continue :sw 1029 else continue :sw 1031;
            },
            1027 => {
                if ((compressed_size & 3) != 0) continue :sw 1028 else continue :sw 1026;
            },
            1028 => {
                resume_point = 11;
                continue :sw 11;
            },
            1029 => {
                self.buffers.s_do_transform_io.scratch = @as(u64, @as(u32, CHECKSUM_LENGTH[@intCast(self.state.checksummer)]));
                resume_point = 12;
                continue :sw 12;
            },
            1031 => {
                if (@as(u32, self.state.checksummer) == 1) continue :sw 1032 else continue :sw 1034;
            },
            1032 => {
                resume_point = 13;
                continue :sw 13;
            },
            1034 => {
                if (@as(u32, self.state.checksummer) == 2) continue :sw 1038 else continue :sw 1040;
            },
            1035 => {
                {
                    t_7 = peekU32LE(src_ptr);
                    src_ptr += 4;
                }
                continue :sw 1036;
            },
            1036 => {
                checksum32_want = t_7;
                checksum32_have = self.buffers.crc32.checksumU32();
                if (checksum32_have != checksum32_want) {
                    status = error_bad_checksum;
                    continue :sw 1007;
                }
                continue :sw 1012;
            },
            1037 => {
                self.buffers.s_do_transform_io.scratch = 0;
                resume_point = 14;
                continue :sw 14;
            },
            1038 => {
                resume_point = 15;
                continue :sw 15;
            },
            1040 => {
                if (@as(u32, self.state.checksummer) == 3) continue :sw 1044 else continue :sw 1012;
            },
            1041 => {
                {
                    t_8 = peekU64LE(src_ptr);
                    src_ptr += 8;
                }
                continue :sw 1042;
            },
            1042 => {
                checksum64_want = t_8;
                checksum64_have = self.buffers.crc64.checksumU64();
                if (checksum64_have != checksum64_want) {
                    status = error_bad_checksum;
                    continue :sw 1007;
                }
                continue :sw 1012;
            },
            1043 => {
                self.buffers.s_do_transform_io.scratch = 0;
                resume_point = 16;
                continue :sw 16;
            },
            1044 => {
                checksum256_have = self.buffers.sha256.checksumBitvec256();
                resume_point = 17;
                continue :sw 17;
            },
            1046 => {
                {
                    t_9 = peekU64BE(src_ptr);
                    src_ptr += 8;
                }
                continue :sw 1047;
            },
            1047 => {
                checksum64_want = t_9;
                if (checksum256_have.getU64(3) != checksum64_want) {
                    status = error_bad_checksum;
                    continue :sw 1007;
                }
                resume_point = 19;
                continue :sw 19;
            },
            1048 => {
                self.buffers.s_do_transform_io.scratch = 0;
                resume_point = 18;
                continue :sw 18;
            },
            1049 => {
                {
                    t_10 = peekU64BE(src_ptr);
                    src_ptr += 8;
                }
                continue :sw 1050;
            },
            1050 => {
                checksum64_want = t_10;
                if (checksum256_have.getU64(2) != checksum64_want) {
                    status = error_bad_checksum;
                    continue :sw 1007;
                }
                resume_point = 21;
                continue :sw 21;
            },
            1051 => {
                self.buffers.s_do_transform_io.scratch = 0;
                resume_point = 20;
                continue :sw 20;
            },
            1052 => {
                {
                    t_11 = peekU64BE(src_ptr);
                    src_ptr += 8;
                }
                continue :sw 1053;
            },
            1053 => {
                checksum64_want = t_11;
                if (checksum256_have.getU64(1) != checksum64_want) {
                    status = error_bad_checksum;
                    continue :sw 1007;
                }
                resume_point = 23;
                continue :sw 23;
            },
            1054 => {
                self.buffers.s_do_transform_io.scratch = 0;
                resume_point = 22;
                continue :sw 22;
            },
            1055 => {
                {
                    t_12 = peekU64BE(src_ptr);
                    src_ptr += 8;
                }
                continue :sw 1056;
            },
            1056 => {
                checksum64_want = t_12;
                if (checksum256_have.getU64(0) != checksum64_want) {
                    status = error_bad_checksum;
                    continue :sw 1007;
                }
                continue :sw 1012;
            },
            1057 => {
                self.buffers.s_do_transform_io.scratch = 0;
                resume_point = 24;
                continue :sw 24;
            },
            1058 => {
                if (!self.state.ignore_checksum) {
                    self.buffers.crc32.update(ZEROES[0..@intCast(3 & (0 -% self.state.backwards_size))]);
                }
                continue :sw 1061;
            },
            1059 => {
                smark = byteDistance(src_ptr, src_base);
                {
                    src.meta.ri = byteDistance(src_ptr, src.data.ptr);
                    t_13 = self.verifyIndex(src);
                    v_status = t_13;
                    src_ptr = src.data.ptr + src.meta.ri;
                }
                self.state.backwards_size +|= privIoCountSince(smark, byteDistance(src_ptr, src_base));
                if (!self.state.ignore_checksum) {
                    self.buffers.crc32.update(privIoSince(smark, byteDistance(src_ptr, src_base), src_base));
                }
                if (v_status.isOk()) {
                    continue :sw 1058;
                }
                status = v_status;
                if (status.isOk()) {
                    continue :sw 1016;
                } else if (!status.isSuspension()) {
                    continue :sw 1007;
                }
                resume_point = 25;
                continue :sw 1006;
            },
            1060 => {
                self.state.backwards_size >>= 2;
                if ((self.state.backwards_size == 0) or (self.state.backwards_size > 4294967295)) {
                    status = error_bad_index;
                    continue :sw 1007;
                }
                resume_point = 27;
                continue :sw 27;
            },
            1061 => {
                if ((self.state.backwards_size & 3) != 0) continue :sw 1062 else continue :sw 1060;
            },
            1062 => {
                resume_point = 26;
                continue :sw 26;
            },
            1063 => {
                {
                    t_15 = peekU32LE(src_ptr);
                    src_ptr += 4;
                }
                continue :sw 1064;
            },
            1064 => {
                checksum32_want = t_15;
                if (self.state.ignore_checksum) {} else if (checksum32_want != self.buffers.crc32.checksumU32()) {
                    status = error_bad_checksum;
                    continue :sw 1007;
                } else {
                    _ = self.buffers.crc32.initialize(2);
                }
                resume_point = 29;
                continue :sw 29;
            },
            1065 => {
                self.buffers.s_do_transform_io.scratch = 0;
                resume_point = 28;
                continue :sw 28;
            },
            1066 => {
                {
                    t_16 = peekU32LE(src_ptr);
                    src_ptr += 4;
                }
                continue :sw 1067;
            },
            1067 => {
                checksum32_want = t_16;
                continue :sw 1070;
            },
            1068 => {
                self.buffers.s_do_transform_io.scratch = 0;
                resume_point = 30;
                continue :sw 30;
            },
            1069 => {
                if (!self.state.ignore_checksum and (checksum32_want != self.buffers.crc32.checksumU32())) {
                    status = error_bad_checksum;
                    continue :sw 1007;
                }
                resume_point = 32;
                continue :sw 32;
            },
            1070 => {
                smark = byteDistance(src_ptr, src_base);
                {
                    src.meta.ri = byteDistance(src_ptr, src.data.ptr);
                    t_17 = self.verifyFooter(src);
                    v_status = t_17;
                    src_ptr = src.data.ptr + src.meta.ri;
                }
                if (!self.state.ignore_checksum) {
                    self.buffers.crc32.update(privIoSince(smark, byteDistance(src_ptr, src_base), src_base));
                }
                if (v_status.isOk()) {
                    continue :sw 1069;
                }
                status = v_status;
                if (status.isOk()) {
                    continue :sw 1016;
                } else if (!status.isSuspension()) {
                    continue :sw 1007;
                }
                resume_point = 31;
                continue :sw 1006;
            },
            1071 => {
                {
                    t_18 = peekU16LE(src_ptr);
                    src_ptr += 2;
                }
                continue :sw 1072;
            },
            1072 => {
                footer_magic = t_18;
                if (@as(u32, footer_magic) != 23129) {
                    status = error_bad_footer;
                    continue :sw 1007;
                }
                if (!self.state.standalone_format) {
                    continue :sw 1016;
                }
                continue :sw 1077;
            },
            1073 => {
                self.buffers.s_do_transform_io.scratch = 0;
                resume_point = 33;
                continue :sw 33;
            },
            1074 => {
                self.state.started_verify_index = false;
                continue :sw 1002;
            },
            1076 => {
                c32 = peekU32LE(src_ptr);
                if (c32 == 1484404733) {
                    continue :sw 1074;
                } else if (c32 != 0) {
                    status = error_bad_header_concatenated_stream;
                    continue :sw 1007;
                }
                src_ptr += 4;
                continue :sw 1077;
            },
            1077 => {
                if ((byteDistance(src_end, src_ptr)) < 4) continue :sw 1078 else continue :sw 1076;
            },
            1078 => {
                if (src.meta.closed) {
                    if (src_end == src_ptr) {
                        continue :sw 1016;
                    } else {
                        status = error_truncated_input;
                        continue :sw 1007;
                    }
                }
                status = Status.suspension_short_read;
                resume_point = 34;
                continue :sw 1006;
            },
            else => unreachable,
        }
    }

    fn decodeBlockHeaderWithPadding(self: *Decoder, src: *IoBuffer) Status {
        var t_0: u8 = 0;
        var t_1: Status = .{};
        var t_2: u8 = 0;
        var status: Status = Status.ok;
        var c8: u8 = 0;
        var padded_size_have: u64 = 0;
        var padded_size_want: u64 = 0;
        var smark: u64 = 0;
        var v_status: Status = Status.ok;
        var src_ptr: [*]const u8 = emptyConstPtr(u8);
        var src_base: [*]const u8 = emptyConstPtr(u8);
        var src_start: [*]const u8 = emptyConstPtr(u8);
        var src_end: [*]const u8 = emptyConstPtr(u8);
        src_base = src.data.ptr;
        src_start = src_base + src.meta.ri;
        src_ptr = src_start;
        src_end = src_base + src.meta.wi;
        var resume_point: u32 = self.state.p_decode_block_header_with_padding;
        if (resume_point != 0) {
            padded_size_have = self.buffers.s_decode_block_header_with_padding.padded_size_have;
            padded_size_want = self.buffers.s_decode_block_header_with_padding.padded_size_want;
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
                padded_size_want = ((@as(u64, c8)) *% 4) -% 1;
                continue :sw 1003;
            },
            2 => continue :sw 1003,
            3 => {
                if (src_ptr == src_end) {
                    status = Status.suspension_short_read;
                    continue :sw 1001;
                }
                t_2 = src_ptr[0];
                src_ptr += 1;
                c8 = t_2;
                if (@as(u32, c8) != 0) {
                    status = error_bad_block_header;
                    continue :sw 1005;
                }
                padded_size_have +%= 1;
                continue :sw 1007;
            },
            1001 => {
                self.state.p_decode_block_header_with_padding = if (status.isSuspension()) resume_point else 0;
                self.buffers.s_decode_block_header_with_padding.padded_size_have = padded_size_have;
                self.buffers.s_decode_block_header_with_padding.padded_size_want = padded_size_want;
                continue :sw 1005;
            },
            1002 => {
                if (padded_size_have > padded_size_want) {
                    status = error_bad_block_header;
                    continue :sw 1005;
                }
                continue :sw 1007;
            },
            1003 => {
                smark = byteDistance(src_ptr, src_base);
                {
                    src.meta.ri = byteDistance(src_ptr, src.data.ptr);
                    t_1 = self.decodeBlockHeaderSansPadding(src);
                    v_status = t_1;
                    src_ptr = src.data.ptr + src.meta.ri;
                }
                padded_size_have +|= privIoCountSince(smark, byteDistance(src_ptr, src_base));
                if (v_status.isOk()) {
                    continue :sw 1002;
                }
                status = v_status;
                if (status.isOk()) {
                    continue :sw 1004;
                } else if (!status.isSuspension()) {
                    continue :sw 1005;
                }
                resume_point = 2;
                continue :sw 1001;
            },
            1004 => {
                self.state.p_decode_block_header_with_padding = 0;
                continue :sw 1005;
            },
            1005 => {
                src.meta.ri = byteDistance(src_ptr, src.data.ptr);
                return status;
            },
            1007 => {
                if (padded_size_have < padded_size_want) continue :sw 1008 else continue :sw 1004;
            },
            1008 => {
                resume_point = 3;
                continue :sw 3;
            },
            else => unreachable,
        }
    }

    fn decodeBlockHeaderSansPadding(self: *Decoder, src: *IoBuffer) Status {
        var t_0: u8 = 0;
        var t_1: u8 = 0;
        var t_2: u8 = 0;
        var t_3: u8 = 0;
        var t_4: u8 = 0;
        var t_5: u8 = 0;
        var t_6: u8 = 0;
        var t_7: u32 = 0;
        var t_8: u8 = 0;
        var t_9: u8 = 0;
        var t_10: u8 = 0;
        var status: Status = Status.ok;
        var c8: u8 = 0;
        var c32: u32 = 0;
        var alignment: u32 = 0;
        var flags: u8 = 0;
        var filter_id: u8 = 0;
        var v_status: Status = Status.ok;
        var shift: u32 = 0;
        var f: u32 = 0;
        var k: u32 = 0;
        var src_ptr: [*]const u8 = emptyConstPtr(u8);
        var src_base: [*]const u8 = emptyConstPtr(u8);
        var src_start: [*]const u8 = emptyConstPtr(u8);
        var src_end: [*]const u8 = emptyConstPtr(u8);
        src_base = src.data.ptr;
        src_start = src_base + src.meta.ri;
        src_ptr = src_start;
        src_end = src_base + src.meta.wi;
        var resume_point: u32 = self.state.p_decode_block_header_sans_padding;
        if (resume_point != 0) {
            flags = self.buffers.s_decode_block_header_sans_padding.flags;
            filter_id = self.buffers.s_decode_block_header_sans_padding.filter_id;
            shift = self.buffers.s_decode_block_header_sans_padding.shift;
            f = self.buffers.s_decode_block_header_sans_padding.f;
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
                self.state.num_non_final_filters = @as(u32, @as(u8, @truncate(@as(u32, flags) & 3)));
                if (@as(u32, @as(u8, @truncate(@as(u32, flags) & 60))) != 0) {
                    status = error_bad_block_header;
                    continue :sw 1002;
                }
                self.state.block_has_compressed_size = @as(u32, @as(u8, @truncate(@as(u32, flags) & 64))) != 0;
                if (self.state.block_has_compressed_size) continue :sw 1003 else continue :sw 1004;
            },
            2 => {
                if (src_ptr == src_end) {
                    status = Status.suspension_short_read;
                    continue :sw 1001;
                }
                t_1 = src_ptr[0];
                src_ptr += 1;
                c8 = t_1;
                if (shift <= 56) {
                    self.state.block_compressed_size |= (@as(u64, @as(u8, @truncate(@as(u32, c8) & 127)))) << @intCast(shift);
                    if (@as(u32, c8) >= 128) {
                        shift +%= 7;
                        continue :sw 1006;
                    } else if ((@as(u32, c8) == 0) and (shift > 0)) {
                        status = error_bad_block_header;
                        continue :sw 1002;
                    }
                    continue :sw 1004;
                } else if (@as(u32, c8) != 1) {
                    status = error_bad_block_header;
                    continue :sw 1002;
                }
                self.state.block_compressed_size |= @as(u64, 1) << 63;
                continue :sw 1004;
            },
            3 => {
                if (src_ptr == src_end) {
                    status = Status.suspension_short_read;
                    continue :sw 1001;
                }
                t_2 = src_ptr[0];
                src_ptr += 1;
                c8 = t_2;
                if (shift <= 56) {
                    self.state.block_uncompressed_size |= (@as(u64, @as(u8, @truncate(@as(u32, c8) & 127)))) << @intCast(shift);
                    if (@as(u32, c8) >= 128) {
                        shift +%= 7;
                        continue :sw 1010;
                    } else if ((@as(u32, c8) == 0) and (shift > 0)) {
                        status = error_bad_block_header;
                        continue :sw 1002;
                    }
                    continue :sw 1008;
                } else if (@as(u32, c8) != 1) {
                    status = error_bad_block_header;
                    continue :sw 1002;
                }
                self.state.block_uncompressed_size |= @as(u64, 1) << 63;
                continue :sw 1008;
            },
            4 => {
                if (src_ptr == src_end) {
                    status = Status.suspension_short_read;
                    continue :sw 1001;
                }
                t_3 = src_ptr[0];
                src_ptr += 1;
                filter_id = t_3;
                if (@as(u32, filter_id) == 33) continue :sw 1014 else continue :sw 1016;
            },
            5 => {
                if (src_ptr == src_end) {
                    status = Status.suspension_short_read;
                    continue :sw 1001;
                }
                t_4 = src_ptr[0];
                src_ptr += 1;
                c8 = t_4;
                if (@as(u32, c8) != 1) {
                    status = error_bad_filter;
                    continue :sw 1002;
                }
                resume_point = 6;
                continue :sw 6;
            },
            6 => {
                if (src_ptr == src_end) {
                    status = Status.suspension_short_read;
                    continue :sw 1001;
                }
                t_5 = src_ptr[0];
                src_ptr += 1;
                c8 = t_5;
                self.state.filters[@intCast(f)] = ((@as(u32, c8)) << 8) | 3;
                k = 0;
                while (k < 256) {
                    self.buffers.filter_data[@intCast(f)][@intCast(k)] = 0;
                    k +%= 1;
                }
                continue :sw 1015;
            },
            7 => {
                if (src_ptr == src_end) {
                    status = Status.suspension_short_read;
                    continue :sw 1001;
                }
                t_6 = src_ptr[0];
                src_ptr += 1;
                c8 = t_6;
                if (@as(u32, c8) == 0) continue :sw 1026 else continue :sw 1028;
            },
            8 => {
                if (ptrDiffU8(src_end, src_ptr) >= 4) continue :sw 1032 else continue :sw 1034;
            },
            9 => {
                while (true) {
                    if (src_ptr == src_end) {
                        status = Status.suspension_short_read;
                        continue :sw 1001;
                    }
                    const scratch: *u64 = &self.buffers.s_decode_block_header_sans_padding.scratch;
                    var num_bits_7: u32 = @as(u32, @truncate(scratch.* >> 56));
                    scratch.* <<= 8;
                    scratch.* >>= 8;
                    scratch.* |= (@as(u64, src_ptr[0])) << @intCast(num_bits_7);
                    src_ptr += 1;
                    if (num_bits_7 == 24) {
                        t_7 = @as(u32, @truncate(scratch.*));
                        break;
                    }
                    num_bits_7 +%= 8;
                    scratch.* |= (@as(u64, num_bits_7)) << 56;
                }
                continue :sw 1033;
            },
            10 => {
                if (src_ptr == src_end) {
                    status = Status.suspension_short_read;
                    continue :sw 1001;
                }
                t_8 = src_ptr[0];
                src_ptr += 1;
                filter_id = t_8;
                if (@as(u32, filter_id) == 33) continue :sw 1035 else continue :sw 1037;
            },
            11 => {
                if (src_ptr == src_end) {
                    status = Status.suspension_short_read;
                    continue :sw 1001;
                }
                t_9 = src_ptr[0];
                src_ptr += 1;
                c8 = t_9;
                if (@as(u32, c8) != 1) {
                    status = error_bad_filter;
                    continue :sw 1002;
                }
                resume_point = 12;
                continue :sw 12;
            },
            12 => {
                if (src_ptr == src_end) {
                    status = Status.suspension_short_read;
                    continue :sw 1001;
                }
                t_10 = src_ptr[0];
                src_ptr += 1;
                c8 = t_10;
                v_status = self.buffers.lzma.setQuirkU64(1290294273, 2 | ((@as(u64, c8)) << 8));
                if (!v_status.isOk()) {
                    status = error_bad_filter;
                    continue :sw 1002;
                }
                continue :sw 1038;
            },
            1001 => {
                self.state.p_decode_block_header_sans_padding = if (status.isSuspension()) resume_point else 0;
                self.buffers.s_decode_block_header_sans_padding.flags = flags;
                self.buffers.s_decode_block_header_sans_padding.filter_id = filter_id;
                self.buffers.s_decode_block_header_sans_padding.shift = shift;
                self.buffers.s_decode_block_header_sans_padding.f = f;
                continue :sw 1002;
            },
            1002 => {
                src.meta.ri = byteDistance(src_ptr, src.data.ptr);
                return status;
            },
            1003 => {
                self.state.block_compressed_size = 0;
                shift = 0;
                continue :sw 1006;
            },
            1004 => {
                self.state.block_has_uncompressed_size = @as(u32, @as(u8, @truncate(@as(u32, flags) & 128))) != 0;
                if (self.state.block_has_uncompressed_size) continue :sw 1007 else continue :sw 1008;
            },
            1006 => {
                resume_point = 2;
                continue :sw 2;
            },
            1007 => {
                self.state.block_uncompressed_size = 0;
                shift = 0;
                continue :sw 1010;
            },
            1008 => {
                self.state.bcj_x86_prev_mask = 0;
                self.state.call_apply_non_final_filters = applyNonFinalFiltersDefault;
                f = 0;
                continue :sw 1012;
            },
            1010 => {
                resume_point = 3;
                continue :sw 3;
            },
            1011 => {
                resume_point = 10;
                continue :sw 10;
            },
            1012 => {
                if (f < self.state.num_non_final_filters) continue :sw 1013 else continue :sw 1011;
            },
            1013 => {
                resume_point = 4;
                continue :sw 4;
            },
            1014 => {
                {
                    status = error_bad_filter;
                    continue :sw 1002;
                }
                continue :sw 1015;
            },
            1015 => {
                f +%= 1;
                continue :sw 1012;
            },
            1016 => {
                if (@as(u32, filter_id) == 3) continue :sw 1017 else continue :sw 1019;
            },
            1017 => {
                resume_point = 5;
                continue :sw 5;
            },
            1019 => {
                if ((@as(u32, filter_id) < 3) or (11 < @as(u32, filter_id))) continue :sw 1020 else continue :sw 1022;
            },
            1020 => {
                {
                    status = error_unsupported_filter;
                    continue :sw 1002;
                }
                continue :sw 1015;
            },
            1022 => {
                if (f != 0) continue :sw 1023 else continue :sw 1025;
            },
            1023 => {
                {
                    status = error_unsupported_filter_combination;
                    continue :sw 1002;
                }
                continue :sw 1015;
            },
            1025 => {
                self.state.filters[@intCast(f)] = @as(u32, filter_id);
                if (@as(u32, filter_id) == 4) {
                    self.state.call_apply_non_final_filters = applyFilter04X86;
                } else if (@as(u32, filter_id) == 5) {
                    self.state.call_apply_non_final_filters = applyFilter05Powerpc;
                } else if (@as(u32, filter_id) == 6) {
                    self.state.call_apply_non_final_filters = applyFilter06Ia64;
                } else if (@as(u32, filter_id) == 7) {
                    self.state.call_apply_non_final_filters = applyFilter07Arm;
                } else if (@as(u32, filter_id) == 8) {
                    self.state.call_apply_non_final_filters = applyFilter08Armthumb;
                } else if (@as(u32, filter_id) == 9) {
                    self.state.call_apply_non_final_filters = applyFilter09Sparc;
                } else if (@as(u32, filter_id) == 10) {
                    self.state.call_apply_non_final_filters = applyFilter0aArm64;
                } else {
                    self.state.call_apply_non_final_filters = applyFilter0bRiscv;
                }
                resume_point = 7;
                continue :sw 7;
            },
            1026 => {
                {
                    self.state.bcj_pos = 0;
                }
                continue :sw 1015;
            },
            1028 => {
                if (@as(u32, c8) == 4) continue :sw 1029 else continue :sw 1031;
            },
            1029 => {
                resume_point = 8;
                continue :sw 8;
            },
            1031 => {
                {
                    status = error_unsupported_filter;
                    continue :sw 1002;
                }
                continue :sw 1015;
            },
            1032 => {
                {
                    t_7 = peekU32LE(src_ptr);
                    src_ptr += 4;
                }
                continue :sw 1033;
            },
            1033 => {
                c32 = t_7;
                alignment = @as(u32, BCJ_OFFSET_ALIGNMENT[@intCast(filter_id)]);
                if (alignment > 0) {
                    if ((c32 % alignment) != 0) {
                        status = error_bad_bcj_offset;
                        continue :sw 1002;
                    }
                }
                self.state.bcj_pos = c32;
                continue :sw 1015;
            },
            1034 => {
                self.buffers.s_decode_block_header_sans_padding.scratch = 0;
                resume_point = 9;
                continue :sw 9;
            },
            1035 => {
                if (self.state.lzma_needs_reset) {
                    _ = self.buffers.lzma.initialize(2);
                }
                resume_point = 11;
                continue :sw 11;
            },
            1037 => {
                if ((@as(u32, filter_id) < 3) or (11 < @as(u32, filter_id))) {
                    status = error_unsupported_filter;
                    continue :sw 1002;
                } else {
                    status = error_bad_filter;
                    continue :sw 1002;
                }
                continue :sw 1038;
            },
            1038 => {
                self.state.p_decode_block_header_sans_padding = 0;
                continue :sw 1002;
            },
            else => unreachable,
        }
    }

    fn verifyIndex(self: *Decoder, src: *IoBuffer) Status {
        var t_0: u8 = 0;
        var t_1: u8 = 0;
        var t_2: u8 = 0;
        var t_3: u8 = 0;
        var status: Status = Status.ok;
        var c8: u8 = 0;
        var shift: u32 = 0;
        var hash: u32 = 0;
        var src_ptr: [*]const u8 = emptyConstPtr(u8);
        var src_base: [*]const u8 = emptyConstPtr(u8);
        var src_start: [*]const u8 = emptyConstPtr(u8);
        var src_end: [*]const u8 = emptyConstPtr(u8);
        src_base = src.data.ptr;
        src_start = src_base + src.meta.ri;
        src_ptr = src_start;
        src_end = src_base + src.meta.wi;
        var resume_point: u32 = self.state.p_verify_index;
        if (resume_point != 0) {
            shift = self.buffers.s_verify_index.shift;
        }
        sw: switch (resume_point) {
            0 => {
                if (!self.state.started_verify_index) continue :sw 1001 else continue :sw 1008;
            },
            1 => {
                if (src_ptr == src_end) {
                    status = Status.suspension_short_read;
                    continue :sw 1003;
                }
                t_0 = src_ptr[0];
                src_ptr += 1;
                c8 = t_0;
                if (@as(u32, c8) != 0) {
                    status = error_bad_index;
                    continue :sw 1004;
                }
                self.state.num_index_blocks = 0;
                shift = 0;
                continue :sw 1006;
            },
            2 => {
                if (src_ptr == src_end) {
                    status = Status.suspension_short_read;
                    continue :sw 1003;
                }
                t_1 = src_ptr[0];
                src_ptr += 1;
                c8 = t_1;
                if (shift <= 56) {
                    self.state.num_index_blocks |= (@as(u64, @as(u8, @truncate(@as(u32, c8) & 127)))) << @intCast(shift);
                    if (@as(u32, c8) >= 128) {
                        shift +%= 7;
                        continue :sw 1006;
                    } else if ((@as(u32, c8) == 0) and (shift > 0)) {
                        status = error_bad_index;
                        continue :sw 1004;
                    }
                    continue :sw 1005;
                } else if (@as(u32, c8) != 1) {
                    status = error_bad_index;
                    continue :sw 1004;
                }
                self.state.num_index_blocks |= @as(u64, 1) << 63;
                continue :sw 1005;
            },
            3 => {
                if (src_ptr == src_end) {
                    status = Status.suspension_short_read;
                    continue :sw 1003;
                }
                t_2 = src_ptr[0];
                src_ptr += 1;
                c8 = t_2;
                if (shift <= 56) {
                    self.state.index_block_compressed_size |= (@as(u64, @as(u8, @truncate(@as(u32, c8) & 127)))) << @intCast(shift);
                    if (@as(u32, c8) >= 128) {
                        shift +%= 7;
                        continue :sw 1011;
                    } else if ((@as(u32, c8) == 0) and (shift > 0)) {
                        status = error_bad_index;
                        continue :sw 1004;
                    }
                    continue :sw 1010;
                } else if (@as(u32, c8) != 1) {
                    status = error_bad_index;
                    continue :sw 1004;
                }
                self.state.index_block_compressed_size |= @as(u64, 1) << 63;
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
                if (shift <= 56) {
                    self.state.index_block_uncompressed_size |= (@as(u64, @as(u8, @truncate(@as(u32, c8) & 127)))) << @intCast(shift);
                    if (@as(u32, c8) >= 128) {
                        shift +%= 7;
                        continue :sw 1013;
                    } else if ((@as(u32, c8) == 0) and (shift > 0)) {
                        status = error_bad_index;
                        continue :sw 1004;
                    }
                    continue :sw 1012;
                } else if (@as(u32, c8) != 1) {
                    status = error_bad_index;
                    continue :sw 1004;
                }
                self.state.index_block_uncompressed_size |= @as(u64, 1) << 63;
                continue :sw 1012;
            },
            1001 => {
                self.state.started_verify_index = true;
                resume_point = 1;
                continue :sw 1;
            },
            1003 => {
                self.state.p_verify_index = if (status.isSuspension()) resume_point else 0;
                self.buffers.s_verify_index.shift = shift;
                continue :sw 1004;
            },
            1004 => {
                src.meta.ri = byteDistance(src_ptr, src.data.ptr);
                return status;
            },
            1005 => {
                if (self.state.num_index_blocks != self.state.num_actual_blocks) {
                    status = error_bad_index;
                    continue :sw 1004;
                }
                continue :sw 1008;
            },
            1006 => {
                resume_point = 2;
                continue :sw 2;
            },
            1007 => {
                if ((((self.state.verification_have_hashed_sizes[0] != self.state.verification_want_hashed_sizes[0]) or (self.state.verification_have_hashed_sizes[1] != self.state.verification_want_hashed_sizes[1])) or (self.state.verification_have_total_sizes[0] != self.state.verification_want_total_sizes[0])) or (self.state.verification_have_total_sizes[1] != self.state.verification_want_total_sizes[1])) {
                    status = error_bad_index;
                    continue :sw 1004;
                }
                self.state.p_verify_index = 0;
                continue :sw 1004;
            },
            1008 => {
                if (self.state.num_index_blocks > 0) continue :sw 1009 else continue :sw 1007;
            },
            1009 => {
                self.state.num_index_blocks -%= 1;
                self.state.index_block_compressed_size = 0;
                shift = 0;
                continue :sw 1011;
            },
            1010 => {
                self.state.index_block_uncompressed_size = 0;
                shift = 0;
                continue :sw 1013;
            },
            1011 => {
                resume_point = 3;
                continue :sw 3;
            },
            1012 => {
                self.state.verification_want_total_sizes[0] +%= self.state.index_block_compressed_size;
                hash = @as(u32, @truncate(self.state.index_block_compressed_size ^ (self.state.index_block_compressed_size >> 32)));
                hash *%= 3432918353;
                hash = (hash << 15) | (hash >> 17);
                hash *%= 461845907;
                hash ^= self.state.verification_want_hashed_sizes[0];
                hash = (hash << 13) | (hash >> 19);
                self.state.verification_want_hashed_sizes[0] = (hash *% 5) +% 3864292196;
                self.state.verification_want_total_sizes[1] +%= self.state.index_block_uncompressed_size;
                hash = @as(u32, @truncate(self.state.index_block_uncompressed_size ^ (self.state.index_block_uncompressed_size >> 32)));
                hash *%= 3432918353;
                hash = (hash << 15) | (hash >> 17);
                hash *%= 461845907;
                hash ^= self.state.verification_want_hashed_sizes[1];
                hash = (hash << 13) | (hash >> 19);
                self.state.verification_want_hashed_sizes[1] = (hash *% 5) +% 3864292196;
                continue :sw 1008;
            },
            1013 => {
                resume_point = 4;
                continue :sw 4;
            },
            else => unreachable,
        }
    }

    fn verifyFooter(self: *Decoder, src: *IoBuffer) Status {
        var t_0: u32 = 0;
        var t_1: u32 = 0;
        var status: Status = Status.ok;
        var c32: u32 = 0;
        var src_ptr: [*]const u8 = emptyConstPtr(u8);
        var src_base: [*]const u8 = emptyConstPtr(u8);
        var src_start: [*]const u8 = emptyConstPtr(u8);
        var src_end: [*]const u8 = emptyConstPtr(u8);
        src_base = src.data.ptr;
        src_start = src_base + src.meta.ri;
        src_ptr = src_start;
        src_end = src_base + src.meta.wi;
        var resume_point: u32 = self.state.p_verify_footer;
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
                    const scratch: *u64 = &self.buffers.s_verify_footer.scratch;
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
                if (ptrDiffU8(src_end, src_ptr) >= 2) continue :sw 1006 else continue :sw 1008;
            },
            4 => {
                while (true) {
                    if (src_ptr == src_end) {
                        status = Status.suspension_short_read;
                        continue :sw 1004;
                    }
                    const scratch_1: *u64 = &self.buffers.s_verify_footer.scratch;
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
                continue :sw 1007;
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
                if (c32 != (@as(u32, @truncate(self.state.backwards_size)))) {
                    status = error_bad_footer;
                    continue :sw 1005;
                }
                resume_point = 3;
                continue :sw 3;
            },
            1003 => {
                self.buffers.s_verify_footer.scratch = 0;
                resume_point = 2;
                continue :sw 2;
            },
            1004 => {
                self.state.p_verify_footer = if (status.isSuspension()) resume_point else 0;
                continue :sw 1005;
            },
            1005 => {
                src.meta.ri = byteDistance(src_ptr, src.data.ptr);
                return status;
            },
            1006 => {
                {
                    t_1 = @as(u32, peekU16LE(src_ptr));
                    src_ptr += 2;
                }
                continue :sw 1007;
            },
            1007 => {
                c32 = t_1;
                if (c32 != (@as(u32, self.state.flags))) {
                    status = error_bad_footer;
                    continue :sw 1005;
                }
                self.state.p_verify_footer = 0;
                continue :sw 1005;
            },
            1008 => {
                self.buffers.s_verify_footer.scratch = 0;
                resume_point = 4;
                continue :sw 4;
            },
            else => unreachable,
        }
    }
};
