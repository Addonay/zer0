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
    snapshot_id: ids.SnapshotId = @fromBackingInt(@intCast(1)),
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

    const Frame = union(enum) {
        enter: struct {
            mount: ui.ids.MountId,
            parent_t: ids.TransformId,
            parent_c: ids.ClipId,
            parent_e: ids.EffectId,
        },
        exit_group: struct {
            mount: ui.ids.MountId,
            transform: ids.TransformId,
            clip: ids.ClipId,
            effect: ids.EffectId,
            opacity: f32,
        },
    };
    var stack: std.ArrayList(Frame) = .empty;
    defer stack.deinit(allocator);
    try stack.append(allocator, .{ .enter = .{
        .mount = tree.root_id,
        .parent_t = snap.transforms.root_id,
        .parent_c = snap.clips.root_id,
        .parent_e = snap.effects.root_id,
    } });

    while (stack.pop()) |item| {
        switch (item) {
            .exit_group => |eg| {
                try snap.paint.emit(.{
                    .kind = .group_pop,
                    .transform = eg.transform,
                    .clip = eg.clip,
                    .effect = eg.effect,
                    .local_bounds = geometry.Rect.zero,
                    .ink_bounds = .{ .rect = geometry.Rect.zero },
                    .group_opacity = eg.opacity,
                    .mount = eg.mount,
                });
                continue;
            },
            .enter => |fr| {
                const hn = tree.resolveConst(fr.mount) orelse continue;
                if (!hn.isVisible()) continue;

                const tx = try snap.transforms.add(fr.parent_t, geometry.Mat4.translation(hn.rect.origin.x, hn.rect.origin.y, 0));
                var clip_id = fr.parent_c;
                var eff_id = fr.parent_e;

                var bg_col = color_space.LinearPremul.transparent;
                var border_col = color_space.LinearPremul.transparent;
                var border_w: f32 = 0;
                var radius: f32 = 0;
                var clip_mode: ui.props.ClipMode = .none;
                var clip_radius: f32 = 0;
                var opacity: f32 = 1.0;
                var blur_sigma: f64 = 0;
                var shadow_sigma: f64 = 0;
                if (tree.getPropsConst(fr.mount)) |np| {
                    for (np.items.items) |prop| {
                        switch (prop.tag) {
                            .background_color => if (prop.value == .color) {
                                const c = prop.value.color;
                                bg_col = color_space.LinearPremul.fromSrgb(c.r, c.g, c.b, c.a);
                            },
                            .border_color => if (prop.value == .color) {
                                const c = prop.value.color;
                                border_col = color_space.LinearPremul.fromSrgb(c.r, c.g, c.b, c.a);
                            },
                            .border_width => border_w = prop.value.f32_val,
                            .corner_radius => radius = prop.value.f32_val,
                            .opacity => opacity = prop.value.f32_val,
                            .clip_mode => clip_mode = prop.value.clip_val,
                            .clip_radius => clip_radius = prop.value.f32_val,
                            .blur_radius => blur_sigma = prop.value.f32_val,
                            .shadow_radius => shadow_sigma = prop.value.f32_val,
                            else => {},
                        }
                    }
                }

                const local_rect = geometry.Rect.init(0, 0, hn.rect.size.width, hn.rect.size.height);
                if (clip_mode != .none) {
                    const eff_r = if (clip_radius > 0) clip_radius else radius;
                    const ckind: @import("clip_tree.zig").ClipKind = if (clip_mode == .rounded or eff_r > 0) .rounded_rect else .rect;
                    clip_id = try snap.clips.add(fr.parent_c, tx, ckind, .{
                        .rect = local_rect,
                        .radii = geometry.CornerRadii.uniform(eff_r),
                    });
                }

                // Chain both opacity and backdrop blur independently when both are set.
                const has_opacity_group = opacity < 0.9999;
                if (has_opacity_group) {
                    eff_id = try snap.effects.add(eff_id, .{ .opacity = opacity });
                }
                if (blur_sigma > 0) {
                    eff_id = try snap.effects.add(eff_id, .{ .backdrop_blur = blur_sigma });
                }

                _ = try snap.addLayer(.{
                    .id = ids.SceneNodeId.init(0, fr.mount.generation),
                    .mount = fr.mount,
                    .transform_id = tx,
                    .x = hn.rect.origin.x,
                    .y = hn.rect.origin.y,
                    .width = hn.rect.size.width,
                    .height = hn.rect.size.height,
                    .opacity = opacity,
                });

                if (has_opacity_group) {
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
                    // Push matching exit marker BEFORE children so LIFO pops it AFTER all descendants.
                    try stack.append(allocator, .{ .exit_group = .{
                        .mount = fr.mount,
                        .transform = tx,
                        .clip = clip_id,
                        .effect = eff_id,
                        .opacity = opacity,
                    } });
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
                if (shadow_sigma > 0) {
                    try snap.paint.emit(.{
                        .kind = .shadow,
                        .transform = tx,
                        .clip = clip_id,
                        .effect = eff_id,
                        .local_bounds = local_rect,
                        .ink_bounds = geometry.InkBounds.fromRect(local_rect).expand(geometry.InkBounds.blurHaloPx(shadow_sigma, opts.scale_factor)),
                        .radii = geometry.CornerRadii.uniform(radius),
                        .color = color_space.LinearPremul.fromSrgb(0, 0, 0, 0.35),
                        .blur_sigma = shadow_sigma,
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
                if (border_w > 0 and border_col.a > 0) {
                    try snap.paint.emit(.{
                        .kind = .border,
                        .transform = tx,
                        .clip = clip_id,
                        .effect = eff_id,
                        .local_bounds = local_rect,
                        .ink_bounds = geometry.InkBounds.fromRect(local_rect).expand(1.0),
                        .radii = geometry.CornerRadii.uniform(radius),
                        .border_width = border_w,
                        .color = border_col,
                        .mount = fr.mount,
                    });
                }

                // Push children in reverse sibling order so LIFO stack emits in forward painter order.
                var cslot = hn.last_child;
                while (cslot != ui.hot_node.none_slot) {
                    const cn = tree.hot.items[cslot];
                    try stack.append(allocator, .{ .enter = .{
                        .mount = ui.ids.MountId.init(cslot, cn.generation),
                        .parent_t = tx,
                        .parent_c = clip_id,
                        .parent_e = eff_id,
                    } });
                    cslot = cn.prev_sibling;
                }
            },
        }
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

    // Verify balanced group_push / group_pop and simultaneous opacity + blur.
    const grp = try tree.allocMount(.panel, ui.ids.Key.name("g"), .none);
    try tree.appendChild(panel, grp);
    tree.resolve(grp).?.rect = geometry.Rect.init(4, 4, 80, 40);
    try tree.getProps(grp).?.items.append(std.testing.allocator, .{ .tag = .opacity, .value = .{ .f32_val = 0.5 } });
    try tree.getProps(grp).?.items.append(std.testing.allocator, .{ .tag = .blur_radius, .value = .{ .f32_val = 6.0 } });

    const leaf = try tree.allocMount(.panel, ui.ids.Key.name("leaf"), .none);
    try tree.appendChild(grp, leaf);
    tree.resolve(leaf).?.rect = geometry.Rect.init(0, 0, 20, 20);
    try tree.getProps(leaf).?.items.append(std.testing.allocator, .{
        .tag = .background_color,
        .value = .{ .color = @import("../core/root.zig").color.Rgba.white },
    });

    var snap2 = try buildFromMountTree(std.testing.allocator, &tree, .{
        .viewport = geometry.Rect.init(0, 0, 800, 600),
        .scale_factor = 1.0,
    });
    defer snap2.deinit();

    var depth: i32 = 0;
    var saw_blur = false;
    var saw_push = false;
    var saw_pop = false;
    for (snap2.paint.ops.items) |op| {
        if (op.kind == .group_push) {
            depth += 1;
            saw_push = true;
        } else if (op.kind == .group_pop) {
            depth -= 1;
            saw_pop = true;
            try std.testing.expect(depth >= 0);
        } else if (op.kind == .backdrop_blur) {
            saw_blur = true;
            try std.testing.expect(depth == 1);
        }
    }
    try std.testing.expect(saw_push and saw_pop and saw_blur);
    try std.testing.expectEqual(@as(i32, 0), depth);
    try std.testing.expect(snap2.layers.items[0].transform_id.isValid());
}
