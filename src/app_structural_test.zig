//! Regression tests for live structural `v.read(...)` reactivity, scoped
//! subtree rebuilds, OOM rollback consistency, editable `TextField` + synthetic
//! IME protocol, and frontmost portal overlays through `UiRuntime`.
const std = @import("std");
const core = @import("core/root.zig");
const reactive = @import("reactive/root.zig");
const ui = @import("ui/root.zig");
const scene = @import("scene/root.zig");
const gpu = @import("gpu/root.zig");
const renderer_mod = @import("renderer/root.zig");
const app_mod = @import("app.zig");

const dummy_sig: renderer_mod.gpu_renderer.TargetSignature = .{
    .color_format = .rgba8,
    .depth_format = .depth,
    .sample_count = 1,
};

fn renderFrame(rt: anytype, t_ns: i64) !void {
    _ = try rt.prepareFrame(
        core.time.Instant.fromNs(t_ns),
        0.0,
        1.0,
        dummy_sig,
        480,
        360,
        scene.color_space.LinearPremul.black_opaque,
    );
    rt.promoteCandidate();
}

test "structural v.read updates title label automatically without manual needs_rebuild" {
    const TitleApp = struct {
        pub const Action = union(enum) { increment };
        graph: *reactive.Graph,
        count: reactive.Cell(i64),

        pub fn init(graph: *reactive.Graph) !@This() {
            return .{
                .graph = graph,
                .count = try reactive.Cell(i64).create(graph, 0),
            };
        }

        pub fn view(self: *@This(), v: *ui.View(Action)) !void {
            var root = try v.column(.root_col, .{ .gap = 12, .padding = core.geometry.Insets.all(20) });
            const title = if ((try v.read(self.count)) == 0) "Empty" else "Updated";
            try root.label(.title, title, .{ .role = .heading1 });
            try root.number(i64, .val, .{ .cell = self.count });
            try root.button(.inc, .{
                .label = "+",
                .width = .{ .px = 68 },
                .height = .{ .px = 48 },
                .activate = .increment,
            });
        }

        pub fn onAction(self: *@This(), action: Action) !void {
            if (action == .increment) {
                const cur = try self.count.peek(self.graph);
                _ = try reactive.batch.setAndFlush(self.graph, self.count, cur + 1);
            }
        }
    };

    var dev = try gpu.Device.init(std.testing.allocator, .{
        .backend = .dummy,
        .defaults = .{ .color_format = .rgba8, .depth_format = .depth },
    });
    defer dev.deinit();

    const rt = try app_mod.UiRuntime(TitleApp).create(std.testing.allocator, std.testing.io, &dev, 1, core.geometry.Size.init(480, 360));
    defer rt.destroy();
    try renderFrame(rt, 0);

    const title_m = (try rt.resolveMountByKey(.title)).?;
    try std.testing.expectEqualStrings("Empty", rt.host.tree.labelOf(title_m).?);
    try std.testing.expectEqual(@as(u64, 1), rt.stats.builder_runs);

    try rt.handleKey(.{ .code = .tab, .down = true });
    try rt.handleKey(.{ .code = .space, .down = true });
    try renderFrame(rt, 16_000_000);

    try std.testing.expectEqual(@as(i64, 1), try rt.app.count.peek(&rt.graph));
    try std.testing.expectEqualStrings("Updated", rt.host.tree.labelOf(title_m).?);
    try std.testing.expectEqual(@as(u64, 2), rt.stats.builder_runs);
}

