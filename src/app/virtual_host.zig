//! Modular virtual-list range realization, constrained viewport reveal by
//! stable item identity/index, narrow `flag_selected` visual binding (zero
//! parent-scope rebuild or row text reshape on selection movement), and
//! reusable per-range scratch buffers.
const std = @import("std");
const core = @import("../core/root.zig");
const reactive = @import("../reactive/root.zig");
const ui = @import("../ui/root.zig");
const input_mod = @import("input.zig");
const sticky = @import("sticky.zig");

pub const VirtualListEntry = struct {
    mount: ui.ids.MountId,
    item_count: usize,
    row_height: f32,
    has_variable_heights: bool = false,
    overscan: usize,
    ctx: ?*anyopaque,
    build_row_fn: ui.descriptor.VirtualRowBuildFn,
    active_key: ?ui.ids.Key = null,
    active_index: ?usize = null,
    reveal_seq: u64 = 0,
    active_item_id_source: ?reactive.ids.NodeId = null,
    active_index_source: ?reactive.ids.NodeId = null,
    reveal_seq_source: ?reactive.ids.NodeId = null,
    reveal_on_resize: bool = true,
    last_start: usize = 0,
    last_end: usize = 0,
    last_item_count: usize = std.math.maxInt(usize),
    last_reveal_seq: u64 = std.math.maxInt(u64),
    last_inner_h: f32 = 0,
    last_active_key: ?ui.ids.Key = null,
    dirty: bool = true,
    /// Rows at their natural height, measured once built (`rows = .estimated`).
    estimated: bool = false,
    follow_end: bool = false,
    row_key_fn: ?ui.descriptor.RowKeyFn = null,
    /// The row at the top of the view, its id and how far into it the view
    /// starts, so the view stays on it when rows change around it.
    anchor_index: usize = 0,
    anchor_id: ?u64 = null,
    anchor_offset: f64 = 0,
    /// The view was at the end of the list last frame, at `noted_offset`.
    at_end: bool = false,
    noted_offset: f32 = 0,
    /// Rows in sight last told to the app (`visible`).
    last_visible: [2]usize = .{ std.math.maxInt(usize), std.math.maxInt(usize) },
    /// A `scrollToIndex` waiting for the row to be built and measured.
    scroll_request: ?ScrollRequest = null,
};

pub const ScrollRequest = struct {
    index: usize,
    alignment: ui.virtual_list.ScrollAlign,
    /// Frames it has been applied for; it stops once the row is measured.
    tries: u8 = 0,
};

pub const VirtualListInsets = struct {
    top: f32,
    bottom: f32,
};

pub fn readPaddingInsets(tree: *const ui.tree.MountTree, mount: ui.ids.MountId) VirtualListInsets {
    var top: f32 = 0;
    var bottom: f32 = 0;
    if (tree.getPropsConst(mount)) |np| {
        for (np.items.items) |prop| {
            if (prop.tag == .padding and prop.value == .insets) {
                top = prop.value.insets.top;
                bottom = prop.value.insets.bottom;
            }
        }
    }
    return .{ .top = top, .bottom = bottom };
}

/// Resolve the constrained height of a `.virtual_list` mount BEFORE Zafi has
/// laid it out (using explicit `.height` prop first, avoiding frame-0 fallback
/// to the entire window viewport height).
pub fn constrainedViewHeight(tree: *const ui.tree.MountTree, mount: ui.ids.MountId, fallback_viewport_h: f32) f32 {
    const hn = tree.resolveConst(mount) orelse return @max(1.0, fallback_viewport_h);
    if (hn.rect.size.height > 0.0) return hn.rect.size.height;
    if (tree.getPropsConst(mount)) |np| {
        for (np.items.items) |prop| {
            if (prop.tag == .height and prop.value == .length) {
                switch (prop.value.length) {
                    .px, .dp => |v| if (v > 0.0) return v,
                    else => {},
                }
            }
        }
    }
    return @max(1.0, fallback_viewport_h);
}

/// As `constrainedViewHeight`, across.
pub fn constrainedViewWidth(tree: *const ui.tree.MountTree, mount: ui.ids.MountId, fallback_viewport_w: f32) f32 {
    const hn = tree.resolveConst(mount) orelse return @max(1.0, fallback_viewport_w);
    if (hn.rect.size.width > 0.0) return hn.rect.size.width;
    if (tree.propOf(mount, .width)) |v| switch (v.length) {
        .px, .dp => |w| if (w > 0.0) return w,
        else => {},
    };
    return @max(1.0, fallback_viewport_w);
}

/// Read a `u64` reactive `Cell` or `Memo` source directly from `Graph` without
/// subscribing the enclosing build scope (narrow visual binding path).
pub fn peekU64Source(graph: *const reactive.Graph, id: reactive.ids.NodeId) ?u64 {
    const rec = graph.resolveNodeConst(id) orelse return null;
    if (!rec.has_value) return null;
    const ptr = rec.value.asConstPtr(u64) orelse return null;
    return ptr.*;
}

