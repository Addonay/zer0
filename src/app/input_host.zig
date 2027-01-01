//! Pointer and keyboard behaviour around scrolling and per-node input that
//! the runtime hands to one place (PLAN D.3, I.8, I.9):
//!
//! - scroll bars: dragging the thumb, a press on the track pages (and keeps
//!   paging while held), a wider bar near the pointer, auto-hide;
//! - keys that scroll, on both axes;
//! - smooth notched-wheel scrolling;
//! - dragging a scroll area with a finger;
//! - nodes' own pointer and key handlers (`ui.node_input`), with capture;
//! - picking the hovered node again when content moves under a still pointer.
//!
//! It works on the runtime it is given (`rt: anytype`, a `UiRuntime`), as
//! `widget_host.zig` and `motion_host.zig` do.
const std = @import("std");
const core = @import("../core/root.zig");
const ui = @import("../ui/root.zig");
const input_mod = @import("input.zig");
const widget_host = @import("widget_host.zig");
const bars = @import("scrollbars.zig");
const scene = @import("../scene/root.zig");
const node_input = ui.node_input;

const MountId = ui.ids.MountId;
const Point = core.geometry.Point;
const Rect = core.geometry.Rect;
const Axis = bars.Axis;
const ScrollController = input_mod.ScrollController;

/// The bar of one axis of one area.
const BarRef = struct {
    mount: MountId,
    axis: Axis,

    fn eql(a: BarRef, b: BarRef) bool {
        return a.mount.eql(b.mount) and a.axis == b.axis;
    }
};

const ThumbDrag = struct {
    bar: BarRef,
    /// Where on the thumb it was caught, along the axis.
    grab: f32,
};

const Paging = struct {
    bar: BarRef,
    /// Toward the end (+1) or the start (-1).
    dir: f32,
    /// Where the pointer is, in window coordinates, so paging stops once the
    /// thumb reaches it.
    at: Point,
    next_ns: i64,
};

/// What the bars of one area last showed, for auto-hide.
const Seen = struct {
    x: f32,
    y: f32,
    /// Last time it scrolled or the pointer was near.
    active_ns: i64,
};

/// A notched-wheel glide toward where the wheel asked to go.
const Glide = struct {
    target: [2]f32 = .{ 0, 0 },
    /// What this glide set the offset to last; anything else moving the
    /// area (a key, a drag, a fling) ends the glide.
    written: [2]f32 = .{ 0, 0 },
    active: [2]bool = .{ false, false },
};

const TouchScroll = struct {
    pointer_id: u32,
    press: Point,
    last: Point,
    area: MountId,
    scrolling: bool = false,
};

const max_chain = 24;

/// Repeat delay and rate of paging while the track is held.
const page_delay_ns: i64 = 400 * std.time.ns_per_ms;
const page_every_ns: i64 = 60 * std.time.ns_per_ms;
/// Time constant of a wheel glide: most of the way in about three of these.
const glide_tau_s: f64 = 0.05;
/// A finger has to travel this far before a press becomes a scroll.
pub const touch_slop: f32 = 8;
/// Pixels per wheel notch, as the plain scroll path uses.
pub const notch_px: f32 = 40;

