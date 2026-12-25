//! Modular virtual-list range realization, constrained viewport reveal by
//! stable item identity/index, narrow `flag_selected` visual binding (zero
//! parent-scope rebuild or row text reshape on selection movement), and
//! reusable per-range scratch buffers.
const std = @import("std");
const core = @import("../core/root.zig");
const reactive = @import("../reactive/root.zig");
const ui = @import("../ui/root.zig");
const input_mod = @import("input.zig");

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
    backup_lists: std.ArrayList(VirtualListEntry) = .empty,
    row_builds: u64 = 0,
    reveals_applied: u64 = 0,

    pub fn init(allocator: std.mem.Allocator) VirtualHost {
        return .{ .allocator = allocator };
    }

    pub fn deinit(self: *VirtualHost) void {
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
            } else break;
        }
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
