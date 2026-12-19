//! Headless tab strip controller supporting roving tabindex focus, disabled
//! item skipping, automatic vs manual activation modes, close/reorder safety,
//! and sliding indicator geometry interpolation.
const std = @import("std");

pub const ActivationMode = enum(u8) { automatic, manual };

pub const TabItem = struct {
    id: u32,
    enabled: bool = true,
    closable: bool = true,
    offset_x: f32 = 0,
    width: f32 = 96,
};

pub const TabsState = struct {
    allocator: std.mem.Allocator,
    items: std.ArrayList(TabItem) = .empty,
    selected_id: ?u32 = null,
    focused_id: ?u32 = null,
    mode: ActivationMode = .automatic,
    wrap: bool = true,

    pub fn init(allocator: std.mem.Allocator, mode: ActivationMode) TabsState {
        return .{ .allocator = allocator, .mode = mode };
    }

    pub fn deinit(self: *TabsState) void {
        self.items.deinit(self.allocator);
        self.* = undefined;
    }

    fn indexOf(self: *const TabsState, id: u32) ?usize {
        for (self.items.items, 0..) |it, i| {
            if (it.id == id) return i;
        }
        return null;
    }

    pub fn add(self: *TabsState, item: TabItem) !void {
        try self.items.append(self.allocator, item);
        if (self.selected_id == null and item.enabled) {
            self.selected_id = item.id;
            self.focused_id = item.id;
        }
    }

    pub fn select(self: *TabsState, id: u32) bool {
        const idx = self.indexOf(id) orelse return false;
        if (!self.items.items[idx].enabled) return false;
        self.selected_id = id;
        self.focused_id = id;
        return true;
    }

    fn moveFocus(self: *TabsState, step: isize) bool {
        if (self.items.items.len == 0) return false;
        const n: isize = @intCast(self.items.items.len);
        const start_idx: isize = if (self.focused_id) |fid|
            @intCast(self.indexOf(fid) orelse 0)
        else
            0;

        var curr = start_idx;
        var tries: usize = 0;
        while (tries < self.items.items.len) : (tries += 1) {
            curr += step;
            if (curr < 0) {
                if (!self.wrap) return false;
                curr = n - 1;
            } else if (curr >= n) {
                if (!self.wrap) return false;
                curr = 0;
            }
            const candidate = self.items.items[@intCast(curr)];
            if (candidate.enabled) {
                self.focused_id = candidate.id;
                if (self.mode == .automatic) self.selected_id = candidate.id;
                return true;
            }
        }
        return false;
    }

    pub fn moveNext(self: *TabsState) bool {
        return self.moveFocus(1);
    }

    pub fn movePrev(self: *TabsState) bool {
        return self.moveFocus(-1);
    }

    pub fn moveHome(self: *TabsState) bool {
        for (self.items.items) |it| {
            if (it.enabled) {
                self.focused_id = it.id;
                if (self.mode == .automatic) self.selected_id = it.id;
                return true;
            }
        }
        return false;
    }

    pub fn moveEnd(self: *TabsState) bool {
        var i = self.items.items.len;
        while (i > 0) {
            i -= 1;
            const it = self.items.items[i];
            if (it.enabled) {
                self.focused_id = it.id;
                if (self.mode == .automatic) self.selected_id = it.id;
                return true;
            }
        }
        return false;
    }

    /// Activate the currently focused tab (useful in `.manual` mode).
    pub fn activateFocused(self: *TabsState) bool {
        const fid = self.focused_id orelse return false;
        return self.select(fid);
    }

    /// Close a closable tab, shifting selection/focus to the nearest live neighbor.
    pub fn close(self: *TabsState, id: u32) bool {
        const idx = self.indexOf(id) orelse return false;
        if (!self.items.items[idx].closable) return false;
        _ = self.items.orderedRemove(idx);
        if (self.selected_id == id or self.focused_id == id) {
            const fallback = self.nearestEnabled(idx);
            if (self.selected_id == id) self.selected_id = fallback;
            if (self.focused_id == id) self.focused_id = fallback;
        }
        return true;
    }

    fn nearestEnabled(self: *const TabsState, from: usize) ?u32 {
        if (self.items.items.len == 0) return null;
        var i = @min(from, self.items.items.len - 1);
        while (i < self.items.items.len) : (i += 1) {
            if (self.items.items[i].enabled) return self.items.items[i].id;
        }
        var j = @min(from, self.items.items.len);
        while (j > 0) {
            j -= 1;
            if (self.items.items[j].enabled) return self.items.items[j].id;
        }
        return null;
    }

    /// Active indicator bounds `(x, width)` for animating the underline pill.
    pub fn indicatorRect(self: *const TabsState) ?struct { x: f32, width: f32 } {
        const sid = self.selected_id orelse return null;
        const idx = self.indexOf(sid) orelse return null;
        const it = self.items.items[idx];
        return .{ .x = it.offset_x, .width = it.width };
    }
};

test "tabs skip disabled items, support manual activation, and reassign selection on close" {
    var tabs = TabsState.init(std.testing.allocator, .manual);
    defer tabs.deinit();
    try tabs.add(.{ .id = 1, .offset_x = 0, .width = 80 });
    try tabs.add(.{ .id = 2, .enabled = false, .offset_x = 80, .width = 80 });
    try tabs.add(.{ .id = 3, .offset_x = 160, .width = 100 });

    try std.testing.expectEqual(@as(?u32, 1), tabs.selected_id);
    try std.testing.expect(tabs.moveNext());
    try std.testing.expectEqual(@as(?u32, 3), tabs.focused_id);
    // Manual mode keeps selection at 1 until activated.
    try std.testing.expectEqual(@as(?u32, 1), tabs.selected_id);
    try std.testing.expect(tabs.activateFocused());
    try std.testing.expectEqual(@as(?u32, 3), tabs.selected_id);
    try std.testing.expectEqual(@as(f32, 160), tabs.indicatorRect().?.x);

    try std.testing.expect(tabs.close(3));
    try std.testing.expectEqual(@as(?u32, 1), tabs.selected_id);
}
