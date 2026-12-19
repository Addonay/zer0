//! Allocation helpers over `std.mem.Allocator`.
const std = @import("std");

pub const Allocator = std.mem.Allocator;
pub const Alignment = std.mem.Alignment;

pub const empty: []const u8 = &.{};

pub fn create(comptime T: type, allocator: Allocator) !*T {
    return allocator.create(T);
}

/// Allocate `T` and initialize it with its default field values.
pub fn createDefault(comptime T: type, allocator: Allocator) !*T {
    const ptr = try allocator.create(T);
    ptr.* = std.mem.zeroes(T);
    return ptr;
}

pub fn destroy(allocator: Allocator, ptr: anytype) void {
    allocator.destroy(ptr);
}

pub fn dupe(comptime T: type, allocator: Allocator, slice: []const T) ![]T {
    return allocator.dupe(T, slice);
}

pub fn dupeZ(comptime T: type, allocator: Allocator, slice: []const T) ![:0]T {
    return allocator.dupeSentinel(T, slice, 0);
}

pub fn allocArray(comptime T: type, allocator: Allocator, len: usize) ![]T {
    return allocator.alloc(T, len);
}

pub fn freeSlice(allocator: Allocator, slice: anytype) void {
    allocator.free(slice);
}

/// Reallocate a slice, preserving its contents. Returns a shorter or longer
/// slice owned by the caller.
pub fn resizeSlice(comptime T: type, allocator: Allocator, slice: []T, new_len: usize) ![]T {
    return allocator.realloc(slice, new_len);
}

pub fn asBytes(slice: anytype) @TypeOf(std.mem.sliceAsBytes(slice)) {
    return std.mem.sliceAsBytes(slice);
}

pub fn fixedBuffer(buffer: []u8) std.heap.FixedBufferAllocator {
    return .init(buffer);
}

pub fn arena(child: Allocator) std.heap.ArenaAllocator {
    return .init(child);
}

pub fn isAligned(ptr: anytype, comptime alignment: usize) bool {
    return @intFromPtr(ptr) % alignment == 0;
}

pub fn offsetOf(comptime T: type, comptime field: []const u8) usize {
    return @offsetOf(T, field);
}

test "typed allocation round trip" {
    const allocator = std.testing.allocator;
    const p = try createDefault(u32, allocator);
    defer destroy(allocator, p);
    try std.testing.expectEqual(@as(u32, 0), p.*);

    const original = [_]u8{ 'z', 'e', 'r', 0 };
    const copy = try dupe(u8, allocator, &original);
    defer freeSlice(allocator, copy);
    try std.testing.expectEqualSlices(u8, &original, copy);

    const term = try dupeZ(u8, allocator, "zero");
    defer freeSlice(allocator, term);
    try std.testing.expectEqualStrings("zero", term);
    try std.testing.expectEqual(@as(u8, 0), term[4]);

    var buf = try allocArray(usize, allocator, 4);
    defer freeSlice(allocator, buf);
    buf = try resizeSlice(usize, allocator, buf, 8);
    buf[7] = 9;
    try std.testing.expectEqual(@as(usize, 9), buf[7]);
}

test "fixed buffer runs out deterministically" {
    var storage: [32]u8 = undefined;
    var fba = fixedBuffer(&storage);
    const allocator = fba.allocator();
    const first = try allocator.alloc(u8, 24);
    try std.testing.expectError(error.OutOfMemory, allocator.alloc(u8, 16));
    try std.testing.expect(first.len == 24);
}
