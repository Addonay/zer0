//! Diagnostics, counters, and bounded event tracing for the reactive runtime.
const std = @import("std");
const ids = @import("ids.zig");

pub const Stats = struct {
    cell_writes: u64 = 0,
    noop_writes: u64 = 0,
    memo_evals: u64 = 0,
    memo_skipped: u64 = 0,
    memo_unchanged: u64 = 0,
    diamond_dedups: u64 = 0,
    cycles_detected: u64 = 0,
    edges_added: u64 = 0,
    edges_removed: u64 = 0,
    eq_calls: u64 = 0,
    equality_ns: u64 = 0,
    effect_runs: u64 = 0,
    effect_cleanups: u64 = 0,
    retries: u64 = 0,
    tx_commits: u64 = 0,
    tx_rollbacks: u64 = 0,
    stale_deliveries: u64 = 0,
    stale_actions: u64 = 0,
    peak_live_nodes: usize = 0,
    peak_edges: usize = 0,

    pub fn reset(self: *Stats) void {
        self.* = .{};
    }

    pub fn observeNodes(self: *Stats, count: usize) void {
        if (count > self.peak_live_nodes) self.peak_live_nodes = count;
    }

    pub fn observeEdges(self: *Stats, count: usize) void {
        if (count > self.peak_edges) self.peak_edges = count;
    }
};

pub const TraceKind = enum(u8) {
    tx_commit,
    tx_rollback,
    cell_changed,
    memo_eval,
    memo_clean_skip,
    memo_unchanged,
    effect_run,
    effect_cleanup,
    scope_dispose,
    cycle_detected,
    stale_drop,
};

pub const TraceEvent = struct {
    kind: TraceKind,
    revision: u64,
    node: ids.NodeId,
    aux: u64 = 0,
};

/// Fixed-capacity ring buffer capturing recent reactive events without allocation.
pub fn TraceRing(comptime capacity: usize) type {
    return struct {
        events: [capacity]TraceEvent = undefined,
        head: usize = 0,
        len: usize = 0,
        enabled: bool = false,

        const Self = @This();

        pub fn record(self: *Self, event: TraceEvent) void {
            if (!self.enabled or capacity == 0) return;
            const pos = (self.head + self.len) % capacity;
            if (self.len == capacity) {
                self.head = (self.head + 1) % capacity;
            } else {
                self.len += 1;
            }
            self.events[pos] = event;
        }

        pub fn clear(self: *Self) void {
            self.head = 0;
            self.len = 0;
        }

        pub fn at(self: *const Self, index: usize) TraceEvent {
            std.debug.assert(index < self.len);
            return self.events[(self.head + index) % capacity];
        }

        pub fn countOf(self: *const Self, kind: TraceKind) usize {
            var total: usize = 0;
            for (0..self.len) |i| {
                if (self.at(i).kind == kind) total += 1;
            }
            return total;
        }
    };
}

test "trace ring wraps and counts event kinds" {
    var ring = TraceRing(3){ .enabled = true };
    ring.record(.{ .kind = .cell_changed, .revision = 1, .node = ids.NodeId.init(0, 1) });
    ring.record(.{ .kind = .memo_eval, .revision = 1, .node = ids.NodeId.init(1, 1) });
    ring.record(.{ .kind = .memo_clean_skip, .revision = 1, .node = ids.NodeId.init(2, 1) });
    ring.record(.{ .kind = .memo_eval, .revision = 2, .node = ids.NodeId.init(3, 1) });

    try std.testing.expectEqual(@as(usize, 3), ring.len);
    try std.testing.expectEqual(TraceKind.memo_eval, ring.at(0).kind);
    try std.testing.expectEqual(@as(usize, 2), ring.countOf(.memo_eval));
    try std.testing.expectEqual(@as(usize, 0), ring.countOf(.cell_changed));
}
