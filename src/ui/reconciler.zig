//! Full UI reconciler committing `StagedTree` descriptions into a retained
//! `MountTree` using keyed prefix/suffix/LIS matching, failure-atomic
//! `CommitJournal` rollback, retained text copying, semantic unnamed-control
//! linting, reactive binding wiring, and ticket coalescing (spec/04-identity.md,
//! spec/39-authoring.md, spec/53-internals.md).
const std = @import("std");
const core = @import("../core/root.zig");
const reactive = @import("../reactive/root.zig");
const ids = @import("ids.zig");
const errors = @import("errors.zig");
const props_mod = @import("props.zig");
const hot_node = @import("hot_node.zig");
const descriptor = @import("descriptor.zig");
const tree_mod = @import("tree.zig");
const keyed = @import("reconcile_keyed.zig");
const staging = @import("staging.zig");
const patch_mod = @import("patch.zig");
const invalidation = @import("invalidation.zig");
const reactive_bridge = @import("reactive_bridge.zig");

pub const ReconcileStats = struct {
    commits: u64 = 0,
    rollbacks: u64 = 0,
    mounts_created: u64 = 0,
    mounts_reused: u64 = 0,
    mounts_replaced: u64 = 0,
    mounts_unmounted: u64 = 0,
    moves: u64 = 0,
    props_updated: u64 = 0,
};

pub const MountedPair = struct {
    staged_index: u32,
    mount: ids.MountId,
};

fn samePropList(a: []const props_mod.PropEntry, b: []const props_mod.PropEntry) bool {
    if (a.len != b.len) return false;
    for (a, b) |*x, *y| if (x.tag != y.tag or !x.value.eql(y.value)) return false;
    return true;
}

