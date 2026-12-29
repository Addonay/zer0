//! Native Linux window host (`runWindow`) connecting `wio` + Vulkan swapchain
//! presentation to `UiRuntime(App)`, including IME text input lifecycle,
//! clipboard hooks, key repeat, and strict prepare-before-acquire promotion.
const std = @import("std");
const wio = @import("wio");
const core = @import("../core/root.zig");
const ui = @import("../ui/root.zig");
const gpu = @import("gpu");
const renderer_mod = @import("../renderer/root.zig");
const vk = @import("gpu").vulkan;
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

pub fn mapKeyCode(key: wio.Key) ?ui.input_router.KeyCode {
    return switch (key) {
        .tab => .tab,
        .space => .space,
        .enter, .kp_enter => .enter,
        .escape => .escape,
        .backspace => .backspace,
        .delete => .delete,
        .insert => .insert,
        .print_screen => .print_screen,
        .pause => .pause,
        .caps_lock => .caps_lock,
        .num_lock => .num_lock,
        .scroll_lock => .scroll_lock,
        .application => .menu,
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
        .minus => .minus,
        .equals, .kp_equals => .equals,
        .left_bracket => .left_bracket,
        .right_bracket => .right_bracket,
        .backslash, .iso_backslash => .backslash,
        .semicolon => .semicolon,
        .apostrophe => .apostrophe,
        .grave => .grave,
        .comma, .kp_comma => .comma,
        .dot => .period,
        .slash => .slash,
        .kp_plus => .kp_add,
        .kp_minus => .kp_subtract,
        .kp_star => .kp_multiply,
        .kp_slash => .kp_divide,
        .kp_dot => .kp_decimal,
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
        .f13 => .f13,
        .f14 => .f14,
        .f15 => .f15,
        .f16 => .f16,
        .f17 => .f17,
        .f18 => .f18,
        .f19 => .f19,
        .f20 => .f20,
        .f21 => .f21,
        .f22 => .f22,
        .f23 => .f23,
        .f24 => .f24,
        .left_shift => .left_shift,
        .right_shift => .right_shift,
        .left_control => .left_ctrl,
        .right_control => .right_ctrl,
        .left_alt => .left_alt,
        .right_alt => .right_alt,
        .left_gui => .left_super,
        .right_gui => .right_super,
        else => null,
    };
}

pub fn translateKey(key: wio.Key, mods: wio.Modifiers) ?ui.input_router.KeyEvent {
    const code = mapKeyCode(key) orelse return null;
    return .{
        .code = code,
        .physical = code,
        .shift = mods.shift,
        .ctrl = mods.control,
        .alt = mods.alt,
        .super = mods.gui,
        .caps_lock = mods.caps_lock,
        .num_lock = mods.num_lock,
        .alt_gr = mods.alt_gr,
        .down = true,
    };
}

pub fn translateKeys(
    keys: wio.Event.Keys,
    mods: wio.Modifiers,
    down: bool,
    repeat: bool,
    timestamp_ns: i64,
) ?ui.input_router.KeyEvent {
    const logical = mapKeyCode(keys.logical);
    const physical = mapKeyCode(keys.physical);
    const code = logical orelse physical orelse return null;
    return .{
        .code = code,
        .physical = physical,
        .shift = mods.shift,
        .ctrl = mods.control,
        .alt = mods.alt,
        .super = mods.gui,
        .caps_lock = mods.caps_lock,
        .num_lock = mods.num_lock,
        .alt_gr = mods.alt_gr,
        .repeat = repeat,
        .down = down,
        .timestamp_ns = timestamp_ns,
    };
}

