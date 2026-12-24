// Copyright 2017 The Wuffs Authors. SPDX-License-Identifier: Apache-2.0 OR MIT

const std = @import("std");
const base = @import("../base.zig");
const InitializeOptions = base.InitializeOptions;
const IoBuffer = base.IoBuffer;
const MAGIC_DISABLED = base.MAGIC_DISABLED;
const MAGIC_OK = base.MAGIC_OK;
const RangeIIU64 = base.RangeIIU64;
const Status = base.Status;
const Token = base.Token;
const TokenBuffer = base.TokenBuffer;
const TokenDecoder = base.TokenDecoder;
const byteDistance = base.byteDistance;
const emptyConstPtr = base.emptyConstPtr;
const emptyMutPtr = base.emptyMutPtr;
const makeToken = base.makeToken;
const peekU16BE = base.peekU16BE;
const peekU32BE = base.peekU32BE;
const peekU64BE = base.peekU64BE;
const peekU8 = base.peekU8;
const tokenDistance = base.tokenDistance;
const conversion = @import("../conversion.zig");
const utf8 = conversion.utf8;

pub const error_bad_input: Status = .{ .repr = "#cbor: bad input" };
pub const error_unsupported_recursion_depth: Status = .{ .repr = "#cbor: unsupported recursion depth" };
pub const error_internal_error_inconsistent_i_o: Status = .{ .repr = "#cbor: internal error: inconsistent I/O" };
pub const error_internal_error_inconsistent_token_length: Status = .{ .repr = "#cbor: internal error: inconsistent token length" };
pub const DECODER_WORKBUF_LEN_MAX_INCL_WORST_CASE = 0;
pub const DECODER_DEPTH_MAX_INCL = 1024;
pub const DECODER_DST_TOKEN_BUFFER_LENGTH_MIN_INCL = 2;
pub const DECODER_SRC_IO_BUFFER_LENGTH_MIN_INCL = 9;
pub const TOKEN_VALUE_MAJOR = 731642;
pub const TOKEN_VALUE_MINOR__DETAIL_MASK = 262143;
pub const TOKEN_VALUE_MINOR__MINUS_1_MINUS_X = 16777216;
pub const TOKEN_VALUE_MINOR__SIMPLE_VALUE = 8388608;
pub const TOKEN_VALUE_MINOR__TAG = 4194304;
const LITERALS: [4]u32 = .{ 8388612, 8388616, 8388610, 8388609 };
const TOKEN_LENGTHS: [32]u8 = .{
    1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1,
    1, 1, 1, 1, 1, 1, 1, 1, 2, 3, 5, 9, 0, 0, 0, 1,
};