test "structural reactivity: lazy memo suppression, untracked peek, batch coalescing, and branch switch" {
    const App = struct {
        pub const Action = union(enum) { noop };
        graph: *reactive.Graph,
        count: reactive.Cell(i64),
        untracked: reactive.Cell(i64),
        branch_flag: reactive.Cell(bool),
        branch_a: reactive.Cell(i64),
        branch_b: reactive.Cell(i64),
        is_positive: reactive.Memo(bool),

        fn computePositive(reads: *reactive.reads.Reads, c: reactive.Cell(i64)) anyerror!bool {
            return (try reads.get(c)) > 0;
        }

        pub fn init(graph: *reactive.Graph) !@This() {
            const count = try reactive.Cell(i64).create(graph, 0);
            return .{
                .graph = graph,
                .count = count,
                .untracked = try reactive.Cell(i64).create(graph, 100),
                .branch_flag = try reactive.Cell(bool).create(graph, true),
                .branch_a = try reactive.Cell(i64).create(graph, 1),
                .branch_b = try reactive.Cell(i64).create(graph, 2),
                .is_positive = try reactive.Memo(bool).create(graph, count, computePositive),
            };
        }

        pub fn view(self: *@This(), v: *ui.View(Action)) !void {
            var root = try v.column(.root, .{ .gap = 8 });
            const pos = try v.read(self.is_positive);
            _ = try v.peek(self.untracked); // must NOT subscribe!
            try root.label(.status, if (pos) "Positive" else "Zero", .{});
            const use_a = try v.read(self.branch_flag);
            const active_val = if (use_a) try v.read(self.branch_a) else try v.read(self.branch_b);
            var buf: [32]u8 = undefined;
            const txt = try std.fmt.bufPrint(&buf, "{s}:{d}", .{ if (use_a) "A" else "B", active_val });
            try root.label(.branch, txt, .{});
        }

        pub fn onAction(_: *@This(), _: Action) !void {}
    };

    var dev = try gpu.Device.init(std.testing.allocator, .{
        .backend = .dummy,
        .defaults = .{ .color_format = .rgba8, .depth_format = .depth },
    });
    defer dev.deinit();

    const rt = try app_mod.UiRuntime(App).create(std.testing.allocator, std.testing.io, &dev, 1, core.geometry.Size.init(480, 360));
    defer rt.destroy();
    try renderFrame(rt, 0);
    try std.testing.expectEqual(@as(u64, 1), rt.stats.builder_runs);

    // 1. Mutating an untracked `v.peek` cell never schedules a rebuild.
    _ = try reactive.batch.setAndFlush(&rt.graph, rt.app.untracked, 200);
    try renderFrame(rt, 16_000_000);
    try std.testing.expectEqual(@as(u64, 1), rt.stats.builder_runs);

    // 2. Lazy memo transition false -> true rebuilds once.
    _ = try reactive.batch.setAndFlush(&rt.graph, rt.app.count, 1);
    try renderFrame(rt, 32_000_000);
    try std.testing.expectEqual(@as(u64, 2), rt.stats.builder_runs);
    try std.testing.expectEqualStrings("Positive", rt.host.tree.labelOf((try rt.resolveMountByKey(.status)).?).?);

    // 3. Equal-value memo suppression: 1 -> 2 keeps `is_positive == true`, zero rebuild!
    _ = try reactive.batch.setAndFlush(&rt.graph, rt.app.count, 2);
    try renderFrame(rt, 48_000_000);
    try std.testing.expectEqual(@as(u64, 2), rt.stats.builder_runs);

    // 4. Multi-write transaction coalescing: 3 writes -> 1 rebuild.
    const BatchCtx = struct {
        flag: reactive.Cell(bool),
        a: reactive.Cell(i64),
        b: reactive.Cell(i64),
        fn apply(tx: *reactive.tx.Tx, c: @This()) anyerror!void {
            try tx.set(c.a, 10);
            try tx.set(c.b, 20);
            try tx.set(c.flag, false); // switches branch A -> B
        }
    };
    _ = try reactive.batch.runBatch(&rt.graph, BatchCtx{
        .flag = rt.app.branch_flag,
        .a = rt.app.branch_a,
        .b = rt.app.branch_b,
    }, BatchCtx.apply);
    try renderFrame(rt, 64_000_000);
    try std.testing.expectEqual(@as(u64, 3), rt.stats.builder_runs);
    try std.testing.expectEqualStrings("B:20", rt.host.tree.labelOf((try rt.resolveMountByKey(.branch)).?).?);

    // 5. Dynamic read-set replacement: old branch `branch_a` no longer triggers rebuild!
    _ = try reactive.batch.setAndFlush(&rt.graph, rt.app.branch_a, 999);
    try renderFrame(rt, 80_000_000);
    try std.testing.expectEqual(@as(u64, 3), rt.stats.builder_runs);

    // New branch `branch_b` DOES trigger rebuild!
    _ = try reactive.batch.setAndFlush(&rt.graph, rt.app.branch_b, 42);
    try renderFrame(rt, 96_000_000);
    try std.testing.expectEqual(@as(u64, 4), rt.stats.builder_runs);
    try std.testing.expectEqualStrings("B:42", rt.host.tree.labelOf((try rt.resolveMountByKey(.branch)).?).?);
}

