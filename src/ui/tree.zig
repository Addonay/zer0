//! Retained UI mount tree storing contiguous 64-byte `HotNode` records,
//! intrusive doubly-linked sibling topology, cold side tables, retained text
//! pool, handlers, reactive scopes, and invariant checking (spec/04-identity.md,
//! spec/53-internals.md).
const std = @import("std");
const core = @import("../core/root.zig");
const utils = @import("../utils/root.zig");
const reactive = @import("../reactive/root.zig");
const ids = @import("ids.zig");
const source_loc = @import("source_loc.zig");
const props_mod = @import("props.zig");
const hot_node = @import("hot_node.zig");
const text_store = @import("text_store.zig");
const handler_mod = @import("handler.zig");
const semantics_mod = @import("semantics.zig");

pub const NodeProps = struct {
    items: std.ArrayList(props_mod.PropEntry) = .empty,
    label_text: ids.TextId = ids.TextId.invalid(),
    accessible_name_text: ids.TextId = ids.TextId.invalid(),
    font_family_text: ids.TextId = ids.TextId.invalid(),
    tip_text: ids.TextId = ids.TextId.invalid(),
    placeholder_text: ids.TextId = ids.TextId.invalid(),
    /// Styled runs and font settings of a label (`rich_text`).
    rich_text: ids.TextId = ids.TextId.invalid(),
    /// Track templates of a grid (`grid.encode`).
    grid_text: ids.TextId = ids.TextId.invalid(),
    path: u64 = 0,
    role: semantics_mod.Role = .none,
    heading_level: u8 = 0,
    actionable: bool = false,
    theme_id: ids.ThemeId = ids.ThemeId.invalid(),
    /// Optional retained reactive scope tied to this mount's lifetime.
    scope_id: ids.ScopeId = ids.ScopeId.invalid(),
    /// Optional reactive bindings attached directly to this mount.
    bindings: std.ArrayList(reactive.ids.BindingId) = .empty,
    /// Optional composing IME state or local editor snapshot marker (for reorder tests).
    composition_active: bool = false,
    composition_caret: usize = 0,
    /// Revision incremented whenever this mount's subtree commits.
    commit_rev: u64 = 1,
    /// Pending rebuild ticket version (0 = clean).
    rebuild_ticket: u64 = 0,
};

const all_dirty: core.flags.DirtySet = core.flags.DirtySet.initMany(&.{
    .style, .text, .measure, .layout, .paint, .composite, .hit, .semantics, .visibility, .subscription, .resource,
});

