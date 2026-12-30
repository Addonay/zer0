//! Sticky children (`ContainerOptions.sticky`): a node that stays at the top
//! edge of the scroll area it is in while its parent is in view, and is pushed
//! away by the parent's end, like CSS `position: sticky; top: 0` (PLAN D.3,
//! spec/09 "sticky headers").
//!
//! Layout is untouched: the node keeps its place in the flow, and painting
//! and picking move it by `shift`, so it covers the rows scrolling under it.
const std = @import("std");
const ui = @import("../ui/root.zig");
const motion = @import("../motion/root.zig");
const input_mod = @import("input.zig");

const MountId = ui.ids.MountId;

pub fn isSticky(tree: *const ui.MountTree, mount: MountId) bool {
    const v = tree.propOf(mount, .sticky) orelse return false;
    return v.bool_val;
}

/// How far down `mount` is drawn from its laid-out place to stay in view.
/// 0 for a node that is not sticky or not in a scroll area.
pub fn shift(
    tree: *const ui.MountTree,
    scroll: *const input_mod.ScrollController,
    motions: *const motion.engine.MotionEngine,
    mount: MountId,
) f32 {
    if (!isSticky(tree, mount)) return 0;
    const hn = tree.resolveConst(mount) orelse return 0;
    if (hn.parent == ui.hot_node.none_slot) return 0;

    // Top of the node, and the bottom of its parent, in the coordinates of
    // the scroll area's content.
    var top = hn.rect.origin.y;
    var parent_bottom: f32 = std.math.inf(f32);
    var slot = hn.parent;
    var first = true;
    var guard: usize = 0;
    while (slot != ui.hot_node.none_slot and guard < 256) : (guard += 1) {
        const pn = tree.hot.items[slot];
        const pid = MountId.init(slot, pn.generation);
        if (input_mod.ScrollController.isScrollableKind(pn.kindId())) {
            if (input_mod.ScrollController.scrollDirectionOf(tree, pid) == .horizontal) return 0;
            const max = scroll.maxScrollFor(tree, motions, pid);
            const at = std.math.clamp(scroll.getOffset(pid), 0, max);
            const bottom_limit = if (first) std.math.inf(f32) else parent_bottom;
            var want = @max(top, at);
            want = @min(want, bottom_limit - hn.rect.size.height);
            return @max(0, want - top);
        }
        if ((pn.flags & ui.hot_node.HotNode.flag_portal) != 0) return 0;
        if (first) {
            parent_bottom = pn.rect.size.height;
            first = false;
        }
        top += pn.rect.origin.y;
        parent_bottom += pn.rect.origin.y;
        slot = pn.parent;
    }
    return 0;
}
