// Copyright 2017 The Wuffs Authors. SPDX-License-Identifier: Apache-2.0 OR MIT

const std = @import("std");
const cbor = @import("codecs/cbor.zig");
const json = @import("codecs/json.zig");
const base = @import("base.zig");
const IoBuffer = base.IoBuffer;
const Status = base.Status;
const Token = base.Token;
const TokenDecoder = base.TokenDecoder;
const peekU16BE = base.peekU16BE;
const peekU32BE = base.peekU32BE;
const peekU64BE = base.peekU64BE;
const sliceTokenWriter = base.sliceTokenWriter;
const conversion = @import("conversion.zig");
const ieee754 = conversion.ieee754;
const strconv = conversion.strconv;
const utf8 = conversion.utf8;
const common = @import("common.zig");
const QuirkSetting = common.QuirkSetting;

pub const JsonOptions = struct {
    quirks: []const QuirkSetting = &.{},
    /// RFC 6901 path. An empty path selects the entire value.
    pointer: []const u8 = "",
};

/// Container flags are the Token.VBD__STRUCTURE__* bits. String slices
/// are borrowed for the duration of the call to the visitor.
pub const Event = union(enum) {
    push: u32,
    pop: u32,
    null_value,
    undefined_value,
    boolean: bool,
    signed: i64,
    unsigned: u64,
    float: f64,
    text: []const u8,
    bytes: []const u8,
    minus_one_minus: u64,
    simple: u8,
    tag: u64,
};

/// Decode one JSON value, calling visitor.onEvent(Event) for each item.
/// Returns the byte offset immediately after the selected value, including
/// trailing filler if requested for the root. Visitor errors propagate.
pub fn decodeJson(allocator: std.mem.Allocator, data: []const u8, options: JsonOptions, visitor: anytype) !usize {
    var decoder = json.Decoder.init();
    var reader = ValueReader.init(allocator, data, decoder.tokenDecoder());
    defer reader.deinit();
    try reader.configure(options.quirks);
    if (options.pointer.len != 0) try reader.seekPointer(options.pointer);
    try reader.visit(visitor);
    if (options.pointer.len == 0) {
        while (try reader.nextToken()) |item| {
            if (item.token.valueBaseCategory() != Token.VBC__FILLER) return error.InvalidToken;
        }
    }
    return reader.cursor;
}

/// Decode one CBOR item, reporting tags before their associated values.
/// Returns the number of bytes consumed, so callers can read a sequence.
pub fn decodeCbor(allocator: std.mem.Allocator, data: []const u8, quirks: []const QuirkSetting, visitor: anytype) !usize {
    var decoder = cbor.Decoder.init();
    var reader = ValueReader.init(allocator, data, decoder.tokenDecoder());
    defer reader.deinit();
    try reader.configure(quirks);
    try reader.visit(visitor);
    return reader.cursor;
}