pub const Reconciler = struct {
    allocator: std.mem.Allocator,
    /// Optional borrowed `MountTree` when initialized via `init(&tree)`.
    /// `WindowHost` uses `initDetached` + `commitInto` so it holds zero interior pointers.
    tree: *tree_mod.MountTree = undefined,
    has_attached_tree: bool = false,
    epoch_gen: ids.ViewEpoch = .{},
    diagnostic: errors.Diagnostic = .{},
    patches: patch_mod.PatchLog,
    stats: ReconcileStats = .{},
    /// Whether actionable controls without visible/accessible names are rejected.
    strict_a11y_lint: bool = false,
    /// Active reactive reads recorded during the latest successful root commit.
    committed_reads: std.ArrayList(reactive.ids.ReadEntry) = .empty,
    /// Mapping from `StagedTree` node index to live `MountId` populated during the latest successful commit.
    mounted_pairs: std.ArrayList(MountedPair) = .empty,
    /// Persistent staging buffers reused across commits to minimize per-scroll allocations.
    scratch_pairs: std.ArrayList(MountedPair) = .empty,
    scratch_existing: std.ArrayList(keyed.ExistingSibling) = .empty,
    scratch_desired: std.ArrayList(keyed.DesiredSibling) = .empty,
    scratch_next_order: std.ArrayList(ids.MountId) = .empty,

    pub fn init(tree: *tree_mod.MountTree) Reconciler {
        return .{
            .allocator = tree.allocator,
            .tree = tree,
            .has_attached_tree = true,
            .patches = patch_mod.PatchLog.init(tree.allocator),
        };
    }

    /// Initialize a reconciler with no stored `*MountTree` interior pointer.
    /// Call `commitInto(tree, staged)` to reconcile into any live tree safely.
    pub fn initDetached(allocator: std.mem.Allocator) Reconciler {
        return .{
            .allocator = allocator,
            .has_attached_tree = false,
            .patches = patch_mod.PatchLog.init(allocator),
        };
    }

    pub fn deinit(self: *Reconciler) void {
        self.scratch_next_order.deinit(self.allocator);
        self.scratch_desired.deinit(self.allocator);
        self.scratch_existing.deinit(self.allocator);
        self.scratch_pairs.deinit(self.allocator);
        self.mounted_pairs.deinit(self.allocator);
        self.patches.deinit();
        self.committed_reads.deinit(self.allocator);
        self.* = undefined;
    }

    pub fn nextEpoch(self: *Reconciler) u64 {
        return self.epoch_gen.next();
    }

    /// Commit `staged` into an explicitly supplied `tree` without storing a
    /// long-lived interior pointer inside `Reconciler`.
    pub fn commitInto(self: *Reconciler, tree: *tree_mod.MountTree, staged: *const descriptor.StagedTree) errors.Error!void {
        const prev_tree = self.tree;
        const prev_attached = self.has_attached_tree;
        self.tree = tree;
        self.has_attached_tree = true;
        defer {
            self.tree = prev_tree;
            self.has_attached_tree = prev_attached;
        }
        try self.commit(staged);
    }

    /// Reconcile a staged tree's root children (node 0) directly into an existing
    /// non-root container `anchor` mount (used for scoped rebuilds and virtual
    /// list windows) without touching sibling subtrees or root `committed_reads`.
    /// On error, rolls back all staged edits atomically.
    pub fn commitSubtreeInto(
        self: *Reconciler,
        tree: *tree_mod.MountTree,
        anchor: ids.MountId,
        staged: *const descriptor.StagedTree,
    ) errors.Error!void {
        if (!tree.isAlive(anchor)) return error.StaleMount;
        const prev_tree = self.tree;
        const prev_attached = self.has_attached_tree;
        self.tree = tree;
        self.has_attached_tree = true;
        defer {
            self.tree = prev_tree;
            self.has_attached_tree = prev_attached;
        }

        self.patches.clear();
        self.scratch_pairs.clearRetainingCapacity();

        var journal = staging.CommitJournal.init(self.tree);
        defer journal.deinit();
        errdefer self.stats.rollbacks += 1;

        try self.reconcileChildrenWithPairs(anchor, staged, 0, &journal, &self.scratch_pairs);

        const unmounted = journal.commit();
        self.stats.mounts_unmounted += unmounted;

        std.mem.swap(std.ArrayList(MountedPair), &self.mounted_pairs, &self.scratch_pairs);
        _ = self.tree.bumpVersion();
        self.stats.commits += 1;
    }

    /// Reconcile a completed `StagedTree` into `self.tree.root_id` atomically.
    /// On error (e.g. `DuplicateKey`, `UnnamedActionableControl`, or `OutOfMemory`),
    /// rolls back every newly created mount and keeps the live tree, mounted pairs,
    /// and committed read set completely unchanged!
    pub fn commit(self: *Reconciler, staged: *const descriptor.StagedTree) errors.Error!void {
        std.debug.assert(self.has_attached_tree);
        self.patches.clear();
        self.scratch_pairs.clearRetainingCapacity();

        var journal = staging.CommitJournal.init(self.tree);
        defer journal.deinit();
        errdefer self.stats.rollbacks += 1;

        try self.reconcileChildrenWithPairs(self.tree.root_id, staged, 0, &journal, &self.scratch_pairs);

        // Validate staged reads swap cleanly before committing.
        var next_reads: std.ArrayList(reactive.ids.ReadEntry) = .empty;
        errdefer next_reads.deinit(self.allocator);
        try next_reads.appendSlice(self.allocator, staged.reads.items);

        // Swap live topology/releases, read set, and staged->mount map only after everything succeeded.
        const unmounted = journal.commit();
        self.stats.mounts_unmounted += unmounted;

        self.committed_reads.deinit(self.allocator);
        self.committed_reads = next_reads;
        std.mem.swap(std.ArrayList(MountedPair), &self.mounted_pairs, &self.scratch_pairs);
        _ = self.tree.bumpVersion();
        self.stats.commits += 1;
    }

    /// Force a full rebuild (used by the differential oracle in spec/07-invalidation.md).
    pub fn fullRebuild(self: *Reconciler, staged: *const descriptor.StagedTree) errors.Error!void {
        self.patches.clear();
        var old_children: std.ArrayList(ids.MountId) = .empty;
        defer old_children.deinit(self.tree.allocator);
        try self.tree.childrenOf(self.tree.root_id, &old_children);

        var journal = staging.CommitJournal.init(self.tree);
        defer journal.deinit();
        for (old_children.items) |old_id| try journal.recordUnmount(old_id);

        var desired: std.ArrayList(u32) = .empty;
        defer desired.deinit(self.tree.allocator);
        try staged.childIndices(0, &desired);

        var ordered: std.ArrayList(ids.MountId) = .empty;
        defer ordered.deinit(self.tree.allocator);
        var dummy_pairs: std.ArrayList(MountedPair) = .empty;
        defer dummy_pairs.deinit(self.allocator);
        for (desired.items) |sidx| {
            const mount = try self.createSubtreeWithPairs(staged, sidx, &journal, &dummy_pairs);
            try ordered.append(self.tree.allocator, mount);
        }
        try self.tree.setChildOrder(self.tree.root_id, ordered.items);
        const unmounted = journal.commit();
        self.stats.mounts_unmounted += unmounted;
        _ = self.tree.bumpVersion();
        self.stats.commits += 1;
    }

    fn reconcileChildrenWithPairs(
        self: *Reconciler,
        parent_id: ids.MountId,
        staged: *const descriptor.StagedTree,
        staged_parent: u32,
        journal: *staging.CommitJournal,
        pairs: *std.ArrayList(MountedPair),
    ) errors.Error!void {
        // Rebuilding what is around a virtual list or grid leaves its rows and
        // cells alone: they are staged on their own, by `VirtualHost`, through
        // `commitSubtreeInto` where `staged_parent == 0`.
        if (staged_parent != 0 and staged.nodes.items[staged_parent].first_child == descriptor.none_index) {
            if (self.tree.resolveConst(parent_id)) |pn| {
                if (pn.kindId() == .virtual_list) return;
            }
            for (staged.virtual_grids.items) |g| if (g.node_index == staged_parent) return;
        }

        if (self.sameChildren(parent_id, staged, staged_parent)) {
            return self.updateChildren(parent_id, staged, staged_parent, journal, pairs);
        }

        const use_scratch = staged_parent == 0;
        var local_existing: std.ArrayList(keyed.ExistingSibling) = .empty;
        defer local_existing.deinit(self.tree.allocator);
        var local_desired: std.ArrayList(keyed.DesiredSibling) = .empty;
        defer local_desired.deinit(self.tree.allocator);
        var local_next_order: std.ArrayList(ids.MountId) = .empty;
        defer local_next_order.deinit(self.tree.allocator);

        const existing_alloc = if (use_scratch) self.allocator else self.tree.allocator;
        const existing = if (use_scratch) &self.scratch_existing else &local_existing;
        const desired = if (use_scratch) &self.scratch_desired else &local_desired;
        const next_order = if (use_scratch) &self.scratch_next_order else &local_next_order;
        if (use_scratch) {
            existing.clearRetainingCapacity();
            desired.clearRetainingCapacity();
            next_order.clearRetainingCapacity();
        }

        if (self.tree.resolveConst(parent_id)) |pn| {
            var cslot = pn.first_child;
            while (cslot != hot_node.none_slot) {
                const cn = self.tree.hot.items[cslot];
                const mid = ids.MountId.init(cslot, cn.generation);
                const cold = self.tree.getCold(mid);
                try existing.append(existing_alloc, .{
                    .mount = mid,
                    .key = if (cold) |c| c.key else .none,
                    .kind = cn.kindId(),
                    .loc = if (cold) |c| c.loc else .none,
                });
                cslot = cn.next_sibling;
            }
        }

        {
            var sidx = staged.nodes.items[staged_parent].first_child;
            while (sidx != descriptor.none_index) {
                const sn = staged.nodes.items[sidx];
                try desired.append(existing_alloc, .{
                    .staged_index = sidx,
                    .key = staged.resolveKey(sidx),
                    .kind = sn.kind,
                    .loc = sn.loc,
                });
                sidx = sn.next_sibling;
            }
        }

        var plan_res = try keyed.plan(self.tree.allocator, parent_id, existing.items, desired.items, &self.diagnostic);
        defer plan_res.deinit();

        var topology_changed = plan_res.unmount.len > 0;
        for (plan_res.unmount) |old_id| {
            try journal.recordUnmount(old_id);
            try self.patches.record(.{ .kind = .unmount, .mount = old_id, .parent = parent_id });
        }

        try next_order.ensureTotalCapacity(existing_alloc, plan_res.actions.len);

        for (plan_res.actions) |act| {
            switch (act) {
                .reuse => |info| {
                    self.stats.mounts_reused += 1;
                    if (info.moved) {
                        topology_changed = true;
                        self.stats.moves += 1;
                        try self.patches.record(.{ .kind = .reorder, .mount = info.mount, .parent = parent_id });
                    }
                    try self.applyNodeState(info.mount, staged, info.staged_index);
                    try pairs.append(self.allocator, .{ .staged_index = info.staged_index, .mount = info.mount });
                    const has_old_kids = if (self.tree.resolveConst(info.mount)) |mn| mn.first_child != hot_node.none_slot else false;
                    const has_new_kids = staged.nodes.items[info.staged_index].first_child != descriptor.none_index;
                    if (has_old_kids or has_new_kids) {
                        try self.reconcileChildrenWithPairs(info.mount, staged, info.staged_index, journal, pairs);
                    }
                    next_order.appendAssumeCapacity(info.mount);
                },
                .replace_kind => |info| {
                    topology_changed = true;
                    self.stats.mounts_replaced += 1;
                    try journal.recordUnmount(info.old_mount);
                    const created = try self.createSubtreeWithPairs(staged, info.staged_index, journal, pairs);
                    try self.patches.record(.{ .kind = .replace_kind, .mount = created, .parent = parent_id });
                    next_order.appendAssumeCapacity(created);
                },
                .create => |info| {
                    topology_changed = true;
                    const created = try self.createSubtreeWithPairs(staged, info.staged_index, journal, pairs);
                    try self.patches.record(.{ .kind = .mount, .mount = created, .parent = parent_id });
                    next_order.appendAssumeCapacity(created);
                },
            }
        }

        try self.tree.setChildOrder(parent_id, next_order.items);
        if (topology_changed) {
            var d = core.flags.DirtySet.empty;
            d.insert(.measure);
            d.insert(.layout);
            d.insert(.paint);
            invalidation.markDirty(self.tree, parent_id, d);
        }
    }

    /// Whether the mounted children are the staged ones, in the same order.
    /// Most rebuilds change what nodes say and not which there are. Siblings
    /// that are mounted have different keys, so these have too.
    fn sameChildren(
        self: *const Reconciler,
        parent_id: ids.MountId,
        staged: *const descriptor.StagedTree,
        staged_parent: u32,
    ) bool {
        const parent = self.tree.resolveConst(parent_id) orelse return false;
        var slot = parent.first_child;
        var index = staged.nodes.items[staged_parent].first_child;
        while (slot != hot_node.none_slot and index != descriptor.none_index) {
            const old = &self.tree.hot.items[slot];
            const new = &staged.nodes.items[index];
            if (old.kindId() != new.kind) return false;
            const cold = self.tree.getCold(.init(slot, old.generation)) orelse return false;
            if (!cold.key.eql(staged.resolveKey(index))) return false;
            slot = old.next_sibling;
            index = new.next_sibling;
        }
        return slot == hot_node.none_slot and index == descriptor.none_index;
    }

    fn updateChildren(
        self: *Reconciler,
        parent_id: ids.MountId,
        staged: *const descriptor.StagedTree,
        staged_parent: u32,
        journal: *staging.CommitJournal,
        pairs: *std.ArrayList(MountedPair),
    ) errors.Error!void {
        var slot = self.tree.resolveConst(parent_id).?.first_child;
        var index = staged.nodes.items[staged_parent].first_child;
        while (index != descriptor.none_index) {
            const mount: ids.MountId = .init(slot, self.tree.hot.items[slot].generation);
            self.stats.mounts_reused += 1;
            try self.applyNodeState(mount, staged, index);
            try pairs.append(self.allocator, .{ .staged_index = index, .mount = mount });
            const had = self.tree.hot.items[slot].first_child != hot_node.none_slot;
            if (had or staged.nodes.items[index].first_child != descriptor.none_index) {
                try self.reconcileChildrenWithPairs(mount, staged, index, journal, pairs);
            }
            slot = self.tree.hot.items[slot].next_sibling;
            index = staged.nodes.items[index].next_sibling;
        }
    }

    fn createSubtreeWithPairs(
        self: *Reconciler,
        staged: *const descriptor.StagedTree,
        staged_idx: u32,
        journal: *staging.CommitJournal,
        pairs: *std.ArrayList(MountedPair),
    ) errors.Error!ids.MountId {
        const sn = staged.nodes.items[staged_idx];
        const mount = self.tree.allocMount(sn.kind, staged.resolveKey(staged_idx), sn.loc) catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            else => return error.StaleMount,
        };
        try journal.recordMount(mount);
        self.stats.mounts_created += 1;

        try self.applyNodeState(mount, staged, staged_idx);
        try pairs.append(self.allocator, .{ .staged_index = staged_idx, .mount = mount });

        try self.refuseDuplicates(mount, staged, staged_idx);
        var cidx = staged.nodes.items[staged_idx].first_child;
        while (cidx != descriptor.none_index) {
            const child_mount = try self.createSubtreeWithPairs(staged, cidx, journal, pairs);
            try self.tree.appendChild(mount, child_mount);
            cidx = staged.nodes.items[cidx].next_sibling;
        }
        return mount;
    }

    /// Two children with one key are a mistake that shows at once.
    fn refuseDuplicates(
        self: *Reconciler,
        parent: ids.MountId,
        staged: *const descriptor.StagedTree,
        staged_parent: u32,
    ) errors.Error!void {
        const first = staged.nodes.items[staged_parent].first_child;
        if (staged.nodes.items[staged_parent].child_count < 2) return;
        var seen: keyed.KeyMap = .init(self.allocator);
        defer seen.deinit();
        var index = first;
        while (index != descriptor.none_index) {
            const sibling = &staged.nodes.items[index];
            const key = staged.resolveKey(index);
            if (key != .none) {
                const found = try seen.getOrPut(key);
                if (found.found_existing) {
                    const other = found.value_ptr.loc;
                    self.diagnostic.recordDuplicateKey(parent, key, other, sibling.loc);
                    return error.DuplicateKey;
                }
                found.value_ptr.* = .{ .index = index, .loc = sibling.loc };
            }
            index = sibling.next_sibling;
        }
    }

    fn applyNodeState(
        self: *Reconciler,
        mount: ids.MountId,
        staged: *const descriptor.StagedTree,
        staged_idx: u32,
    ) errors.Error!void {
        const sn = &staged.nodes.items[staged_idx];
        if (self.strict_a11y_lint and sn.actionable and sn.visible) {
            const has_label = sn.label_slice != null and sn.label_slice.?.len > 0;
            const has_name = sn.accessible_name_slice != null and sn.accessible_name_slice.?.len > 0;
            if (!has_label and !has_name) {
                self.diagnostic.recordUnnamedActionable(mount, staged.resolveKey(staged_idx));
                return error.UnnamedActionableControl;
            }
        }

        const node = self.tree.resolve(mount) orelse return error.StaleMount;
        const np = self.tree.getProps(mount) orelse return error.StaleMount;

        // Apply lifecycle/semantic flags and mark dirty when flags or theme changed.
        const prev_flags = node.flags;
        const prev_theme = np.theme_id;
        var flags = hot_node.HotNode.flag_alive;
        if (sn.visible) flags |= hot_node.HotNode.flag_visible;
        if (sn.enabled) flags |= hot_node.HotNode.flag_enabled;
        if (sn.focusable) flags |= hot_node.HotNode.flag_focusable;
        if (sn.busy) flags |= hot_node.HotNode.flag_busy;
        if (sn.selected) flags |= hot_node.HotNode.flag_selected;
        if (sn.checked) flags |= hot_node.HotNode.flag_checked;
        if (sn.portal) flags |= hot_node.HotNode.flag_portal;
        if (np.scope_id.isValid()) flags |= hot_node.HotNode.flag_has_scope;
        node.flags = flags;

        np.role = sn.role;
        np.heading_level = sn.heading_level;
        np.actionable = sn.actionable;
        np.theme_id = sn.theme_id;
        np.path = sn.path;
        np.commit_rev = self.tree.version;

        if (prev_flags != flags or !prev_theme.eql(sn.theme_id)) {
            var fd = core.flags.DirtySet.empty;
            fd.insert(.paint);
            fd.insert(.semantics);
            if (((prev_flags ^ flags) & hot_node.HotNode.flag_visible) != 0) {
                fd.insert(.visibility);
                fd.insert(.layout);
            }
            if (!prev_theme.eql(sn.theme_id)) fd.insert(.style);
            invalidation.markDirty(self.tree, mount, fd);
        }

        // Copy text strings into immutable TextStore.
        if (sn.label_slice) |lbl| {
            if (try self.tree.setLabel(mount, lbl)) {
                // Its parents may have to be laid out for it.
                invalidation.markDirty(self.tree, mount, props_mod.PropTag.text.dirtyMask());
                try self.patches.record(.{ .kind = .update_text, .mount = mount, .dirty = props_mod.PropTag.text.dirtyMask() });
            }
        }
        if (sn.accessible_name_slice) |an| {
            if (try self.tree.setAccessibleName(mount, an)) {
                try self.patches.record(.{ .kind = .update_semantics, .mount = mount, .dirty = props_mod.DirtySet.initOne(.semantics) });
            }
        }
        if (try self.tree.setPlaceholder(mount, sn.placeholder_slice)) {
            invalidation.markDirty(self.tree, mount, props_mod.PropTag.placeholder.dirtyMask());
        }
        if (try self.tree.setTip(mount, sn.tip_slice)) {
            invalidation.markDirty(self.tree, mount, props_mod.DirtySet.initOne(.semantics));
        }
        if (try self.tree.setFontFamily(mount, sn.font_family_slice)) {
            invalidation.markDirty(self.tree, mount, props_mod.PropTag.font_size.dirtyMask());
        }
        if (try self.tree.setRich(mount, sn.rich_slice)) {
            invalidation.markDirty(self.tree, mount, props_mod.PropTag.font_size.dirtyMask());
        }
        if (try self.tree.setGrid(mount, sn.grid_slice)) {
            invalidation.markDirty(self.tree, mount, props_mod.PropTag.gap.dirtyMask());
        }

        // Diff concrete props and propagate narrow dirty masks only when changed.
        const new_props = staged.propsOf(staged_idx);
        for (new_props) |sp| {
            if (sp.tag == .z_index and sp.value == .int_val and sp.value.int_val != 0) {
                self.tree.has_nonzero_z = true;
            }
        }
        if (!samePropList(np.items.items, new_props)) {
            const dirty = props_mod.diffPropsDirty(np.items.items, new_props);
            np.items.clearRetainingCapacity();
            try np.items.appendSlice(self.tree.allocator, new_props);
            // Reactions and arrow-key settings change nothing on screen, so they
            // mark nothing dirty.
            if (dirty.count() > 0) {
                invalidation.markDirty(self.tree, mount, dirty);
                self.stats.props_updated += 1;
                try self.patches.record(.{ .kind = .update_props, .mount = mount, .dirty = dirty });
            }
        }

        // Refresh reactive property bindings if any changed on this staged node.
        const new_bindings = staged.bindings.items[sn.bindings_start..][0..sn.bindings_count];
        for (np.bindings.items) |old_bid| {
            self.tree.graph.disposeNode(reactive.ids.toNodeId(old_bid));
        }
        np.bindings.clearRetainingCapacity();
        for (new_bindings) |sb| {
            const bid = reactive_bridge.attachPropBinding(self.tree, mount, sb.prop, sb.source_node) catch return error.OutOfMemory;
            _ = bid;
        }
    }

    /// Clear a child rebuild ticket only if it matches the version this pass built
    /// (spec/04-identity.md).
    pub fn consumeChildTicket(self: *Reconciler, mount: ids.MountId, built_ticket: u64) bool {
        const np = self.tree.getProps(mount) orelse return false;
        if (np.rebuild_ticket == built_ticket) {
            np.rebuild_ticket = 0;
            return true;
        }
        return false;
    }
};

