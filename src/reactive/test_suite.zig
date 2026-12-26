//! Integration tests verifying every reactive and async contract specified in
//! spec/04-identity.md, spec/39-authoring.md, spec/40-reactivity.md,
//! spec/41-async.md, and spec/53-internals.md.
const std = @import("std");
const core = @import("../core/root.zig");
const utils = @import("../utils/root.zig");
const ids = @import("ids.zig");
const errors = @import("errors.zig");
const phase = @import("phase.zig");
const equality = @import("equality.zig");
const graph_mod = @import("graph.zig");
const reads_mod = @import("reads.zig");
const cell_mod = @import("cell.zig");
const memo_mod = @import("memo.zig");
const tx_mod = @import("tx.zig");
const batch = @import("batch.zig");
const scope_mod = @import("scope.zig");
const binding = @import("binding.zig");
const window_view = @import("../experimental/reactive/window_view.zig");
const resource = @import("resource.zig");
const delivery = @import("../experimental/reactive/delivery.zig");
const snapshot = @import("snapshot.zig");

test "dirty does not mean changed: free-shipping badge skips update" {
    var g = graph_mod.Graph.init(std.testing.allocator);
    defer g.deinit();
    var scopes = scope_mod.ScopeTree.init(&g);
    defer scopes.deinit();
    const root = try scopes.createRoot();

    // Fixed-point cents (no float epsilon heuristics for business state).
    const price = try root.cell(i64, 2850);
    const qty = try root.cell(i64, 2);

    const SubtotalCtx = struct {
        price: cell_mod.Cell(i64),
        qty: cell_mod.Cell(i64),
        fn calc(r: *reads_mod.Reads, c: @This()) anyerror!i64 {
            return (try r.get(c.price)) * (try r.get(c.qty));
        }
    };
    const subtotal = try root.memo(i64, SubtotalCtx{ .price = price, .qty = qty }, SubtotalCtx.calc);

    var pred_runs: usize = 0;
    const ShipCtx = struct {
        subtotal: memo_mod.Memo(i64),
        runs: *usize,
        fn calc(r: *reads_mod.Reads, c: @This()) anyerror!bool {
            c.runs.* += 1;
            return (try r.get(c.subtotal)) >= 5000;
        }
    };
    const free_shipping = try root.memo(bool, ShipCtx{ .subtotal = subtotal, .runs = &pred_runs }, ShipCtx.calc);

    var badge_writes: usize = 0;
    var badge_visible = false;
    const Sink = struct {
        writes: *usize,
        visible: *bool,
        fn apply(s: @This(), _: binding.Target, v: bool) void {
            s.writes.* += 1;
            s.visible.* = v;
        }
    };
    _ = try binding.bindInput(
        bool,
        root,
        binding.Target.paintOnly(ids.TargetId.init(1, 1), 1),
        binding.Input(bool).fromMemo(free_shipping),
        Sink{ .writes = &badge_writes, .visible = &badge_visible },
        Sink.apply,
    );
    try std.testing.expectEqual(@as(usize, 1), pred_runs);
    try std.testing.expectEqual(@as(usize, 1), badge_writes);
    try std.testing.expect(badge_visible);

    // Subtotal changes 5700 -> 5720: predicate runs once, output stays true,
    // badge receives zero mutations!
    _ = try batch.setAndFlush(&g, price, 2860);
    try std.testing.expectEqual(@as(usize, 2), pred_runs);
    try std.testing.expectEqual(@as(usize, 1), badge_writes);
    try std.testing.expect(badge_visible);
    g.verifyInvariants();
}

