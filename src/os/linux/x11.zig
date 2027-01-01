//! X11 backend for `zer0.os`, on Xlib loaded at run time (no headers, no
//! link-time dependency). EWMH/ICCCM window management, XKB keyboard with
//! detectable auto-repeat, XIM input methods with on-the-spot preedit,
//! XInput2 pointer (smooth scrolling, touch, pen, raw motion), XRandR 1.5
//! displays, live Xft.dpi scaling, CLIPBOARD/PRIMARY with INCR and an XDND
//! v5 drop target. See ../BACKENDS.md for the contract.
const std = @import("std");
const os = @import("../root.zig");
const types = @import("../types.zig");
const Payload = @import("../payload.zig").Payload;
const sys = @import("sys.zig");
const keymap = @import("keymap.zig");
const RoundRows = @import("../round_region.zig").Rows;
const abi = @import("x11_abi.zig");
const clip = @import("x11_clip.zig");
const drag = @import("x11_drag.zig");
const x11_display = @import("x11_display.zig");

const Atom = abi.Atom;
const XWindow = abi.Window;
const Modifiers = types.Modifiers;
const finger_stop_ns = 120 * std.time.ns_per_ms;
const wheel_px = 40;
const core_pointer_mask = abi.ButtonPressMask | abi.ButtonReleaseMask | abi.EnterWindowMask | abi.LeaveWindowMask | abi.PointerMotionMask;

/// Every atom the backend names, interned in one round trip.
const Atoms = extern struct {
    WM_PROTOCOLS: Atom,
    WM_DELETE_WINDOW: Atom,
    WM_STATE: Atom,
    WM_HINTS: Atom,
    WM_CLIENT_MACHINE: Atom,
    _NET_WM_PING: Atom,
    _NET_WM_NAME: Atom,
    _NET_WM_ICON: Atom,
    _NET_WM_ICON_NAME: Atom,
    _NET_WM_PID: Atom,
    _NET_WM_STATE: Atom,
    _NET_WM_STATE_MAXIMIZED_VERT: Atom,
    _NET_WM_STATE_MAXIMIZED_HORZ: Atom,
    _NET_WM_STATE_FULLSCREEN: Atom,
    _NET_WM_STATE_ABOVE: Atom,
    _NET_WM_STATE_HIDDEN: Atom,
    _NET_WM_STATE_DEMANDS_ATTENTION: Atom,
    _NET_WM_WINDOW_OPACITY: Atom,
    _NET_WM_MOVERESIZE: Atom,
    _NET_ACTIVE_WINDOW: Atom,
    _NET_STARTUP_ID: Atom,
    _NET_WORKAREA: Atom,
    _NET_CURRENT_DESKTOP: Atom,
    _NET_SUPPORTING_WM_CHECK: Atom,
    _MOTIF_WM_HINTS: Atom,
    _GTK_SHOW_WINDOW_MENU: Atom,
    _KDE_NET_WM_BLUR_BEHIND_REGION: Atom,
    UTF8_STRING: Atom,
    RESOURCE_MANAGER: Atom,
    CLIPBOARD: Atom,
    TARGETS: Atom,
    TIMESTAMP: Atom,
    MULTIPLE: Atom,
    ATOM_PAIR: Atom,
    INCR: Atom,
    SAVE_TARGETS: Atom,
    ZER0_CLIPBOARD: Atom,
    ZER0_PRIMARY: Atom,
    ZER0_XDND: Atom,
    XdndAware: Atom,
    XdndEnter: Atom,
    XdndPosition: Atom,
    XdndStatus: Atom,
    XdndLeave: Atom,
    XdndDrop: Atom,
    XdndFinished: Atom,
    XdndSelection: Atom,
    XdndTypeList: Atom,
    XdndActionCopy: Atom,
    XdndActionMove: Atom,
    XdndActionLink: Atom,
    XdndProxy: Atom,
    @"Abs Pressure": Atom,
    @"Abs Tilt X": Atom,
    @"Abs Tilt Y": Atom,
};

const atom_names = blk: {
    const fields = @typeInfo(Atoms).@"struct".field_names;
    var names: [fields.len][*:0]const u8 = undefined;
    for (fields, 0..) |f, i| names[i] = f;
    break :blk names;
};

/// The last X protocol error. Errors are expected (BadWindow from a vanished
/// selection requestor, BadMatch on focus races) and must not exit.
var last_error: u8 = 0;

fn onXError(_: ?*abi.Display, e: *abi.ErrorEvent) callconv(.c) c_int {
    last_error = e.error_code;
    return 0;
}

/// A window property as Xlib returned it. Format-32 items are C longs.
pub const Prop = struct {
    type: Atom,
    format: c_int,
    data: ?[*]u8,
    n: usize,

    pub fn deinit(self: Prop, p: *Platform) void {
        if (self.data) |d| _ = p.x.XFree(d);
    }

    pub fn bytes(self: Prop) []const u8 {
        const unit: usize = switch (self.format) {
            8 => 1,
            16 => @sizeOf(c_short),
            32 => @sizeOf(c_long),
            else => 0,
        };
        return if (self.data) |d| d[0 .. self.n * unit] else &.{};
    }

    pub fn longs(self: Prop) []const c_ulong {
        if (self.format != 32) return &.{};
        const d = self.data orelse return &.{};
        const p: [*]const c_ulong = @ptrCast(@alignCast(d));
        return p[0..self.n];
    }
};

const Range = struct { number: usize, min: f64, max: f64 };
const Axis = struct { number: usize, vertical: bool, increment: f64, last: ?f64 = null };

/// XInput2 slave or master pointer: its scroll axes and tablet valuators.
const Device = struct {
    id: c_int,
    touchpad: bool = false,
    axes: [4]Axis = undefined,
    n_axes: usize = 0,
    pressure: ?Range = null,
    tilt_x: ?Range = null,
    tilt_y: ?Range = null,
};

