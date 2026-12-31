//! Undo history for app state (PLAN D.5): `History(T)` keeps snapshots of a
//! value with bounded storage, coalescing of rapid edits (typing, slider
//! drags), a redo branch cut by a new edit, grouped multi-step edits, named
//! checkpoints, a saved point for "unsaved changes", and reactive `value`,
//! `canUndo` and `canRedo` cells. `commands` declares Undo (Ctrl+Z) and
//! Redo (Ctrl+Shift+Z, Ctrl+Y) as commands, enabled as the history allows.
//!
//! ```zig
//! doc: zer0.History(Doc),
//! // view:   try self.doc.commands(v, Action.undo, Action.redo);
//! //         const d = try v.read(self.doc.valueCell());
//! // action: .edit => |e| _ = try self.doc.push(apply(self.doc.current(), e), "Edit", now, null),
//! //         .undo => _ = try self.doc.undo(),
//! //         .redo => _ = try self.doc.redo(),
//! ```
//!
//! The history's own list is not part of an action's transaction: an action
//! that pushes and then fails leaves the step in the list while its cells
//! roll back, so push as the last thing an action does.
const std = @import("std");
const core = @import("../core/root.zig");
const equality = @import("equality.zig");
const graph_mod = @import("graph.zig");
const cell_mod = @import("cell.zig");
const tx_mod = @import("tx.zig");

/// Names a value in the history.
pub const CheckpointId = u64;

/// A value and what was said about it.
pub fn HistoryEntry(comptime T: type) type {
    return struct {
        value: T,
        label: []const u8 = "",
        timestamp: core.time.Instant = .{},
        coalesce_key: ?u64 = null,
        checkpoint: ?CheckpointId = null,
    };
}

/// How much to keep, and how to copy and free a value that owns memory.
pub fn HistoryOptions(comptime T: type) type {
    _ = T;
    return struct {
        max_entries: usize = 256,
        coalesce_window: core.time.Duration = core.time.Duration.fromMs(500),
    };
}

