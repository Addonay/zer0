//! Windows running `App` views: `Application` owns the platform connection and
//! the loop, `WindowHost(App)` binds one window and its swapchain to one
//! `UiRuntime(App)`, including IME, clipboard, drag and drop, accessibility
//! and frame pacing.
const std = @import("std");
const os = @import("../os/root.zig");
const core = @import("../core/root.zig");
const ui = @import("../ui/root.zig");
const gpu = @import("gpu");
const renderer_mod = @import("../renderer/root.zig");
const vk = @import("gpu").vulkan;
const runtime_mod = @import("runtime.zig");
const materials_mod = @import("materials.zig");
const access_host = @import("access_host.zig");
const device_host = @import("device_host.zig");
const profile_mod = @import("profile.zig");
const platform = @import("platform.zig");
const services = @import("services.zig");
const printTrace = platform.printTrace;
const reactive = @import("../reactive/root.zig");

/// One process's windows. Each window has its own `App`, runtime and GPU
/// device; they share the event loop and one reactive graph, so a cell made
/// on `graph` (or by one window and passed to another) feeds every window
/// that reads it. Cells an `App` makes in `init` and its hooks belong to its
/// window and are freed when it closes; make cells that outlive a window on
/// `graph` before opening it.
pub const Application = struct {
    allocator: std.mem.Allocator,
    io: std.Io,
    platform: *os.Platform,
    windows: std.ArrayList(*AppWindow) = .empty,
    graph: *reactive.Graph,
    /// Effects that failed, in any window.
    effect_failures: u64 = 0,
    /// Custom shader materials every window compiles, by `MaterialId`.
    materials: std.ArrayList(materials_mod.MaterialDesc) = .empty,

    pub const Options = struct {
        /// Desktop-file id, for windows that do not name one.
        app_id: []const u8 = "zer0",
        backend: ?os.Backend = null,
    };

    pub fn init(allocator: std.mem.Allocator, io: std.Io, options: Options) !*Application {
        const plat = try os.Platform.init(.{ .allocator = allocator, .app_id = options.app_id, .backend = options.backend });
        errdefer plat.deinit();
        const graph = try allocator.create(reactive.Graph);
        errdefer allocator.destroy(graph);
        graph.* = reactive.Graph.init(allocator);
        errdefer graph.deinit();
        const self = try allocator.create(Application);
        self.* = .{ .allocator = allocator, .io = io, .platform = plat, .graph = graph };
        graph.setErrorHandler(self, onGraphError);
        return self;
    }

    pub fn deinit(self: *Application) void {
        while (self.windows.pop()) |w| w.vtable.destroy(w);
        self.windows.deinit(self.allocator);
        self.graph.deinit();
        self.allocator.destroy(self.graph);
        self.materials.deinit(self.allocator);
        self.platform.deinit();
        self.allocator.destroy(self);
    }

    fn onGraphError(raw: ?*anyopaque, node: reactive.ids.NodeId, err: anyerror) void {
        const self: *Application = @ptrCast(@alignCast(raw.?));
        self.effect_failures += 1;
        std.log.scoped(.zer0).warn("{s} failed: {s}", .{ self.graph.getDebugName(node) orelse "effect", @errorName(err) });
    }

    /// Open a window hosting `App`, before `run` or at any time from inside
    /// it. `init_ctx` goes to `App.initWith`; pass `{}` for `App.init`. The
    /// result is valid until the window closes.
    pub fn open(self: *Application, comptime App: type, init_ctx: anytype, options: runtime_mod.WindowOptions) !*AppWindow {
        try self.windows.ensureUnusedCapacity(self.allocator, 1);
        const host = try WindowHost(App).create(self, init_ctx, options);
        self.windows.appendAssumeCapacity(&host.handle);
        errdefer {
            _ = self.windows.pop();
            host.destroy();
        }
        if (@hasDecl(App, "onWindowOpen")) try host.runtime.app.onWindowOpen(&host.handle);
        return &host.handle;
    }

    /// A custom shader material for every window, open
    /// now or later. `desc.fragment` must outlive the application.
    pub fn registerMaterial(self: *Application, desc: materials_mod.MaterialDesc) !materials_mod.MaterialId {
        if (self.materials.items.len >= materials_mod.window_ids_start) return error.TooManyMaterials;
        const id: materials_mod.MaterialId = @fromBackingInt(@as(u16, @intCast(self.materials.items.len)));
        try self.materials.append(self.allocator, desc);
        errdefer _ = self.materials.pop();
        for (self.windows.items) |w| try w.vtable.register_material(w, id, desc);
        return id;
    }

    pub fn find(self: *const Application, id: os.WindowId) ?*AppWindow {
        for (self.windows.items) |w| if (w.window.id == id) return w;
        return null;
    }

    /// Close every window without asking, which ends `run`.
    pub fn quit(self: *Application) void {
        for (self.windows.items) |w| w.close();
    }

    /// Handle events and draw until the last window is closed.
    pub fn run(self: *Application) !void {
        _ = self.reap();
        var wait_ns: ?u64 = 0;
        while (self.windows.items.len > 0) {
            self.platform.pump(wait_ns);
            while (self.platform.next()) |event| try self.route(event);
            wait_ns = null;
            // Windows opened by a tick are at the end and get theirs too.
            var i: usize = 0;
            while (i < self.windows.items.len) : (i += 1) {
                const w = self.windows.items[i];
                if (w.closing) continue;
                const due = w.vtable.tick(w) catch |err| {
                    if (!self.desktopEnds()) return err;
                    wait_ns = 0;
                    break;
                };
                if (due) |ns| wait_ns = @min(wait_ns orelse ns, ns);
            }
            if (self.reap()) wait_ns = 0;
        }
    }

    /// Drawing is the first to fail when the desktop goes away, as it has a
    /// connection of its own. See whether that is why.
    fn desktopEnds(self: *Application) bool {
        const patience_ns = 300 * std.time.ns_per_ms;
        const start = self.platform.now();
        while (self.platform.now() - start < patience_ns) {
            self.platform.pump(20 * std.time.ns_per_ms);
            if (self.platform.isGone()) return true;
        }
        return false;
    }

    /// An event of one window goes there; display, theme, clipboard, wake and
    /// descriptor events go to all.
    fn route(self: *Application, event: os.Event) !void {
        if (event.window != .none) {
            const w = self.find(event.window) orelse return;
            if (!w.closing) try w.vtable.handle(w, event);
            return;
        }
        var i: usize = 0;
        while (i < self.windows.items.len) : (i += 1) {
            const w = self.windows.items[i];
            if (!w.closing) try w.vtable.handle(w, event);
        }
        // Every window has heard of it, and there is nothing to ask the user.
        if (event.data == .desktop_gone) self.quit();
    }

    /// Destroy closed windows. True when there were any.
    fn reap(self: *Application) bool {
        var any = false;
        var i: usize = 0;
        while (i < self.windows.items.len) {
            const w = self.windows.items[i];
            if (!w.closing) {
                i += 1;
                continue;
            }
            any = true;
            _ = self.windows.orderedRemove(i);
            w.vtable.destroy(w);
        }
        return any;
    }
};

