//! Honest frame driver separating prepare -> acquire -> encode -> submit
//! without synthesizing fake GPU completion events or dropping MotionEngine output.
//! Callers pass actual `gpu.Swapchain` (or offscreen target) signatures and drive
//! `PresenterMachine.handle(.completion, ...)` only when real completion occurs.
const std = @import("std");
const core = @import("../core/root.zig");
const ui = @import("../ui/root.zig");
const motion = @import("../motion/root.zig");
const scene = @import("../scene/root.zig");
const gpu = @import("gpu");
const gpu_renderer = @import("gpu_renderer.zig");

pub const FrameOutcome = struct {
    draws_emitted: u64,
    layout_ran: bool,
    motion_active: bool,
    ops_unsupported: u64,
};

fn applyChannelPose(
    snap: *scene.snapshot.SceneSnapshot,
    mount: scene.ids.MountId,
    channel: motion.ids.ChannelId,
    value: f64,
) !void {
    for (snap.layers.items, 0..) |*layer, i| {
        if (!layer.alive or !layer.mount.eql(mount)) continue;
        const tid = if (layer.transform_id.isValid())
            layer.transform_id
        else if (i + 1 < snap.transforms.nodes.items.len)
            scene.ids.TransformId.init(@intCast(i + 1), snap.transforms.nodes.items[i + 1].generation)
        else
            scene.ids.TransformId.invalid();

        switch (channel) {
            .translate_x => {
                layer.x += @floatCast(value);
                if (tid.isValid()) {
                    if (snap.transforms.resolveConst(tid)) |tn| {
                        var m = tn.local;
                        m.m[12] += value;
                        try snap.transforms.setLocal(tid, m);
                    }
                }
            },
            .translate_y => {
                layer.y += @floatCast(value);
                if (tid.isValid()) {
                    if (snap.transforms.resolveConst(tid)) |tn| {
                        var m = tn.local;
                        m.m[13] += value;
                        try snap.transforms.setLocal(tid, m);
                    }
                }
            },
            .opacity => {
                const op_clamped: f32 = @floatCast(std.math.clamp(value, 0.0, 1.0));
                layer.opacity = op_clamped;
                if (layer.effect_id.isValid()) {
                    if (snap.effects.resolveMut(layer.effect_id)) |en| {
                        if (en.op == .opacity) en.op = .{ .opacity = op_clamped };
                    }
                }
                // Update matching isolated group push/pop ops when present.
                var found_group = false;
                for (snap.paint.ops.items) |*op| {
                    if ((op.kind == .group_push or op.kind == .group_pop) and op.mount.eql(mount)) {
                        op.group_opacity = op_clamped;
                        found_group = true;
                    }
                }
                // For a non-grouped leaf owned by `mount`, scale premultiplied RGBA.
                // (Multi-child overlapping fades require an isolated group emitted at paint time.)
                if (!found_group) {
                    for (snap.paint.ops.items) |*op| {
                        if (op.mount.eql(mount) and op.kind != .group_push and op.kind != .group_pop) {
                            op.color.r *= op_clamped;
                            op.color.g *= op_clamped;
                            op.color.b *= op_clamped;
                            op.color.a *= op_clamped;
                            // Glyphs of a run with colors of their own.
                            if (op.glyphs.len > 0) op.group_opacity *= op_clamped;
                        }
                    }
                }
            },
            else => {},
        }
    }
}

/// Apply active `MotionEngine` track values AND generation-matched settled
/// destinations onto matching scene layers, transforms, and opacity groups so
/// fresh snapshots after settlement, reduced motion, resize, or repaint keep
/// the exact presentation pose with ZERO idle wake requests.
pub fn applyMotionToSnapshot(motions: *const motion.engine.MotionEngine, snap: *scene.snapshot.SceneSnapshot) !void {
    for (motions.tracks.items) |tr| {
        if (tr.finished) continue;
        try applyChannelPose(snap, tr.key.mount, tr.key.channel, tr.last_rendered);
    }
    var it = motions.settled_poses.iterator();
    while (it.next()) |entry| {
        const key = entry.key_ptr.*;
        var has_active = false;
        for (motions.tracks.items) |tr| {
            if (!tr.finished and tr.key.eql(key)) {
                has_active = true;
                break;
            }
        }
        if (has_active) continue;
        try applyChannelPose(snap, key.mount, key.channel, entry.value_ptr.*);
    }
}

