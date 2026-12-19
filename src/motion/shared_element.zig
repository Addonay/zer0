//! Shared-element overlay transition coordinator (spec/19-motion.md,
//! spec/47-motion-api.md): unique transition keys per window, live vs captured
//! snapshot representation, single visual & semantic owner guarantee, clip
//! radius interpolation, fallback crossfade when destination disappears,
//! interruption from sampled overlay pose, and guaranteed snapshot pin release
//! on window close or device loss.
const std = @import("std");
const core = @import("../core/root.zig");
const ids = @import("ids.zig");
const errors = @import("errors.zig");
const tolerances = @import("tolerances.zig");
const spring_params = @import("spring_params.zig");
const spring_solver = @import("spring_solver.zig");

pub const Representation = enum(u8) {
    captured_snapshot,
    live_art_with_text_crossfade,
    live_element,
};

pub const MissingPolicy = enum(u8) {
    crossfade,
    cancel,
};

pub const Pose = struct {
    rect: core.geometry.Rect,
    corner_radius: f64 = 0,
    opacity: f64 = 1,
};

pub const Phase = enum(u8) {
    active,
    fallback_crossfade,
    completed,
    cancelled,
};

pub const SharedTransition = struct {
    id: ids.TransitionId,
    transition_key: u64,
    source_mount: ids.MountId,
    dest_mount: ids.MountId,
    semantic_owner: ids.MountId,
    visual_owner: VisualOwner,
    representation: Representation,
    missing_policy: MissingPolicy,
    phase: Phase = .active,
    cause: ids.TerminationCause = .active,
    source_pose: Pose,
    dest_pose: Pose,
    progress: spring_solver.AnalyticSpring,
    snapshot_pinned: bool = true,
    hide_source_paint: bool = true,
    hide_dest_paint: bool = true,
    outgoing_actions_retired: bool = true,
    completion_emitted: bool = false,
    focus_transferred: bool = false,

    pub const VisualOwner = enum(u8) { source, overlay, destination };

    pub fn sampledPose(self: SharedTransition) Pose {
        const t = std.math.clamp(self.progress.position, 0.0, 1.2);
        const ft: f32 = @floatCast(t);
        return .{
            .rect = core.geometry.Rect.init(
                self.source_pose.rect.origin.x + (self.dest_pose.rect.origin.x - self.source_pose.rect.origin.x) * ft,
                self.source_pose.rect.origin.y + (self.dest_pose.rect.origin.y - self.source_pose.rect.origin.y) * ft,
                self.source_pose.rect.size.width + (self.dest_pose.rect.size.width - self.source_pose.rect.size.width) * ft,
                self.source_pose.rect.size.height + (self.dest_pose.rect.size.height - self.source_pose.rect.size.height) * ft,
            ),
            .corner_radius = self.source_pose.corner_radius + (self.dest_pose.corner_radius - self.source_pose.corner_radius) * t,
            .opacity = std.math.clamp(self.source_pose.opacity + (self.dest_pose.opacity - self.source_pose.opacity) * t, 0.0, 1.0),
        };
    }

    pub fn releasePins(self: *SharedTransition) void {
        self.snapshot_pinned = false;
        self.hide_source_paint = false;
        self.hide_dest_paint = false;
    }
};

