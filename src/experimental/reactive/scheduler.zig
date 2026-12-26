//! Priority turn scheduler and timer/debounce/throttle drivers implementing
//! the turn structure in spec/05-scheduler.md using an explicit fakeable clock.
const std = @import("std");
const core = @import("../../core/root.zig");
const graph_mod = @import("../../reactive/graph.zig");
const action_mod = @import("../../reactive/action.zig");

pub const Priority = enum(u8) {
    immediate = 0,
    input = 1,
    animation = 2,
    idle = 3,
};

pub const TaskFn = *const fn (*anyopaque) void;
pub const TimerId = u64;

const QueuedTask = struct {
    priority: Priority,
    seq: u64,
    ctx: *anyopaque,
    run_fn: TaskFn,
};

const TimerEntry = struct {
    id: TimerId,
    deadline: core.time.Instant,
    ctx: *anyopaque,
    run_fn: TaskFn,
    cancelled: bool = false,
};

pub const TurnStats = struct {
    actions_dispatched: usize = 0,
    tasks_run: usize = 0,
    timers_fired: usize = 0,
    bindings_flushed: usize = 0,
    effects_flushed: usize = 0,
    next_wake_ns: ?i64 = null,
};

/// Single-threaded reactive turn scheduler with priority queues, monotonic
/// deadline timers, and zero busy-wait wake computation.
pub const TurnScheduler = struct {
    allocator: std.mem.Allocator,
    clock: core.time.Clock,
    tasks: std.ArrayList(QueuedTask) = .empty,
    timers: std.ArrayList(TimerEntry) = .empty,
    next_seq: core.ids.Generator = .{},
    next_timer: core.ids.Generator = .{},
    last_turn_at: core.time.Instant = .{},
    turns_run: u64 = 0,

    pub fn init(allocator: std.mem.Allocator, clock: core.time.Clock) TurnScheduler {
        return .{ .allocator = allocator, .clock = clock };
    }

    pub fn deinit(self: *TurnScheduler) void {
        self.tasks.deinit(self.allocator);
        self.timers.deinit(self.allocator);
        self.* = undefined;
    }

    pub fn scheduleTask(
        self: *TurnScheduler,
        priority: Priority,
        ctx: anytype,
        comptime run_fn: fn (@TypeOf(ctx)) void,
    ) !void {
        const Ctx = @TypeOf(ctx);
        comptime {
            if (@typeInfo(Ctx) != .pointer) @compileError("TurnScheduler task ctx must be a pointer");
        }
        try self.tasks.append(self.allocator, .{
            .priority = priority,
            .seq = self.next_seq.take(),
            .ctx = @ptrCast(@constCast(ctx)),
            .run_fn = struct {
                fn call(raw: *anyopaque) void {
                    const typed: Ctx = @ptrCast(@alignCast(raw));
                    run_fn(typed);
                }
            }.call,
        });
    }

    /// Arm a one-shot timer firing at `now + delay`. Returns its handle.
    pub fn setTimer(
        self: *TurnScheduler,
        delay: core.time.Duration,
        ctx: anytype,
        comptime run_fn: fn (@TypeOf(ctx)) void,
    ) !TimerId {
        const Ctx = @TypeOf(ctx);
        comptime {
            if (@typeInfo(Ctx) != .pointer) @compileError("TurnScheduler timer ctx must be a pointer");
        }
        const id = self.next_timer.take();
        const now = self.clock.now();
        try self.timers.append(self.allocator, .{
            .id = id,
            .deadline = now.plus(delay),
            .ctx = @ptrCast(@constCast(ctx)),
            .run_fn = struct {
                fn call(raw: *anyopaque) void {
                    const typed: Ctx = @ptrCast(@alignCast(raw));
                    run_fn(typed);
                }
            }.call,
        });
        return id;
    }

    pub fn cancelTimer(self: *TurnScheduler, id: TimerId) bool {
        for (self.timers.items) |*timer| {
            if (timer.id == id and !timer.cancelled) {
                timer.cancelled = true;
                return true;
            }
        }
        return false;
    }

    /// Compute the earliest wakeup deadline across queued tasks and active
    /// timers. Returns `null` when completely idle (caller may block forever).
    pub fn nextWakeDelay(self: *const TurnScheduler) ?core.time.Duration {
        if (self.tasks.items.len > 0) return core.time.Duration.zero;
        const now = self.clock.now();
        var earliest: ?i64 = null;
        for (self.timers.items) |timer| {
            if (timer.cancelled) continue;
            const remaining = timer.deadline.since(now).ns;
            const clamped = @max(@as(i64, 0), remaining);
            if (earliest == null or clamped < earliest.?) {
                earliest = clamped;
            }
        }
        return if (earliest) |ns| core.time.Duration.fromNs(ns) else null;
    }

    /// Run one bounded scheduler turn (spec/05-scheduler.md):
    /// 1. Fire ready timers.
    /// 2. Drain queued actions (if provided).
    /// 3. Execute queued microtasks in `(priority, seq)` order (up to `max_tasks`).
    /// 4. Flush dirty bindings and effects on `graph`.
    /// 5. Return stats + next wakeup deadline.
    pub fn runTurn(
        self: *TurnScheduler,
        graph: *graph_mod.Graph,
        actions: ?*action_mod.ActionQueue,
        max_tasks: usize,
    ) anyerror!TurnStats {
        var out: TurnStats = .{};
        const now = self.clock.now();
        self.last_turn_at = now;

        // 1. Collect and fire ready timers.
        var ready_timers: std.ArrayList(TimerEntry) = .empty;
        defer ready_timers.deinit(self.allocator);
        var ti: usize = 0;
        while (ti < self.timers.items.len) {
            const t = self.timers.items[ti];
            if (t.cancelled) {
                _ = self.timers.swapRemove(ti);
                continue;
            }
            if (now.ns >= t.deadline.ns) {
                try ready_timers.append(self.allocator, t);
                _ = self.timers.swapRemove(ti);
                continue;
            }
            ti += 1;
        }
        for (ready_timers.items) |t| {
            t.run_fn(t.ctx);
            out.timers_fired += 1;
        }

        // 2. Drain queued actions.
        if (actions) |q| {
            out.actions_dispatched = q.drain(graph);
        }

        // 3. Execute queued tasks in priority order, bounded by `max_tasks`.
        var executed: usize = 0;
        while (executed < max_tasks and self.tasks.items.len > 0) : (executed += 1) {
            var best_idx: usize = 0;
            for (self.tasks.items[1..], 1..) |task, i| {
                const best = self.tasks.items[best_idx];
                const task_p = @backingInt(task.priority);
                const best_p = @backingInt(best.priority);
                if (task_p < best_p or (task_p == best_p and task.seq < best.seq)) {
                    best_idx = i;
                }
            }
            const next = self.tasks.swapRemove(best_idx);
            next.run_fn(next.ctx);
            out.tasks_run += 1;
        }

        // 4. Flush reactive bindings and effects.
        out.bindings_flushed = try graph.flushBindings();
        out.effects_flushed = try graph.flushEffects();

        // 5. Compute next wakeup.
        if (graph.hasDirtyWork()) {
            out.next_wake_ns = 0;
        } else if (self.nextWakeDelay()) |delay| {
            out.next_wake_ns = delay.ns;
        }
        self.turns_run += 1;
        return out;
    }
};

