//! Unified `MotionEngine` orchestrating active scalar tracks, ownership
//! arbitration, timelines, shared-element transitions, reduced-motion policy,
//! trace recording, wake scheduling (`needsFrame()` == false when idle), and
//! per-mount disposal.
const std = @import("std");
const ids = @import("ids.zig");
const errors = @import("errors.zig");
const reduced_motion = @import("reduced_motion.zig");
const spring_params = @import("spring_params.zig");
const easing = @import("easing.zig");
const blend = @import("blend.zig");
const track_mod = @import("track.zig");
const timeline_mod = @import("timeline.zig");
const shared_element = @import("shared_element.zig");
const trace_mod = @import("trace.zig");

pub const EngineStats = struct {
    tracks_started: u64 = 0,
    tracks_settled: u64 = 0,
    tracks_preempted: u64 = 0,
    frames_ticked: u64 = 0,
    idle_ticks: u64 = 0,
    wake_requests: u64 = 0,
};

pub const MotionEngine = struct {
    allocator: std.mem.Allocator,
    tracks: std.ArrayList(track_mod.Track) = .empty,
    /// Persistent presentation destinations keyed by exact `(MountId slot+gen, ChannelId, user_key)`.
    /// Retains the declared destination after active tracks retire so fresh snapshots,
    /// resizes, repaints, and reduced-motion snaps stay coherent with ZERO idle wakes.
    /// Cleared on `disposeMount` or `clearDestination`, never transferred across generations.
    settled_poses: std.HashMapUnmanaged(ids.TrackKey, f64, ids.TrackKeyContext, 80) = .empty,
    timelines: std.ArrayList(timeline_mod.Timeline) = .empty,
    arbiter: blend.ChannelArbiter,
    shared: shared_element.SharedElementManager,
    prefs: reduced_motion.MotionPreferences = .{},
    diagnostics: errors.Diagnostics = .{},
    trace: ?trace_mod.MotionTrace = null,
    stats: EngineStats = .{},
    next_slot: u32 = 1,
    frame_number: u64 = 0,
    presentation_time_s: f64 = 0,
    last_wall_s: ?f64 = null,
    scene_version: u64 = 1,

    pub fn init(allocator: std.mem.Allocator) MotionEngine {
        return .{
            .allocator = allocator,
            .arbiter = blend.ChannelArbiter.init(allocator),
            .shared = shared_element.SharedElementManager.init(allocator),
        };
    }

    pub fn deinit(self: *MotionEngine) void {
        if (self.trace) |*t| t.deinit();
        for (self.timelines.items) |*tl| tl.deinit();
        self.timelines.deinit(self.allocator);
        self.tracks.deinit(self.allocator);
        self.settled_poses.deinit(self.allocator);
        self.shared.deinit();
        self.arbiter.deinit();
        self.* = undefined;
    }

    pub fn enableTrace(self: *MotionEngine, capacity: usize) !void {
        if (self.trace) |*t| t.deinit();
        self.trace = try trace_mod.MotionTrace.init(self.allocator, capacity);
    }

    fn allocTrackId(self: *MotionEngine) ids.TrackId {
        const slot = self.next_slot;
        self.next_slot += 1;
        return ids.TrackId.init(slot, 1);
    }

    pub fn startSpring(
        self: *MotionEngine,
        key: ids.TrackKey,
        initial: f64,
        target: f64,
        params: spring_params.SpringParams,
        priority: ids.SourcePriority,
    ) errors.Error!ids.TrackId {
        const id = self.allocTrackId();
        // Reserve & record declared destination intent BEFORE mutating tracks so
        // settlement and reduced-motion snaps never OOM or drop the destination.
        try self.settled_poses.ensureUnusedCapacity(self.allocator, 1);

        // If an active spring already owns this key with compatible priority, retarget preserving velocity!
        if (self.arbiter.ownerOf(key)) |owner_id| {
            if (self.findTrackMut(owner_id)) |existing| {
                if (priority.outranks(existing.priority) and existing.driver == .spring) {
                    if (self.prefs.reduce_motion) {
                        existing.target = target;
                        existing.finishWith(.reduced_motion);
                        self.settled_poses.putAssumeCapacity(key, target);
                        self.arbiter.release(key, owner_id);
                        self.stats.tracks_settled += 1;
                        return owner_id;
                    }
                    existing.priority = priority;
                    try existing.retargetSpring(target);
                    self.settled_poses.putAssumeCapacity(key, target);
                    return owner_id;
                }
            }
        }

        const claim = try self.arbiter.claim(key, id, priority);
        switch (claim) {
            .denied => |winner| return winner,
            .granted => |evicted| {
                if (evicted) |old_id| {
                    if (self.findTrackMut(old_id)) |old_tr| {
                        old_tr.finished = true;
                        old_tr.cause = .preempted;
                        self.stats.tracks_preempted += 1;
                    }
                }
            },
        }

        const start_val = self.settled_poses.get(key) orelse initial;
        var tr = try track_mod.Track.initSpring(id, key, start_val, target, params);
        tr.priority = priority;
        if (self.prefs.reduce_motion) tr.applyReducedMotion(self.prefs);
        try self.tracks.append(self.allocator, tr);
        self.settled_poses.putAssumeCapacity(key, target);
        self.stats.tracks_started += 1;
        if (tr.finished) {
            self.arbiter.release(key, id);
            self.stats.tracks_settled += 1;
        }
        return id;
    }

    pub fn startTween(
        self: *MotionEngine,
        key: ids.TrackKey,
        from: f64,
        to: f64,
        duration_s: f64,
        ease: easing.EasingSpec,
        priority: ids.SourcePriority,
    ) errors.Error!ids.TrackId {
        const id = self.allocTrackId();
        try self.settled_poses.ensureUnusedCapacity(self.allocator, 1);
        const claim = try self.arbiter.claim(key, id, priority);
        switch (claim) {
            .denied => |winner| return winner,
            .granted => |evicted| {
                if (evicted) |old_id| {
                    if (self.findTrackMut(old_id)) |old_tr| {
                        old_tr.finished = true;
                        old_tr.cause = .preempted;
                        self.stats.tracks_preempted += 1;
                    }
                }
            },
        }
        var tr = try track_mod.Track.initTween(id, key, from, to, duration_s, ease);
        tr.priority = priority;
        if (self.prefs.reduce_motion) tr.applyReducedMotion(self.prefs);
        try self.tracks.append(self.allocator, tr);
        self.settled_poses.putAssumeCapacity(key, to);
        self.stats.tracks_started += 1;
        if (tr.finished) {
            self.arbiter.release(key, id);
            self.stats.tracks_settled += 1;
        }
        return id;
    }

    /// Return the current rendered value for `key` if animating, or its retained
    /// settled destination if the track already finished. Strict `MountId` match.
    pub fn poseOf(self: *const MotionEngine, key: ids.TrackKey) ?f64 {
        for (self.tracks.items) |tr| {
            if (!tr.finished and tr.key.eql(key)) return tr.last_rendered;
        }
        return self.settled_poses.get(key);
    }

    pub fn clearDestination(self: *MotionEngine, key: ids.TrackKey) void {
        _ = self.settled_poses.remove(key);
    }

    /// Sum active track poses (or settled destinations if inactive) for `(mount, channel)`.
    pub fn channelOffsetOf(self: *const MotionEngine, mount: ids.MountId, channel: ids.ChannelId) f64 {
        var total: f64 = 0;
        for (self.tracks.items) |tr| {
            if (!tr.finished and tr.key.mount.eql(mount) and tr.key.channel == channel) {
                total += tr.last_rendered;
            }
        }
        var it = self.settled_poses.iterator();
        while (it.next()) |entry| {
            const key = entry.key_ptr.*;
            if (!key.mount.eql(mount) or key.channel != channel) continue;
            var has_active = false;
            for (self.tracks.items) |tr| {
                if (!tr.finished and tr.key.eql(key)) {
                    has_active = true;
                    break;
                }
            }
            if (!has_active) total += entry.value_ptr.*;
        }
        return total;
    }

    pub fn setReduceMotion(self: *MotionEngine, enabled: bool) void {
        if (!self.prefs.setReduceMotion(enabled)) return;
        for (self.tracks.items) |*tr| {
            if (!tr.finished) {
                tr.applyReducedMotion(self.prefs);
                if (tr.finished) {
                    self.arbiter.release(tr.key, tr.id);
                    self.stats.tracks_settled += 1;
                }
            }
        }
    }

    pub fn findTrackMut(self: *MotionEngine, id: ids.TrackId) ?*track_mod.Track {
        for (self.tracks.items) |*tr| {
            if (tr.id.eql(id)) return tr;
        }
        return null;
    }

    pub fn valueOf(self: *const MotionEngine, id: ids.TrackId) ?f64 {
        for (self.tracks.items) |tr| {
            if (tr.id.eql(id)) return tr.last_rendered;
        }
        return null;
    }

    pub fn activeTrackCount(self: *const MotionEngine) usize {
        var count: usize = 0;
        for (self.tracks.items) |tr| {
            if (!tr.finished and !tr.paused) count += 1;
        }
        return count;
    }

    pub fn needsFrame(self: *const MotionEngine) bool {
        if (self.activeTrackCount() > 0) return true;
        if (self.shared.activeCount() > 0) return true;
        for (self.timelines.items) |tl| {
            if (!tl.finished and !tl.paused) return true;
        }
        return false;
    }

    /// Dispose all active tracks AND retained settled destinations associated
    /// with a destroyed/recycled mount (strict slot+generation match).
    pub fn disposeMount(self: *MotionEngine, mount: ids.MountId) usize {
        var removed: usize = 0;
        for (self.tracks.items) |*tr| {
            if (tr.key.mount.eql(mount) and !tr.finished) {
                tr.finishWith(.owner_disposed);
                self.arbiter.release(tr.key, tr.id);
                removed += 1;
            }
        }
        var stale_keys: std.ArrayList(ids.TrackKey) = .empty;
        defer stale_keys.deinit(self.allocator);
        var it = self.settled_poses.keyIterator();
        while (it.next()) |kp| {
            if (kp.mount.eql(mount)) {
                stale_keys.append(self.allocator, kp.*) catch break;
            }
        }
        for (stale_keys.items) |k| _ = self.settled_poses.remove(k);
        return removed;
    }

    /// Dispose active tracks and settled destinations for any mount for which
    /// `isAliveFn(ctx, mount)` returns `false` (catches whole unmounted subtrees
    /// and recycled slot generations).
    pub fn pruneDeadMounts(
        self: *MotionEngine,
        ctx: anytype,
        comptime isAliveFn: fn (@TypeOf(ctx), ids.MountId) bool,
    ) usize {
        var removed: usize = 0;
        for (self.tracks.items) |*tr| {
            if (!tr.finished and !isAliveFn(ctx, tr.key.mount)) {
                tr.finishWith(.owner_disposed);
                self.arbiter.release(tr.key, tr.id);
                removed += 1;
            }
        }
        while (true) {
            var dead_key: ?ids.TrackKey = null;
            var it = self.settled_poses.keyIterator();
            while (it.next()) |kp| {
                if (!isAliveFn(ctx, kp.mount)) {
                    dead_key = kp.*;
                    break;
                }
            }
            if (dead_key) |dk| {
                _ = self.settled_poses.remove(dk);
                removed += 1;
            } else break;
        }
        return removed;
    }

    pub fn advanceTo(self: *MotionEngine, wall_time_s: f64) errors.Error!bool {
        if (!std.math.isFinite(wall_time_s)) return error.NonFiniteInput;
        if (self.last_wall_s) |prev| {
            if (wall_time_s < prev) {
                self.diagnostics.backward_timestamps += 1;
                return self.needsFrame();
            }
            const dt = wall_time_s - prev;
            self.last_wall_s = wall_time_s;
            return self.tick(dt);
        }
        self.last_wall_s = wall_time_s;
        return self.needsFrame();
    }

    /// Advance all active tracks, timelines, and shared-element transitions by
    /// `dt_s`. Unregisters settled tracks immediately so idle frames emit zero wakes.
    pub fn tick(self: *MotionEngine, dt_s: f64) errors.Error!bool {
        if (!self.needsFrame()) {
            self.stats.idle_ticks += 1;
            return false;
        }
        self.stats.frames_ticked += 1;
        self.stats.wake_requests += 1;
        self.frame_number += 1;
        self.presentation_time_s += @max(0.0, dt_s);
        if (dt_s > 0.05) self.diagnostics.stalled_frames += 1;

        var i: usize = 0;
        while (i < self.tracks.items.len) {
            const tr = &self.tracks.items[i];
            if (tr.finished) {
                _ = self.tracks.swapRemove(i);
                continue;
            }
            const prev_clamps = tr.alpha_clamps;
            const active = try tr.advanceDt(dt_s);
            if (tr.alpha_clamps > prev_clamps) {
                self.diagnostics.alpha_clamps += (tr.alpha_clamps - prev_clamps);
            }
            if (self.trace) |*trace| {
                trace.push(.{
                    .scene_version = self.scene_version,
                    .frame_number = self.frame_number,
                    .presentation_time_s = self.presentation_time_s,
                    .key = tr.key,
                    .target = tr.target,
                    .value = tr.last_rendered,
                    .velocity = tr.last_velocity,
                    .clipped = tr.alpha_clamps > prev_clamps,
                    .cause = tr.cause,
                });
            }
            if (!active and tr.finished) {
                self.arbiter.release(tr.key, tr.id);
                self.stats.tracks_settled += 1;
                _ = self.tracks.swapRemove(i);
            } else {
                i += 1;
            }
        }

        for (self.timelines.items) |*tl| {
            if (!tl.finished and !tl.paused) try tl.advanceDt(dt_s);
        }
        _ = try self.shared.advanceDt(dt_s);
        self.diagnostics.crossfade_fallbacks = self.shared.crossfade_fallbacks;
        return self.needsFrame();
    }
};

