//! A borrowed slice or a bounded, refillable window over an std.Io.Reader.
const std = @import("std");
const base = @import("base.zig");
const DecodeError = @import("common.zig").DecodeError;

pub const Input = @This();
buf: base.IoBuffer,
reader: ?*std.Io.Reader = null,

pub fn memory(bytes: []const u8) Input {
    return .{ .buf = base.IoBuffer.fromConstSlice(bytes) };
}

pub fn stream(reader: *std.Io.Reader, window: []u8) Input {
    return .{ .buf = base.IoBuffer.fromSlice(window), .reader = reader };
}

pub fn refill(self: *Input) DecodeError!void {
    if (self.buf.meta.closed) return error.TruncatedInput;
    _ = self.buf.compact();
    if (self.buf.writerLength() == 0) return error.InputBufferTooSmall;
    var dst = [_][]u8{self.buf.writerSlice()};
    const n = self.reader.?.readVec(&dst) catch |err| switch (err) {
        error.EndOfStream => {
            self.buf.meta.closed = true;
            return;
        },
        error.ReadFailed => return error.ReadFailed,
    };
    self.buf.meta.wi += n;
}

/// Metadata and embedded images use absolute offsets, even after compaction.
pub fn advance(self: *Input, position: u64) DecodeError!void {
    if (position < self.buf.readerPosition()) return error.InvalidImage;
    while (position > self.buf.writerPosition()) {
        self.buf.meta.ri = self.buf.meta.wi;
        try self.refill();
    }
    self.buf.meta.ri = @intCast(position - self.buf.meta.pos);
}
