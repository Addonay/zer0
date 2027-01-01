//! `zer0.os`: zer0's own window-system layer.
//!
//! One `Platform` per process owns the connection to the display server, an
//! event queue and the windows. The application drives it with a pull loop:
//!
//! ```zig
//! var plat = try os.Platform.init(.{ .allocator = gpa, .app_id = "dev.me.app" });
//! defer plat.deinit();
//! const win = try plat.createWindow(.{ .title = "Hello", .size = .{ .width = 640, .height = 480 } });
//! defer win.destroy();
//! while (true) {
//!     plat.pump(null); // sleep until something happens
//!     while (plat.next()) |ev| switch (ev.data) {
//!         .close_requested, .desktop_gone => return,
//!         .key => |k| if (k.down and k.key == .escape) return,
//!         else => {},
//!     };
//! }
//! ```
//!
//! Positions and sizes are logical points (`f32`); `Window.scale()` converts
//! to device pixels. Text and byte payloads in events stay valid until the
//! next `pump`. Every call except `Platform.wake` must happen on the thread
//! that created the platform.
//!
//! Backends: Wayland and X11 on Linux and the BSDs, chosen at runtime, plus a
//! headless backend for tests and servers. `ZER0_BACKEND=wayland|x11|headless`
//! overrides the choice.
const std = @import("std");
const builtin = @import("builtin");
pub const types = @import("types.zig");
const payload = @import("payload.zig");
pub const queue = @import("queue.zig");
pub const keymap = @import("linux/keymap.zig");
/// zer0's own D-Bus client, for portals, accessibility and input methods.
pub const dbus = @import("linux/dbus.zig");
const sys = @import("linux/sys.zig");
const system = @import("linux/system.zig");
const portal = @import("linux/portal.zig");
const atspi = @import("linux/atspi.zig");
const uri_list = @import("linux/uri_list.zig");
const wayland = @import("linux/wayland.zig");
const x11 = @import("linux/x11.zig");

pub const Key = types.Key;
pub const Modifiers = types.Modifiers;
pub const WindowId = types.WindowId;
pub const DisplayId = types.DisplayId;
pub const Backend = types.Backend;
pub const LogicalSize = types.LogicalSize;
pub const PixelSize = types.PixelSize;
pub const LogicalPoint = types.LogicalPoint;
pub const LogicalRect = types.LogicalRect;
pub const WindowMode = types.WindowMode;
pub const Decorations = types.Decorations;
pub const ResizeEdge = types.ResizeEdge;
pub const Cursor = types.Cursor;
pub const CursorImage = types.CursorImage;
pub const DataProvider = types.DataProvider;
pub const DragAction = types.DragAction;
pub const DragActions = types.DragActions;
pub const DragOptions = types.DragOptions;
pub const uriList = payload.uriList;
pub const Image = types.Image;
pub const PointerLock = types.PointerLock;
pub const MouseButton = types.MouseButton;
pub const ScrollSource = types.ScrollSource;
pub const ScrollPhase = types.ScrollPhase;
pub const TouchPhase = types.TouchPhase;
pub const GesturePhase = types.GesturePhase;
pub const TextPurpose = types.TextPurpose;
pub const TextInputState = types.TextInputState;
pub const PenTool = types.PenTool;
pub const PenPhase = types.PenPhase;
pub const PenEvent = types.PenEvent;
pub const ClipboardTarget = types.ClipboardTarget;
pub const ClipboardItem = types.ClipboardItem;
pub const ClipboardData = types.ClipboardData;
pub const DropPhase = types.DropPhase;
pub const DropEvent = types.DropEvent;
pub const Theme = types.Theme;
pub const Appearance = types.Appearance;
pub const PowerState = types.PowerState;
pub const PowerInfo = types.PowerInfo;
pub const DisplayOrientation = types.DisplayOrientation;
pub const DisplayMode = types.DisplayMode;
pub const Display = types.Display;
pub const NativeSurface = types.NativeSurface;
pub const WindowOptions = types.WindowOptions;
pub const Event = types.Event;
pub const ClickTracker = types.ClickTracker;
pub const EventQueue = queue.EventQueue;
pub const AccessRole = types.AccessRole;
pub const AccessStates = types.AccessStates;
pub const AccessValue = types.AccessValue;
pub const AccessText = types.AccessText;
pub const Politeness = types.Politeness;
pub const AccessNode = types.AccessNode;
pub const AccessRequest = types.AccessRequest;
/// The screen-reader bridge (AT-SPI2). See `Platform.accessibility`.
pub const Accessibility = atspi.Bridge;
pub const ServiceStatus = types.ServiceStatus;
pub const FileDialogKind = types.FileDialogKind;
pub const FileFilter = types.FileFilter;
pub const FileChoice = types.FileChoice;
pub const FileChoiceOption = types.FileChoiceOption;
pub const FileChoiceValue = types.FileChoiceValue;
pub const FileDialogOptions = types.FileDialogOptions;
pub const FileDialogResult = types.FileDialogResult;
pub const OpenHow = types.OpenHow;
pub const OpenResult = types.OpenResult;
pub const Notification = types.Notification;
pub const NotificationButton = types.NotificationButton;
pub const NotificationUrgency = types.NotificationUrgency;
pub const NotificationEvent = types.NotificationEvent;
pub const NotificationEventKind = types.NotificationEventKind;
pub const NotificationCloseReason = types.NotificationCloseReason;
pub const Inhibit = types.Inhibit;
/// The headless backend's stand-in desktop, see `Platform.fakeServices`.
pub const FakeServices = portal.Fake;
pub const text_mime = types.text_mime;
pub const uri_list_mime = types.uri_list_mime;

