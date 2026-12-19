//! Human-readable formatting into caller-provided buffers.
const std = @import("std");
const time = @import("../core/time.zig");

pub fn print(buffer: []u8, comptime format: []const u8, args: anytype) ![]u8 {
    return std.mem.print(buffer, format, args);
}

/// Binary byte size with a unit, for example "1.5 MiB".
pub fn size(buffer: []u8, byte_count: usize) ![]u8 {
    const units = [_][]const u8{ "B", "KiB", "MiB", "GiB", "TiB", "PiB" };
    var value: f64 = @floatFromInt(byte_count);
    var unit: usize = 0;
    while (value >= 1024 and unit + 1 < units.len) : (unit += 1) value /= 1024;
    if (unit == 0 or value >= 100) return std.mem.print(buffer, "{d:.0} {s}", .{ value, units[unit] });
    return std.mem.print(buffer, "{d:.1} {s}", .{ value, units[unit] });
}

/// Compact duration, for example "-12.50ms" or "3.000s".
pub fn duration(buffer: []u8, d: time.Duration) ![]u8 {
    const ns = d.ns;
    const sign: []const u8 = if (ns < 0) "-" else "";
    const magnitude: u64 = @abs(ns);
    if (magnitude < std.time.ns_per_us) return std.mem.print(buffer, "{s}{d}ns", .{ sign, magnitude });
    if (magnitude < std.time.ns_per_ms) {
        const value = @as(f64, @floatFromInt(magnitude)) / @as(f64, std.time.ns_per_us);
        return std.mem.print(buffer, "{s}{d:.2}us", .{ sign, value });
    }
    if (magnitude < std.time.ns_per_s) {
        const value = @as(f64, @floatFromInt(magnitude)) / @as(f64, std.time.ns_per_ms);
        return std.mem.print(buffer, "{s}{d:.2}ms", .{ sign, value });
    }
    if (magnitude < 60 * std.time.ns_per_s) {
        const value = @as(f64, @floatFromInt(magnitude)) / @as(f64, std.time.ns_per_s);
        return std.mem.print(buffer, "{s}{d:.3}s", .{ sign, value });
    }
    const total_seconds = @divTrunc(magnitude, std.time.ns_per_s);
    const minutes = @divTrunc(total_seconds, 60);
    const seconds = @mod(total_seconds, 60);
    return std.mem.print(buffer, "{s}{d}m{d:0>2}s", .{ sign, minutes, seconds });
}

pub fn hexLower(buffer: []u8, bytes: []const u8) ![]u8 {
    return hex(buffer, bytes, "0123456789abcdef");
}

pub fn hexUpper(buffer: []u8, bytes: []const u8) ![]u8 {
    return hex(buffer, bytes, "0123456789ABCDEF");
}

fn hex(buffer: []u8, bytes: []const u8, comptime digits: []const u8) ![]u8 {
    if (buffer.len < bytes.len * 2) return error.NoSpaceLeft;
    for (bytes, 0..) |byte, i| {
        buffer[i * 2] = digits[byte >> 4];
        buffer[i * 2 + 1] = digits[byte & 0xF];
    }
    return buffer[0 .. bytes.len * 2];
}

/// Decimal digits with thousands separators, for example "1,234,567".
pub fn grouped(buffer: []u8, value: u64) ![]u8 {
    var digits_buffer: [20]u8 = undefined;
    const digits = try std.mem.print(&digits_buffer, "{d}", .{value});
    const separators = if (digits.len > 1) (digits.len - 1) / 3 else 0;
    if (buffer.len < digits.len + separators) return error.NoSpaceLeft;
    var out: usize = 0;
    for (digits, 0..) |digit, i| {
        if (i != 0 and (digits.len - i) % 3 == 0) {
            buffer[out] = ',';
            out += 1;
        }
        buffer[out] = digit;
        out += 1;
    }
    return buffer[0..out];
}

/// A ratio in [0, 1] as a percentage with one decimal, for example "42.5%".
pub fn percent(buffer: []u8, ratio: f32) ![]u8 {
    return std.mem.print(buffer, "{d:.1}%", .{ratio * 100});
}

pub fn writeSize(writer: *std.Io.Writer, byte_count: usize) !void {
    var buffer: [32]u8 = undefined;
    try writer.writeAll(try size(&buffer, byte_count));
}

pub fn writeDuration(writer: *std.Io.Writer, d: time.Duration) !void {
    var buffer: [32]u8 = undefined;
    try writer.writeAll(try duration(&buffer, d));
}

test "size and duration formatting" {
    var buffer: [32]u8 = undefined;
    try std.testing.expectEqualStrings("0 B", try size(&buffer, 0));
    try std.testing.expectEqualStrings("512 B", try size(&buffer, 512));
    try std.testing.expectEqualStrings("1.5 KiB", try size(&buffer, 1536));
    try std.testing.expectEqualStrings("2.0 MiB", try size(&buffer, 2 * 1024 * 1024));

    try std.testing.expectEqualStrings("5ns", try duration(&buffer, time.Duration.fromNs(5)));
    try std.testing.expectEqualStrings("-1.50us", try duration(&buffer, time.Duration.fromNs(-1500)));
    try std.testing.expectEqualStrings("2.00ms", try duration(&buffer, time.Duration.fromMs(2)));
    try std.testing.expectEqualStrings("1.500s", try duration(&buffer, time.Duration.fromMs(1500)));
    try std.testing.expectEqualStrings("2m05s", try duration(&buffer, time.Duration.fromSecs(125)));
}

test "hex, grouping and percent" {
    var buffer: [32]u8 = undefined;
    try std.testing.expectEqualStrings("00ff10", try hexLower(&buffer, &.{ 0, 0xFF, 0x10 }));
    try std.testing.expectEqualStrings("00FF10", try hexUpper(&buffer, &.{ 0, 0xFF, 0x10 }));
    try std.testing.expectEqualStrings("1,234,567", try grouped(&buffer, 1234567));
    try std.testing.expectEqualStrings("12", try grouped(&buffer, 12));
    try std.testing.expectEqualStrings("50.0%", try percent(&buffer, 0.5));
}

test "writer output matches buffer output" {
    var buffer: [32]u8 = undefined;
    var writer = std.Io.Writer.fixed(&buffer);
    try writeSize(&writer, 2048);
    try writeDuration(&writer, time.Duration.fromMs(3));
    try std.testing.expectEqualStrings("2.0 KiB3.00ms", writer.buffered());
}
