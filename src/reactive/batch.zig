//! Coalescing batch helper for applying multiple cell updates inside one
//! commit wave and flushing derived bindings/effects at the end.
const std = @import("std");
const graph_mod = @import("graph.zig");
const tx_mod = @import("tx.zig");

pub const BatchSummary = struct {
    commit: tx_mod.Tx.CommitResult,
    bindings_flushed: usize,
    effects_flushed: usize,
};

/// Execute `body` inside a single transaction, then flush dirty bindings and
/// post-commit effects so downstream consumers observe one atomic revision.
pub fn runBatch(
    graph: *graph_mod.Graph,
    ctx: anytype,
    comptime body: fn (*tx_mod.Tx, @TypeOf(ctx)) anyerror!void,
) !BatchSummary {
    const commit_result = try tx_mod.transact(graph, ctx, body);
    // Inside an app hook the writes joined its transaction and publish later.
    if (commit_result.changed_cells == 0 or (graph.ambient != null and graph.phase == .transaction)) {
        return .{
            .commit = commit_result,
            .bindings_flushed = 0,
            .effects_flushed = 0,
        };
    }
    const bindings_flushed = try graph.flushBindings();
    const effects_flushed = try graph.flushEffects();
    return .{
        .commit = commit_result,
        .bindings_flushed = bindings_flushed,
        .effects_flushed = effects_flushed,
    };
}

/// Set a single cell and flush bindings/effects immediately.
pub fn setAndFlush(
    graph: *graph_mod.Graph,
    cell: anytype,
    value: @TypeOf(cell).ValueType,
) !BatchSummary {
    const Ctx = struct {
        target: @TypeOf(cell),
        val: @TypeOf(cell).ValueType,
        fn apply(tx: *tx_mod.Tx, c: @This()) anyerror!void {
            try tx.set(c.target, c.val);
        }
    };
    return runBatch(graph, Ctx{ .target = cell, .val = value }, Ctx.apply);
}

test "batch commits multiple writes in one revision" {
    const cell_mod = @import("cell.zig");
    var g = graph_mod.Graph.init(std.testing.allocator);
    defer g.deinit();

    const a = try cell_mod.Cell(i64).create(&g, 1);
    const b = try cell_mod.Cell(i64).create(&g, 2);
    const Pair = struct {
        a: cell_mod.Cell(i64),
        b: cell_mod.Cell(i64),
        fn update(tx: *tx_mod.Tx, p: @This()) anyerror!void {
            try tx.set(p.a, 10);
            try tx.set(p.b, 20);
        }
    };
    const res = try runBatch(&g, Pair{ .a = a, .b = b }, Pair.update);
    try std.testing.expectEqual(@as(usize, 2), res.commit.changed_cells);
    try std.testing.expectEqual(@as(i64, 10), try a.peek(&g));
    try std.testing.expectEqual(@as(i64, 20), try b.peek(&g));
}
