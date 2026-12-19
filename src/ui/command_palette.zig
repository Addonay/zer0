//! Headless command palette / combobox + modal dialog behavior state machine
//! implementing spec/50-behavior.md completely independent of fonts/pixels/shaders.
const std = @import("std");
const ids = @import("ids.zig");

pub const OptionItem = struct {
    id: u64,
    label: []const u8,
    enabled: bool = true,
    destructive: bool = false,
};

pub const Intent = union(enum) {
    open: ids.MountId, // previous focus owner
    close,
    type_query: struct { query: []const u8, revision: u64 },
    set_composing: bool,
    move_down,
    move_up,
    home,
    end,
    enter,
    escape,
    outside_click,
    refresh_options: struct { request_id: u64, items: []const OptionItem },
    theme_changed,
};

pub const Effect = union(enum) {
    none,
    focus_input,
    restore_focus: ids.MountId,
    request_search: struct { query_revision: u64 },
    reveal_option: u64,
    execute_command: u64,
    collapse_popup,
    consume_release,
};

pub const NavigationOptions = struct {
    wrap: bool = false,
    skip_disabled: bool = true,
};

/// Pure state machine driving a command palette modal + combobox.
pub const PaletteMachine = struct {
    allocator: std.mem.Allocator,
    is_open: bool = false,
    popup_expanded: bool = false,
    ime_composing: bool = false,
    previous_focus: ids.MountId = ids.MountId.invalid(),
    query_revision: u64 = 0,
    accepted_request_id: u64 = 0,
    active_id: ?u64 = null,
    selected_id: ?u64 = null,
    nav: NavigationOptions = .{},
    options: std.ArrayList(OptionItem) = .empty,
    executed_count: u64 = 0,

    pub fn init(allocator: std.mem.Allocator, nav: NavigationOptions) PaletteMachine {
        return .{ .allocator = allocator, .nav = nav };
    }

    pub fn deinit(self: *PaletteMachine) void {
        self.options.deinit(self.allocator);
        self.* = undefined;
    }

    pub fn handle(self: *PaletteMachine, intent: Intent) !Effect {
        switch (intent) {
            .open => |prev_focus| {
                if (self.is_open) return .none;
                self.is_open = true;
                self.popup_expanded = true;
                self.ime_composing = false;
                self.previous_focus = prev_focus;
                self.active_id = self.firstEnabledId();
                return .focus_input;
            },
            .close => {
                if (!self.is_open) return .none;
                self.is_open = false;
                self.popup_expanded = false;
                self.ime_composing = false;
                return .{ .restore_focus = self.previous_focus };
            },
            .type_query => |q| {
                if (!self.is_open) return .none;
                _ = q.query;
                self.query_revision = q.revision;
                self.popup_expanded = true;
                return .{ .request_search = .{ .query_revision = q.revision } };
            },
            .set_composing => |active| {
                self.ime_composing = active;
                return .none;
            },
            .move_down => {
                if (!self.is_open or !self.popup_expanded or self.options.items.len == 0) return .none;
                const next = self.step(1) orelse return .none;
                self.active_id = next;
                return .{ .reveal_option = next };
            },
            .move_up => {
                if (!self.is_open or !self.popup_expanded or self.options.items.len == 0) return .none;
                const next = self.step(-1) orelse return .none;
                self.active_id = next;
                return .{ .reveal_option = next };
            },
            .home, .end => {
                // Spec 50: Home/End preserve text-field caret behavior while editing.
                return .none;
            },
            .enter => {
                if (!self.is_open) return .none;
                // Spec 50: IME composition consumes Enter without executing a command!
                if (self.ime_composing) return .none;
                const aid = self.active_id orelse return .none;
                const opt = self.findOption(aid) orelse return .none;
                if (!opt.enabled) return .none;
                self.selected_id = aid;
                self.executed_count += 1;
                return .{ .execute_command = aid };
            },
            .escape => {
                if (!self.is_open) return .none;
                if (self.popup_expanded) {
                    self.popup_expanded = false;
                    return .collapse_popup;
                }
                self.is_open = false;
                return .{ .restore_focus = self.previous_focus };
            },
            .outside_click => {
                if (!self.is_open) return .none;
                self.is_open = false;
                self.popup_expanded = false;
                return .consume_release;
            },
            .refresh_options => |payload| {
                // Ignore stale older search responses.
                if (payload.request_id < self.accepted_request_id) return .none;
                self.accepted_request_id = payload.request_id;
                self.options.clearRetainingCapacity();
                try self.options.appendSlice(self.allocator, payload.items);
                // Retain active key if it survived refresh; otherwise first enabled option.
                if (self.active_id) |aid| {
                    if (self.findOption(aid) == null or (self.nav.skip_disabled and !self.findOption(aid).?.enabled)) {
                        self.active_id = self.firstEnabledId();
                    }
                } else {
                    self.active_id = self.firstEnabledId();
                }
                return .none;
            },
            .theme_changed => {
                // Highlight and query state MUST survive theme changes untouched.
                return .none;
            },
        }
    }

    pub fn activeOrdinal(self: *const PaletteMachine) struct { pos: u32, total: u32 } {
        const total: u32 = @intCast(self.options.items.len);
        const aid = self.active_id orelse return .{ .pos = 0, .total = total };
        for (self.options.items, 0..) |opt, i| {
            if (opt.id == aid) return .{ .pos = @intCast(i + 1), .total = total };
        }
        return .{ .pos = 0, .total = total };
    }

    fn findOption(self: *const PaletteMachine, id: u64) ?OptionItem {
        for (self.options.items) |opt| {
            if (opt.id == id) return opt;
        }
        return null;
    }

    fn firstEnabledId(self: *const PaletteMachine) ?u64 {
        for (self.options.items) |opt| {
            if (!self.nav.skip_disabled or opt.enabled) return opt.id;
        }
        return null;
    }

    fn step(self: *const PaletteMachine, dir: i32) ?u64 {
        const n = self.options.items.len;
        if (n == 0) return null;
        var idx: isize = -1;
        if (self.active_id) |aid| {
            for (self.options.items, 0..) |opt, i| {
                if (opt.id == aid) {
                    idx = @intCast(i);
                    break;
                }
            }
        }
        if (idx < 0) return self.firstEnabledId();

        var attempts: usize = 0;
        var cur = idx;
        while (attempts < n) : (attempts += 1) {
            cur += dir;
            if (cur < 0) {
                if (!self.nav.wrap) return self.active_id;
                cur = @intCast(n - 1);
            } else if (cur >= @as(isize, @intCast(n))) {
                if (!self.nav.wrap) return self.active_id;
                cur = 0;
            }
            const candidate = self.options.items[@intCast(cur)];
            if (!self.nav.skip_disabled or candidate.enabled) return candidate.id;
        }
        return self.active_id;
    }
};

