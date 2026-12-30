//! Swapchain lease protocol and completion-serial deferred destruction queue
//! implementing `spec/14-graph.md` (pre-acquire cancellation, post-acquire
//! non-cancellable commit, device epoch invalidation, zero cross-epoch fences).
const std = @import("std");
const ids = @import("ids.zig");

pub const AcquireStatus = enum(u8) {
    ready,
    temporarily_unavailable,
    resize_required,
    lost,
    fatal,
};

pub const LeasePhase = enum(u8) {
    idle,
    encoding_pre_acquire,
    acquired_must_submit,
    submitted,
};

pub const DeferredDestroy = struct {
    handle_id: u64,
    device_epoch: ids.DeviceEpoch,
    serial: ids.CompletionSerial,
};

pub const LeaseProtocol = struct {
    allocator: std.mem.Allocator,
    device_epoch: ids.DeviceEpoch = 1,
    next_serial: u64 = 1,
    phase: LeasePhase = .idle,
    pending_destroys: std.ArrayList(DeferredDestroy) = .empty,
    destroyed_count: u64 = 0,
    stale_fences_dropped: u64 = 0,

    pub fn init(allocator: std.mem.Allocator) LeaseProtocol {
        return .{ .allocator = allocator };
    }

    pub fn deinit(self: *LeaseProtocol) void {
        self.pending_destroys.deinit(self.allocator);
        self.* = undefined;
    }

    pub fn beginEncoding(self: *LeaseProtocol) bool {
        if (self.phase != .idle) return false;
        self.phase = .encoding_pre_acquire;
        return true;
    }

    /// Cancel encoding ONLY before swapchain acquisition (`spec/14-graph.md`).
    pub fn cancelBeforeAcquire(self: *LeaseProtocol) bool {
        if (self.phase != .encoding_pre_acquire) return false;
        self.phase = .idle;
        return true;
    }

    pub fn onAcquire(self: *LeaseProtocol, status: AcquireStatus) void {
        switch (status) {
            .ready => self.phase = .acquired_must_submit,
            .temporarily_unavailable, .resize_required, .fatal => self.phase = .idle,
            .lost => self.onDeviceLost(),
        }
    }

    /// Submit acquired frame and return completion serial tying deferred destructions.
    pub fn submit(self: *LeaseProtocol) ?ids.CompletionSerial {
        if (self.phase != .acquired_must_submit) return null;
        const serial: ids.CompletionSerial = @fromBackingInt(@intCast(self.next_serial));
        self.next_serial += 1;
        self.phase = .idle;
        return serial;
    }

    pub fn deferDestroy(self: *LeaseProtocol, handle_id: u64, serial: ids.CompletionSerial) !void {
        try self.pending_destroys.append(self.allocator, .{
            .handle_id = handle_id,
            .device_epoch = self.device_epoch,
            .serial = serial,
        });
    }

    /// Complete all resources up to `serial` matching `epoch`; never accept an
    /// old fence from a previous device epoch!
    pub fn onComplete(self: *LeaseProtocol, epoch: ids.DeviceEpoch, serial: ids.CompletionSerial) usize {
        if (epoch != self.device_epoch) {
            self.stale_fences_dropped += 1;
            return 0;
        }
        var freed: usize = 0;
        var i: usize = 0;
        while (i < self.pending_destroys.items.len) {
            const d = self.pending_destroys.items[i];
            if (d.device_epoch == epoch and @backingInt(d.serial) <= @backingInt(serial)) {
                _ = self.pending_destroys.orderedRemove(i);
                freed += 1;
                self.destroyed_count += 1;
            } else {
                i += 1;
            }
        }
        return freed;
    }

    /// On device loss increment epoch and discard stale device-owned handles immediately.
    pub fn onDeviceLost(self: *LeaseProtocol) void {
        self.device_epoch += 1;
        self.destroyed_count += self.pending_destroys.items.len;
        self.pending_destroys.clearRetainingCapacity();
        self.phase = .idle;
    }
};

test "lease protocol forbids post-acquire cancel and drops fences from old device epochs" {
    var lp = LeaseProtocol.init(std.testing.allocator);
    defer lp.deinit();

    try std.testing.expect(lp.beginEncoding());
    try std.testing.expect(lp.cancelBeforeAcquire());

    try std.testing.expect(lp.beginEncoding());
    lp.onAcquire(.ready);
    // Once acquired, cannot cancel!
    try std.testing.expect(!lp.cancelBeforeAcquire());
    const s1 = lp.submit().?;
    try lp.deferDestroy(99, s1);

    // Wrong epoch completion ignored.
    try std.testing.expectEqual(@as(usize, 0), lp.onComplete(999, s1));
    try std.testing.expectEqual(@as(u64, 1), lp.stale_fences_dropped);
    // Matching epoch releases deferred resource.
    try std.testing.expectEqual(@as(usize, 1), lp.onComplete(1, s1));

    // Device loss increments epoch cleanly.
    const s2: ids.CompletionSerial = @fromBackingInt(@intCast(2));
    try lp.deferDestroy(100, s2);
    lp.onDeviceLost();
    try std.testing.expectEqual(@as(ids.DeviceEpoch, 2), lp.device_epoch);
    try std.testing.expectEqual(@as(usize, 0), lp.pending_destroys.items.len);
}