const ValueReader = struct {
    allocator: std.mem.Allocator,
    decoder: TokenDecoder,
    src: IoBuffer,
    tokens: [256]Token = undefined,
    index: usize = 0,
    count: usize = 0,
    status: Status = Status.suspension_short_write,
    // The decoder can read ahead of the event currently being visited.
    cursor: usize = 0,
    string: std.ArrayList(u8) = .empty,

    const Item = struct { token: Token, raw: []const u8 };

    fn init(allocator: std.mem.Allocator, data: []const u8, decoder: TokenDecoder) ValueReader {
        return .{ .allocator = allocator, .decoder = decoder, .src = IoBuffer.fromConstSlice(data) };
    }

    fn deinit(self: *ValueReader) void {
        self.string.deinit(self.allocator);
    }

    fn configure(self: *ValueReader, settings: []const QuirkSetting) !void {
        for (settings) |setting| {
            if (!self.decoder.setQuirkU64(setting.key, setting.value).isOk()) return error.UnsupportedQuirk;
        }
    }

    fn nextToken(self: *ValueReader) !?Item {
        if (self.index == self.count) {
            if (self.status.isOk()) return null;
            if (!self.status.eql(Status.suspension_short_write)) return error.InvalidInput;
            var dst = sliceTokenWriter(&self.tokens);
            self.status = self.decoder.decodeTokens(&dst, &self.src, &.{});
            self.count = dst.meta.wi;
            self.index = 0;
            if (self.count == 0) {
                if (self.status.isOk()) return null;
                return error.InvalidInput;
            }
        }
        const token = self.tokens[self.index];
        self.index += 1;
        const start = self.cursor;
        self.cursor += @intCast(token.length());
        if (self.cursor > self.src.meta.ri) return error.InvalidToken;
        return .{ .token = token, .raw = self.src.data[start..self.cursor] };
    }

    fn integer(self: *ValueReader, token: Token, high: u64) !u64 {
        if (!token.continued()) return high;
        const tail = try self.nextToken() orelse return error.InvalidToken;
        const low = tail.token.valueExtension();
        if (tail.token.continued() or low < 0) return error.InvalidToken;
        return (high << Token.VALUE_EXTENSION__NUM_BITS) | @as(u64, @intCast(low));
    }

    fn number(detail: u64, raw: []const u8) !Event {
        if (detail & Token.VBD__NUMBER__FORMAT_BINARY_BIG_ENDIAN != 0) {
            return .{ .float = switch (raw.len) {
                3 => ieee754.fromU16ToF64(peekU16BE(raw.ptr + 1)),
                5 => ieee754.fromU32ToF64(peekU32BE(raw.ptr + 1)),
                9 => ieee754.fromU64ToF64(peekU64BE(raw.ptr + 1)),
                else => return error.InvalidToken,
            } };
        }
        if (detail & Token.VBD__NUMBER__FORMAT_TEXT != 0) {
            if (detail & Token.VBD__NUMBER__CONTENT_INTEGER_SIGNED != 0) {
                const i = strconv.parseNumberI64(raw, 0);
                if (i.isOk()) return .{ .signed = i.value };
            }
            const f = strconv.parseNumberF64(raw, 0);
            if (!f.isOk()) return error.InvalidInput;
            return .{ .float = f.value };
        }
        const bits: u64 = if (detail & Token.VBD__NUMBER__CONTENT_NEG_INF != 0) 0xfff0000000000000 else if (detail & Token.VBD__NUMBER__CONTENT_POS_INF != 0) 0x7ff0000000000000 else if (detail & Token.VBD__NUMBER__CONTENT_NEG_NAN != 0) 0xffffffffffffffff else if (detail & Token.VBD__NUMBER__CONTENT_POS_NAN != 0) 0x7fffffffffffffff else return error.InvalidToken;
        return .{ .float = @bitCast(bits) };
    }

    fn next(self: *ValueReader) !Event {
        self.string.clearRetainingCapacity();
        while (try self.nextToken()) |item| {
            const t = item.token;
            const d = t.valueBaseDetail();
            switch (t.valueBaseCategory()) {
                Token.VBC__FILLER => continue,
                Token.VBC__STRUCTURE => return if (d & Token.VBD__STRUCTURE__PUSH != 0)
                    .{ .push = @intCast(d) }
                else
                    .{ .pop = @intCast(d) },
                Token.VBC__STRING => {
                    if (d & Token.VBD__STRING__CONVERT_1_DST_1_SRC_COPY != 0) {
                        try self.string.appendSlice(self.allocator, item.raw);
                    } else if (d & Token.VBD__STRING__CONVERT_0_DST_1_SRC_DROP == 0) return error.InvalidToken;
                    if (t.continued()) continue;
                    return if (d & Token.VBD__STRING__CHAIN_MUST_BE_UTF_8 != 0)
                        .{ .text = self.string.items }
                    else
                        .{ .bytes = self.string.items };
                },
                Token.VBC__UNICODE_CODE_POINT => {
                    var buf: [4]u8 = undefined;
                    const n = utf8.encode(&buf, @intCast(d));
                    if (n == 0 or !t.continued()) return error.InvalidToken;
                    try self.string.appendSlice(self.allocator, buf[0..n]);
                },
                Token.VBC__LITERAL => {
                    if (d & Token.VBD__LITERAL__NULL != 0) return .null_value;
                    if (d & Token.VBD__LITERAL__UNDEFINED != 0) return .undefined_value;
                    return .{ .boolean = d & Token.VBD__LITERAL__TRUE != 0 };
                },
                Token.VBC__NUMBER => return number(d, item.raw),
                Token.VBC__INLINE_INTEGER_SIGNED => return .{ .signed = @bitCast(try self.integer(t, @bitCast(t.valueBaseDetailSignExtended()))) },
                Token.VBC__INLINE_INTEGER_UNSIGNED => return .{ .unsigned = try self.integer(t, d) },
                else => {
                    if (t.valueMajor() != cbor.TOKEN_VALUE_MAJOR) return error.InvalidToken;
                    const minor = t.valueMinor();
                    if (minor & cbor.TOKEN_VALUE_MINOR__MINUS_1_MINUS_X != 0 and item.raw.len == 9)
                        return .{ .minus_one_minus = peekU64BE(item.raw.ptr + 1) };
                    if (minor & cbor.TOKEN_VALUE_MINOR__SIMPLE_VALUE != 0) return .{ .simple = @truncate(minor) };
                    if (minor & cbor.TOKEN_VALUE_MINOR__TAG != 0)
                        return .{ .tag = try self.integer(t, minor & cbor.TOKEN_VALUE_MINOR__DETAIL_MASK) };
                    return error.InvalidToken;
                },
            }
        }
        return error.InvalidInput;
    }

    fn visit(self: *ValueReader, visitor: anytype) !void {
        var depth: usize = 0;
        while (true) {
            const event = try self.next();
            if (event == .pop and depth == 0) return error.NoMatch;
            if (@TypeOf(visitor) != @TypeOf(null)) try visitor.onEvent(event);
            switch (event) {
                .tag => continue,
                .push => depth += 1,
                .pop => depth -= 1,
                else => {},
            }
            if (depth == 0) return;
        }
    }

    fn seekPointer(self: *ValueReader, path: []const u8) !void {
        if (path[0] != '/') return error.BadJsonPointer;
        const extra = self.decoder.getQuirkU64(json.QUIRK_JSON_POINTER_ALLOW_TILDE_N_TILDE_R_TILDE_T) != 0;
        var parts = std.mem.splitScalar(u8, path[1..], '/');
        var key: std.ArrayList(u8) = .empty;
        defer key.deinit(self.allocator);
        while (parts.next()) |part| {
            key.clearRetainingCapacity();
            var i: usize = 0;
            while (i < part.len) : (i += 1) {
                var c = part[i];
                if (c == '~') {
                    i += 1;
                    if (i == part.len) return error.BadJsonPointer;
                    c = switch (part[i]) {
                        '0' => '~',
                        '1' => '/',
                        'n' => if (extra) '\n' else return error.BadJsonPointer,
                        'r' => if (extra) '\r' else return error.BadJsonPointer,
                        't' => if (extra) '\t' else return error.BadJsonPointer,
                        else => return error.BadJsonPointer,
                    };
                }
                try key.append(self.allocator, c);
            }
            const parent = try self.next();
            if (parent != .push) return error.NoMatch;
            if (parent.push & Token.VBD__STRUCTURE__TO_DICT != 0) {
                while (true) {
                    const field = try self.next();
                    if (field != .text) return error.NoMatch;
                    if (std.mem.eql(u8, field.text, key.items)) break;
                    try self.visit(null);
                }
            } else {
                const index = strconv.parseNumberU64(key.items, 0);
                if (!index.isOk()) return error.NoMatch;
                var remaining = index.value;
                while (remaining > 0) : (remaining -= 1) try self.visit(null);
            }
        }
    }
};
