//! Async resource state machine, policies, debounce deadlines, and
//! visibility-domain guards per spec/41-async.md.
const std = @import("std");
const core = @import("../core/root.zig");
const ids = @import("ids.zig");

pub const Policy = enum {
    /// Cancel or supersede older attempts; deliver only the matching attempt.
    latest,
    /// Ordered FIFO execution; stop on conflict.
    serial,
    /// Deduplicate identical in-flight keys and fan out completion to remaining owners.
    join_identical,
    /// Keep the first attempt active and ignore duplicate triggers until terminal.
    ignore_duplicate,
    /// Execute up to a bounded concurrency limit prioritizing visible keys.
    parallel_bounded,
};

pub const FailureKind = enum {
    cancelled,
    superseded,
    timeout,
    io,
    unavailable,
    conflict,
    invalid_input,
    out_of_memory,
};

pub const Failure = struct {
    kind: FailureKind,
    code: i32 = 0,
    summary: []const u8 = "",
    /// Optional debug detail kept separate from localized user description.
    debug_detail: []const u8 = "",
};

/// Resource loading state exposed cleanly to views (spec/41-async.md).
pub fn Load(comptime T: type) type {
    return union(enum) {
        idle,
        pending: ids.RequestId,
        ready: T,
        refreshing: struct {
            old: T,
            request: ids.RequestId,
        },
        failed: struct {
            reason: Failure,
            previous: ?T,
        },

        pub fn isBusy(self: @This()) bool {
            return self == .pending or self == .refreshing;
        }

        pub fn valueOrNull(self: @This()) ?T {
            return switch (self) {
                .ready => |v| v,
                .refreshing => |r| r.old,
                .failed => |f| f.previous,
                else => null,
            };
        }
    };
}

/// Logical visibility/security domain key. Previous results are NEVER retained
/// across different domains (e.g. account switch or repository change).
pub const DomainKey = u64;

pub const AdmittedRequest = struct {
    request_id: ids.RequestId,
    owner_slot: u32,
    owner_generation: u32,
    effect_generation: u32,
    input_revision: u64,
    domain: DomainKey,
    started_at: core.time.Instant,
};

