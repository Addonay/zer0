//! Background work that can be cancelled (spec 41): a `Task` handle the work
//! checks at its own checkpoints, latest-wins keys, owner lifetimes, and a
//! delivery step on the UI thread that drops results nobody wants any more.
//!
//! A task is admitted into a `Registry`, runs on the registry's `Io.Group`,
//! and when it returns, hands itself to the UI thread through `post_fn`
//! (the window's command queue). There `finish` delivers the result, unless
//! the task was cancelled in the meantime: superseded by a newer task with
//! the same key, its owner gone, or cancelled by hand. A dropped result goes
//! through the task's `discard` so whatever it owns is freed. Cancelling
//! never waits for the work; the work stops at its next `checkpoint`.
const std = @import("std");

pub const TaskId = enum(u64) { none = 0, _ };

/// What running work sees of its own task.
pub const Task = struct {
    state: *State,

    /// `error.Canceled` once nobody wants the result any more. Call it
    /// between steps of long work.
    pub fn checkpoint(self: Task) error{Canceled}!void {
        if (self.isCancelled()) return error.Canceled;
    }

    pub fn isCancelled(self: Task) bool {
        return self.state.cancelled.load(.acquire);
    }

    pub fn id(self: Task) TaskId {
        return self.state.id;
    }
};

/// Where an accepted result goes on the UI thread.
pub const Sink = struct {
    ctx: *anyopaque,
    /// Run an action, given as its bytes, through the app.
    dispatch: *const fn (*anyopaque, []const u8) anyerror!void,
};

pub const VTable = struct {
    /// UI thread: hand the result over.
    deliver: *const fn (*State, *const Sink) anyerror!void,
    /// The result will not be delivered: free what it owns.
    discard: *const fn (*State) void,
    /// Free the task's own memory.
    free: *const fn (*State) void,
};

/// The part of a task every kind shares. The typed rest lives around it.
pub const State = struct {
    registry: *Registry,
    id: TaskId,
    /// Nonzero: a newer task with this key cancels this one.
    key: u64,
    /// Nonzero: `cancelOwner` with this token cancels it.
    owner: u64,
    cancelled: std.atomic.Value(bool) = .init(false),
    /// Set by the worker once the result is in place.
    finished: bool = false,
    vtable: *const VTable,
};

