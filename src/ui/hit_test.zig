//! Geometric hit-testing over `MountTree` and `PortalRegistry`.
//! Respects visibility, clipping bounds, `pointer_transparent`, exiting layers
//! (never hit-testable!), reverse paint order (frontmost child wins), and
//! portals rendered above clipping ancestors.
const std = @import("std");
const core = @import("../core/root.zig");
const ids = @import("ids.zig");
const hot_node = @import("hot_node.zig");
const tree_mod = @import("tree.zig");
const portal_mod = @import("portal.zig");

pub const HitResult = struct {
    mount: ids.RoutedMount,
    local_point: core.geometry.Point,
    window_rect: core.geometry.Rect,
    actionable: bool,
};

fn isPointerTransparent(tree: *const tree_mod.MountTree, mount: ids.MountId) bool {
    const np = tree.getPropsConst(mount) orelse return false;
    for (np.items.items) |prop| {
        if (prop.tag == .pointer_transparent and prop.value == .bool_val) return prop.value.bool_val;
    }
    return false;
}

fn clipsBounds(tree: *const tree_mod.MountTree, mount: ids.MountId) bool {
    const np = tree.getPropsConst(mount) orelse return false;
    for (np.items.items) |prop| {
        if (prop.tag == .clip_mode and prop.value == .clip_val) return prop.value.clip_val != .none;
    }
    return false;
}

fn hitSubtree(
    tree: *const tree_mod.MountTree,
    mount: ids.MountId,
    pt: core.geometry.Point,
    parent_origin: core.geometry.Point,
) ?HitResult {
    const hn = tree.resolveConst(mount) orelse return null;
    if (!hn.isVisible() or hn.isExiting()) return null;

    const abs_rect = core.geometry.Rect.init(
        parent_origin.x + hn.rect.origin.x,
        parent_origin.y + hn.rect.origin.y,
        hn.rect.size.width,
        hn.rect.size.height,
    );
    const inside = abs_rect.contains(pt);
    if (clipsBounds(tree, mount) and !inside) return null;

    // Test children in reverse sibling order (last child paints on top).
    var child_slot = hn.last_child;
    while (child_slot != hot_node.none_slot) {
        const cn = tree.hot.items[child_slot];
        const cid = ids.MountId.init(child_slot, cn.generation);
        if (hitSubtree(tree, cid, pt, abs_rect.origin)) |deep| {
            return deep;
        }
        child_slot = cn.prev_sibling;
    }

    if (inside and !isPointerTransparent(tree, mount)) {
        const np = tree.getPropsConst(mount);
        return .{
            .mount = ids.RoutedMount.init(tree.namespace, mount),
            .local_point = core.geometry.Point.init(pt.x - abs_rect.origin.x, pt.y - abs_rect.origin.y),
            .window_rect = abs_rect,
            .actionable = if (np) |p| p.actionable else false,
        };
    }
    return null;
}

/// Hit-test window-space point `pt`, checking portals front-to-back first.
pub fn hitTest(
    tree: *const tree_mod.MountTree,
    portals: ?*const portal_mod.PortalRegistry,
    pt: core.geometry.Point,
) ?HitResult {
    if (portals) |reg| {
        const order = reg.paintOrder();
        var i = order.len;
        while (i > 0) {
            i -= 1;
            if (hitSubtree(tree, order[i].content_mount, pt, core.geometry.Point.zero)) |hit| {
                return hit;
            }
        }
    }
    return hitSubtree(tree, tree.root_id, pt, core.geometry.Point.zero);
}

test "hit test respects frontmost child, clip bounds, pointer_transparent, and portals" {
    const reactive = @import("../reactive/root.zig");
    var g = reactive.Graph.init(std.testing.allocator);
    defer g.deinit();
    var scopes = reactive.ScopeTree.init(&g);
    defer scopes.deinit();
    var tree = try tree_mod.MountTree.init(std.testing.allocator, 1, &g, &scopes);
    defer tree.deinit();

    tree.resolve(tree.root_id).?.rect = core.geometry.Rect.init(0, 0, 400, 300);
    const clip_box = try tree.allocMount(.panel, ids.Key.name("clip"), .none);
    tree.resolve(clip_box).?.rect = core.geometry.Rect.init(10, 10, 100, 100);
    try tree.getProps(clip_box).?.items.append(std.testing.allocator, .{ .tag = .clip_mode, .value = .{ .clip_val = .bounds } });
    try tree.appendChild(tree.root_id, clip_box);

    const overflow_child = try tree.allocMount(.button, ids.Key.name("btn"), .none);
    tree.resolve(overflow_child).?.rect = core.geometry.Rect.init(120, 0, 50, 50); // outside clip!
    try tree.appendChild(clip_box, overflow_child);

    // Clipped outside parent -> misses button and hits root.
    const miss = hitTest(&tree, null, core.geometry.Point.init(140, 20)).?;
    try std.testing.expect(miss.mount.id.eql(tree.root_id));

    // Transparent overlay passes hit straight through.
    const glass = try tree.allocMount(.layer, ids.Key.name("glass"), .none);
    tree.resolve(glass).?.rect = core.geometry.Rect.init(10, 10, 100, 100);
    try tree.getProps(glass).?.items.append(std.testing.allocator, .{ .tag = .pointer_transparent, .value = .{ .bool_val = true } });
    try tree.appendChild(tree.root_id, glass);
    const pass_through = hitTest(&tree, null, core.geometry.Point.init(50, 50)).?;
    try std.testing.expect(pass_through.mount.id.eql(clip_box));

    // Portal above clip receives hits outside clip area!
    var portals = portal_mod.PortalRegistry.init(std.testing.allocator);
    defer portals.deinit();
    const pop = try tree.allocMount(.panel, ids.Key.name("pop"), .none);
    tree.resolve(pop).?.rect = core.geometry.Rect.init(200, 200, 80, 60);
    _ = try portals.mount(clip_box, pop, 10);
    const portal_hit = hitTest(&tree, &portals, core.geometry.Point.init(220, 220)).?;
    try std.testing.expect(portal_hit.mount.id.eql(pop));
}