/// Declarative async resource controller managing debouncing, supersession,
/// retry attempts, and domain-safe `keep_previous` semantics.
pub fn ResourceController(comptime T: type) type {
    return struct {
        policy: Policy = .latest,
        debounce: core.time.Duration = core.time.Duration.zero,
        keep_previous: bool = true,
        state: Load(T) = .idle,
        owner_slot: u32 = 0,
        owner_generation: u32 = 1,
        effect_generation: u32 = 1,
        current_domain: DomainKey = 0,
        current_input_rev: u64 = 0,
        active_request: ?ids.RequestId = null,
        pending_debounce_until: ?core.time.Instant = null,
        pending_input_rev: u64 = 0,
        pending_domain: DomainKey = 0,
        request_gen: core.ids.Generator = .{},
        destructor: ?*const fn (std.mem.Allocator, T) void = null,
        /// Like `destructor`, with a context, for owners that keep the
        /// value's destroy function themselves.
        destroy_ctx: ?*anyopaque = null,
        destroy_with: ?*const fn (?*anyopaque, T) void = null,
        allocator: std.mem.Allocator,
        destroyed_payloads: usize = 0,

        const Self = @This();

        pub fn init(
            allocator: std.mem.Allocator,
            owner_slot: u32,
            owner_generation: u32,
            policy: Policy,
            debounce: core.time.Duration,
            keep_previous: bool,
        ) Self {
            return .{
                .allocator = allocator,
                .owner_slot = owner_slot,
                .owner_generation = owner_generation,
                .policy = policy,
                .debounce = debounce,
                .keep_previous = keep_previous,
            };
        }

        pub fn deinit(self: *Self) void {
            self.destroyHeldValue();
            self.state = .idle;
            self.active_request = null;
            self.pending_debounce_until = null;
        }

        fn destroyPayload(self: *Self, value: T) void {
            if (self.destroy_with) |destroy| {
                destroy(self.destroy_ctx, value);
                self.destroyed_payloads += 1;
            } else if (self.destructor) |destroy| {
                destroy(self.allocator, value);
                self.destroyed_payloads += 1;
            }
        }

        fn destroyHeldValue(self: *Self) void {
            switch (self.state) {
                .ready => |v| self.destroyPayload(v),
                .refreshing => |r| self.destroyPayload(r.old),
                .failed => |f| if (f.previous) |prev| self.destroyPayload(prev),
                else => {},
            }
        }

        fn takeRetainableValue(self: *Self, next_domain: DomainKey) ?T {
            const can_keep = self.keep_previous and next_domain == self.current_domain;
            const held = self.state.valueOrNull() orelse return null;
            if (can_keep) return held;
            self.destroyPayload(held);
            return null;
        }

        /// Record a desired input change. Starts a debounce deadline if configured,
        /// otherwise immediately admits a new request (subject to `policy`).
        pub fn request(
            self: *Self,
            now: core.time.Instant,
            domain: DomainKey,
            input_rev: u64,
        ) ?AdmittedRequest {
            if (self.policy == .ignore_duplicate and self.active_request != null) {
                return null;
            }
            if (domain != self.current_domain) {
                // Immediately drop stale cross-domain previous value.
                self.destroyHeldValue();
                self.state = .idle;
                self.current_domain = domain;
            }
            self.pending_input_rev = input_rev;
            self.pending_domain = domain;
            if (self.debounce.ns > 0) {
                self.pending_debounce_until = now.plus(self.debounce);
                // Supersede any active request while waiting to debounce again.
                if (self.policy == .latest and self.active_request != null) {
                    self.active_request = null;
                }
                return null;
            }
            return self.admit(now, domain, input_rev);
        }

        /// Check if a debounced request is ready to admit at `now`.
        pub fn pollDebounce(self: *Self, now: core.time.Instant) ?AdmittedRequest {
            const deadline = self.pending_debounce_until orelse return null;
            if (now.ns < deadline.ns) return null;
            self.pending_debounce_until = null;
            return self.admit(now, self.pending_domain, self.pending_input_rev);
        }

        /// Issue a retry attempt even when input revision is unchanged.
        pub fn retry(self: *Self, now: core.time.Instant) AdmittedRequest {
            self.pending_debounce_until = null;
            return self.admit(now, self.current_domain, self.current_input_rev);
        }

        /// Advance owner slot reuse (e.g. closing palette gen 7 and reopening gen 8).
        pub fn resetForOwner(self: *Self, owner_slot: u32, next_generation: u32) void {
            self.destroyHeldValue();
            self.owner_slot = owner_slot;
            self.owner_generation = next_generation;
            self.effect_generation +%= 1;
            if (self.effect_generation == 0) self.effect_generation = 1;
            self.active_request = null;
            self.pending_debounce_until = null;
            self.state = .idle;
        }

        /// Cancel explicitly. Returns to previous value (if any) or idle.
        pub fn cancel(self: *Self) void {
            self.active_request = null;
            self.pending_debounce_until = null;
            switch (self.state) {
                .refreshing => |r| self.state = .{ .ready = r.old },
                .pending => self.state = .idle,
                else => {},
            }
        }

        fn admit(self: *Self, now: core.time.Instant, domain: DomainKey, input_rev: u64) AdmittedRequest {
            const req_id = self.request_gen.take();
            const retained = self.takeRetainableValue(domain);
            self.current_domain = domain;
            self.current_input_rev = input_rev;
            self.active_request = req_id;
            self.effect_generation +%= 1;
            if (self.effect_generation == 0) self.effect_generation = 1;
            self.state = if (retained) |old|
                .{ .refreshing = .{ .old = old, .request = req_id } }
            else
                .{ .pending = req_id };

            return .{
                .request_id = req_id,
                .owner_slot = self.owner_slot,
                .owner_generation = self.owner_generation,
                .effect_generation = self.effect_generation,
                .input_revision = input_rev,
                .domain = domain,
                .started_at = now,
            };
        }

        /// Validate and apply a completion. Always destroys rejected payloads so
        /// stale worker completions never leak or overwrite newer state.
        pub fn completeSuccess(
            self: *Self,
            owner_slot: u32,
            owner_generation: u32,
            request_id: ids.RequestId,
            value: T,
        ) bool {
            const matches = owner_slot == self.owner_slot and
                owner_generation == self.owner_generation and
                self.active_request != null and
                self.active_request.? == request_id;
            if (!matches) {
                self.destroyPayload(value);
                return false;
            }
            self.destroyHeldValue();
            self.active_request = null;
            self.state = .{ .ready = value };
            return true;
        }

        /// Validate and apply a failure. Cancellation from supersession never
        /// flashes an error.
        pub fn completeFailure(
            self: *Self,
            owner_slot: u32,
            owner_generation: u32,
            request_id: ids.RequestId,
            reason: Failure,
        ) bool {
            const matches = owner_slot == self.owner_slot and
                owner_generation == self.owner_generation and
                self.active_request != null and
                self.active_request.? == request_id;
            if (!matches) return false;
            self.active_request = null;
            if (reason.kind == .superseded) {
                switch (self.state) {
                    .refreshing => |r| self.state = .{ .ready = r.old },
                    .pending => self.state = .idle,
                    else => {},
                }
                return true;
            }
            const prev = self.state.valueOrNull();
            self.state = .{ .failed = .{ .reason = reason, .previous = prev } };
            return true;
        }
    };
}

