//! zer0's own D-Bus client, written from the D-Bus specification
//! (https://dbus.freedesktop.org/doc/dbus-specification.html). It replaces
//! libdbus for the session-bus work zer0 does itself: desktop portals,
//! accessibility (AT-SPI2) and input methods.
//!
//! The connection is single-threaded and poll-friendly: put `fd()` in your
//! `poll` set and call `dispatch()` until it returns null whenever it is
//! readable. Blocking `call()` exists for startup queries and always takes a
//! timeout; messages that arrive while it waits are kept for `dispatch()`.
//!
//! ```zig
//! var bus = try dbus.Connection.session(gpa, .{});
//! defer bus.deinit();
//! const reply = try bus.callArgs(dbus.methodCall("org.freedesktop.DBus", "/org/freedesktop/DBus",
//!     "org.freedesktop.DBus", "GetNameOwner"), .{"org.freedesktop.portal.Desktop"}, 100 * std.time.ns_per_ms);
//! var r = reply.reader();
//! const owner = try r.string();
//! ```
//!
//! Messages are views into the connection's buffers and stay valid until the
//! next `dispatch`, `call` or `waitReply`. Bodies are built with `Writer`
//! (checked against the signature as they are written, so a malformed body
//! can never reach the bus) and read with `Reader` (every read is bounds- and
//! signature-checked, so malformed input returns an error, never a crash).
//!
//! File descriptors: a `UnixFd` in a body is an index into the descriptors
//! sent along (`sendFds`) or received (`Message.fds`). Received ones belong
//! to the connection and are closed with the message, see `takeFd`.
const std = @import("std");
const sys = @import("sys.zig");

pub const max_message_size: usize = 128 << 20;
pub const max_array_size: usize = 64 << 20;
pub const max_signature_len = 255;
pub const max_name_len = 255;
/// Arrays, structs, dict entries and variants nested in one value.
pub const max_depth = 64;
const max_container_nesting = 32;
const max_output: usize = 64 << 20;
const max_auth_line = 4096;

pub const DecodeError = error{
    Truncated,
    BadPadding,
    BadSignature,
    SignatureMismatch,
    BadString,
    BadObjectPath,
    BadBoolean,
    TooDeep,
    ArrayTooLong,
    BadHeader,
};

pub const EncodeError = error{
    OutOfMemory,
    BadSignature,
    SignatureMismatch,
    BadString,
    BadObjectPath,
    BadName,
    TooDeep,
    ArrayTooLong,
    MessageTooLarge,
    Unbalanced,
};

pub const Error = DecodeError || EncodeError || error{
    NoBus,
    ConnectFailed,
    AuthFailed,
    Disconnected,
    Timeout,
    OutputFull,
    ProtocolError,
    CallFailed,
    /// The other side does not take file descriptors.
    NoFdPassing,
};

// ---- types and signatures ------------------------------------------------

pub const ObjectPath = struct { path: []const u8 };
pub const Signature = struct { sig: []const u8 };
pub const UnixFd = struct { index: u32 };
/// `ay`, written and read as one block.
pub const Bytes = struct { data: []const u8 };

/// A `v` holding a `T`, for `Writer.put` and `Reader.read`.
pub fn Variant(comptime T: type) type {
    return struct {
        value: T,
        pub const dbus_variant = T;
    };
}

/// A `{KV}` entry; a slice of these writes an `a{KV}` dictionary.
pub fn DictEntry(comptime K: type, comptime V: type) type {
    return struct {
        key: K,
        value: V,
        pub const dbus_dict_entry = true;
    };
}

fn isBasic(c: u8) bool {
    return switch (c) {
        'y', 'b', 'n', 'q', 'i', 'u', 'x', 't', 'd', 's', 'o', 'g', 'h' => true,
        else => false,
    };
}

fn alignment(c: u8) usize {
    return switch (c) {
        'n', 'q' => 2,
        'b', 'i', 'u', 'h', 'a', 's', 'o' => 4,
        'x', 't', 'd', '(', '{' => 8,
        else => 1,
    };
}

/// Length of the single complete type at `sig[i]`, validating nesting rules.
fn typeLen(sig: []const u8, i: usize, arrays: u8, structs: u8) error{BadSignature}!usize {
    if (i >= sig.len) return error.BadSignature;
    const c = sig[i];
    if (isBasic(c) or c == 'v') return 1;
    switch (c) {
        'a' => {
            if (arrays >= max_container_nesting) return error.BadSignature;
            if (i + 1 < sig.len and sig[i + 1] == '{') {
                if (structs >= max_container_nesting) return error.BadSignature;
                const k = i + 2;
                if (k >= sig.len or !isBasic(sig[k])) return error.BadSignature;
                const close = k + 1 + try typeLen(sig, k + 1, arrays + 1, structs + 1);
                if (close >= sig.len or sig[close] != '}') return error.BadSignature;
                return close + 1 - i;
            }
            return 1 + try typeLen(sig, i + 1, arrays + 1, structs);
        },
        '(' => {
            if (structs >= max_container_nesting) return error.BadSignature;
            var j = i + 1;
            if (j < sig.len and sig[j] == ')') return error.BadSignature;
            while (true) {
                if (j >= sig.len) return error.BadSignature;
                if (sig[j] == ')') return j + 1 - i;
                j += try typeLen(sig, j, arrays, structs + 1);
            }
        },
        else => return error.BadSignature,
    }
}

/// Length of the type at `sig[i]` in an already validated signature. A `{`
/// spans to its matching `}`.
fn spanOf(sig: []const u8, i: usize) usize {
    switch (sig[i]) {
        'a' => return 1 + spanOf(sig, i + 1),
        '(', '{' => {
            var depth: usize = 0;
            var j = i;
            while (j < sig.len) : (j += 1) switch (sig[j]) {
                '(', '{' => depth += 1,
                ')', '}' => {
                    depth -= 1;
                    if (depth == 0) return j + 1 - i;
                },
                else => {},
            };
            unreachable;
        },
        else => return 1,
    }
}

/// A valid sequence of complete types (a message body signature).
pub fn validateSignature(sig: []const u8) error{BadSignature}!void {
    if (sig.len > max_signature_len) return error.BadSignature;
    var i: usize = 0;
    while (i < sig.len) i += try typeLen(sig, i, 0, 0);
}

pub fn isSingleType(sig: []const u8) bool {
    if (sig.len == 0 or sig.len > max_signature_len) return false;
    return (typeLen(sig, 0, 0, 0) catch return false) == sig.len;
}

/// `elem` is a valid array element type (a complete type or a dict entry).
fn isElementType(elem: []const u8) bool {
    if (elem.len == 0 or elem.len >= max_signature_len) return false;
    var b: [max_signature_len]u8 = undefined;
    b[0] = 'a';
    @memcpy(b[1..][0..elem.len], elem);
    return isSingleType(b[0 .. elem.len + 1]);
}

pub fn isObjectPath(p: []const u8) bool {
    if (p.len == 0 or p[0] != '/') return false;
    if (p.len == 1) return true;
    if (p[p.len - 1] == '/') return false;
    var prev_slash = true;
    for (p[1..]) |c| {
        if (c == '/') {
            if (prev_slash) return false;
            prev_slash = true;
        } else if (std.ascii.isAlphanumeric(c) or c == '_') {
            prev_slash = false;
        } else return false;
    }
    return true;
}

fn validString(s: []const u8) bool {
    return std.mem.indexOfScalar(u8, s, 0) == null and std.unicode.utf8ValidateSlice(s);
}

fn validElements(name: []const u8, min_elements: usize, digits_first: bool, dash: bool) bool {
    if (name.len == 0 or name.len > max_name_len) return false;
    var it = std.mem.splitScalar(u8, name, '.');
    var n: usize = 0;
    while (it.next()) |el| : (n += 1) {
        if (el.len == 0) return false;
        if (!digits_first and std.ascii.isDigit(el[0])) return false;
        for (el) |c| if (!(std.ascii.isAlphanumeric(c) or c == '_' or (dash and c == '-'))) return false;
    }
    return n >= min_elements;
}

/// Interface and error names: two or more dot-separated elements.
pub fn isInterfaceName(name: []const u8) bool {
    return validElements(name, 2, false, false);
}

pub fn isMemberName(name: []const u8) bool {
    return validElements(name, 1, false, false) and std.mem.indexOfScalar(u8, name, '.') == null;
}

/// Unique (`:1.42`) or well-known (`org.example.App`) bus name.
pub fn isBusName(name: []const u8) bool {
    if (name.len > 0 and name[0] == ':') return validElements(name[1..], 2, true, true) and name.len <= max_name_len;
    return validElements(name, 2, false, true);
}

/// The D-Bus signature of a Zig type, for `Writer.put` and `Reader.read`.
/// Strings are `[]const u8`; other slices and arrays are D-Bus arrays;
/// structs and tuples are D-Bus structs.
pub fn signatureOf(comptime T: type) []const u8 {
    return comptime sigOf(T);
}

fn sigOf(comptime T: type) []const u8 {
    {
        if (T == u8) return "y";
        if (T == bool) return "b";
        if (T == i16) return "n";
        if (T == u16) return "q";
        if (T == i32) return "i";
        if (T == u32) return "u";
        if (T == i64) return "x";
        if (T == u64) return "t";
        if (T == f64) return "d";
        if (T == ObjectPath) return "o";
        if (T == Signature) return "g";
        if (T == UnixFd) return "h";
        if (T == Bytes) return "ay";
        if (isStringType(T)) return "s";
        switch (@typeInfo(T)) {
            .pointer => |p| {
                if (p.size == .slice) return "a" ++ signatureOf(p.child);
                if (p.size == .one and @typeInfo(p.child) == .array) return "a" ++ signatureOf(@typeInfo(p.child).array.child);
            },
            .array => |a| return "a" ++ signatureOf(a.child),
            .@"struct" => |s| {
                if (@hasDecl(T, "dbus_variant")) return "v";
                if (@hasDecl(T, "dbus_dict_entry")) return "{" ++ signatureOf(s.field_types[0]) ++ signatureOf(s.field_types[1]) ++ "}";
                var out: []const u8 = "(";
                for (s.field_types) |ft| out = out ++ signatureOf(ft);
                return out ++ ")";
            },
            else => {},
        }
        @compileError("no D-Bus type for " ++ @typeName(T));
    }
}

fn isStringType(comptime T: type) bool {
    return switch (@typeInfo(T)) {
        .pointer => |p| (p.size == .slice and p.child == u8) or
            (p.size == .one and @typeInfo(p.child) == .array and @typeInfo(p.child).array.child == u8),
        else => false,
    };
}

// ---- writing -------------------------------------------------------------

