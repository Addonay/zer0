//! The runtime side of `View`'s motion options and `Ui`'s animation calls.
//!
//! One `MotionHost` per window. Each frame goes:
//!
//! 1. `beginFrame`: advance time. Springs and tweens, flings, drags settling,
//!    layout glides, shared-element flights, timelines, loops and particles
//!    move on by the time since the last frame, and sizes that animate are
//!    written into the tree before layout runs.
//! 2. `nodeBegin` / `nodeColors` / `nodeEnd` from `scene_prep.emitTree`, once
//!    per drawn node: a node's values become what it shows right now, and the
//!    paint of nodes that can leave is remembered.
//! 3. `endFrame`: nodes that left start their exit from that remembered paint,
//!    shared elements fly in an overlay, and if anything still moves the next
//!    frame is asked for. When nothing moves no frame is asked for.
//!
//! Animated values live in their own `motion.MotionEngine`, not the runtime's
//! `motions`: those are offsets added to the scene after painting, these are
//! the values themselves.
const std = @import("std");
const core = @import("../core/root.zig");
const ui = @import("../ui/root.zig");
const motion = @import("../motion/root.zig");
const scene = @import("../scene/root.zig");
const types = @import("types.zig");
const input_mod = @import("input.zig");
const scene_prep = @import("scene_prep.zig");

const spec = ui.view.motion_spec;
const MountId = ui.ids.MountId;
const TrackKey = motion.ids.TrackKey;
const ChannelId = motion.ids.ChannelId;
const LinearPremul = scene.color_space.LinearPremul;
const Rect = core.geometry.Rect;
const Mat4 = scene.geometry.Mat4;

pub const Channel = spec.Channel;

/// Every value of a node that can animate, in the order of `Slot`.
const slot_count = 19;
const Slot = enum(u8) {
    opacity,
    translate_x,
    translate_y,
    scale,
    rotation,
    width,
    height,
    bg_r,
    bg_g,
    bg_b,
    bg_a,
    fg_r,
    fg_g,
    fg_b,
    fg_a,
    border_r,
    border_g,
    border_b,
    border_a,

    fn key(self: Slot, mount: MountId) TrackKey {
        const i = @backingInt(self);
        return switch (self) {
            .opacity => .init(mount, .opacity, 0),
            .translate_x => .init(mount, .translate_x, 0),
            .translate_y => .init(mount, .translate_y, 0),
            .scale => .init(mount, .scale, 0),
            .rotation => .init(mount, .rotation, 0),
            .width => .init(mount, .width, 0),
            .height => .init(mount, .height, 0),
            .bg_r, .bg_g, .bg_b, .bg_a => .init(mount, .background_color, i - @backingInt(Slot.bg_r)),
            .fg_r, .fg_g, .fg_b, .fg_a => .init(mount, .foreground_color, i - @backingInt(Slot.fg_r)),
            .border_r, .border_g, .border_b, .border_a => .init(mount, .border_color, i - @backingInt(Slot.border_r)),
        };
    }

    fn mask(self: Slot) u32 {
        return switch (self) {
            .opacity => spec.Animate.mask_opacity,
            .translate_x, .translate_y => spec.Animate.mask_translate,
            .scale => spec.Animate.mask_scale,
            .rotation => spec.Animate.mask_rotation,
            .width, .height => spec.Animate.mask_size,
            else => spec.Animate.mask_color,
        };
    }

    fn first(c: Channel) Slot {
        return switch (c) {
            .opacity => .opacity,
            .translate_x => .translate_x,
            .translate_y => .translate_y,
            .scale => .scale,
            .rotation => .rotation,
            .width => .width,
            .height => .height,
            .background => .bg_r,
            .foreground => .fg_r,
            .border => .border_r,
        };
    }
};

/// The motion properties of one node, read in one pass over its props.
pub const MotionProps = struct {
    animate: ?spec.Curve = null,
    mask: u32 = 0,
    exit_to: ?[4]f32 = null,
    exit_timing: [4]f32 = .{ 140, 0, @floatFromInt(@backingInt(spec.Ease.in_cubic)), 0 },
    exit_frames: [spec.Pose.max]?[4]f32 = @splat(null),
    layout: ?spec.Curve = null,
    transition_key: ?i64 = null,
    drag_axis: ?[4]f32 = null,
    drag_bounds: [4]f32 = @splat(std.math.nan(f32)),
    drag_stops_a: ?[4]f32 = null,
    drag_stops_b: ?[4]f32 = null,
    drag_curve: ?[4]f32 = null,
    loop_a: ?[4]f32 = null,
    loop_b: [4]f32 = @splat(0),
    particles: bool = false,
    width_px: ?f32 = null,
    height_px: ?f32 = null,

    pub fn read(items: []const ui.props.PropEntry) MotionProps {
        var m: MotionProps = .{};
        for (items) |p| switch (p.tag) {
            .animate => m.animate = spec.Curve.decode(p.value.f32x4),
            .animate_channels => m.mask = p.value.u32_val,
            .exit_to => m.exit_to = p.value.f32x4,
            .exit_timing => m.exit_timing = p.value.f32x4,
            .exit_frame_0, .exit_frame_1, .exit_frame_2, .exit_frame_3 => m.exit_frames[@backingInt(p.tag) - @backingInt(ui.props.PropTag.exit_frame_0)] = p.value.f32x4,
            .animate_layout => m.layout = spec.Curve.decode(p.value.f32x4),
            .transition_key => m.transition_key = p.value.int_val,
            .drag_axis => m.drag_axis = p.value.f32x4,
            .drag_bounds => m.drag_bounds = p.value.f32x4,
            .drag_stops_a => m.drag_stops_a = p.value.f32x4,
            .drag_stops_b => m.drag_stops_b = p.value.f32x4,
            .drag_curve => m.drag_curve = p.value.f32x4,
            .loop_a => m.loop_a = p.value.f32x4,
            .loop_b => m.loop_b = p.value.f32x4,
            .particles_a => m.particles = true,
            .width => if (p.value == .length and p.value.length == .px) {
                m.width_px = p.value.length.px;
            },
            .height => if (p.value == .length and p.value.length == .px) {
                m.height_px = p.value.length.px;
            },
            else => {},
        };
        return m;
    }

    pub fn drag(self: MotionProps) ?spec.DecodedDrag {
        const a = self.drag_axis orelse return null;
        return spec.decodeDrag(a, self.drag_bounds, self.drag_stops_a, self.drag_stops_b, self.drag_curve);
    }

    pub fn exit(self: MotionProps) ?spec.DecodedExit {
        const to = self.exit_to orelse return null;
        var out = spec.decodeExit(to, self.exit_timing);
        out.frame_count = spec.decodeFrames(&self.exit_frames, &out.frames);
        return out;
    }
};

/// What a node needs on top of its own values: an offset and a scale from
/// its top-left corner (layout glides, drags, shared flights).
pub const NodeMotion = struct {
    dx: f32 = 0,
    dy: f32 = 0,
    sx: f32 = 1,
    sy: f32 = 1,
    /// Remember this node's paint, it may leave or fly.
    capture: bool = false,
    /// Draw this node above everything else this frame.
    lift: bool = false,
    props: MotionProps = .{},

    pub fn moved(self: NodeMotion) bool {
        return self.dx != 0 or self.dy != 0 or self.sx != 1 or self.sy != 1;
    }
};

pub fn springOf(c: spec.Curve) motion.SpringParams {
    const r: spec.Curve.Spring = switch (c) {
        .spring => |s| s,
        // A layout glide or a flight always uses a spring; a tween's
        // duration becomes how long it feels.
        .tween => |t| .{ .response_ms = @max(t.duration_ms, 16), .bounce = 0 },
    };
    return motion.SpringParams.response(@max(r.response_ms, 1) / 1000.0, std.math.clamp(r.bounce, -0.95, 0.95)) catch motion.spring_presets.smooth;
}

pub fn easeOf(e: spec.Ease) motion.easing.EasingSpec {
    return .{ .named = @fromBackingInt(@intCast(@backingInt(e))) };
}

// ---- state kept per node ----

const AnimNode = struct {
    targets: [slot_count]f32 = @splat(0),
    known: u32 = 0,
};

const Override = struct {
    target: f32,
    curve: spec.Curve,
    /// Start from what shows at the next sample.
    pending: bool = true,
    from: ?f32 = null,
    /// Go back to the view's own value, then forget the override.
    release: bool = false,
    keyframes: ?*Keyframes = null,
};

const Keyframes = struct {
    track: motion.KeyframeTrack,
    start_ns: i64 = 0,
    started: bool = false,
};

const SizeState = struct {
    target: [2]?f32 = .{ null, null },
    written: [2]?f32 = .{ null, null },
    curve: spec.Curve = .default,
};

const LayoutState = struct {
    rect: Rect,
    anim: motion.LayoutAnimator,
    curve: spec.Curve,
    active: bool = false,
};

const DragNode = struct {
    main: motion.GestureSpring,
    cross: motion.GestureSpring,
    last_prop_stop: ?u8,
    /// The settled stop, told to the app.
    stop: ?u8,
};

const Gesture = struct {
    mount: MountId,
    key: ui.Key,
    press: core.geometry.Point,
    last: core.geometry.Point,
    started: bool = false,
    gesture_id: u64 = 0,
    cfg: spec.DecodedDrag,
};

const ScrollAxis = struct {
    /// Where the content is, overscroll included.
    pos: f64 = 0,
    touching: bool = false,
    tracker: motion.VelocityTracker = .{},
    fling: ?motion.InertiaState = null,
    spring: ?motion.AnalyticSpring = null,
    over: f32 = 0,

    fn moving(self: ScrollAxis) bool {
        return self.fling != null or self.spring != null;
    }
};

const ScrollNode = struct {
    axes: [2]ScrollAxis = .{ .{}, .{} },
    cfg: spec.DecodedScroll,
};

const Emitter = struct {
    em: motion.ParticleEmitter,
    raw: [4][4]f32,
};

// ---- remembered paint ----

const CapClip = struct {
    parent: ?u32,
    xform: u32,
    kind: scene.clip_tree.ClipKind,
    shape: scene.geometry.RoundedRect,
};

const CapOp = struct {
    op: scene.paint_record.PaintOp,
    /// Index into `xforms`.
    xform: u32,
    /// Index into `clips`, null for the window.
    clip: ?u32,
    effect: ?scene.effect_tree.EffectOp,
};

/// The last paint of one node and everything inside it, with transforms and
/// clips flattened to window coordinates so it can be drawn without the tree.
pub const Capture = struct {
    arena: std.heap.ArenaAllocator,
    ops: std.ArrayList(CapOp) = .empty,
    xforms: std.ArrayList(Mat4) = .empty,
    clips: std.ArrayList(CapClip) = .empty,
    /// The node's box in window coordinates.
    bounds: Rect = .zero,
    frame: u64 = 0,
    parent: MountId = .invalid(),
    owner: MountId = .invalid(),
    path: u64 = 0,
    portal: bool = false,
    exit: ?spec.DecodedExit = null,
    transition_key: ?i64 = null,

    fn init(child: std.mem.Allocator) Capture {
        return .{ .arena = .init(child) };
    }

    fn deinit(self: *Capture) void {
        self.arena.deinit();
    }

    fn reset(self: *Capture) void {
        self.ops = .empty;
        self.xforms = .empty;
        self.clips = .empty;
        _ = self.arena.reset(.retain_capacity);
    }
};