test "resource controller enforces domain guard and debounce" {
    var ctrl = ResourceController(u32).init(
        std.testing.allocator,
        301,
        7,
        .latest,
        core.time.Duration.fromMs(90),
        true,
    );
    defer ctrl.deinit();

    const t0 = core.time.Instant.fromNs(0);
    try std.testing.expect(ctrl.request(t0, 1, 1) == null);
    try std.testing.expect(ctrl.pollDebounce(core.time.Instant.fromNs(89 * core.time.ns_per_ms)) == null);
    const req1 = ctrl.pollDebounce(core.time.Instant.fromNs(90 * core.time.ns_per_ms)).?;
    try std.testing.expect(ctrl.completeSuccess(301, 7, req1.request_id, 111));
    try std.testing.expectEqual(@as(u32, 111), ctrl.state.ready);

    // Same domain keeps previous value while refreshing.
    _ = ctrl.request(core.time.Instant.fromNs(100 * core.time.ns_per_ms), 1, 2);
    const req2 = ctrl.pollDebounce(core.time.Instant.fromNs(200 * core.time.ns_per_ms)).?;
    try std.testing.expectEqual(@as(u32, 111), ctrl.state.refreshing.old);
    try std.testing.expect(ctrl.completeSuccess(301, 7, req2.request_id, 222));

    // Switching visibility domain drops previous account's value immediately!
    _ = ctrl.request(core.time.Instant.fromNs(300 * core.time.ns_per_ms), 2, 3);
    try std.testing.expect(ctrl.state == .idle);
}

