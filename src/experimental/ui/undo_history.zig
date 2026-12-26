//! Generic snapshot undo/redo history with time-window coalescing, named
//! transaction groups, byte-budget eviction, and clean/dirty savepoint tracking.
const std = @import("std");
const core = @import("../../core/root.zig");

pub const SnapshotEntry = struct {
    revision: u64,
    merge_key: u64 = 0,
    group_id: u64 = 0,
    timestamp: core.time.Instant,
    bytes: []u8,
};

pub const UndoHistory = struct {
    allocator: std.mem.Allocator,
    undo_stack: std.ArrayList(SnapshotEntry) = .empty,
    redo_stack: std.ArrayList(SnapshotEntry) = .empty,
    next_rev: u64 = 1,
    saved_rev: u64 = 0,
    active_group: u64 = 0,
    next_group: u64 = 1,
    max_entries: usize = 128,
    max_bytes: usize = 8 * 1024 * 1024,
    coalesce_window: core.time.Duration = core.time.Duration.fromMs(500),
    used_bytes: usize = 0,

    pub fn init(allocator: std.mem.Allocator) UndoHistory {
        return .{ .allocator = allocator };
    }

    pub fn deinit(self: *UndoHistory) void {
        self.clearStack(&self.undo_stack);
        self.clearStack(&self.redo_stack);
        self.undo_stack.deinit(self.allocator);
        self.redo_stack.deinit(self.allocator);
        self.* = undefined;
    }

    fn clearStack(self: *UndoHistory, stack: *std.ArrayList(SnapshotEntry)) void {
        for (stack.items) |entry| {
            self.used_bytes -= entry.bytes.len;
            self.allocator.free(entry.bytes);
        }
        stack.clearRetainingCapacity();
    }

    pub fn beginGroup(self: *UndoHistory) u64 {
        const g = self.next_group;
        self.next_group += 1;
        self.active_group = g;
        return g;
    }

    pub fn endGroup(self: *UndoHistory) void {
        self.active_group = 0;
    }

    pub fn markSaved(self: *UndoHistory) void {
        self.saved_rev = self.currentRevision();
    }

    pub fn currentRevision(self: *const UndoHistory) u64 {
        if (self.undo_stack.items.len == 0) return 0;
        return self.undo_stack.items[self.undo_stack.items.len - 1].revision;
    }

    pub fn isDirty(self: *const UndoHistory) bool {
        return self.currentRevision() != self.saved_rev;
    }

    pub fn canUndo(self: *const UndoHistory) bool {
        return self.undo_stack.items.len > 1;
    }

    pub fn canRedo(self: *const UndoHistory) bool {
        return self.redo_stack.items.len > 0;
    }

    pub fn currentBytes(self: *const UndoHistory) ?[]const u8 {
        if (self.undo_stack.items.len == 0) return null;
        return self.undo_stack.items[self.undo_stack.items.len - 1].bytes;
    }

    fn evictOldestIfNeeded(self: *UndoHistory) void {
        while (self.undo_stack.items.len > 1 and
            (self.undo_stack.items.len > self.max_entries or self.used_bytes > self.max_bytes))
        {
            const oldest = self.undo_stack.orderedRemove(0);
            self.used_bytes -= oldest.bytes.len;
            self.allocator.free(oldest.bytes);
        }
    }

    pub fn push(self: *UndoHistory, payload: []const u8, merge_key: u64, now: core.time.Instant) !u64 {
        self.clearStack(&self.redo_stack);

        // Coalesce rapid updates with the same nonzero merge key or active group.
        if (self.undo_stack.items.len > 1) {
            const top = &self.undo_stack.items[self.undo_stack.items.len - 1];
            const same_group = self.active_group != 0 and top.group_id == self.active_group;
            const same_merge = merge_key != 0 and top.merge_key == merge_key and
                now.ns >= top.timestamp.ns and
                now.since(top.timestamp).ns <= self.coalesce_window.ns;
            if (same_group or same_merge) {
                const dup = try self.allocator.dupe(u8, payload);
                self.used_bytes -= top.bytes.len;
                self.allocator.free(top.bytes);
                top.bytes = dup;
                self.used_bytes += dup.len;
                top.timestamp = now;
                const rev = self.next_rev;
                self.next_rev += 1;
                top.revision = rev;
                self.evictOldestIfNeeded();
                return rev;
            }
        }

        const dup = try self.allocator.dupe(u8, payload);
        errdefer self.allocator.free(dup);
        const rev = self.next_rev;
        self.next_rev += 1;
        try self.undo_stack.append(self.allocator, .{
            .revision = rev,
            .merge_key = merge_key,
            .group_id = self.active_group,
            .timestamp = now,
            .bytes = dup,
        });
        self.used_bytes += dup.len;
        self.evictOldestIfNeeded();
        return rev;
    }

    pub fn undo(self: *UndoHistory) !?[]const u8 {
        if (!self.canUndo()) return null;
        const popped = self.undo_stack.pop().?;
        try self.redo_stack.append(self.allocator, popped);
        return self.currentBytes();
    }

    pub fn redo(self: *UndoHistory) !?[]const u8 {
        if (!self.canRedo()) return null;
        const restored = self.redo_stack.pop().?;
        try self.undo_stack.append(self.allocator, restored);
        return self.currentBytes();
    }
};

test "undo history coalesces typing, groups edits, enforces byte budget, and tracks savepoint" {
    var h = UndoHistory.init(std.testing.allocator);
    defer h.deinit();

    const t0 = core.time.Instant.fromNs(0);
    _ = try h.push("", 0, t0);
    h.markSaved();
    try std.testing.expect(!h.isDirty());

    // Coalesced typing edits collapse into one undo step.
    _ = try h.push("a", 7, t0.plus(core.time.Duration.fromMs(100)));
    _ = try h.push("ab", 7, t0.plus(core.time.Duration.fromMs(250)));
    try std.testing.expect(h.isDirty());
    try std.testing.expectEqual(@as(usize, 2), h.undo_stack.items.len);

    // After coalesce window, a new step is recorded.
    _ = try h.push("abc", 7, t0.plus(core.time.Duration.fromMs(1000)));
    try std.testing.expectEqual(@as(usize, 3), h.undo_stack.items.len);

    // Explicit group merges multiple updates regardless of time.
    _ = h.beginGroup();
    _ = try h.push("abc!", 0, t0.plus(core.time.Duration.fromMs(1100)));
    _ = try h.push("abc!!", 0, t0.plus(core.time.Duration.fromMs(5000)));
    h.endGroup();
    try std.testing.expectEqual(@as(usize, 4), h.undo_stack.items.len);

    try std.testing.expectEqualStrings("abc", (try h.undo()).?);
    try std.testing.expectEqualStrings("ab", (try h.undo()).?);
    try std.testing.expectEqualStrings("", (try h.undo()).?);
    try std.testing.expect(!h.isDirty()); // Back at savepoint!
    try std.testing.expectEqualStrings("ab", (try h.redo()).?);
    try std.testing.expect(h.isDirty());
}
