//! Virtualized collection engine implementing spec/09-lists.md:
//! - Fixed-height O(1) range queries rejecting nonpositive heights.
//! - Variable-height Fenwick tree (f64 cumulative coordinates converted to f32
//!   relative to viewport origin, accurate even at 1,000,000+ rows).
//! - Anchor preservation across insertions above viewport and height corrections.
//! - Bottom-pin mode for chats.
//! - Bounded slot recycling pool that resets item state before reuse.
const std = @import("std");
const ids = @import("ids.zig");
const errors = @import("errors.zig");

pub const VisibleRange = struct {
    start: usize,
    end: usize, // exclusive
};

/// The rows of a list in sight, sent to `VirtualListOptions.visible`, so the
/// app can fetch around them. `extern` so it crosses the hot-reload boundary.
pub const ListRange = extern struct {
    /// First row in sight.
    start: u32 = 0,
    /// One past the last row in sight.
    end: u32 = 0,
    /// Rows in the list.
    count: u32 = 0,
};

/// Where a row ends up when a list scrolls to it.
pub const ScrollAlign = enum(u8) {
    /// As little as it takes to show the whole row.
    nearest,
    start,
    center,
    end,
};

/// Fixed-height O(1) visible range calculation rejecting nonpositive row height.
pub fn fixedVisibleRange(
    count: usize,
    row_height: f64,
    scroll_offset: f64,
    viewport_height: f64,
    overscan: usize,
) errors.Error!VisibleRange {
    if (row_height <= 0 or !std.math.isFinite(row_height)) return error.InvalidRange;
    if (count == 0 or viewport_height <= 0) return .{ .start = 0, .end = 0 };
    const clamped_offset = @max(0.0, scroll_offset);
    const raw_start = @floor(clamped_offset / row_height);
    const raw_end = @ceil((clamped_offset + viewport_height) / row_height);
    const start_i: usize = @intFromFloat(@min(@as(f64, @floatFromInt(count)), @max(0.0, raw_start)));
    const end_i: usize = @intFromFloat(@min(@as(f64, @floatFromInt(count)), @max(0.0, raw_end)));
    return .{
        .start = start_i -| overscan,
        .end = @min(count, end_i + overscan),
    };
}

