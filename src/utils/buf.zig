//! Bounded buffers and growable byte builders.
const std = @import("std");

/// A fixed buffer with a written prefix.
pub const Buffer = struct {
    data: []u8,
    len: usize = 0,

    pub fn init(data: []u8) Buffer {
        return .{ .data = data };
    }

    pub fn written(self: *const Buffer) []u8 {
        return self.data[0..self.len];
    }

    pub fn remaining(self: *Buffer) []u8 {
        return self.data[self.len..];
    }

    pub fn isEmpty(self: *const Buffer) bool {
        return self.len == 0;
    }

    pub fn clear(self: *Buffer) void {
        self.len = 0;
    }

    pub fn append(self: *Buffer, byte: u8) !void {
        if (self.len == self.data.len) return error.NoSpaceLeft;
        self.data[self.len] = byte;
        self.len += 1;
    }

    pub fn appendSlice(self: *Buffer, bytes: []const u8) !void {
        if (bytes.len > self.data.len - self.len) return error.NoSpaceLeft;
        @memcpy(self.data[self.len..][0..bytes.len], bytes);
        self.len += bytes.len;
    }

    pub fn print(self: *Buffer, comptime format: []const u8, args: anytype) ![]u8 {
        const out = try std.mem.print(self.remaining(), format, args);
        self.len += out.len;
        return out;
    }

    /// A writer over the remaining capacity. Call `finish` to commit.
    pub fn writer(self: *Buffer) Writer {
        return Writer.init(self);
    }
};

pub const Writer = struct {
    buffer: *Buffer,
    inner: std.Io.Writer,

    pub fn init(buffer: *Buffer) Writer {
        return .{ .buffer = buffer, .inner = std.Io.Writer.fixed(buffer.remaining()) };
    }

    pub fn writer(self: *Writer) *std.Io.Writer {
        return &self.inner;
    }

    /// Commit the bytes written through the inner writer.
    pub fn finish(self: *Writer) []u8 {
        self.buffer.len += self.inner.end;
        return self.buffer.written();
    }
};

/// A growable byte builder owned by one allocator.
pub const SliceBuilder = struct {
    allocator: std.mem.Allocator,
    list: std.ArrayList(u8) = .empty,

    pub fn init(allocator: std.mem.Allocator) SliceBuilder {
        return .{ .allocator = allocator };
    }

    pub fn deinit(self: *SliceBuilder) void {
        self.list.deinit(self.allocator);
        self.* = undefined;
    }

    pub fn items(self: *const SliceBuilder) []const u8 {
        return self.list.items;
    }

    pub fn len(self: *const SliceBuilder) usize {
        return self.list.items.len;
    }

    pub fn clearRetainingCapacity(self: *SliceBuilder) void {
        self.list.clearRetainingCapacity();
    }

    pub fn append(self: *SliceBuilder, byte: u8) !void {
        try self.list.append(self.allocator, byte);
    }

    pub fn appendSlice(self: *SliceBuilder, bytes: []const u8) !void {
        try self.list.appendSlice(self.allocator, bytes);
    }

    pub fn print(self: *SliceBuilder, comptime format: []const u8, args: anytype) ![]u8 {
        const needed = std.fmt.count(format, args);
        const dest = try self.list.addManyAsSlice(self.allocator, needed);
        errdefer self.list.shrinkRetainingCapacity(self.list.items.len - needed);
        const written = try std.mem.print(dest, format, args);
        std.debug.assert(written.len == needed);
        return written;
    }

    pub fn toOwnedSlice(self: *SliceBuilder) ![]u8 {
        return self.list.toOwnedSlice(self.allocator);
    }
};

test "bounded buffer reports overflow" {
    var storage: [4]u8 = undefined;
    var buffer = Buffer.init(&storage);
    try buffer.appendSlice("abc");
    try buffer.append('d');
    try std.testing.expectError(error.NoSpaceLeft, buffer.append('e'));
    try std.testing.expectEqualStrings("abcd", buffer.written());

    var w = Buffer.init(&storage);
    w.clear();
    var writer = w.writer();
    try writer.writer().writeAll("xy");
    try std.testing.expectEqualStrings("xy", writer.finish());
    try std.testing.expectEqual(@as(usize, 2), w.len);

    buffer.clear();
    try std.testing.expectEqualStrings("7!", try buffer.print("{d}!", .{7}));
    try std.testing.expectEqualStrings("7!", buffer.written());
}

test "slice builder grows and formats" {
    var builder = SliceBuilder.init(std.testing.allocator);
    defer builder.deinit();
    try builder.appendSlice("count=");
    _ = try builder.print("{d}", .{42});
    try builder.append(';');
    try std.testing.expectEqualStrings("count=42;", builder.items());
    const owned = try builder.toOwnedSlice();
    defer std.testing.allocator.free(owned);
    try std.testing.expectEqualStrings("count=42;", owned);
}