/// Compute minimal scroll offset so row `row_idx` is fully visible inside
/// `[scroll_y, scroll_y + inner_h]` with a small edge margin for focus rings.
pub fn revealOffsetForRow(
    scroll_y: f32,
    inner_h: f32,
    row_height: f32,
    item_count: usize,
    row_idx: usize,
) f32 {
    if (item_count == 0 or row_idx >= item_count) return 0.0;
    const total_inner = @as(f32, @floatFromInt(item_count)) * row_height;
    const max_s = @max(0.0, total_inner - inner_h);
    const clamped_cur = std.math.clamp(scroll_y, 0.0, max_s);
    const row_top = @as(f32, @floatFromInt(row_idx)) * row_height;
    const row_bottom = row_top + row_height;
    const margin = @min(4.0, @max(0.0, (inner_h - row_height) * 0.5));
    var next_s = clamped_cur;
    if (row_height >= inner_h) {
        next_s = row_top;
    } else if (row_top - margin < clamped_cur) {
        next_s = row_top - margin;
    } else if (row_bottom + margin > clamped_cur + inner_h) {
        next_s = row_bottom + margin - inner_h;
    }
    return std.math.clamp(next_s, 0.0, max_s);
}

/// Compute minimal scroll offset for a variable-height Fenwick-indexed row so
/// `row_idx` is fully visible inside `[scroll_y, scroll_y + inner_h]`.
pub fn revealOffsetForVariableRow(
    scroll_y: f32,
    inner_h: f32,
    fh: *const ui.virtual_list.FenwickHeights,
    row_idx: usize,
) f32 {
    const n = fh.count();
    if (n == 0 or row_idx >= n) return 0.0;
    const total_inner = fh.totalHeight();
    const max_s = @max(0.0, total_inner - @as(f64, inner_h));
    const clamped_cur = std.math.clamp(@as(f64, scroll_y), 0.0, max_s);
    const row_top = fh.prefixSum(row_idx);
    const row_h = fh.heightAt(row_idx);
    const row_bottom = row_top + row_h;
    const margin = @min(4.0, @max(0.0, (@as(f64, inner_h) - row_h) * 0.5));
    var next_s = clamped_cur;
    if (row_h >= inner_h) {
        next_s = row_top;
    } else if (row_top - margin < clamped_cur) {
        next_s = row_top - margin;
    } else if (row_bottom + margin > clamped_cur + @as(f64, inner_h)) {
        next_s = row_bottom + margin - @as(f64, inner_h);
    }
    return @floatCast(std.math.clamp(next_s, 0.0, max_s));
}

/// Carry forward runtime-only scroll/selection/range state when a parent scope
/// re-registers the same `.virtual_list` mount so overlapping rows stay cached
/// and ordinary range/selection tracking continues seamlessly.
pub fn preserveExistingState(prev_list: []const VirtualListEntry, next_entry: *VirtualListEntry) void {
    for (prev_list) |prev| {
        if (prev.mount.eql(next_entry.mount)) {
            next_entry.last_start = prev.last_start;
            next_entry.last_end = prev.last_end;
            next_entry.last_item_count = prev.last_item_count;
            next_entry.last_reveal_seq = prev.last_reveal_seq;
            next_entry.last_inner_h = prev.last_inner_h;
            next_entry.last_active_key = prev.last_active_key;
            next_entry.anchor_index = prev.anchor_index;
            next_entry.anchor_id = prev.anchor_id;
            next_entry.anchor_offset = prev.anchor_offset;
            next_entry.at_end = prev.at_end;
            next_entry.noted_offset = prev.noted_offset;
            next_entry.last_visible = prev.last_visible;
            next_entry.scroll_request = prev.scroll_request;
            // Reconcile rows on parent-scope rebuild (handles reorder/insert/delete
            // where `item_count` may stay identical) while preserving `last_*`
            // scroll/reveal state so `commitSubtreeInto` reuses keyed mounts!
            next_entry.dirty = true;
            return;
        }
    }
}

/// Reconcile `target_key` onto currently realized row mounts inside `vl.mount`
/// using only `HotNode.flag_selected` + `.paint` dirty bits (zero rebuild, zero
/// Zafi layout, zero Cozmic glyph reshape!).
pub fn syncSelectionFlags(
    tree: *ui.tree.MountTree,
    vl_mount: ui.ids.MountId,
    target_key: ?ui.ids.Key,
) bool {
    const hn = tree.resolveConst(vl_mount) orelse return false;
    var changed = false;
    var child_slot = hn.first_child;
    while (child_slot != ui.hot_node.none_slot) {
        const cn = tree.hot.items[child_slot];
        const cm = ui.ids.MountId.init(child_slot, cn.generation);
        const is_sel = if (target_key) |tk| tree.keyOf(cm).eql(tk) else false;
        const had_sel = (cn.flags & ui.hot_node.HotNode.flag_selected) != 0;
        if (is_sel != had_sel) {
            var mut_n = &tree.hot.items[child_slot];
            if (is_sel) {
                mut_n.flags |= ui.hot_node.HotNode.flag_selected;
            } else {
                mut_n.flags &= ~ui.hot_node.HotNode.flag_selected;
            }
            ui.invalidation.markDirty(tree, cm, ui.props.DirtySet.initOne(.paint));
            changed = true;
        }
        child_slot = cn.next_sibling;
    }
    return changed;
}

