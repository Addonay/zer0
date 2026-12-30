//! Nested overlay and modal stack (spec/50-behavior.md):
//! deepest-eligible Escape dismissal, outside-click dismissal, press-sequence
//! consumption preventing clicks from activating content behind a closing
//! overlay, and linked modal focus scope IDs.
const std = @import("std");
const core = @import("../core/root.zig");
const ids = @import("ids.zig");

pub const DismissPolicy = packed struct(u8) {
    escape: bool = true,
    outside_click: bool = true,
    consume_outside_release: bool = true,
    modal: bool = true,
    /// Part of a chain of menus: one press outside closes all of them.
    chain: bool = false,
    /// Never closed by a press; presses beside it reach what is below.
    passive: bool = false,
    _pad: u2 = 0,
};

pub const OverlayEntry = struct {
    id: ids.OverlayId,
    mount: ids.MountId,
    focus_scope: ids.FocusId = ids.FocusId.invalid(),
    bounds: core.geometry.Rect = core.geometry.Rect.zero,
    policy: DismissPolicy = .{},
    /// Logical parent overlay (for nested Escape ancestry across portals).
    parent_overlay: ids.OverlayId = ids.OverlayId.invalid(),
};

pub const OverlayStack = struct {
    allocator: std.mem.Allocator,
    entries: std.ArrayList(OverlayEntry) = .empty,
    next_gen: u32 = 1,
    /// When true, an outside press closed an overlay and the matching release
    /// must be swallowed rather than firing behind the closing dialog.
    swallow_next_release: bool = false,
    /// Everything the last `handlePointerPress` closed, front to back.
    closed: [16]OverlayEntry = undefined,
    closed_len: usize = 0,

    pub fn init(allocator: std.mem.Allocator) OverlayStack {
        return .{ .allocator = allocator };
    }

    pub fn deinit(self: *OverlayStack) void {
        self.entries.deinit(self.allocator);
        self.* = undefined;
    }

    pub fn depth(self: *const OverlayStack) usize {
        return self.entries.items.len;
    }

    pub fn top(self: *const OverlayStack) ?OverlayEntry {
        if (self.entries.items.len == 0) return null;
        return self.entries.items[self.entries.items.len - 1];
    }

    pub fn push(
        self: *OverlayStack,
        mount: ids.MountId,
        bounds: core.geometry.Rect,
        policy: DismissPolicy,
        focus_scope: ids.FocusId,
        parent_overlay: ids.OverlayId,
    ) !ids.OverlayId {
        const gen = self.next_gen;
        self.next_gen +%= 1;
        if (self.next_gen == 0) self.next_gen = 1;
        const id = ids.OverlayId.init(@intCast(self.entries.items.len), gen);
        try self.entries.append(self.allocator, .{
            .id = id,
            .mount = mount,
            .focus_scope = focus_scope,
            .bounds = bounds,
            .policy = policy,
            .parent_overlay = parent_overlay,
        });
        return id;
    }

    /// Remove an overlay by ID (and any child overlays nested inside it).
    pub fn close(self: *OverlayStack, id: ids.OverlayId) ?OverlayEntry {
        var idx = self.entries.items.len;
        while (idx > 0) {
            idx -= 1;
            if (self.entries.items[idx].id.eql(id)) {
                return self.entries.orderedRemove(idx);
            }
        }
        return null;
    }

    /// Handle Escape key: dismisses only the deepest eligible overlay.
    pub fn handleEscape(self: *OverlayStack) ?OverlayEntry {
        var idx = self.entries.items.len;
        while (idx > 0) {
            idx -= 1;
            if (self.entries.items[idx].policy.escape) {
                return self.entries.orderedRemove(idx);
            }
        }
        return null;
    }

    /// Handle a press at `pt`. Outside the top overlay it closes that one, or
    /// the whole chain when it is a menu, and marks `swallow_next_release`.
    pub fn handlePointerPress(self: *OverlayStack, pt: core.geometry.Point) ?OverlayEntry {
        self.closed_len = 0;
        var idx = self.entries.items.len;
        while (idx > 0 and self.closed_len < self.closed.len) {
            idx -= 1;
            const entry = self.entries.items[idx];
            if (entry.policy.passive) {
                if (entry.bounds.contains(pt)) break;
                continue;
            }
            if (entry.bounds.contains(pt) or !entry.policy.outside_click) break;
            if (self.closed_len > 0 and !entry.policy.chain) break;
            if (entry.policy.consume_outside_release) self.swallow_next_release = true;
            self.closed[self.closed_len] = self.entries.orderedRemove(idx);
            self.closed_len += 1;
            if (!entry.policy.chain) break;
        }
        return if (self.closed_len > 0) self.closed[0] else null;
    }

    /// Query & clear whether the matching pointer release must be consumed.
    pub fn consumeRelease(self: *OverlayStack) bool {
        const should = self.swallow_next_release;
        self.swallow_next_release = false;
        return should;
    }
};

