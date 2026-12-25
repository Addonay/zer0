const std = @import("std");
const build_options = @import("build_options");
const h = @import("c");
const wio = @import("../wio.zig");
const internal = @import("../wio.internal.zig");
const unix = @import("../unix.zig");
const DynLib = @import("DynLib.zig");
const log = std.log.scoped(.wio);

var imports: extern struct {
    wl_display_connect: *const fn (name: [*c]const u8) callconv(.c) ?*h.struct_wl_display,
    wl_display_disconnect: *const fn (display: ?*h.struct_wl_display) callconv(.c) void,
    wl_display_get_fd: *const fn (display: ?*h.struct_wl_display) callconv(.c) c_int,
    wl_display_flush: *const fn (display: ?*h.struct_wl_display) callconv(.c) c_int,
    wl_display_roundtrip: *const fn (display: ?*h.struct_wl_display) callconv(.c) c_int,
    wl_display_dispatch: *const fn (display: ?*h.struct_wl_display) callconv(.c) c_int,
    wl_proxy_get_version: *const fn (proxy: ?*h.struct_wl_proxy) callconv(.c) u32,
    wl_proxy_marshal_flags: *const fn (proxy: ?*h.struct_wl_proxy, opcode: u32, interface: [*c]const h.struct_wl_interface, version: u32, flags: u32, ...) callconv(.c) ?*h.struct_wl_proxy,
    wl_proxy_add_listener: *const fn (proxy: ?*h.struct_wl_proxy, implementation: [*c]?*const fn () callconv(.c) void, data: ?*anyopaque) callconv(.c) c_int,
    wl_proxy_destroy: *const fn (proxy: ?*h.struct_wl_proxy) callconv(.c) void,
    wl_proxy_set_user_data: *const fn (proxy: ?*h.struct_wl_proxy, user_data: ?*anyopaque) callconv(.c) void,
    wl_proxy_get_user_data: *const fn (proxy: ?*h.struct_wl_proxy) callconv(.c) ?*anyopaque,
    xkb_context_new: *const fn (flags: h.enum_xkb_context_flags) callconv(.c) ?*h.struct_xkb_context,
    xkb_context_unref: *const fn (context: ?*h.struct_xkb_context) callconv(.c) void,
    xkb_keymap_new_from_string: *const fn (context: ?*h.struct_xkb_context, string: [*c]const u8, format: h.enum_xkb_keymap_format, flags: h.enum_xkb_keymap_compile_flags) callconv(.c) ?*h.struct_xkb_keymap,
    xkb_keymap_unref: *const fn (keymap: ?*h.struct_xkb_keymap) callconv(.c) void,
    xkb_state_new: *const fn (keymap: ?*h.struct_xkb_keymap) callconv(.c) ?*h.struct_xkb_state,
    xkb_state_unref: *const fn (state: ?*h.struct_xkb_state) callconv(.c) void,
    xkb_state_update_mask: *const fn (state: ?*h.struct_xkb_state, depressed_mods: h.xkb_mod_mask_t, latched_mods: h.xkb_mod_mask_t, locked_mods: h.xkb_mod_mask_t, depressed_layout: h.xkb_layout_index_t, latched_layout: h.xkb_layout_index_t, locked_layout: h.xkb_layout_index_t) callconv(.c) h.enum_xkb_state_component,
    xkb_state_mod_name_is_active: *const fn (state: ?*h.struct_xkb_state, name: [*c]const u8, type: h.enum_xkb_state_component) callconv(.c) c_int,
    xkb_state_key_get_one_sym: *const fn (state: ?*h.struct_xkb_state, key: h.xkb_keycode_t) callconv(.c) h.xkb_keysym_t,
    xkb_keysym_to_utf32: *const fn (keysym: h.xkb_keysym_t) callconv(.c) u32,
    xkb_compose_table_new_from_locale: *const fn (context: ?*h.struct_xkb_context, locale: [*c]const u8, flags: h.enum_xkb_compose_compile_flags) callconv(.c) ?*h.struct_xkb_compose_table,
    xkb_compose_table_unref: *const fn (table: ?*h.struct_xkb_compose_table) callconv(.c) void,
    xkb_compose_state_new: *const fn (table: ?*h.struct_xkb_compose_table, flags: h.enum_xkb_compose_state_flags) callconv(.c) ?*h.struct_xkb_compose_state,
    xkb_compose_state_unref: *const fn (state: ?*h.struct_xkb_compose_state) callconv(.c) void,
    xkb_compose_state_feed: *const fn (state: ?*h.struct_xkb_compose_state, keysym: h.xkb_keysym_t) callconv(.c) h.enum_xkb_compose_feed_result,
    xkb_compose_state_get_status: *const fn (state: ?*h.struct_xkb_compose_state) callconv(.c) h.enum_xkb_compose_status,
    xkb_compose_state_get_one_sym: *const fn (state: ?*h.struct_xkb_compose_state) callconv(.c) h.xkb_keysym_t,
    xkb_compose_state_reset: *const fn (state: ?*h.struct_xkb_compose_state) callconv(.c) void,
    libdecor_new: *const fn (display: ?*h.struct_wl_display, iface: [*c]h.struct_libdecor_interface) callconv(.c) ?*h.struct_libdecor,
    libdecor_unref: *const fn (context: ?*h.struct_libdecor) callconv(.c) void,
    libdecor_decorate: *const fn (context: ?*h.struct_libdecor, surface: ?*h.struct_wl_surface, iface: [*c]h.struct_libdecor_frame_interface, user_data: ?*anyopaque) callconv(.c) ?*h.struct_libdecor_frame,
    libdecor_frame_unref: *const fn (frame: ?*h.struct_libdecor_frame) callconv(.c) void,
    libdecor_frame_resize: *const fn (?*h.struct_libdecor_frame, ?*h.wl_seat, u32, c_uint) callconv(.c) void,
    libdecor_frame_move: *const fn (?*h.struct_libdecor_frame, ?*h.wl_seat, u32) callconv(.c) void,
    libdecor_frame_set_visibility: *const fn (?*h.struct_libdecor_frame, bool) callconv(.c) void,
    libdecor_frame_set_min_content_size: *const fn (?*h.struct_libdecor_frame, c_int, c_int) callconv(.c) void,
    libdecor_frame_set_max_content_size: *const fn (?*h.struct_libdecor_frame, c_int, c_int) callconv(.c) void,
    libdecor_frame_set_capabilities: *const fn (?*h.struct_libdecor_frame, h.enum_libdecor_capabilities) callconv(.c) void,
    libdecor_frame_unset_capabilities: *const fn (?*h.struct_libdecor_frame, h.enum_libdecor_capabilities) callconv(.c) void,
    libdecor_frame_map: *const fn (frame: ?*h.struct_libdecor_frame) callconv(.c) void,
    libdecor_configuration_get_window_state: *const fn (configuration: ?*h.struct_libdecor_configuration, window_state: [*c]h.enum_libdecor_window_state) callconv(.c) bool,
    libdecor_configuration_get_content_size: *const fn (configuration: ?*h.struct_libdecor_configuration, frame: ?*h.struct_libdecor_frame, width: [*c]c_int, height: [*c]c_int) callconv(.c) bool,
    libdecor_state_new: *const fn (width: c_int, height: c_int) callconv(.c) ?*h.struct_libdecor_state,
    libdecor_state_free: *const fn (state: ?*h.struct_libdecor_state) callconv(.c) void,
    libdecor_frame_commit: *const fn (frame: ?*h.struct_libdecor_frame, state: ?*h.struct_libdecor_state, configuration: ?*h.struct_libdecor_configuration) callconv(.c) void,
    libdecor_frame_set_title: *const fn (frame: ?*h.struct_libdecor_frame, title: [*c]const u8) callconv(.c) void,
    libdecor_frame_set_app_id: *const fn (frame: ?*h.struct_libdecor_frame, app_id: [*c]const u8) callconv(.c) void,
    libdecor_frame_set_maximized: *const fn (frame: ?*h.struct_libdecor_frame) callconv(.c) void,
    libdecor_frame_unset_maximized: *const fn (frame: ?*h.struct_libdecor_frame) callconv(.c) void,
    libdecor_frame_set_fullscreen: *const fn (frame: ?*h.struct_libdecor_frame, output: ?*h.struct_wl_output) callconv(.c) void,
    libdecor_frame_unset_fullscreen: *const fn (frame: ?*h.struct_libdecor_frame) callconv(.c) void,
    libdecor_frame_set_minimized: *const fn (frame: ?*h.struct_libdecor_frame) callconv(.c) void,
    wl_egl_window_create: *const fn (surface: ?*h.struct_wl_surface, width: c_int, height: c_int) callconv(.c) ?*h.struct_wl_egl_window,
    wl_egl_window_destroy: *const fn (egl_window: ?*h.struct_wl_egl_window) callconv(.c) void,
    wl_egl_window_resize: *const fn (egl_window: ?*h.struct_wl_egl_window, width: c_int, height: c_int, dx: c_int, dy: c_int) callconv(.c) void,
    eglGetDisplay: *const fn (display_id: h.EGLNativeDisplayType) callconv(.c) h.EGLDisplay,
    eglGetError: *const fn () callconv(.c) h.EGLint,
    eglInitialize: *const fn (dpy: h.EGLDisplay, major: [*c]h.EGLint, minor: [*c]h.EGLint) callconv(.c) h.EGLBoolean,
    eglTerminate: *const fn (dpy: h.EGLDisplay) callconv(.c) h.EGLBoolean,
    eglBindAPI: *const fn (api: h.EGLenum) callconv(.c) h.EGLBoolean,
    eglChooseConfig: *const fn (dpy: h.EGLDisplay, attrib_list: [*c]const h.EGLint, configs: [*c]h.EGLConfig, config_size: h.EGLint, num_config: [*c]h.EGLint) callconv(.c) h.EGLBoolean,
    eglCreateWindowSurface: *const fn (dpy: h.EGLDisplay, config: h.EGLConfig, win: h.EGLNativeWindowType, attrib_list: [*c]const h.EGLint) callconv(.c) h.EGLSurface,
    eglDestroySurface: *const fn (dpy: h.EGLDisplay, surface: h.EGLSurface) callconv(.c) h.EGLBoolean,
    eglCreateContext: *const fn (dpy: h.EGLDisplay, config: h.EGLConfig, share_context: h.EGLContext, attrib_list: [*c]const h.EGLint) callconv(.c) h.EGLContext,
    eglDestroyContext: *const fn (dpy: h.EGLDisplay, ctx: h.EGLContext) callconv(.c) h.EGLBoolean,
    eglMakeCurrent: *const fn (dpy: h.EGLDisplay, draw: h.EGLSurface, read: h.EGLSurface, ctx: h.EGLContext) callconv(.c) h.EGLBoolean,
    eglSwapBuffers: *const fn (dpy: h.EGLDisplay, surface: h.EGLSurface) callconv(.c) h.EGLBoolean,
    eglSwapInterval: *const fn (dpy: h.EGLDisplay, interval: h.EGLint) callconv(.c) h.EGLBoolean,
    eglGetProcAddress: *const fn (procname: [*c]const u8) callconv(.c) h.__eglMustCastToProperFunctionPointerType,
} = undefined;
const c = if (build_options.system_integration) h else &imports;

const egl = internal.egl(c, h);

const TrackedOutput = struct {
    id: wio.DisplayId,
    registry_name: u32,
    wl_output: *h.wl_output,
    version: u32,
    info: wio.DisplayInfo = .{},
    modes_pending: std.ArrayList(wio.DisplayMode) = .empty,
    raw_x: i32 = 0,
    raw_y: i32 = 0,
    raw_scale: i32 = 1,
    raw_transform: i32 = 0,
    raw_phys_w: u32 = 0,
    raw_phys_h: u32 = 0,
    has_name_v4: bool = false,
    has_desc_v4: bool = false,
    initial_done: bool = false,
    name_buf: [128]u8 = undefined,
    name_len: usize = 0,
    conn_buf: [64]u8 = undefined,
    conn_len: usize = 0,

    fn destroy(self: *TrackedOutput) void {
        self.modes_pending.deinit(internal.allocator);
        if (self.info.name.len > 0) internal.allocator.free(self.info.name);
        if (self.info.connector.len > 0) internal.allocator.free(self.info.connector);
        if (self.info.modes.len > 0) internal.allocator.free(self.info.modes);
        if (self.version >= 3) {
            h.wl_output_release(self.wl_output);
        } else {
            h.wl_output_destroy(self.wl_output);
        }
        internal.allocator.destroy(self);
    }
};

const OfferWrapper = struct {
    mimes: std.ArrayList([]u8) = .empty,
    is_self: bool = false,
    has_uri: bool = false,
    has_text: bool = false,

    fn create() ?*OfferWrapper {
        const w = internal.allocator.create(OfferWrapper) catch return null;
        w.* = .{};
        return w;
    }

    fn destroy(self: *OfferWrapper) void {
        for (self.mimes.items) |m| internal.allocator.free(m);
        self.mimes.deinit(internal.allocator);
        internal.allocator.destroy(self);
    }

    fn addMime(self: *OfferWrapper, mime: []const u8) void {
        if (std.mem.eql(u8, mime, globals.selfOriginMime())) {
            self.is_self = true;
            return;
        }
        if (std.mem.eql(u8, mime, "text/uri-list")) self.has_uri = true;
        if (wio.input_state.isTextMime(mime)) self.has_text = true;
        for (self.mimes.items) |existing| {
            if (std.mem.eql(u8, existing, mime)) return;
        }
        const dup = internal.allocator.dupe(u8, mime) catch return;
        self.mimes.append(internal.allocator, dup) catch internal.allocator.free(dup);
    }

    fn hasMime(self: *const OfferWrapper, mime: []const u8) bool {
        for (self.mimes.items) |m| {
            if (std.mem.eql(u8, m, mime)) return true;
        }
        return false;
    }

    fn bestTextMime(self: *const OfferWrapper) ?[]const u8 {
        for (wio.input_state.text_mime_types) |tm| {
            if (self.hasMime(tm)) return tm;
        }
        return null;
    }
};

const PointerFrame = struct {
    has_v120_v: bool = false,
    has_v120_h: bool = false,
    v120_v: i32 = 0,
    v120_h: i32 = 0,
    has_disc_v: bool = false,
    has_disc_h: bool = false,
    disc_v: i32 = 0,
    disc_h: i32 = 0,
    has_cont_v: bool = false,
    has_cont_h: bool = false,
    cont_v: f32 = 0,
    cont_h: f32 = 0,
    source: wio.ScrollSource = .unknown,
    inverted: bool = false,
    meta_dirty: bool = false,

    fn reset(self: *PointerFrame) void {
        self.has_v120_v = false;
        self.has_v120_h = false;
        self.v120_v = 0;
        self.v120_h = 0;
        self.has_disc_v = false;
        self.has_disc_h = false;
        self.disc_v = 0;
        self.disc_h = 0;
        self.has_cont_v = false;
        self.has_cont_h = false;
        self.cont_v = 0;
        self.cont_h = 0;
        self.meta_dirty = false;
    }
};

const TrackedPenTool = struct {
    pen_id: wio.PenId,
    wl_tool: *h.zwp_tablet_tool_v2,
    tool: wio.PenTool = .pen,
    eraser: bool = false,
    focus: ?*Window = null,
    in_proximity: bool = false,
    tip_down: bool = false,
    x: f32 = 0,
    y: f32 = 0,
    pressure: f32 = 0,
    tilt_x: f32 = 0,
    tilt_y: f32 = 0,
    distance: f32 = 0,
    rotation: f32 = 0,
    slider: f32 = 0,
    held_buttons: u8 = 0,
    // Atomic frame pending fields (SDL3 `tablet_tool_handle_frame` pattern).
    pending_prox_in: bool = false,
    pending_prox_out: bool = false,
    pending_down: bool = false,
    pending_up: bool = false,
    pending_motion: bool = false,
    pending_btn_count: u8 = 0,
    pending_btns: [8]struct { btn: u8, down: bool } = undefined,

    fn makeEvent(self: *const TrackedPenTool, kind: wio.PenEventKind, button: u8) wio.PenEvent {
        return .{
            .pen_id = self.pen_id,
            .tool = self.tool,
            .kind = kind,
            .x = self.x,
            .y = self.y,
            .pressure = self.pressure,
            .tilt_x = self.tilt_x,
            .tilt_y = self.tilt_y,
            .distance = self.distance,
            .rotation = self.rotation,
            .slider = self.slider,
            .eraser = self.eraser,
            .in_proximity = self.in_proximity,
            .tip_down = self.tip_down,
            .button = button,
        };
    }

    fn clearPending(self: *TrackedPenTool) void {
        self.pending_prox_in = false;
        self.pending_prox_out = false;
        self.pending_down = false;
        self.pending_up = false;
        self.pending_motion = false;
        self.pending_btn_count = 0;
    }
};

pub var globals: struct {
    libwayland_client: DynLib = undefined,
    libxkbcommon: DynLib = undefined,
    libdecor: DynLib = undefined,
    libwayland_egl: if (build_options.opengl) DynLib else void = undefined,
    libEGL: if (build_options.opengl) DynLib else void = undefined,

    display: *h.wl_display = undefined,
    registry: *h.wl_registry = undefined,
    compositor: ?*h.wl_compositor = null,
    compositor_version: u32 = 0,
    shm: ?*h.wl_shm = null,
    seat: ?*h.wl_seat = null,
    seat_version: u32 = 0,
    keyboard: ?*h.wl_keyboard = null,
    pointer: ?*h.wl_pointer = null,
    touch: ?*h.wl_touch = null,
    viewporter: ?*h.wp_viewporter = null,
    fractional_scale_manager: ?*h.wp_fractional_scale_manager_v1 = null,
    text_input_manager: ?*h.zwp_text_input_manager_v3 = null,
    cursor_shape_manager: ?*h.wp_cursor_shape_manager_v1 = null,
    pointer_constraints: ?*h.zwp_pointer_constraints_v1 = null,
    relative_pointer_manager: ?*h.zwp_relative_pointer_manager_v1 = null,
    pointer_gestures: ?*h.zwp_pointer_gestures_v1 = null,
    data_device_manager: ?*h.wl_data_device_manager = null,
    data_device_manager_version: u32 = 0,
    primary_selection_manager: ?*h.zwp_primary_selection_device_manager_v1 = null,
    tablet_manager: ?*h.zwp_tablet_manager_v2 = null,
    activation: ?*h.xdg_activation_v1 = null,

    text_input: ?*h.zwp_text_input_v3 = null,
    cursor_shape_device: ?*h.wp_cursor_shape_device_v1 = null,
    relative_pointer: ?*h.zwp_relative_pointer_v1 = null,
    gesture_pinch: ?*h.zwp_pointer_gesture_pinch_v1 = null,
    data_device: ?*h.wl_data_device = null,
    data_offer: ?*h.wl_data_offer = null,
    data_offer_wrapper: ?*OfferWrapper = null,
    data_source: ?*h.wl_data_source = null,
    primary_device: ?*h.zwp_primary_selection_device_v1 = null,
    primary_offer: ?*h.zwp_primary_selection_offer_v1 = null,
    primary_offer_wrapper: ?*OfferWrapper = null,
    primary_source: ?*h.zwp_primary_selection_source_v1 = null,
    tablet_seat: ?*h.zwp_tablet_seat_v2 = null,
    pen_tools: std.ArrayList(*TrackedPenTool) = .empty,
    next_pen_id: wio.PenId = 1,

    xkb: *h.xkb_context = undefined,
    keymap: ?*h.xkb_keymap = null,
    xkb_empty_state: ?*h.xkb_state = null,
    xkb_state: ?*h.xkb_state = null,
    compose_state: ?*h.xkb_compose_state = null,

    libdecor_context: *h.libdecor = undefined,

    outputs: std.ArrayList(*TrackedOutput) = .empty,
    windows: std.AutoHashMapUnmanaged(*Window, void) = .empty,
    keyboard_focus: ?*Window = null,
    pointer_focus: ?*Window = null,
    gesture_focus: ?*Window = null,
    modifiers: wio.Modifiers = .{},
    lr_mods: wio.Modifiers = .{},
    pointer_frame: PointerFrame = .{},
    last_serial: u32 = 0,
    pointer_enter_serial: u32 = 0,
    repeat_period: i32 = 0,
    repeat_delay: i32 = undefined,
    repeat_key: u32 = 0,
    repeat_timestamp: i64 = undefined,
    preedit_string: std.ArrayList(u8) = .empty,
    preedit_cursors: [2]i32 = .{ 0, 0 },
    preedit_active: bool = false,
    commit_string: std.ArrayList(u8) = .empty,
    touch_ids: std.StaticBitSet(256) = .empty,
    touch_info: std.AutoHashMapUnmanaged(i32, struct { public_id: u8, window: *Window }) = .empty,
    clipboard: [2]wio.ClipboardStore = .{ .{}, .{} },
    pending_clipboard_bind: bool = false,
    pending_primary_bind: bool = false,
    self_origin_buf: [64]u8 = undefined,
    self_origin_len: usize = 0,
    initialized: bool = false,

    drop: if (build_options.drop) struct {
        drag_offer: ?*h.wl_data_offer = null,
        drag_wrapper: ?*OfferWrapper = null,
        drag_has_uri: bool = false,
        drag_has_text: bool = false,
        drag_serial: u32 = 0,
        drag_window: ?*Window = null,
        drag_dropped: bool = false,
    } else struct {} = .{},

    fn selfOriginMime(self: *const @This()) []const u8 {
        return self.self_origin_buf[0..self.self_origin_len];
    }
} = .{};