test "dynamic dependencies unsubscribe on equal-output branch flip" {
    var g = graph_mod.Graph.init(std.testing.allocator);
    defer g.deinit();
    var scopes = scope_mod.ScopeTree.init(&g);
    defer scopes.deinit();
    const root = try scopes.createRoot();

    const private_mode = try root.cell(bool, false);
    const doc_title = try root.cell([]const u8, "Hidden");

    var evals: usize = 0;
    const TitleCtx = struct {
        private_mode: cell_mod.Cell(bool),
        doc_title: cell_mod.Cell([]const u8),
        evals: *usize,
        fn visibleTitle(r: *reads_mod.Reads, c: @This()) anyerror![]const u8 {
            c.evals.* += 1;
            if (try r.get(c.private_mode)) return "Hidden";
            return r.get(c.doc_title);
        }
    };
    const title = try root.memo([]const u8, TitleCtx{
        .private_mode = private_mode,
        .doc_title = doc_title,
        .evals = &evals,
    }, TitleCtx.visibleTitle);

    try std.testing.expectEqualStrings("Hidden", try title.peek(&g));
    try std.testing.expectEqual(@as(usize, 1), evals);
    try std.testing.expectEqual(@as(usize, 2), g.edges.depsOf(title.nodeId().slot).len);

    // Flip privacy ON: memo still returns "Hidden", MUST drop doc_title edge!
    _ = try batch.setAndFlush(&g, private_mode, true);
    try std.testing.expectEqualStrings("Hidden", try title.peek(&g));
    try std.testing.expectEqual(@as(usize, 2), evals);
    try std.testing.expectEqual(@as(usize, 1), g.edges.depsOf(title.nodeId().slot).len);

    // Mutate document title while hidden: memo must NOT recompute.
    _ = try batch.setAndFlush(&g, doc_title, "Secret Plan");
    try std.testing.expectEqualStrings("Hidden", try title.peek(&g));
    try std.testing.expectEqual(@as(usize, 2), evals);

    // Reveal: re-subscribes to document title and sees latest value.
    _ = try batch.setAndFlush(&g, private_mode, false);
    try std.testing.expectEqualStrings("Secret Plan", try title.peek(&g));
    try std.testing.expectEqual(@as(usize, 3), evals);
    try std.testing.expectEqual(@as(usize, 2), g.edges.depsOf(title.nodeId().slot).len);
    g.verifyInvariants();
}

test "diamond updates coalesce with zero mixed snapshots (A=2 -> 3 -> 4, D=7 -> 13)" {
    var g = graph_mod.Graph.init(std.testing.allocator);
    defer g.deinit();
    var scopes = scope_mod.ScopeTree.init(&g);
    defer scopes.deinit();
    const root = try scopes.createRoot();

    const a = try root.cell(i64, 2);
    const OneDep = struct {
        src: cell_mod.Cell(i64),
        fn plusOne(r: *reads_mod.Reads, c: @This()) anyerror!i64 {
            return (try r.get(c.src)) + 1;
        }
        fn timesTwo(r: *reads_mod.Reads, c: @This()) anyerror!i64 {
            return (try r.get(c.src)) * 2;
        }
    };
    const b = try root.memo(i64, OneDep{ .src = a }, OneDep.plusOne);
    const c = try root.memo(i64, OneDep{ .src = a }, OneDep.timesTwo);

    var history: [8]i64 = undefined;
    var hist_len: usize = 0;
    const SumCtx = struct {
        b: memo_mod.Memo(i64),
        c: memo_mod.Memo(i64),
        hist: *[8]i64,
        len: *usize,
        fn sum(r: *reads_mod.Reads, s: @This()) anyerror!i64 {
            const v = (try r.get(s.b)) + (try r.get(s.c));
            s.hist[s.len.*] = v;
            s.len.* += 1;
            return v;
        }
    };
    const d = try root.memo(i64, SumCtx{
        .b = b,
        .c = c,
        .hist = &history,
        .len = &hist_len,
    }, SumCtx.sum);

    var effect_seen: [8]i64 = undefined;
    var effect_len: usize = 0;
    const FxCtx = struct {
        d: memo_mod.Memo(i64),
        seen: *[8]i64,
        len: *usize,
        fn run(r: *reads_mod.Reads, s: @This()) anyerror!?graph_mod.CleanupFn {
            s.seen[s.len.*] = try r.get(s.d);
            s.len.* += 1;
            return null;
        }
    };
    const fx = try root.effect(FxCtx{ .d = d, .seen = &effect_seen, .len = &effect_len }, FxCtx.run);
    _ = try g.runEffectIfNeeded(ids.toNodeId(fx));
    try std.testing.expectEqualSlices(i64, &.{7}, history[0..hist_len]);
    try std.testing.expectEqualSlices(i64, &.{7}, effect_seen[0..effect_len]);

    // Single transaction writes A=3 then A=4. D must jump 7 -> 13 (never 9 or 11).
    const Update = struct {
        a: cell_mod.Cell(i64),
        fn run(tx: *tx_mod.Tx, u: @This()) anyerror!void {
            try tx.set(u.a, 3);
            try tx.set(u.a, 4);
        }
    };
    _ = try batch.runBatch(&g, Update{ .a = a }, Update.run);
    try std.testing.expectEqualSlices(i64, &.{ 7, 13 }, history[0..hist_len]);
    try std.testing.expectEqualSlices(i64, &.{ 7, 13 }, effect_seen[0..effect_len]);
    try std.testing.expect(g.stats.diamond_dedups >= 1);
    g.verifyInvariants();
}