pub const MountTree = struct {
    allocator: std.mem.Allocator,
    namespace: ids.Namespace,
    hot: std.ArrayList(hot_node.HotNode) = .empty,
    free_head: u32 = hot_node.none_slot,
    live_count: usize = 0,
    root_id: ids.MountId = ids.MountId.invalid(),

    /// Cold side tables indexed by generational `MountId`.
    cold: utils.dense_map.SecondaryMap(ids.MountId, source_loc.ColdMeta),
    props_store: utils.dense_map.SecondaryMap(ids.MountId, NodeProps),

    texts: text_store.TextStore,
    handlers: handler_mod.HandlerTable,
    graph: *reactive.Graph,
    scopes: *reactive.ScopeTree,
    version: u64 = 1,
    /// Conservative flag set whenever any mounted node carries a non-zero `z_index`.
    has_nonzero_z: bool = false,
    /// Conservative union of dirty bits set since the last `invalidation.clearAll`.
    dirty_summary: core.flags.DirtySet = all_dirty,
    /// Reusable scratch buffers for `disposeSubtree` and pooled prop arrays.
    dispose_stack: std.ArrayList(ids.MountId) = .empty,
    dispose_order: std.ArrayList(ids.MountId) = .empty,
    free_prop_lists: std.ArrayList(std.ArrayList(props_mod.PropEntry)) = .empty,
    /// Total allocations/bytes accounted by subsystems.
    peak_nodes: usize = 0,
    /// The window's direction: rows and text of nodes with no `direction` of
    /// their own, or up the tree, run right to left.
    default_rtl: bool = false,

    pub fn init(
        allocator: std.mem.Allocator,
        namespace: ids.Namespace,
        graph: *reactive.Graph,
        scopes: *reactive.ScopeTree,
    ) !MountTree {
        var tree: MountTree = .{
            .allocator = allocator,
            .namespace = namespace,
            .cold = utils.dense_map.SecondaryMap(ids.MountId, source_loc.ColdMeta).init(allocator),
            .props_store = utils.dense_map.SecondaryMap(ids.MountId, NodeProps).init(allocator),
            .texts = text_store.TextStore.init(allocator),
            .handlers = handler_mod.HandlerTable.init(allocator),
            .graph = graph,
            .scopes = scopes,
        };
        errdefer tree.deinit();
        tree.root_id = try tree.allocMount(.root, ids.Key.name("root"), .none);
        return tree;
    }

    pub fn deinit(self: *MountTree) void {
        // Release all owned text refs, key copies, prop lists, and bindings.
        for (self.props_store.entries.items) |*entry| {
            if (entry.generation != 0) {
                self.releaseNodeProps(&entry.value, false);
            }
        }
        for (self.free_prop_lists.items) |*pl| {
            pl.deinit(self.allocator);
        }
        self.free_prop_lists.deinit(self.allocator);
        self.dispose_stack.deinit(self.allocator);
        self.dispose_order.deinit(self.allocator);
        for (self.cold.entries.items) |*entry| {
            if (entry.generation != 0) {
                if (entry.value.key_owned) |k| self.allocator.free(k);
                if (entry.value.debug_label) |d| self.allocator.free(d);
            }
        }
        self.cold.deinit();
        self.props_store.deinit();
        self.texts.deinit();
        self.handlers.deinit();
        self.hot.deinit(self.allocator);
        self.* = undefined;
    }

    /// Detach all reactive property bindings, reactive scopes, and retained
    /// event handlers from every live mount WITHOUT removing mounts, keys, or
    /// retained text strings (used during HMR swap before resetting `Graph`).
    pub fn detachReactiveAndHandlers(self: *MountTree) void {
        for (self.props_store.entries.items) |*entry| {
            if (entry.generation != 0) {
                for (entry.value.bindings.items) |bid| {
                    self.graph.disposeNode(reactive.ids.toNodeId(bid));
                }
                entry.value.bindings.clearRetainingCapacity();
                if (entry.value.scope_id.isValid()) {
                    self.scopes.disposeScope(entry.value.scope_id);
                    entry.value.scope_id = ids.ScopeId.invalid();
                }
            }
        }
        self.handlers.clearAll();
    }

    fn releaseNodeProps(self: *MountTree, np: *NodeProps, pool_items: bool) void {
        if (pool_items and np.items.capacity > 0 and self.free_prop_lists.items.len < 64) {
            np.items.clearRetainingCapacity();
            self.free_prop_lists.append(self.allocator, np.items) catch {
                np.items.deinit(self.allocator);
            };
            np.items = .empty;
        } else {
            np.items.deinit(self.allocator);
        }
        for (np.bindings.items) |bid| {
            self.graph.disposeNode(reactive.ids.toNodeId(bid));
        }
        np.bindings.deinit(self.allocator);
        if (np.label_text.isValid()) self.texts.release(np.label_text);
        if (np.accessible_name_text.isValid()) self.texts.release(np.accessible_name_text);
        if (np.font_family_text.isValid()) self.texts.release(np.font_family_text);
        if (np.tip_text.isValid()) self.texts.release(np.tip_text);
        if (np.placeholder_text.isValid()) self.texts.release(np.placeholder_text);
        if (np.rich_text.isValid()) self.texts.release(np.rich_text);
        if (np.grid_text.isValid()) self.texts.release(np.grid_text);
        if (np.scope_id.isValid()) self.scopes.disposeScope(np.scope_id);
        np.label_text = ids.TextId.invalid();
        np.accessible_name_text = ids.TextId.invalid();
        np.font_family_text = ids.TextId.invalid();
        np.tip_text = ids.TextId.invalid();
        np.placeholder_text = ids.TextId.invalid();
        np.rich_text = ids.TextId.invalid();
        np.grid_text = ids.TextId.invalid();
        np.scope_id = ids.ScopeId.invalid();
    }

    pub fn bumpVersion(self: *MountTree) u64 {
        self.version +%= 1;
        if (self.version == 0) self.version = 1;
        return self.version;
    }

    pub fn resolve(self: *MountTree, id: ids.MountId) ?*hot_node.HotNode {
        if (!id.isValid() or id.slot >= self.hot.items.len) return null;
        const n = &self.hot.items[id.slot];
        if (!n.isAlive() or n.generation != id.generation) return null;
        return n;
    }

    pub fn resolveConst(self: *const MountTree, id: ids.MountId) ?*const hot_node.HotNode {
        if (!id.isValid() or id.slot >= self.hot.items.len) return null;
        const n = &self.hot.items[id.slot];
        if (!n.isAlive() or n.generation != id.generation) return null;
        return n;
    }

    pub fn isAlive(self: *const MountTree, id: ids.MountId) bool {
        return self.resolveConst(id) != null;
    }

    pub fn getCold(self: *const MountTree, id: ids.MountId) ?*const source_loc.ColdMeta {
        return self.cold.getConst(id);
    }

    pub fn getProps(self: *MountTree, id: ids.MountId) ?*NodeProps {
        return self.props_store.get(id);
    }

    pub fn getPropsConst(self: *const MountTree, id: ids.MountId) ?*const NodeProps {
        return self.props_store.getConst(id);
    }

    pub fn keyOf(self: *const MountTree, id: ids.MountId) ids.Key {
        const meta = self.cold.getConst(id) orelse return .none;
        return meta.key;
    }

    pub fn labelOf(self: *const MountTree, id: ids.MountId) ?[]const u8 {
        const np = self.props_store.getConst(id) orelse return null;
        if (!np.label_text.isValid()) return null;
        return self.texts.get(np.label_text);
    }

    /// Whether the text kept as `id` is `text` already, which most of them are
    /// from one build to the next.
    fn keeps(self: *const MountTree, id: ids.TextId, text: ?[]const u8) bool {
        const wanted = text orelse return !id.isValid();
        return std.mem.eql(u8, self.texts.get(id) orelse return false, wanted);
    }

    pub fn setLabel(self: *MountTree, id: ids.MountId, text: []const u8) !bool {
        const node = self.resolve(id) orelse return error.StaleMount;
        const np = self.props_store.get(id) orelse return error.StaleMount;
        if (self.keeps(np.label_text, text)) return false;
        const next_id = try self.texts.retain(text);
        if (np.label_text.eql(next_id)) {
            self.texts.release(next_id);
            return false;
        }
        if (np.label_text.isValid()) self.texts.release(np.label_text);
        np.label_text = next_id;
        const mask = props_mod.PropTag.text.dirtyMask();
        node.mergeDirty(mask);
        self.dirty_summary = self.dirty_summary.unionWith(mask);
        return true;
    }

    pub fn setAccessibleName(self: *MountTree, id: ids.MountId, text: []const u8) !bool {
        const node = self.resolve(id) orelse return error.StaleMount;
        const np = self.props_store.get(id) orelse return error.StaleMount;
        if (self.keeps(np.accessible_name_text, text)) return false;
        const next_id = try self.texts.retain(text);
        if (np.accessible_name_text.eql(next_id)) {
            self.texts.release(next_id);
            return false;
        }
        if (np.accessible_name_text.isValid()) self.texts.release(np.accessible_name_text);
        np.accessible_name_text = next_id;
        node.addDirty(.semantics);
        self.dirty_summary.insert(.semantics);
        return true;
    }

    /// The font a mount asks for by name.
    pub fn familyOf(self: *const MountTree, id: ids.MountId) ?[]const u8 {
        const np = self.getPropsConst(id) orelse return null;
        if (!np.font_family_text.isValid()) return null;
        return self.texts.get(np.font_family_text);
    }

    pub fn setFontFamily(self: *MountTree, id: ids.MountId, family: ?[]const u8) !bool {
        const node = self.resolve(id) orelse return error.StaleMount;
        const np = self.props_store.get(id) orelse return error.StaleMount;
        if (self.keeps(np.font_family_text, family)) return false;
        const mask = props_mod.PropTag.font_size.dirtyMask();
        if (family) |fam| {
            const next_id = try self.texts.retain(fam);
            if (np.font_family_text.eql(next_id)) {
                self.texts.release(next_id);
                return false;
            }
            if (np.font_family_text.isValid()) self.texts.release(np.font_family_text);
            np.font_family_text = next_id;
            node.mergeDirty(mask);
            self.dirty_summary = self.dirty_summary.unionWith(mask);
            return true;
        }
        if (!np.font_family_text.isValid()) return false;
        self.texts.release(np.font_family_text);
        np.font_family_text = ids.TextId.invalid();
        node.mergeDirty(mask);
        self.dirty_summary = self.dirty_summary.unionWith(mask);
        return true;
    }

    /// Set or clear a label's styled runs and font settings. Returns whether
    /// they changed; a change reshapes the text.
    pub fn setRich(self: *MountTree, id: ids.MountId, bytes: ?[]const u8) !bool {
        const node = self.resolve(id) orelse return error.StaleMount;
        const np = self.props_store.get(id) orelse return error.StaleMount;
        if (self.keeps(np.rich_text, bytes)) return false;
        const next = if (bytes) |b| try self.texts.retain(b) else ids.TextId.invalid();
        const old = np.rich_text;
        if (old.eql(next)) {
            if (next.isValid()) self.texts.release(next);
            return false;
        }
        np.rich_text = next;
        if (old.isValid()) self.texts.release(old);
        const mask = props_mod.PropTag.text.dirtyMask().unionWith(props_mod.PropTag.font_size.dirtyMask());
        node.mergeDirty(mask);
        self.dirty_summary = self.dirty_summary.unionWith(mask);
        return true;
    }

    /// Set or clear a grid's encoded track templates. Returns whether they
    /// changed; a change lays the grid out again.
    pub fn setGrid(self: *MountTree, id: ids.MountId, bytes: ?[]const u8) !bool {
        const node = self.resolve(id) orelse return error.StaleMount;
        const np = self.props_store.get(id) orelse return error.StaleMount;
        if (self.keeps(np.grid_text, bytes)) return false;
        const next = if (bytes) |b| try self.texts.retain(b) else ids.TextId.invalid();
        const old = np.grid_text;
        if (old.eql(next)) {
            if (next.isValid()) self.texts.release(next);
            return false;
        }
        np.grid_text = next;
        if (old.isValid()) self.texts.release(old);
        const mask = props_mod.PropTag.gap.dirtyMask();
        node.mergeDirty(mask);
        self.dirty_summary = self.dirty_summary.unionWith(mask);
        return true;
    }

    /// The encoded track templates of a grid, null for any other node.
    pub fn gridOf(self: *const MountTree, id: ids.MountId) ?[]const u8 {
        const np = self.props_store.getConst(id) orelse return null;
        return if (np.grid_text.isValid()) self.texts.get(np.grid_text) else null;
    }

    /// Set or clear the tooltip. Returns whether it changed.
    pub fn setTip(self: *MountTree, id: ids.MountId, tip: ?[]const u8) !bool {
        const np = self.props_store.get(id) orelse return error.StaleMount;
        if (self.keeps(np.tip_text, tip)) return false;
        const next = if (tip) |t| try self.texts.retain(t) else ids.TextId.invalid();
        const old = np.tip_text;
        np.tip_text = next;
        if (old.isValid()) self.texts.release(old);
        return !old.eql(next);
    }

    pub fn setPlaceholder(self: *MountTree, id: ids.MountId, text: ?[]const u8) !bool {
        const np = self.props_store.get(id) orelse return error.StaleMount;
        if (self.keeps(np.placeholder_text, text)) return false;
        const next = if (text) |t| try self.texts.retain(t) else ids.TextId.invalid();
        const old = np.placeholder_text;
        np.placeholder_text = next;
        if (old.isValid()) self.texts.release(old);
        return !old.eql(next);
    }

    pub fn tipOf(self: *const MountTree, id: ids.MountId) ?[]const u8 {
        const np = self.props_store.getConst(id) orelse return null;
        return if (np.tip_text.isValid()) self.texts.get(np.tip_text) else null;
    }

    /// The `direction` a node asked for itself.
    pub fn ownDirection(self: *const MountTree, id: ids.MountId) props_mod.Direction {
        const v = self.propOf(id, .direction) orelse return .inherit;
        return std.enums.fromInt(props_mod.Direction, v.u32_val) orelse .inherit;
    }

    /// Whether rows and text run right to left at `id`: the nearest
    /// `direction` up the tree, else the window's.
    pub fn isRtlAt(self: *const MountTree, id: ids.MountId) bool {
        var slot = id.slot;
        var guard: usize = 0;
        while (slot != hot_node.none_slot and guard < 4096) : (guard += 1) {
            const n = self.hot.items[slot];
            if (!n.isAlive()) break;
            switch (self.ownDirection(ids.MountId.init(slot, n.generation))) {
                .ltr => return false,
                .rtl => return true,
                .inherit => {},
            }
            slot = n.parent;
        }
        return self.default_rtl;
    }

    /// Change the window's direction. Everything that inherits it is laid
    /// out and shaped again.
    pub fn setDefaultRtl(self: *MountTree, rtl: bool) void {
        if (self.default_rtl == rtl) return;
        self.default_rtl = rtl;
        if (self.resolve(self.root_id)) |root| root.mergeDirty(props_mod.PropTag.direction.dirtyMask().unionWith(props_mod.PropTag.text.dirtyMask()));
        self.dirty_summary = self.dirty_summary.unionWith(props_mod.PropTag.direction.dirtyMask().unionWith(props_mod.PropTag.text.dirtyMask()));
        _ = self.bumpVersion();
    }

    pub fn propOf(self: *const MountTree, id: ids.MountId, tag: props_mod.PropTag) ?props_mod.PropValue {
        const np = self.props_store.getConst(id) orelse return null;
        for (np.items.items) |p| if (p.tag == tag) return p.value;
        return null;
    }

    /// The live node built at `path`, if any.
    pub fn findPath(self: *const MountTree, path: u64) ?ids.MountId {
        for (self.hot.items, 0..) |hn, slot| {
            if (!hn.isAlive()) continue;
            const id = ids.MountId.init(@intCast(slot), hn.generation);
            const np = self.props_store.getConst(id) orelse continue;
            if (np.path == path) return id;
        }
        return null;
    }

    /// Make `scope` this mount's reactive scope, so releasing the mount
    /// disposes it. A scope the mount already had is disposed first.
    pub fn adoptScope(self: *MountTree, id: ids.MountId, scope: ids.ScopeId) bool {
        if (!self.isAlive(id)) return false;
        const np = self.props_store.get(id) orelse return false;
        if (np.scope_id.eql(scope)) return true;
        if (np.scope_id.isValid()) self.scopes.disposeScope(np.scope_id);
        np.scope_id = scope;
        if (self.resolve(id)) |node| node.flags |= hot_node.HotNode.flag_has_scope;
        return true;
    }

    /// Ensure this mount has a dedicated reactive `Scope` for `remember` state.
    pub fn ensureScope(self: *MountTree, id: ids.MountId) !reactive.Scope {
        if (!self.isAlive(id)) return error.StaleMount;
        const np = self.props_store.get(id) orelse return error.StaleMount;
        if (np.scope_id.isValid() and self.scopes.isAlive(np.scope_id)) {
            return .{ .tree = self.scopes, .id = np.scope_id };
        }
        const s = try self.scopes.createRoot();
        np.scope_id = s.id;
        if (self.resolve(id)) |node| node.flags |= hot_node.HotNode.flag_has_scope;
        return s;
    }

    /// Allocate a detached mount node with cold metadata and prop storage.
    pub fn allocMount(
        self: *MountTree,
        kind: ids.ComponentKindId,
        key: ids.Key,
        loc: source_loc.SourceLoc,
    ) !ids.MountId {
        var owned_key: ?[]u8 = null;
        var stored_key = key;
        if (key == .text) {
            owned_key = try self.allocator.dupe(u8, key.text.bytes);
            stored_key = ids.Key.name(owned_key.?);
        }
        errdefer if (owned_key) |k| self.allocator.free(k);

        var slot: u32 = undefined;
        var generation: u32 = 1;
        var reused = false;
        if (self.free_head != hot_node.none_slot) {
            reused = true;
            slot = self.free_head;
            const n = &self.hot.items[slot];
            self.free_head = n.next_sibling;
            generation = n.generation;
            n.* = .{
                .generation = generation,
                .kind = @intCast(@backingInt(kind)),
                .flags = hot_node.HotNode.flag_alive | hot_node.HotNode.flag_visible | hot_node.HotNode.flag_enabled,
                .version = self.version,
            };
        } else {
            if (self.hot.items.len >= ids.MountId.invalid_slot) return error.OutOfMemory;
            slot = @intCast(self.hot.items.len);
            try self.hot.append(self.allocator, .{
                .generation = 1,
                .kind = @intCast(@backingInt(kind)),
                .flags = hot_node.HotNode.flag_alive | hot_node.HotNode.flag_visible | hot_node.HotNode.flag_enabled,
                .version = self.version,
            });
        }
        errdefer {
            const n = &self.hot.items[slot];
            n.flags = 0;
            if (reused) {
                n.next_sibling = self.free_head;
                self.free_head = slot;
            } else {
                _ = self.hot.pop();
            }
        }

        const id = ids.MountId.init(slot, generation);
        _ = try self.cold.insert(id, .{
            .key_owned = owned_key,
            .key = stored_key,
            .loc = loc,
        });
        owned_key = null;
        errdefer {
            if (self.cold.remove(id)) |old| {
                if (old.key_owned) |k| self.allocator.free(k);
            }
        }

        const reused_items = self.free_prop_lists.pop() orelse std.ArrayList(props_mod.PropEntry).empty;
        errdefer {
            var tmp = reused_items;
            tmp.deinit(self.allocator);
        }
        _ = try self.props_store.insert(id, .{ .items = reused_items });
        self.dirty_summary = all_dirty;
        self.live_count += 1;
        if (self.live_count > self.peak_nodes) self.peak_nodes = self.live_count;
        return id;
    }

    /// Recycle an already-mounted virtual list row slot for a new item key in
    /// O(1) with zero heap allocations. Bumps `generation` identically across
    /// `hot`, `cold`, and `props_store` so any stale `MountId`, `PressTarget`,
    /// or async image callback targeting the previous item is immediately rejected.
    pub fn rekeyForRecycle(self: *MountTree, old_id: ids.MountId, new_key: ids.Key) ?ids.MountId {
        if (!self.isAlive(old_id)) return null;
        var hn = &self.hot.items[old_id.slot];
        var next_gen = hn.generation +% 1;
        if (next_gen == 0) next_gen = 1;
        hn.generation = next_gen;

        if (old_id.slot < self.cold.entries.items.len and self.cold.entries.items[old_id.slot].generation == old_id.generation) {
            var ce = &self.cold.entries.items[old_id.slot];
            if (ce.value.key_owned) |k| {
                self.allocator.free(k);
                ce.value.key_owned = null;
            }
            ce.value.key = new_key;
            ce.generation = next_gen;
        }
        if (old_id.slot < self.props_store.entries.items.len and self.props_store.entries.items[old_id.slot].generation == old_id.generation) {
            var pe = &self.props_store.entries.items[old_id.slot];
            pe.value.items.clearRetainingCapacity();
            pe.value.composition_active = false;
            pe.value.composition_caret = 0;
            if (pe.value.label_text.isValid()) {
                self.texts.release(pe.value.label_text);
                pe.value.label_text = ids.TextId.invalid();
            }
            if (pe.value.accessible_name_text.isValid()) {
                self.texts.release(pe.value.accessible_name_text);
                pe.value.accessible_name_text = ids.TextId.invalid();
            }
            if (pe.value.font_family_text.isValid()) {
                self.texts.release(pe.value.font_family_text);
                pe.value.font_family_text = ids.TextId.invalid();
            }
            if (pe.value.tip_text.isValid()) {
                self.texts.release(pe.value.tip_text);
                pe.value.tip_text = ids.TextId.invalid();
            }
            if (pe.value.placeholder_text.isValid()) {
                self.texts.release(pe.value.placeholder_text);
                pe.value.placeholder_text = ids.TextId.invalid();
            }
            if (pe.value.rich_text.isValid()) {
                self.texts.release(pe.value.rich_text);
                pe.value.rich_text = ids.TextId.invalid();
            }
            if (pe.value.grid_text.isValid()) {
                self.texts.release(pe.value.grid_text);
                pe.value.grid_text = ids.TextId.invalid();
            }
            pe.generation = next_gen;
        }
        return ids.MountId.init(old_id.slot, next_gen);
    }

    /// Detach `child_id` from its current parent's sibling list.
    pub fn detach(self: *MountTree, child_id: ids.MountId) void {
        const child = self.resolve(child_id) orelse return;
        const parent_slot = child.parent;
        if (parent_slot == hot_node.none_slot) return;
        const parent = &self.hot.items[parent_slot];

        if (child.prev_sibling != hot_node.none_slot) {
            self.hot.items[child.prev_sibling].next_sibling = child.next_sibling;
        } else if (parent.first_child == child_id.slot) {
            parent.first_child = child.next_sibling;
        }
        if (child.next_sibling != hot_node.none_slot) {
            self.hot.items[child.next_sibling].prev_sibling = child.prev_sibling;
        } else if (parent.last_child == child_id.slot) {
            parent.last_child = child.prev_sibling;
        }
        child.parent = hot_node.none_slot;
        child.prev_sibling = hot_node.none_slot;
        child.next_sibling = hot_node.none_slot;
    }

    /// Append `child_id` to the end of `parent_id`'s children.
    pub fn appendChild(self: *MountTree, parent_id: ids.MountId, child_id: ids.MountId) !void {
        if (!self.isAlive(parent_id) or !self.isAlive(child_id)) return error.StaleMount;
        self.detach(child_id);
        const parent = &self.hot.items[parent_id.slot];
        const child = &self.hot.items[child_id.slot];
        child.parent = parent_id.slot;
        child.prev_sibling = parent.last_child;
        child.next_sibling = hot_node.none_slot;
        if (parent.last_child != hot_node.none_slot) {
            self.hot.items[parent.last_child].next_sibling = child_id.slot;
        } else {
            parent.first_child = child_id.slot;
        }
        parent.last_child = child_id.slot;
    }

    /// Replace `parent_id`'s child order atomically with `ordered_children`.
    /// Detaches any previously linked children first so deferred disposal can
    /// never splice through stale `prev_sibling`/`next_sibling` links.
    /// Preserves mount IDs, scopes, focus, and IME composition across reorder!
    pub fn setChildOrder(self: *MountTree, parent_id: ids.MountId, ordered_children: []const ids.MountId) !void {
        const parent = self.resolve(parent_id) orelse return error.StaleMount;
        var old_curr = parent.first_child;
        while (old_curr != hot_node.none_slot) {
            const old_node = &self.hot.items[old_curr];
            const next = old_node.next_sibling;
            old_node.parent = hot_node.none_slot;
            old_node.prev_sibling = hot_node.none_slot;
            old_node.next_sibling = hot_node.none_slot;
            old_curr = next;
        }
        parent.first_child = hot_node.none_slot;
        parent.last_child = hot_node.none_slot;
        var prev_slot: u32 = hot_node.none_slot;
        for (ordered_children) |cid| {
            const child = self.resolve(cid) orelse return error.StaleMount;
            child.parent = parent_id.slot;
            child.prev_sibling = prev_slot;
            child.next_sibling = hot_node.none_slot;
            if (prev_slot == hot_node.none_slot) {
                parent.first_child = cid.slot;
            } else {
                self.hot.items[prev_slot].next_sibling = cid.slot;
            }
            prev_slot = cid.slot;
        }
        parent.last_child = prev_slot;
    }

    /// Collect the current ordered child `MountId`s of `parent_id`.
    pub fn childrenOf(self: *const MountTree, parent_id: ids.MountId, out: *std.ArrayList(ids.MountId)) !void {
        out.clearRetainingCapacity();
        const parent = self.resolveConst(parent_id) orelse return;
        var curr = parent.first_child;
        while (curr != hot_node.none_slot) {
            const n = self.hot.items[curr];
            try out.append(self.allocator, ids.MountId.init(curr, n.generation));
            curr = n.next_sibling;
        }
    }

    fn disposeSingleLeaf(self: *MountTree, id: ids.MountId) void {
        const n = self.resolve(id) orelse return;
        n.flags = 0;
        n.parent = hot_node.none_slot;
        n.first_child = hot_node.none_slot;
        n.last_child = hot_node.none_slot;
        n.prev_sibling = hot_node.none_slot;
        if (n.generation == std.math.maxInt(u32)) {
            n.next_sibling = hot_node.none_slot;
        } else {
            n.generation += 1;
            n.next_sibling = self.free_head;
            self.free_head = id.slot;
        }
        _ = self.handlers.removeForMount(id);
        if (self.props_store.remove(id)) |np_val| {
            var np = np_val;
            self.releaseNodeProps(&np, true);
        }
        if (self.cold.remove(id)) |meta| {
            if (meta.key_owned) |k| self.allocator.free(k);
            if (meta.debug_label) |d| self.allocator.free(d);
        }
        self.live_count -= 1;
    }

    /// Recursively (iteratively) dispose a mount subtree: invalidate generations
    /// FIRST, remove handlers, release text/scopes/bindings, and recycle slots.
    pub fn disposeSubtree(self: *MountTree, root_id: ids.MountId) usize {
        const root_node = self.resolve(root_id) orelse return 0;
        self.detach(root_id);
        self.dirty_summary = all_dirty;

        // Allocation-free O(1) fast path for leaf unmounts (virtual rows, buttons, labels).
        if (root_node.first_child == hot_node.none_slot) {
            self.disposeSingleLeaf(root_id);
            return 1;
        }

        self.dispose_stack.clearRetainingCapacity();
        self.dispose_order.clearRetainingCapacity();

        self.dispose_stack.append(self.allocator, root_id) catch return 0;
        while (self.dispose_stack.pop()) |curr| {
            const n = self.resolveConst(curr) orelse continue;
            self.dispose_order.append(self.allocator, curr) catch break;
            var child_slot = n.first_child;
            while (child_slot != hot_node.none_slot) {
                const cn = self.hot.items[child_slot];
                self.dispose_stack.append(self.allocator, ids.MountId.init(child_slot, cn.generation)) catch break;
                child_slot = cn.next_sibling;
            }
        }

        // Dispose leaves first.
        var disposed: usize = 0;
        var idx = self.dispose_order.items.len;
        while (idx > 0) {
            idx -= 1;
            const id = self.dispose_order.items[idx];
            if (!self.isAlive(id)) continue;
            self.disposeSingleLeaf(id);
            disposed += 1;
        }
        return disposed;
    }

    pub fn reserveCapacity(self: *MountTree, expected_nodes: usize) !void {
        try self.hot.ensureTotalCapacity(self.allocator, expected_nodes);
    }

    /// Iterative pre-order walk visiting every live descendant of `root_id`.
    /// Safe for arbitrarily deep trees without overflowing the OS call stack.
    pub fn walkPreOrder(
        self: *const MountTree,
        root_id: ids.MountId,
        ctx: anytype,
        comptime visitor: fn (@TypeOf(ctx), ids.MountId, usize) anyerror!void,
    ) anyerror!void {
        const Frame = struct { id: ids.MountId, depth: usize };
        var stack: std.ArrayList(Frame) = .empty;
        defer stack.deinit(self.allocator);
        try stack.append(self.allocator, .{ .id = root_id, .depth = 0 });

        while (stack.pop()) |frame| {
            const hn = self.resolveConst(frame.id) orelse continue;
            try visitor(ctx, frame.id, frame.depth);
            var cslot = hn.last_child;
            while (cslot != hot_node.none_slot) {
                const cn = self.hot.items[cslot];
                try stack.append(self.allocator, .{
                    .id = ids.MountId.init(cslot, cn.generation),
                    .depth = frame.depth + 1,
                });
                cslot = cn.prev_sibling;
            }
        }
    }

    /// Format the mount ancestry path from root down to `id` into `buf`.
    /// When deeper than 32 levels, prefixes the tail with `.../`.
    pub fn formatPath(self: *const MountTree, id: ids.MountId, buf: []u8) []const u8 {
        var chain: [32]ids.MountId = undefined;
        var len: usize = 0;
        var truncated = false;
        var curr = id;
        while (true) {
            const hn = self.resolveConst(curr) orelse break;
            if (len >= chain.len) {
                truncated = true;
                break;
            }
            chain[len] = curr;
            len += 1;
            if (hn.parent == hot_node.none_slot) break;
            curr = ids.MountId.init(hn.parent, self.hot.items[hn.parent].generation);
        }
        var stream = std.Io.Writer.fixed(buf);
        if (truncated) stream.writeAll(".../") catch return stream.buffered();
        var i = len;
        while (i > 0) {
            i -= 1;
            if (i + 1 < len) stream.writeAll("/") catch break;
            var kbuf: [64]u8 = undefined;
            stream.writeAll(source_loc.formatKey(self.keyOf(chain[i]), &kbuf)) catch break;
        }
        return stream.buffered();
    }

    /// Approximate memory breakdown for `spec/53-internals.md` reporting.
    pub fn memoryStats(self: *const MountTree) struct {
        hot_bytes: usize,
        text_bytes: usize,
        handler_slots: usize,
        live_nodes: usize,
    } {
        return .{
            .hot_bytes = self.hot.items.len * @sizeOf(hot_node.HotNode),
            .text_bytes = self.texts.live_bytes,
            .handler_slots = self.handlers.live_count,
            .live_nodes = self.live_count,
        };
    }

    /// Check intrusive doubly-linked tree symmetry, parent links, and live counts.
    pub fn verifyInvariants(self: *const MountTree) void {
        var counted_live: usize = 0;
        for (self.hot.items, 0..) |n, slot| {
            if (!n.isAlive()) continue;
            counted_live += 1;

            var child = n.first_child;
            var prev: u32 = hot_node.none_slot;
            var last_seen: u32 = hot_node.none_slot;
            while (child != hot_node.none_slot) {
                const cn = self.hot.items[child];
                std.debug.assert(cn.isAlive());
                std.debug.assert(cn.parent == slot);
                std.debug.assert(cn.prev_sibling == prev);
                prev = child;
                last_seen = child;
                child = cn.next_sibling;
            }
            std.debug.assert(n.last_child == last_seen);
        }
        std.debug.assert(counted_live == self.live_count);
    }
};

