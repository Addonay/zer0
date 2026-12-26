//! Keyed async query cache (SWR / TanStack-Query-class layer) built over
//! `core.time.Clock`, `utils.budget.Budget`, and `resource.JoinCoordinator`:
//! stale-while-revalidate freshness, tag invalidation, deduplicated in-flight
//! fetches, GC eviction, seeding/prefetch, and hard memory-budget enforcement.
const std = @import("std");
const core = @import("../../core/root.zig");
const utils = @import("../../utils/root.zig");
const ids = @import("../../reactive/ids.zig");
const resource = @import("../../reactive/resource.zig");

pub const CacheStatus = enum {
    empty,
    loading,
    fresh,
    stale,
    refreshing,
    failed,
};

pub const QueryOptions = struct {
    stale_time: core.time.Duration = core.time.Duration.fromSecs(30),
    gc_time: core.time.Duration = core.time.Duration.fromSecs(300),
    tag: u64 = 0,
    estimated_bytes: usize = 64,
};

pub const QueryFetchDecision = struct {
    should_fetch: bool,
    request_id: ?ids.RequestId,
    status: CacheStatus,
};

pub fn CacheEntry(comptime T: type) type {
    return struct {
        key: u64,
        tag: u64 = 0,
        status: CacheStatus = .empty,
        value: ?T = null,
        error_reason: ?resource.Failure = null,
        fetched_at: core.time.Instant = .{},
        last_accessed: core.time.Instant = .{},
        stale_time: core.time.Duration = core.time.Duration.fromSecs(30),
        gc_time: core.time.Duration = core.time.Duration.fromSecs(300),
        estimated_bytes: usize = 0,
        subscribers: usize = 0,
        active_request: ?ids.RequestId = null,
        invalidated: bool = false,
        revision: u64 = 0,
    };
}

