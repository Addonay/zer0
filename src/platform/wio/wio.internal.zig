const std = @import("std");
const builtin = @import("builtin");
const wio = @import("wio.zig");
const log = std.log.scoped(.wio);

pub var allocator: std.mem.Allocator = undefined;
pub var io: std.Io = undefined;
pub var eventFn: *const fn (?*anyopaque, wio.Event) void = undefined;

pub var joystickConnectedFn: ?*const fn (?*anyopaque, wio.JoystickDevice) void = undefined;
pub var joystick_connected_fn_data: ?*anyopaque = undefined;
pub var audioDefaultOutputFn: ?*const fn (?*anyopaque, wio.AudioDevice) void = undefined;
pub var audio_default_output_fn_data: ?*anyopaque = undefined;
pub var audioDefaultInputFn: ?*const fn (?*anyopaque, wio.AudioDevice) void = undefined;
pub var audio_default_input_fn_data: ?*anyopaque = undefined;

pub var wait = false;
pub var keyboard_state: wio.KeyboardState = .{};
pub var mouse_buttons: wio.MouseButtons = .{};
pub var mouse_position: wio.MousePosition = .{};
pub var multi_click: wio.MultiClickTracker = .{};
pub var last_scroll_meta: wio.ScrollMeta = .{};
pub var fallback_clipboard: [2]wio.ClipboardStore = .{ .{}, .{} };
pub var next_display_id: wio.DisplayId = 1;

pub fn allocDisplayId() wio.DisplayId {
    const id = next_display_id;
    next_display_id +%= 1;
    if (next_display_id == 0) next_display_id = 1;
    return id;
}

pub fn resetState() void {
    keyboard_state.clear();
    mouse_buttons = .{};
    mouse_position = .{};
    multi_click.reset();
    last_scroll_meta = .{};
    for (&fallback_clipboard) |*store| store.deinit(allocator);
    fallback_clipboard = .{ .{}, .{} };
    next_display_id = 1;
}

pub fn buttonIndex(btn: wio.MouseButton) u8 {
    return switch (btn) {
        .left => 0,
        .right => 1,
        .middle => 2,
        .back => 3,
        .forward => 4,
    };
}

pub fn sendEvent(data: ?*anyopaque, event: wio.Event) void {
    switch (event) {
        .key_press => |k| keyboard_state.onKeyDown(@intFromEnum(k.physical)),
        .key_release => |k| keyboard_state.onKeyUp(@intFromEnum(k.physical)),
        .modifiers => |m| keyboard_state.modifiers = m,
        .unfocused => {
            keyboard_state.clear();
            mouse_buttons = .{};
            multi_click.reset();
        },
        .mouse => |pos| {
            const fx: f32 = @floatFromInt(pos.x);
            const fy: f32 = @floatFromInt(pos.y);
            mouse_position = .{ .x = fx, .y = fy };
            multi_click.onMotionAbs(fx, fy);
        },
        .mouse_precise => |pos| {
            mouse_position = pos;
            multi_click.onMotionAbs(pos.x, pos.y);
        },
        .mouse_relative => |delta| {
            multi_click.onMotionDelta(@floatFromInt(delta.x), @floatFromInt(delta.y));
        },
        .mouse_press => |btn| {
            switch (btn) {
                .left => mouse_buttons.left = true,
                .right => mouse_buttons.right = true,
                .middle => mouse_buttons.middle = true,
                .back => mouse_buttons.back = true,
                .forward => mouse_buttons.forward = true,
            }
            const now_ns: i64 = @intCast(std.Io.Clock.awake.now(io).nanoseconds);
            _ = multi_click.onButtonDown(buttonIndex(btn), now_ns);
        },
        .mouse_release => |btn| {
            switch (btn) {
                .left => mouse_buttons.left = false,
                .right => mouse_buttons.right = false,
                .middle => mouse_buttons.middle = false,
                .back => mouse_buttons.back = false,
                .forward => mouse_buttons.forward = false,
            }
        },
        .scroll_meta => |meta| last_scroll_meta = meta,
        else => {},
    }

    eventFn(data, event);

    if (wio.event_thread) {
        wio.cancelWait();
    } else {
        wait = false;
    }
}

