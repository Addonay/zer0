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

pub fn mapCursor(shape: ui.props.CursorShape) os.Cursor {
    return switch (shape) {
        .default => .default,
        .pointer => .pointer,
        .text => .text,
        .grab => .grab,
        .grabbing => .grabbing,
        .ew_resize => .ew_resize,
        .ns_resize => .ns_resize,
        .not_allowed => .not_allowed,
        .crosshair => .crosshair,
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

/// Launch a native window hosting `App`.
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
pub fn runWindowWith(
    comptime App: type,
    allocator: std.mem.Allocator,
    io: std.Io,
    init_ctx: anytype,
    options: runtime_mod.WindowOptions,
) !void {
    if (options.width == 0 or options.height == 0) return error.InvalidSize;
    if (options.frame_limit == 0) return;

    const plat = try os.Platform.init(.{ .allocator = allocator, .app_id = options.app_id });
    defer plat.deinit();

    const RuntimeT = runtime_mod.UiRuntime(App);
    const window = try plat.createWindow(.{
        .title = options.title,
        .app_id = options.app_id,
        .size = .{ .width = @floatFromInt(options.width), .height = @floatFromInt(options.height) },
        .min_size = if (options.min_width != null or options.min_height != null) .{
            .width = @floatFromInt(options.min_width orelse 0),
            .height = @floatFromInt(options.min_height orelse 0),
        } else null,
        .max_size = if (options.max_width != null or options.max_height != null) .{
            .width = @floatFromInt(options.max_width orelse 0),
            .height = @floatFromInt(options.max_height orelse 0),
        } else null,
        .resizable = options.resizable,
        .decorations = if (options.custom_chrome or !options.bordered) .none else .system,
        .transparent = options.transparent,
        .always_on_top = options.always_on_top,
        .opacity = options.opacity,
        .accept_drops = options.accept_drops,
    });
    defer window.destroy();

    const native = try nativeSurface(window);
    var ctx = try vk.Context.init(switch (native) {
        .x11 => .x11,
        .wayland => .wayland,
    }, .any);
    defer ctx.deinit();

    // Wayland: the compositor paces us with frame callbacks, so the host draws
    // on `.frame` and the swapchain may use mailbox.
    const paced = plat.backend() == .wayland;
    var physical = window.pixelSize();
    var surface = try vk.WindowSwapchain.init(&ctx, native, physical.width, physical.height, .{
        .transparent = options.transparent,
        .linear_blending = options.linear_blending,
        .externally_paced = paced,
    });
    defer surface.deinit();

    var backend = ctx.device_options();
    // Each draw takes up to two sets, and draws past the limit are skipped.
    backend.vulkan.descriptor_set_capacity = 16 * 1024;
    var dev = try gpu.Device.init(allocator, .{
        .backend = backend,
        .defaults = .{ .color_format = surface.color_format, .depth_format = .depth },
    });
    defer dev.deinit();
    defer ctx.wait_idle();

    const logical0 = window.logicalSize();
    const runtime = try RuntimeT.createWith(allocator, io, &dev, 1, core.geometry.Size.init(logical0.width, logical0.height), init_ctx);
    defer runtime.destroy();
    if (options.system_fallback) _ = try runtime.text.loadSystemFonts(io);

    const ClipboardBridge = struct {
        plat: *os.Platform,
        /// Request id of the outstanding paste, 0 when none.
        pending: u32 = 0,

        fn setText(raw: ?*anyopaque, text: []const u8) void {
            const br: *@This() = @ptrCast(@alignCast(raw.?));
            br.plat.setClipboardText(.clipboard, text) catch {};
        }

        fn setPrimary(raw: ?*anyopaque, text: []const u8) void {
            const br: *@This() = @ptrCast(@alignCast(raw.?));
            br.plat.setClipboardText(.primary, text) catch {};
        }

        fn requestPaste(raw: ?*anyopaque) void {
            const br: *@This() = @ptrCast(@alignCast(raw.?));
            br.pending = br.plat.readClipboardText(.clipboard);
        }

        fn requestPrimaryPaste(raw: ?*anyopaque) void {
            const br: *@This() = @ptrCast(@alignCast(raw.?));
            br.pending = br.plat.readClipboardText(.primary);
        }
    };
    var clip_bridge: ClipboardBridge = .{ .plat = plat };
    runtime.fields.set_clip_ctx = &clip_bridge;
    runtime.fields.set_clip_fn = ClipboardBridge.setText;
    runtime.fields.request_clip_fn = ClipboardBridge.requestPaste;
    runtime.fields.set_primary_fn = ClipboardBridge.setPrimary;
    runtime.fields.request_primary_fn = ClipboardBridge.requestPrimaryPaste;
    defer runtime.fields.set_clip_ctx = null;

    try runtime.handleSystemThemeChanged(plat.theme());
    try runtime.handleAppearanceChanged(plat.appearance(), options.reduce_motion);

    // Screen readers see the semantic tree through the platform bridge,
    // republished whenever the snapshot or the focused field changes.
    if (plat.accessibility() != null) runtime.host.a11y.platform_status = .platform_connected;
    var a11y_arena: std.heap.ArenaAllocator = .init(allocator);
    defer a11y_arena.deinit();
    var a11y_stamp: ?u64 = null;

    var ime_enabled = false;
    defer if (ime_enabled) window.setTextInput(null);

    for (options.initial_motions) |req| {
        if (!try runtime.startSpringOn(req)) return error.MotionTargetNotFound;
    }

    var pointer_pos: core.geometry.Point = core.geometry.Point.zero;
    var pointer_inside = false;
    var active_touches: std.StaticBitSet(256) = .empty;
    var touch_positions: [256]core.geometry.Point = @splat(core.geometry.Point.zero);
    var last_cursor: ui.props.CursorShape = .default;
    // On Wayland, true once the compositor asked for the next frame.
    var frame_ready = true;
    var last = std.Io.Clock.awake.now(io);
    const start_ns = last.nanoseconds;
    var wait_ns: ?u64 = 0;

    std.debug.print("zer0 {s} / Vulkan / {s}\n", .{ @tagName(native), ctx.device_label() });

    while (true) {
        plat.pump(wait_ns);
        const now = std.Io.Clock.awake.now(io);
        const dt = @as(f64, @floatFromInt(@max(0, last.durationTo(now).toNanoseconds()))) / 1e9;
        last = now;
        const event_ts_ns: i64 = @intCast(@max(0, now.nanoseconds - start_ns));

        while (plat.next()) |event| {
            if (@hasDecl(App, "onNativeEvent")) try runtime.app.onNativeEvent(window, event);
            const mods = plat.modifiers();
            switch (event.data) {
                .close_requested => {
                    if (options.trace) printTrace(runtime);
                    return;
                },
                .visible => runtime.needs_paint = true,
                .frame => {
                    frame_ready = true;
                    runtime.needs_paint = runtime.needs_paint or options.frame_limit != null;
                },
                .resized => |r| {
                    physical = r.pixels;
                    runtime.setViewport(core.geometry.Size.init(r.logical.width, r.logical.height));
                    runtime.needs_paint = true;
                },
                .pointer_enter, .pointer_motion => |p| {
                    pointer_inside = true;
                    pointer_pos = core.geometry.Point.init(p.x, p.y);
                    try runtime.handlePointer(.{
                        .kind = .move,
                        .position = pointer_pos,
                        .in_window = true,
                        .shift = mods.shift,
                        .ctrl = mods.ctrl,
                        .alt = mods.alt,
                        .super = mods.super,
                        .timestamp_ns = event_ts_ns,
                    });
                },
                .pointer_leave => {
                    pointer_inside = false;
                    runtime.handlePointerLeave();
                },
                .focus => |focused| if (!focused) {
                    active_touches = .empty;
                    runtime.handleWindowUnfocused();
                },
                .pointer_button => |b| {
                    pointer_pos = core.geometry.Point.init(b.x, b.y);
                    if (b.down) pointer_inside = true;
                    try runtime.handlePointer(.{
                        .kind = if (b.down) .down else .up,
                        .position = pointer_pos,
                        .button = mapMouseButton(b.button),
                        .clicks = b.clicks,
                        .in_window = b.down or pointer_inside,
                        .shift = mods.shift,
                        .ctrl = mods.ctrl,
                        .alt = mods.alt,
                        .super = mods.super,
                        .timestamp_ns = event_ts_ns,
                    });
                },
                .scroll => |s| {
                    // The router works in wheel notches of 40 logical points.
                    var dx = s.dx / 40.0;
                    var dy = s.dy / 40.0;
                    if (mods.shift and dx == 0) {
                        dx = dy;
                        dy = 0;
                    }
                    if (dx != 0 or dy != 0) try runtime.handlePointer(.{
                        .kind = .wheel,
                        .position = pointer_pos,
                        .wheel_dx = dx,
                        .wheel_dy = dy,
                        .scroll_inverted = s.inverted,
                        .shift = mods.shift,
                        .ctrl = mods.ctrl,
                        .alt = mods.alt,
                        .super = mods.super,
                        .timestamp_ns = event_ts_ns,
                    });
                },
                .touch => |t| {
                    const id: u8 = @truncate(t.id);
                    const pt = core.geometry.Point.init(t.x, t.y);
                    const was_active = active_touches.isSet(id);
                    switch (t.phase) {
                        .down, .move => {
                            active_touches.set(id);
                            touch_positions[id] = pt;
                        },
                        .up, .cancel => active_touches.unset(id),
                    }
                    const kind: runtime_mod.TouchEventKind = switch (t.phase) {
                        .down => .down,
                        .move => if (was_active) .move else .down,
                        .up => .up,
                        .cancel => .cancel,
                    };
                    try runtime.handleTouch(.{ .id = id, .kind = kind, .position = pt });
                    // The first finger also drives the pointer, as on every desktop.
                    if (id == 0 and (was_active or t.phase == .down)) {
                        pointer_pos = pt;
                        pointer_inside = t.phase != .cancel;
                        try runtime.handlePointer(.{
                            .kind = switch (kind) {
                                .down => .down,
                                .move => .move,
                                .up => .up,
                                .cancel => .cancel,
                            },
                            .position = pt,
                            .button = ui.input_router.PointerButton.left,
                            .source = .touch,
                            .pointer_id = t.id,
                            .in_window = t.phase != .cancel,
                            .timestamp_ns = event_ts_ns,
                        });
                    }
                },
                .pen => |pen| {
                    try runtime.handlePen(pen);
                    const pt = core.geometry.Point.init(pen.x, pen.y);
                    pointer_pos = pt;
                    const kind: ?ui.input_router.PointerEventKind = switch (pen.phase) {
                        .down, .button_down => .down,
                        .up, .button_up => .up,
                        .motion => .move,
                        .proximity_in, .proximity_out => null,
                    };
                    if (kind) |k| try runtime.handlePointer(.{
                        .kind = k,
                        .position = pt,
                        .button = switch (pen.phase) {
                            .button_down, .button_up => switch (pen.button) {
                                1 => ui.input_router.PointerButton.right,
                                2 => ui.input_router.PointerButton.middle,
                                3 => ui.input_router.PointerButton.back,
                                else => ui.input_router.PointerButton.forward,
                            },
                            else => ui.input_router.PointerButton.left,
                        },
                        .source = .pen,
                        .pointer_id = pen.pen,
                        .pressure = if (pen.phase == .up) 0 else pen.pressure,
                        .tilt_x = pen.tilt_x,
                        .tilt_y = pen.tilt_y,
                        .eraser = pen.tool == .eraser,
                        .timestamp_ns = event_ts_ns,
                    });
                },
                .pinch => |p| switch (p.phase) {
                    .begin => {},
                    .update => {
                        try runtime.handleGesture(.{ .zoom = p.scale });
                        if (p.rotation != 0) try runtime.handleGesture(.{ .rotate = p.rotation });
                    },
                    .end => try runtime.handleGesture(.commit),
                    .cancel => try runtime.handleGesture(.cancel),
                },
                .drop => |d| switch (d.phase) {
                    .enter => {
                        try runtime.handleOsDrop(.begin);
                        try runtime.handleOsDrop(.{ .position = core.geometry.Point.init(d.x, d.y) });
                    },
                    .motion => try runtime.handleOsDrop(.{ .position = core.geometry.Point.init(d.x, d.y) }),
                    .leave => try runtime.handleOsDrop(.end),
                    .drop => {
                        for (d.paths) |path| try runtime.handleOsDrop(.{ .file = path });
                        if (d.paths.len == 0) if (d.text) |text| try runtime.handleOsDrop(.{ .text = text });
                        try runtime.handleOsDrop(.end);
                    },
                },
                .clipboard_data => |c| if (c.request == clip_bridge.pending) {
                    clip_bridge.pending = 0;
                    if (c.bytes) |bytes| try runtime.handlePasteText(bytes);
                },
                .display_added, .display_removed, .display_changed, .window_display => try runtime.handleDisplayEvent(event),
                .clipboard_changed => |target| try runtime.handleClipboardChanged(target),
                .theme_changed => |theme| try runtime.handleSystemThemeChanged(theme),
                .appearance_changed => |a| try runtime.handleAppearanceChanged(a, options.reduce_motion),
                .delete_surrounding => |d| try runtime.handleDeleteSurrounding(d),
                .accessibility => |req| {
                    const verdict = try runtime.handleAccessibilityRequest(req);
                    if (options.trace) std.debug.print("A11Y {s} node={x} {s}\n", .{ @tagName(req.action), req.node, @tagName(verdict) });
                },
                .text => |text| if (!mods.ctrl and !mods.super) {
                    var it = (std.unicode.Utf8View.init(text) catch continue).iterator();
                    while (it.nextCodepoint()) |cp| try runtime.handleChar(cp);
                },
                .preedit => |p| try runtime.handlePreeditText(p.text, .{
                    std.math.lossyCast(u16, p.cursor_begin orelse @as(u32, @intCast(p.text.len))),
                    std.math.lossyCast(u16, p.cursor_end orelse @as(u32, @intCast(p.text.len))),
                }),
                .key => |k| {
                    if (k.down and !k.repeat and k.key == .escape) {
                        const busy = runtime.drag.mount.isValid() or runtime.isComposing() or runtime.hasOpenOverlay();
                        if (!busy and options.escape_quits) {
                            if (options.trace) printTrace(runtime);
                            return;
                        }
                    }
                    if (translateKey(k, event_ts_ns)) |kev| try runtime.handleKey(kev);
                },
                else => {},
            }

            if (runtime.ime_state_changed or (ime_enabled and runtime.ime_area_dirty)) {
                runtime.ime_state_changed = false;
                runtime.ime_area_dirty = false;
                if (runtime.isInputFocused()) {
                    window.setTextInput(runtime.focusedInputImeOptions() orelse os.TextInputState{});
                    ime_enabled = true;
                } else if (ime_enabled) {
                    window.setTextInput(null);
                    ime_enabled = false;
                }
            }

            const desired_cursor = runtime.cursorShape();
            if (desired_cursor != last_cursor) {
                window.setCursor(mapCursor(desired_cursor));
                last_cursor = desired_cursor;
            }

            if (options.trace and (runtime.stats.actions_dispatched > 0 or runtime.stats.drags_started > 0 or runtime.stats.drags_cancelled > 0 or runtime.stats.scroll_events > 0)) {
                printTrace(runtime);
            }
        }

        if (@hasDecl(App, "onHostTick")) {
            try runtime.app.onHostTick(runtime, window, &ctx);
        }

        const logical = window.logicalSize();
        const drawable = window.isVisible() and logical.width > 0 and logical.height > 0 and physical.width > 0 and physical.height > 0;
        const active = runtime.needs_paint or runtime.scheduler.hasDirty() or runtime.motions.needsFrame();
        var presented = false;
        if (drawable and (active or options.frame_limit != null) and (!paced or frame_ready)) {
            const eff_scale: f64 = @as(f64, @floatFromInt(physical.width)) / @as(f64, logical.width);
            const sig: renderer_mod.gpu_renderer.TargetSignature = .{
                .color_format = surface.color_format,
                .depth_format = .depth,
                .sample_count = 1,
            };
            // STRICT prepare-before-acquire: if prepare fails, NO swapchain image is acquired.
            const rel_ns: i64 = @intCast(@max(0, now.nanoseconds - start_ns));
            var prep = try runtime.prepareFrame(core.time.Instant.fromNs(rel_ns), dt, eff_scale, sig, physical.width, physical.height, options.clear_color);
            if (paced) window.requestFrame();
            if (try surface.acquire(physical.width, physical.height)) |sc| {
                // Verify the acquired extent matches the prepared candidate.
                if (!runtime.candidateMatchesExtent(sc.width, sc.height)) {
                    runtime.stats.extent_mismatches += 1;
                    runtime.discardCandidate();
                    physical = .{ .width = sc.width, .height = sc.height };
                    const retry_scale: f64 = @as(f64, @floatFromInt(sc.width)) / @as(f64, logical.width);
                    prep = runtime.prepareFrame(core.time.Instant.fromNs(rel_ns), 0.0, retry_scale, sig, sc.width, sc.height, options.clear_color) catch |err| {
                        ctx.wait_idle();
                        surface.needs_recreate = true;
                        runtime.needs_paint = true;
                        return err;
                    };
                    if (!runtime.candidateMatchesExtent(sc.width, sc.height)) {
                        runtime.discardCandidate();
                        ctx.wait_idle();
                        surface.needs_recreate = true;
                        runtime.needs_paint = true;
                        frame_ready = true;
                        wait_ns = 0;
                        continue;
                    }
                }
                runtime.text.syncAtlasToGpu();
                const draws_before = runtime.renderer.stats.draws_emitted;
                runtime.renderer.executePass(prep, .{ .swapchain = sc }, true);
                surface.present() catch |err| {
                    runtime.discardCandidate();
                    return err;
                };
                presented = true;
                runtime.stats.draws_emitted += (runtime.renderer.stats.draws_emitted - draws_before);
                runtime.stats.atlas_uploads = runtime.text.atlas_uploads;
                runtime.stats.frames_presented += 1;
                // Promote candidate -> displayed_snap ONLY after a successful present.
                runtime.promoteCandidate();
                if (options.trace) printTrace(runtime);
                if (options.frame_limit == runtime.stats.frames_presented) {
                    std.debug.print("presented {d} frames at {d}x{d}\n", .{ runtime.stats.frames_presented, sc.width, sc.height });
                    if (options.trace) printTrace(runtime);
                    return;
                }
            } else {
                runtime.discardCandidate();
                runtime.needs_paint = true;
            }
            // A frame callback rides on a commit; without a present none comes.
            frame_ready = !paced or !presented;
        } else if (!active) {
            runtime.stats.idle_waits += 1;
        }

        if (plat.accessibility()) |bridge| {
            const stamp = runtime.accessStamp();
            if (runtime.host.a11y.has_published and a11y_stamp != stamp) {
                a11y_stamp = stamp;
                _ = a11y_arena.reset(.retain_capacity);
                const nodes = try runtime.accessNodes(a11y_arena.allocator());
                bridge.update(window, options.title, runtime.host.a11y.snapshot_version, nodes) catch {};
            }
        } else runtime.host.a11y.platform_status = .in_process_only;

        const still_active = runtime.needs_paint or runtime.scheduler.hasDirty() or runtime.motions.needsFrame() or options.frame_limit != null;
        wait_ns = if (!drawable or !still_active)
            null
        else if (paced and !frame_ready)
            // Wait for the compositor, but never forever if it stops calling back.
            100 * std.time.ns_per_ms
        else
            0;
        if (@hasDecl(App, "nextHostWaitNs")) {
            const tick_now: i64 = @intCast(std.Io.Clock.awake.now(io).nanoseconds);
            if (runtime.app.nextHostWaitNs(tick_now)) |hw| {
                wait_ns = if (wait_ns) |cur| @min(cur, hw) else hw;
            }
        }
    }
}

pub fn printTrace(runtime: anytype) void {
    std.debug.print(
        "TRACE builders={d} commits={d} layouts={d} reshapes={d} draws={d} uploads={d} frames={d} actions={d} idle_waits={d} drags={d} cancels={d} scrolls={d} scopes={d} vrows={d} reveals={d} sel={d} snaps={d}\n",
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
        },
    );
}