pub const Decoder = struct {
    state: struct {
        magic: u32 = 0,
        active_coroutine: u32 = 0,
        end_of_data: bool = false,
        p_decode_tokens: u32 = 0,
    } = .{},
    buffers: struct {
        stack: [64]u32 = @splat(0),
        container_num_remaining: [1024]u64 = @splat(0),
        s_decode_tokens: struct {
            string_length: u64 = 0,
            depth: u32 = 0,
            tagged: bool = false,
            indefinite_string_major_type: u8 = 0,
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

    pub inline fn tokenDecoder(self: *Decoder) TokenDecoder {
        return TokenDecoder.from(self);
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

    pub fn workbufLen(self: *const Decoder) RangeIIU64 {
        if ((self.state.magic != MAGIC_OK) and (self.state.magic != MAGIC_DISABLED)) {
            return RangeIIU64{};
        }
        return RangeIIU64{};
    }

    pub fn decodeTokens(self: *Decoder, dst: *TokenBuffer, src: *IoBuffer, workbuf: []u8) Status {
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
        var string_length: u64 = 0;
        var n64: u64 = 0;
        var depth: u32 = 0;
        var stack_byte: u32 = 0;
        var stack_bit: u32 = 0;
        var stack_val: u32 = 0;
        var token_length: u32 = 0;
        var vminor: u32 = 0;
        var vminor_alt: u32 = 0;
        var v_continued: u32 = 0;
        var c8: u8 = 0;
        var c_major: u8 = 0;
        var c_minor: u8 = 0;
        var tagged: bool = false;
        var indefinite_string_major_type: u8 = 0;
        var dst_ptr: [*]Token = emptyMutPtr(Token);
        var dst_base: [*]Token = emptyMutPtr(Token);
        var dst_start: [*]Token = emptyMutPtr(Token);
        var dst_end: [*]Token = emptyMutPtr(Token);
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
        var resume_point: u32 = self.state.p_decode_tokens;
        if (resume_point != 0) {
            string_length = self.buffers.s_decode_tokens.string_length;
            depth = self.buffers.s_decode_tokens.depth;
            tagged = self.buffers.s_decode_tokens.tagged;
            indefinite_string_major_type = self.buffers.s_decode_tokens.indefinite_string_major_type;
        }
        sw: switch (resume_point) {
            0 => {
                if (self.state.end_of_data) {
                    status = Status.note_end_of_data;
                    continue :sw 1001;
                }
                continue :sw 1007;
            },
            1, 2 => continue :sw 1007,
            3 => continue :sw 1007,
            4, 5 => continue :sw 1034,
            6, 7 => continue :sw 1046,
            8 => continue :sw 1055,
            1001 => {
                self.state.p_decode_tokens = 0;
                continue :sw 1012;
            },
            1003 => {
                self.state.end_of_data = true;
                continue :sw 1001;
            },
            1007 => {
                if ((tokenDistance(dst_end, dst_ptr)) <= 1) continue :sw 1010 else continue :sw 1011;
            },
            1008 => continue :sw 1009,
            1009 => {
                if (@intFromPtr(src_ptr) > @intFromPtr(src_start)) {
                    src_ptr -= 1;
                    status = error_bad_input;
                    continue :sw 1012;
                }
                status = error_internal_error_inconsistent_i_o;
                continue :sw 1012;
            },
            1010 => {
                status = Status.suspension_short_write;
                resume_point = 1;
                continue :sw 1013;
            },
            1011 => {
                if (src_end == src_ptr) continue :sw 1014 else continue :sw 1015;
            },
            1012 => {
                dst.meta.wi = tokenDistance(dst_ptr, dst.data.ptr);
                src.meta.ri = byteDistance(src_ptr, src.data.ptr);
                if (status.isError()) {
                    self.state.magic = MAGIC_DISABLED;
                }
                return status;
            },
            1013 => {
                self.state.p_decode_tokens = if (status.isSuspension()) resume_point else 0;
                self.state.active_coroutine = if (status.isSuspension()) 1 else 0;
                self.buffers.s_decode_tokens.string_length = string_length;
                self.buffers.s_decode_tokens.depth = depth;
                self.buffers.s_decode_tokens.tagged = tagged;
                self.buffers.s_decode_tokens.indefinite_string_major_type = indefinite_string_major_type;
                continue :sw 1012;
            },
            1014 => {
                if (src.meta.closed) {
                    status = error_bad_input;
                    continue :sw 1012;
                }
                status = Status.suspension_short_read;
                resume_point = 2;
                continue :sw 1013;
            },
            1015 => {
                c8 = peekU8(src_ptr);
                if ((@as(u32, indefinite_string_major_type) != 0) and (@as(i32, indefinite_string_major_type) != @as(i32, @as(u8, @bitCast(@as(i8, @truncate(@as(i32, c8) >> 5))))))) {
                    if (@as(u32, c8) != 255) {
                        status = error_bad_input;
                        continue :sw 1012;
                    }
                    vminor = 4194560;
                    if (@as(u32, indefinite_string_major_type) == 3) {
                        vminor |= 19;
                    }
                    indefinite_string_major_type = 0;
                    src_ptr += 1;
                    dst_ptr[0] = makeToken(((@as(u64, vminor)) << 17) | (@as(u64, 1) << 0));
                    dst_ptr += 1;
                    continue :sw 1016;
                }
                src_ptr += 1;
                c_major = @as(u8, @bitCast(@as(i8, @truncate(@as(i32, c8) >> 5))));
                c_minor = @as(u8, @truncate(@as(u32, c8) & 31));
                if (@as(u32, c_minor) < 24) continue :sw 1017 else continue :sw 1021;
            },
            1016 => {
                tagged = false;
                continue :sw 1052;
            },
            1017 => {
                {
                    string_length = @as(u64, c_minor);
                }
                continue :sw 1018;
            },
            1018 => {
                if (@as(u32, c_major) == 0) continue :sw 1024 else continue :sw 1026;
            },
            1021 => {
                if (@as(u32, c_minor) == 24) {
                    if ((byteDistance(src_end, src_ptr)) >= 1) {
                        string_length = @as(u64, peekU8(src_ptr));
                        src_ptr += 1;
                        continue :sw 1018;
                    }
                } else if (@as(u32, c_minor) == 25) {
                    if ((byteDistance(src_end, src_ptr)) >= 2) {
                        string_length = @as(u64, peekU16BE(src_ptr));
                        src_ptr += 2;
                        continue :sw 1018;
                    }
                } else if (@as(u32, c_minor) == 26) {
                    if ((byteDistance(src_end, src_ptr)) >= 4) {
                        string_length = @as(u64, peekU32BE(src_ptr));
                        src_ptr += 4;
                        continue :sw 1018;
                    }
                } else if (@as(u32, c_minor) == 27) {
                    if ((byteDistance(src_end, src_ptr)) >= 8) {
                        string_length = peekU64BE(src_ptr);
                        src_ptr += 8;
                        continue :sw 1018;
                    }
                } else {
                    string_length = 0;
                    continue :sw 1018;
                }
                if (@intFromPtr(src_ptr) > @intFromPtr(src_start)) continue :sw 1022 else continue :sw 1023;
            },
            1022 => {
                src_ptr -= 1;
                if (src.meta.closed) {
                    status = error_bad_input;
                    continue :sw 1012;
                }
                status = Status.suspension_short_read;
                resume_point = 3;
                continue :sw 1013;
            },
            1023 => {
                status = error_internal_error_inconsistent_i_o;
                continue :sw 1012;
            },
            1024 => {
                {
                    if (@as(u32, c_minor) < 26) {
                        dst_ptr[0] = makeToken(((@as(u64, 14680064 | (@as(u32, @truncate(string_length & 65535))))) << 17) | ((@as(u64, @as(u32, TOKEN_LENGTHS[@intCast(c_minor)]))) << 0));
                        dst_ptr += 1;
                        continue :sw 1016;
                    } else if (@as(u32, c_minor) < 28) {
                        dst_ptr[0] = makeToken((((@as(u64, 14680064 | (@as(u32, @truncate(string_length >> 46))))) << 17) | (@as(u64, 1) << 16)) | (@as(u64, 0) << 0));
                        dst_ptr += 1;
                        dst_ptr[0] = makeToken((~(string_length & 70368744177663) << 17) | ((@as(u64, @as(u32, TOKEN_LENGTHS[@intCast(c_minor)]))) << 0));
                        dst_ptr += 1;
                        continue :sw 1016;
                    }
                }
                continue :sw 1008;
            },
            1026 => {
                if (@as(u32, c_major) == 1) continue :sw 1027 else continue :sw 1029;
            },
            1027 => {
                {
                    if (@as(u32, c_minor) < 26) {
                        dst_ptr[0] = makeToken(((@as(u64, 12582912 | (2097151 -% (@as(u32, @truncate(string_length & 65535)))))) << 17) | ((@as(u64, @as(u32, TOKEN_LENGTHS[@intCast(c_minor)]))) << 0));
                        dst_ptr += 1;
                        continue :sw 1016;
                    } else if (@as(u32, c_minor) < 28) {
                        if (string_length < 9223372036854775808) {
                            dst_ptr[0] = makeToken((((@as(u64, 12582912 | (2097151 -% (@as(u32, @truncate(string_length >> 46)))))) << 17) | (@as(u64, 1) << 16)) | (@as(u64, 0) << 0));
                            dst_ptr += 1;
                            dst_ptr[0] = makeToken((~((18446744073709551615 -% string_length) & 70368744177663) << 17) | ((@as(u64, @as(u32, TOKEN_LENGTHS[@intCast(c_minor)]))) << 0));
                            dst_ptr += 1;
                        } else {
                            dst_ptr[0] = makeToken(((@as(u64, 731642) << 42) | (@as(u64, 16777216) << 17)) | (@as(u64, 9) << 0));
                            dst_ptr += 1;
                        }
                        continue :sw 1016;
                    }
                }
                continue :sw 1008;
            },
            1029 => {
                if (@as(u32, c_major) == 2) continue :sw 1030 else continue :sw 1032;
            },
            1030 => {
                if (@as(u32, c_minor) < 28) {
                    if (string_length == 0) {
                        v_continued = 0;
                        if (@as(u32, indefinite_string_major_type) > 0) {
                            v_continued = 1;
                        }
                        dst_ptr[0] = makeToken(((@as(u64, 4194560) << 17) | ((@as(u64, v_continued)) << 16)) | ((@as(u64, @as(u32, TOKEN_LENGTHS[@intCast(c_minor)]))) << 0));
                        dst_ptr += 1;
                        if (@as(u32, indefinite_string_major_type) > 0) {
                            continue :sw 1007;
                        }
                        continue :sw 1016;
                    }
                    dst_ptr[0] = makeToken(((@as(u64, 4194560) << 17) | (@as(u64, 1) << 16)) | ((@as(u64, @as(u32, TOKEN_LENGTHS[@intCast(c_minor)]))) << 0));
                    dst_ptr += 1;
                } else if (@as(u32, c_minor) == 31) {
                    if (@as(u32, indefinite_string_major_type) != 0) {
                        continue :sw 1009;
                    }
                    indefinite_string_major_type = 2;
                    dst_ptr[0] = makeToken(((@as(u64, 4194560) << 17) | (@as(u64, 1) << 16)) | (@as(u64, 1) << 0));
                    dst_ptr += 1;
                    continue :sw 1007;
                } else {
                    continue :sw 1009;
                }
                continue :sw 1034;
            },
            1032 => {
                if (@as(u32, c_major) == 3) continue :sw 1042 else continue :sw 1044;
            },
            1034 => {
                if (dst_end == dst_ptr) continue :sw 1035 else continue :sw 1036;
            },
            1035 => {
                status = Status.suspension_short_write;
                resume_point = 4;
                continue :sw 1013;
            },
            1036 => {
                n64 = @as(u64, @min(string_length, byteDistance(src_end, src_ptr)));
                token_length = @as(u32, @truncate(n64 & 65535));
                if (n64 > 65535) continue :sw 1037 else continue :sw 1039;
            },
            1037 => {
                {
                    token_length = 65535;
                }
                continue :sw 1038;
            },
            1038 => {
                if ((byteDistance(src_end, src_ptr)) < (@as(u64, token_length))) {
                    status = error_internal_error_inconsistent_token_length;
                    continue :sw 1012;
                }
                string_length -%= @as(u64, token_length);
                v_continued = 0;
                if ((string_length > 0) or (@as(u32, indefinite_string_major_type) > 0)) {
                    v_continued = 1;
                }
                src_ptr += @as(usize, @intCast(token_length));
                dst_ptr[0] = makeToken(((@as(u64, 4194816) << 17) | ((@as(u64, v_continued)) << 16)) | ((@as(u64, token_length)) << 0));
                dst_ptr += 1;
                if (string_length > 0) {
                    continue :sw 1034;
                } else if (@as(u32, indefinite_string_major_type) > 0) {
                    continue :sw 1007;
                }
                continue :sw 1016;
            },
            1039 => {
                if (token_length <= 0) continue :sw 1040 else continue :sw 1038;
            },
            1040 => {
                if (src.meta.closed) {
                    status = error_bad_input;
                    continue :sw 1012;
                }
                status = Status.suspension_short_read;
                resume_point = 5;
                continue :sw 1013;
            },
            1042 => {
                if (@as(u32, c_minor) < 28) {
                    if (string_length == 0) {
                        v_continued = 0;
                        if (@as(u32, indefinite_string_major_type) > 0) {
                            v_continued = 1;
                        }
                        dst_ptr[0] = makeToken(((@as(u64, 4194579) << 17) | ((@as(u64, v_continued)) << 16)) | ((@as(u64, @as(u32, TOKEN_LENGTHS[@intCast(c_minor)]))) << 0));
                        dst_ptr += 1;
                        if (@as(u32, indefinite_string_major_type) > 0) {
                            continue :sw 1007;
                        }
                        continue :sw 1016;
                    }
                    dst_ptr[0] = makeToken(((@as(u64, 4194579) << 17) | (@as(u64, 1) << 16)) | ((@as(u64, @as(u32, TOKEN_LENGTHS[@intCast(c_minor)]))) << 0));
                    dst_ptr += 1;
                } else if (@as(u32, c_minor) == 31) {
                    if (@as(u32, indefinite_string_major_type) != 0) {
                        continue :sw 1009;
                    }
                    indefinite_string_major_type = 3;
                    dst_ptr[0] = makeToken(((@as(u64, 4194579) << 17) | (@as(u64, 1) << 16)) | (@as(u64, 1) << 0));
                    dst_ptr += 1;
                    continue :sw 1007;
                } else {
                    continue :sw 1009;
                }
                continue :sw 1046;
            },
            1044 => {
                if (@as(u32, c_major) == 4) {
                    if (@as(u32, TOKEN_LENGTHS[@intCast(c_minor)]) == 0) {
                        continue :sw 1009;
                    } else if (depth >= 1024) {
                        token_length = @as(u32, TOKEN_LENGTHS[@intCast(c_minor)]);
                        while ((token_length > 0) and (@intFromPtr(src_ptr) > @intFromPtr(src_start))) {
                            src_ptr -= 1;
                            token_length -%= 1;
                        }
                        status = error_unsupported_recursion_depth;
                        continue :sw 1012;
                    }
                    vminor = 2105361;
                    vminor_alt = 2101282;
                    if (depth > 0) {
                        stack_byte = (depth -% 1) / 16;
                        stack_bit = ((depth -% 1) & 15) *% 2;
                        if (0 == (self.buffers.stack[@intCast(stack_byte)] & (@as(u32, 1) << @intCast(stack_bit)))) {
                            vminor = 2105377;
                            vminor_alt = 2105378;
                        } else {
                            vminor = 2105409;
                            vminor_alt = 2113570;
                        }
                    }
                    dst_ptr[0] = makeToken(((@as(u64, vminor)) << 17) | ((@as(u64, @as(u32, TOKEN_LENGTHS[@intCast(c_minor)]))) << 0));
                    dst_ptr += 1;
                    if ((@as(u32, c_minor) < 28) and (string_length == 0)) {
                        dst_ptr[0] = makeToken(((@as(u64, vminor_alt)) << 17) | (@as(u64, 0) << 0));
                        dst_ptr += 1;
                        continue :sw 1016;
                    }
                    stack_byte = depth / 16;
                    stack_bit = (depth & 15) *% 2;
                    self.buffers.stack[@intCast(stack_byte)] &= 4294967295 ^ (@as(u32, 3) << @intCast(stack_bit));
                    self.buffers.container_num_remaining[@intCast(depth)] = string_length;
                    depth +%= 1;
                    tagged = false;
                    continue :sw 1007;
                } else if (@as(u32, c_major) == 5) {
                    if (@as(u32, TOKEN_LENGTHS[@intCast(c_minor)]) == 0) {
                        continue :sw 1009;
                    } else if (depth >= 1024) {
                        token_length = @as(u32, TOKEN_LENGTHS[@intCast(c_minor)]);
                        while ((token_length > 0) and (@intFromPtr(src_ptr) > @intFromPtr(src_start))) {
                            src_ptr -= 1;
                            token_length -%= 1;
                        }
                        status = error_unsupported_recursion_depth;
                        continue :sw 1012;
                    }
                    vminor = 2113553;
                    vminor_alt = 2101314;
                    if (depth > 0) {
                        stack_byte = (depth -% 1) / 16;
                        stack_bit = ((depth -% 1) & 15) *% 2;
                        if (0 == (self.buffers.stack[@intCast(stack_byte)] & (@as(u32, 1) << @intCast(stack_bit)))) {
                            vminor = 2113569;
                            vminor_alt = 2105410;
                        } else {
                            vminor = 2113601;
                            vminor_alt = 2113602;
                        }
                    }
                    dst_ptr[0] = makeToken(((@as(u64, vminor)) << 17) | ((@as(u64, @as(u32, TOKEN_LENGTHS[@intCast(c_minor)]))) << 0));
                    dst_ptr += 1;
                    if ((@as(u32, c_minor) < 28) and (string_length == 0)) {
                        dst_ptr[0] = makeToken(((@as(u64, vminor_alt)) << 17) | (@as(u64, 0) << 0));
                        dst_ptr += 1;
                        continue :sw 1016;
                    }
                    stack_byte = depth / 16;
                    stack_bit = (depth & 15) *% 2;
                    self.buffers.stack[@intCast(stack_byte)] |= @as(u32, 3) << @intCast(stack_bit);
                    self.buffers.container_num_remaining[@intCast(depth)] = string_length;
                    depth +%= 1;
                    tagged = false;
                    continue :sw 1007;
                } else if (@as(u32, c_major) == 6) {
                    if (@as(u32, c_minor) >= 28) {
                        continue :sw 1009;
                    }
                    if (string_length < 262144) {
                        dst_ptr[0] = makeToken(((@as(u64, 731642) << 42) | ((@as(u64, 4194304 | (@as(u32, @truncate(string_length))))) << 17)) | ((@as(u64, @as(u32, TOKEN_LENGTHS[@intCast(c_minor)]))) << 0));
                        dst_ptr += 1;
                    } else {
                        dst_ptr[0] = makeToken((((@as(u64, 731642) << 42) | ((@as(u64, 4194304 | (@as(u32, @truncate(string_length >> 46))))) << 17)) | (@as(u64, 1) << 16)) | (@as(u64, 0) << 0));
                        dst_ptr += 1;
                        dst_ptr[0] = makeToken((~(string_length & 70368744177663) << 17) | ((@as(u64, @as(u32, TOKEN_LENGTHS[@intCast(c_minor)]))) << 0));
                        dst_ptr += 1;
                    }
                    tagged = true;
                    continue :sw 1007;
                } else if (@as(u32, c_major) == 7) {
                    if (@as(u32, c_minor) < 20) {
                        dst_ptr[0] = makeToken(((@as(u64, 731642) << 42) | ((@as(u64, 8388608 | (@as(u32, @truncate(string_length & 255))))) << 17)) | (@as(u64, 1) << 0));
                        dst_ptr += 1;
                        continue :sw 1016;
                    } else if (@as(u32, c_minor) < 24) {
                        dst_ptr[0] = makeToken(((@as(u64, LITERALS[@as(usize, @intCast(@as(u8, @truncate(@as(u32, c_minor) & 3))))])) << 17) | (@as(u64, 1) << 0));
                        dst_ptr += 1;
                        continue :sw 1016;
                    } else if (@as(u32, c_minor) == 24) {
                        if (string_length < 32) {
                            if (!(@intFromPtr(src_ptr) > @intFromPtr(src_start))) {
                                status = error_internal_error_inconsistent_i_o;
                                continue :sw 1012;
                            }
                            src_ptr -= 1;
                            continue :sw 1009;
                        }
                        dst_ptr[0] = makeToken(((@as(u64, 731642) << 42) | ((@as(u64, 8388608 | (@as(u32, @truncate(string_length & 255))))) << 17)) | (@as(u64, 2) << 0));
                        dst_ptr += 1;
                        continue :sw 1016;
                    } else if (@as(u32, c_minor) < 28) {
                        dst_ptr[0] = makeToken((@as(u64, 10490113) << 17) | ((@as(u64, @as(u32, TOKEN_LENGTHS[@intCast(c_minor)]))) << 0));
                        dst_ptr += 1;
                        continue :sw 1016;
                    } else if (@as(u32, c_minor) == 31) {
                        if (tagged or (depth <= 0)) {
                            continue :sw 1009;
                        }
                        depth -%= 1;
                        if (self.buffers.container_num_remaining[@intCast(depth)] != 0) {
                            continue :sw 1009;
                        }
                        stack_byte = depth / 16;
                        stack_bit = (depth & 15) *% 2;
                        stack_val = 3 & (self.buffers.stack[@intCast(stack_byte)] >> @intCast(stack_bit));
                        if (stack_val == 1) {
                            continue :sw 1009;
                        }
                        if (stack_val != 3) {
                            vminor_alt = 2097186;
                        } else {
                            vminor_alt = 2097218;
                        }
                        if (depth <= 0) {
                            vminor_alt |= 4096;
                        } else {
                            stack_byte = (depth -% 1) / 16;
                            stack_bit = ((depth -% 1) & 15) *% 2;
                            if (0 == (self.buffers.stack[@intCast(stack_byte)] & (@as(u32, 1) << @intCast(stack_bit)))) {
                                vminor_alt |= 8192;
                            } else {
                                vminor_alt |= 16384;
                            }
                        }
                        dst_ptr[0] = makeToken(((@as(u64, vminor_alt)) << 17) | (@as(u64, 1) << 0));
                        dst_ptr += 1;
                        continue :sw 1016;
                    }
                }
                continue :sw 1008;
            },
            1046 => {
                if (dst_end == dst_ptr) continue :sw 1047 else continue :sw 1048;
            },
            1047 => {
                status = Status.suspension_short_write;
                resume_point = 6;
                continue :sw 1013;
            },
            1048 => {
                n64 = @as(u64, @min(string_length, 65535));
                n64 = utf8.longestValidPrefix(src_ptr, @min(byteDistance(src_end, src_ptr), n64));
                token_length = @as(u32, @truncate(n64 & 65535));
                if (token_length <= 0) continue :sw 1049 else continue :sw 1050;
            },
            1049 => {
                if (src.meta.closed or ((byteDistance(src_end, src_ptr)) >= 4)) {
                    status = error_bad_input;
                    continue :sw 1012;
                }
                status = Status.suspension_short_read;
                resume_point = 7;
                continue :sw 1013;
            },
            1050 => {
                if ((byteDistance(src_end, src_ptr)) < (@as(u64, token_length))) {
                    status = error_internal_error_inconsistent_token_length;
                    continue :sw 1012;
                }
                string_length -%= @as(u64, token_length);
                v_continued = 0;
                if ((string_length > 0) or (@as(u32, indefinite_string_major_type) > 0)) {
                    v_continued = 1;
                }
                src_ptr += @as(usize, @intCast(token_length));
                dst_ptr[0] = makeToken(((@as(u64, 4194819) << 17) | ((@as(u64, v_continued)) << 16)) | ((@as(u64, token_length)) << 0));
                dst_ptr += 1;
                if (string_length > 0) {
                    continue :sw 1046;
                } else if (@as(u32, indefinite_string_major_type) > 0) {
                    continue :sw 1007;
                }
                continue :sw 1016;
            },
            1052 => {
                if (depth > 0) continue :sw 1053 else continue :sw 1003;
            },
            1053 => {
                stack_byte = (depth -% 1) / 16;
                stack_bit = ((depth -% 1) & 15) *% 2;
                self.buffers.stack[@intCast(stack_byte)] ^= @as(u32, 1) << @intCast(stack_bit +% 1);
                if (1 == (3 & (self.buffers.stack[@intCast(stack_byte)] >> @intCast(stack_bit)))) {
                    continue :sw 1007;
                }
                if (self.buffers.container_num_remaining[@as(usize, @intCast(depth -% 1))] <= 0) {
                    continue :sw 1007;
                }
                self.buffers.container_num_remaining[@as(usize, @intCast(depth -% 1))] -%= 1;
                if (self.buffers.container_num_remaining[@as(usize, @intCast(depth -% 1))] > 0) {
                    continue :sw 1007;
                }
                continue :sw 1055;
            },
            1054 => {
                depth -%= 1;
                stack_byte = depth / 16;
                stack_bit = (depth & 15) *% 2;
                if (0 == (self.buffers.stack[@intCast(stack_byte)] & (@as(u32, 1) << @intCast(stack_bit)))) {
                    vminor_alt = 2097186;
                } else {
                    vminor_alt = 2097218;
                }
                if (depth <= 0) {
                    vminor_alt |= 4096;
                } else {
                    stack_byte = (depth -% 1) / 16;
                    stack_bit = ((depth -% 1) & 15) *% 2;
                    if (0 == (self.buffers.stack[@intCast(stack_byte)] & (@as(u32, 1) << @intCast(stack_bit)))) {
                        vminor_alt |= 8192;
                    } else {
                        vminor_alt |= 16384;
                    }
                }
                dst_ptr[0] = makeToken(((@as(u64, vminor_alt)) << 17) | (@as(u64, 0) << 0));
                dst_ptr += 1;
                continue :sw 1052;
            },
            1055 => {
                if (dst_end == dst_ptr) continue :sw 1056 else continue :sw 1054;
            },
            1056 => {
                status = Status.suspension_short_write;
                resume_point = 8;
                continue :sw 1013;
            },
            else => unreachable,
        }
    }
};