test "cycle detection reports path and restores clean graph state" {
    var g = graph_mod.Graph.init(std.testing.allocator);
    defer g.deinit();

    const Holder = struct {
        peer: ?memo_mod.Memo(i64) = null,
    };
    var h_a = Holder{};
    var h_b = Holder{};

    const Fn = struct {
        target: *Holder,
        fn compute(r: *reads_mod.Reads, c: @This()) anyerror!i64 {
            return (try r.get(c.target.peer.?)) + 1;
        }
    };
    const m_a = try memo_mod.Memo(i64).create(&g, Fn{ .target = &h_a }, Fn.compute);
    const m_b = try memo_mod.Memo(i64).create(&g, Fn{ .target = &h_b }, Fn.compute);
    h_a.peer = m_b;
    h_b.peer = m_a;

    try std.testing.expectError(error.CycleDetected, m_a.peek(&g));
    try std.testing.expectEqual(errors.DiagnosticKind.cycle_detected, g.diagnostic.kind);
    try std.testing.expect(g.diagnostic.cyclePath().len >= 3);
    try std.testing.expectEqual(@as(u64, 1), g.stats.cycles_detected);
    g.verifyInvariants();
}

test "iterative push-and-check handles 10000-deep memo chain without stack overflow" {
    const depth = 10_000;
    var g = graph_mod.Graph.init(std.testing.allocator);
    defer g.deinit();

    const root_cell = try cell_mod.Cell(i64).create(&g, 1);
    const Step = struct {
        prev: cell_mod.Read(i64),
        fn inc(r: *reads_mod.Reads, s: @This()) anyerror!i64 {
            return (try r.get(s.prev)) + 1;
        }
    };

    var prev = root_cell.readOnly();
    var last_memo: memo_mod.Memo(i64) = undefined;
    for (0..depth) |_| {
        last_memo = try memo_mod.Memo(i64).createWithDeps(&g, Step{ .prev = prev }, Step.inc, &.{prev.node});
        prev = last_memo.readOnly();
    }

    try std.testing.expectEqual(@as(i64, 1 + depth), try last_memo.peek(&g));
    _ = try batch.setAndFlush(&g, root_cell, 10);
    try std.testing.expectEqual(@as(i64, 10 + depth), try last_memo.peek(&g));
    g.verifyInvariants();
}

test "5000 conditional flips leak zero edges" {
    var g = graph_mod.Graph.init(std.testing.allocator);
    defer g.deinit();

    const flag = try cell_mod.Cell(bool).create(&g, true);
    const left = try cell_mod.Cell(i64).create(&g, 1);
    const right = try cell_mod.Cell(i64).create(&g, 2);

    const Ctx = struct {
        flag: cell_mod.Cell(bool),
        left: cell_mod.Cell(i64),
        right: cell_mod.Cell(i64),
        fn pick(r: *reads_mod.Reads, c: @This()) anyerror!i64 {
            if (try r.get(c.flag)) return r.get(c.left);
            return r.get(c.right);
        }
    };
    const m = try memo_mod.Memo(i64).create(&g, Ctx{ .flag = flag, .left = left, .right = right }, Ctx.pick);
    try std.testing.expectEqual(@as(i64, 1), try m.peek(&g));

    for (0..5000) |i| {
        _ = try batch.setAndFlush(&g, flag, (i & 1) == 0);
        const expected: i64 = if ((i & 1) == 0) 1 else 2;
        try std.testing.expectEqual(expected, try m.peek(&g));
    }
    try std.testing.expectEqual(@as(usize, 2), g.edges.live_count);
    g.verifyInvariants();
}

