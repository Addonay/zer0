//! What moves, and how: the motion options of `View`.
//!
//! Each option is staged as a few plain properties so it survives the same
//! diffing as everything else; `src/app/motion_host.zig` reads them back with
//! the `decode` functions here. A property holds at most four numbers, which is
//! why drag stops are limited to eight.
//!
//! ```zig
//! var card = try v.panel(.card, .{
//!     .opacity = .val(if (app.open) 1 else 0.4),
//!     .animate = .{ .curve = .{ .spring = .{ .response_ms = 300, .bounce = 0.1 } } },
//!     .exit = .{ .opacity = 0, .y = 12 },
//!     .animate_layout = .default,
//! });
//! ```
const std = @import("std");
const core = @import("../core/root.zig");
const props_mod = @import("props.zig");
const descriptor = @import("descriptor.zig");

/// Easing for tweens. Same names as `motion.easing.EasingKind`.
pub const Ease = enum(u8) {
    linear,
    in_quad,
    out_quad,
    in_out_quad,
    in_cubic,
    out_cubic,
    in_out_cubic,
    in_quart,
    out_quart,
    in_out_quart,
    in_expo,
    out_expo,
    in_out_expo,
    in_sine,
    out_sine,
    in_out_sine,
};

/// How a value travels to its new target.
pub const Curve = union(enum) {
    /// Physical motion that keeps its velocity when the target changes
    /// mid-flight. `response_ms` is how stiff it feels, not a deadline.
    spring: Spring,
    /// A fixed duration. Retargeted while moving, it continues with a curve
    /// that keeps the current velocity, then lands at the new target.
    tween: Tween,

    /// A spring: how fast it answers and how much it bounces.
    pub const Spring = struct {
        response_ms: f32 = 350,
        /// -1 < bounce < 1. Zero is critically damped.
        bounce: f32 = 0,
    };

    /// A fixed time and an easing.
    pub const Tween = struct {
        duration_ms: f32 = 200,
        ease: Ease = .out_cubic,
    };

    /// A spring that suits most things.
    pub const default: Curve = .{ .spring = .{} };
    pub const snappy: Curve = .{ .spring = .{ .response_ms = 220 } };
    pub const gentle: Curve = .{ .spring = .{ .response_ms = 550 } };
    pub const bouncy: Curve = .{ .spring = .{ .response_ms = 420, .bounce = 0.35 } };
    pub const quick: Curve = .{ .tween = .{ .duration_ms = 150 } };

    pub fn encode(self: Curve) [4]f32 {
        return switch (self) {
            .spring => |s| .{ 0, s.response_ms, s.bounce, 0 },
            .tween => |t| .{ 1, t.duration_ms, @floatFromInt(@backingInt(t.ease)), 0 },
        };
    }

    pub fn decode(raw: [4]f32) Curve {
        if (raw[0] == 1) return .{ .tween = .{ .duration_ms = @max(raw[1], 0), .ease = easeFrom(raw[2]) } };
        return .{ .spring = .{
            .response_ms = if (raw[1] > 0) raw[1] else 350,
            .bounce = std.math.clamp(raw[2], -0.95, 0.95),
        } };
    }
};

pub fn easeFrom(raw: f32) Ease {
    const max: f32 = @floatFromInt(@typeInfo(Ease).@"enum".field_names.len - 1);
    if (!(raw >= 0) or raw > max) return .out_cubic;
    return @fromBackingInt(@intCast(@as(u8, @intFromFloat(raw))));
}

/// Which visual properties follow their new value with a curve instead of
/// jumping. Colours cover background, text and border.
pub const Animate = struct {
    /// How values travel to their new place.
    curve: Curve = .default,
    /// Which properties follow. The rest change at once.
    opacity: bool = true,
    translate: bool = true,
    scale: bool = true,
    rotation: bool = true,
    color: bool = true,
    /// Width and height given in pixels. Layout runs every frame while they
    /// move, so siblings reflow with them.
    size: bool = false,

    pub const mask_opacity: u32 = 1 << 0;
    pub const mask_translate: u32 = 1 << 1;
    pub const mask_scale: u32 = 1 << 2;
    pub const mask_rotation: u32 = 1 << 3;
    pub const mask_color: u32 = 1 << 4;
    pub const mask_size: u32 = 1 << 5;

    pub fn mask(self: Animate) u32 {
        var m: u32 = 0;
        if (self.opacity) m |= mask_opacity;
        if (self.translate) m |= mask_translate;
        if (self.scale) m |= mask_scale;
        if (self.rotation) m |= mask_rotation;
        if (self.color) m |= mask_color;
        if (self.size) m |= mask_size;
        return m;
    }
};