pub const InputHost = struct {
    allocator: std.mem.Allocator,
    now_ns: i64 = 0,
    /// Something is still moving or fading, so another frame is needed.
    animating: bool = false,

    bar_hover: ?BarRef = null,
    thumb_drag: ?ThumbDrag = null,
    paging: ?Paging = null,
    seen: std.AutoHashMapUnmanaged(MountId, Seen) = .empty,

    /// Notched wheels glide unless an area or the app says otherwise. Off by
    /// default: a glide adds latency, and apps and tests that read an offset
    /// right after the wheel see the final value. Turn it on with
    /// `pub const smooth_wheel = true;` on the app or `smooth_wheel` on an area.
    smooth_default: bool = false,
    glides: std.AutoHashMapUnmanaged(MountId, Glide) = .empty,

    touch: ?TouchScroll = null,

    /// The node whose pointer handler took the press, holding the pointer
    /// until every button is up.
    node_capture: MountId = MountId.invalid(),
    buttons_held: u8 = 0,
    /// Nodes with enter or leave handlers the pointer is in, innermost first.
    hover_chain: [max_chain]MountId = undefined,
    hover_len: usize = 0,
    pointer: Point = .zero,
    pointer_in_window: bool = false,
    /// `displayed_frame_seq` when the pointer last picked what it is over.
    picked_seq: u64 = 0,
    /// What the last pick for a still pointer found; null once it moves.
    picked: ?MountId = null,
    /// A pick made because content moved, not the pointer: no move handlers run.
    synthetic: bool = false,
    /// The left button is down (whoever took the press).
    pressed: bool = false,

    stats: struct {
        thumb_drags: u64 = 0,
        pages: u64 = 0,
        glides: u64 = 0,
        touch_scrolls: u64 = 0,
        node_events: u64 = 0,
        repicks: u64 = 0,
        auto_scrolls: u64 = 0,
        context_keys: u64 = 0,
    } = .{},

    pub fn init(allocator: std.mem.Allocator) InputHost {
        return .{ .allocator = allocator };
    }

    pub fn deinit(self: *InputHost) void {
        self.seen.deinit(self.allocator);
        self.glides.deinit(self.allocator);
        self.* = undefined;
    }

    // ---- frame ----

    /// Advance glides and held paging to `now_ns`. Call once per frame before
    /// the virtual lists and layout.
    pub fn tick(self: *InputHost, rt: anytype, now_ns: i64) !void {
        const dt_s: f64 = if (self.now_ns == 0) 0 else @as(f64, @floatFromInt(@max(0, now_ns - self.now_ns))) / 1e9;
        self.now_ns = now_ns;
        self.animating = false;
        self.prune(&rt.host.tree);
        try self.advanceGlides(rt, @min(dt_s, 0.1));
        try self.repeatPaging(rt);
        try self.autoScroll(rt, @min(dt_s, 0.1));
        try self.repick(rt);
    }

    fn prune(self: *InputHost, tree: *const ui.MountTree) void {
        inline for (.{ &self.seen, &self.glides }) |map| {
            var i: usize = 0;
            while (i < 8) : (i += 1) {
                var it = map.keyIterator();
                const dead = while (it.next()) |k| {
                    if (!tree.isAlive(k.*)) break k.*;
                } else null;
                if (dead) |d| _ = map.remove(d) else break;
            }
            if (i > 0) core.table.tidy(map);
        }
        if (self.thumb_drag) |d| if (!tree.isAlive(d.bar.mount)) {
            self.thumb_drag = null;
        };
        if (self.paging) |p| if (!tree.isAlive(p.bar.mount)) {
            self.paging = null;
        };
        if (self.bar_hover) |h| if (!tree.isAlive(h.mount)) {
            self.bar_hover = null;
        };
        if (self.touch) |t| if (!tree.isAlive(t.area)) {
            self.touch = null;
        };
        if (self.node_capture.isValid() and !tree.isAlive(self.node_capture)) {
            self.node_capture = MountId.invalid();
        }
    }

    // ---- reading and moving offsets ----

    fn maxOf(rt: anytype, mount: MountId, axis: Axis) f32 {
        return switch (axis) {
            .y => rt.scroll.maxScrollFor(&rt.host.tree, &rt.motions, mount),
            .x => rt.scroll.maxScrollXFor(&rt.host.tree, &rt.motions, mount),
        };
    }

    fn offsetOf(rt: anytype, mount: MountId, axis: Axis) f32 {
        return switch (axis) {
            .y => rt.scroll.getOffset(mount),
            .x => rt.scroll.getOffsetX(mount),
        };
    }

    fn setOffset(rt: anytype, mount: MountId, axis: Axis, v: f32) !void {
        const moved = switch (axis) {
            .y => try rt.scroll.setOffsetClamped(&rt.host.tree, &rt.motions, mount, v),
            .x => try rt.scroll.setOffsetXClamped(&rt.host.tree, &rt.motions, mount, v),
        };
        if (moved) {
            rt.stats.scroll_events = rt.scroll.scroll_events;
            rt.needs_paint = true;
        }
    }

    fn viewOf(rt: anytype, mount: MountId) core.geometry.Size {
        const hn = rt.host.tree.resolveConst(mount) orelse return .zero;
        return hn.rect.size;
    }

    fn barGeometry(rt: anytype, bar: BarRef, thickness: f32) ?bars.Geometry {
        const both = maxOf(rt, bar.mount, .x) > 0 and maxOf(rt, bar.mount, .y) > 0;
        return bars.geometry(viewOf(rt, bar.mount), maxOf(rt, bar.mount, bar.axis), offsetOf(rt, bar.mount, bar.axis), bar.axis, thickness, both);
    }

    /// The point in `mount`'s own coordinates.
    fn localOf(rt: anytype, mount: MountId, p: Point) ?Point {
        const r = widget_host.windowRect(rt, mount) orelse return null;
        return .init(p.x - r.origin.x, p.y - r.origin.y);
    }

    // ---- scroll bars ----

    /// The bar the pointer at `p` reaches, looking from `start` outwards.
    fn barAt(rt: anytype, start: MountId, p: Point) ?BarRef {
        const tree = &rt.host.tree;
        var cur = start;
        var guard: usize = 0;
        while (cur.isValid() and guard < 128) : (guard += 1) {
            const hn = tree.resolveConst(cur) orelse return null;
            if (ScrollController.isScrollableKind(hn.kindId()) and bars.modeOf(tree, cur) != .hidden) {
                if (localOf(rt, cur, p)) |local| {
                    const view = hn.rect.size;
                    for ([_]Axis{ .y, .x }) |axis| {
                        if (maxOf(rt, cur, axis) <= 0) continue;
                        if (bars.reachZone(view, axis).contains(local) and Rect.init(0, 0, view.width, view.height).contains(local)) return .{ .mount = cur, .axis = axis };
                    }
                }
            }
            if ((hn.flags & ui.hot_node.HotNode.flag_portal) != 0 or hn.parent == ui.hot_node.none_slot) return null;
            cur = MountId.init(hn.parent, tree.hot.items[hn.parent].generation);
        }
        return null;
    }

    fn along(axis: Axis, p: Point) f32 {
        return if (axis == .y) p.y else p.x;
    }

    fn pageOnce(rt: anytype, bar: BarRef, dir: f32) !void {
        const view = viewOf(rt, bar.mount);
        const len = if (bar.axis == .y) view.height else view.width;
        try setOffset(rt, bar.mount, bar.axis, offsetOf(rt, bar.mount, bar.axis) + dir * @max(notch_px, len * 0.9));
    }

    /// Whether the thumb has reached the held point, so paging stops there.
    fn thumbReached(rt: anytype, p: Paging) bool {
        const g = barGeometry(rt, p.bar, bars.wide) orelse return true;
        const local = localOf(rt, p.bar.mount, p.at) orelse return true;
        const at = along(p.bar.axis, local);
        const start = g.thumbStart(p.bar.axis);
        return at >= start and at <= start + g.thumbLength(p.bar.axis);
    }

    fn repeatPaging(self: *InputHost, rt: anytype) !void {
        const p = &(self.paging orelse return);
        self.animating = true;
        if (self.now_ns < p.next_ns) return;
        if (thumbReached(rt, p.*)) return;
        try pageOnce(rt, p.bar, p.dir);
        self.stats.pages += 1;
        p.next_ns = self.now_ns + page_every_ns;
    }

    fn noteActive(self: *InputHost, mount: MountId) void {
        if (self.seen.getPtr(mount)) |s| s.active_ns = self.now_ns;
    }

    fn barPointer(self: *InputHost, rt: anytype, ev: ui.input_router.PointerEvent, hit: MountId) !bool {
        switch (ev.kind) {
            .down => {
                if (ev.button != ui.input_router.PointerButton.left) return false;
                const bar = barAt(rt, hit, ev.position) orelse return false;
                const g = barGeometry(rt, bar, bars.wide) orelse return false;
                const local = localOf(rt, bar.mount, ev.position) orelse return false;
                const at = along(bar.axis, local);
                const start = g.thumbStart(bar.axis);
                if (at >= start and at <= start + g.thumbLength(bar.axis)) {
                    self.thumb_drag = .{ .bar = bar, .grab = at - start };
                    self.stats.thumb_drags += 1;
                } else {
                    const dir: f32 = if (at < start) -1 else 1;
                    try pageOnce(rt, bar, dir);
                    self.stats.pages += 1;
                    self.paging = .{ .bar = bar, .dir = dir, .at = ev.position, .next_ns = self.now_ns + page_delay_ns };
                }
                self.bar_hover = bar;
                self.noteActive(bar.mount);
                rt.needs_paint = true;
                return true;
            },
            .move => {
                if (self.thumb_drag) |d| {
                    const g = barGeometry(rt, d.bar, bars.wide) orelse return true;
                    const local = localOf(rt, d.bar.mount, ev.position) orelse return true;
                    try setOffset(rt, d.bar.mount, d.bar.axis, g.offsetForThumbAt(d.bar.axis, along(d.bar.axis, local) - d.grab));
                    self.noteActive(d.bar.mount);
                    return true;
                }
                if (self.paging) |*p| {
                    p.at = ev.position;
                    return true;
                }
                const next = barAt(rt, hit, ev.position);
                const changed = if (next) |n| (if (self.bar_hover) |h| !h.eql(n) else true) else self.bar_hover != null;
                if (changed) {
                    if (next) |n| self.noteActive(n.mount);
                    if (self.bar_hover) |h| self.noteActive(h.mount);
                    self.bar_hover = next;
                    rt.needs_paint = true;
                }
                return false;
            },
            .up, .cancel => {
                if (self.thumb_drag == null and self.paging == null) return false;
                if (self.thumb_drag) |d| self.noteActive(d.bar.mount);
                if (self.paging) |p| self.noteActive(p.bar.mount);
                self.thumb_drag = null;
                self.paging = null;
                if (barAt(rt, hit, ev.position) == null) self.bar_hover = null;
                rt.needs_paint = true;
                return true;
            },
            .wheel => return false,
        }
    }

    /// How the bars of `mount` look this frame. Called while painting.
    pub fn barLook(self: *InputHost, mount: MountId, mode: bars.Mode, offset_x: f32, offset_y: f32) bars.Look {
        if (mode == .hidden) return .{ .alpha = 0 };
        var look: bars.Look = .{};
        if (self.thumb_drag) |d| if (d.bar.mount.eql(mount)) {
            look.wide_axis = d.bar.axis;
            look.dragging = true;
        };
        if (look.wide_axis == null) if (self.paging) |p| if (p.bar.mount.eql(mount)) {
            look.wide_axis = p.bar.axis;
        };
        if (look.wide_axis == null) if (self.bar_hover) |h| if (h.mount.eql(mount)) {
            look.wide_axis = h.axis;
        };
        if (mode == .always) return look;
        const gop = self.seen.getOrPut(self.allocator, mount) catch return look;
        if (!gop.found_existing) {
            // Shown when it first appears, so people learn it scrolls.
            gop.value_ptr.* = .{ .x = offset_x, .y = offset_y, .active_ns = self.now_ns };
        }
        const s = gop.value_ptr;
        if (s.x != offset_x or s.y != offset_y or look.wide_axis != null) {
            s.x = offset_x;
            s.y = offset_y;
            s.active_ns = self.now_ns;
        }
        const idle = self.now_ns - s.active_ns;
        if (idle <= bars.rest_ns) {
            self.animating = true;
            return look;
        }
        const t = @as(f32, @floatFromInt(idle - bars.rest_ns)) / @as(f32, @floatFromInt(bars.fade_ns));
        look.alpha = std.math.clamp(1 - t, 0, 1);
        if (look.alpha > 0) self.animating = true;
        return look;
    }

    // ---- keys ----

    /// Scroll the area around `focused` (or, with nothing focused, the one
    /// under the pointer) for a scrolling key. True when a key scrolled.
    pub fn key(self: *InputHost, rt: anytype, focused: MountId, ev: ui.input_router.KeyEvent) !bool {
        const tree = &rt.host.tree;
        const start = if (focused.isValid()) focused else rt.host.input.hovered;
        if (!start.isValid()) return false;
        var cur = start;
        var guard: usize = 0;
        // The innermost area that can move that way takes the key.
        while (cur.isValid() and guard < 128) : (guard += 1) {
            const sm = ScrollController.nearestScrollAncestor(tree, cur) orelse return false;
            for ([_]Axis{ .y, .x }) |axis| {
                const max = maxOf(rt, sm, axis);
                if (max <= 0) continue;
                const view = viewOf(rt, sm);
                const off = offsetOf(rt, sm, axis);
                const d = bars.keyDelta(ev.code, ev.shift, if (axis == .y) view.height else view.width, off, max, axis) orelse continue;
                if ((d > 0 and off >= max - 0.01) or (d < 0 and off <= 0.01)) continue;
                self.cancelGlide(sm, axis);
                try setOffset(rt, sm, axis, off + d);
                self.noteActive(sm);
                return true;
            }
            const hn = tree.resolveConst(sm) orelse return false;
            if (hn.parent == ui.hot_node.none_slot) return false;
            cur = MountId.init(hn.parent, tree.hot.items[hn.parent].generation);
        }
        return false;
    }

    // ---- smooth wheel ----

    fn smoothFor(self: *const InputHost, tree: *const ui.MountTree, mount: MountId) bool {
        const v = tree.propOf(mount, .smooth_wheel) orelse return self.smooth_default;
        return switch (v.u32_val) {
            1 => true,
            2 => false,
            else => self.smooth_default,
        };
    }

    fn cancelGlide(self: *InputHost, mount: MountId, axis: Axis) void {
        if (self.glides.getPtr(mount)) |g| g.active[axis.index()] = false;
    }

    /// Where an area is headed: the glide's target while gliding.
    fn headedTo(self: *const InputHost, rt: anytype, mount: MountId, axis: Axis) f32 {
        if (self.glides.get(mount)) |g| if (g.active[axis.index()]) return g.target[axis.index()];
        return offsetOf(rt, mount, axis);
    }

    /// The innermost area from `start` that can still move by `d` on `axis`.
    fn takerOf(self: *const InputHost, rt: anytype, start: MountId, axis: Axis, d: f32) ?MountId {
        const tree = &rt.host.tree;
        var cur = start;
        var guard: usize = 0;
        while (cur.isValid() and guard < 128) : (guard += 1) {
            const hn = tree.resolveConst(cur) orelse return null;
            if (ScrollController.isScrollableKind(hn.kindId())) {
                const max = maxOf(rt, cur, axis);
                const at = self.headedTo(rt, cur, axis);
                if (max > 0 and ((d > 0 and at < max - 0.01) or (d < 0 and at > 0.01))) return cur;
            }
            if (hn.parent == ui.hot_node.none_slot) return null;
            cur = MountId.init(hn.parent, tree.hot.items[hn.parent].generation);
        }
        return null;
    }

    /// A notched wheel over a smooth area: glide instead of jumping. False
    /// leaves the event to the plain scroll path.
    pub fn smoothWheel(self: *InputHost, rt: anytype, hit: MountId, ev: ui.input_router.PointerEvent) !bool {
        if (ev.wheel_source != .wheel or rt.motions.prefs.reduce_motion) return false;
        const tree = &rt.host.tree;
        var dy = ev.wheel_dy * notch_px;
        var dx = ev.wheel_dx * notch_px;
        // A plain wheel over a sideways-only area scrolls it sideways.
        if (dx == 0 and dy != 0) {
            if (ScrollController.nearestScrollAncestor(tree, hit)) |sm| {
                if (ScrollController.scrollDirectionOf(tree, sm) == .horizontal) {
                    dx = dy;
                    dy = 0;
                }
            }
        }
        var took = false;
        for ([_]Axis{ .y, .x }, [_]f32{ dy, dx }) |axis, d| {
            if (d == 0) continue;
            const sm = self.takerOf(rt, hit, axis, d) orelse continue;
            if (!self.smoothFor(tree, sm)) return took;
            const gop = try self.glides.getOrPut(self.allocator, sm);
            if (!gop.found_existing) gop.value_ptr.* = .{};
            const g = gop.value_ptr;
            const i = axis.index();
            const cur = offsetOf(rt, sm, axis);
            const base = if (g.active[i]) g.target[i] else cur;
            g.target[i] = std.math.clamp(base + d, 0, maxOf(rt, sm, axis));
            if (!g.active[i]) g.written[i] = cur;
            g.active[i] = true;
            self.stats.glides += 1;
            self.noteActive(sm);
            took = true;
        }
        if (took) {
            self.animating = true;
            rt.needs_paint = true;
        }
        return took;
    }

    fn advanceGlides(self: *InputHost, rt: anytype, dt_s: f64) !void {
        if (self.glides.count() == 0) return;
        const k: f32 = @floatCast(1 - @exp(-dt_s / glide_tau_s));
        var it = self.glides.iterator();
        while (it.next()) |e| {
            const mount = e.key_ptr.*;
            const g = e.value_ptr;
            for ([_]Axis{ .y, .x }) |axis| {
                const i = axis.index();
                if (!g.active[i]) continue;
                const cur = offsetOf(rt, mount, axis);
                // Something else moved it: that wins.
                if (@abs(cur - g.written[i]) > 0.5) {
                    g.active[i] = false;
                    continue;
                }
                var next = cur + (g.target[i] - cur) * k;
                if (@abs(g.target[i] - next) < 0.5) {
                    next = g.target[i];
                    g.active[i] = false;
                } else self.animating = true;
                try setOffset(rt, mount, axis, next);
                g.written[i] = offsetOf(rt, mount, axis);
                self.noteActive(mount);
            }
        }
    }

    // ---- touch ----

    /// The kinds a finger works directly instead of scrolling past.
    fn touchKeeps(rt: anytype, mount: MountId) bool {
        const hn = rt.host.tree.resolveConst(mount) orelse return false;
        return switch (hn.kindId()) {
            .slider, .input => true,
            else => rt.host.tree.propOf(mount, .draggable) != null or rt.host.tree.propOf(mount, .drag_axis) != null or rt.host.tree.propOf(mount, .on_drag) != null,
        };
    }

    fn touchFeed(rt: anytype, area: MountId, ev: ui.input_router.PointerEvent, dx: f32, dy: f32, stop: bool) !void {
        const synth: ui.input_router.PointerEvent = .{
            .kind = .wheel,
            .position = ev.position,
            .wheel_dx = -dx / notch_px,
            .wheel_dy = -dy / notch_px,
            .wheel_source = .finger,
            .wheel_stop = stop,
            .source = .touch,
            .timestamp_ns = ev.timestamp_ns,
        };
        if (try rt.motion_host.wheel(rt, area, synth)) return;
        if (dy != 0) _ = try rt.scroll.scrollChainFrom(&rt.host.tree, &rt.motions, area, -dy);
        if (dx != 0) _ = try rt.scroll.scrollChainXFrom(&rt.host.tree, &rt.motions, area, -dx);
        rt.stats.scroll_events = rt.scroll.scroll_events;
        rt.needs_paint = true;
    }

    fn touchPointer(self: *InputHost, rt: anytype, ev: ui.input_router.PointerEvent, hit: MountId) !bool {
        switch (ev.kind) {
            .down => {
                self.touch = null;
                const area = ScrollController.nearestScrollAncestor(&rt.host.tree, hit) orelse return false;
                if (touchKeeps(rt, hit)) return false;
                self.touch = .{ .pointer_id = ev.pointer_id, .press = ev.position, .last = ev.position, .area = area };
                return false;
            },
            .move => {
                const t = &(self.touch orelse return false);
                if (t.pointer_id != ev.pointer_id) return false;
                if (!t.scrolling) {
                    const dx = ev.position.x - t.press.x;
                    const dy = ev.position.y - t.press.y;
                    if (@sqrt(dx * dx + dy * dy) < touch_slop) return false;
                    // Only an area that can move the way the finger goes takes it.
                    const vertical = @abs(dy) >= @abs(dx);
                    const axis: Axis = if (vertical) .y else .x;
                    if (maxOf(rt, t.area, axis) <= 0) {
                        self.touch = null;
                        return false;
                    }
                    // The press becomes a scroll: nothing gets clicked.
                    t.scrolling = true;
                    self.cancelGlide(t.area, .x);
                    self.cancelGlide(t.area, .y);
                    rt.host.input.releaseCapture();
                    rt.host.input.press.cancel();
                    self.stats.touch_scrolls += 1;
                }
                const dx = ev.position.x - t.last.x;
                const dy = ev.position.y - t.last.y;
                t.last = ev.position;
                try touchFeed(rt, t.area, ev, dx, dy, false);
                self.noteActive(t.area);
                return true;
            },
            .up, .cancel => {
                const t = self.touch orelse return false;
                self.touch = null;
                if (!t.scrolling) return false;
                // The finger lifts: a kinetic area flings on from here.
                try touchFeed(rt, t.area, ev, 0, 0, true);
                return true;
            },
            .wheel => return false,
        }
    }

    // ---- nodes' own handlers ----

    fn flagsOf(tree: *const ui.MountTree, mount: MountId) u32 {
        const v = tree.propOf(mount, .input_flags) orelse return 0;
        return v.u32_val;
    }

    fn hasAction(rt: anytype, mount: MountId, event: ui.descriptor.HandlerEvent) bool {
        return rt.actions.contains(.{ .mount = mount, .event = event });
    }

    fn send(self: *InputHost, rt: anytype, mount: MountId, event: ui.descriptor.HandlerEvent, value: anytype) !void {
        const act = rt.actions.get(.{ .mount = mount, .event = event }) orelse return;
        self.stats.node_events += 1;
        rt.stats.actions_dispatched += 1;
        try rt.dispatchPayload(act, value);
        _ = try rt.graph.flushBindings();
        rt.needs_paint = true;
    }

    fn parentOf(tree: *const ui.MountTree, mount: MountId) ?MountId {
        const hn = tree.resolveConst(mount) orelse return null;
        if ((hn.flags & ui.hot_node.HotNode.flag_portal) != 0 or hn.parent == ui.hot_node.none_slot) return null;
        return MountId.init(hn.parent, tree.hot.items[hn.parent].generation);
    }

    fn mods(ev: anytype) node_input.Mods {
        return .{ .shift = ev.shift, .ctrl = ev.ctrl, .alt = ev.alt, .super = ev.super };
    }

    fn lowestHeld(held: u8) u8 {
        if (held == 0) return 255;
        return @ctz(held);
    }

    fn pointerInfo(self: *const InputHost, rt: anytype, mount: MountId, ev: ui.input_router.PointerEvent) node_input.PointerInfo {
        var local = ev.position;
        if (rt.displayed_snap) |*snap| {
            if (scene.picking.screenToMountLocal(@constCast(snap), mount, ev.position.x, ev.position.y)) |p| {
                local = .init(@floatCast(p.x), @floatCast(p.y));
            } else if (localOf(rt, mount, ev.position)) |p| local = p;
        } else if (localOf(rt, mount, ev.position)) |p| local = p;
        return .{
            .x = local.x,
            .y = local.y,
            .pressure = ev.pressure,
            .button = switch (ev.kind) {
                .down, .up => ev.button,
                else => lowestHeld(self.buttons_held),
            },
            .buttons = self.buttons_held,
            .mods = mods(ev),
            .clicks = if (ev.clicks == 0) 1 else ev.clicks,
            .source = switch (ev.source) {
                .mouse => .mouse,
                .touch => .touch,
                .pen => .pen,
            },
        };
    }

    fn wheelInfo(self: *const InputHost, rt: anytype, mount: MountId, ev: ui.input_router.PointerEvent) node_input.WheelInfo {
        const at = self.pointerInfo(rt, mount, ev);
        return .{
            .x = at.x,
            .y = at.y,
            .dx = ev.wheel_dx * notch_px,
            .dy = ev.wheel_dy * notch_px,
            .notches_x = ev.wheel_steps_x,
            .notches_y = ev.wheel_steps_y,
            .mods = at.mods,
            .source = switch (ev.wheel_source) {
                .wheel => .wheel,
                .finger => .touchpad,
                .continuous => .other,
            },
            .done = ev.wheel_stop,
            .inverted = ev.scroll_inverted,
        };
    }

    /// Give the wheel to the node under the pointer that handles it, or the
    /// closest around it. A scroll area in between is closer and keeps it.
    /// True when nothing else should scroll.
    fn nodeWheel(self: *InputHost, rt: anytype, hit: MountId, ev: ui.input_router.PointerEvent) !bool {
        const tree = &rt.host.tree;
        var cur: ?MountId = if (hit.isValid()) hit else null;
        var guard: usize = 0;
        while (cur) |m| : (guard += 1) {
            if (guard > 256 or !tree.isAlive(m)) break;
            if (hasAction(rt, m, .wheel)) {
                const flags = flagsOf(tree, m);
                try self.send(rt, m, .wheel, self.wheelInfo(rt, m, ev));
                if (flags & (ui.props.input_stop_pointer | ui.props.input_prevent_pointer) != 0) return true;
            } else if (ScrollController.nearestScrollAncestor(tree, m)) |area| {
                if (area.eql(m)) return false;
            }
            cur = parentOf(tree, m);
        }
        return false;
    }

    const Bubbled = struct { first: MountId = MountId.invalid(), prevent: bool = false };

    /// Send `event` to `start` and the nodes around it that handle it, until
    /// one stops it.
    fn bubble(self: *InputHost, rt: anytype, start: MountId, event: ui.descriptor.HandlerEvent, ev: ui.input_router.PointerEvent) !Bubbled {
        var out: Bubbled = .{};
        var cur: ?MountId = if (start.isValid()) start else null;
        var guard: usize = 0;
        while (cur) |m| : (guard += 1) {
            if (guard > 256 or !rt.host.tree.isAlive(m)) break;
            if (hasAction(rt, m, event)) {
                const f = flagsOf(&rt.host.tree, m);
                try self.send(rt, m, event, self.pointerInfo(rt, m, ev));
                if (!out.first.isValid()) out.first = m;
                if (f & ui.props.input_prevent_pointer != 0) out.prevent = true;
                if (f & ui.props.input_stop_pointer != 0) break;
            }
            cur = parentOf(&rt.host.tree, m);
        }
        return out;
    }

    fn inChain(chain: []const MountId, m: MountId) bool {
        for (chain) |c| if (c.eql(m)) return true;
        return false;
    }

    /// Send leave to the nodes the pointer left and enter to those it came
    /// into, outermost first on the way in.
    fn updateHoverChain(self: *InputHost, rt: anytype, hit: MountId, ev: ui.input_router.PointerEvent) !void {
        var next: [max_chain]MountId = undefined;
        var n: usize = 0;
        var cur: ?MountId = if (hit.isValid() and ev.in_window) hit else null;
        while (cur) |m| {
            if (n == max_chain or !rt.host.tree.isAlive(m)) break;
            if (hasAction(rt, m, .pointer_enter_at) or hasAction(rt, m, .pointer_leave_at)) {
                next[n] = m;
                n += 1;
            }
            cur = parentOf(&rt.host.tree, m);
        }
        const old = self.hover_chain;
        const old_len = self.hover_len;
        self.hover_chain = next;
        self.hover_len = n;
        for (old[0..old_len]) |m| {
            if (!inChain(next[0..n], m) and rt.host.tree.isAlive(m)) try self.send(rt, m, .pointer_leave_at, self.pointerInfo(rt, m, ev));
        }
        var i = n;
        while (i > 0) {
            i -= 1;
            if (!inChain(old[0..old_len], next[i])) try self.send(rt, next[i], .pointer_enter_at, self.pointerInfo(rt, next[i], ev));
        }
    }

    fn nodePointer(self: *InputHost, rt: anytype, ev: ui.input_router.PointerEvent, hit: MountId) !bool {
        const tree = &rt.host.tree;
        const bit: u8 = if (ev.button < 8) @as(u8, 1) << @intCast(ev.button) else 0;
        switch (ev.kind) {
            .down => {
                self.buttons_held |= bit;
                if (self.node_capture.isValid()) {
                    // Another button while one is held goes where the first went.
                    const cap = self.node_capture;
                    if (hasAction(rt, cap, .pointer_down)) try self.send(rt, cap, .pointer_down, self.pointerInfo(rt, cap, ev));
                    return flagsOf(tree, cap) & ui.props.input_prevent_pointer != 0;
                }
                const b = try self.bubble(rt, hit, .pointer_down, ev);
                self.node_capture = b.first;
                return b.prevent;
            },
            .move => {
                if (self.node_capture.isValid() and self.buttons_held != 0) {
                    const cap = self.node_capture;
                    try self.updateHoverChain(rt, hit, ev);
                    if (hasAction(rt, cap, .pointer_move)) try self.send(rt, cap, .pointer_move, self.pointerInfo(rt, cap, ev));
                    return flagsOf(tree, cap) & ui.props.input_prevent_pointer != 0;
                }
                try self.updateHoverChain(rt, hit, ev);
                if (self.synthetic) return false;
                return (try self.bubble(rt, hit, .pointer_move, ev)).prevent;
            },
            .up => {
                self.buttons_held &= ~bit;
                if (self.node_capture.isValid()) {
                    const cap = self.node_capture;
                    if (self.buttons_held == 0) self.node_capture = MountId.invalid();
                    if (hasAction(rt, cap, .pointer_up)) try self.send(rt, cap, .pointer_up, self.pointerInfo(rt, cap, ev));
                    return flagsOf(tree, cap) & ui.props.input_prevent_pointer != 0;
                }
                return (try self.bubble(rt, hit, .pointer_up, ev)).prevent;
            },
            .cancel => {
                self.node_capture = MountId.invalid();
                self.buttons_held = 0;
                return false;
            },
            .wheel => return self.nodeWheel(rt, hit, ev),
        }
    }

    /// The pointer left the window: every node it was in hears it leave.
    pub fn pointerLeft(self: *InputHost, rt: anytype) !void {
        self.pointer_in_window = false;
        try self.updateHoverChain(rt, MountId.invalid(), .{ .kind = .move, .position = self.pointer, .in_window = false });
    }

    /// Give a key to the focused node's handler and those around it. True
    /// when one of them asked for the library's own reaction to be skipped.
    pub fn nodeKey(self: *InputHost, rt: anytype, ev: ui.input_router.KeyEvent) !bool {
        const event: ui.descriptor.HandlerEvent = if (ev.down) .key_down else .key_up;
        const info: node_input.KeyInfo = .{ .code = ev.code, .mods = mods(ev), .repeat = ev.repeat, .down = ev.down };
        var cur: ?MountId = rt.host.focus.current();
        var prevent = false;
        var guard: usize = 0;
        while (cur) |m| : (guard += 1) {
            if (!m.isValid() or guard > 256 or !rt.host.tree.isAlive(m)) break;
            if (hasAction(rt, m, event)) {
                const takes = if (rt.host.tree.propOf(m, .key_filter)) |kf| node_input.KeyFilter.contains(kf.f32x4, ev.code) else true;
                if (takes) {
                    const f = flagsOf(&rt.host.tree, m);
                    try self.send(rt, m, event, info);
                    if (f & ui.props.input_prevent_key != 0) prevent = true;
                    if (f & ui.props.input_stop_key != 0) break;
                }
            }
            cur = parentOf(&rt.host.tree, m);
        }
        return prevent;
    }

    // ---- auto-scroll while dragging out ----

    /// How far `p` is past the edges of `r` along each axis: negative before,
    /// positive after, 0 inside.
    fn beyond(r: Rect, p: Point) [2]f32 {
        const x: f32 = if (p.x < r.origin.x) p.x - r.origin.x else if (p.x > r.origin.x + r.size.width) p.x - (r.origin.x + r.size.width) else 0;
        const y: f32 = if (p.y < r.origin.y) p.y - r.origin.y else if (p.y > r.origin.y + r.size.height) p.y - (r.origin.y + r.size.height) else 0;
        return .{ x, y };
    }

    /// Pixels per second for a pointer `d` past the edge: faster the further
    /// out, up to a limit.
    fn speed(d: f32) f32 {
        const s = std.math.clamp(@abs(d), 0, 80) * 12;
        return if (d < 0) -s else s;
    }

    /// Whether the press is a drag that wants what it is in to scroll when
    /// the pointer leaves it: selecting text, a node's own drag handlers, or
    /// dragging a draggable button.
    fn dragWantsScroll(self: *const InputHost, rt: anytype, cap: MountId) bool {
        const hn = rt.host.tree.resolveConst(cap) orelse return false;
        if (hn.kindId() == .input) return true;
        if (rt.label_selection.selecting) return true;
        if (self.node_capture.isValid()) return true;
        return rt.hasActiveDrag();
    }

    /// While a drag that selects or moves things is held outside the text
    /// area or the scroll area it started in, scroll that way and let the
    /// drag see the content that came under the pointer.
    fn autoScroll(self: *InputHost, rt: anytype, dt_s: f64) !void {
        if (!self.pressed or dt_s <= 0) return;
        const cap = if (self.node_capture.isValid()) self.node_capture else rt.host.input.captured;
        if (!cap.isValid() or !rt.host.tree.isAlive(cap) or !self.dragWantsScroll(rt, cap)) return;
        const dt: f32 = @floatCast(dt_s);
        var moved = false;
        const hn = rt.host.tree.resolveConst(cap).?;
        if (hn.kindId() == .input) {
            const r = widget_host.windowRect(rt, cap) orelse return;
            const d = beyond(r, self.pointer);
            if ((d[0] != 0 or d[1] != 0) and rt.fields.scrollBy(cap, speed(d[0]) * dt, speed(d[1]) * dt)) moved = true;
        } else if (ScrollController.nearestScrollAncestor(&rt.host.tree, cap)) |sm| {
            const r = widget_host.windowRect(rt, sm) orelse return;
            const d = beyond(r, self.pointer);
            if (d[1] != 0 and @abs(try rt.scroll.scrollChainFrom(&rt.host.tree, &rt.motions, sm, speed(d[1]) * dt)) > 0.001) moved = true;
            if (d[0] != 0 and @abs(try rt.scroll.scrollChainXFrom(&rt.host.tree, &rt.motions, sm, speed(d[0]) * dt)) > 0.001) moved = true;
        }
        if (!moved) return;
        self.stats.auto_scrolls += 1;
        self.animating = true;
        rt.stats.scroll_events = rt.scroll.scroll_events;
        rt.needs_paint = true;
        // The drag goes on over what scrolled under the still pointer.
        self.synthetic = true;
        defer self.synthetic = false;
        try rt.handlePointer(.{ .kind = .move, .position = self.pointer, .timestamp_ns = self.now_ns });
    }

    // ---- context menu from the keyboard ----

    /// The Menu key or Shift+F10: open the context menu of the focused node
    /// (or the nearest node around it that has one), placed at its middle.
    pub fn contextMenuKey(self: *InputHost, rt: anytype, ev: ui.input_router.KeyEvent) !bool {
        if (!ev.down or !(ev.code == .menu or (ev.code == .f10 and ev.shift and !ev.ctrl and !ev.alt))) return false;
        var cur: ?MountId = rt.host.focus.current();
        var guard: usize = 0;
        while (cur) |m| : (guard += 1) {
            if (!m.isValid() or guard > 256 or !rt.host.tree.isAlive(m)) return false;
            const has = rt.host.tree.propOf(m, .on_secondary) != null or hasAction(rt, m, .secondary_activate);
            if (has) {
                const r = widget_host.windowRect(rt, m) orelse return false;
                // Menus opened "here" open at the pointer; from the keyboard
                // that is the middle of what has focus.
                const was = rt.pointer;
                rt.pointer = .init(r.origin.x + r.size.width * 0.5, r.origin.y + r.size.height * 0.5);
                defer rt.pointer = was;
                _ = try rt.dispatchAction(m, .secondary_activate);
                rt.keyboard_focus_visible = true;
                self.stats.context_keys += 1;
                return true;
            }
            cur = parentOf(&rt.host.tree, m);
        }
        return false;
    }

    // ---- right to left ----

    /// The key as widgets should take it: in a widget that runs right to
    /// left, Left and Right swap, so Right still moves toward what comes next
    /// on screen. Text fields keep the keys as pressed.
    pub fn mirrorKey(self: *const InputHost, rt: anytype, ev: ui.input_router.KeyEvent) ui.input_router.KeyEvent {
        _ = self;
        if (ev.code != .arrow_left and ev.code != .arrow_right) return ev;
        const f = rt.host.focus.current();
        if (!f.isValid()) return ev;
        const hn = rt.host.tree.resolveConst(f) orelse return ev;
        // A slider's track is not mirrored, so its keys are not either.
        if (hn.kindId() == .input or hn.kindId() == .slider or !rt.host.tree.isRtlAt(f)) return ev;
        var out = ev;
        out.code = if (ev.code == .arrow_left) .arrow_right else .arrow_left;
        return out;
    }

    // ---- picking again ----

    /// Whether the frame just shown put something else under the still pointer.
    /// The next frame picks it, so there has to be one, even when nothing else
    /// changes. What the last pick found does not count again: it may not be
    /// hoverable, and asking for frames over it would never end.
    pub fn wantsRepick(self: *const InputHost, rt: anytype) bool {
        if (!self.pointer_in_window or self.buttons_held != 0 or rt.displayed_snap == null) return false;
        if (rt.host.input.captured.isValid() or rt.hasActiveDrag()) return false;
        const under = rt.hoverTargetAt(self.pointer);
        if (under.eql(rt.host.input.hovered)) return false;
        return if (self.picked) |p| !p.eql(under) else true;
    }

    /// When a new frame showed since the pointer last picked, and what is
    /// under the still pointer is not what is hovered, pick again: content
    /// that scrolled, moved or appeared under it hears the pointer arrive,
    /// and what left hears it go.
    fn repick(self: *InputHost, rt: anytype) !void {
        if (!self.pointer_in_window or self.buttons_held != 0 or rt.displayed_snap == null) return;
        if (self.picked_seq == rt.displayed_frame_seq) return;
        self.picked_seq = rt.displayed_frame_seq;
        if (rt.host.input.captured.isValid() or rt.hasActiveDrag()) return;
        const under = rt.hoverTargetAt(self.pointer);
        self.picked = under;
        const chain_top: MountId = if (self.hover_len > 0) self.hover_chain[0] else MountId.invalid();
        if (under.eql(rt.host.input.hovered) and (self.hover_len == 0 or rt.isDescendantOf(under, chain_top))) return;
        self.stats.repicks += 1;
        self.synthetic = true;
        defer self.synthetic = false;
        try rt.handlePointer(.{ .kind = .move, .position = self.pointer, .timestamp_ns = self.now_ns });
    }

    // ---- entry ----

    /// Offer a pointer event before the runtime routes it. True when it was
    /// used up here (a bar was worked, a finger scrolled) or a node's own
    /// handler asked for the library's reaction to be skipped. `raw` is what
    /// is under the pointer, `hit` the control around it.
    pub fn pointerFirst(self: *InputHost, rt: anytype, ev: ui.input_router.PointerEvent, raw: MountId, hit: MountId) !bool {
        if (ev.kind != .wheel) {
            self.pointer = ev.position;
            if (ev.kind == .move or ev.kind == .down) self.pointer_in_window = ev.in_window;
            if (!self.synthetic) {
                self.picked_seq = rt.displayed_frame_seq;
                self.picked = null;
            }
            if (ev.button == ui.input_router.PointerButton.left) switch (ev.kind) {
                .down => self.pressed = true,
                .up, .cancel => self.pressed = false,
                else => {},
            };
            if (ev.kind == .cancel) self.pressed = false;
        }
        if (!self.synthetic and self.node_capture.isValid() == false) {
            if (try self.barPointer(rt, ev, hit)) return true;
            if (ev.source == .touch and try self.touchPointer(rt, ev, hit)) return true;
        }
        return self.nodePointer(rt, ev, raw);
    }
};