const exports = if (!build_options.system_integration) struct {
    export var wio_wl_proxy_get_version: @TypeOf(imports.wl_proxy_get_version) = undefined;
    export var wio_wl_proxy_marshal_flags: @TypeOf(imports.wl_proxy_marshal_flags) = undefined;
    export var wio_wl_proxy_add_listener: @TypeOf(imports.wl_proxy_add_listener) = undefined;
    export var wio_wl_proxy_destroy: @TypeOf(imports.wl_proxy_destroy) = undefined;
    export var wio_wl_proxy_set_user_data: @TypeOf(imports.wl_proxy_set_user_data) = undefined;
    export var wio_wl_proxy_get_user_data: @TypeOf(imports.wl_proxy_get_user_data) = undefined;
} else void;

pub fn init() !bool {
    DynLib.load(&imports, &.{
        .{ .handle = &globals.libwayland_client, .name = "libwayland-client.so.0", .prefix = "wl", .exclude = "wl_egl" },
        .{ .handle = &globals.libxkbcommon, .name = "libxkbcommon.so.0", .prefix = "xkb" },
        .{ .handle = &globals.libdecor, .name = "libdecor-0.so.0", .prefix = "libdecor" },
    }) catch return false;
    errdefer globals.libwayland_client.close();
    errdefer globals.libxkbcommon.close();
    errdefer globals.libdecor.close();

    if (build_options.opengl) {
        DynLib.load(&imports, &.{
            .{ .handle = &globals.libwayland_egl, .name = "libwayland-egl.so.1", .prefix = "wl_egl" },
            .{ .handle = &globals.libEGL, .name = "libEGL.so.1", .prefix = "egl" },
        }) catch return false;
    }
    errdefer if (build_options.opengl) globals.libwayland_egl.close();
    errdefer if (build_options.opengl) globals.libEGL.close();

    if (!build_options.system_integration) {
        exports.wio_wl_proxy_get_version = c.wl_proxy_get_version;
        exports.wio_wl_proxy_marshal_flags = c.wl_proxy_marshal_flags;
        exports.wio_wl_proxy_add_listener = c.wl_proxy_add_listener;
        exports.wio_wl_proxy_destroy = c.wl_proxy_destroy;
        exports.wio_wl_proxy_set_user_data = c.wl_proxy_set_user_data;
        exports.wio_wl_proxy_get_user_data = c.wl_proxy_get_user_data;
    }

    globals.display = c.wl_display_connect(null) orelse return false;
    errdefer c.wl_display_disconnect(globals.display);
    try unix.pollfds.append(internal.allocator, .{ .fd = c.wl_display_get_fd(globals.display), .events = std.c.POLL.IN, .revents = undefined });

    globals.xkb = c.xkb_context_new(h.XKB_CONTEXT_NO_FLAGS) orelse return error.Unexpected;
    errdefer c.xkb_context_unref(globals.xkb);

    const locale = std.c.getenv("LC_ALL") orelse std.c.getenv("LC_CTYPE") orelse std.c.getenv("LANG") orelse "C";
    const compose_table = c.xkb_compose_table_new_from_locale(globals.xkb, locale, h.XKB_COMPOSE_COMPILE_NO_FLAGS);
    defer c.xkb_compose_table_unref(compose_table);
    if (compose_table) |_| globals.compose_state = c.xkb_compose_state_new(compose_table, h.XKB_COMPOSE_STATE_NO_FLAGS);

    const origin = std.fmt.bufPrint(&globals.self_origin_buf, "application/x-zer0-source-id-{d}", .{std.c.getpid()}) catch "application/x-zer0-source-id";
    globals.self_origin_len = origin.len;

    globals.registry = h.wl_display_get_registry(globals.display) orelse return error.Unexpected;
    errdefer destroyProxies();
    _ = h.wl_registry_add_listener(globals.registry, &registry_listener, null);
    // Roundtrip 1: receive all globals (compositor, seat, outputs, managers).
    _ = c.wl_display_roundtrip(globals.display);
    if (globals.compositor == null) return error.Unexpected;

    globals.libdecor_context = c.libdecor_new(globals.display, &libdecor_interface) orelse return error.Unexpected;
    errdefer c.libdecor_unref(globals.libdecor_context);

    if (globals.seat) |_| {
        if (globals.text_input_manager) |_| {
            globals.text_input = h.zwp_text_input_manager_v3_get_text_input(globals.text_input_manager, globals.seat);
            if (globals.text_input) |_| {
                _ = h.zwp_text_input_v3_add_listener(globals.text_input, &text_input_listener, null);
            }
        }

        if (globals.data_device_manager) |_| {
            globals.data_device = h.wl_data_device_manager_get_data_device(globals.data_device_manager, globals.seat);
            if (globals.data_device) |_| {
                _ = h.wl_data_device_add_listener(globals.data_device, &data_device_listener, null);
            }
        }

        if (globals.primary_selection_manager) |psm| {
            globals.primary_device = h.zwp_primary_selection_device_manager_v1_get_device(psm, globals.seat);
            if (globals.primary_device) |pd| {
                _ = h.zwp_primary_selection_device_v1_add_listener(pd, &primary_device_listener, null);
            }
        }

        if (globals.tablet_manager) |tm| {
            globals.tablet_seat = h.zwp_tablet_manager_v2_get_tablet_seat(tm, globals.seat);
            if (globals.tablet_seat) |ts| {
                _ = h.zwp_tablet_seat_v2_add_listener(ts, &tablet_seat_listener, null);
            }
        }
    }

    // Roundtrip 2 (SDL3 pattern): drain wl_output geometry/mode/name/done,
    // seat capabilities, and initial clipboard/primary offers before returning!
    _ = c.wl_display_roundtrip(globals.display);
    updatePrimaryOutput();
    globals.initialized = true;

    if (build_options.opengl) {
        try egl.init(globals.display);
    }

    return true;
}

pub fn deinit() void {
    if (build_options.opengl) {
        _ = c.eglTerminate(egl.display);
        globals.libEGL.close();
        globals.libwayland_egl.close();
    }

    for (&globals.clipboard) |*store| store.deinit(internal.allocator);
    if (globals.data_offer_wrapper) |w| w.destroy();
    if (globals.primary_offer_wrapper) |w| w.destroy();
    if (build_options.drop) {
        if (globals.drop.drag_wrapper) |w| w.destroy();
    }
    for (globals.pen_tools.items) |pt| {
        h.zwp_tablet_tool_v2_destroy(pt.wl_tool);
        internal.allocator.destroy(pt);
    }
    globals.pen_tools.deinit(internal.allocator);
    for (globals.outputs.items) |out| out.destroy();
    globals.outputs.deinit(internal.allocator);
    globals.touch_info.deinit(internal.allocator);
    globals.commit_string.deinit(internal.allocator);
    globals.preedit_string.deinit(internal.allocator);
    globals.windows.deinit(internal.allocator);

    c.libdecor_unref(globals.libdecor_context);
    globals.libdecor.close();

    c.xkb_compose_state_unref(globals.compose_state);
    c.xkb_state_unref(globals.xkb_state);
    c.xkb_keymap_unref(globals.keymap);
    c.xkb_context_unref(globals.xkb);
    globals.libxkbcommon.close();

    destroyProxies();
    c.wl_display_disconnect(globals.display);
    globals.libwayland_client.close();

    globals = .{};
}

fn destroyProxies() void {
    if (build_options.framebuffer) if (globals.shm) |_| h.wl_shm_destroy(globals.shm);
    if (globals.tablet_seat) |ts| h.zwp_tablet_seat_v2_destroy(ts);
    if (globals.tablet_manager) |tm| h.zwp_tablet_manager_v2_destroy(tm);
    if (globals.primary_source) |ps| h.zwp_primary_selection_source_v1_destroy(ps);
    if (globals.primary_offer) |po| h.zwp_primary_selection_offer_v1_destroy(po);
    if (globals.primary_device) |pd| h.zwp_primary_selection_device_v1_destroy(pd);
    if (globals.primary_selection_manager) |psm| h.zwp_primary_selection_device_manager_v1_destroy(psm);
    if (globals.data_source) |_| h.wl_data_source_destroy(globals.data_source);
    if (globals.data_offer) |_| h.wl_data_offer_destroy(globals.data_offer);
    if (globals.data_device) |_| h.wl_data_device_destroy(globals.data_device);
    if (globals.gesture_pinch) |_| h.zwp_pointer_gesture_pinch_v1_destroy(globals.gesture_pinch);
    if (globals.relative_pointer) |_| h.zwp_relative_pointer_v1_destroy(globals.relative_pointer);
    if (globals.cursor_shape_device) |_| h.wp_cursor_shape_device_v1_destroy(globals.cursor_shape_device);
    if (globals.text_input) |_| h.zwp_text_input_v3_destroy(globals.text_input);
    if (globals.activation) |_| h.xdg_activation_v1_destroy(globals.activation);
    if (globals.data_device_manager) |_| h.wl_data_device_manager_destroy(globals.data_device_manager);
    if (globals.pointer_gestures) |_| h.zwp_pointer_gestures_v1_destroy(globals.pointer_gestures);
    if (globals.relative_pointer_manager) |_| h.zwp_relative_pointer_manager_v1_destroy(globals.relative_pointer_manager);
    if (globals.pointer_constraints) |_| h.zwp_pointer_constraints_v1_destroy(globals.pointer_constraints);
    if (globals.cursor_shape_manager) |_| h.wp_cursor_shape_manager_v1_destroy(globals.cursor_shape_manager);
    if (globals.text_input_manager) |_| h.zwp_text_input_manager_v3_destroy(globals.text_input_manager);
    if (globals.fractional_scale_manager) |_| h.wp_fractional_scale_manager_v1_destroy(globals.fractional_scale_manager);
    if (globals.viewporter) |_| h.wp_viewporter_destroy(globals.viewporter);
    if (globals.pointer) |_| h.wl_pointer_destroy(globals.pointer);
    if (globals.keyboard) |_| h.wl_keyboard_destroy(globals.keyboard);
    if (globals.seat) |_| h.wl_seat_destroy(globals.seat);
    if (globals.compositor) |_| h.wl_compositor_destroy(globals.compositor);
    h.wl_registry_destroy(globals.registry);
}

fn broadcastEvent(event: wio.Event) void {
    var iter = globals.windows.keyIterator();
    while (iter.next()) |win| {
        internal.sendEvent(win.*.event_fn_data, event);
    }
}

fn setInputSerial(serial: u32) void {
    globals.last_serial = serial;
    if (globals.pending_clipboard_bind) {
        globals.pending_clipboard_bind = false;
        bindClipboardSource(.system);
    }
    if (globals.pending_primary_bind) {
        globals.pending_primary_bind = false;
        bindClipboardSource(.primary);
    }
}

pub fn getDisplays(allocator: std.mem.Allocator) !wio.DisplayList {
    var ready_count: usize = 0;
    for (globals.outputs.items) |out| {
        if (out.initial_done) ready_count += 1;
    }
    if (ready_count == 0) return wio.DisplayList.empty(allocator);
    var infos = try allocator.alloc(wio.DisplayInfo, ready_count);
    defer allocator.free(infos);
    var idx: usize = 0;
    for (globals.outputs.items) |out| {
        if (out.initial_done) {
            infos[idx] = out.info;
            idx += 1;
        }
    }
    return wio.display.cloneDisplayList(allocator, infos);
}

pub fn getPrimaryDisplayId() wio.DisplayId {
    for (globals.outputs.items) |out| {
        if (out.initial_done and out.info.is_primary) return out.id;
    }
    for (globals.outputs.items) |out| {
        if (out.initial_done) return out.id;
    }
    return wio.invalid_display_id;
}

fn updatePrimaryOutput() void {
    var best: ?*TrackedOutput = null;
    for (globals.outputs.items) |out| {
        out.info.is_primary = false;
        if (!out.initial_done) continue;
        if (best == null) {
            best = out;
            continue;
        }
        const b = best.?;
        // SDL3 Wayland primary selection heuristic:
        // (0,0) origin first -> landscape > portrait -> larger native area -> higher refresh -> lower scale.
        const a_origin = (out.info.bounds.x == 0 and out.info.bounds.y == 0);
        const b_origin = (b.info.bounds.x == 0 and b.info.bounds.y == 0);
        if (a_origin != b_origin) {
            if (a_origin) best = out;
            continue;
        }
        const a_land = out.info.bounds.width >= out.info.bounds.height;
        const b_land = b.info.bounds.width >= b.info.bounds.height;
        if (a_land != b_land) {
            if (a_land) best = out;
            continue;
        }
        const a_area: u64 = @as(u64, out.info.current_mode.width) * out.info.current_mode.height;
        const b_area: u64 = @as(u64, b.info.current_mode.width) * b.info.current_mode.height;
        if (a_area != b_area) {
            if (a_area > b_area) best = out;
            continue;
        }
        if (out.info.current_mode.refresh_rate_mhz > b.info.current_mode.refresh_rate_mhz + 4000) {
            best = out;
        }
    }
    if (best) |b| b.info.is_primary = true;
}

/// Non-blocking poll-bounded pipe reader (prevents deadlocks on wedged clipboard peers).
fn readPipeBounded(fd: std.c.fd_t, timeout_ms: c_int, out: *std.ArrayList(u8)) bool {
    _ = std.c.fcntl(fd, std.c.F.SETFL, @as(u32, @bitCast(std.c.O{ .NONBLOCK = true })));
    var pfd = [_]std.c.pollfd{.{ .fd = fd, .events = std.c.POLL.IN, .revents = 0 }};
    var buf: [4096]u8 = undefined;
    const deadline_ms = std.Io.Clock.awake.now(internal.io).toMilliseconds() + timeout_ms;
    while (true) {
        const now_ms = std.Io.Clock.awake.now(internal.io).toMilliseconds();
        const rem = deadline_ms - now_ms;
        if (rem <= 0) return out.items.len > 0;
        const pr = std.c.poll(&pfd, 1, std.math.lossyCast(c_int, rem));
        if (pr <= 0) return out.items.len > 0;
        while (true) {
            const n = std.c.read(fd, &buf, buf.len);
            if (n > 0) {
                out.appendSlice(internal.allocator, buf[0..@intCast(n)]) catch return false;
            } else if (n == 0) {
                return true;
            } else {
                const err = std.c.errno(n);
                if (err == .AGAIN) break;
                if (err == .INTR) continue;
                return false;
            }
        }
    }
}

/// Non-blocking poll-bounded pipe writer (avoids blocking event loop or crashing on dead peer).
fn writePipeSafe(fd: std.c.fd_t, bytes: []const u8) void {
    defer _ = std.c.close(fd);
    if (bytes.len == 0) return;
    _ = std.c.fcntl(fd, std.c.F.SETFL, @as(u32, @bitCast(std.c.O{ .NONBLOCK = true })));
    var offset: usize = 0;
    const deadline_ms = std.Io.Clock.awake.now(internal.io).toMilliseconds() + 500;
    while (offset < bytes.len) {
        var pfd = [_]std.c.pollfd{.{ .fd = fd, .events = std.c.POLL.OUT, .revents = 0 }};
        const rem = deadline_ms - std.Io.Clock.awake.now(internal.io).toMilliseconds();
        if (rem <= 0) break;
        const pr = std.c.poll(&pfd, 1, std.math.lossyCast(c_int, rem));
        if (pr <= 0 or (pfd[0].revents & (std.c.POLL.ERR | std.c.POLL.HUP | std.c.POLL.NVAL)) != 0) break;
        const chunk = @min(bytes.len - offset, 4096);
        const n = std.c.write(fd, bytes[offset..].ptr, chunk);
        if (n > 0) {
            offset += @intCast(n);
        } else {
            const err = std.c.errno(n);
            if (err == .AGAIN or err == .INTR) continue;
            break;
        }
    }
}

fn bindClipboardSource(target: wio.ClipboardTarget) void {
    const store = &globals.clipboard[@intFromEnum(target)];
    if (!store.owned) return;

    if (globals.last_serial == 0) {
        if (target == .system) globals.pending_clipboard_bind = true else globals.pending_primary_bind = true;
        return;
    }

    switch (target) {
        .system => {
            const ddm = globals.data_device_manager orelse return;
            const dd = globals.data_device orelse return;
            const new_src = h.wl_data_device_manager_create_data_source(ddm) orelse return;
            _ = h.wl_data_source_add_listener(new_src, &data_source_listener, @ptrFromInt(store.sequence));
            // Offer synthetic self-origin MIME (SDL3 pattern) so self-selection echo is detected.
            const self_z = internal.allocator.dupeSentinel(u8, globals.selfOriginMime(), 0) catch null;
            if (self_z) |sz| {
                defer internal.allocator.free(sz);
                h.wl_data_source_offer(new_src, sz.ptr);
            }
            const n = store.mimeCount();
            for (0..n) |i| {
                const mz = internal.allocator.dupeSentinel(u8, store.mimeAt(i), 0) catch continue;
                defer internal.allocator.free(mz);
                h.wl_data_source_offer(new_src, mz.ptr);
            }
            // Atomic handoff: set new source BEFORE destroying previous source!
            const old = globals.data_source;
            globals.data_source = new_src;
            h.wl_data_device_set_selection(dd, new_src, globals.last_serial);
            if (old) |o| h.wl_data_source_destroy(o);
            _ = c.wl_display_flush(globals.display);
        },
        .primary => {
            const psm = globals.primary_selection_manager orelse return;
            const pd = globals.primary_device orelse return;
            const new_src = h.zwp_primary_selection_device_manager_v1_create_source(psm) orelse return;
            _ = h.zwp_primary_selection_source_v1_add_listener(new_src, &primary_source_listener, @ptrFromInt(store.sequence));
            const self_z = internal.allocator.dupeSentinel(u8, globals.selfOriginMime(), 0) catch null;
            if (self_z) |sz| {
                defer internal.allocator.free(sz);
                h.zwp_primary_selection_source_v1_offer(new_src, sz.ptr);
            }
            const n = store.mimeCount();
            for (0..n) |i| {
                const mz = internal.allocator.dupeSentinel(u8, store.mimeAt(i), 0) catch continue;
                defer internal.allocator.free(mz);
                h.zwp_primary_selection_source_v1_offer(new_src, mz.ptr);
            }
            const old = globals.primary_source;
            globals.primary_source = new_src;
            h.zwp_primary_selection_device_v1_set_selection(pd, new_src, globals.last_serial);
            if (old) |o| h.zwp_primary_selection_source_v1_destroy(o);
            _ = c.wl_display_flush(globals.display);
        },
    }
}

