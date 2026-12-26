//! Headless toast/notification queue with deduplication keys, severity-driven
//! live-region politeness, max-visible stacking, pause-on-hover/blur timers,
//! remaining-time preservation, and clean eviction.
const std = @import("std");
const core = @import("../../core/root.zig");

pub const ToastId = enum(u64) {
    none = 0,
    _,
};

pub const Severity = enum(u8) {
    info,
    success,
    warning,
    err,

    pub fn isAssertive(self: Severity) bool {
        return self == .err;
    }

    pub fn defaultDuration(self: Severity) core.time.Duration {
        return switch (self) {
            .info, .success => core.time.Duration.fromMs(4000),
            .warning => core.time.Duration.fromMs(6000),
            .err => core.time.Duration.fromMs(0), // Sticky until dismissed.
        };
    }
};

pub const ToastOptions = struct {
    dedup_key: ?[]const u8 = null,
    severity: Severity = .info,
    duration: ?core.time.Duration = null,
    action_label: ?[]const u8 = null,
    dismissible: bool = true,
};

pub const Toast = struct {
    id: ToastId,
    message: []u8,
    dedup_key: ?[]u8 = null,
    action_label: ?[]u8 = null,
    severity: Severity,
    dismissible: bool,
    remaining_ns: i64,
    persistent: bool,
    last_tick: core.time.Instant,
    hovered: bool = false,
    duplicates: u32 = 1,
    exiting: bool = false,
};

pub const ToastQueue = struct {
    allocator: std.mem.Allocator,
    items: std.ArrayList(Toast) = .empty,
    next_id: u64 = 1,
    max_visible: usize = 5,
    window_blurred: bool = false,

    pub fn init(allocator: std.mem.Allocator, max_visible: usize) ToastQueue {
        return .{
            .allocator = allocator,
            .max_visible = @max(max_visible, 1),
        };
    }

    pub fn deinit(self: *ToastQueue) void {
        for (self.items.items) |*t| self.freeToast(t);
        self.items.deinit(self.allocator);
        self.* = undefined;
    }

    fn freeToast(self: *ToastQueue, t: *Toast) void {
        self.allocator.free(t.message);
        if (t.dedup_key) |k| self.allocator.free(k);
        if (t.action_label) |a| self.allocator.free(a);
    }

    pub fn push(
        self: *ToastQueue,
        message: []const u8,
        opts: ToastOptions,
        now: core.time.Instant,
    ) !ToastId {
        const dur = opts.duration orelse opts.severity.defaultDuration();

        // Deduplicate by key when active.
        if (opts.dedup_key) |key| {
            for (self.items.items) |*existing| {
                if (existing.dedup_key) |ek| {
                    if (std.mem.eql(u8, ek, key)) {
                        const next_msg = try self.allocator.dupe(u8, message);
                        self.allocator.free(existing.message);
                        existing.message = next_msg;
                        existing.severity = opts.severity;
                        existing.duplicates += 1;
                        existing.exiting = false;
                        existing.persistent = dur.ns == 0;
                        existing.remaining_ns = dur.ns;
                        existing.last_tick = now;
                        return existing.id;
                    }
                }
            }
        }

        const msg_copy = try self.allocator.dupe(u8, message);
        errdefer self.allocator.free(msg_copy);
        const key_copy = if (opts.dedup_key) |k| try self.allocator.dupe(u8, k) else null;
        errdefer if (key_copy) |k| self.allocator.free(k);
        const act_copy = if (opts.action_label) |a| try self.allocator.dupe(u8, a) else null;
        errdefer if (act_copy) |a| self.allocator.free(a);

        const id: ToastId = @fromBackingInt(@intCast(self.next_id));
        self.next_id += 1;

        try self.items.append(self.allocator, .{
            .id = id,
            .message = msg_copy,
            .dedup_key = key_copy,
            .action_label = act_copy,
            .severity = opts.severity,
            .dismissible = opts.dismissible,
            .remaining_ns = dur.ns,
            .persistent = dur.ns == 0,
            .last_tick = now,
        });
        return id;
    }

    pub fn visibleSlice(self: *const ToastQueue) []const Toast {
        const count = @min(self.items.items.len, self.max_visible);
        return self.items.items[0..count];
    }

    pub fn overflowCount(self: *const ToastQueue) usize {
        return if (self.items.items.len > self.max_visible) self.items.items.len - self.max_visible else 0;
    }

    pub fn setHovered(self: *ToastQueue, id: ToastId, hovered: bool, now: core.time.Instant) void {
        self.syncTimers(now);
        for (self.items.items) |*t| {
            if (t.id == id) {
                t.hovered = hovered;
                t.last_tick = now;
                return;
            }
        }
    }

    pub fn setWindowBlurred(self: *ToastQueue, blurred: bool, now: core.time.Instant) void {
        self.syncTimers(now);
        self.window_blurred = blurred;
        for (self.items.items) |*t| t.last_tick = now;
    }

    pub fn dismiss(self: *ToastQueue, id: ToastId) bool {
        for (self.items.items, 0..) |*t, i| {
            if (t.id == id) {
                var removed = self.items.orderedRemove(i);
                self.freeToast(&removed);
                return true;
            }
        }
        return false;
    }

    pub fn dismissAll(self: *ToastQueue, include_persistent: bool) usize {
        var removed_count: usize = 0;
        var i: usize = 0;
        while (i < self.items.items.len) {
            if (!include_persistent and self.items.items[i].persistent) {
                i += 1;
                continue;
            }
            var removed = self.items.orderedRemove(i);
            self.freeToast(&removed);
            removed_count += 1;
        }
        return removed_count;
    }

    fn syncTimers(self: *ToastQueue, now: core.time.Instant) void {
        const vis = @min(self.items.items.len, self.max_visible);
        for (self.items.items[0..vis]) |*t| {
            if (now.ns > t.last_tick.ns) {
                const elapsed: i64 = now.since(t.last_tick).ns;
                if (!t.persistent and !t.hovered and !self.window_blurred) {
                    t.remaining_ns = if (elapsed >= t.remaining_ns) 0 else t.remaining_ns - elapsed;
                }
                t.last_tick = now;
            }
        }
        // Queued overflow items do not count down until visible.
        if (vis < self.items.items.len) {
            for (self.items.items[vis..]) |*t| t.last_tick = now;
        }
    }

    /// Advance visible timers and remove expired entries. Returns number expired.
    pub fn tick(self: *ToastQueue, now: core.time.Instant) usize {
        self.syncTimers(now);
        var expired: usize = 0;
        var i: usize = 0;
        while (i < @min(self.items.items.len, self.max_visible)) {
            const t = &self.items.items[i];
            if (!t.persistent and t.remaining_ns == 0) {
                var removed = self.items.orderedRemove(i);
                self.freeToast(&removed);
                expired += 1;
            } else {
                i += 1;
            }
        }
        return expired;
    }
};

