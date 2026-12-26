//! Reactive keyed collections: `MapCell(K, V)` and `SetCell(K)` emitting
//! granular edit deltas and supporting per-key watch cells so updating one key
//! never invalidates observers subscribed to unrelated keys.
const std = @import("std");
const equality = @import("../../reactive/equality.zig");
const graph_mod = @import("../../reactive/graph.zig");
const cell_mod = @import("../../reactive/cell.zig");
const tx_mod = @import("../../reactive/tx.zig");

pub const MapEditKind = enum {
    insert,
    update,
    remove,
    clear,
};

pub fn MapEdit(comptime K: type) type {
    return struct {
        kind: MapEditKind,
        key: ?K = null,
        revision: u64 = 0,
    };
}

/// Reactive map with granular per-key watch cells and revisioned edit log.
pub fn MapCell(comptime K: type, comptime V: type) type {
    return struct {
        graph: *graph_mod.Graph,
        map: std.AutoHashMap(K, V),
        watchers: std.AutoHashMap(K, cell_mod.Cell(?V)),
        edits: std.ArrayList(MapEdit(K)) = .empty,
        rev_cell: cell_mod.Cell(u64),
        count_cell: cell_mod.Cell(usize),
        map_rev: u64 = 1,

        const Self = @This();

        pub fn init(graph: *graph_mod.Graph) !Self {
            return .{
                .graph = graph,
                .map = std.AutoHashMap(K, V).init(graph.allocator),
                .watchers = std.AutoHashMap(K, cell_mod.Cell(?V)).init(graph.allocator),
                .rev_cell = try cell_mod.Cell(u64).create(graph, 1),
                .count_cell = try cell_mod.Cell(usize).create(graph, 0),
            };
        }

        pub fn deinit(self: *Self) void {
            var it = self.watchers.valueIterator();
            while (it.next()) |watch_cell| {
                self.graph.disposeNode(watch_cell.nodeId());
            }
            self.watchers.deinit();
            self.map.deinit();
            self.edits.deinit(self.graph.allocator);
            self.graph.disposeNode(self.rev_cell.nodeId());
            self.graph.disposeNode(self.count_cell.nodeId());
            self.* = undefined;
        }

        pub fn count(self: *const Self) usize {
            return self.map.count();
        }

        pub fn contains(self: *const Self, key: K) bool {
            return self.map.contains(key);
        }

        pub fn get(self: *const Self, key: K) ?V {
            return self.map.get(key);
        }

        pub fn revisionCell(self: *const Self) cell_mod.Read(u64) {
            return self.rev_cell.readOnly();
        }

        pub fn countCell(self: *const Self) cell_mod.Read(usize) {
            return self.count_cell.readOnly();
        }

        pub fn pendingEdits(self: *const Self) []const MapEdit(K) {
            return self.edits.items;
        }

        pub fn clearEdits(self: *Self) void {
            self.edits.clearRetainingCapacity();
        }

        /// Obtain a fine-grained `Read(?V)` cell tracking only `key`.
        pub fn watchKey(self: *Self, key: K) !cell_mod.Read(?V) {
            if (self.watchers.get(key)) |existing| return existing.readOnly();
            const c = try cell_mod.Cell(?V).create(self.graph, self.map.get(key));
            errdefer self.graph.disposeNode(c.nodeId());
            try self.watchers.put(key, c);
            return c.readOnly();
        }

        /// Insert or replace `key` atomically. Suppresses updates when equal.
        pub fn put(self: *Self, key: K, value: V) !bool {
            const gop = try self.map.getOrPut(key);
            var kind: MapEditKind = .insert;
            if (gop.found_existing) {
                if (equality.valueEql(V, gop.value_ptr.*, value)) return false;
                kind = .update;
            }
            gop.value_ptr.* = value;
            self.map_rev +%= 1;
            if (self.map_rev == 0) self.map_rev = 1;
            try self.edits.append(self.graph.allocator, .{ .kind = kind, .key = key, .revision = self.map_rev });

            var tx = try tx_mod.Tx.begin(self.graph);
            defer tx.deinit();
            try tx.set(self.rev_cell, self.map_rev);
            try tx.set(self.count_cell, self.map.count());
            if (self.watchers.get(key)) |watch_cell| {
                try tx.set(watch_cell, value);
            }
            _ = try tx.commit();
            return true;
        }

        pub fn remove(self: *Self, key: K) !?V {
            const removed = self.map.fetchRemove(key) orelse return null;
            self.map_rev +%= 1;
            if (self.map_rev == 0) self.map_rev = 1;
            try self.edits.append(self.graph.allocator, .{ .kind = .remove, .key = key, .revision = self.map_rev });

            var tx = try tx_mod.Tx.begin(self.graph);
            defer tx.deinit();
            try tx.set(self.rev_cell, self.map_rev);
            try tx.set(self.count_cell, self.map.count());
            if (self.watchers.get(key)) |watch_cell| {
                try tx.set(watch_cell, null);
            }
            _ = try tx.commit();
            return removed.value;
        }

        pub fn clear(self: *Self) !void {
            if (self.map.count() == 0) return;
            self.map.clearRetainingCapacity();
            self.map_rev +%= 1;
            if (self.map_rev == 0) self.map_rev = 1;
            try self.edits.append(self.graph.allocator, .{ .kind = .clear, .revision = self.map_rev });

            var tx = try tx_mod.Tx.begin(self.graph);
            defer tx.deinit();
            try tx.set(self.rev_cell, self.map_rev);
            try tx.set(self.count_cell, 0);
            var it = self.watchers.valueIterator();
            while (it.next()) |watch_cell| {
                try tx.set(watch_cell.*, null);
            }
            _ = try tx.commit();
        }
    };
}