test "mount tree manages intrusive siblings, reorder preservation, and cascade disposal" {
    var g = reactive.Graph.init(std.testing.allocator);
    defer g.deinit();
    var scopes = reactive.ScopeTree.init(&g);
    defer scopes.deinit();

    var tree = try MountTree.init(std.testing.allocator, 1, &g, &scopes);
    defer tree.deinit();

    const a = try tree.allocMount(.label, ids.Key.name("a"), .none);
    const b = try tree.allocMount(.input, ids.Key.name("b"), .none);
    const c = try tree.allocMount(.label, ids.Key.name("c"), .none);
    try tree.appendChild(tree.root_id, a);
    try tree.appendChild(tree.root_id, b);
    try tree.appendChild(tree.root_id, c);
    tree.getProps(b).?.composition_active = true;
    tree.getProps(b).?.composition_caret = 3;
    tree.verifyInvariants();

    // Reorder A/B/C -> C/A/B preserves B's identity and IME composition!
    try tree.setChildOrder(tree.root_id, &.{ c, a, b });
    tree.verifyInvariants();
    try std.testing.expect(tree.getProps(b).?.composition_active);
    try std.testing.expectEqual(@as(usize, 3), tree.getProps(b).?.composition_caret);

    // Disposing subtree removes node & invalidates generation.
    try std.testing.expectEqual(@as(usize, 1), tree.disposeSubtree(b));
    try std.testing.expect(!tree.isAlive(b));
    tree.verifyInvariants();
}