/// Builds a message body. At the top level and inside structs opened at the
/// top level, writes extend `signature()`. Inside arrays and variants each
/// write is checked against the declared type, so the bytes always match
/// the signature. Container element signatures must outlive the container.
pub const Writer = struct {
    gpa: std.mem.Allocator,
    buf: std.ArrayList(u8) = .empty,
    /// Alignment is relative to this offset in `buf`.
    base: usize = 0,
    sig_buf: [max_signature_len]u8 = undefined,
    sig_len: usize = 0,
    frames: [max_depth]Frame = undefined,
    depth: usize = 0,

    const Frame = struct {
        kind: enum(u8) { array, structure, dict_entry, variant },
        /// Building the signature instead of checking against `expect`.
        free: bool,
        pos: usize = 0,
        members: usize = 0,
        expect: []const u8 = "",
        len_at: usize = 0,
        start: usize = 0,
    };

    pub fn init(gpa: std.mem.Allocator) Writer {
        return .{ .gpa = gpa };
    }

    pub fn deinit(self: *Writer) void {
        self.buf.deinit(self.gpa);
    }

    pub fn reset(self: *Writer) void {
        self.buf.clearRetainingCapacity();
        self.base = 0;
        self.sig_len = 0;
        self.depth = 0;
    }

    pub fn bytes(self: *const Writer) []const u8 {
        return self.buf.items[self.base..];
    }

    pub fn signature(self: *const Writer) []const u8 {
        return self.sig_buf[0..self.sig_len];
    }

    fn appendSig(self: *Writer, a: []const u8, b: []const u8) EncodeError!void {
        if (self.sig_len + a.len + b.len > max_signature_len) return error.BadSignature;
        @memcpy(self.sig_buf[self.sig_len..][0..a.len], a);
        @memcpy(self.sig_buf[self.sig_len + a.len ..][0..b.len], b);
        self.sig_len += a.len + b.len;
    }

    /// Account for one complete type `a ++ b` at the current position.
    fn claim(self: *Writer, a: []const u8, b: []const u8) EncodeError!void {
        if (self.depth == 0) return self.appendSig(a, b);
        const f = &self.frames[self.depth - 1];
        if (f.free) {
            f.members += 1;
            return self.appendSig(a, b);
        }
        if (f.kind == .array and f.pos == f.expect.len) f.pos = 0;
        const rest = f.expect[f.pos..];
        if (rest.len < a.len + b.len or !std.mem.eql(u8, rest[0..a.len], a) or !std.mem.eql(u8, rest[a.len..][0..b.len], b))
            return error.SignatureMismatch;
        if (spanOf(f.expect, f.pos) != a.len + b.len) return error.SignatureMismatch;
        f.pos += a.len + b.len;
    }

    /// Claim a `(` or `{` and return the inner signature to check against,
    /// or null when the struct's signature is being built.
    fn claimOpen(self: *Writer, open: u8) EncodeError!?[]const u8 {
        if (self.depth == 0 or self.frames[self.depth - 1].free) {
            if (open == '{') return error.SignatureMismatch;
            try self.claim("(", "");
            return null;
        }
        const f = &self.frames[self.depth - 1];
        if (f.kind == .array and f.pos == f.expect.len) f.pos = 0;
        if (f.pos >= f.expect.len or f.expect[f.pos] != open) return error.SignatureMismatch;
        if (open == '{' and !(f.kind == .array and f.pos == 0)) return error.SignatureMismatch;
        const n = spanOf(f.expect, f.pos);
        const inner = f.expect[f.pos + 1 ..][0 .. n - 2];
        f.pos += n;
        return inner;
    }

    fn push(self: *Writer, f: Frame) EncodeError!*Frame {
        if (self.depth >= max_depth) return error.TooDeep;
        self.frames[self.depth] = f;
        self.depth += 1;
        return &self.frames[self.depth - 1];
    }

    fn pad(self: *Writer, n: usize) EncodeError!void {
        const off = (self.buf.items.len - self.base) % n;
        if (off != 0) try self.buf.appendNTimes(self.gpa, 0, n - off);
    }

    fn fixed(self: *Writer, comptime code: []const u8, comptime T: type, v: T) EncodeError!void {
        try self.claim(code, "");
        try self.pad(@sizeOf(T));
        var b: [@sizeOf(T)]u8 = undefined;
        std.mem.writeInt(@Int(.unsigned, @bitSizeOf(T)), &b, @bitCast(v), .little);
        try self.buf.appendSlice(self.gpa, &b);
    }

    pub fn byte(self: *Writer, v: u8) EncodeError!void {
        try self.claim("y", "");
        try self.buf.append(self.gpa, v);
    }
    pub fn boolean(self: *Writer, v: bool) EncodeError!void {
        return self.fixed("b", u32, @intFromBool(v));
    }
    pub fn int16(self: *Writer, v: i16) EncodeError!void {
        return self.fixed("n", i16, v);
    }
    pub fn uint16(self: *Writer, v: u16) EncodeError!void {
        return self.fixed("q", u16, v);
    }
    pub fn int32(self: *Writer, v: i32) EncodeError!void {
        return self.fixed("i", i32, v);
    }
    pub fn uint32(self: *Writer, v: u32) EncodeError!void {
        return self.fixed("u", u32, v);
    }
    pub fn int64(self: *Writer, v: i64) EncodeError!void {
        return self.fixed("x", i64, v);
    }
    pub fn uint64(self: *Writer, v: u64) EncodeError!void {
        return self.fixed("t", u64, v);
    }
    pub fn double(self: *Writer, v: f64) EncodeError!void {
        return self.fixed("d", f64, v);
    }
    pub fn unixFd(self: *Writer, index: u32) EncodeError!void {
        return self.fixed("h", u32, index);
    }

    pub fn string(self: *Writer, s: []const u8) EncodeError!void {
        if (!validString(s)) return error.BadString;
        try self.claim("s", "");
        try self.rawString(s);
    }

    pub fn objectPath(self: *Writer, p: []const u8) EncodeError!void {
        if (!isObjectPath(p)) return error.BadObjectPath;
        try self.claim("o", "");
        try self.rawString(p);
    }

    pub fn signatureValue(self: *Writer, g: []const u8) EncodeError!void {
        try validateSignature(g);
        try self.claim("g", "");
        try self.rawSignature(g);
    }

    /// `ay` in one copy.
    pub fn byteArray(self: *Writer, data: []const u8) EncodeError!void {
        if (data.len > max_array_size) return error.ArrayTooLong;
        try self.claim("a", "y");
        try self.pad(4);
        try self.rawU32(@intCast(data.len));
        try self.buf.appendSlice(self.gpa, data);
    }

    fn rawU32(self: *Writer, v: u32) EncodeError!void {
        var b: [4]u8 = undefined;
        std.mem.writeInt(u32, &b, v, .little);
        try self.buf.appendSlice(self.gpa, &b);
    }

    fn rawString(self: *Writer, s: []const u8) EncodeError!void {
        if (s.len > std.math.maxInt(u32)) return error.MessageTooLarge;
        try self.pad(4);
        try self.rawU32(@intCast(s.len));
        try self.buf.appendSlice(self.gpa, s);
        try self.buf.append(self.gpa, 0);
    }

    fn rawSignature(self: *Writer, g: []const u8) EncodeError!void {
        try self.buf.append(self.gpa, @intCast(g.len));
        try self.buf.appendSlice(self.gpa, g);
        try self.buf.append(self.gpa, 0);
    }

    /// Open an array of `elem` (one complete type, or a `{KV}` dict entry).
    pub fn beginArray(self: *Writer, elem: []const u8) EncodeError!void {
        if (!isElementType(elem)) return error.BadSignature;
        try self.claim("a", elem);
        try self.pad(4);
        const len_at = self.buf.items.len;
        try self.rawU32(0);
        try self.pad(alignment(elem[0]));
        _ = try self.push(.{ .kind = .array, .free = false, .expect = elem, .len_at = len_at, .start = self.buf.items.len });
    }

    pub fn endArray(self: *Writer) EncodeError!void {
        const f = try self.top(.array);
        if (f.pos != 0 and f.pos != f.expect.len) return error.SignatureMismatch;
        const len = self.buf.items.len - f.start;
        if (len > max_array_size) return error.ArrayTooLong;
        std.mem.writeInt(u32, self.buf.items[f.len_at..][0..4], @intCast(len), .little);
        self.depth -= 1;
    }

    pub fn beginStruct(self: *Writer) EncodeError!void {
        const inner = try self.claimOpen('(');
        try self.pad(8);
        _ = try self.push(.{ .kind = .structure, .free = inner == null, .expect = inner orelse "" });
    }

    pub fn endStruct(self: *Writer) EncodeError!void {
        const f = try self.top(.structure);
        if (f.free) {
            if (f.members == 0) return error.BadSignature;
            self.depth -= 1;
            return self.appendSig(")", "");
        }
        if (f.pos != f.expect.len) return error.SignatureMismatch;
        self.depth -= 1;
    }

    /// Open a `{KV}` entry; only directly inside an array of dict entries.
    pub fn beginDictEntry(self: *Writer) EncodeError!void {
        const inner = (try self.claimOpen('{')) orelse return error.SignatureMismatch;
        try self.pad(8);
        _ = try self.push(.{ .kind = .dict_entry, .free = false, .expect = inner });
    }

    pub fn endDictEntry(self: *Writer) EncodeError!void {
        const f = try self.top(.dict_entry);
        if (f.pos != f.expect.len) return error.SignatureMismatch;
        self.depth -= 1;
    }

    /// Open a variant holding one value of type `sig`.
    pub fn beginVariant(self: *Writer, sig: []const u8) EncodeError!void {
        if (!isSingleType(sig)) return error.BadSignature;
        try self.claim("v", "");
        try self.rawSignature(sig);
        _ = try self.push(.{ .kind = .variant, .free = false, .expect = sig });
    }

    pub fn endVariant(self: *Writer) EncodeError!void {
        const f = try self.top(.variant);
        if (f.pos != f.expect.len) return error.SignatureMismatch;
        self.depth -= 1;
    }

    fn top(self: *Writer, kind: @FieldType(Frame, "kind")) EncodeError!*Frame {
        if (self.depth == 0) return error.Unbalanced;
        const f = &self.frames[self.depth - 1];
        if (f.kind != kind) return error.Unbalanced;
        return f;
    }

    /// Write any value whose type `signatureOf` understands.
    pub fn put(self: *Writer, value: anytype) EncodeError!void {
        const T = @TypeOf(value);
        if (T == u8) return self.byte(value);
        if (T == bool) return self.boolean(value);
        if (T == i16) return self.int16(value);
        if (T == u16) return self.uint16(value);
        if (T == i32) return self.int32(value);
        if (T == u32) return self.uint32(value);
        if (T == i64) return self.int64(value);
        if (T == u64) return self.uint64(value);
        if (T == f64) return self.double(value);
        if (T == ObjectPath) return self.objectPath(value.path);
        if (T == Signature) return self.signatureValue(value.sig);
        if (T == UnixFd) return self.unixFd(value.index);
        if (T == Bytes) return self.byteArray(value.data);
        if (comptime isStringType(T)) return self.string(value);
        switch (@typeInfo(T)) {
            .pointer, .array => {
                try self.beginArray(comptime signatureOf(T)[1..]);
                for (value) |e| try self.put(e);
                return self.endArray();
            },
            .@"struct" => |s| {
                if (@hasDecl(T, "dbus_variant")) {
                    try self.beginVariant(comptime signatureOf(T.dbus_variant));
                    try self.put(value.value);
                    return self.endVariant();
                }
                if (@hasDecl(T, "dbus_dict_entry")) {
                    try self.beginDictEntry();
                    try self.put(value.key);
                    try self.put(value.value);
                    return self.endDictEntry();
                }
                try self.beginStruct();
                inline for (s.field_names) |name| try self.put(@field(value, name));
                return self.endStruct();
            },
            else => @compileError("no D-Bus type for " ++ @typeName(T)),
        }
    }

    /// Write each field of a tuple as its own top-level argument.
    pub fn args(self: *Writer, tuple: anytype) EncodeError!void {
        inline for (@typeInfo(@TypeOf(tuple)).@"struct".field_names) |name| try self.put(@field(tuple, name));
    }
};

// ---- reading -------------------------------------------------------------