/// Reusable state container holding `virtual_lists` and row offsets so
/// `UiRuntime` delegates virtual range bookkeeping cleanly.
pub const VirtualHost = struct {
    allocator: std.mem.Allocator,
    lists: std.ArrayList(VirtualListEntry) = .empty,
    row_offsets: std.AutoHashMapUnmanaged(ui.ids.MountId, f32) = .empty,
    fenwicks: std.AutoHashMapUnmanaged(ui.ids.MountId, ui.virtual_list.FenwickHeights) = .empty,
    /// Measured heights by item id, for lists of estimated rows with ids, so
    /// heights follow their items when rows are inserted or removed.
    measured: std.AutoHashMapUnmanaged(ui.ids.MountId, std.AutoHashMapUnmanaged(u64, f32)) = .empty,
    backup_lists: std.ArrayList(VirtualListEntry) = .empty,
    /// `View.virtualGrid`s, by mount.
    grids: std.ArrayList(GridEntry) = .empty,
    row_builds: u64 = 0,
    reveals_applied: u64 = 0,

    pub fn init(allocator: std.mem.Allocator) VirtualHost {
        return .{ .allocator = allocator };
    }

    pub fn deinit(self: *VirtualHost) void {
        var mit = self.measured.valueIterator();
        while (mit.next()) |m| m.deinit(self.allocator);
        self.measured.deinit(self.allocator);
        for (self.grids.items) |*g| g.grid.deinit();
        self.grids.deinit(self.allocator);
        var fit = self.fenwicks.valueIterator();
        while (fit.next()) |fh| fh.deinit();
        self.fenwicks.deinit(self.allocator);
        self.backup_lists.deinit(self.allocator);
        self.row_offsets.deinit(self.allocator);
        self.lists.deinit(self.allocator);
        self.* = undefined;
    }

    /// Clear virtual list callback pointers (`build_row_fn`, `ctx`) and Fenwick
    /// height trees before unloading a guest `.so`; `ScrollController` offsets
    /// stay preserved in the host runtime and rows re-realize cleanly on rebuild.
    pub fn resetForHmr(self: *VirtualHost) void {
        var mit = self.measured.valueIterator();
        while (mit.next()) |m| m.deinit(self.allocator);
        self.measured.clearRetainingCapacity();
        for (self.grids.items) |*g| g.grid.deinit();
        self.grids.clearRetainingCapacity();
        var fit = self.fenwicks.valueIterator();
        while (fit.next()) |fh| fh.deinit();
        self.fenwicks.clearRetainingCapacity();
        self.backup_lists.clearRetainingCapacity();
        self.row_offsets.clearRetainingCapacity();
        self.lists.clearRetainingCapacity();
    }

    pub fn pruneDeadOffsets(self: *VirtualHost, tree: *const ui.tree.MountTree) void {
        while (true) {
            var dead: ?ui.ids.MountId = null;
            var it = self.row_offsets.keyIterator();
            while (it.next()) |kp| {
                if (!tree.isAlive(kp.*)) {
                    dead = kp.*;
                    break;
                }
            }
            if (dead) |dm| {
                _ = self.row_offsets.remove(dm);
            } else break;
        }
        while (true) {
            var dead: ?ui.ids.MountId = null;
            var it = self.fenwicks.keyIterator();
            while (it.next()) |kp| {
                if (!tree.isAlive(kp.*)) {
                    dead = kp.*;
                    break;
                }
            }
            if (dead) |dm| {
                if (self.fenwicks.fetchRemove(dm)) |kv| {
                    var fh = kv.value;
                    fh.deinit();
                }
                if (self.measured.fetchRemove(dm)) |kv| {
                    var m = kv.value;
                    m.deinit(self.allocator);
                }
            } else break;
        }
        core.table.tidy(&self.row_offsets);
        core.table.tidy(&self.fenwicks);
        core.table.tidy(&self.measured);
    }

    /// Resolve effective active key, active index, and reveal sequence from
    /// narrow reactive sources (falling back to static staged fields).
    pub fn resolveSelectionAndReveal(graph: *const reactive.Graph, vl: *const VirtualListEntry) struct {
        active_key: ?ui.ids.Key,
        active_index: ?usize,
        reveal_seq: u64,
    } {
        const eff_key: ?ui.ids.Key = if (vl.active_item_id_source) |src| blk: {
            const raw = peekU64Source(graph, src) orelse break :blk vl.active_key;
            break :blk if (raw == 0) null else ui.ids.Key.item(raw);
        } else vl.active_key;

        const eff_index: ?usize = if (vl.active_index_source) |src| blk: {
            const raw = peekU64Source(graph, src) orelse break :blk vl.active_index;
            break :blk if (raw == std.math.maxInt(u64)) null else @intCast(raw);
        } else vl.active_index;

        const eff_seq: u64 = if (vl.reveal_seq_source) |src|
            peekU64Source(graph, src) orelse vl.reveal_seq
        else
            vl.reveal_seq;

        return .{ .active_key = eff_key, .active_index = eff_index, .reveal_seq = eff_seq };
    }

    pub fn updateOffsets(
        self: *VirtualHost,
        tree: *const ui.tree.MountTree,
        vl: *const VirtualListEntry,
        start: usize,
        end: usize,
        scroll_y: f32,
        pad_top: f32,
    ) !bool {
        const refreshed_hn = tree.resolveConst(vl.mount) orelse return false;
        const fh_opt = if (vl.has_variable_heights) self.fenwicks.getPtr(vl.mount) else null;
        var changed = false;
        var child_slot = refreshed_hn.first_child;
        var row_cursor = start;
        while (child_slot != ui.hot_node.none_slot and row_cursor < end) : (row_cursor += 1) {
            const cn = tree.hot.items[child_slot];
            const cm = ui.ids.MountId.init(child_slot, cn.generation);
            const y_rel: f32 = if (fh_opt) |fh|
                fh.localOffsetF32(row_cursor, @as(f64, scroll_y) - @as(f64, pad_top))
            else
                @floatCast(@as(f64, @floatFromInt(row_cursor)) * @as(f64, vl.row_height) - @as(f64, scroll_y) + @as(f64, pad_top));
            if (self.row_offsets.getPtr(cm)) |existing| {
                if (@abs(existing.* - y_rel) > 0.001) {
                    existing.* = y_rel;
                    changed = true;
                }
            } else {
                try self.row_offsets.put(self.allocator, cm, y_rel);
                changed = true;
            }
            child_slot = cn.next_sibling;
        }
        return changed;
    }
};

