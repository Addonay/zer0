//! Lexical path helpers for resource and file names. No filesystem access.
const std = @import("std");

pub const Error = error{NoSpaceLeft};

pub const separator = '/';

/// Join parts with single separators into `buffer`. Empty parts are skipped
/// and repeated separators collapse. An absolute first part is preserved.
pub fn join(buffer: []u8, parts: []const []const u8) Error![]u8 {
    var len: usize = 0;
    for (parts) |raw| {
        var part = raw;
        if (part.len == 0) continue;
        if (len != 0 and buffer[len - 1] != separator) {
            if (len == buffer.len) return error.NoSpaceLeft;
            buffer[len] = separator;
            len += 1;
        }
        if (len != 0) {
            while (part.len > 0 and part[0] == separator) part = part[1..];
        }
        if (part.len == 0) continue;
        if (len + part.len > buffer.len) return error.NoSpaceLeft;
        @memcpy(buffer[len..][0..part.len], part);
        len += part.len;
    }
    return buffer[0..len];
}

/// Join into a newly allocated string.
pub fn joinOwned(allocator: std.mem.Allocator, parts: []const []const u8) ![]u8 {
    var total: usize = 0;
    for (parts, 0..) |part, i| {
        total += part.len;
        if (i != 0) total += 1;
    }
    const buffer = try allocator.alloc(u8, total);
    errdefer allocator.free(buffer);
    return join(buffer, parts) catch unreachable;
}

/// Lexically normalize `path` into `buffer`, collapsing `.`, `..` and
/// repeated separators. `path` must not alias `buffer`.
pub fn normalize(buffer: []u8, path: []const u8) Error![]u8 {
    if (buffer.len < path.len + 1) return error.NoSpaceLeft;
    const absolute = path.len > 0 and path[0] == separator;
    var len: usize = 0;
    if (absolute) {
        buffer[0] = separator;
        len = 1;
    }
    var i: usize = 0;
    while (i < path.len) {
        while (i < path.len and path[i] == separator) i += 1;
        if (i >= path.len) break;
        const start = i;
        while (i < path.len and path[i] != separator) i += 1;
        const segment = path[start..i];
        if (std.mem.eql(u8, segment, ".")) continue;
        if (std.mem.eql(u8, segment, "..")) {
            if (len > 1 or (len == 1 and buffer[0] != separator)) {
                if (std.mem.lastIndexOfScalar(u8, buffer[0..len], separator)) |at| {
                    len = if (at == 0) 1 else at;
                } else {
                    len = 0;
                }
            } else if (!absolute) {
                if (len != 0) {
                    if (len + 3 > buffer.len) return error.NoSpaceLeft;
                    buffer[len] = separator;
                    len += 1;
                }
                @memcpy(buffer[len..][0..2], "..");
                len += 2;
            }
            continue;
        }
        if (len != 0 and buffer[len - 1] != separator) {
            if (len == buffer.len) return error.NoSpaceLeft;
            buffer[len] = separator;
            len += 1;
        }
        if (len + segment.len > buffer.len) return error.NoSpaceLeft;
        @memcpy(buffer[len..][0..segment.len], segment);
        len += segment.len;
    }
    if (len == 0) {
        if (buffer.len == 0) return error.NoSpaceLeft;
        buffer[0] = '.';
        len = 1;
    }
    return buffer[0..len];
}

/// Everything before the final component. Returns "." for a bare name.
pub fn dirname(path: []const u8) []const u8 {
    if (path.len == 0) return ".";
    var end = path.len;
    while (end > 1 and path[end - 1] == separator) end -= 1;
    const trimmed = path[0..end];
    const at = std.mem.lastIndexOfScalar(u8, trimmed, separator) orelse return ".";
    if (at == 0) return trimmed[0..1];
    var dir_end = at;
    while (dir_end > 1 and trimmed[dir_end - 1] == separator) dir_end -= 1;
    return trimmed[0..dir_end];
}

