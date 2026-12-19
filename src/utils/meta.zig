//! Compile-time reflection helpers shared by the core modules.
const std = @import("std");

/// The source name of an enum value or union tag.
pub fn tagName(value: anytype) []const u8 {
    return @tagName(value);
}

/// Whether `T` declares a field named `name`.
pub fn hasField(comptime T: type, comptime name: []const u8) bool {
    return @hasField(T, name);
}

/// Whether `T` declares a declaration named `name`.
pub fn hasDecl(comptime T: type, comptime name: []const u8) bool {
    return @hasDecl(T, name);
}

/// The type of a named field.
pub fn Field(comptime T: type, comptime name: []const u8) type {
    return @FieldType(T, name);
}

/// The tag type of an enum or tagged union.
pub fn Tag(comptime T: type) type {
    return switch (@typeInfo(T)) {
        .@"enum" => T,
        .@"union" => |info| info.tag_type orelse @compileError("union " ++ @typeName(T) ++ " has no tag"),
        else => @compileError(@typeName(T) ++ " is not an enum or tagged union"),
    };
}

/// The payload type stored under `tag` in tagged union `U`.
pub fn Payload(comptime U: type, comptime tag: Tag(U)) type {
    return @FieldType(U, @tagName(tag));
}

/// An unsigned integer type of exactly `bits` bits.
pub fn UInt(comptime bits: comptime_int) type {
    if (bits < 1) @compileError("UInt needs at least one bit");
    return @Int(.unsigned, bits);
}

/// A signed integer type of exactly `bits` bits.
pub fn SInt(comptime bits: comptime_int) type {
    if (bits < 1) @compileError("SInt needs at least one bit");
    return @Int(.signed, bits);
}

/// The smallest unsigned integer that can represent every index below `len`.
/// `Index(1)` is a single bit, which is enough for the only valid index, zero.
pub fn Index(comptime len: comptime_int) type {
    if (len <= 0) @compileError("Index needs a positive length");
    var bits: comptime_int = 1;
    var capacity: comptime_int = 2;
    while (capacity < len) : (capacity *= 2) bits += 1;
    return UInt(bits);
}

/// Structural equality, including slices by content.
pub fn eql(a: anytype, b: @TypeOf(a)) bool {
    return std.meta.eql(a, b);
}

test "tags and payloads are available at comptime" {
    const U = union(enum) { none, count: u32, label: []const u8 };
    const tag_type = meta_tag: {
        break :meta_tag Tag(U);
    };
    try std.testing.expect(tag_type == std.meta.Tag(U));
    try std.testing.expect(Payload(U, .count) == u32);
    try std.testing.expect(Payload(U, .label) == []const u8);
    try std.testing.expect(Payload(U, .none) == void);
    try std.testing.expect(hasField(U, "count") and !hasField(U, "missing"));
}

test "index types grow with the length" {
    try std.testing.expect(Index(1) == u1);
    try std.testing.expect(Index(3) == u2);
    try std.testing.expect(Index(4) == u2);
    try std.testing.expect(Index(5) == u3);
    try std.testing.expect(Index(256) == u8);
    try std.testing.expect(Index(257) == u9);
}