// ---- virtual grids ----

pub const GridEntry = struct {
    mount: ui.ids.MountId,
    grid: ui.virtual_grid.VirtualGrid,
    ctx: ?*anyopaque,
    build_cell_fn: ui.descriptor.VirtualCellBuildFn,
    last: ?ui.virtual_grid.GridRange = null,
    dirty: bool = true,
};

fn gridSizes(g: *ui.virtual_grid.VirtualGrid, sg: ui.descriptor.StagedVirtualGrid) !void {
    if (sg.row_heights) |hs| for (hs[0..@min(hs.len, sg.rows)], 0..) |h, i| try g.rows.setHeight(i, @max(1, h));
    if (sg.col_widths) |ws| for (ws[0..@min(ws.len, sg.cols)], 0..) |w, i| try g.cols.setHeight(i, @max(1, w));
}

/// Take the grids a build staged: replace those under `owner` (all of them
/// for a whole rebuild) and keep what is unchanged of each.
pub fn registerGrids(rt: anytype, staged: *const ui.descriptor.StagedTree, owner: ?ui.ids.MountId) !void {
    const vh = &rt.virtual_host;
    var i: usize = 0;
    while (i < vh.grids.items.len) {
        const m = vh.grids.items[i].mount;
        const replaced = !rt.host.tree.isAlive(m) or owner == null or rt.isDescendantOf(m, owner.?);
        const restaged = for (staged.virtual_grids.items) |sg| {
            if (rt.staged_to_mount.get(sg.node_index)) |sm| if (sm.eql(m)) break true;
        } else false;
        if (replaced and !restaged) {
            var gone = vh.grids.orderedRemove(i);
            gone.grid.deinit();
            continue;
        }
        i += 1;
    }
    for (staged.virtual_grids.items) |sg| {
        const m = rt.staged_to_mount.get(sg.node_index) orelse continue;
        var grid = try ui.virtual_grid.VirtualGrid.init(rt.allocator, sg.rows, sg.cols, sg.row_height, sg.col_width);
        errdefer grid.deinit();
        try gridSizes(&grid, sg);
        grid.sticky_rows = @min(sg.sticky_rows, sg.rows);
        grid.sticky_cols = @min(sg.sticky_cols, sg.cols);
        grid.overscan_rows = sg.overscan_rows;
        grid.overscan_cols = sg.overscan_cols;
        for (vh.grids.items) |*e| {
            if (!e.mount.eql(m)) continue;
            e.grid.deinit();
            e.grid = grid;
            e.ctx = sg.ctx;
            e.build_cell_fn = sg.build_cell_fn;
            e.dirty = true;
            break;
        } else try vh.grids.append(rt.allocator, .{ .mount = m, .grid = grid, .ctx = sg.ctx, .build_cell_fn = sg.build_cell_fn });
    }
}

fn cellKey(row: usize, col: usize) ui.ids.Key {
    return ui.ids.Key.item((@as(u64, @intCast(row)) << 32) | @as(u64, @intCast(col)));
}

/// Stage the box a cell's content goes in: placed at its spot in the whole
/// grid, kept at the edge if it is a header cell, and filled by the app.
fn stageCell(rt: anytype, e: *GridEntry, row: usize, col: usize, rctx: anytype, diag: *ui.errors.Diagnostic) !void {
    const st = &rt.host.staged;
    const idx = try st.appendNode(0, cellKey(row, col), .panel, .none);
    st.nodes.items[idx].role = .table_cell;
    const x: f32 = @floatCast(e.grid.cols.prefixSum(col));
    const y: f32 = @floatCast(e.grid.rows.prefixSum(row));
    try st.addProp(idx, .{ .tag = .position_mode, .value = .{ .position_val = .absolute } });
    try st.addProp(idx, .{ .tag = .inset, .value = .{ .f32x4 = (ui.props.OptionalInsets{ .top = y, .left = x }).toRaw() } });
    try st.addProp(idx, .{ .tag = .width, .value = .{ .length = .{ .px = @floatCast(e.grid.cols.heightAt(col)) } } });
    try st.addProp(idx, .{ .tag = .height, .value = .{ .length = .{ .px = @floatCast(e.grid.rows.heightAt(row)) } } });
    var bits: u32 = 0;
    if (row < e.grid.sticky_rows) bits |= sticky.top;
    if (col < e.grid.sticky_cols) bits |= sticky.left;
    if (bits != 0) try st.addProp(idx, .{ .tag = .sticky, .value = .{ .u32_val = bits } });
    try e.build_cell_fn(e.ctx, st, rt.graph, @ptrCast(diag), idx, row, col, rctx, @TypeOf(rctx.*).record);
}

