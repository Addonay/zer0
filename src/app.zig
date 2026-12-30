//! Authoritative retained UI runtime facade (`src/app.zig`).
//!
//! Decomposed into cohesive modules under `src/app/`:
//! - `structural.zig`: Live `v.read` dependency scheduling and scoped rebuilds.
//! - `editing.zig`: Retained `TextField`, IME preedit, clipboard, undo/redo.
//! - `input.zig`: Drag lifecycle and scroll/focus-reveal controllers.
//! - `scene_prep.zig`: OOM-safe label cache and scene snapshot emission.
//! - `runtime.zig`: `UiRuntime(App)` orchestrating the retained frame loop.
//! - `platform.zig`: `runWindow` and input translation for `zer0.os`.
//! - `application.zig`: `Application`, the native `zer0.os` + Vulkan window host.
const std = @import("std");
const core = @import("core/root.zig");
const reactive = @import("reactive/root.zig");
const ui = @import("ui/root.zig");
const scene = @import("scene/root.zig");
const gpu = @import("gpu");

pub const structural = @import("app/structural.zig");
pub const editing = @import("app/editing.zig");
pub const input = @import("app/input.zig");
pub const virtual_host = @import("app/virtual_host.zig");
pub const scene_prep = @import("app/scene_prep.zig");
pub const runtime = @import("app/runtime.zig");
pub const platform = @import("app/platform.zig");
pub const widget_host = @import("app/widget_host.zig");
pub const access_host = @import("app/access_host.zig");
pub const default_fonts = @import("app/default_fonts.zig");
pub const device_host = @import("app/device_host.zig");
pub const profile = @import("app/profile.zig");
pub const inspector_host = @import("app/inspector_host.zig");
pub const ui_handle = @import("app/ui_handle.zig");
pub const services = @import("app/services.zig");
pub const settings = @import("app/settings.zig");
pub const image_cache = @import("app/image_cache.zig");
pub const exif = @import("app/exif.zig");
pub const canvas_host = @import("app/canvas_host.zig");
pub const materials = @import("app/materials.zig");
pub const Ui = ui_handle.Ui;

pub const MotionRequest = runtime.MotionRequest;
pub const WindowOptions = runtime.WindowOptions;
pub const RuntimeStats = runtime.RuntimeStats;
pub const OsDropEvent = runtime.OsDropEvent;
pub const TouchEventKind = runtime.TouchEventKind;
pub const TouchEvent = runtime.TouchEvent;
pub const GestureEvent = runtime.GestureEvent;
pub const DragPhase = input.DragPhase;
pub const DragEvent = input.DragEvent;
pub const dark_theme = runtime.dark_theme;
pub const light_theme = runtime.light_theme;
pub const UiRuntime = runtime.UiRuntime;
pub const runWindow = platform.runWindow;
pub const runWindowWith = platform.runWindowWith;
pub const Application = @import("app/application.zig").Application;
pub const AppWindow = @import("app/application.zig").AppWindow;

