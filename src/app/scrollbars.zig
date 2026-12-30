//! Scroll bars: where they are, how they look, and how the pointer and the
//! keyboard work them (PLAN D.3, spec/09).
//!
//! The bars are painted as part of their scroll area (no nodes of their own),
//! so painting and the pointer share `geometry`, in the area's own coordinates.
//! A bar is thin until the pointer comes near it or drags it, then wider.
//! With `auto_hide` it shows while the area scrolls or is pointed at, and fades
//! out after a short rest.
const std = @import("std");
const core = @import("../core/root.zig");
const ui = @import("../ui/root.zig");
const scene = @import("../scene/root.zig");

const MountId = ui.ids.MountId;
const Rect = core.geometry.Rect;
const LinearPremul = scene.color_space.LinearPremul;

pub const Axis = enum(u1) {
    x,
    y,

    pub fn index(self: Axis) usize {
        return @intFromEnum(self);
    }
};

/// How a scroll area shows its bars. Set with `ContainerOptions.scrollbars`.
pub const Mode = ui.props.ScrollbarMode;

pub fn modeOf(tree: *const ui.MountTree, mount: MountId) Mode {
    const v = tree.propOf(mount, .scrollbars) orelse return .always;
    return Mode.fromBits(v.u32_val);
}

/// Thickness of a resting bar and of one the pointer is near.
pub const thin: f32 = 4;
pub const wide: f32 = 8;
/// Gap between a bar and the edge of its area.
const edge: f32 = 3;
/// How close to the edge the pointer has to be to reach a bar.
pub const reach: f32 = 12;
const min_thumb: f32 = 24;
/// After this long without scrolling or pointing, an auto-hiding bar fades.
pub const rest_ns: i64 = 800 * std.time.ns_per_ms;
pub const fade_ns: i64 = 250 * std.time.ns_per_ms;

pub const Geometry = struct {
    track: Rect,
    thumb: Rect,
    /// How far the thumb can travel along the track.
    travel: f32,
    /// The scroll offset at the far end.
    max: f32,

    /// The offset that puts the thumb's leading edge at `along` (a
    /// position on the track's axis, in the area's coordinates).
    pub fn offsetForThumbAt(self: Geometry, axis: Axis, along: f32) f32 {
        if (self.travel <= 0) return 0;
        const start = if (axis == .y) self.track.origin.y else self.track.origin.x;
        return std.math.clamp((along - start) / self.travel, 0, 1) * self.max;
    }

    pub fn thumbStart(self: Geometry, axis: Axis) f32 {
        return if (axis == .y) self.thumb.origin.y else self.thumb.origin.x;
    }

    pub fn thumbLength(self: Geometry, axis: Axis) f32 {
        return if (axis == .y) self.thumb.size.height else self.thumb.size.width;
    }
};

/// The bar of one axis of an area `view` large that scrolls up to `max` and
/// is at `offset`, in the area's coordinates. Null when there is nothing to
/// scroll on that axis or the area is too small to hold a bar.
pub fn geometry(view: core.geometry.Size, max: f32, offset: f32, axis: Axis, thickness: f32, other_bar: bool) ?Geometry {
    if (max <= 0) return null;
    // Room left at the end so the two bars of a two-way area do not cross.
    const corner: f32 = if (other_bar) reach else 0;
    const len = if (axis == .y) view.height else view.width;
    if (len <= 8) return null;
    const track_len = @max(0, len - 4 - corner);
    const total = len + max;
    const thumb_len = @min(track_len, @max(min_thumb, track_len * (len / total)));
    const travel = @max(0, track_len - thumb_len);
    const at = 2 + std.math.clamp(offset / max, 0, 1) * travel;
    const cross = (if (axis == .y) view.width else view.height) - edge - thickness;
    return switch (axis) {
        .y => .{
            .track = .init(@max(0, cross), 2, thickness, track_len),
            .thumb = .init(@max(0, cross), at, thickness, thumb_len),
            .travel = travel,
            .max = max,
        },
        .x => .{
            .track = .init(2, @max(0, cross), track_len, thickness),
            .thumb = .init(at, @max(0, cross), thumb_len, thickness),
            .travel = travel,
            .max = max,
        },
    };
}

/// The strip along an edge where the pointer reaches the bar of `axis`.
pub fn reachZone(view: core.geometry.Size, axis: Axis) Rect {
    return switch (axis) {
        .y => .init(@max(0, view.width - reach), 0, reach, view.height),
        .x => .init(0, @max(0, view.height - reach), view.width, reach),
    };
}

/// What the pointer and time make of one area's bars when painting.
pub const Look = struct {
    /// The axis the pointer is near or dragging, drawn wide.
    wide_axis: ?Axis = null,
    /// 0 is invisible, 1 fully shown.
    alpha: f32 = 1,
    /// The thumb is being dragged, drawn a little stronger.
    dragging: bool = false,
};