pub fn update() void {
    _ = c.wl_display_roundtrip(globals.display);

    if (globals.repeat_key != 0 and globals.repeat_period > 0) {
        if (globals.keyboard_focus) |focus| {
            const now = std.Io.Clock.awake.now(internal.io).toMilliseconds();
            if (now > globals.repeat_timestamp) {
                focus.pushKeyEvent(globals.repeat_key, .key_repeat);
                globals.repeat_timestamp = now + globals.repeat_period;
            }
        }
    }
}

pub const Window = struct {
    mapped: bool = true,
    focused: bool = false,
    mode: wio.WindowMode = .normal,
    event_fn_data: ?*anyopaque,
    surface: *h.wl_surface,
    frame: *h.libdecor_frame,
    configured: bool = false,
    viewport: ?*h.wp_viewport = null,
    fractional_scale: ?*h.wp_fractional_scale_v1 = null,
    locked_pointer: ?*h.zwp_locked_pointer_v1 = null,
    text_options: ?wio.TextInputOptions = null,
    frame_callback: ?*h.wl_callback = null,
    draw_available_events: bool = false,
    size: wio.Size,
    physical_size: wio.Size = .{ .width = 0, .height = 0 },
    min_size: ?wio.Size = null,
    max_size: ?wio.Size = null,
    resizable: bool = true,
    bordered: bool = true,
    scale: f32 = 1,
    preferred_buffer_scale: f32 = 1,
    outputs: std.ArrayList(wio.DisplayId) = .empty,
    display_id: wio.DisplayId = wio.invalid_display_id,
    cursor: u32 = h.WP_CURSOR_SHAPE_DEVICE_V1_SHAPE_DEFAULT,
    relative_mouse: ?wio.RelativeMouseOptions = null,
    drop: if (build_options.drop) struct {
        callback: ?wio.Callback(wio.DropData),
    } else struct {},
    egl: if (build_options.opengl) struct {
        config: h.EGLConfig = null,
        window: ?*h.wl_egl_window = null,
        surface: h.EGLSurface = null,
    } else struct {} = .{},

    pub fn create(options: wio.CreateWindowOptions) !*Window {
        const self = try internal.allocator.create(Window);

        const surface = h.wl_compositor_create_surface(globals.compositor) orelse return error.Unexpected;
        errdefer h.wl_surface_destroy(surface);
        h.wl_surface_set_user_data(surface, self);

        const frame = c.libdecor_decorate(globals.libdecor_context, surface, &libdecor_frame_interface, self) orelse return error.Unexpected;
        errdefer c.libdecor_frame_unref(frame);

        self.* = .{
            .event_fn_data = options.event_fn_data,
            .surface = surface,
            .frame = frame,
            .size = options.size,
            .physical_size = options.size,
            .min_size = options.min_size,
            .max_size = options.max_size,
            .resizable = options.resizable,
            .bordered = options.bordered and !options.custom_chrome,
            .display_id = getPrimaryDisplayId(),
            .drop = if (build_options.drop) .{ .callback = options.drop_callback } else .{},
        };

        _ = h.wl_surface_add_listener(surface, &surface_listener, self);

        if (globals.viewporter) |_| {
            self.viewport = h.wp_viewporter_get_viewport(globals.viewporter, surface);
        }
        errdefer if (self.viewport) |_| h.wp_viewport_destroy(self.viewport);

        if (self.viewport) |_| {
            if (globals.fractional_scale_manager) |_| {
                if (h.wp_fractional_scale_manager_v1_get_fractional_scale(globals.fractional_scale_manager, surface)) |fractional_scale| {
                    self.fractional_scale = fractional_scale;
                    _ = h.wp_fractional_scale_v1_add_listener(fractional_scale, &fractional_scale_listener, self);
                }
            }
        }
        errdefer if (self.fractional_scale) |_| h.wp_fractional_scale_v1_destroy(self.fractional_scale);

        internal.sendEvent(self.event_fn_data, .{ .position = .{ .x = 0, .y = 0 } });
        if (self.fractional_scale == null) internal.sendEvent(self.event_fn_data, .{ .scale = 1 });

        h.wl_surface_commit(surface);
        if (!self.bordered) c.libdecor_frame_set_visibility(frame, false);
        self.applyMinMaxConstraints();
        c.libdecor_frame_map(frame);
        while (!self.configured) {
            if (c.wl_display_dispatch(globals.display) == -1) return error.Unexpected;
        }

        self.setTitle(options.title);
        self.setMode(options.mode);

        if (options.app_id) |app_id| {
            const id = try internal.allocator.dupeSentinel(u8, app_id, 0);
            defer internal.allocator.free(id);
            c.libdecor_frame_set_app_id(self.frame, id);
        }

        if (build_options.opengl) {
            if (options.gl_options) |gl| {
                self.egl.config = try egl.chooseConfig(gl);
                self.egl.window = c.wl_egl_window_create(self.surface, options.size.width, options.size.height);
                self.egl.surface = c.eglCreateWindowSurface(egl.display, self.egl.config, self.egl.window, null) orelse return egl.logError("eglCreateWindowSurface");
            }
        }

        try globals.windows.put(internal.allocator, self, {});
        return self;
    }

    pub fn destroy(self: *Window) void {
        if (globals.gesture_focus == self) globals.gesture_focus = null;
        if (globals.pointer_focus == self) globals.pointer_focus = null;
        if (globals.keyboard_focus == self) {
            globals.keyboard_focus = null;
            globals.repeat_key = 0;
        }
        for (globals.pen_tools.items) |pt| {
            if (pt.focus == self) pt.focus = null;
        }
        _ = globals.windows.remove(self);
        self.outputs.deinit(internal.allocator);

        while (true) {
            var iter = globals.touch_info.iterator();
            while (iter.next()) |entry| {
                if (entry.value_ptr.window == self) {
                    _ = globals.touch_info.remove(entry.key_ptr.*);
                    continue;
                }
            }
            break;
        }

        if (build_options.opengl) {
            if (self.egl.surface) |_| _ = c.eglDestroySurface(egl.display, self.egl.surface);
            if (self.egl.window) |_| c.wl_egl_window_destroy(self.egl.window);
        }

        if (self.frame_callback) |_| h.wl_callback_destroy(self.frame_callback);
        if (self.fractional_scale) |_| h.wp_fractional_scale_v1_destroy(self.fractional_scale);
        if (self.viewport) |_| h.wp_viewport_destroy(self.viewport);
        c.libdecor_frame_unref(self.frame);
        h.wl_surface_destroy(self.surface);
        _ = c.wl_display_roundtrip(globals.display);

        internal.allocator.destroy(self);
    }

    pub fn enableTextInput(self: *Window, options: wio.TextInputOptions) void {
        self.text_options = options;
        if (globals.keyboard_focus == self) {
            if (globals.text_input) |ti| {
                h.zwp_text_input_v3_enable(ti);
                applyTextInputOptions(ti, options);
                h.zwp_text_input_v3_commit(ti);
            }
        }
    }

    pub fn setTextInputArea(self: *Window, options: wio.TextInputOptions) void {
        const was_enabled = self.text_options != null;
        self.text_options = options;
        if (globals.keyboard_focus == self) {
            if (globals.text_input) |ti| {
                if (!was_enabled) h.zwp_text_input_v3_enable(ti);
                applyTextInputOptions(ti, options);
                h.zwp_text_input_v3_commit(ti);
            }
        }
    }

    pub fn disableTextInput(self: *Window) void {
        self.text_options = null;
        if (globals.compose_state) |cs| c.xkb_compose_state_reset(cs);
        if (globals.keyboard_focus == self) {
            if (globals.text_input) |_| {
                h.zwp_text_input_v3_disable(globals.text_input);
                h.zwp_text_input_v3_commit(globals.text_input);
            }
        }
    }

    pub fn enableRelativeMouse(self: *Window, options: wio.RelativeMouseOptions) void {
        self.relative_mouse = options;
        if (globals.pointer_focus == self) self.applyCursor();
    }

    pub fn disableRelativeMouse(self: *Window) void {
        self.relative_mouse = null;
        if (globals.pointer_focus == self) self.applyCursor();
    }

    pub fn enableDrawAvailableEvents(self: *Window) void {
        self.draw_available_events = true;
        if (self.frame_callback == null) {
            self.frame_callback = h.wl_surface_frame(self.surface);
            _ = h.wl_callback_add_listener(self.frame_callback, &frame_callback_listener, self);
        }
    }

    pub fn disableDrawAvailableEvents(self: *Window) void {
        self.draw_available_events = false;
    }

    pub fn startResize(self: *Window, edge: wio.ResizeEdge) void {
        // libdecor_resize_edge values in EWMH order.
        const edges = [_]c_uint{ 4, 1, 7, 6, 8, 2, 5, 3 };
        if (globals.seat) |seat| c.libdecor_frame_resize(self.frame, seat, globals.last_serial, edges[@backingInt(edge)]);
    }

    pub fn setVisible(self: *Window, visible: bool) void {
        if (self.mapped == visible) return;
        self.mapped = visible;
        if (visible) {
            // Remapping requires a new configure before a buffer may be attached.
            self.configured = false;
            h.wl_surface_commit(self.surface);
            c.libdecor_frame_map(self.frame);
        } else {
            internal.sendEvent(self.event_fn_data, .hidden);
            h.wl_surface_attach(self.surface, null, 0, 0);
            h.wl_surface_commit(self.surface);
        }
    }

    pub fn startMove(self: *Window) void {
        if (globals.seat) |seat| c.libdecor_frame_move(self.frame, seat, globals.last_serial);
    }

    pub fn setTitle(self: *Window, title: []const u8) void {
        const title_z = internal.allocator.dupeSentinel(u8, title, 0) catch return;
        defer internal.allocator.free(title_z);
        c.libdecor_frame_set_title(self.frame, title_z);
    }

    pub fn setMode(self: *Window, mode: wio.WindowMode) void {
        if (mode != .fullscreen) c.libdecor_frame_unset_fullscreen(self.frame);
        switch (mode) {
            .normal => c.libdecor_frame_unset_maximized(self.frame),
            .maximized => c.libdecor_frame_set_maximized(self.frame),
            .fullscreen => c.libdecor_frame_set_fullscreen(self.frame, null),
        }
    }

    pub fn setPosition(self: *Window, position: wio.Position) void {
        _ = self;
        _ = position;
    }

    pub fn setSize(self: *Window, size: wio.Size) void {
        self.resize(size, null);
    }

    pub fn setParent(self: *Window, parent: usize) void {
        _ = self;
        _ = parent;
    }

    pub fn setCursor(self: *Window, shape: wio.Cursor) void {
        self.cursor = switch (shape) {
            .default => h.WP_CURSOR_SHAPE_DEVICE_V1_SHAPE_DEFAULT,
            .none => 0,
            .context_menu => h.WP_CURSOR_SHAPE_DEVICE_V1_SHAPE_CONTEXT_MENU,
            .help => h.WP_CURSOR_SHAPE_DEVICE_V1_SHAPE_HELP,
            .pointer => h.WP_CURSOR_SHAPE_DEVICE_V1_SHAPE_POINTER,
            .progress => h.WP_CURSOR_SHAPE_DEVICE_V1_SHAPE_PROGRESS,
            .wait => h.WP_CURSOR_SHAPE_DEVICE_V1_SHAPE_WAIT,
            .cell => h.WP_CURSOR_SHAPE_DEVICE_V1_SHAPE_CELL,
            .crosshair => h.WP_CURSOR_SHAPE_DEVICE_V1_SHAPE_CROSSHAIR,
            .text => h.WP_CURSOR_SHAPE_DEVICE_V1_SHAPE_TEXT,
            .vertical_text => h.WP_CURSOR_SHAPE_DEVICE_V1_SHAPE_VERTICAL_TEXT,
            .alias => h.WP_CURSOR_SHAPE_DEVICE_V1_SHAPE_ALIAS,
            .copy => h.WP_CURSOR_SHAPE_DEVICE_V1_SHAPE_COPY,
            .move => h.WP_CURSOR_SHAPE_DEVICE_V1_SHAPE_MOVE,
            .no_drop => h.WP_CURSOR_SHAPE_DEVICE_V1_SHAPE_NO_DROP,
            .not_allowed => h.WP_CURSOR_SHAPE_DEVICE_V1_SHAPE_NOT_ALLOWED,
            .grab => h.WP_CURSOR_SHAPE_DEVICE_V1_SHAPE_GRAB,
            .grabbing => h.WP_CURSOR_SHAPE_DEVICE_V1_SHAPE_GRABBING,
            .e_resize => h.WP_CURSOR_SHAPE_DEVICE_V1_SHAPE_E_RESIZE,
            .n_resize => h.WP_CURSOR_SHAPE_DEVICE_V1_SHAPE_N_RESIZE,
            .ne_resize => h.WP_CURSOR_SHAPE_DEVICE_V1_SHAPE_NE_RESIZE,
            .nw_resize => h.WP_CURSOR_SHAPE_DEVICE_V1_SHAPE_NW_RESIZE,
            .s_resize => h.WP_CURSOR_SHAPE_DEVICE_V1_SHAPE_S_RESIZE,
            .se_resize => h.WP_CURSOR_SHAPE_DEVICE_V1_SHAPE_SE_RESIZE,
            .sw_resize => h.WP_CURSOR_SHAPE_DEVICE_V1_SHAPE_SW_RESIZE,
            .w_resize => h.WP_CURSOR_SHAPE_DEVICE_V1_SHAPE_W_RESIZE,
            .ew_resize => h.WP_CURSOR_SHAPE_DEVICE_V1_SHAPE_EW_RESIZE,
            .ns_resize => h.WP_CURSOR_SHAPE_DEVICE_V1_SHAPE_NS_RESIZE,
            .nesw_resize => h.WP_CURSOR_SHAPE_DEVICE_V1_SHAPE_NESW_RESIZE,
            .nwse_resize => h.WP_CURSOR_SHAPE_DEVICE_V1_SHAPE_NWSE_RESIZE,
            .col_resize => h.WP_CURSOR_SHAPE_DEVICE_V1_SHAPE_COL_RESIZE,
            .row_resize => h.WP_CURSOR_SHAPE_DEVICE_V1_SHAPE_ROW_RESIZE,
            .all_scroll => h.WP_CURSOR_SHAPE_DEVICE_V1_SHAPE_ALL_SCROLL,
            .zoom_in => h.WP_CURSOR_SHAPE_DEVICE_V1_SHAPE_ZOOM_IN,
            .zoom_out => h.WP_CURSOR_SHAPE_DEVICE_V1_SHAPE_ZOOM_OUT,
        };
        if (globals.pointer_focus == self) self.applyCursor();
    }

    pub fn minimize(self: *Window) void {
        c.libdecor_frame_set_minimized(self.frame);
    }

    pub fn requestAttention(self: *Window) void {
        if (globals.activation == null) return;
        const token = h.xdg_activation_v1_get_activation_token(globals.activation);
        _ = h.xdg_activation_token_v1_add_listener(token, &activation_token_listener, self.surface);
        h.xdg_activation_token_v1_commit(token);
    }

    pub fn raise(self: *Window) void {
        if (globals.activation == null) return;
        const token = h.xdg_activation_v1_get_activation_token(globals.activation);
        if (globals.seat) |seat| {
            if (globals.last_serial != 0) {
                h.xdg_activation_token_v1_set_serial(token, globals.last_serial, seat);
            }
        }
        _ = h.xdg_activation_token_v1_add_listener(token, &activation_token_listener, self.surface);
        h.xdg_activation_token_v1_commit(token);
    }

    pub fn restore(self: *Window) void {
        if (!self.mapped) self.setVisible(true);
        self.setMode(.normal);
    }

    fn applyMinMaxConstraints(self: *Window) void {
        // SDL3 Wayland rule: clear min/max when maximized or fullscreen so WM controls stay valid.
        if (self.mode == .maximized or self.mode == .fullscreen) {
            c.libdecor_frame_set_min_content_size(self.frame, 0, 0);
            c.libdecor_frame_set_max_content_size(self.frame, 0, 0);
            return;
        }
        if (!self.resizable) {
            c.libdecor_frame_unset_capabilities(self.frame, h.LIBDECOR_ACTION_RESIZE);
            c.libdecor_frame_set_min_content_size(self.frame, self.size.width, self.size.height);
            c.libdecor_frame_set_max_content_size(self.frame, self.size.width, self.size.height);
        } else {
            c.libdecor_frame_set_capabilities(self.frame, h.LIBDECOR_ACTION_RESIZE);
            const mn = self.min_size orelse wio.Size{ .width = 0, .height = 0 };
            const mx = self.max_size orelse wio.Size{ .width = 0, .height = 0 };
            c.libdecor_frame_set_min_content_size(self.frame, mn.width, mn.height);
            c.libdecor_frame_set_max_content_size(self.frame, mx.width, mx.height);
        }
    }

    pub fn setMinSize(self: *Window, size: ?wio.Size) void {
        self.min_size = size;
        self.applyMinMaxConstraints();
    }

    pub fn setMaxSize(self: *Window, size: ?wio.Size) void {
        self.max_size = size;
        self.applyMinMaxConstraints();
    }

    pub fn setResizable(self: *Window, resizable: bool) void {
        self.resizable = resizable;
        self.applyMinMaxConstraints();
    }

    pub fn setBordered(self: *Window, bordered: bool) void {
        self.bordered = bordered;
        c.libdecor_frame_set_visibility(self.frame, bordered);
    }

    pub fn setAlwaysOnTop(_: *Window, _: bool) void {}
    pub fn setOpacity(_: *Window, _: f32) void {}

    pub fn captureMouse(_: *Window, _: bool) bool {
        // Wayland provides implicit pointer grabs during button holds.
        return false;
    }

    pub fn warpMouse(self: *Window, pos: wio.Position) void {
        // SDL3 Wayland fallback: oneshot locked pointer cursor position hint.
        if (globals.pointer_constraints == null or globals.pointer == null) return;
        if (self.locked_pointer != null) {
            h.zwp_locked_pointer_v1_set_cursor_position_hint(
                self.locked_pointer,
                @as(h.wl_fixed_t, pos.x) << 8,
                @as(h.wl_fixed_t, pos.y) << 8,
            );
            h.wl_surface_commit(self.surface);
            return;
        }
        const temp_lock = h.zwp_pointer_constraints_v1_lock_pointer(
            globals.pointer_constraints,
            self.surface,
            globals.pointer,
            null,
            h.ZWP_POINTER_CONSTRAINTS_V1_LIFETIME_ONESHOT,
        ) orelse return;
        h.zwp_locked_pointer_v1_set_cursor_position_hint(
            temp_lock,
            @as(h.wl_fixed_t, pos.x) << 8,
            @as(h.wl_fixed_t, pos.y) << 8,
        );
        h.wl_surface_commit(self.surface);
        h.zwp_locked_pointer_v1_destroy(temp_lock);
        _ = c.wl_display_flush(globals.display);
    }

    pub fn getPosition(_: *const Window) wio.Position {
        return .{ .x = 0, .y = 0 };
    }

    pub fn getSize(self: *const Window) wio.Size {
        return self.size;
    }

    pub fn getPhysicalSize(self: *const Window) wio.Size {
        return self.physical_size;
    }

    pub fn getMode(self: *const Window) wio.WindowMode {
        return self.mode;
    }

    pub fn isFocused(self: *const Window) bool {
        return self.focused;
    }

    pub fn isVisible(self: *const Window) bool {
        return self.mapped;
    }

    pub fn getScale(self: *const Window) f32 {
        return self.scale;
    }

    pub fn getDisplayId(self: *const Window) wio.DisplayId {
        return self.display_id;
    }

    pub fn setClipboardText(self: *Window, text: []const u8) void {
        self.setClipboardData(.system, &.{
            .{ .mime = "text/plain;charset=utf-8", .bytes = text },
            .{ .mime = "UTF8_STRING", .bytes = text },
            .{ .mime = "text/plain", .bytes = text },
        });
    }

    pub fn getClipboardText(self: *Window, callback: wio.Callback([]const u8)) void {
        self.readTextSelection(.system, callback);
    }

    pub fn setPrimarySelectionText(self: *Window, text: []const u8) void {
        self.setClipboardData(.primary, &.{
            .{ .mime = "text/plain;charset=utf-8", .bytes = text },
            .{ .mime = "UTF8_STRING", .bytes = text },
            .{ .mime = "text/plain", .bytes = text },
        });
    }

    pub fn getPrimarySelectionText(self: *Window, callback: wio.Callback([]const u8)) void {
        self.readTextSelection(.primary, callback);
    }

    pub fn hasPrimarySelectionText(self: *Window) bool {
        for (wio.input_state.text_mime_types) |tm| {
            if (self.hasClipboardData(.primary, tm)) return true;
        }
        return false;
    }

    pub fn setClipboardData(_: *Window, target: wio.ClipboardTarget, items: []const wio.ClipboardItem) void {
        const store = &globals.clipboard[@intFromEnum(target)];
        _ = store.setItems(internal.allocator, items) catch return;
        bindClipboardSource(target);
        broadcastEvent(.{ .clipboard_changed = .{ .target = target, .owner = true } });
    }

    pub fn setClipboardProvider(_: *Window, target: wio.ClipboardTarget, mimes: []const []const u8, provider: wio.ClipboardProvider) void {
        const store = &globals.clipboard[@intFromEnum(target)];
        _ = store.setProvider(internal.allocator, mimes, provider) catch return;
        bindClipboardSource(target);
        broadcastEvent(.{ .clipboard_changed = .{ .target = target, .owner = true } });
    }

    pub fn clearClipboard(_: *Window, target: wio.ClipboardTarget) void {
        const store = &globals.clipboard[@intFromEnum(target)];
        store.clear(internal.allocator);
        switch (target) {
            .system => {
                if (globals.data_device) |dd| {
                    if (globals.last_serial != 0) h.wl_data_device_set_selection(dd, null, globals.last_serial);
                }
                if (globals.data_source) |src| {
                    h.wl_data_source_destroy(src);
                    globals.data_source = null;
                }
            },
            .primary => {
                if (globals.primary_device) |pd| {
                    if (globals.last_serial != 0) h.zwp_primary_selection_device_v1_set_selection(pd, null, globals.last_serial);
                }
                if (globals.primary_source) |src| {
                    h.zwp_primary_selection_source_v1_destroy(src);
                    globals.primary_source = null;
                }
            },
        }
        _ = c.wl_display_flush(globals.display);
    }

    pub fn getClipboardData(_: *Window, target: wio.ClipboardTarget, mime: []const u8, callback: wio.Callback(wio.ClipboardData)) void {
        const store = &globals.clipboard[@intFromEnum(target)];
        if (store.owned) {
            callback.call(.{ .target = target, .mime = mime, .bytes = store.getData(mime) });
            return;
        }
        const mime_z = internal.allocator.dupeSentinel(u8, mime, 0) catch {
            callback.call(.{ .target = target, .mime = mime, .bytes = null });
            return;
        };
        defer internal.allocator.free(mime_z);

        var pipe: [2]i32 = undefined;
        if (std.c.pipe(&pipe) == -1) {
            callback.call(.{ .target = target, .mime = mime, .bytes = null });
            return;
        }
        defer _ = std.c.close(pipe[0]);

        switch (target) {
            .system => {
                const offer = globals.data_offer orelse {
                    _ = std.c.close(pipe[1]);
                    callback.call(.{ .target = target, .mime = mime, .bytes = null });
                    return;
                };
                h.wl_data_offer_receive(offer, mime_z.ptr, pipe[1]);
            },
            .primary => {
                const offer = globals.primary_offer orelse {
                    _ = std.c.close(pipe[1]);
                    callback.call(.{ .target = target, .mime = mime, .bytes = null });
                    return;
                };
                h.zwp_primary_selection_offer_v1_receive(offer, mime_z.ptr, pipe[1]);
            },
        }
        _ = c.wl_display_flush(globals.display);
        _ = std.c.close(pipe[1]);

        var data: std.ArrayList(u8) = .empty;
        defer data.deinit(internal.allocator);
        if (readPipeBounded(pipe[0], 5000, &data)) {
            callback.call(.{ .target = target, .mime = mime, .bytes = data.items });
        } else {
            callback.call(.{ .target = target, .mime = mime, .bytes = null });
        }
    }

    fn readTextSelection(self: *Window, target: wio.ClipboardTarget, callback: wio.Callback([]const u8)) void {
        const store = &globals.clipboard[@intFromEnum(target)];
        if (store.owned) {
            if (store.getText()) |txt| callback.call(txt);
            return;
        }
        const wrapper = switch (target) {
            .system => globals.data_offer_wrapper,
            .primary => globals.primary_offer_wrapper,
        };
        const chosen_mime = if (wrapper) |w| w.bestTextMime() orelse "text/plain;charset=utf-8" else "text/plain;charset=utf-8";
        const Ctx = struct {
            cb: wio.Callback([]const u8),
            fn onData(raw: ?*anyopaque, d: wio.ClipboardData) void {
                const ctx: *@This() = @ptrCast(@alignCast(raw.?));
                if (d.bytes) |b| ctx.cb.call(b);
            }
        };
        var ctx: Ctx = .{ .cb = callback };
        self.getClipboardData(target, chosen_mime, .{ .function = Ctx.onData, .data = &ctx });
    }

    pub fn getClipboardMimeTypes(_: *Window, target: wio.ClipboardTarget, allocator: std.mem.Allocator) ![][]u8 {
        const store = &globals.clipboard[@intFromEnum(target)];
        if (store.owned) return store.copyMimeTypes(allocator);
        const wrapper = switch (target) {
            .system => globals.data_offer_wrapper,
            .primary => globals.primary_offer_wrapper,
        } orelse return &.{};
        if (wrapper.mimes.items.len == 0) return &.{};
        const out = try allocator.alloc([]u8, wrapper.mimes.items.len);
        var built: usize = 0;
        errdefer {
            for (out[0..built]) |s| allocator.free(s);
            allocator.free(out);
        }
        for (wrapper.mimes.items) |m| {
            out[built] = try allocator.dupe(u8, m);
            built += 1;
        }
        return out;
    }

    pub fn hasClipboardData(_: *Window, target: wio.ClipboardTarget, mime: []const u8) bool {
        const store = &globals.clipboard[@intFromEnum(target)];
        if (store.owned) return store.hasMime(mime);
        const wrapper = switch (target) {
            .system => globals.data_offer_wrapper,
            .primary => globals.primary_offer_wrapper,
        } orelse return false;
        return wrapper.hasMime(mime);
    }

    pub fn createFramebuffer(_: *Window, size: wio.Size) !Framebuffer {
        if (globals.shm == null) return error.Unexpected;

        const fd = blk: {
            var attempt: u8 = 0;
            while (attempt < 10) : (attempt += 1) {
                const now = std.Io.Clock.awake.now(internal.io).nanoseconds;
                const name = try internal.allocator.printSentinel("/wio-{x}", .{now}, 0);
                defer internal.allocator.free(name);

                const fd = std.c.shm_open(name, @bitCast(std.c.O{ .ACCMODE = .RDWR, .CREAT = true, .EXCL = true }), 0o600);
                if (fd >= 0) {
                    _ = std.c.shm_unlink(name);
                    break :blk fd;
                }
            }
            return error.Unexpected;
        };
        errdefer _ = std.c.close(fd);

        const byte_size = @sizeOf(u32) * @as(usize, size.width) * size.height;

        if (std.c.errno(std.c.ftruncate(fd, std.math.cast(std.c.off_t, byte_size) orelse return error.Unexpected)) != .SUCCESS) return error.Unexpected;

        const mapped = try std.posix.mmap(
            null,
            byte_size,
            .{ .READ = true, .WRITE = true },
            .{ .TYPE = .SHARED },
            fd,
            0,
        );
        errdefer std.posix.munmap(mapped);

        const pool = h.wl_shm_create_pool(
            globals.shm,
            fd,
            std.math.cast(i32, byte_size) orelse return error.Unexpected,
        ) orelse return error.Unexpected;
        defer h.wl_shm_pool_destroy(pool);

        const buffer = h.wl_shm_pool_create_buffer(
            pool,
            0,
            size.width,
            size.height,
            @as(i32, size.width) * @sizeOf(u32),
            h.WL_SHM_FORMAT_XRGB8888,
        ) orelse return error.Unexpected;

        return .{
            .fd = fd,
            .mapped = mapped,
            .buffer = buffer,
            .width = size.width,
        };
    }

    pub fn presentFramebuffer(self: *Window, framebuffer: *Framebuffer, options: wio.PresentFramebufferOptions) void {
        const x, const y, const width: i32, const height: i32 = if (options.damage_rect) |rect|
            .{ rect.origin.x, rect.origin.y, rect.size.width, rect.size.height }
        else
            .{ 0, 0, std.math.maxInt(i32), std.math.maxInt(i32) };

        h.wl_surface_attach(self.surface, framebuffer.buffer, 0, 0);
        h.wl_surface_damage_buffer(self.surface, x, y, width, height);
        h.wl_surface_commit(self.surface);
        _ = c.wl_display_roundtrip(globals.display);
    }

    pub fn glCreateContext(self: *Window, options: wio.GlCreateContextOptions) !GlContext {
        return .{
            .context = try egl.createContext(
                self.egl.config,
                options.options,
                if (options.share) |share| share.backend.wayland.context else null,
            ),
        };
    }

    pub fn glMakeContextCurrent(self: *Window, context: GlContext) void {
        _ = c.eglMakeCurrent(egl.display, self.egl.surface, self.egl.surface, context.context);
    }

    pub fn glSwapBuffers(self: *Window) void {
        _ = c.eglSwapBuffers(egl.display, self.egl.surface);
    }

    pub fn glSwapInterval(_: *Window, interval: i32) void {
        _ = c.eglSwapInterval(egl.display, interval);
    }

    pub fn vkCreateSurface(self: Window, instance: usize, allocation_callbacks: ?*const anyopaque, surface: *u64) i32 {
        const VkWaylandSurfaceCreateInfoKHR = extern struct {
            sType: i32 = 1000006000,
            pNext: ?*const anyopaque = null,
            flags: u32 = 0,
            display: *h.wl_display,
            surface: *h.wl_surface,
        };

        const vkCreateWaylandSurfaceKHR: *const fn (usize, *const VkWaylandSurfaceCreateInfoKHR, ?*const anyopaque, *u64) callconv(.c) i32 =
            @ptrCast(unix.vkGetInstanceProcAddr(instance, "vkCreateWaylandSurfaceKHR"));

        return vkCreateWaylandSurfaceKHR(
            instance,
            &.{
                .display = globals.display,
                .surface = self.surface,
            },
            allocation_callbacks,
            surface,
        );
    }

    fn resize(self: *Window, size: wio.Size, configuration: ?*h.libdecor_configuration) void {
        self.size = size;
        const framebuffer = size.multiply(self.scale);
        self.physical_size = framebuffer;

        if (self.viewport) |_| {
            h.wp_viewport_set_destination(self.viewport, size.width, size.height);
        }

        if (build_options.opengl) if (self.egl.window != null) c.wl_egl_window_resize(self.egl.window, framebuffer.width, framebuffer.height, 0, 0);

        const state = c.libdecor_state_new(size.width, size.height);
        defer c.libdecor_state_free(state);
        c.libdecor_frame_commit(self.frame, state, configuration);

        internal.sendEvent(self.event_fn_data, .{ .size_logical = size });
        internal.sendEvent(self.event_fn_data, .{ .size_physical = framebuffer });

        if (!self.draw_available_events and self.frame_callback == null) {
            internal.sendEvent(self.event_fn_data, .draw);
            self.frame_callback = h.wl_surface_frame(self.surface);
            _ = h.wl_callback_add_listener(self.frame_callback, &frame_callback_listener, self);
        }
    }

    fn pushKeyEvent(self: *Window, key: u32, comptime event: wio.EventType) void {
        if (convertKey(key)) |physical| {
            const logical = convertSym(c.xkb_state_key_get_one_sym(globals.xkb_empty_state, key + 8)) orelse physical;
            internal.sendEvent(self.event_fn_data, @unionInit(wio.Event, @tagName(event), .{ .physical = physical, .logical = logical }));
        }

        if (self.text_options) |_| {
            if (!globals.modifiers.control and !globals.modifiers.alt) {
                var sym = c.xkb_state_key_get_one_sym(globals.xkb_state, key + 8);
                if (globals.compose_state) |_| {
                    if (c.xkb_compose_state_feed(globals.compose_state, sym) == h.XKB_COMPOSE_FEED_ACCEPTED) {
                        switch (c.xkb_compose_state_get_status(globals.compose_state)) {
                            h.XKB_COMPOSE_COMPOSED => sym = c.xkb_compose_state_get_one_sym(globals.compose_state),
                            h.XKB_COMPOSE_COMPOSING, h.XKB_COMPOSE_CANCELLED => return,
                            else => {},
                        }
                    }
                }
                if (std.math.cast(u21, c.xkb_keysym_to_utf32(sym))) |char| {
                    if (char >= ' ' and char != 0x7F) {
                        internal.sendEvent(self.event_fn_data, .{ .char = char });
                    }
                }
            }
        }
    }

    fn applyCursor(self: *Window) void {
        if (self.cursor != 0 and self.relative_mouse == null) {
            if (globals.cursor_shape_device) |_| {
                h.wp_cursor_shape_device_v1_set_shape(globals.cursor_shape_device, globals.pointer_enter_serial, self.cursor);
            }
        } else {
            h.wl_pointer_set_cursor(globals.pointer, globals.pointer_enter_serial, null, 0, 0);
        }

        if (self.locked_pointer) |_| {
            h.zwp_locked_pointer_v1_destroy(self.locked_pointer);
            self.locked_pointer = null;
        }

        if (self.relative_mouse != null) {
            if (globals.pointer_constraints) |_| {
                self.locked_pointer = h.zwp_pointer_constraints_v1_lock_pointer(globals.pointer_constraints, self.surface, globals.pointer, null, h.ZWP_POINTER_CONSTRAINTS_V1_LIFETIME_PERSISTENT);
            }
        }
    }
};