/// Coalesces rapid triggers so work runs once `delay` elapses after the last trigger.
pub const Debouncer = struct {
    delay: core.time.Duration,
    deadline: ?core.time.Instant = null,

    pub fn init(delay: core.time.Duration) Debouncer {
        return .{ .delay = delay };
    }

    pub fn trigger(self: *Debouncer, now: core.time.Instant) void {
        self.deadline = now.plus(self.delay);
    }

    pub fn cancel(self: *Debouncer) void {
        self.deadline = null;
    }

    pub fn poll(self: *Debouncer, now: core.time.Instant) bool {
        const d = self.deadline orelse return false;
        if (now.ns < d.ns) return false;
        self.deadline = null;
        return true;
    }
};

/// Limits execution to at most once per `interval`.
pub const Throttler = struct {
    interval: core.time.Duration,
    last_fired: ?core.time.Instant = null,

    pub fn init(interval: core.time.Duration) Throttler {
        return .{ .interval = interval };
    }

    pub fn allow(self: *Throttler, now: core.time.Instant) bool {
        if (self.last_fired) |prev| {
            if (now.since(prev).ns < self.interval.ns) return false;
        }
        self.last_fired = now;
        return true;
    }
};

test "turn scheduler orders priority tasks, fires timers, and sleeps when idle" {
    var clock = core.time.FakeClock{};
    var sched = TurnScheduler.init(std.testing.allocator, clock.clock());
    defer sched.deinit();
    var g = graph_mod.Graph.init(std.testing.allocator);
    defer g.deinit();

    // Idle returns null wake delay (no spinning).
    try std.testing.expect(sched.nextWakeDelay() == null);

    var order: [4]u8 = undefined;
    var len: usize = 0;
    const Rec = struct {
        buf: *[4]u8,
        len: *usize,
        tag: u8,
        fn run(self: *@This()) void {
            self.buf[self.len.*] = self.tag;
            self.len.* += 1;
        }
    };
    var r_idle = Rec{ .buf = &order, .len = &len, .tag = 'I' };
    var r_input = Rec{ .buf = &order, .len = &len, .tag = 'P' };
    var r_imm = Rec{ .buf = &order, .len = &len, .tag = '!' };
    var r_timer = Rec{ .buf = &order, .len = &len, .tag = 'T' };

    try sched.scheduleTask(.idle, &r_idle, Rec.run);
    try sched.scheduleTask(.input, &r_input, Rec.run);
    try sched.scheduleTask(.immediate, &r_imm, Rec.run);
    _ = try sched.setTimer(core.time.Duration.fromMs(50), &r_timer, Rec.run);

    const s1 = try sched.runTurn(&g, null, 10);
    try std.testing.expectEqual(@as(usize, 3), s1.tasks_run);
    try std.testing.expectEqual(@as(usize, 0), s1.timers_fired);
    try std.testing.expectEqualStrings("!PI", order[0..len]);
    try std.testing.expectEqual(@as(?i64, 50 * core.time.ns_per_ms), s1.next_wake_ns);

    clock.advance(core.time.Duration.fromMs(50));
    const s2 = try sched.runTurn(&g, null, 10);
    try std.testing.expectEqual(@as(usize, 1), s2.timers_fired);
    try std.testing.expectEqualStrings("!PIT", order[0..len]);
    try std.testing.expect(s2.next_wake_ns == null);
}

test "debouncer and throttler control trigger cadence" {
    var deb = Debouncer.init(core.time.Duration.fromMs(100));
    deb.trigger(core.time.Instant.fromNs(0));
    deb.trigger(core.time.Instant.fromNs(80 * core.time.ns_per_ms));
    try std.testing.expect(!deb.poll(core.time.Instant.fromNs(150 * core.time.ns_per_ms)));
    try std.testing.expect(deb.poll(core.time.Instant.fromNs(180 * core.time.ns_per_ms)));

    var thr = Throttler.init(core.time.Duration.fromMs(100));
    try std.testing.expect(thr.allow(core.time.Instant.fromNs(0)));
    try std.testing.expect(!thr.allow(core.time.Instant.fromNs(50 * core.time.ns_per_ms)));
    try std.testing.expect(thr.allow(core.time.Instant.fromNs(100 * core.time.ns_per_ms)));
}