/// Prepare and render one honest frame against a caller-supplied `gpu.Swapchain`.
/// Does NOT synthesize fake completion serials; returns honest draw counts.
pub fn stepFrame(
    allocator: std.mem.Allocator,
    host: *ui.component_host.WindowHost,
    motions: *motion.engine.MotionEngine,
    renderer: *gpu_renderer.GpuRenderer,
    now: core.time.Instant,
    dt_s: f64,
    scale_factor: f64,
    swapchain: gpu.Swapchain,
    clear_color: scene.color_space.LinearPremul,
    textures: ?gpu_renderer.TextureResolver,
) !FrameOutcome {
    const motion_active = try motions.tick(dt_s);
    const ui_frame = try host.endFrame(now);
    defer allocator.free(ui_frame.semantic_patches);

    const vp = scene.geometry.Rect.init(0, 0, host.viewport.width, host.viewport.height);
    var snap = try scene.ui_bridge.buildFromMountTree(allocator, &host.tree, .{
        .viewport = vp,
        .scale_factor = scale_factor,
        .snapshot_id = @fromBackingInt(@intCast(host.frame_number)),
        .version = .{ .device = 1, .surface = 1, .scene = host.frame_number, .sequence = 0 },
    });
    defer snap.deinit();

    try applyMotionToSnapshot(motions, &snap);

    const target_sig = gpu_renderer.TargetSignature.fromSwapchain(swapchain, .rgba8, .none, 1);
    const prepared = try renderer.prepareSnapshot(
        &snap,
        target_sig,
        swapchain.width,
        swapchain.height,
        clear_color,
        textures,
    );
    const draws_before = renderer.stats.draws_emitted;
    renderer.executePass(prepared, .{ .swapchain = swapchain }, true);

    return .{
        .draws_emitted = renderer.stats.draws_emitted - draws_before,
        .layout_ran = ui_frame.layout_ran,
        .motion_active = motion_active,
        .ops_unsupported = prepared.ops_unsupported,
    };
}

test "frame driver applies motion offsets to scene transforms and records honest draws on dummy device" {
    const reactive = @import("../reactive/root.zig");
    var g = reactive.Graph.init(std.testing.allocator);
    defer g.deinit();
    var scopes = reactive.ScopeTree.init(&g);
    defer scopes.deinit();

    var host = try ui.component_host.WindowHost.init(std.testing.allocator, 1, &g, &scopes);
    defer host.deinit();
    host.fixupPointers();
    host.setViewport(core.geometry.Size.init(640, 480));

    try host.staged.begin(host.reconciler.nextEpoch());
    const card = try host.staged.appendNode(0, ui.ids.Key.name("card"), .panel, .none);
    try host.staged.addProp(card, .{ .tag = .width, .value = .{ .length = .{ .px = 240 } } });
    try host.staged.addProp(card, .{ .tag = .height, .value = .{ .length = .{ .px = 120 } } });
    try host.staged.addProp(card, .{ .tag = .corner_radius, .value = .{ .f32_val = 14 } });
    try host.staged.addProp(card, .{ .tag = .background_color, .value = .{ .color = core.color.Rgba.white } });
    host.staged.end();
    try host.commitStaged();

    var motions = motion.engine.MotionEngine.init(std.testing.allocator);
    defer motions.deinit();
    _ = try motions.startSpring(
        motion.ids.TrackKey.init(ui.ids.MountId.init(1, 1), .translate_y, 0),
        40,
        0,
        motion.spring_presets.sheet,
        .transition,
    );

    var dev = try gpu.Device.init(std.testing.allocator, .{
        .backend = .dummy,
        .defaults = .{ .color_format = .rgba8, .depth_format = .depth },
    });
    defer dev.deinit();

    var renderer = try gpu_renderer.GpuRenderer.init(std.testing.allocator, &dev, 4096);
    defer renderer.deinit();

    const out = try stepFrame(
        std.testing.allocator,
        &host,
        &motions,
        &renderer,
        core.time.Instant.fromNs(0),
        1.0 / 60.0,
        2.0,
        .{ .width = 1280, .height = 960, .color_format = .rgba8, .depth_format = .depth },
        scene.color_space.LinearPremul.black_opaque,
        null,
    );
    try std.testing.expect(out.layout_ran);
    try std.testing.expect(out.motion_active);
    try std.testing.expectEqual(@as(u64, 1), out.draws_emitted);
    // Motion offset visibly moved the quad down from y=0!
    try std.testing.expect(renderer.vertices.items[0].pos[1] > 50.0);
}
