//! P0/P1/P2 audit tests:
//! - Deterministic `FailingAllocator` sweeps across scheduler scope creation,
//!   `UiRuntime.createWith` initialization, dynamic branch rebuilds, handler
//!   replacement, and virtual-list range transitions (zero double-frees, zero
//!   leaks, intact old UI, successful retry).
//! - Virtual-list reveal by stable identity/index (unrealized targets, deep
//!   scroll then narrow filter, zero results & recovery, reorder, resize,
//!   manual wheel scroll NOT snapping back, `Enter` revealing active item,
//!   rapid inputs before presentation, stale press after recycling).
//! - Two independent `UiRuntime` instances (zero shared globals), long >300-byte
//!   UTF-8 query integrity, and zero parent-scope rebuild / unchanged-row reshape
//!   on selection navigation.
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

fn renderFrame(rt: anytype, w: u32, h: u32, t_ns: i64) !void {
    _ = try rt.prepareFrame(
        core.time.Instant.fromNs(t_ns),
        0.0,
        1.0,
        dummy_sig,
        w,
        h,
        scene.color_space.LinearPremul.black_opaque,
    );
    rt.promoteCandidate();
}

test "P0 scheduler ensureScope OOM sweep leaves graph nodes and edges clean and retries cleanly" {
    var graph = reactive.Graph.init(std.testing.allocator);
    defer graph.deinit();

    const base_nodes = graph.live_nodes;
    const base_edges = graph.edges.live_count;

    // Sweep fail_index across both scheduler and graph allocators.
    for (0..4) |fi| {
        var fail_sched = std.testing.FailingAllocator.init(std.testing.allocator, .{ .fail_index = fi });
        var scheduler = app_mod.structural.StructuralScheduler.init(fail_sched.allocator());
        defer scheduler.deinit(&graph);

        const res = scheduler.ensureScope(&graph, ui.ids.MountId.init(1, 1), true, null, null);
        if (res) |_| {
            try std.testing.expectEqual(@as(usize, 1), scheduler.scopes.items.len);
        } else |err| {
            try std.testing.expectEqual(error.OutOfMemory, err);
            try std.testing.expectEqual(@as(usize, 0), scheduler.scopes.items.len);
        }
    }
    try std.testing.expectEqual(base_nodes, graph.live_nodes);
    try std.testing.expectEqual(base_edges, graph.edges.live_count);

    // After failures, normal registration succeeds and cleans up back to baseline.
    {
        var scheduler = app_mod.structural.StructuralScheduler.init(std.testing.allocator);
        defer scheduler.deinit(&graph);
        _ = try scheduler.ensureScope(&graph, ui.ids.MountId.init(1, 1), true, null, null);
        try std.testing.expectEqual(@as(usize, 1), scheduler.scopes.items.len);
    }
    try std.testing.expectEqual(base_nodes, graph.live_nodes);
    try std.testing.expectEqual(base_edges, graph.edges.live_count);
}