const Leaving = struct {
    cap: Capture,
    exit: spec.DecodedExit,
    start_ns: i64,
    painted_frame: u64 = 0,
};

const Ghost = struct {
    cap: Capture,
    transition: motion.ids.TransitionId,
    /// The source's box when the flight started.
    from: Rect,
};

const SharedSeen = struct {
    mount: MountId,
    rect: Rect,
};

const Range = struct {
    mount: MountId,
    parent: MountId,
    owner: MountId,
    path: u64,
    portal: bool,
    op_start: u32,
    op_end: u32,
    clip_start: u32,
    bounds: Rect,
    exit: ?spec.DecodedExit,
    transition_key: ?i64,
    capture: bool,
    lift: bool,
};

const Flight = struct {
    transition: motion.ids.TransitionId,
    dest_rect: Rect,
};

pub const TimelineStep = struct {
    mount: MountId,
    channel: Channel,
    to: [4]f32,
    from: ?f32,
    curve: spec.Curve,
    at_ms: f32,
    after_previous: bool,
    /// Owned by the timeline.
    keyframes: []const spec.Keyframe,
};

const RunningTimeline = struct {
    id: u64,
    tl: motion.Timeline,
    steps: []TimelineStep,
    done: ?[]u8,
    cancelled: ?[]u8,
};

pub const Stats = struct {
    exits_started: u64 = 0,
    exits_finished: u64 = 0,
    flights_started: u64 = 0,
    timelines_finished: u64 = 0,
    timelines_cancelled: u64 = 0,
    flings: u64 = 0,
    drags_released: u64 = 0,
};

