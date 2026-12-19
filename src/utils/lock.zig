//! Small spin locks that need no Io instance. They are for short critical
//! sections around in-memory state, not for blocking work.
const std = @import("std");

/// Mutual exclusion with a test-and-set word.
pub const Mutex = struct {
    state: std.atomic.Value(u32) = .init(0),

    pub const init: Mutex = .{};

    pub fn tryLock(self: *Mutex) bool {
        return self.state.cmpxchgStrong(0, 1, .acquire, .monotonic) == null;
    }

    pub fn lock(self: *Mutex) void {
        while (!self.tryLock()) std.atomic.spinLoopHint();
    }

    pub fn unlock(self: *Mutex) void {
        self.state.store(0, .release);
    }
};

/// A single-writer, many-reader spin lock. Writers are not favored, so a
/// steady stream of readers can starve them.
pub const RwLock = struct {
    state: std.atomic.Value(u32) = .init(0),

    const writer_bit: u32 = 1 << 31;

    pub const init: RwLock = .{};

    pub fn tryLockShared(self: *RwLock) bool {
        const current = self.state.load(.monotonic);
        if (current & writer_bit != 0) return false;
        return self.state.cmpxchgWeak(current, current + 1, .acquire, .monotonic) == null;
    }

    pub fn lockShared(self: *RwLock) void {
        while (!self.tryLockShared()) std.atomic.spinLoopHint();
    }

    pub fn unlockShared(self: *RwLock) void {
        _ = self.state.fetchSub(1, .release);
    }

    pub fn tryLockExclusive(self: *RwLock) bool {
        return self.state.cmpxchgStrong(0, writer_bit, .acquire, .monotonic) == null;
    }

    pub fn lockExclusive(self: *RwLock) void {
        while (!self.tryLockExclusive()) std.atomic.spinLoopHint();
    }

    pub fn unlockExclusive(self: *RwLock) void {
        self.state.store(0, .release);
    }
};

/// RAII guard for any lock type with `unlock`.
pub fn Guard(comptime Lock: type) type {
    return struct {
        lock: *Lock,

        pub fn release(self: @This()) void {
            self.lock.unlock();
        }
    };
}

pub fn guard(lock: anytype) Guard(@TypeOf(lock.*)) {
    lock.lock();
    return .{ .lock = lock };
}

pub const RwGuard = struct {
    lock: *RwLock,
    exclusive: bool,

    pub fn release(self: RwGuard) void {
        if (self.exclusive) self.lock.unlockExclusive() else self.lock.unlockShared();
    }
};

pub fn guardExclusive(lock: *RwLock) RwGuard {
    lock.lockExclusive();
    return .{ .lock = lock, .exclusive = true };
}

pub fn guardShared(lock: *RwLock) RwGuard {
    lock.lockShared();
    return .{ .lock = lock, .exclusive = false };
}

test "mutex and guards" {
    var mutex: Mutex = .{};
    {
        var held = guard(&mutex);
        try std.testing.expect(!mutex.tryLock());
        held.release();
    }
    try std.testing.expect(mutex.tryLock());
    mutex.unlock();
}

test "readers exclude writers" {
    var lock: RwLock = .{};
    lock.lockShared();
    try std.testing.expect(!lock.tryLockExclusive());
    lock.lockShared();
    lock.unlockShared();
    lock.unlockShared();
    try std.testing.expect(lock.tryLockExclusive());
    try std.testing.expect(!lock.tryLockShared());
    lock.unlockExclusive();
    {
        var exclusive = guardExclusive(&lock);
        try std.testing.expect(!lock.tryLockShared());
        exclusive.release();
    }
    var shared = guardShared(&lock);
    shared.release();
}
