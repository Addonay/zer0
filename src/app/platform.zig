//! Native window host (`runWindow`): connects `zer0.os` and a Vulkan
//! swapchain to `UiRuntime(App)`, including IME, clipboard, drag and drop,
//! frame pacing and strict prepare-before-acquire promotion.
//!
//! Frame pacing: on Wayland the compositor paces the window through frame
//! callbacks, so the host draws only after a `.frame` event and never blocks
//! on a hidden window (the swapchain uses mailbox). On X11 the FIFO swapchain
//! paces presentation.
const std = @import("std");
const os = @import("../os/root.zig");
const core = @import("../core/root.zig");
const ui = @import("../ui/root.zig");
const gpu = @import("gpu");
const renderer_mod = @import("../renderer/root.zig");
const vk = @import("gpu").vulkan;
const runtime_mod = @import("runtime.zig");
const Application = @import("application.zig").Application;

pub fn mapCursor(shape: ui.props.CursorShape) os.Cursor {
    comptime std.debug.assert(@typeInfo(ui.props.CursorShape).@"enum".field_names.len == @typeInfo(os.Cursor).@"enum".field_names.len);
    return switch (shape) {
        inline else => |s| @field(os.Cursor, @tagName(s)),
    };
}

/// Translate an OS key event for the input router. Keypad digits and Enter
/// fold onto their main-block keys; the physical key keeps its position. A key
/// that means nothing in `Key` (a typed "é") is left to its `.text` event.
pub fn translateKey(k: os.Event.KeyEvent, timestamp_ns: i64) ?ui.input_router.KeyEvent {
    if (k.key == .unknown) return null;
    return .{
        .code = k.key.unified(),
        .physical = if (k.physical != .unknown) k.physical.unified() else null,
        .shift = k.mods.shift,
        .ctrl = k.mods.ctrl,
        .alt = k.mods.alt,
        .super = k.mods.super,
        .caps_lock = k.mods.caps_lock,
        .num_lock = k.mods.num_lock,
        .alt_gr = k.mods.alt_gr,
        .repeat = k.repeat,
        .down = k.down,
        .timestamp_ns = timestamp_ns,
    };
}

pub fn mapMouseButton(btn: os.MouseButton) u8 {
    return switch (btn) {
        .left => ui.input_router.PointerButton.left,
        .right => ui.input_router.PointerButton.right,
        .middle => ui.input_router.PointerButton.middle,
        .back => ui.input_router.PointerButton.back,
        .forward, .other => ui.input_router.PointerButton.forward,
    };
}

pub fn nativeSurface(win: *os.Window) !vk.NativeSurface {
    return switch (win.nativeSurface()) {
        .wayland => |w| .{ .wayland = .{ .display = w.display, .surface = w.surface } },
        .x11 => |x| .{ .x11 = .{ .display = x.display, .window = x.window } },
        .none => error.NoNativeSurface,
    };
}

/// Launch a native window hosting `App` and return when it closes.
pub fn runWindow(
    comptime App: type,
    allocator: std.mem.Allocator,
    io: std.Io,
    options: runtime_mod.WindowOptions,
) !void {
    return runWindowWith(App, allocator, io, {}, options);
}

/// Launch a native window passing an explicit application-owned `init_ctx`
/// into `App.initWith(allocator, graph, init_ctx)` (no process globals needed).
/// Returns when the window and every window opened from it are closed.
pub fn runWindowWith(
    comptime App: type,
    allocator: std.mem.Allocator,
    io: std.Io,
    init_ctx: anytype,
    options: runtime_mod.WindowOptions,
) !void {
    if (options.frame_limit == 0) return;
    const app = try Application.init(allocator, io, .{ .app_id = options.app_id });
    defer app.deinit();
    _ = try app.open(App, init_ctx, options);
    try app.run();
}

pub fn printTrace(runtime: anytype) void {
    std.debug.print(
        "TRACE builders={d} commits={d} layouts={d} reshapes={d} draws={d} uploads={d} frames={d} actions={d} idle_waits={d} drags={d} cancels={d} scrolls={d} scopes={d} vrows={d} reveals={d} sel={d} snaps={d} skipped={d}\n",
        .{
            runtime.stats.builder_runs,
            runtime.stats.commits,
            runtime.stats.layout_runs,
            runtime.stats.text_reshapes,
            runtime.stats.draws_emitted,
            runtime.stats.atlas_uploads,
            runtime.stats.frames_presented,
            runtime.stats.actions_dispatched,
            runtime.stats.idle_waits,
            runtime.stats.drags_started,
            runtime.stats.drags_cancelled,
            runtime.stats.scroll_events,
            runtime.stats.scope_builder_runs,
            runtime.stats.virtual_row_builds,
            runtime.stats.virtual_reveals,
            runtime.stats.selection_toggles,
            runtime.stats.snaps_reused,
            runtime.stats.frames_skipped,
        },
    );
}