/// Reads values in signature order. Containers return a child reader over
/// their contents; the parent has already moved past the container.
pub const Reader = struct {
    data: []const u8,
    pos: usize = 0,
    end: usize,
    sig: []const u8,
    sig_pos: usize = 0,
    /// An array's element reader: the signature repeats until `end`.
    repeat: bool = false,
    depth: usize = 0,
    big: bool = false,

    /// A reader over `data` (8-aligned in its message) with body signature `sig`.
    pub fn init(data: []const u8, sig: []const u8, big_endian: bool) error{BadSignature}!Reader {
        try validateSignature(sig);
        return .{ .data = data, .end = data.len, .sig = sig, .big = big_endian };
    }

    /// Next type code, or null when there are no more values.
    pub fn peek(self: *Reader) ?u8 {
        if (self.repeat and (self.sig_pos == 0 or self.sig_pos == self.sig.len)) {
            if (self.pos >= self.end) return null;
            self.sig_pos = 0;
        } else if (self.sig_pos >= self.sig.len) return null;
        return self.sig[self.sig_pos];
    }

    pub fn more(self: *Reader) bool {
        return self.peek() != null;
    }

    fn take(self: *Reader, code: u8) DecodeError!void {
        const c = self.peek() orelse return error.SignatureMismatch;
        if (c != code) return error.SignatureMismatch;
        self.sig_pos += 1;
    }

    fn need(self: *Reader, n: usize) DecodeError![]const u8 {
        if (n > self.end - self.pos) return error.Truncated;
        const s = self.data[self.pos..][0..n];
        self.pos += n;
        return s;
    }

    fn alignTo(self: *Reader, n: usize) DecodeError!void {
        const off = self.pos % n;
        if (off == 0) return;
        const p = try self.need(n - off);
        for (p) |b| if (b != 0) return error.BadPadding;
    }

    fn rawInt(self: *Reader, comptime T: type) DecodeError!T {
        try self.alignTo(@sizeOf(T));
        const b = try self.need(@sizeOf(T));
        return std.mem.readInt(T, b[0..@sizeOf(T)], if (self.big) .big else .little);
    }

    fn int(self: *Reader, comptime T: type, code: u8) DecodeError!T {
        try self.take(code);
        return self.rawInt(T);
    }

    pub fn byte(self: *Reader) DecodeError!u8 {
        try self.take('y');
        return (try self.need(1))[0];
    }
    pub fn boolean(self: *Reader) DecodeError!bool {
        const v = try self.int(u32, 'b');
        if (v > 1) return error.BadBoolean;
        return v == 1;
    }
    pub fn int16(self: *Reader) DecodeError!i16 {
        return self.int(i16, 'n');
    }
    pub fn uint16(self: *Reader) DecodeError!u16 {
        return self.int(u16, 'q');
    }
    pub fn int32(self: *Reader) DecodeError!i32 {
        return self.int(i32, 'i');
    }
    pub fn uint32(self: *Reader) DecodeError!u32 {
        return self.int(u32, 'u');
    }
    pub fn int64(self: *Reader) DecodeError!i64 {
        return self.int(i64, 'x');
    }
    pub fn uint64(self: *Reader) DecodeError!u64 {
        return self.int(u64, 't');
    }
    pub fn double(self: *Reader) DecodeError!f64 {
        return @bitCast(try self.int(u64, 'd'));
    }
    pub fn unixFd(self: *Reader) DecodeError!u32 {
        return self.int(u32, 'h');
    }

    fn rawString(self: *Reader) DecodeError![]const u8 {
        const len = try self.rawInt(u32);
        const s = try self.need(len);
        if ((try self.need(1))[0] != 0 or !validString(s)) return error.BadString;
        return s;
    }

    fn rawSignature(self: *Reader) DecodeError![]const u8 {
        const len = (try self.need(1))[0];
        const s = try self.need(len);
        if ((try self.need(1))[0] != 0) return error.BadSignature;
        try validateSignature(s);
        return s;
    }

    pub fn string(self: *Reader) DecodeError![]const u8 {
        try self.take('s');
        return self.rawString();
    }

    pub fn objectPath(self: *Reader) DecodeError![]const u8 {
        try self.take('o');
        const p = try self.rawString();
        if (!isObjectPath(p)) return error.BadObjectPath;
        return p;
    }

    pub fn signature(self: *Reader) DecodeError![]const u8 {
        try self.take('g');
        return self.rawSignature();
    }

    /// An `ay` as one slice.
    pub fn byteArray(self: *Reader) DecodeError![]const u8 {
        if (self.peek() != 'a' or self.sig_pos + 1 >= self.sig.len or self.sig[self.sig_pos + 1] != 'y') return error.SignatureMismatch;
        self.sig_pos += 2;
        const len = try self.rawInt(u32);
        if (len > max_array_size) return error.ArrayTooLong;
        return self.need(len);
    }

    fn child(self: *const Reader, sig: []const u8) DecodeError!Reader {
        if (self.depth + 1 > max_depth) return error.TooDeep;
        return .{ .data = self.data, .pos = self.pos, .end = self.end, .sig = sig, .depth = self.depth + 1, .big = self.big };
    }

    /// Finish a child whose length is not encoded: walk it once to find its
    /// end (validating it), then move this reader past it.
    fn seal(self: *Reader, c: *Reader) DecodeError!void {
        var probe = c.*;
        try probe.skipAll();
        c.end = probe.pos;
        self.pos = probe.pos;
    }

    pub fn array(self: *Reader) DecodeError!Reader {
        try self.take('a');
        const elem = self.sig[self.sig_pos..][0..spanOf(self.sig, self.sig_pos)];
        self.sig_pos += elem.len;
        const len = try self.rawInt(u32);
        if (len > max_array_size) return error.ArrayTooLong;
        try self.alignTo(alignment(elem[0]));
        if (len > self.end - self.pos) return error.Truncated;
        var c = try self.child(elem);
        c.end = self.pos + len;
        c.repeat = true;
        self.pos += len;
        return c;
    }

    fn open(self: *Reader, code: u8) DecodeError!Reader {
        try self.take(code);
        const start = self.sig_pos - 1;
        const n = spanOf(self.sig, start);
        self.sig_pos = start + n;
        try self.alignTo(8);
        var c = try self.child(self.sig[start + 1 ..][0 .. n - 2]);
        try self.seal(&c);
        return c;
    }

    pub fn structure(self: *Reader) DecodeError!Reader {
        return self.open('(');
    }

    pub fn dictEntry(self: *Reader) DecodeError!Reader {
        return self.open('{');
    }

    /// A variant's contents; `sig` of the result is the contained type.
    pub fn variant(self: *Reader) DecodeError!Reader {
        try self.take('v');
        const sig = try self.rawSignature();
        if (!isSingleType(sig)) return error.BadSignature;
        var c = try self.child(sig);
        try self.seal(&c);
        return c;
    }

    /// Skip one complete value. Array contents are skipped by length and
    /// validated only when read.
    pub fn skip(self: *Reader) DecodeError!void {
        switch (self.peek() orelse return error.SignatureMismatch) {
            'y' => _ = try self.byte(),
            'b' => _ = try self.boolean(),
            'n', 'q' => _ = try self.int(u16, self.sig[self.sig_pos]),
            'i', 'u', 'h' => _ = try self.int(u32, self.sig[self.sig_pos]),
            'x', 't', 'd' => _ = try self.int(u64, self.sig[self.sig_pos]),
            's' => _ = try self.string(),
            'o' => _ = try self.objectPath(),
            'g' => _ = try self.signature(),
            'a' => _ = try self.array(),
            '(' => _ = try self.structure(),
            '{' => _ = try self.dictEntry(),
            'v' => _ = try self.variant(),
            else => return error.BadSignature,
        }
    }

    pub fn skipAll(self: *Reader) DecodeError!void {
        while (self.peek() != null) try self.skip();
    }

    /// Read a value of a type `signatureOf` understands, except slices.
    /// Strings are borrowed from the message.
    pub fn read(self: *Reader, comptime T: type) DecodeError!T {
        if (T == u8) return self.byte();
        if (T == bool) return self.boolean();
        if (T == i16) return self.int16();
        if (T == u16) return self.uint16();
        if (T == i32) return self.int32();
        if (T == u32) return self.uint32();
        if (T == i64) return self.int64();
        if (T == u64) return self.uint64();
        if (T == f64) return self.double();
        if (T == []const u8) return self.string();
        if (T == ObjectPath) return .{ .path = try self.objectPath() };
        if (T == Signature) return .{ .sig = try self.signature() };
        if (T == UnixFd) return .{ .index = try self.unixFd() };
        if (T == Bytes) return .{ .data = try self.byteArray() };
        const s = @typeInfo(T).@"struct";
        if (@hasDecl(T, "dbus_variant")) {
            var v = try self.variant();
            if (!std.mem.eql(u8, v.sig, comptime signatureOf(T.dbus_variant))) return error.SignatureMismatch;
            return .{ .value = try v.read(T.dbus_variant) };
        }
        var c = if (@hasDecl(T, "dbus_dict_entry")) try self.dictEntry() else try self.structure();
        var out: T = undefined;
        inline for (s.field_names, s.field_types) |name, ft| @field(out, name) = try c.read(ft);
        return out;
    }

    /// Read every top-level argument into the fields of a tuple or struct.
    pub fn readArgs(self: *Reader, comptime T: type) DecodeError!T {
        var out: T = undefined;
        const s = @typeInfo(T).@"struct";
        inline for (s.field_names, s.field_types) |name, ft| @field(out, name) = try self.read(ft);
        return out;
    }
};

// ---- messages ------------------------------------------------------------

pub const Kind = enum(u8) { method_call = 1, method_return = 2, error_reply = 3, signal = 4, _ };

pub const Flags = packed struct(u8) {
    no_reply_expected: bool = false,
    no_auto_start: bool = false,
    allow_interactive_authorization: bool = false,
    _pad: u5 = 0,
};

const Field = enum(u8) { path = 1, interface, member, error_name, reply_serial, destination, sender, signature, unix_fds, _ };

/// A received message. Every slice points into the connection's buffers.
pub const Message = struct {
    kind: Kind,
    flags: Flags = .{},
    serial: u32,
    reply_serial: u32 = 0,
    path: ?[]const u8 = null,
    interface: ?[]const u8 = null,
    member: ?[]const u8 = null,
    error_name: ?[]const u8 = null,
    destination: ?[]const u8 = null,
    sender: ?[]const u8 = null,
    signature: []const u8 = "",
    unix_fds: u32 = 0,
    /// Descriptors that came along, `unix_fds` of them. Closed when the
    /// message ends; `takeFd` keeps one.
    fds: []sys.fd_t = &.{},
    body: []const u8 = "",
    big_endian: bool = false,

    pub fn reader(self: *const Message) Reader {
        return .{ .data = self.body, .end = self.body.len, .sig = self.signature, .big = self.big_endian };
    }

    /// Take ownership of the descriptor a `UnixFd` refers to.
    pub fn takeFd(self: *const Message, h: UnixFd) ?sys.fd_t {
        if (h.index >= self.fds.len or self.fds[h.index] < 0) return null;
        defer self.fds[h.index] = -1;
        return self.fds[h.index];
    }

    pub fn isReplyTo(self: *const Message, serial: u32) bool {
        return (self.kind == .method_return or self.kind == .error_reply) and self.reply_serial == serial;
    }

    pub fn isSignal(self: *const Message, interface: []const u8, member: []const u8) bool {
        return self.kind == .signal and eqlOpt(self.interface, interface) and eqlOpt(self.member, member);
    }

    /// A method call to `member`; a call without an interface matches any.
    pub fn isCall(self: *const Message, interface: []const u8, member: []const u8) bool {
        return self.kind == .method_call and eqlOpt(self.member, member) and
            (self.interface == null or std.mem.eql(u8, self.interface.?, interface));
    }

    /// The text of an error reply, when it carries one.
    pub fn errorText(self: *const Message) ?[]const u8 {
        var r = self.reader();
        if (self.kind != .error_reply or r.peek() != 's') return null;
        return r.string() catch null;
    }
};

fn eqlOpt(a: ?[]const u8, b: []const u8) bool {
    return if (a) |s| std.mem.eql(u8, s, b) else false;
}

fn readU32(b: *const [4]u8, big: bool) u32 {
    return std.mem.readInt(u32, b, if (big) .big else .little);
}

fn alignUp(n: usize, a: usize) usize {
    return (n + a - 1) & ~(a - 1);
}