pub const Platform = struct {
    core: *os.Platform,
    alloc: std.mem.Allocator,
    x: abi.X11,
    rr: ?abi.Xrandr = null,
    xi: ?abi.Xi = null,
    fixes: ?abi.Xfixes = null,
    xcursor: ?abi.Xcursor = null,
    shape: ?abi.Xshape = null,
    /// libXss, loaded the first time a window inhibits idle.
    xss: ?abi.Xss = null,
    xss_tried: bool = false,
    /// Windows holding the screen saver suspended; it is display-wide.
    xss_holds: u32 = 0,
    dpy: *abi.Display,
    gpu_dpy: ?*abi.Display = null,
    screen: c_int,
    root: XWindow,
    fd: sys.fd_t,
    atoms: Atoms,
    prev_handler: ?abi.ErrorHandler,
    prev_io_handler: ?abi.IOErrorHandler = null,
    helper: XWindow = 0,
    windows: std.ArrayList(*Window) = .empty,
    scale: f32 = 1,
    scale_from_env: bool = false,
    /// An EWMH window manager is running.
    wm: bool = false,
    /// The selection a compositor owns while it runs.
    compositor_atom: Atom = 0,
    composited: bool = false,
    /// KWin with its blur effect on.
    can_blur: bool = false,
    /// The X server is gone and Xlib does nothing any more.
    dead: bool = false,
    xkb_event: c_int = -1,
    rr_event: c_int = -1,
    fixes_event: c_int = -1,
    xi_opcode: c_int = -1,
    xi_minor: c_int = 0,
    im: ?abi.XIM = null,
    im_style: c_ulong = 0,
    focus: ?*Window = null,
    mods: Modifiers = .{},
    held: std.bit_set.Static(256) = .empty,
    clicks: types.ClickTracker = .{},
    last_time: abi.Time = 0,
    last_root: [2]c_int = .{ 0, 0 },
    last_button: c_int = 1,
    last_device: c_int = 2,
    devices: std.ArrayList(Device) = .empty,
    finger_stop: ?struct { window: types.WindowId, deadline: u64 } = null,
    cursors: [@typeInfo(types.Cursor).@"enum".field_names.len]abi.Cursor = @splat(0),
    blank_cursor: abi.Cursor = 0,
    sel: clip.Selections = .{},
    /// The drag we are the source of.
    drag: ?drag.Source = null,
    eat_escape: bool = false,
    monitors: x11_display.Displays,
    pollfds: std.ArrayList(sys.pollfd) = .empty,

    pub fn init(core: *os.Platform) !*Platform {
        const lib = sys.Lib.open(&.{ "libX11.so.6", "libX11.so" }) orelse return error.NoDisplay;
        var x: abi.X11 = undefined;
        if (!lib.load(&x)) return error.NoDisplay;
        const dpy = x.XOpenDisplay(null) orelse return error.NoDisplay;
        errdefer _ = x.XCloseDisplay(dpy);
        const self = try core.allocator.create(Platform);
        errdefer core.allocator.destroy(self);
        const screen = x.XDefaultScreen(dpy);
        self.* = .{
            .core = core,
            .alloc = core.allocator,
            .x = x,
            .dpy = dpy,
            .screen = screen,
            .root = x.XRootWindow(dpy, screen),
            .fd = x.XConnectionNumber(dpy),
            .atoms = undefined,
            .prev_handler = x.XSetErrorHandler(onXError),
            .monitors = .init(core.allocator),
        };
        if (x.XSetIOErrorExitHandler) |set| {
            self.prev_io_handler = x.XSetIOErrorHandler(onIoError);
            set(dpy, onLost, self);
        }
        _ = x.XInternAtoms(dpy, &atom_names, atom_names.len, 0, @ptrCast(&self.atoms));
        var name: [32]u8 = undefined;
        self.compositor_atom = self.intern(std.fmt.bufPrint(&name, "_NET_WM_CM_S{d}", .{screen}) catch unreachable);
        self.initExtensions();
        _ = x.XSelectInput(dpy, self.root, abi.PropertyChangeMask);
        var attrs: abi.SetWindowAttributes = .{ .event_mask = abi.PropertyChangeMask };
        self.helper = x.XCreateWindow(dpy, self.root, -10, -10, 1, 1, 0, 0, 2, null, abi.CWEventMask, &attrs);
        const max_req: usize = @intCast(x.XMaxRequestSize(dpy));
        self.sel.chunk = @min(max_req * 4 -| 1024, 256 * 1024);
        self.scale = self.readScale();
        self.detectWm();
        self.detectCompositor();
        self.openIm();
        self.monitors.refresh(self, false);
        clip.probe(self, .clipboard);
        clip.probe(self, .primary);
        _ = x.XFlush(dpy);
        return self;
    }

    fn initExtensions(self: *Platform) void {
        const x = &self.x;
        var major: c_int = 1;
        var minor: c_int = 0;
        var base: c_int = 0;
        if (x.XkbQueryExtension(self.dpy, null, &self.xkb_event, null, &major, &minor) != 0) {
            _ = x.XkbSetDetectableAutoRepeat(self.dpy, 1, null);
            const state_notify_mask: c_ulong = 1 << 2;
            _ = x.XkbSelectEvents(self.dpy, 0x100, state_notify_mask, state_notify_mask);
        } else self.xkb_event = -1;
        if (load(abi.Xrandr, &.{ "libXrandr.so.2", "libXrandr.so" })) |rr| {
            var err_base: c_int = 0;
            if (rr.XRRQueryExtension(self.dpy, &self.rr_event, &err_base) != 0) {
                self.rr = rr;
                major = 1;
                minor = 5;
                _ = rr.XRRQueryVersion(self.dpy, &major, &minor);
                if (major == 1 and minor < 5) self.rr.?.XRRGetMonitors = null;
                rr.XRRSelectInput(self.dpy, self.root, abi.RR.ScreenChangeNotifyMask | abi.RR.CrtcChangeNotifyMask | abi.RR.OutputChangeNotifyMask | abi.RR.ResourceChangeNotifyMask);
            }
        }
        // ZER0_X11_XINPUT2=0 falls back to core pointer events, as on servers without XI2.
        const want_xi = if (sys.env("ZER0_X11_XINPUT2")) |v| !std.mem.eql(u8, v, "0") else true;
        if (if (want_xi) load(abi.Xi, &.{ "libXi.so.6", "libXi.so" }) else null) |xi| {
            var ev: c_int = 0;
            var er: c_int = 0;
            if (x.XQueryExtension(self.dpy, "XInputExtension", &self.xi_opcode, &ev, &er) != 0) {
                major = 2;
                minor = 2;
                if (xi.XIQueryVersion(self.dpy, &major, &minor) == abi.Success and major >= 2) {
                    self.xi = xi;
                    self.xi_minor = minor;
                    self.selectXi(self.root, abi.XI.AllDevices, &.{ abi.XI.HierarchyChanged, abi.XI.DeviceChanged });
                    self.scanDevices();
                }
            }
        }
        if (load(abi.Xfixes, &.{ "libXfixes.so.3", "libXfixes.so" })) |fx| {
            if (fx.XFixesQueryExtension(self.dpy, &self.fixes_event, &base) != 0) {
                self.fixes = fx;
                fx.XFixesSelectSelectionInput(self.dpy, self.root, self.atoms.CLIPBOARD, abi.XFixesSetSelectionOwnerNotifyMask);
                fx.XFixesSelectSelectionInput(self.dpy, self.root, abi.XA.PRIMARY, abi.XFixesSetSelectionOwnerNotifyMask);
                fx.XFixesSelectSelectionInput(self.dpy, self.root, self.compositor_atom, abi.XFixesSetSelectionOwnerNotifyMask | abi.XFixesSelectionWindowDestroyNotifyMask | abi.XFixesSelectionClientCloseNotifyMask);
            }
        }
        self.xcursor = load(abi.Xcursor, &.{ "libXcursor.so.1", "libXcursor.so" });
        if (load(abi.Xshape, &.{ "libXext.so.6", "libXext.so" })) |shape| {
            var ev: c_int = 0;
            if (shape.XShapeQueryExtension(self.dpy, &ev, &base) != 0) self.shape = shape;
        }
    }

    fn loadXss(self: *Platform) bool {
        if (!self.xss_tried) {
            self.xss_tried = true;
            if (load(abi.Xss, &.{ "libXss.so.1", "libXss.so" })) |xss| {
                var ev: c_int = 0;
                var er: c_int = 0;
                if (xss.XScreenSaverQueryExtension(self.dpy, &ev, &er) != 0) self.xss = xss;
            }
        }
        return self.xss != null;
    }

    fn load(comptime T: type, names: []const [:0]const u8) ?T {
        const lib = sys.Lib.open(names) orelse return null;
        var t: T = undefined;
        return if (lib.load(&t)) t else null;
    }

    /// Open the input method. XIM binds the locale's encoding at open time,
    /// so a C locale is lifted to UTF-8 just for the call.
    fn openIm(self: *Platform) void {
        var saved: [64]u8 = undefined;
        const cur = std.mem.span(std.c.setlocale(.CTYPE, null) orelse "C");
        const n = @min(cur.len, saved.len - 1);
        @memcpy(saved[0..n], cur[0..n]);
        saved[n] = 0;
        if (!isUtf8Locale(cur)) {
            const got = std.c.setlocale(.CTYPE, "");
            if (got == null or !isUtf8Locale(std.mem.span(got.?))) _ = std.c.setlocale(.CTYPE, "C.UTF-8");
        }
        defer _ = std.c.setlocale(.CTYPE, saved[0..n :0]);
        _ = self.x.XSetLocaleModifiers("");
        const im = self.x.XOpenIM(self.dpy, null, null, null) orelse blk: {
            _ = self.x.XSetLocaleModifiers("@im=none");
            break :blk self.x.XOpenIM(self.dpy, null, null, null);
        } orelse return;
        var styles: ?*abi.XIMStyles = null;
        if (self.x.XGetIMValues(im, "queryInputStyle", &styles, @as(?*anyopaque, null)) != null or styles == null) {
            _ = self.x.XCloseIM(im);
            return;
        }
        defer _ = self.x.XFree(styles);
        const supported = styles.?.styles[0..styles.?.count];
        const preferred = [_]c_ulong{
            abi.XIMPreeditCallbacks | abi.XIMStatusNothing,
            abi.XIMPreeditPosition | abi.XIMStatusNothing,
            abi.XIMPreeditNothing | abi.XIMStatusNothing,
            abi.XIMPreeditNone | abi.XIMStatusNone,
        };
        for (preferred) |style| {
            if (std.mem.indexOfScalar(c_ulong, supported, style) != null) {
                self.im = im;
                self.im_style = style;
                return;
            }
        }
        _ = self.x.XCloseIM(im);
    }

    pub fn deinit(self: *Platform) void {
        const a = self.alloc;
        drag.cancel(self);
        self.sel.deinit(a);
        for (self.cursors) |c| if (c != 0) {
            _ = self.x.XFreeCursor(self.dpy, c);
        };
        if (self.blank_cursor != 0) _ = self.x.XFreeCursor(self.dpy, self.blank_cursor);
        _ = self.x.XDestroyWindow(self.dpy, self.helper);
        if (self.im) |im| _ = self.x.XCloseIM(im);
        self.monitors.deinit(a);
        self.devices.deinit(a);
        self.windows.deinit(a);
        self.pollfds.deinit(a);
        _ = self.x.XSync(self.dpy, 0);
        _ = self.x.XSetErrorHandler(self.prev_handler);
        if (self.gpu_dpy) |d| _ = self.x.XCloseDisplay(d);
        _ = self.x.XCloseDisplay(self.dpy);
        if (self.x.XSetIOErrorExitHandler != null) _ = self.x.XSetIOErrorHandler(self.prev_io_handler);
        a.destroy(self);
    }

    // ---- helpers shared with x11_clip / x11_display -----------------------

    pub fn intern(self: *Platform, name: []const u8) Atom {
        var buf: [256]u8 = undefined;
        if (name.len >= buf.len) return abi.None;
        @memcpy(buf[0..name.len], name);
        buf[name.len] = 0;
        return self.x.XInternAtom(self.dpy, buf[0..name.len :0], 0);
    }

    pub fn getProp(self: *Platform, win: XWindow, prop: Atom, req_type: Atom, delete: bool) ?Prop {
        var t: Atom = 0;
        var format: c_int = 0;
        var n: c_ulong = 0;
        var after: c_ulong = 0;
        var data: ?[*]u8 = null;
        if (self.x.XGetWindowProperty(self.dpy, win, prop, 0, 0x1fffffff, @intFromBool(delete), req_type, &t, &format, &n, &after, &data) != abi.Success) return null;
        if (t == abi.None) {
            if (data) |d| _ = self.x.XFree(d);
            return null;
        }
        return .{ .type = t, .format = format, .data = data, .n = n };
    }

    pub fn setProp32(self: *Platform, win: XWindow, prop: Atom, prop_type: Atom, values: []const c_ulong) void {
        _ = self.x.XChangeProperty(self.dpy, win, prop, prop_type, 32, abi.PropModeReplace, @ptrCast(values.ptr), @intCast(values.len));
    }

    pub fn setProp8(self: *Platform, win: XWindow, prop: Atom, prop_type: Atom, bytes: []const u8) void {
        _ = self.x.XChangeProperty(self.dpy, win, prop, prop_type, 8, abi.PropModeReplace, bytes.ptr, @intCast(bytes.len));
    }

    pub fn findWindowById(self: *Platform, id: types.WindowId) ?*Window {
        for (self.windows.items) |w| if (w.win.id == id) return w;
        return null;
    }

    fn findWindow(self: *Platform, xwin: XWindow) ?*Window {
        for (self.windows.items) |w| if (w.xwin == xwin) return w;
        return null;
    }

    fn sendToRoot(self: *Platform, win: XWindow, message: Atom, l: [5]c_long) void {
        var ev: abi.XEvent = .{ .client = .{
            .h = .{ .type = abi.ClientMessage, .serial = 0, .send_event = 1, .display = self.dpy },
            .window = win,
            .message_type = message,
            .format = 32,
            .l = l,
        } };
        _ = self.x.XSendEvent(self.dpy, self.root, 0, abi.SubstructureNotifyMask | abi.SubstructureRedirectMask, &ev);
    }

    fn selectXi(self: *Platform, win: XWindow, device_id: c_int, events: []const c_int) void {
        const xi = self.xi orelse return;
        var bits: [4]u8 = @splat(0);
        for (events) |e| bits[@intCast(e >> 3)] |= @as(u8, 1) << @intCast(e & 7);
        var mask: abi.XIEventMask = .{ .deviceid = device_id, .mask_len = bits.len, .mask = &bits };
        _ = xi.XISelectEvents(self.dpy, win, @ptrCast(&mask), 1);
    }

    fn envScale() ?f32 {
        if (sys.env("ZER0_SCALE")) |v| if (std.fmt.parseFloat(f32, v)) |s| {
            if (s > 0) return s;
        } else |_| {};
        if (sys.env("GDK_SCALE")) |v| if (std.fmt.parseInt(u8, v, 10)) |s| {
            if (s > 0) return @floatFromInt(s);
        } else |_| {};
        return null;
    }

    fn readScale(self: *Platform) f32 {
        if (envScale()) |s| {
            self.scale_from_env = true;
            return s;
        }
        const prop = self.getProp(self.root, self.atoms.RESOURCE_MANAGER, abi.XA.STRING, false) orelse return 1;
        defer prop.deinit(self);
        const dpi = parseXftDpi(prop.bytes()) orelse return 1;
        return dpi / 96;
    }

    fn detectWm(self: *Platform) void {
        self.wm = false;
        const check = self.getProp(self.root, self.atoms._NET_SUPPORTING_WM_CHECK, abi.XA.WINDOW, false) orelse return;
        defer check.deinit(self);
        if (check.longs().len == 0) return;
        const child = self.getProp(check.longs()[0], self.atoms._NET_SUPPORTING_WM_CHECK, abi.XA.WINDOW, false) orelse return;
        defer child.deinit(self);
        self.wm = child.longs().len > 0 and child.longs()[0] == check.longs()[0];
    }

    /// Whether something blends windows with what is behind them, and blurs it.
    fn detectCompositor(self: *Platform) void {
        self.composited = self.x.XGetSelectionOwner(self.dpy, self.compositor_atom) != abi.None;
        self.can_blur = false;
        if (self.composited) if (self.getProp(self.root, self.atoms._KDE_NET_WM_BLUR_BEHIND_REGION, 0, false)) |prop| {
            self.can_blur = true;
            prop.deinit(self);
        };
        for (self.windows.items) |w| w.syncShape();
    }

    /// Xlib's own ends the program here. This one leaves it to `onLost`, or
    /// to what other connections in the program have in its place.
    fn onIoError(_: ?*abi.Display) callconv(.c) c_int {
        return 0;
    }

    /// Xlib calls this in place of ending the program.
    fn onLost(_: ?*abi.Display, raw: ?*anyopaque) callconv(.c) void {
        const self: *Platform = @ptrCast(@alignCast(raw.?));
        if (self.dead) return;
        self.dead = true;
        self.core.push(.{ .data = .desktop_gone });
    }

    fn scanDevices(self: *Platform) void {
        const xi = self.xi orelse return;
        self.devices.clearRetainingCapacity();
        var n: c_int = 0;
        const infos = xi.XIQueryDevice(self.dpy, abi.XI.AllDevices, &n) orelse return;
        defer xi.XIFreeDeviceInfo(infos);
        for (infos[0..@intCast(n)]) |info| {
            if (info.use != abi.XI.SlavePointer and info.use != abi.XI.MasterPointer) continue;
            var d: Device = .{ .id = info.deviceid, .touchpad = isTouchpad(std.mem.span(info.name)) };
            const classes = info.classes[0..@intCast(info.num_classes)];
            for (classes) |c| if (c.type == abi.XI.ScrollClass and d.n_axes < d.axes.len) {
                const s: *const abi.XIScrollClassInfo = @ptrCast(@alignCast(c));
                d.axes[d.n_axes] = .{ .number = @intCast(s.number), .vertical = s.scroll_type == abi.XI.ScrollTypeVertical, .increment = s.increment };
                d.n_axes += 1;
            };
            for (classes) |c| if (c.type == abi.XI.ValuatorClass) {
                const v: *const abi.XIValuatorClassInfo = @ptrCast(@alignCast(c));
                const r: Range = .{ .number = @intCast(v.number), .min = v.min, .max = v.max };
                if (v.label == self.atoms.@"Abs Pressure") d.pressure = r;
                if (v.label == self.atoms.@"Abs Tilt X") d.tilt_x = r;
                if (v.label == self.atoms.@"Abs Tilt Y") d.tilt_y = r;
                for (d.axes[0..d.n_axes]) |*ax| if (ax.number == r.number) {
                    ax.last = v.value;
                };
            };
            self.devices.append(self.alloc, d) catch return;
        }
    }

    fn device(self: *Platform, id: c_int) ?*Device {
        for (self.devices.items) |*d| if (d.id == id) return d;
        return null;
    }

    pub fn loadCursor(self: *Platform, c: types.Cursor) abi.Cursor {
        const slot = &self.cursors[@backingInt(c)];
        if (slot.* != 0) return slot.*;
        if (self.xcursor) |xc| {
            slot.* = xc.XcursorLibraryLoadCursor(self.dpy, c.themeName());
            if (slot.* == 0) if (c.legacyName()) |name| {
                slot.* = xc.XcursorLibraryLoadCursor(self.dpy, name);
            };
        }
        if (slot.* == 0) slot.* = self.x.XCreateFontCursor(self.dpy, fontCursor(c));
        return slot.*;
    }

    pub fn makeCursor(self: *Platform, cursor: types.CursorImage) error{ OutOfMemory, Unsupported }!abi.Cursor {
        const xc = self.xcursor orelse return error.Unsupported;
        const r = try cursor.render(self.alloc, self.scale, 1);
        defer self.alloc.free(r.pixels);
        const img = xc.XcursorImageCreate(@intCast(r.width), @intCast(r.height)) orelse return error.OutOfMemory;
        defer xc.XcursorImageDestroy(img);
        img.xhot = r.hot_x;
        img.yhot = r.hot_y;
        @memcpy(img.pixels[0..r.pixels.len], r.pixels);
        const made = xc.XcursorImageLoadCursor(self.dpy, img);
        return if (made == 0) error.Unsupported else made;
    }

    fn blankCursor(self: *Platform) abi.Cursor {
        if (self.blank_cursor != 0) return self.blank_cursor;
        const pix = self.x.XCreatePixmap(self.dpy, self.root, 1, 1, 1);
        var black: abi.Color = .{};
        self.blank_cursor = self.x.XCreatePixmapCursor(self.dpy, pix, pix, &black, &black, 0, 0);
        _ = self.x.XFreePixmap(self.dpy, pix);
        return self.blank_cursor;
    }

    fn setMods(self: *Platform, m: Modifiers) void {
        if (m.eql(self.mods)) return;
        self.mods = m;
        self.core.push(.{ .window = if (self.focus) |f| f.win.id else .none, .data = .{ .modifiers = m } });
    }

    fn rescale(self: *Platform, scale: f32) void {
        if (@abs(scale - self.scale) < 0.001) return;
        self.scale = scale;
        for (self.windows.items) |w| {
            w.applyHints();
            w.renderCursor() catch {};
            if (w.custom_cursor != 0) w.applyCursor();
            // Keep the logical size: the window grows with the new scale.
            if (w.mode == .normal and w.mapped) {
                const px = w.toPixels(w.win.state.logical);
                _ = self.x.XResizeWindow(self.dpy, w.xwin, px[0], px[1]);
                w.pixels = px;
            }
            w.pushResize();
            self.core.push(.{ .window = w.win.id, .data = .{ .moved = .{ .x = @as(f32, @floatFromInt(w.pos[0])) / scale, .y = @as(f32, @floatFromInt(w.pos[1])) / scale } } });
        }
        self.monitors.refresh(self, true);
    }

    // ---- contract --------------------------------------------------------

    pub fn pump(self: *Platform, timeout_ns: ?u64, extra: []sys.pollfd) void {
        if (self.dead) {
            _ = sys.pollFds(extra, timeout_ns);
            return;
        }
        _ = self.x.XFlush(self.dpy);
        const now = sys.nowNs();
        var timeout = timeout_ns;
        if (self.x.XPending(self.dpy) > 0 or self.framesOwed()) timeout = 0;
        var deadline = self.sel.nextDeadline();
        if (self.finger_stop) |f| deadline = @min(deadline orelse f.deadline, f.deadline);
        if (self.drag) |d| if (d.deadline) |t| {
            deadline = @min(deadline orelse t, t);
        };
        if (deadline) |d| timeout = @min(timeout orelse std.math.maxInt(u64), d -| now);
        self.pollfds.clearRetainingCapacity();
        self.pollfds.append(self.alloc, .{ .fd = self.fd, .events = sys.POLL.IN, .revents = 0 }) catch {};
        self.pollfds.appendSlice(self.alloc, extra) catch {};
        if (self.pollfds.items.len == extra.len + 1) {
            _ = sys.pollFds(self.pollfds.items, timeout);
            for (extra, self.pollfds.items[1..]) |*e, p| e.revents = p.revents;
        } else _ = sys.pollFds(extra, timeout);

        var ev: abi.XEvent = undefined;
        while (!self.dead and self.x.XPending(self.dpy) > 0) {
            _ = self.x.XNextEvent(self.dpy, &ev);
            if (self.x.XFilterEvent(&ev, abi.None) != 0) continue;
            self.dispatch(&ev);
        }
        if (self.dead) return;
        const t = sys.nowNs();
        clip.expire(self, t);
        drag.expire(self, t);
        if (self.finger_stop) |f| if (t >= f.deadline) {
            self.finger_stop = null;
            self.core.push(.{ .window = f.window, .data = .{ .scroll = .{ .source = .finger, .phase = .stop } } });
        };
        for (self.windows.items) |w| if (w.frame_owed and w.mapped) {
            w.frame_owed = false;
            self.core.push(.{ .window = w.win.id, .data = .frame });
        };
        _ = self.x.XFlush(self.dpy);
    }

    /// The connection handed to the GPU driver. Its present thread reads the
    /// socket it is given; on ours it could take an input event off the wire
    /// just before `pump` sleeps, leaving it unseen until something else
    /// happens.
    fn gpuDisplay(self: *Platform) *anyopaque {
        // The other connection must find the window on the server.
        _ = self.x.XSync(self.dpy, 0);
        if (self.gpu_dpy == null) {
            self.gpu_dpy = self.x.XOpenDisplay(null);
            if (self.gpu_dpy) |dpy| if (self.x.XSetIOErrorExitHandler) |set| set(dpy, onLost, self);
        }
        return self.gpu_dpy orelse self.dpy;
    }

    fn framesOwed(self: *const Platform) bool {
        for (self.windows.items) |w| if (w.frame_owed and w.mapped) return true;
        return false;
    }

    pub fn displays(self: *Platform) []const types.Display {
        return self.monitors.list;
    }

    pub fn setClipboard(self: *Platform, target: types.ClipboardTarget, data: *Payload) !void {
        try clip.set(self, target, data);
        _ = self.x.XFlush(self.dpy);
    }

    pub fn readClipboard(self: *Platform, target: types.ClipboardTarget, mime: []const u8, request: u32) void {
        clip.read(self, target, mime, request);
    }

    pub fn clipboardMimes(self: *Platform, target: types.ClipboardTarget) []const []const u8 {
        return clip.mimes(self, target);
    }

    // ---- event dispatch --------------------------------------------------

    fn dispatch(self: *Platform, ev: *abi.XEvent) void {
        const t = ev.type;
        if (drag.onEvent(self, ev)) return;
        if (t == abi.GenericEvent) {
            if (ev.cookie.extension == self.xi_opcode and self.x.XGetEventData(self.dpy, &ev.cookie) != 0) {
                defer self.x.XFreeEventData(self.dpy, &ev.cookie);
                self.onXi(ev.cookie.evtype, ev.cookie.data.?);
            }
            return;
        }
        if (t == self.xkb_event) {
            if (ev.xkb_state.xkb_type == 2) self.setMods(modsFromState(ev.xkb_state.mods));
            return;
        }
        if (self.rr) |rr| if (t == self.rr_event + abi.RR.ScreenChangeNotify or t == self.rr_event + abi.RR.Notify) {
            if (t == self.rr_event + abi.RR.ScreenChangeNotify) _ = rr.XRRUpdateConfiguration(ev);
            self.monitors.refresh(self, true);
            for (self.windows.items) |w| w.updateDisplay();
            return;
        };
        if (self.fixes != null and t == self.fixes_event + abi.XFixesSelectionNotify) {
            const change: *const abi.XFixesSelectionEvent = @ptrCast(ev);
            if (change.selection == self.compositor_atom) return self.detectCompositor();
            return clip.onOwnerChange(self, change);
        }
        switch (t) {
            abi.SelectionRequest => return clip.onRequest(self, &ev.selection_request),
            abi.SelectionClear => return clip.onClear(self, ev.selection_clear.selection),
            abi.SelectionNotify => if (ev.selection.requestor == self.helper) return clip.onNotify(self, &ev.selection),
            abi.MappingNotify => {
                _ = self.x.XRefreshKeyboardMapping(ev);
                return;
            },
            abi.PropertyNotify => {
                const pe = &ev.property;
                if (pe.window == self.root) return self.onRootProperty(pe.atom);
                if (pe.window == self.helper) return clip.onHelperProperty(self, pe);
                if (self.findWindow(pe.window) == null) return clip.onRequestorProperty(self, pe);
            },
            else => {},
        }
        const w = self.findWindow(ev.any.window) orelse return;
        w.handle(ev);
    }

    fn onRootProperty(self: *Platform, atom: Atom) void {
        if (atom == self.atoms.RESOURCE_MANAGER and !self.scale_from_env) {
            self.rescale(self.readScale());
        } else if (atom == self.atoms._NET_WORKAREA) {
            self.monitors.refresh(self, true);
        } else if (atom == self.atoms._NET_SUPPORTING_WM_CHECK) {
            self.detectWm();
        } else if (atom == self.atoms._KDE_NET_WM_BLUR_BEHIND_REGION) {
            self.detectCompositor();
        }
    }

    fn onXi(self: *Platform, evtype: c_int, data: *anyopaque) void {
        switch (evtype) {
            abi.XI.HierarchyChanged, abi.XI.DeviceChanged => self.scanDevices(),
            abi.XI.RawMotion => {
                const raw: *const abi.XIRawEvent = @ptrCast(@alignCast(data));
                const w = for (self.windows.items) |w| {
                    if (w.lock == .locked) break w;
                } else return;
                const unaccel: abi.XIValuatorState = .{ .mask_len = raw.valuators.mask_len, .mask = raw.valuators.mask, .values = raw.raw_values };
                const s = self.scale;
                self.core.push(.{ .window = w.win.id, .data = .{ .relative_motion = .{
                    .dx = @floatCast((abi.valuator(raw.valuators, 0) orelse 0) / s),
                    .dy = @floatCast((abi.valuator(raw.valuators, 1) orelse 0) / s),
                    .dx_unaccel = @floatCast((abi.valuator(unaccel, 0) orelse 0) / s),
                    .dy_unaccel = @floatCast((abi.valuator(unaccel, 1) orelse 0) / s),
                } } });
            },
            abi.XI.Enter, abi.XI.Leave => {
                const e: *const abi.XIEnterEvent = @ptrCast(@alignCast(data));
                const w = self.findWindow(e.event) orelse return;
                self.last_time = e.h.time;
                // Crossings caused by grabs (ours, or the WM's during a move)
                // are not the pointer entering or leaving.
                if (e.mode == abi.NotifyGrab or e.mode == abi.NotifyUngrab or e.detail == abi.NotifyInferior) return;
                if (evtype == abi.XI.Enter) {
                    // Scroll valuators may have moved while outside; re-read them.
                    self.scanDevices();
                    w.pointerEnter(e.event_x, e.event_y);
                } else w.pointerLeave();
            },
            abi.XI.Motion, abi.XI.ButtonPress, abi.XI.ButtonRelease, abi.XI.TouchBegin, abi.XI.TouchUpdate, abi.XI.TouchEnd => {
                const e: *const abi.XIDeviceEvent = @ptrCast(@alignCast(data));
                const w = self.findWindow(e.event) orelse return;
                self.last_time = e.h.time;
                self.last_root = .{ @intFromFloat(e.root_x), @intFromFloat(e.root_y) };
                const emulated = e.flags & abi.XI.PointerEmulated != 0;
                const dev = self.device(e.h.sourceid);
                switch (evtype) {
                    abi.XI.Motion => {
                        if (dev) |d| w.smoothScroll(d, e.valuators, emulated, e.event_x, e.event_y);
                        if (emulated) return;
                        w.pointerMotion(e.event_x, e.event_y);
                        if (dev) |d| w.pen(d, .motion, e);
                    },
                    abi.XI.ButtonPress, abi.XI.ButtonRelease => {
                        if (emulated) return;
                        const down = evtype == abi.XI.ButtonPress;
                        if (down) {
                            self.last_button = e.detail;
                            self.last_device = e.h.deviceid;
                        }
                        w.pointerButton(@intCast(e.detail), down, e.event_x, e.event_y);
                        if (dev) |d| if (e.detail == 1) w.pen(d, if (down) .down else .up, e);
                    },
                    else => {
                        const phase: types.TouchPhase = switch (evtype) {
                            abi.XI.TouchBegin => .down,
                            abi.XI.TouchUpdate => .move,
                            else => .up,
                        };
                        self.core.push(.{ .window = w.win.id, .data = .{ .touch = .{ .id = @bitCast(e.detail), .phase = phase, .x = w.logical(e.event_x), .y = w.logical(e.event_y) } } });
                    },
                }
            },
            else => {},
        }
    }
};

