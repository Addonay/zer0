//! Accessibility bridge projecting `MountTree` + `FocusManager` into
//! platform-independent `SemanticNode` snapshots, emitting narrow
//! `SemanticPatch` diffs, and rejecting actions targeting stale snapshots
//! (spec/50-behavior.md).
const std = @import("std");
const ids = @import("ids.zig");
const hot_node = @import("hot_node.zig");
const tree_mod = @import("tree.zig");
const focus_mod = @import("focus.zig");
const semantics = @import("semantics.zig");
const core = @import("../core/root.zig");

pub const A11yActionResult = enum {
    accepted,
    stale_snapshot,
    stale_mount,
    disabled,
};

pub const PlatformBridgeStatus = enum {
    /// Semantic tree, role/name/state flags, diffs, and stale-action rejection
    /// run in-process; no screen-reader bridge is connected.
    in_process_only,
    /// The window host publishes snapshots to the OS bridge (AT-SPI2 on Linux).
    platform_connected,
};

pub const AccessibilityBridge = struct {
    allocator: std.mem.Allocator,
    platform_status: PlatformBridgeStatus = .in_process_only,
    snapshot_version: u64 = 0,
    prev_snapshot: std.ArrayList(semantics.SemanticNode) = .empty,
    next_snapshot: std.ArrayList(semantics.SemanticNode) = .empty,
    prev_map: std.AutoHashMapUnmanaged(u32, semantics.SemanticNode) = .empty,
    seen: std.AutoHashMapUnmanaged(u32, void) = .empty,
    patches_buf: std.ArrayList(semantics.SemanticPatch) = .empty,
    stale_actions: u64 = 0,
    last_tree_version: u64 = 0,
    last_focus: ids.MountId = ids.MountId.invalid(),
    last_active_descendant: ids.MountId = ids.MountId.invalid(),
    has_published: bool = false,
    /// Open relation groups during a walk (`a11y_relate` containers).
    scopes: std.ArrayList(Scope) = .empty,
    /// Set counts by parent and role during the position pass.
    set_counts: std.AutoHashMapUnmanaged(u64, u32) = .empty,

    const Scope = struct {
        label: ids.MountId = ids.MountId.invalid(),
        description: ids.MountId = ids.MountId.invalid(),
        /// Index into the snapshot of the control, once its part is walked.
        control: ?usize = null,
    };

    pub fn init(allocator: std.mem.Allocator) AccessibilityBridge {
        return .{ .allocator = allocator };
    }

    pub fn deinit(self: *AccessibilityBridge) void {
        self.scopes.deinit(self.allocator);
        self.set_counts.deinit(self.allocator);
        self.patches_buf.deinit(self.allocator);
        self.seen.deinit(self.allocator);
        self.prev_map.deinit(self.allocator);
        self.prev_snapshot.deinit(self.allocator);
        self.next_snapshot.deinit(self.allocator);
        self.* = undefined;
    }

    /// Build a fresh semantic snapshot reusing internal scratch maps and patch
    /// buffer (zero steady-state allocations once capacity warms). Returned slice
    /// is borrowed until the next `publish*` call.
    pub fn publishBorrowed(
        self: *AccessibilityBridge,
        tree: *const tree_mod.MountTree,
        focus: *const focus_mod.FocusManager,
    ) ![]const semantics.SemanticPatch {
        self.next_snapshot.clearRetainingCapacity();
        self.scopes.clearRetainingCapacity();
        try self.walk(tree, focus, tree.root_id, ids.MountId.invalid(), core.geometry.Point.zero);
        try self.numberSets(tree);

        try semantics.diffSnapshotsReusable(
            self.allocator,
            self.prev_snapshot.items,
            self.next_snapshot.items,
            &self.prev_map,
            &self.seen,
            &self.patches_buf,
        );

        std.mem.swap(std.ArrayList(semantics.SemanticNode), &self.prev_snapshot, &self.next_snapshot);
        self.snapshot_version +%= 1;
        if (self.snapshot_version == 0) self.snapshot_version = 1;
        self.last_tree_version = tree.version;
        self.last_focus = focus.current();
        self.last_active_descendant = focus.activeDescendant();
        self.has_published = true;
        return self.patches_buf.items;
    }

    /// Build a fresh semantic snapshot and return incremental diffs against the
    /// previously published snapshot. Caller owns returned slice.
    pub fn publish(
        self: *AccessibilityBridge,
        tree: *const tree_mod.MountTree,
        focus: *const focus_mod.FocusManager,
    ) ![]semantics.SemanticPatch {
        const borrowed = try self.publishBorrowed(tree, focus);
        return self.allocator.dupe(semantics.SemanticPatch, borrowed);
    }

    /// Validate an assistive action request against the current snapshot version
    /// and live mount flags before forwarding to UI handlers.
    pub fn validateAction(
        self: *AccessibilityBridge,
        tree: *const tree_mod.MountTree,
        requested_snapshot: u64,
        mount: ids.MountId,
    ) A11yActionResult {
        if (requested_snapshot != self.snapshot_version) {
            self.stale_actions += 1;
            return .stale_snapshot;
        }
        const hn = tree.resolveConst(mount) orelse {
            self.stale_actions += 1;
            return .stale_mount;
        };
        if (!hn.isEnabled()) return .disabled;
        return .accepted;
    }

    pub fn currentNodes(self: *const AccessibilityBridge) []const semantics.SemanticNode {
        return self.prev_snapshot.items;
    }

    fn walk(
        self: *AccessibilityBridge,
        tree: *const tree_mod.MountTree,
        focus: *const focus_mod.FocusManager,
        mount: ids.MountId,
        parent: ids.MountId,
        parent_origin: core.geometry.Point,
    ) !void {
        const hn = tree.resolveConst(mount) orelse return;
        if (!hn.isVisible() or hn.isExiting()) return;
        const np = tree.getPropsConst(mount);
        // Mount rects are relative to the parent mount; snapshots use window space.
        const floats = (hn.flags & hot_node.HotNode.flag_portal) != 0;
        const from = if (floats) core.geometry.Point.zero else parent_origin;
        const origin = core.geometry.Point.init(from.x + hn.rect.origin.x, from.y + hn.rect.origin.y);
        var child_parent = parent;

        const role: semantics.Role = if (np) |p| p.role else .none;
        if ((role != .none or (np != null and np.?.actionable)) and !isPlainGroup(tree, mount, hn, np)) {
            child_parent = mount;
            const focused = focus.current().eql(mount);
            var num_val: ?i64 = null;
            var num_f32: ?f32 = null;
            var num_min: f32 = 0.0;
            var num_max: f32 = 1.0;
            var is_indeterminate = false;
            var expandable = false;
            var expanded = false;
            var modal = false;
            var multi_line = false;
            var pos: u32 = 0;
            var set_size: u32 = 0;
            var live: semantics.Live = switch (role) {
                .alert => .assertive,
                .status => .polite,
                else => .off,
            };
            if (np) |p| {
                for (p.items.items) |prop| {
                    switch (prop.tag) {
                        .number_value => switch (prop.value) {
                            .int_val => |v| num_val = v,
                            .f32_val => |v| num_f32 = v,
                            else => {},
                        },
                        .slider_value, .progress_value => if (prop.value == .f32_val) {
                            num_f32 = prop.value.f32_val;
                        },
                        .slider_min => if (prop.value == .f32_val) {
                            num_min = prop.value.f32_val;
                        },
                        .slider_max => if (prop.value == .f32_val) {
                            num_max = prop.value.f32_val;
                        },
                        .indeterminate => if (prop.value == .bool_val) {
                            is_indeterminate = prop.value.bool_val;
                        },
                        .expanded => {
                            expandable = true;
                            expanded = prop.value.bool_val;
                        },
                        .overlay => modal = prop.value.overlay_val.flags.modal,
                        // A position given by hand wins over a virtual list's own count.
                        .set_position => {
                            const packed_pos: u64 = @bitCast(prop.value.int_val);
                            if (pos == 0) pos = @truncate(packed_pos >> 32);
                            if (set_size == 0) set_size = @truncate(packed_pos);
                        },
                        .multiline => multi_line = true,
                        .a11y_pos => if (prop.value == .u32_val) {
                            pos = prop.value.u32_val;
                        },
                        .a11y_set_size => if (prop.value == .u32_val) {
                            set_size = prop.value.u32_val;
                        },
                        .a11y_live => if (prop.value == .u32_val) {
                            live = @fromBackingInt(@intCast(@min(prop.value.u32_val, 2)));
                        },
                        else => {},
                    }
                }
            }
            try self.next_snapshot.append(self.allocator, .{
                .mount = mount,
                .role = role,
                // A field's text is its value, never its name.
                .name = if (np) |p|
                    (if (p.accessible_name_text.isValid() or role == .text_input) p.accessible_name_text else p.label_text)
                else
                    ids.TextId.invalid(),
                .description = if (np) |p| p.tip_text else ids.TextId.invalid(),
                .value_text = if (role == .text_input and np != null)
                    np.?.label_text
                else
                    ids.TextId.invalid(),
                .numeric_value = num_val,
                .numeric_f32 = num_f32,
                .numeric_min = num_min,
                .numeric_max = num_max,
                .flags = .{
                    .hidden = !hn.isVisible(),
                    .disabled = !hn.isEnabled(),
                    .busy = (hn.flags & hot_node.HotNode.flag_busy) != 0,
                    .focused = focused,
                    .focusable = hn.isFocusable(),
                    .selected = (hn.flags & hot_node.HotNode.flag_selected) != 0,
                    .checked = (hn.flags & hot_node.HotNode.flag_checked) != 0,
                    .indeterminate = is_indeterminate,
                    .expanded = expanded,
                    .expandable = expandable,
                    .modal = modal,
                    .actionable = if (np) |p| p.actionable else false,
                    .multi_line = multi_line,
                },
                .bounds = core.geometry.Rect.init(origin.x, origin.y, hn.rect.size.width, hn.rect.size.height),
                .parent = parent,
                .active_descendant = if (focused) focus.activeDescendant() else ids.MountId.invalid(),
                .heading_level = if (np) |p| p.heading_level else 0,
                .pos_in_set = pos,
                .set_size = set_size,
                .live = live,
            });
        }

        const first = self.next_snapshot.items.len;
        const relates = if (tree.propOf(mount, .a11y_relate)) |v| v == .bool_val and v.bool_val else false;
        if (relates) try self.scopes.append(self.allocator, .{});
        var child_slot = hn.first_child;
        while (child_slot != hot_node.none_slot) {
            const cn = tree.hot.items[child_slot];
            try self.walk(tree, focus, ids.MountId.init(child_slot, cn.generation), child_parent, origin);
            child_slot = cn.next_sibling;
        }
        // A part counts from the node itself if it is in the snapshot, else
        // from the first node inside it.
        const own = if (child_parent.eql(mount)) first - 1 else first;
        if (tree.propOf(mount, .a11y_part)) |v| if (v == .u32_val and self.scopes.items.len > 0 and own < self.next_snapshot.items.len) {
            const scope = &self.scopes.items[self.scopes.items.len - 1];
            switch (@as(semantics.Part, @fromBackingInt(@intCast(@min(v.u32_val, 3))))) {
                .none => {},
                .label => scope.label = self.next_snapshot.items[own].mount,
                .description => scope.description = self.next_snapshot.items[own].mount,
                // The control is the first thing inside that takes focus.
                .control => scope.control = for (self.next_snapshot.items[own..], own..) |n, i| {
                    if (n.flags.focusable) break i;
                } else own,
            }
        };
        if (relates) {
            const scope = self.scopes.pop().?;
            if (scope.control) |c| {
                const node = &self.next_snapshot.items[c];
                if (!scope.label.eql(node.mount)) node.labelled_by = scope.label;
                if (!scope.description.eql(node.mount)) node.described_by = scope.description;
            }
        }
    }

    /// A layout container nobody needs to hear about: a row or column with
    /// no name and nothing to do. Every container is a group, so keeping
    /// them would bury the controls under panels; their children are
    /// published as children of the nearest node that is kept.
    fn isPlainGroup(tree: *const tree_mod.MountTree, mount: ids.MountId, hn: *const hot_node.HotNode, np: anytype) bool {
        const p = np orelse return false;
        if (p.role != .group) return false;
        if (p.actionable or hn.isFocusable()) return false;
        if (p.accessible_name_text.isValid() or p.label_text.isValid() or p.tip_text.isValid()) return false;
        if (tree.propOf(mount, .a11y_live) != null or tree.propOf(mount, .overlay) != null) return false;
        if (tree.propOf(mount, .expanded) != null or tree.propOf(mount, .a11y_set_size) != null) return false;
        return true;
    }

    /// Give set members (rows, options, tabs, radios, items) their 1-based
    /// position among siblings of the same kind, unless the view gave one.
    /// A member with a position but no size takes the size its nearest
    /// sized ancestor declares (a table that builds only the rows in sight).
    fn numberSets(self: *AccessibilityBridge, tree: *const tree_mod.MountTree) !void {
        const nodes = self.next_snapshot.items;
        const to_fill = std.math.maxInt(u32);
        self.set_counts.clearRetainingCapacity();
        for (nodes, 0..) |*n, i| {
            const class = setClass(n.role) orelse continue;
            if (n.pos_in_set != 0) {
                if (n.set_size == 0) n.set_size = declaredSize(nodes[0..i], n.parent);
                continue;
            }
            const gop = try self.set_counts.getOrPut(self.allocator, setKey(setParent(tree, n), class));
            if (!gop.found_existing) gop.value_ptr.* = 0;
            gop.value_ptr.* += 1;
            n.pos_in_set = gop.value_ptr.*;
            if (n.set_size == 0) n.set_size = to_fill;
        }
        for (nodes) |*n| {
            if (n.set_size != to_fill) continue;
            n.set_size = self.set_counts.get(setKey(setParent(tree, n), setClass(n.role).?)) orelse 0;
        }
    }

    fn setClass(role: semantics.Role) ?u8 {
        return switch (role) {
            .option => 1,
            .tab => 2,
            .radio => 3,
            .menu_item, .menu_item_check => 4,
            .list_item => 5,
            .tree_item => 6,
            .table_row => 7,
            else => null,
        };
    }

    /// What a set's members have in common. The items under a tree item are in
    /// a plain group, which is not published, so in the snapshot they are
    /// siblings of the items around it: go by the tree itself for those.
    fn setParent(tree: *const tree_mod.MountTree, n: *const semantics.SemanticNode) ids.MountId {
        if (n.role != .tree_item) return n.parent;
        const hn = tree.resolveConst(n.mount) orelse return n.parent;
        if (hn.parent == hot_node.none_slot) return n.parent;
        return ids.MountId.init(hn.parent, tree.hot.items[hn.parent].generation);
    }

    fn setKey(parent: ids.MountId, class: u8) u64 {
        return (@as(u64, parent.slot) << 8) | class;
    }

    /// The set size declared by the nearest ancestor of `parent` (searched
    /// in `before`, which holds every ancestor since snapshots are pre-order).
    fn declaredSize(before: []const semantics.SemanticNode, parent: ids.MountId) u32 {
        var cur = parent;
        var i = before.len;
        while (cur.isValid() and i > 0) {
            i -= 1;
            if (!before[i].mount.eql(cur)) continue;
            if (before[i].set_size != 0 and setClass(before[i].role) == null) return before[i].set_size;
            cur = before[i].parent;
        }
        return 0;
    }
};

