//! Keyed retained layout adapter bridging `MountTree` to Zafi (spec/56-native.md).
//! Maps zer0 UI properties into `zafi.Style`, keeps per-mount `zafi.NodeId`
//! handles generation-checked, caches child-list hashes and reuses scratch
//! buffers to avoid steady-state allocations and redundant `set_children` calls,
//! skips unchanged layout passes, writes resolved local rectangles back into
//! `HotNode.rect`, and prunes unmounted nodes cleanly.
const std = @import("std");
const zafi = @import("zafi");
const core = @import("../core/root.zig");
const utils = @import("../utils/root.zig");
const ids = @import("ids.zig");
const props_mod = @import("props.zig");
const hot_node = @import("hot_node.zig");
const tree_mod = @import("tree.zig");

pub const ZafiEntry = struct {
    node: zafi.NodeId,
    child_hash: u64 = 0,
    child_count: u32 = 0,
    has_synced_children: bool = false,
};

pub const LayoutStats = struct {
    nodes_created: u64 = 0,
    nodes_removed: u64 = 0,
    styles_updated: u64 = 0,
    children_synced: u64 = 0,
    children_skipped: u64 = 0,
    layout_runs: u64 = 0,
    layout_skipped: u64 = 0,
    intrinsic_measured: u64 = 0,
};

pub const MeasureFn = *const fn (
    ctx: ?*anyopaque,
    mount: ids.MountId,
    known_width: ?f32,
    known_height: ?f32,
) core.geometry.Size;