/// Total length of the message that starts `bytes`, or null with fewer than
/// 16 bytes. Rejects headers that cannot start a valid message.
pub fn frameLength(bytes: []const u8, limit: usize) DecodeError!?usize {
    if (bytes.len < 16) return null;
    const big = switch (bytes[0]) {
        'l' => false,
        'B' => true,
        else => return error.BadHeader,
    };
    if (bytes[3] != 1) return error.BadHeader;
    const body_len: usize = readU32(bytes[4..8], big);
    const fields_len: usize = readU32(bytes[12..16], big);
    if (fields_len > max_array_size or body_len > max_message_size) return error.BadHeader;
    const total = alignUp(16 + fields_len, 8) + body_len;
    if (total > @min(limit, max_message_size)) return error.BadHeader;
    return total;
}

/// Parse exactly one message. Unknown header fields are skipped.
pub fn parseMessage(bytes: []const u8) DecodeError!Message {
    const total = (try frameLength(bytes, max_message_size)) orelse return error.Truncated;
    if (total != bytes.len) return error.BadHeader;
    const big = bytes[0] == 'B';
    const serial = readU32(bytes[8..12], big);
    if (serial == 0) return error.BadHeader;
    var m: Message = .{
        .kind = @fromBackingInt(@intCast(bytes[1])),
        .flags = @bitCast(bytes[2]),
        .serial = serial,
        .big_endian = big,
    };
    const fields_end = 16 + readU32(bytes[12..16], big);
    var hr: Reader = .{ .data = bytes[0..fields_end], .pos = 12, .end = fields_end, .sig = "a(yv)", .big = big };
    var fields = try hr.array();
    var have_sig = false;
    while (fields.more()) {
        var f = try fields.structure();
        const code: Field = @fromBackingInt(@intCast(try f.byte()));
        var v = try f.variant();
        const want: u8 = switch (code) {
            .path => 'o',
            .interface, .member, .error_name, .destination, .sender => 's',
            .reply_serial, .unix_fds => 'u',
            .signature => 'g',
            _ => continue,
        };
        if (v.sig.len != 1 or v.sig[0] != want) return error.BadHeader;
        switch (code) {
            .path => m.path = try v.objectPath(),
            .interface => m.interface = try v.string(),
            .member => m.member = try v.string(),
            .error_name => m.error_name = try v.string(),
            .destination => m.destination = try v.string(),
            .sender => m.sender = try v.string(),
            .reply_serial => m.reply_serial = try v.uint32(),
            .unix_fds => m.unix_fds = try v.uint32(),
            .signature => {
                m.signature = try v.signature();
                have_sig = true;
            },
            _ => unreachable,
        }
    }
    const body_start = alignUp(fields_end, 8);
    for (bytes[fields_end..body_start]) |b| if (b != 0) return error.BadPadding;
    m.body = bytes[body_start..];
    if (m.body.len > 0 and !have_sig) return error.BadHeader;
    switch (m.kind) {
        .method_call => if (m.path == null or m.member == null) return error.BadHeader,
        .signal => if (m.path == null or m.interface == null or m.member == null) return error.BadHeader,
        .error_reply => if (m.error_name == null or m.reply_serial == 0) return error.BadHeader,
        .method_return => if (m.reply_serial == 0) return error.BadHeader,
        _ => {},
    }
    return m;
}

/// What to send; the body comes from `Connection.writer()`.
pub const Header = struct {
    kind: Kind = .method_call,
    flags: Flags = .{},
    destination: ?[]const u8 = null,
    path: ?[]const u8 = null,
    interface: ?[]const u8 = null,
    member: ?[]const u8 = null,
    error_name: ?[]const u8 = null,
    reply_serial: u32 = 0,
    /// Set by `Connection.sendFds`.
    unix_fds: u32 = 0,
};

pub fn methodCall(destination: ?[]const u8, path: []const u8, interface: ?[]const u8, member: []const u8) Header {
    return .{ .destination = destination, .path = path, .interface = interface, .member = member };
}

pub fn signal(path: []const u8, interface: []const u8, member: []const u8) Header {
    return .{ .kind = .signal, .path = path, .interface = interface, .member = member };
}

pub fn methodReturn(call: *const Message) Header {
    return .{ .kind = .method_return, .destination = call.sender, .reply_serial = call.serial };
}

pub fn errorReturn(call: *const Message, name: []const u8) Header {
    return .{ .kind = .error_reply, .destination = call.sender, .reply_serial = call.serial, .error_name = name };
}

fn checkHeader(h: Header) EncodeError!void {
    if (h.path) |p| if (!isObjectPath(p)) return error.BadObjectPath;
    if (h.interface) |s| if (!isInterfaceName(s)) return error.BadName;
    if (h.member) |s| if (!isMemberName(s)) return error.BadName;
    if (h.error_name) |s| if (!isInterfaceName(s)) return error.BadName;
    if (h.destination) |s| if (!isBusName(s)) return error.BadName;
    const ok = switch (h.kind) {
        .method_call => h.path != null and h.member != null,
        .signal => h.path != null and h.interface != null and h.member != null,
        .error_reply => h.error_name != null and h.reply_serial != 0,
        .method_return => h.reply_serial != 0,
        _ => false,
    };
    if (!ok) return error.BadName;
}

/// Append one little-endian message to `out`.
pub fn encodeMessage(gpa: std.mem.Allocator, out: *std.ArrayList(u8), h: Header, serial: u32, sig: []const u8, body: []const u8, limit: usize) EncodeError!void {
    try checkHeader(h);
    if (body.len > max_message_size) return error.MessageTooLarge;
    const start = out.items.len;
    var w: Writer = .{ .gpa = gpa, .buf = out.*, .base = start };
    errdefer {
        w.buf.shrinkRetainingCapacity(start);
        out.* = w.buf;
    }
    try w.byte('l');
    try w.byte(@backingInt(h.kind));
    try w.byte(@bitCast(h.flags));
    try w.byte(1);
    try w.uint32(@intCast(body.len));
    try w.uint32(serial);
    try w.beginArray("(yv)");
    inline for (.{ .{ "path", Field.path, "o" }, .{ "interface", Field.interface, "s" }, .{ "member", Field.member, "s" }, .{ "error_name", Field.error_name, "s" }, .{ "destination", Field.destination, "s" } }) |spec| {
        if (@field(h, spec[0])) |v| {
            try w.beginStruct();
            try w.byte(@backingInt(spec[1]));
            try w.beginVariant(spec[2]);
            if (spec[2][0] == 'o') try w.objectPath(v) else try w.string(v);
            try w.endVariant();
            try w.endStruct();
        }
    }
    if (h.reply_serial != 0) {
        try w.put(.{ @backingInt(Field.reply_serial), Variant(u32){ .value = h.reply_serial } });
    }
    if (h.unix_fds != 0) try w.put(.{ @backingInt(Field.unix_fds), Variant(u32){ .value = h.unix_fds } });
    if (sig.len > 0) try w.put(.{ @backingInt(Field.signature), Variant(Signature){ .value = .{ .sig = sig } } });
    try w.endArray();
    try w.pad(8);
    if (w.buf.items.len - start + body.len > @min(limit, max_message_size)) return error.MessageTooLarge;
    try w.buf.appendSlice(gpa, body);
    out.* = w.buf;
}

// ---- match rules ---------------------------------------------------------

/// A signal subscription for `Connection.addMatch`.
pub const Match = struct {
    kind: ?Kind = .signal,
    sender: ?[]const u8 = null,
    interface: ?[]const u8 = null,
    member: ?[]const u8 = null,
    path: ?[]const u8 = null,
    path_namespace: ?[]const u8 = null,
    destination: ?[]const u8 = null,
    arg0: ?[]const u8 = null,
    arg0namespace: ?[]const u8 = null,

    /// The rule text, e.g. `type='signal',interface='a.b',member='C'`.
    pub fn format(self: Match, buf: []u8) error{NoSpaceLeft}![]const u8 {
        var n: usize = 0;
        if (self.kind) |k| try appendRule(buf, &n, "type", switch (k) {
            .method_call => "method_call",
            .method_return => "method_return",
            .error_reply => "error",
            .signal => "signal",
            _ => return error.NoSpaceLeft,
        });
        inline for (.{ "sender", "interface", "member", "path", "path_namespace", "destination", "arg0", "arg0namespace" }) |key| {
            if (@field(self, key)) |v| try appendRule(buf, &n, key, v);
        }
        return buf[0..n];
    }
};

fn appendRule(buf: []u8, n: *usize, key: []const u8, value: []const u8) error{NoSpaceLeft}!void {
    const put = struct {
        fn f(b: []u8, i: *usize, s: []const u8) error{NoSpaceLeft}!void {
            if (b.len - i.* < s.len) return error.NoSpaceLeft;
            @memcpy(b[i.*..][0..s.len], s);
            i.* += s.len;
        }
    }.f;
    if (n.* > 0) try put(buf, n, ",");
    try put(buf, n, key);
    try put(buf, n, "='");
    for (value) |c| try put(buf, n, if (c == '\'') "'\\''" else &[1]u8{c});
    try put(buf, n, "'");
}

// ---- connection ----------------------------------------------------------

pub const Options = struct {
    /// Bound on connecting, authenticating and the `Hello` round trip.
    timeout_ns: u64 = 2 * std.time.ns_per_s,
    /// Largest message accepted or sent.
    max_message_size: usize = 32 << 20,
};

pub const RequestNameFlags = packed struct(u32) {
    allow_replacement: bool = false,
    replace_existing: bool = false,
    do_not_queue: bool = false,
    _pad: u29 = 0,
};

pub const RequestNameReply = enum(u32) { primary_owner = 1, in_queue = 2, exists = 3, already_owner = 4, _ };

const bus_name = "org.freedesktop.DBus";
const bus_path = "/org/freedesktop/DBus";

fn busCall(member: []const u8) Header {
    return methodCall(bus_name, bus_path, bus_name, member);
}

extern "c" fn socket(domain: c_uint, sock_type: c_uint, protocol: c_uint) c_int;
extern "c" fn recvmsg(sock: c_int, msg: *std.c.msghdr, flags: c_int) isize;
extern "c" fn dup(fd: sys.fd_t) sys.fd_t;
extern "c" fn socketpair(domain: c_uint, sock_type: c_uint, protocol: c_uint, sv: *[2]sys.fd_t) c_int;

/// Most descriptors one message may carry (the kernel's SCM_MAX_FD).
pub const max_fds = 253;
const cmsg_data = std.mem.alignForward(usize, @sizeOf(std.c.cmsghdr), @alignOf(usize));
const FdControl = extern struct {
    bytes: [cmsg_data + max_fds * @sizeOf(sys.fd_t) + @sizeOf(usize)]u8 align(@alignOf(usize)) = undefined,
};

/// Descriptors queued with the output byte their message starts at.
const OutFds = struct { at: usize, fds: []sys.fd_t };

fn closeAll(fds: []const sys.fd_t) void {
    for (fds) |f| if (f >= 0) sys.closeFd(f);
}