/// Where a node goes when it is removed or hidden. Its last picture keeps
/// being drawn, moving and fading, until the time is up; it takes no input.
pub const Exit = struct {
    /// Where it ends: how much is still seen, how far it moved, and its
    /// scale.
    opacity: f32 = 0,
    x: f32 = 0,
    y: f32 = 0,
    scale: f32 = 1,
    /// How long it takes.
    duration_ms: f32 = 140,
    /// Wait this long before moving. See `staggered`.
    delay_ms: f32 = 0,
    /// Between each pose and the next, when there are `frames`.
    ease: Ease = .in_cubic,
    /// Poses to pass through on the way, at most four, in order of `at`.
    frames: []const Pose = &.{},

    /// The same exit, delayed by its place in a group. See `stagger`.
    pub fn staggered(self: Exit, index: usize, count: usize, how: Stagger) Exit {
        var out = self;
        out.delay_ms += stagger(index, count, how);
        return out;
    }
};

/// A pose on the way in or out, as an offset from where the node rests.
///
/// ```zig
/// // Overshoots before it settles.
/// .enter = .{ .y = 24, .duration_ms = 300, .frames = &.{.{ .at = 0.6, .y = -6, .scale = 1.04 }} },
/// ```
pub const Pose = struct {
    /// When, as a fraction of the duration.
    at: f32,
    opacity: f32 = 1,
    x: f32 = 0,
    y: f32 = 0,
    scale: f32 = 1,

    pub const max = 4;

    /// `at` in thousandths before the point, half the opacity after it.
    pub fn encode(self: Pose) [4]f32 {
        const at = @round(std.math.clamp(self.at, 0, 1) * 1000);
        return .{ at + std.math.clamp(self.opacity, 0, 1) * 0.5, self.x, self.y, self.scale };
    }

    pub fn decode(raw: [4]f32) Pose {
        const at = @floor(raw[0]);
        return .{ .at = at / 1000, .opacity = std.math.clamp((raw[0] - at) * 2, 0, 1), .x = raw[1], .y = raw[2], .scale = raw[3] };
    }
};

/// The pose at `u` (0 to 1) between `from` and `to`, each
/// `(opacity, x, y, scale)`, passing through `frames`. `ease` shapes every
/// stretch between two poses, as in CSS keyframes.
pub fn poseAt(from: [4]f32, to: [4]f32, frames: []const Pose, ease: Ease, u: f32) [4]f32 {
    var a = from;
    var a_at: f32 = 0;
    var b = to;
    var b_at: f32 = 1;
    for (frames) |f| {
        const pose = [4]f32{ f.opacity, f.x, f.y, f.scale };
        if (f.at > u) {
            b = pose;
            b_at = f.at;
            break;
        }
        a = pose;
        a_at = @max(f.at, a_at);
    }
    const t = if (b_at > a_at) easeEval(ease, std.math.clamp((u - a_at) / (b_at - a_at), 0, 1)) else 1;
    var out: [4]f32 = undefined;
    for (&out, a, b) |*o, x, y| o.* = x + (y - x) * t;
    return out;
}

pub const StaggerOrigin = enum(u8) { start, end, center };

/// How a group follows one another, for `stagger`.
pub const Stagger = struct {
    step_ms: f32 = 45,
    /// Caps the delay of the last item, so long lists do not wait long.
    max_total_ms: ?f32 = null,
    origin: StaggerOrigin = .start,
    ease: Ease = .linear,
};

/// Delay in milliseconds for item `index` of `count`: wave from the start,
/// the end or the centre. Pass it as `delay_ms` of an enter or an exit, or as
/// `at_ms` of a timeline step.
pub fn stagger(index: usize, count: usize, how: Stagger) f32 {
    if (count <= 1 or how.step_ms <= 0) return 0;
    const max_idx: f32 = @floatFromInt(count - 1);
    const fi: f32 = @floatFromInt(@min(index, count - 1));
    const pos: f32 = switch (how.origin) {
        .start => fi / max_idx,
        .end => (max_idx - fi) / max_idx,
        .center => @abs(fi - max_idx * 0.5) / (max_idx * 0.5),
    };
    const total = if (how.max_total_ms) |cap| @min(cap, how.step_ms * max_idx) else how.step_ms * max_idx;
    return total * easeEval(how.ease, std.math.clamp(pos, 0, 1));
}