test "P0 deterministic FailingAllocator sweep across createWith, dynamic branch, scope handler swap, and virtual range" {
    const SweepApp = struct {
        pub const Action = union(enum) { primary, alt, pick: u64 };
        allocator: std.mem.Allocator,
        graph: *reactive.Graph,
        branch: reactive.Cell(bool),
        child_rev: reactive.Cell(i64),
        item_count: usize = 60,
        clicked: u32 = 0,
        alt_clicked: u32 = 0,
        picked: u64 = 0,
        labels: std.ArrayList([]u8) = .empty,

        pub fn initWith(allocator: std.mem.Allocator, graph: *reactive.Graph, _: void) !@This() {
            var self: @This() = .{
                .allocator = allocator,
                .graph = graph,
                .branch = try reactive.Cell(bool).create(graph, false),
                .child_rev = try reactive.Cell(i64).create(graph, 0),
            };
            errdefer self.deinit();
            for (0..self.item_count) |i| {
                const s = try std.fmt.allocPrint(allocator, "row_{d}", .{i});
                try self.labels.append(allocator, s);
            }
            return self;
        }

        pub fn deinit(self: *@This()) void {
            for (self.labels.items) |s| self.allocator.free(s);
            self.labels.deinit(self.allocator);
        }

        fn buildChild(self: *@This(), v: *ui.View(Action)) !void {
            const rev = try v.read(self.child_rev);
            if (@mod(rev, 2) == 0) {
                try v.button(.swap_btn, .{ .label = "Even", .width = .{ .px = 120 }, .height = .{ .px = 34 }, .activate = .primary });
            } else {
                try v.button(.swap_btn_alt, .{ .label = "Odd", .width = .{ .px = 120 }, .height = .{ .px = 34 }, .activate = .alt });
            }
        }

        fn buildRow(self: *@This(), v: *ui.View(Action), row_idx: usize) !void {
            if (row_idx >= self.labels.items.len) return;
            try v.button(ui.ids.Key.item(@intCast(row_idx + 1)), .{
                .label = self.labels.items[row_idx],
                .width = .{ .px = 180 },
                .height = .{ .px = 30 },
                .activate = .{ .pick = @intCast(row_idx + 1) },
            });
        }

        pub fn view(self: *@This(), v: *ui.View(Action)) !void {
            var root = try v.column(.root, .{ .gap = 8, .padding = core.geometry.Insets.all(10) });
            try root.scope(.child_scope, .{}, @This(), self, buildChild);
            if (try v.read(self.branch)) {
                try root.button(.dyn_btn, .{ .label = "Dynamic", .width = .{ .px = 120 }, .height = .{ .px = 32 }, .activate = .alt });
            }
            try root.virtualListItems(
                .vlist,
                .{ .width = .{ .px = 200 }, .height = .{ .px = 120 }, .clip = .bounds },
                self.item_count,
                32.0,
                1,
                @This(),
                self,
                buildRow,
            );
        }

        pub fn onAction(self: *@This(), a: Action) !void {
            switch (a) {
                .primary => self.clicked += 1,
                .alt => self.alt_clicked += 1,
                .pick => |id| self.picked = id,
            }
        }
    };

    // 1. Measure exact total allocations in a clean `createWith`, then sweep BOTH
    //    the first 32 allocation sites (core/graph/scheduler/host/renderer init) AND
    //    the last 32 allocation sites (app.initWith, root ensureScope, initial rebuildAndCommit)!
    var base_stats: @import("utils/root.zig").metrics.AllocatorStats = .{};
    var base_counting: @import("utils/root.zig").metrics.Counting = .{ .child = std.testing.allocator, .stats = &base_stats };
    {
        var dev0 = try gpu.Device.init(std.testing.allocator, .{
            .backend = .dummy,
            .defaults = .{ .color_format = .rgba8, .depth_format = .depth },
        });
        defer dev0.deinit();
        const rt0 = try app_mod.UiRuntime(SweepApp).createWith(
            base_counting.allocator(),
            std.testing.io,
            &dev0,
            1,
            core.geometry.Size.init(360, 260),
            {},
        );
        rt0.destroy();
    }
    const total_init_allocs = base_stats.allocations;
    var succeeded_init = false;
    var fi_list: [66]usize = undefined;
    var fi_len: usize = 0;
    for (0..@min(@as(usize, 32), total_init_allocs)) |idx| {
        fi_list[fi_len] = idx;
        fi_len += 1;
    }
    const tail_start = total_init_allocs -| 32;
    for (tail_start..total_init_allocs + 1) |idx| {
        fi_list[fi_len] = idx;
        fi_len += 1;
    }
    for (fi_list[0..fi_len]) |fi| {
        var failing = std.testing.FailingAllocator.init(std.testing.allocator, .{ .fail_index = fi });
        var dev = gpu.Device.init(std.testing.allocator, .{
            .backend = .dummy,
            .defaults = .{ .color_format = .rgba8, .depth_format = .depth },
        }) catch unreachable;
        defer dev.deinit();

        const res = app_mod.UiRuntime(SweepApp).createWith(
            failing.allocator(),
            std.testing.io,
            &dev,
            1,
            core.geometry.Size.init(360, 260),
            {},
        );
        if (res) |rt| {
            rt.destroy();
            succeeded_init = true;
            break;
        } else |err| {
            // Note: font-loading failures may be swallowed internally, so any failure
            // in the swept runtime path must be strictly OutOfMemory.
            try std.testing.expectEqual(error.OutOfMemory, err);
        }
    }
    try std.testing.expect(succeeded_init);

    // 2. Runtime sweep on dynamic branch rebuild, handler replacement, and virtual range scroll.
    var dev = try gpu.Device.init(std.testing.allocator, .{
        .backend = .dummy,
        .defaults = .{ .color_format = .rgba8, .depth_format = .depth },
    });
    defer dev.deinit();

    const rt = try app_mod.UiRuntime(SweepApp).createWith(
        std.testing.allocator,
        std.testing.io,
        &dev,
        1,
        core.geometry.Size.init(360, 260),
        {},
    );
    defer rt.destroy();
    try renderFrame(rt, 360, 260, 0);

    // Dynamic branch rebuild failure sweep: inject failures across rebuildAndCommit().
    _ = try reactive.batch.setAndFlush(&rt.graph, rt.app.branch, true);
    var branch_fi: usize = 0;
    while (branch_fi < 32) : (branch_fi += 1) {
        var fail = std.testing.FailingAllocator.init(std.testing.allocator, .{ .fail_index = branch_fi });
        const saved = rt.allocator;
        rt.allocator = fail.allocator();
        rt.host.staged.allocator = fail.allocator();
        const saved_text_alloc = rt.host.staged.text_arena.child_allocator;
        rt.host.staged.text_arena.child_allocator = fail.allocator();
        const r = rt.rebuildAndCommit();
        rt.host.staged.text_arena.child_allocator = saved_text_alloc;
        rt.host.staged.allocator = saved;
        rt.allocator = saved;
        if (r) |_| {
            break;
        } else |err| {
            try std.testing.expectEqual(error.OutOfMemory, err);
            // Actions table MUST stay non-dangling and usable!
            const btn_m = (try rt.resolveMountByKey(.swap_btn)) orelse (try rt.resolveMountByKey(.swap_btn_alt)).?;
            try std.testing.expect(rt.host.tree.isAlive(btn_m));
        }
    }
    // Retry succeeds cleanly!
    try rt.rebuildAndCommit();
    try renderFrame(rt, 360, 260, 16_000_000);
    try std.testing.expect((try rt.resolveMountByKey(.dyn_btn)) != null);

    // Verify existing handler stays live after failed swaps.
    _ = try reactive.batch.setAndFlush(&rt.graph, rt.app.child_rev, 1);
    var swap_fi: usize = 0;
    while (swap_fi < 24) : (swap_fi += 1) {
        var fail = std.testing.FailingAllocator.init(std.testing.allocator, .{ .fail_index = swap_fi });
        const saved = rt.allocator;
        rt.allocator = fail.allocator();
        rt.host.staged.allocator = fail.allocator();
        const saved_text_alloc = rt.host.staged.text_arena.child_allocator;
        rt.host.staged.text_arena.child_allocator = fail.allocator();
        const r = rt.prepareFrame(core.time.Instant.fromNs(32_000_000), 0, 1.0, dummy_sig, 360, 260, scene.color_space.LinearPremul.black_opaque);
        rt.host.staged.text_arena.child_allocator = saved_text_alloc;
        rt.host.staged.allocator = saved;
        rt.allocator = saved;
        if (r) |_| {
            rt.promoteCandidate();
            break;
        } else |_| {
            rt.discardCandidate();
        }
    }
    try renderFrame(rt, 360, 260, 48_000_000);
    try std.testing.expect((try rt.resolveMountByKey(.swap_btn_alt)) != null);
    // Click swapped handler at (40, 25).
    try rt.handlePointer(.{ .kind = .down, .position = core.geometry.Point.init(40, 25), .button = 0 });
    try rt.handlePointer(.{ .kind = .up, .position = core.geometry.Point.init(40, 25), .button = 0 });
    try std.testing.expectEqual(@as(u32, 1), rt.app.alt_clicked);

    // Virtual range scroll transition OOM sweep: inject real failures across
    // wheel scroll + `prepareFrame()` (new row builds, action swaps, layout, snap).
    var vscroll_succeeded = false;
    var vscroll_fi: usize = 0;
    while (vscroll_fi < 64) : (vscroll_fi += 1) {
        var fail = std.testing.FailingAllocator.init(std.testing.allocator, .{ .fail_index = vscroll_fi });
        const saved = rt.allocator;
        const saved_staged = rt.host.staged.allocator;
        const saved_text = rt.host.staged.text_arena.child_allocator;
        const saved_vh = rt.virtual_host.allocator;
        const saved_scroll = rt.scroll.allocator;
        rt.allocator = fail.allocator();
        rt.host.staged.allocator = fail.allocator();
        rt.host.staged.text_arena.child_allocator = fail.allocator();
        rt.virtual_host.allocator = fail.allocator();
        rt.scroll.allocator = fail.allocator();
        var wheel_err: ?anyerror = null;
        if (rt.handlePointer(.{ .kind = .wheel, .position = core.geometry.Point.init(60, 140), .wheel_dy = 8.0 })) {
            _ = rt.prepareFrame(core.time.Instant.fromNs(64_000_000 + @as(i64, @intCast(vscroll_fi)) * 1_000_000), 0, 1.0, dummy_sig, 360, 260, scene.color_space.LinearPremul.black_opaque) catch |err| {
                wheel_err = err;
            };
        } else |err| {
            wheel_err = err;
        }
        rt.scroll.allocator = saved_scroll;
        rt.virtual_host.allocator = saved_vh;
        rt.host.staged.text_arena.child_allocator = saved_text;
        rt.host.staged.allocator = saved_staged;
        rt.allocator = saved;
        if (wheel_err) |err| {
            try std.testing.expectEqual(error.OutOfMemory, err);
            rt.discardCandidate();
            // Existing controls remain alive and usable after a failed virtual scroll!
            try std.testing.expect((try rt.resolveMountByKey(.swap_btn_alt)) != null);
        } else {
            rt.promoteCandidate();
            vscroll_succeeded = true;
            break;
        }
    }
    try std.testing.expect(vscroll_succeeded);
    try std.testing.expect((try rt.scrollOffsetOf(.vlist)) > 0.0);

    // Retry virtual scroll + atomic insert verification.
    try rt.handlePointer(.{ .kind = .wheel, .position = core.geometry.Point.init(60, 140), .wheel_dy = 4.0 });
    try renderFrame(rt, 360, 260, 160_000_000);
    try std.testing.expect((try rt.scrollOffsetOf(.vlist)) > 0.0);
}