pub const Registry = struct {
    allocator: std.mem.Allocator,
    io: std.Io,
    mutex: std.Io.Mutex = .init,
    group: std.Io.Group = .init,
    live: std.ArrayList(*State) = .empty,
    next_id: u64 = 1,
    /// Worker thread: hand a finished task to the UI thread. Without it,
    /// finished tasks wait in `live` until `takeFinished`.
    post_ctx: ?*anyopaque = null,
    post_fn: ?*const fn (?*anyopaque, *State) void = null,
    delivered: u64 = 0,
    dropped: u64 = 0,

    pub fn init(allocator: std.mem.Allocator, io: std.Io) Registry {
        return .{ .allocator = allocator, .io = io };
    }

    /// Cancels and waits for every task, then frees those never handed on.
    pub fn deinit(self: *Registry) void {
        self.stop();
        for (self.live.items) |s| {
            if (s.finished) s.vtable.discard(s);
            s.vtable.free(s);
        }
        self.live.deinit(self.allocator);
        self.* = undefined;
    }

    fn lock(self: *Registry) void {
        self.mutex.lockUncancelable(self.io);
    }

    fn unlock(self: *Registry) void {
        self.mutex.unlock(self.io);
    }

    pub fn nextId(self: *Registry) TaskId {
        self.lock();
        defer self.unlock();
        defer self.next_id += 1;
        return @fromBackingInt(@intCast(self.next_id));
    }

    /// Track `state`, cancelling any live task with the same nonzero key.
    pub fn admit(self: *Registry, state: *State) !void {
        self.lock();
        defer self.unlock();
        try self.live.ensureUnusedCapacity(self.allocator, 1);
        if (state.key != 0) for (self.live.items) |s| {
            if (s.key == state.key) s.cancelled.store(true, .release);
        };
        self.live.appendAssumeCapacity(state);
    }

    fn remove(self: *Registry, state: *State) void {
        self.lock();
        defer self.unlock();
        for (self.live.items, 0..) |s, i| if (s == state) {
            _ = self.live.swapRemove(i);
            return;
        };
    }

    pub fn cancel(self: *Registry, id: TaskId) void {
        self.cancelWhere(.id, @backingInt(id));
    }

    pub fn cancelKey(self: *Registry, key: u64) void {
        if (key != 0) self.cancelWhere(.key, key);
    }

    pub fn cancelOwner(self: *Registry, owner: u64) void {
        if (owner != 0) self.cancelWhere(.owner, owner);
    }

    fn cancelWhere(self: *Registry, comptime field: enum { id, key, owner }, value: u64) void {
        self.lock();
        defer self.unlock();
        for (self.live.items) |s| {
            const v: u64 = switch (field) {
                .id => @backingInt(s.id),
                .key => s.key,
                .owner => s.owner,
            };
            if (v == value) s.cancelled.store(true, .release);
        }
    }

    /// Still running or waiting to be delivered, and not cancelled.
    pub fn isRunning(self: *Registry, id: TaskId) bool {
        self.lock();
        defer self.unlock();
        for (self.live.items) |s| if (s.id == id) return !s.cancelled.load(.acquire);
        return false;
    }

    pub fn liveCount(self: *Registry) usize {
        self.lock();
        defer self.unlock();
        return self.live.items.len;
    }

    /// Worker thread: the result is in place.
    pub fn complete(self: *Registry, state: *State) void {
        {
            self.lock();
            defer self.unlock();
            state.finished = true;
        }
        if (self.post_fn) |post| post(self.post_ctx, state);
    }

    /// UI thread: deliver a finished task's result, or drop it when it was
    /// cancelled, and free the task.
    pub fn finish(self: *Registry, state: *State, sink: *const Sink) anyerror!void {
        self.remove(state);
        defer state.vtable.free(state);
        if (state.cancelled.load(.acquire)) {
            state.vtable.discard(state);
            self.dropped += 1;
            return;
        }
        self.delivered += 1;
        try state.vtable.deliver(state, sink);
    }

    /// Drop a finished task without delivering it, as when the queue that
    /// held it goes away.
    pub fn drop(self: *Registry, state: *State) void {
        self.remove(state);
        state.vtable.discard(state);
        state.vtable.free(state);
        self.dropped += 1;
    }

    /// Finished tasks not handed on through `post_fn`, for a caller that
    /// polls instead. Each is removed and must go to `finish` or `drop`.
    pub fn takeFinished(self: *Registry, out: *std.ArrayList(*State)) !void {
        self.lock();
        defer self.unlock();
        var i: usize = 0;
        while (i < self.live.items.len) {
            const s = self.live.items[i];
            if (s.finished) {
                try out.append(self.allocator, s);
                _ = self.live.swapRemove(i);
            } else i += 1;
        }
    }

    /// Cancel every task and wait until all of them have returned.
    pub fn stop(self: *Registry) void {
        {
            self.lock();
            defer self.unlock();
            for (self.live.items) |s| s.cancelled.store(true, .release);
        }
        self.group.cancel(self.io);
    }

    pub const SpawnOptions = struct {
        /// Nonzero: latest wins among tasks with this key.
        key: u64 = 0,
        /// Nonzero: cancelled with `cancelOwner(owner)`.
        owner: u64 = 0,
    };

    /// Run `work` in the background. Its first parameter may be a `Task`;
    /// `args` are the rest. `Hooks` decides what happens to the result:
    /// `deliver(*Payload, Result, *const Sink) !void` on the UI thread, and
    /// `discard(*Payload, Result) void` when it is dropped.
    pub fn spawn(
        self: *Registry,
        comptime work: anytype,
        args: ArgsOf(work),
        payload: anytype,
        comptime Hooks: type,
        opts: SpawnOptions,
    ) !TaskId {
        const Payload = @TypeOf(payload);
        const R = ResultOf(work);
        const Typed = struct {
            base: State,
            args: ArgsOf(work),
            payload: Payload,
            result: R = undefined,

            fn run(t: *@This()) void {
                t.result = if (comptime takesTask(work))
                    @call(.auto, work, .{Task{ .state = &t.base }} ++ t.args)
                else
                    @call(.auto, work, t.args);
                t.base.registry.complete(&t.base);
            }
            fn deliver(s: *State, sink: *const Sink) anyerror!void {
                const t: *@This() = @alignCast(@fieldParentPtr("base", s));
                return Hooks.deliver(&t.payload, t.result, sink);
            }
            fn discard(s: *State) void {
                const t: *@This() = @alignCast(@fieldParentPtr("base", s));
                if (s.finished) Hooks.discard(&t.payload, t.result);
            }
            fn free(s: *State) void {
                const t: *@This() = @alignCast(@fieldParentPtr("base", s));
                s.registry.allocator.destroy(t);
            }
            const vtable: VTable = .{ .deliver = deliver, .discard = discard, .free = free };
        };
        const t = try self.allocator.create(Typed);
        t.* = .{
            .base = .{ .registry = self, .id = self.nextId(), .key = opts.key, .owner = opts.owner, .vtable = &Typed.vtable },
            .args = args,
            .payload = payload,
        };
        self.admit(&t.base) catch |err| {
            self.allocator.destroy(t);
            return err;
        };
        self.group.concurrent(self.io, Typed.run, .{t}) catch |err| {
            self.remove(&t.base);
            self.allocator.destroy(t);
            return err;
        };
        return t.base.id;
    }
};