/// Small easing table so `ui` needs nothing from `motion` to place a stagger.
pub fn easeEval(e: Ease, u: f32) f32 {
    const k = 1 - u;
    return switch (e) {
        .linear => u,
        .in_quad => u * u,
        .out_quad => 1 - k * k,
        .in_out_quad => if (u < 0.5) 2 * u * u else 1 - 2 * k * k,
        .in_cubic => u * u * u,
        .out_cubic => 1 - k * k * k,
        .in_out_cubic => if (u < 0.5) 4 * u * u * u else 1 - 4 * k * k * k,
        .in_quart => u * u * u * u,
        .out_quart => 1 - k * k * k * k,
        .in_out_quart => if (u < 0.5) 8 * u * u * u * u else 1 - 8 * k * k * k * k,
        .in_expo => if (u == 0) 0 else std.math.pow(f32, 2, 10 * (u - 1)),
        .out_expo => if (u == 1) 1 else 1 - std.math.pow(f32, 2, -10 * u),
        .in_out_expo => if (u == 0 or u == 1) u else if (u < 0.5) 0.5 * std.math.pow(f32, 2, 20 * u - 10) else 1 - 0.5 * std.math.pow(f32, 2, -20 * u + 10),
        .in_sine => 1 - @cos(u * std.math.pi * 0.5),
        .out_sine => @sin(u * std.math.pi * 0.5),
        .in_out_sine => -(@cos(std.math.pi * u) - 1) * 0.5,
    };
}

/// A value `Ui.animate` and timelines can move. Colours take a colour.
pub const Channel = enum(u8) {
    opacity,
    translate_x,
    translate_y,
    scale,
    rotation,
    /// Width and height given in pixels; layout follows every frame.
    width,
    height,
    background,
    foreground,
    border,

    pub fn isColor(self: Channel) bool {
        return self == .background or self == .foreground or self == .border;
    }
};

/// One point of a keyframe animation in a timeline step.
pub const Keyframe = struct {
    at_ms: f32,
    value: f32,
    /// How it travels from this point to the next.
    ease: Ease = .linear,
};

/// Which way something can be dragged.
pub const DragAxis = enum(u8) { x, y, both };

/// The node follows the pointer while it is dragged, and on release flies to
/// the stop its velocity points at. The offset is the node's own; the app
/// hears where it came to rest through `InteractiveActions.drag_settled`, and
/// every move through `onDragEvent`, with the release velocity.
pub const Drag = struct {
    /// Which way it can be dragged.
    axis: DragAxis = .y,
    /// Limits of the offset. Past them the node moves less and less (a
    /// rubber band), then springs back on release.
    min: ?f32 = null,
    max: ?f32 = null,
    /// Limits for the cross axis when `axis` is `.both`.
    cross_min: ?f32 = null,
    cross_max: ?f32 = null,
    /// How far past a limit it can be pulled, in pixels.
    rubber_band: f32 = 80,
    /// Offsets along the axis the node may come to rest at, at most eight.
    /// Empty: it rests wherever it is let go, within its limits. Arrow keys
    /// on the focused node step between them.
    stops: []const f32 = &.{},
    /// The stop it rests at. Changing it moves the node there.
    stop: ?u8 = null,
    /// How it travels to where it comes to rest.
    curve: Curve = .{ .spring = .{ .response_ms = 380, .bounce = 0.08 } },
    /// How quickly a fling slows down, per second, when choosing a stop.
    decay_per_s: f32 = 5.5,

    pub const max_stops = 8;
};

/// What a loop moves.
pub const LoopChannel = enum(u8) { opacity, translate_x, translate_y, scale, rotation };
/// The shape of a loop.
pub const Wave = enum(u8) { saw, triangle, sine };

/// A value that keeps moving between `from` and `to` while the node is shown,
/// on a clock that stops while the window is hidden and under reduced motion.
pub const Loop = struct {
    /// What moves.
    channel: LoopChannel = .rotation,
    /// The two ends of the movement. Pixels, radians or a factor, as the
    /// channel has it.
    from: f32 = 0,
    to: f32 = std.math.tau,
    /// How long one round takes.
    period_ms: f32 = 1000,
    /// Jump back to the start (`saw`), or go there and back (`triangle`, or
    /// softer, `sine`).
    wave: Wave = .saw,
    /// Where in the cycle it starts, 0 to 1; staggers loops of siblings.
    offset: f32 = 0,
};

