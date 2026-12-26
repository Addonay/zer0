//! Modal dialog & sheet stacking host managing backdrop dismissal policy,
//! top-most Escape handling, initial focus assignment, return-focus restoration
//! on close, and background inert state tracking (spec/50-behavior.md).
const std = @import("std");
const ids = @import("../../ui/ids.zig");
const focus_mod = @import("../../ui/focus.zig");
const tree_mod = @import("../../ui/tree.zig");

pub const DialogId = enum(u64) {
    none = 0,
    _,
};

pub const CloseReason = enum(u8) {
    programmatic,
    escape,
    backdrop,
    action,
};

pub const DialogOptions = struct {
    modal: bool = true,
    dismiss_on_escape: bool = true,
    dismiss_on_backdrop: bool = true,
    initial_focus: ids.MountId = ids.MountId.invalid(),
};

pub const DialogEntry = struct {
    id: DialogId,
    mount: ids.MountId,
    options: DialogOptions,
    return_focus: ids.MountId,
};

pub const DialogHost = struct {
    allocator: std.mem.Allocator,
    stack: std.ArrayList(DialogEntry) = .empty,
    next_id: u64 = 1,

    pub fn init(allocator: std.mem.Allocator) DialogHost {
        return .{ .allocator = allocator };
    }

    pub fn deinit(self: *DialogHost) void {
        self.stack.deinit(self.allocator);
        self.* = undefined;
    }

    pub fn depth(self: *const DialogHost) usize {
        return self.stack.items.len;
    }

    pub fn top(self: *const DialogHost) ?DialogEntry {
        if (self.stack.items.len == 0) return null;
        return self.stack.items[self.stack.items.len - 1];
    }

    pub fn hasModal(self: *const DialogHost) bool {
        for (self.stack.items) |entry| {
            if (entry.options.modal) return true;
        }
        return false;
    }

    /// True if `mount` sits behind an active modal dialog and should be treated as inert.
    pub fn isMountInert(self: *const DialogHost, tree: *const tree_mod.MountTree, mount: ids.MountId) bool {
        var i = self.stack.items.len;
        while (i > 0) {
            i -= 1;
            const entry = self.stack.items[i];
            if (!entry.options.modal) continue;
            return !isDescendantOrSelf(tree, mount, entry.mount);
        }
        return false;
    }

    fn isDescendantOrSelf(tree: *const tree_mod.MountTree, node: ids.MountId, ancestor: ids.MountId) bool {
        var curr = node;
        var guard: usize = 0;
        while (guard < 512) : (guard += 1) {
            if (curr.eql(ancestor)) return true;
            const hn = tree.resolveConst(curr) orelse return false;
            if (hn.parent == @import("../../ui/hot_node.zig").none_slot) return false;
            curr = ids.MountId.init(hn.parent, tree.hot.items[hn.parent].generation);
        }
        return false;
    }

    pub fn open(
        self: *DialogHost,
        tree: *const tree_mod.MountTree,
        focus: *focus_mod.FocusManager,
        mount: ids.MountId,
        options: DialogOptions,
    ) !DialogId {
        const return_focus = focus.current();
        const id: DialogId = @fromBackingInt(@intCast(self.next_id));
        self.next_id += 1;
        try self.stack.append(self.allocator, .{
            .id = id,
            .mount = mount,
            .options = options,
            .return_focus = return_focus,
        });
        if (options.initial_focus.isValid() and tree.isAlive(options.initial_focus)) {
            _ = focus.setFocus(tree, options.initial_focus);
        }
        return id;
    }

    pub fn closeTop(
        self: *DialogHost,
        tree: *const tree_mod.MountTree,
        focus: *focus_mod.FocusManager,
        reason: CloseReason,
    ) ?DialogEntry {
        const entry = self.top() orelse return null;
        switch (reason) {
            .escape => if (!entry.options.dismiss_on_escape) return null,
            .backdrop => if (!entry.options.dismiss_on_backdrop) return null,
            .programmatic, .action => {},
        }
        _ = self.stack.pop();
        if (entry.return_focus.isValid() and tree.isAlive(entry.return_focus)) {
            _ = focus.setFocus(tree, entry.return_focus);
        } else {
            focus.clearFocus();
        }
        return entry;
    }

    pub fn closeById(
        self: *DialogHost,
        tree: *const tree_mod.MountTree,
        focus: *focus_mod.FocusManager,
        id: DialogId,
    ) ?DialogEntry {
        for (self.stack.items, 0..) |entry, i| {
            if (entry.id != id) continue;
            const is_top = i + 1 == self.stack.items.len;
            _ = self.stack.orderedRemove(i);
            if (is_top and entry.return_focus.isValid() and tree.isAlive(entry.return_focus)) {
                _ = focus.setFocus(tree, entry.return_focus);
            }
            return entry;
        }
        return null;
    }

    pub fn pruneDead(self: *DialogHost, tree: *const tree_mod.MountTree) usize {
        var pruned: usize = 0;
        var i: usize = 0;
        while (i < self.stack.items.len) {
            if (!tree.isAlive(self.stack.items[i].mount)) {
                _ = self.stack.orderedRemove(i);
                pruned += 1;
            } else {
                i += 1;
            }
        }
        return pruned;
    }
};