test "phase guards reject write-during-build, equality graph reads, and effect tx" {
    var g = graph_mod.Graph.init(std.testing.allocator);
    defer g.deinit();
    const c = try cell_mod.Cell(i64).create(&g, 1);

    // Write during view build fails.
    {
        const bg = phase.Guard.enter(&g.phase, .build);
        defer bg.exit();
        try std.testing.expectError(error.WriteDuringBuild, tx_mod.Tx.begin(&g));
        try std.testing.expectEqual(errors.DiagnosticKind.write_during_build, g.diagnostic.kind);
    }

    // Graph read inside equality comparator fails.
    {
        const eg = phase.Guard.enter(&g.phase, .equality);
        defer eg.exit();
        try std.testing.expectError(error.GraphAccessInEquality, c.peek(&g));
        try std.testing.expectEqual(errors.DiagnosticKind.graph_access_in_equality, g.diagnostic.kind);
    }

    // Synchronous transaction inside effect fails.
    {
        const fxg = phase.Guard.enter(&g.phase, .effect);
        defer fxg.exit();
        try std.testing.expectError(error.ReentrantCommit, tx_mod.Tx.begin(&g));
        try std.testing.expectEqual(errors.DiagnosticKind.reentrant_commit, g.diagnostic.kind);
    }
}

test "failed memo evaluation preserves cached value and live subscriptions" {
    var g = graph_mod.Graph.init(std.testing.allocator);
    defer g.deinit();

    const sig = try cell_mod.Cell(i64).create(&g, 5);
    var should_fail = false;
    const Ctx = struct {
        sig: cell_mod.Cell(i64),
        fail: *bool,
        fn calc(r: *reads_mod.Reads, c: @This()) anyerror!i64 {
            const v = try r.get(c.sig);
            if (c.fail.*) return error.SimulatedFailure;
            return v * 10;
        }
    };
    const m = try memo_mod.Memo(i64).create(&g, Ctx{ .sig = sig, .fail = &should_fail }, Ctx.calc);
    try std.testing.expectEqual(@as(i64, 50), try m.peek(&g));
    const rev_before = m.revision(&g).?;

    should_fail = true;
    _ = try batch.setAndFlush(&g, sig, 6);
    try std.testing.expectError(error.SimulatedFailure, m.peek(&g));
    // Old edge and cached value revision stay intact!
    try std.testing.expectEqual(@as(usize, 1), g.edges.depsOf(m.nodeId().slot).len);
    try std.testing.expectEqual(rev_before, m.revision(&g).?);

    // Recover on next read.
    should_fail = false;
    try std.testing.expectEqual(@as(i64, 60), try m.peek(&g));
    g.verifyInvariants();
}