/// Which stretch of scrolling a `ScrollLink` covers.
pub const ScrollRange = enum(u8) {
    /// From the node's first edge entering the view to its last leaving it.
    cover,
    /// While the node comes in, until all of it is in view.
    entry,
    /// While the node goes out past the start of the view.
    exit,
    /// From `start` to `end` points scrolled, wherever the node is.
    offset,
};

/// A value that follows scrolling rather than time: the node's place in the
/// nearest scroll area around it moves `channel` from `from` to `to`. For
/// parallax, reveals and headers that shrink. It adds to (or multiplies, for
/// opacity and scale) the node's own value.
pub const ScrollLink = struct {
    /// What changes.
    channel: LoopChannel = .translate_y,
    /// The value at the start of the range.
    from: f32 = 0,
    /// The value at the end of the range.
    to: f32 = 0,
    /// The part of the scrolling it goes along with.
    range: ScrollRange = .cover,
    /// For `range = .offset`, in points scrolled.
    start: f32 = 0,
    end: f32 = 100,
    /// How the value runs between the two.
    ease: Ease = .linear,
    /// Follow sideways scrolling.
    horizontal: bool = false,
    /// Left out under reduced motion. Turn off when the app does not work
    /// without it.
    decorative: bool = true,

    /// How far through the range the node is: `pos` and `len` are its place
    /// and length in the scrolled content, `view` the length of the view.
    pub fn progress(self: ScrollLink, pos: f32, len: f32, view: f32, scrolled: f32) f32 {
        const a: f32, const b: f32 = switch (self.range) {
            .cover => .{ pos - view, pos + len },
            .entry => .{ pos - view, pos + len - view },
            .exit => .{ pos, pos + len },
            .offset => .{ self.start, self.end },
        };
        if (!(@abs(b - a) > 0)) return if (scrolled >= a) 1 else 0;
        return std.math.clamp((scrolled - a) / (b - a), 0, 1);
    }

    pub fn valueAt(self: ScrollLink, p: f32) f32 {
        return self.from + (self.to - self.from) * easeEval(self.ease, p);
    }
};

/// Where scrolling comes to rest.
pub const ScrollSnap = union(enum) {
    none,
    /// Rest on multiples of this many points.
    interval: f32,
    /// Rest with a child's leading edge at the start of the view.
    children,
};

/// Touchpad and touch scrolling with momentum, a rubber band past the ends
/// and resting points. A wheel with notches is not affected.
pub const ScrollMotion = struct {
    /// Keep going after a flick.
    momentum: bool = true,
    /// How fast a fling slows down, per second.
    friction: f32 = 4.5,
    /// Pull past the ends, and spring back.
    overscroll: bool = true,
    /// How far past an end it can be pulled, in pixels.
    rubber_band: f32 = 120,
    /// Where scrolling comes to rest.
    snap: ScrollSnap = .none,
};

/// A burst or a stream of small dots, drawn in one batch.
pub const Particles = struct {
    width: props_mod.Length = .fill,
    height: props_mod.Length = .fill,
    /// Dots per second; 0 for bursts only.
    rate: f32 = 30,
    /// Dots emitted once, when the node first shows.
    burst: u16 = 0,
    /// The most dots at one time.
    max: u16 = 128,
    /// The same seed gives the same dots.
    seed: u32 = 1,
    /// How long a dot lives, between these two.
    lifetime_ms: [2]f32 = .{ 400, 1000 },
    /// Pixels per second at the start, between these two.
    speed: [2]f32 = .{ 40, 140 },
    /// Direction in degrees, 0 is to the right, 90 is down.
    angle_deg: [2]f32 = .{ 0, 360 },
    /// Pull downwards, in pixels per second squared. Negative rises.
    gravity: f32 = 200,
    /// How fast dots slow down. 0 keeps their speed.
    drag: f32 = 0.5,
    /// Where dots start, as a fraction of the node's box.
    origin: [2]f32 = .{ 0.5, 0.5 },
    /// Diameter at the start and at the end of a dot's life.
    size: [2]f32 = .{ 6, 1 },
    /// Colour at the start and at the end of a dot's life.
    color_start: core.color.Rgba = core.color.Rgba.white,
    color_end: core.color.Rgba = core.color.Rgba.transparent,
};

