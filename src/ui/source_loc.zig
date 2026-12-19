//! Lightweight source location tags and mount path formatting kept in cold
//! side tables so hot records never pay for debug metadata (spec/53-internals.md).
const std = @import("std");
const ids = @import("ids.zig");

/// Optional declaration site captured from `@src()` when diagnostics are enabled.
pub const SourceLoc = struct {
    file: []const u8 = "",
    fn_name: []const u8 = "",
    line: u32 = 0,
    column: u32 = 0,

    pub const none: SourceLoc = .{};

    pub fn fromBuiltin(src: std.builtin.SourceLocation) SourceLoc {
        return .{
            .file = src.file,
            .fn_name = src.fn_name,
            .line = src.line,
            .column = src.column,
        };
    }

    pub fn isSet(self: SourceLoc) bool {
        return self.line != 0 or self.file.len != 0;
    }

    pub fn formatBuf(self: SourceLoc, buf: []u8) []const u8 {
        if (!self.isSet()) return "<unknown>";
        return std.fmt.bufPrint(buf, "{s}:{d}:{d}", .{ self.file, self.line, self.column }) catch self.file;
    }
};

/// Cold metadata attached to a mount node via `SecondaryMap`.
pub const ColdMeta = struct {
    key_owned: ?[]u8 = null,
    key: ids.Key = .none,
    loc: SourceLoc = .none,
    debug_label: ?[]u8 = null,
    component_name: []const u8 = "",
    /// Optional opaque payload owned by complex widgets (editors, canvases).
    payload_slot: u32 = std.math.maxInt(u32),
};

/// Format a key into `buf` for human-readable error reports.
pub fn formatKey(key: ids.Key, buf: []u8) []const u8 {
    return switch (key) {
        .none => "<none>",
        .index => |v| std.fmt.bufPrint(buf, "#{d}", .{v}) catch "#?",
        .text => |t| std.fmt.bufPrint(buf, ".{s}", .{t.bytes}) catch ".?",
    };
}

test "source locations and keys format cleanly into fixed buffers" {
    var buf: [128]u8 = undefined;
    const loc = SourceLoc.fromBuiltin(@src());
    try std.testing.expect(loc.isSet());
    const text = loc.formatBuf(&buf);
    try std.testing.expect(std.mem.indexOf(u8, text, "source_loc.zig") != null);

    var kbuf: [64]u8 = undefined;
    try std.testing.expectEqualStrings(".row", formatKey(ids.Key.name("row"), &kbuf));
    try std.testing.expectEqualStrings("#7", formatKey(ids.Key.item(7), &kbuf));
    try std.testing.expectEqualStrings("<none>", formatKey(.none, &kbuf));
}