/// Complete undo/redo timeline driving a live reactive `Cell(T)`.
pub fn History(comptime T: type) type {
    return struct {
        graph: *graph_mod.Graph,
        options: HistoryOptions(T),
        entries: std.ArrayList(HistoryEntry(T)) = .empty,
        cursor: usize = 0,
        group_depth: usize = 0,
        group_dirty: bool = false,
        group_label: []const u8 = "",
        next_checkpoint: core.ids.Generator = .{},
        value_cell: cell_mod.Cell(T),
        can_undo_cell: cell_mod.Cell(bool),
        can_redo_cell: cell_mod.Cell(bool),
        revision_cell: cell_mod.Cell(u64),
        history_rev: u64 = 1,
        /// Bumped by every step; `saved_step` is its value at `markSaved`.
        step_counter: u64 = 0,
        saved_step: u64 = 0,
        /// The step each entry holds, parallel to `entries`.
        steps: std.ArrayList(u64) = .empty,

        const Self = @This();

        /// A history starting at `initial`.
        pub fn init(graph: *graph_mod.Graph, initial: T, options: HistoryOptions(T)) !Self {
            std.debug.assert(options.max_entries >= 2);
            var entries: std.ArrayList(HistoryEntry(T)) = .empty;
            errdefer entries.deinit(graph.allocator);
            try entries.append(graph.allocator, .{ .value = initial, .label = "initial" });

            const value_cell = try cell_mod.Cell(T).create(graph, initial);
            errdefer graph.disposeNode(value_cell.nodeId());
            const can_undo_cell = try cell_mod.Cell(bool).create(graph, false);
            errdefer graph.disposeNode(can_undo_cell.nodeId());
            const can_redo_cell = try cell_mod.Cell(bool).create(graph, false);
            errdefer graph.disposeNode(can_redo_cell.nodeId());
            const revision_cell = try cell_mod.Cell(u64).create(graph, 1);
            errdefer graph.disposeNode(revision_cell.nodeId());
            var steps: std.ArrayList(u64) = .empty;
            try steps.append(graph.allocator, 0);

            return .{
                .steps = steps,
                .graph = graph,
                .options = options,
                .entries = entries,
                .cursor = 0,
                .value_cell = value_cell,
                .can_undo_cell = can_undo_cell,
                .can_redo_cell = can_redo_cell,
                .revision_cell = revision_cell,
            };
        }

        /// Frees the values it holds.
        pub fn deinit(self: *Self) void {
            self.entries.deinit(self.graph.allocator);
            self.steps.deinit(self.graph.allocator);
            self.graph.disposeNode(self.value_cell.nodeId());
            self.graph.disposeNode(self.can_undo_cell.nodeId());
            self.graph.disposeNode(self.can_redo_cell.nodeId());
            self.graph.disposeNode(self.revision_cell.nodeId());
            self.* = undefined;
        }

        /// The value now.
        pub fn current(self: *const Self) T {
            return self.entries.items[self.cursor].value;
        }

        /// Whether there is something to take back.
        pub fn canUndo(self: *const Self) bool {
            return self.cursor > 0;
        }

        /// Whether there is something to put back.
        pub fn canRedo(self: *const Self) bool {
            return self.cursor + 1 < self.entries.items.len;
        }

        /// How many steps can be taken back.
        pub fn depth(self: *const Self) usize {
            return self.entries.items.len;
        }

        /// The value, for a view to follow.
        pub fn valueCell(self: *const Self) cell_mod.Read(T) {
            return self.value_cell.readOnly();
        }

        /// `canUndo`, for a view to follow, such as in the `enabled` of a
        /// button.
        pub fn canUndoCell(self: *const Self) cell_mod.Read(bool) {
            return self.can_undo_cell.readOnly();
        }

        /// `canRedo`, for a view to follow.
        pub fn canRedoCell(self: *const Self) cell_mod.Read(bool) {
            return self.can_redo_cell.readOnly();
        }

        /// Group multiple edits into a single undoable step.
        pub fn beginGroup(self: *Self, label: []const u8) void {
            if (self.group_depth == 0) {
                self.group_label = label;
                self.group_dirty = false;
            }
            self.group_depth += 1;
        }

        /// The next `push` starts a new step, whatever it is grouped by.
        pub fn endGroup(self: *Self, now: core.time.Instant) !void {
            if (self.group_depth == 0) return;
            self.group_depth -= 1;
            if (self.group_depth == 0 and self.group_dirty) {
                self.entries.items[self.cursor].label = self.group_label;
                self.entries.items[self.cursor].timestamp = now;
                self.group_dirty = false;
                try self.syncCells();
            }
        }

        /// Record a new state snapshot, coalescing with the tip entry when the
        /// `coalesce_key` matches within `options.coalesce_window` (or inside a group).
        pub fn push(
            self: *Self,
            next: T,
            label: []const u8,
            now: core.time.Instant,
            coalesce_key: ?u64,
        ) !bool {
            if (equality.valueEql(T, self.current(), next)) return false;

            // Truncate any redo branch above the cursor.
            if (self.canRedo()) {
                self.entries.shrinkRetainingCapacity(self.cursor + 1);
                self.steps.shrinkRetainingCapacity(self.cursor + 1);
            }

            if (self.group_depth > 0 and self.group_dirty) {
                self.entries.items[self.cursor].value = next;
                self.entries.items[self.cursor].timestamp = now;
                self.restep();
                try self.syncCells();
                return true;
            }

            // Coalesce rapid edits sharing the same key inside the time window.
            if (self.cursor > 0 and coalesce_key != null) {
                var tip = &self.entries.items[self.cursor];
                if (tip.coalesce_key != null and tip.coalesce_key.? == coalesce_key.? and tip.checkpoint == null) {
                    const elapsed = now.since(tip.timestamp);
                    if (elapsed.ns >= 0 and elapsed.ns <= self.options.coalesce_window.ns) {
                        tip.value = next;
                        tip.timestamp = now;
                        tip.label = label;
                        self.restep();
                        try self.syncCells();
                        return true;
                    }
                }
            }

            // Enforce bounded history capacity by dropping oldest entry.
            if (self.entries.items.len >= self.options.max_entries) {
                _ = self.entries.orderedRemove(0);
                _ = self.steps.orderedRemove(0);
                if (self.cursor > 0) self.cursor -= 1;
            }

            try self.steps.ensureUnusedCapacity(self.graph.allocator, 1);
            try self.entries.append(self.graph.allocator, .{
                .value = next,
                .label = label,
                .timestamp = now,
                .coalesce_key = coalesce_key,
            });
            self.step_counter += 1;
            self.steps.appendAssumeCapacity(self.step_counter);
            self.cursor = self.entries.items.len - 1;
            if (self.group_depth > 0) self.group_dirty = true;
            try self.syncCells();
            return true;
        }

        /// Mark the current snapshot as a named checkpoint (never coalesced away).
        pub fn checkpoint(self: *Self) CheckpointId {
            const id = self.next_checkpoint.take();
            self.entries.items[self.cursor].checkpoint = id;
            return id;
        }

        /// Go back a step. Returns the value now, or null when there was none
        /// to take.
        pub fn undo(self: *Self) !?T {
            if (!self.canUndo()) return null;
            self.cursor -= 1;
            try self.syncCells();
            return self.current();
        }

        /// Go forward again. Returns the value now, or null when there was none
        /// to take.
        pub fn redo(self: *Self) !?T {
            if (!self.canRedo()) return null;
            self.cursor += 1;
            try self.syncCells();
            return self.current();
        }

        /// Jump directly to a previously recorded checkpoint if still retained.
        pub fn jumpToCheckpoint(self: *Self, id: CheckpointId) !?T {
            for (self.entries.items, 0..) |entry, i| {
                if (entry.checkpoint != null and entry.checkpoint.? == id) {
                    self.cursor = i;
                    try self.syncCells();
                    return self.current();
                }
            }
            return null;
        }

        /// Forget the steps, such as after opening another file.
        pub fn clearHistoryKeepingCurrent(self: *Self) !void {
            const tip = self.entries.items[self.cursor];
            const tip_step = self.steps.items[self.cursor];
            self.entries.clearRetainingCapacity();
            self.steps.clearRetainingCapacity();
            try self.entries.append(self.graph.allocator, tip);
            try self.steps.append(self.graph.allocator, tip_step);
            self.cursor = 0;
            try self.syncCells();
        }

        fn syncCells(self: *Self) !void {
            self.history_rev +%= 1;
            if (self.history_rev == 0) self.history_rev = 1;
            var tx = try tx_mod.Tx.begin(self.graph);
            defer tx.deinit();
            try tx.set(self.value_cell, self.current());
            try tx.set(self.can_undo_cell, self.canUndo());
            try tx.set(self.can_redo_cell, self.canRedo());
            try tx.set(self.revision_cell, self.history_rev);
            try tx.apply();
        }

        /// The tip entry changed in place: it is a new step for `isDirty`.
        fn restep(self: *Self) void {
            self.step_counter += 1;
            self.steps.items[self.cursor] = self.step_counter;
        }

        /// What is shown now is what was saved.
        pub fn markSaved(self: *Self) void {
            self.saved_step = self.steps.items[self.cursor];
        }

        /// Undo or redo back to the saved point clears this again.
        pub fn isDirty(self: *const Self) bool {
            return self.steps.items[self.cursor] != self.saved_step;
        }

        /// Declare Undo (Ctrl+Z) and Redo (Ctrl+Shift+Z, and Ctrl+Y) as
        /// commands on `v`, enabled while there is something to undo or
        /// redo, so menus (`commandItem(.x, .undo)`) and the palette show
        /// them. A focused text field keeps its own Ctrl+Z.
        pub fn commands(self: *Self, v: anytype, undo_action: anytype, redo_action: anytype) !void {
            const can_undo = try v.read(self.can_undo_cell);
            const can_redo = try v.read(self.can_redo_cell);
            try v.command(.undo, .{ .name = "Undo", .shortcut = "Ctrl+Z", .enabled = can_undo, .action = undo_action });
            try v.command(.redo, .{ .name = "Redo", .shortcut = "Ctrl+Shift+Z", .enabled = can_redo, .action = redo_action });
            try v.command(.redo_y, .{ .name = "Redo", .shortcut = "Ctrl+Y", .enabled = can_redo, .action = redo_action, .in_palette = false });
        }
    };
}