/// Build the cells of each virtual grid that are near the view, when the
/// view moved past what was built or the grid changed.
pub fn syncGrids(rt: anytype) !void {
    const tree = &rt.host.tree;
    for (rt.virtual_host.grids.items) |*e| {
        if (!tree.isAlive(e.mount)) continue;
        e.grid.viewport = .init(constrainedViewWidth(tree, e.mount, rt.host.viewport.width), constrainedViewHeight(tree, e.mount, rt.host.viewport.height));
        const content = e.grid.contentSize();
        e.grid.scroll_x = std.math.clamp(rt.scroll.getOffsetX(e.mount), 0, @max(0, content.width - e.grid.viewport.width));
        e.grid.scroll_y = std.math.clamp(rt.scroll.getOffset(e.mount), 0, @max(0, content.height - e.grid.viewport.height));
        const range = e.grid.visibleRange();
        if (!e.dirty and e.last != null and std.meta.eql(e.last.?, range)) continue;

        const Ctx = @TypeOf(rt.*).RecorderCtx;
        rt.reusable_vlist_pending.clearRetainingCapacity();
        var rctx: Ctx = .{ .alloc = rt.allocator, .pending = rt.reusable_vlist_pending };
        rt.reusable_vlist_pending = .empty;
        defer rt.reusable_vlist_pending = rctx.pending;
        var diag: ui.errors.Diagnostic = .{};

        const st = &rt.host.staged;
        st.base_path = if (tree.getPropsConst(e.mount)) |np| np.path else ui.widget.root_path;
        try st.begin(rt.host.reconciler.nextEpoch());
        errdefer st.end();
        // A box as large as the whole grid gives the area its scroll extent.
        const extent = try st.appendNode(0, ui.ids.Key.name("extent"), .spacer, .none);
        try st.addProp(extent, .{ .tag = .width, .value = .{ .length = .{ .px = content.width } } });
        try st.addProp(extent, .{ .tag = .height, .value = .{ .length = .{ .px = content.height } } });
        try st.addProp(extent, .{ .tag = .pointer_transparent, .value = .{ .bool_val = true } });
        const sr = e.grid.sticky_rows;
        const sc = e.grid.sticky_cols;
        // Body cells first, then header rows, header columns and corners, so
        // what stays in view paints over what scrolls under it.
        for (@max(range.row_start, sr)..range.row_end) |r| for (@max(range.col_start, sc)..range.col_end) |c| try stageCell(rt, e, r, c, &rctx, &diag);
        for (0..sr) |r| for (@max(range.col_start, sc)..range.col_end) |c| try stageCell(rt, e, r, c, &rctx, &diag);
        for (@max(range.row_start, sr)..range.row_end) |r| for (0..sc) |c| try stageCell(rt, e, r, c, &rctx, &diag);
        for (0..sr) |r| for (0..sc) |c| try stageCell(rt, e, r, c, &rctx, &diag);
        st.end();

        try rt.staged_to_mount.ensureTotalCapacity(rt.allocator, @intCast(st.nodes.items.len));
        try rt.prepareScopeActionSwap(e.mount, &rctx);
        try rt.host.reconciler.commitSubtreeInto(tree, e.mount, st);
        rt.staged_to_mount.clearRetainingCapacity();
        for (rt.host.reconciler.mounted_pairs.items) |p| rt.staged_to_mount.putAssumeCapacity(p.staged_index, p.mount);
        rt.applyPreparedScopeActions(e.mount, &rctx);
        try rt.registerRows(st);
        e.last = range;
        e.dirty = false;
        rt.stats.virtual_row_builds += range.visibleCount();
        // Cells built again as they were change nothing on screen.
        if (rt.host.tree.dirty_summary.count() > 0) rt.needs_paint = true;
    }
}

// ---- lists v2: measured rows, anchors, following the end, scrolling to a row ----

/// Heights for a list of estimated rows whose row count changed: the guess,
/// except for rows already measured, found by id when the list has ids and
/// by index when it does not.
pub fn buildEstimated(vh: *VirtualHost, mount: ui.ids.MountId, fh: *ui.virtual_list.FenwickHeights, svl: ui.descriptor.StagedVirtualList) !void {
    try fh.buildUniform(svl.item_count, svl.row_height);
    if (svl.row_key_fn) |key_of| {
        const known = vh.measured.getPtr(mount) orelse return;
        if (known.count() == 0) return;
        for (0..svl.item_count) |i| {
            if (known.get(key_of(svl.ctx, i))) |h| try fh.setHeight(i, h);
        }
    } else if (vh.fenwicks.getPtr(mount)) |old| {
        for (0..@min(old.count(), svl.item_count)) |i| {
            const h = old.heightAt(i);
            if (h != svl.row_height) try fh.setHeight(i, h);
        }
    }
}

/// Top of row `index` from the list's content top, padding excluded.
pub fn rowTop(vh: *const VirtualHost, vl: *const VirtualListEntry, index: usize) f64 {
    if (vl.has_variable_heights) if (vh.fenwicks.getPtr(vl.mount)) |fh| return fh.prefixSum(index);
    return @as(f64, @floatFromInt(index)) * vl.row_height;
}