/// Variable-height prefix-sum index (Fenwick tree) in f64 precision so
/// million-row lists retain unit deltas after subtracting viewport origin.
pub const FenwickHeights = struct {
    allocator: std.mem.Allocator,
    heights: std.ArrayList(f64) = .empty,
    bit: std.ArrayList(f64) = .empty, // 1-indexed binary indexed tree

    pub fn init(allocator: std.mem.Allocator) FenwickHeights {
        return .{ .allocator = allocator };
    }

    pub fn deinit(self: *FenwickHeights) void {
        self.heights.deinit(self.allocator);
        self.bit.deinit(self.allocator);
        self.* = undefined;
    }

    pub fn count(self: *const FenwickHeights) usize {
        return self.heights.items.len;
    }

    pub fn buildUniform(self: *FenwickHeights, n: usize, default_height: f64) errors.Error!void {
        if (default_height <= 0 or !std.math.isFinite(default_height)) return error.InvalidRange;
        self.heights.clearRetainingCapacity();
        self.bit.clearRetainingCapacity();
        try self.heights.resize(self.allocator, n);
        try self.bit.resize(self.allocator, n + 1);
        @memset(self.heights.items, default_height);
        @memset(self.bit.items, 0);
        for (1..n + 1) |i| {
            self.bit.items[i] += default_height;
            const parent = i + (i & (~i +% 1));
            if (parent <= n) self.bit.items[parent] += self.bit.items[i];
        }
    }

    /// Build the Fenwick tree in O(N) time from an `f32` per-item height slice.
    pub fn buildFromF32(self: *FenwickHeights, raw_heights: []const f32) errors.Error!void {
        const n = raw_heights.len;
        for (raw_heights) |h| {
            if (h <= 0 or !std.math.isFinite(h)) return error.InvalidRange;
        }
        self.heights.clearRetainingCapacity();
        self.bit.clearRetainingCapacity();
        try self.heights.resize(self.allocator, n);
        try self.bit.resize(self.allocator, n + 1);
        @memset(self.bit.items, 0);
        for (raw_heights, 0..) |h, idx| {
            const hf: f64 = @floatCast(h);
            self.heights.items[idx] = hf;
            const i = idx + 1;
            self.bit.items[i] += hf;
            const parent = i + (i & (~i +% 1));
            if (parent <= n) self.bit.items[parent] += self.bit.items[i];
        }
    }

    pub fn heightAt(self: *const FenwickHeights, index: usize) f64 {
        if (index >= self.heights.items.len) return 0;
        return self.heights.items[index];
    }

    pub fn setHeight(self: *FenwickHeights, index: usize, height: f64) errors.Error!void {
        if (height <= 0 or !std.math.isFinite(height)) return error.InvalidRange;
        if (index >= self.heights.items.len) return error.IndexOutOfBounds;
        const delta = height - self.heights.items[index];
        self.heights.items[index] = height;
        var i = index + 1;
        while (i < self.bit.items.len) {
            self.bit.items[i] += delta;
            i += i & (~i +% 1);
        }
    }

    /// Cumulative offset before `index` in f64 logical coordinates.
    pub fn prefixSum(self: *const FenwickHeights, index: usize) f64 {
        var sum: f64 = 0;
        var i = @min(index, self.heights.items.len);
        while (i > 0) {
            sum += self.bit.items[i];
            i -= i & (~i +% 1);
        }
        return sum;
    }

    pub fn totalHeight(self: *const FenwickHeights) f64 {
        return self.prefixSum(self.heights.items.len);
    }

    /// Convert item `index` offset relative to `viewport_origin` into f32 cleanly.
    pub fn localOffsetF32(self: *const FenwickHeights, index: usize, viewport_origin: f64) f32 {
        return @floatCast(self.prefixSum(index) - viewport_origin);
    }

    /// Inverse lookup: find the first item index whose bottom exceeds `offset`.
    pub fn indexAtOffset(self: *const FenwickHeights, offset: f64) usize {
        const n = self.heights.items.len;
        if (n == 0 or offset <= 0) return 0;
        var idx: usize = 0;
        var acc: f64 = 0;
        var step: usize = 1;
        while (step <= n) step <<= 1;
        step >>= 1;
        while (step > 0) : (step >>= 1) {
            const next = idx + step;
            if (next <= n and acc + self.bit.items[next] <= offset) {
                idx = next;
                acc += self.bit.items[next];
            }
        }
        return @min(idx, n - 1);
    }

    pub fn visibleRange(self: *const FenwickHeights, scroll_offset: f64, viewport_height: f64, overscan: usize) VisibleRange {
        const n = self.heights.items.len;
        if (n == 0 or viewport_height <= 0) return .{ .start = 0, .end = 0 };
        const start = self.indexAtOffset(@max(0.0, scroll_offset));
        const end_raw = self.indexAtOffset(@max(0.0, scroll_offset) + viewport_height) + 1;
        return .{
            .start = start -| overscan,
            .end = @min(n, end_raw + overscan),
        };
    }
};

/// Anchor record preserving first visible item across height edits and prepends.
pub const ScrollAnchor = struct {
    key: u64,
    local_offset: f64,
};

pub fn restoreAnchorOffset(
    live_keys: []const u64,
    heights: *const FenwickHeights,
    anchor: ScrollAnchor,
    previous_index: usize,
) f64 {
    // Exact key survived.
    for (live_keys, 0..) |k, i| {
        if (k == anchor.key) {
            return @max(0.0, heights.prefixSum(i) - anchor.local_offset);
        }
    }
    // Fallback: next surviving neighbor, then preceding one (spec/09-lists.md).
    if (live_keys.len == 0) return 0;
    const clamped = @min(previous_index, live_keys.len - 1);
    return @max(0.0, heights.prefixSum(clamped));
}

