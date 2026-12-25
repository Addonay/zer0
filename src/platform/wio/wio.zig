const std = @import("std");
const builtin = @import("builtin");
pub const build_options = @import("build_options");
const internal = @import("wio.internal.zig");
pub const display = @import("display.zig");
pub const input_state = @import("input_state.zig");

pub const DisplayId = display.DisplayId;
pub const invalid_display_id = display.invalid_display_id;
pub const DisplayRect = display.DisplayRect;
pub const DisplayOrientation = display.DisplayOrientation;
pub const DisplayMode = display.DisplayMode;
pub const DisplayHdr = display.DisplayHdr;
pub const DisplayChangeKind = display.DisplayChangeKind;
pub const DisplayChange = display.DisplayChange;
pub const DisplayInfo = display.DisplayInfo;
pub const DisplayList = display.DisplayList;

pub const SystemTheme = input_state.SystemTheme;
pub const PowerState = input_state.PowerState;
pub const PowerInfo = input_state.PowerInfo;
pub const TextInputPurpose = input_state.TextInputPurpose;
pub const ScrollSource = input_state.ScrollSource;
pub const ScrollMeta = input_state.ScrollMeta;
pub const MousePosition = input_state.MousePosition;
pub const MouseButtons = input_state.MouseButtons;
pub const Modifiers = input_state.Modifiers;
pub const KeyboardState = input_state.KeyboardState;
pub const MultiClickTracker = input_state.MultiClickTracker;
pub const PenId = input_state.PenId;
pub const PenTool = input_state.PenTool;
pub const PenEventKind = input_state.PenEventKind;
pub const PenEvent = input_state.PenEvent;
pub const ClipboardTarget = input_state.ClipboardTarget;
pub const ClipboardItem = input_state.ClipboardItem;
pub const ClipboardData = input_state.ClipboardData;
pub const ClipboardUpdate = input_state.ClipboardUpdate;
pub const ClipboardProvider = input_state.ClipboardProvider;
pub const ClipboardStore = input_state.ClipboardStore;

pub const Backend = enum { win32, macos, unix, wasm, haiku, android };

pub const backend_name: Backend = switch (builtin.os.tag) {
    .windows => .win32,
    .macos => .macos,
    .linux => if (builtin.target.abi.isAndroid()) .android else .unix,
    .openbsd, .netbsd, .freebsd, .dragonfly, .illumos => .unix,
    .haiku => .haiku,
    else => if (builtin.target.cpu.arch.isWasm()) .wasm else @compileError("unsupported platform"),
};

pub const backend = switch (backend_name) {
    .win32 => @import("win32.zig"),
    .macos => @import("macos.zig"),
    .unix => @import("unix.zig"),
    .wasm => @import("wasm.zig"),
    .haiku => @import("haiku.zig"),
    .android => @import("android.zig"),
};

comptime {
    _ = backend;
}

pub const logFn = if (@hasDecl(backend, "logFn")) backend.logFn else std.log.defaultLog;

pub fn Callback(T: type) type {
    return struct {
        function: *const fn (?*anyopaque, T) void,
        data: ?*anyopaque,

        pub fn call(self: Callback(T), value: T) void {
            self.function(self.data, value);
        }
    };
}

pub const InitOptions = struct {
    allocator: std.mem.Allocator,
    io: std.Io,
    eventFn: *const fn (?*anyopaque, Event) void,
    /// Free with `JoystickDevice.release()`.
    joystick_connected_callback: ?Callback(JoystickDevice) = null,
    /// Free with `AudioDevice.release()`.
    audio_default_output_callback: ?Callback(AudioDevice) = null,
    /// Free with `AudioDevice.release()`.
    audio_default_input_callback: ?Callback(AudioDevice) = null,
};

/// Must be called only once.
///
/// Unless otherwise noted, all calls to wio functions must be made on the same thread.
///
/// `eventFn` is the low-level window event callback which may run on other threads,
/// using `EventQueue.eventFn` is recommended.
pub fn init(options: InitOptions) !void {
    internal.allocator = options.allocator;
    internal.io = options.io;
    internal.eventFn = options.eventFn;
    if (build_options.joystick) {
        internal.joystickConnectedFn = if (options.joystick_connected_callback) |callback| callback.function else null;
        internal.joystick_connected_fn_data = if (options.joystick_connected_callback) |callback| callback.data else null;
    }
    if (build_options.audio) {
        internal.audioDefaultOutputFn = if (options.audio_default_output_callback) |callback| callback.function else null;
        internal.audio_default_output_fn_data = if (options.audio_default_output_callback) |callback| callback.data else null;
        internal.audioDefaultInputFn = if (options.audio_default_input_callback) |callback| callback.function else null;
        internal.audio_default_input_fn_data = if (options.audio_default_input_callback) |callback| callback.data else null;
    }
    try backend.init();
}

/// All windows and devices must be closed before calling.
pub fn deinit() void {
    backend.deinit();
    internal.resetState();
}