test "v.scope isolates sibling rebuilds and cleans up reactive observers on unmount" {
    const ScopedApp = struct {
        pub const Action = union(enum) { hit };
        graph: *reactive.Graph,
        show_results: reactive.Cell(bool),
        results_rev: reactive.Cell(i64),
        sidebar_rev: reactive.Cell(i64),
        sidebar_builds: u64 = 0,
        detail_builds: u64 = 0,
        results_builds: u64 = 0,

        pub fn init(graph: *reactive.Graph) !@This() {
            return .{
                .graph = graph,
                .show_results = try reactive.Cell(bool).create(graph, true),
                .results_rev = try reactive.Cell(i64).create(graph, 0),
                .sidebar_rev = try reactive.Cell(i64).create(graph, 0),
            };
        }

        fn buildSidebar(self: *@This(), v: *ui.View(Action)) !void {
            self.sidebar_builds += 1;
            const r = try v.read(self.sidebar_rev);
            var buf: [24]u8 = undefined;
            try v.label(.sidebar_lbl, try std.fmt.bufPrint(&buf, "side:{d}", .{r}), .{});
        }

        fn buildDetail(self: *@This(), v: *ui.View(Action)) !void {
            self.detail_builds += 1;
            try v.label(.detail_lbl, "static detail", .{});
        }

        fn buildResults(self: *@This(), v: *ui.View(Action)) !void {
            self.results_builds += 1;
            const r = try v.read(self.results_rev);
            var buf: [24]u8 = undefined;
            try v.label(.results_lbl, try std.fmt.bufPrint(&buf, "res:{d}", .{r}), .{});
        }

        pub fn view(self: *@This(), v: *ui.View(Action)) !void {
            var root = try v.row(.root, .{ .gap = 8 });
            try root.scope(.sidebar_scope, .{ .width = .{ .px = 120 } }, @This(), self, buildSidebar);
            try root.scope(.detail_scope, .{ .width = .{ .px = 120 } }, @This(), self, buildDetail);
            if (try v.read(self.show_results)) {
                try root.scope(.results_scope, .{ .width = .{ .px = 180 } }, @This(), self, buildResults);
            }
        }

        pub fn onAction(_: *@This(), _: Action) !void {}
    };

    var dev = try gpu.Device.init(std.testing.allocator, .{
        .backend = .dummy,
        .defaults = .{ .color_format = .rgba8, .depth_format = .depth },
    });
    defer dev.deinit();

    const rt = try app_mod.UiRuntime(ScopedApp).create(std.testing.allocator, std.testing.io, &dev, 1, core.geometry.Size.init(480, 360));
    defer rt.destroy();
    try renderFrame(rt, 0);

    try std.testing.expectEqual(@as(u64, 1), rt.stats.builder_runs);
    try std.testing.expectEqual(@as(u64, 1), rt.app.sidebar_builds);
    try std.testing.expectEqual(@as(u64, 1), rt.app.detail_builds);
    try std.testing.expectEqual(@as(u64, 1), rt.app.results_builds);

    const edges_with_results = rt.graph.edges.subsOf(rt.app.results_rev.nodeId().slot).len;
    try std.testing.expectEqual(@as(usize, 1), edges_with_results);

    // Mutate cell read ONLY in `.results_scope`: root, sidebar, and detail MUST NOT rebuild!
    _ = try reactive.batch.setAndFlush(&rt.graph, rt.app.results_rev, 7);
    try renderFrame(rt, 16_000_000);
    try std.testing.expectEqual(@as(u64, 1), rt.stats.builder_runs);
    try std.testing.expectEqual(@as(u64, 1), rt.app.sidebar_builds);
    try std.testing.expectEqual(@as(u64, 1), rt.app.detail_builds);
    try std.testing.expectEqual(@as(u64, 2), rt.app.results_builds);
    try std.testing.expectEqualStrings("res:7", rt.host.tree.labelOf((try rt.resolveMountByKey(.results_lbl)).?).?);

    // Unmount `.results_scope`: zero stale reactive observers left on `results_rev`!
    _ = try reactive.batch.setAndFlush(&rt.graph, rt.app.show_results, false);
    try renderFrame(rt, 32_000_000);
    try std.testing.expectEqual(@as(usize, 0), rt.graph.edges.subsOf(rt.app.results_rev.nodeId().slot).len);
    const pruned_before = rt.stats.scopes_pruned;
    try std.testing.expect(pruned_before >= 1);

    // Mutating `results_rev` after unmount triggers zero rebuilds!
    const builds_before = rt.app.results_builds;
    _ = try reactive.batch.setAndFlush(&rt.graph, rt.app.results_rev, 99);
    try renderFrame(rt, 48_000_000);
    try std.testing.expectEqual(builds_before, rt.app.results_builds);
}

