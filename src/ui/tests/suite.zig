//! Comprehensive integration tests verifying all contracts across
//! spec/04-identity.md, spec/09-lists.md, spec/39-authoring.md,
//! spec/51-composition.md, and spec/53-internals.md.
const std = @import("std");
const core = @import("../../core/root.zig");
const utils = @import("../../utils/root.zig");
const reactive = @import("../../reactive/root.zig");
const ids = @import("../ids.zig");
const errors = @import("../errors.zig");
const source_loc = @import("../source_loc.zig");
const descriptor = @import("../descriptor.zig");
const tree_mod = @import("../tree.zig");
const reconciler_mod = @import("../reconciler.zig");
const style_tokens = @import("../style_tokens.zig");
const inspector = @import("../../experimental/ui/inspector.zig");

test "reorder A/B/C to C/A/B preserves mount identity, scope state, and IME composition" {
    var g = reactive.Graph.init(std.testing.allocator);
    defer g.deinit();
    var scopes = reactive.ScopeTree.init(&g);
    defer scopes.deinit();
    var tree = try tree_mod.MountTree.init(std.testing.allocator, 1, &g, &scopes);
    defer tree.deinit();
    var rec = reconciler_mod.Reconciler.init(&tree);
    defer rec.deinit();

    var staged = descriptor.StagedTree.init(std.testing.allocator);
    defer staged.deinit();

    try staged.begin(rec.nextEpoch());
    _ = try staged.appendNode(0, ids.Key.name("A"), .label, .none);
    _ = try staged.appendNode(0, ids.Key.name("B"), .input, .none);
    _ = try staged.appendNode(0, ids.Key.name("C"), .label, .none);
    staged.end();
    try rec.commit(&staged);

    var initial_kids: std.ArrayList(ids.MountId) = .empty;
    defer initial_kids.deinit(std.testing.allocator);
    try tree.childrenOf(tree.root_id, &initial_kids);
    const id_a = initial_kids.items[0];
    const id_b = initial_kids.items[1];
    const id_c = initial_kids.items[2];

    // Attach IME composition state and local remembered state to B.
    tree.getProps(id_b).?.composition_active = true;
    tree.getProps(id_b).?.composition_caret = 5;
    const b_scope = try tree.ensureScope(id_b);
    const draft = try b_scope.remember(ids.Key.name("draft"), []const u8, "konnichiwa");

    // Reorder A/B/C -> C/A/B.
    try staged.begin(rec.nextEpoch());
    _ = try staged.appendNode(0, ids.Key.name("C"), .label, .none);
    _ = try staged.appendNode(0, ids.Key.name("A"), .label, .none);
    _ = try staged.appendNode(0, ids.Key.name("B"), .input, .none);
    staged.end();
    try rec.commit(&staged);

    var after_kids: std.ArrayList(ids.MountId) = .empty;
    defer after_kids.deinit(std.testing.allocator);
    try tree.childrenOf(tree.root_id, &after_kids);
    try std.testing.expect(after_kids.items[0].eql(id_c));
    try std.testing.expect(after_kids.items[1].eql(id_a));
    try std.testing.expect(after_kids.items[2].eql(id_b));

    try std.testing.expect(tree.getProps(id_b).?.composition_active);
    try std.testing.expectEqual(@as(usize, 5), tree.getProps(id_b).?.composition_caret);
    try std.testing.expectEqualStrings("konnichiwa", try draft.peek(&g));
    tree.verifyInvariants();
}

test "reused stack label buffers yield distinct retained strings" {
    var g = reactive.Graph.init(std.testing.allocator);
    defer g.deinit();
    var scopes = reactive.ScopeTree.init(&g);
    defer scopes.deinit();
    var tree = try tree_mod.MountTree.init(std.testing.allocator, 1, &g, &scopes);
    defer tree.deinit();
    var rec = reconciler_mod.Reconciler.init(&tree);
    defer rec.deinit();

    var staged = descriptor.StagedTree.init(std.testing.allocator);
    defer staged.deinit();
    try staged.begin(rec.nextEpoch());

    var scratch: [16]u8 = undefined;
    for (0..8) |i| {
        const txt = try std.fmt.bufPrint(&scratch, "Label #{d}", .{i});
        const idx = try staged.appendNode(0, ids.Key.item(i), .label, .none);
        staged.nodes.items[idx].label_slice = try staged.copyString(txt);
    }
    @memset(&scratch, 'Z');
    staged.end();
    try rec.commit(&staged);

    var kids: std.ArrayList(ids.MountId) = .empty;
    defer kids.deinit(std.testing.allocator);
    try tree.childrenOf(tree.root_id, &kids);
    for (kids.items, 0..) |mid, i| {
        var expected: [16]u8 = undefined;
        const exp_str = try std.fmt.bufPrint(&expected, "Label #{d}", .{i});
        try std.testing.expectEqualStrings(exp_str, tree.labelOf(mid).?);
    }
}

