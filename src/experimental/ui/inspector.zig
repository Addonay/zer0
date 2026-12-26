//! Tree inspection, memory breakdown reporting, and Graphviz DOT export for
//! debugging retained UI mounts, dirty flags, and subsystem budgets
//! (spec/53-internals.md).
const std = @import("std");
const ids = @import("../../ui/ids.zig");
const source_loc = @import("../../ui/source_loc.zig");
const hot_node = @import("../../ui/hot_node.zig");
const tree_mod = @import("../../ui/tree.zig");

pub const TreeReport = struct {
    live_nodes: usize,
    peak_nodes: usize,
    hot_bytes: usize,
    text_bytes: usize,
    text_entries: usize,
    handler_slots: usize,
    dirty_nodes: usize,
    max_depth: usize,
};

pub fn inspect(tree: *const tree_mod.MountTree) TreeReport {
    var dirty: usize = 0;
    var max_depth: usize = 0;
    for (tree.hot.items, 0..) |n, slot| {
        if (!n.isAlive()) continue;
        if (n.hasDirty()) dirty += 1;
        var depth: usize = 0;
        var p = n.parent;
        while (p != hot_node.none_slot) : (depth += 1) {
            p = tree.hot.items[p].parent;
            if (depth > 1024) break;
        }
        if (depth > max_depth) max_depth = depth;
        _ = slot;
    }
    const mem = tree.memoryStats();
    return .{
        .live_nodes = mem.live_nodes,
        .peak_nodes = tree.peak_nodes,
        .hot_bytes = mem.hot_bytes,
        .text_bytes = mem.text_bytes,
        .text_entries = tree.texts.live_count,
        .handler_slots = mem.handler_slots,
        .dirty_nodes = dirty,
        .max_depth = max_depth,
    };
}

/// Export the live mount tree as Graphviz DOT text.
pub fn writeDot(tree: *const tree_mod.MountTree, allocator: std.mem.Allocator) ![]u8 {
    var buf: std.ArrayList(u8) = .empty;
    errdefer buf.deinit(allocator);
    try buf.appendSlice(allocator, "digraph zer0_ui {\n");

    for (tree.hot.items, 0..) |n, slot| {
        if (!n.isAlive()) continue;
        const mid = ids.MountId.init(@intCast(slot), n.generation);
        var kbuf: [64]u8 = undefined;
        const ktxt = source_loc.formatKey(tree.keyOf(mid), &kbuf);
        const lbl = tree.labelOf(mid) orelse "";
        var line: [256]u8 = undefined;
        const formatted = try std.fmt.bufPrint(
            &line,
            "  m{d} [label=\"{s} {s} ({s})\"];\n",
            .{ slot, @tagName(n.kindId()), ktxt, lbl },
        );
        try buf.appendSlice(allocator, formatted);
        if (n.parent != hot_node.none_slot) {
            var edge: [64]u8 = undefined;
            const e = try std.fmt.bufPrint(&edge, "  m{d} -> m{d};\n", .{ n.parent, slot });
            try buf.appendSlice(allocator, e);
        }
    }
    try buf.appendSlice(allocator, "}\n");
    return buf.toOwnedSlice(allocator);
}

test "inspector reports live counts, memory bytes, depth, and DOT output" {
    const reactive = @import("../../reactive/root.zig");
    var g = reactive.Graph.init(std.testing.allocator);
    defer g.deinit();
    var scopes = reactive.ScopeTree.init(&g);
    defer scopes.deinit();
    var tree = try tree_mod.MountTree.init(std.testing.allocator, 1, &g, &scopes);
    defer tree.deinit();

    const row = try tree.allocMount(.row, ids.Key.name("bar"), .none);
    const lbl = try tree.allocMount(.label, ids.Key.name("title"), .none);
    _ = try tree.setLabel(lbl, "Night Garden");
    try tree.appendChild(tree.root_id, row);
    try tree.appendChild(row, lbl);

    const r = inspect(&tree);
    try std.testing.expectEqual(@as(usize, 3), r.live_nodes);
    try std.testing.expectEqual(@as(usize, 2), r.max_depth);
    try std.testing.expectEqual(@as(usize, 1), r.text_entries);
    try std.testing.expect(r.hot_bytes <= 3 * 64);

    const dot = try writeDot(&tree, std.testing.allocator);
    defer std.testing.allocator.free(dot);
    try std.testing.expect(std.mem.indexOf(u8, dot, "Night Garden") != null);
}
