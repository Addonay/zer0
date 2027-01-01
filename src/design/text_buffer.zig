//! Text an app keeps without an allocator, for a field to type in.
const std = @import("std");

/// Up to `capacity` bytes of text.
///
/// ```zig
/// name: zer0.TextBuffer(64) = .{},
///
/// ui.input(.{ .label = "Name", .value = self.name.text(), .onChange = rename })
///
/// fn rename(self: *Form, text: []const u8) void {
///     self.name.set(text);
/// }
/// ```
pub fn TextBuffer(comptime capacity: usize) type {
    return struct {
        const Self = @This();

        bytes: [capacity]u8 = undefined,
        len: usize = 0,

        pub fn init(value: []const u8) Self {
            var self: Self = .{};
            self.set(value);
            return self;
        }

        pub fn text(self: *const Self) []const u8 {
            return self.bytes[0..self.len];
        }

        /// Keep a copy. What does not fit is cut off, between letters.
        pub fn set(self: *Self, value: []const u8) void {
            var end = @min(value.len, capacity);
            while (end > 0 and end < value.len and value[end] & 0xc0 == 0x80) end -= 1;
            // The field may hand back a part of this very buffer.
            @memmove(self.bytes[0..end], value[0..end]);
            self.len = end;
        }

        pub fn clear(self: *Self) void {
            self.len = 0;
        }

        /// In a file it is a string, see `zer0.Settings`.
        pub fn jsonStringify(self: *const Self, out: anytype) !void {
            try out.write(self.text());
        }

        pub fn jsonParse(
            allocator: std.mem.Allocator,
            from: anytype,
            options: std.json.ParseOptions,
        ) !Self {
            return .init(try std.json.innerParse([]const u8, allocator, from, options));
        }
    };
}

test "text that is too long is cut between letters" {
    var buffer: TextBuffer(4) = .init("abc");
    try std.testing.expectEqualStrings("abc", buffer.text());
    buffer.set("abcé");
    try std.testing.expectEqualStrings("abc", buffer.text());
    buffer.clear();
    try std.testing.expectEqualStrings("", buffer.text());
}
