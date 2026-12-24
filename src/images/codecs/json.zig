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
const peekU16LE = base.peekU16LE;
const peekU24LE = base.peekU24LE;
const peekU32LE = base.peekU32LE;
const peekU48LE = base.peekU48LE;
const peekU64LE = base.peekU64LE;
const peekU8 = base.peekU8;
const privIoReaderMatch7 = base.privIoReaderMatch7;
const tokenDistance = base.tokenDistance;

pub const error_bad_c0_control_code: Status = .{ .repr = "#json: bad C0 control code" };
pub const error_bad_utf_8: Status = .{ .repr = "#json: bad UTF-8" };
pub const error_bad_backslash_escape: Status = .{ .repr = "#json: bad backslash-escape" };
pub const error_bad_input: Status = .{ .repr = "#json: bad input" };
pub const error_bad_new_line_in_a_string: Status = .{ .repr = "#json: bad new-line in a string" };
pub const error_bad_quirk_combination: Status = .{ .repr = "#json: bad quirk combination" };
pub const error_unsupported_number_length: Status = .{ .repr = "#json: unsupported number length" };
pub const error_unsupported_recursion_depth: Status = .{ .repr = "#json: unsupported recursion depth" };
pub const error_internal_error_inconsistent_i_o: Status = .{ .repr = "#json: internal error: inconsistent I/O" };
pub const DECODER_WORKBUF_LEN_MAX_INCL_WORST_CASE = 0;
pub const DECODER_DEPTH_MAX_INCL = 1024;
pub const DECODER_DST_TOKEN_BUFFER_LENGTH_MIN_INCL = 1;
pub const DECODER_SRC_IO_BUFFER_LENGTH_MIN_INCL = 100;
pub const QUIRK_ALLOW_ASCII_CONTROL_CODES = 1167656960;
pub const QUIRK_ALLOW_BACKSLASH_A = 1167656961;
pub const QUIRK_ALLOW_BACKSLASH_CAPITAL_U = 1167656962;
pub const QUIRK_ALLOW_BACKSLASH_E = 1167656963;
pub const QUIRK_ALLOW_BACKSLASH_NEW_LINE = 1167656964;
pub const QUIRK_ALLOW_BACKSLASH_QUESTION_MARK = 1167656965;
pub const QUIRK_ALLOW_BACKSLASH_SINGLE_QUOTE = 1167656966;
pub const QUIRK_ALLOW_BACKSLASH_V = 1167656967;
pub const QUIRK_ALLOW_BACKSLASH_X_AS_CODE_POINTS = 1167656969;
pub const QUIRK_ALLOW_BACKSLASH_ZERO = 1167656970;
pub const QUIRK_ALLOW_COMMENT_BLOCK = 1167656971;
pub const QUIRK_ALLOW_COMMENT_LINE = 1167656972;
pub const QUIRK_ALLOW_EXTRA_COMMA = 1167656973;
pub const QUIRK_ALLOW_INF_NAN_NUMBERS = 1167656974;
pub const QUIRK_ALLOW_LEADING_ASCII_RECORD_SEPARATOR = 1167656975;
pub const QUIRK_ALLOW_LEADING_UNICODE_BYTE_ORDER_MARK = 1167656976;
pub const QUIRK_ALLOW_TRAILING_FILLER = 1167656977;
pub const QUIRK_EXPECT_TRAILING_NEW_LINE_OR_EOF = 1167656978;
pub const QUIRK_JSON_POINTER_ALLOW_TILDE_N_TILDE_R_TILDE_T = 1167656979;
pub const QUIRK_REPLACE_INVALID_UNICODE = 1167656980;
pub const DECODER_NUMBER_LENGTH_MAX_INCL = 99;
pub const CLASS_WHITESPACE = 0;
pub const CLASS_STRING = 1;
pub const CLASS_COMMA = 2;
pub const CLASS_COLON = 3;
pub const CLASS_NUMBER = 4;
pub const CLASS_OPEN_CURLY_BRACE = 5;
pub const CLASS_CLOSE_CURLY_BRACE = 6;
pub const CLASS_OPEN_SQUARE_BRACKET = 7;
pub const CLASS_CLOSE_SQUARE_BRACKET = 8;
pub const CLASS_FALSE = 9;
pub const CLASS_TRUE = 10;
pub const CLASS_NULL_NAN_INF = 11;
pub const CLASS_COMMENT = 12;
pub const EXPECT_VALUE = 7858;
pub const EXPECT_NON_STRING_VALUE = 7856;
pub const EXPECT_STRING = 4098;
pub const EXPECT_COMMA = 4100;
pub const EXPECT_COLON = 4104;
pub const EXPECT_NUMBER = 4112;
pub const EXPECT_CLOSE_CURLY_BRACE = 4160;
pub const EXPECT_CLOSE_SQUARE_BRACKET = 4352;
pub const QUIRKS_BASE = 1167656960;
pub const QUIRKS_COUNT = 21;
const LUT_BACKSLASHES: [256]u8 = .{
    0, 0, 0,   0, 0,   0, 0,   0, 0, 0, 3, 0, 0,   0, 0,   0,
    0, 0, 0,   0, 0,   0, 0,   0, 0, 0, 0, 0, 0,   0, 0,   0,
    0, 0, 162, 0, 0,   0, 0,   5, 0, 0, 0, 0, 0,   0, 0,   175,
    7, 0, 0,   0, 0,   0, 0,   0, 0, 0, 0, 0, 0,   0, 0,   4,
    0, 0, 0,   0, 0,   0, 0,   0, 0, 0, 0, 0, 0,   0, 0,   0,
    0, 0, 0,   0, 0,   0, 0,   0, 0, 0, 0, 0, 220, 0, 0,   0,
    0, 1, 136, 0, 0,   2, 140, 0, 0, 0, 0, 0, 0,   0, 138, 0,
    0, 0, 141, 0, 137, 0, 6,   0, 0, 0, 0, 0, 0,   0, 0,   0,
    0, 0, 0,   0, 0,   0, 0,   0, 0, 0, 0, 0, 0,   0, 0,   0,
    0, 0, 0,   0, 0,   0, 0,   0, 0, 0, 0, 0, 0,   0, 0,   0,
    0, 0, 0,   0, 0,   0, 0,   0, 0, 0, 0, 0, 0,   0, 0,   0,
    0, 0, 0,   0, 0,   0, 0,   0, 0, 0, 0, 0, 0,   0, 0,   0,
    0, 0, 0,   0, 0,   0, 0,   0, 0, 0, 0, 0, 0,   0, 0,   0,
    0, 0, 0,   0, 0,   0, 0,   0, 0, 0, 0, 0, 0,   0, 0,   0,
    0, 0, 0,   0, 0,   0, 0,   0, 0, 0, 0, 0, 0,   0, 0,   0,
    0, 0, 0,   0, 0,   0, 0,   0, 0, 0, 0, 0, 0,   0, 0,   0,
};
const LUT_QUIRKY_BACKSLASHES_QUIRKS: [8]u8 = .{ 0, 1, 3, 4, 5, 6, 7, 10 };
const LUT_QUIRKY_BACKSLASHES_CHARS: [8]u8 = .{ 0, 7, 27, 10, 63, 39, 11, 0 };
const LUT_CHARS: [256]u8 = .{
    128, 129, 130, 131, 132, 133, 134, 135, 136, 137, 138, 139, 140, 141, 142, 143,
    144, 145, 146, 147, 148, 149, 150, 151, 152, 153, 154, 155, 156, 157, 158, 159,
    0,   0,   1,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,
    0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,
    0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,
    0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   2,   0,   0,   0,
    0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,
    0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0,
    16,  16,  16,  16,  16,  16,  16,  16,  16,  16,  16,  16,  16,  16,  16,  16,
    16,  16,  16,  16,  16,  16,  16,  16,  16,  16,  16,  16,  16,  16,  16,  16,
    16,  16,  16,  16,  16,  16,  16,  16,  16,  16,  16,  16,  16,  16,  16,  16,
    16,  16,  16,  16,  16,  16,  16,  16,  16,  16,  16,  16,  16,  16,  16,  16,
    32,  32,  3,   3,   3,   3,   3,   3,   3,   3,   3,   3,   3,   3,   3,   3,
    3,   3,   3,   3,   3,   3,   3,   3,   3,   3,   3,   3,   3,   3,   3,   3,
    4,   4,   4,   4,   4,   4,   4,   4,   4,   4,   4,   4,   4,   4,   4,   4,
    5,   5,   5,   5,   5,   32,  32,  32,  32,  32,  32,  32,  32,  32,  32,  32,
};
const LUT_CLASSES: [256]u8 = .{
    15, 15, 15, 15, 15, 15, 15, 15, 15, 0,  0,  15, 15, 0,  15, 15,
    15, 15, 15, 15, 15, 15, 15, 15, 15, 15, 15, 15, 15, 15, 15, 15,
    0,  15, 1,  15, 15, 15, 15, 15, 15, 15, 15, 11, 2,  4,  15, 12,
    4,  4,  4,  4,  4,  4,  4,  4,  4,  4,  3,  15, 15, 15, 15, 15,
    15, 15, 15, 15, 15, 15, 15, 15, 15, 11, 15, 15, 15, 15, 11, 15,
    15, 15, 15, 15, 15, 15, 15, 15, 15, 15, 15, 7,  15, 8,  15, 15,
    15, 15, 15, 15, 15, 15, 9,  15, 15, 11, 15, 15, 15, 15, 11, 15,
    15, 15, 15, 15, 10, 15, 15, 15, 15, 15, 15, 5,  15, 6,  15, 15,
    15, 15, 15, 15, 15, 15, 15, 15, 15, 15, 15, 15, 15, 15, 15, 15,
    15, 15, 15, 15, 15, 15, 15, 15, 15, 15, 15, 15, 15, 15, 15, 15,
    15, 15, 15, 15, 15, 15, 15, 15, 15, 15, 15, 15, 15, 15, 15, 15,
    15, 15, 15, 15, 15, 15, 15, 15, 15, 15, 15, 15, 15, 15, 15, 15,
    15, 15, 15, 15, 15, 15, 15, 15, 15, 15, 15, 15, 15, 15, 15, 15,
    15, 15, 15, 15, 15, 15, 15, 15, 15, 15, 15, 15, 15, 15, 15, 15,
    15, 15, 15, 15, 15, 15, 15, 15, 15, 15, 15, 15, 15, 15, 15, 15,
    15, 15, 15, 15, 15, 15, 15, 15, 15, 15, 15, 15, 15, 15, 15, 15,
};
const LUT_DECIMAL_DIGITS: [256]u8 = .{
    0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0, 0, 0, 0, 0, 0,
    0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0, 0, 0, 0, 0, 0,
    0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0, 0, 0, 0, 0, 0,
    128, 129, 130, 131, 132, 133, 134, 135, 136, 137, 0, 0, 0, 0, 0, 0,
    0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0, 0, 0, 0, 0, 0,
    0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0, 0, 0, 0, 0, 0,
    0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0, 0, 0, 0, 0, 0,
    0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0, 0, 0, 0, 0, 0,
    0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0, 0, 0, 0, 0, 0,
    0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0, 0, 0, 0, 0, 0,
    0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0, 0, 0, 0, 0, 0,
    0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0, 0, 0, 0, 0, 0,
    0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0, 0, 0, 0, 0, 0,
    0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0, 0, 0, 0, 0, 0,
    0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0, 0, 0, 0, 0, 0,
    0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0, 0, 0, 0, 0, 0,
};
const LUT_HEXADECIMAL_DIGITS: [256]u8 = .{
    0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0, 0, 0, 0, 0, 0,
    0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0, 0, 0, 0, 0, 0,
    0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0, 0, 0, 0, 0, 0,
    128, 129, 130, 131, 132, 133, 134, 135, 136, 137, 0, 0, 0, 0, 0, 0,
    0,   138, 139, 140, 141, 142, 143, 0,   0,   0,   0, 0, 0, 0, 0, 0,
    0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0, 0, 0, 0, 0, 0,
    0,   138, 139, 140, 141, 142, 143, 0,   0,   0,   0, 0, 0, 0, 0, 0,
    0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0, 0, 0, 0, 0, 0,
    0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0, 0, 0, 0, 0, 0,
    0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0, 0, 0, 0, 0, 0,
    0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0, 0, 0, 0, 0, 0,
    0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0, 0, 0, 0, 0, 0,
    0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0, 0, 0, 0, 0, 0,
    0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0, 0, 0, 0, 0, 0,
    0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0, 0, 0, 0, 0, 0,
    0,   0,   0,   0,   0,   0,   0,   0,   0,   0,   0, 0, 0, 0, 0, 0,
};

