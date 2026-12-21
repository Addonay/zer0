//! Repeatable full-path performance benchmark for `UiRuntime` with 500 and
//! 5,000 items (ReleaseFast, counting backing allocator, dummy GPU backend).
//! CPU preparation timing only — NOT GPU frame latency.
//!
//! Separates:
//! - warmup + repeated rounds (median / p50 / p95)
//! - initial population
//! - same-range scroll (sub-row `12 px` steps, zero window change)
//! - range-crossing scroll (`±80 px` steps crossing >2 rows per step)
//! - warm hover (40 steps)
//! - selection navigation (`Down` 20 steps via narrow `VirtualListConfig` cells)
//! - filter transitions (`all -> 10 matches -> all`)
//! - per-stage counters (`builders`, `scopes`, `vrows`, `reveals`, `sel`,
//!   `snaps_reused`, `layouts`, `shapes`, `allocs`, `bytes`, `live`, `peak`)
const std = @import("std");
const zer0 = @import("zer0");

const FixtureRow = struct {
    id: u64,
    label: []const u8,
};

const BenchContext = struct {
    allocator: std.mem.Allocator,
    rows: []FixtureRow,
    filtered: std.ArrayList(usize) = .empty,

    fn init(allocator: std.mem.Allocator, count: usize) !BenchContext {
        const rows = try allocator.alloc(FixtureRow, count);
        errdefer allocator.free(rows);
        var built: usize = 0;
        errdefer for (rows[0..built]) |r| allocator.free(r.label);
        for (rows, 0..) |*r, i| {
            r.* = .{
                .id = @intCast(i + 1),
                .label = try std.fmt.allocPrint(allocator, "src/module_{d}/widget_{d}.zig", .{ i / 10, i }),
            };
            built += 1;
        }
        var ctx: BenchContext = .{ .allocator = allocator, .rows = rows };
        try ctx.applyFilter("");
        return ctx;
    }

    fn deinit(self: *BenchContext) void {
        self.filtered.deinit(self.allocator);
        for (self.rows) |r| self.allocator.free(r.label);
        self.allocator.free(self.rows);
    }

    fn applyFilter(self: *BenchContext, needle: []const u8) !void {
        self.filtered.clearRetainingCapacity();
        for (self.rows, 0..) |r, i| {
            if (needle.len == 0 or std.mem.indexOf(u8, r.label, needle) != null) {
                try self.filtered.append(self.allocator, i);
            }
        }
    }
};

const BaselineApp = struct {
    pub const Action = union(enum) { pick: i64 };
    ctx: *BenchContext,
    selected: i64 = 0,

    pub fn initWith(_: std.mem.Allocator, _: *zer0.reactive.Graph, ctx: *BenchContext) !@This() {
        return .{ .ctx = ctx };
    }

    pub fn view(self: *@This(), v: *zer0.ui.View(Action)) !void {
        var root = try v.column(.root_col, .{ .width = .fill, .height = .fill, .gap = 8, .padding = zer0.core.geometry.Insets.all(12) });
        try root.label(.header, "Quick Open Bench (Baseline)", .{ .role = .heading2, .font_size = 18 });
        var list = try root.scroll(.list_scroll, .{
            .width = .{ .px = 420 },
            .height = .{ .px = 320 },
            .clip = .bounds,
            .gap = 4,
        });
        for (self.ctx.filtered.items) |row_idx| {
            const r = self.ctx.rows[row_idx];
            try list.button(zer0.ui.ids.Key.item(r.id), .{
                .label = r.label,
                .width = .{ .px = 400 },
                .height = .{ .px = 32 },
                .font_size = 13,
                .activate = .{ .pick = @intCast(r.id) },
            });
        }
    }

    pub fn onAction(self: *@This(), a: Action) !void {
        self.selected = a.pick;
    }
};

