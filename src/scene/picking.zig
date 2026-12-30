//! Presentation hit-history ring buffer implementing `spec/42-present.md`
//! input-to-picture selection: picks the exact confirmed (or newest eligible
//! predicted) scene visible when an input event was stamped, never picks
//! discarded frames, tracks estimation uncertainty, and rejects stale targets.
const std = @import("std");
const ids = @import("ids.zig");
const geometry = @import("geometry.zig");
const snapshot_mod = @import("snapshot.zig");

pub const SnapshotHit = struct {
    mount: ids.MountId,
    local_point: geometry.Point,
    layer_index: usize,
};

fn isLayerVisible(snap: *const snapshot_mod.SceneSnapshot, layer: snapshot_mod.LayerState) bool {
    if (!layer.alive or (layer.pick_opacity orelse layer.opacity) <= 0.001 or layer.width <= 0 or layer.height <= 0) return false;
    if (layer.effect_id.isValid() and snap.effects.effectivePickOpacity(layer.effect_id) <= 0.001) return false;
    return true;
}

/// Hit-test window-space logical point `(sx, sy)` against the **displayed**
/// transformed and clipped bounds of live layers in `snap` (reverse painter
/// order), returning mount identity plus inverse local coordinates.
pub fn hitTestSnapshotDetailed(snap: *snapshot_mod.SceneSnapshot, sx: f64, sy: f64) ?SnapshotHit {
    var i = snap.layers.items.len;
    while (i > 0) {
        i -= 1;
        const layer = snap.layers.items[i];
        if (layer.pointer_transparent or !isLayerVisible(snap, layer)) continue;
        if (layer.clip_id.isValid() and !snap.clips.containsScreenPoint(&snap.transforms, layer.clip_id, sx, sy)) continue;
        if (layer.transform_id.isValid()) {
            const local = snap.transforms.screenToLocal(layer.transform_id, sx, sy) orelse continue;
            if (local.x >= 0 and local.y >= 0 and local.x < layer.width and local.y < layer.height) {
                if (layer.hit_fn) |f| if (!f(layer.hit_ctx, @floatCast(local.x), @floatCast(local.y))) continue;
                return .{
                    .mount = layer.mount,
                    .local_point = geometry.Point.init(@floatCast(local.x), @floatCast(local.y)),
                    .layer_index = i,
                };
            }
        } else if (sx >= layer.x and sy >= layer.y and sx < layer.x + layer.width and sy < layer.y + layer.height) {
            if (layer.hit_fn) |f| if (!f(layer.hit_ctx, @floatCast(sx - layer.x), @floatCast(sy - layer.y))) continue;
            return .{
                .mount = layer.mount,
                .local_point = geometry.Point.init(@floatCast(sx - layer.x), @floatCast(sy - layer.y)),
                .layer_index = i,
            };
        }
    }
    return null;
}

/// Convert window-space logical point `(sx, sy)` into the inverse local
/// coordinate space of `mount`'s frontmost layer in `snap`.
pub fn screenToMountLocal(snap: *snapshot_mod.SceneSnapshot, mount: ids.MountId, sx: f64, sy: f64) ?geometry.Point {
    var i = snap.layers.items.len;
    while (i > 0) {
        i -= 1;
        const layer = snap.layers.items[i];
        if (!layer.alive or !layer.mount.eql(mount)) continue;
        if (layer.transform_id.isValid()) {
            const local = snap.transforms.screenToLocal(layer.transform_id, sx, sy) orelse return null;
            return geometry.Point.init(@floatCast(local.x), @floatCast(local.y));
        }
        return geometry.Point.init(@floatCast(sx - layer.x), @floatCast(sy - layer.y));
    }
    return null;
}

/// Hit-test window-space logical point `(sx, sy)` against the **displayed**
/// transformed bounds of live layers in `snap` (reverse painter order), so
/// picking matches rendered pose during animations without rerunning layout.
pub fn hitTestSnapshot(snap: *snapshot_mod.SceneSnapshot, sx: f64, sy: f64) ?ids.MountId {
    return if (hitTestSnapshotDetailed(snap, sx, sy)) |h| h.mount else null;
}

pub const PresentedFrame = struct {
    sequence: u64,
    snapshot_id: ids.SnapshotId,
    surface_epoch: ids.SurfaceEpoch,
    submit_time_ns: u64,
    predicted_visible_ns: u64,
    confirmed_visible_ns: ?u64 = null,
    discarded: bool = false,
    transform_revision: u64 = 0,
};

pub const SelectionQuality = enum(u8) {
    confirmed,
    estimated_predicted,
    none_predates_history,
};

pub const SelectionResult = struct {
    frame: ?PresentedFrame,
    quality: SelectionQuality,
    /// True when a discrete press should be cancelled rather than guessed.
    cancel_unsafe_activation: bool,
};