test "dynamic handler swap, stale press cancel, and OOM rollback keep previous UI and subscriptions intact" {
    const SwapApp = struct {
        pub const Action = union(enum) { act_a, act_b };
        graph: *reactive.Graph,
        mode: reactive.Cell(bool),
        fired_a: u32 = 0,
        fired_b: u32 = 0,

        pub fn init(graph: *reactive.Graph) !@This() {
            return .{
                .graph = graph,
                .mode = try reactive.Cell(bool).create(graph, true),
            };
        }

        pub fn view(self: *@This(), v: *ui.View(Action)) !void {
            var root = try v.column(.root, .{ .gap = 8, .padding = core.geometry.Insets.all(10) });
            if (try v.read(self.mode)) {
                try root.button(.btn_a, .{ .label = "Action A", .width = .{ .px = 140 }, .height = .{ .px = 40 }, .activate = .act_a });
            } else {
                try root.button(.btn_b, .{ .label = "Action B", .width = .{ .px = 140 }, .height = .{ .px = 40 }, .activate = .act_b });
            }
        }

        pub fn onAction(self: *@This(), a: Action) !void {
            switch (a) {
                .act_a => self.fired_a += 1,
                .act_b => self.fired_b += 1,
            }
        }
    };

    var dev = try gpu.Device.init(std.testing.allocator, .{
        .backend = .dummy,
        .defaults = .{ .color_format = .rgba8, .depth_format = .depth },
    });
    defer dev.deinit();

    const rt = try app_mod.UiRuntime(SwapApp).create(std.testing.allocator, std.testing.io, &dev, 1, core.geometry.Size.init(480, 360));
    defer rt.destroy();
    try renderFrame(rt, 0);

    // Press down on `btn_a`, then swap to `btn_b` BEFORE releasing (stale press!).
    try rt.handlePointer(.{ .kind = .down, .position = core.geometry.Point.init(40, 25), .button = 0 });
    _ = try reactive.batch.setAndFlush(&rt.graph, rt.app.mode, false);
    try renderFrame(rt, 16_000_000);
    try rt.handlePointer(.{ .kind = .up, .position = core.geometry.Point.init(40, 25), .button = 0 });
    try std.testing.expectEqual(@as(u32, 0), rt.app.fired_a);
    try std.testing.expectEqual(@as(u32, 0), rt.app.fired_b);

    // Fresh click on `btn_b` invokes new handler.
    try rt.handlePointer(.{ .kind = .down, .position = core.geometry.Point.init(40, 25), .button = 0 });
    try rt.handlePointer(.{ .kind = .up, .position = core.geometry.Point.init(40, 25), .button = 0 });
    try std.testing.expectEqual(@as(u32, 1), rt.app.fired_b);

    // Verify OOM during `rebuildAndCommit` keeps previous live UI and subscriptions intact.
    var failing = std.testing.FailingAllocator.init(std.testing.allocator, .{ .fail_index = 0 });
    const saved_alloc = rt.allocator;
    const saved_staged_alloc = rt.host.staged.allocator;
    rt.allocator = failing.allocator();
    rt.host.staged.allocator = failing.allocator();
    const oom_res = rt.rebuildAndCommit();
    rt.allocator = saved_alloc;
    rt.host.staged.allocator = saved_staged_alloc;
    try std.testing.expectError(error.OutOfMemory, oom_res);
    // Live tree still has `btn_b` and its handler still works!
    try std.testing.expect((try rt.resolveMountByKey(.btn_b)) != null);
    try rt.handlePointer(.{ .kind = .down, .position = core.geometry.Point.init(40, 25), .button = 0 });
    try rt.handlePointer(.{ .kind = .up, .position = core.geometry.Point.init(40, 25), .button = 0 });
    try std.testing.expectEqual(@as(u32, 2), rt.app.fired_b);
    // Previous reactive subscription is still live!
    _ = try reactive.batch.setAndFlush(&rt.graph, rt.app.mode, true);
    try renderFrame(rt, 32_000_000);
    try std.testing.expect((try rt.resolveMountByKey(.btn_a)) != null);
}