test "dialog host stacks modals, marks background inert, guards Escape, and restores focus" {
    const reactive = @import("../../reactive/root.zig");
    var g = reactive.Graph.init(std.testing.allocator);
    defer g.deinit();
    var scopes = reactive.ScopeTree.init(&g);
    defer scopes.deinit();
    var tree = try tree_mod.MountTree.init(std.testing.allocator, 1, &g, &scopes);
    defer tree.deinit();
    var focus = focus_mod.FocusManager.init(std.testing.allocator);
    defer focus.deinit();

    const trigger = try tree.allocMount(.button, ids.Key.name("trigger"), .none);
    const d1 = try tree.allocMount(.dialog, ids.Key.name("d1"), .none);
    const d1_btn = try tree.allocMount(.button, ids.Key.name("d1_ok"), .none);
    const d2 = try tree.allocMount(.dialog, ids.Key.name("d2"), .none);
    try tree.appendChild(tree.root_id, trigger);
    try tree.appendChild(tree.root_id, d1);
    try tree.appendChild(d1, d1_btn);
    try tree.appendChild(tree.root_id, d2);
    tree.resolve(trigger).?.flags |= @import("../../ui/hot_node.zig").HotNode.flag_focusable;
    tree.resolve(d1_btn).?.flags |= @import("../../ui/hot_node.zig").HotNode.flag_focusable;

    _ = focus.setFocus(&tree, trigger);
    var host = DialogHost.init(std.testing.allocator);
    defer host.deinit();

    _ = try host.open(&tree, &focus, d1, .{ .initial_focus = d1_btn });
    try std.testing.expect(focus.current().eql(d1_btn));
    try std.testing.expect(host.isMountInert(&tree, trigger));
    try std.testing.expect(!host.isMountInert(&tree, d1_btn));

    // Persistent top dialog blocks Escape.
    _ = try host.open(&tree, &focus, d2, .{ .dismiss_on_escape = false, .dismiss_on_backdrop = false });
    try std.testing.expect(host.closeTop(&tree, &focus, .escape) == null);
    try std.testing.expect(host.closeTop(&tree, &focus, .backdrop) == null);
    try std.testing.expect(host.closeTop(&tree, &focus, .action) != null);
    try std.testing.expect(focus.current().eql(d1_btn));

    // Closing d1 restores focus back to original trigger.
    try std.testing.expect(host.closeTop(&tree, &focus, .escape) != null);
    try std.testing.expect(focus.current().eql(trigger));
    try std.testing.expect(!host.isMountInert(&tree, trigger));
}