pub const ZafiBridge = struct {
    allocator: std.mem.Allocator,
    ztree: zafi.Tree,
    map: utils.dense_map.SecondaryMap(ids.MountId, ZafiEntry),
    stack: std.ArrayList(ids.MountId) = .empty,
    child_ids: std.ArrayList(ids.MountId) = .empty,
    z_children: std.ArrayList(zafi.NodeId) = .empty,
    last_viewport: ?core.geometry.Size = null,
    measure_ctx: ?*anyopaque = null,
    measure_fn: ?MeasureFn = null,
    stats: LayoutStats = .{},

    pub fn init(allocator: std.mem.Allocator) ZafiBridge {
        return .{
            .allocator = allocator,
            .ztree = zafi.Tree.init(allocator),
            .map = utils.dense_map.SecondaryMap(ids.MountId, ZafiEntry).init(allocator),
        };
    }

    pub fn deinit(self: *ZafiBridge) void {
        self.stack.deinit(self.allocator);
        self.child_ids.deinit(self.allocator);
        self.z_children.deinit(self.allocator);
        self.map.deinit();
        self.ztree.deinit();
        self.* = undefined;
    }

    pub fn setMeasureCallback(self: *ZafiBridge, ctx: ?*anyopaque, cb: ?MeasureFn) void {
        self.measure_ctx = ctx;
        self.measure_fn = cb;
    }

    pub fn nodeOf(self: *const ZafiBridge, mount: ids.MountId) ?zafi.NodeId {
        const ptr = self.map.getConst(mount) orelse return null;
        return ptr.node;
    }

    fn toZafiDim(len: props_mod.Length) zafi.Dimension {
        return switch (len) {
            .auto => .auto,
            .px => |v| zafi.prelude.length(v),
            .dp => |v| zafi.prelude.length(v),
            .percent => |v| zafi.prelude.percent(v),
            .fill => zafi.prelude.percent(1.0),
        };
    }

    fn toZafiLP(len: props_mod.Length) zafi.LengthPercentageAuto {
        return switch (len) {
            .auto => zafi.LengthPercentageAuto.auto(),
            .px => |v| zafi.LengthPercentageAuto.length(v),
            .dp => |v| zafi.LengthPercentageAuto.length(v),
            .percent => |v| zafi.LengthPercentageAuto.percent(v),
            .fill => zafi.LengthPercentageAuto.percent(1.0),
        };
    }

    fn hashChildren(children: []const ids.MountId) u64 {
        var h = utils.hash.Hasher.init(utils.hash.default_seed);
        for (children) |cid| {
            h.writeInt(cid.slot);
            h.writeInt(cid.generation);
        }
        return h.final();
    }

    /// Translate a mount's `HotNode` flags + `NodeProps` into a concrete `zafi.Style`.
    pub fn buildStyle(tree: *const tree_mod.MountTree, mount: ids.MountId) zafi.Style {
        var style: zafi.Style = .{};
        const hn = tree.resolveConst(mount) orelse return style;
        if (!hn.isVisible()) {
            style.display = .none;
            return style;
        }
        switch (hn.kindId()) {
            .column, .panel, .dialog, .overlay, .layer => style.flex_direction = .column,
            .portal => {
                style.flex_direction = .column;
                style.position = .absolute;
            },
            .scroll, .virtual_list => {
                style.flex_direction = .column;
                style.overflow = .{ .x = .hidden, .y = .scroll };
            },
            .row, .combobox => style.flex_direction = .row,
            .root => {
                style.flex_direction = .column;
                style.size = .{
                    .width = zafi.prelude.percent(1.0),
                    .height = zafi.prelude.percent(1.0),
                };
            },
            else => {},
        }
        if (hn.parent != hot_node.none_slot) {
            const parent = tree.hot.items[hn.parent];
            if (parent.isAlive() and (parent.kindId() == .scroll or parent.kindId() == .virtual_list)) {
                style.flex_shrink = 0.0;
            }
        }
        const np = tree.getPropsConst(mount) orelse return style;
        for (np.items.items) |prop| {
            switch (prop.tag) {
                .gap => {
                    const g = zafi.LengthPercentage.length(prop.value.f32_val);
                    style.gap = .{ .width = g, .height = g };
                },
                .padding => {
                    const p = prop.value.insets;
                    style.padding = .{
                        .top = zafi.LengthPercentage.length(p.top),
                        .right = zafi.LengthPercentage.length(p.right),
                        .bottom = zafi.LengthPercentage.length(p.bottom),
                        .left = zafi.LengthPercentage.length(p.left),
                    };
                },
                .border_width => {
                    const b = zafi.LengthPercentage.length(prop.value.f32_val);
                    style.border = .{ .top = b, .right = b, .bottom = b, .left = b };
                },
                .width => style.size.width = toZafiDim(prop.value.length),
                .height => style.size.height = toZafiDim(prop.value.length),
                .min_width => style.min_size.width = toZafiLP(prop.value.length),
                .max_width => style.max_size.width = toZafiLP(prop.value.length),
                .min_height => style.min_size.height = toZafiLP(prop.value.length),
                .max_height => style.max_size.height = toZafiLP(prop.value.length),
                .align_items => style.align_items = switch (prop.value.align_val) {
                    .start => .start,
                    .center => .center,
                    .end => .end,
                    .stretch => .stretch,
                    .baseline => .baseline,
                },
                .justify_content => style.justify_content = switch (prop.value.justify_val) {
                    .start => .start,
                    .center => .center,
                    .end => .end,
                    .space_between => .space_between,
                    .space_around => .space_around,
                    .space_evenly => .space_evenly,
                },
                else => {},
            }
        }
        return style;
    }

    fn applyMeasureFallback(self: *ZafiBridge, tree: *const tree_mod.MountTree, mount: ids.MountId, style: *zafi.Style) void {
        const cb = self.measure_fn orelse return;
        const hn = tree.resolveConst(mount) orelse return;
        if (hn.first_child != hot_node.none_slot) return;
        const needs_w = style.size.width.is_auto();
        const needs_h = style.size.height.is_auto();
        if (!needs_w and !needs_h) return;

        const known_w: ?f32 = style.size.width.into_option();
        const known_h: ?f32 = style.size.height.into_option();
        const measured = cb(self.measure_ctx, mount, known_w, known_h);
        if (needs_w and measured.width > 0) style.size.width = zafi.prelude.length(measured.width);
        if (needs_h and measured.height > 0) style.size.height = zafi.prelude.length(measured.height);
        self.stats.intrinsic_measured += 1;
    }

    fn ensureEntry(self: *ZafiBridge, tree: *const tree_mod.MountTree, mount: ids.MountId) !*ZafiEntry {
        if (self.map.get(mount)) |existing| return existing;
        var style = buildStyle(tree, mount);
        self.applyMeasureFallback(tree, mount, &style);
        const zid = try self.ztree.new_leaf(style);
        _ = try self.map.insert(mount, .{ .node = zid });
        self.stats.nodes_created += 1;
        return self.map.get(mount).?;
    }

    /// Synchronize the retained `MountTree` into Zafi, returning whether any
    /// node creation, removal, style change, or child reorder occurred.
    pub fn sync(self: *ZafiBridge, tree: *const tree_mod.MountTree) !struct { root: zafi.NodeId, changed: bool } {
        var changed = false;

        // Prune dead mount entries first.
        for (self.map.entries.items, 0..) |*entry, slot| {
            if (entry.generation == 0) continue;
            const mid = ids.MountId.init(@intCast(slot), entry.generation);
            if (!tree.isAlive(mid)) {
                _ = self.ztree.remove(entry.value.node) catch {};
                entry.generation = 0;
                entry.value = undefined;
                if (self.map.len > 0) self.map.len -= 1;
                self.stats.nodes_removed += 1;
                changed = true;
            }
        }

        // Reuse scratch buffers across frames (zero steady-state allocations).
        self.stack.clearRetainingCapacity();
        try self.stack.append(self.allocator, tree.root_id);

        while (self.stack.pop()) |mid| {
            const hn = tree.resolveConst(mid) orelse continue;
            const existed = self.map.getConst(mid) != null;
            const entry = try self.ensureEntry(tree, mid);
            if (!existed) {
                changed = true;
            } else {
                const ds = hn.dirtySet();
                if (ds.contains(.measure) or ds.contains(.layout) or ds.contains(.visibility) or ds.contains(.text)) {
                    var style = buildStyle(tree, mid);
                    self.applyMeasureFallback(tree, mid, &style);
                    try self.ztree.set_style(entry.node, style);
                    self.stats.styles_updated += 1;
                    changed = true;
                }
            }

            try tree.childrenOf(mid, &self.child_ids);
            const h = hashChildren(self.child_ids.items);
            const child_len: u32 = @intCast(self.child_ids.items.len);
            if (entry.has_synced_children and entry.child_count == child_len and entry.child_hash == h) {
                self.stats.children_skipped += 1;
                for (self.child_ids.items) |cid| {
                    try self.stack.append(self.allocator, cid);
                }
                continue;
            }

            self.z_children.clearRetainingCapacity();
            for (self.child_ids.items) |cid| {
                const cid_existed = self.map.getConst(cid) != null;
                const child_entry = try self.ensureEntry(tree, cid);
                if (!cid_existed) changed = true;
                try self.z_children.append(self.allocator, child_entry.node);
                try self.stack.append(self.allocator, cid);
            }
            const refreshed = self.map.get(mid).?;
            try self.ztree.set_children(refreshed.node, self.z_children.items);
            refreshed.child_hash = h;
            refreshed.child_count = child_len;
            refreshed.has_synced_children = true;
            self.stats.children_synced += 1;
            changed = true;
        }
        return .{ .root = self.nodeOf(tree.root_id).?, .changed = changed };
    }

    /// Sync with `MountTree`, run Zafi layout for `viewport` only when topology,
    /// style, or viewport changed, and write resolved local `Rect` values back
    /// into `HotNode.rect`.
    pub fn computeLayout(self: *ZafiBridge, tree: *tree_mod.MountTree, viewport: core.geometry.Size) !void {
        const res = try self.sync(tree);
        const vp_changed = if (self.last_viewport) |lv| !lv.eql(viewport) else true;
        if (!res.changed and !vp_changed and self.stats.layout_runs > 0) {
            self.stats.layout_skipped += 1;
            return;
        }

        try self.ztree.compute_layout(res.root, .{
            .width = .{ .definite = viewport.width },
            .height = .{ .definite = viewport.height },
        });
        self.last_viewport = viewport;
        self.stats.layout_runs += 1;

        for (tree.hot.items, 0..) |*hn, slot| {
            if (!hn.isAlive()) continue;
            const mid = ids.MountId.init(@intCast(slot), hn.generation);
            const zid = self.nodeOf(mid) orelse continue;
            const box = self.ztree.layout_of(zid) catch continue;
            hn.rect = core.geometry.Rect.init(
                box.location.x,
                box.location.y,
                box.size.width,
                box.size.height,
            );
        }
    }

    /// Read the resolved world-space bounding box of `mount` by summing ancestor
    /// local origins up to `root_id`.
    pub fn worldRectOf(self: *const ZafiBridge, tree: *const tree_mod.MountTree, mount: ids.MountId) ?core.geometry.Rect {
        _ = self;
        const leaf = tree.resolveConst(mount) orelse return null;
        var x = leaf.rect.origin.x;
        var y = leaf.rect.origin.y;
        var parent_slot = leaf.parent;
        var guard: usize = 0;
        while (parent_slot != hot_node.none_slot and guard < 1024) : (guard += 1) {
            const pn = tree.hot.items[parent_slot];
            if (!pn.isAlive()) break;
            x += pn.rect.origin.x;
            y += pn.rect.origin.y;
            parent_slot = pn.parent;
        }
        return core.geometry.Rect.init(x, y, leaf.rect.size.width, leaf.rect.size.height);
    }
};