/// Begins the main loop, which continues as long as `func` returns true.
///
/// Depending on the platform, this function returns immediately, never, or
/// when the main loop exits, so it should be the last call before returning
/// from `main` and there should be no uses of `defer` in scope.
pub fn run(func: fn () anyerror!bool) !void {
    return backend.run(func);
}

/// Alternative to `run()`, providing user control over the main loop.
///
/// **WebAssembly** - Not available.
pub fn update() void {
    backend.update();
}

pub const WaitOptions = struct {
    timeout_ns: ?u64 = null,
};

/// Sleep until an event is received.
pub fn wait(options: WaitOptions) void {
    backend.wait(options);
}

/// May be called from any thread.
pub fn cancelWait() void {
    backend.cancelWait();
}

/// Register an OS file descriptor (e.g. Linux `inotify`) so `wait()` wakes
/// immediately without busy-polling when the fd becomes readable.
pub fn registerWakeFd(fd: std.posix.fd_t) !void {
    if (@hasDecl(backend, "registerWakeFd")) {
        return backend.registerWakeFd(fd);
    }
}

pub fn unregisterWakeFd(fd: std.posix.fd_t) void {
    if (@hasDecl(backend, "unregisterWakeFd")) {
        backend.unregisterWakeFd(fd);
    }
}

pub const MessageBoxStyle = enum { info, warn, err };

pub fn messageBox(style: MessageBoxStyle, title: []const u8, message: []const u8) void {
    backend.messageBox(style, title, message);
}

pub fn openUri(uri: []const u8) void {
    backend.openUri(uri);
}

/// Enumerate currently connected displays/monitors. Primary display is placed
/// first at index `0` when non-empty. Caller must invoke `list.deinit()`.
pub fn getDisplays(allocator: std.mem.Allocator) !DisplayList {
    if (@hasDecl(backend, "getDisplays")) {
        return backend.getDisplays(allocator);
    }
    return DisplayList.empty(allocator);
}

/// Return the primary display ID (`0` if none are available).
pub fn getPrimaryDisplayId() DisplayId {
    if (@hasDecl(backend, "getPrimaryDisplayId")) {
        return backend.getPrimaryDisplayId();
    }
    return invalid_display_id;
}

/// Query current OS dark/light theme preference (XDG Desktop Portal on Linux,
/// registry on Windows, effectiveAppearance on macOS).
pub fn getSystemTheme() SystemTheme {
    if (@hasDecl(backend, "getSystemTheme")) {
        return backend.getSystemTheme();
    }
    return .unknown;
}

/// Query current battery / AC power state.
pub fn getPowerInfo() PowerInfo {
    if (@hasDecl(backend, "getPowerInfo")) {
        return backend.getPowerInfo();
    }
    return .{};
}

/// Return the user's ordered preferred locales (e.g. `"en_US"`, `"ja_JP"`).
/// Free with `freeStringList(allocator, list)`.
pub fn getPreferredLocales(allocator: std.mem.Allocator) ![][]u8 {
    if (@hasDecl(backend, "getPreferredLocales")) {
        return backend.getPreferredLocales(allocator);
    }
    return &.{};
}

pub fn freeStringList(allocator: std.mem.Allocator, list: [][]u8) void {
    for (list) |item| allocator.free(item);
    if (list.len > 0) allocator.free(list);
}

/// Query live pressed state of a physical key (updated from events and cleared
/// on focus loss).
pub fn isKeyDown(key: Key) bool {
    return internal.keyboard_state.isDown(@intFromEnum(key));
}

pub fn getModifiers() Modifiers {
    return internal.keyboard_state.modifiers;
}

pub fn getKeyboardState() KeyboardState {
    return internal.keyboard_state;
}

pub fn getMouseButtons() MouseButtons {
    return internal.mouse_buttons;
}

pub fn getMousePosition() MousePosition {
    return internal.mouse_position;
}

pub fn getLastClickCount(button: MouseButton) u8 {
    return internal.multi_click.lastClicks(internal.buttonIndex(button));
}

pub fn getLastScrollMeta() ScrollMeta {
    return internal.last_scroll_meta;
}

pub fn setDoubleClickConfig(timeout_ms: u32, radius_px: f32) void {
    internal.multi_click.double_click_time_ns = @as(i64, timeout_ms) * std.time.ns_per_ms;
    internal.multi_click.double_click_radius = @max(0.0, radius_px);
}

pub const Size = struct {
    width: u16,
    height: u16,

    pub fn multiply(self: Size, scale: f32) Size {
        const width: f32 = @floatFromInt(self.width);
        const height: f32 = @floatFromInt(self.height);
        return .{
            .width = @round(width * scale),
            .height = @round(height * scale),
        };
    }
};

pub const Position = struct { x: i16, y: i16 };

pub const AbsolutePosition = struct { x: u16, y: u16 };

pub const Rect = struct {
    origin: AbsolutePosition,
    size: Size,
};

pub const ResizeEdge = enum(u8) { top_left, top, top_right, right, bottom_right, bottom, bottom_left, left };