pub const HitHistory = struct {
    allocator: std.mem.Allocator,
    ring: []PresentedFrame,
    head: usize = 0,
    count: usize = 0,

    pub fn init(allocator: std.mem.Allocator, capacity: usize) !HitHistory {
        return .{
            .allocator = allocator,
            .ring = try allocator.alloc(PresentedFrame, @max(capacity, 1)),
        };
    }

    pub fn deinit(self: *HitHistory) void {
        self.allocator.free(self.ring);
        self.* = undefined;
    }

    pub fn recordSubmit(self: *HitHistory, frame: PresentedFrame) void {
        self.ring[self.head] = frame;
        self.head = (self.head + 1) % self.ring.len;
        if (self.count < self.ring.len) self.count += 1;
    }

    pub fn confirm(self: *HitHistory, sequence: u64, visible_ns: u64) bool {
        for (0..self.count) |i| {
            const f = self.atMut(i);
            if (f.sequence == sequence and !f.discarded) {
                f.confirmed_visible_ns = visible_ns;
                return true;
            }
        }
        return false;
    }

    pub fn markDiscarded(self: *HitHistory, sequence: u64) bool {
        for (0..self.count) |i| {
            const f = self.atMut(i);
            if (f.sequence == sequence) {
                f.discarded = true;
                return true;
            }
        }
        return false;
    }

    fn atMut(self: *HitHistory, oldest_index: usize) *PresentedFrame {
        const start = (self.head + self.ring.len - self.count) % self.ring.len;
        return &self.ring[(start + oldest_index) % self.ring.len];
    }

    fn atConst(self: *const HitHistory, oldest_index: usize) PresentedFrame {
        const start = (self.head + self.ring.len - self.count) % self.ring.len;
        return self.ring[(start + oldest_index) % self.ring.len];
    }

    /// Select the picture the user could actually have seen at `event_time_ns`
    /// (`spec/42-present.md` worked example: A@10 confirmed, B@12 pred 20, C@19 pred 28).
    pub fn selectForEvent(self: *const HitHistory, surface_epoch: ids.SurfaceEpoch, event_time_ns: u64) SelectionResult {
        var best_confirmed: ?PresentedFrame = null;
        var best_predicted: ?PresentedFrame = null;

        for (0..self.count) |i| {
            const f = self.atConst(i);
            if (f.discarded or f.surface_epoch != surface_epoch) continue;
            if (f.confirmed_visible_ns) |ct| {
                if (ct <= event_time_ns) {
                    if (best_confirmed == null or ct >= best_confirmed.?.confirmed_visible_ns.?) {
                        best_confirmed = f;
                    }
                }
            } else if (f.predicted_visible_ns <= event_time_ns) {
                if (best_predicted == null or f.predicted_visible_ns >= best_predicted.?.predicted_visible_ns) {
                    best_predicted = f;
                }
            }
        }

        if (best_confirmed) |c| {
            return .{ .frame = c, .quality = .confirmed, .cancel_unsafe_activation = false };
        }
        if (best_predicted) |p| {
            return .{ .frame = p, .quality = .estimated_predicted, .cancel_unsafe_activation = false };
        }
        return .{ .frame = null, .quality = .none_predates_history, .cancel_unsafe_activation = true };
    }
};

test "hit history matches spec/42 worked example and skips discarded frames" {
    var hh = try HitHistory.init(std.testing.allocator, 8);
    defer hh.deinit();

    hh.recordSubmit(.{ .sequence = 1, .snapshot_id = @fromBackingInt(@intCast(10)), .surface_epoch = 1, .submit_time_ns = 0, .predicted_visible_ns = 10, .confirmed_visible_ns = 10 });
    hh.recordSubmit(.{ .sequence = 2, .snapshot_id = @fromBackingInt(@intCast(20)), .surface_epoch = 1, .submit_time_ns = 12, .predicted_visible_ns = 20 });
    hh.recordSubmit(.{ .sequence = 3, .snapshot_id = @fromBackingInt(@intCast(30)), .surface_epoch = 1, .submit_time_ns = 19, .predicted_visible_ns = 28 });

    // Click stamped 18 delivered at 31 -> picks A (seq 1).
    const r1 = hh.selectForEvent(1, 18);
    try std.testing.expectEqual(@as(u64, 1), r1.frame.?.sequence);
    try std.testing.expectEqual(SelectionQuality.confirmed, r1.quality);

    // Confirm B at 21 -> click stamped 23 picks B (seq 2).
    try std.testing.expect(hh.confirm(2, 21));
    const r2 = hh.selectForEvent(1, 23);
    try std.testing.expectEqual(@as(u64, 2), r2.frame.?.sequence);

    // Discard B -> click stamped 23 falls back to A (never selects discarded B).
    try std.testing.expect(hh.markDiscarded(2));
    const r3 = hh.selectForEvent(1, 23);
    try std.testing.expectEqual(@as(u64, 1), r3.frame.?.sequence);

    // Event predating retained history cancels unsafe activation.
    const r4 = hh.selectForEvent(1, 5);
    try std.testing.expect(r4.cancel_unsafe_activation);
}