test "zafi bridge skips redundant child sync and layout when tree is clean" {
    const reactive = @import("../reactive/root.zig");
    var g = reactive.Graph.init(std.testing.allocator);
    defer g.deinit();
    var scopes = reactive.ScopeTree.init(&g);
    defer scopes.deinit();
    var tree = try tree_mod.MountTree.init(std.testing.allocator, 1, &g, &scopes);
    defer tree.deinit();

    const row = try tree.allocMount(.row, ids.Key.name("row"), .none);
    const a = try tree.allocMount(.button, ids.Key.name("a"), .none);
    const b = try tree.allocMount(.button, ids.Key.name("b"), .none);
    try tree.appendChild(tree.root_id, row);
    try tree.appendChild(row, a);
    try tree.appendChild(row, b);
    try tree.getProps(row).?.items.append(std.testing.allocator, .{ .tag = .gap, .value = .{ .f32_val = 12 } });
    try tree.getProps(a).?.items.append(std.testing.allocator, .{ .tag = .width, .value = .{ .length = .{ .px = 100 } } });
    try tree.getProps(a).?.items.append(std.testing.allocator, .{ .tag = .height, .value = .{ .length = .{ .px = 40 } } });
    try tree.getProps(b).?.items.append(std.testing.allocator, .{ .tag = .width, .value = .{ .length = .{ .px = 80 } } });
    try tree.getProps(b).?.items.append(std.testing.allocator, .{ .tag = .height, .value = .{ .length = .{ .px = 40 } } });

    var bridge = ZafiBridge.init(std.testing.allocator);
    defer bridge.deinit();
    try bridge.computeLayout(&tree, core.geometry.Size.init(640, 480));
    try std.testing.expectEqual(@as(f32, 100), tree.resolveConst(a).?.rect.size.width);
    try std.testing.expectEqual(@as(f32, 112), tree.resolveConst(b).?.rect.origin.x);
    try std.testing.expectEqual(@as(u64, 1), bridge.stats.layout_runs);

    // Second pass with identical tree and viewport skips set_children and compute_layout.
    try bridge.computeLayout(&tree, core.geometry.Size.init(640, 480));
    try std.testing.expectEqual(@as(u64, 1), bridge.stats.layout_runs);
    try std.testing.expectEqual(@as(u64, 1), bridge.stats.layout_skipped);
    try std.testing.expect(bridge.stats.children_skipped >= 4);

    // Disposing `b` prunes its Zafi node cleanly and triggers a layout run.
    _ = tree.disposeSubtree(b);
    try bridge.computeLayout(&tree, core.geometry.Size.init(640, 480));
    try std.testing.expectEqual(@as(u64, 1), bridge.stats.nodes_removed);
    try std.testing.expectEqual(@as(u64, 2), bridge.stats.layout_runs);
}