pub const CreateWindowOptions = struct {
    /// Request a 32-bit TrueColor visual on X11.
    transparent: bool = false,
    event_fn_data: ?*anyopaque,

    title: []const u8 = "wio",
    /// zer0 Linux clients drawing their own window controls.
    custom_chrome: bool = false,
    /// Application identifier used as the window class (X11) or app_id (Wayland).
    app_id: ?[]const u8 = null,

    mode: WindowMode = .normal,
    position: ?Position = null,
    size: Size = .{ .width = 640, .height = 480 },
    /// Base scale factor for `size`. If set, adjusts for high-DPI on relevant platforms.
    ///
    /// Recommended to set to 1 initially, or the last `Event.scale` when restoring dimensions.
    scale: ?f32 = null,

    /// Window handle, for embedding.
    ///
    /// Only functional on Windows and X11.
    parent: usize = 0,

    min_size: ?Size = null,
    max_size: ?Size = null,
    resizable: bool = true,
    bordered: bool = true,
    always_on_top: bool = false,
    opacity: f32 = 1.0,

    drop_callback: ?Callback(DropData) = null,

    gl_options: ?GlOptions = null,
};

pub const Window = struct {
    backend: @typeInfo(@typeInfo(@TypeOf(backend.Window.create)).@"fn".return_type.?).error_union.payload,

    pub fn create(options: CreateWindowOptions) !Window {
        return .{ .backend = try backend.Window.create(options) };
    }

    pub fn destroy(self: *Window) void {
        self.backend.destroy();
    }

    /// When enabled, character keys will send `.char` events instead of `.button_press`.
    ///
    /// Text input is disabled by default.
    ///
    /// May be called repeatedly to change `options`.
    pub fn enableTextInput(self: *Window, options: TextInputOptions) void {
        self.backend.enableTextInput(options);
    }

    pub fn disableTextInput(self: *Window) void {
        self.backend.disableTextInput();
    }

    /// Update the active IME text input area/cursor rectangle and content
    /// purpose (matches `SDL_SetTextInputArea`).
    pub fn setTextInputArea(self: *Window, options: TextInputOptions) void {
        if (@hasDecl(backendWindowType(), "setTextInputArea")) {
            self.backend.setTextInputArea(options);
        } else {
            self.backend.enableTextInput(options);
        }
    }

    /// When enabled, `.mouse_relative` events will be sent instead of `.mouse` and the
    /// cursor will be hidden.
    ///
    /// Relative mouse is disabled by default.
    ///
    /// May be called repeatedly to change `options`.
    pub fn enableRelativeMouse(self: *Window, options: RelativeMouseOptions) void {
        self.backend.enableRelativeMouse(options);
    }

    pub fn disableRelativeMouse(self: *Window) void {
        self.backend.disableRelativeMouse();
    }

    /// When enabled, `.draw` events will be sent whenever a new frame can be rendered.
    ///
    /// Draw available events are disabled by default.
    pub fn enableDrawAvailableEvents(self: *Window) void {
        self.backend.enableDrawAvailableEvents();
    }

    pub fn disableDrawAvailableEvents(self: *Window) void {
        self.backend.disableDrawAvailableEvents();
    }

    pub fn setTitle(self: *Window, title: []const u8) void {
        self.backend.setTitle(title);
    }

    pub fn startMove(self: *Window) void {
        self.backend.startMove();
    }

    pub fn startResize(self: *Window, edge: ResizeEdge) void {
        self.backend.startResize(edge);
    }

    pub fn setVisible(self: *Window, visible: bool) void {
        self.backend.setVisible(visible);
    }

    pub fn setMode(self: *Window, mode: WindowMode) void {
        self.backend.setMode(mode);
    }

    pub fn setPosition(self: *Window, position: Position) void {
        self.backend.setPosition(position);
    }

    pub fn setSize(self: *Window, size: Size) void {
        self.backend.setSize(size);
    }

    /// Only functional on Windows and X11.
    pub fn setParent(self: *Window, parent: usize) void {
        self.backend.setParent(parent);
    }

    pub fn setCursor(self: *Window, cursor: Cursor) void {
        self.backend.setCursor(cursor);
    }

    pub fn minimize(self: *Window) void {
        self.backend.minimize();
    }

    pub fn requestAttention(self: *Window) void {
        self.backend.requestAttention();
    }

    pub fn setClipboardText(self: *Window, text: []const u8) void {
        self.backend.setClipboardText(text);
    }

    pub fn getClipboardText(self: *Window, callback: Callback([]const u8)) void {
        self.backend.getClipboardText(callback);
    }

    inline fn backendWindowType() type {
        const T = @FieldType(Window, "backend");
        return if (@typeInfo(T) == .pointer) @typeInfo(T).pointer.child else T;
    }

    pub fn setMinSize(self: *Window, size: ?Size) void {
        if (@hasDecl(backendWindowType(), "setMinSize")) self.backend.setMinSize(size);
    }

    pub fn setMaxSize(self: *Window, size: ?Size) void {
        if (@hasDecl(backendWindowType(), "setMaxSize")) self.backend.setMaxSize(size);
    }

    pub fn setResizable(self: *Window, resizable: bool) void {
        if (@hasDecl(backendWindowType(), "setResizable")) self.backend.setResizable(resizable);
    }

    pub fn setBordered(self: *Window, bordered: bool) void {
        if (@hasDecl(backendWindowType(), "setBordered")) self.backend.setBordered(bordered);
    }

    pub fn setAlwaysOnTop(self: *Window, on_top: bool) void {
        if (@hasDecl(backendWindowType(), "setAlwaysOnTop")) self.backend.setAlwaysOnTop(on_top);
    }

    pub fn setOpacity(self: *Window, opacity: f32) void {
        if (@hasDecl(backendWindowType(), "setOpacity")) self.backend.setOpacity(std.math.clamp(opacity, 0.0, 1.0));
    }

    pub fn raise(self: *Window) void {
        if (@hasDecl(backendWindowType(), "raise")) self.backend.raise();
    }

    pub fn restore(self: *Window) void {
        if (@hasDecl(backendWindowType(), "restore")) {
            self.backend.restore();
        } else {
            self.backend.setMode(.normal);
        }
    }

    pub fn captureMouse(self: *Window, capture: bool) bool {
        if (@hasDecl(backendWindowType(), "captureMouse")) return self.backend.captureMouse(capture);
        return false;
    }

    pub fn warpMouse(self: *Window, pos: Position) void {
        if (@hasDecl(backendWindowType(), "warpMouse")) self.backend.warpMouse(pos);
    }

    pub fn getPosition(self: *const Window) Position {
        if (@hasDecl(backendWindowType(), "getPosition")) return self.backend.getPosition();
        return .{ .x = 0, .y = 0 };
    }

    pub fn getSize(self: *const Window) Size {
        if (@hasDecl(backendWindowType(), "getSize")) return self.backend.getSize();
        return .{ .width = 0, .height = 0 };
    }

    pub fn getPhysicalSize(self: *const Window) Size {
        if (@hasDecl(backendWindowType(), "getPhysicalSize")) return self.backend.getPhysicalSize();
        return self.getSize();
    }

    pub fn getMode(self: *const Window) WindowMode {
        if (@hasDecl(backendWindowType(), "getMode")) return self.backend.getMode();
        return .normal;
    }

    pub fn isFocused(self: *const Window) bool {
        if (@hasDecl(backendWindowType(), "isFocused")) return self.backend.isFocused();
        return false;
    }

    pub fn isVisible(self: *const Window) bool {
        if (@hasDecl(backendWindowType(), "isVisible")) return self.backend.isVisible();
        return true;
    }

    pub fn getScale(self: *const Window) f32 {
        if (@hasDecl(backendWindowType(), "getScale")) return self.backend.getScale();
        return 1.0;
    }

    pub fn getDisplayId(self: *const Window) DisplayId {
        if (@hasDecl(backendWindowType(), "getDisplayId")) return self.backend.getDisplayId();
        return getPrimaryDisplayId();
    }

    pub fn setClipboardData(self: *Window, target: ClipboardTarget, items: []const ClipboardItem) void {
        if (@hasDecl(backendWindowType(), "setClipboardData")) {
            self.backend.setClipboardData(target, items);
            return;
        }
        const slot = &internal.fallback_clipboard[@intFromEnum(target)];
        _ = slot.setItems(internal.allocator, items) catch return;
        if (target == .system) {
            if (slot.getText()) |txt| self.backend.setClipboardText(txt);
        }
    }

    pub fn setClipboardProvider(self: *Window, target: ClipboardTarget, mimes: []const []const u8, provider: ClipboardProvider) void {
        if (@hasDecl(backendWindowType(), "setClipboardProvider")) {
            self.backend.setClipboardProvider(target, mimes, provider);
            return;
        }
        const slot = &internal.fallback_clipboard[@intFromEnum(target)];
        _ = slot.setProvider(internal.allocator, mimes, provider) catch return;
        if (target == .system) {
            if (slot.getText()) |txt| self.backend.setClipboardText(txt);
        }
    }

    pub fn clearClipboard(self: *Window, target: ClipboardTarget) void {
        if (@hasDecl(backendWindowType(), "clearClipboard")) {
            self.backend.clearClipboard(target);
            return;
        }
        internal.fallback_clipboard[@intFromEnum(target)].clear(internal.allocator);
    }

    pub fn getClipboardData(self: *Window, target: ClipboardTarget, mime: []const u8, callback: Callback(ClipboardData)) void {
        if (@hasDecl(backendWindowType(), "getClipboardData")) {
            self.backend.getClipboardData(target, mime, callback);
            return;
        }
        const slot = &internal.fallback_clipboard[@intFromEnum(target)];
        if (slot.getData(mime)) |bytes| {
            callback.call(.{ .target = target, .mime = mime, .bytes = bytes });
            return;
        }
        if (target == .system and input_state.isTextMime(mime)) {
            const Ctx = struct {
                cb: Callback(ClipboardData),
                mime: []const u8,
                fn onText(raw: ?*anyopaque, txt: []const u8) void {
                    const ctx: *@This() = @ptrCast(@alignCast(raw.?));
                    ctx.cb.call(.{ .target = .system, .mime = ctx.mime, .bytes = txt });
                }
            };
            var ctx: Ctx = .{ .cb = callback, .mime = mime };
            self.backend.getClipboardText(.{ .function = Ctx.onText, .data = &ctx });
            return;
        }
        callback.call(.{ .target = target, .mime = mime, .bytes = null });
    }

    pub fn getClipboardMimeTypes(self: *Window, target: ClipboardTarget, allocator: std.mem.Allocator) ![][]u8 {
        if (@hasDecl(backendWindowType(), "getClipboardMimeTypes")) {
            return self.backend.getClipboardMimeTypes(target, allocator);
        }
        return internal.fallback_clipboard[@intFromEnum(target)].copyMimeTypes(allocator);
    }

    pub fn hasClipboardData(self: *Window, target: ClipboardTarget, mime: []const u8) bool {
        if (@hasDecl(backendWindowType(), "hasClipboardData")) {
            return self.backend.hasClipboardData(target, mime);
        }
        return internal.fallback_clipboard[@intFromEnum(target)].hasMime(mime);
    }

    pub fn hasClipboardText(self: *Window) bool {
        return self.hasClipboardData(.system, "text/plain;charset=utf-8") or
            self.hasClipboardData(.system, "UTF8_STRING") or
            self.hasClipboardData(.system, "text/plain");
    }

    pub fn setPrimarySelectionText(self: *Window, text: []const u8) void {
        if (@hasDecl(backendWindowType(), "setPrimarySelectionText")) {
            self.backend.setPrimarySelectionText(text);
            return;
        }
        self.setClipboardData(.primary, &.{
            .{ .mime = "text/plain;charset=utf-8", .bytes = text },
            .{ .mime = "UTF8_STRING", .bytes = text },
            .{ .mime = "text/plain", .bytes = text },
        });
    }

    pub fn getPrimarySelectionText(self: *Window, callback: Callback([]const u8)) void {
        if (@hasDecl(backendWindowType(), "getPrimarySelectionText")) {
            self.backend.getPrimarySelectionText(callback);
            return;
        }
        if (internal.fallback_clipboard[@intFromEnum(ClipboardTarget.primary)].getText()) |txt| {
            callback.call(txt);
        }
    }

    pub fn hasPrimarySelectionText(self: *Window) bool {
        if (@hasDecl(backendWindowType(), "hasPrimarySelectionText")) {
            return self.backend.hasPrimarySelectionText();
        }
        return internal.fallback_clipboard[@intFromEnum(ClipboardTarget.primary)].getText() != null;
    }

    pub fn createFramebuffer(self: *Window, size: Size) !Framebuffer {
        assertFeature(.framebuffer);
        return .{ .backend = try self.backend.createFramebuffer(size) };
    }

    pub fn presentFramebuffer(self: *Window, framebuffer: *Framebuffer, options: PresentFramebufferOptions) void {
        assertFeature(.framebuffer);
        self.backend.presentFramebuffer(&framebuffer.backend, options);
    }

    /// `options` must be the same as passed in `CreateWindowOptions.gl_options`.
    ///
    /// Must be destroyed before the window.
    pub fn glCreateContext(self: *Window, options: GlCreateContextOptions) !GlContext {
        assertFeature(.opengl);
        return .{ .backend = try self.backend.glCreateContext(options) };
    }

    /// May be called on any thread.
    pub fn glMakeContextCurrent(self: *Window, context: GlContext) void {
        assertFeature(.opengl);
        self.backend.glMakeContextCurrent(context.backend);
    }

    /// Must be called on the thread where the context is current.
    ///
    /// On Wayland, this function may block if the window is hidden.
    pub fn glSwapBuffers(self: *Window) void {
        assertFeature(.opengl);
        self.backend.glSwapBuffers();
    }

    /// Must be called on the thread where the context is current.
    pub fn glSwapInterval(self: *Window, interval: i32) void {
        assertFeature(.opengl);
        self.backend.glSwapInterval(interval);
    }

    /// **WebAssembly**, **Haiku** - Not available.
    pub fn vkCreateSurface(self: *Window, instance: usize, allocation_callbacks: ?*const anyopaque, surface: *u64) !void {
        assertFeature(.vulkan);
        return switch (self.backend.vkCreateSurface(instance, allocation_callbacks, surface)) {
            0 => {},
            -1 => error.OutOfHostMemory,
            -2 => error.OutOfDeviceMemory,
            -13 => error.Unknown,
            -1000011001 => error.ValidationFailure,
            -1000000001 => error.NativeWindowInUse,
            else => error.Unexpected,
        };
    }
};