test "overlay stack dismisses deepest eligible and swallows outside release" {
    var stack = OverlayStack.init(std.testing.allocator);
    defer stack.deinit();

    const sheet = try stack.push(
        ids.MountId.init(1, 1),
        core.geometry.Rect.init(0, 0, 400, 400),
        .{ .escape = true, .outside_click = true },
        ids.FocusId.invalid(),
        ids.OverlayId.invalid(),
    );
    const palette = try stack.push(
        ids.MountId.init(2, 1),
        core.geometry.Rect.init(100, 100, 200, 200),
        .{ .escape = true, .outside_click = true, .consume_outside_release = true },
        ids.FocusId.invalid(),
        sheet,
    );

    // Outside click closes ONLY palette, and swallows matching release.
    const dismissed = stack.handlePointerPress(core.geometry.Point.init(50, 50)).?;
    try std.testing.expect(dismissed.id.eql(palette));
    try std.testing.expect(stack.consumeRelease());
    try std.testing.expect(!stack.consumeRelease());
    try std.testing.expectEqual(@as(usize, 1), stack.depth());

    // Escape closes remaining sheet.
    const closed_sheet = stack.handleEscape().?;
    try std.testing.expect(closed_sheet.id.eql(sheet));
    try std.testing.expectEqual(@as(usize, 0), stack.depth());
}

test "a press outside closes a whole menu chain but nothing beneath it, and skips passive overlays" {
    var stack = OverlayStack.init(std.testing.allocator);
    defer stack.deinit();
    const r = core.geometry.Rect.init;
    const none = ids.FocusId.invalid();
    const no = ids.OverlayId.invalid();
    const dialog = try stack.push(ids.MountId.init(1, 1), r(0, 0, 400, 400), .{}, none, no);
    _ = try stack.push(ids.MountId.init(2, 1), r(10, 10, 50, 100), .{ .chain = true }, none, no);
    _ = try stack.push(ids.MountId.init(3, 1), r(60, 10, 50, 100), .{ .chain = true }, none, no);
    _ = try stack.push(ids.MountId.init(4, 1), r(300, 300, 50, 50), .{ .passive = true, .escape = false }, none, no);

    // On the toast: nothing closes. In the parent menu: only the submenu does.
    try std.testing.expect(stack.handlePointerPress(.init(310, 310)) == null);
    try std.testing.expect(stack.handlePointerPress(.init(20, 20)).?.mount.slot == 3);
    try std.testing.expectEqual(@as(usize, 1), stack.closed_len);
    _ = try stack.push(ids.MountId.init(3, 2), r(60, 10, 50, 100), .{ .chain = true }, none, no);
    _ = stack.handlePointerPress(.init(200, 200));
    try std.testing.expectEqual(@as(usize, 2), stack.closed_len);
    try std.testing.expect(stack.entries.items[0].id.eql(dialog) and stack.depth() == 2);
}
