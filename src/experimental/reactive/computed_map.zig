//! Dynamic keyed map of cached derived `Memo(V)` nodes with automatic disposal
//! when keys leave the active set (useful for dynamic lists and inspectors).
const std = @import("std");
const ids = @import("../../reactive/ids.zig");
const graph_mod = @import("../../reactive/graph.zig");
const reads_mod = @import("../../reactive/reads.zig");
const memo_mod = @import("../../reactive/memo.zig");

pub fn ComputedMap(comptime K: type, comptime V: type) type {
    return struct {
        graph: *graph_mod.Graph,
        entries: std.AutoHashMap(K, memo_mod.Memo(V)),

        const Self = @This();

        pub fn init(graph: *graph_mod.Graph) Self {
            return .{
                .graph = graph,
                .entries = std.AutoHashMap(K, memo_mod.Memo(V)).init(graph.allocator),
            };
        }

        pub fn deinit(self: *Self) void {
            var it = self.entries.valueIterator();
            while (it.next()) |memo| {
                self.graph.disposeNode(memo.nodeId());
            }
            self.entries.deinit();
            self.* = undefined;
        }

        pub fn count(self: *const Self) usize {
            return self.entries.count();
        }

        pub fn getOrCreate(
            self: *Self,
            key: K,
            ctx: anytype,
            comptime compute_fn: fn (*reads_mod.Reads, @TypeOf(ctx)) anyerror!V,
        ) !memo_mod.Memo(V) {
            if (self.entries.get(key)) |existing| return existing;
            const m = try memo_mod.Memo(V).create(self.graph, ctx, compute_fn);
            errdefer self.graph.disposeNode(m.nodeId());
            try self.entries.put(key, m);
            return m;
        }

        pub fn remove(self: *Self, key: K) bool {
            const removed = self.entries.fetchRemove(key) orelse return false;
            self.graph.disposeNode(removed.value.nodeId());
            return true;
        }

        /// Dispose every entry whose key does not appear in `active_keys`.
        pub fn retainOnly(self: *Self, active_keys: []const K) !usize {
            var dead: std.ArrayList(K) = .empty;
            defer dead.deinit(self.graph.allocator);

            var it = self.entries.keyIterator();
            while (it.next()) |key_ptr| {
                var keep = false;
                for (active_keys) |k| {
                    if (std.meta.eql(key_ptr.*, k)) {
                        keep = true;
                        break;
                    }
                }
                if (!keep) try dead.append(self.graph.allocator, key_ptr.*);
            }
            for (dead.items) |k| {
                _ = self.remove(k);
            }
            return dead.items.len;
        }

        pub fn nodeIdOf(self: *const Self, key: K) ?ids.NodeId {
            const m = self.entries.get(key) orelse return null;
            return m.nodeId();
        }
    };
}

test "computed map caches per key and disposes removed entries" {
    const cell_mod = @import("../../reactive/cell.zig");
    var g = graph_mod.Graph.init(std.testing.allocator);
    defer g.deinit();

    var map = ComputedMap(u32, i64).init(&g);
    defer map.deinit();

    const base = try cell_mod.Cell(i64).create(&g, 10);
    const Ctx = struct {
        b: cell_mod.Cell(i64),
        k: i64,
        fn calc(r: *reads_mod.Reads, c: @This()) anyerror!i64 {
            return (try r.get(c.b)) + c.k;
        }
    };
    const m1 = try map.getOrCreate(1, Ctx{ .b = base, .k = 1 }, Ctx.calc);
    const m2 = try map.getOrCreate(2, Ctx{ .b = base, .k = 2 }, Ctx.calc);
    try std.testing.expectEqual(@as(i64, 11), try m1.peek(&g));
    try std.testing.expectEqual(@as(i64, 12), try m2.peek(&g));
    try std.testing.expectEqual(@as(usize, 2), map.count());

    try std.testing.expectEqual(@as(usize, 1), try map.retainOnly(&.{2}));
    try std.testing.expectEqual(@as(usize, 1), map.count());
    try std.testing.expect(!g.isAlive(m1.nodeId()));
    try std.testing.expect(g.isAlive(m2.nodeId()));
    g.verifyInvariants();
}
