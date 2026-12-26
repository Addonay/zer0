//! Reactive property bridge wiring `zer0.reactive` cells/memos directly to
//! `MountTree` property slots so updating a color or number cell patches only
//! that mount's dirty mask without rebuilding sibling components.
const std = @import("std");
const core = @import("../core/root.zig");
const reactive = @import("../reactive/root.zig");
const ids = @import("ids.zig");
const props_mod = @import("props.zig");
const tree_mod = @import("tree.zig");
const invalidation = @import("invalidation.zig");

/// Attach a reactive binding to `mount`'s `prop` backed by `source_node`.
/// Returns the created `BindingId` owned by `mount`.
pub fn attachPropBinding(
    tree: *tree_mod.MountTree,
    mount: ids.MountId,
    prop: props_mod.PropTag,
    source_node: reactive.ids.NodeId,
) !reactive.ids.BindingId {
    if (!tree.isAlive(mount)) return error.StaleMount;
    const np = tree.getProps(mount) orelse return error.StaleMount;

    const State = struct {
        tree: *tree_mod.MountTree,
        mount: ids.MountId,
        prop: props_mod.PropTag,
        source: reactive.ids.NodeId,
        fn apply(g: *reactive.Graph, _: reactive.ids.NodeId, raw: ?*anyopaque, collector: *reactive.graph.ReadCollector) anyerror!void {
            const s: *@This() = @ptrCast(@alignCast(raw.?));
            const rec = g.resolveNodeConst(s.source) orelse return;
            try collector.record(s.source, rec.value_rev);
            if (!s.tree.isAlive(s.mount)) return;
            const mask = s.prop.dirtyMask();
            invalidation.markDirty(s.tree, s.mount, mask);
            if (s.prop == .number_value) {
                inline for (props_mod.number_types) |N| {
                    if (rec.value.asConstPtr(N)) |val_ptr| {
                        try upsertMountProp(s.tree, s.mount, .{ .tag = .number_value, .value = props_mod.numberValue(N, val_ptr.*) });
                    }
                }
            } else if (rec.value.asConstPtr(core.color.Rgba) != null) {
                if (rec.value.asConstPtr(core.color.Rgba)) |col_ptr| {
                    try upsertMountProp(s.tree, s.mount, .{ .tag = s.prop, .value = .{ .color = col_ptr.* } });
                }
            } else if (s.prop == .translate_x or s.prop == .translate_y or s.prop == .opacity or s.prop == .scale or s.prop == .rotation or s.prop == .slider_value or s.prop == .progress_value) {
                if (rec.value.asConstPtr(f32)) |f_ptr| {
                    try upsertMountProp(s.tree, s.mount, .{ .tag = s.prop, .value = .{ .f32_val = f_ptr.* } });
                }
            } else if (s.prop == .checked) {
                if (rec.value.asConstPtr(bool)) |b_ptr| {
                    const hot_mod = @import("hot_node.zig");
                    if (s.tree.resolve(s.mount)) |hn| {
                        if (b_ptr.*) hn.flags |= hot_mod.HotNode.flag_checked else hn.flags &= ~hot_mod.HotNode.flag_checked;
                    }
                    try upsertMountProp(s.tree, s.mount, .{ .tag = .checked, .value = .{ .bool_val = b_ptr.* } });
                }
            } else if (s.prop == .selected) {
                if (rec.value.asConstPtr(bool)) |b_ptr| {
                    const hot_mod = @import("hot_node.zig");
                    if (s.tree.resolve(s.mount)) |hn| {
                        if (b_ptr.*) hn.flags |= hot_mod.HotNode.flag_selected else hn.flags &= ~hot_mod.HotNode.flag_selected;
                    }
                    try upsertMountProp(s.tree, s.mount, .{ .tag = .selected, .value = .{ .bool_val = b_ptr.* } });
                }
            } else if (s.prop == .visible) {
                if (rec.value.asConstPtr(bool)) |b_ptr| {
                    const hot_mod = @import("hot_node.zig");
                    if (s.tree.resolve(s.mount)) |hn| {
                        if (b_ptr.*) hn.flags |= hot_mod.HotNode.flag_visible else hn.flags &= ~hot_mod.HotNode.flag_visible;
                    }
                    try upsertMountProp(s.tree, s.mount, .{ .tag = .visible, .value = .{ .bool_val = b_ptr.* } });
                }
            } else if (s.prop == .enabled) {
                if (rec.value.asConstPtr(bool)) |b_ptr| {
                    const hot_mod = @import("hot_node.zig");
                    if (s.tree.resolve(s.mount)) |hn| {
                        if (b_ptr.*) {
                            hn.flags |= hot_mod.HotNode.flag_enabled;
                            switch (hn.kindId()) {
                                .button, .control, .panel, .input, .checkbox, .toggle_switch, .radio, .slider, .tab, .option_row => {
                                    hn.flags |= hot_mod.HotNode.flag_focusable;
                                },
                                else => {},
                            }
                        } else {
                            hn.flags &= ~(hot_mod.HotNode.flag_enabled | hot_mod.HotNode.flag_focusable);
                        }
                    }
                    try upsertMountProp(s.tree, s.mount, .{ .tag = .enabled, .value = .{ .bool_val = b_ptr.* } });
                }
            }
        }
    };

    const payload = try tree.graph.allocator.create(State);
    payload.* = .{ .tree = tree, .mount = mount, .prop = prop, .source = source_node };
    errdefer tree.graph.allocator.destroy(payload);

    const target_phase: reactive.Phase = if (prop.affectsLayout()) .layout else .paint;
    const binding_id = try tree.graph.createBinding(
        payload,
        struct {
            fn destroy(alloc: std.mem.Allocator, raw: *anyopaque) void {
                alloc.destroy(@as(*State, @ptrCast(@alignCast(raw))));
            }
        }.destroy,
        State.apply,
        target_phase,
        prop.dirtyMask(),
    );
    errdefer tree.graph.disposeNode(reactive.ids.toNodeId(binding_id));

    try np.bindings.append(tree.allocator, binding_id);

    // Connect initial edge so the very first cell write notifies this binding.
    if (tree.graph.resolveNodeConst(source_node)) |src_rec| {
        const res = try tree.graph.edges.connect(
            reactive.ids.NodeRef.fromId(source_node),
            reactive.ids.NodeRef.fromId(reactive.ids.toNodeId(binding_id)),
            src_rec.value_rev,
        );
        if (res.created) tree.graph.stats.edges_added += 1;
        if (tree.graph.resolveNode(reactive.ids.toNodeId(binding_id))) |brec| {
            brec.state = .clean;
        }
    }
    return binding_id;
}