test "accessibility bridge publishes incremental diffs and rejects stale snapshots" {
    const reactive = @import("../reactive/root.zig");
    var g = reactive.Graph.init(std.testing.allocator);
    defer g.deinit();
    var scopes = reactive.ScopeTree.init(&g);
    defer scopes.deinit();
    var tree = try tree_mod.MountTree.init(std.testing.allocator, 1, &g, &scopes);
    defer tree.deinit();

    const btn = try tree.allocMount(.button, ids.Key.name("save"), .none);
    tree.getProps(btn).?.role = .button;
    tree.getProps(btn).?.actionable = true;
    _ = try tree.setLabel(btn, "Save");
    tree.resolve(btn).?.flags |= hot_node.HotNode.flag_focusable;
    try tree.appendChild(tree.root_id, btn);

    var focus = focus_mod.FocusManager.init(std.testing.allocator);
    defer focus.deinit();
    var bridge = AccessibilityBridge.init(std.testing.allocator);
    defer bridge.deinit();

    const p1 = try bridge.publish(&tree, &focus);
    defer std.testing.allocator.free(p1);
    const snap1 = bridge.snapshot_version;
    try std.testing.expectEqual(@as(usize, 1), p1.len);
    try std.testing.expectEqual(semantics.DiffGroup.added, p1[0].group);

    // Move focus -> emits only `flags_changed`.
    _ = focus.setFocus(&tree, btn);
    const p2 = try bridge.publish(&tree, &focus);
    defer std.testing.allocator.free(p2);
    try std.testing.expectEqual(@as(usize, 1), p2.len);
    try std.testing.expectEqual(semantics.DiffGroup.flags_changed, p2[0].group);

    // Action against expired snapshot rejected cleanly.
    try std.testing.expectEqual(A11yActionResult.stale_snapshot, bridge.validateAction(&tree, snap1, btn));
    try std.testing.expectEqual(A11yActionResult.accepted, bridge.validateAction(&tree, bridge.snapshot_version, btn));
}