fn isUtf8Locale(name: []const u8) bool {
    return std.ascii.findIgnoreCase(name, "utf-8") != null or std.ascii.findIgnoreCase(name, "utf8") != null;
}

fn isTouchpad(name: []const u8) bool {
    return std.ascii.findIgnoreCase(name, "touchpad") != null or std.ascii.findIgnoreCase(name, "trackpad") != null;
}

/// The `Xft.dpi` value from an X resource database string.
fn parseXftDpi(db: []const u8) ?f32 {
    var lines = std.mem.tokenizeScalar(u8, db, '\n');
    while (lines.next()) |line| {
        const rest = std.mem.trimStart(u8, line, " \t");
        if (!std.mem.startsWith(u8, rest, "Xft.dpi:")) continue;
        const v = std.fmt.parseFloat(f32, std.mem.trim(u8, rest["Xft.dpi:".len..], " \t\r")) catch return null;
        return if (v > 0) v else null;
    }
    return null;
}

fn modsFromState(state: c_uint) Modifiers {
    return .{
        .shift = state & abi.ShiftMask != 0,
        .ctrl = state & abi.ControlMask != 0,
        .alt = state & abi.Mod1Mask != 0,
        .super = state & abi.Mod4Mask != 0,
        .caps_lock = state & abi.LockMask != 0,
        .num_lock = state & abi.Mod2Mask != 0,
        .alt_gr = state & abi.Mod5Mask != 0,
    };
}