/// Complete keyed async query cache with SWR, tags, dedupe, and GC eviction.
pub fn QueryCache(comptime T: type) type {
    return struct {
        allocator: std.mem.Allocator,
        clock: core.time.Clock,
        budget: utils.budget.Budget,
        joiner: resource.JoinCoordinator,
        entries: std.AutoHashMap(u64, CacheEntry(T)),
        destructor: ?*const fn (std.mem.Allocator, T) void = null,
        evicted_count: u64 = 0,
        hit_count: u64 = 0,
        miss_count: u64 = 0,

        const Self = @This();

        pub fn init(allocator: std.mem.Allocator, clock: core.time.Clock, budget_bytes: usize) Self {
            return .{
                .allocator = allocator,
                .clock = clock,
                .budget = utils.budget.Budget.init(budget_bytes, budget_bytes),
                .joiner = resource.JoinCoordinator.init(allocator),
                .entries = std.AutoHashMap(u64, CacheEntry(T)).init(allocator),
            };
        }

        pub fn deinit(self: *Self) void {
            var it = self.entries.valueIterator();
            while (it.next()) |entry| {
                self.releaseEntryValue(entry);
            }
            self.entries.deinit();
            self.joiner.deinit();
            self.* = undefined;
        }

        fn releaseEntryValue(self: *Self, entry: *CacheEntry(T)) void {
            if (entry.value) |v| {
                if (self.destructor) |destroy| destroy(self.allocator, v);
                entry.value = null;
            }
            if (entry.estimated_bytes > 0) {
                const used = @min(entry.estimated_bytes, self.budget.used);
                self.budget.release(used);
                entry.estimated_bytes = 0;
            }
        }

        pub fn entryCount(self: *const Self) usize {
            return self.entries.count();
        }

        pub fn getEntry(self: *const Self, key: u64) ?*const CacheEntry(T) {
            return self.entries.getPtr(key);
        }

        /// Check freshness and acquire/deduplicate a fetch if stale or missing.
        pub fn request(self: *Self, key: u64, opts: QueryOptions) !QueryFetchDecision {
            const now = self.clock.now();
            const gop = try self.entries.getOrPut(key);
            if (!gop.found_existing) {
                gop.value_ptr.* = .{
                    .key = key,
                    .tag = opts.tag,
                    .stale_time = opts.stale_time,
                    .gc_time = opts.gc_time,
                    .last_accessed = now,
                };
            }
            var entry = gop.value_ptr;
            entry.last_accessed = now;
            entry.tag = opts.tag;
            entry.stale_time = opts.stale_time;
            entry.gc_time = opts.gc_time;

            if (entry.value != null) {
                const age = now.since(entry.fetched_at);
                if (!entry.invalidated and age.ns < entry.stale_time.ns) {
                    entry.status = .fresh;
                    self.hit_count += 1;
                    return .{
                        .should_fetch = false,
                        .request_id = null,
                        .status = .fresh,
                    };
                }
            }

            self.miss_count += 1;
            const join = try self.joiner.acquire(key);
            entry.subscribers = join.subscribers;
            entry.active_request = join.request_id;
            entry.status = if (entry.value != null) .refreshing else .loading;
            return .{
                .should_fetch = join.should_start,
                .request_id = join.request_id,
                .status = entry.status,
            };
        }

        /// Seed or prefetch a fresh value directly into cache (respecting budget).
        pub fn seed(self: *Self, key: u64, value: T, opts: QueryOptions) !void {
            const now = self.clock.now();
            const gop = try self.entries.getOrPut(key);
            if (!gop.found_existing) {
                gop.value_ptr.* = .{ .key = key };
            }
            var entry = gop.value_ptr;
            self.releaseEntryValue(entry);
            try self.ensureBudget(opts.estimated_bytes, key);
            try self.budget.charge(opts.estimated_bytes);
            entry.tag = opts.tag;
            entry.stale_time = opts.stale_time;
            entry.gc_time = opts.gc_time;
            entry.estimated_bytes = opts.estimated_bytes;
            entry.value = value;
            entry.error_reason = null;
            entry.fetched_at = now;
            entry.last_accessed = now;
            entry.invalidated = false;
            entry.status = .fresh;
            entry.revision += 1;
        }

        /// Complete an in-flight fetch. Rejects stale request IDs cleanly.
        pub fn completeSuccess(
            self: *Self,
            key: u64,
            request_id: ids.RequestId,
            value: T,
            estimated_bytes: usize,
        ) !bool {
            const entry = self.entries.getPtr(key) orelse {
                if (self.destructor) |destroy| destroy(self.allocator, value);
                return false;
            };
            if (entry.active_request == null or entry.active_request.? != request_id) {
                if (self.destructor) |destroy| destroy(self.allocator, value);
                return false;
            }
            _ = self.joiner.complete(key);
            entry.active_request = null;
            self.releaseEntryValue(entry);
            try self.ensureBudget(estimated_bytes, key);
            try self.budget.charge(estimated_bytes);
            const now = self.clock.now();
            entry.value = value;
            entry.error_reason = null;
            entry.estimated_bytes = estimated_bytes;
            entry.fetched_at = now;
            entry.last_accessed = now;
            entry.invalidated = false;
            entry.status = .fresh;
            entry.revision += 1;
            return true;
        }

        pub fn completeFailure(self: *Self, key: u64, request_id: ids.RequestId, reason: resource.Failure) bool {
            const entry = self.entries.getPtr(key) orelse return false;
            if (entry.active_request == null or entry.active_request.? != request_id) return false;
            _ = self.joiner.complete(key);
            entry.active_request = null;
            entry.error_reason = reason;
            entry.status = .failed;
            return true;
        }

        /// Invalidate every cached entry matching `tag` (e.g. "inbox").
        pub fn invalidateTag(self: *Self, tag: u64) usize {
            var count: usize = 0;
            var it = self.entries.valueIterator();
            while (it.next()) |entry| {
                if (entry.tag == tag) {
                    entry.invalidated = true;
                    if (entry.status == .fresh) entry.status = .stale;
                    count += 1;
                }
            }
            return count;
        }

        /// Mark all stale entries for refetch (e.g. window focus or network reconnect).
        pub fn markAllStale(self: *Self) usize {
            var count: usize = 0;
            var it = self.entries.valueIterator();
            while (it.next()) |entry| {
                entry.invalidated = true;
                if (entry.status == .fresh) {
                    entry.status = .stale;
                    count += 1;
                }
            }
            return count;
        }

        /// Release one subscriber from `key`.
        pub fn unsubscribe(self: *Self, key: u64) void {
            if (self.entries.getPtr(key)) |entry| {
                if (entry.subscribers > 0) entry.subscribers -= 1;
            }
            _ = self.joiner.release(key);
        }

        /// Evict inactive entries whose `gc_time` has elapsed.
        pub fn collectGarbage(self: *Self) !usize {
            const now = self.clock.now();
            var doomed: std.ArrayList(u64) = .empty;
            defer doomed.deinit(self.allocator);

            var it = self.entries.iterator();
            while (it.next()) |kv| {
                const entry = kv.value_ptr;
                if (entry.subscribers > 0 or entry.active_request != null) continue;
                if (now.since(entry.last_accessed).ns >= entry.gc_time.ns) {
                    try doomed.append(self.allocator, kv.key_ptr.*);
                }
            }
            for (doomed.items) |k| {
                if (self.entries.fetchRemove(k)) |removed| {
                    var mutable = removed.value;
                    self.releaseEntryValue(&mutable);
                    self.evicted_count += 1;
                }
            }
            return doomed.items.len;
        }

        fn ensureBudget(self: *Self, needed: usize, skip_key: u64) !void {
            while (!self.budget.admits(needed)) {
                // Evict least-recently-accessed unpinned entry.
                var victim_key: ?u64 = null;
                var oldest_ns: i64 = std.math.maxInt(i64);
                var it = self.entries.iterator();
                while (it.next()) |kv| {
                    if (kv.key_ptr.* == skip_key) continue;
                    const entry = kv.value_ptr;
                    if (entry.subscribers > 0 or entry.active_request != null) continue;
                    if (entry.last_accessed.ns < oldest_ns) {
                        oldest_ns = entry.last_accessed.ns;
                        victim_key = kv.key_ptr.*;
                    }
                }
                const vk = victim_key orelse return error.BudgetExceeded;
                if (self.entries.fetchRemove(vk)) |removed| {
                    var mutable = removed.value;
                    self.releaseEntryValue(&mutable);
                    self.evicted_count += 1;
                }
            }
        }
    };
}

