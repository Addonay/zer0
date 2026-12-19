//! Assertions and diagnostics that make failures readable.
const std = @import("std");
const builtin = @import("builtin");

pub const is_debug = builtin.mode == .Debug;

pub fn assert(ok: bool) void {
    std.debug.assert(ok);
}

pub fn assertEqual(expected: anytype, actual: @TypeOf(expected)) void {
    if (std.meta.eql(expected, actual)) return;
    std.debug.panic("assertion failed: expected {any}, found {any}", .{ expected, actual });
}

pub fn assertSliceEqual(comptime T: type, expected: []const T, actual: []const T) void {
    if (std.mem.eql(T, expected, actual)) return;
    std.debug.panic("assertion failed: expected {any}, found {any}", .{ expected, actual });
}

pub fn unreachableWith(message: []const u8) noreturn {
    std.debug.panic("{s}", .{message});
}

/// Only prints in Debug builds. Arguments are not evaluated in other modes.
pub fn trace(comptime format: []const u8, args: anytype) void {
    if (comptime is_debug) std.debug.print(format ++ "\n", args);
}

/// Classic hex dump with an ASCII column.
pub fn dumpHex(bytes: []const u8) void {
    var index: usize = 0;
    while (index < bytes.len) : (index += 16) {
        const end = @min(index + 16, bytes.len);
        std.debug.print("{x:0>8}  ", .{index});
        for (bytes[index..end]) |byte| std.debug.print("{x:0>2} ", .{byte});
        var padding = end - index;
        while (padding < 16) : (padding += 1) std.debug.print("   ", .{});
        std.debug.print(" |", .{});
        for (bytes[index..end]) |byte| {
            std.debug.print("{c}", .{if (std.ascii.isPrint(byte)) byte else '.'});
        }
        std.debug.print("|\n", .{});
    }
}

pub fn typeName(comptime T: type) []const u8 {
    return @typeName(T);
}

test "assertions and names" {
    assert(true);
    assertEqual(@as(u32, 3), 3);
    assertSliceEqual(u8, "abc", "abc");
    try std.testing.expect(std.mem.indexOf(u8, typeName(u32), "u32") != null);
}
