//! Platform-independent semantic/accessibility tree model and granular diff
//! generator matching spec/50-behavior.md (emits narrow property-group diffs
//! for highlight movement instead of replacing all options).
const std = @import("std");
const core = @import("../core/root.zig");
const ids = @import("ids.zig");

pub const Role = enum(u8) {
    none,
    window,
    group,
    region,
    heading,
    label,
    button,
    toggle_button,
    checkbox,
    radio,
    text_input,
    combobox,
    listbox,
    option,
    dialog,
    tab,
    tab_list,
    image,
    canvas,
    scroll_area,
    slider,
    progressbar,
    separator,
    badge,
    menu,
    menu_bar,
    menu_item,
    menu_item_check,
    alert,
    status,
    link,
    table,
    table_row,
    table_cell,
    column_header,
    tree,
    tree_item,
    spin_button,
    toolbar,
    list,
    list_item,
};

pub const SemanticFlags = packed struct(u16) {
    hidden: bool = false,
    disabled: bool = false,
    busy: bool = false,
    focused: bool = false,
    focusable: bool = false,
    selected: bool = false,
    checked: bool = false,
    indeterminate: bool = false,
    expanded: bool = false,
    modal: bool = false,
    actionable: bool = false,
    expandable: bool = false,
    /// Text that may span several lines (a text area).
    multi_line: bool = false,
    _pad: u3 = 0,
};

/// What a part of a related group is: a caption names the group's control,
/// a description (help or an error) describes it. See `View.accessiblePart`.
pub const Part = enum(u32) { none = 0, label = 1, description = 2, control = 3 };

/// Whether a node is read out when it appears or changes, without focus.
pub const Live = enum(u2) { off, polite, assertive };

pub const SemanticNode = struct {
    mount: ids.MountId,
    role: Role = .none,
    name: ids.TextId = ids.TextId.invalid(),
    description: ids.TextId = ids.TextId.invalid(),
    value_text: ids.TextId = ids.TextId.invalid(),
    numeric_value: ?i64 = null,
    numeric_f32: ?f32 = null,
    numeric_min: f32 = 0.0,
    numeric_max: f32 = 1.0,
    flags: SemanticFlags = .{},
    /// Window-space layout rectangle (scroll offsets are not applied).
    bounds: core.geometry.Rect = core.geometry.Rect.zero,
    /// Nearest ancestor that is itself in the snapshot; invalid at the top.
    /// Snapshots are pre-order, so the parent always comes first.
    parent: ids.MountId = ids.MountId.invalid(),
    /// Optional active-descendant mount (e.g. combobox input -> highlighted row).
    active_descendant: ids.MountId = ids.MountId.invalid(),
    /// 1-based ordinal and collection length for assistive announcements.
    pos_in_set: u32 = 0,
    set_size: u32 = 0,
    heading_level: u8 = 0,
    /// The node naming this one and the node describing it (a form field's
    /// caption and its help or error), invalid when none.
    labelled_by: ids.MountId = ids.MountId.invalid(),
    described_by: ids.MountId = ids.MountId.invalid(),
    live: Live = .off,

    pub fn isActionableWithoutName(self: SemanticNode) bool {
        return self.flags.actionable and !self.flags.hidden and !self.name.isValid();
    }
};

pub const DiffGroup = enum(u8) {
    added,
    removed,
    name_changed,
    value_changed,
    flags_changed,
    bounds_changed,
    active_descendant_changed,
    position_changed,
    relations_changed,
};

pub const SemanticPatch = struct {
    mount: ids.MountId,
    group: DiffGroup,
};

