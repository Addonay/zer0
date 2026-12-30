//! A chunked bump allocator with nested checkpoints.
//!
//! One scratch instance is meant to live for a turn of work. Callers take a
//! mark, allocate freely, and restore the mark once transient values are
//! consumed. No allocation is ever moved, so pointers stay valid until their
//! mark is restored.
const std = @import("std");

pub const chunk_alignment = 64;
pub const max_alignment = chunk_alignment;
pub const default_chunk_size = 64 * 1024;

pub const Scratch = struct {
    backing: std.mem.Allocator,
    chunks: std.ArrayList(Chunk) = .empty,
    offset: usize = 0,
    chunk_size: usize = default_chunk_size,

    const Chunk = struct { memory: []align(chunk_alignment) u8 };

    pub const Mark = struct {
        chunk_count: usize,
        offset: usize,
    };

    pub const Error = error{ OutOfMemory, AlignmentTooLarge };

    pub fn init(backing: std.mem.Allocator) Scratch {
        return .{ .backing = backing };
    }

    pub fn initWithChunkSize(backing: std.mem.Allocator, size: usize) Scratch {
        return .{ .backing = backing, .chunk_size = @max(size, 256) };
    }

    pub fn deinit(self: *Scratch) void {
        for (self.chunks.items) |chunk| self.backing.free(chunk.memory);
        self.chunks.deinit(self.backing);
        self.* = undefined;
    }

    /// The allocator view. The view borrows `self`, which must outlive it.
    pub fn allocator(self: *Scratch) std.mem.Allocator {
        return .{ .ptr = self, .vtable = &vtable };
    }

    /// Record the current position. Marks nest and must be restored in
    /// reverse order.
    pub fn mark(self: *Scratch) Mark {
        return .{ .chunk_count = self.chunks.items.len, .offset = self.offset };
    }

    /// Release every chunk allocated after `mark` and rewind the offset.
    pub fn restore(self: *Scratch, position: Mark) void {
        std.debug.assert(position.chunk_count <= self.chunks.items.len);
        while (self.chunks.items.len > position.chunk_count) {
            const chunk = self.chunks.pop().?;
            self.backing.free(chunk.memory);
        }
        self.offset = position.offset;
    }

    /// Rewind to the beginning but keep chunks for reuse.
    pub fn clear(self: *Scratch) void {
        self.offset = 0;
    }

    /// Release all chunks.
    pub fn reset(self: *Scratch) void {
        for (self.chunks.items) |chunk| self.backing.free(chunk.memory);
        self.chunks.clearRetainingCapacity();
        self.offset = 0;
    }

    pub fn capacityBytes(self: *const Scratch) usize {
        var total: usize = 0;
        for (self.chunks.items) |chunk| total += chunk.memory.len;
        return total;
    }

    pub fn chunkCount(self: *const Scratch) usize {
        return self.chunks.items.len;
    }

    fn current(self: *Scratch) ?[]align(chunk_alignment) u8 {
        if (self.chunks.items.len == 0) return null;
        return self.chunks.items[self.chunks.items.len - 1].memory;
    }

    fn grow(self: *Scratch, minimum: usize) Error!void {
        const size = @max(self.chunk_size, minimum);
        const memory = self.backing.alignedAlloc(u8, .@"64", size) catch return error.OutOfMemory;
        self.chunks.append(self.backing, .{ .memory = memory }) catch {
            self.backing.free(memory);
            return error.OutOfMemory;
        };
        self.offset = 0;
    }

    fn allocRaw(self: *Scratch, len: usize, alignment: std.mem.Alignment) ?[*]u8 {
        const align_bytes = alignment.toByteUnits();
        if (align_bytes > max_alignment) return null;
        if (len == 0) return @ptrFromInt(align_bytes);

        var chunk = self.current() orelse {
            self.grow(len + align_bytes) catch return null;
            return self.allocRaw(len, alignment);
        };

        var start = alignment.forward(@intFromPtr(chunk.ptr) + self.offset) - @intFromPtr(chunk.ptr);
        if (start + len > chunk.len) {
            self.grow(len + align_bytes) catch return null;
            chunk = self.current().?;
            start = alignment.forward(@intFromPtr(chunk.ptr) + self.offset) - @intFromPtr(chunk.ptr);
        }
        self.offset = start + len;
        return chunk.ptr + start;
    }

    fn allocFn(ptr: *anyopaque, len: usize, alignment: std.mem.Alignment, ret_addr: usize) ?[*]u8 {
        _ = ret_addr;
        const self: *Scratch = @ptrCast(@alignCast(ptr));
        return self.allocRaw(len, alignment);
    }

    fn resizeFn(ptr: *anyopaque, memory: []u8, alignment: std.mem.Alignment, new_len: usize, ret_addr: usize) bool {
        _ = alignment;
        _ = ret_addr;
        const self: *Scratch = @ptrCast(@alignCast(ptr));
        const chunk = self.current() orelse return false;
        const base = @intFromPtr(chunk.ptr);
        const start_addr = @intFromPtr(memory.ptr);
        if (start_addr < base) return false;
        const start = start_addr - base;
        if (start + memory.len != self.offset) return false;
        if (new_len <= memory.len) {
            self.offset = start + new_len;
            return true;
        }
        if (start + new_len <= chunk.len) {
            self.offset = start + new_len;
            return true;
        }
        return false;
    }

    fn remapFn(ptr: *anyopaque, memory: []u8, alignment: std.mem.Alignment, new_len: usize, ret_addr: usize) ?[*]u8 {
        if (!resizeFn(ptr, memory, alignment, new_len, ret_addr)) return null;
        return memory.ptr;
    }

    fn freeFn(ptr: *anyopaque, memory: []u8, alignment: std.mem.Alignment, ret_addr: usize) void {
        _ = ptr;
        _ = memory;
        _ = alignment;
        _ = ret_addr;
    }

    const vtable: std.mem.Allocator.VTable = .{
        .alloc = allocFn,
        .resize = resizeFn,
        .remap = remapFn,
        .free = freeFn,
    };
};