pub fn rowHeightAt(vh: *const VirtualHost, vl: *const VirtualListEntry, index: usize) f64 {
    if (vl.has_variable_heights) if (vh.fenwicks.getPtr(vl.mount)) |fh| return fh.heightAt(index);
    return vl.row_height;
}

pub fn contentHeight(vh: *const VirtualHost, vl: *const VirtualListEntry) f64 {
    if (vl.has_variable_heights) if (vh.fenwicks.getPtr(vl.mount)) |fh| return fh.totalHeight();
    return @as(f64, @floatFromInt(vl.item_count)) * vl.row_height;
}

/// The row under content offset `y`.
pub fn indexAt(vh: *const VirtualHost, vl: *const VirtualListEntry, y: f64) usize {
    if (vl.item_count == 0) return 0;
    if (vl.has_variable_heights) if (vh.fenwicks.getPtr(vl.mount)) |fh| return fh.indexAtOffset(y);
    const i: usize = @intFromFloat(@max(0, @floor(y / vl.row_height)));
    return @min(i, vl.item_count - 1);
}

/// Remember which row is at the top of the view (`scroll_y` is the list's
/// offset, padding included) and whether the view is at the end.
pub fn noteAnchor(vh: *const VirtualHost, vl: *VirtualListEntry, scroll_y: f32, max_scroll: f32, pad_top: f32) void {
    vl.at_end = max_scroll <= 0.5 or scroll_y >= max_scroll - 0.5;
    vl.noted_offset = scroll_y;
    if (vl.item_count == 0) {
        vl.anchor_id = null;
        return;
    }
    const y = @max(0, @as(f64, scroll_y) - pad_top);
    const i = indexAt(vh, vl, y);
    vl.anchor_index = i;
    vl.anchor_offset = y - rowTop(vh, vl, i);
    vl.anchor_id = if (vl.row_key_fn) |f| f(vl.ctx, i) else null;
}

/// Whether a list that follows its end should stay there: it was at the end
/// and nobody scrolled it since (`offset` is its offset now).
pub fn following(vl: *const VirtualListEntry, offset: f32) bool {
    return vl.follow_end and vl.at_end and @abs(offset - vl.noted_offset) < 0.5;
}

/// Where the anchored item is now, looking near where it was first.
fn findAnchor(vl: *const VirtualListEntry, id: u64) ?usize {
    const f = vl.row_key_fn orelse return null;
    const n = vl.item_count;
    if (n == 0) return null;
    const from = @min(vl.anchor_index, n - 1);
    // Out from the old place, both ways: inserts and removals near the view
    // are found at once.
    var d: usize = 0;
    while (d < n) : (d += 1) {
        if (from + d < n and f(vl.ctx, from + d) == id) return from + d;
        if (d > 0 and d <= from and f(vl.ctx, from - d) == id) return from - d;
        if (from + d >= n and d > from) break;
    }
    return null;
}

/// The offset that keeps the view where it was after the list's rows or
/// their heights changed: at the end when following it, else on the
/// anchored row. Null when nothing needs to move.
pub fn anchoredOffset(vh: *const VirtualHost, vl: *VirtualListEntry, offset: f32, view_h: f32, pad_top: f32, pad_bottom: f32) ?f32 {
    const total: f64 = contentHeight(vh, vl) + pad_top + pad_bottom;
    const max: f64 = @max(0, total - view_h);
    if (following(vl, offset)) return @floatCast(max);
    var index = vl.anchor_index;
    if (vl.anchor_id) |id| {
        const same = vl.row_key_fn != null and index < vl.item_count and vl.row_key_fn.?(vl.ctx, index) == id;
        if (!same) index = findAnchor(vl, id) orelse return null;
    } else if (index >= vl.item_count) return null;
    vl.anchor_index = index;
    return @floatCast(std.math.clamp(rowTop(vh, vl, index) + vl.anchor_offset + pad_top, 0, max));
}

/// The offset that shows row `index` as `alignment` asks.
pub fn offsetForIndex(vh: *const VirtualHost, vl: *const VirtualListEntry, index: usize, alignment: ui.virtual_list.ScrollAlign, current: f32, view_h: f32, pad_top: f32, pad_bottom: f32) f32 {
    if (vl.item_count == 0) return 0;
    const i = @min(index, vl.item_count - 1);
    const inner_h: f64 = @max(1, @as(f64, view_h) - pad_top - pad_bottom);
    const top = rowTop(vh, vl, i);
    const h = rowHeightAt(vh, vl, i);
    const max: f64 = @max(0, contentHeight(vh, vl) + pad_top + pad_bottom - view_h);
    const cur: f64 = @as(f64, current) - pad_top;
    const want: f64 = switch (alignment) {
        .start => top,
        .end => top + h - inner_h,
        .center => top + h / 2 - inner_h / 2,
        .nearest => if (top < cur) top else if (top + h > cur + inner_h) top + h - inner_h else cur,
    };
    return @floatCast(std.math.clamp(want + pad_top, 0, max));
}