pub const Options = struct {
    allocator: std.mem.Allocator,
    /// Default `app_id` for windows that do not set one.
    app_id: []const u8 = "zer0",
    /// Force a backend. Null picks from the environment.
    backend: ?Backend = null,
    /// Who answers file dialogs, notifications and the like.
    services: Services = .auto,

    pub const Services = enum {
        /// The desktop over the session bus, or the fake on headless.
        auto,
        /// Always the session bus, also headless (tests with a fake portal).
        bus,
        /// Always `FakeServices`.
        fake,
    };
};

pub const InitError = error{ NoDisplay, OutOfMemory, BackendFailed, EventFdFailed };

/// Dispatch helper: call `name` on whichever backend object `impl` holds.
fn BackendUnion(comptime W: type, comptime X: type) type {
    return union(Backend) {
        wayland: *W,
        x11: *X,
        headless: void,
    };
}

pub const Platform = struct {
    allocator: std.mem.Allocator,
    app_id: []const u8,
    events: EventQueue,
    waker: sys.Waker,
    impl: BackendUnion(wayland.Platform, x11.Platform),
    windows: std.ArrayList(*Window) = .empty,
    next_window_id: u32 = 1,
    next_request: u32 = 1,
    watched: std.ArrayList(sys.fd_t) = .empty,
    poll_scratch: std.ArrayList(sys.pollfd) = .empty,
    system: system.System,
    /// File dialogs, opening, notifications and inhibiting.
    services: portal.Services,
    /// Modifier state as of the last key or modifier event.
    mods: Modifiers = .{},
    /// Clipboard contents set on the headless backend.
    headless_clipboard: [2]?payload.Payload = .{ null, null },
    a11y: ?*Accessibility = null,
    a11y_tried: bool = false,
    gone: bool = false,

    pub fn init(options: Options) InitError!*Platform {
        const self = try options.allocator.create(Platform);
        errdefer options.allocator.destroy(self);
        self.* = .{
            .allocator = options.allocator,
            .app_id = options.app_id,
            .events = .init(options.allocator),
            .waker = try sys.Waker.init(),
            .impl = .headless,
            .system = undefined,
            .services = undefined,
        };
        errdefer self.waker.deinit();
        errdefer self.events.deinit();
        const choice = options.backend orelse pickBackend() orelse return error.NoDisplay;
        self.impl = switch (choice) {
            .headless => .headless,
            .wayland => if (wayland.Platform.init(self)) |p| .{ .wayland = p } else |err| blk: {
                if (options.backend != null) return mapInit(err);
                // An explicit WAYLAND_DISPLAY that fails still leaves X11 (XWayland).
                const p = x11.Platform.init(self) catch |e2| return mapInit(e2);
                break :blk .{ .x11 = p };
            },
            .x11 => .{ .x11 = x11.Platform.init(self) catch |err| return mapInit(err) },
        };
        self.system = system.System.init(self.allocator);
        const fake = switch (options.services) {
            .auto => choice == .headless,
            .bus => false,
            .fake => true,
        };
        self.services = .init(self.allocator, &self.system.bus, .{ .ctx = self, .push = sinkPush, .arena = sinkArena }, self.app_id, fake);
        self.system.listener = .{ .ctx = self, .message = busMessage, .dropped = busDropped };
        return self;
    }

    fn sinkPush(ctx: *anyopaque, window: WindowId, data: Event.Data) void {
        const self: *Platform = @ptrCast(@alignCast(ctx));
        self.push(.{ .window = window, .data = data });
    }

    fn sinkArena(ctx: *anyopaque) std.mem.Allocator {
        const self: *Platform = @ptrCast(@alignCast(ctx));
        return self.events.payloadAllocator();
    }

    fn busMessage(ctx: *anyopaque, m: *const dbus.Message) void {
        const self: *Platform = @ptrCast(@alignCast(ctx));
        _ = self.services.handle(m);
    }

    fn busDropped(ctx: *anyopaque) void {
        const self: *Platform = @ptrCast(@alignCast(ctx));
        self.services.dropped();
    }

    fn mapInit(err: anyerror) InitError {
        return switch (err) {
            error.OutOfMemory => error.OutOfMemory,
            error.NoDisplay => error.NoDisplay,
            else => error.BackendFailed,
        };
    }

    fn pickBackend() ?Backend {
        if (sys.env("ZER0_BACKEND")) |name| {
            if (std.mem.eql(u8, name, "wayland")) return .wayland;
            if (std.mem.eql(u8, name, "x11")) return .x11;
            if (std.mem.eql(u8, name, "headless")) return .headless;
        }
        if (sys.env("WAYLAND_DISPLAY") != null or sys.env("WAYLAND_SOCKET") != null) return .wayland;
        if (sys.env("DISPLAY") != null) return .x11;
        return null;
    }

    pub fn deinit(self: *Platform) void {
        self.dropAccessibility();
        while (self.windows.items.len > 0) self.windows.items[self.windows.items.len - 1].destroy();
        self.windows.deinit(self.allocator);
        switch (self.impl) {
            .headless => {},
            inline else => |p| p.deinit(),
        }
        // The services go first and must not hear of the bus closing after.
        self.system.listener = null;
        self.services.deinit();
        self.system.deinit();
        for (&self.headless_clipboard) |*c| if (c.*) |*held| held.deinit();
        self.watched.deinit(self.allocator);
        self.poll_scratch.deinit(self.allocator);
        self.waker.deinit();
        self.events.deinit();
        const a = self.allocator;
        self.* = undefined;
        a.destroy(self);
    }

    pub fn backend(self: *const Platform) Backend {
        return std.meta.activeTag(self.impl);
    }

    /// The connection to the display server is lost, see `Event.desktop_gone`.
    pub fn isGone(self: *const Platform) bool {
        return self.gone;
    }

    // ---- events --------------------------------------------------------

    /// Read pending OS events into the queue. With events already queued this
    /// never blocks; otherwise it sleeps up to `timeout_ns` (null = forever)
    /// until input, a wake, a watched descriptor or a backend timer.
    pub fn pump(self: *Platform, timeout_ns: ?u64) void {
        self.events.recycle();
        const timeout: ?u64 = if (!self.events.isEmpty()) 0 else timeout_ns;
        const fds = &self.poll_scratch;
        fds.clearRetainingCapacity();
        fds.append(self.allocator, .{ .fd = self.waker.fd, .events = sys.POLL.IN, .revents = 0 }) catch {};
        for (self.watched.items) |fd| fds.append(self.allocator, .{ .fd = fd, .events = sys.POLL.IN, .revents = 0 }) catch {};
        const system_at = fds.items.len;
        if (self.system.fd()) |fd| fds.append(self.allocator, .{
            .fd = fd,
            .events = @as(i16, sys.POLL.IN) | @as(i16, if (self.system.wantsWrite()) sys.POLL.OUT else 0),
            .revents = 0,
        }) catch {};
        const a11y_at = fds.items.len;
        if (self.a11y) |b| fds.append(self.allocator, .{
            .fd = b.fd(),
            .events = @as(i16, sys.POLL.IN) | @as(i16, if (b.wantsWrite()) sys.POLL.OUT else 0),
            .revents = 0,
        }) catch {};
        const extra = fds.items;
        switch (self.impl) {
            .headless => _ = sys.pollFds(extra, timeout),
            inline else => |p| p.pump(timeout, extra),
        }
        const t = sys.nowNs();
        if (extra.len > 0 and sys.readable(extra[0]) and self.waker.drain()) {
            self.push(.{ .time_ns = t, .data = .wake });
        }
        if (extra.len > self.watched.items.len) for (extra[1..][0..self.watched.items.len]) |p| {
            if (sys.readable(p)) self.push(.{ .time_ns = t, .data = .{ .fd_ready = p.fd } });
        };
        if (system_at < a11y_at and system_at < extra.len and extra[system_at].revents != 0) {
            const before = self.system.appearance();
            self.system.dispatch();
            const after = self.system.appearance();
            if (after.theme != before.theme) self.push(.{ .time_ns = t, .data = .{ .theme_changed = after.theme } });
            if (!after.eql(before)) self.push(.{ .time_ns = t, .data = .{ .appearance_changed = after } });
        }
        if (self.a11y) |b| if (a11y_at < extra.len and extra[a11y_at].revents != 0) {
            b.service();
            if (b.broken) self.dropAccessibility();
        };
    }

    /// Next queued event, or null. `modifiers` is then as it was at that
    /// event, whatever was pressed since.
    pub fn next(self: *Platform) ?Event {
        const event = self.events.pop() orelse return null;
        switch (event.data) {
            .key => |k| self.mods = k.mods,
            .modifiers => |m| self.mods = m,
            else => {},
        }
        return event;
    }

    /// Append an event. Backends use this; tests use it to inject input on
    /// the headless backend.
    pub fn push(self: *Platform, event: Event) void {
        var e = event;
        if (e.time_ns == 0) e.time_ns = sys.nowNs();
        if (e.data == .desktop_gone) self.gone = true;
        if (e.window != .none) {
            if (self.findWindow(e.window)) |w| w.observe(e);
        }
        if (e.data == .focus) if (self.a11y) |b| b.windowFocus(e.window, e.data.focus);
        self.events.push(e);
    }

    // ---- accessibility ---------------------------------------------------

    /// The screen-reader bridge, connected on first use. Null when the
    /// desktop has no accessibility bus (or the connection was lost). Publish
    /// each window's tree with `Accessibility.update`; requests from
    /// assistive technologies arrive as `.accessibility` events.
    pub fn accessibility(self: *Platform) ?*Accessibility {
        if (self.a11y == null and !self.a11y_tried) {
            self.a11y_tried = true;
            self.a11y = Accessibility.connect(self) catch null;
        }
        return self.a11y;
    }

    fn dropAccessibility(self: *Platform) void {
        if (self.a11y) |b| b.deinit();
        self.a11y = null;
    }

    /// Wake a sleeping `pump` from any thread. The wake arrives as `.wake`.
    pub fn wake(self: *const Platform) void {
        self.waker.signal();
    }

    /// Wake `pump` when `fd` becomes readable; it reports `.fd_ready`.
    pub fn watchFd(self: *Platform, fd: sys.fd_t) !void {
        for (self.watched.items) |w| if (w == fd) return;
        try self.watched.append(self.allocator, fd);
    }

    pub fn unwatchFd(self: *Platform, fd: sys.fd_t) void {
        for (self.watched.items, 0..) |w, i| if (w == fd) {
            _ = self.watched.orderedRemove(i);
            return;
        };
    }

    /// Monotonic nanoseconds on the clock events use.
    pub fn now(_: *const Platform) u64 {
        return sys.nowNs();
    }

    // ---- windows ---------------------------------------------------------

    pub fn createWindow(self: *Platform, options: WindowOptions) !*Window {
        const win = try self.allocator.create(Window);
        errdefer self.allocator.destroy(win);
        const id: WindowId = @fromBackingInt(@intCast(self.next_window_id));
        self.next_window_id += 1;
        win.* = .{
            .platform = self,
            .id = id,
            .impl = .headless,
            .state = .{
                .logical = options.size,
                .pixels = .{ .width = @intFromFloat(@max(1, @round(options.size.width))), .height = @intFromFloat(@max(1, @round(options.size.height))) },
                .mode = options.mode,
                .visible = options.visible,
            },
        };
        try self.windows.append(self.allocator, win);
        errdefer _ = self.windows.pop();
        switch (self.impl) {
            .headless => {
                if (options.visible) {
                    self.push(.{ .window = id, .data = .{ .visible = true } });
                    self.push(.{ .window = id, .data = .{ .resized = .{ .logical = win.state.logical, .pixels = win.state.pixels, .scale = 1 } } });
                    self.push(.{ .window = id, .data = .frame });
                }
            },
            .wayland => |p| win.impl = .{ .wayland = try wayland.Window.create(p, win, options) },
            .x11 => |p| win.impl = .{ .x11 = try x11.Window.create(p, win, options) },
        }
        // The backend window cannot fail from here on.
        win.storeTitle(options.title) catch {};
        if (options.icon.len > 0) win.setIcon(options.icon) catch {};
        return win;
    }

    pub fn findWindow(self: *const Platform, id: WindowId) ?*Window {
        for (self.windows.items) |w| if (w.id == id) return w;
        return null;
    }

    // ---- displays and system state --------------------------------------

    /// Connected displays, primary first. Valid until the next `pump`.
    pub fn displays(self: *Platform) []const Display {
        return switch (self.impl) {
            .headless => &headless_displays,
            inline else => |p| p.displays(),
        };
    }

    pub fn display(self: *Platform, id: DisplayId) ?Display {
        for (self.displays()) |d| if (d.id == id) return d;
        return null;
    }

    pub fn primaryDisplay(self: *Platform) ?Display {
        const list = self.displays();
        return if (list.len > 0) list[0] else null;
    }

    pub fn theme(self: *Platform) Theme {
        return self.system.theme();
    }

    /// Theme, accent colour, contrast and motion preferences of the desktop.
    /// Changes arrive as `.appearance_changed`.
    pub fn appearance(self: *const Platform) Appearance {
        return self.system.appearance();
    }

    pub fn power(_: *Platform) PowerInfo {
        return system.power();
    }

    /// Preferred UI languages as BCP 47 tags, most preferred first. Caller
    /// frees with `freeLocales`.
    pub fn locales(_: *Platform, allocator: std.mem.Allocator) ![][]u8 {
        return system.locales(allocator);
    }

    pub fn freeLocales(_: *Platform, allocator: std.mem.Allocator, list: [][]u8) void {
        system.freeLocales(allocator, list);
    }

    pub fn modifiers(self: *const Platform) Modifiers {
        return self.mods;
    }

    // ---- desktop services ------------------------------------------------

    fn newRequest(self: *Platform) u32 {
        const req = self.next_request;
        self.next_request +%= 1;
        if (self.next_request == 0) self.next_request = 1;
        return req;
    }

    fn handleOf(self: *Platform, window: ?*Window, buf: []u8) []const u8 {
        _ = self;
        return if (window) |w| w.parentHandle(buf) else "";
    }

    /// Ask the user for files to open, a place to save, or a folder, with
    /// the desktop's own dialog (the XDG FileChooser portal). Returns at
    /// once; the answer comes later as a `.file_dialog` event carrying the
    /// returned request id, `failed` when no dialog can be shown. The
    /// options are copied.
    pub fn showFileDialog(self: *Platform, options: FileDialogOptions) u32 {
        const req = self.newRequest();
        var buf: [128]u8 = undefined;
        self.services.showFileDialog(req, options, self.handleOf(self.findWindow(options.parent), &buf));
        return req;
    }

    /// Close an open file dialog, or give up on an open request. Its event
    /// reports `cancelled` at once. False when it already finished.
    pub fn cancelRequest(self: *Platform, request: u32) bool {
        return self.services.cancel(request);
    }

    /// Open a link with the user's default application for it, through the
    /// OpenURI portal. A `file:` URI goes to `openPath`. Answered by an
    /// `.open_result` event with the returned id.
    pub fn openUri(self: *Platform, uri: []const u8, parent: ?*Window) u32 {
        if (std.ascii.startsWithIgnoreCase(uri, "file:")) {
            var stack: [8192]u8 = undefined;
            var fba: std.heap.FixedBufferAllocator = .init(&stack);
            if (uri_list.parse(fba.allocator(), uri)) |list| {
                if (list.paths.len == 1) return self.openPath(list.paths[0], .open, parent);
            } else |_| {}
        }
        const req = self.newRequest();
        var buf: [128]u8 = undefined;
        self.services.openUri(req, if (parent) |w| w.id else .none, uri, self.handleOf(parent, &buf));
        return req;
    }

    /// Open a local file or folder with its default application, or show
    /// it selected in the file manager. Answered by `.open_result`.
    pub fn openPath(self: *Platform, path: []const u8, how: OpenHow, parent: ?*Window) u32 {
        const req = self.newRequest();
        var buf: [128]u8 = undefined;
        self.services.openPath(req, if (parent) |w| w.id else .none, path, how, self.handleOf(parent, &buf));
        return req;
    }

    /// Show a desktop notification (org.freedesktop.Notifications, else the
    /// Notification portal). Clicks, closing and failure arrive as
    /// `.notification` events with the returned id. The notification is
    /// copied.
    pub fn notify(self: *Platform, notification: Notification) u32 {
        const id = self.newRequest();
        self.services.notify(id, notification);
        return id;
    }

    /// Take a notification down; `.notification` reports it `closed`.
    pub fn closeNotification(self: *Platform, id: u32) void {
        self.services.closeNotification(id);
    }

    /// The stand-in desktop of the headless backend (or `Options.services =
    /// .fake`): set what dialogs answer and see what was asked. Null when
    /// the real desktop answers.
    pub fn fakeServices(self: *Platform) ?*FakeServices {
        return if (self.services.fake) |*f| f else null;
    }

    /// With `fakeServices`: report a click on a notification, as a desktop
    /// would.
    pub fn fakeNotificationAction(self: *Platform, id: u32, action: []const u8, activation_token: ?[]const u8) void {
        if (self.services.fake != null) self.services.fakeActivate(id, action, activation_token);
    }

    // ---- clipboard -------------------------------------------------------

    /// Offer `items` (one per MIME type) on `target`. The bytes are copied.
    /// Plain text is offered under every name other clients ask for.
    pub fn setClipboard(self: *Platform, target: ClipboardTarget, items: []const ClipboardItem) !void {
        return self.setClipboardLazy(target, items, null);
    }

    /// `setClipboard` where items without bytes are made by `provider` when
    /// another client pastes them.
    pub fn setClipboardLazy(self: *Platform, target: ClipboardTarget, items: []const ClipboardItem, provider: ?DataProvider) !void {
        var fresh: payload.Payload = try .init(self.allocator, items, provider);
        switch (self.impl) {
            .headless => {
                const held = &self.headless_clipboard[@backingInt(target)];
                if (held.*) |*old| old.deinit();
                held.* = fresh;
            },
            inline else => |p| {
                errdefer fresh.deinit();
                try p.setClipboard(target, &fresh);
            },
        }
    }

    pub fn setClipboardText(self: *Platform, target: ClipboardTarget, text: []const u8) !void {
        return self.setClipboard(target, &.{.{ .mime = text_mime, .bytes = text }});
    }

    /// Ask for `target`'s contents as `mime`. The answer arrives later as a
    /// `.clipboard_data` event carrying the returned request id.
    pub fn readClipboard(self: *Platform, target: ClipboardTarget, mime: []const u8) u32 {
        const req = self.next_request;
        self.next_request +%= 1;
        if (self.next_request == 0) self.next_request = 1;
        switch (self.impl) {
            .headless => {
                const held = &self.headless_clipboard[@backingInt(target)];
                const bytes: ?[]const u8 = if (held.*) |*h| if (h.get(mime)) |b| self.events.dupe(b) else null else null;
                self.push(.{ .data = .{ .clipboard_data = .{ .request = req, .target = target, .mime = mime, .bytes = bytes } } });
            },
            inline else => |p| p.readClipboard(target, mime, req),
        }
        return req;
    }

    pub fn readClipboardText(self: *Platform, target: ClipboardTarget) u32 {
        return self.readClipboard(target, text_mime);
    }

    /// MIME types the current owner of `target` offers. Valid until the next
    /// `pump`.
    pub fn clipboardMimes(self: *Platform, target: ClipboardTarget) []const []const u8 {
        return switch (self.impl) {
            .headless => if (self.headless_clipboard[@backingInt(target)]) |*h| h.mimes.items else &.{},
            inline else => |p| p.clipboardMimes(target),
        };
    }
};