const VirtualApp = struct {
    pub const Action = union(enum) { pick: i64 };
    ctx: *BenchContext,
    graph: *zer0.reactive.Graph,
    list_rev: zer0.reactive.Cell(i64),
    active_item_id: zer0.reactive.Cell(u64),
    active_index: zer0.reactive.Cell(u64),
    reveal_seq: zer0.reactive.Cell(u64),
    selected: i64 = 1,

    pub fn initWith(_: std.mem.Allocator, graph: *zer0.reactive.Graph, ctx: *BenchContext) !@This() {
        return .{
            .ctx = ctx,
            .graph = graph,
            .list_rev = try zer0.reactive.Cell(i64).create(graph, 0),
            .active_item_id = try zer0.reactive.Cell(u64).create(graph, 1),
            .active_index = try zer0.reactive.Cell(u64).create(graph, 0),
            .reveal_seq = try zer0.reactive.Cell(u64).create(graph, 1),
        };
    }

    fn buildHeader(_: *@This(), v: *zer0.ui.View(Action)) !void {
        try v.label(.header, "Quick Open Bench (Virtual)", .{ .role = .heading2, .font_size = 18 });
    }

    fn buildRow(self: *@This(), v: *zer0.ui.View(Action), row_idx: usize) !void {
        if (row_idx >= self.ctx.filtered.items.len) return;
        const r = self.ctx.rows[self.ctx.filtered.items[row_idx]];
        try v.button(zer0.ui.ids.Key.item(r.id), .{
            .label = r.label,
            .width = .{ .px = 400 },
            .height = .{ .px = 32 },
            .font_size = 13,
            .activate = .{ .pick = @intCast(r.id) },
        });
    }

    fn buildResults(self: *@This(), v: *zer0.ui.View(Action)) !void {
        _ = try v.read(self.list_rev);
        try v.virtualListItemsWithOptions(
            .list_scroll,
            .{
                .width = .{ .px = 420 },
                .height = .{ .px = 320 },
                .clip = .bounds,
            },
            self.ctx.filtered.items.len,
            36.0,
            .{
                .overscan = 2,
                .active_item_id_from = self.active_item_id.readOnly(),
                .active_index_from = self.active_index.readOnly(),
                .reveal_seq_from = self.reveal_seq.readOnly(),
            },
            @This(),
            self,
            buildRow,
        );
    }

    pub fn view(self: *@This(), v: *zer0.ui.View(Action)) !void {
        var root = try v.column(.root_col, .{ .width = .fill, .height = .fill, .gap = 8, .padding = zer0.core.geometry.Insets.all(12) });
        try root.scope(.header_scope, .{}, @This(), self, buildHeader);
        try root.scope(.results_scope, .{}, @This(), self, buildResults);
    }

    pub fn onAction(self: *@This(), a: Action) !void {
        self.selected = a.pick;
    }
};

fn percentileUs(samples: []u64, pct: usize) u64 {
    if (samples.len == 0) return 0;
    std.mem.sort(u64, samples, {}, std.sort.asc(u64));
    const idx = @min(samples.len - 1, (samples.len * pct) / 100);
    return samples[idx];
}

fn liveMountCount(tree: *const zer0.ui.tree.MountTree) usize {
    var n: usize = 0;
    for (tree.hot.items) |hn| {
        if (hn.isAlive()) n += 1;
    }
    return n;
}

const dummy_sig: zer0.renderer.gpu_renderer.TargetSignature = .{
    .color_format = .rgba8,
    .depth_format = .depth,
    .sample_count = 1,
};

