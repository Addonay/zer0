//! Bridge converting a laid-out `ui.MountTree` into a coherent `SceneSnapshot`
//! with transform, clip, effect nodes, and painter-ordered paint records.
const std = @import("std");
const ui = @import("../ui/root.zig");
const ids = @import("ids.zig");
const color_space = @import("color_space.zig");
const geometry = @import("geometry.zig");
const snapshot_mod = @import("snapshot.zig");
const paint_record = @import("paint_record.zig");

pub const BuildOptions = struct {
    viewport: geometry.Rect,
    scale_factor: f64 = 1.0,
    snapshot_id: ids.SnapshotId = @enumFromInt(1),
    version: ids.SceneVersion = .{ .device = 1, .surface = 1, .scene = 1, .sequence = 0 },
};

/// Convert live visible nodes in `tree` into a self-contained `SceneSnapshot`.
pub fn buildFromMountTree(
    allocator: std.mem.Allocator,
    tree: *const ui.tree.MountTree,
    opts: BuildOptions,
) !snapshot_mod.SceneSnapshot {
    var snap = try snapshot_mod.SceneSnapshot.init(
        allocator,
        opts.snapshot_id,
        opts.version,
        opts.viewport,
        opts.scale_factor,
    );
    errdefer snap.deinit();

    const Frame = struct {
        mount: ui.ids.MountId,
        parent_t: ids.TransformId,
        parent_c: ids.ClipId,
        parent_e: ids.EffectId,
    };
    var stack: std.ArrayList(Frame) = .empty;
    defer stack.deinit(allocator);
    try stack.append(allocator, .{
        .mount = tree.root_id,
        .parent_t = snap.transforms.root_id,
        .parent_c = snap.clips.root_id,
        .parent_e = snap.effects.root_id,
    });

    while (stack.pop()) |fr| {
        const hn = tree.resolveConst(fr.mount) orelse continue;
        if (!hn.isVisible()) continue;

        const tx = try snap.transforms.add(fr.parent_t, geometry.Mat4.translation(hn.rect.origin.x, hn.rect.origin.y, 0));
        var clip_id = fr.parent_c;
        var eff_id = fr.parent_e;

        var bg_col = color_space.LinearPremul.transparent;
        var radius: f32 = 0;
        var opacity: f32 = 1.0;
        var clips_bounds = false;
        var blur_sigma: f64 = 0;
        if (tree.getPropsConst(fr.mount)) |np| {
            for (np.items.items) |prop| {
                switch (prop.tag) {
                    .background_color => {
                        const c = prop.value.color;
                        bg_col = color_space.LinearPremul.fromSrgb(c.r, c.g, c.b, c.a);
                    },
                    .corner_radius => radius = prop.value.f32_val,
                    .opacity => opacity = prop.value.f32_val,
                    .clip_mode => clips_bounds = prop.value.clip_val != .none,
                    .blur_radius => blur_sigma = prop.value.f32_val,
                    else => {},
                }
            }
        }

        const local_rect = geometry.Rect.init(0, 0, hn.rect.size.width, hn.rect.size.height);
        if (clips_bounds) {
            clip_id = try snap.clips.add(fr.parent_c, tx, if (radius > 0) .rounded_rect else .rect, .{
                .rect = local_rect,
                .radii = geometry.CornerRadii.uniform(radius),
            });
        }
        if (opacity < 0.9999) {
            eff_id = try snap.effects.add(fr.parent_e, .{ .opacity = opacity });
        } else if (blur_sigma > 0) {
            eff_id = try snap.effects.add(fr.parent_e, .{ .backdrop_blur = blur_sigma });
        }

        const layer_id = try snap.addLayer(.{
            .id = ids.SceneNodeId.init(0, fr.mount.generation),
            .mount = fr.mount,
            .x = hn.rect.origin.x,
            .y = hn.rect.origin.y,
            .width = hn.rect.size.width,
            .height = hn.rect.size.height,
            .opacity = opacity,
        });
        _ = layer_id;

        if (opacity < 0.9999) {
            try snap.paint.emit(.{
                .kind = .group_push,
                .transform = tx,
                .clip = clip_id,
                .effect = eff_id,
                .local_bounds = geometry.Rect.zero,
                .ink_bounds = .{ .rect = geometry.Rect.zero },
                .group_opacity = opacity,
                .mount = fr.mount,
            });
        }
        if (blur_sigma > 0) {
            try snap.paint.emit(.{
                .kind = .backdrop_blur,
                .transform = tx,
                .clip = clip_id,
                .effect = eff_id,
                .local_bounds = local_rect,
                .ink_bounds = geometry.InkBounds.fromRect(local_rect).expand(geometry.InkBounds.blurHaloPx(blur_sigma, opts.scale_factor)),
                .blur_sigma = blur_sigma,
                .mount = fr.mount,
            });
        }
        if (bg_col.a > 0) {
            if (radius > 0) {
                try snap.paint.emitRoundedRect(tx, clip_id, eff_id, .{
                    .rect = local_rect,
                    .radii = geometry.CornerRadii.uniform(radius),
                }, bg_col, fr.mount);
            } else {
                try snap.paint.emitSolidRect(tx, clip_id, eff_id, local_rect, bg_col, fr.mount);
            }
        }

        // Push children in reverse sibling order so LIFO stack emits in forward painter order.
        var cslot = hn.last_child;
        while (cslot != ui.hot_node.none_slot) {
            const cn = tree.hot.items[cslot];
            try stack.append(allocator, .{
                .mount = ui.ids.MountId.init(cslot, cn.generation),
                .parent_t = tx,
                .parent_c = clip_id,
                .parent_e = eff_id,
            });
            cslot = cn.prev_sibling;
        }
        _ = paint_record.OpKind.rect;
    }

    return snap;
}

test "ui bridge converts MountTree into SceneSnapshot with transforms, rounded rects, and blur ops" {
    const reactive = @import("../reactive/root.zig");
    var g = reactive.Graph.init(std.testing.allocator);
    defer g.deinit();
    var scopes = reactive.ScopeTree.init(&g);
    defer scopes.deinit();
    var tree = try ui.tree.MountTree.init(std.testing.allocator, 1, &g, &scopes);
    defer tree.deinit();

    const panel = try tree.allocMount(.panel, ui.ids.Key.name("p"), .none);
    try tree.appendChild(tree.root_id, panel);
    tree.resolve(panel).?.rect = geometry.Rect.init(20, 30, 200, 120);
    try tree.getProps(panel).?.items.append(std.testing.allocator, .{
        .tag = .background_color,
        .value = .{ .color = @import("../core/root.zig").color.Rgba.white },
    });
    try tree.getProps(panel).?.items.append(std.testing.allocator, .{
        .tag = .corner_radius,
        .value = .{ .f32_val = 12 },
    });

    var snap = try buildFromMountTree(std.testing.allocator, &tree, .{
        .viewport = geometry.Rect.init(0, 0, 800, 600),
        .scale_factor = 2.0,
    });
    defer snap.deinit();
    try std.testing.expectEqual(@as(usize, 1), snap.paint.ops.items.len);
    try std.testing.expectEqual(paint_record.OpKind.rounded_rect, snap.paint.ops.items[0].kind);
    try std.testing.expectEqual(@as(u32, 1600), snap.physicalExtent().width);
}