/// The display containing a point in desktop logical coordinates.
pub fn displayAt(list: []const Display, x: f32, y: f32) ?Display {
    for (list) |d| if (d.bounds.contains(x, y)) return d;
    return null;
}

/// The display that holds the largest part of a rectangle, or null when the
/// rectangle touches none.
pub fn displayForRect(list: []const Display, r: LogicalRect) ?Display {
    var best: ?Display = null;
    var best_area: f32 = 0;
    for (list) |d| {
        const w = @min(r.x + r.width, d.bounds.x + d.bounds.width) - @max(r.x, d.bounds.x);
        const h = @min(r.y + r.height, d.bounds.y + d.bounds.height) - @max(r.y, d.bounds.y);
        if (w <= 0 or h <= 0) continue;
        if (w * h > best_area) {
            best_area = w * h;
            best = d;
        }
    }
    return best;
}

/// Smallest rectangle covering every display.
pub fn desktopBounds(list: []const Display) LogicalRect {
    if (list.len == 0) return .{};
    var x0 = list[0].bounds.x;
    var y0 = list[0].bounds.y;
    var x1 = x0 + list[0].bounds.width;
    var y1 = y0 + list[0].bounds.height;
    for (list[1..]) |d| {
        x0 = @min(x0, d.bounds.x);
        y0 = @min(y0, d.bounds.y);
        x1 = @max(x1, d.bounds.x + d.bounds.width);
        y1 = @max(y1, d.bounds.y + d.bounds.height);
    }
    return .{ .x = x0, .y = y0, .width = x1 - x0, .height = y1 - y0 };
}