pub const DropData = union(enum) {
    file: []const u8,
    text: []const u8,
};

pub const Framebuffer = struct {
    backend: backend.Framebuffer,

    pub fn destroy(self: *Framebuffer) void {
        self.backend.destroy();
    }

    /// `rgb` is encoded as 0xRRGGBB.
    ///
    /// `x` and `y` must be within the framebuffer.
    pub fn setPixel(self: *Framebuffer, x: usize, y: usize, rgb: u32) void {
        self.backend.setPixel(x, y, rgb);
    }
};

pub const PresentFramebufferOptions = struct {
    damage_rect: ?Rect = null,
};

pub const GlApi = enum { gl, gles1, gles2 };
pub const GlProfile = enum { compatibility, core };

pub const GlOptions = struct {
    api: GlApi = .gl,
    major_version: u8 = 1,
    minor_version: u8 = 0,
    profile: GlProfile = .compatibility,
    forward_compatible: bool = false,
    debug: bool = false,

    doublebuffer: bool = true,
    red_bits: u8 = 8,
    green_bits: u8 = 8,
    blue_bits: u8 = 8,
    alpha_bits: u8 = 8,
    depth_bits: u8 = 24,
    stencil_bits: u8 = 8,
    samples: u8 = 0,
};

pub const GlCreateContextOptions = struct {
    options: GlOptions,
    share: ?GlContext = null,
};