/// Read the height each built row of an estimated list got from layout and
/// correct the list's heights, keeping the anchored row where it is on
/// screen. Returns whether the rows in sight may have changed, so the list
/// has to be built and laid out again this frame.
pub fn measureRows(rt: anytype) !bool {
    var again = false;
    const tree = &rt.host.tree;
    for (rt.virtual_host.lists.items) |*vl| {
        if (!vl.estimated or !tree.isAlive(vl.mount)) continue;
        const fh = rt.virtual_host.fenwicks.getPtr(vl.mount) orelse continue;
        const hn = tree.resolveConst(vl.mount) orelse continue;
        const insets = readPaddingInsets(tree, vl.mount);
        const view_h = hn.rect.size.height;
        // Each row is one node; anything else cannot be told apart.
        var n_children: usize = 0;
        var c = hn.first_child;
        while (c != ui.hot_node.none_slot) : (n_children += 1) c = tree.hot.items[c].next_sibling;
        if (n_children != vl.last_end - vl.last_start) continue;

        const old_scroll = rt.scroll.getOffset(vl.mount);
        const old_max: f32 = @floatCast(@max(0, fh.totalHeight() + insets.top + insets.bottom - view_h));
        noteAnchor(&rt.virtual_host, vl, std.math.clamp(old_scroll, 0, old_max), old_max, insets.top);

        var changed = false;
        const known: ?*std.AutoHashMapUnmanaged(u64, f32) = if (vl.row_key_fn != null) blk: {
            const gop = try rt.virtual_host.measured.getOrPut(rt.allocator, vl.mount);
            if (!gop.found_existing) gop.value_ptr.* = .empty;
            break :blk gop.value_ptr;
        } else null;
        c = hn.first_child;
        var i = vl.last_start;
        while (c != ui.hot_node.none_slot and i < vl.item_count) : (i += 1) {
            const cn = tree.hot.items[c];
            const h: f64 = @max(1, cn.rect.size.height);
            if (@abs(h - fh.heightAt(i)) > 0.25) {
                try fh.setHeight(i, h);
                changed = true;
            }
            if (known) |k| try k.put(rt.allocator, vl.row_key_fn.?(vl.ctx, i), @floatCast(h));
            c = cn.next_sibling;
        }
        var target: ?f32 = null;
        if (changed) {
            const total: f32 = @floatCast(fh.totalHeight() + insets.top + insets.bottom);
            try rt.scroll.virtual_totals.put(rt.allocator, vl.mount, total);
            target = anchoredOffset(&rt.virtual_host, vl, old_scroll, view_h, insets.top, insets.bottom);
        }
        // A scroll to a row aims again once that row has its real height.
        if (vl.scroll_request) |*req| {
            const built = req.index >= vl.last_start and req.index < vl.last_end;
            target = offsetForIndex(&rt.virtual_host, vl, req.index, req.alignment, target orelse old_scroll, view_h, insets.top, insets.bottom);
            req.tries += 1;
            if ((built and !changed) or req.tries > 8) vl.scroll_request = null;
        }
        if (target) |t| {
            if (@abs(t - old_scroll) > 0.01) {
                try rt.scroll.offsets.put(rt.allocator, vl.mount, t);
                rt.scroll.scroll_events += 1;
            }
        }
        if (changed or target != null) {
            const scroll_y = rt.scroll.getOffset(vl.mount);
            const inner_h = @max(1.0, view_h - insets.top - insets.bottom);
            const range = fh.visibleRange(scroll_y - insets.top, inner_h, vl.overscan);
            _ = try rt.virtual_host.updateOffsets(tree, vl, vl.last_start, vl.last_end, scroll_y, insets.top);
            const max_now: f32 = @floatCast(@max(0, fh.totalHeight() + insets.top + insets.bottom - view_h));
            noteAnchor(&rt.virtual_host, vl, std.math.clamp(scroll_y, 0, max_now), max_now, insets.top);
            if (range.start != vl.last_start or range.end != vl.last_end or vl.scroll_request != null) again = true;
            rt.needs_paint = true;
        }
    }
    return again;
}

/// Tell the app which rows are in sight when that changed.
pub fn tellVisible(rt: anytype, vl: *VirtualListEntry, scroll_y: f32, inner_h: f32, pad_top: f32) !void {
    const act = rt.actions.get(.{ .mount = vl.mount, .event = .scroll }) orelse return;
    var start: usize = 0;
    var end: usize = 0;
    if (vl.item_count > 0) {
        const y = @max(0, @as(f64, scroll_y) - pad_top);
        start = indexAt(&rt.virtual_host, vl, y);
        end = @min(vl.item_count, indexAt(&rt.virtual_host, vl, y + @max(0, @as(f64, inner_h) - 0.001)) + 1);
    }
    if (vl.last_visible[0] == start and vl.last_visible[1] == end) return;
    vl.last_visible = .{ start, end };
    rt.stats.actions_dispatched += 1;
    try rt.dispatchPayload(act, ui.virtual_list.ListRange{
        .start = @intCast(@min(start, std.math.maxInt(u32))),
        .end = @intCast(@min(end, std.math.maxInt(u32))),
        .count = @intCast(@min(vl.item_count, std.math.maxInt(u32))),
    });
    _ = try rt.graph.flushBindings();
    rt.needs_paint = true;
}

