//! Channel ownership arbiter and additive/weighted blending stack
//! (spec/19-motion.md). Ensures one writer owns a channel unless additive
//! blending is explicitly configured, and direct manipulation always outranks
//! decorative loops.
const std = @import("std");
const ids = @import("ids.zig");

pub const BlendMode = enum(u8) {
    override,
    additive,
    multiply,
};

pub const LayerContribution = struct {
    track_id: ids.TrackId,
    priority: ids.SourcePriority,
    mode: BlendMode = .override,
    value: f64,
    weight: f64 = 1.0,
};

/// Resolve competing contributions targeting the same `(mount, channel)`.
/// Highest-priority `.override` establishes the base value; `.additive` layers
/// sum weighted deltas onto that base; `.multiply` layers scale it.
pub fn resolveChannel(base_default: f64, layers: []const LayerContribution) f64 {
    var base = base_default;
    var best_prio: ?ids.SourcePriority = null;
    for (layers) |l| {
        if (l.mode != .override or !std.math.isFinite(l.value) or !std.math.isFinite(l.weight)) continue;
        if (best_prio == null or l.priority.outranks(best_prio.?)) {
            best_prio = l.priority;
            const w = std.math.clamp(l.weight, 0.0, 1.0);
            base = base_default + (l.value - base_default) * w;
        }
    }
    var result = base;
    for (layers) |l| {
        if (!std.math.isFinite(l.value) or !std.math.isFinite(l.weight)) continue;
        switch (l.mode) {
            .override => {},
            .additive => result += l.value * l.weight,
            .multiply => {
                const w = std.math.clamp(l.weight, 0.0, 1.0);
                result *= 1.0 + (l.value - 1.0) * w;
            },
        }
    }
    return result;
}

/// Ownership table guaranteeing single-writer replacement unless additive.
pub const ChannelArbiter = struct {
    allocator: std.mem.Allocator,
    owners: std.HashMapUnmanaged(ids.TrackKey, struct {
        track: ids.TrackId,
        priority: ids.SourcePriority,
    }, ids.TrackKeyContext, 80) = .empty,

    pub fn init(allocator: std.mem.Allocator) ChannelArbiter {
        return .{ .allocator = allocator };
    }

    pub fn deinit(self: *ChannelArbiter) void {
        self.owners.deinit(self.allocator);
        self.* = undefined;
    }

    pub const ClaimResult = union(enum) {
        granted: ?ids.TrackId, // previously evicted owner if any
        denied: ids.TrackId, // current higher-priority owner
    };

    pub fn claim(self: *ChannelArbiter, key: ids.TrackKey, track: ids.TrackId, priority: ids.SourcePriority) !ClaimResult {
        if (self.owners.getPtr(key)) |existing| {
            if (!priority.outranks(existing.priority)) {
                return .{ .denied = existing.track };
            }
            const evicted = existing.track;
            existing.* = .{ .track = track, .priority = priority };
            return .{ .granted = evicted };
        }
        try self.owners.put(self.allocator, key, .{ .track = track, .priority = priority });
        return .{ .granted = null };
    }

    pub fn release(self: *ChannelArbiter, key: ids.TrackKey, track: ids.TrackId) void {
        if (self.owners.get(key)) |existing| {
            if (existing.track.eql(track)) {
                _ = self.owners.remove(key);
            }
        }
    }

    pub fn ownerOf(self: *const ChannelArbiter, key: ids.TrackKey) ?ids.TrackId {
        return if (self.owners.get(key)) |o| o.track else null;
    }
};

test "blend stack gives direct manipulation dominance and composes additive deltas" {
    const layers = [_]LayerContribution{
        .{ .track_id = ids.TrackId.init(1, 1), .priority = .decorative, .mode = .override, .value = 50 },
        .{ .track_id = ids.TrackId.init(2, 1), .priority = .direct_manipulation, .mode = .override, .value = 200 },
        .{ .track_id = ids.TrackId.init(3, 1), .priority = .ambient, .mode = .additive, .value = 12, .weight = 0.5 },
        .{ .track_id = ids.TrackId.init(4, 1), .priority = .reactive, .mode = .multiply, .value = 0.5, .weight = 1.0 },
    };
    // (200 + 6) * 0.5 = 103
    try std.testing.expectApproxEqAbs(@as(f64, 103.0), resolveChannel(0.0, &layers), 1e-9);

    var arb = ChannelArbiter.init(std.testing.allocator);
    defer arb.deinit();
    const key = ids.TrackKey.init(ids.MountId.init(1, 1), .translate_x, 0);
    const t1 = ids.TrackId.init(1, 1);
    const t2 = ids.TrackId.init(2, 1);
    const t3 = ids.TrackId.init(3, 1);
    _ = try arb.claim(key, t1, .direct_manipulation);
    // Lower-priority decorative track is denied.
    try std.testing.expect((try arb.claim(key, t2, .decorative)) == .denied);
    // Equal-or-higher track preempts t1.
    const g = try arb.claim(key, t3, .direct_manipulation);
    try std.testing.expect(g.granted.?.eql(t1));
}
