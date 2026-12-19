//! Counters, gauges, histograms and allocation accounting.
const std = @import("std");
const time = @import("../core/time.zig");

pub const Counter = struct {
    value: u64 = 0,

    pub fn add(self: *Counter, delta: u64) u64 {
        self.value +%= delta;
        return self.value;
    }

    pub fn increment(self: *Counter) u64 {
        return self.add(1);
    }

    pub fn get(self: *const Counter) u64 {
        return self.value;
    }

    pub fn reset(self: *Counter) void {
        self.value = 0;
    }
};

pub const Gauge = struct {
    value: i64 = 0,

    pub fn set(self: *Gauge, new: i64) void {
        self.value = new;
    }

    pub fn add(self: *Gauge, delta: i64) i64 {
        self.value += delta;
        return self.value;
    }

    pub fn get(self: *const Gauge) i64 {
        return self.value;
    }
};

pub const AllocatorStats = struct {
    total_allocated: usize = 0,
    live_bytes: usize = 0,
    peak_bytes: usize = 0,
    allocations: usize = 0,
    frees: usize = 0,
    resizes: usize = 0,
    failed_allocations: usize = 0,

    pub fn reset(self: *AllocatorStats) void {
        self.* = .{};
    }

    fn recordAlloc(self: *AllocatorStats, len: usize) void {
        self.allocations += 1;
        self.total_allocated += len;
        self.live_bytes += len;
        self.peak_bytes = @max(self.peak_bytes, self.live_bytes);
    }

    fn recordFree(self: *AllocatorStats, len: usize) void {
        self.frees += 1;
        std.debug.assert(len <= self.live_bytes);
        self.live_bytes -= len;
    }

    fn recordResize(self: *AllocatorStats, old_len: usize, new_len: usize) void {
        self.resizes += 1;
        if (new_len >= old_len) {
            const delta = new_len - old_len;
            self.total_allocated += delta;
            self.live_bytes += delta;
            self.peak_bytes = @max(self.peak_bytes, self.live_bytes);
        } else {
            self.live_bytes -= old_len - new_len;
        }
    }
};

/// An allocator wrapper that records requests and live bytes. Stats updates
/// are not synchronized, so wrap it with a lock when shared.
pub const Counting = struct {
    child: std.mem.Allocator,
    stats: *AllocatorStats,

    pub fn allocator(self: *Counting) std.mem.Allocator {
        return .{ .ptr = self, .vtable = &vtable };
    }

    fn alloc(ptr: *anyopaque, len: usize, alignment: std.mem.Alignment, ret_addr: usize) ?[*]u8 {
        const self: *Counting = @ptrCast(@alignCast(ptr));
        const memory = self.child.rawAlloc(len, alignment, ret_addr) orelse {
            self.stats.failed_allocations += 1;
            return null;
        };
        self.stats.recordAlloc(len);
        return memory;
    }

    fn resize(ptr: *anyopaque, memory: []u8, alignment: std.mem.Alignment, new_len: usize, ret_addr: usize) bool {
        const self: *Counting = @ptrCast(@alignCast(ptr));
        if (!self.child.rawResize(memory, alignment, new_len, ret_addr)) return false;
        if (new_len == 0) self.stats.recordFree(memory.len) else self.stats.recordResize(memory.len, new_len);
        return true;
    }

    fn remap(ptr: *anyopaque, memory: []u8, alignment: std.mem.Alignment, new_len: usize, ret_addr: usize) ?[*]u8 {
        const self: *Counting = @ptrCast(@alignCast(ptr));
        const result = self.child.rawRemap(memory, alignment, new_len, ret_addr) orelse return null;
        if (new_len == 0) self.stats.recordFree(memory.len) else self.stats.recordResize(memory.len, new_len);
        return result;
    }

    fn free(ptr: *anyopaque, memory: []u8, alignment: std.mem.Alignment, ret_addr: usize) void {
        const self: *Counting = @ptrCast(@alignCast(ptr));
        self.child.rawFree(memory, alignment, ret_addr);
        self.stats.recordFree(memory.len);
    }

    const vtable: std.mem.Allocator.VTable = .{
        .alloc = alloc,
        .resize = resize,
        .remap = remap,
        .free = free,
    };
};