/// Key events carry the state before the key; fold in a modifier key's own
/// change so the event reports what is now held.
fn applyModifierKey(m: *Modifiers, sym: abi.KeySym, down: bool) void {
    switch (sym) {
        0xffe1, 0xffe2 => m.shift = down,
        0xffe3, 0xffe4 => m.ctrl = down,
        0xffe7...0xffea => m.alt = down,
        0xffeb, 0xffec => m.super = down,
        0xfe03, 0xff7e => m.alt_gr = down,
        else => {},
    }
}

fn mapButton(code: u32) types.MouseButton {
    return switch (code) {
        1 => .left,
        2 => .middle,
        3 => .right,
        8 => .back,
        9 => .forward,
        else => .other,
    };
}

/// X cursor-font glyphs, for servers without libXcursor.
fn fontCursor(c: types.Cursor) c_uint {
    return switch (c) {
        .pointer => 60,
        .text, .vertical_text => 152,
        .crosshair, .cell => 34,
        .move, .all_scroll, .grabbing => 52,
        .grab => 58,
        .wait, .progress => 150,
        .help => 92,
        .not_allowed, .no_drop => 0,
        .ew_resize, .col_resize => 108,
        .ns_resize, .row_resize => 116,
        .n_resize => 138,
        .s_resize => 16,
        .e_resize => 96,
        .w_resize => 70,
        .ne_resize, .nesw_resize => 136,
        .nw_resize, .nwse_resize => 134,
        .se_resize => 14,
        .sw_resize => 12,
        else => 68,
    };
}