pub const Decoder = struct {
    state: struct {
        magic: u32 = 0,
        active_coroutine: u32 = 0,
        quirks: [21]bool = std.mem.zeroes([21]bool),
        allow_leading_ars: bool = false,
        allow_leading_ubom: bool = false,
        end_of_data: bool = false,
        trailer_stop: u8 = 0,
        comment_type: u8 = 0,
        p_decode_tokens: u32 = 0,
        p_decode_leading: u32 = 0,
        p_decode_comment: u32 = 0,
        p_decode_inf_nan: u32 = 0,
        p_decode_trailer: u32 = 0,
    } = .{},
    buffers: struct {
        stack: [32]u32 = @splat(0),
        s_decode_tokens: struct {
            depth: u32 = 0,
            expect: u32 = 0,
            expect_after_value: u32 = 0,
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
        if ((self.state.magic != MAGIC_OK) and (self.state.magic != MAGIC_DISABLED)) {
            return 0;
        }
        var v_key: u32 = 0;
        if (key >= 1167656960) {
            v_key = key -% 1167656960;
            if (v_key < 21) {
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
        if (key >= 1167656960) {
            key -%= 1167656960;
            if (key < 21) {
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
        var vminor: u32 = 0;
        var number_length: u32 = 0;
        var number_status: u32 = 0;
        var string_length: u32 = 0;
        var whitespace_length: u32 = 0;
        var depth: u32 = 0;
        var stack_byte: u32 = 0;
        var stack_bit: u32 = 0;
        var match: u32 = 0;
        var c32: u32 = 0;
        var c8: u8 = 0;
        var backslash: u8 = 0;
        var char: u8 = 0;
        var class: u8 = 0;
        var multi_byte_utf8: u32 = 0;
        var backslash_x_ok: u8 = 0;
        var backslash_x_value: u8 = 0;
        var backslash_x_string: u32 = 0;
        var uni4_ok: u8 = 0;
        var uni4_string: u64 = 0;
        var uni4_value: u32 = 0;
        var uni4_high_surrogate: u32 = 0;
        var uni8_ok: u8 = 0;
        var uni8_string: u64 = 0;
        var uni8_value: u32 = 0;
        var expect: u32 = 0;
        var expect_after_value: u32 = 0;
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
            depth = self.buffers.s_decode_tokens.depth;
            expect = self.buffers.s_decode_tokens.expect;
            expect_after_value = self.buffers.s_decode_tokens.expect_after_value;
        }
        sw: switch (resume_point) {
            0 => {
                if (self.state.end_of_data) {
                    status = Status.note_end_of_data;
                    continue :sw 1001;
                }
                if (self.state.quirks[18]) {
                    if ((self.state.quirks[11] or self.state.quirks[12]) or self.state.quirks[17]) {
                        status = error_bad_quirk_combination;
                        continue :sw 1002;
                    }
                }
                if (self.state.quirks[15] or self.state.quirks[16]) continue :sw 1003 else continue :sw 1004;
            },
            1 => {
                status = self.decodeLeading(dst, src);
                dst_ptr = dst.data.ptr + dst.meta.wi;
                src_ptr = src.data.ptr + src.meta.ri;
                if (!status.isOk()) {
                    continue :sw 1005;
                }
                continue :sw 1004;
            },
            2, 3 => continue :sw 1010,
            4, 5 => continue :sw 1022,
            6, 7 => continue :sw 1022,
            8, 9 => continue :sw 1022,
            10, 11 => continue :sw 1022,
            12, 13 => continue :sw 1022,
            14, 15 => continue :sw 1087,
            16 => {
                status = self.decodeInfNan(dst, src);
                dst_ptr = dst.data.ptr + dst.meta.wi;
                src_ptr = src.data.ptr + src.meta.ri;
                if (!status.isOk()) {
                    continue :sw 1005;
                }
                continue :sw 1009;
            },
            17, 18 => continue :sw 1112,
            19, 20 => continue :sw 1010,
            21 => continue :sw 1010,
            22 => {
                status = self.decodeInfNan(dst, src);
                dst_ptr = dst.data.ptr + dst.meta.wi;
                src_ptr = src.data.ptr + src.meta.ri;
                if (!status.isOk()) {
                    continue :sw 1005;
                }
                continue :sw 1009;
            },
            23 => {
                status = self.decodeComment(dst, src);
                dst_ptr = dst.data.ptr + dst.meta.wi;
                src_ptr = src.data.ptr + src.meta.ri;
                if (!status.isOk()) {
                    continue :sw 1005;
                }
                if (@as(u32, self.state.comment_type) > 0) {
                    continue :sw 1010;
                }
                continue :sw 1018;
            },
            24 => {
                status = self.decodeTrailer(dst, src);
                dst_ptr = dst.data.ptr + dst.meta.wi;
                src_ptr = src.data.ptr + src.meta.ri;
                if (!status.isOk()) {
                    continue :sw 1005;
                }
                continue :sw 1158;
            },
            1001 => {
                self.state.p_decode_tokens = 0;
                continue :sw 1002;
            },
            1002 => {
                dst.meta.wi = tokenDistance(dst_ptr, dst.data.ptr);
                src.meta.ri = byteDistance(src_ptr, src.data.ptr);
                if (status.isError()) {
                    self.state.magic = MAGIC_DISABLED;
                }
                return status;
            },
            1003 => {
                dst.meta.wi = tokenDistance(dst_ptr, dst.data.ptr);
                src.meta.ri = byteDistance(src_ptr, src.data.ptr);
                resume_point = 1;
                continue :sw 1;
            },
            1004 => {
                expect = 7858;
                continue :sw 1010;
            },
            1005 => {
                self.state.p_decode_tokens = if (status.isSuspension()) resume_point else 0;
                self.state.active_coroutine = if (status.isSuspension()) 1 else 0;
                self.buffers.s_decode_tokens.depth = depth;
                self.buffers.s_decode_tokens.expect = expect;
                self.buffers.s_decode_tokens.expect_after_value = expect_after_value;
                continue :sw 1002;
            },
            1009 => {
                if (depth == 0) {
                    continue :sw 1120;
                }
                expect = expect_after_value;
                continue :sw 1010;
            },
            1010 => {
                if (dst_end == dst_ptr) continue :sw 1011 else continue :sw 1012;
            },
            1011 => {
                status = Status.suspension_short_write;
                resume_point = 2;
                continue :sw 1005;
            },
            1012 => {
                whitespace_length = 0;
                c8 = 0;
                class = 0;
                continue :sw 1014;
            },
            1013 => {
                if (whitespace_length > 0) {
                    dst_ptr[0] = makeToken((@as(u64, 0) << 17) | ((@as(u64, whitespace_length)) << 0));
                    dst_ptr += 1;
                    whitespace_length = 0;
                    if (dst_end == dst_ptr) {
                        continue :sw 1010;
                    }
                }
                if (0 == (expect & (@as(u32, 1) << @intCast(@as(i32, class))))) {
                    status = error_bad_input;
                    continue :sw 1002;
                }
                if (@as(u32, class) == 1) continue :sw 1017 else continue :sw 1019;
            },
            1014 => {
                if (src_end == src_ptr) continue :sw 1015 else continue :sw 1016;
            },
            1015 => {
                if (whitespace_length > 0) {
                    dst_ptr[0] = makeToken((@as(u64, 0) << 17) | ((@as(u64, whitespace_length)) << 0));
                    dst_ptr += 1;
                    whitespace_length = 0;
                }
                if (src.meta.closed) {
                    status = error_bad_input;
                    continue :sw 1002;
                }
                status = Status.suspension_short_read;
                resume_point = 3;
                continue :sw 1005;
            },
            1016 => {
                c8 = peekU8(src_ptr);
                class = LUT_CLASSES[@intCast(c8)];
                if (@as(u32, class) != 0) {
                    continue :sw 1013;
                }
                src_ptr += 1;
                if (whitespace_length >= 65534) {
                    dst_ptr[0] = makeToken((@as(u64, 0) << 17) | (@as(u64, 65535) << 0));
                    dst_ptr += 1;
                    whitespace_length = 0;
                    continue :sw 1010;
                }
                whitespace_length +%= 1;
                continue :sw 1014;
            },
            1017 => {
                dst_ptr[0] = makeToken(((@as(u64, 4194579) << 17) | (@as(u64, 1) << 16)) | (@as(u64, 1) << 0));
                dst_ptr += 1;
                src_ptr += 1;
                continue :sw 1022;
            },
            1018 => {
                status = error_bad_input;
                continue :sw 1002;
            },
            1019 => {
                if (@as(u32, class) == 2) continue :sw 1092 else continue :sw 1094;
            },
            1022 => {
                if (dst_end == dst_ptr) continue :sw 1023 else continue :sw 1024;
            },
            1023 => {
                status = Status.suspension_short_write;
                resume_point = 4;
                continue :sw 1005;
            },
            1024 => {
                string_length = 0;
                continue :sw 1026;
            },
            1026 => {
                if (src_end == src_ptr) continue :sw 1027 else continue :sw 1028;
            },
            1027 => {
                if (string_length > 0) {
                    dst_ptr[0] = makeToken(((@as(u64, 4194819) << 17) | (@as(u64, 1) << 16)) | ((@as(u64, string_length)) << 0));
                    dst_ptr += 1;
                    string_length = 0;
                }
                if (src.meta.closed) {
                    status = error_bad_input;
                    continue :sw 1002;
                }
                status = Status.suspension_short_read;
                resume_point = 5;
                continue :sw 1005;
            },
            1028 => {
                while ((byteDistance(src_end, src_ptr)) > 4) {
                    c32 = peekU32LE(src_ptr);
                    if (0 != @as(u32, @bitCast(((@as(i32, LUT_CHARS[@as(usize, @intCast(255 & c32))]) | @as(i32, LUT_CHARS[@as(usize, @intCast(255 & (c32 >> 8)))])) | @as(i32, LUT_CHARS[@as(usize, @intCast(255 & (c32 >> 16)))])) | @as(i32, LUT_CHARS[@as(usize, @intCast(255 & (c32 >> 24)))])))) {
                        break;
                    }
                    src_ptr += 4;
                    if (string_length > 65527) {
                        dst_ptr[0] = makeToken(((@as(u64, 4194819) << 17) | (@as(u64, 1) << 16)) | ((@as(u64, string_length +% 4)) << 0));
                        dst_ptr += 1;
                        string_length = 0;
                        continue :sw 1022;
                    }
                    string_length +%= 4;
                }
                c8 = peekU8(src_ptr);
                char = LUT_CHARS[@intCast(c8)];
                if (@as(u32, char) == 0) continue :sw 1029 else continue :sw 1031;
            },
            1029 => {
                {
                    src_ptr += 1;
                    if (string_length >= 65531) {
                        dst_ptr[0] = makeToken(((@as(u64, 4194819) << 17) | (@as(u64, 1) << 16)) | (@as(u64, 65532) << 0));
                        dst_ptr += 1;
                        string_length = 0;
                        continue :sw 1022;
                    }
                    string_length +%= 1;
                    continue :sw 1026;
                }
                continue :sw 1030;
            },
            1030 => {
                if (string_length > 0) {
                    dst_ptr[0] = makeToken(((@as(u64, 4194819) << 17) | (@as(u64, 1) << 16)) | ((@as(u64, string_length)) << 0));
                    dst_ptr += 1;
                    string_length = 0;
                    if (dst_end == dst_ptr) {
                        continue :sw 1022;
                    }
                }
                if (@as(u32, @as(u8, @truncate(@as(u32, char) & 128))) != 0) {
                    if (self.state.quirks[0]) {
                        dst_ptr[0] = makeToken((((@as(u64, 6291456 | (@as(u32, @as(u8, @truncate(@as(u32, char) & 127)))))) << 17) | (@as(u64, 1) << 16)) | (@as(u64, 1) << 0));
                        dst_ptr += 1;
                        src_ptr += 1;
                        continue :sw 1022;
                    }
                    if (@as(u32, char) == 138) {
                        status = error_bad_new_line_in_a_string;
                        continue :sw 1002;
                    }
                    status = error_bad_c0_control_code;
                    continue :sw 1002;
                }
                if (self.state.quirks[20]) {
                    dst_ptr[0] = makeToken(((@as(u64, 6356989) << 17) | (@as(u64, 1) << 16)) | (@as(u64, 1) << 0));
                    dst_ptr += 1;
                    src_ptr += 1;
                    continue :sw 1022;
                }
                status = error_bad_utf_8;
                continue :sw 1002;
            },
            1031 => {
                if (@as(u32, char) == 1) continue :sw 1032 else continue :sw 1034;
            },
            1032 => {
                {
                    if (string_length != 0) {
                        dst_ptr[0] = makeToken(((@as(u64, 4194819) << 17) | (@as(u64, 1) << 16)) | ((@as(u64, string_length)) << 0));
                        dst_ptr += 1;
                        string_length = 0;
                    }
                    continue :sw 1087;
                }
                continue :sw 1030;
            },
            1034 => {
                if (@as(u32, char) == 2) continue :sw 1036 else continue :sw 1038;
            },
            1036 => {
                if (string_length > 0) {
                    dst_ptr[0] = makeToken(((@as(u64, 4194819) << 17) | (@as(u64, 1) << 16)) | ((@as(u64, string_length)) << 0));
                    dst_ptr += 1;
                    string_length = 0;
                    if (dst_end == dst_ptr) {
                        continue :sw 1022;
                    }
                }
                if ((byteDistance(src_end, src_ptr)) < 2) continue :sw 1039 else continue :sw 1040;
            },
            1038 => {
                if (@as(u32, char) == 3) continue :sw 1072 else continue :sw 1074;
            },
            1039 => {
                if (src.meta.closed) {
                    status = error_bad_backslash_escape;
                    continue :sw 1002;
                }
                status = Status.suspension_short_read;
                resume_point = 6;
                continue :sw 1005;
            },
            1040 => {
                c8 = @as(u8, @truncate(@as(u16, @bitCast(@as(i16, @truncate(@as(i32, peekU16LE(src_ptr)) >> 8))))));
                backslash = LUT_BACKSLASHES[@intCast(c8)];
                if (@as(u32, @as(u8, @truncate(@as(u32, backslash) & 128))) != 0) continue :sw 1041 else continue :sw 1043;
            },
            1041 => {
                {
                    src_ptr += 2;
                    dst_ptr[0] = makeToken((((@as(u64, 6291456 | (@as(u32, @as(u8, @truncate(@as(u32, backslash) & 127)))))) << 17) | (@as(u64, 1) << 16)) | (@as(u64, 2) << 0));
                    dst_ptr += 1;
                    continue :sw 1022;
                }
                continue :sw 1042;
            },
            1042 => {
                status = error_bad_backslash_escape;
                continue :sw 1002;
            },
            1043 => {
                if (@as(u32, backslash) != 0) continue :sw 1044 else continue :sw 1046;
            },
            1044 => {
                {
                    if (self.state.quirks[@as(usize, @intCast(LUT_QUIRKY_BACKSLASHES_QUIRKS[@as(usize, @intCast(@as(u8, @truncate(@as(u32, backslash) & 7))))]))]) {
                        src_ptr += 2;
                        dst_ptr[0] = makeToken((((@as(u64, 6291456 | (@as(u32, LUT_QUIRKY_BACKSLASHES_CHARS[@as(usize, @intCast(@as(u8, @truncate(@as(u32, backslash) & 7))))])))) << 17) | (@as(u64, 1) << 16)) | (@as(u64, 2) << 0));
                        dst_ptr += 1;
                        continue :sw 1022;
                    }
                }
                continue :sw 1042;
            },
            1046 => {
                if (@as(u32, c8) == 117) continue :sw 1047 else continue :sw 1049;
            },
            1047 => {
                if ((byteDistance(src_end, src_ptr)) < 6) continue :sw 1050 else continue :sw 1051;
            },
            1049 => {
                if ((@as(u32, c8) == 85) and self.state.quirks[2]) continue :sw 1063 else continue :sw 1065;
            },
            1050 => {
                if (src.meta.closed) {
                    status = error_bad_backslash_escape;
                    continue :sw 1002;
                }
                status = Status.suspension_short_read;
                resume_point = 7;
                continue :sw 1005;
            },
            1051 => {
                uni4_string = peekU48LE(src_ptr) >> 16;
                uni4_value = 0;
                uni4_ok = 128;
                c8 = LUT_HEXADECIMAL_DIGITS[@as(usize, @intCast(255 & uni4_string))];
                uni4_ok &= c8;
                uni4_value |= (@as(u32, @as(u8, @truncate(@as(u32, c8) & 15)))) << 12;
                c8 = LUT_HEXADECIMAL_DIGITS[@as(usize, @intCast(255 & (uni4_string >> 8)))];
                uni4_ok &= c8;
                uni4_value |= (@as(u32, @as(u8, @truncate(@as(u32, c8) & 15)))) << 8;
                c8 = LUT_HEXADECIMAL_DIGITS[@as(usize, @intCast(255 & (uni4_string >> 16)))];
                uni4_ok &= c8;
                uni4_value |= (@as(u32, @as(u8, @truncate(@as(u32, c8) & 15)))) << 4;
                c8 = LUT_HEXADECIMAL_DIGITS[@as(usize, @intCast(255 & (uni4_string >> 24)))];
                uni4_ok &= c8;
                uni4_value |= @as(u32, @as(u8, @truncate(@as(u32, c8) & 15)));
                if (@as(u32, uni4_ok) == 0) continue :sw 1053 else continue :sw 1054;
            },
            1053 => {
                if (self.state.quirks[20]) {
                    if ((byteDistance(src_end, src_ptr)) < 6) {
                        status = error_internal_error_inconsistent_i_o;
                        continue :sw 1002;
                    }
                    src_ptr += 6;
                    dst_ptr[0] = makeToken(((@as(u64, 6356989) << 17) | (@as(u64, 1) << 16)) | (@as(u64, 6) << 0));
                    dst_ptr += 1;
                    continue :sw 1022;
                }
                continue :sw 1042;
            },
            1054 => {
                if ((uni4_value < 55296) or (57343 < uni4_value)) continue :sw 1055 else continue :sw 1057;
            },
            1055 => {
                {
                    src_ptr += 6;
                    dst_ptr[0] = makeToken((((@as(u64, 6291456 | uni4_value)) << 17) | (@as(u64, 1) << 16)) | (@as(u64, 6) << 0));
                    dst_ptr += 1;
                    continue :sw 1022;
                }
                continue :sw 1053;
            },
            1057 => {
                if (uni4_value >= 56320) continue :sw 1053 else continue :sw 1060;
            },
            1060 => {
                if ((byteDistance(src_end, src_ptr)) < 12) continue :sw 1061 else continue :sw 1062;
            },
            1061 => {
                if (src.meta.closed) {
                    if (self.state.quirks[20]) {
                        src_ptr += 6;
                        dst_ptr[0] = makeToken(((@as(u64, 6356989) << 17) | (@as(u64, 1) << 16)) | (@as(u64, 6) << 0));
                        dst_ptr += 1;
                        continue :sw 1022;
                    }
                    status = error_bad_backslash_escape;
                    continue :sw 1002;
                }
                status = Status.suspension_short_read;
                resume_point = 8;
                continue :sw 1005;
            },
            1062 => {
                uni4_string = peekU64LE(src_ptr + 4) >> 16;
                if (((255 & uni4_string) != 92) or ((255 & (uni4_string >> 8)) != 117)) {
                    uni4_high_surrogate = 0;
                    uni4_value = 0;
                    uni4_ok = 0;
                } else {
                    uni4_high_surrogate = 65536 +% ((uni4_value -% 55296) << 10);
                    uni4_value = 0;
                    uni4_ok = 128;
                    uni4_string >>= 16;
                    c8 = LUT_HEXADECIMAL_DIGITS[@as(usize, @intCast(255 & uni4_string))];
                    uni4_ok &= c8;
                    uni4_value |= (@as(u32, @as(u8, @truncate(@as(u32, c8) & 15)))) << 12;
                    c8 = LUT_HEXADECIMAL_DIGITS[@as(usize, @intCast(255 & (uni4_string >> 8)))];
                    uni4_ok &= c8;
                    uni4_value |= (@as(u32, @as(u8, @truncate(@as(u32, c8) & 15)))) << 8;
                    c8 = LUT_HEXADECIMAL_DIGITS[@as(usize, @intCast(255 & (uni4_string >> 16)))];
                    uni4_ok &= c8;
                    uni4_value |= (@as(u32, @as(u8, @truncate(@as(u32, c8) & 15)))) << 4;
                    c8 = LUT_HEXADECIMAL_DIGITS[@as(usize, @intCast(255 & (uni4_string >> 24)))];
                    uni4_ok &= c8;
                    uni4_value |= @as(u32, @as(u8, @truncate(@as(u32, c8) & 15)));
                }
                if (((@as(u32, uni4_ok) != 0) and (56320 <= uni4_value)) and (uni4_value <= 57343)) {
                    uni4_value -%= 56320;
                    src_ptr += 12;
                    dst_ptr[0] = makeToken((((@as(u64, (6291456 | uni4_high_surrogate) | uni4_value)) << 17) | (@as(u64, 1) << 16)) | (@as(u64, 12) << 0));
                    dst_ptr += 1;
                    continue :sw 1022;
                }
                continue :sw 1053;
            },
            1063 => {
                if ((byteDistance(src_end, src_ptr)) < 10) continue :sw 1066 else continue :sw 1067;
            },
            1065 => {
                if ((@as(u32, c8) == 120) and self.state.quirks[9]) continue :sw 1068 else continue :sw 1042;
            },
            1066 => {
                if (src.meta.closed) {
                    status = error_bad_backslash_escape;
                    continue :sw 1002;
                }
                status = Status.suspension_short_read;
                resume_point = 9;
                continue :sw 1005;
            },
            1067 => {
                uni8_string = peekU64LE(src_ptr + 2);
                uni8_value = 0;
                uni8_ok = 128;
                c8 = LUT_HEXADECIMAL_DIGITS[@as(usize, @intCast(255 & uni8_string))];
                uni8_ok &= c8;
                uni8_value |= (@as(u32, @as(u8, @truncate(@as(u32, c8) & 15)))) << 28;
                c8 = LUT_HEXADECIMAL_DIGITS[@as(usize, @intCast(255 & (uni8_string >> 8)))];
                uni8_ok &= c8;
                uni8_value |= (@as(u32, @as(u8, @truncate(@as(u32, c8) & 15)))) << 24;
                c8 = LUT_HEXADECIMAL_DIGITS[@as(usize, @intCast(255 & (uni8_string >> 16)))];
                uni8_ok &= c8;
                uni8_value |= (@as(u32, @as(u8, @truncate(@as(u32, c8) & 15)))) << 20;
                c8 = LUT_HEXADECIMAL_DIGITS[@as(usize, @intCast(255 & (uni8_string >> 24)))];
                uni8_ok &= c8;
                uni8_value |= (@as(u32, @as(u8, @truncate(@as(u32, c8) & 15)))) << 16;
                c8 = LUT_HEXADECIMAL_DIGITS[@as(usize, @intCast(255 & (uni8_string >> 32)))];
                uni8_ok &= c8;
                uni8_value |= (@as(u32, @as(u8, @truncate(@as(u32, c8) & 15)))) << 12;
                c8 = LUT_HEXADECIMAL_DIGITS[@as(usize, @intCast(255 & (uni8_string >> 40)))];
                uni8_ok &= c8;
                uni8_value |= (@as(u32, @as(u8, @truncate(@as(u32, c8) & 15)))) << 8;
                c8 = LUT_HEXADECIMAL_DIGITS[@as(usize, @intCast(255 & (uni8_string >> 48)))];
                uni8_ok &= c8;
                uni8_value |= (@as(u32, @as(u8, @truncate(@as(u32, c8) & 15)))) << 4;
                c8 = LUT_HEXADECIMAL_DIGITS[@as(usize, @intCast(255 & (uni8_string >> 56)))];
                uni8_ok &= c8;
                uni8_value |= @as(u32, @as(u8, @truncate(@as(u32, c8) & 15)));
                if (@as(u32, uni8_ok) == 0) {} else if ((uni8_value < 55296) or ((57343 < uni8_value) and (uni8_value <= 1114111))) {
                    src_ptr += 10;
                    dst_ptr[0] = makeToken((((@as(u64, 6291456 | (uni8_value & 2097151))) << 17) | (@as(u64, 1) << 16)) | (@as(u64, 10) << 0));
                    dst_ptr += 1;
                    continue :sw 1022;
                } else if (self.state.quirks[20]) {
                    src_ptr += 10;
                    dst_ptr[0] = makeToken(((@as(u64, 6356989) << 17) | (@as(u64, 1) << 16)) | (@as(u64, 10) << 0));
                    dst_ptr += 1;
                    continue :sw 1022;
                }
                continue :sw 1042;
            },
            1068 => {
                if ((byteDistance(src_end, src_ptr)) < 4) continue :sw 1070 else continue :sw 1071;
            },
            1070 => {
                if (src.meta.closed) {
                    status = error_bad_backslash_escape;
                    continue :sw 1002;
                }
                status = Status.suspension_short_read;
                resume_point = 10;
                continue :sw 1005;
            },
            1071 => {
                backslash_x_string = peekU32LE(src_ptr);
                backslash_x_ok = 128;
                c8 = LUT_HEXADECIMAL_DIGITS[@as(usize, @intCast(255 & (backslash_x_string >> 16)))];
                backslash_x_ok &= c8;
                backslash_x_value = @as(u8, @bitCast(@as(i8, @truncate(@as(i32, @as(u8, @truncate(@as(u32, c8) & 15))) << 4))));
                c8 = LUT_HEXADECIMAL_DIGITS[@as(usize, @intCast(255 & (backslash_x_string >> 24)))];
                backslash_x_ok &= c8;
                backslash_x_value = @as(u8, @bitCast(@as(i8, @truncate(@as(i32, backslash_x_value) | @as(i32, @as(u8, @truncate(@as(u32, c8) & 15)))))));
                if ((@as(u32, backslash_x_ok) == 0) or ((backslash_x_string & 65535) != 30812)) {
                    status = error_bad_backslash_escape;
                    continue :sw 1002;
                }
                src_ptr += 4;
                dst_ptr[0] = makeToken((((@as(u64, 6291456 | (@as(u32, backslash_x_value)))) << 17) | (@as(u64, 1) << 16)) | (@as(u64, 4) << 0));
                dst_ptr += 1;
                continue :sw 1022;
            },
            1072 => {
                if ((byteDistance(src_end, src_ptr)) < 2) continue :sw 1075 else continue :sw 1076;
            },
            1074 => {
                if (@as(u32, char) == 4) continue :sw 1077 else continue :sw 1079;
            },
            1075 => {
                if (string_length > 0) {
                    dst_ptr[0] = makeToken(((@as(u64, 4194819) << 17) | (@as(u64, 1) << 16)) | ((@as(u64, string_length)) << 0));
                    dst_ptr += 1;
                    string_length = 0;
                    if (dst_end == dst_ptr) {
                        continue :sw 1022;
                    }
                }
                if (src.meta.closed) {
                    if (self.state.quirks[20]) {
                        dst_ptr[0] = makeToken(((@as(u64, 6356989) << 17) | (@as(u64, 1) << 16)) | (@as(u64, 1) << 0));
                        dst_ptr += 1;
                        src_ptr += 1;
                        continue :sw 1022;
                    }
                    status = error_bad_utf_8;
                    continue :sw 1002;
                }
                status = Status.suspension_short_read;
                resume_point = 11;
                continue :sw 1005;
            },
            1076 => {
                multi_byte_utf8 = @as(u32, peekU16LE(src_ptr));
                if ((multi_byte_utf8 & 49152) == 32768) {
                    multi_byte_utf8 = (1984 & (multi_byte_utf8 << 6)) | (63 & (multi_byte_utf8 >> 8));
                    src_ptr += 2;
                    if (string_length >= 65528) {
                        dst_ptr[0] = makeToken(((@as(u64, 4194819) << 17) | (@as(u64, 1) << 16)) | ((@as(u64, string_length +% 2)) << 0));
                        dst_ptr += 1;
                        string_length = 0;
                        continue :sw 1022;
                    }
                    string_length +%= 2;
                    continue :sw 1026;
                }
                continue :sw 1030;
            },
            1077 => {
                if ((byteDistance(src_end, src_ptr)) < 3) continue :sw 1080 else continue :sw 1081;
            },
            1079 => {
                if (@as(u32, char) == 5) continue :sw 1082 else continue :sw 1030;
            },
            1080 => {
                if (string_length > 0) {
                    dst_ptr[0] = makeToken(((@as(u64, 4194819) << 17) | (@as(u64, 1) << 16)) | ((@as(u64, string_length)) << 0));
                    dst_ptr += 1;
                    string_length = 0;
                    if (dst_end == dst_ptr) {
                        continue :sw 1022;
                    }
                }
                if (src.meta.closed) {
                    if (self.state.quirks[20]) {
                        dst_ptr[0] = makeToken(((@as(u64, 6356989) << 17) | (@as(u64, 1) << 16)) | (@as(u64, 1) << 0));
                        dst_ptr += 1;
                        src_ptr += 1;
                        continue :sw 1022;
                    }
                    status = error_bad_utf_8;
                    continue :sw 1002;
                }
                status = Status.suspension_short_read;
                resume_point = 12;
                continue :sw 1005;
            },
            1081 => {
                multi_byte_utf8 = peekU24LE(src_ptr);
                if ((multi_byte_utf8 & 12632064) == 8421376) {
                    multi_byte_utf8 = ((61440 & (multi_byte_utf8 << 12)) | (4032 & (multi_byte_utf8 >> 2))) | (63 & (multi_byte_utf8 >> 16));
                    if ((2047 < multi_byte_utf8) and ((multi_byte_utf8 < 55296) or (57343 < multi_byte_utf8))) {
                        src_ptr += 3;
                        if (string_length >= 65528) {
                            dst_ptr[0] = makeToken(((@as(u64, 4194819) << 17) | (@as(u64, 1) << 16)) | ((@as(u64, string_length +% 3)) << 0));
                            dst_ptr += 1;
                            string_length = 0;
                            continue :sw 1022;
                        }
                        string_length +%= 3;
                        continue :sw 1026;
                    }
                }
                continue :sw 1030;
            },
            1082 => {
                if ((byteDistance(src_end, src_ptr)) < 4) continue :sw 1084 else continue :sw 1085;
            },
            1084 => {
                if (string_length > 0) {
                    dst_ptr[0] = makeToken(((@as(u64, 4194819) << 17) | (@as(u64, 1) << 16)) | ((@as(u64, string_length)) << 0));
                    dst_ptr += 1;
                    string_length = 0;
                    if (dst_end == dst_ptr) {
                        continue :sw 1022;
                    }
                }
                if (src.meta.closed) {
                    if (self.state.quirks[20]) {
                        dst_ptr[0] = makeToken(((@as(u64, 6356989) << 17) | (@as(u64, 1) << 16)) | (@as(u64, 1) << 0));
                        dst_ptr += 1;
                        src_ptr += 1;
                        continue :sw 1022;
                    }
                    status = error_bad_utf_8;
                    continue :sw 1002;
                }
                status = Status.suspension_short_read;
                resume_point = 13;
                continue :sw 1005;
            },
            1085 => {
                multi_byte_utf8 = peekU32LE(src_ptr);
                if ((multi_byte_utf8 & 3233857536) == 2155905024) {
                    multi_byte_utf8 = (((1835008 & (multi_byte_utf8 << 18)) | (258048 & (multi_byte_utf8 << 4))) | (4032 & (multi_byte_utf8 >> 10))) | (63 & (multi_byte_utf8 >> 24));
                    if ((65535 < multi_byte_utf8) and (multi_byte_utf8 <= 1114111)) {
                        src_ptr += 4;
                        if (string_length >= 65528) {
                            dst_ptr[0] = makeToken(((@as(u64, 4194819) << 17) | (@as(u64, 1) << 16)) | ((@as(u64, string_length +% 4)) << 0));
                            dst_ptr += 1;
                            string_length = 0;
                            continue :sw 1022;
                        }
                        string_length +%= 4;
                        continue :sw 1026;
                    }
                }
                continue :sw 1030;
            },
            1087 => {
                if (src_end == src_ptr) continue :sw 1088 else continue :sw 1089;
            },
            1088 => {
                if (src.meta.closed) {
                    status = error_bad_input;
                    continue :sw 1002;
                }
                status = Status.suspension_short_read;
                resume_point = 14;
                continue :sw 1005;
            },
            1089 => {
                if (dst_end == dst_ptr) continue :sw 1090 else continue :sw 1091;
            },
            1090 => {
                status = Status.suspension_short_write;
                resume_point = 15;
                continue :sw 1005;
            },
            1091 => {
                src_ptr += 1;
                dst_ptr[0] = makeToken((@as(u64, 4194579) << 17) | (@as(u64, 1) << 0));
                dst_ptr += 1;
                if (0 == (expect & (@as(u32, 1) << 4))) {
                    expect = 4104;
                    continue :sw 1010;
                }
                continue :sw 1009;
            },
            1092 => {
                {
                    src_ptr += 1;
                    dst_ptr[0] = makeToken((@as(u64, 1) << 17) | (@as(u64, 1) << 0));
                    dst_ptr += 1;
                    if (0 == (expect & (@as(u32, 1) << 8))) {
                        if (self.state.quirks[13]) {
                            expect = 4162;
                        } else {
                            expect = 4098;
                        }
                    } else {
                        if (self.state.quirks[13]) {
                            expect = 8114;
                        } else {
                            expect = 7858;
                        }
                    }
                    continue :sw 1010;
                }
                continue :sw 1018;
            },
            1094 => {
                if (@as(u32, class) == 3) continue :sw 1095 else continue :sw 1097;
            },
            1095 => {
                {
                    src_ptr += 1;
                    dst_ptr[0] = makeToken((@as(u64, 1) << 17) | (@as(u64, 1) << 0));
                    dst_ptr += 1;
                    expect = 7858;
                    continue :sw 1010;
                }
                continue :sw 1018;
            },
            1097 => {
                if (@as(u32, class) == 4) continue :sw 1102 else continue :sw 1100;
            },
            1100 => {
                if (@as(u32, class) == 5) continue :sw 1114 else continue :sw 1116;
            },
            1102 => {
                src.meta.ri = byteDistance(src_ptr, src.data.ptr);
                number_length = self.decodeNumber(src);
                src_ptr = src.data.ptr + src.meta.ri;
                number_status = number_length >> 8;
                vminor = 10486787;
                if ((number_length & 128) != 0) {
                    vminor = 10486785;
                }
                number_length = number_length & 127;
                if (number_status == 0) {
                    dst_ptr[0] = makeToken(((@as(u64, vminor)) << 17) | ((@as(u64, number_length)) << 0));
                    dst_ptr += 1;
                    continue :sw 1009;
                }
                while (number_length > 0) {
                    number_length -%= 1;
                    if (@intFromPtr(src_ptr) > @intFromPtr(src_start)) {
                        src_ptr -= 1;
                    } else {
                        status = error_internal_error_inconsistent_i_o;
                        continue :sw 1002;
                    }
                }
                if (number_status == 1) continue :sw 1103 else continue :sw 1105;
            },
            1103 => {
                if (self.state.quirks[14]) continue :sw 1106 else continue :sw 1107;
            },
            1105 => {
                if (number_status == 2) continue :sw 1108 else continue :sw 1110;
            },
            1106 => {
                dst.meta.wi = tokenDistance(dst_ptr, dst.data.ptr);
                src.meta.ri = byteDistance(src_ptr, src.data.ptr);
                resume_point = 16;
                continue :sw 16;
            },
            1107 => {
                status = error_bad_input;
                continue :sw 1002;
            },
            1108 => {
                {
                    status = error_unsupported_number_length;
                    continue :sw 1002;
                }
                continue :sw 1102;
            },
            1110 => {
                status = Status.suspension_short_read;
                resume_point = 17;
                continue :sw 1005;
            },
            1112 => {
                if (dst_end == dst_ptr) continue :sw 1113 else continue :sw 1102;
            },
            1113 => {
                status = Status.suspension_short_write;
                resume_point = 18;
                continue :sw 1005;
            },
            1114 => {
                {
                    vminor = 2113553;
                    if (depth == 0) {} else if (0 != (expect_after_value & (@as(u32, 1) << 6))) {
                        vminor = 2113601;
                    } else {
                        vminor = 2113569;
                    }
                    if (depth >= 1024) {
                        status = error_unsupported_recursion_depth;
                        continue :sw 1002;
                    }
                    stack_byte = depth / 32;
                    stack_bit = depth & 31;
                    self.buffers.stack[@intCast(stack_byte)] |= @as(u32, 1) << @intCast(stack_bit);
                    depth +%= 1;
                    src_ptr += 1;
                    dst_ptr[0] = makeToken(((@as(u64, vminor)) << 17) | (@as(u64, 1) << 0));
                    dst_ptr += 1;
                    expect = 4162;
                    expect_after_value = 4164;
                    continue :sw 1010;
                }
                continue :sw 1018;
            },
            1116 => {
                if (@as(u32, class) == 6) continue :sw 1117 else continue :sw 1119;
            },
            1117 => {
                {
                    src_ptr += 1;
                    if (depth <= 1) {
                        dst_ptr[0] = makeToken((@as(u64, 2101314) << 17) | (@as(u64, 1) << 0));
                        dst_ptr += 1;
                        continue :sw 1120;
                    }
                    depth -%= 1;
                    stack_byte = (depth -% 1) / 32;
                    stack_bit = (depth -% 1) & 31;
                    if (0 == (self.buffers.stack[@intCast(stack_byte)] & (@as(u32, 1) << @intCast(stack_bit)))) {
                        dst_ptr[0] = makeToken((@as(u64, 2105410) << 17) | (@as(u64, 1) << 0));
                        dst_ptr += 1;
                        expect = 4356;
                        expect_after_value = 4356;
                    } else {
                        dst_ptr[0] = makeToken((@as(u64, 2113602) << 17) | (@as(u64, 1) << 0));
                        dst_ptr += 1;
                        expect = 4164;
                        expect_after_value = 4164;
                    }
                    continue :sw 1010;
                }
                continue :sw 1018;
            },
            1119 => {
                if (@as(u32, class) == 7) continue :sw 1121 else continue :sw 1123;
            },
            1120 => {
                if (self.state.quirks[17] or self.state.quirks[18]) continue :sw 1157 else continue :sw 1158;
            },
            1121 => {
                {
                    vminor = 2105361;
                    if (depth == 0) {} else if (0 != (expect_after_value & (@as(u32, 1) << 6))) {
                        vminor = 2105409;
                    } else {
                        vminor = 2105377;
                    }
                    if (depth >= 1024) {
                        status = error_unsupported_recursion_depth;
                        continue :sw 1002;
                    }
                    stack_byte = depth / 32;
                    stack_bit = depth & 31;
                    self.buffers.stack[@intCast(stack_byte)] &= 4294967295 ^ (@as(u32, 1) << @intCast(stack_bit));
                    depth +%= 1;
                    src_ptr += 1;
                    dst_ptr[0] = makeToken(((@as(u64, vminor)) << 17) | (@as(u64, 1) << 0));
                    dst_ptr += 1;
                    expect = 8114;
                    expect_after_value = 4356;
                    continue :sw 1010;
                }
                continue :sw 1018;
            },
            1123 => {
                if (@as(u32, class) == 8) continue :sw 1124 else continue :sw 1126;
            },
            1124 => {
                {
                    src_ptr += 1;
                    if (depth <= 1) {
                        dst_ptr[0] = makeToken((@as(u64, 2101282) << 17) | (@as(u64, 1) << 0));
                        dst_ptr += 1;
                        continue :sw 1120;
                    }
                    depth -%= 1;
                    stack_byte = (depth -% 1) / 32;
                    stack_bit = (depth -% 1) & 31;
                    if (0 == (self.buffers.stack[@intCast(stack_byte)] & (@as(u32, 1) << @intCast(stack_bit)))) {
                        dst_ptr[0] = makeToken((@as(u64, 2105378) << 17) | (@as(u64, 1) << 0));
                        dst_ptr += 1;
                        expect = 4356;
                        expect_after_value = 4356;
                    } else {
                        dst_ptr[0] = makeToken((@as(u64, 2113570) << 17) | (@as(u64, 1) << 0));
                        dst_ptr += 1;
                        expect = 4164;
                        expect_after_value = 4164;
                    }
                    continue :sw 1010;
                }
                continue :sw 1018;
            },
            1126 => {
                if (@as(u32, class) == 9) continue :sw 1127 else continue :sw 1129;
            },
            1127 => {
                match = privIoReaderMatch7(src_ptr, src_end, src, 111546413966853);
                if (match == 0) continue :sw 1130 else continue :sw 1132;
            },
            1129 => {
                if (@as(u32, class) == 10) continue :sw 1135 else continue :sw 1137;
            },
            1130 => {
                {
                    dst_ptr[0] = makeToken((@as(u64, 8388612) << 17) | (@as(u64, 5) << 0));
                    dst_ptr += 1;
                    if ((byteDistance(src_end, src_ptr)) < 5) {
                        status = error_internal_error_inconsistent_i_o;
                        continue :sw 1002;
                    }
                    src_ptr += 5;
                    continue :sw 1009;
                }
                continue :sw 1018;
            },
            1132 => {
                if (match == 1) continue :sw 1133 else continue :sw 1018;
            },
            1133 => {
                status = Status.suspension_short_read;
                resume_point = 19;
                continue :sw 1005;
            },
            1135 => {
                match = privIoReaderMatch7(src_ptr, src_end, src, 435762131972);
                if (match == 0) continue :sw 1138 else continue :sw 1140;
            },
            1137 => {
                if (@as(u32, class) == 11) continue :sw 1143 else continue :sw 1145;
            },
            1138 => {
                {
                    dst_ptr[0] = makeToken((@as(u64, 8388616) << 17) | (@as(u64, 4) << 0));
                    dst_ptr += 1;
                    if ((byteDistance(src_end, src_ptr)) < 4) {
                        status = error_internal_error_inconsistent_i_o;
                        continue :sw 1002;
                    }
                    src_ptr += 4;
                    continue :sw 1009;
                }
                continue :sw 1018;
            },
            1140 => {
                if (match == 1) continue :sw 1141 else continue :sw 1018;
            },
            1141 => {
                status = Status.suspension_short_read;
                resume_point = 20;
                continue :sw 1005;
            },
            1143 => {
                match = privIoReaderMatch7(src_ptr, src_end, src, 465676103172);
                if (match == 0) continue :sw 1146 else continue :sw 1148;
            },
            1145 => {
                if (@as(u32, class) == 12) continue :sw 1153 else continue :sw 1018;
            },
            1146 => {
                {
                    dst_ptr[0] = makeToken((@as(u64, 8388610) << 17) | (@as(u64, 4) << 0));
                    dst_ptr += 1;
                    if ((byteDistance(src_end, src_ptr)) < 4) {
                        status = error_internal_error_inconsistent_i_o;
                        continue :sw 1002;
                    }
                    src_ptr += 4;
                    continue :sw 1009;
                }
                continue :sw 1147;
            },
            1147 => {
                if (self.state.quirks[14]) continue :sw 1151 else continue :sw 1018;
            },
            1148 => {
                if (match == 1) continue :sw 1149 else continue :sw 1147;
            },
            1149 => {
                status = Status.suspension_short_read;
                resume_point = 21;
                continue :sw 1005;
            },
            1151 => {
                dst.meta.wi = tokenDistance(dst_ptr, dst.data.ptr);
                src.meta.ri = byteDistance(src_ptr, src.data.ptr);
                resume_point = 22;
                continue :sw 22;
            },
            1153 => {
                if (self.state.quirks[11] or self.state.quirks[12]) continue :sw 1155 else continue :sw 1018;
            },
            1155 => {
                dst.meta.wi = tokenDistance(dst_ptr, dst.data.ptr);
                src.meta.ri = byteDistance(src_ptr, src.data.ptr);
                resume_point = 23;
                continue :sw 23;
            },
            1157 => {
                dst.meta.wi = tokenDistance(dst_ptr, dst.data.ptr);
                src.meta.ri = byteDistance(src_ptr, src.data.ptr);
                resume_point = 24;
                continue :sw 24;
            },
            1158 => {
                self.state.end_of_data = true;
                continue :sw 1001;
            },
            else => unreachable,
        }
    }

    fn decodeNumber(self: *Decoder, src: *IoBuffer) u32 {
        var c8: u8 = 0;
        var v_n: u32 = 0;
        var floating_point: u32 = 0;
        var src_ptr: [*]const u8 = emptyConstPtr(u8);
        var src_base: [*]const u8 = emptyConstPtr(u8);
        var src_start: [*]const u8 = emptyConstPtr(u8);
        var src_end: [*]const u8 = emptyConstPtr(u8);
        src_base = src.data.ptr;
        src_start = src_base + src.meta.ri;
        src_ptr = src_start;
        src_end = src_base + src.meta.wi;
        __do_1: {
            v_n = 0;
            if (src_end == src_ptr) {
                if (!src.meta.closed) {
                    v_n |= 768;
                }
                break :__do_1;
            }
            c8 = peekU8(src_ptr);
            if (@as(u32, c8) != 45) {} else {
                v_n +%= 1;
                src_ptr += 1;
                if (src_end == src_ptr) {
                    if (!src.meta.closed) {
                        v_n |= 768;
                    }
                    v_n |= 256;
                    break :__do_1;
                }
                c8 = peekU8(src_ptr);
            }
            if (@as(u32, c8) == 48) {
                v_n +%= 1;
                src_ptr += 1;
            } else {
                src.meta.ri = byteDistance(src_ptr, src.data.ptr);
                v_n = self.decodeDigits(src, v_n);
                src_ptr = src.data.ptr + src.meta.ri;
                if (v_n > 99) {
                    break :__do_1;
                }
            }
            if (src_end == src_ptr) {
                if (!src.meta.closed) {
                    v_n |= 768;
                }
                break :__do_1;
            }
            c8 = peekU8(src_ptr);
            if (@as(u32, c8) != 46) {} else {
                if (v_n >= 99) {
                    v_n |= 512;
                    break :__do_1;
                }
                v_n +%= 1;
                src_ptr += 1;
                floating_point = 128;
                src.meta.ri = byteDistance(src_ptr, src.data.ptr);
                v_n = self.decodeDigits(src, v_n);
                src_ptr = src.data.ptr + src.meta.ri;
                if (v_n > 99) {
                    break :__do_1;
                }
                if (src_end == src_ptr) {
                    if (!src.meta.closed) {
                        v_n |= 768;
                    }
                    break :__do_1;
                }
                c8 = peekU8(src_ptr);
            }
            if ((@as(u32, c8) != 69) and (@as(u32, c8) != 101)) {
                break :__do_1;
            }
            if (v_n >= 99) {
                v_n |= 512;
                break :__do_1;
            }
            v_n +%= 1;
            src_ptr += 1;
            floating_point = 128;
            if (src_end == src_ptr) {
                if (!src.meta.closed) {
                    v_n |= 768;
                }
                v_n |= 256;
                break :__do_1;
            }
            c8 = peekU8(src_ptr);
            if ((@as(u32, c8) != 43) and (@as(u32, c8) != 45)) {} else {
                if (v_n >= 99) {
                    v_n |= 512;
                    break :__do_1;
                }
                v_n +%= 1;
                src_ptr += 1;
            }
            src.meta.ri = byteDistance(src_ptr, src.data.ptr);
            v_n = self.decodeDigits(src, v_n);
            src_ptr = src.data.ptr + src.meta.ri;
        }
        src.meta.ri = byteDistance(src_ptr, src.data.ptr);
        return v_n | floating_point;
    }

    fn decodeDigits(self: *Decoder, src: *IoBuffer, n: u32) u32 {
        _ = self;
        var c8: u8 = 0;
        var v_n: u32 = 0;
        var src_ptr: [*]const u8 = emptyConstPtr(u8);
        var src_base: [*]const u8 = emptyConstPtr(u8);
        var src_start: [*]const u8 = emptyConstPtr(u8);
        var src_end: [*]const u8 = emptyConstPtr(u8);
        src_base = src.data.ptr;
        src_start = src_base + src.meta.ri;
        src_ptr = src_start;
        src_end = src_base + src.meta.wi;
        v_n = n;
        while (true) {
            if (src_end == src_ptr) {
                if (!src.meta.closed) {
                    v_n |= 768;
                }
                break;
            }
            c8 = peekU8(src_ptr);
            if (0 == @as(u32, LUT_DECIMAL_DIGITS[@intCast(c8)])) {
                break;
            }
            if (v_n >= 99) {
                v_n |= 512;
                break;
            }
            v_n +%= 1;
            src_ptr += 1;
        }
        if (v_n == n) {
            v_n |= 256;
        }
        src.meta.ri = byteDistance(src_ptr, src.data.ptr);
        return v_n;
    }

    fn decodeLeading(self: *Decoder, dst: *TokenBuffer, src: *IoBuffer) Status {
        var status: Status = Status.ok;
        var c8: u8 = 0;
        var u: u32 = 0;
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
        var resume_point: u32 = self.state.p_decode_leading;
        sw: switch (resume_point) {
            0 => {
                self.state.allow_leading_ars = self.state.quirks[15];
                self.state.allow_leading_ubom = self.state.quirks[16];
                continue :sw 1002;
            },
            1, 2 => continue :sw 1002,
            3 => continue :sw 1002,
            1002 => {
                if (self.state.allow_leading_ars or self.state.allow_leading_ubom) continue :sw 1003 else continue :sw 1006;
            },
            1003 => {
                if (dst_end == dst_ptr) continue :sw 1004 else continue :sw 1005;
            },
            1004 => {
                status = Status.suspension_short_write;
                resume_point = 1;
                continue :sw 1008;
            },
            1005 => {
                if (src_end == src_ptr) continue :sw 1009 else continue :sw 1010;
            },
            1006 => {
                self.state.p_decode_leading = 0;
                continue :sw 1007;
            },
            1007 => {
                dst.meta.wi = tokenDistance(dst_ptr, dst.data.ptr);
                src.meta.ri = byteDistance(src_ptr, src.data.ptr);
                return status;
            },
            1008 => {
                self.state.p_decode_leading = if (status.isSuspension()) resume_point else 0;
                continue :sw 1007;
            },
            1009 => {
                if (src.meta.closed) {
                    continue :sw 1006;
                }
                status = Status.suspension_short_read;
                resume_point = 2;
                continue :sw 1008;
            },
            1010 => {
                c8 = peekU8(src_ptr);
                if ((@as(u32, c8) == 30) and self.state.allow_leading_ars) continue :sw 1011 else continue :sw 1013;
            },
            1011 => {
                {
                    self.state.allow_leading_ars = false;
                    src_ptr += 1;
                    dst_ptr[0] = makeToken((@as(u64, 0) << 17) | (@as(u64, 1) << 0));
                    dst_ptr += 1;
                    continue :sw 1002;
                }
                continue :sw 1006;
            },
            1013 => {
                if ((@as(u32, c8) == 239) and self.state.allow_leading_ubom) continue :sw 1014 else continue :sw 1006;
            },
            1014 => {
                if ((byteDistance(src_end, src_ptr)) < 3) continue :sw 1016 else continue :sw 1017;
            },
            1016 => {
                if (src.meta.closed) {
                    continue :sw 1006;
                }
                status = Status.suspension_short_read;
                resume_point = 3;
                continue :sw 1008;
            },
            1017 => {
                u = peekU24LE(src_ptr);
                if (u == 12565487) {
                    self.state.allow_leading_ubom = false;
                    src_ptr += 3;
                    dst_ptr[0] = makeToken((@as(u64, 0) << 17) | (@as(u64, 3) << 0));
                    dst_ptr += 1;
                    continue :sw 1002;
                }
                continue :sw 1006;
            },
            else => unreachable,
        }
    }

    fn decodeComment(self: *Decoder, dst: *TokenBuffer, src: *IoBuffer) Status {
        var status: Status = Status.ok;
        var c8: u8 = 0;
        var c16: u16 = 0;
        var v_length: u32 = 0;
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
        var resume_point: u32 = self.state.p_decode_comment;
        sw: switch (resume_point) {
            0 => {
                self.state.comment_type = 0;
                continue :sw 1002;
            },
            1, 2 => continue :sw 1002,
            3, 4 => continue :sw 1017,
            5 => continue :sw 1022,
            6, 7 => continue :sw 1031,
            8 => continue :sw 1036,
            1001 => {
                c16 = peekU16LE(src_ptr);
                if ((@as(u32, c16) == 10799) and self.state.quirks[11]) continue :sw 1009 else continue :sw 1011;
            },
            1002 => {
                if ((dst_end == dst_ptr) or ((byteDistance(src_end, src_ptr)) <= 1)) continue :sw 1003 else continue :sw 1001;
            },
            1003 => {
                if (dst_end == dst_ptr) continue :sw 1004 else continue :sw 1005;
            },
            1004 => {
                status = Status.suspension_short_write;
                resume_point = 1;
                continue :sw 1008;
            },
            1005 => {
                if (src.meta.closed) {
                    status = Status.ok;
                    continue :sw 1006;
                }
                status = Status.suspension_short_read;
                resume_point = 2;
                continue :sw 1008;
            },
            1006 => {
                self.state.p_decode_comment = 0;
                continue :sw 1007;
            },
            1007 => {
                dst.meta.wi = tokenDistance(dst_ptr, dst.data.ptr);
                src.meta.ri = byteDistance(src_ptr, src.data.ptr);
                return status;
            },
            1008 => {
                self.state.p_decode_comment = if (status.isSuspension()) resume_point else 0;
                continue :sw 1007;
            },
            1009 => {
                src_ptr += 2;
                v_length = 2;
                continue :sw 1013;
            },
            1011 => {
                if ((@as(u32, c16) == 12079) and self.state.quirks[12]) continue :sw 1024 else continue :sw 1006;
            },
            1013 => {
                if ((byteDistance(src_end, src_ptr)) <= 1) continue :sw 1014 else continue :sw 1015;
            },
            1014 => {
                if (v_length > 0) {
                    dst_ptr[0] = makeToken(((@as(u64, 2) << 17) | (@as(u64, 1) << 16)) | ((@as(u64, v_length)) << 0));
                    dst_ptr += 1;
                }
                if (src.meta.closed) {
                    status = error_bad_input;
                    continue :sw 1007;
                }
                status = Status.suspension_short_read;
                resume_point = 3;
                continue :sw 1008;
            },
            1015 => {
                c16 = peekU16LE(src_ptr);
                if (@as(u32, c16) == 12074) {
                    src_ptr += 2;
                    dst_ptr[0] = makeToken((@as(u64, 2) << 17) | ((@as(u64, v_length +% 2)) << 0));
                    dst_ptr += 1;
                    self.state.comment_type = 1;
                    status = Status.ok;
                    continue :sw 1006;
                }
                src_ptr += 1;
                if (v_length >= 65533) continue :sw 1019 else continue :sw 1020;
            },
            1016 => {
                v_length = 0;
                continue :sw 1013;
            },
            1017 => {
                if (dst_end == dst_ptr) continue :sw 1018 else continue :sw 1016;
            },
            1018 => {
                status = Status.suspension_short_write;
                resume_point = 4;
                continue :sw 1008;
            },
            1019 => {
                dst_ptr[0] = makeToken(((@as(u64, 2) << 17) | (@as(u64, 1) << 16)) | ((@as(u64, v_length +% 1)) << 0));
                dst_ptr += 1;
                continue :sw 1022;
            },
            1020 => {
                v_length +%= 1;
                continue :sw 1013;
            },
            1021 => {
                v_length = 0;
                continue :sw 1013;
            },
            1022 => {
                if (dst_end == dst_ptr) continue :sw 1023 else continue :sw 1021;
            },
            1023 => {
                status = Status.suspension_short_write;
                resume_point = 5;
                continue :sw 1008;
            },
            1024 => {
                src_ptr += 2;
                v_length = 2;
                continue :sw 1027;
            },
            1027 => {
                if (src_end == src_ptr) continue :sw 1028 else continue :sw 1029;
            },
            1028 => {
                if (src.meta.closed) {
                    dst_ptr[0] = makeToken((@as(u64, 4) << 17) | ((@as(u64, v_length)) << 0));
                    dst_ptr += 1;
                    self.state.comment_type = 2;
                    status = Status.ok;
                    continue :sw 1006;
                } else if (v_length > 0) {
                    dst_ptr[0] = makeToken(((@as(u64, 4) << 17) | (@as(u64, 1) << 16)) | ((@as(u64, v_length)) << 0));
                    dst_ptr += 1;
                }
                status = Status.suspension_short_read;
                resume_point = 6;
                continue :sw 1008;
            },
            1029 => {
                c8 = peekU8(src_ptr);
                if (@as(u32, c8) == 10) {
                    dst_ptr[0] = makeToken((@as(u64, 4) << 17) | ((@as(u64, v_length)) << 0));
                    dst_ptr += 1;
                    self.state.comment_type = 2;
                    status = Status.ok;
                    continue :sw 1006;
                }
                src_ptr += 1;
                if (v_length >= 65533) continue :sw 1033 else continue :sw 1034;
            },
            1030 => {
                v_length = 0;
                continue :sw 1027;
            },
            1031 => {
                if (dst_end == dst_ptr) continue :sw 1032 else continue :sw 1030;
            },
            1032 => {
                status = Status.suspension_short_write;
                resume_point = 7;
                continue :sw 1008;
            },
            1033 => {
                dst_ptr[0] = makeToken(((@as(u64, 4) << 17) | (@as(u64, 1) << 16)) | ((@as(u64, v_length +% 1)) << 0));
                dst_ptr += 1;
                continue :sw 1036;
            },
            1034 => {
                v_length +%= 1;
                continue :sw 1027;
            },
            1035 => {
                v_length = 0;
                continue :sw 1027;
            },
            1036 => {
                if (dst_end == dst_ptr) continue :sw 1037 else continue :sw 1035;
            },
            1037 => {
                status = Status.suspension_short_write;
                resume_point = 8;
                continue :sw 1008;
            },
            else => unreachable,
        }
    }

    fn decodeInfNan(self: *Decoder, dst: *TokenBuffer, src: *IoBuffer) Status {
        var status: Status = Status.ok;
        var c32: u32 = 0;
        var neg: u32 = 0;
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
        var resume_point: u32 = self.state.p_decode_inf_nan;
        sw: switch (resume_point) {
            0, 1 => continue :sw 1002,
            2, 3 => continue :sw 1002,
            4, 5 => continue :sw 1002,
            1002 => {
                if (dst_end == dst_ptr) continue :sw 1003 else continue :sw 1004;
            },
            1003 => {
                status = Status.suspension_short_write;
                resume_point = 1;
                continue :sw 1007;
            },
            1004 => {
                if ((byteDistance(src_end, src_ptr)) <= 2) continue :sw 1008 else continue :sw 1009;
            },
            1005 => {
                self.state.p_decode_inf_nan = 0;
                continue :sw 1006;
            },
            1006 => {
                dst.meta.wi = tokenDistance(dst_ptr, dst.data.ptr);
                src.meta.ri = byteDistance(src_ptr, src.data.ptr);
                return status;
            },
            1007 => {
                self.state.p_decode_inf_nan = if (status.isSuspension()) resume_point else 0;
                continue :sw 1006;
            },
            1008 => {
                if (src.meta.closed) {
                    status = error_bad_input;
                    continue :sw 1006;
                }
                status = Status.suspension_short_read;
                resume_point = 2;
                continue :sw 1007;
            },
            1009 => {
                c32 = peekU24LE(src_ptr);
                if ((c32 | 2105376) == 6712937) continue :sw 1010 else continue :sw 1012;
            },
            1010 => {
                if ((byteDistance(src_end, src_ptr)) > 7) continue :sw 1013 else continue :sw 1015;
            },
            1012 => {
                if ((c32 | 2105376) == 7233902) {
                    dst_ptr[0] = makeToken((@as(u64, 10485888) << 17) | (@as(u64, 3) << 0));
                    dst_ptr += 1;
                    src_ptr += 3;
                    status = Status.ok;
                    continue :sw 1005;
                } else if ((c32 & 255) == 43) {
                    neg = 0;
                } else if ((c32 & 255) == 45) {
                    neg = 1;
                } else {
                    status = error_bad_input;
                    continue :sw 1006;
                }
                if ((byteDistance(src_end, src_ptr)) <= 3) continue :sw 1018 else continue :sw 1019;
            },
            1013 => {
                {
                    if ((peekU64LE(src_ptr) | 2314885530818453536) == 8751735898823356009) {
                        dst_ptr[0] = makeToken((@as(u64, 10485792) << 17) | (@as(u64, 8) << 0));
                        dst_ptr += 1;
                        src_ptr += 8;
                        status = Status.ok;
                        continue :sw 1005;
                    }
                }
                continue :sw 1014;
            },
            1014 => {
                dst_ptr[0] = makeToken((@as(u64, 10485792) << 17) | (@as(u64, 3) << 0));
                dst_ptr += 1;
                src_ptr += 3;
                status = Status.ok;
                continue :sw 1005;
            },
            1015 => {
                if (!src.meta.closed) continue :sw 1016 else continue :sw 1014;
            },
            1016 => {
                status = Status.suspension_short_read;
                resume_point = 3;
                continue :sw 1007;
            },
            1018 => {
                if (src.meta.closed) {
                    status = error_bad_input;
                    continue :sw 1006;
                }
                status = Status.suspension_short_read;
                resume_point = 4;
                continue :sw 1007;
            },
            1019 => {
                c32 = peekU32LE(src_ptr) >> 8;
                if ((c32 | 2105376) == 6712937) continue :sw 1020 else continue :sw 1022;
            },
            1020 => {
                if ((byteDistance(src_end, src_ptr)) > 8) continue :sw 1023 else continue :sw 1025;
            },
            1022 => {
                if ((c32 | 2105376) == 7233902) {
                    dst_ptr[0] = makeToken(((@as(u64, 10485760 | (@as(u32, 128) >> @intCast(neg)))) << 17) | (@as(u64, 4) << 0));
                    dst_ptr += 1;
                    src_ptr += 4;
                    status = Status.ok;
                    continue :sw 1005;
                }
                status = error_bad_input;
                continue :sw 1006;
            },
            1023 => {
                {
                    if ((peekU64LE(src_ptr + 1) | 2314885530818453536) == 8751735898823356009) {
                        dst_ptr[0] = makeToken(((@as(u64, 10485760 | (@as(u32, 32) >> @intCast(neg)))) << 17) | (@as(u64, 9) << 0));
                        dst_ptr += 1;
                        src_ptr += 9;
                        status = Status.ok;
                        continue :sw 1005;
                    }
                }
                continue :sw 1024;
            },
            1024 => {
                dst_ptr[0] = makeToken(((@as(u64, 10485760 | (@as(u32, 32) >> @intCast(neg)))) << 17) | (@as(u64, 4) << 0));
                dst_ptr += 1;
                src_ptr += 4;
                status = Status.ok;
                continue :sw 1005;
            },
            1025 => {
                if (!src.meta.closed) continue :sw 1026 else continue :sw 1024;
            },
            1026 => {
                status = Status.suspension_short_read;
                resume_point = 5;
                continue :sw 1007;
            },
            else => unreachable,
        }
    }

    fn decodeTrailer(self: *Decoder, dst: *TokenBuffer, src: *IoBuffer) Status {
        var status: Status = Status.ok;
        var c8: u8 = 0;
        var whitespace_length: u32 = 0;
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
        var resume_point: u32 = self.state.p_decode_trailer;
        sw: switch (resume_point) {
            0 => {
                if (self.state.quirks[18]) {
                    self.state.trailer_stop = 10;
                } else {
                    self.state.trailer_stop = 0;
                }
                continue :sw 1003;
            },
            1, 2 => continue :sw 1003,
            3 => {
                status = self.decodeComment(dst, src);
                dst_ptr = dst.data.ptr + dst.meta.wi;
                src_ptr = src.data.ptr + src.meta.ri;
                if (!status.isOk()) {
                    continue :sw 1008;
                }
                if (@as(u32, self.state.comment_type) > 0) {
                    continue :sw 1003;
                }
                status = Status.ok;
                continue :sw 1006;
            },
            1003 => {
                if (dst_end == dst_ptr) continue :sw 1004 else continue :sw 1005;
            },
            1004 => {
                status = Status.suspension_short_write;
                resume_point = 1;
                continue :sw 1008;
            },
            1005 => {
                whitespace_length = 0;
                continue :sw 1010;
            },
            1006 => {
                self.state.p_decode_trailer = 0;
                continue :sw 1007;
            },
            1007 => {
                dst.meta.wi = tokenDistance(dst_ptr, dst.data.ptr);
                src.meta.ri = byteDistance(src_ptr, src.data.ptr);
                return status;
            },
            1008 => {
                self.state.p_decode_trailer = if (status.isSuspension()) resume_point else 0;
                continue :sw 1007;
            },
            1010 => {
                if (src_end == src_ptr) continue :sw 1011 else continue :sw 1012;
            },
            1011 => {
                if (whitespace_length > 0) {
                    dst_ptr[0] = makeToken((@as(u64, 0) << 17) | ((@as(u64, whitespace_length)) << 0));
                    dst_ptr += 1;
                }
                if (src.meta.closed) {
                    continue :sw 1006;
                }
                status = Status.suspension_short_read;
                resume_point = 2;
                continue :sw 1008;
            },
            1012 => {
                c8 = peekU8(src_ptr);
                if (@as(u32, LUT_CLASSES[@intCast(c8)]) != 0) continue :sw 1014 else continue :sw 1015;
            },
            1014 => {
                if (whitespace_length > 0) {
                    dst_ptr[0] = makeToken((@as(u64, 0) << 17) | ((@as(u64, whitespace_length)) << 0));
                    dst_ptr += 1;
                }
                if (@as(u32, self.state.trailer_stop) > 0) {
                    status = error_bad_input;
                    continue :sw 1007;
                }
                dst.meta.wi = tokenDistance(dst_ptr, dst.data.ptr);
                src.meta.ri = byteDistance(src_ptr, src.data.ptr);
                resume_point = 3;
                continue :sw 3;
            },
            1015 => {
                src_ptr += 1;
                if ((whitespace_length >= 65534) or (@as(i32, c8) == @as(i32, self.state.trailer_stop))) {
                    dst_ptr[0] = makeToken((@as(u64, 0) << 17) | ((@as(u64, whitespace_length +% 1)) << 0));
                    dst_ptr += 1;
                    if (@as(i32, c8) == @as(i32, self.state.trailer_stop)) {
                        status = Status.ok;
                        continue :sw 1006;
                    }
                    continue :sw 1003;
                }
                whitespace_length +%= 1;
                continue :sw 1010;
            },
            else => unreachable,
        }
    }
};
