//! Reuse-gated raster cache promoting layers only after repeated reuse and
//! bounded physical memory budget, tracking acceptable scale ranges (repaint at
//! rest after zoom), and keying backdrop caches by input version (spec/13-scene.md).
const std = @import("std");
const ids = @import("ids.zig");

pub const CacheKey = struct {
    content_hash: u64,
    backdrop_version: u64 = 0, // 0 = no backdrop dependency
};

pub const CacheEntry = struct {
    id: ids.CacheId,
    key: CacheKey,
    width_px: u32,
    height_px: u32,
    bytes: usize,
    scale: f32,
    min_acceptable_scale: f32,
    max_acceptable_scale: f32,
    last_used_frame: u64,
    promoted: bool,
};

pub const LookupResult = union(enum) {
    hit: ids.CacheId,
    miss_not_promoted: u32, // observed hits so far
    miss_scale_out_of_range,
    miss_backdrop_stale,
    miss_new,
};

pub const RasterCache = struct {
    allocator: std.mem.Allocator,
    entries: std.ArrayList(CacheEntry) = .empty,
    seen_counts: std.AutoHashMapUnmanaged(u64, u32) = .empty,
    budget_bytes: usize,
    used_bytes: usize = 0,
    min_reuse_to_promote: u32 = 2,
    max_entry_bytes: usize = 16 * 1024 * 1024,
    next_slot: u32 = 1,
    hits: u64 = 0,
    misses: u64 = 0,
    promotions: u64 = 0,
    evictions: u64 = 0,

    pub fn init(allocator: std.mem.Allocator, budget_bytes: usize) RasterCache {
        return .{ .allocator = allocator, .budget_bytes = budget_bytes };
    }

    pub fn deinit(self: *RasterCache) void {
        self.entries.deinit(self.allocator);
        self.seen_counts.deinit(self.allocator);
        self.* = undefined;
    }

    pub fn lookupOrRecord(
        self: *RasterCache,
        key: CacheKey,
        scale: f32,
        frame_number: u64,
    ) !LookupResult {
        for (self.entries.items) |*e| {
            if (e.key.content_hash != key.content_hash) continue;
            if (e.key.backdrop_version != key.backdrop_version) {
                self.misses += 1;
                return .miss_backdrop_stale;
            }
            if (scale < e.min_acceptable_scale or scale > e.max_acceptable_scale) {
                self.misses += 1;
                return .miss_scale_out_of_range;
            }
            e.last_used_frame = frame_number;
            self.hits += 1;
            return .{ .hit = e.id };
        }

        self.misses += 1;
        const gop = try self.seen_counts.getOrPut(self.allocator, key.content_hash);
        if (!gop.found_existing) {
            gop.value_ptr.* = 1;
            return .miss_new;
        }
        gop.value_ptr.* += 1;
        return .{ .miss_not_promoted = gop.value_ptr.* };
    }

    /// Promote an entry only when observed reuse threshold and byte limits allow.
    pub fn tryPromote(
        self: *RasterCache,
        key: CacheKey,
        width_px: u32,
        height_px: u32,
        bytes_per_pixel: usize,
        scale: f32,
        frame_number: u64,
    ) !?ids.CacheId {
        const seen = self.seen_counts.get(key.content_hash) orelse 0;
        if (seen < self.min_reuse_to_promote) return null;
        const bytes = @as(usize, width_px) *| @as(usize, height_px) *| bytes_per_pixel;
        if (bytes == 0 or bytes > self.max_entry_bytes or bytes > self.budget_bytes) return null;

        // Replace stale entry for same content hash first.
        var i: usize = 0;
        while (i < self.entries.items.len) {
            if (self.entries.items[i].key.content_hash == key.content_hash) {
                const old = self.entries.orderedRemove(i);
                self.used_bytes -= old.bytes;
            } else {
                i += 1;
            }
        }

        while (self.used_bytes + bytes > self.budget_bytes and self.entries.items.len > 0) {
            self.evictOldest();
        }

        const slot = self.next_slot;
        self.next_slot += 1;
        const id = ids.CacheId.init(slot, 1);
        try self.entries.append(self.allocator, .{
            .id = id,
            .key = key,
            .width_px = width_px,
            .height_px = height_px,
            .bytes = bytes,
            .scale = scale,
            .min_acceptable_scale = scale * 0.9,
            .max_acceptable_scale = scale * 1.1,
            .last_used_frame = frame_number,
            .promoted = true,
        });
        self.used_bytes += bytes;
        self.promotions += 1;
        return id;
    }

    fn evictOldest(self: *RasterCache) void {
        if (self.entries.items.len == 0) return;
        var oldest_idx: usize = 0;
        for (self.entries.items, 0..) |e, i| {
            if (e.last_used_frame < self.entries.items[oldest_idx].last_used_frame) {
                oldest_idx = i;
            }
        }
        const removed = self.entries.orderedRemove(oldest_idx);
        self.used_bytes -= removed.bytes;
        self.evictions += 1;
    }
};

test "raster cache gates promotion on reuse, checks scale and backdrop version, and evicts LRU" {
    var rc = RasterCache.init(std.testing.allocator, 1024);
    defer rc.deinit();
    const k1: CacheKey = .{ .content_hash = 10, .backdrop_version = 1 };

    // First view cannot promote yet.
    try std.testing.expectEqual(LookupResult.miss_new, try rc.lookupOrRecord(k1, 2.0, 1));
    try std.testing.expect((try rc.tryPromote(k1, 10, 10, 4, 2.0, 1)) == null);

    // Second view hits threshold and promotes.
    _ = try rc.lookupOrRecord(k1, 2.0, 2);
    const id = (try rc.tryPromote(k1, 10, 10, 4, 2.0, 2)).?;
    try std.testing.expect(id.isValid());
    try std.testing.expectEqual(id, (try rc.lookupOrRecord(k1, 2.05, 3)).hit);

    // Zoom past tolerance or stale backdrop version invalidates cache hit.
    try std.testing.expectEqual(LookupResult.miss_scale_out_of_range, try rc.lookupOrRecord(k1, 3.0, 4));
    try std.testing.expectEqual(LookupResult.miss_backdrop_stale, try rc.lookupOrRecord(.{ .content_hash = 10, .backdrop_version = 2 }, 2.0, 4));

    // Large entry evicts oldest to stay within 1024-byte budget.
    const k2: CacheKey = .{ .content_hash = 20 };
    _ = try rc.lookupOrRecord(k2, 1.0, 5);
    _ = try rc.lookupOrRecord(k2, 1.0, 6);
    _ = try rc.tryPromote(k2, 15, 15, 4, 1.0, 6); // 900 bytes
    try std.testing.expectEqual(@as(u64, 1), rc.evictions);
    try std.testing.expect(rc.used_bytes <= rc.budget_bytes);
}