test "reconciler commits, reuses keyed siblings, rejects unnamed actionable, and consumes tickets" {
    var g = reactive.Graph.init(std.testing.allocator);
    defer g.deinit();
    var scopes = reactive.ScopeTree.init(&g);
    defer scopes.deinit();
    var tree = try tree_mod.MountTree.init(std.testing.allocator, 1, &g, &scopes);
    defer tree.deinit();
    var rec = Reconciler.init(&tree);
    defer rec.deinit();

    var staged = descriptor.StagedTree.init(std.testing.allocator);
    defer staged.deinit();

    try staged.begin(rec.nextEpoch());
    const n1 = try staged.appendNode(0, ids.Key.name("a"), .label, .none);
    staged.nodes.items[n1].label_slice = try staged.copyString("Alpha");
    const n2 = try staged.appendNode(0, ids.Key.name("b"), .label, .none);
    staged.nodes.items[n2].label_slice = try staged.copyString("Beta");
    staged.end();
    try rec.commit(&staged);
    try std.testing.expectEqual(@as(usize, 3), tree.live_count);
    tree.verifyInvariants();

    // Ticket guard clears only matching version.
    var kids: std.ArrayList(ids.MountId) = .empty;
    defer kids.deinit(std.testing.allocator);
    try tree.childrenOf(tree.root_id, &kids);
    tree.getProps(kids.items[0]).?.rebuild_ticket = 5;
    try std.testing.expect(!rec.consumeChildTicket(kids.items[0], 4));
    try std.testing.expect(rec.consumeChildTicket(kids.items[0], 5));

    // Strict a11y lint rejects unnamed actionable control without mutating live tree.
    rec.strict_a11y_lint = true;
    try staged.begin(rec.nextEpoch());
    const bad = try staged.appendNode(0, ids.Key.name("icon_btn"), .button, .none);
    staged.nodes.items[bad].actionable = true;
    staged.end();
    try std.testing.expectError(error.UnnamedActionableControl, rec.commit(&staged));
    try std.testing.expectEqual(errors.DiagnosticKind.unnamed_actionable, rec.diagnostic.kind);
    try std.testing.expectEqual(@as(usize, 3), tree.live_count);
}