test "command palette conforms to IME guard, stale refresh, theme switch, and Escape rules" {
    var pm = PaletteMachine.init(std.testing.allocator, .{ .wrap = false, .skip_disabled = true });
    defer pm.deinit();

    const origin = ids.MountId.init(9, 1);
    try std.testing.expectEqual(Effect.focus_input, try pm.handle(.{ .open = origin }));

    const opts = [_]OptionItem{
        .{ .id = 1, .label = "Open Folder", .enabled = true },
        .{ .id = 2, .label = "Disabled", .enabled = false },
        .{ .id = 3, .label = "Rename", .enabled = true },
    };
    _ = try pm.handle(.{ .refresh_options = .{ .request_id = 5, .items = &opts } });
    try std.testing.expectEqual(@as(?u64, 1), pm.active_id);

    // IME composing swallows Enter!
    _ = try pm.handle(.{ .set_composing = true });
    try std.testing.expectEqual(Effect.none, try pm.handle(.enter));
    try std.testing.expectEqual(@as(u64, 0), pm.executed_count);
    _ = try pm.handle(.{ .set_composing = false });

    // Down skips disabled item 2 -> lands on 3.
    const moved = try pm.handle(.move_down);
    try std.testing.expectEqual(@as(u64, 3), moved.reveal_option);

    // Theme switch preserves highlight.
    _ = try pm.handle(.theme_changed);
    try std.testing.expectEqual(@as(?u64, 3), pm.active_id);

    // Stale search response (request_id 4 < 5) ignored.
    _ = try pm.handle(.{ .refresh_options = .{ .request_id = 4, .items = opts[0..1] } });
    try std.testing.expectEqual(@as(usize, 3), pm.options.items.len);
    try std.testing.expectEqual(@as(?u64, 3), pm.active_id);

    // Enter executes exactly once.
    const exec = try pm.handle(.enter);
    try std.testing.expectEqual(@as(u64, 3), exec.execute_command);
    try std.testing.expectEqual(@as(u64, 1), pm.executed_count);

    // First Escape collapses popup, second Escape closes and restores focus.
    try std.testing.expectEqual(Effect.collapse_popup, try pm.handle(.escape));
    const restore = try pm.handle(.escape);
    try std.testing.expect(restore.restore_focus.eql(origin));
}