// ---- staging ----

fn nanOr(v: ?f32) f32 {
    return v orelse std.math.nan(f32);
}

pub fn orNull(v: f32) ?f32 {
    return if (std.math.isNan(v)) null else v;
}

fn add(staged: *descriptor.StagedTree, idx: u32, tag: props_mod.PropTag, value: props_mod.PropValue) !void {
    try staged.addProp(idx, .{ .tag = tag, .value = value });
}

pub fn stageAnimate(staged: *descriptor.StagedTree, idx: u32, a: Animate) !void {
    try add(staged, idx, .animate, .{ .f32x4 = a.curve.encode() });
    try add(staged, idx, .animate_channels, .{ .u32_val = a.mask() });
}

pub fn stageExit(staged: *descriptor.StagedTree, idx: u32, e: Exit) !void {
    try add(staged, idx, .exit_to, .{ .f32x4 = .{ e.opacity, e.x, e.y, e.scale } });
    try add(staged, idx, .exit_timing, .{ .f32x4 = .{ e.duration_ms, e.delay_ms, @floatFromInt(@backingInt(e.ease)), 0 } });
    try stageFrames(staged, idx, .exit_frame_0, e.frames);
}

/// Stage up to `Pose.max` poses as the tags from `first` on.
pub fn stageFrames(staged: *descriptor.StagedTree, idx: u32, first: props_mod.PropTag, frames: []const Pose) !void {
    if (frames.len > Pose.max) return error.CapacityExceeded;
    for (frames, 0..) |f, i| {
        try add(staged, idx, @fromBackingInt(@intCast(@backingInt(first) + @as(@typeInfo(props_mod.PropTag).@"enum".tag_type, @intCast(i)))), .{ .f32x4 = f.encode() });
    }
}

pub fn stageScrollLink(staged: *descriptor.StagedTree, idx: u32, l: ScrollLink) !void {
    const flags: f32 = @floatFromInt(@as(u8, @intFromBool(l.horizontal)) + @as(u8, 2) * @intFromBool(l.decorative));
    try add(staged, idx, .scroll_link_a, .{ .f32x4 = .{ @floatFromInt(@backingInt(l.channel)), l.from, l.to, @floatFromInt(@backingInt(l.range)) } });
    try add(staged, idx, .scroll_link_b, .{ .f32x4 = .{ l.start, l.end, @floatFromInt(@backingInt(l.ease)), flags } });
}

pub fn decodeScrollLink(a: [4]f32, b: [4]f32) ScrollLink {
    const flags: u8 = @intFromFloat(std.math.clamp(b[3], 0, 3));
    return .{
        .channel = @fromBackingInt(@intCast(@as(u8, @intFromFloat(std.math.clamp(a[0], 0, 4))))),
        .from = a[1],
        .to = a[2],
        .range = @fromBackingInt(@intCast(@as(u8, @intFromFloat(std.math.clamp(a[3], 0, 3))))),
        .start = b[0],
        .end = b[1],
        .ease = easeFrom(b[2]),
        .horizontal = flags & 1 != 0,
        .decorative = flags & 2 != 0,
    };
}

pub fn stageEnterDelay(staged: *descriptor.StagedTree, idx: u32, delay_ms: f32) !void {
    if (delay_ms > 0) try add(staged, idx, .enter_delay, .{ .f32_val = delay_ms });
}

pub fn stageLayout(staged: *descriptor.StagedTree, idx: u32, c: Curve) !void {
    try add(staged, idx, .animate_layout, .{ .f32x4 = c.encode() });
}

/// A stable number for a shared-element key.
pub fn transitionKeyHash(key: []const u8) i64 {
    return @bitCast(std.hash.Wyhash.hash(0x7a65_7230, key));
}

pub fn stageTransitionKey(staged: *descriptor.StagedTree, idx: u32, key: []const u8) !void {
    try add(staged, idx, .transition_key, .{ .int_val = transitionKeyHash(key) });
}