test "UiRuntime reactive controls, semantic values, and failed rebuild rollback preserve actions" {
    const TestApp = struct {
        pub const Action = union(enum) { inc, dec, reset };
        graph: *reactive.Graph,
        count: reactive.Cell(i64),
        can_reset: reactive.Memo(bool),
        emit_dup_key: bool = false,

        fn computeCanReset(reads: *reactive.reads.Reads, cell: reactive.Cell(i64)) anyerror!bool {
            return (try reads.get(cell)) != 0;
        }

        pub fn init(graph: *reactive.Graph) !@This() {
            const count = try reactive.Cell(i64).create(graph, 0);
            const can_reset = try reactive.Memo(bool).create(graph, count, computeCanReset);
            return .{ .graph = graph, .count = count, .can_reset = can_reset };
        }

        pub fn view(self: *@This(), v: *ui.View(Action)) !void {
            var card = try v.panel(.card, .{ .gap = 12 });
            if (self.emit_dup_key) {
                try card.label(.dup, "A", .{});
                try card.label(.dup, "B", .{});
                return;
            }
            try card.number(.value, self.count, .{});
            var row = try card.row(.controls, .{ .gap = 8 });
            try row.button(.dec_btn, .{ .label = "-", .width = .{ .px = 60 }, .height = .{ .px = 40 }, .activate = .dec });
            try row.button(.inc_btn, .{ .label = "+", .width = .{ .px = 60 }, .height = .{ .px = 40 }, .activate = .inc });
            try row.button(.reset_btn, .{ .label = "Reset", .enabled = .bind(self.can_reset), .width = .{ .px = 80 }, .height = .{ .px = 40 }, .activate = .reset });
        }

        pub fn onAction(self: *@This(), action: Action) !void {
            const cur = try self.count.get();
            const next: i64 = switch (action) {
                .inc => cur + 1,
                .dec => cur - 1,
                .reset => 0,
            };
            try self.count.set(next);
        }
    };

    var dev = try gpu.Device.init(std.testing.allocator, .{
        .backend = .dummy,
        .defaults = .{ .color_format = .rgba8, .depth_format = .depth },
    });
    defer dev.deinit();

    const rt = try UiRuntime(TestApp).create(
        std.testing.allocator,
        std.testing.io,
        &dev,
        1,
        core.geometry.Size.init(480, 360),
    );
    defer rt.destroy();

    const fr0 = try rt.host.endFrame(core.time.Instant.fromNs(0));
    std.testing.allocator.free(fr0.semantic_patches);
    try std.testing.expectEqual(@as(u64, 1), rt.stats.builder_runs);
    try std.testing.expectEqual(@as(u64, 1), rt.stats.commits);

    // Initially Reset is disabled and numeric_value is 0.
    var saw_zero = false;
    var saw_disabled_reset = false;
    for (rt.host.a11y.currentNodes()) |sn| {
        if (sn.numeric_value == 0) saw_zero = true;
        if (sn.role == .button) {
            if (rt.host.tree.labelOf(sn.mount)) |lbl| {
                if (std.mem.eql(u8, lbl, "Reset")) {
                    saw_disabled_reset = sn.flags.disabled and !sn.flags.focusable;
                }
            }
        }
    }
    try std.testing.expect(saw_zero);
    try std.testing.expect(saw_disabled_reset);

    // Tab to '-', Tab to '+', Space -> increments 0 -> 1 without rerunning builder!
    try rt.handleKey(.{ .code = .tab, .down = true });
    try rt.handleKey(.{ .code = .tab, .down = true });
    try std.testing.expect(rt.keyboard_focus_visible);
    try rt.handleKey(.{ .code = .space, .down = true });
    try std.testing.expectEqual(@as(i64, 1), try rt.app.count.peek(rt.graph));
    try std.testing.expectEqual(@as(u64, 1), rt.stats.builder_runs);

    const fr1 = try rt.host.endFrame(core.time.Instant.fromNs(16_000_000));
    defer std.testing.allocator.free(fr1.semantic_patches);
    var saw_value_changed = false;
    for (fr1.semantic_patches) |p| {
        if (p.group == .value_changed) saw_value_changed = true;
    }
    try std.testing.expect(saw_value_changed);

    var saw_enabled_reset = false;
    for (rt.host.a11y.currentNodes()) |sn| {
        if (sn.role == .button) {
            if (rt.host.tree.labelOf(sn.mount)) |lbl| {
                if (std.mem.eql(u8, lbl, "Reset")) {
                    saw_enabled_reset = !sn.flags.disabled and sn.flags.focusable;
                }
            }
        }
    }
    try std.testing.expect(saw_enabled_reset);

    // Failed rebuild (DuplicateKey) preserves previous tree AND previous typed actions map!
    rt.app.emit_dup_key = true;
    try std.testing.expectError(error.DuplicateKey, rt.rebuildAndCommit());
    try std.testing.expectEqual(@as(u64, 1), rt.stats.failed_commits);
    rt.app.emit_dup_key = false;

    try rt.handleKey(.{ .code = .enter, .down = true });
    try std.testing.expectEqual(@as(i64, 2), try rt.app.count.peek(rt.graph));

    // Target color encoding restores #2563eb for UNORM while keeping sRGB linear.
    const lin = scene.color_space.LinearPremul.fromSrgbHex(0x2563eb, 1.0);
    const enc = scene_prep.encodeForTarget(lin, false);
    try std.testing.expectApproxEqAbs(@as(f32, 0x25) / 255.0, enc.r, 0.01);
    try std.testing.expectApproxEqAbs(@as(f32, 0x63) / 255.0, enc.g, 0.01);
    try std.testing.expectApproxEqAbs(@as(f32, 0xeb) / 255.0, enc.b, 0.01);
    const pass = scene_prep.encodeForTarget(lin, true);
    try std.testing.expectEqual(lin.r, pass.r);
}

test {
    _ = image_cache;
    _ = @import("app/svg_image.zig");
    _ = canvas_host;
    _ = materials;
}
