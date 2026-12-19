//! Typed `Cell(T)` and read-only `Read(T)` handles over reactive graph slots.
//! A `Read(T)` exposes no mutation method, enforcing spec/39-authoring.md.
const std = @import("std");
const ids = @import("ids.zig");
const equality = @import("equality.zig");
const graph_mod = @import("graph.zig");
const reads_mod = @import("reads.zig");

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

/// Mutable model source cell. Direct writes occur only through a `Tx`.
pub fn Cell(comptime T: type) type {
    return struct {
        pub const ValueType = T;

        id: ids.CellId,

        const Self = @This();

        pub fn create(graph: *graph_mod.Graph, initial: T) !Self {
            return createWithPolicy(graph, initial, equality.defaultPolicy(T));
        }

        pub fn createFinite(graph: *graph_mod.Graph, initial: T) !Self {
            return createWithPolicy(graph, initial, equality.finitePolicy(T));
        }

        pub fn createWithPolicy(
            graph: *graph_mod.Graph,
            initial: T,
            policy: equality.ErasedPolicy,
        ) !Self {
            return .{ .id = try graph.createCell(T, initial, policy) };
        }

        pub fn readOnly(self: Self) Read(T) {
            return Read(T).fromCell(self.id);
        }

        pub fn nodeId(self: Self) ids.NodeId {
            return ids.toNodeId(self.id);
        }

        pub fn readWith(self: Self, r: *reads_mod.Reads) anyerror!T {
            return r.getCell(T, self.id);
        }

        /// Untracked snapshot read.
        pub fn peek(self: Self, graph: *graph_mod.Graph) anyerror!T {
            try graph.ensureCanRead();
            const rec = graph.resolveNodeConst(self.nodeId()) orelse return error.StaleHandle;
            if (rec.kind != .cell or !rec.has_value) return error.StaleHandle;
            return (rec.value.asConstPtr(T) orelse return error.TypeMismatch).*;
        }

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
