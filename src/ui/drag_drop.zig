//! Dragging items inside a window: the pointer's slop before a drag starts,
//! which zone and place it would land in, how fast to scroll near an edge,
//! and cancelling with Escape (spec/50-behavior.md). `src/app/widget_host.zig`
//! drives it for `View.dropZone`; it holds no tree and can be tested alone.
const std = @import("std");
const core = @import("../core/root.zig");
const ids = @import("ids.zig");

/// Which way the items of a zone run.
pub const Axis = enum(u8) { vertical, horizontal };

pub const Phase = enum(u8) {
    idle,
    pending,
    dragging,
};

pub const DropPlacement = enum(u8) {
    before,
    inside,
    after,
};

pub const DropTarget = struct {
    mount: ids.MountId,
    index: usize,
    placement: DropPlacement,
    accepts_type: u32,
};

pub const DragPayload = struct {
    type_id: u32,
    source_mount: ids.MountId,
    source_index: usize,
    user_id: u64 = 0,
};

pub const DropZone = struct {
    mount: ids.MountId,
    bounds: core.geometry.Rect,
    accepts_type: u32,
    index: usize,
    allow_inside: bool = false,
    /// Placement is by the half of `bounds` the pointer is in along this.
    axis: Axis = .vertical,
};

pub const DragOutcome = union(enum) {
    none,
    started,
    moved: struct { target: ?DropTarget, autoscroll_dy: f32 },
    dropped: struct { payload: DragPayload, target: DropTarget },
    cancelled: DragPayload,
};

pub const DragController = struct {
    phase: Phase = .idle,
    slop_px: f32 = 5.0,
    autoscroll_margin_px: f32 = 36.0,
    autoscroll_max_speed: f32 = 640.0,
    pointer_id: u32 = 0,
    start_pos: core.geometry.Point = core.geometry.Point.zero,
    current_pos: core.geometry.Point = core.geometry.Point.zero,
    grab_offset: core.geometry.Point = core.geometry.Point.zero,
    payload: ?DragPayload = null,
    active_target: ?DropTarget = null,

    pub fn isDragging(self: *const DragController) bool {
        return self.phase == .dragging;
    }

    pub fn isActive(self: *const DragController) bool {
        return self.phase != .idle;
    }

    pub fn beginPress(
        self: *DragController,
        pointer_id: u32,
        pos: core.geometry.Point,
        item_origin: core.geometry.Point,
        payload: DragPayload,
    ) void {
        self.phase = .pending;
        self.pointer_id = pointer_id;
        self.start_pos = pos;
        self.current_pos = pos;
        self.grab_offset = core.geometry.Point.init(pos.x - item_origin.x, pos.y - item_origin.y);
        self.payload = payload;
        self.active_target = null;
    }

    pub fn previewOrigin(self: *const DragController) core.geometry.Point {
        return core.geometry.Point.init(
            self.current_pos.x - self.grab_offset.x,
            self.current_pos.y - self.grab_offset.y,
        );
    }

    fn computeAutoscroll(self: *const DragController, viewport: core.geometry.Rect) f32 {
        const m = self.autoscroll_margin_px;
        if (m <= 0) return 0;
        const y = self.current_pos.y;
        const top_dist = y - viewport.origin.y;
        const bot_dist = (viewport.origin.y + viewport.size.height) - y;
        if (top_dist < m) {
            const t = std.math.clamp(1.0 - top_dist / m, 0.0, 1.0);
            return -t * t * self.autoscroll_max_speed;
        }
        if (bot_dist < m) {
            const t = std.math.clamp(1.0 - bot_dist / m, 0.0, 1.0);
            return t * t * self.autoscroll_max_speed;
        }
        return 0;
    }

    fn resolveTarget(
        self: *const DragController,
        zones: []const DropZone,
    ) ?DropTarget {
        const p = self.payload orelse return null;
        for (zones) |z| {
            if (z.accepts_type != 0 and z.accepts_type != p.type_id) continue;
            if (!z.bounds.contains(self.current_pos)) continue;
            const rel = switch (z.axis) {
                .vertical => (self.current_pos.y - z.bounds.origin.y) / @max(z.bounds.size.height, 1.0),
                .horizontal => (self.current_pos.x - z.bounds.origin.x) / @max(z.bounds.size.width, 1.0),
            };
            const placement: DropPlacement = if (z.allow_inside and rel > 0.25 and rel < 0.75)
                .inside
            else if (rel < 0.5)
                .before
            else
                .after;
            const idx = if (placement == .after) z.index + 1 else z.index;
            return .{
                .mount = z.mount,
                .index = idx,
                .placement = placement,
                .accepts_type = z.accepts_type,
            };
        }
        return null;
    }

    pub fn updateMove(
        self: *DragController,
        pointer_id: u32,
        pos: core.geometry.Point,
        viewport: core.geometry.Rect,
        zones: []const DropZone,
    ) DragOutcome {
        if (self.phase == .idle or pointer_id != self.pointer_id) return .none;
        self.current_pos = pos;
        if (self.phase == .pending) {
            const dx = pos.x - self.start_pos.x;
            const dy = pos.y - self.start_pos.y;
            if (dx * dx + dy * dy < self.slop_px * self.slop_px) return .none;
            self.phase = .dragging;
            self.active_target = self.resolveTarget(zones);
            return .started;
        }
        self.active_target = self.resolveTarget(zones);
        return .{ .moved = .{
            .target = self.active_target,
            .autoscroll_dy = self.computeAutoscroll(viewport),
        } };
    }

    pub fn release(self: *DragController, pointer_id: u32) DragOutcome {
        if (self.phase == .idle or pointer_id != self.pointer_id) return .none;
        const p = self.payload;
        const t = self.active_target;
        const was_dragging = self.phase == .dragging;
        self.reset();
        if (was_dragging) {
            if (p) |payload| {
                if (t) |target| {
                    return .{ .dropped = .{ .payload = payload, .target = target } };
                }
                return .{ .cancelled = payload };
            }
        }
        return .none;
    }

    /// Cancel active drag (Escape key, window blur, source unmounted).
    pub fn cancel(self: *DragController) DragOutcome {
        if (self.phase == .idle) return .none;
        const p = self.payload;
        const was_dragging = self.phase == .dragging;
        self.reset();
        if (was_dragging) {
            if (p) |payload| return .{ .cancelled = payload };
        }
        return .none;
    }

    pub fn reset(self: *DragController) void {
        self.phase = .idle;
        self.payload = null;
        self.active_target = null;
    }
};