test "TextField editing, Space, UTF-8, clipboard, undo/redo, reveal, hit-to-caret, drag select, synthetic IME, and v.input" {
    const EditorApp = struct {
        pub const Action = union(enum) { query_changed, submit, cancel };
        last_query_buf: [128]u8 = undefined,
        last_query_len: usize = 0,
        submitted: u32 = 0,
        cancelled: u32 = 0,

        pub fn init(_: *reactive.Graph) !@This() {
            return .{};
        }

        pub fn view(_: *@This(), v: *ui.View(Action)) !void {
            var root = try v.column(.root, .{ .gap = 10, .padding = core.geometry.Insets.all(12) });
            try root.textField(.search, .{
                .placeholder = "Search files...",
                .width = .{ .px = 140 },
                .height = .{ .px = 36 },
                .font_size = 14,
                .change = .query_changed,
                .submit = .submit,
                .cancel = .cancel,
            });
            try root.input(.legacy, "Legacy input", true);
        }

        pub fn onAction(self: *@This(), a: Action) !void {
            switch (a) {
                .submit => self.submitted += 1,
                .cancel => self.cancelled += 1,
                .query_changed => {},
            }
        }

        pub fn onTextChange(self: *@This(), a: Action, text: []const u8) !void {
            if (a == .query_changed) {
                const n = @min(text.len, self.last_query_buf.len);
                @memcpy(self.last_query_buf[0..n], text[0..n]);
                self.last_query_len = n;
            }
        }
    };

    var dev = try gpu.Device.init(std.testing.allocator, .{
        .backend = .dummy,
        .defaults = .{ .color_format = .rgba8, .depth_format = .depth },
    });
    defer dev.deinit();

    const rt = try app_mod.UiRuntime(EditorApp).create(std.testing.allocator, std.testing.io, &dev, 1, core.geometry.Size.init(480, 360));
    defer rt.destroy();
    try renderFrame(rt, 0);

    // Focus `.search` via Tab.
    try rt.handleKey(.{ .code = .tab, .down = true });
    try std.testing.expect(rt.isInputFocused());
    try std.testing.expect(rt.ime_state_changed);

    // Insert UTF-8 including multibyte 'é' and ' ' via `.char`, verifying Space key does NOT double-insert or submit.
    for ([_]u21{ 'c', 'a', 'f', 0x00e9, ' ', 'o', 'k' }) |cp| {
        try rt.handleChar(cp);
    }
    try rt.handleKey(.{ .code = .space, .down = true });
    try std.testing.expectEqualStrings("café ok", (try rt.fieldTextOf(.search)).?);
    try std.testing.expectEqualStrings("café ok", rt.app.last_query_buf[0..rt.app.last_query_len]);
    try std.testing.expectEqual(@as(u32, 0), rt.app.submitted);

    // Synthetic IME preedit: Enter commits preedit WITHOUT firing `.submit`; Escape cancels WITHOUT firing `.cancel`.
    rt.handlePreeditReset();
    try rt.handlePreeditChar(0x65e5); // '日'
    rt.handlePreeditCursor(.{ 1, 1 });
    try std.testing.expectEqualStrings("日", (try rt.fieldPreeditOf(.search)).?);
    try rt.handleKey(.{ .code = .escape, .down = true });
    try std.testing.expectEqualStrings("", (try rt.fieldPreeditOf(.search)).?);
    try std.testing.expectEqual(@as(u32, 0), rt.app.cancelled);

    rt.handlePreeditReset();
    try rt.handlePreeditChar(0x672c); // '本'
    try rt.handleKey(.{ .code = .enter, .down = true });
    try std.testing.expectEqualStrings("café ok本", (try rt.fieldTextOf(.search)).?);
    try std.testing.expectEqual(@as(u32, 0), rt.app.submitted);

    // Normal Backspace deletes '本' as one codepoint/grapheme safely.
    try rt.handleKey(.{ .code = .backspace, .down = true });
    try std.testing.expectEqualStrings("café ok", (try rt.fieldTextOf(.search)).?);

    // Home, Shift+Right x2, Ctrl+C, End, Ctrl+V -> duplicates "ca".
    try rt.handleKey(.{ .code = .home, .down = true });
    try rt.handleKey(.{ .code = .arrow_right, .shift = true, .down = true });
    try rt.handleKey(.{ .code = .arrow_right, .shift = true, .down = true });
    try rt.handleKey(.{ .code = .key_c, .ctrl = true, .down = true });
    try rt.handleKey(.{ .code = .end, .down = true });
    try rt.handleKey(.{ .code = .key_v, .ctrl = true, .down = true });
    try std.testing.expectEqualStrings("café okca", (try rt.fieldTextOf(.search)).?);

    // Undo / Redo.
    try rt.handleKey(.{ .code = .key_z, .ctrl = true, .down = true });
    try std.testing.expectEqualStrings("café ok", (try rt.fieldTextOf(.search)).?);
    try rt.handleKey(.{ .code = .key_y, .ctrl = true, .down = true });
    try std.testing.expectEqualStrings("café okca", (try rt.fieldTextOf(.search)).?);

    // Live semantic `value_text` reflects latest committed text after frame publish.
    try renderFrame(rt, 16_000_000);
    const search_m = (try rt.resolveMountByKey(.search)).?;
    var found_val_text = false;
    for (rt.host.a11y.currentNodes()) |sn| {
        if (sn.mount.eql(search_m) and sn.role == .text_input) {
            if (sn.value_text.isValid()) {
                if (rt.host.tree.texts.get(sn.value_text)) |vt| {
                    try std.testing.expectEqualStrings("café okca", vt);
                    found_val_text = true;
                }
            }
        }
    }
    try std.testing.expect(found_val_text);

    // Pointer hit-to-caret and drag selection using shaped Cozmic glyph coordinates.
    try rt.handlePointer(.{ .kind = .down, .position = core.geometry.Point.init(20, 28), .button = 0 });
    try rt.handlePointer(.{ .kind = .move, .position = core.geometry.Point.init(90, 28), .button = 0 });
    try rt.handlePointer(.{ .kind = .up, .position = core.geometry.Point.init(90, 28), .button = 0 });
    const f_entry = rt.fields.getConst(search_m).?;
    try std.testing.expect(f_entry.field.hasSelection());

    // Long query triggers horizontal caret reveal (`scroll_x > 0`).
    try rt.handleKey(.{ .code = .end, .down = true });
    for ("_very_long_segment_for_horizontal_reveal_check") |ch| {
        try rt.handleChar(ch);
    }
    try renderFrame(rt, 32_000_000);
    try std.testing.expect((try rt.fieldScrollXOf(.search)) > 0.0);

    // Focus loss cancels active preedit safely.
    rt.handlePreeditReset();
    try rt.handlePreeditChar('z');
    try rt.handleKey(.{ .code = .tab, .down = true }); // moves focus to `.legacy`
    try std.testing.expectEqualStrings("", (try rt.fieldPreeditOf(.search)).?);

    // Existing `v.input` still edits cleanly.
    try rt.handleChar('h');
    try rt.handleChar('i');
    try std.testing.expectEqualStrings("hi", (try rt.fieldTextOf(.legacy)).?);
}