fn scaled(c: LinearPremul, f: f32) LinearPremul {
    return c.scaleAlpha(f);
}

/// Paint the bars of a scroll area, `tx` being the area's own transform.
pub fn paint(
    snap: *scene.snapshot.SceneSnapshot,
    tx: scene.ids.TransformId,
    clip: scene.ids.ClipId,
    eff: scene.ids.EffectId,
    mount: MountId,
    view: core.geometry.Size,
    max_y: f32,
    offset_y: f32,
    max_x: f32,
    offset_x: f32,
    look: Look,
    track_col: LinearPremul,
    thumb_col: LinearPremul,
) !void {
    if (look.alpha <= 0.001) return;
    const both = max_y > 0 and max_x > 0;
    for ([_]Axis{ .y, .x }) |axis| {
        const is_wide = look.wide_axis == axis;
        const t = if (is_wide) wide else thin;
        const g = geometry(view, if (axis == .y) max_y else max_x, if (axis == .y) offset_y else offset_x, axis, t, both) orelse continue;
        const r = t / 2;
        try snap.paint.emitRoundedRect(tx, clip, eff, .{
            .rect = .init(g.track.origin.x, g.track.origin.y, g.track.size.width, g.track.size.height),
            .radii = scene.geometry.CornerRadii.uniform(r),
        }, scaled(track_col, look.alpha), mount);
        const strength: f32 = if (is_wide and look.dragging) 1.0 else if (is_wide) 0.95 else 0.9;
        try snap.paint.emitRoundedRect(tx, clip, eff, .{
            .rect = .init(g.thumb.origin.x, g.thumb.origin.y, g.thumb.size.width, g.thumb.size.height),
            .radii = scene.geometry.CornerRadii.uniform(r),
        }, scaled(thumb_col, look.alpha * strength / 0.9), mount);
    }
}

/// How far a key moves a scroll area: a line, a page (most of the view, so
/// a line of context stays), or to an end. Null for keys that do not scroll.
pub fn keyDelta(code: ui.input_router.KeyCode, shift: bool, view_len: f32, offset: f32, max: f32, axis: Axis) ?f32 {
    const line: f32 = 40;
    const page = @max(line, view_len * 0.9);
    return switch (axis) {
        .y => switch (code) {
            .arrow_down => line,
            .arrow_up => -line,
            .page_down => page,
            .page_up => -page,
            .space => if (shift) -page else page,
            .home => -offset,
            .end => max - offset,
            else => null,
        },
        .x => switch (code) {
            .arrow_right => line,
            .arrow_left => -line,
            else => null,
        },
    };
}

test "a bar's thumb spans the track in proportion to the view" {
    const g = geometry(.init(200, 100), 100, 50, .y, thin, false).?;
    // Track 96 long; thumb 96 * 100 / 200 = 48; travel 48; half way = 2 + 24.
    try std.testing.expectApproxEqAbs(@as(f32, 96), g.track.size.height, 0.01);
    try std.testing.expectApproxEqAbs(@as(f32, 48), g.thumb.size.height, 0.01);
    try std.testing.expectApproxEqAbs(@as(f32, 26), g.thumb.origin.y, 0.01);
    try std.testing.expectApproxEqAbs(@as(f32, 193), g.track.origin.x, 0.01);
    try std.testing.expectApproxEqAbs(@as(f32, 50), g.offsetForThumbAt(.y, 26), 0.01);
    try std.testing.expectApproxEqAbs(@as(f32, 100), g.offsetForThumbAt(.y, 500), 0.01);
    try std.testing.expect(geometry(.init(200, 100), 0, 0, .y, thin, false) == null);

    // A long document still leaves a thumb that can be caught.
    const long = geometry(.init(200, 100), 100_000, 0, .y, wide, true).?;
    try std.testing.expectEqual(@as(f32, 24), long.thumb.size.height);
    try std.testing.expectApproxEqAbs(@as(f32, 200 - 3 - 8), long.track.origin.x, 0.01);
}

test "keys move a scroll area by a line, a page or to an end" {
    try std.testing.expectEqual(@as(f32, 40), keyDelta(.arrow_down, false, 300, 0, 900, .y).?);
    try std.testing.expectEqual(@as(f32, 270), keyDelta(.page_down, false, 300, 0, 900, .y).?);
    try std.testing.expectEqual(@as(f32, -270), keyDelta(.space, true, 300, 400, 900, .y).?);
    try std.testing.expectEqual(@as(f32, 500), keyDelta(.end, false, 300, 400, 900, .y).?);
    try std.testing.expectEqual(@as(f32, -40), keyDelta(.arrow_left, false, 300, 400, 900, .x).?);
    try std.testing.expect(keyDelta(.arrow_down, false, 300, 0, 900, .x) == null);
}