pub const MotionHost = struct {
    allocator: std.mem.Allocator,
    engine: motion.MotionEngine,
    shared: motion.SharedElementManager,
    reduce_motion: bool = false,
    now_ns: i64 = 0,
    dt_s: f64 = 0,
    frame: u64 = 0,
    /// Something moved in the last frame, so time keeps counting.
    was_active: bool = false,
    active: bool = false,
    pruned_version: u64 = 0,
    stats: Stats = .{},

    nodes: std.AutoHashMapUnmanaged(MountId, AnimNode) = .empty,
    overrides: std.AutoHashMapUnmanaged(TrackKey, Override) = .empty,
    sizes: std.AutoHashMapUnmanaged(MountId, SizeState) = .empty,
    layouts: std.AutoHashMapUnmanaged(MountId, LayoutState) = .empty,
    drags: std.AutoHashMapUnmanaged(MountId, DragNode) = .empty,
    gesture: ?Gesture = null,
    /// Velocity of the old `draggable` buttons, for `DragEvent`.
    button_tracker: [2]motion.VelocityTracker = .{ .{}, .{} },
    scrolls: std.AutoHashMapUnmanaged(MountId, ScrollNode) = .empty,
    emitters: std.AutoHashMapUnmanaged(MountId, Emitter) = .empty,
    /// Loops run on active time only: a gap with no frames (a hidden or
    /// covered window draws none) moves them on by at most one long frame.
    clock: motion.PhaseClock = .{ .max_dt_s = 0.1 },
    loops_drawn: bool = false,
    timelines: std.ArrayList(RunningTimeline) = .empty,

    captures: std.AutoHashMapUnmanaged(MountId, Capture) = .empty,
    leaving: std.ArrayList(Leaving) = .empty,
    ghosts: std.ArrayList(Ghost) = .empty,
    flights: std.AutoHashMapUnmanaged(MountId, Flight) = .empty,
    shared_now: std.AutoHashMapUnmanaged(i64, SharedSeen) = .empty,
    shared_prev: std.AutoHashMapUnmanaged(i64, SharedSeen) = .empty,
    ranges: std.ArrayList(Range) = .empty,
    capture_stack: std.ArrayList(MountId) = .empty,
    scratch_t: std.ArrayList(scene.ids.TransformId) = .empty,
    scratch_c: std.ArrayList(scene.ids.ClipId) = .empty,
    scratch_ops: std.ArrayList(scene.paint_record.PaintOp) = .empty,
    map_t: std.AutoHashMapUnmanaged(u32, u32) = .empty,
    map_c: std.AutoHashMapUnmanaged(u32, u32) = .empty,

    pub fn init(allocator: std.mem.Allocator) MotionHost {
        return .{
            .allocator = allocator,
            .engine = motion.MotionEngine.init(allocator),
            .shared = motion.SharedElementManager.init(allocator),
        };
    }

    pub fn deinit(self: *MotionHost) void {
        const a = self.allocator;
        var ov = self.overrides.valueIterator();
        while (ov.next()) |o| freeKeyframes(a, o);
        self.overrides.deinit(a);
        self.nodes.deinit(a);
        self.sizes.deinit(a);
        self.layouts.deinit(a);
        self.drags.deinit(a);
        self.scrolls.deinit(a);
        var em = self.emitters.valueIterator();
        while (em.next()) |e| e.em.deinit();
        self.emitters.deinit(a);
        for (self.timelines.items) |*t| freeTimeline(a, t);
        self.timelines.deinit(a);
        var caps = self.captures.valueIterator();
        while (caps.next()) |c| c.deinit();
        self.captures.deinit(a);
        for (self.leaving.items) |*l| l.cap.deinit();
        self.leaving.deinit(a);
        for (self.ghosts.items) |*g| g.cap.deinit();
        self.ghosts.deinit(a);
        self.flights.deinit(a);
        self.shared_now.deinit(a);
        self.shared_prev.deinit(a);
        self.ranges.deinit(a);
        self.capture_stack.deinit(a);
        self.scratch_t.deinit(a);
        self.scratch_c.deinit(a);
        self.scratch_ops.deinit(a);
        self.map_t.deinit(a);
        self.map_c.deinit(a);
        self.shared.deinit();
        self.engine.deinit();
        self.* = undefined;
    }

    fn freeKeyframes(a: std.mem.Allocator, o: *Override) void {
        if (o.keyframes) |kf| {
            kf.track.deinit();
            a.destroy(kf);
            o.keyframes = null;
        }
    }

    fn freeTimeline(a: std.mem.Allocator, t: *RunningTimeline) void {
        t.tl.deinit();
        for (t.steps) |s| a.free(s.keyframes);
        a.free(t.steps);
        if (t.done) |b| a.free(b);
        if (t.cancelled) |b| a.free(b);
    }

    /// Anything to do for a node without motion properties of its own.
    pub fn hasOverrides(self: *const MotionHost) bool {
        return self.overrides.count() > 0;
    }

    pub fn isActive(self: *const MotionHost) bool {
        return self.active;
    }

    // ---- 1. time ----

    /// Advance everything to `now_ns`. Call after the build and before layout.
    pub fn beginFrame(self: *MotionHost, rt: anytype, now_ns: i64, reduce_motion: bool) !void {
        self.frame += 1;
        const raw_dt = if (self.frame == 1) 0 else @as(f64, @floatFromInt(@max(0, now_ns - self.now_ns))) / 1e9;
        // Nothing moved since the last frame: new motion starts now, not
        // back when the window last drew.
        self.dt_s = if (self.was_active) @min(raw_dt, 0.25) else 0;
        self.now_ns = now_ns;
        self.setReduceMotion(reduce_motion);
        self.active = false;
        // A frame that failed halfway leaves its ranges behind.
        self.ranges.clearRetainingCapacity();
        self.capture_stack.clearRetainingCapacity();
        const dt = self.dt_s;

        if (self.engine.tracks.items.len > 0) {
            _ = try self.engine.tick(dt);
            // Destinations live in `AnimNode` and `Override`; keeping them in
            // the engine too would only make the next start jump to them.
            self.engine.settled_poses.clearRetainingCapacity();
        }
        if (self.shared.activeCount() > 0) _ = try self.shared.advanceDt(dt);
        try self.advanceTimelines(rt, dt);

        var lit = self.layouts.valueIterator();
        while (lit.next()) |l| if (l.active) {
            l.active = try l.anim.advanceDt(dt);
        };
        try self.advanceDrags(dt);
        try self.advanceScrolls(rt, dt);
        if (self.loops_drawn) {
            _ = self.clock.advanceDt(dt);
            self.loops_drawn = false;
        }
        var eit = self.emitters.valueIterator();
        while (eit.next()) |e| _ = e.em.advanceDt(@floatCast(dt));
        try self.writeSizes(rt);
    }

    pub fn setReduceMotion(self: *MotionHost, on: bool) void {
        if (self.reduce_motion == on) return;
        self.reduce_motion = on;
        self.clock.setPaused(.reduced_motion, on);
        if (!on) return;
        // Travel stops at once; fades shorten. The engine's own preference
        // stays off so it never snaps a fade we chose to keep.
        var prefs: motion.MotionPreferences = .{};
        _ = prefs.setReduceMotion(true);
        for (self.engine.tracks.items) |*tr| if (!tr.finished) {
            tr.reduce_mode = .crossfade;
            tr.applyReducedMotion(prefs);
            if (tr.finished) self.engine.arbiter.release(tr.key, tr.id);
        };
        var lit = self.layouts.valueIterator();
        while (lit.next()) |l| if (l.active) {
            l.anim.tx.snapToTarget();
            l.anim.ty.snapToTarget();
            l.anim.sx.snapToTarget();
            l.anim.sy.snapToTarget();
            l.active = false;
        };
    }

    // ---- values that follow a target ----

    fn activeTrack(self: *MotionHost, key: TrackKey) ?*motion.Track {
        for (self.engine.tracks.items) |*tr| {
            if (!tr.finished and tr.key.eql(key)) return tr;
        }
        return null;
    }

    fn current(self: *MotionHost, key: TrackKey) ?f32 {
        const tr = self.activeTrack(key) orelse return null;
        return @floatCast(tr.last_rendered);
    }

    /// Move `key` from `from` to `to` along `curve`, keeping the velocity it
    /// already has.
    fn startTo(self: *MotionHost, key: TrackKey, from: f32, to: f32, curve_in: spec.Curve) !void {
        var curve = curve_in;
        const existing = self.activeTrack(key);
        if (existing == null and from == to) return;
        if (self.reduce_motion) {
            if (key.channel.isSpatial()) {
                if (existing) |tr| {
                    tr.target = to;
                    tr.finishWith(.reduced_motion);
                    self.engine.arbiter.release(key, tr.id);
                }
                return;
            }
            curve = .{ .tween = .{ .duration_ms = @floatCast(self.engine.prefs.short_fade_duration_s * 1000), .ease = .out_cubic } };
        }
        switch (curve) {
            .spring => {
                const params = springOf(curve);
                if (existing) |tr| if (tr.driver == .spring) {
                    _ = try self.engine.startSpring(key, from, to, params, .reactive);
                    return;
                };
                const v = if (existing) |tr| tr.last_velocity else 0;
                const id = try self.engine.startSpring(key, from, to, params, .reactive);
                if (v != 0) if (self.engine.findTrackMut(id)) |tr| if (tr.driver == .spring and !tr.finished) {
                    try tr.driver.spring.setVelocity(v);
                    tr.last_velocity = v;
                };
            },
            .tween => |t| {
                const dur: f64 = @max(t.duration_ms, 0) / 1000.0;
                if (existing) |tr| if (@abs(tr.last_velocity) > 1e-3 and dur > 0) {
                    // A fixed curve cannot keep the speed it is moving at;
                    // a Hermite segment of the same length can.
                    try tr.handoffToHermite(to, dur);
                    return;
                };
                if (dur <= 0) {
                    if (existing) |tr| {
                        tr.target = to;
                        tr.finishWith(.finished);
                        self.engine.arbiter.release(key, tr.id);
                    }
                    return;
                }
                _ = try self.engine.startTween(key, from, to, dur, easeOf(t.ease), .reactive);
            },
        }
    }

    /// What `slot` of `mount` shows now, given the view's own value.
    fn sample(self: *MotionHost, mount: MountId, slot: Slot, authored: f32, mp: *const MotionProps) !f32 {
        const key = slot.key(mount);
        if (self.overrides.count() > 0) if (self.overrides.getPtr(key)) |ov| {
            return self.sampleOverride(mount, slot, key, ov, authored);
        };
        const curve = mp.animate orelse return authored;
        if (mp.mask & slot.mask() == 0) return authored;
        const e = try self.nodes.getOrPut(self.allocator, mount);
        if (!e.found_existing) e.value_ptr.* = .{};
        const n = e.value_ptr;
        const bit = @as(u32, 1) << @intCast(@backingInt(slot));
        const i = @backingInt(slot);
        if (n.known & bit == 0) {
            // First sight: nothing to animate from.
            n.known |= bit;
            n.targets[i] = authored;
            return authored;
        }
        if (n.targets[i] != authored) {
            const from = self.current(key) orelse n.targets[i];
            n.targets[i] = authored;
            try self.startTo(key, from, authored, curve);
        }
        return self.current(key) orelse authored;
    }

    fn sampleOverride(self: *MotionHost, mount: MountId, slot: Slot, key: TrackKey, ov: *Override, authored: f32) !f32 {
        if (ov.keyframes) |kf| {
            if (!kf.started) {
                kf.started = true;
                kf.start_ns = self.now_ns;
                if (self.activeTrack(key)) |tr| tr.cancel();
            }
            const t = @as(f64, @floatFromInt(self.now_ns - kf.start_ns)) / 1e9;
            const v: f32 = @floatCast(kf.track.sample(t));
            if (t >= kf.track.duration() or self.reduce_motion) {
                ov.target = @floatCast(kf.track.sample(kf.track.duration()));
                freeKeyframes(self.allocator, ov);
                return ov.target;
            }
            self.active = true;
            return v;
        }
        const shown_before = blk: {
            if (self.nodes.get(mount)) |n| {
                const bit = @as(u32, 1) << @intCast(@backingInt(slot));
                if (n.known & bit != 0) break :blk n.targets[@backingInt(slot)];
            }
            break :blk authored;
        };
        if (ov.release) {
            if (ov.pending) {
                ov.pending = false;
                try self.startTo(key, self.current(key) orelse ov.target, authored, ov.curve);
            }
            if (self.current(key)) |v| return v;
            // Back at the view's value: the node is its own again.
            if (self.nodes.getPtr(mount)) |n| n.targets[@backingInt(slot)] = authored;
            _ = self.overrides.remove(key);
            return authored;
        }
        if (ov.pending) {
            ov.pending = false;
            try self.startTo(key, ov.from orelse (self.current(key) orelse shown_before), ov.target, ov.curve);
        }
        return self.current(key) orelse ov.target;
    }

    /// Animate `channel` of `mount` to `to` (one number, or four for a
    /// colour in linear premultiplied form). It stays there until `release`.
    pub fn setOverride(self: *MotionHost, mount: MountId, channel: Channel, to: [4]f32, curve: spec.Curve, from: ?f32) !void {
        const first = Slot.first(channel);
        const n: usize = if (channel.isColor()) 4 else 1;
        for (0..n) |i| {
            const key = @as(Slot, @fromBackingInt(@intCast(@backingInt(first) + i))).key(mount);
            const e = try self.overrides.getOrPut(self.allocator, key);
            if (e.found_existing) freeKeyframes(self.allocator, e.value_ptr);
            e.value_ptr.* = .{ .target = to[i], .curve = curve, .from = if (i == 0) from else null };
        }
        if (channel == .width or channel == .height) try self.watchSize(mount, null, null, curve);
    }

    pub fn setKeyframes(self: *MotionHost, mount: MountId, channel: Channel, frames: []const spec.Keyframe) !void {
        if (frames.len == 0 or channel.isColor()) return;
        const key = Slot.first(channel).key(mount);
        const kf = try self.allocator.create(Keyframes);
        errdefer self.allocator.destroy(kf);
        kf.* = .{ .track = motion.KeyframeTrack.init(self.allocator, .eased) };
        errdefer kf.track.deinit();
        var tmp: std.ArrayList(motion.keyframe.Keyframe) = .empty;
        defer tmp.deinit(self.allocator);
        for (frames) |f| try tmp.append(self.allocator, .{ .time_s = @max(f.at_ms, 0) / 1000.0, .value = f.value, .ease_to_next = easeOf(f.ease) });
        try kf.track.setFrames(tmp.items);
        const e = try self.overrides.getOrPut(self.allocator, key);
        if (e.found_existing) freeKeyframes(self.allocator, e.value_ptr);
        e.value_ptr.* = .{ .target = frames[frames.len - 1].value, .curve = .default, .pending = false, .keyframes = kf };
    }

    /// Let `channel` follow the view again, travelling back along `curve`.
    pub fn release(self: *MotionHost, mount: MountId, channel: Channel, curve: spec.Curve) void {
        const first = Slot.first(channel);
        const n: usize = if (channel.isColor()) 4 else 1;
        for (0..n) |i| {
            const key = @as(Slot, @fromBackingInt(@intCast(@backingInt(first) + i))).key(mount);
            if (self.overrides.getPtr(key)) |ov| {
                freeKeyframes(self.allocator, ov);
                ov.release = true;
                ov.pending = true;
                ov.curve = curve;
            }
        }
    }

    // ---- sizes ----

    fn watchSize(self: *MotionHost, mount: MountId, w: ?f32, h: ?f32, curve: spec.Curve) !void {
        const e = try self.sizes.getOrPut(self.allocator, mount);
        if (!e.found_existing) e.value_ptr.* = .{ .target = .{ w, h }, .written = .{ w, h } };
        e.value_ptr.curve = curve;
    }

    /// Sizes in motion are written into the tree as plain pixel widths, so
    /// layout places everything around them. The build writes the target
    /// back, which is told apart from what was last written here.
    fn writeSizes(self: *MotionHost, rt: anytype) !void {
        if (self.sizes.count() == 0) return;
        const tree = &rt.host.tree;
        var it = self.sizes.iterator();
        while (it.next()) |e| {
            const mount = e.key_ptr.*;
            const st = e.value_ptr;
            const np = tree.getProps(mount) orelse continue;
            inline for (.{ Slot.width, Slot.height }, 0..) |slot, axis| {
                const tag: ui.props.PropTag = if (axis == 0) .width else .height;
                const entry: ?*ui.props.PropEntry = for (np.items.items) |*p| {
                    if (p.tag == tag and p.value == .length and p.value.length == .px) break p;
                } else null;
                if (entry) |p| {
                    const key = slot.key(mount);
                    const in_tree = p.value.length.px;
                    const ov = self.overrides.getPtr(key);
                    const authored = if (st.written[axis]) |w| (if (in_tree == w) st.target[axis] orelse in_tree else in_tree) else in_tree;
                    if (st.target[axis] == null) st.target[axis] = authored;
                    var want = authored;
                    if (ov) |o| {
                        if (o.release) {
                            if (o.pending) {
                                o.pending = false;
                                try self.startTo(key, self.current(key) orelse (st.written[axis] orelse authored), authored, o.curve);
                            }
                            if (self.current(key) == null) _ = self.overrides.remove(key);
                        } else {
                            want = o.target;
                            if (o.pending) {
                                o.pending = false;
                                try self.startTo(key, self.current(key) orelse (st.written[axis] orelse authored), want, o.curve);
                            }
                        }
                    } else if (st.target[axis].? != authored) {
                        try self.startTo(key, self.current(key) orelse st.target[axis].?, authored, st.curve);
                    }
                    st.target[axis] = authored;
                    const shown = self.current(key) orelse want;
                    if (shown != in_tree) {
                        p.value = .{ .length = .{ .px = shown } };
                        ui.invalidation.markDirty(tree, mount, ui.props.PropTag.width.dirtyMask());
                    }
                    st.written[axis] = shown;
                }
            }
        }
    }

    // ---- 2. per node ----

    /// Replace a node's opacity and transform values with what they show now,
    /// and work out the offsets of layout glides, drags and flights.
    pub fn nodeBegin(
        self: *MotionHost,
        tree: *const ui.tree.MountTree,
        snap: *scene.snapshot.SceneSnapshot,
        mount: MountId,
        hn: *const ui.hot_node.HotNode,
        parent_t: scene.ids.TransformId,
        local_x: f32,
        local_y: f32,
        opacity: *f32,
        tx: *f32,
        ty: *f32,
        scale: *f32,
        rot: *f32,
    ) !NodeMotion {
        const np = tree.getPropsConst(mount);
        const mp = MotionProps.read(if (np) |p| p.items.items else &.{});
        var out: NodeMotion = .{ .props = mp };

        if (mp.animate != null or self.overrides.count() > 0) {
            opacity.* = try self.sample(mount, .opacity, opacity.*, &mp);
            tx.* = try self.sample(mount, .translate_x, tx.*, &mp);
            ty.* = try self.sample(mount, .translate_y, ty.*, &mp);
            scale.* = try self.sample(mount, .scale, scale.*, &mp);
            rot.* = try self.sample(mount, .rotation, rot.*, &mp);
        }
        if (mp.animate) |c| if (mp.mask & spec.Animate.mask_size != 0 and (mp.width_px != null or mp.height_px != null)) {
            if (!self.sizes.contains(mount)) try self.watchSize(mount, mp.width_px, mp.height_px, c);
        };
        if (mp.loop_a) |la| self.applyLoop(la, mp.loop_b, opacity, tx, ty, scale, rot);
        if (mp.drag()) |d| {
            const off = try self.dragOffset(mount, d);
            out.dx += off[0];
            out.dy += off[1];
        }
        if (mp.layout) |c| try self.layoutDelta(mount, .init(local_x, local_y, hn.rect.size.width, hn.rect.size.height), c, &out);

        const need_world = mp.transition_key != null or mp.exit_to != null;
        var world = Rect.zero;
        if (need_world) {
            const pw = (try snap.transforms.ensureWorld(parent_t)).world;
            world = pw.mapRectBounds(.init(local_x + tx.*, local_y + ty.*, hn.rect.size.width, hn.rect.size.height)) orelse .zero;
        }
        if (mp.transition_key) |k| {
            try self.sharedNode(tree, mount, k, world, &out, opacity);
            out.capture = true;
        }
        if (mp.exit_to != null) out.capture = true;
        if (out.capture or out.lift) {
            const parent = if (hn.parent == ui.hot_node.none_slot) MountId.invalid() else MountId.init(hn.parent, tree.hot.items[hn.parent].generation);
            const owner = if (self.capture_stack.items.len > 0) self.capture_stack.items[self.capture_stack.items.len - 1] else MountId.invalid();
            try self.ranges.append(self.allocator, .{
                .mount = mount,
                .parent = parent,
                .owner = owner,
                .path = if (np) |p| p.path else 0,
                .portal = (hn.flags & ui.hot_node.HotNode.flag_portal) != 0,
                .op_start = @intCast(snap.paint.ops.items.len),
                .op_end = 0,
                .clip_start = @intCast(snap.clips.nodes.items.len),
                .bounds = world,
                .exit = mp.exit(),
                .transition_key = mp.transition_key,
                .capture = out.capture,
                .lift = out.lift,
            });
            if (out.capture) try self.capture_stack.append(self.allocator, mount);
            // A node that came back while its old self was still leaving
            // replaces it.
            if (self.leaving.items.len > 0) if (np) |p| {
                var i: usize = 0;
                while (i < self.leaving.items.len) {
                    if (self.leaving.items[i].cap.path == p.path and p.path != 0) {
                        var l = self.leaving.swapRemove(i);
                        l.cap.deinit();
                    } else i += 1;
                }
            };
        }
        return out;
    }

    /// Colours after state styles: background, text, border.
    pub fn nodeColors(self: *MotionHost, mount: MountId, mo: *const NodeMotion, cols: *[3]LinearPremul) !void {
        if (mo.props.animate == null and self.overrides.count() == 0) return;
        inline for (.{ Slot.bg_r, Slot.fg_r, Slot.border_r }, 0..) |first, ci| {
            const c = cols[ci];
            const parts = [4]f32{ c.r, c.g, c.b, c.a };
            var shown: [4]f32 = undefined;
            for (0..4) |i| shown[i] = try self.sample(mount, @fromBackingInt(@intCast(@backingInt(first) + i)), parts[i], &mo.props);
            cols[ci] = .{ .r = shown[0], .g = shown[1], .b = shown[2], .a = std.math.clamp(shown[3], 0, 1) };
        }
    }

    /// Close the node opened by `nodeBegin`. `op_end` is the paint list's
    /// length after the node and everything inside it.
    pub fn nodeEnd(self: *MotionHost, mount: MountId, mo: *const NodeMotion, op_end: usize) void {
        if (!mo.capture and !mo.lift) return;
        var i = self.ranges.items.len;
        while (i > 0) {
            i -= 1;
            if (self.ranges.items[i].mount.eql(mount)) {
                self.ranges.items[i].op_end = @intCast(op_end);
                break;
            }
        }
        if (mo.capture and self.capture_stack.items.len > 0) _ = self.capture_stack.pop();
    }

    // ---- loops ----

    fn applyLoop(self: *MotionHost, la: [4]f32, lb: [4]f32, opacity: *f32, tx: *f32, ty: *f32, scale: *f32, rot: *f32) void {
        const period_s: f64 = @max(la[3], 1) / 1000.0;
        const phase = @mod(self.clock.active_time_s / period_s + lb[1], 1.0);
        const w: f32 = @floatCast(switch (@as(u8, @intFromFloat(std.math.clamp(lb[0], 0, 2)))) {
            0 => phase,
            1 => 1 - @abs(2 * phase - 1),
            else => 0.5 - 0.5 * @cos(phase * std.math.tau),
        });
        const v = la[1] + (la[2] - la[1]) * w;
        switch (@as(u8, @intFromFloat(std.math.clamp(la[0], 0, 4)))) {
            0 => opacity.* *= v,
            1 => tx.* += v,
            2 => ty.* += v,
            3 => scale.* *= v,
            else => rot.* += v,
        }
        if (!self.clock.isPaused()) self.loops_drawn = true;
    }

    // ---- layout glides ----

    fn layoutDelta(self: *MotionHost, mount: MountId, rect: Rect, curve: spec.Curve, out: *NodeMotion) !void {
        const e = try self.layouts.getOrPut(self.allocator, mount);
        if (!e.found_existing) {
            e.value_ptr.* = .{ .rect = rect, .anim = try motion.LayoutAnimator.init(springOf(curve)), .curve = curve };
            return;
        }
        const st = e.value_ptr;
        if (!std.meta.eql(st.rect, rect)) {
            if (!std.meta.eql(st.curve, curve)) {
                const shown = st.anim.currentPresentationRect();
                st.anim = try motion.LayoutAnimator.init(springOf(curve));
                st.anim.final_rect = st.rect;
                if (st.active) try st.anim.triggerLayout(shown, st.rect);
                st.curve = curve;
            }
            if (!self.reduce_motion) {
                if (st.active) try st.anim.interruptToLayout(rect) else try st.anim.triggerLayout(st.rect, rect);
                st.active = !st.anim.isSettled();
            }
            st.rect = rect;
        }
        if (!st.active) return;
        const d = st.anim.currentDelta();
        out.dx += @floatCast(d.tx);
        out.dy += @floatCast(d.ty);
        out.sx *= @floatCast(d.scale_x);
        out.sy *= @floatCast(d.scale_y);
        self.active = true;
    }

    // ---- shared elements ----

    fn sharedNode(self: *MotionHost, tree: *const ui.tree.MountTree, mount: MountId, key: i64, world: Rect, out: *NodeMotion, opacity: *f32) !void {
        try self.shared_now.put(self.allocator, key, .{ .mount = mount, .rect = world });
        if (self.shared_prev.get(key)) |prev| if (!prev.mount.eql(mount) and !tree.isAlive(prev.mount)) {
            // The old node with this key is gone and this one took its key:
            // fly from where it was.
            const from = prev.rect;
            if (!self.reduce_motion and from.size.width > 0 and from.size.height > 0) {
                const id = try self.shared.start(@bitCast(key), prev.mount, mount, .{ .rect = from }, .{ .rect = world }, springOf(.{ .spring = .{ .response_ms = 420 } }), .captured_snapshot, .crossfade);
                try self.flights.put(self.allocator, mount, .{ .transition = id, .dest_rect = world });
                self.stats.flights_started += 1;
                if (self.captures.fetchRemove(prev.mount)) |kv| {
                    try self.ghosts.append(self.allocator, .{ .cap = kv.value, .transition = id, .from = from });
                }
            }
            _ = self.shared_prev.remove(key);
        };
        const fl = self.flights.get(mount) orelse return;
        const tr = self.shared.find(fl.transition) orelse {
            _ = self.flights.remove(mount);
            return;
        };
        if (tr.phase != .active) {
            _ = self.flights.remove(mount);
            return;
        }
        const pose = tr.sampledPose();
        const d = fl.dest_rect;
        if (d.size.width <= 0 or d.size.height <= 0) return;
        out.dx += pose.rect.origin.x - d.origin.x;
        out.dy += pose.rect.origin.y - d.origin.y;
        out.sx *= pose.rect.size.width / d.size.width;
        out.sy *= pose.rect.size.height / d.size.height;
        opacity.* *= @floatCast(std.math.clamp(tr.progress.position, 0, 1));
        out.lift = true;
        self.active = true;
    }

    // ---- drags ----

    fn boundsOf(lo: ?f32, hi: ?f32) [2]f64 {
        return .{ if (lo) |v| v else -1e9, if (hi) |v| v else 1e9 };
    }

    fn dragOffset(self: *MotionHost, mount: MountId, d: spec.DecodedDrag) ![2]f32 {
        const e = try self.drags.getOrPut(self.allocator, mount);
        const main_b = boundsOf(d.min, d.max);
        const cross_b = boundsOf(d.cross_min, d.cross_max);
        const params = springOf(d.curve);
        if (!e.found_existing) {
            const start: f64 = if (d.stop) |s| (if (s < d.stop_count) d.stops[s] else 0) else 0;
            e.value_ptr.* = .{
                .main = try motion.GestureSpring.init(start, @min(main_b[0], start), @max(main_b[1], start), params),
                .cross = try motion.GestureSpring.init(0, @min(cross_b[0], 0), @max(cross_b[1], 0), params),
                .last_prop_stop = d.stop,
                .stop = d.stop,
            };
        }
        const st = e.value_ptr;
        st.main.min_bound = main_b[0];
        st.main.max_bound = main_b[1];
        st.main.rubber_limit = d.rubber_band;
        st.main.snap_policy.decay_per_s = d.decay_per_s;
        st.cross.min_bound = cross_b[0];
        st.cross.max_bound = cross_b[1];
        st.cross.rubber_limit = d.rubber_band;
        st.main.spring.params = params;
        st.cross.spring.params = params;
        // The app moved it to another stop.
        if (!std.meta.eql(d.stop, st.last_prop_stop)) {
            st.last_prop_stop = d.stop;
            if (d.stop) |s| if (s < d.stop_count and st.main.mode != .dragging) try self.settleAt(st, d.stops[s], s);
        }
        const m: f32 = @floatCast(st.main.position());
        const c: f32 = @floatCast(st.cross.position());
        return switch (d.axis) {
            .x => .{ m, 0 },
            .y => .{ 0, m },
            .both => .{ m, c },
        };
    }

    fn settleAt(self: *MotionHost, st: *DragNode, target: f64, stop: ?u8) !void {
        st.stop = stop;
        // Already resting there: nothing to move, no frame to ask for.
        if (st.main.mode == .idle and @abs(st.main.position() - target) < 1e-6) return;
        if (self.reduce_motion) {
            st.main.spring.position = target;
            st.main.spring.target = target;
            st.main.spring.velocity = 0;
            st.main.spring.settled = true;
            st.main.mode = .idle;
            return;
        }
        try st.main.spring.retarget(target, null);
        st.main.mode = .settling;
    }

    fn advanceDrags(self: *MotionHost, dt: f64) !void {
        var it = self.drags.valueIterator();
        while (it.next()) |st| {
            if (try st.main.advanceDt(dt)) self.active = true;
            if (try st.cross.advanceDt(dt)) self.active = true;
        }
    }

    fn timeOf(self: *const MotionHost, ts_ns: i64) f64 {
        return @as(f64, @floatFromInt(if (ts_ns != 0) ts_ns else self.now_ns)) / 1e9;
    }

    /// A press: if it is on a draggable node or inside one, a drag may start.
    pub fn pointerDown(self: *MotionHost, rt: anytype, hit: MountId, ev: ui.input_router.PointerEvent) void {
        self.gesture = null;
        if (ev.button != ui.input_router.PointerButton.left) return;
        const tree = &rt.host.tree;
        var cur = hit;
        var guard: usize = 0;
        while (tree.resolveConst(cur)) |hn| : (guard += 1) {
            if (guard > 256) return;
            if (tree.getPropsConst(cur)) |np| {
                const mp = MotionProps.read(np.items.items);
                if (mp.drag()) |d| {
                    self.gesture = .{ .mount = cur, .key = tree.keyOf(cur), .press = ev.position, .last = ev.position, .cfg = d };
                    return;
                }
            }
            if (hn.parent == ui.hot_node.none_slot or (hn.flags & ui.hot_node.HotNode.flag_portal) != 0) return;
            cur = MountId.init(hn.parent, tree.hot.items[hn.parent].generation);
        }
    }

    fn axisValue(axis: spec.DragAxis, p: core.geometry.Point) [2]f64 {
        return switch (axis) {
            .x => .{ p.x, p.y },
            .y => .{ p.y, p.x },
            .both => .{ p.x, p.y },
        };
    }

    /// True when a drag owns the pointer and the move needs nothing else.
    pub fn pointerMove(self: *MotionHost, rt: anytype, ev: ui.input_router.PointerEvent) !bool {
        const g = &(self.gesture orelse return false);
        const tree = &rt.host.tree;
        if (!tree.isAlive(g.mount) or !tree.keyOf(g.mount).eql(g.key)) {
            self.gesture = null;
            return false;
        }
        const st = self.drags.getPtr(g.mount) orelse return false;
        const t = self.timeOf(ev.timestamp_ns);
        const p = axisValue(g.cfg.axis, ev.position);
        if (!g.started) {
            const dx = ev.position.x - g.press.x;
            const dy = ev.position.y - g.press.y;
            const along: f32 = switch (g.cfg.axis) {
                .x => @abs(dx),
                .y => @abs(dy),
                .both => @sqrt(dx * dx + dy * dy),
            };
            if (along < input_mod.DragState.threshold_px) return false;
            g.started = true;
            g.gesture_id = rt.next_gesture_id;
            rt.next_gesture_id +%= 1;
            if (rt.next_gesture_id == 0) rt.next_gesture_id = 1;
            // The press becomes a drag: no click when it ends.
            rt.host.input.press.cancel();
            const p0 = axisValue(g.cfg.axis, g.press);
            st.main.beginDrag(p0[0], t);
            st.cross.beginDrag(p0[1], t);
            try self.sendDrag(rt, g.mount, .{ .phase = .begin, .gesture_id = g.gesture_id, .total_dx = 0, .total_dy = 0, .dx = 0, .dy = 0 });
        }
        var prefs: motion.MotionPreferences = .{};
        _ = prefs.setReduceMotion(self.reduce_motion);
        st.main.moveDrag(p[0], t, prefs);
        if (g.cfg.axis == .both) st.cross.moveDrag(p[1], t, prefs);
        const ddx = ev.position.x - g.last.x;
        const ddy = ev.position.y - g.last.y;
        g.last = ev.position;
        try self.sendDrag(rt, g.mount, .{
            .phase = .update,
            .gesture_id = g.gesture_id,
            .total_dx = ev.position.x - g.press.x,
            .total_dy = ev.position.y - g.press.y,
            .dx = ddx,
            .dy = ddy,
            .velocity_x = @floatCast(if (g.cfg.axis == .y) st.cross.tracker.estimate() else st.main.tracker.estimate()),
            .velocity_y = @floatCast(if (g.cfg.axis == .y) st.main.tracker.estimate() else st.cross.tracker.estimate()),
        });
        rt.needs_paint = true;
        return true;
    }

    /// A release or a cancel. True when it ended a drag, so it is no click.
    pub fn pointerUp(self: *MotionHost, rt: anytype, ev: ui.input_router.PointerEvent, cancelled: bool) !bool {
        const g = self.gesture orelse return false;
        self.gesture = null;
        if (!g.started) return false;
        const st = self.drags.getPtr(g.mount) orelse return true;
        var prefs: motion.MotionPreferences = .{};
        _ = prefs.setReduceMotion(self.reduce_motion);
        const vm = st.main.tracker.estimate();
        const vc = st.cross.tracker.estimate();
        var chosen: ?u8 = null;
        if (cancelled) {
            // A cancelled pointer is no decision: go back.
            try st.main.cancelDrag();
            try st.cross.cancelDrag();
            chosen = st.stop;
        } else {
            var stops: [spec.Drag.max_stops]f64 = undefined;
            for (g.cfg.stops[0..g.cfg.stop_count], 0..) |v, k| stops[k] = v;
            if (try st.main.releaseToStops(stops[0..g.cfg.stop_count], prefs)) |c| chosen = @intCast(c.index);
            _ = try st.cross.releaseToStops(&.{}, prefs);
            st.stop = chosen;
        }
        self.stats.drags_released += 1;
        rt.host.input.releaseCapture();
        rt.host.input.press.cancel();
        const vx: f32 = @floatCast(if (g.cfg.axis == .y) vc else vm);
        const vy: f32 = @floatCast(if (g.cfg.axis == .y) vm else vc);
        try self.sendDrag(rt, g.mount, .{
            .phase = if (cancelled) .cancel else .commit,
            .gesture_id = g.gesture_id,
            .total_dx = ev.position.x - g.press.x,
            .total_dy = ev.position.y - g.press.y,
            .dx = 0,
            .dy = 0,
            .velocity_x = vx,
            .velocity_y = vy,
            .stop = chosen,
        });
        if (!cancelled) if (chosen) |c| try self.sendStop(rt, g.mount, c);
        rt.needs_paint = true;
        return true;
    }

    /// Arrow keys on a focused draggable node step between its stops.
    pub fn handleKey(self: *MotionHost, rt: anytype, ev: ui.input_router.KeyEvent) !bool {
        if (!ev.down) return false;
        const mount = rt.host.focus.current();
        const np = rt.host.tree.getPropsConst(mount) orelse return false;
        const d = MotionProps.read(np.items.items).drag() orelse return false;
        if (d.stop_count == 0) return false;
        const st = self.drags.getPtr(mount) orelse return false;
        const back: bool, const fwd: bool = switch (d.axis) {
            .x => .{ ev.code == .arrow_left, ev.code == .arrow_right },
            else => .{ ev.code == .arrow_up, ev.code == .arrow_down },
        };
        const pos = st.main.spring.target;
        var nearest: u8 = 0;
        for (d.stops[0..d.stop_count], 0..) |s, i| {
            if (@abs(s - pos) < @abs(d.stops[nearest] - pos)) nearest = @intCast(i);
        }
        const next: u8 = if (ev.code == .home) 0 else if (ev.code == .end) d.stop_count - 1 else if (back) (if (nearest > 0) nearest - 1 else 0) else if (fwd) @min(nearest + 1, d.stop_count - 1) else return false;
        try self.settleAt(st, d.stops[next], next);
        try self.sendStop(rt, mount, next);
        rt.needs_paint = true;
        return true;
    }

    fn sendDrag(self: *MotionHost, rt: anytype, mount: MountId, ev: types.DragEvent) !void {
        _ = self;
        const App = @TypeOf(rt.app);
        if (!@hasDecl(App, "onDragEvent")) return;
        const act = rt.actions.get(.{ .mount = mount, .event = .drag }) orelse
            rt.actions.get(.{ .mount = mount, .event = .activate }) orelse return;
        try rt.runHook(void, @TypeOf(rt.app).onDragEvent, .{ &rt.app, act, ev });
        _ = try rt.graph.flushBindings();
        rt.needs_paint = true;
    }

    fn sendStop(self: *MotionHost, rt: anytype, mount: MountId, stop: u8) !void {
        _ = self;
        const App = @TypeOf(rt.app);
        const act = rt.actions.get(.{ .mount = mount, .event = .value_change }) orelse return;
        const value: u32 = stop;
        if (comptime @hasDecl(App, "forwardPayload")) {
            try rt.runHook(void, App.forwardPayload, .{ &rt.app, act, value });
        } else {
            const Action = @TypeOf(act);
            try rt.deliverAction(ui.payload.withPayload(Action, act, value) orelse return error.ActionPayloadMismatch);
        }
        _ = try rt.graph.flushBindings();
        if (rt.scheduler.hasDirty()) rt.needs_rebuild = false;
        rt.needs_paint = true;
    }

    /// Where the old `draggable` buttons have been, for their release velocity.
    pub fn trackButtonDrag(self: *MotionHost, begin: bool, p: core.geometry.Point, ts_ns: i64) void {
        if (begin) {
            self.button_tracker[0].reset();
            self.button_tracker[1].reset();
        }
        const t = self.timeOf(ts_ns);
        self.button_tracker[0].addSample(t, p.x);
        self.button_tracker[1].addSample(t, p.y);
    }

    pub fn buttonVelocity(self: *MotionHost) [2]f32 {
        return .{ @floatCast(self.button_tracker[0].estimate()), @floatCast(self.button_tracker[1].estimate()) };
    }

    // ---- scrolling ----

    fn scrollMotionOf(tree: *const ui.tree.MountTree, mount: MountId) ?spec.DecodedScroll {
        const np = tree.getPropsConst(mount) orelse return null;
        for (np.items.items) |p| if (p.tag == .scroll_motion) return spec.decodeScrollMotion(p.value.f32x4);
        return null;
    }

    fn nearestKinetic(tree: *const ui.tree.MountTree, start: MountId) ?MountId {
        var cur = start;
        var guard: usize = 0;
        while (guard < 256) : (guard += 1) {
            const sm = input_mod.ScrollController.nearestScrollAncestor(tree, cur) orelse return null;
            if (scrollMotionOf(tree, sm) != null) return sm;
            const hn = tree.resolveConst(sm) orelse return null;
            if (hn.parent == ui.hot_node.none_slot) return null;
            cur = MountId.init(hn.parent, tree.hot.items[hn.parent].generation);
        }
        return null;
    }

    fn maxOf(rt: anytype, mount: MountId, axis: usize) f32 {
        return if (axis == 1) rt.scroll.maxScrollFor(&rt.host.tree, &rt.motions, mount) else rt.scroll.maxScrollXFor(&rt.host.tree, &rt.motions, mount);
    }

    fn offsetOf(rt: anytype, mount: MountId, axis: usize) f32 {
        return if (axis == 1) rt.scroll.getOffset(mount) else rt.scroll.getOffsetX(mount);
    }

    fn setOffset(rt: anytype, mount: MountId, axis: usize, v: f32) !void {
        if (axis == 1) _ = try rt.scroll.setOffsetClamped(&rt.host.tree, &rt.motions, mount, v) else _ = try rt.scroll.setOffsetXClamped(&rt.host.tree, &rt.motions, mount, v);
    }

    /// Put an axis at `pos`, showing what is past the ends as overscroll.
    fn place(self: *MotionHost, rt: anytype, mount: MountId, ax: *ScrollAxis, axis: usize, cfg: spec.DecodedScroll, pos: f64, rubber: bool) !void {
        const max: f64 = maxOf(rt, mount, axis);
        const clamped = std.math.clamp(pos, 0, max);
        ax.pos = if (cfg.overscroll) pos else clamped;
        try setOffset(rt, mount, axis, @floatCast(clamped));
        if (!cfg.overscroll) {
            ax.over = 0;
            return;
        }
        var prefs: motion.MotionPreferences = .{};
        _ = prefs.setReduceMotion(self.reduce_motion);
        const limit = prefs.maxOvertravel(cfg.rubber_band);
        const raw_over = pos - clamped;
        ax.over = @floatCast(if (rubber) motion.rubberband.apply(raw_over, limit) else std.math.clamp(raw_over, -limit, limit));
    }

    fn snapStops(rt: anytype, mount: MountId, axis: usize, cfg: spec.DecodedScroll, max: f32, out: *[64]f64) []f64 {
        var n: usize = 0;
        switch (cfg.snap) {
            .none => {},
            .interval => |step| {
                var v: f32 = 0;
                while (v < max and n < out.len - 1) : (v += step) {
                    out[n] = v;
                    n += 1;
                }
                out[n] = max;
                n += 1;
            },
            .children => {
                const tree = &rt.host.tree;
                const hn = tree.resolveConst(mount) orelse return out[0..0];
                var c = hn.first_child;
                while (c != ui.hot_node.none_slot and n < out.len) {
                    const cn = tree.hot.items[c];
                    const at = if (axis == 1) cn.rect.origin.y else cn.rect.origin.x;
                    out[n] = std.math.clamp(at, 0, max);
                    n += 1;
                    c = cn.next_sibling;
                }
                if (n == 0) {
                    out[0] = 0;
                    n = 1;
                }
            },
        }
        return out[0..n];
    }

    /// A touchpad or touch scroll over a scroll area with `scroll_motion`.
    /// False leaves the event to the plain scroll path.
    pub fn wheel(self: *MotionHost, rt: anytype, hit: MountId, ev: ui.input_router.PointerEvent) !bool {
        const tree = &rt.host.tree;
        const sm = nearestKinetic(tree, hit) orelse return false;
        const cfg = scrollMotionOf(tree, sm).?;
        const e = try self.scrolls.getOrPut(self.allocator, sm);
        if (!e.found_existing) e.value_ptr.* = .{ .cfg = cfg };
        const st = e.value_ptr;
        st.cfg = cfg;
        if (ev.wheel_source == .wheel) {
            // A notched wheel stops a fling and scrolls as usual.
            for (&st.axes, 0..) |*ax, axis| if (ax.moving()) {
                ax.fling = null;
                ax.spring = null;
                try self.place(rt, sm, ax, axis, cfg, std.math.clamp(ax.pos, 0, maxOf(rt, sm, axis)), false);
                ax.over = 0;
            };
            return false;
        }
        const t = self.timeOf(ev.timestamp_ns);
        const deltas = [2]f32{ ev.wheel_dx * 40, ev.wheel_dy * 40 };
        const dir = input_mod.ScrollController.scrollDirectionOf(tree, sm);
        for (&st.axes, 0..) |*ax, axis| {
            // A vertical list ignores sideways finger motion, and the other
            // way round.
            if ((axis == 0 and dir == .vertical) or (axis == 1 and dir == .horizontal)) continue;
            const d = deltas[axis];
            if (d != 0) {
                if (!ax.touching) {
                    ax.touching = true;
                    ax.fling = null;
                    ax.spring = null;
                    ax.pos = offsetOf(rt, sm, axis) + ax.over;
                    if (ax.over != 0) ax.pos = offsetOf(rt, sm, axis) + motion.rubberband.inverse(ax.over, cfg.rubber_band);
                    ax.tracker.reset();
                    ax.tracker.addSample(t, ax.pos);
                }
                try self.place(rt, sm, ax, axis, cfg, ax.pos + d, true);
                ax.tracker.addSample(t, ax.pos);
            }
            if (ev.wheel_stop and ax.touching) {
                ax.touching = false;
                try self.releaseScroll(rt, sm, ax, axis, cfg);
            }
        }
        rt.needs_paint = true;
        return true;
    }

    fn releaseScroll(self: *MotionHost, rt: anytype, mount: MountId, ax: *ScrollAxis, axis: usize, cfg: spec.DecodedScroll) !void {
        const max = maxOf(rt, mount, axis);
        var v = ax.tracker.estimate();
        const shown: f64 = offsetOf(rt, mount, axis) + @as(f64, ax.over);
        if (ax.over != 0) v = motion.rubberband.transformVelocity(v, ax.pos - std.math.clamp(ax.pos, 0, max), cfg.rubber_band);
        if (!cfg.momentum or self.reduce_motion) v = 0;
        const bounce = motion.spring_presets.smooth;
        var buf: [64]f64 = undefined;
        const stops = snapStops(rt, mount, axis, cfg, max, &buf);
        if (stops.len > 0) {
            const choice = motion.snap.selectStop(stops, shown, v, .{ .decay_per_s = cfg.friction });
            const target = if (choice) |c| c.target else std.math.clamp(shown, 0, max);
            if (self.reduce_motion) return self.place(rt, mount, ax, axis, cfg, target, false);
            ax.spring = try motion.AnalyticSpring.init(shown, target, bounce, motion.tolerances.Tolerance.pixels);
            try ax.spring.?.setVelocity(v);
            ax.pos = shown;
            self.stats.flings += 1;
            return;
        }
        if (@abs(v) > 30) {
            ax.fling = try motion.InertiaState.launch(shown, v, cfg.friction, 0, max, bounce);
            ax.pos = shown;
            self.stats.flings += 1;
        } else if (ax.over != 0) {
            if (self.reduce_motion) return self.place(rt, mount, ax, axis, cfg, std.math.clamp(shown, 0, max), false);
            ax.spring = try motion.AnalyticSpring.init(shown, std.math.clamp(shown, 0, max), bounce, motion.tolerances.Tolerance.pixels);
            ax.pos = shown;
        }
    }

    fn advanceScrolls(self: *MotionHost, rt: anytype, dt: f64) !void {
        if (self.scrolls.count() == 0) return;
        var it = self.scrolls.iterator();
        while (it.next()) |e| {
            const mount = e.key_ptr.*;
            if (!rt.host.tree.isAlive(mount)) continue;
            for (&e.value_ptr.axes, 0..) |*ax, axis| {
                if (ax.fling) |*f| {
                    const s = try f.advanceDt(dt);
                    try self.place(rt, mount, ax, axis, e.value_ptr.cfg, s.position, false);
                    if (s.settled) {
                        ax.fling = null;
                        ax.over = 0;
                    } else self.active = true;
                } else if (ax.spring) |*sp| {
                    const s = try sp.advanceDt(dt);
                    try self.place(rt, mount, ax, axis, e.value_ptr.cfg, s.position, false);
                    if (s.settled) {
                        ax.spring = null;
                        ax.over = 0;
                    } else self.active = true;
                }
            }
        }
    }

    /// How far past its ends a scroll area shows its content: x, y.
    pub fn overscroll(self: *const MotionHost, mount: MountId) [2]f32 {
        if (self.scrolls.count() == 0) return .{ 0, 0 };
        const st = self.scrolls.get(mount) orelse return .{ 0, 0 };
        return .{ st.axes[0].over, st.axes[1].over };
    }

    // ---- particles ----

    pub fn paintParticles(
        self: *MotionHost,
        ec: anytype,
        snap: *scene.snapshot.SceneSnapshot,
        mount: MountId,
        tx: scene.ids.TransformId,
        clip: scene.ids.ClipId,
        eff: scene.ids.EffectId,
        box: Rect,
    ) !void {
        const np = ec.tree.getPropsConst(mount) orelse return;
        var raw: [4][4]f32 = @splat(@splat(0));
        var cols: [2]core.color.Rgba = .{ core.color.Rgba.white, core.color.Rgba.transparent };
        for (np.items.items) |p| switch (p.tag) {
            .particles_a => raw[0] = p.value.f32x4,
            .particles_b => raw[1] = p.value.f32x4,
            .particles_c => raw[2] = p.value.f32x4,
            .particles_d => raw[3] = p.value.f32x4,
            .particles_color_a => cols[0] = p.value.color,
            .particles_color_b => cols[1] = p.value.color,
            else => {},
        };
        const deg = std.math.pi / 180.0;
        var cfg: motion.particles.EmitterConfig = .{
            .seed = @intFromFloat(@max(raw[0][3], 0)),
            .max_particles = @intFromFloat(@max(raw[0][2], 1)),
            .emit_rate_per_s = if (self.reduce_motion) 0 else @max(raw[0][0], 0),
            .lifetime_min_s = @max(raw[1][0], 1) / 1000.0,
            .lifetime_max_s = @max(raw[1][1], raw[1][0], 1) / 1000.0,
            .speed_min = raw[1][2],
            .speed_max = @max(raw[1][3], raw[1][2]),
            .angle_min_rad = raw[2][0] * deg,
            .angle_max_rad = raw[2][1] * deg,
            .gravity_y = raw[2][2],
            .drag = raw[2][3],
            .origin_x = raw[3][0] * box.size.width,
            .origin_y = raw[3][1] * box.size.height,
            .size_start = raw[3][2],
            .size_end = raw[3][3],
            .color_start = cols[0],
            .color_end = cols[1],
        };
        const e = try self.emitters.getOrPut(self.allocator, mount);
        if (!e.found_existing) {
            e.value_ptr.* = .{ .em = motion.ParticleEmitter.init(self.allocator, cfg) catch |err| {
                _ = self.emitters.remove(mount);
                return err;
            }, .raw = raw };
            if (!self.reduce_motion) _ = e.value_ptr.em.burst(@intFromFloat(@max(raw[0][1], 0)));
        } else if (e.value_ptr.em.slots.len != cfg.max_particles) {
            e.value_ptr.em.deinit();
            e.value_ptr.em = try motion.ParticleEmitter.init(self.allocator, cfg);
            e.value_ptr.raw = raw;
        } else {
            // Keep the stream going with its new settings.
            cfg.seed = e.value_ptr.em.config.seed;
            e.value_ptr.em.config = cfg;
            e.value_ptr.raw = raw;
        }
        const em = &e.value_ptr.em;
        if (em.live_count > 0 or em.config.emit_rate_per_s > 0) self.active = true;
        if (em.live_count == 0) return;
        const out = try ec.frame_arena.alloc(scene.paint_record.Particle, em.live_count);
        var n: usize = 0;
        for (em.slots) |p| if (p.alive and n < out.len) {
            const size = @max(p.currentSize(), 0);
            const c = p.currentColor();
            out[n] = .{
                .bounds = .init(p.x - size * 0.5, p.y - size * 0.5, size, size),
                .color = scene_prep.encodeForTarget(LinearPremul.fromSrgb(c.r, c.g, c.b, c.a), ec.target_is_srgb),
                .radius = size * 0.5,
            };
            n += 1;
        };
        try snap.paint.emit(.{
            .kind = .particle_batch,
            .transform = tx,
            .clip = clip,
            .effect = eff,
            .local_bounds = box,
            .ink_bounds = .{ .unknown = true },
            .particles = out[0..n],
            .mount = mount,
        });
    }

    /// Emit `count` more dots from a particles node.
    pub fn burst(self: *MotionHost, mount: MountId, count: u16) void {
        if (self.reduce_motion) return;
        if (self.emitters.getPtr(mount)) |e| _ = e.em.burst(count);
    }

    // ---- timelines ----

    pub fn startTimeline(self: *MotionHost, id: u64, steps: []TimelineStep, done: ?[]u8, cancelled: ?[]u8) !void {
        var tl = motion.Timeline.init(self.allocator, 1);
        errdefer tl.deinit();
        for (steps, 0..) |s, i| {
            const dur: f64 = if (s.keyframes.len > 0)
                @max(s.keyframes[s.keyframes.len - 1].at_ms, 0) / 1000.0
            else switch (s.curve) {
                .spring => springOf(s.curve).estimatedSettleSeconds(),
                .tween => |t| @max(t.duration_ms, 0) / 1000.0,
            };
            const at: f64 = @max(s.at_ms, 0) / 1000.0;
            const cond: motion.timeline.StartCondition = if (s.after_previous and i > 0)
                .{ .after_finish = .{ .node = @intCast(i - 1), .offset_s = at } }
            else
                .{ .absolute = at };
            _ = try tl.addNode(i, cond, if (self.reduce_motion) 0 else dur, false);
        }
        try self.timelines.append(self.allocator, .{ .id = id, .tl = tl, .steps = steps, .done = done, .cancelled = cancelled });
    }

    /// A `Ui` call, after the build that may have created its nodes.
    pub fn runCommand(self: *MotionHost, rt: anytype, c: anytype) !void {
        switch (c) {
            .animate => |an| {
                const m = (rt.resolveMountByKey(an.key) catch null) orelse return;
                if (an.release) return self.release(m, an.channel, an.curve);
                try self.setOverride(m, an.channel, linearTarget(an.channel, an.to), an.curve, null);
            },
            .play => |p| {
                const a = self.allocator;
                const steps = try a.alloc(TimelineStep, p.steps.len);
                var n: usize = 0;
                errdefer {
                    for (steps[0..n]) |st| a.free(st.keyframes);
                    a.free(steps);
                }
                for (p.steps) |st| {
                    const m = (rt.resolveMountByKey(st.key) catch null) orelse {
                        // A node it should move is not there: it cannot play.
                        if (p.cancelled) |b| queueAction(rt, b);
                        for (steps[0..n]) |done_step| a.free(done_step.keyframes);
                        a.free(steps);
                        self.stats.timelines_cancelled += 1;
                        return;
                    };
                    steps[n] = .{
                        .mount = m,
                        .channel = st.channel,
                        .to = linearTarget(st.channel, st.to),
                        .from = st.from,
                        .curve = st.curve,
                        .at_ms = st.at_ms,
                        .after_previous = st.after_previous,
                        .keyframes = try a.dupe(spec.Keyframe, st.keyframes),
                    };
                    n += 1;
                }
                const done = if (p.done) |b| try a.dupe(u8, b) else null;
                errdefer if (done) |b| a.free(b);
                const cancelled = if (p.cancelled) |b| try a.dupe(u8, b) else null;
                errdefer if (cancelled) |b| a.free(b);
                try self.startTimeline(@backingInt(p.id), steps, done, cancelled);
            },
            .stop_timeline => |id| self.stopTimeline(rt, @backingInt(id)),
            .burst => |b| if (rt.resolveMountByKey(b.key) catch null) |m| self.burst(m, b.count),
            else => {},
        }
    }

    /// Colours arrive as sRGB and are animated as the scene draws them.
    fn linearTarget(channel: Channel, to: [4]f32) [4]f32 {
        if (!channel.isColor()) return to;
        const l = LinearPremul.fromSrgb(to[0], to[1], to[2], to[3]);
        return .{ l.r, l.g, l.b, l.a };
    }

    pub fn stopTimeline(self: *MotionHost, rt: anytype, id: u64) void {
        for (self.timelines.items, 0..) |*t, i| if (t.id == id) {
            if (t.cancelled) |b| queueAction(rt, b);
            freeTimeline(self.allocator, t);
            _ = self.timelines.swapRemove(i);
            self.stats.timelines_cancelled += 1;
            return;
        };
    }

    fn queueAction(rt: anytype, bytes: []const u8) void {
        const a = rt.handle_core.allocator;
        rt.handle_core.push(if (a.dupe(u8, bytes)) |b| .{ .action = b } else |e| e);
    }

    fn advanceTimelines(self: *MotionHost, rt: anytype, dt: f64) !void {
        var i: usize = 0;
        while (i < self.timelines.items.len) {
            const t = &self.timelines.items[i];
            var alive = true;
            for (t.steps) |s| alive = alive and rt.host.tree.isAlive(s.mount);
            if (!alive) {
                // Its nodes are gone: nothing to finish, nobody to tell but
                // the app, if it asked.
                if (t.cancelled) |b| queueAction(rt, b);
                freeTimeline(self.allocator, t);
                _ = self.timelines.swapRemove(i);
                self.stats.timelines_cancelled += 1;
                continue;
            }
            try t.tl.advanceDt(dt);
            for (t.tl.events.items) |ev| if (ev.kind == .node_started) {
                const s = t.steps[ev.node_id];
                if (s.keyframes.len > 0) {
                    try self.setKeyframes(s.mount, s.channel, s.keyframes);
                } else {
                    try self.setOverride(s.mount, s.channel, s.to, s.curve, s.from);
                }
            };
            const finished = t.tl.finished;
            t.tl.events.clearRetainingCapacity();
            if (finished) {
                if (t.done) |b| queueAction(rt, b);
                freeTimeline(self.allocator, t);
                _ = self.timelines.swapRemove(i);
                self.stats.timelines_finished += 1;
                continue;
            }
            self.active = true;
            i += 1;
        }
    }

    // ---- remembered paint and exits ----

    fn mapTransform(self: *MotionHost, snap: *scene.snapshot.SceneSnapshot, cap: *Capture, id: scene.ids.TransformId) !u32 {
        if (self.map_t.get(id.slot)) |i| return i;
        const w = (try snap.transforms.ensureWorld(id)).world;
        const i: u32 = @intCast(cap.xforms.items.len);
        try cap.xforms.append(cap.arena.allocator(), w);
        try self.map_t.put(self.allocator, id.slot, i);
        return i;
    }

    fn mapClip(self: *MotionHost, snap: *scene.snapshot.SceneSnapshot, cap: *Capture, id: scene.ids.ClipId) !?u32 {
        if (id.eql(snap.clips.root_id) or !id.isValid()) return null;
        if (self.map_c.get(id.slot)) |i| return i;
        const node = snap.clips.resolveConst(id) orelse return null;
        const parent = if (node.parent) |p| try self.mapClip(snap, cap, p) else null;
        const xf = try self.mapTransform(snap, cap, node.transform);
        const i: u32 = @intCast(cap.clips.items.len);
        try cap.clips.append(cap.arena.allocator(), .{ .parent = parent, .xform = xf, .kind = node.kind, .shape = node.shape });
        try self.map_c.put(self.allocator, id.slot, i);
        return i;
    }

    fn fillCapture(self: *MotionHost, snap: *scene.snapshot.SceneSnapshot, cap: *Capture, r: Range) !void {
        cap.reset();
        self.map_t.clearRetainingCapacity();
        self.map_c.clearRetainingCapacity();
        const a = cap.arena.allocator();
        const end = @min(r.op_end, snap.paint.ops.items.len);
        for (snap.paint.ops.items[r.op_start..end]) |op| {
            // Paths are borrowed from the app's canvas for one frame only.
            if (op.path != null) continue;
            var copy = op;
            if (op.gradient) |g| copy.gradient = switch (g) {
                .linear => |l| .{ .linear = .{ .start = l.start, .end = l.end, .stops = try a.dupe(scene.gradient.Stop, l.stops) } },
                .radial => |l| .{ .radial = .{ .center = l.center, .radius = l.radius, .stops = try a.dupe(scene.gradient.Stop, l.stops) } },
                .conic => |l| .{ .conic = .{ .center = l.center, .start_angle = l.start_angle, .stops = try a.dupe(scene.gradient.Stop, l.stops) } },
                .mesh => g,
            };
            if (op.particles.len > 0) copy.particles = try a.dupe(scene.paint_record.Particle, op.particles);
            if (op.glyphs.len > 0) copy.glyphs = try a.dupe(scene.paint_record.GlyphQuad, op.glyphs);
            const effect: ?scene.effect_tree.EffectOp = switch (op.kind) {
                .group_push, .backdrop_blur => if (snap.effects.resolveConst(op.effect)) |en| en.op else null,
                else => null,
            };
            try cap.ops.append(a, .{
                .op = copy,
                .xform = try self.mapTransform(snap, cap, op.transform),
                .clip = try self.mapClip(snap, cap, op.clip),
                .effect = effect,
            });
        }
        cap.bounds = r.bounds;
        cap.frame = self.frame;
        cap.parent = r.parent;
        cap.owner = r.owner;
        cap.path = r.path;
        cap.portal = r.portal;
        cap.exit = r.exit;
        cap.transition_key = r.transition_key;
    }

    /// Draw a remembered paint with `m` applied in window coordinates.
    fn replay(self: *MotionHost, snap: *scene.snapshot.SceneSnapshot, cap: *const Capture, m: Mat4, opacity: f32) !void {
        if (cap.ops.items.len == 0 or opacity <= 0.001) return;
        self.scratch_t.clearRetainingCapacity();
        self.scratch_c.clearRetainingCapacity();
        for (cap.xforms.items) |w| try self.scratch_t.append(self.allocator, try snap.transforms.add(snap.transforms.root_id, m.mul(w)));
        for (cap.clips.items) |c| try self.scratch_c.append(self.allocator, try snap.clips.add(
            if (c.parent) |p| self.scratch_c.items[p] else snap.clips.root_id,
            self.scratch_t.items[c.xform],
            c.kind,
            c.shape,
        ));
        const group = opacity < 0.999;
        const group_eff = if (group) try snap.effects.add(snap.effects.root_id, .{ .opacity = opacity }) else snap.effects.root_id;
        if (group) try snap.paint.emit(.{
            .kind = .group_push,
            .transform = snap.transforms.root_id,
            .clip = snap.clips.root_id,
            .effect = group_eff,
            .local_bounds = .zero,
            .ink_bounds = .{ .rect = .zero },
            .group_opacity = opacity,
        });
        for (cap.ops.items) |c| {
            var op = c.op;
            op.transform = self.scratch_t.items[c.xform];
            op.clip = if (c.clip) |ci| self.scratch_c.items[ci] else snap.clips.root_id;
            op.effect = if (c.effect) |e| try snap.effects.add(group_eff, e) else group_eff;
            try snap.paint.emit(op);
        }
        if (group) try snap.paint.emit(.{
            .kind = .group_pop,
            .transform = snap.transforms.root_id,
            .clip = snap.clips.root_id,
            .effect = group_eff,
            .local_bounds = .zero,
            .ink_bounds = .{ .rect = .zero },
            .group_opacity = opacity,
        });
    }

    fn exitPose(self: *const MotionHost, l: *const Leaving) struct { m: Mat4, opacity: f32, done: bool } {
        const elapsed = @as(f32, @floatFromInt(self.now_ns - l.start_ns)) / 1e6 - l.exit.delay_ms;
        const u = if (l.exit.duration_ms <= 0) 1 else std.math.clamp(elapsed / l.exit.duration_ms, 0, 1);
        const at = spec.poseAt(.{ 1, 0, 0, 1 }, l.exit.to, l.exit.frames[0..l.exit.frame_count], l.exit.ease, u);
        const s = at[3];
        const b = l.cap.bounds;
        const cx: f64 = b.origin.x + b.size.width * 0.5;
        const cy: f64 = b.origin.y + b.size.height * 0.5;
        const m = Mat4.translation(cx + at[1], cy + at[2], 0).mul(Mat4.scaling(s, s, 1)).mul(Mat4.translation(-cx, -cy, 0));
        return .{ .m = m, .opacity = at[0], .done = elapsed >= l.exit.duration_ms };
    }

    /// Draw the exits of `parent`'s children that left, in its place.
    pub fn paintLeavingUnder(self: *MotionHost, snap: *scene.snapshot.SceneSnapshot, parent: MountId) !void {
        if (self.leaving.items.len == 0) return;
        for (self.leaving.items) |*l| if (!l.cap.portal and l.cap.parent.eql(parent) and l.painted_frame != self.frame) {
            l.painted_frame = self.frame;
            const pose = self.exitPose(l);
            try self.replay(snap, &l.cap, pose.m, pose.opacity);
        };
    }

    fn hiddenOrGone(tree: *const ui.tree.MountTree, mount: MountId) bool {
        var cur = mount;
        var guard: usize = 0;
        while (tree.resolveConst(cur)) |hn| : (guard += 1) {
            if (!hn.isVisible() or guard > 512) return true;
            if (hn.parent == ui.hot_node.none_slot) return false;
            cur = MountId.init(hn.parent, tree.hot.items[hn.parent].generation);
        }
        return true;
    }

    /// After the whole frame is painted: remember paint, start exits, draw
    /// what has left and what flies, and ask for the next frame if needed.
    pub fn endFrame(self: *MotionHost, tree: *const ui.tree.MountTree, snap: *scene.snapshot.SceneSnapshot, looks: *scene_prep.Looks) !void {
        // Remember the paint of nodes that may leave or fly.
        for (self.ranges.items) |r| if (r.capture and r.op_end >= r.op_start) {
            const e = try self.captures.getOrPut(self.allocator, r.mount);
            if (!e.found_existing) e.value_ptr.* = .init(self.allocator);
            try self.fillCapture(snap, e.value_ptr, r);
        };
        // Lift flying nodes above everything, from the last so earlier
        // ranges keep their place.
        var li = self.ranges.items.len;
        while (li > 0) {
            li -= 1;
            const r = self.ranges.items[li];
            if (r.lift and r.op_end > r.op_start) try self.lift(snap, r);
        }

        // Nodes that were remembered but not drawn this frame have left.
        var departed: std.ArrayList(MountId) = .empty;
        defer departed.deinit(self.allocator);
        var cit = self.captures.iterator();
        while (cit.next()) |e| if (e.value_ptr.frame != self.frame) try departed.append(self.allocator, e.key_ptr.*);
        for (departed.items) |m| {
            var kv = self.captures.fetchRemove(m).?;
            var cap = kv.value;
            _ = &kv;
            const gone = hiddenOrGone(tree, m);
            // A child leaving with its parent is already in the parent's paint.
            const with_owner = cap.owner.isValid() and for (departed.items) |o| {
                if (o.eql(cap.owner)) break true;
            } else false;
            if (gone and !with_owner and cap.exit != null) {
                var ex = cap.exit.?;
                if (self.reduce_motion) {
                    ex.to = .{ ex.to[0], 0, 0, 1 };
                    ex.duration_ms = @min(ex.duration_ms, @as(f32, @floatCast(self.engine.prefs.short_fade_duration_s * 1000)));
                    ex.delay_ms = 0;
                    ex.frame_count = 0;
                }
                try self.leaving.append(self.allocator, .{ .cap = cap, .exit = ex, .start_ns = self.now_ns });
                self.stats.exits_started += 1;
            } else cap.deinit();
        }

        // Exits whose parent did not draw them, and popups, go on top.
        var i: usize = 0;
        while (i < self.leaving.items.len) {
            const l = &self.leaving.items[i];
            const pose = self.exitPose(l);
            if (pose.done) {
                l.cap.deinit();
                _ = self.leaving.swapRemove(i);
                self.stats.exits_finished += 1;
                continue;
            }
            if (l.painted_frame != self.frame) try self.replay(snap, &l.cap, pose.m, pose.opacity);
            self.active = true;
            i += 1;
        }

        // The old picture of a shared element fades out along the flight.
        i = 0;
        while (i < self.ghosts.items.len) {
            const g = &self.ghosts.items[i];
            const tr = self.shared.find(g.transition);
            if (tr == null or tr.?.phase != .active) {
                g.cap.deinit();
                _ = self.ghosts.swapRemove(i);
                continue;
            }
            const pose = tr.?.sampledPose();
            const f = g.from;
            const sx = if (f.size.width > 0) pose.rect.size.width / f.size.width else 1;
            const sy = if (f.size.height > 0) pose.rect.size.height / f.size.height else 1;
            const m = Mat4.translation(pose.rect.origin.x, pose.rect.origin.y, 0).mul(Mat4.scaling(sx, sy, 1)).mul(Mat4.translation(-f.origin.x, -f.origin.y, 0));
            try self.replay(snap, &g.cap, m, @floatCast(1 - std.math.clamp(tr.?.progress.position, 0, 1)));
            self.active = true;
            i += 1;
        }

        std.mem.swap(std.AutoHashMapUnmanaged(i64, SharedSeen), &self.shared_now, &self.shared_prev);
        self.shared_now.clearRetainingCapacity();
        self.ranges.clearRetainingCapacity();
        self.capture_stack.clearRetainingCapacity();

        if (tree.version != self.pruned_version) {
            self.pruned_version = tree.version;
            try self.prune(tree);
        }

        if (self.engine.needsFrame() or self.shared.activeCount() > 0 or self.loops_drawn or self.timelines.items.len > 0) self.active = true;
        var sit = self.scrolls.valueIterator();
        while (sit.next()) |s| for (s.axes) |ax| {
            if (ax.moving()) self.active = true;
        };
        var dit = self.drags.valueIterator();
        while (dit.next()) |d| if (d.main.mode == .settling or d.cross.mode == .settling) {
            self.active = true;
        };
        var oit = self.overrides.valueIterator();
        while (oit.next()) |o| if (o.pending or o.keyframes != null) {
            self.active = true;
        };
        self.was_active = self.active;
        if (self.active) looks.moving = true;
    }

    /// Move a node's paint to the end, out from under clips of the nodes
    /// around it.
    fn lift(self: *MotionHost, snap: *scene.snapshot.SceneSnapshot, r: Range) !void {
        const ops = &snap.paint.ops;
        const end = @min(r.op_end, ops.items.len);
        self.scratch_ops.clearRetainingCapacity();
        try self.scratch_ops.appendSlice(self.allocator, ops.items[r.op_start..end]);
        const n = end - r.op_start;
        std.mem.copyForwards(scene.paint_record.PaintOp, ops.items[r.op_start..], ops.items[end..]);
        ops.items.len -= n;
        for (self.scratch_ops.items) |*op| {
            if (op.clip.slot < r.clip_start) op.clip = snap.clips.root_id;
            try snap.paint.emit(op.*);
        }
        for (snap.clips.nodes.items[r.clip_start..]) |*c| {
            if (c.parent) |p| if (p.slot < r.clip_start) {
                c.parent = snap.clips.root_id;
            };
        }
        for (ops.items, 0..) |*op, k| op.insertion_order = @intCast(k);
    }

    /// Forget nodes that are gone.
    fn prune(self: *MotionHost, tree: *const ui.tree.MountTree) !void {
        try self.pruneMap(AnimNode, &self.nodes, tree, null);
        try self.pruneMap(SizeState, &self.sizes, tree, null);
        try self.pruneMap(LayoutState, &self.layouts, tree, null);
        try self.pruneMap(DragNode, &self.drags, tree, null);
        try self.pruneMap(ScrollNode, &self.scrolls, tree, null);
        try self.pruneMap(Flight, &self.flights, tree, null);
        try self.pruneMap(Emitter, &self.emitters, tree, struct {
            fn free(_: std.mem.Allocator, e: *Emitter) void {
                e.em.deinit();
            }
        }.free);
        var dead_keys: std.ArrayList(TrackKey) = .empty;
        defer dead_keys.deinit(self.allocator);
        var it = self.overrides.keyIterator();
        while (it.next()) |k| if (!tree.isAlive(k.mount)) try dead_keys.append(self.allocator, k.*);
        for (dead_keys.items) |k| {
            var kv = self.overrides.fetchRemove(k).?;
            freeKeyframes(self.allocator, &kv.value);
        }
        core.table.tidy(&self.overrides);
        _ = self.engine.pruneDeadMounts(tree, struct {
            fn alive(t: *const ui.tree.MountTree, m: MountId) bool {
                return t.isAlive(m);
            }
        }.alive);
    }

    fn pruneMap(
        self: *MotionHost,
        comptime V: type,
        map: *std.AutoHashMapUnmanaged(MountId, V),
        tree: *const ui.tree.MountTree,
        comptime free: ?fn (std.mem.Allocator, *V) void,
    ) !void {
        var dead: std.ArrayList(MountId) = .empty;
        defer dead.deinit(self.allocator);
        var it = map.keyIterator();
        while (it.next()) |k| if (!tree.isAlive(k.*)) try dead.append(self.allocator, k.*);
        for (dead.items) |m| {
            var kv = map.fetchRemove(m).?;
            if (free) |f| f(self.allocator, &kv.value);
        }
        core.table.tidy(map);
    }
};