test "deterministic async race test from spec 41" {
    const Payload = struct {
        tag: u32,
    };
    const destroyPayload = struct {
        fn run(alloc: std.mem.Allocator, ptr: *Payload) void {
            alloc.destroy(ptr);
        }
    }.run;
    const destroyRaw = struct {
        fn run(alloc: std.mem.Allocator, raw: *anyopaque) void {
            const p: *Payload = @ptrCast(@alignCast(raw));
            alloc.destroy(p);
        }
    }.run;

    var ctrl = resource.ResourceController(*Payload).init(
        std.testing.allocator,
        301,
        7,
        .latest,
        core.time.Duration.fromMs(90),
        false,
    );
    ctrl.destructor = destroyPayload;
    defer ctrl.deinit();

    var ch = try delivery.DeliveryChannel.init(std.testing.allocator, 4);
    defer ch.deinit();

    const ms = struct {
        fn at(v: i64) core.time.Instant {
            return core.time.Instant.fromNs(v * core.time.ns_per_ms);
        }
    }.at;

    // t=0 open palette gen 7, type query 1.
    _ = ctrl.request(ms(0), 1, 1);
    // t=90 attempt 44 starts.
    const a1 = ctrl.pollDebounce(ms(90)).?;
    const s1 = try ch.reserveSlot(.{
        .owner_slot = a1.owner_slot,
        .owner_generation = a1.owner_generation,
        .effect_generation = a1.effect_generation,
        .attempt = a1.request_id,
        .input_revision = a1.input_revision,
    });
    // t=101 typing supersedes it.
    _ = ctrl.request(ms(101), 1, 2);
    // t=191 attempt 45 starts.
    const a2 = ctrl.pollDebounce(ms(191)).?;
    const s2 = try ch.reserveSlot(.{
        .owner_slot = a2.owner_slot,
        .owner_generation = a2.owner_generation,
        .effect_generation = a2.effect_generation,
        .attempt = a2.request_id,
        .input_revision = a2.input_revision,
    });
    // t=195 old palette closes; t=196 slot 301 reused as generation 8.
    ctrl.resetForOwner(301, 8);
    // New query for gen 8.
    _ = ctrl.request(ms(196), 1, 3);
    const a3 = ctrl.pollDebounce(ms(286)).?;
    const s3 = try ch.reserveSlot(.{
        .owner_slot = a3.owner_slot,
        .owner_generation = a3.owner_generation,
        .effect_generation = a3.effect_generation,
        .attempt = a3.request_id,
        .input_revision = a3.input_revision,
    });

    // Allocate 3 payloads (even superseded ones must be destroyed!).
    const p1 = try std.testing.allocator.create(Payload);
    p1.* = .{ .tag = 1 };
    const p2 = try std.testing.allocator.create(Payload);
    p2.* = .{ .tag = 2 };
    const p3 = try std.testing.allocator.create(Payload);
    p3.* = .{ .tag = 3 };

    // t=200 attempt 45 succeeds despite cancellation.
    ch.postTerminal(s2, .{ .success = p2 }, destroyRaw);
    // t=201 attempt 44 returns payload/error.
    ch.postTerminal(s1, .{ .success = p1 }, destroyRaw);
    // t=210 (logical) gen 8 succeeds.
    ch.postTerminal(s3, .{ .success = p3 }, destroyRaw);

    var accepted_tags: [4]u32 = undefined;
    var accepted_len: usize = 0;
    const DeliverCtx = struct {
        ctrl: *resource.ResourceController(*Payload),
        tags: *[4]u32,
        len: *usize,
        fn deliver(raw: *anyopaque, outcome: delivery.Outcome, meta: *const delivery.EnvelopeMeta) bool {
            const self: *@This() = @ptrCast(@alignCast(raw));
            switch (outcome) {
                .success => |ptr| {
                    const p: *Payload = @ptrCast(@alignCast(ptr));
                    const matches = meta.owner_slot == self.ctrl.owner_slot and
                        meta.owner_generation == self.ctrl.owner_generation and
                        self.ctrl.active_request != null and
                        self.ctrl.active_request.? == meta.attempt;
                    if (!matches) return false;
                    self.tags[self.len.*] = p.tag;
                    self.len.* += 1;
                    self.ctrl.active_request = null;
                    return true;
                },
                .failure => |reason| {
                    return self.ctrl.completeFailure(meta.owner_slot, meta.owner_generation, meta.attempt, reason);
                },
            }
        }
    };
    var dctx = DeliverCtx{ .ctrl = &ctrl, .tags = &accepted_tags, .len = &accepted_len };
    try std.testing.expectEqual(@as(usize, 3), ch.drain(&dctx, DeliverCtx.deliver));
    // Only the last value (tag 3 from gen 8) was accepted; zero stale announcements!
    try std.testing.expectEqualSlices(u32, &.{3}, accepted_tags[0..accepted_len]);
    try std.testing.expectEqual(@as(usize, 2), ch.stale_count);
    // All 3 payloads destroyed cleanly by the delivery channel!
    try std.testing.expectEqual(@as(usize, 3), ch.destroyed_count);
}