/// Insert or replace a concrete property entry on `mount`.
pub fn upsertMountProp(tree: *tree_mod.MountTree, mount: ids.MountId, entry: props_mod.PropEntry) !void {
    const np = tree.getProps(mount) orelse return error.StaleMount;
    for (np.items.items) |*existing| {
        if (existing.tag == entry.tag) {
            existing.value = entry.value;
            return;
        }
    }
    try np.items.append(tree.allocator, entry);
}

test "reactive bridge updates bound mount property without rebuilding tree" {
    var g = reactive.Graph.init(std.testing.allocator);
    defer g.deinit();
    var scopes = reactive.ScopeTree.init(&g);
    defer scopes.deinit();
    var tree = try tree_mod.MountTree.init(std.testing.allocator, 1, &g, &scopes);
    defer tree.deinit();

    const num_cell = try reactive.Cell(i64).create(&g, 10);
    const num_mount = try tree.allocMount(.number, ids.Key.name("val"), .none);
    try tree.appendChild(tree.root_id, num_mount);
    _ = try attachPropBinding(&tree, num_mount, .number_value, num_cell.nodeId());

    invalidation.clearAll(&tree);
    _ = try reactive.batch.setAndFlush(&g, num_cell, 42);

    try std.testing.expect(tree.resolveConst(num_mount).?.dirtySet().contains(.text));
    const np = tree.getPropsConst(num_mount).?;
    try std.testing.expectEqual(@as(i64, 42), np.items.items[0].value.int_val);
}