/// Ordered FIFO scheduler implementing the `.serial` policy from spec/41-async.md.
/// Stops automatically on conflict until explicitly resumed.
pub const SerialQueue = struct {
    allocator: std.mem.Allocator,
    max_queued: usize,
    active: ?ids.RequestId = null,
    halted_on_conflict: bool = false,
    queue: std.ArrayList(Entry) = .empty,
    next_id: core.ids.Generator = .{},

    pub const Entry = struct {
        request_id: ids.RequestId,
        key: u64,
        input_revision: u64,
    };

    pub fn init(allocator: std.mem.Allocator, max_queued: usize) SerialQueue {
        return .{ .allocator = allocator, .max_queued = max_queued };
    }

    pub fn deinit(self: *SerialQueue) void {
        self.queue.deinit(self.allocator);
        self.* = undefined;
    }

    /// Submit a request. Returns the admitted `Entry` immediately when idle,
    /// otherwise `null` (queued in FIFO order).
    pub fn submit(self: *SerialQueue, key: u64, input_revision: u64) !?Entry {
        if (self.halted_on_conflict) return error.ConflictHalted;
        const entry: Entry = .{
            .request_id = self.next_id.take(),
            .key = key,
            .input_revision = input_revision,
        };
        if (self.active == null) {
            self.active = entry.request_id;
            return entry;
        }
        if (self.queue.items.len >= self.max_queued) return error.QueueFull;
        try self.queue.append(self.allocator, entry);
        return null;
    }

    /// Mark the active request finished and return the next queued request if any.
    pub fn finish(self: *SerialQueue, request_id: ids.RequestId, conflict: bool) ?Entry {
        if (self.active == null or self.active.? != request_id) return null;
        self.active = null;
        if (conflict) {
            self.halted_on_conflict = true;
            return null;
        }
        if (self.queue.items.len == 0) return null;
        const next = self.queue.orderedRemove(0);
        self.active = next.request_id;
        return next;
    }

    pub fn resumeAfterConflict(self: *SerialQueue) ?Entry {
        self.halted_on_conflict = false;
        if (self.active != null or self.queue.items.len == 0) return null;
        const next = self.queue.orderedRemove(0);
        self.active = next.request_id;
        return next;
    }

    pub fn pendingCount(self: *const SerialQueue) usize {
        return self.queue.items.len;
    }
};

/// Deduplicated in-flight request coordinator implementing `.join_identical`.
/// Multiple subscribers share one fetch; losing one subscriber keeps the job
/// alive while at least one subscriber remains.
pub const JoinCoordinator = struct {
    allocator: std.mem.Allocator,
    entries: std.AutoHashMap(u64, InFlight),
    next_id: core.ids.Generator = .{},

    pub const InFlight = struct {
        request_id: ids.RequestId,
        subscribers: usize,
    };

    pub const JoinResult = struct {
        request_id: ids.RequestId,
        /// True only for the first subscriber that must start the underlying work.
        should_start: bool,
        subscribers: usize,
    };

    pub fn init(allocator: std.mem.Allocator) JoinCoordinator {
        return .{ .allocator = allocator, .entries = std.AutoHashMap(u64, InFlight).init(allocator) };
    }

    pub fn deinit(self: *JoinCoordinator) void {
        self.entries.deinit();
        self.* = undefined;
    }

    pub fn acquire(self: *JoinCoordinator, key: u64) !JoinResult {
        const gop = try self.entries.getOrPut(key);
        if (gop.found_existing) {
            gop.value_ptr.subscribers += 1;
            return .{
                .request_id = gop.value_ptr.request_id,
                .should_start = false,
                .subscribers = gop.value_ptr.subscribers,
            };
        }
        const req_id = self.next_id.take();
        gop.value_ptr.* = .{ .request_id = req_id, .subscribers = 1 };
        return .{ .request_id = req_id, .should_start = true, .subscribers = 1 };
    }

    /// Release one subscriber. Returns `true` when the last subscriber left
    /// (caller should cancel the underlying worker).
    pub fn release(self: *JoinCoordinator, key: u64) bool {
        const entry = self.entries.getPtr(key) orelse return false;
        if (entry.subscribers <= 1) {
            _ = self.entries.remove(key);
            return true;
        }
        entry.subscribers -= 1;
        return false;
    }

    /// Complete an in-flight key and return how many subscribers receive it.
    pub fn complete(self: *JoinCoordinator, key: u64) usize {
        const removed = self.entries.fetchRemove(key) orelse return 0;
        return removed.value.subscribers;
    }
};

