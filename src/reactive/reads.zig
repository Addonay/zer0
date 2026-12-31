//! Read context passed to memos, effects, bindings, and view builders.
//! Deduplicates repeated reads during one evaluation and records producer
//! revisions into a staged read set that commits only on success.
const std = @import("std");
const ids = @import("ids.zig");
const graph_mod = @import("graph.zig");

/// Reads values and remembers which, so that what is computing follows them.
pub const Reads = struct {
    graph: *graph_mod.Graph,
    collector: *graph_mod.ReadCollector,

    pub fn init(graph: *graph_mod.Graph, collector: *graph_mod.ReadCollector) Reads {
        return .{ .graph = graph, .collector = collector };
    }

    /// Tracked read of a typed `Cell(T)` or `Read(T)` handle.
    pub fn getCell(self: *Reads, comptime T: type, cell_id: ids.CellId) anyerror!T {
        try self.graph.ensureCanRead();
        const node_id = ids.toNodeId(cell_id);
        const rec = self.graph.resolveNodeConst(node_id) orelse return error.StaleHandle;
        if (rec.kind != .cell or !rec.has_value) return error.StaleHandle;
        const ptr = rec.value.asConstPtr(T) orelse return error.TypeMismatch;
        try self.collector.record(node_id, rec.value_rev);
        return ptr.*;
    }

    /// Tracked read of a typed `Memo(T)` handle. Evaluates lazily and checks
    /// for cycles before returning the coherent snapshot value.
    pub fn getMemo(self: *Reads, comptime T: type, memo_id: ids.MemoId) anyerror!T {
        const node_id = ids.toNodeId(memo_id);
        try self.graph.ensureCurrent(node_id);
        const rec = self.graph.resolveNodeConst(node_id) orelse return error.StaleHandle;
        if (rec.kind != .memo or !rec.has_value) return error.StaleHandle;
        const ptr = rec.value.asConstPtr(T) orelse return error.TypeMismatch;
        try self.collector.record(node_id, rec.value_rev);
        return ptr.*;
    }

    /// Tracked read of a `Source(T)` (either `Cell(T)` or `Memo(T)`).
    pub fn get(self: *Reads, source: anytype) anyerror!@TypeOf(source).ValueType {
        const S = @TypeOf(source);
        if (@hasDecl(S, "readWith")) {
            return source.readWith(self);
        }
        @compileError("Reads.get expects a Cell(T), Read(T), or Memo(T)");
    }

    /// Untracked snapshot read of a cell (deliberately skips subscription).
    pub fn peekCell(self: *Reads, comptime T: type, cell_id: ids.CellId) anyerror!T {
        try self.graph.ensureCanRead();
        const rec = self.graph.resolveNodeConst(ids.toNodeId(cell_id)) orelse return error.StaleHandle;
        if (rec.kind != .cell or !rec.has_value) return error.StaleHandle;
        const ptr = rec.value.asConstPtr(T) orelse return error.TypeMismatch;
        return ptr.*;
    }

    /// Tracked read of an external store node.
    pub fn getExternal(self: *Reads, comptime T: type, ext_id: ids.ExternalId) anyerror!T {
        try self.graph.ensureCanRead();
        const node_id = ids.toNodeId(ext_id);
        const rec = self.graph.resolveNodeConst(node_id) orelse return error.StaleHandle;
        if (rec.kind != .external or !rec.has_value) return error.StaleHandle;
        const ptr = rec.value.asConstPtr(T) orelse return error.TypeMismatch;
        try self.collector.record(node_id, rec.value_rev);
        return ptr.*;
    }

    /// How many different values were read so far.
    pub fn recordedCount(self: *const Reads) usize {
        return self.collector.items().len;
    }
};

test "read collector deduplicates repeated producer reads" {
    var collector = graph_mod.ReadCollector.init(std.testing.allocator);
    defer collector.deinit();

    const a = ids.NodeId.init(1, 1);
    const b = ids.NodeId.init(2, 1);
    try collector.record(a, 1);
    try collector.record(b, 3);
    try collector.record(a, 2);
    try std.testing.expectEqual(@as(usize, 2), collector.items().len);
    try std.testing.expectEqual(@as(u64, 2), collector.items()[0].observed_rev);

    // Cross the hash-index threshold (16+) and verify deduplication stays exact.
    for (10..35) |slot| {
        const id = ids.NodeId.init(@intCast(slot), 1);
        try collector.record(id, slot);
        try collector.record(id, slot + 1);
    }
    try std.testing.expectEqual(@as(usize, 27), collector.items().len);
    try std.testing.expectEqual(@as(u64, 35), collector.items()[collector.items().len - 1].observed_rev);
}