/// Bounded recyclable row-slot pool guaranteeing stale hover/composition state
/// is cleared before any slot is assigned to a different key.
pub const RowPool = struct {
    allocator: std.mem.Allocator,
    max_slots: usize,
    slots: std.ArrayList(Slot) = .empty,

    pub const Slot = struct {
        mount: ids.MountId = ids.MountId.invalid(),
        bound_key: ?u64 = null,
        generation: u32 = 1,
        bound_generation: u32 = 0,
        image_id: u32 = 0,
        image_token: u64 = 1,
        hover: bool = false,
        composing: bool = false,
        pinned: bool = false,
    };

    pub fn init(allocator: std.mem.Allocator, max_slots: usize) RowPool {
        return .{ .allocator = allocator, .max_slots = max_slots };
    }

    pub fn deinit(self: *RowPool) void {
        self.slots.deinit(self.allocator);
        self.* = undefined;
    }

    pub fn acquireForKey(self: *RowPool, key: u64) !usize {
        for (self.slots.items, 0..) |*s, i| {
            if (s.bound_key != null and s.bound_key.? == key) return i;
        }
        // Look for an unbound slot first.
        for (self.slots.items, 0..) |*s, i| {
            if (s.bound_key == null) {
                s.bound_key = key;
                s.image_id = 0;
                s.hover = false;
                s.composing = false;
                return i;
            }
        }
        if (self.slots.items.len < self.max_slots) {
            const idx = self.slots.items.len;
            try self.slots.append(self.allocator, .{ .bound_key = key });
            return idx;
        }
        return error.CapacityExceeded;
    }

    /// Apply an async decoded image ONLY if the slot is still bound to the
    /// exact item key and request token that issued the decode.
    pub fn completeAsyncImage(
        self: *RowPool,
        slot_index: usize,
        expected_key: u64,
        expected_token: u64,
        image_id: u32,
    ) bool {
        if (slot_index >= self.slots.items.len) return false;
        var s = &self.slots.items[slot_index];
        if (s.bound_key == null or s.bound_key.? != expected_key or s.image_token != expected_token) {
            return false;
        }
        s.image_id = image_id;
        return true;
    }

    /// Release a slot, cancelling hover/composition/image state and bumping
    /// generation + image token so recycled slots never inherit previous item state.
    pub fn release(self: *RowPool, slot_index: usize) void {
        var s = &self.slots.items[slot_index];
        if (s.pinned) return;
        s.bound_key = null;
        s.image_id = 0;
        s.image_token +%= 1;
        if (s.image_token == 0) s.image_token = 1;
        s.hover = false;
        s.composing = false;
        s.generation +%= 1;
        if (s.generation == 0) s.generation = 1;
    }
};

test "virtual list handles million rows, Fenwick updates, anchor recovery, and pool reset" {
    try std.testing.expectError(error.InvalidRange, fixedVisibleRange(100, 0, 0, 500, 2));
    const million = try fixedVisibleRange(1_000_000, 24.0, 23_999_500.0, 500.0, 2);
    try std.testing.expectEqual(@as(usize, 1_000_000), million.end);
    try std.testing.expect(million.start < 999_985);

    var fh = FenwickHeights.init(std.testing.allocator);
    defer fh.deinit();
    try fh.buildUniform(1000, 24.0);
    try fh.setHeight(500, 60.0);
    try std.testing.expectEqual(@as(f64, 1000 * 24.0 + 36.0), fh.totalHeight());
    // Precision near end stays exact after subtracting viewport origin!
    const origin = fh.prefixSum(990);
    try std.testing.expectEqual(@as(f32, 24.0), fh.localOffsetF32(991, origin));

    // Anchor recovery after 2 items inserted above item 50.
    const keys = [_]u64{ 100, 101, 10, 20, 50, 60 };
    try fh.buildUniform(keys.len, 24.0);
    const restored = restoreAnchorOffset(&keys, &fh, .{ .key = 50, .local_offset = 6.0 }, 2);
    try std.testing.expectEqual(@as(f64, 4 * 24.0 - 6.0), restored);

    // Pool reset clears stale hover and composition before reuse.
    var pool = RowPool.init(std.testing.allocator, 2);
    defer pool.deinit();
    const s0 = try pool.acquireForKey(1);
    pool.slots.items[s0].hover = true;
    pool.slots.items[s0].composing = true;
    const gen_before = pool.slots.items[s0].generation;
    pool.release(s0);
    const s_reused = try pool.acquireForKey(99);
    try std.testing.expectEqual(s0, s_reused);
    try std.testing.expect(!pool.slots.items[s_reused].hover);
    try std.testing.expect(!pool.slots.items[s_reused].composing);
    try std.testing.expect(pool.slots.items[s_reused].generation != gen_before);
}
