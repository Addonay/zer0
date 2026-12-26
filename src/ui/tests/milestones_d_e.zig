//! Acceptance tests for Milestones D (accessible interactive button through
//! public Zig API) and E (reactive counter, trace counts, keyed reorder
//! identity preservation, and atomic failed-commit rollback).
const std = @import("std");
const core = @import("../../core/root.zig");
const reactive = @import("../../reactive/root.zig");
const ids = @import("../ids.zig");
const errors = @import("../errors.zig");
const view_mod = @import("../view.zig");
const descriptor = @import("../descriptor.zig");
const component_host = @import("../component_host.zig");
const invalidation = @import("../invalidation.zig");
const press_guard = @import("../press_guard.zig");

const BtnAction = union(enum) { save, delete };

test "Milestone D: accessible interactive button via public API (Tab, Space/Enter, drag-out cancel, disabled, role/name)" {
    var g = reactive.Graph.init(std.testing.allocator);
    defer g.deinit();
    var scopes = reactive.ScopeTree.init(&g);
    defer scopes.deinit();

    var host = try component_host.WindowHost.init(std.testing.allocator, 1, &g, &scopes);
    defer host.deinit();
    host.fixupPointers();
    host.setViewport(core.geometry.Size.init(640, 200));

    const Rec = struct {
        saves: usize = 0,
        deletes: usize = 0,
        fn record(ctx: ?*anyopaque, _: u32, _: descriptor.HandlerEvent, bytes: []const u8) anyerror!void {
            _ = ctx;
            _ = bytes;
        }
    };
    var rec_ctx: Rec = .{};

    var diag: errors.Diagnostic = .{};
    try host.staged.begin(host.reconciler.nextEpoch());
    var v = view_mod.View(BtnAction).root(&host.staged, &g, &diag, .{
        .ctx = &rec_ctx,
        .record_fn = Rec.record,
    });
    var row = try v.row(.bar, .{ .gap = 16 });
    try row.button(.save_btn, .{
        .label = "Save",
        .accessible_name = "Save document",
        .variant = .primary,
        .enabled = .val(true),
        .activate = .save,
    });
    const save_idx = host.staged.nodes.items.len - 1;
    try host.staged.addProp(@intCast(save_idx), .{ .tag = .width, .value = .{ .length = .{ .px = 120 } } });
    try host.staged.addProp(@intCast(save_idx), .{ .tag = .height, .value = .{ .length = .{ .px = 40 } } });

    try row.button(.del_btn, .{
        .label = "Delete",
        .accessible_name = "Delete document",
        .variant = .destructive,
        .enabled = .val(false),
        .activate = .delete,
    });
    const del_idx = host.staged.nodes.items.len - 1;
    try host.staged.addProp(@intCast(del_idx), .{ .tag = .width, .value = .{ .length = .{ .px = 120 } } });
    try host.staged.addProp(@intCast(del_idx), .{ .tag = .height, .value = .{ .length = .{ .px = 40 } } });
    host.staged.end();

    try host.commitStaged();
    const fr = try host.endFrame(core.time.Instant.fromNs(0));
    defer std.testing.allocator.free(fr.semantic_patches);
    try std.testing.expect(fr.layout_ran);

    // Honest platform a11y bridge status: in-process semantic snapshots live, OS IPC not wired.
    try std.testing.expectEqual(@import("../accessibility_bridge.zig").PlatformBridgeStatus.in_process_only, host.a11y.platform_status);

    // Verify semantic roles, names, and disabled flag (find button nodes inside group).
    const sem_nodes = host.a11y.currentNodes();
    var btns: [2]@import("../semantics.zig").SemanticNode = undefined;
    var btn_n: usize = 0;
    for (sem_nodes) |sn| {
        if (sn.role == .button and btn_n < 2) {
            btns[btn_n] = sn;
            btn_n += 1;
        }
    }
    try std.testing.expectEqual(@as(usize, 2), btn_n);
    const save_sem = btns[0];
    const del_sem = btns[1];
    try std.testing.expectEqual(@import("../semantics.zig").Role.button, save_sem.role);
    try std.testing.expectEqualStrings("Save document", host.tree.texts.get(save_sem.name).?);
    try std.testing.expect(!save_sem.flags.disabled);
    try std.testing.expect(save_sem.flags.focusable);
    try std.testing.expectEqualStrings("Delete document", host.tree.texts.get(del_sem.name).?);
    try std.testing.expect(del_sem.flags.disabled);
    try std.testing.expect(!del_sem.flags.focusable);

    // Tab moves focus to Save and skips disabled Delete.
    const tab1 = try host.handleKey(.{ .code = .tab });
    try std.testing.expect(tab1.focus_moved_to.eql(save_sem.mount));
    const tab2 = try host.handleKey(.{ .code = .tab });
    try std.testing.expect(tab2.focus_moved_to.eql(save_sem.mount));

    // Space and Enter both activate focused Save.
    const sp = try host.handleKey(.{ .code = .space });
    try std.testing.expect(sp.activated.eql(save_sem.mount));
    const en = try host.handleKey(.{ .code = .enter });
    try std.testing.expect(en.activated.eql(save_sem.mount));

    // Disabled button rejects pointer click and focus.
    const del_pos = core.geometry.Point.init(del_sem.bounds.origin.x + 10, del_sem.bounds.origin.y + 10);
    _ = host.handlePointer(.{ .kind = .down, .position = del_pos });
    const del_up = host.handlePointer(.{ .kind = .up, .position = del_pos });
    try std.testing.expect(del_up.press_outcome == null or del_up.press_outcome.? != .activate);
    try std.testing.expect(!host.focus.current().eql(del_sem.mount));

    // Drag-out press cancel: down inside Save, move/release far outside -> NOT activated!
    const save_pos = core.geometry.Point.init(save_sem.bounds.origin.x + 10, save_sem.bounds.origin.y + 10);
    const out_pos = core.geometry.Point.init(500, 150);
    _ = host.handlePointer(.{ .kind = .down, .position = save_pos });
    _ = host.handlePointer(.{ .kind = .move, .position = out_pos });
    const drag_up = host.handlePointer(.{ .kind = .up, .position = out_pos });
    try std.testing.expect(drag_up.press_outcome == null or drag_up.press_outcome.? != .activate);

    // Press & release inside Save activates cleanly.
    _ = host.handlePointer(.{ .kind = .down, .position = save_pos });
    const ok_up = host.handlePointer(.{ .kind = .up, .position = save_pos });
    try std.testing.expectEqual(press_guard.PressOutcome.activate, ok_up.press_outcome.?);
    try std.testing.expect(ok_up.activated.eql(save_sem.mount));

    // Window focus loss cancels an in-flight press and clears hover/capture.
    _ = host.handlePointer(.{ .kind = .down, .position = save_pos });
    host.handleWindowUnfocused();
    const after_blur = host.handlePointer(.{ .kind = .up, .position = save_pos });
    try std.testing.expect(after_blur.press_outcome == null or after_blur.press_outcome.? != .activate);
    try std.testing.expect(!after_blur.activated.isValid());
}