fn runCase(comptime is_virtual: bool, base_alloc: std.mem.Allocator, io: std.Io, item_count: usize) !void {
    const App = if (is_virtual) VirtualApp else BaselineApp;
    const tag = if (is_virtual) "VIRTUAL" else "BASELINE";

    var ctx = try BenchContext.init(base_alloc, item_count);
    defer ctx.deinit();

    var astats: zer0.utils.metrics.AllocatorStats = .{};
    var counting: zer0.utils.metrics.Counting = .{ .child = base_alloc, .stats = &astats };
    const alloc = counting.allocator();

    var dev = try zer0.gpu.Device.init(alloc, .{
        .backend = .dummy,
        .defaults = .{ .color_format = .rgba8, .depth_format = .depth },
    });
    defer dev.deinit();

    const t0 = std.Io.Clock.awake.now(io);
    const rt = try zer0.app.UiRuntime(App).createWith(alloc, io, &dev, 1, zer0.core.geometry.Size.init(640, 480), &ctx);
    defer rt.destroy();
    const p0 = try rt.prepareFrame(zer0.core.time.Instant.fromNs(0), 0, 1.0, dummy_sig, 640, 480, zer0.scene.color_space.LinearPremul.black_opaque);
    rt.promoteCandidate();
    const init_us: u64 = @intCast(@divTrunc(@max(0, t0.durationTo(std.Io.Clock.awake.now(io)).toNanoseconds()), 1000));
    const init_allocs = astats.allocations;
    const init_bytes = astats.total_allocated;
    const peak_after_init = astats.peak_bytes;
    const live_after_init = astats.live_bytes;
    const mounts_init = liveMountCount(&rt.host.tree);
    const shapes_init = rt.stats.text_reshapes;
    const layouts_init = rt.stats.layout_runs;
    const draws_init = p0.packets.len;

    // Warmup (4 frames) so double-buffered `recycle_snap` and `GpuRenderer` scratch
    // pools reach steady state, positioned at 12px inside row 0 for pure same-range scroll.
    var seq_t: i64 = 16_000_000;
    try rt.handlePointer(.{ .kind = .wheel, .position = zer0.core.geometry.Point.init(180, 180), .wheel_dy = 0.3 });
    for (0..4) |_| {
        _ = try rt.prepareFrame(zer0.core.time.Instant.fromNs(seq_t), 0, 1.0, dummy_sig, 640, 480, zer0.scene.color_space.LinearPremul.black_opaque);
        rt.promoteCandidate();
        seq_t += 16_000_000;
    }

    // 1. Same-range scroll (sub-row: 12px <-> 22px, strictly inside `[0..12)`!).
    var same_us: [40]u64 = undefined;
    const ss_a0 = astats.allocations;
    const ss_b0 = astats.total_allocated;
    const ss_l0 = rt.stats.layout_runs;
    const ss_sh0 = rt.stats.text_reshapes;
    const ss_vr0 = rt.stats.virtual_row_builds;
    const ss_sr0 = rt.stats.snaps_reused;
    for (0..same_us.len) |i| {
        const ts = std.Io.Clock.awake.now(io);
        try rt.handlePointer(.{ .kind = .wheel, .position = zer0.core.geometry.Point.init(180, 180), .wheel_dy = if (i % 2 == 0) 0.25 else -0.25 });
        _ = try rt.prepareFrame(zer0.core.time.Instant.fromNs(seq_t), 0, 1.0, dummy_sig, 640, 480, zer0.scene.color_space.LinearPremul.black_opaque);
        rt.promoteCandidate();
        seq_t += 16_000_000;
        same_us[i] = @intCast(@divTrunc(@max(0, ts.durationTo(std.Io.Clock.awake.now(io)).toNanoseconds()), 1000));
    }
    const ss_allocs = astats.allocations - ss_a0;
    const ss_bytes = astats.total_allocated - ss_b0;
    const ss_layouts = rt.stats.layout_runs - ss_l0;
    const ss_shapes = rt.stats.text_reshapes - ss_sh0;
    const ss_vrows = rt.stats.virtual_row_builds - ss_vr0;
    const ss_snaps = rt.stats.snaps_reused - ss_sr0;

    // 2. Range-crossing scroll (40 steps × ±80px, crossing >2 rows per step).
    var cross_us: [40]u64 = undefined;
    const sc_a0 = astats.allocations;
    const sc_b0 = astats.total_allocated;
    const sc_l0 = rt.stats.layout_runs;
    const sc_sh0 = rt.stats.text_reshapes;
    const sc_vr0 = rt.stats.virtual_row_builds;
    const sc_sr0 = rt.stats.snaps_reused;
    for (0..cross_us.len) |i| {
        const ts = std.Io.Clock.awake.now(io);
        try rt.handlePointer(.{ .kind = .wheel, .position = zer0.core.geometry.Point.init(180, 180), .wheel_dy = if (i < 20) 2.0 else -2.0 });
        _ = try rt.prepareFrame(zer0.core.time.Instant.fromNs(seq_t), 0, 1.0, dummy_sig, 640, 480, zer0.scene.color_space.LinearPremul.black_opaque);
        rt.promoteCandidate();
        seq_t += 16_000_000;
        cross_us[i] = @intCast(@divTrunc(@max(0, ts.durationTo(std.Io.Clock.awake.now(io)).toNanoseconds()), 1000));
    }
    const sc_allocs = astats.allocations - sc_a0;
    const sc_bytes = astats.total_allocated - sc_b0;
    const sc_layouts = rt.stats.layout_runs - sc_l0;
    const sc_shapes = rt.stats.text_reshapes - sc_sh0;
    const sc_vrows = rt.stats.virtual_row_builds - sc_vr0;
    const sc_snaps = rt.stats.snaps_reused - sc_sr0;

    // 3. Warm hover (40 steps).
    var hover_us: [40]u64 = undefined;
    const h_a0 = astats.allocations;
    const h_b0 = astats.total_allocated;
    const h_l0 = rt.stats.layout_runs;
    const h_sh0 = rt.stats.text_reshapes;
    const h_sr0 = rt.stats.snaps_reused;
    for (0..hover_us.len) |i| {
        const th = std.Io.Clock.awake.now(io);
        const y: f32 = 80.0 + @as(f32, @floatFromInt((i % 8) * 36));
        try rt.handlePointer(.{ .kind = .move, .position = zer0.core.geometry.Point.init(180, y) });
        _ = try rt.prepareFrame(zer0.core.time.Instant.fromNs(seq_t), 0, 1.0, dummy_sig, 640, 480, zer0.scene.color_space.LinearPremul.black_opaque);
        rt.promoteCandidate();
        seq_t += 16_000_000;
        hover_us[i] = @intCast(@divTrunc(@max(0, th.durationTo(std.Io.Clock.awake.now(io)).toNanoseconds()), 1000));
    }
    const h_allocs = astats.allocations - h_a0;
    const h_bytes = astats.total_allocated - h_b0;
    const h_layouts = rt.stats.layout_runs - h_l0;
    const h_shapes = rt.stats.text_reshapes - h_sh0;
    const h_snaps = rt.stats.snaps_reused - h_sr0;

    // 4. Selection navigation (virtual only: 20 Down steps via narrow cells).
    var sel_us: [20]u64 = undefined;
    var sel_allocs: u64 = 0;
    var sel_bytes: u64 = 0;
    var sel_layouts: u64 = 0;
    var sel_shapes: u64 = 0;
    var sel_scopes: u64 = 0;
    var sel_vrows: u64 = 0;
    var sel_reveals: u64 = 0;
    if (is_virtual) {
        const n_a0 = astats.allocations;
        const n_b0 = astats.total_allocated;
        const n_l0 = rt.stats.layout_runs;
        const n_sh0 = rt.stats.text_reshapes;
        const n_sc0 = rt.stats.scope_builder_runs;
        const n_vr0 = rt.stats.virtual_row_builds;
        const n_rv0 = rt.stats.virtual_reveals;
        for (0..sel_us.len) |i| {
            const tn = std.Io.Clock.awake.now(io);
            const idx: u64 = @intCast(i + 1);
            _ = try zer0.reactive.batch.setAndFlush(&rt.graph, rt.app.active_item_id, idx + 1);
            _ = try zer0.reactive.batch.setAndFlush(&rt.graph, rt.app.active_index, idx);
            _ = try zer0.reactive.batch.setAndFlush(&rt.graph, rt.app.reveal_seq, idx + 2);
            _ = try rt.prepareFrame(zer0.core.time.Instant.fromNs(seq_t), 0, 1.0, dummy_sig, 640, 480, zer0.scene.color_space.LinearPremul.black_opaque);
            rt.promoteCandidate();
            seq_t += 16_000_000;
            sel_us[i] = @intCast(@divTrunc(@max(0, tn.durationTo(std.Io.Clock.awake.now(io)).toNanoseconds()), 1000));
        }
        sel_allocs = astats.allocations - n_a0;
        sel_bytes = astats.total_allocated - n_b0;
        sel_layouts = rt.stats.layout_runs - n_l0;
        sel_shapes = rt.stats.text_reshapes - n_sh0;
        sel_scopes = rt.stats.scope_builder_runs - n_sc0;
        sel_vrows = rt.stats.virtual_row_builds - n_vr0;
        sel_reveals = rt.stats.virtual_reveals - n_rv0;
    }

    // 5. Filter transition: all -> "module_1/widget_1" (10 items) -> all
    const f_a0 = astats.allocations;
    const f_b0 = astats.total_allocated;
    const f_sh0 = rt.stats.text_reshapes;
    const f_l0 = rt.stats.layout_runs;
    const f_bu0 = rt.stats.builder_runs;
    const f_sc0 = rt.stats.scope_builder_runs;
    const tf = std.Io.Clock.awake.now(io);
    try ctx.applyFilter("module_1/widget_1");
    if (is_virtual) {
        _ = try zer0.reactive.batch.setAndFlush(&rt.graph, rt.app.list_rev, 1);
    } else {
        rt.needs_rebuild = true;
    }
    _ = try rt.prepareFrame(zer0.core.time.Instant.fromNs(seq_t), 0, 1.0, dummy_sig, 640, 480, zer0.scene.color_space.LinearPremul.black_opaque);
    rt.promoteCandidate();
    seq_t += 16_000_000;
    const matched = ctx.filtered.items.len;
    try ctx.applyFilter("");
    if (is_virtual) {
        _ = try zer0.reactive.batch.setAndFlush(&rt.graph, rt.app.list_rev, 2);
    } else {
        rt.needs_rebuild = true;
    }
    _ = try rt.prepareFrame(zer0.core.time.Instant.fromNs(seq_t), 0, 1.0, dummy_sig, 640, 480, zer0.scene.color_space.LinearPremul.black_opaque);
    rt.promoteCandidate();
    const filter_us: u64 = @intCast(@divTrunc(@max(0, tf.durationTo(std.Io.Clock.awake.now(io)).toNanoseconds()), 1000));

    std.debug.print("{s} items={d}\n", .{ tag, item_count });
    std.debug.print("  init:        us={d} mounts={d}/{d} shapes={d} layouts={d} draws={d} allocs={d} bytes={d} live={d} peak={d}\n", .{
        init_us, mounts_init, item_count, shapes_init, layouts_init, draws_init, init_allocs, init_bytes, live_after_init, peak_after_init,
    });
    std.debug.print("  same_scroll: p50={d}us p95={d}us vrows={d} layouts={d} shapes={d} snaps={d} allocs={d} bytes={d}\n", .{
        percentileUs(&same_us, 50), percentileUs(&same_us, 95), ss_vrows, ss_layouts, ss_shapes, ss_snaps, ss_allocs, ss_bytes,
    });
    std.debug.print("  x_scroll:    p50={d}us p95={d}us vrows={d} layouts={d} shapes={d} snaps={d} allocs={d} bytes={d}\n", .{
        percentileUs(&cross_us, 50), percentileUs(&cross_us, 95), sc_vrows, sc_layouts, sc_shapes, sc_snaps, sc_allocs, sc_bytes,
    });
    std.debug.print("  hover:       p50={d}us p95={d}us layouts={d} shapes={d} snaps={d} allocs={d} bytes={d}\n", .{
        percentileUs(&hover_us, 50), percentileUs(&hover_us, 95), h_layouts, h_shapes, h_snaps, h_allocs, h_bytes,
    });
    if (is_virtual) {
        std.debug.print("  sel_nav_20:  p50={d}us p95={d}us scopes={d} vrows={d} reveals={d} layouts={d} shapes={d} allocs={d} bytes={d}\n", .{
            percentileUs(&sel_us, 50), percentileUs(&sel_us, 95), sel_scopes, sel_vrows, sel_reveals, sel_layouts, sel_shapes, sel_allocs, sel_bytes,
        });
    }
    std.debug.print("  filter:      total_us={d} matched={d} builders={d} scopes={d} layouts={d} shapes={d} allocs={d} bytes={d} peak={d}\n", .{
        filter_us, matched, rt.stats.builder_runs - f_bu0, rt.stats.scope_builder_runs - f_sc0, rt.stats.layout_runs - f_l0, rt.stats.text_reshapes - f_sh0, astats.allocations - f_a0, astats.total_allocated - f_b0, astats.peak_bytes,
    });
}

pub fn main(init: std.process.Init) !void {
    var mode: enum { both, baseline, virtual } = .both;
    var args = init.minimal.args.iterate();
    _ = args.next();
    while (args.next()) |arg| {
        if (std.mem.eql(u8, arg, "--mode")) {
            const val = args.next() orelse return error.MissingMode;
            if (std.mem.eql(u8, val, "baseline")) {
                mode = .baseline;
            } else if (std.mem.eql(u8, val, "virtual")) {
                mode = .virtual;
            } else {
                return error.UnknownMode;
            }
        } else {
            return error.UnknownOption;
        }
    }

    if (mode == .both or mode == .baseline) {
        try runCase(false, init.gpa, init.io, 500);
        try runCase(false, init.gpa, init.io, 5000);
    }
    if (mode == .both or mode == .virtual) {
        try runCase(true, init.gpa, init.io, 500);
        try runCase(true, init.gpa, init.io, 5000);
    }
}