/// After a list's rows were replaced: keep the view on the anchored row, or
/// at the end when following it.
pub fn afterRegister(rt: anytype, first: usize) void {
    const tree = &rt.host.tree;
    for (rt.virtual_host.lists.items[first..]) |*vl| {
        if (!tree.isAlive(vl.mount)) continue;
        // A list seen for the first time has nothing to keep.
        if (vl.last_item_count == std.math.maxInt(usize)) continue;
        const insets = readPaddingInsets(tree, vl.mount);
        const view_h = constrainedViewHeight(tree, vl.mount, rt.host.viewport.height);
        const t = anchoredOffset(&rt.virtual_host, vl, rt.scroll.getOffset(vl.mount), view_h, insets.top, insets.bottom) orelse continue;
        if (@abs(t - rt.scroll.getOffset(vl.mount)) > 0.01) {
            // Called after the registration's commit point, so it cannot fail:
            // without room for the offset the view just stays where it is.
            rt.scroll.offsets.put(rt.allocator, vl.mount, t) catch continue;
            rt.scroll.scroll_events += 1;
            rt.needs_paint = true;
        }
    }
}

/// A row's height as a share means a share of the row's place in the list. Its
/// parent in the tree is the list itself, so that is worked out here.
pub fn sizeRowNodes(staged: *ui.descriptor.StagedTree, from: usize, height: f32) void {
    for (staged.nodes.items[from..]) |node| {
        if (node.parent_index != 0) continue;
        for (staged.props.items[node.props_start..][0..node.props_count]) |*p| {
            if (p.tag != .height) continue;
            switch (p.value.length) {
                .percent => |share| p.value = .{ .length = .{ .px = height * share } },
                .fill => p.value = .{ .length = .{ .px = height } },
                else => {},
            }
        }
    }
}

/// Add a property to the top-level nodes a row's builder made, from staged
/// index `from` on: their position in the list for assistive technology.
pub fn tagRowNodes(staged: *ui.descriptor.StagedTree, from: usize, index: usize, count: usize) !void {
    const pos: i64 = @intCast(@min(index + 1, std.math.maxInt(u32)));
    const size: i64 = @intCast(@min(count, std.math.maxInt(u32)));
    var i = from;
    while (i < staged.nodes.items.len) : (i += 1) {
        if (staged.nodes.items[i].parent_index != 0) continue;
        const prop: ui.props.PropEntry = .{ .tag = .set_position, .value = .{ .int_val = (pos << 32) | size } };
        const node = staged.nodes.items[i];
        const end: usize = node.props_start + node.props_count;
        // A node's properties are stored together, so they move to the end first.
        if (node.props_count > 0 and end != staged.props.items.len) {
            const start = staged.props.items.len;
            try staged.props.ensureUnusedCapacity(staged.allocator, @as(usize, node.props_count) + 1);
            staged.props.appendSliceAssumeCapacity(staged.props.items[node.props_start..end]);
            staged.nodes.items[i].props_start = @intCast(start);
        }
        try staged.addProp(@intCast(i), prop);
    }
}

test "the anchor keeps the view on the same item after rows are inserted above it" {
    const Data = struct {
        ids: []const u64,
        fn key(raw: ?*anyopaque, i: usize) u64 {
            const self: *const @This() = @ptrCast(@alignCast(raw.?));
            return self.ids[i];
        }
    };
    var before = Data{ .ids = &.{ 10, 11, 12, 13, 14, 15 } };
    var vh = VirtualHost.init(std.testing.allocator);
    defer vh.deinit();
    var vl: VirtualListEntry = .{
        .mount = ui.ids.MountId.init(1, 1),
        .item_count = 6,
        .row_height = 20,
        .overscan = 0,
        .ctx = &before,
        .build_row_fn = undefined,
        .row_key_fn = Data.key,
    };
    noteAnchor(&vh, &vl, 45, 120, 0);
    try std.testing.expectEqual(@as(usize, 2), vl.anchor_index);
    try std.testing.expectEqual(@as(?u64, 12), vl.anchor_id);
    try std.testing.expectApproxEqAbs(@as(f64, 5), vl.anchor_offset, 0.001);

    // Two rows come in at the top: item 12 is now at index 4.
    var after = Data{ .ids = &.{ 1, 2, 10, 11, 12, 13, 14, 15 } };
    vl.ctx = &after;
    vl.item_count = 8;
    try std.testing.expectApproxEqAbs(@as(f32, 85), anchoredOffset(&vh, &vl, 45, 40, 0, 0).?, 0.001);

    // Following the end wins while at the end.
    vl.follow_end = true;
    vl.at_end = true;
    vl.noted_offset = 80;
    try std.testing.expectApproxEqAbs(@as(f32, 120), anchoredOffset(&vh, &vl, 80, 40, 0, 0).?, 0.001);
    // Unless someone scrolled it since.
    try std.testing.expect(!following(&vl, 60));
    try std.testing.expectApproxEqAbs(@as(f32, 60), offsetForIndex(&vh, &vl, 3, .start, 0, 40, 0, 0), 0.001);
    try std.testing.expectApproxEqAbs(@as(f32, 50), offsetForIndex(&vh, &vl, 3, .center, 0, 40, 0, 0), 0.001);
    try std.testing.expectApproxEqAbs(@as(f32, 40), offsetForIndex(&vh, &vl, 3, .end, 0, 40, 0, 0), 0.001);
    try std.testing.expectApproxEqAbs(@as(f32, 50), offsetForIndex(&vh, &vl, 3, .nearest, 50, 40, 0, 0), 0.001);
    try std.testing.expectApproxEqAbs(@as(f32, 60), offsetForIndex(&vh, &vl, 3, .nearest, 70, 40, 0, 0), 0.001);
}