pub fn logUnexpected(name: []const u8) error{Unexpected} {
    log.err("{s} failed", .{name});
    return error.Unexpected;
}

pub fn egl(c: anytype, h: anytype) type {
    return struct {
        pub var display: h.EGLDisplay = undefined;

        pub fn init(native: h.NativeDisplayType) !void {
            display = c.eglGetDisplay(native) orelse return logError("eglGetDisplay");
            if (c.eglInitialize(display, null, null) == h.EGL_FALSE) return logError("eglInitialize");
        }

        pub fn chooseConfig(options: wio.GlOptions) !h.EGLConfig {
            var config: h.EGLConfig = undefined;

            if (c.eglBindAPI(switch (options.api) {
                .gl => h.EGL_OPENGL_API,
                .gles1, .gles2 => h.EGL_OPENGL_ES_API,
            }) == h.EGL_FALSE) return logError("eglBindAPI");

            const renderable_type = switch (options.api) {
                .gl => h.EGL_OPENGL_BIT,
                .gles1 => h.EGL_OPENGL_ES_BIT,
                .gles2 => h.EGL_OPENGL_ES2_BIT,
            };

            var count: i32 = undefined;
            if (c.eglChooseConfig(display, &[_]i32{
                h.EGL_RENDERABLE_TYPE, renderable_type,
                h.EGL_RED_SIZE,        options.red_bits,
                h.EGL_GREEN_SIZE,      options.green_bits,
                h.EGL_BLUE_SIZE,       options.blue_bits,
                h.EGL_ALPHA_SIZE,      options.alpha_bits,
                h.EGL_DEPTH_SIZE,      options.depth_bits,
                h.EGL_STENCIL_SIZE,    options.stencil_bits,
                h.EGL_SAMPLE_BUFFERS,  if (options.samples != 0) 1 else 0,
                h.EGL_SAMPLES,         options.samples,
                h.EGL_NONE,
            }, &config, 1, &count) == h.EGL_FALSE) return logError("eglChooseConfig");

            return config;
        }

        pub fn createContext(config: h.EGLConfig, options: wio.GlOptions, share: h.EGLContext) !h.EGLContext {
            if (c.eglBindAPI(switch (options.api) {
                .gl => h.EGL_OPENGL_API,
                .gles1, .gles2 => h.EGL_OPENGL_ES_API,
            }) == h.EGL_FALSE) return logError("eglBindAPI");

            return c.eglCreateContext(
                display,
                config,
                share,
                switch (options.api) {
                    .gl => &[_]i32{
                        h.EGL_CONTEXT_MAJOR_VERSION,             options.major_version,
                        h.EGL_CONTEXT_MINOR_VERSION,             options.minor_version,
                        h.EGL_CONTEXT_OPENGL_PROFILE_MASK,       if (options.profile == .core) h.EGL_CONTEXT_OPENGL_CORE_PROFILE_BIT else h.EGL_CONTEXT_OPENGL_COMPATIBILITY_PROFILE_BIT,
                        h.EGL_CONTEXT_OPENGL_FORWARD_COMPATIBLE, if (options.forward_compatible) h.EGL_TRUE else h.EGL_FALSE,
                        h.EGL_CONTEXT_OPENGL_DEBUG,              if (options.debug) h.EGL_TRUE else h.EGL_FALSE,
                        h.EGL_NONE,
                    },
                    .gles1, .gles2 => &[_]i32{
                        h.EGL_CONTEXT_MAJOR_VERSION, options.major_version,
                        h.EGL_CONTEXT_MINOR_VERSION, options.minor_version,
                        h.EGL_NONE,
                    },
                },
            ) orelse logError("eglCreateContext");
        }

        pub fn logError(name: []const u8) error{Unexpected} {
            log.err("{s} failed, error 0x{X}", .{ name, c.eglGetError() });
            return error.Unexpected;
        }
    };
}