pub const Framebuffer = struct {
    fd: std.c.fd_t,
    mapped: []align(std.heap.page_size_min) u8,
    buffer: *h.wl_buffer,
    width: u16,

    pub fn destroy(self: *Framebuffer) void {
        h.wl_buffer_destroy(self.buffer);
        std.posix.munmap(self.mapped);
        _ = std.c.close(self.fd);
    }

    pub fn setPixel(self: *Framebuffer, x: usize, y: usize, rgb: u32) void {
        std.mem.writeInt(u32, std.mem.asBytes(&std.mem.bytesAsSlice(u32, self.mapped)[y * self.width + x]), rgb, .little);
    }
};

pub const GlContext = struct {
    context: h.EGLContext,

    pub fn destroy(self: GlContext) void {
        _ = c.eglDestroyContext(egl.display, self.context);
    }
};

pub fn glGetProcAddress(name: [*:0]const u8) ?*const anyopaque {
    return c.eglGetProcAddress(name);
}

pub fn glReleaseCurrentContext() void {
    _ = c.eglMakeCurrent(egl.display, h.EGL_NO_SURFACE, h.EGL_NO_SURFACE, h.EGL_NO_CONTEXT);
}

pub fn getRequiredVulkanInstanceExtensions() []const [*:0]const u8 {
    return &.{ "VK_KHR_surface", "VK_KHR_wayland_surface" };
}

fn getWindow(surface: ?*h.wl_surface) ?*Window {
    const window: *Window = @ptrCast(@alignCast(h.wl_surface_get_user_data(surface orelse return null) orelse return null));
    return if (globals.windows.contains(window)) window else null;
}

fn fixedToFloat(value: h.wl_fixed_t) f32 {
    return @as(f32, @floatFromInt(value)) / 256;
}

const frame_callback_listener: h.wl_callback_listener = .{
    .done = frameCallback,
};

fn frameCallback(data: ?*anyopaque, callback: ?*h.wl_callback, _: u32) callconv(.c) void {
    h.wl_callback_destroy(callback);

    const self: *Window = @ptrCast(@alignCast(data));
    if (self.draw_available_events) {
        self.frame_callback = h.wl_surface_frame(self.surface);
        _ = h.wl_callback_add_listener(self.frame_callback, &frame_callback_listener, self);
    } else {
        self.frame_callback = null;
    }
    internal.sendEvent(self.event_fn_data, .draw);
}

const surface_listener: h.wl_surface_listener = .{
    .enter = surfaceEnter,
    .leave = surfaceLeave,
    .preferred_buffer_scale = surfacePreferredBufferScale,
    .preferred_buffer_transform = surfacePreferredBufferTransform,
};

fn findOutputByWl(wl_output: ?*h.wl_output) ?*TrackedOutput {
    const target = wl_output orelse return null;
    for (globals.outputs.items) |out| {
        if (out.wl_output == target) return out;
    }
    return null;
}

fn updateWindowOutputState(self: *Window) void {
    const next_id: wio.DisplayId = if (self.outputs.items.len > 0)
        self.outputs.items[self.outputs.items.len - 1]
    else
        getPrimaryDisplayId();
    if (next_id != wio.invalid_display_id and next_id != self.display_id) {
        self.display_id = next_id;
        internal.sendEvent(self.event_fn_data, .{ .window_display_changed = next_id });
    }
    // Fallback scale when wp_fractional_scale_v1 is absent.
    if (self.fractional_scale == null) {
        var max_scale: f32 = self.preferred_buffer_scale;
        for (self.outputs.items) |oid| {
            for (globals.outputs.items) |out| {
                if (out.id == oid and out.info.content_scale > max_scale) {
                    max_scale = out.info.content_scale;
                }
            }
        }
        if (max_scale > 0 and @abs(max_scale - self.scale) > 0.001) {
            self.scale = max_scale;
            internal.sendEvent(self.event_fn_data, .{ .scale = self.scale });
        }
    }
}

fn surfaceEnter(data: ?*anyopaque, _: ?*h.wl_surface, output: ?*h.wl_output) callconv(.c) void {
    const self: *Window = @ptrCast(@alignCast(data orelse return));
    const tracked = findOutputByWl(output) orelse return;
    for (self.outputs.items) |oid| {
        if (oid == tracked.id) return;
    }
    self.outputs.append(internal.allocator, tracked.id) catch return;
    updateWindowOutputState(self);
}

fn surfaceLeave(data: ?*anyopaque, _: ?*h.wl_surface, output: ?*h.wl_output) callconv(.c) void {
    const self: *Window = @ptrCast(@alignCast(data orelse return));
    const tracked = findOutputByWl(output) orelse return;
    for (self.outputs.items, 0..) |oid, i| {
        if (oid == tracked.id) {
            _ = self.outputs.orderedRemove(i);
            break;
        }
    }
    updateWindowOutputState(self);
}

fn surfacePreferredBufferScale(data: ?*anyopaque, _: ?*h.wl_surface, factor: i32) callconv(.c) void {
    const self: *Window = @ptrCast(@alignCast(data orelse return));
    if (factor > 0) {
        self.preferred_buffer_scale = @floatFromInt(factor);
        updateWindowOutputState(self);
    }
}

