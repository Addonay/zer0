//! Comprehensive integration tests verifying the worked examples and invariants
//! across `spec/13-scene.md`, `spec/14-graph.md`, `spec/15-rendering.md`,
//! `spec/17-effects.md`, `spec/42-present.md`, and `spec/45-render-plan.md`.
const std = @import("std");
const ids = @import("ids.zig");
const render_graph = @import("render_graph.zig");
const blur_plan = @import("blur_plan.zig");
const presenter = @import("presenter.zig");
const cpu_oracle = @import("cpu_oracle.zig");
const color_space = @import("color_space.zig");
const geometry = @import("geometry.zig");
const resource_pool = @import("resource_pool.zig");
const paint_record = @import("paint_record.zig");

test "spec/45 card wall compiles P0..P7 with exact byte counts and C/E texture aliasing" {
    var rg = render_graph.RenderGraph.init(std.testing.allocator);
    defer rg.deinit();

    // Exact worked scene: 1440x900 @ 2x, 300x420 card, 360x120 panel, sigma=8.
    const metrics = try blur_plan.buildCardWallGraph(&rg, 1440, 900, 2.0, 300, 420, 360, 120, 8.0);
    try std.testing.expectEqual(@as(u32, 2880), metrics.physical_frame_w);
    try std.testing.expectEqual(@as(u32, 1800), metrics.physical_frame_h);
    try std.testing.expectEqual(@as(u32, 816), metrics.padded_panel_w);
    try std.testing.expectEqual(@as(u32, 336), metrics.padded_panel_h);
    try std.testing.expectEqual(@as(u32, 408), metrics.half_w);
    try std.testing.expectEqual(@as(u32, 168), metrics.half_h);
    try std.testing.expectEqual(@as(usize, 548_352), metrics.single_half_bytes);
    try std.testing.expectEqual(@as(usize, 1_096_704), metrics.aliased_blur_pair_bytes);
    try std.testing.expectEqual(@as(usize, 4_032_000), metrics.isolated_card_bytes);

    var aliased = try rg.compile(false);
    defer aliased.deinit();
    var unaliased = try rg.compile(true);
    defer unaliased.deinit();

    try std.testing.expectEqual(@as(usize, 8), aliased.order.items.len);
    try std.testing.expectEqual(@as(usize, 0), aliased.culled_passes);
    // C and E reuse the same physical target -> strictly less total memory than no-reuse reference!
    try std.testing.expect(aliased.aliasing_reuses >= 1);
    try std.testing.expect(aliased.total_physical_bytes < unaliased.total_physical_bytes);
    try std.testing.expectEqual(metrics.single_half_bytes, unaliased.total_physical_bytes - aliased.total_physical_bytes);

    var dump_buf: [1024]u8 = undefined;
    const text = aliased.dump(&rg, &dump_buf);
    try std.testing.expect(std.mem.indexOf(u8, text, "P7_present") != null);
}

test "spec/42 presenter event permutations across two generations always leave zero leaked pins" {
    const seqs = [_][]const presenter.Event{
        &.{
            .attach,
            .{ .snapshot = .{ .version = .{ .device = 1, .surface = 1, .scene = 1, .sequence = 0 }, .snapshot_id = @fromBackingInt(@intCast(1)) } },
            .{ .submit = .{ .serial = @fromBackingInt(@intCast(1)), .snapshot_id = @fromBackingInt(@intCast(1)), .more_work = false } },
            .{ .hidden = .occluded },
            .resume_visible,
            .{ .resize = .{ .new_geometry_epoch = 2 } },
            .{ .completion = .{ .device_epoch = 1, .serial = @fromBackingInt(@intCast(1)) } },
            .close,
        },
        &.{
            .attach,
            .{ .snapshot = .{ .version = .{ .device = 1, .surface = 1, .scene = 1, .sequence = 0 }, .snapshot_id = @fromBackingInt(@intCast(1)) } },
            .{ .submit = .{ .serial = @fromBackingInt(@intCast(10)), .snapshot_id = @fromBackingInt(@intCast(1)), .more_work = true } },
            .device_lost, // auto-releases epoch 1 pins
            .{ .completion = .{ .device_epoch = 1, .serial = @fromBackingInt(@intCast(10)) } }, // stale completion dropped
            .close,
        },
        &.{
            .attach,
            .{ .snapshot = .{ .version = .{ .device = 1, .surface = 1, .scene = 1, .sequence = 0 }, .snapshot_id = @fromBackingInt(@intCast(5)) } },
            .{ .submit = .{ .serial = @fromBackingInt(@intCast(20)), .snapshot_id = @fromBackingInt(@intCast(5)), .more_work = false } },
            .close,
            .{ .completion = .{ .device_epoch = 1, .serial = @fromBackingInt(@intCast(20)) } }, // post-close completion still frees pin
        },
    };
    for (seqs) |events| {
        var pm = presenter.PresenterMachine.init(std.testing.allocator);
        defer pm.deinit();
        var fx: std.ArrayList(presenter.Effect) = .empty;
        defer fx.deinit(std.testing.allocator);
        for (events) |ev| {
            fx.clearRetainingCapacity();
            try pm.handle(ev, &fx);
        }
        try std.testing.expectEqual(@as(usize, 0), pm.livePinCount());
    }
}

