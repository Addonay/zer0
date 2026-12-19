//! Generation-checked pointer press tracker preventing the selection race from
//! spec/50-behavior.md: if row 0 changes from "Open Folder" to "Delete Project"
//! between press and release, the release MUST NOT activate the new item.
const std = @import("std");
const ids = @import("ids.zig");

pub const PressTarget = struct {
    mount: ids.MountId,
    item_key: ids.Key,
    enabled: bool,
    destructive: bool = false,
};

pub const PressOutcome = enum {
    activate,
    cancelled_no_press,
    cancelled_stale_mount,
    cancelled_key_changed,
    cancelled_disabled,
    cancelled_destructive_guard,
};

pub const PressGuard = struct {
    active: ?PressTarget = null,

    pub fn beginPress(self: *PressGuard, target: PressTarget) void {
        if (!target.enabled or !target.mount.isValid()) {
            self.active = null;
            return;
        }
        self.active = target;
    }

    pub fn cancel(self: *PressGuard) void {
        self.active = null;
    }

    pub fn completeRelease(self: *PressGuard, current: PressTarget, allow_follow_reorder: bool) PressOutcome {
        const started = self.active orelse return .cancelled_no_press;
        self.active = null;
        if (!current.enabled) return .cancelled_disabled;
        if (!started.mount.eql(current.mount)) {
            if (!allow_follow_reorder or current.destructive or !started.item_key.eql(current.item_key)) {
                return .cancelled_stale_mount;
            }
        }
        if (!started.item_key.eql(current.item_key)) return .cancelled_key_changed;
        if (current.destructive and !started.destructive) return .cancelled_destructive_guard;
        return .activate;
    }
};

test "press guard blocks Open Folder -> Delete Project activation race" {
    var guard: PressGuard = .{};
    guard.beginPress(.{
        .mount = ids.MountId.init(1, 1),
        .item_key = ids.Key.name("open_folder"),
        .enabled = true,
        .destructive = false,
    });
    // List refreshes under cursor before release.
    const outcome = guard.completeRelease(.{
        .mount = ids.MountId.init(1, 2),
        .item_key = ids.Key.name("delete_project"),
        .enabled = true,
        .destructive = true,
    }, true);
    try std.testing.expectEqual(PressOutcome.cancelled_stale_mount, outcome);

    // Matching press/release activates cleanly.
    const target: PressTarget = .{
        .mount = ids.MountId.init(1, 2),
        .item_key = ids.Key.name("open_folder"),
        .enabled = true,
    };
    guard.beginPress(target);
    try std.testing.expectEqual(PressOutcome.activate, guard.completeRelease(target, false));
}