fn surfacePreferredBufferTransform(_: ?*anyopaque, _: ?*h.wl_surface, _: u32) callconv(.c) void {}

const output_listener: h.wl_output_listener = .{
    .geometry = outputGeometry,
    .mode = outputMode,
    .done = outputDone,
    .scale = outputScale,
    .name = outputName,
    .description = outputDescription,
};

fn outputGeometry(
    data: ?*anyopaque,
    _: ?*h.wl_output,
    x: i32,
    y: i32,
    phys_w: i32,
    phys_h: i32,
    _: i32,
    make_ptr: [*c]const u8,
    model_ptr: [*c]const u8,
    transform: i32,
) callconv(.c) void {
    const out: *TrackedOutput = @ptrCast(@alignCast(data orelse return));
    out.raw_x = x;
    out.raw_y = y;
    out.raw_phys_w = @intCast(@max(0, phys_w));
    out.raw_phys_h = @intCast(@max(0, phys_h));
    out.raw_transform = transform;
    if (!out.has_desc_v4) {
        const make = if (make_ptr != null) std.mem.sliceTo(make_ptr, 0) else "";
        const model = if (model_ptr != null) std.mem.sliceTo(model_ptr, 0) else "";
        const formatted = if (model.len > 0)
            model
        else if (make.len > 0)
            make
        else
            "Wayland Display";
        const n = @min(formatted.len, out.name_buf.len);
        @memcpy(out.name_buf[0..n], formatted[0..n]);
        out.name_len = n;
    }
}

fn outputMode(
    data: ?*anyopaque,
    _: ?*h.wl_output,
    flags: u32,
    width: i32,
    height: i32,
    refresh_mhz: i32,
) callconv(.c) void {
    const out: *TrackedOutput = @ptrCast(@alignCast(data orelse return));
    if (width <= 0 or height <= 0) return;
    const mhz: u32 = if (refresh_mhz > 0) @intCast(refresh_mhz) else 60_000;
    const mode: wio.DisplayMode = .{
        .width = @intCast(width),
        .height = @intCast(height),
        .pixel_density = @floatFromInt(@max(1, out.raw_scale)),
        .refresh_rate_mhz = mhz,
        .refresh_num = mhz,
        .refresh_den = 1000,
    };
    out.modes_pending.append(internal.allocator, mode) catch {};
    if ((flags & h.WL_OUTPUT_MODE_CURRENT) != 0) {
        out.info.current_mode = mode;
        out.info.desktop_mode = mode;
    }
}

fn outputScale(data: ?*anyopaque, _: ?*h.wl_output, factor: i32) callconv(.c) void {
    const out: *TrackedOutput = @ptrCast(@alignCast(data orelse return));
    if (factor > 0) out.raw_scale = factor;
}

fn outputName(data: ?*anyopaque, _: ?*h.wl_output, name_ptr: [*c]const u8) callconv(.c) void {
    const out: *TrackedOutput = @ptrCast(@alignCast(data orelse return));
    if (name_ptr == null) return;
    const s = std.mem.sliceTo(name_ptr, 0);
    const n = @min(s.len, out.conn_buf.len);
    @memcpy(out.conn_buf[0..n], s[0..n]);
    out.conn_len = n;
    out.has_name_v4 = true;
}

fn outputDescription(data: ?*anyopaque, _: ?*h.wl_output, desc_ptr: [*c]const u8) callconv(.c) void {
    const out: *TrackedOutput = @ptrCast(@alignCast(data orelse return));
    if (desc_ptr == null) return;
    const s = std.mem.sliceTo(desc_ptr, 0);
    if (s.len == 0) return;
    const n = @min(s.len, out.name_buf.len);
    @memcpy(out.name_buf[0..n], s[0..n]);
    out.name_len = n;
    out.has_desc_v4 = true;
}

fn outputDone(data: ?*anyopaque, _: ?*h.wl_output) callconv(.c) void {
    const out: *TrackedOutput = @ptrCast(@alignCast(data orelse return));
    const was_done = out.initial_done;
    const prev_bounds = out.info.bounds;
    const prev_mode = out.info.current_mode;
    const prev_scale = out.info.content_scale;
    const prev_orient = out.info.orientation;

    const scale_f: f32 = @floatFromInt(@max(1, out.raw_scale));
    const rotated_90 = (out.raw_transform & 1) != 0;
    const cur_w = if (rotated_90) out.info.current_mode.height else out.info.current_mode.width;
    const cur_h = if (rotated_90) out.info.current_mode.width else out.info.current_mode.height;
    const logical_w: u32 = if (out.raw_scale > 1) (cur_w + @as(u32, @intCast(out.raw_scale)) - 1) / @as(u32, @intCast(out.raw_scale)) else cur_w;
    const logical_h: u32 = if (out.raw_scale > 1) (cur_h + @as(u32, @intCast(out.raw_scale)) - 1) / @as(u32, @intCast(out.raw_scale)) else cur_h;

    const bounds: wio.DisplayRect = .{
        .x = out.raw_x,
        .y = out.raw_y,
        .width = logical_w,
        .height = logical_h,
    };

    const nat_w = if (out.raw_phys_w > 0) out.raw_phys_w else out.info.current_mode.width;
    const nat_h = if (out.raw_phys_h > 0) out.raw_phys_h else out.info.current_mode.height;
    const natural_landscape = nat_w >= nat_h;

    // Update name/connector/modes owned buffers.
    if (out.info.name.len > 0) internal.allocator.free(out.info.name);
    if (out.info.connector.len > 0) internal.allocator.free(out.info.connector);
    if (out.info.modes.len > 0) internal.allocator.free(out.info.modes);

    for (out.modes_pending.items) |*m| m.pixel_density = scale_f;
    const dedup_len = wio.display.sortAndDedupModes(out.modes_pending.items);
    const owned_modes = if (dedup_len > 0)
        internal.allocator.dupe(wio.DisplayMode, out.modes_pending.items[0..dedup_len]) catch &.{}
    else
        &.{};
    out.modes_pending.clearRetainingCapacity();

    const name_src = if (out.name_len > 0) out.name_buf[0..out.name_len] else "Wayland Display";
    const conn_src = if (out.conn_len > 0) out.conn_buf[0..out.conn_len] else "";

    out.info.id = out.id;
    out.info.name = internal.allocator.dupe(u8, name_src) catch "";
    out.info.connector = if (conn_src.len > 0) internal.allocator.dupe(u8, conn_src) catch "" else "";
    out.info.bounds = bounds;
    out.info.usable_bounds = bounds;
    out.info.physical_width_mm = out.raw_phys_w;
    out.info.physical_height_mm = out.raw_phys_h;
    out.info.content_scale = scale_f;
    out.info.natural_orientation = if (natural_landscape) .landscape else .portrait;
    out.info.orientation = wio.display.orientationFromWaylandTransform(natural_landscape, out.raw_transform);
    out.info.current_mode.pixel_density = scale_f;
    out.info.desktop_mode.pixel_density = scale_f;
    out.info.modes = owned_modes;
    out.initial_done = true;

    updatePrimaryOutput();

    if (globals.initialized) {
        if (!was_done) {
            broadcastEvent(.{ .display_added = out.id });
        } else {
            if (!prev_bounds.eql(out.info.bounds)) broadcastEvent(.{ .display_changed = .{ .id = out.id, .kind = .bounds } });
            if (!prev_mode.eql(out.info.current_mode)) broadcastEvent(.{ .display_changed = .{ .id = out.id, .kind = .mode } });
            if (@abs(prev_scale - out.info.content_scale) > 0.001) broadcastEvent(.{ .display_changed = .{ .id = out.id, .kind = .scale } });
            if (prev_orient != out.info.orientation) broadcastEvent(.{ .display_changed = .{ .id = out.id, .kind = .orientation } });
        }
    }
}

const registry_listener: h.wl_registry_listener = .{
    .global = registryGlobal,
    .global_remove = registryGlobalRemove,
};

fn registryGlobal(_: ?*anyopaque, registry: ?*h.wl_registry, name: u32, interface_ptr: [*c]const u8, version: u32) callconv(.c) void {
    const interface = std.mem.sliceTo(interface_ptr, 0);
    if (std.mem.eql(u8, interface, "wl_compositor")) {
        globals.compositor_version = @min(version, 6);
        globals.compositor = @ptrCast(h.wl_registry_bind(registry, name, &h.wl_compositor_interface, globals.compositor_version));
    } else if (build_options.framebuffer and std.mem.eql(u8, interface, "wl_shm")) {
        globals.shm = @ptrCast(h.wl_registry_bind(registry, name, &h.wl_shm_interface, @min(version, 1)));
    } else if (std.mem.eql(u8, interface, "wl_seat")) {
        globals.seat_version = @min(version, 9);
        globals.seat = @ptrCast(h.wl_registry_bind(registry, name, &h.wl_seat_interface, globals.seat_version));
        _ = h.wl_seat_add_listener(globals.seat, &seat_listener, null);
    } else if (std.mem.eql(u8, interface, "wl_output")) {
        const ver = @min(version, 4);
        const wl_out: *h.wl_output = @ptrCast(h.wl_registry_bind(registry, name, &h.wl_output_interface, ver) orelse return);
        const tracked = internal.allocator.create(TrackedOutput) catch {
            h.wl_output_destroy(wl_out);
            return;
        };
        tracked.* = .{
            .id = internal.allocDisplayId(),
            .registry_name = name,
            .wl_output = wl_out,
            .version = ver,
        };
        globals.outputs.append(internal.allocator, tracked) catch {
            tracked.destroy();
            return;
        };
        _ = h.wl_output_add_listener(wl_out, &output_listener, tracked);
    } else if (std.mem.eql(u8, interface, "wp_viewporter")) {
        globals.viewporter = @ptrCast(h.wl_registry_bind(registry, name, &h.wp_viewporter_interface, @min(version, 1)));
    } else if (std.mem.eql(u8, interface, "wp_fractional_scale_manager_v1")) {
        globals.fractional_scale_manager = @ptrCast(h.wl_registry_bind(registry, name, &h.wp_fractional_scale_manager_v1_interface, @min(version, 1)));
    } else if (std.mem.eql(u8, interface, "zwp_text_input_manager_v3")) {
        globals.text_input_manager = @ptrCast(h.wl_registry_bind(registry, name, &h.zwp_text_input_manager_v3_interface, @min(version, 1)));
    } else if (std.mem.eql(u8, interface, "wp_cursor_shape_manager_v1")) {
        globals.cursor_shape_manager = @ptrCast(h.wl_registry_bind(registry, name, &h.wp_cursor_shape_manager_v1_interface, @min(version, 1)));
    } else if (std.mem.eql(u8, interface, "zwp_pointer_constraints_v1")) {
        globals.pointer_constraints = @ptrCast(h.wl_registry_bind(registry, name, &h.zwp_pointer_constraints_v1_interface, @min(version, 1)));
    } else if (std.mem.eql(u8, interface, "zwp_relative_pointer_manager_v1")) {
        globals.relative_pointer_manager = @ptrCast(h.wl_registry_bind(registry, name, &h.zwp_relative_pointer_manager_v1_interface, @min(version, 1)));
    } else if (std.mem.eql(u8, interface, "zwp_pointer_gestures_v1")) {
        globals.pointer_gestures = @ptrCast(h.wl_registry_bind(registry, name, &h.zwp_pointer_gestures_v1_interface, @min(version, 3)));
    } else if (std.mem.eql(u8, interface, "wl_data_device_manager")) {
        globals.data_device_manager_version = @min(version, 3);
        globals.data_device_manager = @ptrCast(h.wl_registry_bind(registry, name, &h.wl_data_device_manager_interface, globals.data_device_manager_version));
    } else if (std.mem.eql(u8, interface, "zwp_primary_selection_device_manager_v1")) {
        globals.primary_selection_manager = @ptrCast(h.wl_registry_bind(registry, name, &h.zwp_primary_selection_device_manager_v1_interface, @min(version, 1)));
    } else if (std.mem.eql(u8, interface, "zwp_tablet_manager_v2")) {
        globals.tablet_manager = @ptrCast(h.wl_registry_bind(registry, name, &h.zwp_tablet_manager_v2_interface, @min(version, 1)));
    } else if (std.mem.eql(u8, interface, "xdg_activation_v1")) {
        globals.activation = @ptrCast(h.wl_registry_bind(registry, name, &h.xdg_activation_v1_interface, @min(version, 1)));
    }
}

fn registryGlobalRemove(_: ?*anyopaque, _: ?*h.wl_registry, name: u32) callconv(.c) void {
    for (globals.outputs.items, 0..) |out, i| {
        if (out.registry_name == name) {
            const removed_id = out.id;
            // Remove output from all open windows first (SDL3 pattern: wl_surface.leave is not guaranteed).
            var witer = globals.windows.keyIterator();
            while (witer.next()) |win| {
                const w = win.*;
                for (w.outputs.items, 0..) |oid, oi| {
                    if (oid == removed_id) {
                        _ = w.outputs.orderedRemove(oi);
                        updateWindowOutputState(w);
                        break;
                    }
                }
            }
            _ = globals.outputs.orderedRemove(i);
            out.destroy();
            updatePrimaryOutput();
            if (globals.initialized) broadcastEvent(.{ .display_removed = removed_id });
            return;
        }
    }
}

const seat_listener: h.wl_seat_listener = .{
    .capabilities = seatCapabilities,
    .name = seatName,
};

fn seatCapabilities(_: ?*anyopaque, seat: ?*h.wl_seat, capabilities: h.wl_seat_capability) callconv(.c) void {
    if (globals.touch) |_| {
        h.wl_touch_destroy(globals.touch);
        globals.touch = null;
        globals.touch_ids = .empty;
        globals.touch_info.clearRetainingCapacity();
    }
    if (globals.gesture_pinch) |_| {
        h.zwp_pointer_gesture_pinch_v1_destroy(globals.gesture_pinch);
        globals.gesture_pinch = null;
    }
    if (globals.relative_pointer) |_| {
        h.zwp_relative_pointer_v1_destroy(globals.relative_pointer);
        globals.relative_pointer = null;
    }
    if (globals.cursor_shape_device) |_| {
        h.wp_cursor_shape_device_v1_destroy(globals.cursor_shape_device);
        globals.cursor_shape_device = null;
    }
    if (globals.pointer) |_| {
        h.wl_pointer_release(globals.pointer);
        globals.pointer = null;
    }
    if (globals.keyboard) |_| {
        h.wl_keyboard_release(globals.keyboard);
        globals.keyboard = null;
    }

    if (capabilities & h.WL_SEAT_CAPABILITY_KEYBOARD != 0) {
        globals.keyboard = h.wl_seat_get_keyboard(seat);
        _ = h.wl_keyboard_add_listener(globals.keyboard, &keyboard_listener, null);
    }
    if (capabilities & h.WL_SEAT_CAPABILITY_POINTER != 0) {
        globals.pointer = h.wl_seat_get_pointer(seat);
        _ = h.wl_pointer_add_listener(globals.pointer, &pointer_listener, null);
        if (globals.cursor_shape_manager) |_| {
            globals.cursor_shape_device = h.wp_cursor_shape_manager_v1_get_pointer(globals.cursor_shape_manager, globals.pointer);
        }
        if (globals.relative_pointer_manager) |_| {
            globals.relative_pointer = h.zwp_relative_pointer_manager_v1_get_relative_pointer(globals.relative_pointer_manager, globals.pointer);
            _ = h.zwp_relative_pointer_v1_add_listener(globals.relative_pointer, &relative_pointer_listener, null);
        }
        if (globals.pointer_gestures) |_| {
            globals.gesture_pinch = h.zwp_pointer_gestures_v1_get_pinch_gesture(globals.pointer_gestures, globals.pointer);
            _ = h.zwp_pointer_gesture_pinch_v1_add_listener(globals.gesture_pinch, &gesture_pinch_listener, null);
        }
    }
    if (capabilities & h.WL_SEAT_CAPABILITY_TOUCH != 0) {
        globals.touch = h.wl_seat_get_touch(seat);
        _ = h.wl_touch_add_listener(globals.touch, &touch_listener, null);
    }
}

fn seatName(_: ?*anyopaque, _: ?*h.wl_seat, _: [*c]const u8) callconv(.c) void {}

const keyboard_listener: h.wl_keyboard_listener = .{
    .keymap = keyboardKeymap,
    .enter = keyboardEnter,
    .leave = keyboardLeave,
    .key = keyboardKey,
    .modifiers = keyboardModifiers,
    .repeat_info = keyboardRepeatInfo,
};

fn keyboardKeymap(_: ?*anyopaque, _: ?*h.wl_keyboard, _: h.wl_keyboard_keymap_format, fd: i32, size: u32) callconv(.c) void {
    defer _ = std.c.close(fd);
    c.xkb_keymap_unref(globals.keymap);
    c.xkb_state_unref(globals.xkb_state);
    c.xkb_state_unref(globals.xkb_empty_state);

    const string = std.c.mmap(null, size, .{ .READ = true }, .{ .TYPE = .PRIVATE }, fd, 0);
    defer _ = std.c.munmap(@alignCast(string), size);

    globals.keymap = c.xkb_keymap_new_from_string(globals.xkb, @ptrCast(string), h.XKB_KEYMAP_FORMAT_TEXT_V1, h.XKB_KEYMAP_COMPILE_NO_FLAGS);
    globals.xkb_empty_state = c.xkb_state_new(globals.keymap);
    globals.xkb_state = c.xkb_state_new(globals.keymap);
}

fn updateWaylandLrMod(key: wio.Key, down: bool) void {
    switch (key) {
        .left_control => globals.lr_mods.left_control = down,
        .right_control => globals.lr_mods.right_control = down,
        .left_shift => globals.lr_mods.left_shift = down,
        .right_shift => globals.lr_mods.right_shift = down,
        .left_alt => globals.lr_mods.left_alt = down,
        .right_alt => globals.lr_mods.right_alt = down,
        .left_gui => globals.lr_mods.left_gui = down,
        .right_gui => globals.lr_mods.right_gui = down,
        else => {},
    }
}

fn keyboardEnter(_: ?*anyopaque, _: ?*h.wl_keyboard, _: u32, surface: ?*h.wl_surface, _: ?*h.wl_array) callconv(.c) void {
    globals.keyboard_focus = getWindow(surface);
    if (globals.keyboard_focus) |window| {
        window.focused = true;
        internal.sendEvent(window.event_fn_data, .focused);
    }
}

fn keyboardLeave(_: ?*anyopaque, _: ?*h.wl_keyboard, _: u32, surface: ?*h.wl_surface) callconv(.c) void {
    if (globals.keyboard_focus) |window| {
        if (window.surface == surface) {
            window.focused = false;
            globals.keyboard_focus = null;
            globals.repeat_key = 0;
            globals.lr_mods = .{};
            globals.modifiers = .{};
            internal.sendEvent(window.event_fn_data, .unfocused);
            internal.sendEvent(window.event_fn_data, .{ .modifiers = .{} });
        }
    }
    if (globals.compose_state) |_| c.xkb_compose_state_reset(globals.compose_state);
}

fn keyboardKey(_: ?*anyopaque, _: ?*h.wl_keyboard, serial: u32, _: u32, key: u32, state: h.wl_keyboard_key_state) callconv(.c) void {
    setInputSerial(serial);
    if (globals.keyboard_focus) |window| {
        if (state == h.WL_KEYBOARD_KEY_STATE_PRESSED) {
            if (convertKey(key)) |physical| updateWaylandLrMod(physical, true);
            window.pushKeyEvent(key, .key_press);
            if (globals.repeat_period > 0) {
                globals.repeat_key = key;
                globals.repeat_timestamp = std.Io.Clock.awake.now(internal.io).toMilliseconds() + globals.repeat_delay;
            }
        } else {
            if (convertKey(key)) |physical| {
                updateWaylandLrMod(physical, false);
                const logical = convertSym(c.xkb_state_key_get_one_sym(globals.xkb_empty_state, key + 8)) orelse physical;
                internal.sendEvent(window.event_fn_data, .{ .key_release = .{ .physical = physical, .logical = logical } });
            }
            if (key == globals.repeat_key) {
                globals.repeat_key = 0;
            }
        }
    }
}