test "portal overlay escapes clipped scroll, restores focus on Escape, consumes outside release, and scopes duplicate keys" {
    const PortalApp = struct {
        pub const Action = union(enum) { open_cmd, close_cmd, bg_clicked, popup_clicked, reorder_results };
        graph: *reactive.Graph,
        popup_open: reactive.Cell(bool),
        flipped: reactive.Cell(bool),
        bg_clicks: u32 = 0,
        popup_clicks: u32 = 0,

        pub fn init(graph: *reactive.Graph) !@This() {
            return .{
                .graph = graph,
                .popup_open = try reactive.Cell(bool).create(graph, false),
                .flipped = try reactive.Cell(bool).create(graph, false),
            };
        }

        fn buildResults(self: *@This(), v: *ui.View(Action)) !void {
            const flip = try v.read(self.flipped);
            var list = try v.scroll(.res_scroll, .{ .width = .{ .px = 260 }, .height = .{ .px = 120 }, .clip = .bounds, .gap = 4 });
            try list.label(.title, if (flip) "Results Flipped" else "Results Normal", .{});
            try list.button(.open_btn, .{ .label = "Open Cmd", .width = .{ .px = 120 }, .height = .{ .px = 36 }, .activate = .open_cmd });
            if (try v.read(self.popup_open)) {
                var pop = try list.portalOverlay(.cmd_popup, .{
                    .width = .{ .px = 240 },
                    .height = .{ .px = 120 },
                    .background = .{ .fixed = .{ .r = 0.1, .g = 0.14, .b = 0.2, .a = 1.0 } },
                    .padding = core.geometry.Insets.all(12),
                    .gap = 8,
                }, .close_cmd);
                try pop.label(.title, "Popup Title", .{});
                try pop.button(.action_btn, .{ .label = "Run Command", .width = .{ .px = 160 }, .height = .{ .px = 36 }, .activate = .popup_clicked });
            }
        }

        pub fn view(self: *@This(), v: *ui.View(Action)) !void {
            var root = try v.column(.root, .{ .gap = 8, .padding = core.geometry.Insets.all(10) });
            try root.textField(.editor, .{ .placeholder = "Keep me", .width = .{ .px = 200 }, .height = .{ .px = 36 } });
            try root.button(.bg_btn, .{ .label = "Background", .width = .{ .px = 200 }, .height = .{ .px = 40 }, .activate = .bg_clicked });
            try root.scope(.results_scope, .{}, @This(), self, buildResults);
        }

        pub fn onAction(self: *@This(), a: Action) !void {
            switch (a) {
                .open_cmd => _ = try reactive.batch.setAndFlush(self.graph, self.popup_open, true),
                .close_cmd => _ = try reactive.batch.setAndFlush(self.graph, self.popup_open, false),
                .bg_clicked => self.bg_clicks += 1,
                .popup_clicked => self.popup_clicks += 1,
                .reorder_results => {
                    const cur = try self.flipped.peek(self.graph);
                    _ = try reactive.batch.setAndFlush(self.graph, self.flipped, !cur);
                },
            }
        }
    };

    var dev = try gpu.Device.init(std.testing.allocator, .{
        .backend = .dummy,
        .defaults = .{ .color_format = .rgba8, .depth_format = .depth },
    });
    defer dev.deinit();

    const rt = try app_mod.UiRuntime(PortalApp).create(std.testing.allocator, std.testing.io, &dev, 1, core.geometry.Size.init(480, 360));
    defer rt.destroy();
    try renderFrame(rt, 0);

    // Type into `.editor`, then reorder sibling `.results_scope`: editor text survives!
    try rt.handleKey(.{ .code = .tab, .down = true });
    try rt.handleChar('k');
    try rt.handleChar('e');
    try rt.handleChar('p');
    _ = try reactive.batch.setAndFlush(&rt.graph, rt.app.flipped, true);
    try renderFrame(rt, 16_000_000);
    try std.testing.expectEqualStrings("kep", (try rt.fieldTextOf(.editor)).?);

    // Focus `.open_btn`, open popup, verify Escape dismisses and restores focus to `.open_btn`.
    const open_m = (try rt.resolveMountByKey(.open_btn)).?;
    _ = rt.host.focus.setFocus(&rt.host.tree, open_m);
    _ = try reactive.batch.setAndFlush(&rt.graph, rt.app.popup_open, true);
    try renderFrame(rt, 32_000_000);
    try std.testing.expect(rt.hasOpenOverlay());

    // Duplicate `.title` key across `.res_scroll` and `.cmd_popup`: global lookup errors, path lookup is exact!
    try std.testing.expectError(error.AmbiguousKey, rt.resolveMountByKey(.title));
    const res_title = rt.resolveMountByPath(&.{ ui.ids.Key.name("root"), ui.ids.Key.name("results_scope"), ui.ids.Key.name("res_scroll"), ui.ids.Key.name("title") }).?;
    const pop_title = rt.resolveMountByPath(&.{ ui.ids.Key.name("root"), ui.ids.Key.name("results_scope"), ui.ids.Key.name("res_scroll"), ui.ids.Key.name("cmd_popup"), ui.ids.Key.name("title") }).?;
    try std.testing.expectEqualStrings("Results Flipped", rt.host.tree.labelOf(res_title).?);
    try std.testing.expectEqualStrings("Popup Title", rt.host.tree.labelOf(pop_title).?);

    // Escape closes overlay and restores focus to `.open_btn`.
    try rt.handleKey(.{ .code = .escape, .down = true });
    try renderFrame(rt, 48_000_000);
    try std.testing.expect(!rt.hasOpenOverlay());
    try std.testing.expect(rt.host.focus.current().eql(open_m));

    // Reopen and click OUTSIDE over `.bg_btn` (at x=40, y=68): dismisses overlay AND swallows release!
    _ = try reactive.batch.setAndFlush(&rt.graph, rt.app.popup_open, true);
    try renderFrame(rt, 64_000_000);
    try std.testing.expect(rt.hasOpenOverlay());
    try rt.handlePointer(.{ .kind = .down, .position = core.geometry.Point.init(40, 68), .button = 0 });
    try rt.handlePointer(.{ .kind = .up, .position = core.geometry.Point.init(40, 68), .button = 0 });
    try renderFrame(rt, 80_000_000);
    try std.testing.expect(!rt.hasOpenOverlay());
    try std.testing.expectEqual(@as(u32, 0), rt.app.bg_clicks);
}

test "audit scheduler first append failure after successful binding creation" {
    var graph = reactive.Graph.init(std.testing.allocator);
    defer graph.deinit();
    var failing = std.testing.FailingAllocator.init(std.testing.allocator, .{ .fail_index = 0 });
    var scheduler = app_mod.structural.StructuralScheduler.init(failing.allocator());
    defer scheduler.deinit(&graph);
    try std.testing.expectError(error.OutOfMemory, scheduler.ensureScope(&graph, ui.ids.MountId.init(1, 1), true, null, null));
}
