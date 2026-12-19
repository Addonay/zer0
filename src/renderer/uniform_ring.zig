//! Aligned dynamic uniform upload ring buffer ensuring deterministic zero
//! padding between uniform blocks (spec/44-material-abi.md).
const std = @import("std");

pub const Allocation = struct {
    offset: usize,
    size: usize,
    slice: []u8,
};

pub const UniformRing = struct {
    allocator: std.mem.Allocator,
    buffer: []u8,
    alignment: usize,
    cursor: usize = 0,
    peak_bytes: usize = 0,
    uploads: u64 = 0,

    pub fn init(allocator: std.mem.Allocator, capacity_bytes: usize, alignment: usize) !UniformRing {
        const safe_align = @max(alignment, 16);
        const cap = std.mem.alignForward(usize, @max(capacity_bytes, safe_align), safe_align);
        const buf = try allocator.alloc(u8, cap);
        @memset(buf, 0);
        return .{
            .allocator = allocator,
            .buffer = buf,
            .alignment = safe_align,
        };
    }

    pub fn deinit(self: *UniformRing) void {
        self.allocator.free(self.buffer);
        self.* = undefined;
    }

    pub fn reset(self: *UniformRing) void {
        self.cursor = 0;
    }

    pub fn usedBytes(self: *const UniformRing) usize {
        return self.cursor;
    }

    /// Allocate an aligned range and write `bytes`, deterministically zeroing
    /// any trailing alignment pad bytes.
    pub fn pushBytes(self: *UniformRing, bytes: []const u8) error{OutOfSpace}!Allocation {
        const aligned_start = std.mem.alignForward(usize, self.cursor, self.alignment);
        const aligned_size = std.mem.alignForward(usize, bytes.len, self.alignment);
        if (aligned_start + aligned_size > self.buffer.len) return error.OutOfSpace;

        const dst = self.buffer[aligned_start .. aligned_start + aligned_size];
        @memset(dst, 0);
        @memcpy(dst[0..bytes.len], bytes);
        self.cursor = aligned_start + aligned_size;
        self.peak_bytes = @max(self.peak_bytes, self.cursor);
        self.uploads += 1;
        return .{
            .offset = aligned_start,
            .size = bytes.len,
            .slice = dst[0..bytes.len],
        };
    }

    pub fn push(self: *UniformRing, value: anytype) error{OutOfSpace}!Allocation {
        return self.pushBytes(std.mem.asBytes(&value));
    }
};

test "uniform ring aligns blocks to backend stride and zeroes padding bytes" {
    var ring = try UniformRing.init(std.testing.allocator, 1024, 256);
    defer ring.deinit();

    const a = try ring.push([4]f32{ 1, 2, 3, 4 });
    const b = try ring.push([4]f32{ 5, 6, 7, 8 });
    try std.testing.expectEqual(@as(usize, 0), a.offset);
    try std.testing.expectEqual(@as(usize, 256), b.offset);
    try std.testing.expectEqual(@as(u8, 0), ring.buffer[200]); // zero padding
    ring.reset();
    try std.testing.expectEqual(@as(usize, 0), ring.usedBytes());
}
