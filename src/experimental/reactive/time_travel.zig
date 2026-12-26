//! Commit-level time-travel log recording reversible snapshots of typed state
//! changes with forward/backward scrubbing and diff reporting for devtools.
const std = @import("std");
const core = @import("../../core/root.zig");
const ids = @import("../../reactive/ids.zig");
const graph_mod = @import("../../reactive/graph.zig");
const cell_mod = @import("../../reactive/cell.zig");
const tx_mod = @import("../../reactive/tx.zig");

pub fn TimeTravelEntry(comptime T: type) type {
    return struct {
        index: u64,
        revision: u64,
        label: []const u8,
        timestamp: core.time.Instant,
        before: T,
        after: T,
    };
}

/// Bounded commit log enabling deterministic step-back, step-forward, and
/// arbitrary revision scrubbing over a target `Cell(T)`.
pub fn CommitLog(comptime T: type) type {
    return struct {
        graph: *graph_mod.Graph,
        target: cell_mod.Cell(T),
        entries: std.ArrayList(TimeTravelEntry(T)) = .empty,
        cursor: ?usize = null,
        max_entries: usize,
        next_index: u64 = 1,

        const Self = @This();

        pub fn init(graph: *graph_mod.Graph, target: cell_mod.Cell(T), max_entries: usize) Self {
            std.debug.assert(max_entries > 0);
            return .{
                .graph = graph,
                .target = target,
                .max_entries = max_entries,
            };
        }

        pub fn deinit(self: *Self) void {
            self.entries.deinit(self.graph.allocator);
            self.* = undefined;
        }

        pub fn len(self: *const Self) usize {
            return self.entries.items.len;
        }

        /// Apply `next` to `target` in a transaction and append a reversible entry.
        pub fn commit(self: *Self, next: T, label: []const u8, now: core.time.Instant) !bool {
            const before = try self.target.peek(self.graph);
            var tx = try tx_mod.Tx.begin(self.graph);
            defer tx.deinit();
            try tx.set(self.target, next);
            const result = try tx.commit();
            if (result.changed_cells == 0) return false;

            if (self.cursor) |c| {
                if (c + 1 < self.entries.items.len) {
                    self.entries.shrinkRetainingCapacity(c + 1);
                }
            }
            if (self.entries.items.len >= self.max_entries) {
                _ = self.entries.orderedRemove(0);
            }
            try self.entries.append(self.graph.allocator, .{
                .index = self.next_index,
                .revision = result.revision,
                .label = label,
                .timestamp = now,
                .before = before,
                .after = next,
            });
            self.next_index += 1;
            self.cursor = self.entries.items.len - 1;
            return true;
        }

        /// Step one commit backward, restoring `entry.before` into `target`.
        pub fn stepBack(self: *Self) !?TimeTravelEntry(T) {
            const c = self.cursor orelse return null;
            const entry = self.entries.items[c];
            var tx = try tx_mod.Tx.begin(self.graph);
            defer tx.deinit();
            try tx.set(self.target, entry.before);
            _ = try tx.commit();
            self.cursor = if (c == 0) null else c - 1;
            return entry;
        }

        /// Step one commit forward, re-applying `entry.after` into `target`.
        pub fn stepForward(self: *Self) !?TimeTravelEntry(T) {
            const next_idx: usize = if (self.cursor) |c| c + 1 else 0;
            if (next_idx >= self.entries.items.len) return null;
            const entry = self.entries.items[next_idx];
            var tx = try tx_mod.Tx.begin(self.graph);
            defer tx.deinit();
            try tx.set(self.target, entry.after);
            _ = try tx.commit();
            self.cursor = next_idx;
            return entry;
        }

        /// Scrub directly to entry `position` (0..len-1).
        pub fn scrubTo(self: *Self, position: usize) !?T {
            if (position >= self.entries.items.len) return null;
            const target_val = self.entries.items[position].after;
            var tx = try tx_mod.Tx.begin(self.graph);
            defer tx.deinit();
            try tx.set(self.target, target_val);
            _ = try tx.commit();
            self.cursor = position;
            return target_val;
        }

        /// Reference helper checking target node liveness.
        pub fn isTargetAlive(self: *const Self) bool {
            return self.graph.isAlive(ids.toNodeId(self.target.id));
        }
    };
}

test "commit log steps backward, forward, and scrubs across revisions" {
    var g = graph_mod.Graph.init(std.testing.allocator);
    defer g.deinit();

    const counter = try cell_mod.Cell(i32).create(&g, 0);
    var log = CommitLog(i32).init(&g, counter, 16);
    defer log.deinit();

    try std.testing.expect(try log.commit(1, "inc", core.time.Instant.fromNs(1)));
    try std.testing.expect(try log.commit(5, "add4", core.time.Instant.fromNs(2)));
    try std.testing.expect(try log.commit(10, "double", core.time.Instant.fromNs(3)));
    try std.testing.expectEqual(@as(usize, 3), log.len());
    try std.testing.expect(log.isTargetAlive());

    const b1 = (try log.stepBack()).?;
    try std.testing.expectEqualStrings("double", b1.label);
    try std.testing.expectEqual(@as(i32, 5), try counter.peek(&g));

    try std.testing.expectEqual(@as(?i32, 1), try log.scrubTo(0));
    try std.testing.expectEqual(@as(i32, 1), try counter.peek(&g));

    const f1 = (try log.stepForward()).?;
    try std.testing.expectEqualStrings("add4", f1.label);
    try std.testing.expectEqual(@as(i32, 5), try counter.peek(&g));
}