fn keyboardModifiers(_: ?*anyopaque, _: ?*h.wl_keyboard, _: u32, mods_depressed: u32, mods_latched: u32, mods_locked: u32, group: u32) callconv(.c) void {
    _ = c.xkb_state_update_mask(globals.xkb_state, mods_depressed, mods_latched, mods_locked, 0, 0, group);
    if (globals.keyboard_focus) |window| {
        const mods = mods_depressed | mods_latched | mods_locked;
        var next = globals.lr_mods;
        if (globals.xkb_state != null) {
            const eff = h.XKB_STATE_MODS_EFFECTIVE;
            next.control = c.xkb_state_mod_name_is_active(globals.xkb_state, "Control", eff) > 0;
            next.shift = c.xkb_state_mod_name_is_active(globals.xkb_state, "Shift", eff) > 0;
            next.alt = c.xkb_state_mod_name_is_active(globals.xkb_state, "Mod1", eff) > 0;
            next.gui = c.xkb_state_mod_name_is_active(globals.xkb_state, "Mod4", eff) > 0;
            next.caps_lock = c.xkb_state_mod_name_is_active(globals.xkb_state, "Lock", eff) > 0;
            next.num_lock = c.xkb_state_mod_name_is_active(globals.xkb_state, "Mod2", eff) > 0;
            next.alt_gr = c.xkb_state_mod_name_is_active(globals.xkb_state, "Mod5", eff) > 0;
        } else {
            next.control = (mods & (1 << 2) != 0);
            next.shift = (mods & (1 << 0) != 0);
            next.alt = (mods & (1 << 3) != 0);
            next.gui = (mods & (1 << 6) != 0);
            next.caps_lock = (mods_locked & (1 << 1) != 0);
            next.num_lock = (mods_locked & (1 << 4) != 0);
            next.alt_gr = (mods & (1 << 7) != 0);
        }
        if (!next.control) {
            next.left_control = false;
            next.right_control = false;
        }
        if (!next.shift) {
            next.left_shift = false;
            next.right_shift = false;
        }
        if (!next.alt) {
            next.left_alt = false;
            next.right_alt = false;
        }
        if (!next.gui) {
            next.left_gui = false;
            next.right_gui = false;
        }
        globals.modifiers = next;
        internal.sendEvent(window.event_fn_data, .{ .modifiers = globals.modifiers });
    }
}

fn keyboardRepeatInfo(_: ?*anyopaque, _: ?*h.wl_keyboard, rate: i32, delay: i32) callconv(.c) void {
    if (rate > 0) {
        globals.repeat_period = @divTrunc(1000, rate);
        globals.repeat_delay = delay;
    } else {
        globals.repeat_period = 0;
        globals.repeat_key = 0;
    }
}

const pointer_listener: h.wl_pointer_listener = .{
    .enter = pointerEnter,
    .leave = pointerLeave,
    .motion = pointerMotion,
    .button = pointerButton,
    .axis = pointerAxis,
    .frame = pointerFrame,
    .axis_source = pointerAxisSource,
    .axis_stop = pointerAxisStop,
    .axis_discrete = pointerAxisDiscrete,
    .axis_value120 = pointerAxisValue120,
    .axis_relative_direction = pointerAxisRelativeDirection,
};

fn pointerEnter(_: ?*anyopaque, _: ?*h.wl_pointer, serial: u32, surface: ?*h.wl_surface, surface_x: h.wl_fixed_t, surface_y: h.wl_fixed_t) callconv(.c) void {
    globals.pointer_enter_serial = serial;
    globals.pointer_focus = getWindow(surface);
    if (globals.pointer_focus) |window| {
        window.applyCursor();
        const fx = fixedToFloat(surface_x);
        const fy = fixedToFloat(surface_y);
        if (std.math.cast(i16, surface_x >> 8)) |ix| {
            if (std.math.cast(i16, surface_y >> 8)) |iy| {
                internal.sendEvent(window.event_fn_data, .{ .mouse = .{ .x = ix, .y = iy } });
            }
        }
        internal.sendEvent(window.event_fn_data, .{ .mouse_precise = .{ .x = fx, .y = fy } });
    }
}

fn pointerLeave(_: ?*anyopaque, _: ?*h.wl_pointer, _: u32, _: ?*h.wl_surface) callconv(.c) void {
    if (globals.pointer_focus) |window| {
        internal.sendEvent(window.event_fn_data, .mouse_leave);
    }
    globals.pointer_focus = null;
    globals.pointer_frame.reset();
}

fn pointerMotion(_: ?*anyopaque, _: ?*h.wl_pointer, _: u32, surface_x: h.wl_fixed_t, surface_y: h.wl_fixed_t) callconv(.c) void {
    if (globals.pointer_focus) |window| {
        const fx = fixedToFloat(surface_x);
        const fy = fixedToFloat(surface_y);
        if (std.math.cast(i16, surface_x >> 8)) |ix| {
            if (std.math.cast(i16, surface_y >> 8)) |iy| {
                internal.sendEvent(window.event_fn_data, .{ .mouse = .{ .x = ix, .y = iy } });
            }
        }
        internal.sendEvent(window.event_fn_data, .{ .mouse_precise = .{ .x = fx, .y = fy } });
    }
}

fn pointerButton(_: ?*anyopaque, _: ?*h.wl_pointer, serial: u32, _: u32, button: u32, state: h.wl_pointer_button_state) callconv(.c) void {
    setInputSerial(serial);
    if (globals.pointer_focus) |window| {
        const wio_button: wio.MouseButton = switch (button) {
            0x110 => .left,
            0x111 => .right,
            0x112 => .middle,
            0x113 => .back,
            0x114 => .forward,
            else => return,
        };
        internal.sendEvent(window.event_fn_data, if (state == h.WL_POINTER_BUTTON_STATE_PRESSED) .{ .mouse_press = wio_button } else .{ .mouse_release = wio_button });
    }
}

fn pointerAxis(_: ?*anyopaque, _: ?*h.wl_pointer, _: u32, axis: h.wl_pointer_axis, value: h.wl_fixed_t) callconv(.c) void {
    if (globals.pointer_focus) |window| {
        const float = fixedToFloat(value);
        if (globals.seat_version < 5) {
            // Pre-v5 seats have no wl_pointer.frame; emit directly scaled by SDL3 unit (10.0).
            const scaled = float / 10.0;
            switch (axis) {
                h.WL_POINTER_AXIS_VERTICAL_SCROLL => internal.sendEvent(window.event_fn_data, .{ .scroll_vertical = scaled }),
                h.WL_POINTER_AXIS_HORIZONTAL_SCROLL => internal.sendEvent(window.event_fn_data, .{ .scroll_horizontal = scaled }),
                else => {},
            }
            return;
        }
        switch (axis) {
            h.WL_POINTER_AXIS_VERTICAL_SCROLL => {
                globals.pointer_frame.cont_v += float / 10.0;
                globals.pointer_frame.has_cont_v = true;
            },
            h.WL_POINTER_AXIS_HORIZONTAL_SCROLL => {
                globals.pointer_frame.cont_h += float / 10.0;
                globals.pointer_frame.has_cont_h = true;
            },
            else => {},
        }
    }
}

fn pointerAxisSource(_: ?*anyopaque, _: ?*h.wl_pointer, axis_source: u32) callconv(.c) void {
    const src: wio.ScrollSource = switch (axis_source) {
        h.WL_POINTER_AXIS_SOURCE_WHEEL => .wheel,
        h.WL_POINTER_AXIS_SOURCE_FINGER => .finger,
        h.WL_POINTER_AXIS_SOURCE_CONTINUOUS => .continuous,
        h.WL_POINTER_AXIS_SOURCE_WHEEL_TILT => .wheel_tilt,
        else => .unknown,
    };
    if (globals.pointer_frame.source != src) {
        globals.pointer_frame.source = src;
        globals.pointer_frame.meta_dirty = true;
    }
}

fn pointerAxisStop(_: ?*anyopaque, _: ?*h.wl_pointer, _: u32, _: u32) callconv(.c) void {}

fn pointerAxisDiscrete(_: ?*anyopaque, _: ?*h.wl_pointer, axis: u32, discrete: i32) callconv(.c) void {
    switch (axis) {
        h.WL_POINTER_AXIS_VERTICAL_SCROLL => {
            globals.pointer_frame.disc_v += discrete;
            globals.pointer_frame.has_disc_v = true;
        },
        h.WL_POINTER_AXIS_HORIZONTAL_SCROLL => {
            globals.pointer_frame.disc_h += discrete;
            globals.pointer_frame.has_disc_h = true;
        },
        else => {},
    }
}

fn pointerAxisValue120(_: ?*anyopaque, _: ?*h.wl_pointer, axis: u32, value120: i32) callconv(.c) void {
    switch (axis) {
        h.WL_POINTER_AXIS_VERTICAL_SCROLL => {
            globals.pointer_frame.v120_v += value120;
            globals.pointer_frame.has_v120_v = true;
        },
        h.WL_POINTER_AXIS_HORIZONTAL_SCROLL => {
            globals.pointer_frame.v120_h += value120;
            globals.pointer_frame.has_v120_h = true;
        },
        else => {},
    }
}

fn pointerAxisRelativeDirection(_: ?*anyopaque, _: ?*h.wl_pointer, _: u32, direction: u32) callconv(.c) void {
    const inv = (direction == h.WL_POINTER_AXIS_RELATIVE_DIRECTION_INVERTED);
    if (globals.pointer_frame.inverted != inv) {
        globals.pointer_frame.inverted = inv;
        globals.pointer_frame.meta_dirty = true;
    }
}

fn pointerFrame(_: ?*anyopaque, _: ?*h.wl_pointer) callconv(.c) void {
    defer globals.pointer_frame.reset();
    const window = globals.pointer_focus orelse return;
    const pf = &globals.pointer_frame;

    if (pf.meta_dirty) {
        internal.sendEvent(window.event_fn_data, .{ .scroll_meta = .{
            .inverted = pf.inverted,
            .source = pf.source,
        } });
    }

    // SDL3 wheel priority: axis_value120 / 120 > axis_discrete > continuous / 10.
    const dy: f32 = if (pf.has_v120_v)
        @as(f32, @floatFromInt(pf.v120_v)) / 120.0
    else if (pf.has_disc_v)
        @floatFromInt(pf.disc_v)
    else if (pf.has_cont_v)
        pf.cont_v
    else
        0;

    const dx: f32 = if (pf.has_v120_h)
        @as(f32, @floatFromInt(pf.v120_h)) / 120.0
    else if (pf.has_disc_h)
        @floatFromInt(pf.disc_h)
    else if (pf.has_cont_h)
        pf.cont_h
    else
        0;

    if (dy != 0) internal.sendEvent(window.event_fn_data, .{ .scroll_vertical = dy });
    if (dx != 0) internal.sendEvent(window.event_fn_data, .{ .scroll_horizontal = dx });
}

const tablet_seat_listener: h.zwp_tablet_seat_v2_listener = .{
    .tablet_added = tabletSeatTabletAdded,
    .tool_added = tabletSeatToolAdded,
    .pad_added = tabletSeatPadAdded,
};

fn tabletSeatTabletAdded(_: ?*anyopaque, _: ?*h.zwp_tablet_seat_v2, _: ?*h.zwp_tablet_v2) callconv(.c) void {}
fn tabletSeatPadAdded(_: ?*anyopaque, _: ?*h.zwp_tablet_seat_v2, _: ?*h.zwp_tablet_pad_v2) callconv(.c) void {}

fn tabletSeatToolAdded(_: ?*anyopaque, _: ?*h.zwp_tablet_seat_v2, wl_tool: ?*h.zwp_tablet_tool_v2) callconv(.c) void {
    const tool_ptr = wl_tool orelse return;
    const pen = internal.allocator.create(TrackedPenTool) catch return;
    const id = globals.next_pen_id;
    globals.next_pen_id +%= 1;
    if (globals.next_pen_id == 0) globals.next_pen_id = 1;
    pen.* = .{ .pen_id = id, .wl_tool = tool_ptr };
    globals.pen_tools.append(internal.allocator, pen) catch {
        internal.allocator.destroy(pen);
        return;
    };
    _ = h.zwp_tablet_tool_v2_add_listener(tool_ptr, &tablet_tool_listener, pen);
}

const tablet_tool_listener: h.zwp_tablet_tool_v2_listener = .{
    .type = tabletToolType,
    .hardware_serial = tabletToolHardwareSerial,
    .hardware_id_wacom = tabletToolHardwareIdWacom,
    .capability = tabletToolCapability,
    .done = tabletToolDone,
    .removed = tabletToolRemoved,
    .proximity_in = tabletToolProximityIn,
    .proximity_out = tabletToolProximityOut,
    .down = tabletToolDown,
    .up = tabletToolUp,
    .motion = tabletToolMotion,
    .pressure = tabletToolPressure,
    .distance = tabletToolDistance,
    .tilt = tabletToolTilt,
    .rotation = tabletToolRotation,
    .slider = tabletToolSlider,
    .wheel = tabletToolWheel,
    .button = tabletToolButton,
    .frame = tabletToolFrame,
};

fn tabletToolType(data: ?*anyopaque, _: ?*h.zwp_tablet_tool_v2, tool_type: u32) callconv(.c) void {
    const pen: *TrackedPenTool = @ptrCast(@alignCast(data orelse return));
    pen.tool = switch (tool_type) {
        h.ZWP_TABLET_TOOL_V2_TYPE_PEN => .pen,
        h.ZWP_TABLET_TOOL_V2_TYPE_ERASER => .eraser,
        h.ZWP_TABLET_TOOL_V2_TYPE_BRUSH => .brush,
        h.ZWP_TABLET_TOOL_V2_TYPE_PENCIL => .pencil,
        h.ZWP_TABLET_TOOL_V2_TYPE_AIRBRUSH => .airbrush,
        else => .unknown,
    };
    pen.eraser = (pen.tool == .eraser);
}

fn tabletToolHardwareSerial(_: ?*anyopaque, _: ?*h.zwp_tablet_tool_v2, _: u32, _: u32) callconv(.c) void {}
fn tabletToolHardwareIdWacom(_: ?*anyopaque, _: ?*h.zwp_tablet_tool_v2, _: u32, _: u32) callconv(.c) void {}
fn tabletToolCapability(_: ?*anyopaque, _: ?*h.zwp_tablet_tool_v2, _: u32) callconv(.c) void {}
fn tabletToolDone(_: ?*anyopaque, _: ?*h.zwp_tablet_tool_v2) callconv(.c) void {}

fn tabletToolRemoved(data: ?*anyopaque, _: ?*h.zwp_tablet_tool_v2) callconv(.c) void {
    const pen: *TrackedPenTool = @ptrCast(@alignCast(data orelse return));
    for (globals.pen_tools.items, 0..) |it, i| {
        if (it == pen) {
            _ = globals.pen_tools.orderedRemove(i);
            break;
        }
    }
    h.zwp_tablet_tool_v2_destroy(pen.wl_tool);
    internal.allocator.destroy(pen);
}

fn tabletToolProximityIn(data: ?*anyopaque, _: ?*h.zwp_tablet_tool_v2, serial: u32, _: ?*h.zwp_tablet_v2, surface: ?*h.wl_surface) callconv(.c) void {
    setInputSerial(serial);
    const pen: *TrackedPenTool = @ptrCast(@alignCast(data orelse return));
    pen.focus = getWindow(surface);
    pen.pending_prox_in = true;
}

fn tabletToolProximityOut(data: ?*anyopaque, _: ?*h.zwp_tablet_tool_v2) callconv(.c) void {
    const pen: *TrackedPenTool = @ptrCast(@alignCast(data orelse return));
    pen.pending_prox_out = true;
}

fn tabletToolDown(data: ?*anyopaque, _: ?*h.zwp_tablet_tool_v2, serial: u32) callconv(.c) void {
    setInputSerial(serial);
    const pen: *TrackedPenTool = @ptrCast(@alignCast(data orelse return));
    pen.pending_down = true;
}

fn tabletToolUp(data: ?*anyopaque, _: ?*h.zwp_tablet_tool_v2) callconv(.c) void {
    const pen: *TrackedPenTool = @ptrCast(@alignCast(data orelse return));
    pen.pending_up = true;
}

fn tabletToolMotion(data: ?*anyopaque, _: ?*h.zwp_tablet_tool_v2, x: h.wl_fixed_t, y: h.wl_fixed_t) callconv(.c) void {
    const pen: *TrackedPenTool = @ptrCast(@alignCast(data orelse return));
    pen.x = fixedToFloat(x);
    pen.y = fixedToFloat(y);
    pen.pending_motion = true;
}

fn tabletToolPressure(data: ?*anyopaque, _: ?*h.zwp_tablet_tool_v2, pressure: u32) callconv(.c) void {
    const pen: *TrackedPenTool = @ptrCast(@alignCast(data orelse return));
    pen.pressure = @as(f32, @floatFromInt(pressure)) / 65535.0;
    if (pressure > 0) pen.distance = 0;
    pen.pending_motion = true;
}

fn tabletToolDistance(data: ?*anyopaque, _: ?*h.zwp_tablet_tool_v2, distance: u32) callconv(.c) void {
    const pen: *TrackedPenTool = @ptrCast(@alignCast(data orelse return));
    pen.distance = @as(f32, @floatFromInt(distance)) / 65535.0;
    if (distance > 0) pen.pressure = 0;
    pen.pending_motion = true;
}

fn tabletToolTilt(data: ?*anyopaque, _: ?*h.zwp_tablet_tool_v2, tilt_x: h.wl_fixed_t, tilt_y: h.wl_fixed_t) callconv(.c) void {
    const pen: *TrackedPenTool = @ptrCast(@alignCast(data orelse return));
    pen.tilt_x = std.math.clamp(fixedToFloat(tilt_x), -90.0, 90.0);
    pen.tilt_y = std.math.clamp(fixedToFloat(tilt_y), -90.0, 90.0);
    pen.pending_motion = true;
}

fn tabletToolRotation(data: ?*anyopaque, _: ?*h.zwp_tablet_tool_v2, degrees: h.wl_fixed_t) callconv(.c) void {
    const pen: *TrackedPenTool = @ptrCast(@alignCast(data orelse return));
    var rot = fixedToFloat(degrees);
    if (rot >= 180.0) rot -= 360.0;
    pen.rotation = rot;
    pen.pending_motion = true;
}

fn tabletToolSlider(data: ?*anyopaque, _: ?*h.zwp_tablet_tool_v2, position: i32) callconv(.c) void {
    const pen: *TrackedPenTool = @ptrCast(@alignCast(data orelse return));
    pen.slider = std.math.clamp((@as(f32, @floatFromInt(position)) + 65535.0) / 131070.0, 0.0, 1.0);
    pen.pending_motion = true;
}

fn tabletToolWheel(_: ?*anyopaque, _: ?*h.zwp_tablet_tool_v2, _: h.wl_fixed_t, _: i32) callconv(.c) void {}

fn tabletToolButton(data: ?*anyopaque, _: ?*h.zwp_tablet_tool_v2, serial: u32, button: u32, state: u32) callconv(.c) void {
    setInputSerial(serial);
    const pen: *TrackedPenTool = @ptrCast(@alignCast(data orelse return));
    // Linux BTN_STYLUS = 0x14b, BTN_STYLUS2 = 0x14c, BTN_STYLUS3 = 0x149.
    const idx: u8 = switch (button) {
        0x14b => 1,
        0x14c => 2,
        0x149 => 3,
        else => return,
    };
    if (pen.pending_btn_count < pen.pending_btns.len) {
        pen.pending_btns[pen.pending_btn_count] = .{ .btn = idx, .down = (state == h.ZWP_TABLET_TOOL_V2_BUTTON_STATE_PRESSED) };
        pen.pending_btn_count += 1;
    }
}

