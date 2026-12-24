//! Native Linux window host (`runWindow`) connecting `wio` + Vulkan swapchain
//! presentation to `UiRuntime(App)`, including IME text input lifecycle,
//! clipboard hooks, key repeat, and strict prepare-before-acquire promotion.
const std = @import("std");
const wio = @import("wio");
const core = @import("../core/root.zig");
const ui = @import("../ui/root.zig");
const gpu = @import("../gpu/root.zig");
const renderer_mod = @import("../renderer/root.zig");
const vk = renderer_mod.vulkan;
const runtime_mod = @import("runtime.zig");

pub fn mapCursor(shape: ui.props.CursorShape) wio.Cursor {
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

pub fn translateKey(key: wio.Key, mods: wio.Modifiers) ?ui.input_router.KeyEvent {
    const code: ui.input_router.KeyCode = switch (key) {
        .tab => .tab,
        .space => .space,
        .enter, .kp_enter => .enter,
        .escape => .escape,
        .backspace => .backspace,
        .delete => .delete,
        .up => .arrow_up,
        .down => .arrow_down,
        .left => .arrow_left,
        .right => .arrow_right,
        .home => .home,
        .end => .end,
        .page_up => .page_up,
        .page_down => .page_down,
        .a => .key_a,
        .b => .key_b,
        .c => .key_c,
        .d => .key_d,
        .e => .key_e,
        .f => .key_f,
        .g => .key_g,
        .h => .key_h,
        .i => .key_i,
        .j => .key_j,
        .k => .key_k,
        .l => .key_l,
        .m => .key_m,
        .n => .key_n,
        .o => .key_o,
        .p => .key_p,
        .q => .key_q,
        .r => .key_r,
        .s => .key_s,
        .t => .key_t,
        .u => .key_u,
        .v => .key_v,
        .w => .key_w,
        .x => .key_x,
        .y => .key_y,
        .z => .key_z,
        .@"0", .kp_0 => .digit_0,
        .@"1", .kp_1 => .digit_1,
        .@"2", .kp_2 => .digit_2,
        .@"3", .kp_3 => .digit_3,
        .@"4", .kp_4 => .digit_4,
        .@"5", .kp_5 => .digit_5,
        .@"6", .kp_6 => .digit_6,
        .@"7", .kp_7 => .digit_7,
        .@"8", .kp_8 => .digit_8,
        .@"9", .kp_9 => .digit_9,
        .f1 => .f1,
        .f2 => .f2,
        .f3 => .f3,
        .f4 => .f4,
        .f5 => .f5,
        .f6 => .f6,
        .f7 => .f7,
        .f8 => .f8,
        .f9 => .f9,
        .f10 => .f10,
        .f11 => .f11,
        .f12 => .f12,
        else => return null,
    };
    return .{
        .code = code,
        .shift = mods.shift,
        .ctrl = mods.control,
        .alt = mods.alt,
        .super = mods.gui,
        .down = true,
    };
}

/// Launch a native Linux (Wayland or X11 via `wio` + Vulkan) window hosting `App`.
pub fn runWindow(
    comptime App: type,
    allocator: std.mem.Allocator,
    io: std.Io,
    options: runtime_mod.WindowOptions,
) !void {
    return runWindowWith(App, allocator, io, {}, options);
}

/// Launch a native Linux window passing an explicit application-owned `init_ctx`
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

    try wio.init(.{ .allocator = allocator, .io = io, .eventFn = wio.EventQueue.eventFn });
    defer wio.deinit();

    var events: wio.EventQueue = .empty;
    defer events.deinit();

    var logical: wio.Size = .{ .width = options.width, .height = options.height };
    var physical = logical;
    var scale_hint: f32 = 1.0;

    var window = try wio.Window.create(.{
        .title = options.title,
        .transparent = options.transparent,
        .custom_chrome = options.custom_chrome,
        .app_id = options.app_id,
        .size = logical,
        .scale = 1,
        .event_fn_data = &events,
    });
    defer window.destroy();

    const native: vk.NativeSurface = switch (wio.backend.nativeSurface(window.backend)) {
        .wayland => |w| .{ .wayland = .{ .display = w.display, .surface = w.surface } },
        .x11 => |x| .{ .x11 = .{ .display = x.display, .window = x.window } },
    };
    var ctx = try vk.Context.init(switch (native) {
        .x11 => .x11,
        .wayland => .wayland,
    }, .any);
    defer ctx.deinit();

    var surface = try vk.WindowSwapchain.init(&ctx, native, physical.width, physical.height, .{ .transparent = options.transparent, .linear_blending = options.linear_blending });
    defer surface.deinit();

    var dev = try gpu.Device.init(allocator, .{
        .backend = ctx.device_options(),
        .defaults = .{ .color_format = surface.color_format, .depth_format = .depth },
    });
    defer dev.deinit();
    defer ctx.wait_idle();

    const RuntimeT = runtime_mod.UiRuntime(App);
    const runtime = try RuntimeT.createWith(
        allocator,
        io,
        &dev,
        1,
        core.geometry.Size.init(@floatFromInt(logical.width), @floatFromInt(logical.height)),
        init_ctx,
    );
    defer runtime.destroy();
    if (options.system_fallback) _ = try runtime.text.loadSystemFonts(io);

    const ClipboardBridge = struct {
        window: *wio.Window,
        runtime: ?*RuntimeT,

        fn setText(raw: ?*anyopaque, text: []const u8) void {
            const br: *@This() = @ptrCast(@alignCast(raw.?));
            br.window.setClipboardText(text);
        }

        fn onPaste(raw: ?*anyopaque, text: []const u8) void {
            const br: *@This() = @ptrCast(@alignCast(raw.?));
            const rt = br.runtime orelse return;
            rt.handlePasteText(text) catch {};
        }

        fn requestPaste(raw: ?*anyopaque) void {
            const br: *@This() = @ptrCast(@alignCast(raw.?));
            if (br.runtime == null) return;
            br.window.getClipboardText(.{
                .function = onPaste,
                .data = raw,
            });
        }
    };
    var clip_bridge: ClipboardBridge = .{ .window = &window, .runtime = runtime };
    defer clip_bridge.runtime = null;
    runtime.fields.set_clip_ctx = &clip_bridge;
    runtime.fields.set_clip_fn = ClipboardBridge.setText;
    runtime.fields.request_clip_fn = ClipboardBridge.requestPaste;

    var ime_enabled = false;
    defer if (ime_enabled) window.disableTextInput();

    if (options.reduce_motion) runtime.setReduceMotion(true);
    for (options.initial_motions) |req| {
        if (!try runtime.startSpringOn(req)) return error.MotionTargetNotFound;
    }

    var mods: wio.Modifiers = .{};
    var pointer_pos: core.geometry.Point = core.geometry.Point.zero;
    var pointer_inside = false;
    var visible = false;
    var last_cursor: ui.props.CursorShape = .default;
    var last = std.Io.Clock.awake.now(io);
    const start_ns = last.nanoseconds;

    std.debug.print("zer0 {s} / Vulkan / {s}\n", .{ @tagName(native), ctx.device_label() });

    while (true) {
        wio.update();
        const now = std.Io.Clock.awake.now(io);
        const dt = @as(f64, @floatFromInt(@max(0, last.durationTo(now).toNanoseconds()))) / 1e9;
        last = now;

        while (events.pop()) |event| {
            if (@hasDecl(App, "onNativeEvent")) try runtime.app.onNativeEvent(&window, event);
            switch (event) {
                .close => {
                    if (options.trace) printTrace(runtime);
                    return;
                },
                .modifiers => |m| mods = m,
                .visible => {
                    visible = true;
                    runtime.needs_paint = true;
                },
                .hidden => visible = false,
                .draw => runtime.needs_paint = true,
                .size_physical => |size| {
                    physical = size;
                    runtime.needs_paint = true;
                },
                .size_logical => |size| {
                    logical = size;
                    runtime.setViewport(core.geometry.Size.init(@floatFromInt(size.width), @floatFromInt(size.height)));
                },
                .scale => |s| {
                    if (s > 0) scale_hint = s;
                    runtime.needs_paint = true;
                },
                .mouse => |pos| {
                    pointer_inside = pos.x >= 0 and pos.y >= 0 and pos.x < logical.width and pos.y < logical.height;
                    pointer_pos = core.geometry.Point.init(@floatFromInt(pos.x), @floatFromInt(pos.y));
                    try runtime.handlePointer(.{ .kind = .move, .position = pointer_pos, .in_window = pointer_inside });
                },
                .mouse_leave => {
                    pointer_inside = false;
                    runtime.handlePointerLeave();
                },
                .unfocused => {
                    runtime.handleWindowUnfocused();
                },
                .mouse_press => |btn| {
                    if (btn == .left) {
                        pointer_inside = true;
                        try runtime.handlePointer(.{ .kind = .down, .position = pointer_pos, .button = 0, .in_window = true });
                    } else if (btn == .right) {
                        pointer_inside = true;
                        try runtime.handlePointer(.{ .kind = .down, .position = pointer_pos, .button = 1, .in_window = true });
                    }
                },
                .mouse_release => |btn| {
                    if (btn == .left) {
                        try runtime.handlePointer(.{ .kind = .up, .position = pointer_pos, .button = 0, .in_window = pointer_inside });
                    } else if (btn == .right) {
                        try runtime.handlePointer(.{ .kind = .up, .position = pointer_pos, .button = 1, .in_window = pointer_inside });
                    }
                },
                .scroll_vertical => |dy| {
                    if (mods.shift) {
                        try runtime.handlePointer(.{ .kind = .wheel, .position = pointer_pos, .wheel_dx = dy });
                    } else {
                        try runtime.handlePointer(.{ .kind = .wheel, .position = pointer_pos, .wheel_dy = dy });
                    }
                },
                .scroll_horizontal => |dx| {
                    try runtime.handlePointer(.{ .kind = .wheel, .position = pointer_pos, .wheel_dx = dx });
                },
                .char => |cp| {
                    if (!mods.control) {
                        try runtime.handleChar(cp);
                    }
                },
                .preview_reset => {
                    runtime.handlePreeditReset();
                },
                .preview_char => |cp| {
                    try runtime.handlePreeditChar(cp);
                },
                .preview_cursor => |cursor| {
                    runtime.handlePreeditCursor(cursor);
                },
                .key_press => |k| {
                    if (k.physical == .escape) {
                        if (runtime.drag.mount.isValid() or runtime.isComposing() or runtime.hasOpenOverlay()) {
                            try runtime.handleKey(.{ .code = .escape, .shift = mods.shift, .ctrl = mods.control, .down = true });
                            continue;
                        }
                        if (options.escape_quits) {
                            if (options.trace) printTrace(runtime);
                            return;
                        }
                        try runtime.handleKey(.{ .code = .escape, .shift = mods.shift, .ctrl = mods.control, .down = true });
                        continue;
                    }
                    if (translateKey(k.physical, mods)) |kev| {
                        try runtime.handleKey(kev);
                    }
                },
                .key_repeat => |k| {
                    if (translateKey(k.physical, mods)) |kev| {
                        if (kev.code == .backspace or kev.code == .delete or
                            kev.code == .arrow_left or kev.code == .arrow_right or
                            kev.code == .arrow_up or kev.code == .arrow_down or
                            kev.code == .home or kev.code == .end or
                            kev.code == .page_up or kev.code == .page_down)
                        {
                            try runtime.handleKey(kev);
                        }
                    }
                },
                else => {},
            }

            if (runtime.ime_state_changed) {
                runtime.ime_state_changed = false;
                const want_ime = runtime.isInputFocused();
                if (want_ime and !ime_enabled) {
                    window.enableTextInput(.{ .cursor = null });
                    ime_enabled = true;
                } else if (!want_ime and ime_enabled) {
                    window.disableTextInput();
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

        const drawable = visible and logical.width > 0 and logical.height > 0 and physical.width > 0 and physical.height > 0;
        const active = runtime.needs_paint or runtime.scheduler.hasDirty() or runtime.motions.needsFrame();
        if (drawable and (active or options.frame_limit != null)) {
            const eff_scale: f64 = if (logical.width > 0)
                @as(f64, @floatFromInt(physical.width)) / @as(f64, @floatFromInt(logical.width))
            else
                @floatCast(scale_hint);
            const sig: renderer_mod.gpu_renderer.TargetSignature = .{
                .color_format = surface.color_format,
                .depth_format = .depth,
                .sample_count = 1,
            };
            // STRICT prepare-before-acquire: if prepare fails, NO swapchain image is acquired!
            const rel_ns: i64 = @intCast(@max(0, now.nanoseconds - start_ns));
            var prep = try runtime.prepareFrame(
                core.time.Instant.fromNs(rel_ns),
                dt,
                eff_scale,
                sig,
                physical.width,
                physical.height,
                options.clear_color,
            );
            if (try surface.acquire(physical.width, physical.height)) |sc| {
                // Verify acquired dimensions actually match prepared candidate viewport!
                if (!runtime.candidateMatchesExtent(sc.width, sc.height)) {
                    runtime.stats.extent_mismatches += 1;
                    runtime.discardCandidate();
                    physical = .{ .width = @intCast(sc.width), .height = @intCast(sc.height) };
                    const retry_scale: f64 = if (logical.width > 0)
                        @as(f64, @floatFromInt(sc.width)) / @as(f64, @floatFromInt(logical.width))
                    else
                        @floatCast(scale_hint);
                    prep = runtime.prepareFrame(
                        core.time.Instant.fromNs(rel_ns),
                        0.0,
                        retry_scale,
                        sig,
                        sc.width,
                        sc.height,
                        options.clear_color,
                    ) catch |err| {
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
                runtime.stats.draws_emitted += (runtime.renderer.stats.draws_emitted - draws_before);
                runtime.stats.atlas_uploads = runtime.text.atlas_uploads;
                runtime.stats.frames_presented += 1;
                // Promote candidate -> displayed_snap ONLY after successful present().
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
        } else {
            runtime.stats.idle_waits += 1;
        }

        const wait_ns: ?u64 = if (drawable and (runtime.needs_paint or runtime.scheduler.hasDirty() or runtime.motions.needsFrame() or options.frame_limit != null))
            8 * std.time.ns_per_ms
        else
            null;
        wio.wait(.{ .timeout_ns = wait_ns });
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