test "zafi bridge supports intrinsic leaf measurement and world rects" {
    const reactive = @import("../reactive/root.zig");
    var g = reactive.Graph.init(std.testing.allocator);
    defer g.deinit();
    var scopes = reactive.ScopeTree.init(&g);
    defer scopes.deinit();
    var tree = try tree_mod.MountTree.init(std.testing.allocator, 1, &g, &scopes);
    defer tree.deinit();

    const col = try tree.allocMount(.column, ids.Key.name("col"), .none);
    const leaf = try tree.allocMount(.label, ids.Key.name("lbl"), .none);
    try tree.appendChild(tree.root_id, col);
    try tree.appendChild(col, leaf);
    try tree.getProps(col).?.items.append(std.testing.allocator, .{
        .tag = .padding,
        .value = .{ .insets = core.geometry.Insets.all(10) },
    });

    var bridge = ZafiBridge.init(std.testing.allocator);
    defer bridge.deinit();
    bridge.setMeasureCallback(null, struct {
        fn measure(_: ?*anyopaque, _: ids.MountId, _: ?f32, _: ?f32) core.geometry.Size {
            return core.geometry.Size.init(120, 24);
        }
    }.measure);
    try bridge.computeLayout(&tree, core.geometry.Size.init(400, 300));
    const wr = bridge.worldRectOf(&tree, leaf).?;
    try std.testing.expectEqual(@as(f32, 10), wr.origin.x);
    try std.testing.expectEqual(@as(f32, 10), wr.origin.y);
    try std.testing.expectEqual(@as(f32, 120), wr.size.width);
    try std.testing.expectEqual(@as(f32, 24), wr.size.height);
    try std.testing.expectEqual(@as(u64, 1), bridge.stats.intrinsic_measured);
}