pub const GlContext = struct {
    backend: backend.GlContext,

    pub fn destroy(self: GlContext) void {
        self.backend.destroy();
    }
};

/// Must be called on the thread where the context is current.
pub fn glGetProcAddress(name: [*:0]const u8) ?*const fn () void {
    assertFeature(.opengl);
    return @ptrCast(@alignCast(backend.glGetProcAddress(name)));
}

/// May be called on any thread.
pub fn glReleaseCurrentContext() void {
    assertFeature(.opengl);
    backend.glReleaseCurrentContext();
}

/// **WebAssembly**, **Haiku** - Not available.
pub fn vkGetInstanceProcAddr(instance: usize, name: [*:0]const u8) ?*const fn () void {
    assertFeature(.vulkan);
    return backend.vkGetInstanceProcAddr(instance, name);
}

/// **WebAssembly**, **Haiku** - Not available.
pub fn getRequiredVulkanInstanceExtensions() []const [*:0]const u8 {
    return backend.getRequiredVulkanInstanceExtensions();
}

pub const JoystickDeviceIterator = struct {
    backend: backend.JoystickDeviceIterator,

    /// Free with `deinit()` before the next iteration of the main loop.
    pub fn init() JoystickDeviceIterator {
        assertFeature(.joystick);
        return .{ .backend = backend.JoystickDeviceIterator.init() };
    }

    pub fn deinit(self: *JoystickDeviceIterator) void {
        self.backend.deinit();
    }

    /// Free with `JoystickDevice.release()`.
    pub fn next(self: *JoystickDeviceIterator) ?JoystickDevice {
        return .{ .backend = self.backend.next() orelse return null };
    }
};