pub fn stageDrag(staged: *descriptor.StagedTree, idx: u32, d: Drag) !void {
    if (d.stops.len > Drag.max_stops) return error.TooManyDragStops;
    const stop: f32 = if (d.stop) |s| @floatFromInt(s) else -1;
    try add(staged, idx, .drag_axis, .{ .f32x4 = .{ @floatFromInt(@backingInt(d.axis)), d.rubber_band, d.decay_per_s, stop } });
    try add(staged, idx, .drag_bounds, .{ .f32x4 = .{ nanOr(d.min), nanOr(d.max), nanOr(d.cross_min), nanOr(d.cross_max) } });
    if (d.stops.len > 0) {
        var raw: [8]f32 = @splat(std.math.nan(f32));
        @memcpy(raw[0..d.stops.len], d.stops);
        try add(staged, idx, .drag_stops_a, .{ .f32x4 = raw[0..4].* });
        if (d.stops.len > 4) try add(staged, idx, .drag_stops_b, .{ .f32x4 = raw[4..8].* });
    }
    try add(staged, idx, .drag_curve, .{ .f32x4 = d.curve.encode() });
}

pub fn stageLoop(staged: *descriptor.StagedTree, idx: u32, l: Loop) !void {
    try add(staged, idx, .loop_a, .{ .f32x4 = .{ @floatFromInt(@backingInt(l.channel)), l.from, l.to, @max(l.period_ms, 1) } });
    try add(staged, idx, .loop_b, .{ .f32x4 = .{ @floatFromInt(@backingInt(l.wave)), l.offset, 0, 0 } });
}

pub fn stageScrollMotion(staged: *descriptor.StagedTree, idx: u32, s: ScrollMotion) !void {
    var flags: f32 = 0;
    if (s.momentum) flags += 1;
    if (s.overscroll) flags += 2;
    const snap_kind: f32, const interval: f32 = switch (s.snap) {
        .none => .{ 0, 0 },
        .interval => |i| .{ 1, @max(i, 1) },
        .children => .{ 2, 0 },
    };
    try add(staged, idx, .scroll_motion, .{ .f32x4 = .{ flags + snap_kind * 4, @max(s.friction, 0.1), s.rubber_band, interval } });
}

pub fn stageParticles(staged: *descriptor.StagedTree, idx: u32, p: Particles) !void {
    try add(staged, idx, .particles_a, .{ .f32x4 = .{ p.rate, @floatFromInt(p.burst), @floatFromInt(@max(p.max, 1)), @floatFromInt(p.seed) } });
    try add(staged, idx, .particles_b, .{ .f32x4 = .{ p.lifetime_ms[0], p.lifetime_ms[1], p.speed[0], p.speed[1] } });
    try add(staged, idx, .particles_c, .{ .f32x4 = .{ p.angle_deg[0], p.angle_deg[1], p.gravity, p.drag } });
    try add(staged, idx, .particles_d, .{ .f32x4 = .{ p.origin[0], p.origin[1], p.size[0], p.size[1] } });
    try add(staged, idx, .particles_color_a, .{ .color = p.color_start });
    try add(staged, idx, .particles_color_b, .{ .color = p.color_end });
}

/// The motion options shared by containers, labels and buttons.
pub fn stageCommon(staged: *descriptor.StagedTree, idx: u32, opts: anytype) !void {
    const T = @TypeOf(opts);
    if (@hasField(T, "animate")) if (opts.animate) |a| try stageAnimate(staged, idx, a);
    if (@hasField(T, "exit")) if (opts.exit) |e| try stageExit(staged, idx, e);
    if (@hasField(T, "animate_layout")) if (opts.animate_layout) |c| try stageLayout(staged, idx, c);
    if (@hasField(T, "transition_key")) if (opts.transition_key) |k| try stageTransitionKey(staged, idx, k);
    if (@hasField(T, "drag")) if (opts.drag) |d| try stageDrag(staged, idx, d);
    if (@hasField(T, "loop")) if (opts.loop) |l| try stageLoop(staged, idx, l);
    if (@hasField(T, "scroll_link")) if (opts.scroll_link) |l| try stageScrollLink(staged, idx, l);
    if (@hasField(T, "scroll_motion")) if (opts.scroll_motion) |s| try stageScrollMotion(staged, idx, s);
}

// ---- decoding, for the runtime ----

pub const DecodedExit = struct {
    to: [4]f32,
    duration_ms: f32,
    delay_ms: f32,
    ease: Ease,
    frames: [Pose.max]Pose = undefined,
    frame_count: u8 = 0,
};

