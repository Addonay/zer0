//! Debug graph snapshots, invariant reports, and Graphviz DOT export for
//! inspecting dependencies, stale states, and leaked edges.
const std = @import("std");
const ids = @import("ids.zig");
const graph_mod = @import("graph.zig");

pub const HealthReport = struct {
    revision: u64,
    live_nodes: usize,
    live_edges: usize,
    clean_nodes: usize,
    check_nodes: usize,
    dirty_nodes: usize,
    evaluating_nodes: usize,
    pending_effects: usize,
    pending_bindings: usize,
    inline_edge_lists: usize,
    spilled_edge_lists: usize,
};

pub fn inspect(graph: *const graph_mod.Graph) HealthReport {
    var report: HealthReport = .{
        .revision = graph.revision,
        .live_nodes = graph.live_nodes,
        .live_edges = graph.edges.live_count,
        .clean_nodes = 0,
        .check_nodes = 0,
        .dirty_nodes = 0,
        .evaluating_nodes = 0,
        .pending_effects = graph.pending_effects.items.len,
        .pending_bindings = graph.pending_bindings.items.len,
        .inline_edge_lists = 0,
        .spilled_edge_lists = 0,
    };
    for (graph.nodes.items) |rec| {
        if (rec.state == .disposed) continue;
        switch (rec.state) {
            .clean => report.clean_nodes += 1,
            .check => report.check_nodes += 1,
            .dirty => report.dirty_nodes += 1,
            .evaluating => report.evaluating_nodes += 1,
            .disposed => {},
        }
    }
    for (graph.edges.nodes.items) |entry| {
        if (entry.deps.len > 0) {
            if (entry.deps.isInline()) report.inline_edge_lists += 1 else report.spilled_edge_lists += 1;
        }
        if (entry.subs.len > 0) {
            if (entry.subs.isInline()) report.inline_edge_lists += 1 else report.spilled_edge_lists += 1;
        }
    }
    return report;
}

/// Export the live reactive dependency graph as Graphviz DOT text.
pub fn writeDot(graph: *const graph_mod.Graph, allocator: std.mem.Allocator) ![]u8 {
    var buf: std.ArrayList(u8) = .empty;
    errdefer buf.deinit(allocator);

    try buf.appendSlice(allocator, "digraph zer0_reactive {\n");
    for (graph.nodes.items, 0..) |rec, slot| {
        if (rec.state == .disposed) continue;
        const nid = ids.NodeId.init(@intCast(slot), rec.generation);
        const label = graph.getDebugName(nid) orelse @tagName(rec.kind);
        var line: [160]u8 = undefined;
        const formatted = try std.fmt.bufPrint(
            &line,
            "  n{d} [label=\"{s} #{d} ({s} r{d})\"];\n",
            .{ slot, label, slot, @tagName(rec.state), rec.value_rev },
        );
        try buf.appendSlice(allocator, formatted);
    }
    for (graph.edges.edges.items) |edge| {
        if (!edge.alive) continue;
        var line: [128]u8 = undefined;
        const formatted = try std.fmt.bufPrint(
            &line,
            "  n{d} -> n{d} [label=\"r{d}\"];\n",
            .{ edge.dep.slot, edge.sub.slot, edge.observed_rev },
        );
        try buf.appendSlice(allocator, formatted);
    }
    try buf.appendSlice(allocator, "}\n");
    return buf.toOwnedSlice(allocator);
}

test "snapshot inspects counts and exports DOT" {
    const equality = @import("equality.zig");
    var g = graph_mod.Graph.init(std.testing.allocator);
    defer g.deinit();

    const a = try g.createCell(i64, 1, equality.defaultPolicy(i64));
    try g.setDebugName(ids.toNodeId(a), "price");
    const r = inspect(&g);
    try std.testing.expectEqual(@as(usize, 1), r.live_nodes);
    try std.testing.expectEqual(@as(usize, 1), r.clean_nodes);

    const dot = try writeDot(&g, std.testing.allocator);
    defer std.testing.allocator.free(dot);
    try std.testing.expect(std.mem.indexOf(u8, dot, "price") != null);
    try std.testing.expect(std.mem.indexOf(u8, dot, "digraph zer0_reactive") != null);
}