/// The final component, without trailing separators. "/" stays "/".
pub fn basename(path: []const u8) []const u8 {
    if (path.len == 0) return "";
    var end = path.len;
    while (end > 1 and path[end - 1] == separator) end -= 1;
    const trimmed = path[0..end];
    if (trimmed.len == 1 and trimmed[0] == separator) return trimmed;
    const at = std.mem.lastIndexOfScalar(u8, trimmed, separator) orelse return trimmed;
    return trimmed[at + 1 ..];
}

/// Extension without the dot. Hidden names like ".gitignore" have none.
pub fn extension(path: []const u8) ?[]const u8 {
    const name = basename(path);
    const dot = std.mem.lastIndexOfScalar(u8, name, '.') orelse return null;
    if (dot == 0 or dot + 1 == name.len) return null;
    return name[dot + 1 ..];
}

/// Basename without its extension.
pub fn stem(path: []const u8) []const u8 {
    const name = basename(path);
    const ext = extension(name) orelse return name;
    return name[0 .. name.len - ext.len - 1];
}

pub fn hasExtension(path: []const u8, want: []const u8) bool {
    const ext = extension(path) orelse return false;
    return std.mem.eql(u8, ext, want);
}

/// Absolute for POSIX roots, Windows drive letters and UNC prefixes.
pub fn isAbsolute(path: []const u8) bool {
    if (path.len == 0) return false;
    if (path[0] == separator or path[0] == '\\') return true;
    return path.len >= 3 and std.ascii.isAlphabetic(path[0]) and path[1] == ':' and
        (path[2] == separator or path[2] == '\\');
}

/// Copy `path` into `buffer`, converting backslashes to forward slashes.
pub fn toSlashes(buffer: []u8, path: []const u8) Error![]u8 {
    if (buffer.len < path.len) return error.NoSpaceLeft;
    for (path, 0..) |c, i| buffer[i] = if (c == '\\') separator else c;
    return buffer[0..path.len];
}

test "joining and normalizing" {
    var buffer: [64]u8 = undefined;
    try std.testing.expectEqualStrings("assets/images/card.png", try join(&buffer, &.{ "assets", "images/", "/card.png" }));
    try std.testing.expectEqualStrings("/tmp/zer0", try join(&buffer, &.{ "", "/tmp", "zer0" }));

    try std.testing.expectEqualStrings("a/c", try normalize(&buffer, "a/./b/../c"));
    try std.testing.expectEqualStrings("/a", try normalize(&buffer, "/../../a//"));
    try std.testing.expectEqualStrings("../a", try normalize(&buffer, ".././a"));
    try std.testing.expectEqualStrings(".", try normalize(&buffer, "./"));
    try std.testing.expectEqualStrings("/", try normalize(&buffer, "///"));
    try std.testing.expectEqualStrings("a/b", try normalize(&buffer, "a/b/"));
}

test "path components" {
    try std.testing.expectEqualStrings("a/b", dirname("a/b/c.zig"));
    try std.testing.expectEqualStrings(".", dirname("file"));
    try std.testing.expectEqualStrings("/", dirname("/file"));
    try std.testing.expectEqualStrings("/a", dirname("/a/b"));
    try std.testing.expectEqualStrings("c.zig", basename("a/b/c.zig"));
    try std.testing.expectEqualStrings("b", basename("a/b/"));
    try std.testing.expectEqualStrings("", basename(""));
    try std.testing.expectEqualStrings("zig", extension("a/b/c.zig").?);
    try std.testing.expectEqual(@as(?[]const u8, null), extension(".gitignore"));
    try std.testing.expectEqual(@as(?[]const u8, null), extension("noext"));
    try std.testing.expectEqualStrings("c", stem("a/b/c.zig"));
    try std.testing.expect(hasExtension("a.tar.gz", "gz"));
    try std.testing.expect(!hasExtension("a.tar.gz", "tar"));
}

test "absolute paths and separators" {
    try std.testing.expect(isAbsolute("/tmp"));
    try std.testing.expect(isAbsolute("C:\\Users"));
    try std.testing.expect(!isAbsolute("a/b"));
    try std.testing.expect(!isAbsolute(""));
    var buffer: [16]u8 = undefined;
    try std.testing.expectEqualStrings("a/b/c", try toSlashes(&buffer, "a\\b\\c"));
}
