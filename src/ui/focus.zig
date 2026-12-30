//! Focus manager with nested modal focus scopes/traps, Tab/Shift-Tab order,
//! active-descendant tracking, and safe focus restoration with fallback to the
//! nearest live scope default (spec/50-behavior.md).
const std = @import("std");
const ids = @import("ids.zig");
const tree_mod = @import("tree.zig");

pub const FocusScope = struct {
    id: ids.FocusId,
    container: ids.MountId,
    default_target: ids.MountId = ids.MountId.invalid(),
    restore_target: ids.MountId = ids.MountId.invalid(),
    trap: bool = true,
};

pub const FocusManager = struct {
    allocator: std.mem.Allocator,
    focused: ids.MountId = ids.MountId.invalid(),
    active_descendant: ids.MountId = ids.MountId.invalid(),
    scopes: std.ArrayList(FocusScope) = .empty,
    next_gen: u32 = 1,
    /// Tab stays inside this subtree while it is alive: the open overlay.
    confine_to: ids.MountId = ids.MountId.invalid(),
    focus_changes: u64 = 0,

    pub fn init(allocator: std.mem.Allocator) FocusManager {
        return .{ .allocator = allocator };
    }

    pub fn deinit(self: *FocusManager) void {
        self.scopes.deinit(self.allocator);
        self.* = undefined;
    }

    pub fn current(self: *const FocusManager) ids.MountId {
        return self.focused;
    }

    pub fn activeDescendant(self: *const FocusManager) ids.MountId {
        return self.active_descendant;
    }

    /// Move focus to `target` if alive, visible, enabled, and focusable.
    pub fn setFocus(self: *FocusManager, tree: *const tree_mod.MountTree, target: ids.MountId) bool {
        if (!canFocus(tree, target)) return false;
        if (self.focused.eql(target)) return true;
        self.focused = target;
        self.active_descendant = ids.MountId.invalid();
        self.focus_changes += 1;
        return true;
    }

    pub fn clearFocus(self: *FocusManager) void {
        if (!self.focused.isValid()) return;
        self.focused = ids.MountId.invalid();
        self.active_descendant = ids.MountId.invalid();
        self.focus_changes += 1;
    }

    /// Set highlighted active descendant while keeping keyboard focus in the input.
    pub fn setActiveDescendant(self: *FocusManager, target: ids.MountId) void {
        self.active_descendant = target;
    }

    /// Push a modal/nested focus scope, saving the previous focus owner.
    pub fn pushScope(
        self: *FocusManager,
        tree: *const tree_mod.MountTree,
        container: ids.MountId,
        initial_focus: ids.MountId,
        default_target: ids.MountId,
        trap: bool,
    ) !ids.FocusId {
        const gen = self.next_gen;
        self.next_gen +%= 1;
        if (self.next_gen == 0) self.next_gen = 1;
        const fid = ids.FocusId.init(@intCast(self.scopes.items.len), gen);
        try self.scopes.append(self.allocator, .{
            .id = fid,
            .container = container,
            .default_target = default_target,
            .restore_target = self.focused,
            .trap = trap,
        });
        if (initial_focus.isValid()) {
            _ = self.setFocus(tree, initial_focus);
        } else if (default_target.isValid()) {
            _ = self.setFocus(tree, default_target);
        }
        return fid;
    }

    /// Pop the top focus scope and restore prior focus; falls back to the
    /// nearest surviving scope default if the previous owner was unmounted.
    pub fn popScope(self: *FocusManager, tree: *const tree_mod.MountTree, expected: ids.FocusId) void {
        if (self.scopes.items.len == 0) return;
        var idx = self.scopes.items.len;
        while (idx > 0) {
            idx -= 1;
            if (self.scopes.items[idx].id.eql(expected)) {
                const popped = self.scopes.orderedRemove(idx);
                if (popped.restore_target.isValid() and self.setFocus(tree, popped.restore_target)) {
                    return;
                }
                // Fall back to nearest live enclosing scope default.
                var j = self.scopes.items.len;
                while (j > 0) {
                    j -= 1;
                    const d = self.scopes.items[j].default_target;
                    if (d.isValid() and self.setFocus(tree, d)) return;
                }
                self.clearFocus();
                return;
            }
        }
    }

    /// Advance focus forward (Tab) or backward (Shift+Tab) within the active trap.
    pub fn moveTab(self: *FocusManager, tree: *const tree_mod.MountTree, backward: bool) !ids.MountId {
        var order: std.ArrayList(ids.MountId) = .empty;
        defer order.deinit(self.allocator);

        const scope_root = if (self.scopes.items.len > 0 and self.scopes.items[self.scopes.items.len - 1].trap)
            self.scopes.items[self.scopes.items.len - 1].container
        else if (tree.isAlive(self.confine_to))
            self.confine_to
        else
            tree.root_id;

        try collectFocusable(tree, scope_root, &order, self.focused);
        if (order.items.len == 0) {
            self.clearFocus();
            return ids.MountId.invalid();
        }

        var current_idx: ?usize = null;
        for (order.items, 0..) |mid, i| {
            if (mid.eql(self.focused)) {
                current_idx = i;
                break;
            }
        }
        const next_idx: usize = if (current_idx) |ci|
            if (backward)
                if (ci == 0) order.items.len - 1 else ci - 1
            else
                (ci + 1) % order.items.len
        else if (backward)
            order.items.len - 1
        else
            0;

        const target = order.items[next_idx];
        _ = self.setFocus(tree, target);
        return target;
    }

    /// Validate that the currently focused mount is still alive/focusable; clear if not.
    pub fn sanitize(self: *FocusManager, tree: *const tree_mod.MountTree) void {
        if (self.focused.isValid() and !canFocus(tree, self.focused)) {
            self.focused = ids.MountId.invalid();
            self.active_descendant = ids.MountId.invalid();
        }
    }
};