pub const SharedElementManager = struct {
    allocator: std.mem.Allocator,
    active: std.ArrayList(SharedTransition) = .empty,
    next_slot: u32 = 1,
    crossfade_fallbacks: u64 = 0,
    pins_released: u64 = 0,

    pub fn init(allocator: std.mem.Allocator) SharedElementManager {
        return .{ .allocator = allocator };
    }

    pub fn deinit(self: *SharedElementManager) void {
        for (self.active.items) |*tr| {
            if (tr.snapshot_pinned) {
                tr.releasePins();
                self.pins_released += 1;
            }
        }
        self.active.deinit(self.allocator);
        self.* = undefined;
    }

    pub fn activeCount(self: *const SharedElementManager) usize {
        var count: usize = 0;
        for (self.active.items) |tr| {
            if (tr.phase == .active or tr.phase == .fallback_crossfade) count += 1;
        }
        return count;
    }

    pub fn start(
        self: *SharedElementManager,
        transition_key: u64,
        source_mount: ids.MountId,
        dest_mount: ids.MountId,
        source_pose: Pose,
        dest_pose: Pose,
        params: spring_params.SpringParams,
        representation: Representation,
        missing_policy: MissingPolicy,
    ) errors.Error!ids.TransitionId {
        // Interrupt existing transition on the same key from its sampled overlay pose!
        var start_pose = source_pose;
        for (self.active.items) |*existing| {
            if (existing.transition_key == transition_key and (existing.phase == .active or existing.phase == .fallback_crossfade)) {
                start_pose = existing.sampledPose();
                if (existing.snapshot_pinned) {
                    existing.releasePins();
                    self.pins_released += 1;
                }
                existing.phase = .cancelled;
                existing.cause = .retargeted;
                existing.visual_owner = .destination;
            }
        }

        const slot = self.next_slot;
        self.next_slot += 1;
        const id = ids.TransitionId.init(slot, 1);
        const prog = try spring_solver.AnalyticSpring.init(0.0, 1.0, params, tolerances.Tolerance.unit);
        try self.active.append(self.allocator, .{
            .id = id,
            .transition_key = transition_key,
            .source_mount = source_mount,
            .dest_mount = dest_mount,
            .semantic_owner = dest_mount, // Single semantic owner transferred once.
            .visual_owner = .overlay, // Overlay owns visual while source/dest hide paint.
            .representation = representation,
            .missing_policy = missing_policy,
            .source_pose = start_pose,
            .dest_pose = dest_pose,
            .progress = prog,
            .focus_transferred = true,
        });
        return id;
    }

    pub fn notifyDestinationMissing(self: *SharedElementManager, id: ids.TransitionId) void {
        for (self.active.items) |*tr| {
            if (!tr.id.eql(id)) continue;
            if (tr.phase != .active) return;
            if (tr.missing_policy == .crossfade) {
                tr.phase = .fallback_crossfade;
                tr.cause = .destination_missing;
                self.crossfade_fallbacks += 1;
            } else {
                self.terminate(tr, .cancelled, .destination_missing);
            }
            return;
        }
    }

    /// Release all pinned snapshots without delivering success (window close / device loss).
    pub fn abortAll(self: *SharedElementManager, cause: ids.TerminationCause) void {
        for (self.active.items) |*tr| {
            if (tr.phase == .active or tr.phase == .fallback_crossfade) {
                self.terminate(tr, .cancelled, cause);
            }
        }
    }

    pub fn find(self: *const SharedElementManager, id: ids.TransitionId) ?SharedTransition {
        for (self.active.items) |tr| {
            if (tr.id.eql(id)) return tr;
        }
        return null;
    }

    pub fn advanceDt(self: *SharedElementManager, dt_s: f64) errors.Error!usize {
        var still_active: usize = 0;
        for (self.active.items) |*tr| {
            if (tr.phase != .active and tr.phase != .fallback_crossfade) continue;
            const s = try tr.progress.advanceDt(dt_s);
            if (s.settled) {
                self.terminate(tr, .completed, .settled);
            } else {
                still_active += 1;
            }
        }
        return still_active;
    }

    fn terminate(self: *SharedElementManager, tr: *SharedTransition, phase: Phase, cause: ids.TerminationCause) void {
        if (tr.snapshot_pinned) {
            tr.releasePins();
            self.pins_released += 1;
        }
        tr.phase = phase;
        tr.cause = cause;
        tr.visual_owner = .destination;
        if (phase == .completed) tr.completion_emitted = true;
    }
};

test "shared element manager preserves single owner, interrupts from sampled pose, and releases pins on device loss" {
    var mgr = SharedElementManager.init(std.testing.allocator);
    defer mgr.deinit();
    const p = try spring_params.SpringParams.physical(1.0, 320.0, 28.0);
    const src = ids.MountId.init(1, 1);
    const dst = ids.MountId.init(2, 1);

    const t1 = try mgr.start(
        42,
        src,
        dst,
        .{ .rect = core.geometry.Rect.init(0, 0, 100, 100), .corner_radius = 8 },
        .{ .rect = core.geometry.Rect.init(200, 50, 400, 300), .corner_radius = 24 },
        p,
        .live_art_with_text_crossfade,
        .crossfade,
    );
    _ = try mgr.advanceDt(0.06);
    const mid = mgr.find(t1).?.sampledPose();
    try std.testing.expectEqual(SharedTransition.VisualOwner.overlay, mgr.find(t1).?.visual_owner);
    try std.testing.expect(mgr.find(t1).?.semantic_owner.eql(dst));

    // Interruption starts at sampled overlay pose and releases prior snapshot pin.
    const t2 = try mgr.start(
        42,
        dst,
        src,
        .{ .rect = core.geometry.Rect.init(999, 999, 10, 10) },
        .{ .rect = core.geometry.Rect.init(0, 0, 100, 100) },
        p,
        .captured_snapshot,
        .crossfade,
    );
    try std.testing.expectApproxEqAbs(mid.rect.origin.x, mgr.find(t2).?.source_pose.rect.origin.x, 1e-3);
    try std.testing.expectEqual(@as(u64, 1), mgr.pins_released);

    // Device loss aborts without emitting success and frees pins.
    mgr.abortAll(.device_lost);
    const ended = mgr.find(t2).?;
    try std.testing.expect(!ended.completion_emitted);
    try std.testing.expect(!ended.snapshot_pinned);
    try std.testing.expectEqual(@as(u64, 2), mgr.pins_released);
}