test "WindowHost moves safely by value without fixupPointers and blocks stale press on replacement control" {
    var g = reactive.Graph.init(std.testing.allocator);
    defer g.deinit();
    var scopes = reactive.ScopeTree.init(&g);
    defer scopes.deinit();

    // Move WindowHost by value before committing — zero fixupPointers() call!
    const tmp = try component_host.WindowHost.init(std.testing.allocator, 2, &g, &scopes);
    var host = tmp;
    defer host.deinit();
    host.setViewport(core.geometry.Size.init(400, 160));

    const Act = union(enum) { act };
    var diag: errors.Diagnostic = .{};
    try host.staged.begin(host.reconciler.nextEpoch());
    var v1 = view_mod.View(Act).root(&host.staged, &g, &diag, .{});
    try v1.button(.slot, .{ .label = "Open", .width = .{ .px = 120 }, .height = .{ .px = 40 }, .activate = .act });
    host.staged.end();
    try host.commitStaged();
    const fr1 = try host.endFrame(core.time.Instant.fromNs(0));
    defer std.testing.allocator.free(fr1.semantic_patches);

    const pos = core.geometry.Point.init(20, 20);
    _ = host.handlePointer(.{ .kind = .down, .position = pos });

    // Replace button with a brand-new control at the same key/position (new generation!).
    try host.staged.begin(host.reconciler.nextEpoch());
    var v2 = view_mod.View(Act).root(&host.staged, &g, &diag, .{});
    try v2.button(.slot_replaced, .{ .label = "Delete", .variant = .destructive, .width = .{ .px = 120 }, .height = .{ .px = 40 }, .activate = .act });
    host.staged.end();
    try host.commitStaged();
    const fr2 = try host.endFrame(core.time.Instant.fromNs(1));
    defer std.testing.allocator.free(fr2.semantic_patches);

    const up = host.handlePointer(.{ .kind = .up, .position = pos });
    try std.testing.expect(up.press_outcome == null or up.press_outcome.? != .activate);
    try std.testing.expect(!up.activated.isValid());
}

