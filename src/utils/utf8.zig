//! UTF-8 byte, codepoint and boundary helpers.
//!
//! This module deliberately stops at codepoints. Grapheme clusters and text
//! shaping belong to the text engine (Cozmic and the text layer).
const std = @import("std");
const unicode = std.unicode;

pub const Error = error{ InvalidUtf8, Truncated, InvalidCodepoint };

pub const Decoded = struct {
    codepoint: u21,
    len: u3,
};

pub fn validate(bytes: []const u8) bool {
    return unicode.utf8ValidateSlice(bytes);
}

pub fn decodeAt(bytes: []const u8, index: usize) Error!Decoded {
    if (index >= bytes.len) return error.Truncated;
    const len = unicode.utf8ByteSequenceLength(bytes[index]) catch return error.InvalidUtf8;
    if (index + len > bytes.len) return error.Truncated;
    const codepoint = unicode.utf8Decode(bytes[index..][0..len]) catch return error.InvalidUtf8;
    return .{ .codepoint = codepoint, .len = len };
}

pub fn encode(codepoint: u21, buffer: *[4]u8) Error!u3 {
    return unicode.utf8Encode(codepoint, buffer) catch return error.InvalidCodepoint;
}

pub fn countCodepoints(bytes: []const u8) Error!usize {
    return unicode.utf8CountCodepoints(bytes) catch return error.InvalidUtf8;
}

pub fn isContinuation(byte: u8) bool {
    return byte & 0xC0 == 0x80;
}

/// The next codepoint boundary after `index`, or null at the end.
pub fn nextIndex(bytes: []const u8, index: usize) ?usize {
    if (index >= bytes.len) return null;
    const len = unicode.utf8ByteSequenceLength(bytes[index]) catch return index + 1;
    return @min(bytes.len, index + len);
}

/// The previous codepoint boundary before `index`, or null at zero.
pub fn prevIndex(bytes: []const u8, index: usize) ?usize {
    if (index == 0 or index > bytes.len) return null;
    var i = index - 1;
    var steps: u3 = 0;
    while (i > 0 and isContinuation(bytes[i]) and steps < 3) : (steps += 1) i -= 1;
    return i;
}

/// Shortest prefix no longer than `max_bytes` that ends on a boundary.
pub fn truncateToBoundary(bytes: []const u8, max_bytes: usize) []const u8 {
    const end = @min(max_bytes, bytes.len);
    if (end == bytes.len) return bytes;
    var i = end;
    while (i > 0 and isContinuation(bytes[i])) i -= 1;
    return bytes[0..i];
}

/// Number of UTF-16 code units needed, for Windows wide-string interop.
pub fn utf16Length(bytes: []const u8) Error!usize {
    var total: usize = 0;
    var i: usize = 0;
    while (i < bytes.len) {
        const decoded = try decodeAt(bytes, i);
        total += if (decoded.codepoint > 0xFFFF) 2 else 1;
        i += decoded.len;
    }
    return total;
}

/// Encode a slice of codepoints into newly allocated UTF-8.
pub fn encodeAlloc(allocator: std.mem.Allocator, codepoints: []const u21) ![]u8 {
    var out: std.ArrayList(u8) = .empty;
    errdefer out.deinit(allocator);
    for (codepoints) |cp| {
        var buffer: [4]u8 = undefined;
        const len = try encode(cp, &buffer);
        try out.appendSlice(allocator, buffer[0..len]);
    }
    return out.toOwnedSlice(allocator);
}

test "decoding multibyte text" {
    const text = "h\u{e9}llo \u{1F600}";
    try std.testing.expect(validate(text));
    try std.testing.expectEqual(@as(usize, 7), try countCodepoints(text));
    try std.testing.expectEqual(@as(usize, 8), try utf16Length(text));

    const first = try decodeAt(text, 0);
    try std.testing.expectEqual(@as(u21, 'h'), first.codepoint);
    try std.testing.expectEqual(@as(u3, 1), first.len);
    const accented = try decodeAt(text, 1);
    try std.testing.expectEqual(@as(u21, 0xE9), accented.codepoint);
    try std.testing.expectEqual(@as(u3, 2), accented.len);
    try std.testing.expectError(error.Truncated, decodeAt("h\xc3", 1));
    try std.testing.expectError(error.InvalidUtf8, decodeAt(&.{ 0xFF }, 0));
}

test "boundaries and truncation" {
    const text = "a\u{e9}\u{1F600}b";
    try std.testing.expectEqual(@as(?usize, 1), nextIndex(text, 0));
    try std.testing.expectEqual(@as(?usize, 3), nextIndex(text, 1));
    try std.testing.expectEqual(@as(?usize, 7), nextIndex(text, 3));
    try std.testing.expectEqual(@as(?usize, null), nextIndex(text, text.len));
    try std.testing.expectEqual(@as(?usize, 3), prevIndex(text, 7));
    try std.testing.expectEqual(@as(?usize, 1), prevIndex(text, 3));
    try std.testing.expectEqual(@as(?usize, 0), prevIndex(text, 1));
    try std.testing.expectEqual(@as(?usize, null), prevIndex(text, 0));

    try std.testing.expectEqualStrings("a\u{e9}", truncateToBoundary(text, 3));
    try std.testing.expectEqualStrings("a", truncateToBoundary(text, 2));
    try std.testing.expectEqualStrings("a\u{e9}", truncateToBoundary(text, 4));
    try std.testing.expectEqualStrings(text, truncateToBoundary(text, 100));
}

test "encoding round trips" {
    var buffer: [4]u8 = undefined;
    const len = try encode(0x1F600, &buffer);
    try std.testing.expectEqual(@as(u3, 4), len);
    try std.testing.expectEqual(@as(u21, 0x1F600), (try decodeAt(&buffer, 0)).codepoint);
    try std.testing.expectError(error.InvalidCodepoint, encode(0xD800, &buffer));

    const allocator = std.testing.allocator;
    const encoded = try encodeAlloc(allocator, &.{ 'z', 0xE9, 0x1F600 });
    defer allocator.free(encoded);
    try std.testing.expectEqualStrings("z\u{e9}\u{1F600}", encoded);
}