pub const isTextMime = payload.isText;

const headless_displays = [_]Display{.{
    .id = @fromBackingInt(@intCast(1)),
    .name = "HEADLESS-1",
    .description = "zer0 headless display",
    .bounds = .{ .width = 1920, .height = 1080 },
    .work_area = .{ .width = 1920, .height = 1080 },
    .pixels = .{ .width = 1920, .height = 1080 },
    .refresh_mhz = 60000,
    .primary = true,
}};

pub const Window = struct {
    platform: *Platform,
    id: WindowId,
    impl: BackendUnion(wayland.Window, x11.Window),
    state: State,
    title_text: std.ArrayList(u8) = .empty,
    drop_types: std.ArrayList([]u8) = .empty,
    /// What the window answers the drag over it.
    drop_action: DragAction = .copy,
    /// What `setInhibit` asked for, and how much of idle the backend keeps.
    inhibit: Inhibit = .{},
    native_idle: types.IdleInhibit = .unavailable,

    /// Live window state. Backends keep it current; `Platform.push` also
    /// folds every event in, so it is always consistent with the queue.
    pub const State = struct {
        logical: LogicalSize,
        pixels: PixelSize,
        scale: f32 = 1,
        position: LogicalPoint = .{},
        mode: WindowMode = .normal,
        visible: bool = false,
        focused: bool = false,
        display: DisplayId = .none,
        /// True when the application must draw the window frame itself.
        client_decorated: bool = false,
        pointer: ?LogicalPoint = null,
    };

    fn observe(self: *Window, e: Event) void {
        switch (e.data) {
            .resized => |r| {
                self.state.logical = r.logical;
                self.state.pixels = r.pixels;
                self.state.scale = r.scale;
            },
            .moved => |p| self.state.position = p,
            .mode => |m| self.state.mode = m,
            .visible => |v| self.state.visible = v,
            .focus => |f| self.state.focused = f,
            .window_display => |d| self.state.display = d,
            .decorations => |c| self.state.client_decorated = c,
            .pointer_enter, .pointer_motion => |p| self.state.pointer = p,
            .pointer_leave => self.state.pointer = null,
            else => {},
        }
    }

    pub fn destroy(self: *Window) void {
        if (self.platform.a11y) |b| b.removeWindow(self.id);
        if (self.inhibit.any()) self.platform.services.setInhibit(self.id, .{}, "", "");
        switch (self.impl) {
            .headless => {},
            inline else => |w| w.destroy(),
        }
        const plat = self.platform;
        for (plat.windows.items, 0..) |w, i| if (w == self) {
            _ = plat.windows.swapRemove(i);
            break;
        };
        self.clearDropTypes();
        self.drop_types.deinit(plat.allocator);
        self.title_text.deinit(plat.allocator);
        plat.allocator.destroy(self);
    }

    pub fn logicalSize(self: *const Window) LogicalSize {
        return self.state.logical;
    }

    pub fn pixelSize(self: *const Window) PixelSize {
        return self.state.pixels;
    }

    /// Device pixels per logical point (1.25, 1.5, 2 …).
    pub fn scale(self: *const Window) f32 {
        return self.state.scale;
    }

    pub fn isFocused(self: *const Window) bool {
        return self.state.focused;
    }

    pub fn isVisible(self: *const Window) bool {
        return self.state.visible;
    }

    pub fn mode(self: *const Window) WindowMode {
        return self.state.mode;
    }

    pub fn displayId(self: *const Window) DisplayId {
        return self.state.display;
    }

    /// True when the application must draw the window frame: the window has
    /// `Decorations.none`, or neither the system nor zer0.os can frame it
    /// (a Wayland compositor without server-side decorations, subsurfaces or
    /// shared memory). zer0.os's own Wayland frame counts as a system frame,
    /// so under it this is false.
    pub fn clientDecorated(self: *const Window) bool {
        return self.state.client_decorated;
    }

    pub fn nativeSurface(self: *Window) NativeSurface {
        return switch (self.impl) {
            .headless => .none,
            inline else => |w| w.nativeSurface(),
        };
    }

    fn call(self: *Window, comptime name: []const u8, args: anytype) void {
        switch (self.impl) {
            .headless => {},
            inline else => |w| @call(.auto, @field(@TypeOf(w.*), name), .{w} ++ args),
        }
    }

    pub fn title(self: *const Window) []const u8 {
        return self.title_text.items;
    }

    pub fn setTitle(self: *Window, text: []const u8) void {
        self.storeTitle(text) catch {};
        self.call("setTitle", .{text});
        if (self.platform.a11y) |b| b.setTitle(self.id, text) catch {};
    }

    fn storeTitle(self: *Window, text: []const u8) !void {
        try self.title_text.ensureTotalCapacity(self.platform.allocator, text.len);
        self.title_text.clearRetainingCapacity();
        self.title_text.appendSliceAssumeCapacity(text);
    }

    pub fn setSize(self: *Window, size: LogicalSize) void {
        if (self.impl == .headless) {
            self.platform.push(.{ .window = self.id, .data = .{ .resized = .{
                .logical = size,
                .pixels = .{ .width = @intFromFloat(@max(1, @round(size.width))), .height = @intFromFloat(@max(1, @round(size.height))) },
                .scale = 1,
            } } });
            return;
        }
        self.call("setSize", .{size});
    }

    pub fn setMinSize(self: *Window, size: ?LogicalSize) void {
        self.call("setMinSize", .{size});
    }

    pub fn setMaxSize(self: *Window, size: ?LogicalSize) void {
        self.call("setMaxSize", .{size});
    }

    /// Move the window (X11 only; Wayland compositors place windows).
    pub fn setPosition(self: *Window, pos: LogicalPoint) void {
        self.call("setPosition", .{pos});
    }

    pub fn setResizable(self: *Window, resizable: bool) void {
        self.call("setResizable", .{resizable});
    }

    pub fn setDecorations(self: *Window, decorations: Decorations) void {
        self.call("setDecorations", .{decorations});
    }

    pub fn setMode(self: *Window, m: WindowMode) void {
        if (self.impl == .headless) {
            self.platform.push(.{ .window = self.id, .data = .{ .mode = m } });
            return;
        }
        self.call("setMode", .{m});
    }

    pub fn setVisible(self: *Window, visible: bool) void {
        if (self.impl == .headless) {
            self.platform.push(.{ .window = self.id, .data = .{ .visible = visible } });
            return;
        }
        self.call("setVisible", .{visible});
    }

    pub fn setAlwaysOnTop(self: *Window, on_top: bool) void {
        self.call("setAlwaysOnTop", .{on_top});
    }

    pub fn setOpacity(self: *Window, opacity: f32) void {
        self.call("setOpacity", .{std.math.clamp(opacity, 0, 1)});
    }

    pub fn setCursor(self: *Window, cursor: Cursor) void {
        self.call("setCursor", .{cursor});
    }

    /// Show the application's own image as the pointer, until `setCursor`.
    /// The pixels are copied. `error.Unsupported` when the system cannot
    /// show one; the pointer then keeps its shape.
    pub fn setCursorImage(self: *Window, cursor: CursorImage) error{ InvalidImage, OutOfMemory, Unsupported }!void {
        try cursor.check();
        return switch (self.impl) {
            .headless => {},
            inline else => |w| w.setCursorImage(cursor),
        };
    }

    /// Give the window an icon for task bars and window switchers, in one or
    /// more sizes; the system picks. An empty list goes back to the icon of
    /// the application's desktop file (`app_id`). Wayland compositors without
    /// xdg-toplevel-icon always show that one.
    pub fn setIcon(self: *Window, images: []const Image) error{ InvalidImage, OutOfMemory }!void {
        for (images) |img| try img.check();
        return switch (self.impl) {
            .headless => {},
            inline else => |w| w.setIcon(images),
        };
    }

    pub fn setCursorVisible(self: *Window, visible: bool) void {
        self.call("setCursorVisible", .{visible});
    }

    /// Returns false when the system refused the lock.
    pub fn setPointerLock(self: *Window, lock: PointerLock) bool {
        return switch (self.impl) {
            .headless => true,
            inline else => |w| w.setPointerLock(lock),
        };
    }

    pub fn warpPointer(self: *Window, pos: LogicalPoint) void {
        self.call("warpPointer", .{pos});
    }

    /// Begin an interactive move; call from a pointer-press handler.
    pub fn startMove(self: *Window) void {
        self.call("startMove", .{});
    }

    /// Begin an interactive resize; call from a pointer-press handler.
    pub fn startResize(self: *Window, edge: ResizeEdge) void {
        self.call("startResize", .{edge});
    }

    /// Show the system window menu (Wayland) at a window position.
    pub fn showWindowMenu(self: *Window, pos: LogicalPoint) void {
        self.call("showWindowMenu", .{pos});
    }

    pub fn requestAttention(self: *Window) void {
        self.call("requestAttention", .{});
    }

    /// Raise and focus, when the system allows it.
    pub fn activate(self: *Window) void {
        self.call("activate", .{});
    }

    /// Enable the input method for a focused text field, update its caret,
    /// or pass null to disable it.
    pub fn setTextInput(self: *Window, state: ?TextInputState) void {
        self.call("setTextInput", .{state});
    }

    /// Drag data out of the window, to this or any other application. Call it
    /// while the pointer button that started the drag is down. The window
    /// gets `.pointer_leave` instead of the button's release, and
    /// `.drag_finished` at the end; Escape cancels. `error.DragRefused` when
    /// the system would not start one.
    pub fn startDrag(self: *Window, options: DragOptions) error{ InvalidImage, OutOfMemory, DragRefused }!void {
        var copy = options;
        copy.provider = null;
        if (options.image) |img| img.check() catch |err| {
            if (options.provider) |p| if (p.release) |release| release(p.context);
            return err;
        };
        var data: payload.Payload = try .init(self.platform.allocator, options.items, options.provider);
        errdefer data.deinit();
        switch (self.impl) {
            .headless => {
                data.deinit();
                self.platform.push(.{ .window = self.id, .data = .{ .drag_finished = .none } });
            },
            inline else => |w| try w.startDrag(copy, &data),
        }
    }

    /// Types of the application's own that dropped data may come in, most
    /// wanted first. Files and plain text are always accepted, after these.
    pub fn setDropTypes(self: *Window, mimes: []const []const u8) !void {
        const gpa = self.platform.allocator;
        self.clearDropTypes();
        try self.drop_types.ensureTotalCapacity(gpa, mimes.len);
        for (mimes) |m| self.drop_types.appendAssumeCapacity(try gpa.dupe(u8, m));
    }

    fn clearDropTypes(self: *Window) void {
        for (self.drop_types.items) |m| self.platform.allocator.free(m);
        self.drop_types.clearRetainingCapacity();
    }

    /// Answer the drag over the window: what a drop at this place would do,
    /// or `none` to refuse it. Each new drag starts out as `copy`.
    pub fn setDropAction(self: *Window, action: DragAction) void {
        if (self.drop_action == action) return;
        self.drop_action = action;
        self.call("setDropAction", .{action});
    }

    /// The offered type a drop on this window is read as.
    pub fn pickDropType(self: *const Window, offered: []const []const u8) ?usize {
        for (self.drop_types.items) |want| for (offered, 0..) |m, i| {
            if (std.mem.eql(u8, m, want)) return i;
        };
        for ([_][]const u8{types.uri_list_mime} ++ payload.text_aliases) |want| for (offered, 0..) |m, i| {
            if (std.mem.eql(u8, m, want)) return i;
        };
        return null;
    }

    /// Ask for one `.frame` event when the compositor wants the next frame.
    /// Pace animation by drawing on `.frame`.
    pub fn requestFrame(self: *Window) void {
        if (self.impl == .headless) {
            self.platform.push(.{ .window = self.id, .data = .frame });
            return;
        }
        self.call("requestFrame", .{});
    }

    pub fn setParent(self: *Window, parent: ?*Window) void {
        self.call("setParent", .{parent});
    }

    /// Keep the session from going idle, suspending or ending while this
    /// window lives, for `reason` (shown by some desktops). An empty set
    /// lets go. Idle goes to the compositor where it can keep it
    /// (Wayland's idle-inhibit, which holds while the window shows), the
    /// rest to the Inhibit portal, and idle falls back to
    /// org.freedesktop.ScreenSaver; X11 also suspends the X screen saver.
    pub fn setInhibit(self: *Window, flags: Inhibit, reason: []const u8) void {
        self.inhibit = flags;
        self.native_idle = switch (self.impl) {
            .headless => .unavailable,
            inline else => |w| w.setIdleInhibit(flags.idle),
        };
        var bus = flags;
        if (self.native_idle == .full) bus.idle = false;
        var buf: [128]u8 = undefined;
        self.platform.services.setInhibit(self.id, bus, reason, self.parentHandle(&buf));
    }

    /// What is held for this window right now: `setInhibit` minus what the
    /// desktop refused or has not granted yet.
    pub fn inhibited(self: *const Window) Inhibit {
        var held = self.platform.services.inhibited(self.id);
        if (self.inhibit.idle and self.native_idle != .unavailable) held.idle = true;
        return held;
    }

    /// The handle a portal dialog uses to stay above this window:
    /// `x11:` and the window id in hex, or `wayland:` and an exported
    /// xdg-foreign handle. Empty when there is none (yet).
    pub fn parentHandle(self: *Window, buf: []u8) []const u8 {
        return switch (self.impl) {
            .headless => "",
            inline else => |w| w.exportHandle(buf),
        };
    }

    /// Where the window's content starts on screen, in logical points, or
    /// null where the system does not say (Wayland). Asked of the system
    /// each time; `state.position` holds the last position reported.
    pub fn screenOrigin(self: *Window) ?LogicalPoint {
        return switch (self.impl) {
            .headless => self.state.position,
            inline else => |w| w.screenOrigin(),
        };
    }

    /// Raise and focus the window with an activation token from elsewhere:
    /// a notification's `activation_token`, or one handed over by another
    /// application. Without a token the system may only mark it urgent.
    pub fn activateWith(self: *Window, token: []const u8) void {
        self.call("activateWith", .{token});
    }

    /// Blur what is behind a transparent window, or stop it. It is the same as
    /// `WindowOptions.blur_behind`.
    pub fn setBlurBehind(self: *Window, on: bool) void {
        self.call("setBlurBehind", .{on});
    }

    /// Whether the system blurs what is behind the window now. X11 tells only
    /// with KWin.
    pub fn blursBehind(self: *const Window) bool {
        return switch (self.impl) {
            .headless => false,
            inline else => |w| w.blursBehind(),
        };
    }
};

