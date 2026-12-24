// Copyright 2017 The Wuffs Authors. SPDX-License-Identifier: Apache-2.0 OR MIT

const std = @import("std");
const base = @import("base.zig");
const IoBuffer = base.IoBuffer;

pub const DecodeError = error{
    UnsupportedFormat,
    UnsupportedPixelFormat,
    InvalidImage,
    BufferTooSmall,
    OverlappingBuffers,
    InputBufferTooSmall,
    ReadFailed,
    TruncatedInput,
    OutOfMemory,
    DecompressFailed,
    MaxSizeExceeded,
};

pub const DynIoBuffer = struct {
    buf: IoBuffer = .{},
    max_incl: usize,

    pub fn init(max_incl: usize) DynIoBuffer {
        return .{ .buf = .{}, .max_incl = max_incl };
    }

    pub fn deinit(self: *DynIoBuffer, allocator: std.mem.Allocator) void {
        if (self.buf.data.len > 0) {
            allocator.free(self.buf.data);
        }
        self.buf = .{};
    }

    pub fn grow(self: *DynIoBuffer, allocator: std.mem.Allocator, min_incl: usize) DecodeError!void {
        if (min_incl <= self.buf.data.len) return;
        if (min_incl > self.max_incl) return error.MaxSizeExceeded;
        var new_len = @min(self.max_incl, @max(self.buf.data.len, 4096));
        while (new_len < min_incl) {
            new_len = @min(self.max_incl, new_len *| 2);
            if (new_len < min_incl and new_len == self.max_incl) return error.MaxSizeExceeded;
        }
        const new_mem = try allocator.alloc(u8, new_len);
        if (self.buf.meta.wi > 0) {
            @memcpy(new_mem[0..self.buf.meta.wi], self.buf.data[0..self.buf.meta.wi]);
        }
        if (self.buf.data.len > 0) {
            allocator.free(self.buf.data);
        }
        self.buf.data = new_mem;
    }
};

pub const QuirkSetting = struct { key: u32, value: u64 = 1 };