pub const JoystickDevice = struct {
    backend: backend.JoystickDevice,

    pub fn release(self: JoystickDevice) void {
        self.backend.release();
    }

    /// Free with `Joystick.close()`.
    pub fn open(self: JoystickDevice) ?Joystick {
        return .{ .backend = self.backend.open() catch return null };
    }

    /// May not be unique.
    pub fn getId(self: JoystickDevice, allocator: std.mem.Allocator) ?[]u8 {
        return self.backend.getId(allocator) catch null;
    }

    /// Returns "" on error.
    pub fn getName(self: JoystickDevice, allocator: std.mem.Allocator) []u8 {
        return self.backend.getName(allocator) catch "";
    }
};

pub const Joystick = struct {
    backend: @typeInfo(@typeInfo(@TypeOf(backend.JoystickDevice.open)).@"fn".return_type.?).error_union.payload,

    pub fn close(self: *Joystick) void {
        self.backend.close();
    }

    pub fn poll(self: *Joystick) ?JoystickState {
        return self.backend.poll();
    }
};

pub const JoystickState = struct {
    axes: []const u16,
    hats: []const Hat,
    buttons: []const bool,
};

pub const Hat = packed struct {
    up: bool = false,
    right: bool = false,
    down: bool = false,
    left: bool = false,
};

pub const AudioDeviceType = enum { output, input };

pub const AudioDeviceIterator = struct {
    backend: backend.AudioDeviceIterator,

    /// Free with `deinit()` before the next iteration of the main loop.
    pub fn init(mode: AudioDeviceType) AudioDeviceIterator {
        assertFeature(.audio);
        return .{ .backend = backend.AudioDeviceIterator.init(mode) };
    }

    pub fn deinit(self: *AudioDeviceIterator) void {
        self.backend.deinit();
    }

    /// Free with `AudioDevice.release()`.
    pub fn next(self: *AudioDeviceIterator) ?AudioDevice {
        return .{ .backend = self.backend.next() orelse return null };
    }
};