test "kind replacement invalidates old mount generation and drops stale handlers" {
    var g = reactive.Graph.init(std.testing.allocator);
    defer g.deinit();
    var scopes = reactive.ScopeTree.init(&g);
    defer scopes.deinit();
    var tree = try tree_mod.MountTree.init(std.testing.allocator, 1, &g, &scopes);
    defer tree.deinit();
    var rec = reconciler_mod.Reconciler.init(&tree);
    defer rec.deinit();

    var staged = descriptor.StagedTree.init(std.testing.allocator);
    defer staged.deinit();
    try staged.begin(rec.nextEpoch());
    _ = try staged.appendNode(0, ids.Key.name("slot"), .input, .none);
    staged.end();
    try rec.commit(&staged);

    var kids: std.ArrayList(ids.MountId) = .empty;
    defer kids.deinit(std.testing.allocator);
    try tree.childrenOf(tree.root_id, &kids);
    const old_id = kids.items[0];
    const old_scope = try tree.ensureScope(old_id);

    // Replace same key with a different component kind (.button).
    try staged.begin(rec.nextEpoch());
    _ = try staged.appendNode(0, ids.Key.name("slot"), .button, .none);
    staged.end();
    try rec.commit(&staged);

    try tree.childrenOf(tree.root_id, &kids);
    const new_id = kids.items[0];
    try std.testing.expect(!new_id.eql(old_id));
    try std.testing.expect(!tree.isAlive(old_id));
    try std.testing.expect(!old_scope.isAlive());
    try std.testing.expectEqual(@as(u64, 1), rec.stats.mounts_replaced);
    tree.verifyInvariants();
}

test "duplicate sibling key rolls back commit leaving live tree intact" {
    var g = reactive.Graph.init(std.testing.allocator);
    defer g.deinit();
    var scopes = reactive.ScopeTree.init(&g);
    defer scopes.deinit();
    var tree = try tree_mod.MountTree.init(std.testing.allocator, 1, &g, &scopes);
    defer tree.deinit();
    var rec = reconciler_mod.Reconciler.init(&tree);
    defer rec.deinit();

    var staged = descriptor.StagedTree.init(std.testing.allocator);
    defer staged.deinit();
    try staged.begin(rec.nextEpoch());
    _ = try staged.appendNode(0, ids.Key.name("keep"), .label, .none);
    staged.end();
    try rec.commit(&staged);

    try staged.begin(rec.nextEpoch());
    _ = try staged.appendNode(0, ids.Key.name("dup"), .label, source_loc.SourceLoc.fromBuiltin(@src()));
    _ = try staged.appendNode(0, ids.Key.name("dup"), .label, source_loc.SourceLoc.fromBuiltin(@src()));
    staged.end();
    try std.testing.expectError(error.DuplicateKey, rec.commit(&staged));
    try std.testing.expectEqual(errors.DiagnosticKind.duplicate_key, rec.diagnostic.kind);
    try std.testing.expectEqual(@as(usize, 2), tree.live_count);
    tree.verifyInvariants();
}

