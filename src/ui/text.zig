const std = @import("std");
const unicode = @import("cozmic").unicode;

/// Borrow a validated UTF-8 slice. All offsets are byte offsets.
pub const Text = struct {
    bytes: []const u8,
    pub fn init(bytes: []const u8) !Text {
        if (!std.unicode.utf8ValidateSlice(bytes)) return error.InvalidUtf8;
        return .{ .bytes = bytes };
    }
    pub fn count(t: Text) usize {
        return unicode.countGraphemes(t.bytes);
    }
    /// UTF-8 byte offset of a grapheme, clamped to the end of this slice.
    pub fn byteAtColumn(t: Text, column: usize) usize {
        var it = unicode.graphemeIndices(t.bytes);
        for (0..column) |_| _ = it.next() orelse return t.bytes.len;
        return it.next() orelse t.bytes.len;
    }

    pub fn previous(t: Text, caret: usize) !usize {
        if (caret > t.bytes.len or !unicode.isGraphemeBoundary(t.bytes, caret)) return error.InvalidCaret;
        return if (caret == 0) 0 else unicode.prevGraphemeStart(t.bytes, caret);
    }
};

test "editing boundaries use whole graphemes" {
    const t = try Text.init("A😀e\u{301}Z");
    try std.testing.expectEqual(4, t.count());
    try std.testing.expectEqual(8, t.byteAtColumn(3));
    try std.testing.expectEqual(9, t.byteAtColumn(100));
    try std.testing.expectEqual(5, try t.previous(8));
    try std.testing.expectEqual(1, try t.previous(5));
    try std.testing.expectError(error.InvalidCaret, t.previous(6));
    try std.testing.expectError(error.InvalidUtf8, Text.init("\xff"));
}