test "query cache deduplicates, invalidates tags, evicts on budget, and runs GC" {
    var clock = core.time.FakeClock{};
    var cache = QueryCache(u32).init(std.testing.allocator, clock.clock(), 128);
    defer cache.deinit();

    const opts = QueryOptions{
        .stale_time = core.time.Duration.fromSecs(10),
        .gc_time = core.time.Duration.fromSecs(60),
        .tag = 7,
        .estimated_bytes = 64,
    };

    // Two concurrent subscribers share one request!
    const d1 = try cache.request(1, opts);
    const d2 = try cache.request(1, opts);
    try std.testing.expect(d1.should_fetch);
    try std.testing.expect(!d2.should_fetch);
    try std.testing.expectEqual(d1.request_id, d2.request_id);

    try std.testing.expect(try cache.completeSuccess(1, d1.request_id.?, 42, 64));
    cache.unsubscribe(1);
    cache.unsubscribe(1);

    // Fresh hit skips refetch.
    const hit = try cache.request(1, opts);
    try std.testing.expect(!hit.should_fetch);
    try std.testing.expectEqual(CacheStatus.fresh, hit.status);

    // Tag invalidation triggers stale-while-revalidate refresh.
    try std.testing.expectEqual(@as(usize, 1), cache.invalidateTag(7));
    const swr = try cache.request(1, opts);
    try std.testing.expect(swr.should_fetch);
    try std.testing.expectEqual(CacheStatus.refreshing, swr.status);
    try std.testing.expect(try cache.completeSuccess(1, swr.request_id.?, 99, 64));
    cache.unsubscribe(1);

    // Seed two more 64-byte entries -> budget (128) evicts LRU entry 1.
    try cache.seed(2, 200, opts);
    try cache.seed(3, 300, opts);
    try std.testing.expectEqual(@as(u64, 1), cache.evicted_count);

    // Advance past GC time and collect.
    clock.advance(core.time.Duration.fromSecs(61));
    try std.testing.expectEqual(@as(usize, 2), try cache.collectGarbage());
    try std.testing.expectEqual(@as(usize, 0), cache.entryCount());
}