pub fn mapMouseButton(btn: wio.MouseButton) u8 {
    return switch (btn) {
        .left => ui.input_router.PointerButton.left,
        .right => ui.input_router.PointerButton.right,
        .middle => ui.input_router.PointerButton.middle,
        .back => ui.input_router.PointerButton.back,
        .forward => ui.input_router.PointerButton.forward,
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

    const RuntimeT = runtime_mod.UiRuntime(App);
    const DropBridge = struct {
        runtime: ?*RuntimeT = null,

        fn onDrop(raw: ?*anyopaque, data: wio.DropData) void {
            const br: *@This() = @ptrCast(@alignCast(raw.?));
            const rt = br.runtime orelse return;
            switch (data) {
                .file => |path| rt.handleOsDrop(.{ .file = path }) catch {},
                .text => |txt| rt.handleOsDrop(.{ .text = txt }) catch {},
            }
        }
    };
    var drop_bridge: DropBridge = .{};

    const min_size: ?wio.Size = if (options.min_width != null or options.min_height != null)
        .{ .width = options.min_width orelse 0, .height = options.min_height orelse 0 }
    else
        null;
    const max_size: ?wio.Size = if (options.max_width != null or options.max_height != null)
        .{ .width = options.max_width orelse 0, .height = options.max_height orelse 0 }
    else
        null;

    var window = try wio.Window.create(.{
        .title = options.title,
        .transparent = options.transparent,
        .custom_chrome = options.custom_chrome,
        .app_id = options.app_id,
        .size = logical,
        .scale = 1,
        .min_size = min_size,
        .max_size = max_size,
        .resizable = options.resizable,
        .bordered = options.bordered,
        .always_on_top = options.always_on_top,
        .opacity = options.opacity,
        .drop_callback = if (options.accept_drops) .{ .function = DropBridge.onDrop, .data = &drop_bridge } else null,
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

    var backend = ctx.device_options();
    // Each draw takes up to two sets, and draws past the limit are skipped.
    backend.vulkan.descriptor_set_capacity = 16 * 1024;
    var dev = try gpu.Device.init(allocator, .{
        .backend = backend,
        .defaults = .{ .color_format = surface.color_format, .depth_format = .depth },
    });
    defer dev.deinit();
    defer ctx.wait_idle();

    const runtime = try RuntimeT.createWith(
        allocator,
        io,
        &dev,
        1,
        core.geometry.Size.init(@floatFromInt(logical.width), @floatFromInt(logical.height)),
        init_ctx,
    );
    defer runtime.destroy();
    drop_bridge.runtime = runtime;
    defer drop_bridge.runtime = null;
    if (options.system_fallback) _ = try runtime.text.loadSystemFonts(io);

    const ClipboardBridge = struct {
        window: *wio.Window,
        runtime: ?*RuntimeT,

        fn setText(raw: ?*anyopaque, text: []const u8) void {
            const br: *@This() = @ptrCast(@alignCast(raw.?));
            br.window.setClipboardText(text);
        }

        fn setPrimary(raw: ?*anyopaque, text: []const u8) void {
            const br: *@This() = @ptrCast(@alignCast(raw.?));
            br.window.setPrimarySelectionText(text);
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

        fn requestPrimaryPaste(raw: ?*anyopaque) void {
            const br: *@This() = @ptrCast(@alignCast(raw.?));
            if (br.runtime == null) return;
            br.window.getPrimarySelectionText(.{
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
    runtime.fields.set_primary_fn = ClipboardBridge.setPrimary;
    runtime.fields.request_primary_fn = ClipboardBridge.requestPrimaryPaste;

    // Notify initial OS system theme when App handles theme sync.
    try runtime.handleSystemThemeChanged(wio.getSystemTheme());

    var ime_enabled = false;
    defer if (ime_enabled) window.disableTextInput();

    if (options.reduce_motion) runtime.setReduceMotion(true);
    for (options.initial_motions) |req| {
        if (!try runtime.startSpringOn(req)) return error.MotionTargetNotFound;
    }

    var mods: wio.Modifiers = .{};
    var pointer_pos: core.geometry.Point = core.geometry.Point.zero;
    var pointer_inside = false;
    var active_touches: std.StaticBitSet(256) = .empty;
    var touch_positions: [256]core.geometry.Point = @splat(core.geometry.Point.zero);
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
        const event_ts_ns: i64 = @intCast(@max(0, now.nanoseconds - start_ns));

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
                    try runtime.handlePointer(.{
                        .kind = .move,
                        .position = pointer_pos,
                        .in_window = pointer_inside,
                        .shift = mods.shift,
                        .ctrl = mods.control,
                        .alt = mods.alt,
                        .super = mods.gui,
                        .timestamp_ns = event_ts_ns,
                    });
                },
                .mouse_precise => |pos| {
                    const lw: f32 = @floatFromInt(logical.width);
                    const lh: f32 = @floatFromInt(logical.height);
                    pointer_inside = pos.x >= 0 and pos.y >= 0 and pos.x < lw and pos.y < lh;
                    pointer_pos = core.geometry.Point.init(pos.x, pos.y);
                },
                .mouse_leave => {
                    pointer_inside = false;
                    runtime.handlePointerLeave();
                },
                .unfocused => {
                    mods = .{};
                    active_touches = .empty;
                    runtime.handleWindowUnfocused();
                },
                .mouse_press => |btn| {
                    pointer_inside = true;
                    const exact = wio.getMousePosition();
                    if (exact.x != 0 or exact.y != 0) pointer_pos = core.geometry.Point.init(exact.x, exact.y);
                    try runtime.handlePointer(.{
                        .kind = .down,
                        .position = pointer_pos,
                        .button = mapMouseButton(btn),
                        .clicks = wio.getLastClickCount(btn),
                        .in_window = true,
                        .shift = mods.shift,
                        .ctrl = mods.control,
                        .alt = mods.alt,
                        .super = mods.gui,
                        .timestamp_ns = event_ts_ns,
                    });
                },
                .mouse_release => |btn| {
                    try runtime.handlePointer(.{
                        .kind = .up,
                        .position = pointer_pos,
                        .button = mapMouseButton(btn),
                        .clicks = wio.getLastClickCount(btn),
                        .in_window = pointer_inside,
                        .shift = mods.shift,
                        .ctrl = mods.control,
                        .alt = mods.alt,
                        .super = mods.gui,
                        .timestamp_ns = event_ts_ns,
                    });
                },
                .scroll_vertical => |dy| {
                    const inv = wio.getLastScrollMeta().inverted;
                    if (mods.shift) {
                        try runtime.handlePointer(.{ .kind = .wheel, .position = pointer_pos, .wheel_dx = dy, .scroll_inverted = inv, .shift = mods.shift, .ctrl = mods.control, .alt = mods.alt, .super = mods.gui, .timestamp_ns = event_ts_ns });
                    } else {
                        try runtime.handlePointer(.{ .kind = .wheel, .position = pointer_pos, .wheel_dy = dy, .scroll_inverted = inv, .shift = mods.shift, .ctrl = mods.control, .alt = mods.alt, .super = mods.gui, .timestamp_ns = event_ts_ns });
                    }
                },
                .scroll_horizontal => |dx| {
                    const inv = wio.getLastScrollMeta().inverted;
                    try runtime.handlePointer(.{ .kind = .wheel, .position = pointer_pos, .wheel_dx = dx, .scroll_inverted = inv, .shift = mods.shift, .ctrl = mods.control, .alt = mods.alt, .super = mods.gui, .timestamp_ns = event_ts_ns });
                },
                .touch => |t| {
                    const pt = core.geometry.Point.init(@floatFromInt(t.x), @floatFromInt(t.y));
                    const is_new = !active_touches.isSet(t.id);
                    active_touches.set(t.id);
                    touch_positions[t.id] = pt;
                    try runtime.handleTouch(.{
                        .id = t.id,
                        .kind = if (is_new) .down else .move,
                        .position = pt,
                    });
                    // Primary finger synthesizes pointer interaction (SDL3 touch->mouse pattern).
                    if (t.id == 0) {
                        pointer_pos = pt;
                        pointer_inside = true;
                        try runtime.handlePointer(.{
                            .kind = if (is_new) .down else .move,
                            .position = pt,
                            .button = ui.input_router.PointerButton.left,
                            .source = .touch,
                            .pointer_id = t.id,
                            .in_window = true,
                            .timestamp_ns = event_ts_ns,
                        });
                    }
                },
                .touch_end => |te| {
                    const was_active = active_touches.isSet(te.id);
                    active_touches.unset(te.id);
                    const last_pt = touch_positions[te.id];
                    try runtime.handleTouch(.{
                        .id = te.id,
                        .kind = if (te.ignore) .cancel else .up,
                        .position = last_pt,
                    });
                    if (was_active and te.id == 0) {
                        try runtime.handlePointer(.{
                            .kind = if (te.ignore) .cancel else .up,
                            .position = last_pt,
                            .button = ui.input_router.PointerButton.left,
                            .source = .touch,
                            .pointer_id = te.id,
                            .in_window = !te.ignore,
                            .timestamp_ns = event_ts_ns,
                        });
                    }
                },
                .pen => |pen| {
                    try runtime.handlePen(pen);
                    const pt = core.geometry.Point.init(pen.x, pen.y);
                    pointer_pos = pt;
                    switch (pen.kind) {
                        .down => try runtime.handlePointer(.{
                            .kind = .down,
                            .position = pt,
                            .button = ui.input_router.PointerButton.left,
                            .source = .pen,
                            .pointer_id = pen.pen_id,
                            .pressure = pen.pressure,
                            .tilt_x = pen.tilt_x,
                            .tilt_y = pen.tilt_y,
                            .eraser = pen.eraser,
                            .timestamp_ns = event_ts_ns,
                        }),
                        .up => try runtime.handlePointer(.{
                            .kind = .up,
                            .position = pt,
                            .button = ui.input_router.PointerButton.left,
                            .source = .pen,
                            .pointer_id = pen.pen_id,
                            .pressure = 0,
                            .tilt_x = pen.tilt_x,
                            .tilt_y = pen.tilt_y,
                            .eraser = pen.eraser,
                            .timestamp_ns = event_ts_ns,
                        }),
                        .motion => try runtime.handlePointer(.{
                            .kind = .move,
                            .position = pt,
                            .source = .pen,
                            .pointer_id = pen.pen_id,
                            .pressure = pen.pressure,
                            .tilt_x = pen.tilt_x,
                            .tilt_y = pen.tilt_y,
                            .eraser = pen.eraser,
                            .timestamp_ns = event_ts_ns,
                        }),
                        .button_down, .button_up => {
                            const mapped: u8 = switch (pen.button) {
                                1 => ui.input_router.PointerButton.right,
                                2 => ui.input_router.PointerButton.middle,
                                3 => ui.input_router.PointerButton.back,
                                else => ui.input_router.PointerButton.forward,
                            };
                            try runtime.handlePointer(.{
                                .kind = if (pen.kind == .button_down) .down else .up,
                                .position = pt,
                                .button = mapped,
                                .source = .pen,
                                .pointer_id = pen.pen_id,
                                .pressure = pen.pressure,
                                .tilt_x = pen.tilt_x,
                                .tilt_y = pen.tilt_y,
                                .eraser = pen.eraser,
                                .timestamp_ns = event_ts_ns,
                            });
                        },
                        .proximity_in, .proximity_out => {},
                    }
                },
                .gesture_zoom => |z| try runtime.handleGesture(.{ .zoom = z }),
                .gesture_rotate => |r| try runtime.handleGesture(.{ .rotate = r }),
                .gesture_commit => try runtime.handleGesture(.commit),
                .gesture_ignore => try runtime.handleGesture(.cancel),
                .drop_begin => try runtime.handleOsDrop(.begin),
                .drop_position => |pos| try runtime.handleOsDrop(.{ .position = core.geometry.Point.init(@floatFromInt(pos.x), @floatFromInt(pos.y)) }),
                .drop_end => try runtime.handleOsDrop(.end),
                .display_added, .display_removed, .display_changed, .window_display_changed => try runtime.handleDisplayEvent(event),
                .clipboard_changed => |upd| try runtime.handleClipboardChanged(upd),
                .system_theme_changed => |theme| try runtime.handleSystemThemeChanged(theme),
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
                            try runtime.handleKey(.{ .code = .escape, .physical = .escape, .shift = mods.shift, .ctrl = mods.control, .alt = mods.alt, .super = mods.gui, .down = true, .timestamp_ns = event_ts_ns });
                            continue;
                        }
                        if (options.escape_quits) {
                            if (options.trace) printTrace(runtime);
                            return;
                        }
                        try runtime.handleKey(.{ .code = .escape, .physical = .escape, .shift = mods.shift, .ctrl = mods.control, .alt = mods.alt, .super = mods.gui, .down = true, .timestamp_ns = event_ts_ns });
                        continue;
                    }
                    if (translateKeys(k, mods, true, false, event_ts_ns)) |kev| {
                        try runtime.handleKey(kev);
                    }
                },
                .key_repeat => |k| {
                    if (translateKeys(k, mods, true, true, event_ts_ns)) |kev| {
                        try runtime.handleKey(kev);
                    }
                },
                .key_release => |k| {
                    if (translateKeys(k, mods, false, false, event_ts_ns)) |kev| {
                        try runtime.handleKey(kev);
                    }
                },
                else => {},
            }

            if (runtime.ime_state_changed or (ime_enabled and runtime.ime_area_dirty)) {
                runtime.ime_state_changed = false;
                runtime.ime_area_dirty = false;
                const want_ime = runtime.isInputFocused();
                if (want_ime) {
                    const ime_opts = runtime.focusedInputImeOptions() orelse wio.TextInputOptions{};
                    if (!ime_enabled) {
                        window.enableTextInput(ime_opts);
                        ime_enabled = true;
                    } else {
                        window.setTextInputArea(ime_opts);
                    }
                } else if (ime_enabled) {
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

        if (@hasDecl(App, "onHostTick")) {
            try runtime.app.onHostTick(runtime, &window, &ctx);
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

        var wait_ns: ?u64 = if (drawable and (runtime.needs_paint or runtime.scheduler.hasDirty() or runtime.motions.needsFrame() or options.frame_limit != null))
            8 * std.time.ns_per_ms
        else
            null;
        if (@hasDecl(App, "nextHostWaitNs")) {
            const tick_now: i64 = @intCast(std.Io.Clock.awake.now(io).nanoseconds);
            if (runtime.app.nextHostWaitNs(tick_now)) |hw| {
                wait_ns = if (wait_ns) |cur| @min(cur, hw) else hw;
            }
        }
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