/// An open window, whatever `App` it hosts. An `App` gets its own through
/// `pub fn onWindowOpen(self: *App, window: *zer0.AppWindow) !void`.
pub const AppWindow = struct {
    application: *Application,
    /// Title, size, mode, icon, drags and everything else about the window.
    window: *os.Window,
    closing: bool = false,
    vtable: *const VTable,

    const VTable = struct {
        handle: *const fn (*AppWindow, os.Event) anyerror!void,
        /// Draw when due; returns how long the window can wait, null for ever.
        tick: *const fn (*AppWindow) anyerror!?u64,
        repaint: *const fn (*AppWindow) void,
        destroy: *const fn (*AppWindow) void,
        register_material: *const fn (*AppWindow, materials_mod.MaterialId, materials_mod.MaterialDesc) anyerror!void,
    };

    /// Close without asking `App.onCloseRequested`. The window goes away once
    /// the current event is handled.
    pub fn close(self: *AppWindow) void {
        self.closing = true;
    }

    /// Draw a frame even though no state changed.
    pub fn repaint(self: *AppWindow) void {
        self.vtable.repaint(self);
    }

    pub fn title(self: *const AppWindow) []const u8 {
        return self.window.title();
    }

    pub fn setTitle(self: *AppWindow, text: []const u8) void {
        self.window.setTitle(text);
    }

    pub fn mode(self: *const AppWindow) os.WindowMode {
        return self.window.mode();
    }

    pub fn setMode(self: *AppWindow, m: os.WindowMode) void {
        self.window.setMode(m);
    }

    /// Maximise, or restore when maximised.
    pub fn toggleMaximize(self: *AppWindow) void {
        self.window.setMode(if (self.window.mode() == .maximized) .normal else .maximized);
    }

    /// True when the app draws the frame (`custom_chrome`), so its view
    /// needs a title bar (`View.titleBar`).
    pub fn drawsFrame(self: *const AppWindow) bool {
        return self.window.clientDecorated();
    }

    /// The hosted application, or null when it is not an `App`.
    pub fn as(self: *AppWindow, comptime App: type) ?*App {
        const Host = WindowHost(App);
        if (self.vtable != &Host.vtable) return null;
        const host: *Host = @alignCast(@fieldParentPtr("handle", self));
        return &host.runtime.app;
    }
};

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