/// Reactive unique set built over `MapCell(K, void)`.
pub fn SetCell(comptime K: type) type {
    return struct {
        inner: MapCell(K, bool),

        const Self = @This();

        pub fn init(graph: *graph_mod.Graph) !Self {
            return .{ .inner = try MapCell(K, bool).init(graph) };
        }

        pub fn deinit(self: *Self) void {
            self.inner.deinit();
            self.* = undefined;
        }

        pub fn add(self: *Self, key: K) !bool {
            return self.inner.put(key, true);
        }

        pub fn remove(self: *Self, key: K) !bool {
            return (try self.inner.remove(key)) != null;
        }

        pub fn contains(self: *const Self, key: K) bool {
            return self.inner.contains(key);
        }

        pub fn count(self: *const Self) usize {
            return self.inner.count();
        }

        pub fn clear(self: *Self) !void {
            return self.inner.clear();
        }

        pub fn countCell(self: *const Self) cell_mod.Read(usize) {
            return self.inner.countCell();
        }

        pub fn watchMember(self: *Self, key: K) !cell_mod.Read(?bool) {
            return self.inner.watchKey(key);
        }
    };
}

test "map cell isolates per-key watchers and suppresses equal updates" {
    const reads_mod = @import("../../reactive/reads.zig");
    var g = graph_mod.Graph.init(std.testing.allocator);
    defer g.deinit();

    var map = try MapCell(u32, i32).init(&g);
    defer map.deinit();

    const w1 = try map.watchKey(1);
    const w2 = try map.watchKey(2);

    var w1_runs: usize = 0;
    const Obs = struct {
        src: cell_mod.Read(?i32),
        runs: *usize,
        fn run(r: *reads_mod.Reads, s: @This()) anyerror!?graph_mod.CleanupFn {
            _ = try r.get(s.src);
            s.runs.* += 1;
            return null;
        }
    };
    const fx = try g.createEffect(
        try g.allocator.create(Obs),
        struct {
            fn destroy(a: std.mem.Allocator, p: *anyopaque) void {
                a.destroy(@as(*Obs, @ptrCast(@alignCast(p))));
            }
        }.destroy,
        struct {
            fn call(gr: *graph_mod.Graph, _: @import("../../reactive/ids.zig").NodeId, raw: ?*anyopaque, c: *graph_mod.ReadCollector) anyerror!?graph_mod.CleanupFn {
                const o: *Obs = @ptrCast(@alignCast(raw.?));
                var r = reads_mod.Reads.init(gr, c);
                return Obs.run(&r, o.*);
            }
        }.call,
    );
    const rec = g.resolveNode(@import("../../reactive/ids.zig").toNodeId(fx)).?;
    @as(*Obs, @ptrCast(@alignCast(rec.ctx.?))).* = .{ .src = w1, .runs = &w1_runs };
    _ = try g.runEffectIfNeeded(@import("../../reactive/ids.zig").toNodeId(fx));
    try std.testing.expectEqual(@as(usize, 1), w1_runs);

    // Updating key 2 must NOT wake key 1's watcher!
    try std.testing.expect(try map.put(2, 200));
    _ = try g.flushEffects();
    try std.testing.expectEqual(@as(usize, 1), w1_runs);
    try std.testing.expectEqual(@as(?i32, 200), try w2.peek(&g));

    // Equal write is suppressed.
    try std.testing.expect(!(try map.put(2, 200)));

    // Updating key 1 wakes key 1's watcher.
    try std.testing.expect(try map.put(1, 100));
    _ = try g.flushEffects();
    try std.testing.expectEqual(@as(usize, 2), w1_runs);

    // Removing key 1 pushes null to its watcher.
    try std.testing.expectEqual(@as(?i32, 100), try map.remove(1));
    try std.testing.expectEqual(@as(?i32, null), try w1.peek(&g));
}

test "set cell tracks unique membership and count" {
    var g = graph_mod.Graph.init(std.testing.allocator);
    defer g.deinit();

    var set = try SetCell(u32).init(&g);
    defer set.deinit();
    try std.testing.expect(try set.add(10));
    try std.testing.expect(!(try set.add(10)));
    try std.testing.expect(set.contains(10));
    try std.testing.expectEqual(@as(usize, 1), set.count());
    try std.testing.expect(try set.remove(10));
    try std.testing.expectEqual(@as(usize, 0), set.count());
}
