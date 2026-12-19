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
    pub fn previous(t: Text, caret: usize) !usize {
        if (caret > t.bytes.len or !unicode.isGraphemeBoundary(t.bytes, caret)) return error.InvalidCaret;
        return if (caret == 0) 0 else unicode.prevGraphemeStart(t.bytes, caret);
    }
};

test "editing boundaries use whole graphemes" {
    const t = try Text.init("A😀e\u{301}Z");
    try std.testing.expectEqual(4, t.count());
    try std.testing.expectEqual(5, try t.previous(8));
    try std.testing.expectEqual(1, try t.previous(5));
    try std.testing.expectError(error.InvalidCaret, t.previous(6));
    try std.testing.expectError(error.InvalidUtf8, Text.init("\xff"));
}