test "multi-window workspace deletion reconciles hidden window cleanly" {
    var g = graph_mod.Graph.init(std.testing.allocator);
    defer g.deinit();
    var scopes = scope_mod.ScopeTree.init(&g);
    defer scopes.deinit();

    const active_ws = try (try scopes.createRoot()).cell(?u32, 89);
    var win_a = try window_view.WindowView.init(&scopes, 1);
    defer win_a.deinit();
    var win_b = try window_view.WindowView.init(&scopes, 2);
    defer win_b.deinit();

    var view_a: ?u32 = null;
    var view_b: ?u32 = null;
    const Obs = struct {
        ws: cell_mod.Cell(?u32),
        out: *?u32,
        fn run(r: *reads_mod.Reads, s: @This()) anyerror!?graph_mod.CleanupFn {
            s.out.* = try r.get(s.ws);
            return null;
        }
    };
    const fx_a = try win_a.scope.effect(Obs{ .ws = active_ws, .out = &view_a }, Obs.run);
    const fx_b = try win_b.scope.effect(Obs{ .ws = active_ws, .out = &view_b }, Obs.run);
    try win_a.trackNode(ids.toNodeId(fx_a));
    try win_b.trackNode(ids.toNodeId(fx_b));
    _ = try g.runEffectIfNeeded(ids.toNodeId(fx_a));
    _ = try g.runEffectIfNeeded(ids.toNodeId(fx_b));

    win_b.hide();
    // Window A deletes the active workspace.
    _ = try batch.setAndFlush(&g, active_ws, null);
    win_b.markStaleIfHidden();
    try std.testing.expectEqual(@as(?u32, null), view_a);
    try std.testing.expectEqual(@as(?u32, 89), view_b);

    // Hidden Window B resumes and reconciles against null safely.
    try std.testing.expect(try win_b.show());
    try std.testing.expectEqual(@as(?u32, null), view_b);
    g.verifyInvariants();
}

test "one theme source fans out to 2000 subscribers and disposes cleanly" {
    var g = graph_mod.Graph.init(std.testing.allocator);
    defer g.deinit();
    var scopes = scope_mod.ScopeTree.init(&g);
    defer scopes.deinit();

    const model_root = try scopes.createRoot();
    const theme = try model_root.cell(u32, 1);

    const panel = try model_root.child(ids.Key.name("panel"));
    const Derived = struct {
        theme: cell_mod.Cell(u32),
        offset: u32,
        fn calc(r: *reads_mod.Reads, d: @This()) anyerror!u32 {
            return (try r.get(d.theme)) + d.offset;
        }
    };
    var last: memo_mod.Memo(u32) = undefined;
    for (0..2000) |i| {
        last = try panel.memo(u32, Derived{ .theme = theme, .offset = @intCast(i) }, Derived.calc);
        _ = try last.peek(&g);
    }
    const report_before = snapshot.inspect(&g);
    try std.testing.expectEqual(@as(usize, 2000), report_before.live_edges);
    try std.testing.expectEqual(@as(usize, 1), report_before.spilled_edge_lists);

    panel.dispose();
    const report_after = snapshot.inspect(&g);
    try std.testing.expectEqual(@as(usize, 0), report_after.live_edges);
    try std.testing.expectEqual(@as(usize, 1), report_after.live_nodes);
    g.verifyInvariants();
}

test "OOM during staged transaction preserves pre-operation state" {
    const backing = std.testing.allocator;
    var g = graph_mod.Graph.init(backing);
    defer g.deinit();

    const Big = struct { data: [64]u8 };
    var init_val: Big = .{ .data = @splat(1) };
    const cell = try cell_mod.Cell(Big).create(&g, init_val);

    // Swap graph allocator to a failing allocator for the staged write.
    var failing = utils.testing.FailingAllocator{ .child = backing, .fail_after = 0 };
    const saved = g.allocator;
    g.allocator = failing.allocator();
    {
        var tx = try tx_mod.Tx.begin(&g);
        defer tx.deinit();
        init_val.data[0] = 99;
        try std.testing.expectError(error.OutOfMemory, tx.set(cell, init_val));
    }
    g.allocator = saved;

    // Pre-operation value and revision remain untouched.
    try std.testing.expectEqual(@as(u8, 1), (try cell.peek(&g)).data[0]);
    try std.testing.expectEqual(@as(?u64, 1), cell.revision(&g));

    // A second normal mutation succeeds cleanly.
    init_val.data[0] = 42;
    _ = try batch.setAndFlush(&g, cell, init_val);
    try std.testing.expectEqual(@as(u8, 42), (try cell.peek(&g)).data[0]);
    try std.testing.expectEqual(@as(?u64, 2), cell.revision(&g));
    g.verifyInvariants();
}