test "second frosted dialog samples already-composited backdrop version without mutating first blur" {
    var rg = render_graph.RenderGraph.init(std.testing.allocator);
    defer rg.deinit();
    const desc: resource_pool.ImageDesc = .{ .width = 400, .height = 300, .format = .rgba16_float };
    const a = try rg.createResource("A", desc, .linear, false);
    const b1 = try rg.createResource("B1", desc, .linear, false);
    const b2 = try rg.createResource("B2", desc, .linear, false);
    const swap = try rg.createResource("SWAP", .{ .width = 400, .height = 300, .format = .rgba8_srgb, .is_swapchain = true }, .srgb, false);

    const p0 = try rg.addPass("scene", .clear, .store);
    const v1 = try rg.writeAttachment(p0, a);
    const p1 = try rg.addPass("blur1", .clear, .store);
    try rg.readSampled(p1, a);
    _ = try rg.writeAttachment(p1, b1);
    const p2 = try rg.addPass("comp1", .load, .store);
    try rg.readSampled(p2, b1);
    const v2 = try rg.writeAttachment(p2, a);
    try std.testing.expect(v2.version > v1.version);

    const p3 = try rg.addPass("blur2", .clear, .store);
    try rg.readSampled(p3, a);
    try std.testing.expectEqual(v2.version, rg.passes.items[p3.slot].reads.items[0].version);
    _ = try rg.writeAttachment(p3, b2);
    const p4 = try rg.addPass("present", .clear, .store);
    try rg.readSampled(p4, b2);
    _ = try rg.writeAttachment(p4, swap);
    rg.markPresent(p4);

    var plan = try rg.compile(false);
    defer plan.deinit();
    try std.testing.expectEqual(@as(usize, 5), plan.order.items.len);
}

test "visual oracle confirms premultiplied group opacity and non-group overlap differ distinctly" {
    var grouped = try cpu_oracle.Surface.init(std.testing.allocator, 16, 16, color_space.LinearPremul.black_opaque);
    defer grouped.deinit();
    var ungrouped = try cpu_oracle.Surface.init(std.testing.allocator, 16, 16, color_space.LinearPremul.black_opaque);
    defer ungrouped.deinit();

    const tid = ids.TransformId.init(0, 1);
    const cid = ids.ClipId.init(0, 1);
    const eid = ids.EffectId.init(0, 1);
    const red = color_space.LinearPremul.fromLinearStraight(1, 0, 0, 1);
    const half_red = color_space.LinearPremul.fromLinearStraight(1, 0, 0, 0.5);

    const g_ops = [_]paint_record.PaintOp{
        .{ .kind = .group_push, .transform = tid, .clip = cid, .effect = eid, .local_bounds = geometry.Rect.zero, .ink_bounds = .{ .rect = geometry.Rect.zero }, .group_opacity = 0.5 },
        .{ .kind = .rect, .transform = tid, .clip = cid, .effect = eid, .local_bounds = geometry.Rect.init(0, 0, 12, 12), .ink_bounds = geometry.InkBounds.fromRect(geometry.Rect.init(0, 0, 12, 12)), .color = red },
        .{ .kind = .rect, .transform = tid, .clip = cid, .effect = eid, .local_bounds = geometry.Rect.init(4, 4, 12, 12), .ink_bounds = geometry.InkBounds.fromRect(geometry.Rect.init(4, 4, 12, 12)), .color = red },
        .{ .kind = .group_pop, .transform = tid, .clip = cid, .effect = eid, .local_bounds = geometry.Rect.zero, .ink_bounds = .{ .rect = geometry.Rect.zero }, .group_opacity = 0.5 },
    };
    const u_ops = [_]paint_record.PaintOp{
        .{ .kind = .rect, .transform = tid, .clip = cid, .effect = eid, .local_bounds = geometry.Rect.init(0, 0, 12, 12), .ink_bounds = geometry.InkBounds.fromRect(geometry.Rect.init(0, 0, 12, 12)), .color = half_red },
        .{ .kind = .rect, .transform = tid, .clip = cid, .effect = eid, .local_bounds = geometry.Rect.init(4, 4, 12, 12), .ink_bounds = geometry.InkBounds.fromRect(geometry.Rect.init(4, 4, 12, 12)), .color = half_red },
    };
    try cpu_oracle.rasterize(std.testing.allocator, &grouped, &g_ops);
    try cpu_oracle.rasterize(std.testing.allocator, &ungrouped, &u_ops);

    try std.testing.expectApproxEqAbs(@as(f32, 0.5), grouped.get(6, 6).r, 1e-5);
    try std.testing.expectApproxEqAbs(@as(f32, 0.75), ungrouped.get(6, 6).r, 1e-5);
}
