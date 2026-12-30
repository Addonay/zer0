//! Explicit deterministic presenter state machine implementing `spec/42-present.md`.
//! Returns declarative side-effects rather than calling graphics drivers directly,
//! keeping submitted-serial resource pins separate from admission state so even
//! completions arriving after `close` still release GPU pins cleanly.
const std = @import("std");
const ids = @import("ids.zig");

pub const SuspendReason = enum(u8) { hidden, occluded, minimized };

pub const SurfaceState = union(enum) {
    detached,
    waiting_for_scene: ids.SurfaceEpoch,
    idle: ids.SnapshotId,
    scheduled: struct {
        base: ids.SnapshotId,
        wake: ids.WakeAttempt,
        due_ns: u64,
    },
    blocked: struct {
        latest: ids.SnapshotId,
        wait: ids.WaitToken,
    },
    suspended: struct {
        last: ?ids.SnapshotId,
        cause: SuspendReason,
    },
    recovering: struct {
        device_epoch: ids.DeviceEpoch,
        attempt: u32,
    },
    closed,
};

pub const Event = union(enum) {
    attach,
    snapshot: struct {
        version: ids.SceneVersion,
        snapshot_id: ids.SnapshotId,
    },
    patch: struct {
        base_version: ids.SceneVersion,
        dest_version: ids.SceneVersion,
        valid_targets: bool,
    },
    timer: struct {
        attempt: ids.WakeAttempt,
    },
    acquire_deferred: ids.WaitToken,
    submit: struct {
        serial: ids.CompletionSerial,
        snapshot_id: ids.SnapshotId,
        more_work: bool,
    },
    completion: struct {
        device_epoch: ids.DeviceEpoch,
        serial: ids.CompletionSerial,
    },
    hidden: SuspendReason,
    resume_visible,
    resize: struct {
        new_geometry_epoch: u64,
    },
    device_lost,
    close,
};

pub const Effect = union(enum) {
    request_full_snapshot,
    schedule_frame: ids.WakeAttempt,
    withdraw_wake,
    request_paced_retry: ids.WaitToken,
    apply_patch,
    release_serial_pins: ids.CompletionSerial,
    begin_recovery: ids.DeviceEpoch,
    drop_stale_event,
};

pub const SubmittedPin = struct {
    serial: ids.CompletionSerial,
    device_epoch: ids.DeviceEpoch,
    snapshot_id: ids.SnapshotId,
};