test "toast queue deduplicates, pauses timers on hover/blur, stacks overflow, and keeps errors sticky" {
    var q = ToastQueue.init(std.testing.allocator, 2);
    defer q.deinit();

    const t0 = core.time.Instant.fromNs(0);
    const id1 = try q.push("Saving...", .{ .dedup_key = "save", .duration = core.time.Duration.fromMs(1000) }, t0);
    const id1_dup = try q.push("Saved", .{ .dedup_key = "save", .severity = .success, .duration = core.time.Duration.fromMs(1000) }, t0);
    try std.testing.expectEqual(id1, id1_dup);
    try std.testing.expectEqual(@as(u32, 2), q.items.items[0].duplicates);
    try std.testing.expectEqualStrings("Saved", q.items.items[0].message);

    _ = try q.push("Disk full", .{ .severity = .err }, t0);
    const id3 = try q.push("Queued notice", .{ .duration = core.time.Duration.fromMs(500) }, t0);
    try std.testing.expectEqual(@as(usize, 2), q.visibleSlice().len);
    try std.testing.expectEqual(@as(usize, 1), q.overflowCount());

    // Hover pauses id1 while elapsed time runs.
    q.setHovered(id1, true, t0);
    try std.testing.expectEqual(@as(usize, 0), q.tick(t0.plus(core.time.Duration.fromMs(2000))));
    q.setHovered(id1, false, t0.plus(core.time.Duration.fromMs(2000)));
    try std.testing.expectEqual(@as(usize, 0), q.tick(t0.plus(core.time.Duration.fromMs(2500))));
    // Blur pauses too.
    q.setWindowBlurred(true, t0.plus(core.time.Duration.fromMs(2500)));
    try std.testing.expectEqual(@as(usize, 0), q.tick(t0.plus(core.time.Duration.fromMs(5000))));
    q.setWindowBlurred(false, t0.plus(core.time.Duration.fromMs(5000)));
    // Remaining 500ms expires id1; queued notice promotes to visible without having expired.
    try std.testing.expectEqual(@as(usize, 1), q.tick(t0.plus(core.time.Duration.fromMs(5600))));
    try std.testing.expectEqual(@as(usize, 0), q.overflowCount());
    try std.testing.expectEqual(id3, q.visibleSlice()[1].id);
    // Sticky error survives non-persistent dismissAll.
    try std.testing.expectEqual(@as(usize, 1), q.dismissAll(false));
    try std.testing.expectEqual(@as(usize, 1), q.items.items.len);
    try std.testing.expect(q.items.items[0].severity.isAssertive());
}
