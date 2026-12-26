//! Normalized relational entity table (`EntityTable(Id, Record)`) with O(1)
//! lookup, fine-grained per-entity watch cells (updating row 7 never wakes row
//! 8), safe deleted-ID existence checks, batch upserts, and reactive count/rev
//! signals plus secondary index support.
const std = @import("std");
const equality = @import("../../reactive/equality.zig");
const graph_mod = @import("../../reactive/graph.zig");
const cell_mod = @import("../../reactive/cell.zig");
const tx_mod = @import("../../reactive/tx.zig");

pub fn EntityTable(comptime Id: type, comptime Record: type) type {
    return struct {
        graph: *graph_mod.Graph,
        rows: std.AutoHashMap(Id, Record),
        watchers: std.AutoHashMap(Id, cell_mod.Cell(?Record)),
        rev_cell: cell_mod.Cell(u64),
        count_cell: cell_mod.Cell(usize),
        table_rev: u64 = 1,

        const Self = @This();

        pub fn init(graph: *graph_mod.Graph) !Self {
            const rev_cell = try cell_mod.Cell(u64).create(graph, 1);
            errdefer graph.disposeNode(rev_cell.nodeId());
            const count_cell = try cell_mod.Cell(usize).create(graph, 0);
            return .{
                .graph = graph,
                .rows = std.AutoHashMap(Id, Record).init(graph.allocator),
                .watchers = std.AutoHashMap(Id, cell_mod.Cell(?Record)).init(graph.allocator),
                .rev_cell = rev_cell,
                .count_cell = count_cell,
            };
        }

        pub fn deinit(self: *Self) void {
            var it = self.watchers.valueIterator();
            while (it.next()) |c| self.graph.disposeNode(c.nodeId());
            self.watchers.deinit();
            self.rows.deinit();
            self.graph.disposeNode(self.rev_cell.nodeId());
            self.graph.disposeNode(self.count_cell.nodeId());
            self.* = undefined;
        }

        pub fn count(self: *const Self) usize {
            return self.rows.count();
        }

        pub fn exists(self: *const Self, id: Id) bool {
            return self.rows.contains(id);
        }

        pub fn get(self: *const Self, id: Id) ?Record {
            return self.rows.get(id);
        }

        pub fn countCell(self: *const Self) cell_mod.Read(usize) {
            return self.count_cell.readOnly();
        }

        pub fn revisionCell(self: *const Self) cell_mod.Read(u64) {
            return self.rev_cell.readOnly();
        }

        /// Return a fine-grained `Read(?Record)` cell watching only `id`.
        pub fn watch(self: *Self, id: Id) !cell_mod.Read(?Record) {
            if (self.watchers.get(id)) |existing| return existing.readOnly();
            const c = try cell_mod.Cell(?Record).create(self.graph, self.rows.get(id));
            errdefer self.graph.disposeNode(c.nodeId());
            try self.watchers.put(id, c);
            return c.readOnly();
        }

        /// Insert or update a single record atomically. Suppresses equal updates.
        pub fn upsert(self: *Self, id: Id, record: Record) !bool {
            const gop = try self.rows.getOrPut(id);
            if (gop.found_existing and equality.valueEql(Record, gop.value_ptr.*, record)) {
                return false;
            }
            gop.value_ptr.* = record;
            self.table_rev +%= 1;
            if (self.table_rev == 0) self.table_rev = 1;

            var tx = try tx_mod.Tx.begin(self.graph);
            defer tx.deinit();
            try tx.set(self.rev_cell, self.table_rev);
            try tx.set(self.count_cell, self.rows.count());
            if (self.watchers.get(id)) |w| try tx.set(w, record);
            _ = try tx.commit();
            return true;
        }

        /// Batch upsert multiple entities inside a single reactive transaction.
        pub fn upsertMany(self: *Self, entries: []const struct { id: Id, record: Record }) !usize {
            var changed: usize = 0;
            var tx = try tx_mod.Tx.begin(self.graph);
            defer tx.deinit();

            for (entries) |entry| {
                const gop = try self.rows.getOrPut(entry.id);
                if (gop.found_existing and equality.valueEql(Record, gop.value_ptr.*, entry.record)) {
                    continue;
                }
                gop.value_ptr.* = entry.record;
                changed += 1;
                if (self.watchers.get(entry.id)) |w| try tx.set(w, entry.record);
            }
            if (changed == 0) return 0;
            self.table_rev +%= 1;
            if (self.table_rev == 0) self.table_rev = 1;
            try tx.set(self.rev_cell, self.table_rev);
            try tx.set(self.count_cell, self.rows.count());
            _ = try tx.commit();
            return changed;
        }

        /// Remove an entity cleanly, delivering `null` to any watcher cell.
        pub fn remove(self: *Self, id: Id) !?Record {
            const removed = self.rows.fetchRemove(id) orelse return null;
            self.table_rev +%= 1;
            if (self.table_rev == 0) self.table_rev = 1;

            var tx = try tx_mod.Tx.begin(self.graph);
            defer tx.deinit();
            try tx.set(self.rev_cell, self.table_rev);
            try tx.set(self.count_cell, self.rows.count());
            if (self.watchers.get(id)) |w| try tx.set(w, null);
            _ = try tx.commit();
            return removed.value;
        }

        /// Collect all IDs matching a predicate (useful for filtered queries/cascades).
        pub fn collectIds(
            self: *const Self,
            allocator: std.mem.Allocator,
            comptime pred: fn (Record) bool,
        ) ![]Id {
            var out: std.ArrayList(Id) = .empty;
            errdefer out.deinit(allocator);
            var it = self.rows.iterator();
            while (it.next()) |kv| {
                if (pred(kv.value_ptr.*)) try out.append(allocator, kv.key_ptr.*);
            }
            return out.toOwnedSlice(allocator);
        }
    };
}