test "scratch allocations are stable across growth" {
    var scratch = Scratch.initWithChunkSize(std.testing.allocator, 256);
    defer scratch.deinit();
    const a = scratch.allocator();
    const first = try a.alloc(u32, 8);
    for (first, 0..) |*v, i| v.* = @intCast(i);
    const big = try a.alloc(u64, 128);
    big[127] = 7;
    for (first, 0..) |v, i| try std.testing.expectEqual(@as(u32, @intCast(i)), v);
    try std.testing.expectEqual(@as(u64, 7), big[127]);
    try std.testing.expect(scratch.chunkCount() >= 2);
}

test "marks restore and reuse scratch memory" {
    var scratch = Scratch.initWithChunkSize(std.testing.allocator, 128);
    defer scratch.deinit();
    const a = scratch.allocator();
    const outer = scratch.mark();
    const kept = try a.alloc(u8, 100);
    @memset(kept, 1);
    {
        const inner = scratch.mark();
        _ = try a.alloc(u8, 1000);
        _ = try a.alloc(u8, 10);
        scratch.restore(inner);
    }
    const reused = try a.alloc(u8, 100);
    try std.testing.expectEqual(@as(usize, 0), @intFromPtr(reused.ptr) - (@intFromPtr(kept.ptr) + 100));
    scratch.restore(outer);
    try std.testing.expectEqual(@as(usize, 0), scratch.chunkCount());
}

test "scratch works as an ordinary allocator" {
    var scratch = Scratch.initWithChunkSize(std.testing.allocator, 512);
    defer scratch.deinit();
    const a = scratch.allocator();
    var list: std.ArrayList(u32) = .empty;
    defer list.deinit(a);
    for (0..100) |i| try list.append(a, @intCast(i));
    try std.testing.expectEqual(@as(usize, 100), list.items.len);
    const text = try a.dupe(u8, "hello scratch");
    try std.testing.expectEqualStrings("hello scratch", text);
}

test "scratch supports natural alignment" {
    var scratch = Scratch.initWithChunkSize(std.testing.allocator, 1024);
    defer scratch.deinit();
    const a = scratch.allocator();
    const one = try a.alloc(u8, 3);
    const wide = try a.alloc(u64, 4);
    try std.testing.expect(@intFromPtr(wide.ptr) % @alignOf(u64) == 0);
    try std.testing.expect(@intFromPtr(one.ptr) != 0);
}
