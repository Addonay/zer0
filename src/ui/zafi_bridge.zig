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
const grid_mod = @import("grid.zig");

pub const ZafiEntry = struct {
    node: zafi.NodeId,
    child_hash: u64 = 0,
    child_count: u32 = 0,
    has_synced_children: bool = false,
    /// Limits from where a floating surface was placed, on top of its style.
    min_width: f32 = 0,
    max_height: f32 = 0,
    /// Rows and text run right to left here, own or inherited.
    rtl: bool = false,
    /// The `sync` in which `rtl` last changed, so children re-inherit it.
    rtl_changed_in: u64 = 0,
};

/// A grid's decoded tracks, kept because zafi's style points into them.
const GridTracks = struct {
    bytes: []u8,
    tracks: grid_mod.Decoded,

    fn deinit(self: *GridTracks, allocator: std.mem.Allocator) void {
        allocator.free(self.bytes);
        self.tracks.deinit(allocator);
    }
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

/// The size of a leaf's content. A `known_width` of 0 asks for the narrowest
/// it can be without cutting anything, null for its natural width.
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
    zafi_to_mount: std.AutoHashMapUnmanaged(zafi.NodeId, ids.MountId) = .empty,
    stack: std.ArrayList(ids.MountId) = .empty,
    child_ids: std.ArrayList(ids.MountId) = .empty,
    z_children: std.ArrayList(zafi.NodeId) = .empty,
    floating: std.ArrayList(ids.MountId) = .empty,
    last_viewport: ?core.geometry.Size = null,
    /// A style was changed outside `sync`.
    forced: bool = false,
    measure_ctx: ?*anyopaque = null,
    measure_fn: ?MeasureFn = null,
    stats: LayoutStats = .{},
    /// Track lists of the grids in the tree, by mount.
    grids: std.AutoHashMapUnmanaged(ids.MountId, GridTracks) = .empty,
    /// `MountTree.default_rtl` at the last sync.
    last_default_rtl: bool = false,
    sync_count: u64 = 0,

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
        self.floating.deinit(self.allocator);
        var git = self.grids.valueIterator();
        while (git.next()) |g| g.deinit(self.allocator);
        self.grids.deinit(self.allocator);
        self.zafi_to_mount.deinit(self.allocator);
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
        var style = ownStyle(tree, mount);
        const hn = tree.resolveConst(mount) orelse return style;
        if (style.display == .none) return style;
        if (hn.parent != hot_node.none_slot) {
            const parent = tree.hot.items[hn.parent];
            if (parent.isAlive() and parent.kindId() == .overlay) inStack(&style);
        }
        if (hn.kindId() == .overlay) asStack(&style);
        return style;
    }

    /// The children of an overlay share one cell, as big as the biggest of
    /// them or as the overlay itself. In it they are placed as in a column.
    fn asStack(style: *zafi.Style) void {
        const room = comptime grid_mod.trackToZafi(.minmax(.{ .px = 0 }, .{ .fr = 1 }));
        const cell = comptime [1]zafi.GridTemplateComponent{.{ .single = room }};
        style.display = .grid;
        style.grid_template_columns = &cell;
        style.grid_template_rows = &cell;
        style.justify_items = style.align_items;
        style.align_items = switch (style.justify_content.keyword) {
            .center => .center,
            .end => .end,
            else => .start,
        };
        style.justify_content = .NORMAL;
    }

    fn inStack(style: *zafi.Style) void {
        style.justify_self = style.align_self;
        style.align_self = null;
        if (style.position == .absolute) return;
        const cell: grid_mod.Place = .{ .column = 1, .row = 1 };
        style.grid_column = cell.columnLine();
        style.grid_row = cell.rowLine();
        if (style.flex_grow > 0) style.align_self = .stretch;
    }

    fn ownStyle(tree: *const tree_mod.MountTree, mount: ids.MountId) zafi.Style {
        var style: zafi.Style = .{
            // Match `ContainerOptions.position = .relative` and `emitTree`'s
            // parent-relative transform hierarchy so `position = .absolute`
            // children always resolve against their parent container.
            .position = .relative,
        };
        const hn = tree.resolveConst(mount) orelse return style;
        if (!hn.isVisible()) {
            style.display = .none;
            return style;
        }
        switch (hn.kindId()) {
            .column, .panel, .dialog, .overlay, .layer, .gradient, .theme => style.flex_direction = .column,
            .portal => {
                style.flex_direction = .column;
                style.position = .absolute;
            },
            .scroll, .virtual_list => {
                style.flex_direction = .column;
                style.overflow = .{ .x = .hidden, .y = .scroll };
            },
            .row, .combobox, .tabs => style.flex_direction = .row,
            .checkbox, .toggle_switch, .radio, .tab, .badge => {
                style.flex_direction = .row;
                style.align_items = .center;
            },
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
        if (hn.kindId() == .theme) fillLikeChild(tree, hn, &style);
        const np = tree.getPropsConst(mount) orelse return style;
        for (np.items.items) |prop| {
            switch (prop.tag) {
                // Text that ends in "…" is meant to be cut where room runs out.
                .text_overflow => if (prop.value.text_overflow_val == .ellipsis) {
                    if (style.min_size.width.is_auto()) style.min_size.width = zafi.LengthPercentageAuto.length(0);
                    if (style.max_size.width.is_auto()) style.max_size.width = toZafiLP(.fill);
                },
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
                .margin => {
                    const m = prop.value.insets;
                    style.margin = .{
                        .top = zafi.LengthPercentageAuto.length(m.top),
                        .right = zafi.LengthPercentageAuto.length(m.right),
                        .bottom = zafi.LengthPercentageAuto.length(m.bottom),
                        .left = zafi.LengthPercentageAuto.length(m.left),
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
                .flex_grow => style.flex_grow = prop.value.f32_val,
                .flex_shrink => style.flex_shrink = prop.value.f32_val,
                .flex_basis => style.flex_basis = toZafiDim(prop.value.length),
                .flex_wrap => style.flex_wrap = switch (prop.value.flex_wrap_val) {
                    .no_wrap => .no_wrap,
                    .wrap => .wrap,
                    .wrap_reverse => .wrap_reverse,
                },
                .aspect_ratio => style.aspect_ratio = prop.value.f32_val,
                .grid_place => {
                    const at = grid_mod.Place.fromRaw(prop.value.f32x4);
                    style.grid_column = at.columnLine();
                    style.grid_row = at.rowLine();
                },
                .position_mode => style.position = switch (prop.value.position_val) {
                    .relative => .relative,
                    .absolute => .absolute,
                },
                .inset => {
                    const ins = props_mod.OptionalInsets.fromRaw(prop.value.f32x4);
                    style.inset = .{
                        .top = if (ins.top) |v| zafi.LengthPercentageAuto.length(v) else zafi.LengthPercentageAuto.auto(),
                        .right = if (ins.right) |v| zafi.LengthPercentageAuto.length(v) else zafi.LengthPercentageAuto.auto(),
                        .bottom = if (ins.bottom) |v| zafi.LengthPercentageAuto.length(v) else zafi.LengthPercentageAuto.auto(),
                        .left = if (ins.left) |v| zafi.LengthPercentageAuto.length(v) else zafi.LengthPercentageAuto.auto(),
                    };
                },
                .scroll_direction => switch (prop.value.scroll_dir_val) {
                    .vertical => {
                        style.flex_direction = .column;
                        style.overflow = .{ .x = .hidden, .y = .scroll };
                    },
                    .horizontal => {
                        style.flex_direction = .row;
                        style.overflow = .{ .x = .scroll, .y = .hidden };
                    },
                    .both => {
                        style.overflow = .{ .x = .scroll, .y = .scroll };
                    },
                },
                .align_items => style.align_items = switch (prop.value.align_val) {
                    .start => .start,
                    .center => .center,
                    .end => .end,
                    .stretch => .stretch,
                    .baseline => .baseline,
                },
                .align_self => style.align_self = switch (prop.value.align_val) {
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

    /// A theme is only a wrapper: a child that fills its parent means the
    /// theme's parent, so the theme fills it too.
    fn fillLikeChild(tree: *const tree_mod.MountTree, hn: *const hot_node.HotNode, style: *zafi.Style) void {
        if (hn.first_child == hot_node.none_slot) return;
        const child = tree.hot.items[hn.first_child];
        if (child.next_sibling != hot_node.none_slot) return;
        const id = ids.MountId.init(hn.first_child, child.generation);
        if (tree.propOf(id, .width)) |v| if (fills(v.length)) {
            style.size.width = zafi.prelude.percent(1.0);
        };
        if (tree.propOf(id, .height)) |v| if (fills(v.length)) {
            style.size.height = zafi.prelude.percent(1.0);
        };
    }

    fn fills(len: props_mod.Length) bool {
        return switch (len) {
            .fill => true,
            .percent => |p| p == 1,
            else => false,
        };
    }

    /// Whether rows and text run right to left at `mount`, as laid out last.
    pub fn isRtl(self: *const ZafiBridge, tree: *const tree_mod.MountTree, mount: ids.MountId) bool {
        const e = self.map.getConst(mount) orelse return tree.isRtlAt(mount);
        return e.rtl;
    }

    fn parentEntry(self: *const ZafiBridge, tree: *const tree_mod.MountTree, mount: ids.MountId) ?*const ZafiEntry {
        const hn = tree.resolveConst(mount) orelse return null;
        if (hn.parent == hot_node.none_slot) return null;
        return self.map.getConst(ids.MountId.init(hn.parent, tree.hot.items[hn.parent].generation));
    }

    /// Direction for `mount`: its own, else its parent's, else the window's.
    fn inheritedRtl(self: *const ZafiBridge, tree: *const tree_mod.MountTree, mount: ids.MountId) bool {
        return switch (tree.ownDirection(mount)) {
            .ltr => false,
            .rtl => true,
            .inherit => if (self.parentEntry(tree, mount)) |pe| pe.rtl else tree.default_rtl,
        };
    }

    /// `buildStyle` plus what needs the bridge's own state: the inherited
    /// direction and a grid's track lists, which the style points into.
    fn styleFor(self: *ZafiBridge, tree: *const tree_mod.MountTree, mount: ids.MountId, rtl: bool) !zafi.Style {
        var style = buildStyle(tree, mount);
        style.direction = if (rtl) .rtl else .ltr;
        const bytes = if (style.display == .none) null else tree.gridOf(mount);
        if (bytes) |b| {
            const gop = try self.grids.getOrPut(self.allocator, mount);
            if (!gop.found_existing or !std.mem.eql(u8, gop.value_ptr.bytes, b)) {
                var tracks = grid_mod.decode(b, self.allocator) catch |err| {
                    if (!gop.found_existing) self.grids.removeByPtr(gop.key_ptr);
                    return err;
                };
                errdefer tracks.deinit(self.allocator);
                const owned = try self.allocator.dupe(u8, b);
                if (gop.found_existing) gop.value_ptr.deinit(self.allocator);
                gop.value_ptr.* = .{ .bytes = owned, .tracks = tracks };
            }
            gop.value_ptr.tracks.apply(&style);
        } else if (self.grids.fetchRemove(mount)) |kv| {
            var old = kv.value;
            old.deinit(self.allocator);
        }
        return style;
    }

    /// Limit a floating surface to the room beside its anchor. Returns whether
    /// that changed its style, so the layout must run again.
    pub fn setFloatingLimits(self: *ZafiBridge, tree: *const tree_mod.MountTree, mount: ids.MountId, min_width: f32, max_height: f32) !bool {
        const entry = self.map.get(mount) orelse return false;
        if (entry.min_width == min_width and entry.max_height == max_height) return false;
        entry.min_width = min_width;
        entry.max_height = max_height;
        var style = try self.styleFor(tree, mount, entry.rtl);
        applyLimits(entry, &style);
        try self.ztree.set_style(entry.node, style);
        self.stats.styles_updated += 1;
        self.forced = true;
        return true;
    }

    fn applyLimits(entry: *const ZafiEntry, style: *zafi.Style) void {
        if (entry.min_width > 0 and style.min_size.width.is_auto() and style.size.width.is_auto()) style.min_size.width = zafi.LengthPercentageAuto.length(entry.min_width);
        if (entry.max_height > 0 and style.max_size.height.is_auto()) style.max_size.height = zafi.LengthPercentageAuto.length(entry.max_height);
    }

    fn leafNeedsDynamicMeasure(tree: *const tree_mod.MountTree, mount: ids.MountId, style: *const zafi.Style) bool {
        const hn = tree.resolveConst(mount) orelse return false;
        if (hn.first_child != hot_node.none_slot) return false;
        if (!style.size.width.is_auto() and !style.size.height.is_auto()) return false;
        const kind = hn.kindId();
        if (kind == .canvas) return tree.propOf(mount, .canvas_measure) != null;
        if (kind == .label or kind == .heading) {
            if (tree.getPropsConst(mount)) |np| {
                for (np.items.items) |prop| {
                    if (prop.tag == .text_wrap and prop.value == .text_wrap_val and prop.value.text_wrap_val != .none) {
                        return true;
                    }
                    // Aligned within the width it gets, so that may be more
                    // than its own.
                    if (prop.tag == .text_align and prop.value.text_align_val != .left) return true;
                }
            }
        }
        return false;
    }

    const DynamicMeasureBundle = struct {
        bridge: *ZafiBridge,
        mount: ids.MountId,
    };

    fn zafiSizeMeasure(
        raw_ctx: ?*anyopaque,
        known_dimensions: zafi.Size(?f32),
        available_space: zafi.Size(zafi.AvailableSpace),
    ) zafi.Size(f32) {
        const bundle: *const DynamicMeasureBundle = @ptrCast(@alignCast(raw_ctx orelse return .{ .width = 0, .height = 0 }));
        const cb = bundle.bridge.measure_fn orelse return .{ .width = 0, .height = 0 };
        const avail_w: ?f32 = known_dimensions.width orelse switch (available_space.width) {
            .definite => |v| v,
            // The narrowest it can be: no room at all, so it breaks where it can.
            .min_content => 0,
            .max_content => null,
        };
        const avail_h: ?f32 = known_dimensions.height orelse switch (available_space.height) {
            .definite => |v| v,
            else => null,
        };
        const measured = cb(bundle.bridge.measure_ctx, bundle.mount, avail_w, avail_h);
        bundle.bridge.stats.intrinsic_measured += 1;
        return .{ .width = measured.width, .height = measured.height };
    }

    fn zafiMeasureTrampoline(
        ctx: ?*anyopaque,
        inputs: zafi.LayoutInput,
        node_id: zafi.NodeId,
        node_style: *const zafi.Style,
    ) zafi.LayoutOutput {
        if (ctx == null) {
            return zafi.compute_leaf_layout(inputs, node_style, null, null);
        }
        const self: *ZafiBridge = @ptrCast(@alignCast(ctx.?));
        const mount = self.zafi_to_mount.get(node_id) orelse {
            return zafi.compute_leaf_layout(inputs, node_style, null, null);
        };
        var bundle: DynamicMeasureBundle = .{ .bridge = self, .mount = mount };
        return zafi.compute_leaf_layout(inputs, node_style, &bundle, zafiSizeMeasure);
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
        // A grid cell stretches what is in it, so there the content's size is
        // only the least it may get.
        const in_grid = hn.parent != hot_node.none_slot and tree.gridOf(ids.MountId.init(hn.parent, tree.hot.items[hn.parent].generation)) != null;
        if (in_grid) {
            if (needs_w and measured.width > 0 and style.min_size.width.is_auto()) style.min_size.width = zafi.LengthPercentageAuto.length(measured.width);
            if (needs_h and measured.height > 0 and style.min_size.height.is_auto()) style.min_size.height = zafi.LengthPercentageAuto.length(measured.height);
        } else {
            if (needs_w and measured.width > 0) style.size.width = zafi.prelude.length(measured.width);
            if (needs_h and measured.height > 0) style.size.height = zafi.prelude.length(measured.height);
        }
        self.stats.intrinsic_measured += 1;
    }

    fn ensureEntry(self: *ZafiBridge, tree: *const tree_mod.MountTree, mount: ids.MountId) !*ZafiEntry {
        if (self.map.get(mount)) |existing| return existing;
        const rtl = self.inheritedRtl(tree, mount);
        var style = try self.styleFor(tree, mount, rtl);
        const dynamic_measure = self.measure_fn != null and leafNeedsDynamicMeasure(tree, mount, &style);
        if (!dynamic_measure) self.applyMeasureFallback(tree, mount, &style);
        const zid = if (dynamic_measure)
            try self.ztree.new_leaf_with_context(style, self)
        else
            try self.ztree.new_leaf(style);
        errdefer _ = self.ztree.remove(zid) catch {};
        try self.zafi_to_mount.put(self.allocator, zid, mount);
        errdefer _ = self.zafi_to_mount.remove(zid);
        _ = try self.map.insert(mount, .{ .node = zid, .rtl = rtl, .rtl_changed_in = self.sync_count });
        self.stats.nodes_created += 1;
        return self.map.get(mount).?;
    }

    /// Synchronize the retained `MountTree` into Zafi, returning whether any
    /// node creation, removal, style change, or child reorder occurred.
    pub fn sync(self: *ZafiBridge, tree: *const tree_mod.MountTree) !struct { root: zafi.NodeId, changed: bool } {
        var changed = false;
        self.sync_count += 1;
        // A new window direction reaches every node that inherits it.
        const default_changed = tree.default_rtl != self.last_default_rtl;
        self.last_default_rtl = tree.default_rtl;
        if (default_changed) changed = true;

        // Prune dead mount entries first.
        const removed_before = self.stats.nodes_removed;
        for (self.map.entries.items, 0..) |*entry, slot| {
            if (entry.generation == 0) continue;
            const mid = ids.MountId.init(@intCast(slot), entry.generation);
            if (!tree.isAlive(mid)) {
                if (self.grids.fetchRemove(mid)) |kv| {
                    var old = kv.value;
                    old.deinit(self.allocator);
                }
                _ = self.zafi_to_mount.remove(entry.value.node);
                _ = self.ztree.remove(entry.value.node) catch {};
                entry.generation = 0;
                entry.value = undefined;
                if (self.map.len > 0) self.map.len -= 1;
                self.stats.nodes_removed += 1;
                changed = true;
            }
        }
        if (self.stats.nodes_removed != removed_before) {
            core.table.tidy(&self.zafi_to_mount);
            core.table.tidy(&self.grids);
        }

        // Reuse scratch buffers across frames (zero steady-state allocations).
        self.stack.clearRetainingCapacity();
        try self.stack.append(self.allocator, tree.root_id);
        self.floating.clearRetainingCapacity();

        while (self.stack.pop()) |mid| {
            const hn = tree.resolveConst(mid) orelse continue;
            const existed = self.map.getConst(mid) != null;
            const entry = try self.ensureEntry(tree, mid);
            if (!existed) {
                changed = true;
            } else {
                const ds = hn.dirtySet();
                // Parents come before their children here, so a parent's
                // direction is already settled.
                const parent_flipped = if (self.parentEntry(tree, mid)) |pe| pe.rtl_changed_in == self.sync_count else default_changed;
                const rtl_now = if (parent_flipped or ds.contains(.layout)) self.inheritedRtl(tree, mid) else entry.rtl;
                const flipped = rtl_now != entry.rtl;
                if (flipped) {
                    entry.rtl = rtl_now;
                    entry.rtl_changed_in = self.sync_count;
                }
                if (flipped or ds.contains(.measure) or ds.contains(.layout) or ds.contains(.visibility) or ds.contains(.text)) {
                    var style = try self.styleFor(tree, mid, entry.rtl);
                    const dynamic_measure = self.measure_fn != null and leafNeedsDynamicMeasure(tree, mid, &style);
                    if (dynamic_measure) {
                        try self.ztree.set_node_context(entry.node, self);
                    } else {
                        if (self.ztree.get_node_context(entry.node) != null) {
                            try self.ztree.set_node_context(entry.node, null);
                        }
                        self.applyMeasureFallback(tree, mid, &style);
                    }
                    applyLimits(entry, &style);
                    try self.ztree.set_style(entry.node, style);
                    self.stats.styles_updated += 1;
                    changed = true;
                }
            }

            try tree.childrenOf(mid, &self.child_ids);
            // Floating surfaces are laid out against the window, not the
            // container they were written in, so they hang under the root.
            var kept: usize = 0;
            for (self.child_ids.items) |cid| {
                const cn = tree.resolveConst(cid) orelse continue;
                if ((cn.flags & hot_node.HotNode.flag_portal) != 0) {
                    try self.floating.append(self.allocator, cid);
                    try self.stack.append(self.allocator, cid);
                } else {
                    self.child_ids.items[kept] = cid;
                    kept += 1;
                }
            }
            self.child_ids.shrinkRetainingCapacity(kept);
            if (mid.eql(tree.root_id)) {
                // Finished below, once every floating surface has been found.
                for (self.child_ids.items) |cid| try self.stack.append(self.allocator, cid);
                continue;
            }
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
        try tree.childrenOf(tree.root_id, &self.child_ids);
        var kept: usize = 0;
        for (self.child_ids.items) |cid| {
            const cn = tree.resolveConst(cid) orelse continue;
            if ((cn.flags & hot_node.HotNode.flag_portal) != 0) continue;
            self.child_ids.items[kept] = cid;
            kept += 1;
        }
        self.child_ids.shrinkRetainingCapacity(kept);
        try self.child_ids.appendSlice(self.allocator, self.floating.items);
        const root_hash = hashChildren(self.child_ids.items);
        const root_len: u32 = @intCast(self.child_ids.items.len);
        const root_entry = self.map.get(tree.root_id).?;
        if (root_entry.has_synced_children and root_entry.child_count == root_len and root_entry.child_hash == root_hash) {
            self.stats.children_skipped += 1;
        } else {
            self.z_children.clearRetainingCapacity();
            for (self.child_ids.items) |cid| try self.z_children.append(self.allocator, self.nodeOf(cid).?);
            try self.ztree.set_children(root_entry.node, self.z_children.items);
            root_entry.child_hash = root_hash;
            root_entry.child_count = root_len;
            root_entry.has_synced_children = true;
            self.stats.children_synced += 1;
            changed = true;
        }
        if (self.forced) {
            self.forced = false;
            changed = true;
        }
        return .{ .root = root_entry.node, .changed = changed };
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

        if (self.measure_fn != null) {
            try self.ztree.compute_layout_with_measure(res.root, .{
                .width = .{ .definite = viewport.width },
                .height = .{ .definite = viewport.height },
            }, zafiMeasureTrampoline);
        } else {
            try self.ztree.compute_layout(res.root, .{
                .width = .{ .definite = viewport.width },
                .height = .{ .definite = viewport.height },
            });
        }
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