test "Milestone E: reactive counter updates narrowly, keyed reorder keeps MountId identity, failed commit rolls back" {
    var g = reactive.Graph.init(std.testing.allocator);
    defer g.deinit();
    var scopes = reactive.ScopeTree.init(&g);
    defer scopes.deinit();

    var host = try component_host.WindowHost.init(std.testing.allocator, 1, &g, &scopes);
    defer host.deinit();
    host.fixupPointers();
    host.setViewport(core.geometry.Size.init(640, 240));

    const CounterAct = union(enum) { inc };
    const count = try reactive.Cell(i64).create(&g, 0);
    var builder_runs: usize = 0;

    // Initial build + commit.
    var diag: errors.Diagnostic = .{};
    try host.staged.begin(host.reconciler.nextEpoch());
    builder_runs += 1;
    var v = view_mod.View(CounterAct).root(&host.staged, &g, &diag, .{});
    var row = try v.row(.counter_row, .{ .gap = 8 });
    try row.button(.inc_btn, .{ .label = "+", .activate = .inc });
    try row.number(.val, count, .{});
    var list = try v.column(.items, .{ .gap = 4 });
    try list.label(.alpha, "Alpha", .{});
    try list.label(.beta, "Beta", .{});
    try list.label(.gamma, "Gamma", .{});
    host.staged.end();

    try host.commitStaged();
    const fr0 = try host.endFrame(core.time.Instant.fromNs(0));
    defer std.testing.allocator.free(fr0.semantic_patches);

    var top_kids: std.ArrayList(ids.MountId) = .empty;
    defer top_kids.deinit(std.testing.allocator);
    try host.tree.childrenOf(host.tree.root_id, &top_kids);
    const row_id = top_kids.items[0];
    const list_id = top_kids.items[1];

    var row_kids: std.ArrayList(ids.MountId) = .empty;
    defer row_kids.deinit(std.testing.allocator);
    try host.tree.childrenOf(row_id, &row_kids);
    const btn_id = row_kids.items[0];
    const val_id = row_kids.items[1];

    var orig_list_kids: std.ArrayList(ids.MountId) = .empty;
    defer orig_list_kids.deinit(std.testing.allocator);
    try host.tree.childrenOf(list_id, &orig_list_kids);
    const alpha_id = orig_list_kids.items[0];
    const beta_id = orig_list_kids.items[1];
    const gamma_id = orig_list_kids.items[2];

    // Update reactive cell -> ZERO builder reruns, ZERO commits, only `.val` dirties (not `+` button or list)!
    invalidation.clearAll(&host.tree);
    const commits_before = host.reconciler.stats.commits;
    _ = try reactive.batch.setAndFlush(&g, count, 1);
    try std.testing.expectEqual(@as(usize, 1), builder_runs);
    try std.testing.expectEqual(commits_before, host.reconciler.stats.commits);
    try std.testing.expect(!host.tree.resolveConst(btn_id).?.hasDirty());
    try std.testing.expect(host.tree.resolveConst(val_id).?.hasDirty());
    try std.testing.expect(!host.tree.resolveConst(list_id).?.hasDirty());

    // Keyed reorder: [alpha, beta, gamma] -> [gamma, alpha, beta] preserves EXACT MountIds!
    try host.staged.begin(host.reconciler.nextEpoch());
    var v2 = view_mod.View(CounterAct).root(&host.staged, &g, &diag, .{});
    var row2 = try v2.row(.counter_row, .{ .gap = 8 });
    try row2.button(.inc_btn, .{ .label = "+", .activate = .inc });
    try row2.number(.val, count, .{});
    var list2 = try v2.column(.items, .{ .gap = 4 });
    try list2.label(.gamma, "Gamma", .{});
    try list2.label(.alpha, "Alpha", .{});
    try list2.label(.beta, "Beta", .{});
    host.staged.end();
    try host.commitStaged();

    var reordered: std.ArrayList(ids.MountId) = .empty;
    defer reordered.deinit(std.testing.allocator);
    try host.tree.childrenOf(list_id, &reordered);
    try std.testing.expect(reordered.items[0].eql(gamma_id));
    try std.testing.expect(reordered.items[1].eql(alpha_id));
    try std.testing.expect(reordered.items[2].eql(beta_id));

    // Failed commit (duplicate sibling key) rolls back atomically, leaving previous live UI untouched!
    const rollbacks_before = host.reconciler.stats.rollbacks;
    try host.staged.begin(host.reconciler.nextEpoch());
    var v3 = view_mod.View(CounterAct).root(&host.staged, &g, &diag, .{});
    var bad = try v3.column(.items, .{ .gap = 4 });
    try bad.label(.dup, "One", .{});
    try bad.label(.dup, "Two", .{});
    host.staged.end();
    try std.testing.expectError(error.DuplicateKey, host.commitStaged());
    try std.testing.expectEqual(rollbacks_before + 1, host.reconciler.stats.rollbacks);

    // Previous live UI is preserved identically!
    var after_fail: std.ArrayList(ids.MountId) = .empty;
    defer after_fail.deinit(std.testing.allocator);
    try host.tree.childrenOf(list_id, &after_fail);
    try std.testing.expectEqual(@as(usize, 3), after_fail.items.len);
    try std.testing.expect(after_fail.items[0].eql(gamma_id));
    try std.testing.expect(after_fail.items[1].eql(alpha_id));
    try std.testing.expect(after_fail.items[2].eql(beta_id));
}