/// A histogram with compile-time bucket bounds. The last bucket collects
/// everything above the final bound.
pub fn Histogram(comptime bounds: []const u64) type {
    comptime {
        var i: usize = 1;
        while (i < bounds.len) : (i += 1) {
            if (bounds[i] <= bounds[i - 1]) @compileError("histogram bounds must be strictly increasing");
        }
    }
    return struct {
        counts: [bounds.len + 1]u64 = @splat(0),
        total: u64 = 0,
        sum: u128 = 0,
        min_value: u64 = std.math.maxInt(u64),
        max_value: u64 = 0,

        const Self = @This();

        pub fn buckets() usize {
            return bounds.len + 1;
        }

        /// The upper bound of a bucket, or null for the overflow bucket.
        pub fn bucketUpper(index: usize) ?u64 {
            return if (index < bounds.len) bounds[index] else null;
        }

        pub fn record(self: *Self, value: u64) void {
            var lo: usize = 0;
            var hi: usize = bounds.len;
            while (lo < hi) {
                const mid = lo + (hi - lo) / 2;
                if (bounds[mid] < value) lo = mid + 1 else hi = mid;
            }
            self.counts[lo] += 1;
            self.total += 1;
            self.sum += value;
            self.min_value = @min(self.min_value, value);
            self.max_value = @max(self.max_value, value);
        }

        /// Upper bound of the bucket containing the requested percentile.
        pub fn percentile(self: *const Self, fraction: f32) ?u64 {
            if (self.total == 0) return null;
            var rank: u64 = @intFromFloat(@ceil(@as(f64, @floatFromInt(self.total)) * std.math.clamp(fraction, 0, 1)));
            if (rank == 0) rank = 1;
            var seen: u64 = 0;
            for (self.counts, 0..) |count, i| {
                seen += count;
                if (seen >= rank) return bucketUpper(i);
            }
            return null;
        }

        pub fn mean(self: *const Self) f64 {
            if (self.total == 0) return 0;
            return @as(f64, @floatFromInt(self.sum)) / @as(f64, @floatFromInt(self.total));
        }

        pub fn reset(self: *Self) void {
            self.* = .{};
        }
    };
}

/// Measures elapsed time against an explicit clock reading.
pub const Stopwatch = struct {
    started: time.Instant,

    pub fn start(now: time.Instant) Stopwatch {
        return .{ .started = now };
    }

    pub fn elapsed(self: *const Stopwatch, now: time.Instant) time.Duration {
        return now.since(self.started);
    }

    pub fn lap(self: *Stopwatch, now: time.Instant) time.Duration {
        const delta = now.since(self.started);
        self.started = now;
        return delta;
    }
};

test "counting allocator tracks live and peak bytes" {
    var stats: AllocatorStats = .{};
    var counting = Counting{ .child = std.testing.allocator, .stats = &stats };
    const allocator = counting.allocator();

    const a = try allocator.alloc(u8, 16);
    try std.testing.expectEqual(@as(usize, 16), stats.live_bytes);
    const b = try allocator.alloc(u8, 8);
    try std.testing.expectEqual(@as(usize, 24), stats.live_bytes);
    try std.testing.expectEqual(@as(usize, 24), stats.peak_bytes);
    allocator.free(a);
    try std.testing.expectEqual(@as(usize, 8), stats.live_bytes);
    allocator.free(b);
    try std.testing.expectEqual(@as(usize, 0), stats.live_bytes);
    try std.testing.expectEqual(@as(usize, 2), stats.allocations);
    try std.testing.expectEqual(@as(usize, 2), stats.frees);
}

test "histogram buckets and percentiles" {
    const H = Histogram(&.{ 10, 100, 1000 });
    var h = H{};
    for ([_]u64{ 1, 5, 10, 50, 100, 500, 5000 }) |value| h.record(value);
    try std.testing.expectEqual(@as(u64, 7), h.total);
    try std.testing.expectEqual(@as(u64, 3), h.counts[0]);
    try std.testing.expectEqual(@as(u64, 2), h.counts[1]);
    try std.testing.expectEqual(@as(u64, 1), h.counts[2]);
    try std.testing.expectEqual(@as(u64, 1), h.counts[3]);
    try std.testing.expectEqual(@as(?u64, 10), h.percentile(0.1));
    try std.testing.expectEqual(@as(?u64, 100), h.percentile(0.7));
    try std.testing.expectEqual(@as(?u64, null), h.percentile(0.99));
    try std.testing.expectEqual(@as(u64, 1), h.min_value);
    try std.testing.expectEqual(@as(u64, 5000), h.max_value);
    h.reset();
    try std.testing.expectEqual(@as(?u64, null), h.percentile(0.5));
}

test "stopwatch uses an explicit clock" {
    const start = time.Instant.fromNs(100);
    var watch = Stopwatch.start(start);
    try std.testing.expectEqual(@as(i64, 50), watch.elapsed(time.Instant.fromNs(150)).ns);
    try std.testing.expectEqual(@as(i64, 50), watch.lap(time.Instant.fromNs(150)).ns);
    try std.testing.expectEqual(@as(i64, 10), watch.elapsed(time.Instant.fromNs(160)).ns);
}