pub fn WindowHost(comptime App: type) type {
    return struct {
        const Self = @This();
        const RuntimeT = runtime_mod.UiRuntime(App);

        handle: AppWindow,
        options: runtime_mod.WindowOptions,
        ctx: vk.Context,
        dev: gpu.Device,
        surface: vk.WindowSwapchain,
        runtime: *RuntimeT,
        clip_bridge: ClipboardBridge,
        services_bridge: services.OsBridge,
        a11y_arena: std.heap.ArenaAllocator,
        a11y_stamp: ?u64 = null,
        /// `ZER0_PROFILE`: the runtime adds its phases, the host events,
        /// upload and submit, and prints a line per presented frame.
        profile: ?profile_mod.Profile = null,
        physical: os.PixelSize,
        /// The compositor paces us with frame callbacks (Wayland), so frames
        /// are drawn on `.frame` and the swapchain may use mailbox.
        paced: bool,
        /// With `paced`, true once the compositor asked for the next frame.
        frame_ready: bool = true,
        ime_enabled: bool = false,
        pointer_pos: core.geometry.Point = core.geometry.Point.zero,
        pointer_inside: bool = false,
        active_touches: std.StaticBitSet(256) = .empty,
        touch_positions: [256]core.geometry.Point = @splat(core.geometry.Point.zero),
        last_cursor: ui.props.CursorShape = .default,
        start: std.Io.Timestamp,
        last: std.Io.Timestamp,

        const vtable: AppWindow.VTable = .{ .handle = handleEvent, .tick = tick, .repaint = repaint, .destroy = destroyHandle, .register_material = registerMaterial };

        fn registerMaterial(handle: *AppWindow, id: materials_mod.MaterialId, desc: materials_mod.MaterialDesc) anyerror!void {
            const self: *Self = @alignCast(@fieldParentPtr("handle", handle));
            try self.runtime.registerMaterialAt(id, desc);
        }

        /// What a view's title bar asks of this window.
        const window_ops: @import("widget_host.zig").WindowOps.VTable = .{
            .startMove = struct {
                fn f(ctx: *anyopaque) void {
                    ofOps(ctx).handle.window.startMove();
                }
            }.f,
            .startResize = struct {
                fn f(ctx: *anyopaque, edge: os.ResizeEdge) void {
                    ofOps(ctx).handle.window.startResize(edge);
                }
            }.f,
            .showMenu = struct {
                fn f(ctx: *anyopaque, at: core.geometry.Point) void {
                    ofOps(ctx).handle.window.showWindowMenu(.{ .x = at.x, .y = at.y });
                }
            }.f,
            .mode = struct {
                fn f(ctx: *anyopaque) os.WindowMode {
                    return ofOps(ctx).handle.window.mode();
                }
            }.f,
            .setMode = struct {
                fn f(ctx: *anyopaque, m: os.WindowMode) void {
                    ofOps(ctx).handle.window.setMode(m);
                }
            }.f,
            .drawsFrame = struct {
                fn f(ctx: *anyopaque) bool {
                    return ofOps(ctx).handle.window.clientDecorated();
                }
            }.f,
            .close = struct {
                fn f(ctx: *anyopaque) void {
                    const self = ofOps(ctx);
                    // As the system's close button: the app may say no.
                    if (self.runtime.handleCloseRequested() catch true) self.handle.closing = true;
                }
            }.f,
            .setTitle = struct {
                fn f(ctx: *anyopaque, text: []const u8) void {
                    ofOps(ctx).handle.window.setTitle(text);
                }
            }.f,
        };

        fn ofOps(ctx: *anyopaque) *Self {
            return @ptrCast(@alignCast(ctx));
        }

        fn create(application: *Application, init_ctx: anytype, options: runtime_mod.WindowOptions) !*Self {
            if (options.width == 0 or options.height == 0) return error.InvalidSize;
            const allocator = application.allocator;
            const io = application.io;
            const plat = application.platform;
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
                .mode = options.mode,
                .visible = options.visible,
                .parent = options.parent,
                .icon = options.icon,
                .blur_behind = options.blur_behind,
                .corner_radius = options.corner_radius,
            });
            errdefer window.destroy();
            const native = try platform.nativeSurface(window);

            const self = try allocator.create(Self);
            errdefer allocator.destroy(self);
            const now = std.Io.Clock.awake.now(io);
            self.* = .{
                .handle = .{ .application = application, .window = window, .vtable = &vtable },
                .options = options,
                .ctx = undefined,
                .dev = undefined,
                .surface = undefined,
                .runtime = undefined,
                .clip_bridge = .{ .plat = plat },
                .services_bridge = .{ .plat = plat, .window = window },
                .a11y_arena = .init(allocator),
                .physical = window.pixelSize(),
                .paced = plat.backend() == .wayland,
                .start = now,
                .last = now,
            };
            try self.initGpu(allocator, native);
            errdefer self.deinitGpu();

            // The app is built in there, and may already ask for things of its
            // window, such as a place on the screen.
            if (@hasDecl(App, "connect")) App.connect(init_ctx, &self.handle);
            const logical = window.logicalSize();
            const runtime = try RuntimeT.createInGraph(allocator, io, &self.dev, 1, core.geometry.Size.init(logical.width, logical.height), init_ctx, application.graph);
            self.runtime = runtime;
            errdefer runtime.destroy();
            runtime.handle_core.connect(plat, wakePlatform);
            for (application.materials.items, 0..) |desc, i| try runtime.registerMaterialAt(@fromBackingInt(@as(u16, @intCast(i))), desc);
            // Pictures decoded before the first frame are uploaded for the
            // swapchain's colour space, which is known now.
            runtime.last_target_is_srgb = @import("scene_prep.zig").isSrgbFormat(self.surface.color_format);
            runtime.inspector.enabled = options.inspector;
            if (options.profile) {
                self.profile = profile_mod.Profile.init(io);
                runtime.profile = &self.profile.?;
            }
            if (options.system_fallback) _ = try runtime.text.loadSystemFonts(io);
            runtime.fields.set_clip_ctx = &self.clip_bridge;
            runtime.fields.set_clip_fn = ClipboardBridge.setText;
            runtime.fields.request_clip_fn = ClipboardBridge.requestPaste;
            runtime.fields.set_primary_fn = ClipboardBridge.setPrimary;
            runtime.fields.request_primary_fn = ClipboardBridge.requestPrimaryPaste;
            runtime.services.bridge = self.services_bridge.bridge();
            runtime.w9.window = .{ .ctx = self, .vtable = &window_ops };

            try runtime.handleSystemThemeChanged(plat.theme());
            try runtime.handleAppearanceChanged(plat.appearance(), options.reduce_motion);
            // Screen readers see the semantic tree through the platform bridge,
            // republished whenever the snapshot or the focused field changes.
            if (plat.accessibility() != null) runtime.host.a11y.platform_status = .platform_connected;
            for (options.initial_motions) |req| {
                if (!try runtime.startSpringOn(req)) return error.MotionTargetNotFound;
            }
            std.debug.print("zer0 {s} / Vulkan / {s}\n", .{ @tagName(native), self.ctx.device_label() });
            return self;
        }

        fn wakePlatform(raw: *anyopaque) void {
            const plat: *os.Platform = @ptrCast(@alignCast(raw));
            plat.wake();
        }

        /// The Vulkan instance and device, the window's swapchain, and the
        /// `gpu.Device` on them. At window creation and after a device loss.
        fn initGpu(self: *Self, allocator: std.mem.Allocator, native: anytype) !void {
            self.ctx = try vk.Context.init(switch (native) {
                .x11 => .x11,
                .wayland => .wayland,
            }, .any);
            errdefer self.ctx.deinit();
            self.surface = try vk.WindowSwapchain.init(&self.ctx, native, self.physical.width, self.physical.height, .{
                .transparent = self.options.transparent,
                .linear_blending = self.options.linear_blending,
                .externally_paced = self.paced,
            });
            errdefer self.surface.deinit();
            var backend = self.ctx.device_options();
            // Each draw takes up to two sets, and draws past the limit are skipped.
            backend.vulkan.descriptor_set_capacity = 16 * 1024;
            self.dev = try gpu.Device.init(allocator, .{
                .backend = backend,
                .defaults = .{ .color_format = self.surface.color_format, .depth_format = .depth },
            });
        }

        fn deinitGpu(self: *Self) void {
            self.ctx.wait_idle();
            self.dev.deinit();
            self.surface.deinit();
            self.ctx.deinit();
        }

        /// The GPU device was lost (a driver reset, the GPU removed, a hung
        /// submission): rebuild the device and swapchain and everything the
        /// runtime drew with. The app and its state carry on as they were.
        fn recoverDevice(self: *Self) !void {
            device_host.releaseGpu(self.runtime);
            self.deinitGpu();
            try self.initGpu(self.handle.application.allocator, try platform.nativeSurface(self.handle.window));
            try device_host.adoptGpu(self.runtime, &self.dev);
            self.frame_ready = true;
            self.runtime.forgetShown();
            if (self.options.trace) std.debug.print("DEVICE recovered resets={d} on {s}\n", .{ self.runtime.stats.device_resets, self.ctx.device_label() });
        }

        fn destroy(self: *Self) void {
            const allocator = self.handle.application.allocator;
            if (self.ime_enabled) self.handle.window.setTextInput(null);
            self.runtime.fields.set_clip_ctx = null;
            self.runtime.services.bridge = null;
            self.runtime.w9.window = null;
            self.runtime.destroy();
            self.deinitGpu();
            self.a11y_arena.deinit();
            self.handle.window.destroy();
            allocator.destroy(self);
        }

        fn destroyHandle(handle: *AppWindow) void {
            const self: *Self = @alignCast(@fieldParentPtr("handle", handle));
            self.destroy();
        }

        fn repaint(handle: *AppWindow) void {
            const self: *Self = @alignCast(@fieldParentPtr("handle", handle));
            self.runtime.forgetShown();
        }

        /// Runs one event through the runtime and brings the window's input
        /// method and pointer in line with the result.
        fn handleEvent(handle: *AppWindow, event: os.Event) anyerror!void {
            const self: *Self = @alignCast(@fieldParentPtr("handle", handle));
            const runtime = self.runtime;
            const window = handle.window;
            if (@hasDecl(App, "onNativeEvent")) try runtime.app.onNativeEvent(window, event);
            const events_t = profile_mod.mark(runtime.profile);
            defer profile_mod.add(runtime.profile, .events, events_t);
            try self.dispatch(event);
            if (handle.closing) return;
            self.syncTextInput();
            self.syncCursor();

            if (self.options.trace and (runtime.stats.actions_dispatched > 0 or runtime.stats.drags_started > 0 or runtime.stats.drags_cancelled > 0 or runtime.stats.scroll_events > 0)) {
                printTrace(runtime);
            }
        }

        fn syncCursor(self: *Self) void {
            const wanted = self.runtime.cursorShape();
            if (wanted == self.last_cursor) return;
            self.handle.window.setCursor(platform.mapCursor(wanted));
            self.last_cursor = wanted;
        }

        /// Tell the input method where text goes now, when that changed.
        fn syncTextInput(self: *Self) void {
            const runtime = self.runtime;
            const window = self.handle.window;
            if (!runtime.ime_state_changed and !(self.ime_enabled and runtime.ime_area_dirty)) return;
            runtime.ime_state_changed = false;
            runtime.ime_area_dirty = false;
            if (runtime.takesText()) {
                window.setTextInput(runtime.focusedInputImeOptions() orelse os.TextInputState{});
                self.ime_enabled = true;
            } else if (self.ime_enabled) {
                window.setTextInput(null);
                self.ime_enabled = false;
            }
        }

        fn dispatch(self: *Self, event: os.Event) !void {
            const runtime = self.runtime;
            const mods = self.handle.application.platform.modifiers();
            const event_ts_ns: i64 = @intCast(@max(0, self.start.durationTo(std.Io.Clock.awake.now(self.handle.application.io)).toNanoseconds()));
            switch (event.data) {
                .close_requested => if (try runtime.handleCloseRequested()) {
                    if (self.options.trace) printTrace(runtime);
                    self.handle.closing = true;
                    return;
                },
                .visible => runtime.forgetShown(),
                .frame => {
                    self.frame_ready = true;
                    // Without pacing it is only sent for a picture that got lost.
                    if (!self.paced) runtime.forgetShown();
                    runtime.needs_paint = runtime.needs_paint or self.options.frame_limit != null;
                },
                .resized => |r| {
                    self.physical = r.pixels;
                    runtime.setViewport(core.geometry.Size.init(r.logical.width, r.logical.height));
                    runtime.forgetShown();
                    try self.osEvent(event);
                },
                .pointer_enter, .pointer_motion => |p| {
                    self.pointer_inside = true;
                    self.pointer_pos = core.geometry.Point.init(p.x, p.y);
                    try runtime.handlePointer(.{
                        .kind = .move,
                        .position = self.pointer_pos,
                        .in_window = true,
                        .shift = mods.shift,
                        .ctrl = mods.ctrl,
                        .alt = mods.alt,
                        .super = mods.super,
                        .timestamp_ns = event_ts_ns,
                    });
                },
                .pointer_leave => {
                    self.pointer_inside = false;
                    runtime.handlePointerLeave();
                },
                .focus => |focused| {
                    if (focused) runtime.handleWindowFocused() else {
                        self.active_touches = .empty;
                        runtime.handleWindowUnfocused();
                    }
                    try self.osEvent(event);
                },
                .pointer_button => |b| {
                    self.pointer_pos = core.geometry.Point.init(b.x, b.y);
                    if (b.down) self.pointer_inside = true;
                    try runtime.handlePointer(.{
                        .kind = if (b.down) .down else .up,
                        .position = self.pointer_pos,
                        .button = platform.mapMouseButton(b.button),
                        .clicks = b.clicks,
                        .in_window = b.down or self.pointer_inside,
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
                    var steps_x = s.steps_x;
                    var steps_y = s.steps_y;
                    if (mods.shift and dx == 0) {
                        dx = dy;
                        dy = 0;
                        steps_x = steps_y;
                        steps_y = 0;
                    }
                    if (dx != 0 or dy != 0 or s.phase == .stop) try runtime.handlePointer(.{
                        .kind = .wheel,
                        .position = self.pointer_pos,
                        .wheel_dx = dx,
                        .wheel_dy = dy,
                        .wheel_source = switch (s.source) {
                            .finger => .finger,
                            .continuous => .continuous,
                            else => .wheel,
                        },
                        .wheel_stop = s.phase == .stop,
                        .wheel_steps_x = steps_x,
                        .wheel_steps_y = steps_y,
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
                    const was_active = self.active_touches.isSet(id);
                    switch (t.phase) {
                        .down, .move => {
                            self.active_touches.set(id);
                            self.touch_positions[id] = pt;
                        },
                        .up, .cancel => self.active_touches.unset(id),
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
                        self.pointer_pos = pt;
                        self.pointer_inside = t.phase != .cancel;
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
                    self.pointer_pos = pt;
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
                .drag_finished => |action| {
                    // The press that started the drag never sees its release.
                    self.pointer_inside = false;
                    try runtime.handlePointer(.{ .kind = .cancel, .position = self.pointer_pos, .in_window = false, .timestamp_ns = event_ts_ns });
                    try runtime.handleDragFinished(action);
                },
                .clipboard_data => |c| if (c.request == self.clip_bridge.pending) {
                    self.clip_bridge.pending = 0;
                    if (c.bytes) |bytes| try runtime.handlePasteText(bytes);
                } else try self.osEvent(event),
                .file_dialog, .open_result, .notification => if (!try services.handleEvent(runtime, event)) try self.osEvent(event),
                .display_added, .display_removed, .display_changed, .window_display => try runtime.handleDisplayEvent(event),
                .clipboard_changed => |target| try runtime.handleClipboardChanged(target),
                .theme_changed => |theme| try runtime.handleSystemThemeChanged(theme),
                .appearance_changed => |a| try runtime.handleAppearanceChanged(a, self.options.reduce_motion),
                .delete_surrounding => |d| try runtime.handleDeleteSurrounding(d),
                .accessibility => |req| {
                    const verdict = try runtime.handleAccessibilityRequest(req);
                    if (self.options.trace) std.debug.print("A11Y {s} node={x} {s}\n", .{ @tagName(req.action), req.node, @tagName(verdict) });
                },
                .text => |text| if (!mods.ctrl and !mods.super) try runtime.handleText(text),
                .preedit => |p| try runtime.handlePreeditText(p.text, .{
                    std.math.lossyCast(u16, p.cursor_begin orelse @as(u32, @intCast(p.text.len))),
                    std.math.lossyCast(u16, p.cursor_end orelse @as(u32, @intCast(p.text.len))),
                }),
                .key => |k| {
                    if (k.down and !k.repeat and k.key == .escape) {
                        const busy = runtime.drag.mount.isValid() or runtime.isComposing() or runtime.hasOpenOverlay();
                        if (!busy and self.options.escape_quits) {
                            if (self.options.trace) printTrace(runtime);
                            self.handle.closing = true;
                            return;
                        }
                    }
                    if (platform.translateKey(k, event_ts_ns)) |kev| try runtime.handleKey(kev);
                },
                else => try self.osEvent(event),
            }
        }

        /// Hand an event the runtime has no use for, a new size or a change of
        /// focus to
        /// `pub fn onOsEvent(self: *App, event: zer0.os.Event) !void`: wakes,
        /// watched descriptors, moves, mode and decoration changes, raw
        /// relative motion, and service answers no request here waits for.
        /// It asks for no repaint; state the app changes schedules its own.
        fn osEvent(self: *Self, event: os.Event) !void {
            if (@hasDecl(App, "onOsEvent")) try self.runtime.app.onOsEvent(event);
        }

        fn tick(handle: *AppWindow) anyerror!?u64 {
            const self: *Self = @alignCast(@fieldParentPtr("handle", handle));
            const runtime = self.runtime;
            const window = handle.window;
            const plat = handle.application.platform;
            const io = handle.application.io;
            const now = std.Io.Clock.awake.now(io);
            const dt = @as(f64, @floatFromInt(@max(0, self.last.durationTo(now).toNanoseconds()))) / 1e9;
            self.last = now;

            if (@hasDecl(App, "onHostTick")) {
                try runtime.app.onHostTick(runtime, window, &self.ctx);
            }

            const turn: core.time.Instant = .fromNs(@intCast(@max(0, now.nanoseconds - self.start.nanoseconds)));
            try runtime.pump(turn);
            if (device_host.isLost(runtime)) try self.recoverDevice();

            const logical = window.logicalSize();
            const drawable = window.isVisible() and logical.width > 0 and logical.height > 0 and self.physical.width > 0 and self.physical.height > 0;
            const ready = !self.paced or self.frame_ready;
            // With a number of frames to show, each of them is a picture.
            if (self.options.frame_limit != null) runtime.needs_paint = true;
            if (drawable and ready) try runtime.announceFrame(turn);
            const active = runtime.wantsFrame();
            var presented = false;
            var skipped = false;
            if (drawable and (active or self.options.frame_limit != null) and ready) {
                const eff_scale: f64 = @as(f64, @floatFromInt(self.physical.width)) / @as(f64, logical.width);
                const sig: renderer_mod.gpu_renderer.TargetSignature = .{
                    .color_format = self.surface.color_format,
                    .depth_format = .depth,
                    .sample_count = 1,
                };
                // STRICT prepare-before-acquire: if prepare fails, NO swapchain image is acquired.
                const rel_ns: i64 = @intCast(@max(0, now.nanoseconds - self.start.nanoseconds));
                var prep = try runtime.prepareFrame(core.time.Instant.fromNs(rel_ns), dt, eff_scale, sig, self.physical.width, self.physical.height, self.options.clear_color);
                // It may look just like what is there: a handler ran that changed
                // nothing, or something out of sight moved.
                var fingerprint = prep.fingerprint();
                skipped = self.options.frame_limit == null and runtime.isShown(&prep, fingerprint);
                if (skipped) {
                    runtime.stats.frames_skipped += 1;
                    runtime.promoteCandidate();
                } else {
                    const acquired = self.surface.acquire(self.physical.width, self.physical.height) catch |err| switch (err) {
                        error.DeviceLost => {
                            runtime.discardCandidate();
                            try self.recoverDevice();
                            return 0;
                        },
                        else => return err,
                    };
                    if (acquired) |sc| {
                        // Verify the acquired extent matches the prepared candidate.
                        if (!runtime.candidateMatchesExtent(sc.width, sc.height)) {
                            runtime.stats.extent_mismatches += 1;
                            runtime.discardCandidate();
                            self.physical = .{ .width = sc.width, .height = sc.height };
                            const retry_scale: f64 = @as(f64, @floatFromInt(sc.width)) / @as(f64, logical.width);
                            prep = runtime.prepareFrame(core.time.Instant.fromNs(rel_ns), 0.0, retry_scale, sig, sc.width, sc.height, self.options.clear_color) catch |err| {
                                self.ctx.wait_idle();
                                self.surface.needs_recreate = true;
                                runtime.needs_paint = true;
                                return err;
                            };
                            if (!runtime.candidateMatchesExtent(sc.width, sc.height)) {
                                runtime.discardCandidate();
                                self.ctx.wait_idle();
                                self.surface.needs_recreate = true;
                                runtime.needs_paint = true;
                                self.frame_ready = true;
                                return 0;
                            }
                            // The retry replaced the prepared vertices and packets.
                            fingerprint = prep.fingerprint();
                        }
                        const upload_t = profile_mod.mark(runtime.profile);
                        runtime.uploadTextures();
                        profile_mod.add(runtime.profile, .upload, upload_t);
                        const submit_t = profile_mod.mark(runtime.profile);
                        const draws_before = runtime.renderer.stats.draws_emitted;
                        runtime.renderer.executePass(prep, .{ .swapchain = sc }, true);
                        // Only now it is sure that a picture goes there.
                        if (self.paced) window.requestFrame();
                        self.surface.present() catch |err| {
                            runtime.discardCandidate();
                            if (err != error.DeviceLost) return err;
                            try self.recoverDevice();
                            return 0;
                        };
                        presented = true;
                        runtime.stats.draws_emitted += (runtime.renderer.stats.draws_emitted - draws_before);
                        runtime.noteShown(fingerprint);
                        if (self.profile) |*p| {
                            p.add(.submit, submit_t);
                            var buf: [512]u8 = undefined;
                            var w = std.Io.File.stderr().writer(io, &buf);
                            p.finish(&w.interface, runtime.stats.frames_presented, runtime.host.tree.memoryStats().live_nodes);
                        }
                        if (self.options.lose_device_after == runtime.stats.frames_presented) self.dev.notifyLost(-4);
                        // Promote candidate -> displayed_snap ONLY after a successful present.
                        runtime.promoteCandidate();
                        if (self.options.trace) printTrace(runtime);
                        if (self.options.frame_limit == runtime.stats.frames_presented) {
                            std.debug.print("presented {d} frames at {d}x{d}\n", .{ runtime.stats.frames_presented, sc.width, sc.height });
                            if (self.options.trace) printTrace(runtime);
                            handle.closing = true;
                            return null;
                        }
                    } else {
                        runtime.discardCandidate();
                        runtime.needs_paint = true;
                    }
                }
                // A frame callback rides on a commit; without a present none comes.
                self.frame_ready = !self.paced or !presented;
            } else if (!active) {
                runtime.stats.idle_waits += 1;
            }

            // The view may have moved the focus, or the caret of a canvas.
            runtime.noteTyping();
            self.syncTextInput();
            self.syncCursor();

            if (plat.accessibility()) |bridge| {
                const stamp = runtime.accessStamp();
                if (runtime.host.a11y.has_published and self.a11y_stamp != stamp) {
                    self.a11y_stamp = stamp;
                    _ = self.a11y_arena.reset(.retain_capacity);
                    const nodes = try runtime.accessNodes(self.a11y_arena.allocator());
                    bridge.update(window, window.title(), runtime.host.a11y.snapshot_version, nodes) catch {};
                }
            } else runtime.host.a11y.platform_status = .in_process_only;
            access_host.flushAnnouncements(runtime, plat.accessibility(), window.id);

            const still_active = runtime.wantsFrame() or runtime.frameHookDue() or self.options.frame_limit != null;
            var wait_ns: ?u64 = if (!drawable or !still_active)
                null
            else if (self.paced and !self.frame_ready)
                // Wait for the compositor, but never forever if it stops calling back.
                100 * std.time.ns_per_ms
            else if (skipped)
                // Nothing waited for the screen, so an animation that does not
                // move a pixel yet must not go round and round.
                8 * std.time.ns_per_ms
            else
                0;
            if (runtime.nextWake(turn)) |due| wait_ns = @min(wait_ns orelse due, due);
            if (@hasDecl(App, "nextHostWaitNs")) {
                const tick_now: i64 = @intCast(std.Io.Clock.awake.now(io).nanoseconds);
                if (runtime.app.nextHostWaitNs(tick_now)) |hw| wait_ns = @min(wait_ns orelse hw, hw);
            }
            return wait_ns;
        }
    };
}
