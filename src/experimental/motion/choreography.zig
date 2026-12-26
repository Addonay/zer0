//! High-level declarative choreography recipes built on top of `MotionEngine`,
//! `spring_presets`, `easing`, and `stagger` (sheet enter/exit, modal pop +
//! backdrop dim, tab indicator pill spring, toast slide/stack, list FLIP wave).
const std = @import("std");
const ids = @import("../../motion/ids.zig");
const errors = @import("../../motion/errors.zig");
const spring_presets = @import("../../motion/spring_presets.zig");
const easing = @import("../../motion/easing.zig");
const engine_mod = @import("../../motion/engine.zig");

pub fn openModal(
    engine: *engine_mod.MotionEngine,
    dialog_mount: ids.MountId,
    backdrop_mount: ids.MountId,
) errors.Error!void {
    _ = try engine.startSpring(
        ids.TrackKey.init(dialog_mount, .scale, 0),
        0.94,
        1.0,
        spring_presets.popover,
        .transition,
    );
    _ = try engine.startSpring(
        ids.TrackKey.init(dialog_mount, .opacity, 0),
        0.0,
        1.0,
        spring_presets.snappy,
        .transition,
    );
    _ = try engine.startTween(
        ids.TrackKey.init(backdrop_mount, .opacity, 0),
        0.0,
        1.0,
        0.18,
        easing.EasingSpec.out_cubic,
        .transition,
    );
}

pub fn closeModal(
    engine: *engine_mod.MotionEngine,
    dialog_mount: ids.MountId,
    backdrop_mount: ids.MountId,
) errors.Error!void {
    _ = try engine.startTween(
        ids.TrackKey.init(dialog_mount, .scale, 0),
        1.0,
        0.96,
        0.14,
        easing.EasingSpec.in_cubic,
        .transition,
    );
    _ = try engine.startTween(
        ids.TrackKey.init(dialog_mount, .opacity, 0),
        1.0,
        0.0,
        0.14,
        easing.EasingSpec.in_cubic,
        .transition,
    );
    _ = try engine.startTween(
        ids.TrackKey.init(backdrop_mount, .opacity, 0),
        1.0,
        0.0,
        0.14,
        easing.EasingSpec.in_cubic,
        .transition,
    );
}

pub fn moveTabIndicator(
    engine: *engine_mod.MotionEngine,
    indicator_mount: ids.MountId,
    target_x: f64,
    target_width: f64,
    current_x: f64,
    current_width: f64,
) errors.Error!void {
    _ = try engine.startSpring(
        ids.TrackKey.init(indicator_mount, .translate_x, 0),
        current_x,
        target_x,
        spring_presets.snappy,
        .reactive,
    );
    _ = try engine.startSpring(
        ids.TrackKey.init(indicator_mount, .width, 0),
        current_width,
        target_width,
        spring_presets.snappy,
        .reactive,
    );
}

pub fn presentToast(
    engine: *engine_mod.MotionEngine,
    toast_mount: ids.MountId,
    stack_y: f64,
) errors.Error!void {
    _ = try engine.startSpring(
        ids.TrackKey.init(toast_mount, .translate_y, 0),
        stack_y + 24.0,
        stack_y,
        spring_presets.sheet,
        .transition,
    );
    _ = try engine.startSpring(
        ids.TrackKey.init(toast_mount, .opacity, 0),
        0.0,
        1.0,
        spring_presets.snappy,
        .transition,
    );
}

test "choreography helpers launch coordinated tracks and settle cleanly" {
    var engine = engine_mod.MotionEngine.init(std.testing.allocator);
    defer engine.deinit();
    const dlg = ids.MountId.init(10, 1);
    const bd = ids.MountId.init(11, 1);
    const pill = ids.MountId.init(12, 1);

    try openModal(&engine, dlg, bd);
    try moveTabIndicator(&engine, pill, 160, 96, 0, 80);
    try std.testing.expectEqual(@as(usize, 5), engine.activeTrackCount());

    var guard: usize = 0;
    while (try engine.tick(1.0 / 60.0)) : (guard += 1) {
        if (guard > 300) break;
    }
    try std.testing.expect(!engine.needsFrame());
}
