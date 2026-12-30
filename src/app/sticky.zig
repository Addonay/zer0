//! Sticky children (`ContainerOptions.sticky`, and the header rows and
//! columns of `View.virtualGrid`): a node that stays at the top (or left)
//! edge of the scroll area it is in while its parent is in view, and is
//! pushed away by the parent's end, like CSS `position: sticky; top: 0`
//! (PLAN D.3, spec/09 "sticky headers").
//!
//! Layout is untouched: the node keeps its place in the flow, and painting
//! and picking move it by `shift`, so it covers what scrolls under it.
const std = @import("std");
const core = @import("../core/root.zig");
const ui = @import("../ui/root.zig");
const motion = @import("../motion/root.zig");
const input_mod = @import("input.zig");

const MountId = ui.ids.MountId;

/// Bits of the `sticky` property.
pub const top: u32 = 1;
pub const left: u32 = 2;

pub fn bitsOf(tree: *const ui.MountTree, mount: MountId) u32 {
    const v = tree.propOf(mount, .sticky) orelse return 0;
    return v.u32_val;
}

pub fn isSticky(tree: *const ui.MountTree, mount: MountId) bool {
    return bitsOf(tree, mount) != 0;
}

/// How far `mount` is drawn from its laid-out place to stay in view: down
/// for `top`, right for `left`. Zero for a node that is not sticky or not in
/// a scroll area.
pub fn shift(
    tree: *const ui.MountTree,
    scroll: *const input_mod.ScrollController,
    motions: *const motion.engine.MotionEngine,
    mount: MountId,
) core.geometry.Point {
    const bits = bitsOf(tree, mount);
    if (bits == 0) return .zero;
    return .init(
        if (bits & left != 0) along(tree, scroll, motions, mount, .x) else 0,
        if (bits & top != 0) along(tree, scroll, motions, mount, .y) else 0,
    );
}

const Axis = enum { x, y };

fn along(
    tree: *const ui.MountTree,
    scroll: *const input_mod.ScrollController,
    motions: *const motion.engine.MotionEngine,
    mount: MountId,
    axis: Axis,
) f32 {
    const hn = tree.resolveConst(mount) orelse return 0;
    if (hn.parent == ui.hot_node.none_slot) return 0;
    const len = if (axis == .y) hn.rect.size.height else hn.rect.size.width;

    // Start of the node, and the end of its parent, in the coordinates of
    // the scroll area's content.
    var start = if (axis == .y) hn.rect.origin.y else hn.rect.origin.x;
    var parent_end: f32 = std.math.inf(f32);
    var slot = hn.parent;
    var first = true;
    var guard: usize = 0;
    while (slot != ui.hot_node.none_slot and guard < 256) : (guard += 1) {
        const pn = tree.hot.items[slot];
        const pid = MountId.init(slot, pn.generation);
        if (input_mod.ScrollController.isScrollableKind(pn.kindId())) {
            const dir = input_mod.ScrollController.scrollDirectionOf(tree, pid);
            const max = switch (axis) {
                .y => if (dir == .horizontal) 0 else scroll.maxScrollFor(tree, motions, pid),
                .x => scroll.maxScrollXFor(tree, motions, pid),
            };
            if (max <= 0) return 0;
            const at = std.math.clamp(if (axis == .y) scroll.getOffset(pid) else scroll.getOffsetX(pid), 0, max);
            const end_limit = if (first) std.math.inf(f32) else parent_end;
            var want = @max(start, at);
            want = @min(want, end_limit - len);
            return @max(0, want - start);
        }
        if ((pn.flags & ui.hot_node.HotNode.flag_portal) != 0) return 0;
        const p_origin = if (axis == .y) pn.rect.origin.y else pn.rect.origin.x;
        if (first) {
            parent_end = if (axis == .y) pn.rect.size.height else pn.rect.size.width;
            first = false;
        }
        start += p_origin;
        parent_end += p_origin;
        slot = pn.parent;
    }
    return 0;
}