pub const Window = struct {
    plat: *Platform,
    win: *os.Window,
    xwin: XWindow,
    colormap: abi.Colormap = 0,
    event_mask: c_long,
    ic: ?abi.XIC = null,
    callbacks: [4]abi.XIMCallback = undefined,
    preedit: std.ArrayList(u21) = .empty,
    preedit_caret: usize = 0,
    text_input: bool = false,
    spot: abi.Point = .{ .x = 0, .y = 0 },
    pixels: [2]c_uint,
    pos: [2]c_int = .{ 0, 0 },
    min: ?types.LogicalSize,
    max: ?types.LogicalSize,
    resizable: bool,
    user_pos: bool = false,
    above: bool,
    mode: types.WindowMode = .normal,
    wanted_mode: types.WindowMode,
    /// Blur what is behind the window, within corners of this radius.
    blur_behind: bool = false,
    corner_radius: f32 = 0,
    transparent: bool = false,
    /// It is cut to its round corners.
    shaped: bool = false,
    mapped: bool = false,
    /// This window counts in `Platform.xss_holds`.
    xss_held: bool = false,
    /// Never mapped, or withdrawn with `setVisible(false)`: state changes go
    /// into properties the window manager reads at map time.
    withdrawn: bool = true,
    reparented: bool = false,
    frame_owed: bool = false,
    focused: bool = false,
    lock: types.PointerLock = .none,
    cursor: types.Cursor = .default,
    cursor_hidden: bool = false,
    /// The application's own pointer image and the cursor made from it.
    cursor_image: ?types.CursorImage = null,
    custom_cursor: abi.Cursor = 0,
    display: types.DisplayId = .none,
    /// Geometry to return to when no window manager handles maximize.
    restore: ?[4]c_int = null,

    pub fn create(plat: *Platform, win: *os.Window, options: types.WindowOptions) !*Window {
        const x = &plat.x;
        const self = try plat.alloc.create(Window);
        errdefer plat.alloc.destroy(self);
        self.* = .{
            .plat = plat,
            .win = win,
            .xwin = 0,
            // With XInput2 the pointer arrives as XI2 events only.
            .event_mask = abi.KeyPressMask | abi.KeyReleaseMask | abi.ExposureMask | abi.StructureNotifyMask |
                abi.FocusChangeMask | abi.PropertyChangeMask | if (plat.xi == null) core_pointer_mask else 0,
            .pixels = undefined,
            .min = options.min_size,
            .max = options.max_size,
            .resizable = options.resizable,
            .above = options.always_on_top,
            .wanted_mode = options.mode,
            .blur_behind = options.blur_behind,
            .corner_radius = options.corner_radius,
            .transparent = options.transparent,
        };
        self.pixels = self.toPixels(options.size);
        var attrs: abi.SetWindowAttributes = .{ .event_mask = self.event_mask };
        var mask = abi.CWBackPixmap | abi.CWBorderPixel | abi.CWEventMask;
        var depth: c_int = 0;
        var visual: ?*anyopaque = null;
        if (options.transparent) {
            var vi: abi.VisualInfo = undefined;
            if (x.XMatchVisualInfo(plat.dpy, plat.screen, 32, 4, &vi) != 0) {
                depth = 32;
                visual = vi.visual;
                self.colormap = x.XCreateColormap(plat.dpy, plat.root, vi.visual, 0);
                attrs.colormap = self.colormap;
                mask |= abi.CWColormap;
            }
        }
        errdefer if (self.colormap != 0) {
            _ = x.XFreeColormap(plat.dpy, self.colormap);
        };
        self.xwin = x.XCreateWindow(plat.dpy, plat.root, 0, 0, self.pixels[0], self.pixels[1], 0, depth, 1, visual, mask, &attrs);
        if (self.xwin == 0) return error.BackendFailed;
        errdefer _ = x.XDestroyWindow(plat.dpy, self.xwin);
        try plat.windows.append(plat.alloc, self);

        const at = &plat.atoms;
        self.setTitle(options.title);
        const app_id = options.app_id orelse plat.core.app_id;
        var class: [256]u8 = undefined;
        if (app_id.len * 2 + 2 <= class.len) {
            @memcpy(class[0..app_id.len], app_id);
            class[app_id.len] = 0;
            @memcpy(class[app_id.len + 1 ..][0..app_id.len], app_id);
            class[app_id.len * 2 + 1] = 0;
            plat.setProp8(self.xwin, abi.XA.WM_CLASS, abi.XA.STRING, class[0 .. app_id.len * 2 + 2]);
        }
        plat.setProp32(self.xwin, at._NET_WM_PID, abi.XA.CARDINAL, &.{@intCast(std.c.getpid())});
        var host: [256]u8 = undefined;
        if (std.c.gethostname(&host, host.len) == 0) {
            plat.setProp8(self.xwin, at.WM_CLIENT_MACHINE, abi.XA.STRING, std.mem.sliceTo(&host, 0));
        }
        plat.setProp32(self.xwin, at.WM_PROTOCOLS, abi.XA.ATOM, &.{ at.WM_DELETE_WINDOW, at._NET_WM_PING });
        self.setHints(false);
        self.applyHints();
        if (options.decorations == .none) self.setDecorations(.none);
        if (options.opacity < 1) self.setOpacity(options.opacity);
        if (options.accept_drops) plat.setProp32(self.xwin, at.XdndAware, abi.XA.ATOM, &.{5});
        if (plat.core.findWindow(options.parent)) |parent| self.setParent(parent);
        self.writeInitialState();
        plat.selectXi(self.xwin, abi.XI.AllMasterDevices, if (plat.xi_minor >= 2)
            &.{ abi.XI.ButtonPress, abi.XI.ButtonRelease, abi.XI.Motion, abi.XI.Enter, abi.XI.Leave, abi.XI.TouchBegin, abi.XI.TouchUpdate, abi.XI.TouchEnd }
        else
            &.{ abi.XI.ButtonPress, abi.XI.ButtonRelease, abi.XI.Motion, abi.XI.Enter, abi.XI.Leave });
        self.createIc();
        self.applyCursor();
        self.pushResize();
        if (options.decorations != .none) plat.core.push(.{ .window = win.id, .data = .{ .decorations = false } });
        if (options.visible) self.setVisible(true);
        _ = x.XFlush(plat.dpy);
        return self;
    }

    pub fn destroy(self: *Window) void {
        const p = self.plat;
        if (p.drag) |d| if (d.window == self.win.id) drag.cancel(p);
        if (self.lock != .none) _ = self.setPointerLock(.none);
        _ = self.setIdleInhibit(false);
        if (self.ic) |ic| p.x.XDestroyIC(ic);
        _ = p.x.XDestroyWindow(p.dpy, self.xwin);
        if (self.colormap != 0) _ = p.x.XFreeColormap(p.dpy, self.colormap);
        self.dropCursorImage();
        _ = p.x.XFlush(p.dpy);
        for (p.windows.items, 0..) |w, i| if (w == self) {
            _ = p.windows.swapRemove(i);
            break;
        };
        if (p.focus == self) p.focus = null;
        self.preedit.deinit(p.alloc);
        p.alloc.destroy(self);
    }

    fn toPixels(self: *const Window, size: types.LogicalSize) [2]c_uint {
        const s = self.plat.scale;
        return .{ @intFromFloat(@max(1, @round(size.width * s))), @intFromFloat(@max(1, @round(size.height * s))) };
    }

    fn logical(self: *const Window, v: f64) f32 {
        return @floatCast(v / self.plat.scale);
    }

    /// The window without what its round corners leave out.
    fn roundRows(self: *const Window) RoundRows {
        const radius: f32 = if (self.mode == .normal) self.corner_radius * self.plat.scale else 0;
        return .init(@intCast(self.pixels[0]), @intCast(self.pixels[1]), @round(radius));
    }

    /// Without a compositor nothing shows through a transparent window, so
    /// its round corners are cut out of it.
    fn syncShape(self: *Window) void {
        const p = self.plat;
        const shape = p.shape orelse return;
        const cut = self.transparent and !p.composited and self.mode == .normal and self.corner_radius > 0;
        if (!cut) {
            if (self.shaped) shape.XShapeCombineMask(p.dpy, self.xwin, abi.Xshape.Bounding, 0, 0, abi.None, abi.Xshape.Set);
            self.shaped = false;
            return;
        }
        var rows = self.roundRows();
        var parts: std.ArrayList(abi.XRectangle) = .empty;
        defer parts.deinit(p.alloc);
        while (rows.next()) |part| parts.append(p.alloc, .{
            .x = @intCast(part.x),
            .y = @intCast(part.y),
            .width = @intCast(part.width),
            .height = @intCast(part.height),
        }) catch return;
        shape.XShapeCombineRectangles(p.dpy, self.xwin, abi.Xshape.Bounding, 0, 0, parts.items.ptr, @intCast(parts.items.len), abi.Xshape.Set, abi.Xshape.YXBanded);
        self.shaped = true;
    }

    pub fn setBlurBehind(self: *Window, on: bool) void {
        if (on == self.blur_behind) return;
        self.blur_behind = on;
        const p = self.plat;
        if (on) self.syncBlur() else _ = p.x.XDeleteProperty(p.dpy, self.xwin, p.atoms._KDE_NET_WM_BLUR_BEHIND_REGION);
    }

    pub fn blursBehind(self: *const Window) bool {
        return self.blur_behind and self.plat.can_blur;
    }

    /// KWin and some other compositors blur what this property names.
    fn syncBlur(self: *Window) void {
        if (!self.blur_behind) return;
        const p = self.plat;
        var rows = self.roundRows();
        var region: std.ArrayList(c_ulong) = .empty;
        defer region.deinit(p.alloc);
        while (rows.next()) |part| region.appendSlice(p.alloc, &.{
            @intCast(part.x), @intCast(part.y), @intCast(part.width), @intCast(part.height),
        }) catch return;
        p.setProp32(self.xwin, p.atoms._KDE_NET_WM_BLUR_BEHIND_REGION, abi.XA.CARDINAL, region.items);
    }

    fn pushResize(self: *Window) void {
        self.syncBlur();
        self.syncShape();
        const s = self.plat.scale;
        self.plat.core.push(.{ .window = self.win.id, .data = .{ .resized = .{
            .logical = .{ .width = @as(f32, @floatFromInt(self.pixels[0])) / s, .height = @as(f32, @floatFromInt(self.pixels[1])) / s },
            .pixels = .{ .width = self.pixels[0], .height = self.pixels[1] },
            .scale = s,
        } } });
    }

    fn updateDisplay(self: *Window) void {
        const s = self.plat.scale;
        const cx = (@as(f32, @floatFromInt(self.pos[0])) + @as(f32, @floatFromInt(self.pixels[0])) / 2) / s;
        const cy = (@as(f32, @floatFromInt(self.pos[1])) + @as(f32, @floatFromInt(self.pixels[1])) / 2) / s;
        const id = self.plat.monitors.at(cx, cy);
        if (id == self.display) return;
        self.display = id;
        self.plat.core.push(.{ .window = self.win.id, .data = .{ .window_display = id } });
    }

    // ---- events ----------------------------------------------------------

    fn handle(self: *Window, ev: *abi.XEvent) void {
        const p = self.plat;
        switch (ev.type) {
            abi.KeyPress, abi.KeyRelease => self.key(&ev.input, ev.type == abi.KeyPress),
            abi.ButtonPress, abi.ButtonRelease => {
                p.last_time = ev.input.time;
                p.last_root = .{ ev.input.x_root, ev.input.y_root };
                if (ev.type == abi.ButtonPress) p.last_button = @intCast(ev.input.detail);
                self.pointerButton(ev.input.detail, ev.type == abi.ButtonPress, @floatFromInt(ev.input.x), @floatFromInt(ev.input.y));
            },
            abi.MotionNotify => {
                p.last_root = .{ ev.input.x_root, ev.input.y_root };
                self.pointerMotion(@floatFromInt(ev.input.x), @floatFromInt(ev.input.y));
            },
            abi.EnterNotify, abi.LeaveNotify => {
                const c = ev.crossing;
                if (c.mode == abi.NotifyGrab or c.mode == abi.NotifyUngrab or c.detail == abi.NotifyInferior) return;
                if (ev.type == abi.EnterNotify) self.pointerEnter(@floatFromInt(c.x), @floatFromInt(c.y)) else self.pointerLeave();
            },
            abi.FocusIn, abi.FocusOut => {
                const f = ev.focus;
                if (f.mode == abi.NotifyGrab or f.mode == abi.NotifyUngrab or f.detail == abi.NotifyPointer) return;
                self.setFocused(ev.type == abi.FocusIn);
            },
            abi.Expose => if (ev.expose.count == 0) {
                self.frame_owed = true;
            },
            abi.ConfigureNotify => self.configure(&ev.configure),
            abi.MapNotify => {
                self.mapped = true;
                self.frame_owed = true;
                p.core.push(.{ .window = self.win.id, .data = .{ .visible = true } });
                self.updateDisplay();
                if (self.lock != .none) _ = self.grab();
            },
            abi.UnmapNotify => {
                self.mapped = false;
                p.core.push(.{ .window = self.win.id, .data = .{ .visible = false } });
            },
            abi.ReparentNotify => self.reparented = ev.reparent.parent != p.root,
            abi.PropertyNotify => if (ev.property.atom == p.atoms._NET_WM_STATE or ev.property.atom == p.atoms.WM_STATE) self.readMode(),
            abi.ClientMessage => self.clientMessage(&ev.client),
            else => {},
        }
    }

    fn clientMessage(self: *Window, c: *abi.ClientMessageEvent) void {
        const p = self.plat;
        if (c.message_type == p.atoms.WM_PROTOCOLS) {
            const proto: Atom = @bitCast(c.l[0]);
            if (proto == p.atoms.WM_DELETE_WINDOW) {
                p.core.push(.{ .window = self.win.id, .data = .close_requested });
            } else if (proto == p.atoms._NET_WM_PING) {
                var reply: abi.XEvent = .{ .client = c.* };
                reply.client.window = p.root;
                _ = p.x.XSendEvent(p.dpy, p.root, 0, abi.SubstructureNotifyMask | abi.SubstructureRedirectMask, &reply);
            }
            return;
        }
        _ = clip.onXdnd(p, self, c);
    }

    fn configure(self: *Window, c: *const abi.ConfigureEvent) void {
        const p = self.plat;
        if (c.width != self.pixels[0] or c.height != self.pixels[1]) {
            self.pixels = .{ @intCast(c.width), @intCast(c.height) };
            self.pushResize();
        }
        var pos: [2]c_int = .{ c.x, c.y };
        // Real events from a reparenting WM are relative to its frame; only
        // synthetic ones (ICCCM 4.1.5) carry root coordinates.
        if (c.h.send_event == 0 and self.reparented) {
            var child: XWindow = 0;
            _ = p.x.XTranslateCoordinates(p.dpy, self.xwin, p.root, 0, 0, &pos[0], &pos[1], &child);
        }
        if (pos[0] != self.pos[0] or pos[1] != self.pos[1]) {
            self.pos = pos;
            p.core.push(.{ .window = self.win.id, .data = .{ .moved = .{ .x = @as(f32, @floatFromInt(pos[0])) / p.scale, .y = @as(f32, @floatFromInt(pos[1])) / p.scale } } });
        }
        self.updateDisplay();
    }

    fn setFocused(self: *Window, focused: bool) void {
        const p = self.plat;
        if (focused == self.focused) return;
        self.focused = focused;
        p.held = .empty;
        // Keys held across a focus change release elsewhere.
        p.eat_escape = false;
        if (focused) {
            p.focus = self;
            if (self.ic) |ic| if (self.text_input) p.x.XSetICFocus(ic);
            var r: XWindow = 0;
            var ch: XWindow = 0;
            var i: [4]c_int = undefined;
            var state: c_uint = 0;
            if (p.x.XQueryPointer(p.dpy, self.xwin, &r, &ch, &i[0], &i[1], &i[2], &i[3], &state) != 0) p.setMods(modsFromState(state));
            if (self.lock != .none) _ = self.grab();
        } else {
            if (p.focus == self) p.focus = null;
            if (self.ic) |ic| p.x.XUnsetICFocus(ic);
            if (self.lock != .none) _ = p.x.XUngrabPointer(p.dpy, abi.CurrentTime);
        }
        p.core.push(.{ .window = self.win.id, .data = .{ .focus = focused } });
    }

    fn key(self: *Window, e: *abi.InputEvent, down: bool) void {
        const p = self.plat;
        p.last_time = e.time;
        // Keycode 0 is an input method committing text, not a key.
        if (e.detail == 0) {
            if (down) self.lookupText(e);
            return;
        }
        const code: u8 = @truncate(e.detail);
        const repeat = down and p.held.isSet(code);
        if (down) p.held.set(code) else p.held.unset(code);
        const group: c_int = @intCast((e.state >> 13) & 3);
        var sym = p.x.XkbKeycodeToKeysym(p.dpy, code, group, 0);
        if (sym == 0 and group != 0) sym = p.x.XkbKeycodeToKeysym(p.dpy, code, 0, 0);
        if (sym == 0xff1b) {
            // Escape ends a drag; the application sees neither half of the key.
            if (p.drag != null and down) {
                drag.cancel(p);
                p.eat_escape = true;
                return;
            }
            if (!down and p.eat_escape) {
                p.eat_escape = false;
                return;
            }
            // A new press means the cancelling key's release went elsewhere
            // (focus moved while it was held): this press is the app's.
            if (down) p.eat_escape = false;
        }
        const physical = keymap.fromEvdev(e.detail -| 8);
        var mods = modsFromState(e.state);
        applyModifierKey(&mods, sym, down);
        p.core.push(.{ .window = self.win.id, .data = .{ .key = .{
            .key = keymap.logical(@truncate(sym), physical),
            .physical = physical,
            .keysym = @truncate(sym),
            .scancode = e.detail -| 8,
            .down = down,
            .repeat = repeat,
            .mods = mods,
        } } });
        p.setMods(mods);
        if (down and !mods.ctrl and !mods.super) self.lookupText(e);
    }

    fn lookupText(self: *Window, e: *abi.InputEvent) void {
        const p = self.plat;
        const a = p.core.events.payloadAllocator();
        var buf: [64]u8 = undefined;
        var text: []u8 = &buf;
        if (self.ic) |ic| {
            var status: c_int = 0;
            var n = p.x.Xutf8LookupString(ic, e, &buf, buf.len, null, &status);
            if (status == abi.XBufferOverflow) {
                text = a.alloc(u8, @intCast(n)) catch return;
                n = p.x.Xutf8LookupString(ic, e, text.ptr, n, null, &status);
            }
            if (status != abi.XLookupChars and status != abi.XLookupBoth) return;
            text = text[0..@intCast(@max(0, n))];
        } else {
            var sym: abi.KeySym = 0;
            _ = p.x.XLookupString(e, null, 0, &sym, null);
            const cp = keymap.keysymToCodepoint(@truncate(sym)) orelse return;
            text = buf[0 .. std.unicode.utf8Encode(cp, &buf) catch return];
        }
        // Drop control characters (Enter, Tab, Backspace come as keys).
        const out = a.alloc(u8, text.len) catch return;
        var len: usize = 0;
        var it = (std.unicode.Utf8View.init(text) catch return).iterator();
        while (it.nextCodepointSlice()) |s| {
            const cp = std.unicode.utf8Decode(s) catch continue;
            if (cp < 0x20 or (cp >= 0x7f and cp < 0xa0)) continue;
            @memcpy(out[len..][0..s.len], s);
            len += s.len;
        }
        if (len > 0) p.core.push(.{ .window = self.win.id, .data = .{ .text = out[0..len] } });
    }

    // ---- pointer -----------------------------------------------------------

    fn pointerEnter(self: *Window, x: f64, y: f64) void {
        self.plat.core.push(.{ .window = self.win.id, .data = .{ .pointer_enter = .{ .x = self.logical(x), .y = self.logical(y) } } });
    }

    fn pointerLeave(self: *Window) void {
        self.plat.core.push(.{ .window = self.win.id, .data = .pointer_leave });
    }

    /// While locked the pointer is warped back to the centre on every move;
    /// XInput2 raw motion reports the deltas, or core motion without XI2.
    fn pointerMotion(self: *Window, x: f64, y: f64) void {
        const p = self.plat;
        if (self.lock != .locked) {
            p.core.push(.{ .window = self.win.id, .data = .{ .pointer_motion = .{ .x = self.logical(x), .y = self.logical(y) } } });
            return;
        }
        const cx: f64 = @floatFromInt(self.pixels[0] / 2);
        const cy: f64 = @floatFromInt(self.pixels[1] / 2);
        if (x == cx and y == cy) return;
        if (p.xi == null) {
            const dx = self.logical(x - cx);
            const dy = self.logical(y - cy);
            p.core.push(.{ .window = self.win.id, .data = .{ .relative_motion = .{ .dx = dx, .dy = dy, .dx_unaccel = dx, .dy_unaccel = dy } } });
        }
        _ = p.x.XWarpPointer(p.dpy, abi.None, self.xwin, 0, 0, 0, 0, @intFromFloat(cx), @intFromFloat(cy));
    }

    fn pointerButton(self: *Window, code: u32, down: bool, x: f64, y: f64) void {
        const p = self.plat;
        if (code >= 4 and code <= 7) {
            if (!down) return;
            const steps: f32 = if (code == 4 or code == 6) -1 else 1;
            const vertical = code <= 5;
            p.core.push(.{ .window = self.win.id, .data = .{ .scroll = .{
                .dx = if (vertical) 0 else steps * wheel_px,
                .dy = if (vertical) steps * wheel_px else 0,
                .steps_x = if (vertical) 0 else steps,
                .steps_y = if (vertical) steps else 0,
                .x = self.logical(x),
                .y = self.logical(y),
            } } });
            return;
        }
        const lx = self.logical(x);
        const ly = self.logical(y);
        const button = mapButton(code);
        const clicks = if (down) p.clicks.press(button, sys.nowNs(), lx, ly) else @max(1, p.clicks.count);
        p.core.push(.{ .window = self.win.id, .data = .{ .pointer_button = .{ .button = button, .down = down, .x = lx, .y = ly, .clicks = clicks, .code = code } } });
    }

    /// XInput2 smooth scrolling: valuator deltas over the axis increment are
    /// notches. Emulated events only move the baseline.
    fn smoothScroll(self: *Window, d: *Device, vals: abi.XIValuatorState, emulated: bool, x: f64, y: f64) void {
        const p = self.plat;
        var steps: [2]f64 = .{ 0, 0 };
        for (d.axes[0..d.n_axes]) |*ax| {
            const v = abi.valuator(vals, ax.number) orelse continue;
            if (ax.last) |last| if (ax.increment != 0) {
                steps[@intFromBool(ax.vertical)] += (v - last) / ax.increment;
            };
            ax.last = v;
        }
        if (emulated or (steps[0] == 0 and steps[1] == 0)) return;
        const finger = d.touchpad;
        p.core.push(.{ .window = self.win.id, .data = .{ .scroll = .{
            .dx = @floatCast(steps[0] * wheel_px),
            .dy = @floatCast(steps[1] * wheel_px),
            .steps_x = if (finger) 0 else @floatCast(steps[0]),
            .steps_y = if (finger) 0 else @floatCast(steps[1]),
            .source = if (finger) .finger else .wheel,
            .x = self.logical(x),
            .y = self.logical(y),
        } } });
        if (finger) p.finger_stop = .{ .window = self.win.id, .deadline = sys.nowNs() + finger_stop_ns };
    }

    /// Tablet pens: pressure and tilt from labelled valuators (best effort).
    fn pen(self: *Window, d: *const Device, phase: types.PenPhase, e: *const abi.XIDeviceEvent) void {
        const pr = d.pressure orelse return;
        const pressure = abi.valuator(e.valuators, pr.number) orelse 0;
        const tilt = struct {
            fn f(r: ?Range, vals: abi.XIValuatorState) f32 {
                const rr = r orelse return 0;
                return @floatCast(abi.valuator(vals, rr.number) orelse 0);
            }
        }.f;
        self.plat.core.push(.{ .window = self.win.id, .data = .{ .pen = .{
            .pen = @intCast(d.id),
            .phase = phase,
            .x = self.logical(e.event_x),
            .y = self.logical(e.event_y),
            .pressure = if (pr.max > pr.min) @floatCast((pressure - pr.min) / (pr.max - pr.min)) else 0,
            .tilt_x = tilt(d.tilt_x, e.valuators),
            .tilt_y = tilt(d.tilt_y, e.valuators),
        } } });
    }

    // ---- input method --------------------------------------------------------

    fn createIc(self: *Window) void {
        const p = self.plat;
        const im = p.im orelse return;
        const end: ?*anyopaque = null;
        const style = p.im_style;
        if (style & abi.XIMPreeditCallbacks != 0) {
            self.callbacks = .{
                .{ .client_data = self, .callback = @ptrCast(&preeditStart) },
                .{ .client_data = self, .callback = @ptrCast(&preeditDone) },
                .{ .client_data = self, .callback = @ptrCast(&preeditDraw) },
                .{ .client_data = self, .callback = @ptrCast(&preeditCaret) },
            };
            const list = p.x.XVaCreateNestedList(0, "preeditStartCallback", &self.callbacks[0], "preeditDoneCallback", &self.callbacks[1], "preeditDrawCallback", &self.callbacks[2], "preeditCaretCallback", &self.callbacks[3], end);
            defer _ = p.x.XFree(list);
            self.ic = p.x.XCreateIC(im, "inputStyle", style, "clientWindow", self.xwin, "focusWindow", self.xwin, "preeditAttributes", list, end);
        } else if (style & abi.XIMPreeditPosition != 0) {
            const list = p.x.XVaCreateNestedList(0, "spotLocation", &self.spot, end);
            defer _ = p.x.XFree(list);
            self.ic = p.x.XCreateIC(im, "inputStyle", style, "clientWindow", self.xwin, "focusWindow", self.xwin, "preeditAttributes", list, end);
        }
        if (self.ic == null) {
            self.ic = p.x.XCreateIC(im, "inputStyle", abi.XIMPreeditNothing | abi.XIMStatusNothing, "clientWindow", self.xwin, "focusWindow", self.xwin, end);
        }
        const ic = self.ic orelse return;
        p.x.XUnsetICFocus(ic);
        var filter: c_long = 0;
        if (p.x.XGetICValues(ic, "filterEvents", &filter, end) == null) {
            _ = p.x.XSelectInput(p.dpy, self.xwin, self.event_mask | filter);
        }
    }

    fn pushPreedit(self: *Window, highlight: ?[2]usize) void {
        const a = self.plat.core.events.payloadAllocator();
        var out: std.ArrayList(u8) = .empty;
        const range = highlight orelse .{ self.preedit_caret, self.preedit_caret };
        var offsets: [2]?u32 = .{ null, null };
        for (self.preedit.items, 0..) |cp, i| {
            for (range, 0..) |r, k| if (r == i) {
                offsets[k] = @intCast(out.items.len);
            };
            var b: [4]u8 = undefined;
            const n = std.unicode.utf8Encode(cp, &b) catch continue;
            out.appendSlice(a, b[0..n]) catch return;
        }
        if (self.preedit.items.len > 0) {
            for (&offsets) |*o| if (o.* == null) {
                o.* = @intCast(out.items.len);
            };
        }
        self.plat.core.push(.{ .window = self.win.id, .data = .{ .preedit = .{ .text = out.items, .cursor_begin = offsets[0], .cursor_end = offsets[1] } } });
    }

    fn preeditStart(_: ?abi.XIC, _: ?*anyopaque, _: ?*anyopaque) callconv(.c) c_int {
        return -1;
    }

    fn preeditDone(_: ?abi.XIC, client: ?*anyopaque, _: ?*anyopaque) callconv(.c) void {
        const self: *Window = @ptrCast(@alignCast(client.?));
        self.preedit.clearRetainingCapacity();
        self.preedit_caret = 0;
        self.pushPreedit(null);
    }

    /// Replace `chg_length` characters at `chg_first` with the new text; the
    /// first reverse or highlight run marks the selected clause.
    fn preeditDraw(_: ?abi.XIC, client: ?*anyopaque, call: ?*abi.XIMPreeditDraw) callconv(.c) void {
        const self: *Window = @ptrCast(@alignCast(client.?));
        const d = call orelse return;
        const a = self.plat.alloc;
        const len = self.preedit.items.len;
        const first: usize = @min(len, @as(usize, @intCast(@max(0, d.chg_first))));
        const count: usize = @min(len - first, @as(usize, @intCast(@max(0, d.chg_length))));
        var chars: std.ArrayList(u21) = .empty;
        defer chars.deinit(a);
        var highlight: ?[2]usize = null;
        if (d.text) |t| if (t.string) |s| {
            if (t.encoding_is_wchar != 0) {
                const w: [*]const u32 = @ptrCast(@alignCast(s));
                for (w[0..t.length]) |c| chars.append(a, std.math.cast(u21, c) orelse '?') catch return;
            } else {
                const mb: [*:0]const u8 = @ptrCast(s);
                var it = (std.unicode.Utf8View.init(std.mem.span(mb)) catch return).iterator();
                while (it.nextCodepoint()) |c| chars.append(a, c) catch return;
            }
            if (t.feedback) |fb| {
                const n = @min(t.length, chars.items.len);
                var i: usize = 0;
                while (i < n and fb[i] & (abi.XIMReverse | abi.XIMHighlight) == 0) i += 1;
                if (i < n) {
                    var j = i;
                    while (j < n and fb[j] == fb[i]) j += 1;
                    highlight = .{ first + i, first + j };
                }
            }
        };
        self.preedit.replaceRange(a, first, count, chars.items) catch return;
        self.preedit_caret = @min(self.preedit.items.len, @as(usize, @intCast(@max(0, d.caret))));
        self.pushPreedit(highlight);
    }

    fn preeditCaret(_: ?abi.XIC, client: ?*anyopaque, call: ?*abi.XIMPreeditCaret) callconv(.c) void {
        const self: *Window = @ptrCast(@alignCast(client.?));
        const c = call orelse return;
        self.preedit_caret = @min(self.preedit.items.len, @as(usize, @intCast(@max(0, c.position))));
        self.pushPreedit(null);
    }

    // ---- window management ---------------------------------------------------

    fn setHints(self: *Window, urgent: bool) void {
        const input_hint: c_ulong = 1;
        const state_hint: c_ulong = 2;
        const urgency_hint: c_ulong = 256;
        var h: [9]c_ulong = @splat(0);
        h[0] = input_hint | state_hint | if (urgent) urgency_hint else 0;
        h[1] = 1;
        h[2] = if (self.wanted_mode == .minimized) 3 else 1;
        self.plat.setProp32(self.xwin, self.plat.atoms.WM_HINTS, self.plat.atoms.WM_HINTS, &h);
    }

    fn applyHints(self: *Window) void {
        self.applyHintsFor(self.pixels);
    }

    /// WM_NORMAL_HINTS; a fixed-size window pins min and max to `size`.
    fn applyHintsFor(self: *Window, size: [2]c_uint) void {
        var h: [18]c_ulong = @splat(0);
        if (self.user_pos) {
            h[0] |= 1 | 4;
            h[1] = @bitCast(@as(c_long, self.pos[0]));
            h[2] = @bitCast(@as(c_long, self.pos[1]));
        }
        const min: ?[2]c_uint = if (!self.resizable) size else if (self.min) |m| self.toPixels(m) else null;
        const max: ?[2]c_uint = if (!self.resizable) size else if (self.max) |m| self.toPixels(m) else null;
        if (min) |m| {
            h[0] |= 16;
            h[5] = m[0];
            h[6] = m[1];
        }
        if (max) |m| {
            h[0] |= 32;
            h[7] = m[0];
            h[8] = m[1];
        }
        self.plat.setProp32(self.xwin, abi.XA.WM_NORMAL_HINTS, abi.XA.WM_SIZE_HINTS, &h);
    }

    /// `_NET_WM_STATE` for a window the WM does not manage yet.
    fn writeInitialState(self: *Window) void {
        const at = &self.plat.atoms;
        var list: [4]c_ulong = undefined;
        var n: usize = 0;
        if (self.wanted_mode == .maximized) {
            list[0] = at._NET_WM_STATE_MAXIMIZED_VERT;
            list[1] = at._NET_WM_STATE_MAXIMIZED_HORZ;
            n = 2;
        }
        if (self.wanted_mode == .fullscreen) {
            list[n] = at._NET_WM_STATE_FULLSCREEN;
            n += 1;
        }
        if (self.above) {
            list[n] = at._NET_WM_STATE_ABOVE;
            n += 1;
        }
        self.plat.setProp32(self.xwin, at._NET_WM_STATE, abi.XA.ATOM, list[0..n]);
    }

    fn netState(self: *Window, on: bool, a: Atom, b: Atom) void {
        self.plat.sendToRoot(self.xwin, self.plat.atoms._NET_WM_STATE, .{ @intFromBool(on), @bitCast(a), @bitCast(b), 1, 0 });
    }

    fn readMode(self: *Window) void {
        const p = self.plat;
        const at = &p.atoms;
        var hidden = false;
        var fs = false;
        var mv = false;
        var mh = false;
        if (p.getProp(self.xwin, at._NET_WM_STATE, abi.XA.ATOM, false)) |prop| {
            defer prop.deinit(p);
            for (prop.longs()) |a| {
                hidden = hidden or a == at._NET_WM_STATE_HIDDEN;
                fs = fs or a == at._NET_WM_STATE_FULLSCREEN;
                mv = mv or a == at._NET_WM_STATE_MAXIMIZED_VERT;
                mh = mh or a == at._NET_WM_STATE_MAXIMIZED_HORZ;
            }
        }
        if (p.getProp(self.xwin, at.WM_STATE, at.WM_STATE, false)) |prop| {
            defer prop.deinit(p);
            hidden = hidden or (prop.longs().len > 0 and prop.longs()[0] == 3);
        }
        // Our own initial state property is not the WM's answer yet.
        if (!p.wm) return;
        self.reportMode(if (hidden) .minimized else if (fs) .fullscreen else if (mv and mh) .maximized else .normal);
    }

    fn reportMode(self: *Window, m: types.WindowMode) void {
        if (m == self.mode) return;
        self.mode = m;
        self.syncBlur();
        self.syncShape();
        self.plat.core.push(.{ .window = self.win.id, .data = .{ .mode = m } });
    }

    /// Without a window manager, maximize and fullscreen resize to the display.
    fn emulateMode(self: *Window, m: types.WindowMode) void {
        const p = self.plat;
        switch (m) {
            .minimized => _ = p.x.XUnmapWindow(p.dpy, self.xwin),
            .normal => {
                if (!self.mapped) _ = p.x.XMapWindow(p.dpy, self.xwin);
                if (self.restore) |r| _ = p.x.XMoveResizeWindow(p.dpy, self.xwin, r[0], r[1], @intCast(r[2]), @intCast(r[3]));
                self.restore = null;
            },
            .maximized, .fullscreen => {
                if (self.mode == .minimized) _ = p.x.XMapWindow(p.dpy, self.xwin);
                const d = p.core.display(self.display) orelse p.core.primaryDisplay() orelse return;
                const r = if (m == .fullscreen) d.bounds else d.work_area;
                if (self.restore == null) self.restore = .{ self.pos[0], self.pos[1], @intCast(self.pixels[0]), @intCast(self.pixels[1]) };
                const s = p.scale;
                _ = p.x.XMoveResizeWindow(p.dpy, self.xwin, @intFromFloat(r.x * s), @intFromFloat(r.y * s), @intFromFloat(r.width * s), @intFromFloat(r.height * s));
            },
        }
        self.reportMode(m);
    }

    fn moveResize(self: *Window, direction: c_long) void {
        const p = self.plat;
        // The WM cannot grab the pointer while our implicit grab holds it.
        _ = p.x.XUngrabPointer(p.dpy, abi.CurrentTime);
        if (p.xi) |xi| _ = xi.XIUngrabDevice(p.dpy, p.last_device, abi.CurrentTime);
        _ = p.x.XFlush(p.dpy);
        p.sendToRoot(self.xwin, p.atoms._NET_WM_MOVERESIZE, .{ p.last_root[0], p.last_root[1], direction, p.last_button, 1 });
    }

    fn grab(self: *Window) bool {
        const p = self.plat;
        const mask: c_uint = @intCast(abi.ButtonPressMask | abi.ButtonReleaseMask | abi.PointerMotionMask);
        const cursor = if (self.lock == .locked) p.blankCursor() else abi.None;
        if (p.x.XGrabPointer(p.dpy, self.xwin, 1, mask, abi.GrabModeAsync, abi.GrabModeAsync, self.xwin, cursor, abi.CurrentTime) != abi.GrabSuccess) return false;
        if (self.lock == .locked) {
            _ = p.x.XWarpPointer(p.dpy, abi.None, self.xwin, 0, 0, 0, 0, @intCast(self.pixels[0] / 2), @intCast(self.pixels[1] / 2));
            p.selectXi(p.root, abi.XI.AllMasterDevices, &.{abi.XI.RawMotion});
        }
        return true;
    }

    fn applyCursor(self: *Window) void {
        const p = self.plat;
        const c = if (self.cursor_hidden or self.lock == .locked) p.blankCursor() else if (self.custom_cursor != 0) self.custom_cursor else p.loadCursor(self.cursor);
        _ = p.x.XDefineCursor(p.dpy, self.xwin, c);
    }

    // ---- contract --------------------------------------------------------------

    pub fn nativeSurface(self: *Window) types.NativeSurface {
        return .{ .x11 = .{ .display = self.plat.gpuDisplay(), .window = self.xwin } };
    }

    pub fn setTitle(self: *Window, title: []const u8) void {
        const p = self.plat;
        const ascii = for (title) |c| {
            if (c >= 0x80) break false;
        } else true;
        p.setProp8(self.xwin, p.atoms._NET_WM_NAME, p.atoms.UTF8_STRING, title);
        p.setProp8(self.xwin, p.atoms._NET_WM_ICON_NAME, p.atoms.UTF8_STRING, title);
        p.setProp8(self.xwin, abi.XA.WM_NAME, if (ascii) abi.XA.STRING else p.atoms.UTF8_STRING, title);
    }

    pub fn setSize(self: *Window, size: types.LogicalSize) void {
        const px = self.toPixels(size);
        if (!self.resizable) self.applyHintsFor(px);
        _ = self.plat.x.XResizeWindow(self.plat.dpy, self.xwin, px[0], px[1]);
    }

    pub fn setMinSize(self: *Window, size: ?types.LogicalSize) void {
        self.min = size;
        self.applyHints();
    }

    pub fn setMaxSize(self: *Window, size: ?types.LogicalSize) void {
        self.max = size;
        self.applyHints();
    }

    pub fn setPosition(self: *Window, pos: types.LogicalPoint) void {
        const s = self.plat.scale;
        self.user_pos = true;
        self.applyHints();
        _ = self.plat.x.XMoveWindow(self.plat.dpy, self.xwin, @intFromFloat(@round(pos.x * s)), @intFromFloat(@round(pos.y * s)));
    }

    pub fn setResizable(self: *Window, resizable: bool) void {
        self.resizable = resizable;
        self.applyHints();
    }

    pub fn setDecorations(self: *Window, decorations: types.Decorations) void {
        const p = self.plat;
        p.setProp32(self.xwin, p.atoms._MOTIF_WM_HINTS, p.atoms._MOTIF_WM_HINTS, &.{ 2, 0, @intFromBool(decorations == .system), 0, 0 });
        p.core.push(.{ .window = self.win.id, .data = .{ .decorations = decorations == .none } });
    }

    pub fn setMode(self: *Window, m: types.WindowMode) void {
        const p = self.plat;
        const at = &p.atoms;
        self.wanted_mode = m;
        if (self.withdrawn) {
            self.writeInitialState();
            self.setHints(false);
            return;
        }
        if (!p.wm) return self.emulateMode(m);
        if (m == .minimized) {
            _ = p.x.XIconifyWindow(p.dpy, self.xwin, p.screen);
            return;
        }
        if (self.mode == .minimized) _ = p.x.XMapRaised(p.dpy, self.xwin);
        self.netState(m == .fullscreen, at._NET_WM_STATE_FULLSCREEN, 0);
        self.netState(m == .maximized, at._NET_WM_STATE_MAXIMIZED_VERT, at._NET_WM_STATE_MAXIMIZED_HORZ);
    }

    pub fn setVisible(self: *Window, visible: bool) void {
        const p = self.plat;
        if (visible) {
            self.withdrawn = false;
            if (!p.wm and self.wanted_mode == .minimized) {
                p.core.push(.{ .window = self.win.id, .data = .{ .visible = false } });
                return self.reportMode(.minimized);
            }
            _ = p.x.XMapWindow(p.dpy, self.xwin);
            if (!p.wm and self.wanted_mode != .normal) self.emulateMode(self.wanted_mode);
        } else {
            self.withdrawn = true;
            _ = p.x.XWithdrawWindow(p.dpy, self.xwin, p.screen);
        }
    }

    pub fn setAlwaysOnTop(self: *Window, on_top: bool) void {
        self.above = on_top;
        if (self.withdrawn) return self.writeInitialState();
        self.netState(on_top, self.plat.atoms._NET_WM_STATE_ABOVE, 0);
    }

    pub fn setOpacity(self: *Window, opacity: f32) void {
        const p = self.plat;
        if (opacity >= 1) {
            _ = p.x.XDeleteProperty(p.dpy, self.xwin, p.atoms._NET_WM_WINDOW_OPACITY);
            return;
        }
        const v: c_ulong = @intFromFloat(@round(@as(f64, opacity) * 0xffff_ffff));
        p.setProp32(self.xwin, p.atoms._NET_WM_WINDOW_OPACITY, abi.XA.CARDINAL, &.{v});
    }

    pub fn setCursor(self: *Window, cursor: types.Cursor) void {
        self.dropCursorImage();
        self.cursor = cursor;
        self.applyCursor();
    }

    pub fn setCursorImage(self: *Window, cursor: types.CursorImage) error{ OutOfMemory, Unsupported }!void {
        const a = self.plat.alloc;
        var copy = cursor;
        copy.image = try cursor.image.dupe(a);
        const old = self.cursor_image;
        self.cursor_image = copy;
        self.renderCursor() catch |err| {
            copy.image.deinit(a);
            self.cursor_image = old;
            return err;
        };
        if (old) |o| o.image.deinit(a);
        self.applyCursor();
    }

    /// Make a server cursor from the image at the current scale.
    fn renderCursor(self: *Window) error{ OutOfMemory, Unsupported }!void {
        const p = self.plat;
        const cursor = self.cursor_image orelse return;
        const made = try p.makeCursor(cursor);
        if (self.custom_cursor != 0) _ = p.x.XFreeCursor(p.dpy, self.custom_cursor);
        self.custom_cursor = made;
    }

    fn dropCursorImage(self: *Window) void {
        const p = self.plat;
        if (self.custom_cursor != 0) _ = p.x.XFreeCursor(p.dpy, self.custom_cursor);
        self.custom_cursor = 0;
        if (self.cursor_image) |c| c.image.deinit(p.alloc);
        self.cursor_image = null;
    }

    /// `_NET_WM_ICON`: for each size its width, height and straight ARGB.
    pub fn setIcon(self: *Window, images: []const types.Image) error{OutOfMemory}!void {
        const p = self.plat;
        if (images.len == 0) {
            _ = p.x.XDeleteProperty(p.dpy, self.xwin, p.atoms._NET_WM_ICON);
            return;
        }
        var data: std.ArrayList(c_ulong) = .empty;
        defer data.deinit(p.alloc);
        for (images) |img| {
            const n = @as(usize, img.width) * img.height;
            try data.ensureUnusedCapacity(p.alloc, n + 2);
            data.appendSliceAssumeCapacity(&.{ img.width, img.height });
            for (0..n) |i| data.appendAssumeCapacity(img.argb(i));
        }
        p.setProp32(self.xwin, p.atoms._NET_WM_ICON, abi.XA.CARDINAL, data.items);
    }

    pub fn setCursorVisible(self: *Window, visible: bool) void {
        self.cursor_hidden = !visible;
        self.applyCursor();
    }

    pub fn setPointerLock(self: *Window, lock: types.PointerLock) bool {
        const p = self.plat;
        if (self.lock != .none) {
            _ = p.x.XUngrabPointer(p.dpy, abi.CurrentTime);
            if (self.lock == .locked) p.selectXi(p.root, abi.XI.AllMasterDevices, &.{});
        }
        self.lock = lock;
        defer self.applyCursor();
        if (lock == .none) return true;
        if (!self.grab()) {
            self.lock = .none;
            return false;
        }
        return true;
    }

    pub fn warpPointer(self: *Window, pos: types.LogicalPoint) void {
        const s = self.plat.scale;
        _ = self.plat.x.XWarpPointer(self.plat.dpy, abi.None, self.xwin, 0, 0, 0, 0, @intFromFloat(@round(pos.x * s)), @intFromFloat(@round(pos.y * s)));
    }

    pub fn startMove(self: *Window) void {
        self.moveResize(8);
    }

    pub fn startResize(self: *Window, edge: types.ResizeEdge) void {
        self.moveResize(switch (edge) {
            .top_left => 0,
            .top => 1,
            .top_right => 2,
            .right => 3,
            .bottom_right => 4,
            .bottom => 5,
            .bottom_left => 6,
            .left => 7,
        });
    }

    pub fn showWindowMenu(self: *Window, pos: types.LogicalPoint) void {
        const p = self.plat;
        const s = p.scale;
        const x = self.pos[0] + @as(c_int, @intFromFloat(pos.x * s));
        const y = self.pos[1] + @as(c_int, @intFromFloat(pos.y * s));
        _ = p.x.XUngrabPointer(p.dpy, abi.CurrentTime);
        p.sendToRoot(self.xwin, p.atoms._GTK_SHOW_WINDOW_MENU, .{ p.last_device, x, y, 0, 0 });
    }

    pub fn requestAttention(self: *Window) void {
        self.setHints(true);
        if (!self.withdrawn) self.netState(true, self.plat.atoms._NET_WM_STATE_DEMANDS_ATTENTION, 0);
    }

    pub fn activate(self: *Window) void {
        const p = self.plat;
        if (p.wm) return p.sendToRoot(self.xwin, p.atoms._NET_ACTIVE_WINDOW, .{ 1, @bitCast(p.last_time), 0, 0, 0 });
        _ = p.x.XRaiseWindow(p.dpy, self.xwin);
        if (self.mapped) _ = p.x.XSetInputFocus(p.dpy, self.xwin, abi.RevertToParent, abi.CurrentTime);
    }

    pub fn setTextInput(self: *Window, state: ?types.TextInputState) void {
        const p = self.plat;
        const s = state orelse {
            self.text_input = false;
            if (self.ic) |c| p.x.XUnsetICFocus(c);
            if (self.preedit.items.len > 0) {
                self.preedit.clearRetainingCapacity();
                self.pushPreedit(null);
            }
            return;
        };
        self.text_input = true;
        const sc = p.scale;
        self.spot = .{
            .x = @intFromFloat(std.math.clamp(s.caret.x * sc, -32768, 32767)),
            .y = @intFromFloat(std.math.clamp((s.caret.y + s.caret.height) * sc, -32768, 32767)),
        };
        const c = self.ic orelse return;
        const end: ?*anyopaque = null;
        const list = p.x.XVaCreateNestedList(0, "spotLocation", &self.spot, end);
        defer _ = p.x.XFree(list);
        _ = p.x.XSetICValues(c, "preeditAttributes", list, end);
        if (self.focused) p.x.XSetICFocus(c);
    }

    pub fn startDrag(self: *Window, options: types.DragOptions, data: *Payload) error{ OutOfMemory, DragRefused }!void {
        try drag.start(self.plat, self, options, data);
    }

    pub fn setDropAction(self: *Window, _: types.DragAction) void {
        clip.sendStatus(self.plat, self);
    }

    pub fn requestFrame(self: *Window) void {
        self.frame_owed = true;
    }

    pub fn setParent(self: *Window, parent: ?*os.Window) void {
        const p = self.plat;
        const pw = parent orelse {
            _ = p.x.XDeleteProperty(p.dpy, self.xwin, abi.XA.WM_TRANSIENT_FOR);
            return;
        };
        if (pw.impl != .x11) return;
        p.setProp32(self.xwin, abi.XA.WM_TRANSIENT_FOR, abi.XA.WINDOW, &.{pw.impl.x11.xwin});
    }

    /// The portal's parent-window form: `x11:` and the id in hex.
    pub fn exportHandle(self: *Window, buf: []u8) []const u8 {
        return std.fmt.bufPrint(buf, "x11:{x}", .{self.xwin}) catch "";
    }

    /// Where the window's content starts on screen, asked of the server so
    /// it is right under any window manager (a reparenting one reports
    /// frame-relative positions otherwise).
    pub fn screenOrigin(self: *Window) ?types.LogicalPoint {
        const p = self.plat;
        var pos: [2]c_int = .{ 0, 0 };
        var child: XWindow = 0;
        if (p.x.XTranslateCoordinates(p.dpy, self.xwin, p.root, 0, 0, &pos[0], &pos[1], &child) == 0) return null;
        return .{ .x = @as(f32, @floatFromInt(pos[0])) / p.scale, .y = @as(f32, @floatFromInt(pos[1])) / p.scale };
    }

    /// Suspend the X screen saver (MIT-SCREEN-SAVER) while any window asks.
    /// Desktops run idle timers of their own, so this is only part of it.
    pub fn setIdleInhibit(self: *Window, on: bool) types.IdleInhibit {
        const p = self.plat;
        if (on == self.xss_held) return if (on) .partial else .unavailable;
        if (on and !p.loadXss()) return .unavailable;
        const xss = p.xss orelse return .unavailable;
        self.xss_held = on;
        if (on) p.xss_holds += 1 else p.xss_holds -= 1;
        if (p.xss_holds == @intFromBool(on)) {
            xss.XScreenSaverSuspend(p.dpy, @intFromBool(on));
            _ = p.x.XFlush(p.dpy);
        }
        return if (on) .partial else .unavailable;
    }

    /// Activate with a startup-notification id from elsewhere: put it in
    /// `_NET_STARTUP_ID`, then ask with the time it carries (`_TIME<n>`),
    /// which is what lets window managers grant focus.
    pub fn activateWith(self: *Window, token: []const u8) void {
        const p = self.plat;
        p.setProp8(self.xwin, p.atoms._NET_STARTUP_ID, p.atoms.UTF8_STRING, token);
        const time = startupTime(token) orelse p.last_time;
        if (p.wm) {
            p.sendToRoot(self.xwin, p.atoms._NET_ACTIVE_WINDOW, .{ 1, @bitCast(time), 0, 0, 0 });
        } else {
            _ = p.x.XRaiseWindow(p.dpy, self.xwin);
            if (self.mapped) _ = p.x.XSetInputFocus(p.dpy, self.xwin, abi.RevertToParent, abi.CurrentTime);
        }
        _ = p.x.XFlush(p.dpy);
    }
};

