//! Authoring acceptance test implementing the `Counter` example from
//! spec/39-authoring.md with both shorthand enum-literal keys and explicit
//! `Key.name(...)` / `Input(T)` forms, verifying identical lowered trees and
//! zero-rebuild reactive numeric binding updates.
const std = @import("std");
const reactive = @import("../reactive/root.zig");
const ids = @import("ids.zig");
const errors = @import("errors.zig");
const descriptor = @import("descriptor.zig");
const view_mod = @import("view.zig");
const tree_mod = @import("tree.zig");
const reconciler_mod = @import("reconciler.zig");
const invalidation = @import("invalidation.zig");

const CounterAction = union(enum) {
    add: i64,
    clear,
};

fn counterShorthand(v: *view_mod.View(CounterAction), count: reactive.Cell(i64)) !void {
    var row = try v.row(.controls, .{ .gap = 8, .align_items = .baseline });
    try row.button(.minus, .{ .label = "Decrease", .activate = .{ .add = -1 } });
    try row.number(i64, .value, .{ .cell = count });
    try row.button(.plus, .{ .label = "Increase", .activate = .{ .add = 1 } });
    try row.button(.reset, .{ .label = "Reset", .activate = .clear });
}

fn counterExplicit(v: *view_mod.View(CounterAction), count: reactive.Cell(i64)) !void {
    var row = try v.row(ids.Key.name("controls"), .{ .gap = 8, .align_items = .baseline });
    try row.button(ids.Key.name("minus"), .{ .label = "Decrease", .activate = .{ .add = -1 } });
    try row.number(i64, ids.Key.name("value"), .{ .cell = count });
    try row.button(ids.Key.name("plus"), .{ .label = "Increase", .activate = .{ .add = 1 } });
    try row.button(ids.Key.name("reset"), .{ .label = "Reset", .activate = .clear });
}

test "shorthand and explicit Counter author identical trees and update value without rebuild" {
    var g = reactive.Graph.init(std.testing.allocator);
    defer g.deinit();
    var scopes = reactive.ScopeTree.init(&g);
    defer scopes.deinit();
    var tree = try tree_mod.MountTree.init(std.testing.allocator, 1, &g, &scopes);
    defer tree.deinit();
    var rec = reconciler_mod.Reconciler.init(&tree);
    defer rec.deinit();

    const count = try reactive.Cell(i64).create(&g, 0);

    var st1 = descriptor.StagedTree.init(std.testing.allocator);
    defer st1.deinit();
    var diag1: errors.Diagnostic = .{};
    try st1.begin(rec.nextEpoch());
    var v1 = view_mod.View(CounterAction).root(&st1, &g, &diag1, .{});
    try counterShorthand(&v1, count);
    st1.end();

    var st2 = descriptor.StagedTree.init(std.testing.allocator);
    defer st2.deinit();
    var diag2: errors.Diagnostic = .{};
    try st2.begin(rec.nextEpoch());
    var v2 = view_mod.View(CounterAction).root(&st2, &g, &diag2, .{});
    try counterExplicit(&v2, count);
    st2.end();

    // Lowered node counts, keys, and kinds are 100% identical!
    try std.testing.expectEqual(st1.nodes.items.len, st2.nodes.items.len);
    for (st1.nodes.items, st2.nodes.items, 0..) |a, b, idx| {
        try std.testing.expectEqual(a.kind, b.kind);
        try std.testing.expect(st1.resolveKey(@intCast(idx)).eql(st2.resolveKey(@intCast(idx))));
    }

    // Commit and verify changing `count` only dirties `.value`, NOT sibling buttons!
    try rec.commit(&st1);
    invalidation.clearAll(&tree);
    const commits_before = rec.stats.commits;

    _ = try reactive.batch.setAndFlush(&g, count, 42);
    try std.testing.expectEqual(commits_before, rec.stats.commits);
    // Only the numeric binding node (and parent row due to text->measure bubble) are dirty.
    var kids: std.ArrayList(ids.MountId) = .empty;
    defer kids.deinit(std.testing.allocator);
    try tree.childrenOf(tree.root_id, &kids);
    const row_id = kids.items[0];
    var row_kids: std.ArrayList(ids.MountId) = .empty;
    defer row_kids.deinit(std.testing.allocator);
    try tree.childrenOf(row_id, &row_kids);
    try std.testing.expect(!tree.resolveConst(row_kids.items[0]).?.hasDirty()); // minus button clean
    try std.testing.expect(tree.resolveConst(row_kids.items[1]).?.hasDirty()); // number dirty
    try std.testing.expect(!tree.resolveConst(row_kids.items[2]).?.hasDirty()); // plus button clean
    try std.testing.expect(!tree.resolveConst(row_kids.items[3]).?.hasDirty()); // reset button clean
}
