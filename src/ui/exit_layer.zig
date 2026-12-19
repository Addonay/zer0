//! Departing visual exit layers (spec/04-identity.md, spec/53-internals.md).
//! Immutable exit visuals outlive an unmounted node for transition frames, but
//! their source mount generation is already invalidated so they can NEVER take
//! input, focus, or semantic actions.
const std = @import("std");
const core = @import("../core/root.zig");
const ids = @import("ids.zig");

pub const ExitSnapshot = struct {
    id: ids.ExitLayerId,
    source_mount: ids.MountId,
    kind: ids.ComponentKindId,
    bounds: core.geometry.Rect,
    opacity: f32 = 1.0,
    started_at: core.time.Instant,
    duration: core.time.Duration,
    /// Explicitly false: exit visuals never accept pointer/keyboard input.
    accepts_input: bool = false,

    pub fn progress(self: ExitSnapshot, now: core.time.Instant) f32 {
        if (self.duration.ns <= 0) return 1.0;
        const elapsed = now.since(self.started_at).ns;
        if (elapsed <= 0) return 0.0;
        if (elapsed >= self.duration.ns) return 1.0;
        return @as(f32, @floatFromInt(elapsed)) / @as(f32, @floatFromInt(self.duration.ns));
    }

    pub fn isFinished(self: ExitSnapshot, now: core.time.Instant) bool {
        return now.since(self.started_at).ns >= self.duration.ns;
    }
};

pub const ExitManager = struct {
    allocator: std.mem.Allocator,
    layers: std.ArrayList(ExitSnapshot) = .empty,
    next_gen: u32 = 1,

    pub fn init(allocator: std.mem.Allocator) ExitManager {
        return .{ .allocator = allocator };
    }

    pub fn deinit(self: *ExitManager) void {
        self.layers.deinit(self.allocator);
        self.* = undefined;
    }

    pub fn capture(
        self: *ExitManager,
        source_mount: ids.MountId,
        kind: ids.ComponentKindId,
        bounds: core.geometry.Rect,
        now: core.time.Instant,
        duration: core.time.Duration,
    ) !ids.ExitLayerId {
        const slot: u32 = @intCast(self.layers.items.len);
        const gen = self.next_gen;
        self.next_gen +%= 1;
        if (self.next_gen == 0) self.next_gen = 1;
        const id = ids.ExitLayerId.init(slot, gen);
        try self.layers.append(self.allocator, .{
            .id = id,
            .source_mount = source_mount,
            .kind = kind,
            .bounds = bounds,
            .started_at = now,
            .duration = duration,
        });
        return id;
    }

    /// Retire completed exit snapshots at `now`. Returns number retired.
    pub fn retireFinished(self: *ExitManager, now: core.time.Instant) usize {
        var retired: usize = 0;
        var i: usize = 0;
        while (i < self.layers.items.len) {
            if (self.layers.items[i].isFinished(now)) {
                _ = self.layers.swapRemove(i);
                retired += 1;
            } else {
                i += 1;
            }
        }
        return retired;
    }

    pub fn count(self: *const ExitManager) usize {
        return self.layers.items.len;
    }
};

test "exit layers never take input and retire after duration" {
    var mgr = ExitManager.init(std.testing.allocator);
    defer mgr.deinit();

    const t0 = core.time.Instant.fromNs(0);
    _ = try mgr.capture(ids.MountId.init(5, 1), .dialog, core.geometry.Rect.init(0, 0, 100, 80), t0, core.time.Duration.fromMs(200));
    try std.testing.expectEqual(@as(usize, 1), mgr.count());
    try std.testing.expect(!mgr.layers.items[0].accepts_input);

    try std.testing.expectEqual(@as(usize, 0), mgr.retireFinished(core.time.Instant.fromNs(100 * core.time.ns_per_ms)));
    try std.testing.expectEqual(@as(usize, 1), mgr.retireFinished(core.time.Instant.fromNs(200 * core.time.ns_per_ms)));
    try std.testing.expectEqual(@as(usize, 0), mgr.count());
}