fn tabletToolFrame(data: ?*anyopaque, _: ?*h.zwp_tablet_tool_v2, _: u32) callconv(.c) void {
    const pen: *TrackedPenTool = @ptrCast(@alignCast(data orelse return));
    defer pen.clearPending();
    const window = pen.focus orelse return;

    if (pen.pending_prox_in) {
        pen.in_proximity = true;
        internal.sendEvent(window.event_fn_data, .{ .pen = pen.makeEvent(.proximity_in, 0) });
    }
    // SDL3 stroke invariant: emit motion BEFORE down so strokes never connect across lifts!
    if (pen.pending_motion and pen.pending_down) {
        internal.sendEvent(window.event_fn_data, .{ .pen = pen.makeEvent(.motion, 0) });
        pen.pending_motion = false;
    }
    if (pen.pending_down) {
        pen.tip_down = true;
        internal.sendEvent(window.event_fn_data, .{ .pen = pen.makeEvent(.down, 0) });
    }
    for (pen.pending_btns[0..pen.pending_btn_count]) |b| {
        const bit: u8 = @as(u8, 1) << @intCast(b.btn - 1);
        if (b.down) pen.held_buttons |= bit else pen.held_buttons &= ~bit;
        internal.sendEvent(window.event_fn_data, .{ .pen = pen.makeEvent(if (b.down) .button_down else .button_up, b.btn) });
    }
    if (pen.pending_up) {
        pen.tip_down = false;
        pen.pressure = 0;
        internal.sendEvent(window.event_fn_data, .{ .pen = pen.makeEvent(.up, 0) });
    }
    if (pen.pending_motion) {
        internal.sendEvent(window.event_fn_data, .{ .pen = pen.makeEvent(.motion, 0) });
    }
    if (pen.pending_prox_out) {
        // SDL3 invariant: release any still-held barrel buttons before proximity_out.
        var b: u8 = 1;
        while (b <= 5) : (b += 1) {
            const bit: u8 = @as(u8, 1) << @intCast(b - 1);
            if ((pen.held_buttons & bit) != 0) {
                pen.held_buttons &= ~bit;
                internal.sendEvent(window.event_fn_data, .{ .pen = pen.makeEvent(.button_up, b) });
            }
        }
        pen.tip_down = false;
        pen.in_proximity = false;
        internal.sendEvent(window.event_fn_data, .{ .pen = pen.makeEvent(.proximity_out, 0) });
        pen.focus = null;
    }
}

const relative_pointer_listener: h.zwp_relative_pointer_v1_listener = .{
    .relative_motion = relativePointerMotion,
};

fn relativePointerMotion(_: ?*anyopaque, _: ?*h.zwp_relative_pointer_v1, _: u32, _: u32, dx: h.wl_fixed_t, dy: h.wl_fixed_t, dx_unaccel: h.wl_fixed_t, dy_unaccel: h.wl_fixed_t) callconv(.c) void {
    if (globals.pointer_focus) |window| {
        if (window.relative_mouse) |options| {
            internal.sendEvent(window.event_fn_data, .{
                .mouse_relative = .{
                    .x = std.math.cast(i16, (if (options.unaccelerated) dx_unaccel else dx) >> 8) orelse return,
                    .y = std.math.cast(i16, (if (options.unaccelerated) dy_unaccel else dy) >> 8) orelse return,
                },
            });
        }
    }
}

const gesture_pinch_listener: h.zwp_pointer_gesture_pinch_v1_listener = .{
    .begin = gesturePinchBegin,
    .update = gesturePinchUpdate,
    .end = gesturePinchEnd,
};

fn gesturePinchBegin(_: ?*anyopaque, _: ?*h.zwp_pointer_gesture_pinch_v1, _: u32, _: u32, surface: ?*h.wl_surface, fingers: u32) callconv(.c) void {
    if (fingers == 2) {
        if (getWindow(surface)) |window| {
            globals.gesture_focus = window;
        }
    }
}

fn gesturePinchUpdate(_: ?*anyopaque, _: ?*h.zwp_pointer_gesture_pinch_v1, _: u32, dx: h.wl_fixed_t, dy: h.wl_fixed_t, scale: h.wl_fixed_t, rotation: h.wl_fixed_t) callconv(.c) void {
    if (globals.gesture_focus) |window| {
        if (dx != 0) {
            internal.sendEvent(window.event_fn_data, .{ .scroll_horizontal = -fixedToFloat(dx) });
        }
        if (dy != 0) {
            internal.sendEvent(window.event_fn_data, .{ .scroll_vertical = -fixedToFloat(dy) });
        }
        if (scale != 0) {
            internal.sendEvent(window.event_fn_data, .{ .gesture_zoom = fixedToFloat(scale) });
        }
        if (rotation != 0) {
            internal.sendEvent(window.event_fn_data, .{ .gesture_rotate = fixedToFloat(rotation) });
        }
    }
}

fn gesturePinchEnd(_: ?*anyopaque, _: ?*h.zwp_pointer_gesture_pinch_v1, _: u32, _: u32, cancelled: i32) callconv(.c) void {
    if (globals.gesture_focus) |window| {
        if (cancelled == 1) {
            internal.sendEvent(window.event_fn_data, .gesture_ignore);
        } else {
            internal.sendEvent(window.event_fn_data, .gesture_commit);
        }
    }
}

const touch_listener: h.wl_touch_listener = .{
    .down = touchDown,
    .up = touchUp,
    .motion = touchMotion,
    .frame = touchFrame,
    .cancel = touchCancel,
};

fn touchDown(_: ?*anyopaque, _: ?*h.wl_touch, serial: u32, _: u32, surface: ?*h.wl_surface, id: i32, x: h.wl_fixed_t, y: h.wl_fixed_t) callconv(.c) void {
    setInputSerial(serial);
    if (getWindow(surface)) |window| {
        var iter = globals.touch_ids.iterator(.{ .kind = .unset });
        const public_id: u8 = @intCast(iter.next() orelse return);
        globals.touch_info.put(internal.allocator, id, .{ .public_id = public_id, .window = window }) catch return;
        globals.touch_ids.set(public_id);
        internal.sendEvent(window.event_fn_data, .{
            .touch = .{
                .id = public_id,
                .x = std.math.cast(i16, x >> 8) orelse return,
                .y = std.math.cast(i16, y >> 8) orelse return,
            },
        });
    }
}

fn touchUp(_: ?*anyopaque, _: ?*h.wl_touch, serial: u32, _: u32, id: i32) callconv(.c) void {
    setInputSerial(serial);
    if (globals.touch_info.get(id)) |info| {
        internal.sendEvent(info.window.event_fn_data, .{ .touch_end = .{ .id = info.public_id, .ignore = false } });
        globals.touch_ids.unset(info.public_id);
    }
}

fn touchMotion(_: ?*anyopaque, _: ?*h.wl_touch, _: u32, id: i32, x: h.wl_fixed_t, y: h.wl_fixed_t) callconv(.c) void {
    if (globals.touch_info.get(id)) |info| {
        internal.sendEvent(info.window.event_fn_data, .{
            .touch = .{
                .id = info.public_id,
                .x = std.math.cast(i16, x >> 8) orelse return,
                .y = std.math.cast(i16, y >> 8) orelse return,
            },
        });
    }
}

fn touchFrame(_: ?*anyopaque, _: ?*h.wl_touch) callconv(.c) void {}

fn touchCancel(_: ?*anyopaque, _: ?*h.wl_touch) callconv(.c) void {
    var iter = globals.touch_info.valueIterator();
    while (iter.next()) |info| {
        internal.sendEvent(info.window.event_fn_data, .{ .touch_end = .{ .id = info.public_id, .ignore = true } });
    }
    globals.touch_ids = .empty;
    globals.touch_info.clearRetainingCapacity();
}

const fractional_scale_listener: h.wp_fractional_scale_v1_listener = .{
    .preferred_scale = fractionalScalePreferredScale,
};

fn fractionalScalePreferredScale(data: ?*anyopaque, _: ?*h.wp_fractional_scale_v1, scale: u32) callconv(.c) void {
    const self: *Window = @ptrCast(@alignCast(data orelse return));
    self.scale = @floatFromInt(scale);
    self.scale /= 120;
    internal.sendEvent(self.event_fn_data, .{ .scale = self.scale });
}

const text_input_listener: h.zwp_text_input_v3_listener = .{
    .enter = textInputEnter,
    .leave = textInputLeave,
    .preedit_string = textInputPreeditString,
    .commit_string = textInputCommitString,
    .delete_surrounding_text = textInputDeleteSurroundingText,
    .done = textInputDone,
};

fn applyTextInputOptions(text_input: ?*h.zwp_text_input_v3, options: wio.TextInputOptions) void {
    var hint: u32 = h.ZWP_TEXT_INPUT_V3_CONTENT_HINT_NONE;
    if (options.multiline) hint |= h.ZWP_TEXT_INPUT_V3_CONTENT_HINT_MULTILINE;
    if (options.purpose == .password) hint |= h.ZWP_TEXT_INPUT_V3_CONTENT_HINT_HIDDEN_TEXT | h.ZWP_TEXT_INPUT_V3_CONTENT_HINT_SENSITIVE_DATA;
    const purpose: u32 = switch (options.purpose) {
        .normal, .search => h.ZWP_TEXT_INPUT_V3_CONTENT_PURPOSE_NORMAL,
        .password => h.ZWP_TEXT_INPUT_V3_CONTENT_PURPOSE_PASSWORD,
        .email => h.ZWP_TEXT_INPUT_V3_CONTENT_PURPOSE_EMAIL,
        .number => h.ZWP_TEXT_INPUT_V3_CONTENT_PURPOSE_NUMBER,
        .url => h.ZWP_TEXT_INPUT_V3_CONTENT_PURPOSE_URL,
        .phone => h.ZWP_TEXT_INPUT_V3_CONTENT_PURPOSE_PHONE,
        .terminal => h.ZWP_TEXT_INPUT_V3_CONTENT_PURPOSE_TERMINAL,
    };
    h.zwp_text_input_v3_set_content_type(text_input, hint, purpose);

    if (options.area) |area| {
        const cx: i32 = @as(i32, area.origin.x) + @as(i32, options.cursor_offset);
        const clamped_x = std.math.clamp(cx, @as(i32, area.origin.x), @as(i32, area.origin.x) + @as(i32, area.size.width));
        h.zwp_text_input_v3_set_cursor_rectangle(text_input, clamped_x, area.origin.y, 1, @max(@as(i32, 1), @as(i32, area.size.height)));
    } else if (options.cursor) |cursor| {
        h.zwp_text_input_v3_set_cursor_rectangle(text_input, cursor.x, cursor.y, 1, 1);
    }
}

fn textInputEnter(_: ?*anyopaque, text_input: ?*h.zwp_text_input_v3, surface: ?*h.wl_surface) callconv(.c) void {
    if (getWindow(surface)) |window| {
        if (window.text_options) |options| {
            h.zwp_text_input_v3_enable(text_input);
            applyTextInputOptions(text_input, options);
            h.zwp_text_input_v3_commit(text_input);
        }
    }
}

fn textInputLeave(_: ?*anyopaque, text_input: ?*h.zwp_text_input_v3, surface: ?*h.wl_surface) callconv(.c) void {
    if (getWindow(surface)) |window| {
        if (window.text_options) |_| {
            h.zwp_text_input_v3_disable(text_input);
            h.zwp_text_input_v3_commit(text_input);
        }
    }
}

fn textInputPreeditString(_: ?*anyopaque, _: ?*h.zwp_text_input_v3, text: [*c]const u8, cursor_begin: i32, cursor_end: i32) callconv(.c) void {
    if (globals.keyboard_focus != null) {
        globals.repeat_key = 0;
    }
    if (text == null) {
        globals.preedit_string.clearRetainingCapacity();
        globals.preedit_cursors = .{ 0, 0 };
        return;
    }
    globals.preedit_active = true;
    globals.preedit_string.replaceRange(internal.allocator, 0, globals.preedit_string.items.len, std.mem.sliceTo(text, 0)) catch {};
    globals.preedit_cursors = .{ cursor_begin, cursor_end };
}

fn textInputCommitString(_: ?*anyopaque, _: ?*h.zwp_text_input_v3, text: [*c]const u8) callconv(.c) void {
    globals.commit_string.replaceRange(internal.allocator, 0, globals.commit_string.items.len, std.mem.sliceTo(text, 0)) catch {};
}

fn textInputDeleteSurroundingText(_: ?*anyopaque, _: ?*h.zwp_text_input_v3, _: u32, _: u32) callconv(.c) void {}

fn textInputDone(_: ?*anyopaque, _: ?*h.zwp_text_input_v3, _: u32) callconv(.c) void {
    defer {
        globals.commit_string.clearRetainingCapacity();
        globals.preedit_string.clearRetainingCapacity();
    }

    if (globals.keyboard_focus) |window| {
        if (globals.preedit_active) {
            internal.sendEvent(window.event_fn_data, .preview_reset);
            if (globals.preedit_string.items.len == 0) {
                globals.preedit_active = false;
            }
        }
        if (globals.commit_string.items.len > 0) {
            const view = std.unicode.Utf8View.init(globals.commit_string.items) catch return;
            var iter = view.iterator();
            while (iter.nextCodepoint()) |char| {
                internal.sendEvent(window.event_fn_data, .{ .char = char });
            }
        }
        if (globals.preedit_string.items.len > 0) {
            const view = std.unicode.Utf8View.init(globals.preedit_string.items) catch return;
            var iter = view.iterator();
            var count: usize = 1;
            while (iter.nextCodepoint()) |char| : (count += 1) {
                internal.sendEvent(window.event_fn_data, .{ .preview_char = char });
                // convert byte offset to codepoint offset
                for (&globals.preedit_cursors) |*cursor| {
                    if (cursor.* == iter.i) {
                        cursor.* = std.math.cast(i32, count) orelse -1;
                    }
                }
            }
            if (globals.preedit_cursors[0] != -1 and globals.preedit_cursors[1] != -1) {
                internal.sendEvent(window.event_fn_data, .{ .preview_cursor = .{ std.math.cast(u16, globals.preedit_cursors[0]) orelse return, std.math.cast(u16, globals.preedit_cursors[1]) orelse return } });
            }
        }
    }
}

const data_device_listener: h.wl_data_device_listener = .{
    .data_offer = dataDeviceDataOffer,
    .enter = dataDeviceEnter,
    .leave = dataDeviceLeave,
    .motion = dataDeviceMotion,
    .drop = dataDeviceDrop,
    .selection = dataDeviceSelection,
};

fn dataDeviceDataOffer(_: ?*anyopaque, _: ?*h.wl_data_device, offer: ?*h.wl_data_offer) callconv(.c) void {
    const o = offer orelse return;
    const wrapper = OfferWrapper.create();
    _ = h.wl_data_offer_add_listener(o, &data_offer_listener, wrapper);
}

fn dataDeviceEnter(_: ?*anyopaque, _: ?*h.wl_data_device, serial: u32, surface: ?*h.wl_surface, x: h.wl_fixed_t, y: h.wl_fixed_t, offer: ?*h.wl_data_offer) callconv(.c) void {
    if (build_options.drop) {
        setInputSerial(serial);
        if (globals.drop.drag_wrapper) |old_w| {
            old_w.destroy();
            globals.drop.drag_wrapper = null;
        }
        globals.drop.drag_serial = serial;
        globals.drop.drag_window = getWindow(surface);
        globals.drop.drag_offer = offer;
        const wrapper: ?*OfferWrapper = if (offer) |o| @ptrCast(@alignCast(h.wl_data_offer_get_user_data(o))) else null;
        globals.drop.drag_wrapper = wrapper;
        globals.drop.drag_has_uri = if (wrapper) |w| w.has_uri else false;
        globals.drop.drag_has_text = if (wrapper) |w| (w.has_text and !w.has_uri) else false;
        globals.drop.drag_dropped = false;

        if (offer) |o| {
            if (globals.drop.drag_has_uri) {
                h.wl_data_offer_accept(o, serial, "text/uri-list");
                if (globals.data_device_manager_version >= 3) {
                    h.wl_data_offer_set_actions(o, h.WL_DATA_DEVICE_MANAGER_DND_ACTION_COPY, h.WL_DATA_DEVICE_MANAGER_DND_ACTION_COPY);
                }
            } else if (globals.drop.drag_has_text) {
                const tm = if (wrapper) |w| w.bestTextMime() orelse "text/plain;charset=utf-8" else "text/plain;charset=utf-8";
                const tm_z = internal.allocator.dupeSentinel(u8, tm, 0) catch null;
                if (tm_z) |z| {
                    defer internal.allocator.free(z);
                    h.wl_data_offer_accept(o, serial, z.ptr);
                } else {
                    h.wl_data_offer_accept(o, serial, "text/plain;charset=utf-8");
                }
                if (globals.data_device_manager_version >= 3) {
                    h.wl_data_offer_set_actions(o, h.WL_DATA_DEVICE_MANAGER_DND_ACTION_COPY, h.WL_DATA_DEVICE_MANAGER_DND_ACTION_COPY);
                }
            } else {
                h.wl_data_offer_accept(o, serial, null);
                if (globals.data_device_manager_version >= 3) {
                    h.wl_data_offer_set_actions(o, h.WL_DATA_DEVICE_MANAGER_DND_ACTION_NONE, h.WL_DATA_DEVICE_MANAGER_DND_ACTION_NONE);
                }
            }
        }
        if (globals.drop.drag_window) |window| {
            if (globals.drop.drag_has_uri or globals.drop.drag_has_text) {
                internal.sendEvent(window.event_fn_data, .drop_begin);
                if (std.math.cast(i16, x >> 8)) |ix| {
                    if (std.math.cast(i16, y >> 8)) |iy| {
                        internal.sendEvent(window.event_fn_data, .{ .drop_position = .{ .x = ix, .y = iy } });
                    }
                }
            }
        }
    }
}

fn dataDeviceLeave(_: ?*anyopaque, _: ?*h.wl_data_device) callconv(.c) void {
    if (build_options.drop) {
        if (!globals.drop.drag_dropped) {
            if (globals.drop.drag_window) |window| internal.sendEvent(window.event_fn_data, .drop_end);
        }
        if (globals.drop.drag_offer) |o| {
            h.wl_data_offer_destroy(o);
            globals.drop.drag_offer = null;
        }
        if (globals.drop.drag_wrapper) |w| {
            w.destroy();
            globals.drop.drag_wrapper = null;
        }
        globals.drop.drag_window = null;
    }
}

fn dataDeviceMotion(_: ?*anyopaque, _: ?*h.wl_data_device, _: u32, x: h.wl_fixed_t, y: h.wl_fixed_t) callconv(.c) void {
    if (build_options.drop) {
        if (globals.drop.drag_window) |window| {
            internal.sendEvent(window.event_fn_data, .{
                .drop_position = .{
                    .x = std.math.cast(i16, x >> 8) orelse return,
                    .y = std.math.cast(i16, y >> 8) orelse return,
                },
            });
        }
    }
}