pub const AudioDevice = struct {
    backend: backend.AudioDevice,

    pub fn release(self: AudioDevice) void {
        return self.backend.release();
    }

    /// `callback` runs on a separate thread.
    ///
    /// Free with `AudioOutput.close()`.
    pub fn openOutput(self: AudioDevice, callback: Callback([]f32), format: AudioFormat) ?AudioOutput {
        return .{ .backend = self.backend.openOutput(callback, format) catch return null };
    }

    /// `callback` runs on a separate thread.
    ///
    /// Free with `AudioInput.close()`.
    pub fn openInput(self: AudioDevice, callback: Callback([]const f32), format: AudioFormat) ?AudioInput {
        return .{ .backend = self.backend.openInput(callback, format) catch return null };
    }

    /// May not be unique.
    pub fn getId(self: AudioDevice, allocator: std.mem.Allocator) ?[]u8 {
        return self.backend.getId(allocator) catch null;
    }

    /// Returns "" on error.
    pub fn getName(self: AudioDevice, allocator: std.mem.Allocator) []u8 {
        return self.backend.getName(allocator) catch "";
    }
};

pub const AudioFormat = struct {
    sample_rate: u32,
    channels: u8,
};

pub const AudioOutput = struct {
    backend: @typeInfo(@typeInfo(@TypeOf(backend.AudioDevice.openOutput)).@"fn".return_type.?).error_union.payload,

    pub fn close(self: *AudioOutput) void {
        self.backend.close();
    }
};

pub const AudioInput = struct {
    backend: @typeInfo(@typeInfo(@TypeOf(backend.AudioDevice.openInput)).@"fn".return_type.?).error_union.payload,

    pub fn close(self: *AudioInput) void {
        self.backend.close();
    }
};

pub const event_thread = switch (builtin.target.os.tag) {
    .linux => if (builtin.target.abi.isAndroid()) true else false,
    .haiku => true,
    else => false,
};

pub const EventQueue = struct {
    events: std.ArrayList(Event),
    head: usize,
    mutex: if (event_thread) std.Io.Mutex else void,

    pub const empty: EventQueue = .{
        .events = .empty,
        .head = 0,
        .mutex = if (event_thread) .init else {},
    };

    pub fn deinit(self: *EventQueue) void {
        self.events.deinit(internal.allocator);
    }

    pub fn push(self: *EventQueue, event: Event) void {
        if (event_thread) self.mutex.lockUncancelable(internal.io);
        defer if (event_thread) self.mutex.unlock(internal.io);

        if (self.head != 0) {
            self.events.replaceRangeAssumeCapacity(0, self.head, &.{});
            self.head = 0;
        }

        switch (std.meta.activeTag(event)) {
            .draw, .mode, .position, .size_logical, .size_physical => |tag| {
                for (self.events.items, 0..) |item, i| {
                    if (item == tag) {
                        _ = self.events.orderedRemove(i);
                        break;
                    }
                }
            },
            else => {},
        }

        self.events.append(internal.allocator, event) catch {};
    }

    pub fn pop(self: *EventQueue) ?Event {
        if (event_thread) self.mutex.lockUncancelable(internal.io);
        defer if (event_thread) self.mutex.unlock(internal.io);

        if (self.head == self.events.items.len) return null;
        defer self.head += 1;
        return self.events.items[self.head];
    }

    pub fn eventFn(data: ?*anyopaque, event: Event) void {
        const self: *EventQueue = @ptrCast(@alignCast(data));
        self.push(event);
    }
};

pub const Event = union(enum) {
    close: void,
    focused: void,
    unfocused: void,
    /// Indicates the window is not minimized.
    ///
    /// **Android** - Indicates that rendering is allowed.
    visible: void,
    /// Indicates the window is minimized.
    ///
    /// **Android** - Indicates that rendering is not allowed.
    hidden: void,
    /// Sent when the window must be redrawn.
    ///
    /// When `Window.enableDrawAvailableEvents` has been called, sent whenever
    /// a new frame can be drawn.
    draw: void,

    /// On change, sent before `position` or `size_logical`.
    mode: WindowMode,
    /// Relative to an unspecified origin.
    position: Position,
    /// Window size as used by mouse and touch events.
    size_logical: Size,
    /// Window size in pixels.
    size_physical: Size,
    /// Suggested render scale.
    ///
    /// Depending on the platform, this may be equal to `size_physical / size_logical`,
    /// or a configured scale factor.
    scale: f32,

    modifiers: Modifiers,

    /// Only sent when `Window.enableTextInput` has been called.
    char: u21,
    /// Discard the composition string.
    ///
    /// Only sent when `Window.enableTextInput` has been called.
    preview_reset: void,
    /// Append a character to the composition string.
    ///
    /// Only sent when `Window.enableTextInput` has been called.
    preview_char: u21,
    /// If the values are equal an I-beam should be displayed at that point in
    /// the composition string, otherwise characters within the range should
    /// be underlined.
    ///
    /// The values are codepoint indices into the composition string.
    ///
    /// Only sent when `Window.enableTextInput` has been called.
    preview_cursor: [2]u16,

    key_press: Keys,
    key_repeat: Keys,
    key_release: Keys,

    mouse_press: MouseButton,
    mouse_release: MouseButton,
    /// Relative to the top-left corner of the window.
    mouse: Position,
    /// Sub-pixel mouse coordinates relative to the top-left corner of the window.
    mouse_precise: MousePosition,
    /// Relative to the last mouse position.
    ///
    /// Only sent when `Window.enableRelativeMouse` has been called.
    mouse_relative: Position,
    mouse_leave: void,
    scroll_vertical: f32,
    scroll_horizontal: f32,
    scroll_meta: ScrollMeta,

    touch: Touch,
    touch_end: TouchEnd,
    pen: PenEvent,

    gesture_zoom: f32,
    /// Delta in degrees.
    gesture_rotate: f32,
    gesture_commit: void,
    /// Indicates that gestures since the last `.gesture_commit` should not affect the program.
    gesture_ignore: void,

    /// Fired when an OS drag-and-drop operation enters the window.
    drop_begin: void,
    /// Relative to the top-left corner of the window.
    drop_position: Position,
    drop_end: void,

    /// Monitor / display hotplug and property change notifications.
    display_added: DisplayId,
    display_removed: DisplayId,
    display_changed: DisplayChange,
    window_display_changed: DisplayId,

    /// Clipboard / primary selection ownership or content updated.
    clipboard_changed: ClipboardUpdate,

    /// OS dark/light theme preference changed.
    system_theme_changed: SystemTheme,

    pub const Keys = struct {
        physical: Key,
        logical: Key,
    };

    pub const Touch = struct {
        id: u8,
        x: i16,
        y: i16,
    };

    pub const TouchEnd = struct {
        id: u8,
        /// If true, the touch was processed by the system and should not affect the program.
        ignore: bool,
    };
};

