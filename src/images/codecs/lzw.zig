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
const makeOptionalU63 = base.makeOptionalU63;
const makeRangeIiU64 = base.makeRangeIiU64;
const peekU32LE = base.peekU32LE;
const peekU8 = base.peekU8;
const privIoWriterCopyFromSlice = base.privIoWriterCopyFromSlice;

pub const error_bad_code: Status = .{ .repr = "#lzw: bad code" };
pub const error_truncated_input: Status = .{ .repr = "#lzw: truncated input" };
pub const error_internal_error_inconsistent_i_o: Status = .{ .repr = "#lzw: internal error: inconsistent I/O" };
pub const DECODER_DST_HISTORY_RETAIN_LENGTH_MAX_INCL_WORST_CASE = 0;
pub const DECODER_WORKBUF_LEN_MAX_INCL_WORST_CASE = 0;
pub const QUIRK_LITERAL_WIDTH_PLUS_ONE = 1290672128;
pub const QUIRKS_BASE = 1290672128;

pub const Decoder = struct {
    state: struct {
        magic: u32 = 0,
        active_coroutine: u32 = 0,
        pending_literal_width_plus_one: u32 = 0,
        literal_width: u32 = 0,
        clear_code: u32 = 0,
        end_code: u32 = 0,
        save_code: u32 = 0,
        prev_code: u32 = 0,
        width: u32 = 0,
        bits: u32 = 0,
        n_bits: u32 = 0,
        output_ri: u32 = 0,
        output_wi: u32 = 0,
        read_from_return_value: u32 = 0,
        prefixes: [4096]u16 = @splat(0),
        p_transform_io: u32 = 0,
        p_write_to: u32 = 0,
    } = .{},
    buffers: struct {
        suffixes: [4096][8]u8 = @splat(@splat(0)),
        lm1s: [4096]u16 = @splat(0),
        output: [8199]u8 = @splat(0),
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
        if (key == 1290672128) {
            return @as(u64, self.state.pending_literal_width_plus_one);
        }
        return 0;
    }

    pub fn setQuirkU64(self: *Decoder, key: u32, value: u64) Status {
        if (self.state.magic != MAGIC_OK) {
            return if (self.state.magic == MAGIC_DISABLED) Status.error_disabled_by_previous_error else Status.error_initialize_not_called;
        }
        if (key == 1290672128) {
            if (value > 9) {
                return Status.error_bad_argument;
            }
            self.state.pending_literal_width_plus_one = @as(u32, @truncate(value));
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
        _ = workbuf;
        if (self.state.magic != MAGIC_OK) {
            return if (self.state.magic == MAGIC_DISABLED) Status.error_disabled_by_previous_error else Status.error_initialize_not_called;
        }
        if ((self.state.active_coroutine != 0) and (self.state.active_coroutine != 1)) {
            self.state.magic = MAGIC_DISABLED;
            return Status.error_interleaved_coroutine_calls;
        }
        self.state.active_coroutine = 0;
        var status: Status = Status.ok;
        var i: u32 = 0;
        var resume_point: u32 = self.state.p_transform_io;
        sw: switch (resume_point) {
            0 => {
                self.state.literal_width = 8;
                if (self.state.pending_literal_width_plus_one > 0) {
                    self.state.literal_width = self.state.pending_literal_width_plus_one -% 1;
                }
                self.state.clear_code = @as(u32, 1) << @intCast(self.state.literal_width);
                self.state.end_code = self.state.clear_code +% 1;
                self.state.save_code = self.state.end_code;
                self.state.prev_code = self.state.end_code;
                self.state.width = self.state.literal_width +% 1;
                self.state.bits = 0;
                self.state.n_bits = 0;
                self.state.output_ri = 0;
                self.state.output_wi = 0;
                i = 0;
                while (i < self.state.clear_code) {
                    self.buffers.lm1s[@intCast(i)] = 0;
                    self.buffers.suffixes[@intCast(i)][0] = @as(u8, @truncate(i));
                    i +%= 1;
                }
                continue :sw 1002;
            },
            1 => {
                status = self.writeTo(dst);
                if (!status.isOk()) {
                    continue :sw 1005;
                }
                continue :sw 1004;
            },
            2 => continue :sw 1002,
            1002 => {
                self.readFrom(src);
                if (self.state.output_wi > 0) continue :sw 1003 else continue :sw 1004;
            },
            1003 => {
                resume_point = 1;
                continue :sw 1;
            },
            1004 => {
                if (self.state.read_from_return_value == 0) continue :sw 1006 else continue :sw 1008;
            },
            1005 => {
                self.state.p_transform_io = if (status.isSuspension()) resume_point else 0;
                self.state.active_coroutine = if (status.isSuspension()) 1 else 0;
                continue :sw 1016;
            },
            1006 => {
                {
                    continue :sw 1015;
                }
                continue :sw 1002;
            },
            1008 => {
                if (self.state.read_from_return_value == 1) continue :sw 1009 else continue :sw 1011;
            },
            1009 => {
                {
                    continue :sw 1002;
                }
                continue :sw 1002;
            },
            1011 => {
                if (self.state.read_from_return_value == 2) continue :sw 1012 else continue :sw 1014;
            },
            1012 => {
                status = Status.suspension_short_read;
                resume_point = 2;
                continue :sw 1005;
            },
            1014 => {
                if (self.state.read_from_return_value == 3) {
                    status = error_truncated_input;
                    continue :sw 1016;
                } else if (self.state.read_from_return_value == 4) {
                    status = error_bad_code;
                    continue :sw 1016;
                } else {
                    status = error_internal_error_inconsistent_i_o;
                    continue :sw 1016;
                }
                continue :sw 1002;
            },
            1015 => {
                self.state.p_transform_io = 0;
                continue :sw 1016;
            },
            1016 => {
                if (status.isError()) {
                    self.state.magic = MAGIC_DISABLED;
                }
                return status;
            },
            else => unreachable,
        }
    }

    fn readFrom(self: *Decoder, src: *IoBuffer) void {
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
        clear_code = self.state.clear_code;
        end_code = self.state.end_code;
        save_code = self.state.save_code;
        prev_code = self.state.prev_code;
        v_width = self.state.width;
        v_bits = self.state.bits;
        n_bits = self.state.n_bits;
        output_wi = self.state.output_wi;
        while (true) {
            if (n_bits < v_width) {
                if ((byteDistance(src_end, src_ptr)) >= 4) {
                    v_bits |= peekU32LE(src_ptr) << @intCast(n_bits);
                    src_ptr += @as(usize, @intCast((31 -% n_bits) >> 3));
                    n_bits |= 24;
                } else if (src_end == src_ptr) {
                    if (src.meta.closed) {
                        self.state.read_from_return_value = 3;
                    } else {
                        self.state.read_from_return_value = 2;
                    }
                    break;
                } else {
                    v_bits |= (@as(u32, peekU8(src_ptr))) << @intCast(n_bits);
                    src_ptr += 1;
                    n_bits +%= 8;
                    if (n_bits >= v_width) {} else if (src_end == src_ptr) {
                        if (src.meta.closed) {
                            self.state.read_from_return_value = 3;
                        } else {
                            self.state.read_from_return_value = 2;
                        }
                        break;
                    } else {
                        v_bits |= (@as(u32, peekU8(src_ptr))) << @intCast(n_bits);
                        src_ptr += 1;
                        n_bits +%= 8;
                        if (n_bits < v_width) {
                            self.state.read_from_return_value = 5;
                            break;
                        }
                    }
                }
            }
            code = v_bits & (low_bits_mask__u32[@intCast(v_width)]);
            v_bits >>= @intCast(v_width);
            n_bits -%= v_width;
            if (code < clear_code) {
                self.buffers.output[@intCast(output_wi)] = @as(u8, @truncate(code));
                output_wi = (output_wi +% 1) & 8191;
                if (save_code <= 4095) {
                    lm1_a = @as(u16, @truncate(@as(u32, @as(u16, @truncate(@as(u32, self.buffers.lm1s[@intCast(prev_code)]) +% 1))) & 4095));
                    self.buffers.lm1s[@intCast(save_code)] = lm1_a;
                    if (@as(u32, @as(u16, @truncate(@as(u32, lm1_a) % 8))) != 0) {
                        self.state.prefixes[@intCast(save_code)] = self.state.prefixes[@intCast(prev_code)];
                        self.buffers.suffixes[save_code] = self.buffers.suffixes[prev_code];
                        self.buffers.suffixes[@intCast(save_code)][@as(usize, @intCast(@as(u16, @truncate(@as(u32, lm1_a) % 8))))] = @as(u8, @truncate(code));
                    } else {
                        self.state.prefixes[@intCast(save_code)] = @as(u16, @truncate(prev_code));
                        self.buffers.suffixes[@intCast(save_code)][0] = @as(u8, @truncate(code));
                    }
                    save_code +%= 1;
                    if (v_width < 12) {
                        v_width +%= 1 & (save_code >> @intCast(v_width));
                    }
                    prev_code = code;
                }
            } else if (code <= end_code) {
                if (code == end_code) {
                    self.state.read_from_return_value = 0;
                    break;
                }
                save_code = end_code;
                prev_code = end_code;
                v_width = self.state.literal_width +% 1;
            } else if (code <= save_code) {
                c = code;
                if (code == save_code) {
                    c = prev_code;
                }
                o = (output_wi +% ((@as(u32, self.buffers.lm1s[@intCast(c)])) & 4294967288)) & 8191;
                output_wi = ((output_wi +% 1) +% (@as(u32, self.buffers.lm1s[@intCast(c)]))) & 8191;
                steps = (@as(u32, self.buffers.lm1s[@intCast(c)])) >> 3;
                while (true) {
                    @memcpy((@as([*]u8, &self.buffers.output) + @as(usize, @intCast(o)))[0..8], self.buffers.suffixes[@intCast(c)][0..8]);
                    if (steps <= 0) {
                        break;
                    }
                    steps -%= 1;
                    o = (o -% 8) & 8191;
                    c = @as(u32, self.state.prefixes[@intCast(c)]);
                }
                first_byte = self.buffers.suffixes[@intCast(c)][0];
                if (code == save_code) {
                    self.buffers.output[@intCast(output_wi)] = first_byte;
                    output_wi = (output_wi +% 1) & 8191;
                }
                if (save_code <= 4095) {
                    lm1_b = @as(u16, @truncate(@as(u32, @as(u16, @truncate(@as(u32, self.buffers.lm1s[@intCast(prev_code)]) +% 1))) & 4095));
                    self.buffers.lm1s[@intCast(save_code)] = lm1_b;
                    if (@as(u32, @as(u16, @truncate(@as(u32, lm1_b) % 8))) != 0) {
                        self.state.prefixes[@intCast(save_code)] = self.state.prefixes[@intCast(prev_code)];
                        self.buffers.suffixes[save_code] = self.buffers.suffixes[prev_code];
                        self.buffers.suffixes[@intCast(save_code)][@as(usize, @intCast(@as(u16, @truncate(@as(u32, lm1_b) % 8))))] = first_byte;
                    } else {
                        self.state.prefixes[@intCast(save_code)] = @as(u16, @truncate(prev_code));
                        self.buffers.suffixes[@intCast(save_code)][0] = first_byte;
                    }
                    save_code +%= 1;
                    if (v_width < 12) {
                        v_width +%= 1 & (save_code >> @intCast(v_width));
                    }
                    prev_code = code;
                }
            } else {
                self.state.read_from_return_value = 4;
                break;
            }
            if (output_wi > 4095) {
                self.state.read_from_return_value = 1;
                break;
            }
        }
        if (self.state.read_from_return_value != 2) {
            while (n_bits >= 8) {
                n_bits -%= 8;
                if (@intFromPtr(src_ptr) > @intFromPtr(src_start)) {
                    src_ptr -= 1;
                } else {
                    self.state.read_from_return_value = 5;
                    break;
                }
            }
        }
        self.state.save_code = save_code;
        self.state.prev_code = prev_code;
        self.state.width = v_width;
        self.state.bits = v_bits;
        self.state.n_bits = n_bits;
        self.state.output_wi = output_wi;
        src.meta.ri = byteDistance(src_ptr, src.data.ptr);
        return;
    }

    fn writeTo(self: *Decoder, dst: *IoBuffer) Status {
        var status: Status = Status.ok;
        var v_s: []u8 = &.{};
        var v_n: u64 = 0;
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
        var resume_point: u32 = self.state.p_write_to;
        sw: switch (resume_point) {
            0, 1 => continue :sw 1002,
            1002 => {
                if (self.state.output_wi > 0) continue :sw 1003 else continue :sw 1005;
            },
            1003 => {
                if (self.state.output_ri > self.state.output_wi) {
                    status = error_internal_error_inconsistent_i_o;
                    continue :sw 1004;
                }
                v_s = self.buffers.output[@as(usize, @intCast(self.state.output_ri))..@as(usize, @intCast(self.state.output_wi))];
                v_n = privIoWriterCopyFromSlice(&dst_ptr, dst_end, v_s);
                if (v_n == v_s.len) {
                    self.state.output_ri = 0;
                    self.state.output_wi = 0;
                    status = Status.ok;
                    continue :sw 1005;
                }
                self.state.output_ri = (self.state.output_ri +% (@as(u32, @truncate(v_n)))) & 8191;
                status = Status.suspension_short_write;
                resume_point = 1;
                self.state.p_write_to = if (status.isSuspension()) resume_point else 0;
                continue :sw 1004;
            },
            1004 => {
                dst.meta.wi = byteDistance(dst_ptr, dst.data.ptr);
                return status;
            },
            1005 => {
                self.state.p_write_to = 0;
                continue :sw 1004;
            },
            else => unreachable,
        }
    }
};