pub const Connection = struct {
    gpa: std.mem.Allocator,
    sock: sys.fd_t,
    in: std.ArrayList(u8) = .empty,
    in_start: usize = 0,
    out: std.ArrayList(u8) = .empty,
    out_start: usize = 0,
    /// Messages that arrived while `waitReply` waited, kept for `dispatch`.
    backlog: std.ArrayList(u8) = .empty,
    backlog_pos: usize = 0,
    /// Descriptors received but not yet claimed by a message, in order.
    in_fds: std.ArrayList(sys.fd_t) = .empty,
    backlog_fds: std.ArrayList(sys.fd_t) = .empty,
    /// Those of the message handed out last.
    message_fds: std.ArrayList(sys.fd_t) = .empty,
    out_fds: std.ArrayList(OutFds) = .empty,
    /// Both sides agreed to pass descriptors.
    passes_fds: bool = false,
    body: Writer,
    serial: u32 = 0,
    authed: bool = true,
    max_message: usize,
    name_buf: [max_name_len]u8 = undefined,
    name_len: usize = 0,

    /// The session bus from `DBUS_SESSION_BUS_ADDRESS`, else
    /// `$XDG_RUNTIME_DIR/bus`.
    pub fn session(gpa: std.mem.Allocator, options: Options) Error!Connection {
        if (sys.env("DBUS_SESSION_BUS_ADDRESS")) |a| return open(gpa, a, options);
        const dir = sys.env("XDG_RUNTIME_DIR") orelse return error.NoBus;
        var buf: [160]u8 = undefined;
        const a = std.fmt.bufPrint(&buf, "unix:path={s}/bus", .{dir}) catch return error.NoBus;
        return open(gpa, a, options);
    }

    /// The system bus from `DBUS_SYSTEM_BUS_ADDRESS`, else the standard socket.
    pub fn system(gpa: std.mem.Allocator, options: Options) Error!Connection {
        return open(gpa, sys.env("DBUS_SYSTEM_BUS_ADDRESS") orelse "unix:path=/run/dbus/system_bus_socket;unix:path=/var/run/dbus/system_bus_socket", options);
    }

    /// Connect to the first reachable entry of a D-Bus address list,
    /// authenticate and say `Hello`.
    pub fn open(gpa: std.mem.Allocator, address: []const u8, options: Options) Error!Connection {
        var last: Error = error.NoBus;
        var it = std.mem.splitScalar(u8, address, ';');
        while (it.next()) |entry| {
            var target: UnixTarget = undefined;
            if (!parseUnixAddress(entry, &target)) continue;
            // The uid form is the classic one; the empty form lets the bus use
            // the socket's credentials, which works across user namespaces.
            for ([_]bool{ true, false }) |with_uid| {
                if (attempt(gpa, &target, options, with_uid)) |c| return c else |err| last = err;
                if (last != error.AuthFailed and last != error.Disconnected) break;
            }
        }
        return last;
    }

    fn attempt(gpa: std.mem.Allocator, target: *const UnixTarget, options: Options, with_uid: bool) Error!Connection {
        var c = fromSocket(gpa, try target.connect(), options);
        errdefer c.deinit();
        c.authed = false;
        try c.handshake(sys.nowNs() + options.timeout_ns, with_uid);
        return c;
    }

    /// Wrap an already authenticated stream socket (peer-to-peer D-Bus, or a
    /// socket handed over by a launcher). Takes ownership of `fd`.
    pub fn fromSocket(gpa: std.mem.Allocator, fd_: sys.fd_t, options: Options) Connection {
        sys.setNonBlocking(fd_);
        return .{ .gpa = gpa, .sock = fd_, .body = .init(gpa), .max_message = options.max_message_size, .passes_fds = true };
    }

    /// Two connected peer-to-peer ends, for tests and in-process services.
    pub fn pair(gpa: std.mem.Allocator, options: Options) Error![2]Connection {
        var fds: [2]sys.fd_t = undefined;
        if (socketpair(std.c.AF.UNIX, std.c.SOCK.STREAM | std.c.SOCK.CLOEXEC, 0, &fds) != 0) return error.ConnectFailed;
        return .{ fromSocket(gpa, fds[0], options), fromSocket(gpa, fds[1], options) };
    }

    pub fn deinit(self: *Connection) void {
        sys.closeFd(self.sock);
        self.in.deinit(self.gpa);
        self.out.deinit(self.gpa);
        self.backlog.deinit(self.gpa);
        for ([_]*std.ArrayList(sys.fd_t){ &self.in_fds, &self.backlog_fds, &self.message_fds }) |l| {
            closeAll(l.items);
            l.deinit(self.gpa);
        }
        for (self.out_fds.items) |o| self.freeOutFds(o);
        self.out_fds.deinit(self.gpa);
        self.body.deinit();
        self.* = undefined;
    }

    pub fn fd(self: *const Connection) sys.fd_t {
        return self.sock;
    }

    /// Our unique bus name (`:1.42`), empty on a peer-to-peer connection.
    pub fn uniqueName(self: *const Connection) []const u8 {
        return self.name_buf[0..self.name_len];
    }

    fn handshake(self: *Connection, deadline: u64, with_uid: bool) Error!void {
        var auth_buf: [64]u8 = undefined;
        const auth = if (with_uid) blk: {
            var dec: [16]u8 = undefined;
            const uid = std.fmt.bufPrint(&dec, "{d}", .{std.c.getuid()}) catch unreachable;
            var hex: [32]u8 = undefined;
            for (uid, 0..) |ch, k| _ = std.fmt.bufPrint(hex[k * 2 ..][0..2], "{x:0>2}", .{ch}) catch unreachable;
            break :blk std.fmt.bufPrint(&auth_buf, "\x00AUTH EXTERNAL {s}\r\nNEGOTIATE_UNIX_FD\r\nBEGIN\r\n", .{hex[0 .. uid.len * 2]}) catch unreachable;
        } else "\x00AUTH EXTERNAL\r\nDATA\r\nNEGOTIATE_UNIX_FD\r\nBEGIN\r\n";
        // Pipelined like sd-bus: AUTH, BEGIN and Hello leave in one write, so
        // connecting costs a single round trip.
        try self.out.appendSlice(self.gpa, auth);
        const hello = try self.send(busCall("Hello"));
        while (true) {
            const line = try self.readLine(deadline);
            if (std.mem.startsWith(u8, line, "OK ")) break;
            if (std.mem.eql(u8, line, "DATA") or std.mem.startsWith(u8, line, "DATA ")) continue;
            return error.AuthFailed;
        }
        // AGREE_UNIX_FD, or ERROR from a bus that cannot.
        self.passes_fds = std.mem.eql(u8, try self.readLine(deadline), "AGREE_UNIX_FD");
        self.authed = true;
        const answer = try self.waitReply(hello, deadline -| sys.nowNs());
        var r = answer.reader();
        if (answer.kind != .method_return) return error.AuthFailed;
        const name = try r.string();
        if (name.len > max_name_len) return error.ProtocolError;
        @memcpy(self.name_buf[0..name.len], name);
        self.name_len = name.len;
    }

    fn readLine(self: *Connection, deadline: u64) Error![]const u8 {
        while (true) {
            const pending = self.in.items[self.in_start..];
            if (std.mem.indexOf(u8, pending, "\r\n")) |i| {
                self.in_start += i + 2;
                return pending[0..i];
            }
            if (pending.len > max_auth_line) return error.ProtocolError;
            const now = sys.nowNs();
            if (now >= deadline or !try self.wait(deadline - now)) return error.Timeout;
            _ = try self.fill();
        }
    }

    fn nextSerial(self: *Connection) u32 {
        self.serial +%= 1;
        if (self.serial == 0) self.serial = 1;
        return self.serial;
    }

    /// The body of the next message. Reset after every send.
    pub fn writer(self: *Connection) *Writer {
        self.body.reset();
        return &self.body;
    }

    /// Queue a message with the body written so far and start flushing it.
    /// Returns its serial, to match the reply in `dispatch`.
    pub fn send(self: *Connection, header: Header) Error!u32 {
        defer self.body.reset();
        if (self.body.depth != 0) return error.Unbalanced;
        if (self.out.items.len - self.out_start > max_output) return error.OutputFull;
        const serial = self.nextSerial();
        try encodeMessage(self.gpa, &self.out, header, serial, self.body.signature(), self.body.bytes(), self.max_message);
        _ = try self.flush();
        return serial;
    }

    /// `send` with file descriptors, which `UnixFd` values in the body index.
    /// They are duplicated: the caller keeps its own.
    pub fn sendFds(self: *Connection, header: Header, fds: []const sys.fd_t) Error!u32 {
        if (fds.len == 0) return self.send(header);
        errdefer self.body.reset();
        if (!self.passes_fds) return error.NoFdPassing;
        if (fds.len > max_fds) return error.MessageTooLarge;
        const own = try self.gpa.alloc(sys.fd_t, fds.len);
        @memset(own, -1);
        const entry: OutFds = .{ .at = self.out.items.len, .fds = own };
        errdefer self.freeOutFds(entry);
        for (own, fds) |*o, f| {
            o.* = dup(f);
            if (o.* < 0) return error.OutOfMemory;
        }
        try self.out_fds.append(self.gpa, entry);
        errdefer _ = self.out_fds.pop();
        if (self.body.depth != 0) return error.Unbalanced;
        var h = header;
        h.unix_fds = @intCast(fds.len);
        const serial = self.nextSerial();
        try encodeMessage(self.gpa, &self.out, h, serial, self.body.signature(), self.body.bytes(), self.max_message);
        self.body.reset();
        // The message is queued with its descriptors: a failed write is the
        // connection's end, reported by the next call.
        _ = self.flush() catch {};
        return serial;
    }

    fn freeOutFds(self: *Connection, o: OutFds) void {
        closeAll(o.fds);
        self.gpa.free(o.fds);
    }

    pub fn sendArgs(self: *Connection, header: Header, args: anytype) Error!u32 {
        try self.writer().args(args);
        return self.send(header);
    }

    /// Send a method call and wait up to `timeout_ns` for its reply (a
    /// method return or an error reply).
    pub fn call(self: *Connection, header: Header, timeout_ns: u64) Error!Message {
        const serial = try self.send(header);
        return self.waitReply(serial, timeout_ns);
    }

    pub fn callArgs(self: *Connection, header: Header, args: anytype, timeout_ns: u64) Error!Message {
        try self.writer().args(args);
        return self.call(header, timeout_ns);
    }

    /// Wait for the reply to `serial`. Other messages are kept for `dispatch`.
    pub fn waitReply(self: *Connection, serial: u32, timeout_ns: u64) Error!Message {
        const deadline = sys.nowNs() +| timeout_ns;
        self.releaseBacklog();
        while (true) {
            while (try self.frame()) |raw| {
                var m = (try self.parseIncoming(raw)) orelse continue;
                if (m.isReplyTo(serial)) {
                    try self.claimFds(&m, &self.in_fds);
                    return m;
                }
                try self.backlog.appendSlice(self.gpa, raw);
                if (m.unix_fds > self.in_fds.items.len) return error.ProtocolError;
                const moved = self.in_fds.items[0..m.unix_fds];
                try self.backlog_fds.appendSlice(self.gpa, moved);
                self.in_fds.replaceRange(self.gpa, 0, moved.len, &.{}) catch unreachable;
            }
            const now = sys.nowNs();
            if (now >= deadline or !try self.wait(deadline - now)) return error.Timeout;
            _ = try self.fill();
        }
    }

    /// Next complete incoming message, reading what the socket has without
    /// blocking; null when none is complete yet. Malformed messages and
    /// unknown message types are skipped.
    pub fn dispatch(self: *Connection) Error!?Message {
        self.dropMessageFds();
        while (self.backlog_pos < self.backlog.items.len) {
            const rest = self.backlog.items[self.backlog_pos..];
            const len = (frameLength(rest, max_message_size) catch unreachable).?;
            self.backlog_pos += len;
            if (try self.receive(rest[0..len], &self.backlog_fds)) |m| return m;
        }
        self.releaseBacklog();
        _ = try self.flush();
        while (true) {
            while (try self.frame()) |raw| if (try self.receive(raw, &self.in_fds)) |m| return m;
            if (!try self.fill()) return null;
        }
    }

    /// Parse a message and hand it its descriptors. Null for unknown types.
    fn receive(self: *Connection, raw: []const u8, from: *std.ArrayList(sys.fd_t)) Error!?Message {
        var m = (try self.parseIncoming(raw)) orelse return null;
        try self.claimFds(&m, from);
        return switch (m.kind) {
            .method_call, .method_return, .error_reply, .signal => m,
            _ => null,
        };
    }

    /// Null for a malformed message, which is skipped, unless descriptors are
    /// waiting: then it is unknown whose they are.
    fn parseIncoming(self: *const Connection, raw: []const u8) Error!?Message {
        return parseMessage(raw) catch if (self.in_fds.items.len > 0) error.ProtocolError else null;
    }

    fn dropMessageFds(self: *Connection) void {
        closeAll(self.message_fds.items);
        self.message_fds.clearRetainingCapacity();
    }

    fn claimFds(self: *Connection, m: *Message, from: *std.ArrayList(sys.fd_t)) Error!void {
        self.dropMessageFds();
        if (m.unix_fds == 0) return;
        if (m.unix_fds > from.items.len) return error.ProtocolError;
        try self.message_fds.appendSlice(self.gpa, from.items[0..m.unix_fds]);
        from.replaceRange(self.gpa, 0, m.unix_fds, &.{}) catch unreachable;
        m.fds = self.message_fds.items;
    }

    fn releaseBacklog(self: *Connection) void {
        if (self.backlog_pos < self.backlog.items.len) return;
        self.backlog.clearRetainingCapacity();
        self.backlog_pos = 0;
    }

    /// The next complete raw message in the input buffer.
    fn frame(self: *Connection) Error!?[]const u8 {
        const pending = self.in.items[self.in_start..];
        const len = (frameLength(pending, self.max_message) catch return error.ProtocolError) orelse return null;
        if (pending.len < len) return null;
        self.in_start += len;
        return pending[0..len];
    }

    /// Read what is available. False when nothing was (would block).
    fn fill(self: *Connection) Error!bool {
        if (self.in_start > 0) {
            const rest = self.in.items.len - self.in_start;
            std.mem.copyForwards(u8, self.in.items[0..rest], self.in.items[self.in_start..]);
            self.in.shrinkRetainingCapacity(rest);
            self.in_start = 0;
        }
        var want: usize = 16 * 1024;
        if (self.authed) if (frameLength(self.in.items, self.max_message) catch return error.ProtocolError) |len| {
            want = @max(want, len -| self.in.items.len);
        };
        try self.in.ensureUnusedCapacity(self.gpa, want);
        while (true) {
            const space = self.in.unusedCapacitySlice();
            var control: FdControl = .{};
            var iov = [1]std.c.iovec{.{ .base = space.ptr, .len = space.len }};
            var msg: std.c.msghdr = std.mem.zeroes(std.c.msghdr);
            msg.iov = &iov;
            msg.iovlen = 1;
            msg.control = &control.bytes;
            msg.controllen = control.bytes.len;
            const n = recvmsg(self.sock, &msg, std.c.MSG.DONTWAIT | std.c.MSG.CMSG_CLOEXEC);
            if (n >= 0) try self.collectFds(control.bytes[0..@intCast(msg.controllen)]);
            if (n > 0) {
                if (msg.flags & std.c.MSG.CTRUNC != 0) return error.ProtocolError;
                self.in.items.len += @intCast(n);
                return true;
            }
            if (n == 0) return error.Disconnected;
            const e = std.c._errno().*;
            if (e == @backingInt(std.c.E.INTR)) continue;
            if (e == @backingInt(std.c.E.AGAIN)) return false;
            return error.Disconnected;
        }
    }

    /// Queue the descriptors in received control data.
    fn collectFds(self: *Connection, control: []const u8) Error!void {
        var rest = control;
        while (rest.len >= cmsg_data) {
            const h = std.mem.bytesToValue(std.c.cmsghdr, rest[0..@sizeOf(std.c.cmsghdr)]);
            const len: usize = @intCast(h.len);
            if (len < cmsg_data or len > rest.len) return;
            if (h.level == std.c.SOL.SOCKET and h.type == std.c.SCM.RIGHTS) {
                var failed = false;
                var data = rest[cmsg_data..len];
                while (data.len >= @sizeOf(sys.fd_t)) : (data = data[@sizeOf(sys.fd_t)..]) {
                    const f = std.mem.bytesToValue(sys.fd_t, data[0..@sizeOf(sys.fd_t)]);
                    self.in_fds.append(self.gpa, f) catch {
                        sys.closeFd(f);
                        failed = true;
                    };
                }
                if (failed) return error.OutOfMemory;
            }
            rest = rest[@min(rest.len, std.mem.alignForward(usize, len, @alignOf(usize)))..];
        }
    }

    /// Send with descriptors attached to the first byte.
    fn sendWithFds(self: *Connection, bytes: []const u8, fds: []const sys.fd_t) isize {
        var control: FdControl = .{};
        const len = cmsg_data + fds.len * @sizeOf(sys.fd_t);
        @memset(control.bytes[0..std.mem.alignForward(usize, len, @alignOf(usize))], 0);
        var h = std.mem.zeroes(std.c.cmsghdr);
        h.len = @intCast(len);
        h.level = std.c.SOL.SOCKET;
        h.type = std.c.SCM.RIGHTS;
        @memcpy(control.bytes[0..@sizeOf(std.c.cmsghdr)], std.mem.asBytes(&h));
        @memcpy(control.bytes[cmsg_data..len], std.mem.sliceAsBytes(fds));
        var iov = [1]std.c.iovec_const{.{ .base = bytes.ptr, .len = bytes.len }};
        var msg = std.mem.zeroes(std.c.msghdr_const);
        msg.iov = &iov;
        msg.iovlen = 1;
        msg.control = &control.bytes;
        msg.controllen = @intCast(std.mem.alignForward(usize, len, @alignOf(usize)));
        return std.c.sendmsg(self.sock, &msg, std.c.MSG.DONTWAIT | std.c.MSG.NOSIGNAL);
    }

    pub fn wantsWrite(self: *const Connection) bool {
        return self.out_start < self.out.items.len;
    }

    /// Write queued output without blocking. True when all of it went out.
    pub fn flush(self: *Connection) Error!bool {
        while (self.out_start < self.out.items.len) {
            // A message with descriptors starts its own write.
            const next: ?OutFds = if (self.out_fds.items.len > 0) self.out_fds.items[0] else null;
            const with_fds = if (next) |o| o.at == self.out_start else false;
            const end = if (with_fds)
                (if (self.out_fds.items.len > 1) self.out_fds.items[1].at else self.out.items.len)
            else if (next) |o| o.at else self.out.items.len;
            const rest = self.out.items[self.out_start..end];
            const n = if (with_fds)
                self.sendWithFds(rest, next.?.fds)
            else
                std.c.send(self.sock, rest.ptr, rest.len, std.c.MSG.DONTWAIT | std.c.MSG.NOSIGNAL);
            if (n > 0) {
                if (with_fds) self.freeOutFds(self.out_fds.orderedRemove(0));
                self.out_start += @intCast(n);
                continue;
            }
            const e = std.c._errno().*;
            if (n < 0 and e == @backingInt(std.c.E.INTR)) continue;
            if (n < 0 and e == @backingInt(std.c.E.AGAIN)) break;
            return error.Disconnected;
        }
        if (self.out_start == self.out.items.len) {
            self.out.clearRetainingCapacity();
            self.out_start = 0;
            return true;
        }
        if (self.out_start > self.out.items.len / 2) {
            const rest = self.out.items.len - self.out_start;
            std.mem.copyForwards(u8, self.out.items[0..rest], self.out.items[self.out_start..]);
            self.out.shrinkRetainingCapacity(rest);
            for (self.out_fds.items) |*o| o.at -= self.out_start;
            self.out_start = 0;
        }
        return false;
    }

    /// Sleep until the socket is readable (true) or `timeout_ns` passes
    /// (false), writing queued output as the socket accepts it.
    pub fn wait(self: *Connection, timeout_ns: u64) Error!bool {
        const deadline = sys.nowNs() +| timeout_ns;
        while (true) {
            var p = [1]sys.pollfd{.{ .fd = self.sock, .events = @as(i16, sys.POLL.IN) | @as(i16, if (self.wantsWrite()) sys.POLL.OUT else 0), .revents = 0 }};
            const now = sys.nowNs();
            if (sys.pollFds(&p, deadline -| now) == 0) {
                if (sys.nowNs() >= deadline) return false;
                continue;
            }
            if (p[0].revents & sys.POLL.OUT != 0) _ = try self.flush();
            if (sys.readable(p[0])) return true;
        }
    }

    /// Subscribe to messages matching `m`. Fire-and-forget: the bus does not
    /// reply, and orders the match before anything sent after it.
    pub fn addMatch(self: *Connection, m: Match) Error!void {
        return self.matchCall("AddMatch", m);
    }

    pub fn removeMatch(self: *Connection, m: Match) Error!void {
        return self.matchCall("RemoveMatch", m);
    }

    fn matchCall(self: *Connection, member: []const u8, m: Match) Error!void {
        var buf: [1024]u8 = undefined;
        const rule = m.format(&buf) catch return error.BadString;
        var h = busCall(member);
        h.flags.no_reply_expected = true;
        _ = try self.sendArgs(h, .{rule});
    }

    pub fn requestName(self: *Connection, name: []const u8, flags: RequestNameFlags, timeout_ns: u64) Error!RequestNameReply {
        if (!isBusName(name) or name[0] == ':') return error.BadName;
        const answer = try self.callArgs(busCall("RequestName"), .{ name, @as(u32, @bitCast(flags)) }, timeout_ns);
        if (answer.kind != .method_return) return error.CallFailed;
        var r = answer.reader();
        return @fromBackingInt(@intCast(try r.uint32()));
    }

    /// Answer `call` with the body written so far, unless it asked for no reply.
    pub fn reply(self: *Connection, call_msg: *const Message) Error!void {
        if (call_msg.flags.no_reply_expected) {
            self.body.reset();
            return;
        }
        _ = try self.send(methodReturn(call_msg));
    }

    pub fn replyError(self: *Connection, call_msg: *const Message, name: []const u8, text: []const u8) Error!void {
        self.body.reset();
        if (call_msg.flags.no_reply_expected) return;
        _ = try self.sendArgs(errorReturn(call_msg, name), .{text});
    }

    /// Answer `org.freedesktop.DBus.Peer` calls. True when `msg` was one.
    pub fn handlePeer(self: *Connection, msg: *const Message) Error!bool {
        if (msg.kind != .method_call or !eqlOpt(msg.interface, "org.freedesktop.DBus.Peer")) return false;
        if (eqlOpt(msg.member, "Ping")) {
            self.body.reset();
            try self.reply(msg);
        } else try self.replyError(msg, "org.freedesktop.DBus.Error.UnknownMethod", "Unknown method");
        return true;
    }
};