pub const PresenterMachine = struct {
    allocator: std.mem.Allocator,
    state: SurfaceState = .detached,
    device_epoch: ids.DeviceEpoch = 1,
    surface_epoch: ids.SurfaceEpoch = 0,
    installed_version: ids.SceneVersion = .{},
    latest_snapshot: ids.SnapshotId = .none,
    next_attempt: u64 = 1,
    live_attempt: ids.WakeAttempt = .none,
    submitted_pins: std.ArrayList(SubmittedPin) = .empty,
    resync_pending: bool = false,
    snapshot_requests: u64 = 0,
    wake_count: u64 = 0,
    dead_target_drops: u64 = 0,
    pins_released: u64 = 0,

    pub fn init(allocator: std.mem.Allocator) PresenterMachine {
        return .{ .allocator = allocator };
    }

    pub fn deinit(self: *PresenterMachine) void {
        self.submitted_pins.deinit(self.allocator);
        self.* = undefined;
    }

    pub fn livePinCount(self: *const PresenterMachine) usize {
        return self.submitted_pins.items.len;
    }

    pub fn handle(self: *PresenterMachine, ev: Event, effects: *std.ArrayList(Effect)) !void {
        // Completion MUST release pins even when closed or superseded!
        if (ev == .completion) {
            const c = ev.completion;
            for (self.submitted_pins.items, 0..) |pin, i| {
                if (pin.serial == c.serial and pin.device_epoch == c.device_epoch) {
                    _ = self.submitted_pins.orderedRemove(i);
                    self.pins_released += 1;
                    try effects.append(self.allocator, .{ .release_serial_pins = c.serial });
                    return;
                }
            }
            try effects.append(self.allocator, .drop_stale_event);
            return;
        }

        if (self.state == .closed) {
            try effects.append(self.allocator, .drop_stale_event);
            return;
        }

        switch (ev) {
            .attach => {
                self.surface_epoch += 1;
                self.resync_pending = true;
                self.snapshot_requests += 1;
                self.state = .{ .waiting_for_scene = self.surface_epoch };
                try effects.append(self.allocator, .request_full_snapshot);
            },
            .snapshot => |s| {
                if (!s.version.matchesDomain(self.device_epoch, self.surface_epoch)) {
                    try effects.append(self.allocator, .drop_stale_event);
                    return;
                }
                if (self.latest_snapshot != .none and !s.version.isNewerThan(self.installed_version)) {
                    try effects.append(self.allocator, .drop_stale_event);
                    return;
                }
                self.installed_version = s.version;
                self.latest_snapshot = s.snapshot_id;
                self.resync_pending = false;
                try self.scheduleNext(effects);
            },
            .patch => |p| {
                if (!p.valid_targets) {
                    self.dead_target_drops += 1;
                    try self.requestResyncOnce(effects);
                    return;
                }
                if (!p.base_version.eql(self.installed_version)) {
                    try self.requestResyncOnce(effects);
                    return;
                }
                self.installed_version = p.dest_version;
                try effects.append(self.allocator, .apply_patch);
                try self.scheduleNext(effects);
            },
            .timer => |t| {
                if (self.state != .scheduled or t.attempt != self.live_attempt) {
                    try effects.append(self.allocator, .drop_stale_event);
                    return;
                }
                self.wake_count += 1;
                self.state = .{ .idle = self.latest_snapshot };
            },
            .acquire_deferred => |tok| {
                self.state = .{ .blocked = .{ .latest = self.latest_snapshot, .wait = tok } };
                try effects.append(self.allocator, .{ .request_paced_retry = tok });
            },
            .submit => |sub| {
                try self.submitted_pins.append(self.allocator, .{
                    .serial = sub.serial,
                    .device_epoch = self.device_epoch,
                    .snapshot_id = sub.snapshot_id,
                });
                if (sub.more_work) {
                    try self.scheduleNext(effects);
                } else {
                    self.state = .{ .idle = sub.snapshot_id };
                }
            },
            .hidden => |reason| {
                self.live_attempt = .none;
                self.state = .{ .suspended = .{
                    .last = if (self.latest_snapshot == .none) null else self.latest_snapshot,
                    .cause = reason,
                } };
                try effects.append(self.allocator, .withdraw_wake);
            },
            .resume_visible => {
                if (self.state == .suspended) {
                    if (self.latest_snapshot != .none) {
                        try self.scheduleNext(effects);
                    } else {
                        self.state = .{ .waiting_for_scene = self.surface_epoch };
                        try self.requestResyncOnce(effects);
                    }
                }
            },
            .resize => {
                self.surface_epoch += 1;
                self.live_attempt = .none;
                self.state = .{ .waiting_for_scene = self.surface_epoch };
                self.resync_pending = false;
                try self.requestResyncOnce(effects);
            },
            .device_lost => {
                self.device_epoch += 1;
                self.live_attempt = .none;
                // Invalidate old-epoch pins immediately during recovery.
                var i: usize = 0;
                while (i < self.submitted_pins.items.len) {
                    if (self.submitted_pins.items[i].device_epoch < self.device_epoch) {
                        _ = self.submitted_pins.orderedRemove(i);
                        self.pins_released += 1;
                    } else {
                        i += 1;
                    }
                }
                self.state = .{ .recovering = .{ .device_epoch = self.device_epoch, .attempt = 1 } };
                try effects.append(self.allocator, .{ .begin_recovery = self.device_epoch });
            },
            .close => {
                self.live_attempt = .none;
                self.state = .closed;
                try effects.append(self.allocator, .withdraw_wake);
            },
            .completion => unreachable,
        }
    }

    fn scheduleNext(self: *PresenterMachine, effects: *std.ArrayList(Effect)) !void {
        const attempt: ids.WakeAttempt = @fromBackingInt(@intCast(self.next_attempt));
        self.next_attempt += 1;
        self.live_attempt = attempt;
        self.state = .{ .scheduled = .{ .base = self.latest_snapshot, .wake = attempt, .due_ns = 0 } };
        try effects.append(self.allocator, .{ .schedule_frame = attempt });
    }

    fn requestResyncOnce(self: *PresenterMachine, effects: *std.ArrayList(Effect)) !void {
        if (self.resync_pending) return;
        self.resync_pending = true;
        self.snapshot_requests += 1;
        try effects.append(self.allocator, .request_full_snapshot);
    }
};

test "presenter state machine drops late timers after close yet still releases submitted pins" {
    var pm = PresenterMachine.init(std.testing.allocator);
    defer pm.deinit();
    var fx: std.ArrayList(Effect) = .empty;
    defer fx.deinit(std.testing.allocator);

    try pm.handle(.attach, &fx);
    try pm.handle(.{ .snapshot = .{
        .version = .{ .device = 1, .surface = 1, .scene = 1, .sequence = 0 },
        .snapshot_id = @fromBackingInt(@intCast(10)),
    } }, &fx);
    const live_wake = pm.live_attempt;

    // Dropped patch triggers only one bounded resync request.
    try pm.handle(.{ .patch = .{
        .base_version = .{ .device = 1, .surface = 1, .scene = 99, .sequence = 0 },
        .dest_version = .{ .device = 1, .surface = 1, .scene = 100, .sequence = 0 },
        .valid_targets = true,
    } }, &fx);
    try pm.handle(.{ .patch = .{
        .base_version = .{ .device = 1, .surface = 1, .scene = 101, .sequence = 0 },
        .dest_version = .{ .device = 1, .surface = 1, .scene = 102, .sequence = 0 },
        .valid_targets = true,
    } }, &fx);
    try std.testing.expectEqual(@as(u64, 2), pm.snapshot_requests);

    try pm.handle(.{ .submit = .{ .serial = @fromBackingInt(@intCast(7)), .snapshot_id = @fromBackingInt(@intCast(10)), .more_work = false } }, &fx);
    try std.testing.expectEqual(@as(usize, 1), pm.livePinCount());

    try pm.handle(.close, &fx);
    fx.clearRetainingCapacity();
    // Stale timer after close is ignored.
    try pm.handle(.{ .timer = .{ .attempt = live_wake } }, &fx);
    try std.testing.expectEqual(Effect.drop_stale_event, fx.items[0]);

    // Late completion after close STILL releases pin!
    fx.clearRetainingCapacity();
    try pm.handle(.{ .completion = .{ .device_epoch = 1, .serial = @fromBackingInt(@intCast(7)) } }, &fx);
    try std.testing.expectEqual(@as(usize, 0), pm.livePinCount());
    try std.testing.expectEqual(@as(u64, 1), pm.pins_released);
}