test "remembered paint replays at the same place, inside the same clips, in a later frame" {
    const a = std.testing.allocator;
    var host = MotionHost.init(a);
    defer host.deinit();
    const vp = Rect.init(0, 0, 400, 300);
    var snap = try scene.snapshot.SceneSnapshot.init(a, @fromBackingInt(@intCast(1)), .{ .device = 1, .surface = 1, .scene = 1, .sequence = 0 }, vp, 1);
    defer snap.deinit();
    const parent = try snap.transforms.add(snap.transforms.root_id, Mat4.translation(30, 40, 0));
    const clip = try snap.clips.add(snap.clips.root_id, parent, .rect, .{ .rect = .init(0, 0, 50, 50) });
    const child = try snap.transforms.add(parent, Mat4.translation(5, 6, 0));
    const m = MountId.init(7, 1);
    try snap.paint.emitSolidRect(child, clip, snap.effects.root_id, .init(0, 0, 20, 10), .white_opaque, m);
    var cap = Capture.init(a);
    defer cap.deinit();
    try host.fillCapture(&snap, &cap, .{
        .mount = m,
        .parent = .invalid(),
        .owner = .invalid(),
        .path = 0,
        .portal = false,
        .op_start = 0,
        .op_end = 1,
        .clip_start = 0,
        .bounds = .init(35, 46, 20, 10),
        .exit = null,
        .transition_key = null,
        .capture = true,
        .lift = false,
    });
    try std.testing.expectEqual(@as(usize, 1), cap.ops.items.len);
    try std.testing.expectEqual(@as(usize, 1), cap.clips.items.len);

    var next = try scene.snapshot.SceneSnapshot.init(a, @fromBackingInt(@intCast(2)), .{ .device = 1, .surface = 1, .scene = 2, .sequence = 0 }, vp, 1);
    defer next.deinit();
    try host.replay(&next, &cap, Mat4.translation(0, 10, 0), 0.5);
    // A group carries the opacity around the copied op.
    try std.testing.expectEqual(@as(usize, 3), next.paint.ops.items.len);
    try std.testing.expectEqual(scene.paint_record.OpKind.group_push, next.paint.ops.items[0].kind);
    try std.testing.expectApproxEqAbs(@as(f32, 0.5), next.paint.ops.items[0].group_opacity, 1e-6);
    const op = next.paint.ops.items[1];
    const w = (try next.transforms.ensureWorld(op.transform)).world.mapRectBounds(op.local_bounds).?;
    try std.testing.expectApproxEqAbs(@as(f32, 35), w.origin.x, 1e-4);
    try std.testing.expectApproxEqAbs(@as(f32, 56), w.origin.y, 1e-4);
    const c = next.clips.resolveConst(op.clip).?;
    try std.testing.expect(!op.clip.eql(next.clips.root_id));
    try std.testing.expectApproxEqAbs(@as(f64, 30), (try next.transforms.ensureWorld(c.transform)).world.m[12], 1e-9);
}

test "motion props read back what View staged" {
    var staged = ui.StagedTree.init(std.testing.allocator);
    defer staged.deinit();
    try staged.begin(1);
    const idx = try staged.appendNode(0, ui.Key.name("n"), .panel, .none);
    try spec.stageCommon(&staged, idx, struct {
        animate: ?spec.Animate = .{ .curve = .quick, .rotation = false },
        exit: ?spec.Exit = .{ .y = 12 },
        transition_key: ?[]const u8 = "hero",
    }{});
    staged.end();
    const mp = MotionProps.read(staged.propsOf(idx));
    try std.testing.expectEqual(spec.Curve.quick, mp.animate.?);
    try std.testing.expect(mp.mask & spec.Animate.mask_rotation == 0 and mp.mask & spec.Animate.mask_opacity != 0);
    try std.testing.expectEqual(@as(f32, 12), mp.exit().?.to[2]);
    try std.testing.expectEqual(spec.transitionKeyHash("hero"), mp.transition_key.?);
    // A tween asked of a glide becomes a spring that feels as long.
    const sp = springOf(.{ .tween = .{ .duration_ms = 300 } });
    try std.testing.expectApproxEqAbs(@as(f64, 0.3), sp.toPerceptual().response_s, 1e-6);
}