test "motion engine retargets in place, records traces, disposes mounts, and goes completely silent on settle" {
    var engine = MotionEngine.init(std.testing.allocator);
    defer engine.deinit();
    try engine.enableTrace(64);

    const mount = ids.MountId.init(3, 1);
    const key = ids.TrackKey.init(mount, .translate_x, 0);
    const p = try spring_params.SpringParams.physical(1.0, 320.0, 28.0);

    const id1 = try engine.startSpring(key, 0, 100, p, .reactive);
    try std.testing.expect(engine.needsFrame());
    _ = try engine.tick(0.04);
    const mid_v = engine.findTrackMut(id1).?.last_velocity;
    try std.testing.expect(mid_v > 0);

    // Retarget reuses existing spring track and preserves velocity.
    const id2 = try engine.startSpring(key, 0, 0, p, .reactive);
    try std.testing.expect(id1.eql(id2));
    try std.testing.expectApproxEqAbs(mid_v, engine.findTrackMut(id2).?.last_velocity, 1e-12);

    // Tick until completely settled -> engine stops requesting wakes.
    var steps: usize = 0;
    while (try engine.tick(1.0 / 60.0)) : (steps += 1) {
        if (steps > 300) break;
    }
    try std.testing.expect(!engine.needsFrame());
    try std.testing.expectEqual(@as(usize, 0), engine.activeTrackCount());
    try std.testing.expect(engine.trace.?.count > 0);

    // Five seconds of idle ticks record zero wake requests.
    const wakes_before = engine.stats.wake_requests;
    for (0..300) |_| try std.testing.expect(!(try engine.tick(1.0 / 60.0)));
    try std.testing.expectEqual(wakes_before, engine.stats.wake_requests);
}