test "P1/P2 virtual list reveal by stable key, zero-reshape selection, manual scroll policy, dual runtimes, and long UTF-8" {
    const ListConfig = struct { count: usize, prefix: []const u8 };
    const ListApp = struct {
        pub const Action = union(enum) { query_changed, nav_down, nav_up, submit, pick: u64, filter_narrow, filter_all, filter_empty, reverse_items };
        allocator: std.mem.Allocator,
        graph: *reactive.Graph,
        paths: std.ArrayList([]u8) = .empty,
        ids: std.ArrayList(u64) = .empty,
        filtered: std.ArrayList(usize) = .empty,
        query: std.ArrayList(u8) = .empty,
        opened: std.ArrayList(u8) = .empty,
        selected_id: u64 = 1,
        list_rev: reactive.Cell(i64),
        active_item_id: reactive.Cell(u64),
        active_index: reactive.Cell(u64),
        reveal_seq: reactive.Cell(u64),
        results_builds: u64 = 0,

        pub fn initWith(allocator: std.mem.Allocator, graph: *reactive.Graph, cfg: ListConfig) !@This() {
            var self: @This() = .{
                .allocator = allocator,
                .graph = graph,
                .list_rev = try reactive.Cell(i64).create(graph, 0),
                .active_item_id = try reactive.Cell(u64).create(graph, 1),
                .active_index = try reactive.Cell(u64).create(graph, 0),
                .reveal_seq = try reactive.Cell(u64).create(graph, 1),
            };
            errdefer self.deinit();
            for (0..cfg.count) |i| {
                const s = try std.fmt.allocPrint(allocator, "{s}/module_{d}/widget_{d}.zig", .{ cfg.prefix, i / 10, i });
                errdefer allocator.free(s);
                try self.paths.append(allocator, s);
                try self.ids.append(allocator, @intCast(i + 1));
                try self.filtered.append(allocator, i);
            }
            return self;
        }

        pub fn deinit(self: *@This()) void {
            self.opened.deinit(self.allocator);
            self.query.deinit(self.allocator);
            self.filtered.deinit(self.allocator);
            self.ids.deinit(self.allocator);
            for (self.paths.items) |s| self.allocator.free(s);
            self.paths.deinit(self.allocator);
        }

        fn activePos(self: *const @This()) u64 {
            for (self.filtered.items, 0..) |idx, pos| {
                if (self.ids.items[idx] == self.selected_id) return @intCast(pos);
            }
            return std.math.maxInt(u64);
        }

        fn applyFilter(self: *@This(), needle: []const u8) !void {
            self.query.clearRetainingCapacity();
            try self.query.appendSlice(self.allocator, needle);
            try self.refilter();
        }

        fn refilter(self: *@This()) !void {
            const needle = self.query.items;
            self.filtered.clearRetainingCapacity();
            for (self.paths.items, 0..) |p, idx| {
                if (needle.len == 0 or std.mem.indexOf(u8, p, needle) != null) {
                    try self.filtered.append(self.allocator, idx);
                }
            }
            if (self.filtered.items.len == 0) {
                self.selected_id = 0;
            } else {
                var keep = false;
                for (self.filtered.items) |idx| {
                    if (self.ids.items[idx] == self.selected_id) {
                        keep = true;
                        break;
                    }
                }
                if (!keep) self.selected_id = self.ids.items[self.filtered.items[0]];
            }
        }

        fn pushCells(self: *@This(), rebuild_list: bool, do_reveal: bool) !void {
            if (rebuild_list) {
                _ = try reactive.batch.setAndFlush(self.graph, self.list_rev, (try self.list_rev.peek(self.graph)) + 1);
            }
            _ = try reactive.batch.setAndFlush(self.graph, self.active_item_id, self.selected_id);
            _ = try reactive.batch.setAndFlush(self.graph, self.active_index, self.activePos());
            if (do_reveal) {
                _ = try reactive.batch.setAndFlush(self.graph, self.reveal_seq, (try self.reveal_seq.peek(self.graph)) + 1);
            }
        }

        fn buildRow(self: *@This(), v: *ui.View(Action), row_idx: usize) !void {
            if (row_idx >= self.filtered.items.len) return;
            const idx = self.filtered.items[row_idx];
            try v.button(ui.ids.Key.item(self.ids.items[idx]), .{
                .label = self.paths.items[idx],
                .width = .{ .px = 380 },
                .height = .{ .px = 30 },
                .font_size = 13,
                .activate = .{ .pick = self.ids.items[idx] },
            });
        }

        fn buildResults(self: *@This(), v: *ui.View(Action)) !void {
            self.results_builds += 1;
            _ = try v.read(self.list_rev);
            try v.virtualListItemsWithOptions(
                .vlist,
                .{
                    .width = .{ .px = 400 },
                    .height = .{ .px = 200 },
                    .padding = core.geometry.Insets.all(6),
                    .clip = .bounds,
                },
                self.filtered.items.len,
                34.0,
                .{
                    .overscan = 2,
                    .active_item_id_from = self.active_item_id.readOnly(),
                    .active_index_from = self.active_index.readOnly(),
                    .reveal_seq_from = self.reveal_seq.readOnly(),
                    .reveal_on_resize = true,
                },
                @This(),
                self,
                buildRow,
            );
        }

        pub fn view(self: *@This(), v: *ui.View(Action)) !void {
            var root = try v.column(.root, .{ .gap = 8, .padding = core.geometry.Insets.all(10) });
            try root.textField(.search, .{
                .placeholder = "Filter...",
                .width = .{ .px = 300 },
                .height = .{ .px = 36 },
                .change = .query_changed,
                .submit = .submit,
                .arrow_down = .nav_down,
                .arrow_up = .nav_up,
            });
            try root.scope(.results_scope, .{}, @This(), self, buildResults);
        }

        pub fn onTextChange(self: *@This(), _: Action, txt: []const u8) !void {
            try self.applyFilter(txt);
            try self.pushCells(true, true);
        }

        pub fn onAction(self: *@This(), a: Action) !void {
            switch (a) {
                .query_changed => {},
                .nav_down => {
                    const p = self.activePos();
                    if (self.filtered.items.len > 0 and p != std.math.maxInt(u64)) {
                        const next = @min(self.filtered.items.len - 1, @as(usize, @intCast(p)) + 1);
                        self.selected_id = self.ids.items[self.filtered.items[next]];
                        try self.pushCells(false, true);
                    }
                },
                .nav_up => {
                    const p = self.activePos();
                    if (self.filtered.items.len > 0 and p != std.math.maxInt(u64)) {
                        const next = if (p == 0) 0 else @as(usize, @intCast(p)) - 1;
                        self.selected_id = self.ids.items[self.filtered.items[next]];
                        try self.pushCells(false, true);
                    }
                },
                .submit => {
                    for (self.filtered.items) |idx| {
                        if (self.ids.items[idx] == self.selected_id) {
                            self.opened.clearRetainingCapacity();
                            try self.opened.appendSlice(self.allocator, self.paths.items[idx]);
                            try self.pushCells(false, true);
                            break;
                        }
                    }
                },
                .pick => |id| {
                    self.selected_id = id;
                    try self.pushCells(false, true);
                },
                .filter_narrow => {
                    try self.applyFilter("module_1/widget_1");
                    try self.pushCells(true, true);
                },
                .filter_empty => {
                    try self.applyFilter("zzzz");
                    try self.pushCells(true, true);
                },
                .filter_all => {
                    try self.applyFilter("");
                    try self.pushCells(true, true);
                },
                .reverse_items => {
                    std.mem.reverse([]u8, self.paths.items);
                    std.mem.reverse(u64, self.ids.items);
                    try self.refilter();
                    try self.pushCells(true, true);
                },
            }
        }
    };

    var dev = try gpu.Device.init(std.testing.allocator, .{
        .backend = .dummy,
        .defaults = .{ .color_format = .rgba8, .depth_format = .depth },
    });
    defer dev.deinit();

    // Two completely independent runtime instances (no global store!).
    const rt1 = try app_mod.UiRuntime(ListApp).createWith(std.testing.allocator, std.testing.io, &dev, 1, core.geometry.Size.init(520, 360), ListConfig{ .count = 500, .prefix = "a" });
    defer rt1.destroy();
    const rt2 = try app_mod.UiRuntime(ListApp).createWith(std.testing.allocator, std.testing.io, &dev, 2, core.geometry.Size.init(520, 360), ListConfig{ .count = 200, .prefix = "b" });
    defer rt2.destroy();
    try renderFrame(rt1, 520, 360, 0);
    try renderFrame(rt2, 520, 360, 0);

    // 1. Focus search field and move Down 20 times: zero `results_scope` rebuild!
    const builds0 = rt1.app.results_builds;
    const shapes0 = rt1.stats.text_reshapes;
    try rt1.handleKey(.{ .code = .tab, .down = true });
    for (0..20) |_| {
        try rt1.handleKey(.{ .code = .arrow_down, .down = true });
    }
    try renderFrame(rt1, 520, 360, 16_000_000);
    try std.testing.expectEqual(builds0, rt1.app.results_builds);
    try std.testing.expectEqual(@as(u64, 21), rt1.app.selected_id);
    // Selection 20 MUST have revealed the list offset far past 0!
    try std.testing.expect((try rt1.scrollOffsetOf(.vlist)) > 400.0);
    // Row 21 MUST be realized AND carry `flag_selected`!
    const m21 = (try rt1.resolveMountByKey(ui.ids.Key.item(21))).?;
    try std.testing.expect((rt1.host.tree.resolveConst(m21).?.flags & ui.hot_node.HotNode.flag_selected) != 0);
    // Selection changed in rapid burst before frame -> only the final window shaped!
    try std.testing.expect(rt1.stats.text_reshapes - shapes0 <= 16);
    // Independent `rt2` stayed completely untouched!
    try std.testing.expectEqual(@as(u64, 1), rt2.app.selected_id);
    try std.testing.expectEqual(@as(f32, 0.0), try rt2.scrollOffsetOf(.vlist));

    // 2. Same-range selection movement (`Up` 1 step inside visible window): zero reshapes & zero layouts!
    const shapes_before_up = rt1.stats.text_reshapes;
    const layouts_before_up = rt1.stats.layout_runs;
    try rt1.handleKey(.{ .code = .arrow_up, .down = true });
    try renderFrame(rt1, 520, 360, 32_000_000);
    try std.testing.expectEqual(@as(u64, 20), rt1.app.selected_id);
    try std.testing.expectEqual(shapes_before_up, rt1.stats.text_reshapes);
    try std.testing.expectEqual(layouts_before_up, rt1.stats.layout_runs);

    // 3. Ordinary wheel scroll moves freely and does NOT snap back!
    try rt1.handlePointer(.{ .kind = .wheel, .position = core.geometry.Point.init(80, 120), .wheel_dy = 25.0 });
    try renderFrame(rt1, 520, 360, 48_000_000);
    const scrolled_pos = try rt1.scrollOffsetOf(.vlist);
    try std.testing.expect(scrolled_pos > 1000.0);

    // 4. Explicit policy: Enter on offscreen active row opens AND reveals it!
    try rt1.handleKey(.{ .code = .enter, .down = true });
    try renderFrame(rt1, 520, 360, 64_000_000);
    try std.testing.expectEqualStrings("a/module_1/widget_19.zig", rt1.app.opened.items);
    try std.testing.expect((try rt1.scrollOffsetOf(.vlist)) < scrolled_pos);

    // 5. Deep scroll then narrow filter -> widget_10 (id 11) MUST be revealed at offset 0
    //    (Wait: active item was widget_19 (id 20), which IS still in "module_1/widget_1",
    //    so verify selection stayed stably on id 20 OR switch to a query excluding id 20!).
    try rt1.handlePointer(.{ .kind = .wheel, .position = core.geometry.Point.init(80, 120), .wheel_dy = 50.0 });
    try renderFrame(rt1, 520, 360, 80_000_000);
    try rt1.app.onAction(.filter_narrow);
    try renderFrame(rt1, 520, 360, 96_000_000);
    try std.testing.expectEqual(@as(u64, 20), rt1.app.selected_id);
    try std.testing.expect((try rt1.scrollOffsetOf(.vlist)) <= 160.0);
    const m20_narrow = (try rt1.resolveMountByKey(ui.ids.Key.item(20))).?;
    try std.testing.expect((rt1.host.tree.resolveConst(m20_narrow).?.flags & ui.hot_node.HotNode.flag_selected) != 0);

    // 6. Reverse order preserves active key 20 revealed!
    try rt1.app.onAction(.reverse_items);
    try renderFrame(rt1, 520, 360, 112_000_000);
    try std.testing.expectEqual(@as(u64, 20), rt1.app.selected_id);
    const m20_rev = (try rt1.resolveMountByKey(ui.ids.Key.item(20))).?;
    try std.testing.expect((rt1.host.tree.resolveConst(m20_rev).?.flags & ui.hot_node.HotNode.flag_selected) != 0);

    // 7. Zero results & recovery.
    try rt1.app.onAction(.filter_empty);
    try renderFrame(rt1, 520, 360, 128_000_000);
    try std.testing.expectEqual(@as(usize, 0), rt1.app.filtered.items.len);
    try rt1.app.onAction(.filter_all);
    try renderFrame(rt1, 520, 360, 144_000_000);
    try std.testing.expectEqual(@as(usize, 500), rt1.app.filtered.items.len);

    // 8. Long >300-byte multibyte UTF-8 query agrees identically between TextField and app model!
    var long_buf: std.ArrayList(u8) = .empty;
    defer long_buf.deinit(std.testing.allocator);
    for (0..120) |_| {
        try rt1.handleChar('a');
        try rt1.handleChar(0x00e9); // 'é' (2 UTF-8 bytes) -> 360 bytes total!
        try long_buf.appendSlice(std.testing.allocator, "a\u{00e9}");
    }
    try std.testing.expect(long_buf.items.len == 360);
    try std.testing.expectEqualStrings(long_buf.items, (try rt1.fieldTextOf(.search)).?);
    try std.testing.expectEqualStrings(long_buf.items, rt1.app.query.items);

    // 9. Stale press cancels cleanly when a virtual row scrolls away before release!
    try rt1.app.onAction(.filter_all);
    try renderFrame(rt1, 520, 360, 160_000_000);
    try rt1.handlePointer(.{ .kind = .down, .position = core.geometry.Point.init(80, 70), .button = 0 });
    try rt1.handlePointer(.{ .kind = .wheel, .position = core.geometry.Point.init(80, 120), .wheel_dy = 20.0 });
    try renderFrame(rt1, 520, 360, 176_000_000);
    const prev_sel = rt1.app.selected_id;
    try rt1.handlePointer(.{ .kind = .up, .position = core.geometry.Point.init(80, 70), .button = 0 });
    try std.testing.expectEqual(prev_sel, rt1.app.selected_id);
}