/// The X server time in a startup-notification id (`..._TIME12345`).
fn startupTime(token: []const u8) ?abi.Time {
    const at = std.mem.lastIndexOf(u8, token, "_TIME") orelse return null;
    const digits = token[at + "_TIME".len ..];
    var end: usize = 0;
    while (end < digits.len and std.ascii.isDigit(digits[end])) end += 1;
    return std.fmt.parseInt(abi.Time, digits[0..end], 10) catch null;
}

test "startup ids carry their time" {
    try std.testing.expectEqual(@as(?abi.Time, 4242), startupTime("zer0-1234-host-app-0_TIME4242"));
    try std.testing.expectEqual(@as(?abi.Time, null), startupTime("no time here"));
    try std.testing.expectEqual(@as(?abi.Time, null), startupTime("x_TIME"));
}

test "Xft.dpi parsing" {
    try std.testing.expectEqual(@as(?f32, 144), parseXftDpi("Xcursor.size:\t24\nXft.dpi:\t144\n"));
    try std.testing.expectEqual(@as(?f32, 96), parseXftDpi("  Xft.dpi: 96"));
    try std.testing.expectEqual(@as(?f32, null), parseXftDpi("Xft.antialias: 1\n"));
}

test "modifier state and modifier keys" {
    var m = modsFromState(abi.ShiftMask | abi.Mod2Mask);
    try std.testing.expect(m.shift and m.num_lock and !m.ctrl);
    applyModifierKey(&m, 0xffe3, true);
    applyModifierKey(&m, 0xffe1, false);
    try std.testing.expect(m.ctrl and !m.shift);
    applyModifierKey(&m, 0xfe03, true);
    try std.testing.expect(m.alt_gr);
}

test {
    _ = abi;
    _ = clip;
    _ = x11_display;
}
