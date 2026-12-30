//! Reading `text/uri-list`, the way files are dropped on every desktop.
const std = @import("std");

pub const List = struct { paths: []const []const u8 = &.{}, text: ?[]const u8 = null };

/// Split a text/uri-list into decoded local paths and any other URIs (one
/// per line, as text).
pub fn parse(a: std.mem.Allocator, data: []const u8) !List {
    var paths: std.ArrayList([]const u8) = .empty;
    var other: std.ArrayList(u8) = .empty;
    var lines = std.mem.tokenizeAny(u8, data, "\r\n");
    while (lines.next()) |raw| {
        const line = std.mem.trim(u8, raw, " \t\x00");
        if (line.len == 0 or line[0] == '#') continue;
        if (std.mem.startsWith(u8, line, "file:")) {
            var rest = line["file:".len..];
            if (std.mem.startsWith(u8, rest, "//")) {
                rest = rest[2..];
                rest = rest[(std.mem.indexOfScalar(u8, rest, '/') orelse continue)..];
            }
            try paths.append(a, try percentDecode(a, rest));
        } else {
            if (other.items.len > 0) try other.append(a, '\n');
            try other.appendSlice(a, line);
        }
    }
    return .{ .paths = paths.items, .text = if (other.items.len > 0) other.items else null };
}

fn percentDecode(a: std.mem.Allocator, s: []const u8) ![]const u8 {
    const out = try a.alloc(u8, s.len);
    var n: usize = 0;
    var i: usize = 0;
    while (i < s.len) : (i += 1) {
        if (s[i] == '%' and i + 2 < s.len) {
            if (std.fmt.parseInt(u8, s[i + 1 .. i + 3], 16)) |b| {
                out[n] = b;
                n += 1;
                i += 2;
                continue;
            } else |_| {}
        }
        out[n] = s[i];
        n += 1;
    }
    return out[0..n];
}

test "uri list parsing decodes local paths and keeps other uris" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const r = try parse(arena.allocator(), "# comment\r\nfile:///tmp/a%20b.txt\r\nfile://host/etc/x%2\r\nhttps://zer0.dev/\r\nfile:/rel%C3%A9\n");
    try std.testing.expectEqual(@as(usize, 3), r.paths.len);
    try std.testing.expectEqualStrings("/tmp/a b.txt", r.paths[0]);
    try std.testing.expectEqualStrings("/etc/x%2", r.paths[1]);
    try std.testing.expectEqualStrings("/relé", r.paths[2]);
    try std.testing.expectEqualStrings("https://zer0.dev/", r.text.?);
}