test "zafi bridge stacks panel children vertically" {
    const reactive = @import("../reactive/root.zig");
    var g = reactive.Graph.init(std.testing.allocator);
    defer g.deinit();
    var scopes = reactive.ScopeTree.init(&g);
    defer scopes.deinit();
    var tree = try tree_mod.MountTree.init(std.testing.allocator, 1, &g, &scopes);
    defer tree.deinit();

    const panel = try tree.allocMount(.panel, ids.Key.name("card"), .none);
    const a = try tree.allocMount(.label, ids.Key.name("a"), .none);
    const b = try tree.allocMount(.label, ids.Key.name("b"), .none);
    try tree.appendChild(tree.root_id, panel);
    try tree.appendChild(panel, a);
    try tree.appendChild(panel, b);
    try tree.getProps(panel).?.items.append(std.testing.allocator, .{ .tag = .gap, .value = .{ .f32_val = 10 } });
    try tree.getProps(a).?.items.append(std.testing.allocator, .{ .tag = .width, .value = .{ .length = .{ .px = 80 } } });
    try tree.getProps(a).?.items.append(std.testing.allocator, .{ .tag = .height, .value = .{ .length = .{ .px = 20 } } });
    try tree.getProps(b).?.items.append(std.testing.allocator, .{ .tag = .width, .value = .{ .length = .{ .px = 80 } } });
    try tree.getProps(b).?.items.append(std.testing.allocator, .{ .tag = .height, .value = .{ .length = .{ .px = 20 } } });

    var bridge = ZafiBridge.init(std.testing.allocator);
    defer bridge.deinit();
    try bridge.computeLayout(&tree, core.geometry.Size.init(400, 300));
    try std.testing.expectEqual(@as(f32, 0), tree.resolveConst(a).?.rect.origin.x);
    try std.testing.expectEqual(@as(f32, 0), tree.resolveConst(a).?.rect.origin.y);
    try std.testing.expectEqual(@as(f32, 0), tree.resolveConst(b).?.rect.origin.x);
    try std.testing.expectEqual(@as(f32, 30), tree.resolveConst(b).?.rect.origin.y);
}