pub const EventType = @typeInfo(Event).@"union".tag_type.?;

pub const WindowMode = enum {
    normal,
    maximized,
    fullscreen,
};

pub const TextInputOptions = struct {
    cursor: ?Position = null,
    /// Bounding rectangle of the active text input area (window logical coords),
    /// matching `SDL_SetTextInputArea`.
    area: ?Rect = null,
    /// Horizontal caret offset inside `area` in logical pixels.
    cursor_offset: i16 = 0,
    purpose: TextInputPurpose = .normal,
    multiline: bool = false,
};

pub const RelativeMouseOptions = struct {
    unaccelerated: bool,
};

/// See https://drafts.csswg.org/css-ui-4/#predefined-cursors
pub const Cursor = enum {
    default,
    none,
    context_menu,
    help,
    pointer,
    progress,
    wait,
    cell,
    crosshair,
    text,
    vertical_text,
    alias,
    copy,
    move,
    no_drop,
    not_allowed,
    grab,
    grabbing,
    e_resize,
    n_resize,
    ne_resize,
    nw_resize,
    s_resize,
    se_resize,
    sw_resize,
    w_resize,
    ew_resize,
    ns_resize,
    nesw_resize,
    nwse_resize,
    col_resize,
    row_resize,
    all_scroll,
    zoom_in,
    zoom_out,
};

pub const MouseButton = enum {
    left,
    right,
    middle,
    back,
    forward,
};

/// See https://www.usb.org/sites/default/files/hut1_7.pdf
pub const Key = enum(u8) {
    a = 1,
    b,
    c,
    d,
    e,
    f,
    g,
    h,
    i,
    j,
    k,
    l,
    m,
    n,
    o,
    p,
    q,
    r,
    s,
    t,
    u,
    v,
    w,
    x,
    y,
    z,
    @"1",
    @"2",
    @"3",
    @"4",
    @"5",
    @"6",
    @"7",
    @"8",
    @"9",
    @"0",
    enter,
    escape,
    backspace,
    tab,
    space,
    minus,
    equals,
    left_bracket,
    right_bracket,
    backslash,
    semicolon,
    apostrophe,
    grave,
    comma,
    dot,
    slash,
    caps_lock,
    f1,
    f2,
    f3,
    f4,
    f5,
    f6,
    f7,
    f8,
    f9,
    f10,
    f11,
    f12,
    print_screen,
    scroll_lock,
    pause,
    insert,
    home,
    page_up,
    delete,
    end,
    page_down,
    right,
    left,
    down,
    up,
    num_lock,
    kp_slash,
    kp_star,
    kp_minus,
    kp_plus,
    kp_enter,
    kp_1,
    kp_2,
    kp_3,
    kp_4,
    kp_5,
    kp_6,
    kp_7,
    kp_8,
    kp_9,
    kp_0,
    kp_dot,
    iso_backslash,
    application,
    kp_equals,
    f13,
    f14,
    f15,
    f16,
    f17,
    f18,
    f19,
    f20,
    f21,
    f22,
    f23,
    f24,
    kp_comma,
    international1,
    international2,
    international3,
    international4,
    international5,
    lang1,
    lang2,
    left_control,
    left_shift,
    left_alt,
    left_gui,
    right_control,
    right_shift,
    right_alt,
    right_gui,
    _,
};

fn assertFeature(feature: anytype) void {
    if (!@field(build_options, @tagName(feature))) {
        @compileError("feature '" ++ @tagName(feature) ++ "' is disabled");
    }
}

test {
    _ = display;
    _ = input_state;
}