/// The poses among `raw` that were staged, in order.
pub fn decodeFrames(raw: *const [Pose.max]?[4]f32, out: *[Pose.max]Pose) u8 {
    var n: u8 = 0;
    for (raw) |r| if (r) |v| {
        out[n] = .decode(v);
        n += 1;
    };
    return n;
}

pub fn decodeExit(to: [4]f32, timing: [4]f32) DecodedExit {
    return .{ .to = to, .duration_ms = @max(timing[0], 0), .delay_ms = @max(timing[1], 0), .ease = easeFrom(timing[2]) };
}

pub const DecodedDrag = struct {
    axis: DragAxis,
    rubber_band: f32,
    decay_per_s: f32,
    stop: ?u8,
    min: ?f32,
    max: ?f32,
    cross_min: ?f32,
    cross_max: ?f32,
    stops: [8]f32,
    stop_count: u8,
    curve: Curve,
};

pub fn decodeDrag(axis: [4]f32, bounds: [4]f32, stops_a: ?[4]f32, stops_b: ?[4]f32, curve: ?[4]f32) DecodedDrag {
    var out: DecodedDrag = .{
        .axis = switch (@as(u8, @intFromFloat(std.math.clamp(axis[0], 0, 2)))) {
            0 => .x,
            1 => .y,
            else => .both,
        },
        .rubber_band = @max(axis[1], 0),
        .decay_per_s = if (axis[2] > 0) axis[2] else 5.5,
        .stop = if (axis[3] >= 0) @intFromFloat(axis[3]) else null,
        .min = orNull(bounds[0]),
        .max = orNull(bounds[1]),
        .cross_min = orNull(bounds[2]),
        .cross_max = orNull(bounds[3]),
        .stops = @splat(0),
        .stop_count = 0,
        .curve = if (curve) |c| Curve.decode(c) else (Drag{}).curve,
    };
    for ([_]?[4]f32{ stops_a, stops_b }) |maybe| if (maybe) |four| for (four) |s| if (!std.math.isNan(s)) {
        out.stops[out.stop_count] = s;
        out.stop_count += 1;
    };
    return out;
}

pub const DecodedScroll = struct {
    momentum: bool,
    overscroll: bool,
    friction: f32,
    rubber_band: f32,
    snap: ScrollSnap,
};

pub fn decodeScrollMotion(raw: [4]f32) DecodedScroll {
    const bits: u32 = @intFromFloat(std.math.clamp(raw[0], 0, 15));
    return .{
        .momentum = bits & 1 != 0,
        .overscroll = bits & 2 != 0,
        .friction = @max(raw[1], 0.1),
        .rubber_band = @max(raw[2], 0),
        .snap = switch (bits >> 2) {
            1 => .{ .interval = @max(raw[3], 1) },
            2 => .children,
            else => .none,
        },
    };
}

test "poses survive staging, and a path passes through each of them" {
    const p: Pose = .{ .at = 0.6, .opacity = 0.75, .x = -3, .y = 8, .scale = 1.1 };
    const q = Pose.decode(p.encode());
    try std.testing.expectApproxEqAbs(p.at, q.at, 1e-3);
    try std.testing.expectApproxEqAbs(p.opacity, q.opacity, 1e-3);
    try std.testing.expectEqual(p.y, q.y);
    const full = Pose.decode((Pose{ .at = 1 }).encode());
    try std.testing.expectEqual(@as(f32, 1), full.at);
    try std.testing.expectEqual(@as(f32, 1), full.opacity);

    const from = [4]f32{ 0, 0, 24, 1 };
    const rest = [4]f32{ 1, 0, 0, 1 };
    const frames = [_]Pose{ .{ .at = 0.5, .y = -6 }, .{ .at = 0.75, .y = 2 } };
    try std.testing.expectEqual(from, poseAt(from, rest, &frames, .linear, 0));
    try std.testing.expectEqual(@as(f32, 9), poseAt(from, rest, &frames, .linear, 0.25)[2]);
    try std.testing.expectEqual(@as(f32, -6), poseAt(from, rest, &frames, .linear, 0.5)[2]);
    try std.testing.expectEqual(@as(f32, 2), poseAt(from, rest, &frames, .linear, 0.75)[2]);
    try std.testing.expectEqual(rest, poseAt(from, rest, &frames, .linear, 1));
    // Without poses it is one eased stretch.
    try std.testing.expectEqual(@as(f32, 12), poseAt(from, rest, &.{}, .linear, 0.5)[2]);
}

