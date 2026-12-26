//! Headless nested menu & submenu state machine with safe-triangle hover
//! grace (`MenuAim`) capped by deadline, zero delay for keyboard users, and
//! floating placement integration (spec/50-behavior.md).
const std = @import("std");
const core = @import("../../core/root.zig");
const floating = @import("../../ui/floating.zig");

pub const MenuItem = struct {
    id: u64,
    label: []const u8,
    enabled: bool = true,
    has_submenu: bool = false,
};

/// Safe-triangle hover intent tracker delaying sibling hover briefly while
/// pointer travels diagonally from parent item into an open submenu.
pub const MenuAim = struct {
    grace_duration: core.time.Duration = core.time.Duration.fromMs(300),
    submenu_rect: ?core.geometry.Rect = null,
    origin_point: core.geometry.Point = core.geometry.Point.zero,
    grace_until: ?core.time.Instant = null,

    pub fn openSubmenu(self: *MenuAim, origin: core.geometry.Point, submenu_rect: core.geometry.Rect, now: core.time.Instant) void {
        self.origin_point = origin;
        self.submenu_rect = submenu_rect;
        self.grace_until = now.plus(self.grace_duration);
    }

    pub fn closeSubmenu(self: *MenuAim) void {
        self.submenu_rect = null;
        self.grace_until = null;
    }

    /// Returns `true` when pointer is heading toward the open submenu within the
    /// capped grace window (caller should delay switching to a sibling row).
    pub fn shouldDelaySiblingHover(self: *const MenuAim, pt: core.geometry.Point, now: core.time.Instant) bool {
        const rect = self.submenu_rect orelse return false;
        const deadline = self.grace_until orelse return false;
        if (now.ns >= deadline.ns) return false;
        const top_corner = core.geometry.Point.init(rect.origin.x, rect.origin.y);
        const bot_corner = core.geometry.Point.init(rect.origin.x, rect.bottom());
        return floating.pointInTriangle(pt, self.origin_point, top_corner, bot_corner);
    }
};

pub const MenuState = struct {
    is_open: bool = false,
    active_index: ?usize = null,
    open_submenu_index: ?usize = null,
    aim: MenuAim = .{},

    pub fn open(self: *MenuState) void {
        self.is_open = true;
        self.active_index = 0;
        self.open_submenu_index = null;
    }

    pub fn close(self: *MenuState) void {
        self.is_open = false;
        self.active_index = null;
        self.open_submenu_index = null;
        self.aim.closeSubmenu();
    }

    /// Keyboard navigation NEVER waits for pointer safe-triangle grace!
    pub fn moveKeyboard(self: *MenuState, items: []const MenuItem, dir: i32) void {
        if (!self.is_open or items.len == 0) return;
        self.aim.closeSubmenu();
        var cur: isize = if (self.active_index) |i| @intCast(i) else -1;
        for (0..items.len) |_| {
            cur += dir;
            if (cur < 0) cur = @intCast(items.len - 1);
            if (cur >= @as(isize, @intCast(items.len))) cur = 0;
            if (items[@intCast(cur)].enabled) {
                self.active_index = @intCast(cur);
                return;
            }
        }
    }

    pub fn hoverPointer(self: *MenuState, items: []const MenuItem, index: usize, pt: core.geometry.Point, now: core.time.Instant) bool {
        if (!self.is_open or index >= items.len) return false;
        if (self.open_submenu_index != null and self.open_submenu_index.? != index) {
            if (self.aim.shouldDelaySiblingHover(pt, now)) return false;
        }
        if (!items[index].enabled) return false;
        self.active_index = index;
        return true;
    }
};

test "menu safe triangle delays diagonal hover only within grace cap and never blocks keyboard" {
    const items = [_]MenuItem{
        .{ .id = 1, .label = "Export", .has_submenu = true },
        .{ .id = 2, .label = "Print" },
        .{ .id = 3, .label = "Close" },
    };
    var menu: MenuState = .{};
    menu.open();
    menu.open_submenu_index = 0;
    const t0 = core.time.Instant.fromNs(0);
    menu.aim.openSubmenu(core.geometry.Point.init(50, 20), core.geometry.Rect.init(150, 0, 140, 120), t0);

    // Moving diagonally toward submenu inside grace window -> delayed.
    try std.testing.expect(!menu.hoverPointer(&items, 1, core.geometry.Point.init(110, 35), core.time.Instant.fromNs(100 * core.time.ns_per_ms)));
    try std.testing.expectEqual(@as(?usize, 0), menu.active_index);

    // After grace expires -> switches cleanly to sibling.
    try std.testing.expect(menu.hoverPointer(&items, 1, core.geometry.Point.init(110, 35), core.time.Instant.fromNs(350 * core.time.ns_per_ms)));
    try std.testing.expectEqual(@as(?usize, 1), menu.active_index);

    // Keyboard never waits for grace.
    menu.open_submenu_index = 1;
    menu.aim.openSubmenu(core.geometry.Point.init(50, 20), core.geometry.Rect.init(150, 0, 140, 120), t0);
    menu.moveKeyboard(&items, 1);
    try std.testing.expectEqual(@as(?usize, 2), menu.active_index);
}
