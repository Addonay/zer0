//! Visit binary CBOR items using the same Event type as Json.
const std = @import("std");
const events = @import("events.zig");

pub const Event = events.Event;
pub const Decoder = @import("codecs/cbor.zig").Decoder;

/// Calls visitor.onEvent(event) and returns the number of bytes in one item.
/// Event strings are borrowed during the call.
pub fn decode(allocator: std.mem.Allocator, bytes: []const u8, visitor: anytype) !usize {
    return decodeWithQuirks(allocator, bytes, &.{}, visitor);
}

pub const decodeWithQuirks = events.decodeCbor;

pub fn validate(allocator: std.mem.Allocator, bytes: []const u8) !void {
    if (try decode(allocator, bytes, null) != bytes.len) return error.TrailingData;
}
