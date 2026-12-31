//! Typed `Cell(T)` and read-only `Read(T)` handles over reactive graph slots.
//! A `Read(T)` exposes no mutation method, enforcing spec/39-authoring.md.
const std = @import("std");
const ids = @import("ids.zig");
const equality = @import("equality.zig");
const graph_mod = @import("graph.zig");
const reads_mod = @import("reads.zig");
const batch = @import("batch.zig");
const tx_mod = @import("tx.zig");

/// Read-only view handle that can reference either a `Cell(T)` or a `Memo(T)`.
pub fn Read(comptime T: type) type {
    return struct {
        pub const ValueType = T;

        node: ids.NodeId,
        kind: enum(u8) { cell, memo, external },

        const Self = @This();

        pub fn fromCell(id: ids.CellId) Self {
            return .{ .node = ids.toNodeId(id), .kind = .cell };
        }

        pub fn fromMemo(id: ids.MemoId) Self {
            return .{ .node = ids.toNodeId(id), .kind = .memo };
        }

        pub fn fromExternal(id: ids.ExternalId) Self {
            return .{ .node = ids.toNodeId(id), .kind = .external };
        }

        /// Tracked read via `Reads`.
        pub fn readWith(self: Self, r: *reads_mod.Reads) anyerror!T {
            return switch (self.kind) {
                .cell => r.getCell(T, ids.castNodeId(ids.CellId, self.node)),
                .memo => r.getMemo(T, ids.castNodeId(ids.MemoId, self.node)),
                .external => r.getExternal(T, ids.castNodeId(ids.ExternalId, self.node)),
            };
        }

        /// Untracked snapshot read from `graph`.
        pub fn peek(self: Self, graph: *graph_mod.Graph) anyerror!T {
            return switch (self.kind) {
                .cell => {
                    try graph.ensureCanRead();
                    if (ambientTx(graph)) |tx| return tx.get(Cell(T){ .id = ids.castNodeId(ids.CellId, self.node), .graph = graph });
                    const rec = graph.resolveNodeConst(self.node) orelse return error.StaleHandle;
                    if (rec.kind != .cell or !rec.has_value) return error.StaleHandle;
                    return (rec.value.asConstPtr(T) orelse return error.TypeMismatch).*;
                },
                .memo => {
                    try graph.ensureCurrent(self.node);
                    const rec = graph.resolveNodeConst(self.node) orelse return error.StaleHandle;
                    if (rec.kind != .memo or !rec.has_value) return error.StaleHandle;
                    return (rec.value.asConstPtr(T) orelse return error.TypeMismatch).*;
                },
                .external => {
                    try graph.ensureCanRead();
                    const rec = graph.resolveNodeConst(self.node) orelse return error.StaleHandle;
                    if (rec.kind != .external or !rec.has_value) return error.StaleHandle;
                    return (rec.value.asConstPtr(T) orelse return error.TypeMismatch).*;
                },
            };
        }
    };
}

/// The app hook's transaction, while one is open and writable.
fn ambientTx(graph: *graph_mod.Graph) ?*tx_mod.Tx {
    const tx = graph.ambient orelse return null;
    if (graph.phase != .transaction or tx.committed or tx.rolled_back) return null;
    return tx;
}

/// Mutable model source cell: `get` and `set` for one value, `Tx` to change
/// several cells as one update. The graph must outlive the cell.
pub fn Cell(comptime T: type) type {
    return struct {
        pub const ValueType = T;

        id: ids.CellId,
        graph: *graph_mod.Graph,

        const Self = @This();

        /// A new cell in `graph`, which owns the value. It lives until its
        /// owner goes, or as long as the graph.
        pub fn create(graph: *graph_mod.Graph, initial: T) !Self {
            return createWithPolicy(graph, initial, equality.defaultPolicy(T));
        }

        /// As `create`, for floats that must never be NaN or infinite.
        pub fn createFinite(graph: *graph_mod.Graph, initial: T) !Self {
            return createWithPolicy(graph, initial, equality.finitePolicy(T));
        }

        /// As `create`, with a rule of your own for when two values are
        /// equal.
        pub fn createWithPolicy(
            graph: *graph_mod.Graph,
            initial: T,
            policy: equality.ErasedPolicy,
        ) !Self {
            return .{ .id = try graph.createCell(T, initial, policy), .graph = graph };
        }

        /// A handle that can read the cell but not set it.
        pub fn readOnly(self: Self) Read(T) {
            return Read(T).fromCell(self.id);
        }

        /// The cell's place in the graph.
        pub fn nodeId(self: Self) ids.NodeId {
            return ids.toNodeId(self.id);
        }

        /// Read inside a memo or effect, which then follows the cell.
        /// `Reads.get` does the same.
        pub fn readWith(self: Self, r: *reads_mod.Reads) anyerror!T {
            return r.getCell(T, self.id);
        }

        /// Current value, without subscribing. Inside `view` use `v.read`, and
        /// inside a memo use `Reads.get`, or changes will not be noticed.
        pub fn get(self: Self) anyerror!T {
            return self.peek(self.graph);
        }

        /// Write a value and update everything bound to it. Equal values are
        /// ignored. Inside `onAction` and the other app hooks the write joins
        /// the hook's transaction and publishes when the hook returns.
        pub fn set(self: Self, value: T) !void {
            if (ambientTx(self.graph)) |tx| return tx.set(self, value);
            _ = try batch.setAndFlush(self.graph, self, value);
        }

        /// Untracked read against an explicit graph. Inside an app hook it
        /// sees the hook's own writes.
        pub fn peek(self: Self, graph: *graph_mod.Graph) anyerror!T {
            try graph.ensureCanRead();
            if (ambientTx(graph)) |tx| return tx.get(self);
            const rec = graph.resolveNodeConst(self.nodeId()) orelse return error.StaleHandle;
            if (rec.kind != .cell or !rec.has_value) return error.StaleHandle;
            return (rec.value.asConstPtr(T) orelse return error.TypeMismatch).*;
        }

        /// Goes up each time the value changes. Null when the cell is gone.
        pub fn revision(self: Self, graph: *const graph_mod.Graph) ?u64 {
            const rec = graph.resolveNodeConst(self.nodeId()) orelse return null;
            return rec.value_rev;
        }
    };
}

test "cell creates, peeks, checks finite policy, and converts to Read" {
    var g = graph_mod.Graph.init(std.testing.allocator);
    defer g.deinit();

    const count = try Cell(i64).create(&g, 42);
    try std.testing.expectEqual(@as(i64, 42), try count.peek(&g));
    try std.testing.expectEqual(@as(?u64, 1), count.revision(&g));

    const ro = count.readOnly();
    try std.testing.expectEqual(@as(i64, 42), try ro.peek(&g));

    try std.testing.expectError(
        error.NonFiniteValue,
        Cell(f32).createFinite(&g, std.math.nan(f32)),
    );
}
