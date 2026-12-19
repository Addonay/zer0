//! Byte-string helpers. Text is borrowed unless a function says otherwise.
const std = @import("std");

pub const whitespace = " \t\r\n\x0b\x0c";

pub fn isEmpty(s: []const u8) bool {
    return s.len == 0;
}

pub fn eql(a: []const u8, b: []const u8) bool {
    return std.mem.eql(u8, a, b);
}

pub fn startsWith(haystack: []const u8, needle: []const u8) bool {
    return std.mem.startsWith(u8, haystack, needle);
}

pub fn endsWith(haystack: []const u8, needle: []const u8) bool {
    return std.mem.endsWith(u8, haystack, needle);
}

pub fn indexOf(haystack: []const u8, needle: []const u8) ?usize {
    return std.mem.indexOf(u8, haystack, needle);
}

pub fn lastIndexOf(haystack: []const u8, needle: []const u8) ?usize {
    return std.mem.lastIndexOf(u8, haystack, needle);
}

pub fn contains(haystack: []const u8, needle: []const u8) bool {
    return indexOf(haystack, needle) != null;
}

pub fn findAny(haystack: []const u8, needles: []const u8) ?usize {
    return std.mem.indexOfAny(u8, haystack, needles);
}

pub fn countOccurrences(haystack: []const u8, needle: []const u8) usize {
    return std.mem.count(u8, haystack, needle);
}

pub fn trim(s: []const u8) []const u8 {
    return std.mem.trim(u8, s, whitespace);
}

pub fn trimStart(s: []const u8) []const u8 {
    return std.mem.trimStart(u8, s, whitespace);
}

pub fn trimEnd(s: []const u8) []const u8 {
    return std.mem.trimEnd(u8, s, whitespace);
}

/// Clamp a string to at most `max` bytes. Does not respect UTF-8 boundaries;
/// use `utf8.truncateToBoundary` for display text.
pub fn bounded(s: []const u8, max: usize) []const u8 {
    return s[0..@min(s.len, max)];
}

pub fn eqlIgnoreCase(a: []const u8, b: []const u8) bool {
    if (a.len != b.len) return false;
    for (a, b) |x, y| {
        if (std.ascii.toLower(x) != std.ascii.toLower(y)) return false;
    }
    return true;
}

pub fn split(s: []const u8, delimiter: u8) std.mem.SplitIterator(u8, .scalar) {
    return std.mem.splitScalar(u8, s, delimiter);
}

/// Iterates lines without the terminator. A trailing newline does not
/// produce a final empty line.
pub const Lines = struct {
    rest: []const u8,
    finished: bool = false,

    pub fn next(self: *Lines) ?[]const u8 {
        if (self.finished) return null;
        if (self.rest.len == 0) {
            self.finished = true;
            return null;
        }
        const end = std.mem.indexOfScalar(u8, self.rest, '\n') orelse self.rest.len;
        var line = self.rest[0..end];
        if (line.len > 0 and line[line.len - 1] == '\r') line = line[0 .. line.len - 1];
        self.rest = if (end < self.rest.len) self.rest[end + 1 ..] else self.rest[self.rest.len..];
        return line;
    }
};

pub fn lines(s: []const u8) Lines {
    return .{ .rest = s };
}

/// Iterates ASCII whitespace separated words.
pub const Words = struct {
    rest: []const u8,

    pub fn next(self: *Words) ?[]const u8 {
        const start = std.mem.indexOfNone(u8, self.rest, whitespace) orelse {
            self.rest = self.rest[self.rest.len..];
            return null;
        };
        const end = std.mem.indexOfAnyPos(u8, self.rest, start, whitespace) orelse self.rest.len;
        const word = self.rest[start..end];
        self.rest = self.rest[end..];
        return word;
    }
};

pub fn words(s: []const u8) Words {
    return .{ .rest = s };
}

/// Concatenate parts into a newly allocated string.
pub fn concat(allocator: std.mem.Allocator, parts: []const []const u8) ![]u8 {
    var total: usize = 0;
    for (parts) |part| total += part.len;
    const result = try allocator.alloc(u8, total);
    errdefer allocator.free(result);
    var offset: usize = 0;
    for (parts) |part| {
        @memcpy(result[offset..][0..part.len], part);
        offset += part.len;
    }
    return result;
}

/// Join parts with a separator into a newly allocated string.
pub fn join(allocator: std.mem.Allocator, separator: []const u8, parts: []const []const u8) ![]u8 {
    if (parts.len == 0) return allocator.alloc(u8, 0);
    var total: usize = 0;
    for (parts, 0..) |part, i| {
        total += part.len;
        if (i != 0) total += separator.len;
    }
    const result = try allocator.alloc(u8, total);
    errdefer allocator.free(result);
    var offset: usize = 0;
    for (parts, 0..) |part, i| {
        if (i != 0) {
            @memcpy(result[offset..][0..separator.len], separator);
            offset += separator.len;
        }
        @memcpy(result[offset..][0..part.len], part);
        offset += part.len;
    }
    return result;
}

test "line and word iteration" {
    var l = lines("one\r\ntwo\n\nthree\n");
    try std.testing.expectEqualStrings("one", l.next().?);
    try std.testing.expectEqualStrings("two", l.next().?);
    try std.testing.expectEqualStrings("", l.next().?);
    try std.testing.expectEqualStrings("three", l.next().?);
    try std.testing.expectEqual(@as(?[]const u8, null), l.next());

    var w = words("  alpha\tbeta\n gamma ");
    try std.testing.expectEqualStrings("alpha", w.next().?);
    try std.testing.expectEqualStrings("beta", w.next().?);
    try std.testing.expectEqualStrings("gamma", w.next().?);
    try std.testing.expectEqual(@as(?[]const u8, null), w.next());
}

test "string predicates and trimming" {
    try std.testing.expect(startsWith("zer0-core", "zer0"));
    try std.testing.expect(endsWith("zer0-core", "core"));
    try std.testing.expect(contains("abc", "b"));
    try std.testing.expect(!contains("abc", "d"));
    try std.testing.expectEqual(@as(usize, 2), countOccurrences("aaa", "a") - 1);
    try std.testing.expectEqualStrings("hi", trim(" \t hi \r\n"));
    try std.testing.expectEqualStrings("hi \n", trimStart(" hi \n"));
    try std.testing.expectEqualStrings(" hi", trimEnd(" hi \n"));
    try std.testing.expect(eqlIgnoreCase("ZeRo", "zero"));
    try std.testing.expectEqualStrings("ze", bounded("zer0", 2));
}

test "owned concatenation and joining" {
    const allocator = std.testing.allocator;
    const combined = try concat(allocator, &.{ "a", "bc", "d" });
    defer allocator.free(combined);
    try std.testing.expectEqualStrings("abcd", combined);

    const joined = try join(allocator, ", ", &.{ "x", "y", "z" });
    defer allocator.free(joined);
    try std.testing.expectEqualStrings("x, y, z", joined);

    const none = try join(allocator, ",", &.{});
    defer allocator.free(none);
    try std.testing.expectEqual(@as(usize, 0), none.len);
}
