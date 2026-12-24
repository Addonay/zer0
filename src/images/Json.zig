//! Visit a JSON value or select a subtree using an RFC 6901 pointer.
const std = @import("std");
const events = @import("events.zig");

pub const Event = events.Event;
pub const Options = events.JsonOptions;
pub const Decoder = @import("codecs/json.zig").Decoder;

/// Calls visitor.onEvent(event) for each value. Returns the byte offset
/// following the decoded value. Event strings are borrowed during the call.
pub fn decode(allocator: std.mem.Allocator, bytes: []const u8, visitor: anytype) !usize {
    return decodeWithOptions(allocator, bytes, .{}, visitor);
}

pub const decodeWithOptions = events.decodeJson;

pub fn select(allocator: std.mem.Allocator, bytes: []const u8, pointer: []const u8, visitor: anytype) !usize {
    return decodeWithOptions(allocator, bytes, .{ .pointer = pointer }, visitor);
}

/// Require one complete value and only JSON whitespace after it.
pub fn validate(allocator: std.mem.Allocator, bytes: []const u8) !void {
    const end = try decode(allocator, bytes, null);
    for (bytes[end..]) |byte| switch (byte) {
        ' ', '\n', '\r', '\t' => {},
        else => return error.TrailingData,
    };
}