/// Where an item taken from place `from` lands when it is put back before
/// place `raw_to` of the same list as it was: one less past where it was.
pub fn settledIndex(from: usize, raw_to: usize) usize {
    return if (raw_to > from) raw_to - 1 else raw_to;
}

/// Compute the adjusted destination index when removing `from` and inserting at `raw_to`.
pub fn reorderSlice(comptime T: type, items: []T, from: usize, raw_to: usize) usize {
    if (items.len == 0 or from >= items.len) return from;
    const target = @min(raw_to, items.len);
    const dest = if (target > from) target - 1 else target;
    if (dest == from) return from;
    const moved = items[from];
    if (dest > from) {
        std.mem.copyForwards(T, items[from..dest], items[from + 1 .. dest + 1]);
    } else {
        std.mem.copyBackwards(T, items[dest + 1 .. from + 1], items[dest..from]);
    }
    items[dest] = moved;
    return dest;
}

test "a horizontal zone places by the half the pointer is in across it" {
    var dc: DragController = .{ .slop_px = 2 };
    const zones = [_]DropZone{.{ .mount = ids.MountId.init(3, 1), .bounds = core.geometry.Rect.init(100, 0, 80, 30), .accepts_type = 1, .index = 4, .axis = .horizontal }};
    const vp = core.geometry.Rect.init(0, 0, 400, 400);
    dc.beginPress(1, .init(10, 10), .init(0, 0), .{ .type_id = 1, .source_mount = ids.MountId.init(2, 1), .source_index = 0 });
    _ = dc.updateMove(1, .init(30, 10), vp, &zones);
    try std.testing.expectEqual(@as(usize, 4), dc.updateMove(1, .init(120, 10), vp, &zones).moved.target.?.index);
    try std.testing.expectEqual(@as(usize, 5), dc.updateMove(1, .init(170, 10), vp, &zones).moved.target.?.index);
    try std.testing.expectEqual(@as(usize, 3), settledIndex(1, 4));
    try std.testing.expectEqual(@as(usize, 0), settledIndex(1, 0));
}

test "drag controller enforces slop, filters payload types, autoscrolls, and reorders" {
    var dc: DragController = .{ .slop_px = 6.0, .autoscroll_margin_px = 40.0 };
    const src = ids.MountId.init(1, 1);
    const row_b = ids.MountId.init(2, 1);
    const zones = [_]DropZone{
        .{
            .mount = ids.MountId.init(9, 1),
            .bounds = core.geometry.Rect.init(0, 0, 200, 40),
            .accepts_type = 999,
            .index = 0,
        },
        .{
            .mount = row_b,
            .bounds = core.geometry.Rect.init(0, 40, 200, 40),
            .accepts_type = 7,
            .index = 1,
        },
    };
    const vp = core.geometry.Rect.init(0, 0, 200, 200);

    dc.beginPress(1, core.geometry.Point.init(50, 20), core.geometry.Point.init(10, 10), .{
        .type_id = 7,
        .source_mount = src,
        .source_index = 0,
    });
    // Small jitter stays pending.
    try std.testing.expectEqual(DragOutcome.none, dc.updateMove(1, core.geometry.Point.init(52, 21), vp, &zones));
    try std.testing.expect(!dc.isDragging());

    // Crossing slop starts drag.
    try std.testing.expectEqual(DragOutcome.started, dc.updateMove(1, core.geometry.Point.init(50, 30), vp, &zones));
    try std.testing.expect(dc.isDragging());
    // Type mismatch zone at y=30 is rejected.
    try std.testing.expect(dc.active_target == null);

    // Moving near bottom of row_b yields placement=after (index 2).
    const mv = dc.updateMove(1, core.geometry.Point.init(50, 75), vp, &zones);
    try std.testing.expectEqual(@as(usize, 2), mv.moved.target.?.index);
    try std.testing.expectEqual(DropPlacement.after, mv.moved.target.?.placement);

    // Autoscroll activates near top/bottom edges.
    const top_mv = dc.updateMove(1, core.geometry.Point.init(50, 5), vp, &zones);
    try std.testing.expect(top_mv.moved.autoscroll_dy < 0);
    const bot_mv = dc.updateMove(1, core.geometry.Point.init(50, 195), vp, &zones);
    try std.testing.expect(bot_mv.moved.autoscroll_dy > 0);

    // Cancel discards drop.
    const cancelled = dc.cancel();
    try std.testing.expectEqual(@as(u32, 7), cancelled.cancelled.type_id);
    try std.testing.expect(!dc.isActive());

    var list = [_]u8{ 'a', 'b', 'c', 'd' };
    const dest = reorderSlice(u8, &list, 0, 3);
    try std.testing.expectEqual(@as(usize, 2), dest);
    try std.testing.expectEqualSlices(u8, "bcad", &list);
}
