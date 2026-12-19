//! Atomic primitives. Everything here is lock-free except `Once`, which spins.
const std = @import("std");

pub const Ordering = std.builtin.AtomicOrder;
pub const Value = std.atomic.Value;

pub fn Atomic(comptime T: type) type {
    return std.atomic.Value(T);
}

pub fn spinLoopHint() void {
    std.atomic.spinLoopHint();
}

/// A minimal test-and-set spin lock for very short critical sections.
pub const SpinLock = struct {
    locked: std.atomic.Value(bool) = .init(false),

    pub const init: SpinLock = .{};

    pub fn tryAcquire(self: *SpinLock) bool {
        return self.locked.cmpxchgStrong(false, true, .acquire, .monotonic) == null;
    }

    pub fn acquire(self: *SpinLock) void {
        while (!self.tryAcquire()) spinLoopHint();
    }

    pub fn release(self: *SpinLock) void {
        self.locked.store(false, .release);
    }
};

/// Runs an initialization exactly once, spinning any other caller until the
/// first one finishes. The function must not fail, or the state stays busy.
pub const Once = struct {
    state: std.atomic.Value(u8) = .init(pending),

    const pending: u8 = 0;
    const running: u8 = 1;
    const done: u8 = 2;

    pub fn isDone(self: *const Once) bool {
        return self.state.load(.acquire) == done;
    }

    pub fn call(self: *Once, comptime function: anytype, args: anytype) void {
        if (self.state.load(.acquire) == done) return;
        if (self.state.cmpxchgStrong(pending, running, .acquire, .monotonic) == null) {
            @call(.auto, function, args);
            self.state.store(done, .release);
        } else {
            while (self.state.load(.acquire) != done) spinLoopHint();
        }
    }
};

/// Reference count with release/acquire ordering on the final drop.
pub const RefCount = struct {
    count: std.atomic.Value(u32) = .init(1),

    pub fn init() RefCount {
        return .{};
    }

    pub fn current(self: *const RefCount) u32 {
        return self.count.load(.acquire);
    }

    pub fn retain(self: *RefCount) void {
        const previous = self.count.fetchAdd(1, .monotonic);
        std.debug.assert(previous != 0);
    }

    /// Returns true when this call dropped the last reference.
    pub fn release(self: *RefCount) bool {
        const previous = self.count.fetchSub(1, .release);
        std.debug.assert(previous != 0);
        if (previous == 1) {
            _ = self.count.load(.acquire);
            return true;
        }
        return false;
    }
};

/// An atomic counter with convenient arithmetic.
pub fn Counter(comptime T: type) type {
    return struct {
        value: std.atomic.Value(T) = .init(0),

        const Self = @This();

        pub fn get(self: *const Self) T {
            return self.value.load(.acquire);
        }

        pub fn set(self: *Self, new: T) void {
            self.value.store(new, .release);
        }

        pub fn add(self: *Self, delta: T) T {
            return self.value.fetchAdd(delta, .monotonic) + delta;
        }

        pub fn increment(self: *Self) T {
            return self.add(1);
        }

        pub fn decrement(self: *Self) T {
            return self.value.fetchSub(1, .monotonic) - 1;
        }

        pub fn reset(self: *Self) void {
            self.value.store(0, .release);
        }
    };
}

test "spin lock and once" {
    var lock: SpinLock = .{};
    try std.testing.expect(lock.tryAcquire());
    try std.testing.expect(!lock.tryAcquire());
    lock.release();
    lock.acquire();
    lock.release();

    var once: Once = .{};
    var calls: usize = 0;
    const context = struct {
        fn run(counter: *usize) void {
            counter.* += 1;
        }
    };
    once.call(context.run, .{&calls});
    once.call(context.run, .{&calls});
    try std.testing.expectEqual(@as(usize, 1), calls);
    try std.testing.expect(once.isDone());
}

test "reference counting reaches zero once" {
    var refs = RefCount.init();
    refs.retain();
    try std.testing.expectEqual(@as(u32, 2), refs.current());
    try std.testing.expect(!refs.release());
    try std.testing.expect(refs.release());
    try std.testing.expectEqual(@as(u32, 0), refs.current());
}

test "atomic counter" {
    var counter = Counter(u32){};
    try std.testing.expectEqual(@as(u32, 1), counter.increment());
    try std.testing.expectEqual(@as(u32, 4), counter.add(3));
    try std.testing.expectEqual(@as(u32, 3), counter.decrement());
    try std.testing.expectEqual(@as(u32, 3), counter.get());
    counter.reset();
    try std.testing.expectEqual(@as(u32, 0), counter.get());
}
