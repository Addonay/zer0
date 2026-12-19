//! End-to-end pure-Zig frame driver connecting:
//!   `ui.WindowHost` -> `motion.MotionEngine` -> `scene.ui_bridge` ->
//!   `scene.Compositor` -> `spirv.shaders` -> `renderer.GpuRenderer` (`gpu.Device`)
//! with explicit separation of fallible preparation before swapchain acquire
//! (`spec/43-device.md`).
const std = @import("std");
const core = @import("../core/root.zig");
const ui = @import("../ui/root.zig");
const motion = @import("../motion/root.zig");
const scene = @import("../scene/root.zig");
const gpu = @import("../gpu/root.zig");
const gpu_renderer = @import("gpu_renderer.zig");

pub const FrameOutcome = struct {
    draws_emitted: u64,
    layout_ran: bool,
    motion_active: bool,
    completion_serial: ?scene.ids.CompletionSerial,
};

/// Advance UI commit/layout, motion tracks, scene snapshot construction,
/// render-graph compilation, and pure-Zig SPIR-V GPU pass emission in one step.
pub fn stepFrame(
    allocator: std.mem.Allocator,
    host: *ui.component_host.WindowHost,
    motions: *motion.engine.MotionEngine,
    comp: *scene.compositor.Compositor,
    renderer: *gpu_renderer.GpuRenderer,
    now: core.time.Instant,
    dt_s: f64,
    scale_factor: f64,
    swapchain: gpu.Swapchain,
) !FrameOutcome {
    const motion_active = try motions.tick(dt_s);
    const ui_frame = try host.endFrame(now);
    defer allocator.free(ui_frame.semantic_patches);

    const vp = scene.geometry.Rect.init(0, 0, host.viewport.width, host.viewport.height);
    const snap = try scene.ui_bridge.buildFromMountTree(allocator, &host.tree, .{
        .viewport = vp,
        .scale_factor = scale_factor,
        .snapshot_id = @enumFromInt(host.frame_number),
        .version = .{
            .device = comp.lease.device_epoch,
            .surface = comp.presenter_fsm.surface_epoch,
            .scene = host.frame_number,
            .sequence = 0,
        },
    });
    try comp.installSnapshot(snap);
    const comp_frame = try comp.compileAndSubmitFrame(@intCast(@max(now.ns, 0)), @intCast(@max(now.ns, 0) + 16_666_666));

    const draws_before = renderer.stats.draws_emitted;
    try renderer.renderSnapshot(
        &comp.active_snapshot.?,
        swapchain,
        scene.color_space.LinearPremul.fromSrgbHex(0x0d0f17, 1.0),
    );

    if (comp_frame.completion_serial) |ser| {
        comp.effects_buf.clearRetainingCapacity();
        try comp.presenter_fsm.handle(.{ .completion = .{
            .device_epoch = comp.lease.device_epoch,
            .serial = ser,
        } }, &comp.effects_buf);
    }

    return .{
        .draws_emitted = renderer.stats.draws_emitted - draws_before,
        .layout_ran = ui_frame.layout_ran,
        .motion_active = motion_active,
        .completion_serial = comp_frame.completion_serial,
    };
}

test "frame driver runs full pure-Zig UI -> Motion -> Scene -> SPIR-V -> GPU pipeline" {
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
    try host.reconciler.commit(&host.staged);

    var motions = motion.engine.MotionEngine.init(std.testing.allocator);
    defer motions.deinit();
    _ = try motions.startSpring(
        motion.ids.TrackKey.init(ui.ids.MountId.init(1, 1), .translate_y, 0),
        40,
        0,
        motion.spring_presets.sheet,
        .transition,
    );

    var comp = try scene.compositor.Compositor.init(std.testing.allocator, 4 * 1024 * 1024);
    defer comp.deinit();
    try comp.attach();

    var dev = try gpu.Device.init(std.testing.allocator, .{
        .backend = .dummy,
        .defaults = .{ .color_format = .rgba8, .depth_format = .none },
    });
    defer dev.deinit();

    var renderer = try gpu_renderer.GpuRenderer.init(std.testing.allocator, &dev, .rgba8);
    defer renderer.deinit();

    const out = try stepFrame(
        std.testing.allocator,
        &host,
        &motions,
        &comp,
        &renderer,
        core.time.Instant.fromNs(0),
        1.0 / 60.0,
        2.0,
        .{ .width = 1280, .height = 960 },
    );
    try std.testing.expect(out.layout_ran);
    try std.testing.expect(out.motion_active);
    try std.testing.expectEqual(@as(u64, 1), out.draws_emitted);
    try std.testing.expectEqual(@as(usize, 0), comp.presenter_fsm.livePinCount());
}