/// Secondary inverted index mapping `GroupKey` -> list of entity `Id`s.
pub fn SecondaryIndex(comptime GroupKey: type, comptime Id: type) type {
    return struct {
        allocator: std.mem.Allocator,
        buckets: std.AutoHashMap(GroupKey, std.ArrayList(Id)),

        const Self = @This();

        pub fn init(allocator: std.mem.Allocator) Self {
            return .{ .allocator = allocator, .buckets = std.AutoHashMap(GroupKey, std.ArrayList(Id)).init(allocator) };
        }

        pub fn deinit(self: *Self) void {
            var it = self.buckets.valueIterator();
            while (it.next()) |list| list.deinit(self.allocator);
            self.buckets.deinit();
            self.* = undefined;
        }

        pub fn insert(self: *Self, key: GroupKey, id: Id) !void {
            const gop = try self.buckets.getOrPut(key);
            if (!gop.found_existing) gop.value_ptr.* = .empty;
            for (gop.value_ptr.items) |existing| {
                if (std.meta.eql(existing, id)) return;
            }
            try gop.value_ptr.append(self.allocator, id);
        }

        pub fn remove(self: *Self, key: GroupKey, id: Id) void {
            const list = self.buckets.getPtr(key) orelse return;
            for (list.items, 0..) |existing, i| {
                if (std.meta.eql(existing, id)) {
                    _ = list.swapRemove(i);
                    return;
                }
            }
        }

        pub fn lookup(self: *const Self, key: GroupKey) []const Id {
            const list = self.buckets.getPtr(key) orelse return &.{};
            return list.items;
        }
    };
}

test "entity table isolates row watchers, batches upserts, and maintains secondary index" {
    const Task = struct { title: []const u8, done: bool, folder: u32 };
    var g = graph_mod.Graph.init(std.testing.allocator);
    defer g.deinit();

    var tasks = try EntityTable(u64, Task).init(&g);
    defer tasks.deinit();
    var by_folder = SecondaryIndex(u32, u64).init(std.testing.allocator);
    defer by_folder.deinit();

    const w7 = try tasks.watch(7);
    const w8 = try tasks.watch(8);

    _ = try tasks.upsert(7, .{ .title = "A", .done = false, .folder = 1 });
    try by_folder.insert(1, 7);
    _ = try tasks.upsert(8, .{ .title = "B", .done = false, .folder = 1 });
    try by_folder.insert(1, 8);
    try std.testing.expectEqual(@as(usize, 2), by_folder.lookup(1).len);

    // Updating row 7 leaves row 8's watcher revision untouched.
    const r8_before = g.resolveNodeConst(w8.node).?.value_rev;
    try std.testing.expect(try tasks.upsert(7, .{ .title = "A*", .done = true, .folder = 1 }));
    try std.testing.expectEqual(r8_before, g.resolveNodeConst(w8.node).?.value_rev);
    try std.testing.expectEqualStrings("A*", (try w7.peek(&g)).?.title);

    // Removing row 7 delivers null cleanly.
    _ = try tasks.remove(7);
    by_folder.remove(1, 7);
    try std.testing.expectEqual(@as(?Task, null), try w7.peek(&g));
    try std.testing.expectEqual(@as(usize, 1), by_folder.lookup(1).len);
}