/// Compute minimal semantic diffs between two snapshots (e.g. highlight moving
/// from row 1 to row 2 emits `active_descendant_changed` and `flags_changed`,
/// never re-emitting unchanged sibling option names).
pub fn diffSnapshotsReusable(
    allocator: std.mem.Allocator,
    prev: []const SemanticNode,
    next: []const SemanticNode,
    prev_map: *std.AutoHashMapUnmanaged(u32, SemanticNode),
    seen: *std.AutoHashMapUnmanaged(u32, void),
    patches: *std.ArrayList(SemanticPatch),
) !void {
    patches.clearRetainingCapacity();
    prev_map.clearRetainingCapacity();
    seen.clearRetainingCapacity();
    if (prev.len > 0) try prev_map.ensureTotalCapacity(allocator, @intCast(prev.len));
    if (next.len > 0) try seen.ensureTotalCapacity(allocator, @intCast(next.len));
    for (prev) |n| prev_map.putAssumeCapacity(n.mount.slot, n);

    for (next) |n| {
        seen.putAssumeCapacity(n.mount.slot, {});
        const maybe_old = prev_map.get(n.mount.slot);
        if (maybe_old == null or !maybe_old.?.mount.eql(n.mount)) {
            if (maybe_old != null) {
                try patches.append(allocator, .{ .mount = maybe_old.?.mount, .group = .removed });
            }
            try patches.append(allocator, .{ .mount = n.mount, .group = .added });
            continue;
        }
        const old = maybe_old.?;
        if (!old.name.eql(n.name) or !old.description.eql(n.description) or !old.value_text.eql(n.value_text)) {
            try patches.append(allocator, .{ .mount = n.mount, .group = .name_changed });
        }
        if (old.numeric_value != n.numeric_value or old.numeric_f32 != n.numeric_f32) {
            try patches.append(allocator, .{ .mount = n.mount, .group = .value_changed });
        }
        if (@as(u16, @bitCast(old.flags)) != @as(u16, @bitCast(n.flags)) or old.role != n.role) {
            try patches.append(allocator, .{ .mount = n.mount, .group = .flags_changed });
        }
        if (!old.bounds.eql(n.bounds)) {
            try patches.append(allocator, .{ .mount = n.mount, .group = .bounds_changed });
        }
        if (!old.active_descendant.eql(n.active_descendant)) {
            try patches.append(allocator, .{ .mount = n.mount, .group = .active_descendant_changed });
        }
        if (!old.labelled_by.eql(n.labelled_by) or !old.described_by.eql(n.described_by) or old.live != n.live) {
            try patches.append(allocator, .{ .mount = n.mount, .group = .relations_changed });
        }
        if (old.pos_in_set != n.pos_in_set or old.set_size != n.set_size) {
            try patches.append(allocator, .{ .mount = n.mount, .group = .position_changed });
        }
    }

    for (prev) |old| {
        if (!seen.contains(old.mount.slot)) {
            try patches.append(allocator, .{ .mount = old.mount, .group = .removed });
        }
    }
}

pub fn diffSnapshots(
    allocator: std.mem.Allocator,
    prev: []const SemanticNode,
    next: []const SemanticNode,
) ![]SemanticPatch {
    var prev_map: std.AutoHashMapUnmanaged(u32, SemanticNode) = .empty;
    defer prev_map.deinit(allocator);
    var seen: std.AutoHashMapUnmanaged(u32, void) = .empty;
    defer seen.deinit(allocator);
    var patches: std.ArrayList(SemanticPatch) = .empty;
    errdefer patches.deinit(allocator);
    try diffSnapshotsReusable(allocator, prev, next, &prev_map, &seen, &patches);
    return patches.toOwnedSlice(allocator);
}

test "semantic diff isolates highlight changes from unchanged option nodes" {
    const combo = ids.MountId.init(1, 1);
    const opt_a = ids.MountId.init(2, 1);
    const opt_b = ids.MountId.init(3, 1);
    const n_a = ids.TextId.init(1, 1);
    const n_b = ids.TextId.init(2, 1);

    const prev = [_]SemanticNode{
        .{ .mount = combo, .role = .combobox, .name = ids.TextId.init(0, 1), .active_descendant = opt_a },
        .{ .mount = opt_a, .role = .option, .name = n_a, .flags = .{ .selected = true } },
        .{ .mount = opt_b, .role = .option, .name = n_b, .flags = .{ .selected = false } },
    };
    const next = [_]SemanticNode{
        .{ .mount = combo, .role = .combobox, .name = ids.TextId.init(0, 1), .active_descendant = opt_b },
        .{ .mount = opt_a, .role = .option, .name = n_a, .flags = .{ .selected = false } },
        .{ .mount = opt_b, .role = .option, .name = n_b, .flags = .{ .selected = true } },
    };

    const patches = try diffSnapshots(std.testing.allocator, &prev, &next);
    defer std.testing.allocator.free(patches);
    try std.testing.expectEqual(@as(usize, 3), patches.len);
    try std.testing.expectEqual(DiffGroup.active_descendant_changed, patches[0].group);
    try std.testing.expectEqual(DiffGroup.flags_changed, patches[1].group);
    try std.testing.expectEqual(DiffGroup.flags_changed, patches[2].group);

    // Unnamed actionable icon detected cleanly.
    const bad: SemanticNode = .{
        .mount = ids.MountId.init(9, 1),
        .role = .button,
        .flags = .{ .actionable = true },
    };
    try std.testing.expect(bad.isActionableWithoutName());
}