test "a scroll link covers its range and survives staging" {
    const l: ScrollLink = .{ .channel = .opacity, .from = 0, .to = 1, .range = .entry, .ease = .out_quad, .horizontal = true, .decorative = false };
    const d = decodeScrollLink(.{ 0, l.from, l.to, 1 }, .{ l.start, l.end, @floatFromInt(@backingInt(l.ease)), 1 });
    try std.testing.expectEqual(l, d);
    // A 50 long node at 300 in a view 200 long comes in from 100 to 150.
    try std.testing.expectEqual(@as(f32, 0), l.progress(300, 50, 200, 100));
    try std.testing.expectEqual(@as(f32, 0.5), l.progress(300, 50, 200, 125));
    try std.testing.expectEqual(@as(f32, 1), l.progress(300, 50, 200, 400));
    const cover: ScrollLink = .{};
    try std.testing.expectEqual(@as(f32, 0.5), cover.progress(300, 50, 200, 225));
    const by: ScrollLink = .{ .range = .offset, .start = 10, .end = 10 };
    try std.testing.expectEqual(@as(f32, 1), by.progress(0, 0, 0, 10));
}

test "curves, drags and scroll options survive staging as numbers" {
    const c: Curve = .{ .tween = .{ .duration_ms = 320, .ease = .in_out_sine } };
    try std.testing.expectEqual(c, Curve.decode(c.encode()));
    const s: Curve = .{ .spring = .{ .response_ms = 410, .bounce = 0.2 } };
    try std.testing.expectEqual(s, Curve.decode(s.encode()));

    var staged = descriptor.StagedTree.init(std.testing.allocator);
    defer staged.deinit();
    try staged.begin(1);
    const idx = try staged.appendNode(0, @import("ids.zig").Key.name("sheet"), .panel, .none);
    try stageDrag(&staged, idx, .{ .axis = .y, .min = 0, .max = 400, .stops = &.{ 0, 120, 240, 400, 410 }, .stop = 2 });
    try stageScrollMotion(&staged, idx, .{ .snap = .{ .interval = 48 }, .overscroll = false });
    staged.end();
    var raw: [6]?[4]f32 = @splat(null);
    for (staged.propsOf(idx)) |p| switch (p.tag) {
        .drag_axis => raw[0] = p.value.f32x4,
        .drag_bounds => raw[1] = p.value.f32x4,
        .drag_stops_a => raw[2] = p.value.f32x4,
        .drag_stops_b => raw[3] = p.value.f32x4,
        .drag_curve => raw[4] = p.value.f32x4,
        .scroll_motion => raw[5] = p.value.f32x4,
        else => {},
    };
    const d = decodeDrag(raw[0].?, raw[1].?, raw[2], raw[3], raw[4]);
    try std.testing.expectEqual(DragAxis.y, d.axis);
    try std.testing.expectEqual(@as(u8, 5), d.stop_count);
    try std.testing.expectEqual(@as(f32, 410), d.stops[4]);
    try std.testing.expectEqual(@as(?u8, 2), d.stop);
    try std.testing.expectEqual(@as(?f32, 400), d.max);
    try std.testing.expect(d.cross_min == null);
    const sm = decodeScrollMotion(raw[5].?);
    try std.testing.expect(sm.momentum and !sm.overscroll);
    try std.testing.expectEqual(@as(f32, 48), sm.snap.interval);
}

test "stagger waves from the start, the end and the centre" {
    try std.testing.expectEqual(@as(f32, 0), stagger(0, 5, .{ .step_ms = 50 }));
    try std.testing.expectApproxEqAbs(@as(f32, 200), stagger(4, 5, .{ .step_ms = 50 }), 1e-4);
    try std.testing.expectApproxEqAbs(@as(f32, 200), stagger(0, 5, .{ .step_ms = 50, .origin = .end }), 1e-4);
    try std.testing.expectEqual(@as(f32, 0), stagger(2, 5, .{ .step_ms = 50, .origin = .center }));
    try std.testing.expectApproxEqAbs(@as(f32, 120), stagger(9, 10, .{ .step_ms = 50, .max_total_ms = 120 }), 1e-4);
    const e = (Exit{}).staggered(3, 4, .{ .step_ms = 10 });
    try std.testing.expectApproxEqAbs(@as(f32, 30), e.delay_ms, 1e-4);
}