test {
    _ = types;
    _ = payload;
    _ = @import("image.zig");
    _ = @import("round_region.zig");
    _ = @import("window_icons.zig");
    _ = queue;
    _ = keymap;
    _ = sys;
    _ = system;
    _ = portal;
    _ = atspi;
    _ = wayland;
    _ = x11;
}

test "headless platform runs a window through its lifecycle" {
    const plat = try Platform.init(.{ .allocator = std.testing.allocator, .backend = .headless });
    defer plat.deinit();
    const win = try plat.createWindow(.{ .title = "t", .size = .{ .width = 300, .height = 200 } });
    plat.pump(0);
    var saw_resize = false;
    while (plat.next()) |e| switch (e.data) {
        .resized => |r| saw_resize = r.logical.width == 300,
        else => {},
    };
    try std.testing.expect(saw_resize);
    try std.testing.expect(win.isVisible());
    win.setSize(.{ .width = 640, .height = 480 });
    plat.push(.{ .window = win.id, .data = .{ .key = .{ .key = .key_a, .physical = .key_a, .down = true, .mods = .{ .ctrl = true } } } });
    _ = plat.next();
    try std.testing.expectEqual(@as(f32, 640), win.logicalSize().width);
    try std.testing.expect(plat.next().?.data == .key);
    try std.testing.expect(plat.modifiers().ctrl);
}