const UnixTarget = struct {
    path: [108]u8 = undefined,
    len: usize = 0,
    abstract: bool = false,

    fn connect(self: *const UnixTarget) Error!sys.fd_t {
        var addr: std.c.sockaddr.un = .{ .path = @splat(0) };
        const off: usize = if (self.abstract) 1 else 0;
        if (self.len + off >= addr.path.len) return error.ConnectFailed;
        @memcpy(addr.path[off..][0..self.len], self.path[0..self.len]);
        const len = @offsetOf(std.c.sockaddr.un, "path") + off + self.len + @intFromBool(!self.abstract);
        const s = socket(std.c.AF.UNIX, std.c.SOCK.STREAM | std.c.SOCK.CLOEXEC, 0);
        if (s < 0) return error.ConnectFailed;
        while (std.c.connect(s, @ptrCast(&addr), @intCast(len)) != 0) {
            if (std.c._errno().* == @backingInt(std.c.E.INTR)) continue;
            sys.closeFd(s);
            return error.ConnectFailed;
        }
        return s;
    }
};

/// Fill `out` from one `unix:` address entry. Other transports are skipped.
fn parseUnixAddress(entry: []const u8, out: *UnixTarget) bool {
    const prefix = "unix:";
    if (!std.mem.startsWith(u8, entry, prefix)) return false;
    out.* = .{};
    var found = false;
    var it = std.mem.splitScalar(u8, entry[prefix.len..], ',');
    while (it.next()) |kv| {
        const eq = std.mem.indexOfScalar(u8, kv, '=') orelse return false;
        const key = kv[0..eq];
        const value = kv[eq + 1 ..];
        if (std.mem.eql(u8, key, "path") or std.mem.eql(u8, key, "abstract")) {
            out.len = unescape(value, &out.path) orelse return false;
            out.abstract = key[0] == 'a';
            found = true;
        } else if (std.mem.eql(u8, key, "runtime") and std.mem.eql(u8, value, "yes")) {
            const dir = sys.env("XDG_RUNTIME_DIR") orelse return false;
            const p = std.fmt.bufPrint(&out.path, "{s}/bus", .{dir}) catch return false;
            out.len = p.len;
            out.abstract = false;
            found = true;
        }
    }
    return found;
}

