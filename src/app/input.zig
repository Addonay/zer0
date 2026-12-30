//! Focused drag lifecycle and scroll/focus-reveal state extracted from `app.zig`.
const std = @import("std");
const core = @import("../core/root.zig");
const ui = @import("../ui/root.zig");
const motion = @import("../motion/root.zig");

pub const DragPhase = @import("types.zig").DragPhase;
pub const DragEvent = @import("types.zig").DragEvent;

pub const DragState = struct {
    mount: ui.ids.MountId = ui.ids.MountId.invalid(),
    item_key: ui.ids.Key = .none,
    gesture_id: u64 = 0,
    press_pos: core.geometry.Point = core.geometry.Point.zero,
    last_pos: core.geometry.Point = core.geometry.Point.zero,
    started: bool = false,
    pub const threshold_px: f32 = 6.0;
};

pub const ScrollSpan = struct {
    top: f32,
    bottom: f32,
    view_h: f32,
    scroll_y: f32,
    max_scroll: f32,
};

const CachedMaxExtent = struct {
    tree_version: u64,
    view_dim: f32,
    val: f32,
};

pub const ScrollController = struct {
    allocator: std.mem.Allocator,
    offsets: std.AutoHashMapUnmanaged(ui.ids.MountId, f32) = .empty,
    offsets_x: std.AutoHashMapUnmanaged(ui.ids.MountId, f32) = .empty,
    /// Total virtual content height override per `.virtual_list` mount.
    virtual_totals: std.AutoHashMapUnmanaged(ui.ids.MountId, f32) = .empty,
    /// Cached vertical scroll extents for static (non-motion, clean-layout) `.scroll` containers.
    cached_max_y: std.AutoHashMapUnmanaged(ui.ids.MountId, CachedMaxExtent) = .empty,
    scroll_events: u64 = 0,

    pub fn init(allocator: std.mem.Allocator) ScrollController {
        return .{ .allocator = allocator };
    }

    pub fn deinit(self: *ScrollController) void {
        self.cached_max_y.deinit(self.allocator);
        self.virtual_totals.deinit(self.allocator);
        self.offsets_x.deinit(self.allocator);
        self.offsets.deinit(self.allocator);
        self.* = undefined;
    }

    pub fn invalidateExtents(self: *ScrollController) void {
        self.cached_max_y.clearRetainingCapacity();
    }

    pub fn pruneDead(self: *ScrollController, tree: *const ui.tree.MountTree) void {
        self.cached_max_y.clearRetainingCapacity();
        while (true) {
            var dead: ?ui.ids.MountId = null;
            var it = self.offsets.keyIterator();
            while (it.next()) |kp| {
                if (!tree.isAlive(kp.*)) {
                    dead = kp.*;
                    break;
                }
            }
            if (dead) |dm| {
                _ = self.offsets.remove(dm);
                _ = self.offsets_x.remove(dm);
                _ = self.virtual_totals.remove(dm);
            } else break;
        }
        while (true) {
            var dead: ?ui.ids.MountId = null;
            var it = self.offsets_x.keyIterator();
            while (it.next()) |kp| {
                if (!tree.isAlive(kp.*)) {
                    dead = kp.*;
                    break;
                }
            }
            if (dead) |dm| {
                _ = self.offsets_x.remove(dm);
            } else break;
        }
        while (true) {
            var dead: ?ui.ids.MountId = null;
            var it = self.virtual_totals.keyIterator();
            while (it.next()) |kp| {
                if (!tree.isAlive(kp.*)) {
                    dead = kp.*;
                    break;
                }
            }
            if (dead) |dm| {
                _ = self.virtual_totals.remove(dm);
            } else break;
        }
        core.table.tidy(&self.offsets);
        core.table.tidy(&self.offsets_x);
        core.table.tidy(&self.virtual_totals);
    }

    pub fn isScrollableKind(kind: ui.ids.ComponentKindId) bool {
        return kind == .scroll or kind == .virtual_list;
    }

    pub fn scrollDirectionOf(tree: *const ui.tree.MountTree, mount: ui.ids.MountId) ui.props.ScrollDirection {
        const hn = tree.resolveConst(mount) orelse return .vertical;
        if (hn.kindId() == .virtual_list) return .vertical;
        if (tree.getPropsConst(mount)) |np| {
            for (np.items.items) |prop| {
                if (prop.tag == .scroll_direction and prop.value == .scroll_dir_val) {
                    return prop.value.scroll_dir_val;
                }
            }
        }
        return .vertical;
    }

    pub fn localPropOffsetOf(
        tree: *const ui.tree.MountTree,
        motions: *const motion.engine.MotionEngine,
        mount: ui.ids.MountId,
    ) core.geometry.Point {
        var ox: f32 = 0;
        var oy: f32 = 0;
        if (tree.getPropsConst(mount)) |np| {
            for (np.items.items) |prop| {
                if (prop.tag == .translate_x and prop.value == .f32_val) ox += prop.value.f32_val;
                if (prop.tag == .translate_y and prop.value == .f32_val) oy += prop.value.f32_val;
            }
        }
        // Skip linear track/settled scans completely when motion engine is empty!
        if (motions.tracks.items.len > 0 or motions.settled_poses.count() > 0) {
            ox += @floatCast(motions.channelOffsetOf(mount, .translate_x));
            oy += @floatCast(motions.channelOffsetOf(mount, .translate_y));
        }
        return core.geometry.Point.init(ox, oy);
    }

    pub fn nearestScrollAncestor(tree: *const ui.tree.MountTree, start: ui.ids.MountId) ?ui.ids.MountId {
        var cur = start;
        var guard: usize = 0;
        while (cur.isValid() and guard < 128) : (guard += 1) {
            const hn = tree.resolveConst(cur) orelse return null;
            if (isScrollableKind(hn.kindId())) return cur;
            if (hn.parent == ui.hot_node.none_slot) return null;
            const p = tree.hot.items[hn.parent];
            cur = ui.ids.MountId.init(hn.parent, p.generation);
        }
        return null;
    }

    pub fn maxScrollFor(
        self: *const ScrollController,
        tree: *const ui.tree.MountTree,
        motions: *const motion.engine.MotionEngine,
        mount: ui.ids.MountId,
    ) f32 {
        const hn = tree.resolveConst(mount) orelse return 0;
        if (!isScrollableKind(hn.kindId())) return 0;
        if (scrollDirectionOf(tree, mount) == .horizontal) return 0;
        if (self.virtual_totals.get(mount)) |vt| {
            return @max(0.0, vt - hn.rect.size.height);
        }
        var pad_bottom: f32 = 0;
        if (tree.getPropsConst(mount)) |np| {
            for (np.items.items) |prop| {
                if (prop.tag == .padding and prop.value == .insets) pad_bottom = prop.value.insets.bottom;
            }
        }
        const has_motion = motions.tracks.items.len > 0 or motions.settled_poses.count() > 0;
        var content_bottom: f32 = 0;
        var child = hn.first_child;
        while (child != ui.hot_node.none_slot) {
            const cn = tree.hot.items[child];
            if (cn.isVisible() and (cn.flags & ui.hot_node.HotNode.flag_portal) == 0) {
                const cid = ui.ids.MountId.init(child, cn.generation);
                const off_y = if (has_motion) localPropOffsetOf(tree, motions, cid).y else blk: {
                    var ty: f32 = 0;
                    if (tree.getPropsConst(cid)) |np| {
                        for (np.items.items) |prop| {
                            if (prop.tag == .translate_y and prop.value == .f32_val) ty += prop.value.f32_val;
                        }
                    }
                    break :blk ty;
                };
                const bottom = cn.rect.origin.y + off_y + cn.rect.size.height;
                if (bottom > content_bottom) content_bottom = bottom;
            }
            child = cn.next_sibling;
        }
        return @max(0.0, content_bottom + pad_bottom - hn.rect.size.height);
    }

    /// Cached version of `maxScrollFor` avoiding O(children) scans across warm
    /// scroll/hover frames when topology, layout, and motion state are unchanged.
    pub fn maxScrollForCached(
        self: *ScrollController,
        tree: *const ui.tree.MountTree,
        motions: *const motion.engine.MotionEngine,
        mount: ui.ids.MountId,
    ) f32 {
        const hn = tree.resolveConst(mount) orelse return 0;
        if (!isScrollableKind(hn.kindId())) return 0;
        if (self.virtual_totals.get(mount)) |vt| {
            if (scrollDirectionOf(tree, mount) == .horizontal) return 0;
            return @max(0.0, vt - hn.rect.size.height);
        }
        const can_cache = motions.tracks.items.len == 0 and
            motions.settled_poses.count() == 0 and
            !tree.dirty_summary.contains(.layout) and
            !tree.dirty_summary.contains(.measure) and
            !tree.dirty_summary.contains(.composite) and
            !tree.dirty_summary.contains(.visibility);
        if (can_cache) {
            if (self.cached_max_y.get(mount)) |c| {
                if (c.tree_version == tree.version and @abs(c.view_dim - hn.rect.size.height) < 0.01) {
                    return c.val;
                }
            }
        }
        const computed = self.maxScrollFor(tree, motions, mount);
        if (can_cache) {
            self.cached_max_y.put(self.allocator, mount, .{
                .tree_version = tree.version,
                .view_dim = hn.rect.size.height,
                .val = computed,
            }) catch {};
        }
        return computed;
    }

    pub fn maxScrollXFor(
        self: *const ScrollController,
        tree: *const ui.tree.MountTree,
        motions: *const motion.engine.MotionEngine,
        mount: ui.ids.MountId,
    ) f32 {
        _ = self;
        const hn = tree.resolveConst(mount) orelse return 0;
        if (hn.kindId() != .scroll) return 0;
        if (scrollDirectionOf(tree, mount) == .vertical) return 0;
        var pad_right: f32 = 0;
        if (tree.getPropsConst(mount)) |np| {
            for (np.items.items) |prop| {
                if (prop.tag == .padding and prop.value == .insets) pad_right = prop.value.insets.right;
            }
        }
        const has_motion = motions.tracks.items.len > 0 or motions.settled_poses.count() > 0;
        var content_right: f32 = 0;
        var child = hn.first_child;
        while (child != ui.hot_node.none_slot) {
            const cn = tree.hot.items[child];
            if (cn.isVisible() and (cn.flags & ui.hot_node.HotNode.flag_portal) == 0) {
                const cid = ui.ids.MountId.init(child, cn.generation);
                const off_x = if (has_motion) localPropOffsetOf(tree, motions, cid).x else blk: {
                    var tx: f32 = 0;
                    if (tree.getPropsConst(cid)) |np| {
                        for (np.items.items) |prop| {
                            if (prop.tag == .translate_x and prop.value == .f32_val) tx += prop.value.f32_val;
                        }
                    }
                    break :blk tx;
                };
                const right = cn.rect.origin.x + off_x + cn.rect.size.width;
                if (right > content_right) content_right = right;
            }
            child = cn.next_sibling;
        }
        return @max(0.0, content_right + pad_right - hn.rect.size.width);
    }

    pub fn getOffset(self: *const ScrollController, mount: ui.ids.MountId) f32 {
        return self.offsets.get(mount) orelse 0.0;
    }

    pub fn getOffsetX(self: *const ScrollController, mount: ui.ids.MountId) f32 {
        return self.offsets_x.get(mount) orelse 0.0;
    }

    pub fn setOffsetXClamped(
        self: *ScrollController,
        tree: *const ui.tree.MountTree,
        motions: *const motion.engine.MotionEngine,
        mount: ui.ids.MountId,
        raw_offset: f32,
    ) !bool {
        const max_s = self.maxScrollXFor(tree, motions, mount);
        const cur = self.getOffsetX(mount);
        const next = std.math.clamp(raw_offset, 0.0, max_s);
        if (@abs(next - cur) < 0.001) return false;
        try self.offsets_x.put(self.allocator, mount, next);
        self.scroll_events += 1;
        return true;
    }

    pub fn scrollByX(
        self: *ScrollController,
        tree: *const ui.tree.MountTree,
        motions: *const motion.engine.MotionEngine,
        scroll_mount: ui.ids.MountId,
        delta_x: f32,
    ) !f32 {
        const max_s = self.maxScrollXFor(tree, motions, scroll_mount);
        const cur = self.getOffsetX(scroll_mount);
        const next = std.math.clamp(cur + delta_x, 0.0, max_s);
        const consumed = next - cur;
        if (@abs(consumed) < 0.001) return 0.0;
        try self.offsets_x.put(self.allocator, scroll_mount, next);
        self.scroll_events += 1;
        return consumed;
    }

    pub fn scrollChainXFrom(
        self: *ScrollController,
        tree: *const ui.tree.MountTree,
        motions: *const motion.engine.MotionEngine,
        start: ui.ids.MountId,
        delta_x: f32,
    ) !f32 {
        var remaining = delta_x;
        var total_consumed: f32 = 0;
        var cur = start;
        var guard: usize = 0;
        while (cur.isValid() and @abs(remaining) > 0.001 and guard < 128) : (guard += 1) {
            const hn = tree.resolveConst(cur) orelse break;
            if (hn.kindId() == .scroll) {
                const c = try self.scrollByX(tree, motions, cur, remaining);
                remaining -= c;
                total_consumed += c;
            }
            if (hn.parent == ui.hot_node.none_slot) break;
            const p = tree.hot.items[hn.parent];
            cur = ui.ids.MountId.init(hn.parent, p.generation);
        }
        return total_consumed;
    }

    pub fn setOffsetClamped(
        self: *ScrollController,
        tree: *const ui.tree.MountTree,
        motions: *const motion.engine.MotionEngine,
        mount: ui.ids.MountId,
        raw_offset: f32,
    ) !bool {
        const max_s = self.maxScrollFor(tree, motions, mount);
        const cur = self.getOffset(mount);
        const next = std.math.clamp(raw_offset, 0.0, max_s);
        if (@abs(next - cur) < 0.001) return false;
        try self.offsets.put(self.allocator, mount, next);
        self.scroll_events += 1;
        return true;
    }

    pub fn scrollBy(
        self: *ScrollController,
        tree: *const ui.tree.MountTree,
        motions: *const motion.engine.MotionEngine,
        scroll_mount: ui.ids.MountId,
        delta_y: f32,
    ) !f32 {
        const max_s = self.maxScrollForCached(tree, motions, scroll_mount);
        const cur = self.getOffset(scroll_mount);
        const next = std.math.clamp(cur + delta_y, 0.0, max_s);
        const consumed = next - cur;
        if (@abs(consumed) < 0.001) return 0.0;
        try self.offsets.put(self.allocator, scroll_mount, next);
        self.scroll_events += 1;
        return consumed;
    }

    /// Explicit scroll chaining policy: wheel delta keeps fractional precision
    /// (`wheel_dy * 40.0` logical px) and chains any unconsumed residual upward
    /// to enclosing `.scroll` / `.virtual_list` ancestors.
    pub fn scrollChainFrom(
        self: *ScrollController,
        tree: *const ui.tree.MountTree,
        motions: *const motion.engine.MotionEngine,
        start: ui.ids.MountId,
        delta_y: f32,
    ) !f32 {
        var remaining = delta_y;
        var total_consumed: f32 = 0;
        var cur = start;
        var guard: usize = 0;
        while (cur.isValid() and @abs(remaining) > 0.001 and guard < 128) : (guard += 1) {
            const hn = tree.resolveConst(cur) orelse break;
            if (isScrollableKind(hn.kindId())) {
                const c = try self.scrollBy(tree, motions, cur, remaining);
                remaining -= c;
                total_consumed += c;
            }
            if (hn.parent == ui.hot_node.none_slot) break;
            const p = tree.hot.items[hn.parent];
            cur = ui.ids.MountId.init(hn.parent, p.generation);
        }
        return total_consumed;
    }

    pub fn spanInScrollAncestor(
        self: *const ScrollController,
        tree: *const ui.tree.MountTree,
        motions: *const motion.engine.MotionEngine,
        target: ui.ids.MountId,
        ancestor_scroll: ui.ids.MountId,
    ) ?ScrollSpan {
        const target_hn = tree.resolveConst(target) orelse return null;
        const target_off = localPropOffsetOf(tree, motions, target);
        var top: f32 = target_hn.rect.origin.y + target_off.y;
        var bottom: f32 = top + target_hn.rect.size.height;

        var slot = target_hn.parent;
        var guard: usize = 0;
        while (slot != ui.hot_node.none_slot and guard < 128) : (guard += 1) {
            const pn = tree.hot.items[slot];
            const pid = ui.ids.MountId.init(slot, pn.generation);
            if (pid.eql(ancestor_scroll)) {
                const max_s = self.maxScrollFor(tree, motions, ancestor_scroll);
                const cur_s = std.math.clamp(self.getOffset(ancestor_scroll), 0.0, max_s);
                return .{
                    .top = top,
                    .bottom = bottom,
                    .view_h = pn.rect.size.height,
                    .scroll_y = cur_s,
                    .max_scroll = max_s,
                };
            }
            if (isScrollableKind(pn.kindId())) {
                const inner_max = self.maxScrollFor(tree, motions, pid);
                const inner_s = std.math.clamp(self.getOffset(pid), 0.0, inner_max);
                top -= inner_s;
                bottom -= inner_s;
            }
            const poff = localPropOffsetOf(tree, motions, pid);
            top += pn.rect.origin.y + poff.y;
            bottom += pn.rect.origin.y + poff.y;
            slot = pn.parent;
        }
        return null;
    }

    pub fn isMountVisibleInScrollAncestors(
        self: *const ScrollController,
        tree: *const ui.tree.MountTree,
        motions: *const motion.engine.MotionEngine,
        target: ui.ids.MountId,
    ) bool {
        const hn = tree.resolveConst(target) orelse return false;
        var slot = hn.parent;
        var guard: usize = 0;
        while (slot != ui.hot_node.none_slot and guard < 128) : (guard += 1) {
            const pn = tree.hot.items[slot];
            const pid = ui.ids.MountId.init(slot, pn.generation);
            if (isScrollableKind(pn.kindId())) {
                const span = self.spanInScrollAncestor(tree, motions, target, pid) orelse return false;
                const vis_top = span.top - span.scroll_y;
                const vis_bottom = span.bottom - span.scroll_y;
                const item_h = span.bottom - span.top;
                if (item_h >= span.view_h) {
                    if (vis_bottom <= 0.5 or vis_top >= span.view_h - 0.5) return false;
                } else if (vis_top < -1.0 or vis_bottom > span.view_h + 1.0) {
                    return false;
                }
            }
            slot = pn.parent;
        }
        return true;
    }

    pub fn revealMount(
        self: *ScrollController,
        tree: *const ui.tree.MountTree,
        motions: *const motion.engine.MotionEngine,
        target: ui.ids.MountId,
    ) !bool {
        const hn = tree.resolveConst(target) orelse return false;
        const focus_margin: f32 = 6.0;
        var moved = false;
        var slot = hn.parent;
        var guard: usize = 0;
        while (slot != ui.hot_node.none_slot and guard < 128) : (guard += 1) {
            const pn = tree.hot.items[slot];
            const pid = ui.ids.MountId.init(slot, pn.generation);
            if (isScrollableKind(pn.kindId())) {
                if (self.spanInScrollAncestor(tree, motions, target, pid)) |span| {
                    const item_h = span.bottom - span.top;
                    var next_s = span.scroll_y;
                    if (item_h + 2.0 * focus_margin >= span.view_h) {
                        next_s = span.top;
                    } else if (span.top - focus_margin < span.scroll_y) {
                        next_s = span.top - focus_margin;
                    } else if (span.bottom + focus_margin > span.scroll_y + span.view_h) {
                        next_s = span.bottom + focus_margin - span.view_h;
                    }
                    next_s = std.math.clamp(next_s, 0.0, span.max_scroll);
                    if (@abs(next_s - span.scroll_y) >= 0.01) {
                        try self.offsets.put(self.allocator, pid, next_s);
                        self.scroll_events += 1;
                        moved = true;
                    }
                }
            }
            slot = pn.parent;
        }
        return moved;
    }
};