fn dataDeviceDrop(_: ?*anyopaque, _: ?*h.wl_data_device) callconv(.c) void {
    if (build_options.drop) {
        const window = globals.drop.drag_window orelse return;
        const offer = globals.drop.drag_offer orelse return;
        if (!globals.drop.drag_has_uri and !globals.drop.drag_has_text) return;

        const mime = if (globals.drop.drag_has_uri)
            "text/uri-list"
        else if (globals.drop.drag_wrapper) |w|
            w.bestTextMime() orelse "text/plain;charset=utf-8"
        else
            "text/plain;charset=utf-8";
        const mime_z = internal.allocator.dupeSentinel(u8, mime, 0) catch return;
        defer internal.allocator.free(mime_z);

        var pipe: [2]i32 = undefined;
        if (std.c.pipe(&pipe) == -1) {
            internal.sendEvent(window.event_fn_data, .drop_end);
            globals.drop.drag_dropped = true;
            return;
        }
        defer _ = std.c.close(pipe[0]);
        h.wl_data_offer_receive(offer, mime_z.ptr, pipe[1]);
        globals.drop.drag_dropped = true;
        _ = c.wl_display_flush(globals.display);
        _ = std.c.close(pipe[1]);

        var payload: std.ArrayList(u8) = .empty;
        defer payload.deinit(internal.allocator);
        _ = readPipeBounded(pipe[0], 2000, &payload);

        if (window.drop.callback) |callback| {
            if (globals.drop.drag_has_uri) {
                var iter = std.mem.splitAny(u8, payload.items, "\r\n");
                while (iter.next()) |line| {
                    if (line.len == 0 or line[0] == '#') continue;
                    const prefix = "file://";
                    if (!std.mem.startsWith(u8, line, prefix)) continue;
                    callback.call(.{ .file = std.Uri.percentDecodeInPlace(@constCast(line[prefix.len..])) });
                }
            } else {
                callback.call(.{ .text = payload.items });
            }
        }
        if (globals.data_device_manager_version >= 3) {
            h.wl_data_offer_finish(offer);
        }
        internal.sendEvent(window.event_fn_data, .drop_end);
    }
}

fn dataDeviceSelection(_: ?*anyopaque, _: ?*h.wl_data_device, offer: ?*h.wl_data_offer) callconv(.c) void {
    const wrapper: ?*OfferWrapper = if (offer) |o| @ptrCast(@alignCast(h.wl_data_offer_get_user_data(o))) else null;
    // SDL3 self-offer suppression: ignore echoed self-offers so we don't clobber our own source!
    if (wrapper) |w| {
        if (w.is_self) {
            if (offer) |o| h.wl_data_offer_destroy(o);
            w.destroy();
            return;
        }
    }
    if (globals.data_offer) |old| h.wl_data_offer_destroy(old);
    if (globals.data_offer_wrapper) |old_w| old_w.destroy();
    globals.data_offer = offer;
    globals.data_offer_wrapper = wrapper;
    if (offer != null) {
        globals.clipboard[@intFromEnum(wio.ClipboardTarget.system)].clear(internal.allocator);
        if (globals.initialized) {
            broadcastEvent(.{ .clipboard_changed = .{ .target = .system, .owner = false } });
        }
    }
}

const data_offer_listener: h.wl_data_offer_listener = .{
    .offer = dataOfferMime,
    .source_actions = dataOfferSourceActions,
    .action = dataOfferAction,
};

fn dataOfferMime(data: ?*anyopaque, _: ?*h.wl_data_offer, mime: [*c]const u8) callconv(.c) void {
    const wrapper: *OfferWrapper = @ptrCast(@alignCast(data orelse return));
    if (mime == null) return;
    wrapper.addMime(std.mem.sliceTo(mime, 0));
}

fn dataOfferAction(_: ?*anyopaque, _: ?*h.wl_data_offer, _: u32) callconv(.c) void {}
fn dataOfferSourceActions(_: ?*anyopaque, _: ?*h.wl_data_offer, _: u32) callconv(.c) void {}

const data_source_listener: h.wl_data_source_listener = .{
    .target = dataSourceTarget,
    .send = dataSourceSend,
    .cancelled = dataSourceCancelled,
};

fn dataSourceTarget(_: ?*anyopaque, _: ?*h.wl_data_source, _: [*c]const u8) callconv(.c) void {}

fn dataSourceSend(_: ?*anyopaque, _: ?*h.wl_data_source, mime_ptr: [*c]const u8, fd: i32) callconv(.c) void {
    const mime = if (mime_ptr != null) std.mem.sliceTo(mime_ptr, 0) else "";
    if (std.mem.eql(u8, mime, globals.selfOriginMime())) {
        writePipeSafe(fd, globals.selfOriginMime());
        return;
    }
    const store = &globals.clipboard[@intFromEnum(wio.ClipboardTarget.system)];
    const bytes = store.getData(mime) orelse &.{};
    writePipeSafe(fd, bytes);
}

fn dataSourceCancelled(data: ?*anyopaque, src: ?*h.wl_data_source) callconv(.c) void {
    const seq: u64 = @intFromPtr(data);
    _ = globals.clipboard[@intFromEnum(wio.ClipboardTarget.system)].cancelIfSequence(internal.allocator, seq);
    if (globals.data_source == src) {
        if (src) |s| h.wl_data_source_destroy(s);
        globals.data_source = null;
    }
}

const primary_device_listener: h.zwp_primary_selection_device_v1_listener = .{
    .data_offer = primaryDeviceDataOffer,
    .selection = primaryDeviceSelection,
};

fn primaryDeviceDataOffer(_: ?*anyopaque, _: ?*h.zwp_primary_selection_device_v1, offer: ?*h.zwp_primary_selection_offer_v1) callconv(.c) void {
    const o = offer orelse return;
    const wrapper = OfferWrapper.create();
    _ = h.zwp_primary_selection_offer_v1_add_listener(o, &primary_offer_listener, wrapper);
}

fn primaryDeviceSelection(_: ?*anyopaque, _: ?*h.zwp_primary_selection_device_v1, offer: ?*h.zwp_primary_selection_offer_v1) callconv(.c) void {
    const wrapper: ?*OfferWrapper = if (offer) |o| @ptrCast(@alignCast(h.zwp_primary_selection_offer_v1_get_user_data(o))) else null;
    if (wrapper) |w| {
        if (w.is_self) {
            if (offer) |o| h.zwp_primary_selection_offer_v1_destroy(o);
            w.destroy();
            return;
        }
    }
    if (globals.primary_offer) |old| h.zwp_primary_selection_offer_v1_destroy(old);
    if (globals.primary_offer_wrapper) |old_w| old_w.destroy();
    globals.primary_offer = offer;
    globals.primary_offer_wrapper = wrapper;
    if (offer != null) {
        globals.clipboard[@intFromEnum(wio.ClipboardTarget.primary)].clear(internal.allocator);
        if (globals.initialized) {
            broadcastEvent(.{ .clipboard_changed = .{ .target = .primary, .owner = false } });
        }
    }
}

const primary_offer_listener: h.zwp_primary_selection_offer_v1_listener = .{
    .offer = primaryOfferMime,
};

fn primaryOfferMime(data: ?*anyopaque, _: ?*h.zwp_primary_selection_offer_v1, mime: [*c]const u8) callconv(.c) void {
    const wrapper: *OfferWrapper = @ptrCast(@alignCast(data orelse return));
    if (mime == null) return;
    wrapper.addMime(std.mem.sliceTo(mime, 0));
}

const primary_source_listener: h.zwp_primary_selection_source_v1_listener = .{
    .send = primarySourceSend,
    .cancelled = primarySourceCancelled,
};

fn primarySourceSend(_: ?*anyopaque, _: ?*h.zwp_primary_selection_source_v1, mime_ptr: [*c]const u8, fd: i32) callconv(.c) void {
    const mime = if (mime_ptr != null) std.mem.sliceTo(mime_ptr, 0) else "";
    if (std.mem.eql(u8, mime, globals.selfOriginMime())) {
        writePipeSafe(fd, globals.selfOriginMime());
        return;
    }
    const store = &globals.clipboard[@intFromEnum(wio.ClipboardTarget.primary)];
    const bytes = store.getData(mime) orelse &.{};
    writePipeSafe(fd, bytes);
}

fn primarySourceCancelled(data: ?*anyopaque, src: ?*h.zwp_primary_selection_source_v1) callconv(.c) void {
    const seq: u64 = @intFromPtr(data);
    _ = globals.clipboard[@intFromEnum(wio.ClipboardTarget.primary)].cancelIfSequence(internal.allocator, seq);
    if (globals.primary_source == src) {
        if (src) |s| h.zwp_primary_selection_source_v1_destroy(s);
        globals.primary_source = null;
    }
}

const activation_token_listener: h.xdg_activation_token_v1_listener = .{
    .done = activationTokenDone,
};

fn activationTokenDone(surface: ?*anyopaque, token: ?*h.xdg_activation_token_v1, string: [*c]const u8) callconv(.c) void {
    h.xdg_activation_v1_activate(globals.activation, string, @ptrCast(surface));
    h.xdg_activation_token_v1_destroy(token);
}

var libdecor_interface: h.libdecor_interface = .{
    .@"error" = libdecorError,
};

fn libdecorError(_: ?*h.libdecor, _: h.libdecor_error, message: [*c]const u8) callconv(.c) void {
    log.err("{s}", .{message});
}

var libdecor_frame_interface: h.libdecor_frame_interface = .{
    .configure = frameConfigure,
    .close = frameClose,
    .commit = frameCommit,
    .dismiss_popup = frameDismissPopup,
};

fn frameConfigure(frame: ?*h.libdecor_frame, configuration: ?*h.libdecor_configuration, data: ?*anyopaque) callconv(.c) void {
    const self: *Window = @ptrCast(@alignCast(data));
    if (!self.configured and self.mapped) internal.sendEvent(self.event_fn_data, .visible);
    self.configured = true;

    var mode = wio.WindowMode.normal;
    var window_state: h.libdecor_window_state = 0;
    if (c.libdecor_configuration_get_window_state(configuration, &window_state)) {
        if (window_state & h.LIBDECOR_WINDOW_STATE_MAXIMIZED != 0) mode = .maximized;
        if (window_state & h.LIBDECOR_WINDOW_STATE_FULLSCREEN != 0) mode = .fullscreen;
    }
    const mode_changed = (self.mode != mode);
    self.mode = mode;
    if (mode_changed) self.applyMinMaxConstraints();
    internal.sendEvent(self.event_fn_data, .{ .mode = mode });

    var width: c_int = undefined;
    var height: c_int = undefined;
    if (!c.libdecor_configuration_get_content_size(configuration, frame, &width, &height)) {
        width = self.size.width;
        height = self.size.height;
    }
    self.resize(.{ .width = std.math.lossyCast(u16, width), .height = std.math.lossyCast(u16, height) }, configuration);
}

fn frameClose(_: ?*h.libdecor_frame, data: ?*anyopaque) callconv(.c) void {
    const self: *Window = @ptrCast(@alignCast(data));
    internal.sendEvent(self.event_fn_data, .close);
}

fn frameCommit(_: ?*h.libdecor_frame, data: ?*anyopaque) callconv(.c) void {
    const self: *Window = @ptrCast(@alignCast(data));
    internal.sendEvent(self.event_fn_data, .draw);
}

fn frameDismissPopup(_: ?*h.libdecor_frame, _: [*c]const u8, _: ?*anyopaque) callconv(.c) void {}

fn convertSym(sym: h.xkb_keysym_t) ?wio.Key {
    return switch (sym) {
        h.XKB_KEY_BackSpace => .backspace,
        h.XKB_KEY_Tab => .tab,
        h.XKB_KEY_Return => .enter,
        h.XKB_KEY_Pause => .pause,
        h.XKB_KEY_Scroll_Lock => .scroll_lock,
        h.XKB_KEY_Escape => .escape,
        h.XKB_KEY_Delete => .delete,
        h.XKB_KEY_Home => .home,
        h.XKB_KEY_Left => .left,
        h.XKB_KEY_Up => .up,
        h.XKB_KEY_Right => .right,
        h.XKB_KEY_Down => .down,
        h.XKB_KEY_Prior => .page_up,
        h.XKB_KEY_Next => .page_down,
        h.XKB_KEY_End => .end,
        h.XKB_KEY_Insert => .insert,
        h.XKB_KEY_F1 => .f1,
        h.XKB_KEY_F2 => .f2,
        h.XKB_KEY_F3 => .f3,
        h.XKB_KEY_F4 => .f4,
        h.XKB_KEY_F5 => .f5,
        h.XKB_KEY_F6 => .f6,
        h.XKB_KEY_F7 => .f7,
        h.XKB_KEY_F8 => .f8,
        h.XKB_KEY_F9 => .f9,
        h.XKB_KEY_F10 => .f10,
        h.XKB_KEY_F11 => .f11,
        h.XKB_KEY_F12 => .f12,
        h.XKB_KEY_F13 => .f13,
        h.XKB_KEY_F14 => .f14,
        h.XKB_KEY_F15 => .f15,
        h.XKB_KEY_F16 => .f16,
        h.XKB_KEY_F17 => .f17,
        h.XKB_KEY_F18 => .f18,
        h.XKB_KEY_F19 => .f19,
        h.XKB_KEY_F20 => .f20,
        h.XKB_KEY_F21 => .f21,
        h.XKB_KEY_F22 => .f22,
        h.XKB_KEY_F23 => .f23,
        h.XKB_KEY_F24 => .f24,
        h.XKB_KEY_Shift_L => .left_shift,
        h.XKB_KEY_Shift_R => .right_shift,
        h.XKB_KEY_Control_L => .left_control,
        h.XKB_KEY_Control_R => .right_control,
        h.XKB_KEY_Caps_Lock => .caps_lock,
        h.XKB_KEY_Alt_L => .left_alt,
        h.XKB_KEY_Alt_R => .right_alt,
        h.XKB_KEY_Super_L => .left_gui,
        h.XKB_KEY_Super_R => .right_gui,
        h.XKB_KEY_Num_Lock => .num_lock,
        h.XKB_KEY_Menu => .application,
        h.XKB_KEY_KP_Enter => .kp_enter,
        h.XKB_KEY_KP_Add => .kp_plus,
        h.XKB_KEY_KP_Subtract => .kp_minus,
        h.XKB_KEY_KP_Multiply => .kp_star,
        h.XKB_KEY_KP_Divide => .kp_slash,
        h.XKB_KEY_KP_Decimal => .kp_dot,
        h.XKB_KEY_KP_0 => .kp_0,
        h.XKB_KEY_KP_1 => .kp_1,
        h.XKB_KEY_KP_2 => .kp_2,
        h.XKB_KEY_KP_3 => .kp_3,
        h.XKB_KEY_KP_4 => .kp_4,
        h.XKB_KEY_KP_5 => .kp_5,
        h.XKB_KEY_KP_6 => .kp_6,
        h.XKB_KEY_KP_7 => .kp_7,
        h.XKB_KEY_KP_8 => .kp_8,
        h.XKB_KEY_KP_9 => .kp_9,
        h.XKB_KEY_space => .space,
        h.XKB_KEY_apostrophe => .apostrophe,
        h.XKB_KEY_comma => .comma,
        h.XKB_KEY_minus => .minus,
        h.XKB_KEY_period => .dot,
        h.XKB_KEY_slash => .slash,
        h.XKB_KEY_0 => .@"0",
        h.XKB_KEY_1 => .@"1",
        h.XKB_KEY_2 => .@"2",
        h.XKB_KEY_3 => .@"3",
        h.XKB_KEY_4 => .@"4",
        h.XKB_KEY_5 => .@"5",
        h.XKB_KEY_6 => .@"6",
        h.XKB_KEY_7 => .@"7",
        h.XKB_KEY_8 => .@"8",
        h.XKB_KEY_9 => .@"9",
        h.XKB_KEY_semicolon => .semicolon,
        h.XKB_KEY_equal => .equals,
        h.XKB_KEY_bracketleft => .left_bracket,
        h.XKB_KEY_backslash => .backslash,
        h.XKB_KEY_bracketright => .right_bracket,
        h.XKB_KEY_grave => .grave,
        h.XKB_KEY_a => .a,
        h.XKB_KEY_b => .b,
        h.XKB_KEY_c => .c,
        h.XKB_KEY_d => .d,
        h.XKB_KEY_e => .e,
        h.XKB_KEY_f => .f,
        h.XKB_KEY_g => .g,
        h.XKB_KEY_h => .h,
        h.XKB_KEY_i => .i,
        h.XKB_KEY_j => .j,
        h.XKB_KEY_k => .k,
        h.XKB_KEY_l => .l,
        h.XKB_KEY_m => .m,
        h.XKB_KEY_n => .n,
        h.XKB_KEY_o => .o,
        h.XKB_KEY_p => .p,
        h.XKB_KEY_q => .q,
        h.XKB_KEY_r => .r,
        h.XKB_KEY_s => .s,
        h.XKB_KEY_t => .t,
        h.XKB_KEY_u => .u,
        h.XKB_KEY_v => .v,
        h.XKB_KEY_w => .w,
        h.XKB_KEY_x => .x,
        h.XKB_KEY_y => .y,
        h.XKB_KEY_z => .z,
        else => null,
    };
}

fn convertKey(key: u32) ?wio.Key {
    comptime var table: [127]wio.Key = undefined;
    comptime for (&table, 1..) |*ptr, i| {
        ptr.* = switch (i) {
            1 => .escape,
            2 => .@"1",
            3 => .@"2",
            4 => .@"3",
            5 => .@"4",
            6 => .@"5",
            7 => .@"6",
            8 => .@"7",
            9 => .@"8",
            10 => .@"9",
            11 => .@"0",
            12 => .minus,
            13 => .equals,
            14 => .backspace,
            15 => .tab,
            16 => .q,
            17 => .w,
            18 => .e,
            19 => .r,
            20 => .t,
            21 => .y,
            22 => .u,
            23 => .i,
            24 => .o,
            25 => .p,
            26 => .left_bracket,
            27 => .right_bracket,
            28 => .enter,
            29 => .left_control,
            30 => .a,
            31 => .s,
            32 => .d,
            33 => .f,
            34 => .g,
            35 => .h,
            36 => .j,
            37 => .k,
            38 => .l,
            39 => .semicolon,
            40 => .apostrophe,
            41 => .grave,
            42 => .left_shift,
            43 => .backslash,
            44 => .z,
            45 => .x,
            46 => .c,
            47 => .v,
            48 => .b,
            49 => .n,
            50 => .m,
            51 => .comma,
            52 => .dot,
            53 => .slash,
            54 => .right_shift,
            55 => .kp_star,
            56 => .left_alt,
            57 => .space,
            58 => .caps_lock,
            59 => .f1,
            60 => .f2,
            61 => .f3,
            62 => .f4,
            63 => .f5,
            64 => .f6,
            65 => .f7,
            66 => .f8,
            67 => .f9,
            68 => .f10,
            69 => .num_lock,
            70 => .scroll_lock,
            71 => .kp_7,
            72 => .kp_8,
            73 => .kp_9,
            74 => .kp_minus,
            75 => .kp_4,
            76 => .kp_5,
            77 => .kp_6,
            78 => .kp_plus,
            79 => .kp_1,
            80 => .kp_2,
            81 => .kp_3,
            82 => .kp_0,
            83 => .kp_dot,
            86 => .iso_backslash,
            87 => .f11,
            88 => .f12,
            89 => .international1,
            92 => .international4,
            93 => .international2,
            94 => .international5,
            96 => .kp_enter,
            97 => .right_control,
            98 => .kp_slash,
            99 => .print_screen,
            100 => .right_alt,
            102 => .home,
            103 => .up,
            104 => .page_up,
            105 => .left,
            106 => .right,
            107 => .end,
            108 => .down,
            109 => .page_down,
            110 => .insert,
            111 => .delete,
            117 => .kp_equals,
            119 => .pause,
            121 => .kp_comma,
            122 => .lang1,
            123 => .lang2,
            124 => .international3,
            125 => .left_gui,
            126 => .right_gui,
            127 => .application,
            else => @fromBackingInt(0),
        };
    };
    return if (key > 0 and key <= table.len and @backingInt(table[key - 1]) != 0) table[key - 1] else null;
}