test "modifiers are those at the event in hand, not of what comes after" {
    const plat = try Platform.init(.{ .allocator = std.testing.allocator, .backend = .headless });
    defer plat.deinit();
    plat.push(.{ .data = .{ .text = "k" } });
    plat.push(.{ .data = .{ .modifiers = .{ .ctrl = true } } });
    plat.push(.{ .data = .{ .key = .{ .key = .key_s, .physical = .key_s, .down = true, .mods = .{ .ctrl = true } } } });
    try std.testing.expect(plat.next().?.data == .text);
    try std.testing.expect(!plat.modifiers().ctrl);
    _ = plat.next();
    try std.testing.expect(plat.modifiers().ctrl);
}

test "headless clipboard round trip and wake" {
    const plat = try Platform.init(.{ .allocator = std.testing.allocator, .backend = .headless });
    defer plat.deinit();
    try plat.setClipboardText(.clipboard, "copied ✓");
    const req = plat.readClipboardText(.clipboard);
    const e = plat.next().?;
    try std.testing.expectEqual(req, e.data.clipboard_data.request);
    try std.testing.expectEqualStrings("copied ✓", e.data.clipboard_data.bytes.?);
    plat.wake();
    plat.pump(1000 * std.time.ns_per_ms);
    try std.testing.expect(plat.next().?.data == .wake);
}