fn takesTask(comptime work: anytype) bool {
    const params = @typeInfo(@TypeOf(work)).@"fn".param_types;
    return params.len > 0 and params[0] == Task;
}

/// The arguments `work` takes after its optional leading `Task`.
pub fn ArgsOf(comptime work: anytype) type {
    const params = @typeInfo(@TypeOf(work)).@"fn".param_types;
    const skip: usize = if (takesTask(work)) 1 else 0;
    var types: [params.len - skip]type = undefined;
    for (params[skip..], 0..) |p, i| types[i] = p.?;
    const fixed = types;
    return @Tuple(&fixed);
}

pub fn ResultOf(comptime work: anytype) type {
    return @typeInfo(@TypeOf(work)).@"fn".return_type.?;
}

/// `ResultOf` as an action carries it: any error set becomes `anyerror`, so
/// the action can name the type whatever `work` can fail with.
pub fn PayloadOf(comptime work: anytype) type {
    const R = ResultOf(work);
    return switch (@typeInfo(R)) {
        .error_union => |e| anyerror!e.payload,
        else => R,
    };
}

test "latest wins, owners cancel, and dropped results are discarded" {
    var reg = Registry.init(std.testing.allocator, std.testing.io);
    defer reg.deinit();

    const W = struct {
        fn slow(task: Task, n: u32) error{Canceled}!u32 {
            var spins: usize = 0;
            while (spins < 200_000_000) : (spins += 1) {
                try task.checkpoint();
                std.atomic.spinLoopHint();
            }
            return n;
        }
        fn quick(n: u32) u32 {
            return n * 2;
        }
    };
    const Hooks = struct {
        fn deliver(p: **std.ArrayList(u32), r: anytype, _: *const Sink) anyerror!void {
            const v = if (@typeInfo(@TypeOf(r)) == .error_union) try r else r;
            try p.*.append(std.testing.allocator, v);
        }
        fn discard(p: **std.ArrayList(u32), _: anytype) void {
            p.*.append(std.testing.allocator, 0) catch {};
        }
    };
    var got: std.ArrayList(u32) = .empty;
    defer got.deinit(std.testing.allocator);
    const sink: Sink = .{ .ctx = undefined, .dispatch = undefined };

    const first = try reg.spawn(W.slow, .{1}, &got, Hooks, .{ .key = 9 });
    const second = try reg.spawn(W.quick, .{21}, &got, Hooks, .{ .key = 9 });
    try std.testing.expect(!reg.isRunning(first));
    try std.testing.expect(reg.isRunning(second) or reg.liveCount() > 0);
    const owned = try reg.spawn(W.slow, .{3}, &got, Hooks, .{ .owner = 77 });
    reg.cancelOwner(77);
    try std.testing.expect(!reg.isRunning(owned));

    try reg.group.await(std.testing.io);
    var done: std.ArrayList(*State) = .empty;
    defer done.deinit(std.testing.allocator);
    try reg.takeFinished(&done);
    try std.testing.expectEqual(@as(usize, 3), done.items.len);
    for (done.items) |s| try reg.finish(s, &sink);
    // The quick one is delivered; the two cancelled ones are dropped.
    std.mem.sort(u32, got.items, {}, std.sort.asc(u32));
    try std.testing.expectEqualSlices(u32, &.{ 0, 0, 42 }, got.items);
    try std.testing.expectEqual(@as(u64, 2), reg.dropped);
}