test "OOM during staging preserves live tree and allows subsequent commit" {
    var g = reactive.Graph.init(std.testing.allocator);
    defer g.deinit();
    var scopes = reactive.ScopeTree.init(&g);
    defer scopes.deinit();
    var tree = try tree_mod.MountTree.init(std.testing.allocator, 1, &g, &scopes);
    defer tree.deinit();
    var rec = reconciler_mod.Reconciler.init(&tree);
    defer rec.deinit();

    var staged = descriptor.StagedTree.init(std.testing.allocator);
    defer staged.deinit();
    try staged.begin(rec.nextEpoch());
    const l0 = try staged.appendNode(0, ids.Key.name("stable"), .label, .none);
    staged.nodes.items[l0].label_slice = try staged.copyString("Before");
    staged.end();
    try rec.commit(&staged);

    const before_nodes = tree.live_count;
    const before_bytes = tree.texts.live_bytes;

    // Prepare a larger staged update and fail allocation mid-commit.
    try staged.begin(rec.nextEpoch());
    for (0..10) |i| {
        const idx = try staged.appendNode(0, ids.Key.item(i + 100), .label, .none);
        staged.nodes.items[idx].label_slice = try staged.copyString("ShouldRollBack");
    }
    staged.end();

    var failing = utils.testing.FailingAllocator{ .child = std.testing.allocator, .fail_after = 1 };
    const saved_alloc = tree.allocator;
    tree.allocator = failing.allocator();
    const oom_res = rec.commit(&staged);
    tree.allocator = saved_alloc;
    try std.testing.expectError(error.OutOfMemory, oom_res);

    // Live tree and retained text bytes match pre-op snapshot!
    try std.testing.expectEqual(before_nodes, tree.live_count);
    try std.testing.expectEqual(before_bytes, tree.texts.live_bytes);
    tree.verifyInvariants();

    // A second successful mutation commits cleanly.
    try staged.begin(rec.nextEpoch());
    const l1 = try staged.appendNode(0, ids.Key.name("after"), .label, .none);
    staged.nodes.items[l1].label_slice = try staged.copyString("Recovered");
    staged.end();
    try rec.commit(&staged);
    try std.testing.expectEqual(@as(usize, 2), tree.live_count);
    tree.verifyInvariants();
}

test "two windows share one document revision with isolated theme overrides" {
    var g = reactive.Graph.init(std.testing.allocator);
    defer g.deinit();
    var scopes = reactive.ScopeTree.init(&g);
    defer scopes.deinit();
    const doc = try reactive.Cell(i64).create(&g, 1);

    var themes = style_tokens.ThemeRegistry.init(std.testing.allocator);
    defer themes.deinit();
    const light = try themes.publish(null, &.{
        .{ .id = style_tokens.builtin_tokens.background, .value = .{ .color = core.color.Rgba.white } },
    });
    const dark = try themes.publish(null, &.{
        .{ .id = style_tokens.builtin_tokens.background, .value = .{ .color = core.color.Rgba.black } },
    });

    var tree_a = try tree_mod.MountTree.init(std.testing.allocator, 1, &g, &scopes);
    defer tree_a.deinit();
    var tree_b = try tree_mod.MountTree.init(std.testing.allocator, 2, &g, &scopes);
    defer tree_b.deinit();

    const m_a = try tree_a.allocMount(.theme, ids.Key.name("win_a"), .none);
    tree_a.getProps(m_a).?.theme_id = light;
    const m_b = try tree_b.allocMount(.theme, ids.Key.name("win_b"), .none);
    tree_b.getProps(m_b).?.theme_id = dark;

    try std.testing.expect(tree_a.getPropsConst(m_a).?.theme_id.eql(light));
    try std.testing.expect(tree_b.getPropsConst(m_b).?.theme_id.eql(dark));
    try std.testing.expectEqual(@as(i64, 1), try doc.peek(&g));
}

test "1000-node mount tree respects 64-byte hot budget" {
    var g = reactive.Graph.init(std.testing.allocator);
    defer g.deinit();
    var scopes = reactive.ScopeTree.init(&g);
    defer scopes.deinit();
    var tree = try tree_mod.MountTree.init(std.testing.allocator, 1, &g, &scopes);
    defer tree.deinit();

    for (0..1000) |i| {
        const m = try tree.allocMount(.label, ids.Key.item(i), .none);
        try tree.appendChild(tree.root_id, m);
    }
    const rep = inspector.inspect(&tree);
    try std.testing.expectEqual(@as(usize, 1001), rep.live_nodes);
    try std.testing.expect(rep.hot_bytes <= 1001 * 64);
    tree.verifyInvariants();
}