test "headless desktop services answer through events" {
    const plat = try Platform.init(.{ .allocator = std.testing.allocator, .backend = .headless });
    defer plat.deinit();
    const win = try plat.createWindow(.{});
    while (plat.next()) |_| {}
    const fake = plat.fakeServices().?;
    fake.paths = &.{ "/tmp/a.txt", "/tmp/b c.txt" };
    const filters = [_]FileFilter{.{ .name = "Text", .globs = &.{"*.txt"} }};
    const req = plat.showFileDialog(.{ .parent = win.id, .multiple = true, .filters = &filters, .current_filter = 0 });
    const e = plat.next().?;
    try std.testing.expectEqual(win.id, e.window);
    try std.testing.expectEqual(req, e.data.file_dialog.request);
    try std.testing.expectEqual(@as(usize, 2), e.data.file_dialog.paths.len);
    try std.testing.expectEqual(@as(?usize, 0), e.data.file_dialog.filter);
    // A file: URI is opened as a path.
    const opened = plat.openUri("file:///tmp/a%20b", win);
    try std.testing.expectEqual(opened, plat.next().?.data.open_result.request);
    try std.testing.expectEqualStrings("/tmp/a b", fake.last_uri.get());
    _ = plat.openPath("/tmp", .show_in_folder, null);
    try std.testing.expectEqual(ServiceStatus.accepted, plat.next().?.data.open_result.status);
    try std.testing.expect(!plat.cancelRequest(req));
    const note = plat.notify(.{ .title = "Done" });
    plat.fakeNotificationAction(note, "default", "token");
    const act = plat.next().?.data.notification;
    try std.testing.expectEqual(note, act.id);
    try std.testing.expectEqualStrings("token", act.activation_token.?);
    plat.closeNotification(note);
    try std.testing.expectEqual(NotificationEventKind.closed, plat.next().?.data.notification.kind);
    win.setInhibit(.{ .idle = true, .logout = true }, "testing");
    try std.testing.expect(win.inhibited().eql(.{ .idle = true, .logout = true }));
    var buf: [64]u8 = undefined;
    try std.testing.expectEqualStrings("", win.parentHandle(&buf));
    win.activateWith("token");
    // A destroyed window lets go of what it held.
    win.destroy();
    try std.testing.expectEqual(@as(usize, 0), plat.services.inhibitors.items.len);
}