/// Bounded-concurrency priority scheduler implementing `.parallel_bounded`.
/// Higher `priority` values (e.g. visible thumbnails) dispatch ahead of offscreen items.
pub const BoundedPool = struct {
    allocator: std.mem.Allocator,
    max_concurrent: usize,
    active_count: usize = 0,
    pending: std.ArrayList(Job) = .empty,
    next_id: core.ids.Generator = .{},

    pub const Job = struct {
        request_id: ids.RequestId,
        key: u64,
        priority: i32,
    };

    pub fn init(allocator: std.mem.Allocator, max_concurrent: usize) BoundedPool {
        std.debug.assert(max_concurrent > 0);
        return .{ .allocator = allocator, .max_concurrent = max_concurrent };
    }

    pub fn deinit(self: *BoundedPool) void {
        self.pending.deinit(self.allocator);
        self.* = undefined;
    }

    pub fn submit(self: *BoundedPool, key: u64, priority: i32) !?Job {
        const job: Job = .{ .request_id = self.next_id.take(), .key = key, .priority = priority };
        if (self.active_count < self.max_concurrent) {
            self.active_count += 1;
            return job;
        }
        // Keep highest priority at the back for O(1) pop, updating existing key priority.
        for (self.pending.items) |*existing| {
            if (existing.key == key) {
                existing.priority = @max(existing.priority, priority);
                return null;
            }
        }
        try self.pending.append(self.allocator, job);
        return null;
    }

    pub fn finishOne(self: *BoundedPool) ?Job {
        if (self.active_count > 0) self.active_count -= 1;
        if (self.pending.items.len == 0 or self.active_count >= self.max_concurrent) return null;
        var best_idx: usize = 0;
        for (self.pending.items[1..], 1..) |job, i| {
            if (job.priority > self.pending.items[best_idx].priority) best_idx = i;
        }
        const next = self.pending.swapRemove(best_idx);
        self.active_count += 1;
        return next;
    }
};

test "serial queue, join coordinator, and bounded priority pool enforce policies" {
    var sq = SerialQueue.init(std.testing.allocator, 4);
    defer sq.deinit();
    const e1 = (try sq.submit(1, 1)).?;
    try std.testing.expect((try sq.submit(2, 2)) == null);
    try std.testing.expect((try sq.submit(3, 3)) == null);
    const e2 = sq.finish(e1.request_id, false).?;
    try std.testing.expectEqual(@as(u64, 2), e2.key);
    try std.testing.expect(sq.finish(e2.request_id, true) == null);
    try std.testing.expectError(error.ConflictHalted, sq.submit(4, 4));
    const e3 = sq.resumeAfterConflict().?;
    try std.testing.expectEqual(@as(u64, 3), e3.key);

    var jc = JoinCoordinator.init(std.testing.allocator);
    defer jc.deinit();
    const j1 = try jc.acquire(77);
    const j2 = try jc.acquire(77);
    try std.testing.expect(j1.should_start);
    try std.testing.expect(!j2.should_start);
    try std.testing.expectEqual(j1.request_id, j2.request_id);
    try std.testing.expect(!jc.release(77)); // One subscriber still attached.
    try std.testing.expectEqual(@as(usize, 1), jc.complete(77));

    var pool = BoundedPool.init(std.testing.allocator, 2);
    defer pool.deinit();
    try std.testing.expect((try pool.submit(10, 1)) != null);
    try std.testing.expect((try pool.submit(11, 1)) != null);
    try std.testing.expect((try pool.submit(12, 0)) == null); // offscreen
    try std.testing.expect((try pool.submit(13, 100)) == null); // visible
    const picked = pool.finishOne().?;
    try std.testing.expectEqual(@as(u64, 13), picked.key);
}
