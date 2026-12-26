//! Comprehensive integration and numerical invariance test suite covering
//! spec/18-springs.md, spec/19-motion.md, spec/27-physics.md,
//! spec/28-motion-review.md, and spec/47-motion-api.md.
const std = @import("std");
const core = @import("../core/root.zig");
const ids = @import("ids.zig");
const tolerances = @import("tolerances.zig");
const reduced_motion = @import("reduced_motion.zig");
const spring_params = @import("spring_params.zig");
const spring_solver = @import("spring_solver.zig");
const spring_presets = @import("spring_presets.zig");
const inertia = @import("inertia.zig");
const rubberband = @import("rubberband.zig");
const snap = @import("snap.zig");
const gesture_spring = @import("../experimental/motion/gesture_spring.zig");
const simulation = @import("simulation.zig");
const timeline_mod = @import("timeline.zig");
const engine_mod = @import("engine.zig");
const quality_review = @import("../experimental/motion/quality_review.zig");

test "60/120/144/240Hz sample-rate invariance for analytic springs" {
    const rates = [_]f64{ 60.0, 120.0, 144.0, 240.0 };
    const p = spring_presets.sheet;
    var ref_x: ?f64 = null;
    var ref_v: ?f64 = null;
    const total_s: f64 = 0.25;

    for (rates) |hz| {
        var s = try spring_solver.AnalyticSpring.init(0.0, 300.0, p, tolerances.Tolerance.subpixel);
        const dt = 1.0 / hz;
        const steps: usize = @intFromFloat(@round(total_s * hz));
        const rem = total_s - @as(f64, @floatFromInt(steps)) * dt;
        for (0..steps) |_| _ = try s.advanceDt(dt);
        if (rem > 0) _ = try s.advanceDt(rem);
        if (ref_x) |rx| {
            try std.testing.expectApproxEqAbs(rx, s.position, 1e-8);
            try std.testing.expectApproxEqAbs(ref_v.?, s.velocity, 1e-7);
        } else {
            ref_x = s.position;
            ref_v = s.velocity;
        }
    }
}

test "damped spring mechanical energy decreases monotonically across steps" {
    const p = spring_presets.bouncy;
    var s = try spring_solver.AnalyticSpring.init(0.0, 100.0, p, tolerances.Tolerance.subpixel);
    var prev_e = s.energy();
    for (0..60) |_| {
        _ = try s.advanceDt(1.0 / 60.0);
        const e = s.energy();
        try std.testing.expect(e <= prev_e + 1e-9);
        prev_e = e;
    }
}

test "equal-time retargets and backward timestamps keep solver stable" {
    const p = spring_presets.snappy;
    var s = try spring_solver.AnalyticSpring.init(0.0, 100.0, p, tolerances.Tolerance.pixels);
    _ = try s.advanceTo(0.0);
    _ = try s.advanceTo(0.05);
    try s.retarget(200.0, 0.05);
    try s.retarget(50.0, 0.05);
    try s.retarget(150.0, 0.05);
    try std.testing.expect(std.math.isFinite(s.position));
    try std.testing.expect(std.math.isFinite(s.velocity));
    _ = try s.advanceTo(0.01); // backward timestamp discarded
    try std.testing.expectEqual(@as(u64, 1), s.backward_timestamps);
}

test "gesture replay: fling, interrupt at 70ms, drag over edge, release across display rates" {
    const rates = [_]f64{ 60.0, 120.0, 240.0 };
    const stops = [_]f64{ 0, 270, 600 };
    var ref_target: ?f64 = null;
    var ref_pos: ?f64 = null;
    const prefs: reduced_motion.MotionPreferences = .{};

    for (rates) |hz| {
        const dt = 1.0 / hz;
        var st = try inertia.InertiaState.launch(0, 1800, 5.5, 0, 600, spring_presets.sheet);
        // Run 70ms then interrupt with a drag past the bottom edge.
        var t: f64 = 0;
        while (t + dt <= 0.070) : (t += dt) {
            _ = try st.advanceDt(dt);
        }
        if (0.070 > t) _ = try st.advanceDt(0.070 - t);

        var gs = try gesture_spring.GestureSpring.init(st.position, 0, 600, spring_presets.sheet);
        gs.beginDrag(st.position, 0.070);
        gs.moveDrag(-60, 0.100, prefs); // drag across min edge
        const pick = (try gs.releaseToStops(&stops, prefs)).?;
        const expected = snap.selectStop(&stops, gs.position(), rubberband.transformVelocity(gs.tracker.estimate(), gs.raw_position, gs.rubber_limit), gs.snap_policy).?;
        try std.testing.expectEqual(expected.index, pick.index);
        if (ref_target) |rt| {
            try std.testing.expectEqual(rt, pick.target);
            try std.testing.expectApproxEqAbs(ref_pos.?, gs.position(), 1e-2);
        } else {
            ref_target = pick.target;
            ref_pos = gs.position();
        }
    }
}

test "seeded fixed-step simulation replays identically across runs" {
    var a = try simulation.Simulation.init(std.testing.allocator, .{ .seed = 999, .gravity_y = 500 });
    defer a.deinit();
    var b = try simulation.Simulation.init(std.testing.allocator, .{ .seed = 999, .gravity_y = 500 });
    defer b.deinit();

    const a0 = try a.addBody(0, 0, 0);
    const a1 = try a.addBody(50, 20, 1);
    const b0 = try b.addBody(0, 0, 0);
    const b1 = try b.addBody(50, 20, 1);
    try a.addLink(.{ .a = a0, .b = a1, .rest_length = 60, .stiffness = 120, .damping = 8 });
    try b.addLink(.{ .a = b0, .b = b1, .rest_length = 60, .stiffness = 120, .damping = 8 });
    a.applyImpulse(a1, a.nextJitter(50), 0);
    b.applyImpulse(b1, b.nextJitter(50), 0);

    for (0..30) |_| {
        _ = a.advance(1.0 / 60.0);
        _ = b.advance(1.0 / 60.0);
    }
    try std.testing.expectEqual(a.bodies.items[a1].x, b.bodies.items[b1].x);
    try std.testing.expectEqual(a.bodies.items[a1].y, b.bodies.items[b1].y);
}

test "end-to-end engine, timeline, reduced motion, and quality review cooperate cleanly" {
    var engine = engine_mod.MotionEngine.init(std.testing.allocator);
    defer engine.deinit();
    var tl = timeline_mod.Timeline.init(std.testing.allocator, 1);
    defer tl.deinit();
    const intro = try tl.addNode(1, .{ .absolute = 0 }, 0.22, false);
    _ = try tl.addNode(2, .{ .after_start = .{ .node = intro, .offset_s = 0.045 } }, 0.3, false);
    try tl.advanceDt(0.5);
    try std.testing.expect(tl.finished);

    const mount = ids.MountId.init(5, 1);
    _ = try engine.startSpring(ids.TrackKey.init(mount, .translate_x, 0), 0, 100, spring_presets.sheet, .reactive);
    engine.setReduceMotion(true);
    try std.testing.expect(!engine.needsFrame());

    const rep = try quality_review.runAllFive(std.testing.allocator);
    try std.testing.expect(rep.passed);
    _ = core.time.Duration.fromMs(10);
}