fn unescape(s: []const u8, out: []u8) ?usize {
    var i: usize = 0;
    var n: usize = 0;
    while (i < s.len) : (n += 1) {
        if (n >= out.len) return null;
        if (s[i] == '%') {
            if (i + 3 > s.len) return null;
            out[n] = std.fmt.parseInt(u8, s[i + 1 .. i + 3], 16) catch return null;
            i += 3;
        } else {
            out[n] = s[i];
            i += 1;
        }
    }
    return n;
}

// ---- tests ---------------------------------------------------------------

const testing = std.testing;

fn repeat(comptime c: u8, comptime n: usize) *const [n]u8 {
    const a: [n]u8 = @splat(c);
    return &a;
}

fn roundTrip(comptime T: type, value: T) !void {
    var w: Writer = .init(testing.allocator);
    defer w.deinit();
    try w.put(value);
    try testing.expectEqualStrings(signatureOf(T), w.signature());
    var r = try Reader.init(w.bytes(), w.signature(), false);
    const back = try r.read(T);
    try testing.expectEqualDeep(value, back);
    try testing.expect(!r.more());
}

test "basic types round trip" {
    try roundTrip(u8, 0xab);
    try roundTrip(bool, true);
    try roundTrip(bool, false);
    try roundTrip(i16, -12345);
    try roundTrip(u16, 54321);
    try roundTrip(i32, -2_000_000_000);
    try roundTrip(u32, 4_000_000_000);
    try roundTrip(i64, -9_000_000_000_000_000_000);
    try roundTrip(u64, 18_000_000_000_000_000_000);
    try roundTrip(f64, -3.25e100);
    try roundTrip([]const u8, "héllo wörld");
    try roundTrip([]const u8, "");
    try roundTrip(ObjectPath, .{ .path = "/org/a11y/atspi/accessible/root" });
    try roundTrip(Signature, .{ .sig = "a{sv}(so)" });
    try roundTrip(UnixFd, .{ .index = 3 });
    try roundTrip(Bytes, .{ .data = "\x00\x01\x02binary" });
}

test "containers round trip" {
    const SO = struct { []const u8, ObjectPath };
    try roundTrip(struct { u8, u64, []const u8 }, .{ 1, 2, "x" });
    try roundTrip(Variant(u32), .{ .value = 7 });
    try roundTrip(Variant(Variant(struct { f64, f64, f64 })), .{ .value = .{ .value = .{ 0.1, 0.2, 0.3 } } });
    try roundTrip(struct { u8, struct { u16, struct { u8, u64 } } }, .{ 1, .{ 2, .{ 3, 4 } } });
    // Arrays need writing then element-wise reading.
    var w: Writer = .init(testing.allocator);
    defer w.deinit();
    const items = [_]SO{ .{ ":1.7", .{ .path = "/a" } }, .{ "org.a11y.Bus", .{ .path = "/b/c" } } };
    const dict = [_]DictEntry([]const u8, Variant(u32)){ .{ .key = "color-scheme", .value = .{ .value = 1 } }, .{ .key = "contrast", .value = .{ .value = 0 } } };
    try w.put(@as([]const SO, &items));
    try w.put(@as([]const DictEntry([]const u8, Variant(u32)), &dict));
    try w.put(@as([]const u64, &.{}));
    try w.put(@as([]const []const u8, &.{ "a", "bc" }));
    try testing.expectEqualStrings("a(so)a{sv}atas", w.signature());
    var r = try Reader.init(w.bytes(), w.signature(), false);
    var a = try r.array();
    for (items) |it| {
        const got = try a.read(SO);
        try testing.expectEqualStrings(it[0], got[0]);
        try testing.expectEqualStrings(it[1].path, got[1].path);
    }
    try testing.expect(!a.more());
    var d = try r.array();
    var n: usize = 0;
    while (d.more()) : (n += 1) {
        var e = try d.dictEntry();
        try testing.expectEqualStrings(dict[n].key, try e.string());
        var v = try e.variant();
        try testing.expectEqual(dict[n].value.value, try v.uint32());
    }
    try testing.expectEqual(@as(usize, 2), n);
    var empty = try r.array();
    try testing.expect(!empty.more());
    var strs = try r.array();
    try testing.expectEqualStrings("a", try strs.string());
    try testing.expectEqualStrings("bc", try strs.string());
    try testing.expect(!strs.more());
    try testing.expect(!r.more());
}

test "alignment and padding follow the specification" {
    var w: Writer = .init(testing.allocator);
    defer w.deinit();
    try w.args(.{ @as(u8, 1), @as(u64, 2), @as(u8, 3), @as(u16, 4), @as(u8, 5), @as(u32, 6) });
    try testing.expectEqualSlices(u8, &.{ 1, 0, 0, 0, 0, 0, 0, 0, 2, 0, 0, 0, 0, 0, 0, 0, 3, 0, 4, 0, 5, 0, 0, 0, 6, 0, 0, 0 }, w.bytes());
    // An empty array of 8-aligned elements still pads to its first element.
    w.reset();
    try w.byte(9);
    try w.beginArray("t");
    try w.endArray();
    try testing.expectEqualSlices(u8, &.{ 9, 0, 0, 0, 0, 0, 0, 0 }, w.bytes());
    // The array length excludes the padding before the first element.
    w.reset();
    try w.beginArray("(y)");
    try w.put(.{@as(u8, 1)});
    try w.put(.{@as(u8, 2)});
    try w.endArray();
    try testing.expectEqualSlices(u8, &.{ 9, 0, 0, 0, 0, 0, 0, 0, 1, 0, 0, 0, 0, 0, 0, 0, 2 }, w.bytes());
    var r = try Reader.init(w.bytes(), "a(y)", false);
    var a = try r.array();
    try testing.expectEqual(@as(u8, 1), (try a.read(struct { u8 }))[0]);
    try testing.expectEqual(@as(u8, 2), (try a.read(struct { u8 }))[0]);
    try testing.expect(!a.more());
}

test "writer refuses values that do not match the signature" {
    var w: Writer = .init(testing.allocator);
    defer w.deinit();
    try w.beginArray("s");
    try testing.expectError(error.SignatureMismatch, w.uint32(1));
    w.reset();
    try w.beginVariant("(su)");
    try w.beginStruct();
    try w.string("x");
    try testing.expectError(error.SignatureMismatch, w.endStruct());
    w.reset();
    try testing.expectError(error.SignatureMismatch, w.beginDictEntry());
    try testing.expectError(error.BadSignature, w.beginArray("{vs}"));
    try testing.expectError(error.BadSignature, w.beginVariant("ss"));
    try testing.expectError(error.BadString, w.string("a\x00b"));
    try testing.expectError(error.BadString, w.string("\xff"));
    try testing.expectError(error.BadObjectPath, w.objectPath("/a//b"));
    try testing.expectError(error.Unbalanced, w.endArray());
    w.reset();
    try w.beginStruct();
    try testing.expectError(error.BadSignature, w.endStruct());
}

test "signature validation" {
    for ([_][]const u8{ "", "y", "a{sv}", "a(so)", "(ddd)", "aa{s(ii)}", "v", "a{oa{sa{sv}}}" }) |s| try validateSignature(s);
    for ([_][]const u8{ "(", ")", "()", "{sv}", "a{vs}", "a{s}", "a{sss}", "a", "z", "(i", "a{(i)s}" }) |s|
        try testing.expectError(error.BadSignature, validateSignature(s));
    try validateSignature(repeat('a', 32) ++ "y");
    try testing.expectError(error.BadSignature, validateSignature(repeat('a', 33) ++ "y"));
    try validateSignature(repeat('(', 32) ++ "y" ++ repeat(')', 32));
    try testing.expectError(error.BadSignature, validateSignature(repeat('(', 33) ++ "y" ++ repeat(')', 33)));
}

test "names and paths" {
    try testing.expect(isObjectPath("/"));
    try testing.expect(isObjectPath("/org/freedesktop/DBus"));
    for ([_][]const u8{ "", "a", "/a/", "//", "/a-b", "/a//b" }) |p| try testing.expect(!isObjectPath(p));
    try testing.expect(isInterfaceName("org.freedesktop.portal.Settings"));
    try testing.expect(!isInterfaceName("org"));
    try testing.expect(!isInterfaceName("org.1x"));
    try testing.expect(isMemberName("ReadOne"));
    try testing.expect(!isMemberName("Read.One"));
    try testing.expect(isBusName(":1.42"));
    try testing.expect(isBusName("org.zer0-app.Test"));
    try testing.expect(!isBusName("org"));
}

test "malformed input is rejected, never overread" {
    var w: Writer = .init(testing.allocator);
    defer w.deinit();
    try w.args(.{ "hello", @as(u32, 5), @as(Variant(ObjectPath), .{ .value = .{ .path = "/x" } }) });
    try w.put(@as([]const u32, &.{ 1, 2, 3 }));
    const good = w.bytes();
    const sig = w.signature();
    // Every truncation fails cleanly.
    var i: usize = 0;
    while (i < good.len) : (i += 1) {
        var r = try Reader.init(good[0..i], sig, false);
        try testing.expectError(error.Truncated, r.skipAll());
    }
    // Every single-byte corruption either reads or fails; none crash.
    var buf: [256]u8 = undefined;
    @memcpy(buf[0..good.len], good);
    i = 0;
    while (i < good.len) : (i += 1) {
        for ([_]u8{ 0x00, 0x01, 0x7f, 0xff }) |v| {
            const saved = buf[i];
            buf[i] = v;
            var r = try Reader.init(buf[0..good.len], sig, false);
            if (r.skipAll()) |_| {
                var r2 = try Reader.init(buf[0..good.len], sig, false);
                _ = r2.string() catch {};
                _ = r2.uint32() catch {};
                if (r2.variant()) |vv| {
                    var v2 = vv;
                    _ = v2.objectPath() catch {};
                } else |_| {}
                if (r2.array()) |aa| {
                    var a2 = aa;
                    while (a2.more()) _ = a2.uint32() catch break;
                } else |_| {}
            } else |_| {}
            buf[i] = saved;
        }
    }
    // Specific violations.
    var r = try Reader.init(&.{ 2, 0, 0, 0 }, "b", false);
    try testing.expectError(error.BadBoolean, r.boolean());
    r = try Reader.init(&.{ 1, 0xff, 0, 0, 5, 0, 0, 0 }, "yu", false);
    _ = try r.byte();
    try testing.expectError(error.BadPadding, r.uint32());
    r = try Reader.init(&.{ 0xff, 0xff, 0xff, 0x7f }, "s", false);
    try testing.expectError(error.Truncated, r.string());
    r = try Reader.init(&.{ 1, 0, 0, 0, 'a', 'x' }, "s", false);
    try testing.expectError(error.BadString, r.string());
    r = try Reader.init(&.{ 0, 0, 0, 5, 0, 0, 0, 0 }, "au", false);
    try testing.expectError(error.ArrayTooLong, r.array());
    r = try Reader.init(&.{ 2, 'u', 'u', 0, 0, 0, 0, 0 }, "v", false);
    try testing.expectError(error.BadSignature, r.variant());
    try testing.expectError(error.BadSignature, Reader.init("", "a{", false));
    r = try Reader.init(&.{ 1, 0, 0, 0 }, "u", false);
    try testing.expectError(error.SignatureMismatch, r.int32());
}

