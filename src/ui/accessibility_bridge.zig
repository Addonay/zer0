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

    pub fn init(allocator: std.mem.Allocator) AccessibilityBridge {
        return .{ .allocator = allocator };
    }

    pub fn deinit(self: *AccessibilityBridge) void {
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
        try self.walk(tree, focus, tree.root_id, ids.MountId.invalid(), core.geometry.Point.zero);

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
        if (role != .none or (np != null and np.?.actionable)) {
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
            var pos_in_set: u32 = 0;
            var set_size: u32 = 0;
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
                        .set_position => {
                            pos_in_set = @truncate(@as(u64, @bitCast(prop.value.int_val)) >> 32);
                            set_size = @truncate(@as(u64, @bitCast(prop.value.int_val)));
                        },
                        else => {},
                    }
                }
            }
            try self.next_snapshot.append(self.allocator, .{
                .mount = mount,
                .role = role,
                .name = if (np) |p|
                    (if (p.accessible_name_text.isValid()) p.accessible_name_text else p.label_text)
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
                },
                .bounds = core.geometry.Rect.init(origin.x, origin.y, hn.rect.size.width, hn.rect.size.height),
                .parent = parent,
                .active_descendant = if (focused) focus.activeDescendant() else ids.MountId.invalid(),
                .heading_level = if (np) |p| p.heading_level else 0,
                .pos_in_set = pos_in_set,
                .set_size = set_size,
            });
        }

        var child_slot = hn.first_child;
        while (child_slot != hot_node.none_slot) {
            const cn = tree.hot.items[child_slot];
            try self.walk(tree, focus, ids.MountId.init(child_slot, cn.generation), child_parent, origin);
            child_slot = cn.next_sibling;
        }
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