test "history supports coalescing, groups, branch truncation, and checkpoints" {
    var g = graph_mod.Graph.init(std.testing.allocator);
    defer g.deinit();

    var h = try History(i32).init(&g, 0, .{
        .max_entries = 5,
        .coalesce_window = core.time.Duration.fromMs(200),
    });
    defer h.deinit();

    const ms = struct {
        fn t(v: i64) core.time.Instant {
            return core.time.Instant.fromNs(v * core.time.ns_per_ms);
        }
    }.t;

    // Rapid slider drags within 200ms coalesce into one undo step.
    _ = try h.push(1, "drag", ms(0), 42);
    _ = try h.push(2, "drag", ms(100), 42);
    _ = try h.push(3, "drag", ms(180), 42);
    try std.testing.expectEqual(@as(usize, 2), h.depth());
    try std.testing.expectEqual(@as(i32, 3), try h.valueCell().peek(&g));

    const cp = h.checkpoint();
    // Outside window creates a distinct step.
    _ = try h.push(10, "step", ms(1000), 42);
    try std.testing.expectEqual(@as(usize, 3), h.depth());

    // Grouped edits collapse into a single undo entry.
    h.beginGroup("multi");
    _ = try h.push(11, "a", ms(1100), null);
    _ = try h.push(12, "b", ms(1110), null);
    try h.endGroup(ms(1120));
    try std.testing.expectEqual(@as(usize, 4), h.depth());
    try std.testing.expectEqual(@as(i32, 12), h.current());

    // Undo and redo.
    try std.testing.expectEqual(@as(?i32, 10), try h.undo());
    try std.testing.expect(h.canRedo());
    try std.testing.expectEqual(@as(?i32, 12), try h.redo());
    try std.testing.expect(!h.canRedo());

    // Jump back to checkpoint and push a new edit (truncating redo branch).
    try std.testing.expectEqual(@as(?i32, 3), try h.jumpToCheckpoint(cp));
    _ = try h.push(99, "branch", ms(2000), null);
    try std.testing.expect(!h.canRedo());
    try std.testing.expectEqual(@as(usize, 3), h.depth());
    try std.testing.expectEqual(@as(i32, 99), try h.valueCell().peek(&g));
}

test "history knows when it is back at the saved point" {
    var g = graph_mod.Graph.init(std.testing.allocator);
    defer g.deinit();
    var h = try History(i32).init(&g, 0, .{});
    defer h.deinit();
    try std.testing.expect(!h.isDirty());
    _ = try h.push(1, "a", .fromNs(0), null);
    try std.testing.expect(h.isDirty());
    h.markSaved();
    try std.testing.expect(!h.isDirty());
    _ = try h.undo();
    try std.testing.expect(h.isDirty());
    _ = try h.redo();
    try std.testing.expect(!h.isDirty());
    _ = try h.push(2, "b", .fromNs(0), null);
    _ = try h.undo();
    try std.testing.expect(!h.isDirty());
}