test "nested variants are bounded" {
    // 100 nested `v` would recurse without a limit.
    var bytes: [300]u8 = undefined;
    for (0..100) |k| {
        bytes[k * 3] = 1;
        bytes[k * 3 + 1] = 'v';
        bytes[k * 3 + 2] = 0;
    }
    var r = try Reader.init(&bytes, "v", false);
    try testing.expectError(error.TooDeep, r.skipAll());
}

test "big-endian values decode" {
    var r = try Reader.init(&.{ 0, 0, 0, 3, 0, 0, 0, 1, 'a', 'b', 'c', 0 }, "us", true);
    try testing.expectEqual(@as(u32, 3), try r.uint32());
    try testing.expectError(error.BadString, r.string());
    r = try Reader.init(&.{ 0, 0, 0, 3, 'a', 'b', 'c', 0 }, "s", true);
    try testing.expectEqualStrings("abc", try r.string());
}

test "messages encode and parse" {
    var out: std.ArrayList(u8) = .empty;
    defer out.deinit(testing.allocator);
    var w: Writer = .init(testing.allocator);
    defer w.deinit();
    try w.args(.{ "org.freedesktop.appearance", "color-scheme" });
    try encodeMessage(testing.allocator, &out, .{ .destination = "org.freedesktop.portal.Desktop", .path = "/org/freedesktop/portal/desktop", .interface = "org.freedesktop.portal.Settings", .member = "ReadOne", .flags = .{ .no_auto_start = true } }, 42, w.signature(), w.bytes(), max_message_size);
    try testing.expectEqual(@as(?usize, out.items.len), try frameLength(out.items, max_message_size));
    const m = try parseMessage(out.items);
    try testing.expectEqual(Kind.method_call, m.kind);
    try testing.expect(m.flags.no_auto_start);
    try testing.expectEqual(@as(u32, 42), m.serial);
    try testing.expectEqualStrings("ReadOne", m.member.?);
    try testing.expectEqualStrings("/org/freedesktop/portal/desktop", m.path.?);
    try testing.expectEqualStrings("ss", m.signature);
    try testing.expect(m.isCall("org.freedesktop.portal.Settings", "ReadOne"));
    var r = m.reader();
    try testing.expectEqualStrings("color-scheme", (try r.readArgs(struct { []const u8, []const u8 }))[1]);
    // Corrupt headers fail cleanly.
    const copy = try testing.allocator.dupe(u8, out.items);
    defer testing.allocator.free(copy);
    for (0..copy.len) |k| {
        const saved = copy[k];
        copy[k] ^= 0x5a;
        _ = parseMessage(copy) catch {};
        copy[k] = saved;
    }
    try testing.expectError(error.Truncated, parseMessage(copy[0..10]));
    try testing.expectError(error.BadHeader, parseMessage(copy[0 .. copy.len - 1]));
    try testing.expectError(error.BadName, encodeMessage(testing.allocator, &out, .{ .path = "/a", .member = "bad.member" }, 1, "", "", max_message_size));
    try testing.expectError(error.BadName, encodeMessage(testing.allocator, &out, .{ .kind = .signal, .path = "/a", .member = "M" }, 1, "", "", max_message_size));
}

test "match rules quote values" {
    var buf: [256]u8 = undefined;
    const rule = try (Match{ .sender = "org.freedesktop.portal.Desktop", .interface = "org.freedesktop.portal.Settings", .member = "SettingChanged", .arg0 = "it's" }).format(&buf);
    try testing.expectEqualStrings("type='signal',sender='org.freedesktop.portal.Desktop',interface='org.freedesktop.portal.Settings',member='SettingChanged',arg0='it'\\''s'", rule);
    var tiny: [8]u8 = undefined;
    try testing.expectError(error.NoSpaceLeft, (Match{ .member = "LongMember" }).format(&tiny));
}

test "address parsing" {
    var t: UnixTarget = undefined;
    try testing.expect(parseUnixAddress("unix:path=/run/user/1000/bus,guid=abc", &t));
    try testing.expectEqualStrings("/run/user/1000/bus", t.path[0..t.len]);
    try testing.expect(!t.abstract);
    try testing.expect(parseUnixAddress("unix:abstract=/tmp/dbus-%41b", &t));
    try testing.expectEqualStrings("/tmp/dbus-Ab", t.path[0..t.len]);
    try testing.expect(t.abstract);
    try testing.expect(!parseUnixAddress("tcp:host=localhost,port=1", &t));
    try testing.expect(!parseUnixAddress("unix:guid=abc", &t));
    try testing.expect(!parseUnixAddress("unix:path=/a%4", &t));
}

test "peer-to-peer calls, replies, errors and signals" {
    var ends = try Connection.pair(testing.allocator, .{});
    defer ends[0].deinit();
    defer ends[1].deinit();
    const client = &ends[0];
    const server = &ends[1];
    const s1 = try client.sendArgs(methodCall(null, "/org/zer0/Test", "org.zer0.Test", "Add"), .{ @as(i32, 2), @as(i32, 40) });
    const s2 = try client.send(methodCall(null, "/org/zer0/Test", "org.zer0.Test", "Missing"));
    var handled: usize = 0;
    while (handled < 2) {
        try testing.expect(try server.wait(std.time.ns_per_s));
        while (try server.dispatch()) |m| {
            handled += 1;
            if (m.isCall("org.zer0.Test", "Add")) {
                var r = m.reader();
                const a = try r.readArgs(struct { i32, i32 });
                try server.writer().put(a[0] + a[1]);
                try server.reply(&m);
                var sig = server.writer();
                try sig.put("done");
                _ = try server.send(signal("/org/zer0/Test", "org.zer0.Test", "Added"));
            } else try server.replyError(&m, "org.freedesktop.DBus.Error.UnknownMethod", "no such method");
        }
    }
    // Replies are matched by serial even though they arrive in order with a signal between.
    const err = try client.waitReply(s2, std.time.ns_per_s);
    try testing.expectEqual(Kind.error_reply, err.kind);
    try testing.expectEqualStrings("no such method", err.errorText().?);
    var saw_return = false;
    var saw_signal = false;
    while (!(saw_return and saw_signal)) {
        while (try client.dispatch()) |m| {
            if (m.isReplyTo(s1)) {
                var r = m.reader();
                try testing.expectEqual(@as(i32, 42), try r.int32());
                saw_return = true;
            } else if (m.isSignal("org.zer0.Test", "Added")) saw_signal = true;
        }
        if (!(saw_return and saw_signal)) try testing.expect(try client.wait(std.time.ns_per_s));
    }
    _ = try client.send(.{ .path = "/", .interface = "org.freedesktop.DBus.Peer", .member = "Ping" });
    try testing.expect(try server.wait(std.time.ns_per_s));
    const ping = (try server.dispatch()).?;
    try testing.expect(try server.handlePeer(&ping));
}

test "file descriptors travel with their message" {
    var ends = try Connection.pair(testing.allocator, .{});
    defer ends[0].deinit();
    defer ends[1].deinit();
    const a = &ends[0];
    const b = &ends[1];
    const p1 = try sys.makePipe(true);
    const p2 = try sys.makePipe(true);
    defer for ([_]sys.fd_t{ p1[0], p2[0] }) |f| sys.closeFd(f);
    const h = methodCall(null, "/o", "org.zer0.Test", "Take");
    // Plain, one descriptor, plain, two descriptors; read in one go.
    _ = try a.sendArgs(h, .{@as(u32, 1)});
    try a.writer().args(.{ @as(u32, 2), UnixFd{ .index = 0 } });
    _ = try a.sendFds(h, &.{p1[1]});
    _ = try a.sendArgs(h, .{@as(u32, 3)});
    try a.writer().args(.{ @as(u32, 4), UnixFd{ .index = 1 } });
    const last = try a.sendFds(h, &.{ p1[1], p2[1] });
    sys.closeFd(p1[1]);
    sys.closeFd(p2[1]);
    // The reply is awaited while the four calls come in: they go through the
    // backlog with their descriptors.
    try b.writer().put("ready");
    const probe = try b.send(h);
    _ = try a.wait(std.time.ns_per_s);
    const ready = (try a.dispatch()).?;
    try a.reply(&ready);
    _ = try b.waitReply(probe, std.time.ns_per_s);
    var n: u32 = 0;
    while (n < 4) {
        const m = (try b.dispatch()) orelse {
            try testing.expect(try b.wait(std.time.ns_per_s));
            continue;
        };
        n += 1;
        var r = m.reader();
        try testing.expectEqual(n, try r.uint32());
        try testing.expectEqual(@as(usize, switch (n) {
            2 => 1,
            4 => 2,
            else => 0,
        }), m.fds.len);
        if (n % 2 == 1) continue;
        const f = m.takeFd(try r.read(UnixFd)).?;
        defer sys.closeFd(f);
        sys.writeAll(f, &.{@intCast('0' + n)});
        try testing.expect(m.takeFd(.{ .index = 9 }) == null);
        if (n == 4) try testing.expectEqual(last, m.serial);
    }
    try testing.expect((try b.dispatch()) == null);
    var buf: [4]u8 = undefined;
    try testing.expectEqual(@as(isize, 1), std.c.read(p1[0], &buf, buf.len));
    try testing.expectEqual(@as(u8, '2'), buf[0]);
    try testing.expectEqual(@as(isize, 1), std.c.read(p2[0], &buf, buf.len));
    try testing.expectEqual(@as(u8, '4'), buf[0]);
    // Every other copy was closed: the pipes are at their end.
    try testing.expectEqual(@as(isize, 0), std.c.read(p1[0], &buf, buf.len));
    try testing.expectEqual(@as(isize, 0), std.c.read(p2[0], &buf, buf.len));
    a.passes_fds = false;
    try testing.expectError(error.NoFdPassing, a.sendFds(h, &.{p1[0]}));
}

test "client handshake against a scripted bus" {
    var fds: [2]sys.fd_t = undefined;
    try testing.expectEqual(@as(c_int, 0), socketpair(std.c.AF.UNIX, std.c.SOCK.STREAM | std.c.SOCK.CLOEXEC, 0, &fds));
    var bus = Connection.fromSocket(testing.allocator, fds[1], .{});
    defer bus.deinit();
    // The bus side answers before the client asks; the socket buffers it.
    try bus.out.appendSlice(testing.allocator, "DATA\r\nOK 0123456789abcdef0123456789abcdef\r\nAGREE_UNIX_FD\r\n");
    try bus.writer().put(":1.99");
    _ = try bus.send(.{ .kind = .method_return, .reply_serial = 1, .destination = ":1.99" });
    try bus.writer().put(":1.99");
    _ = try bus.send(.{ .kind = .signal, .path = bus_path, .interface = bus_name, .member = "NameAcquired" });
    var c = Connection.fromSocket(testing.allocator, fds[0], .{});
    defer c.deinit();
    c.authed = false;
    try c.handshake(sys.nowNs() + std.time.ns_per_s, true);
    try testing.expectEqualStrings(":1.99", c.uniqueName());
    // The signal that followed Hello's reply is still delivered.
    const m = (try c.dispatch()).?;
    try testing.expect(m.isSignal(bus_name, "NameAcquired"));
    // What the client sent starts with the pipelined SASL exchange.
    _ = try bus.wait(std.time.ns_per_s);
    bus.authed = false;
    _ = try bus.fill();
    try testing.expect(std.mem.startsWith(u8, bus.in.items, "\x00AUTH EXTERNAL "));
    try testing.expect(std.mem.indexOf(u8, bus.in.items, "\r\nNEGOTIATE_UNIX_FD\r\nBEGIN\r\nl") != null);
    try testing.expect(c.passes_fds);
}