pub fn canFocus(tree: *const tree_mod.MountTree, id: ids.MountId) bool {
    const n = tree.resolveConst(id) orelse return false;
    return n.isVisible() and n.isEnabled() and n.isFocusable() and !n.isExiting();
}

fn collectFocusable(tree: *const tree_mod.MountTree, root: ids.MountId, out: *std.ArrayList(ids.MountId), focused: ids.MountId) !void {
    const root_node = tree.resolveConst(root) orelse return;
    if (!root_node.isVisible()) return;
    if (canFocus(tree, root)) try out.append(tree.allocator, root);
    const start = out.items.len;
    var child = root_node.first_child;
    while (child != @import("hot_node.zig").none_slot) {
        const cn = tree.hot.items[child];
        try collectFocusable(tree, ids.MountId.init(child, cn.generation), out, focused);
        child = cn.next_sibling;
    }
    // A group that shares one tab stop, like radio buttons, keeps only the
    // control that stands for it.
    const roving = tree.propOf(root, .roving) orelse return;
    if (!@import("widget.zig").Roving.fromInt(roving.u32_val).one_stop or out.items.len - start < 2) return;
    const group = out.items[start..];
    const keep = for (group) |m| {
        if (m.eql(focused)) break m;
    } else for (group) |m| {
        const flags = tree.resolveConst(m).?.flags;
        if ((flags & @import("hot_node.zig").HotNode.flag_selected) != 0) break m;
    } else group[0];
    out.items[start] = keep;
    out.shrinkRetainingCapacity(start + 1);
}

test "focus manager traps Tab inside modal and falls back if prior owner vanished" {
    const reactive = @import("../reactive/root.zig");
    var g = reactive.Graph.init(std.testing.allocator);
    defer g.deinit();
    var scopes = reactive.ScopeTree.init(&g);
    defer scopes.deinit();
    var tree = try tree_mod.MountTree.init(std.testing.allocator, 1, &g, &scopes);
    defer tree.deinit();

    const trigger = try tree.allocMount(.button, ids.Key.name("trigger"), .none);
    const modal = try tree.allocMount(.dialog, ids.Key.name("modal"), .none);
    const m1 = try tree.allocMount(.input, ids.Key.name("m1"), .none);
    const m2 = try tree.allocMount(.button, ids.Key.name("m2"), .none);
    tree.resolve(trigger).?.flags |= @import("hot_node.zig").HotNode.flag_focusable;
    tree.resolve(m1).?.flags |= @import("hot_node.zig").HotNode.flag_focusable;
    tree.resolve(m2).?.flags |= @import("hot_node.zig").HotNode.flag_focusable;
    try tree.appendChild(tree.root_id, trigger);
    try tree.appendChild(tree.root_id, modal);
    try tree.appendChild(modal, m1);
    try tree.appendChild(modal, m2);

    var fm = FocusManager.init(std.testing.allocator);
    defer fm.deinit();
    try std.testing.expect(fm.setFocus(&tree, trigger));

    const scope_id = try fm.pushScope(&tree, modal, m1, m1, true);
    try std.testing.expect(fm.current().eql(m1));
    try std.testing.expect((try fm.moveTab(&tree, false)).eql(m2));
    // Wraps inside modal trap instead of escaping to `trigger`.
    try std.testing.expect((try fm.moveTab(&tree, false)).eql(m1));

    // Popping restores `trigger`.
    fm.popScope(&tree, scope_id);
    try std.testing.expect(fm.current().eql(trigger));

    // Remove trigger while nested modal is open -> closes safely without dangling focus.
    const scope_id2 = try fm.pushScope(&tree, modal, m1, m1, true);
    _ = tree.disposeSubtree(trigger);
    fm.popScope(&tree, scope_id2);
    try std.testing.expect(!fm.current().isValid());
}
