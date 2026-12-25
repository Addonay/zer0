const std = @import("std");
const build_options = @import("build_options");
const h = @import("c");
const wio = @import("../wio.zig");
const internal = @import("../wio.internal.zig");
const unix = @import("../unix.zig");
const DynLib = @import("DynLib.zig");
const log = std.log.scoped(.wio);

var imports: extern struct {
    XOpenDisplay: *const fn ([*c]const u8) callconv(.c) ?*h.Display,
    XCloseDisplay: *const fn (?*h.Display) callconv(.c) c_int,
    XInternAtom: *const fn (?*h.Display, [*c]const u8, c_int) callconv(.c) h.Atom,
    XInternAtoms: *const fn (?*h.Display, [*c][*c]u8, c_int, c_int, [*c]h.Atom) callconv(.c) c_int,
    XGetAtomName: *const fn (?*h.Display, h.Atom) callconv(.c) [*c]u8,
    XSetLocaleModifiers: *const fn ([*c]const u8) callconv(.c) [*c]u8,
    XOpenIM: *const fn (?*h.Display, ?*h.struct__XrmHashBucketRec, [*c]u8, [*c]u8) callconv(.c) h.XIM,
    XCloseIM: *const fn (h.XIM) callconv(.c) c_int,
    XGetIMValues: *const fn (h.XIM, ...) callconv(.c) [*c]u8,
    XFree: *const fn (?*anyopaque) callconv(.c) c_int,
    XkbLibraryVersion: *const fn ([*c]c_int, [*c]c_int) callconv(.c) c_int,
    XkbQueryExtension: *const fn (?*h.Display, [*c]c_int, [*c]c_int, [*c]c_int, [*c]c_int, [*c]c_int) callconv(.c) c_int,
    XkbSelectEvents: *const fn (?*h.Display, c_uint, c_uint, c_uint) callconv(.c) c_int,
    XkbSetDetectableAutoRepeat: *const fn (?*h.Display, c_int, [*c]c_int) callconv(.c) c_int,
    XkbGetState: *const fn (?*h.Display, c_uint, h.XkbStatePtr) callconv(.c) c_int,
    XkbGetMap: *const fn (?*h.Display, c_uint, c_uint) callconv(.c) h.XkbDescPtr,
    XkbFreeKeyboard: *const fn (h.XkbDescPtr, c_uint, c_int) callconv(.c) void,
    XkbGetNames: *const fn (?*h.Display, c_uint, h.XkbDescPtr) callconv(.c) c_int,
    XGetDefault: *const fn (?*h.Display, [*c]const u8, [*c]const u8) callconv(.c) [*c]u8,
    XFlush: *const fn (?*h.Display) callconv(.c) c_int,
    XSync: *const fn (?*h.Display, c_int) callconv(.c) c_int,
    XSelectInput: *const fn (?*h.Display, h.Window, c_long) callconv(.c) c_int,
    XSetErrorHandler: *const fn (?*const fn (?*h.Display, [*c]h.XErrorEvent) callconv(.c) c_int) callconv(.c) ?*const fn (?*h.Display, [*c]h.XErrorEvent) callconv(.c) c_int,
    XCreateWindow: *const fn (?*h.Display, h.Window, c_int, c_int, c_uint, c_uint, c_uint, c_int, c_uint, [*c]h.Visual, c_ulong, [*c]h.XSetWindowAttributes) callconv(.c) h.Window,
    XDestroyWindow: *const fn (?*h.Display, h.Window) callconv(.c) c_int,
    XRaiseWindow: *const fn (?*h.Display, h.Window) callconv(.c) c_int,
    XAllocSizeHints: *const fn () callconv(.c) [*c]h.XSizeHints,
    XSetWMNormalHints: *const fn (?*h.Display, h.Window, [*c]h.XSizeHints) callconv(.c) void,
    XQueryPointer: *const fn (?*h.Display, h.Window, *h.Window, *h.Window, *c_int, *c_int, *c_int, *c_int, *c_uint) callconv(.c) c_int,
    XMatchVisualInfo: *const fn (?*h.Display, c_int, c_int, c_int, *h.XVisualInfo) callconv(.c) c_int,
    XUnmapWindow: *const fn (?*h.Display, h.Window) callconv(.c) c_int,
    XMapWindow: *const fn (?*h.Display, h.Window) callconv(.c) c_int,
    XChangeProperty: *const fn (?*h.Display, h.Window, h.Atom, h.Atom, c_int, c_int, [*c]const u8, c_int) callconv(.c) c_int,
    XDeleteProperty: *const fn (?*h.Display, h.Window, h.Atom) callconv(.c) c_int,
    XVaCreateNestedList: *const fn (c_int, ...) callconv(.c) h.XVaNestedList,
    XCreateIC: *const fn (h.XIM, ...) callconv(.c) h.XIC,
    XDestroyIC: *const fn (h.XIC) callconv(.c) void,
    XNextEvent: *const fn (?*h.Display, [*c]h.XEvent) callconv(.c) c_int,
    XPending: *const fn (?*h.Display) callconv(.c) c_int,
    XGetInputFocus: *const fn (?*h.Display, [*c]h.Window, [*c]c_int) callconv(.c) c_int,
    XFilterEvent: *const fn ([*c]h.XEvent, h.Window) callconv(.c) c_int,
    XPeekEvent: *const fn (?*h.Display, [*c]h.XEvent) callconv(.c) c_int,
    XGetWindowProperty: *const fn (?*h.Display, h.Window, h.Atom, c_long, c_long, c_int, h.Atom, [*c]h.Atom, [*c]c_int, [*c]c_ulong, [*c]c_ulong, [*c][*c]u8) callconv(.c) c_int,
    XLookupKeysym: *const fn ([*c]h.XKeyEvent, c_int) callconv(.c) h.KeySym,
    Xutf8LookupString: *const fn (h.XIC, [*c]h.XKeyPressedEvent, [*c]u8, c_int, [*c]h.KeySym, [*c]c_int) callconv(.c) c_int,
    XSendEvent: *const fn (?*h.Display, h.Window, c_int, c_long, [*c]h.XEvent) callconv(.c) c_int,
    XSetICValues: *const fn (h.XIC, ...) callconv(.c) [*c]u8,
    XConfigureWindow: *const fn (?*h.Display, h.Window, c_uint, [*c]h.XWindowChanges) callconv(.c) c_int,
    XReparentWindow: *const fn (?*h.Display, h.Window, h.Window, c_int, c_int) callconv(.c) c_int,
    XcursorLibraryLoadCursor: *const fn (dpy: ?*h.Display, file: [*c]const u8) callconv(.c) h.Cursor,
    XFreeCursor: *const fn (?*h.Display, h.Cursor) callconv(.c) c_int,
    XDefineCursor: *const fn (?*h.Display, h.Window, h.Cursor) callconv(.c) c_int,
    XCreatePixmap: *const fn (?*h.Display, h.Drawable, c_uint, c_uint, c_uint) callconv(.c) h.Pixmap,
    XCreateGC: *const fn (?*h.Display, h.Drawable, c_ulong, [*c]h.XGCValues) callconv(.c) h.GC,
    XFreeGC: *const fn (?*h.Display, h.GC) callconv(.c) c_int,
    XDrawPoint: *const fn (?*h.Display, h.Drawable, h.GC, c_int, c_int) callconv(.c) c_int,
    XCreatePixmapCursor: *const fn (?*h.Display, h.Pixmap, h.Pixmap, [*c]h.XColor, [*c]h.XColor, c_uint, c_uint) callconv(.c) h.Cursor,
    XIconifyWindow: *const fn (?*h.Display, h.Window, c_int) callconv(.c) c_int,
    XGrabPointer: *const fn (?*h.Display, h.Window, c_int, c_uint, c_int, c_int, h.Window, h.Cursor, h.Time) callconv(.c) c_int,
    XUngrabPointer: *const fn (?*h.Display, h.Time) callconv(.c) c_int,
    XWarpPointer: *const fn (?*h.Display, h.Window, h.Window, c_int, c_int, c_uint, c_uint, c_int, c_int) callconv(.c) c_int,
    XSetClassHint: *const fn (?*h.Display, h.Window, [*c]h.XClassHint) callconv(.c) c_int,
    XSetSelectionOwner: *const fn (?*h.Display, h.Atom, h.Window, h.Time) callconv(.c) c_int,
    XGetSelectionOwner: *const fn (?*h.Display, h.Atom) callconv(.c) h.Window,
    XConvertSelection: *const fn (?*h.Display, h.Atom, h.Atom, h.Atom, h.Window, h.Time) callconv(.c) c_int,
    XTranslateCoordinates: *const fn (?*h.Display, h.Window, h.Window, c_int, c_int, [*c]c_int, [*c]c_int, [*c]h.Window) callconv(.c) c_int,
    XCheckTypedWindowEvent: *const fn (?*h.Display, h.Window, c_int, [*c]h.XEvent) callconv(.c) c_int,
    XCreateColormap: *const fn (?*h.Display, h.Window, [*c]h.Visual, c_int) callconv(.c) h.Colormap,
    XFreeColormap: *const fn (?*h.Display, h.Colormap) callconv(.c) c_int,
    XCreateImage: *const fn (?*h.Display, [*c]h.Visual, c_uint, c_int, c_int, [*c]u8, c_uint, c_uint, c_int, c_int) callconv(.c) [*c]h.XImage,
    XPutImage: *const fn (?*h.Display, h.Drawable, h.GC, [*c]h.XImage, c_int, c_int, c_int, c_int, c_uint, c_uint) callconv(.c) c_int,
    XRRQueryExtension: *const fn (dpy: ?*h.Display, event_base_return: [*c]c_int, error_base_return: [*c]c_int) callconv(.c) c_int,
    XRRSelectInput: *const fn (dpy: ?*h.Display, window: h.Window, mask: c_int) callconv(.c) void,
    XRRGetScreenResources: *const fn (dpy: ?*h.Display, window: h.Window) callconv(.c) [*c]h.XRRScreenResources,
    XRRGetScreenResourcesCurrent: *const fn (dpy: ?*h.Display, window: h.Window) callconv(.c) [*c]h.XRRScreenResources,
    XRRFreeScreenResources: *const fn (resources: [*c]h.XRRScreenResources) callconv(.c) void,
    XRRGetOutputInfo: *const fn (dpy: ?*h.Display, resources: [*c]h.XRRScreenResources, output: h.RROutput) callconv(.c) [*c]h.XRROutputInfo,
    XRRFreeOutputInfo: *const fn (outputInfo: [*c]h.XRROutputInfo) callconv(.c) void,
    XRRGetOutputPrimary: *const fn (dpy: ?*h.Display, window: h.Window) callconv(.c) h.RROutput,
    XRRGetCrtcInfo: *const fn (dpy: ?*h.Display, resources: [*c]h.XRRScreenResources, crtc: h.RRCrtc) callconv(.c) [*c]h.XRRCrtcInfo,
    XRRFreeCrtcInfo: *const fn (crtcInfo: [*c]h.XRRCrtcInfo) callconv(.c) void,
    glXQueryExtensionsString: *const fn (dpy: ?*h.Display, screen: c_int) callconv(.c) [*c]const u8,
    glXGetProcAddress: *const fn (procname: [*c]const h.GLubyte) callconv(.c) ?*const fn () callconv(.c) void,
    glXChooseFBConfig: *const fn (dpy: ?*h.Display, screen: c_int, attribList: [*c]const c_int, nitems: [*c]c_int) callconv(.c) [*c]h.GLXFBConfig,
    glXGetVisualFromFBConfig: *const fn (dpy: ?*h.Display, config: h.GLXFBConfig) callconv(.c) [*c]h.XVisualInfo,
    glXCreateNewContext: *const fn (dpy: ?*h.Display, config: h.GLXFBConfig, renderType: c_int, shareList: h.GLXContext, direct: c_int) callconv(.c) h.GLXContext,
    glXDestroyContext: *const fn (dpy: ?*h.Display, ctx: h.GLXContext) callconv(.c) void,
    glXMakeCurrent: *const fn (dpy: ?*h.Display, drawable: h.GLXDrawable, ctx: h.GLXContext) callconv(.c) c_int,
    glXSwapBuffers: *const fn (dpy: ?*h.Display, drawable: h.GLXDrawable) callconv(.c) void,
} = undefined;
const c = if (build_options.system_integration) h else &imports;

var glx: struct {
    swapIntervalEXT: h.PFNGLXSWAPINTERVALEXTPROC = null,
    createContextAttribsARB: h.PFNGLXCREATECONTEXTATTRIBSARBPROC = null,
} = .{};

var xfixes: struct {
    available: bool = false,
    event_base: c_int = -1,
    lib: ?DynLib = null,
    queryExtension: ?*const fn (?*h.Display, [*c]c_int, [*c]c_int) callconv(.c) c_int = null,
    selectSelectionInput: ?*const fn (?*h.Display, h.Window, h.Atom, c_ulong) callconv(.c) void = null,
} = .{};

var atoms: blk: {
    const names = [_][]const u8{
        "_MOTIF_WM_HINTS",
        "_NET_WM_MOVERESIZE",
        "_NET_WORKAREA",
        "_NET_ACTIVE_WINDOW",
        "_NET_WM_WINDOW_OPACITY",
        "RESOURCE_MANAGER",
        "WM_PROTOCOLS",
        "WM_DELETE_WINDOW",
        "_NET_WM_NAME",
        "_NET_WM_STATE",
        "_NET_WM_STATE_MAXIMIZED_VERT",
        "_NET_WM_STATE_MAXIMIZED_HORZ",
        "_NET_WM_STATE_FULLSCREEN",
        "_NET_WM_STATE_ABOVE",
        "_NET_WM_STATE_DEMANDS_ATTENTION",
        "CLIPBOARD",
        "UTF8_STRING",
        "TARGETS",
        "INCR",
        "SELECTION",
        "ZER0_FORMATS",
        "TEXT",
        "text/plain",
        "text/plain;charset=utf-8",
    } ++ if (build_options.drop) .{
        "XdndAware",
        "XdndEnter",
        "XdndPosition",
        "XdndStatus",
        "XdndLeave",
        "XdndDrop",
        "XdndFinished",
        "XdndTypeList",
        "XdndSelection",
        "XdndActionCopy",
        "text/uri-list",
    } else .{};
    const types: [names.len]type = @splat(h.Atom);
    const attrs: [names.len]std.lang.Type.Struct.FieldAttributes = @splat(.{});
    break :blk @Struct(.@"extern", null, &names, &types, &attrs);
} = undefined;

const TrackedDisplay = struct {
    id: wio.DisplayId,
    rr_output: h.RROutput,
    info: wio.DisplayInfo,
    seen: bool = true,

    fn deinit(self: *TrackedDisplay) void {
        if (self.info.name.len > 0) internal.allocator.free(self.info.name);
        if (self.info.connector.len > 0) internal.allocator.free(self.info.connector);
        if (self.info.modes.len > 0) internal.allocator.free(self.info.modes);
    }
};

const PendingClipboardRead = struct {
    active: bool = false,
    target: wio.ClipboardTarget = .system,
    mime_buf: [128]u8 = undefined,
    mime_len: usize = 0,
    text_fallback_step: u8 = 0,
    is_text_cb: bool = false,
    text_cb: ?wio.Callback([]const u8) = null,
    data_cb: ?wio.Callback(wio.ClipboardData) = null,
    incr: bool = false,
    incr_buf: std.ArrayList(u8) = .empty,

    fn mime(self: *const PendingClipboardRead) []const u8 {
        return self.mime_buf[0..self.mime_len];
    }

    fn setMime(self: *PendingClipboardRead, m: []const u8) void {
        const n = @min(m.len, self.mime_buf.len);
        @memcpy(self.mime_buf[0..n], m[0..n]);
        self.mime_len = n;
    }

    fn reset(self: *PendingClipboardRead) void {
        self.active = false;
        self.incr = false;
        self.text_fallback_step = 0;
        self.text_cb = null;
        self.data_cb = null;
        self.incr_buf.clearRetainingCapacity();
    }
};

pub var globals: struct {
    libX11: DynLib = undefined,
    libXrandr: DynLib = undefined,
    libXcursor: DynLib = undefined,
    libGL: if (build_options.opengl) DynLib else void = undefined,
    libXext: if (build_options.vulkan) DynLib else void = undefined,
    windows: std.AutoHashMapUnmanaged(h.Window, *Window) = undefined,
    display: *h.Display = undefined,
    clipboard_window: h.Window = 0,
    im: h.XIM = undefined,
    im_style: h.XIMStyle = 0,
    xkb_event_code: c_int = undefined,
    detectable_autorepeat: bool = false,
    keycodes: [248]wio.Key = undefined,
    xrr_event_base: c_int = undefined,
    scale: f32 = 1,
    xkb_mods: c_uint = 0,
    xkb_locked_mods: c_uint = 0,
    lr_mods: wio.Modifiers = .{},
    clipboard: [2]wio.ClipboardStore = .{ .{}, .{} },
    external_mimes: [2]std.ArrayList([]u8) = .{ .empty, .empty },
    pending_clip: PendingClipboardRead = .{},
    displays: std.ArrayList(TrackedDisplay) = .empty,
} = .{};

pub fn init() !bool {
    DynLib.load(&imports, &.{
        .{ .handle = &globals.libXrandr, .name = "libXrandr.so.2", .prefix = "XRR" },
        .{ .handle = &globals.libXcursor, .name = "libXcursor.so.1", .prefix = "Xcursor" },
        .{ .handle = &globals.libX11, .name = "libX11.so.6", .prefix = "X" },
    }) catch return false;
    errdefer globals.libX11.close();
    errdefer globals.libXrandr.close();
    errdefer globals.libXcursor.close();

    if (build_options.opengl) {
        DynLib.load(&imports, &.{.{ .handle = &globals.libGL, .name = "libGL.so.1", .prefix = "glX" }}) catch return false;
    }
    errdefer if (build_options.opengl) globals.libGL.close();

    if (build_options.vulkan) {
        // https://gitlab.freedesktop.org/xorg/lib/libxext/-/work_items/3
        globals.libXext = DynLib.open("libXext.so.6") catch return false;
    }
    errdefer if (build_options.vulkan) globals.libXext.close();

    globals.display = c.XOpenDisplay(null) orelse return false;
    errdefer _ = c.XCloseDisplay(globals.display);
    try unix.pollfds.append(internal.allocator, .{ .fd = h.ConnectionNumber(globals.display), .events = std.c.POLL.IN, .revents = undefined });

    var atom_names = comptime blk: {
        const field_names = @typeInfo(@TypeOf(atoms)).@"struct".field_names;
        var atom_names: [field_names.len][*:0]const u8 = undefined;
        for (&atom_names, field_names) |*name, field_name| name.* = field_name;
        break :blk atom_names;
    };
    _ = c.XInternAtoms(globals.display, @ptrCast(&atom_names), atom_names.len, h.False, @ptrCast(&atoms));

    globals.windows = .empty;
    errdefer globals.windows.deinit(internal.allocator);

    _ = std.c.setlocale(.CTYPE, "");
    _ = c.XSetLocaleModifiers("");
    globals.im = c.XOpenIM(globals.display, null, null, null) orelse blk: {
        _ = c.XSetLocaleModifiers("@im=");
        break :blk c.XOpenIM(globals.display, null, null, null) orelse return error.Unexpected;
    };
    errdefer _ = c.XCloseIM(globals.im);

    var im_styles: *h.XIMStyles = undefined;
    if (c.XGetIMValues(globals.im, h.XNQueryInputStyle, &im_styles, @as(usize, 0)) != null) return error.Unexpected;
    defer _ = c.XFree(im_styles);

    const supported_styles = im_styles.supported_styles[0..im_styles.count_styles];
    const preferred_styles = [_]h.XIMStyle{
        h.XIMPreeditCallbacks | h.XIMStatusNothing,
        h.XIMPreeditNothing | h.XIMStatusNothing,
    };
    for (preferred_styles) |style| {
        if (std.mem.findScalar(h.XIMStyle, supported_styles, style) != null) {
            globals.im_style = style;
            break;
        }
    }

    var xkb_major_version: c_int = h.XkbMajorVersion;
    var xkb_minor_version: c_int = h.XkbMinorVersion;
    if (c.XkbLibraryVersion(&xkb_major_version, &xkb_minor_version) == h.False) return internal.logUnexpected("XkbLibraryVersion");
    if (c.XkbQueryExtension(globals.display, null, &globals.xkb_event_code, null, &xkb_major_version, &xkb_minor_version) == h.False) return internal.logUnexpected("XkbQueryExtension");
    _ = c.XkbSelectEvents(globals.display, h.XkbUseCoreKbd, h.XkbStateNotifyMask, h.XkbStateNotifyMask);
    var detectable: c_int = 0;
    _ = c.XkbSetDetectableAutoRepeat(globals.display, h.True, &detectable);
    globals.detectable_autorepeat = detectable != 0;

    var xkb_state: h.XkbStateRec = std.mem.zeroes(h.XkbStateRec);
    if (c.XkbGetState(globals.display, h.XkbUseCoreKbd, &xkb_state) == h.Success) {
        globals.xkb_mods = xkb_state.mods;
        globals.xkb_locked_mods = xkb_state.locked_mods;
    }

    const xkb: *h.XkbDescRec = c.XkbGetMap(globals.display, h.XkbNamesMask, h.XkbUseCoreKbd) orelse return error.Unexpected;
    defer _ = c.XkbFreeKeyboard(xkb, 0, h.True);
    _ = c.XkbGetNames(globals.display, h.XkbKeyNamesMask | h.XkbKeyAliasesMask, xkb);
    const names: *h.XkbNamesRec = xkb.names;

    var aliases: std.AutoHashMapUnmanaged([4]u8, wio.Key) = .empty;
    defer aliases.deinit(internal.allocator);
    for (names.key_aliases[0..names.num_key_aliases]) |alias| {
        if (convertKey(alias.alias)) |button| {
            try aliases.put(internal.allocator, alias.real, button);
        }
    }

    for (&globals.keycodes, names.keys[8..256]) |*keycode, key| {
        keycode.* = convertKey(key.name) orelse aliases.get(key.name) orelse @fromBackingInt(@intCast(0));
    }

    var xrr_error_base: c_int = undefined;
    if (c.XRRQueryExtension(globals.display, &globals.xrr_event_base, &xrr_error_base) == h.False) return internal.logUnexpected("XRRQueryExtension");

    const root = h.DefaultRootWindow(globals.display);
    c.XRRSelectInput(globals.display, root, h.RRScreenChangeNotifyMask | h.RROutputChangeNotifyMask | h.RRCrtcChangeNotifyMask);
    _ = c.XSelectInput(globals.display, root, h.PropertyChangeMask);

    // Create an unmapped 1x1 InputOnly clipboard owner window (SDL3 pattern)
    // so clipboard ownership and XFixes/INCR transfers outlive app windows.
    var clip_attrs = std.mem.zeroes(h.XSetWindowAttributes);
    clip_attrs.event_mask = h.PropertyChangeMask;
    globals.clipboard_window = c.XCreateWindow(
        globals.display,
        root,
        -10,
        -10,
        1,
        1,
        0,
        h.CopyFromParent,
        h.InputOnly,
        null,
        h.CWEventMask,
        &clip_attrs,
    );

    initXfixes(root);

    globals.scale = queryGlobalScale();
    globals.displays = .empty;
    refreshDisplays(false);

    // Proactively probe current clipboard/primary MIME lists.
    requestTargetsProbe(.system);
    requestTargetsProbe(.primary);

    if (build_options.opengl) {
        if (c.glXQueryExtensionsString(globals.display, h.DefaultScreen(globals.display))) |extensions| {
            var iter = std.mem.tokenizeScalar(u8, std.mem.sliceTo(extensions, 0), ' ');
            while (iter.next()) |name| {
                if (std.mem.eql(u8, name, "GLX_ARB_create_context_profile")) {
                    glx.createContextAttribsARB = @ptrCast(c.glXGetProcAddress("glXCreateContextAttribsARB"));
                } else if (std.mem.eql(u8, name, "GLX_EXT_swap_control")) {
                    glx.swapIntervalEXT = @ptrCast(c.glXGetProcAddress("glXSwapIntervalEXT"));
                }
            }
        }
    }

    return true;
}

pub fn deinit() void {
    for (&globals.clipboard) |*store| store.deinit(internal.allocator);
    for (&globals.external_mimes) |*list| {
        for (list.items) |m| internal.allocator.free(m);
        list.deinit(internal.allocator);
    }
    globals.pending_clip.incr_buf.deinit(internal.allocator);
    for (globals.displays.items) |*d| d.deinit();
    globals.displays.deinit(internal.allocator);
    if (globals.clipboard_window != 0) _ = c.XDestroyWindow(globals.display, globals.clipboard_window);
    if (xfixes.lib) |*lib| lib.close();
    xfixes = .{};
    _ = c.XCloseIM(globals.im);
    _ = c.XCloseDisplay(globals.display);
    if (build_options.vulkan) globals.libXext.close();
    if (build_options.opengl) globals.libGL.close();
    globals.libXcursor.close();
    globals.libXrandr.close();
    globals.libX11.close();
    globals.windows.deinit(internal.allocator);
    globals = .{};
}

fn initXfixes(root: h.Window) void {
    if (build_options.system_integration) {
        xfixes.queryExtension = h.XFixesQueryExtension;
        xfixes.selectSelectionInput = h.XFixesSelectSelectionInput;
    } else {
        var lib = DynLib.open("libXfixes.so.3") catch return;
        const q = lib.lookup(@TypeOf(xfixes.queryExtension.?), "XFixesQueryExtension") orelse {
            lib.close();
            return;
        };
        const s = lib.lookup(@TypeOf(xfixes.selectSelectionInput.?), "XFixesSelectSelectionInput") orelse {
            lib.close();
            return;
        };
        xfixes.lib = lib;
        xfixes.queryExtension = q;
        xfixes.selectSelectionInput = s;
    }

    var err_base: c_int = 0;
    if (xfixes.queryExtension.?(globals.display, &xfixes.event_base, &err_base) != 0) {
        xfixes.available = true;
        xfixes.selectSelectionInput.?(globals.display, root, atoms.CLIPBOARD, h.XFixesSetSelectionOwnerNotifyMask);
        xfixes.selectSelectionInput.?(globals.display, root, h.XA_PRIMARY, h.XFixesSetSelectionOwnerNotifyMask);
    }
}

fn broadcastEvent(event: wio.Event) void {
    var iter = globals.windows.valueIterator();
    while (iter.next()) |win| {
        internal.sendEvent(win.*.event_fn_data, event);
    }
}

fn selectionAtom(target: wio.ClipboardTarget) h.Atom {
    return switch (target) {
        .system => atoms.CLIPBOARD,
        .primary => h.XA_PRIMARY,
    };
}

fn internMimeAtom(mime: []const u8) h.Atom {
    if (std.mem.eql(u8, mime, "UTF8_STRING")) return atoms.UTF8_STRING;
    if (std.mem.eql(u8, mime, "text/plain;charset=utf-8")) return atoms.@"text/plain;charset=utf-8";
    if (std.mem.eql(u8, mime, "text/plain")) return atoms.@"text/plain";
    if (std.mem.eql(u8, mime, "STRING")) return h.XA_STRING;
    if (std.mem.eql(u8, mime, "TEXT")) return atoms.TEXT;
    const z = internal.allocator.dupeSentinel(u8, mime, 0) catch return h.None;
    defer internal.allocator.free(z);
    return c.XInternAtom(globals.display, z.ptr, h.False);
}

fn requestTargetsProbe(target: wio.ClipboardTarget) void {
    if (globals.clipboard_window == 0) return;
    const sel = selectionAtom(target);
    const owner = c.XGetSelectionOwner(globals.display, sel);
    if (owner == h.None or owner == globals.clipboard_window) return;
    _ = c.XConvertSelection(globals.display, sel, atoms.TARGETS, atoms.ZER0_FORMATS, globals.clipboard_window, h.CurrentTime);
    _ = c.XFlush(globals.display);
}

fn queryGlobalScale() f32 {
    // 1. Live root RESOURCE_MANAGER Xft.dpi (avoids stale XResourceManagerString).
    const root = h.DefaultRootWindow(globals.display);
    var actual_type: h.Atom = undefined;
    var actual_format: c_int = undefined;
    var count: c_ulong = undefined;
    var bytes_after: c_ulong = undefined;
    var prop: [*c]u8 = null;
    if (c.XGetWindowProperty(globals.display, root, atoms.RESOURCE_MANAGER, 0, 16384, h.False, h.XA_STRING, &actual_type, &actual_format, &count, &bytes_after, &prop) == h.Success and prop != null) {
        defer _ = c.XFree(prop);
        if (actual_format == 8 and count > 0) {
            const text = prop[0..count];
            var lines = std.mem.splitScalar(u8, text, '\n');
            while (lines.next()) |line| {
                const trimmed = std.mem.trim(u8, line, " \t\r");
                if (std.mem.startsWith(u8, trimmed, "Xft.dpi:")) {
                    const val = std.mem.trim(u8, trimmed["Xft.dpi:".len..], " \t");
                    if (std.fmt.parseFloat(f32, val)) |dpi| {
                        if (dpi >= 48.0 and dpi <= 960.0) return dpi / 96.0;
                    } else |_| {}
                }
            }
        }
    }
    // 2. XGetDefault fallback.
    if (c.XGetDefault(globals.display, "Xft", "dpi")) |string| {
        if (std.fmt.parseFloat(f32, std.mem.sliceTo(string, 0))) |dpi| {
            if (dpi >= 48.0 and dpi <= 960.0) return dpi / 96.0;
        } else |_| {}
    }
    // 3. GDK_SCALE env var fallback (SDL3 priority order).
    if (std.c.getenv("GDK_SCALE")) |v| {
        if (std.fmt.parseFloat(f32, std.mem.sliceTo(v, 0))) |s| {
            if (s >= 1.0 and s <= 10.0) return s;
        } else |_| {}
    }
    return 1.0;
}

fn queryWorkarea() ?wio.DisplayRect {
    const root = h.DefaultRootWindow(globals.display);
    var actual_type: h.Atom = undefined;
    var actual_format: c_int = undefined;
    var count: c_ulong = undefined;
    var bytes_after: c_ulong = undefined;
    var prop: [*c]u8 = null;
    if (c.XGetWindowProperty(globals.display, root, atoms._NET_WORKAREA, 0, 4, h.False, h.XA_CARDINAL, &actual_type, &actual_format, &count, &bytes_after, &prop) != h.Success or prop == null) {
        return null;
    }
    defer _ = c.XFree(prop);
    if (actual_type != h.XA_CARDINAL or actual_format != 32 or count < 4) return null;
    const vals: [*]const c_long = @ptrCast(@alignCast(prop));
    return .{
        .x = std.math.lossyCast(i32, vals[0]),
        .y = std.math.lossyCast(i32, vals[1]),
        .width = std.math.lossyCast(u32, @max(0, vals[2])),
        .height = std.math.lossyCast(u32, @max(0, vals[3])),
    };
}

fn findModeById(resources: *h.XRRScreenResources, mode_id: h.RRMode) ?h.XRRModeInfo {
    const modes = resources.modes[0..std.math.lossyCast(usize, resources.nmode)];
    for (modes) |m| {
        if (m.id == mode_id) return m;
    }
    return null;
}

fn xrrModeToDisplayMode(m: h.XRRModeInfo, rotated_90: bool) wio.DisplayMode {
    const rate = wio.display.calculateXrandrRefresh(
        m.dotClock,
        m.hTotal,
        m.vTotal,
        (m.modeFlags & h.RR_DoubleScan) != 0,
        (m.modeFlags & h.RR_Interlace) != 0,
    );
    return .{
        .width = if (rotated_90) m.height else m.width,
        .height = if (rotated_90) m.width else m.height,
        .pixel_density = 1.0,
        .refresh_rate_mhz = rate.mhz,
        .refresh_num = rate.num,
        .refresh_den = rate.den,
    };
}

fn refreshDisplays(send_events: bool) void {
    const root = h.DefaultRootWindow(globals.display);
    const workarea = queryWorkarea();
    const scale = globals.scale;

    for (globals.displays.items) |*d| d.seen = false;

    const primary_out = c.XRRGetOutputPrimary(globals.display, root);
    var resources: ?*h.XRRScreenResources = c.XRRGetScreenResourcesCurrent(globals.display, root);
    if (resources == null or resources.?.noutput == 0) {
        if (resources) |r| c.XRRFreeScreenResources(r);
        resources = c.XRRGetScreenResources(globals.display, root);
    }

    var found_any = false;
    if (resources) |res| {
        defer c.XRRFreeScreenResources(res);
        const noutput = std.math.lossyCast(usize, res.noutput);
        for (res.outputs[0..noutput]) |output_id| {
            const out_info: *h.XRROutputInfo = c.XRRGetOutputInfo(globals.display, res, output_id) orelse continue;
            defer c.XRRFreeOutputInfo(out_info);
            if (out_info.crtc == h.None or out_info.connection == h.RR_Disconnected) continue;

            const crtc: *h.XRRCrtcInfo = c.XRRGetCrtcInfo(globals.display, res, out_info.crtc) orelse continue;
            defer c.XRRFreeCrtcInfo(crtc);
            if (crtc.width == 0 or crtc.height == 0) continue;

            found_any = true;
            const rot: u16 = @intCast(crtc.rotation & 0xF);
            const rotated_90 = (rot == h.RR_Rotate_90 or rot == h.RR_Rotate_270);
            const bounds: wio.DisplayRect = .{
                .x = crtc.x,
                .y = crtc.y,
                .width = crtc.width,
                .height = crtc.height,
            };
            const usable = if (workarea) |wa| blk: {
                const inter = bounds.intersect(wa);
                break :blk if (inter.isEmpty()) bounds else inter;
            } else bounds;

            const cur_mode: wio.DisplayMode = if (findModeById(res, crtc.mode)) |m|
                xrrModeToDisplayMode(m, rotated_90)
            else
                .{ .width = crtc.width, .height = crtc.height };

            var mode_list: std.ArrayList(wio.DisplayMode) = .empty;
            const nmode = std.math.lossyCast(usize, out_info.nmode);
            for (out_info.modes[0..nmode]) |mid| {
                if (findModeById(res, mid)) |m| {
                    mode_list.append(internal.allocator, xrrModeToDisplayMode(m, rotated_90)) catch break;
                }
            }
            const dedup_len = wio.display.sortAndDedupModes(mode_list.items);
            const owned_modes = internal.allocator.dupe(wio.DisplayMode, mode_list.items[0..dedup_len]) catch &.{};
            mode_list.deinit(internal.allocator);

            const nat_w = if (out_info.mm_width > 0) out_info.mm_width else if (rotated_90) crtc.height else crtc.width;
            const nat_h = if (out_info.mm_height > 0) out_info.mm_height else if (rotated_90) crtc.width else crtc.height;
            const natural_landscape = nat_w >= nat_h;
            const nat_orient: wio.DisplayOrientation = if (natural_landscape) .landscape else .portrait;
            const cur_orient = wio.display.orientationFromXrandrRotation(natural_landscape, rot);

            const conn_slice = if (out_info.name != null and out_info.nameLen > 0)
                out_info.name[0..@intCast(out_info.nameLen)]
            else
                "X11-Output";
            const name_dup = internal.allocator.dupe(u8, conn_slice) catch "";
            const conn_dup = internal.allocator.dupe(u8, conn_slice) catch "";

            const is_primary = (primary_out != h.None and output_id == primary_out) or
                (primary_out == h.None and globals.displays.items.len == 0);

            upsertDisplay(.{
                .rr_output = output_id,
                .info = .{
                    .id = 0,
                    .name = name_dup,
                    .connector = conn_dup,
                    .bounds = bounds,
                    .usable_bounds = usable,
                    .physical_width_mm = std.math.lossyCast(u32, out_info.mm_width),
                    .physical_height_mm = std.math.lossyCast(u32, out_info.mm_height),
                    .content_scale = scale,
                    .natural_orientation = nat_orient,
                    .orientation = cur_orient,
                    .current_mode = cur_mode,
                    .desktop_mode = cur_mode,
                    .modes = owned_modes,
                    .is_primary = is_primary,
                },
            }, send_events);
        }
    }

    if (!found_any) {
        const screen = h.DefaultScreen(globals.display);
        const w: u32 = std.math.lossyCast(u32, h.DisplayWidth(globals.display, screen));
        const ht: u32 = std.math.lossyCast(u32, h.DisplayHeight(globals.display, screen));
        const bounds: wio.DisplayRect = .{ .x = 0, .y = 0, .width = w, .height = ht };
        const usable = if (workarea) |wa| blk: {
            const inter = bounds.intersect(wa);
            break :blk if (inter.isEmpty()) bounds else inter;
        } else bounds;
        const mode: wio.DisplayMode = .{ .width = w, .height = ht };
        const name_dup = internal.allocator.dupe(u8, "Generic X11 Display") catch "";
        const conn_dup = internal.allocator.dupe(u8, "X11") catch "";
        upsertDisplay(.{
            .rr_output = 0,
            .info = .{
                .id = 0,
                .name = name_dup,
                .connector = conn_dup,
                .bounds = bounds,
                .usable_bounds = usable,
                .content_scale = scale,
                .natural_orientation = if (w >= ht) .landscape else .portrait,
                .orientation = if (w >= ht) .landscape else .portrait,
                .current_mode = mode,
                .desktop_mode = mode,
                .is_primary = true,
            },
        }, send_events);
    }

    // Mark-and-sweep removed outputs (also handles XWayland missed disconnect events).
    var idx: usize = 0;
    while (idx < globals.displays.items.len) {
        if (!globals.displays.items[idx].seen) {
            var removed = globals.displays.orderedRemove(idx);
            const removed_id = removed.id;
            removed.deinit();
            if (send_events) broadcastEvent(.{ .display_removed = removed_id });
        } else {
            idx += 1;
        }
    }

    // Guarantee at least one primary display.
    var has_primary = false;
    for (globals.displays.items) |d| {
        if (d.info.is_primary) {
            has_primary = true;
            break;
        }
    }
    if (!has_primary and globals.displays.items.len > 0) {
        globals.displays.items[0].info.is_primary = true;
    }
}

fn upsertDisplay(incoming: struct { rr_output: h.RROutput, info: wio.DisplayInfo }, send_events: bool) void {
    for (globals.displays.items) |*existing| {
        if (existing.rr_output == incoming.rr_output) {
            existing.seen = true;
            const id = existing.id;
            const bounds_changed = !existing.info.bounds.eql(incoming.info.bounds);
            const usable_changed = !existing.info.usable_bounds.eql(incoming.info.usable_bounds);
            const mode_changed = !existing.info.current_mode.eql(incoming.info.current_mode);
            const scale_changed = @abs(existing.info.content_scale - incoming.info.content_scale) > 0.001;
            const orient_changed = existing.info.orientation != incoming.info.orientation;

            existing.deinit();
            existing.info = incoming.info;
            existing.info.id = id;

            if (send_events) {
                if (bounds_changed) broadcastEvent(.{ .display_changed = .{ .id = id, .kind = .bounds } });
                if (usable_changed) broadcastEvent(.{ .display_changed = .{ .id = id, .kind = .usable_bounds } });
                if (mode_changed) broadcastEvent(.{ .display_changed = .{ .id = id, .kind = .mode } });
                if (scale_changed) broadcastEvent(.{ .display_changed = .{ .id = id, .kind = .scale } });
                if (orient_changed) broadcastEvent(.{ .display_changed = .{ .id = id, .kind = .orientation } });
            }
            return;
        }
    }

    const id = internal.allocDisplayId();
    var info = incoming.info;
    info.id = id;
    globals.displays.append(internal.allocator, .{
        .id = id,
        .rr_output = incoming.rr_output,
        .info = info,
        .seen = true,
    }) catch {
        var tmp = TrackedDisplay{ .id = id, .rr_output = incoming.rr_output, .info = info };
        tmp.deinit();
        return;
    };
    if (send_events) broadcastEvent(.{ .display_added = id });
}

pub fn getDisplays(allocator: std.mem.Allocator) !wio.DisplayList {
    if (globals.displays.items.len == 0) return wio.DisplayList.empty(allocator);
    var infos = try allocator.alloc(wio.DisplayInfo, globals.displays.items.len);
    defer allocator.free(infos);
    for (globals.displays.items, 0..) |d, i| infos[i] = d.info;
    return wio.display.cloneDisplayList(allocator, infos);
}

pub fn getPrimaryDisplayId() wio.DisplayId {
    for (globals.displays.items) |d| {
        if (d.info.is_primary) return d.id;
    }
    return if (globals.displays.items.len > 0) globals.displays.items[0].id else wio.invalid_display_id;
}

fn findDisplayBounds(id: wio.DisplayId) ?wio.DisplayRect {
    for (globals.displays.items) |d| {
        if (d.id == id) return d.info.bounds;
    }
    return null;
}

fn findDisplayForWindowRect(rect: wio.DisplayRect) wio.DisplayId {
    if (globals.displays.items.len == 0) return wio.invalid_display_id;
    const cx: i32 = std.math.lossyCast(i32, @as(i64, rect.x) + @as(i64, rect.width / 2));
    const cy: i32 = std.math.lossyCast(i32, @as(i64, rect.y) + @as(i64, rect.height / 2));
    var best_id: wio.DisplayId = globals.displays.items[0].id;
    var best_dist: u128 = std.math.maxInt(u128);
    for (globals.displays.items) |d| {
        if (d.info.bounds.contains(cx, cy)) return d.id;
        const dist = d.info.bounds.closestPointDistSq(cx, cy);
        if (dist < best_dist) {
            best_dist = dist;
            best_id = d.id;
        }
    }
    return best_id;
}

fn buildModifiers() wio.Modifiers {
    const mods = globals.xkb_mods;
    const locked = globals.xkb_locked_mods;
    var m = globals.lr_mods;
    m.control = (mods & h.ControlMask) != 0;
    m.shift = (mods & h.ShiftMask) != 0;
    m.alt = (mods & h.Mod1Mask) != 0;
    m.gui = (mods & h.Mod4Mask) != 0;
    m.caps_lock = ((mods | locked) & h.LockMask) != 0;
    m.num_lock = ((mods | locked) & h.Mod2Mask) != 0;
    m.alt_gr = (mods & h.Mod5Mask) != 0;
    if (!m.control) {
        m.left_control = false;
        m.right_control = false;
    }
    if (!m.shift) {
        m.left_shift = false;
        m.right_shift = false;
    }
    if (!m.alt) {
        m.left_alt = false;
        m.right_alt = false;
    }
    if (!m.gui) {
        m.left_gui = false;
        m.right_gui = false;
    }
    return m;
}

fn selectionRequestErrorHandler(_: ?*h.Display, _: [*c]h.XErrorEvent) callconv(.c) c_int {
    return 0;
}

pub fn update() void {
    var event: h.XEvent = undefined;
    while (c.XPending(globals.display) > 0) {
        _ = c.XNextEvent(globals.display, &event);
        handle(&event);
    }
}

pub const Window = struct {
    mapped: bool = true,
    focused: bool = false,
    mode: wio.WindowMode = .normal,
    event_fn_data: ?*anyopaque,
    window: h.Window,
    ic: h.XIC,
    xkb_mods: c_uint = 0,
    last_mods: wio.Modifiers = .{},
    text: bool = false,
    preedit_string: std.ArrayList(u21) = .empty,
    relative_mouse: bool = false,
    mouse_captured: bool = false,
    draw_available_ns: u32 = 0,
    draw_available_thread: std.Thread = undefined,
    position: wio.Position,
    size: wio.Size,
    min_size: ?wio.Size = null,
    max_size: ?wio.Size = null,
    resizable: bool = true,
    bordered: bool = true,
    always_on_top: bool = false,
    opacity: f32 = 1.0,
    display_id: wio.DisplayId = wio.invalid_display_id,
    warped: bool = false,
    drop: if (build_options.drop) struct {
        xdnd_source: h.Window = 0,
        xdnd_req: h.Atom = h.None,
        xdnd_version: c_int = 0,
        xdnd_is_text: bool = false,
        callback: ?wio.Callback(wio.DropData),
    } else struct {},
    opengl: if (build_options.opengl) struct {
        config: h.GLXFBConfig,
    } else struct {},
    colormap: h.Colormap,

    pub fn create(options: wio.CreateWindowOptions) !*Window {
        var attributes: h.XSetWindowAttributes = undefined;
        attributes.event_mask = h.PropertyChangeMask | h.FocusChangeMask | h.ExposureMask | h.StructureNotifyMask | h.KeyPressMask | h.KeyReleaseMask | h.ButtonPressMask | h.ButtonReleaseMask | h.PointerMotionMask | h.LeaveWindowMask;
        attributes.colormap = h.CopyFromParent;

        var depth: c_int = h.CopyFromParent;
        var visual: ?*h.Visual = null;
        var config: h.GLXFBConfig = null;
        if (build_options.opengl) {
            if (options.gl_options) |gl| {
                var count: c_int = undefined;
                const configs = c.glXChooseFBConfig(globals.display, h.DefaultScreen(globals.display), &[_]c_int{
                    h.GLX_DOUBLEBUFFER,   if (gl.doublebuffer) h.True else h.False,
                    h.GLX_RED_SIZE,       gl.red_bits,
                    h.GLX_GREEN_SIZE,     gl.green_bits,
                    h.GLX_BLUE_SIZE,      gl.blue_bits,
                    h.GLX_ALPHA_SIZE,     gl.alpha_bits,
                    h.GLX_DEPTH_SIZE,     gl.depth_bits,
                    h.GLX_STENCIL_SIZE,   gl.stencil_bits,
                    h.GLX_SAMPLE_BUFFERS, if (gl.samples != 0) 1 else 0,
                    h.GLX_SAMPLES,        gl.samples,
                    h.None,
                }, &count) orelse return internal.logUnexpected("glXChooseFBConfig");
                defer _ = c.XFree(@ptrCast(configs));

                config = configs[0];

                const info: *h.XVisualInfo = c.glXGetVisualFromFBConfig(globals.display, config) orelse return internal.logUnexpected("glXGetVisualFromFBConfig");
                defer _ = c.XFree(info);
                visual = info.visual;
                depth = info.depth;

                attributes.colormap = c.XCreateColormap(globals.display, h.DefaultRootWindow(globals.display), visual, h.AllocNone);
                errdefer _ = c.XFreeColormap(globals.display, attributes.colormap);
            }
        }
        errdefer if (attributes.colormap != h.CopyFromParent) {
            _ = c.XFreeColormap(globals.display, attributes.colormap);
        };
        if (options.transparent and visual == null) {
            var info: h.XVisualInfo = undefined;
            if (c.XMatchVisualInfo(globals.display, h.DefaultScreen(globals.display), 32, h.TrueColor, &info) == 0)
                return error.NoTransparentVisual;
            visual = info.visual;
            depth = info.depth;
            attributes.colormap = c.XCreateColormap(globals.display, h.DefaultRootWindow(globals.display), visual, h.AllocNone);
        }
        if (options.transparent and depth != 32) return error.NoTransparentVisual;
        attributes.border_pixel = 0;

        const position: wio.Position = options.position orelse .{ .x = 0, .y = 0 };
        const size = if (options.scale) |base| options.size.multiply(globals.scale / base) else options.size;
        const window = c.XCreateWindow(
            globals.display,
            if (options.parent != 0) options.parent else h.DefaultRootWindow(globals.display),
            position.x,
            position.y,
            size.width,
            size.height,
            0,
            depth,
            h.InputOutput,
            visual,
            h.CWEventMask | h.CWColormap | h.CWBorderPixel,
            &attributes,
        );
        errdefer _ = c.XDestroyWindow(globals.display, window);
        if (options.custom_chrome) {
            const hints = [_]c_ulong{ 2, 0, 0, 0, 0 };
            _ = c.XChangeProperty(globals.display, window, atoms._MOTIF_WM_HINTS, atoms._MOTIF_WM_HINTS, 32, h.PropModeReplace, @ptrCast(&hints), hints.len);
        }
        _ = c.XMapWindow(globals.display, window);

        const protocols = [_]h.Atom{atoms.WM_DELETE_WINDOW};
        _ = c.XChangeProperty(globals.display, window, atoms.WM_PROTOCOLS, h.XA_ATOM, 32, h.PropModeReplace, @ptrCast(&protocols), protocols.len);

        c.XRRSelectInput(globals.display, window, h.RROutputChangeNotifyMask);

        if (build_options.drop) {
            const xdnd_version: c_long = 5;
            _ = c.XChangeProperty(globals.display, window, atoms.XdndAware, h.XA_ATOM, 32, h.PropModeReplace, @ptrCast(&xdnd_version), 1);
        }

        const self = try internal.allocator.create(Window);
        errdefer internal.allocator.destroy(self);

        const preedit_attributes = c.XVaCreateNestedList(
            0,
            h.XNPreeditStartCallback,
            &h.XIMCallback{ .callback = @ptrCast(&preeditStart) },
            h.XNPreeditDoneCallback,
            &h.XIMCallback{ .client_data = @ptrCast(self), .callback = @ptrCast(&preeditDone) },
            h.XNPreeditDrawCallback,
            &h.XIMCallback{ .client_data = @ptrCast(self), .callback = @ptrCast(&preeditDraw) },
            @as(usize, 0),
        );
        defer _ = c.XFree(preedit_attributes);

        const ic = c.XCreateIC(
            globals.im,
            h.XNInputStyle,
            globals.im_style,
            h.XNClientWindow,
            window,
            h.XNPreeditAttributes,
            preedit_attributes,
            @as(usize, 0),
        ) orelse return internal.logUnexpected("XCreateIC");
        errdefer _ = c.XDestroyIC(ic);

        self.* = .{
            .event_fn_data = options.event_fn_data,
            .window = window,
            .ic = ic,
            .position = position,
            .size = size,
            .min_size = options.min_size,
            .max_size = options.max_size,
            .resizable = options.resizable,
            .bordered = options.bordered and !options.custom_chrome,
            .always_on_top = options.always_on_top,
            .opacity = std.math.clamp(options.opacity, 0.0, 1.0),
            .display_id = findDisplayForWindowRect(.{
                .x = position.x,
                .y = position.y,
                .width = size.width,
                .height = size.height,
            }),
            .opengl = if (build_options.opengl) .{ .config = config } else .{},
            .colormap = attributes.colormap,
            .drop = if (build_options.drop) .{ .callback = options.drop_callback } else .{},
        };

        self.setTitle(options.title);
        if (!self.bordered) self.applyBordered();
        self.applySizeHints();
        if (self.always_on_top) self.setAlwaysOnTop(true);
        if (self.opacity < 1.0) self.setOpacity(self.opacity);
        self.setMode(options.mode);

        if (options.app_id) |app_id| {
            const id = try internal.allocator.dupeSentinel(u8, app_id, 0);
            defer internal.allocator.free(id);
            var class_hint = h.XClassHint{ .res_name = @constCast(id.ptr), .res_class = @constCast(id.ptr) };
            _ = c.XSetClassHint(globals.display, window, &class_hint);
        }

        internal.sendEvent(self.event_fn_data, .visible);
        internal.sendEvent(self.event_fn_data, .{ .scale = globals.scale });
        internal.sendEvent(self.event_fn_data, .{ .size_logical = size });
        internal.sendEvent(self.event_fn_data, .{ .size_physical = size });
        internal.sendEvent(self.event_fn_data, .draw);

        try globals.windows.put(internal.allocator, window, self);
        return self;
    }

    pub fn destroy(self: *Window) void {
        self.disableDrawAvailableEvents();

        _ = globals.windows.remove(self.window);

        if (self.colormap != h.CopyFromParent) _ = c.XFreeColormap(globals.display, self.colormap);

        _ = c.XDestroyIC(self.ic);
        _ = c.XDestroyWindow(globals.display, self.window);
        _ = c.XFlush(globals.display);

        self.preedit_string.deinit(internal.allocator);

        internal.allocator.destroy(self);
    }

    pub fn enableTextInput(self: *Window, options: wio.TextInputOptions) void {
        self.text = true;
        self.setTextInputArea(options);
    }

    pub fn setTextInputArea(self: *Window, options: wio.TextInputOptions) void {
        const spot: ?wio.Position = if (options.area) |area| blk: {
            const sx: i32 = @as(i32, area.origin.x) + @as(i32, options.cursor_offset);
            const sy: i32 = @as(i32, area.origin.y) + @as(i32, area.size.height);
            break :blk .{ .x = std.math.lossyCast(i16, sx), .y = std.math.lossyCast(i16, sy) };
        } else options.cursor;
        if (spot) |cursor| {
            const attributes = c.XVaCreateNestedList(0, h.XNSpotLocation, &h.XPoint{ .x = std.math.cast(c_short, cursor.x) orelse return, .y = std.math.cast(c_short, cursor.y) orelse return }, @as(usize, 0));
            defer _ = c.XFree(attributes);
            _ = c.XSetICValues(self.ic, h.XNPreeditAttributes, attributes, @as(usize, 0));
        }
    }

    pub fn disableTextInput(self: *Window) void {
        self.text = false;
    }

    pub fn enableRelativeMouse(self: *Window, _: wio.RelativeMouseOptions) void {
        self.relative_mouse = true;
        self.warped = false;
        const cursor = self.createBlankCursor();
        defer _ = c.XFreeCursor(globals.display, cursor);
        _ = c.XGrabPointer(globals.display, self.window, h.True, 0, h.GrabModeAsync, h.GrabModeAsync, self.window, cursor, h.CurrentTime);
    }

    pub fn disableRelativeMouse(self: *Window) void {
        self.relative_mouse = false;
        _ = c.XUngrabPointer(globals.display, h.CurrentTime);
    }

    pub fn enableDrawAvailableEvents(self: *Window) void {
        if (self.draw_available_ns == 0) {
            self.updateRefreshRate();
            self.draw_available_thread = std.Thread.spawn(.{}, drawAvailableThread, .{self}) catch {
                self.draw_available_ns = 0;
                return;
            };
        }
    }

    pub fn disableDrawAvailableEvents(self: *Window) void {
        if (self.draw_available_ns > 0) {
            self.draw_available_ns = 0;
            self.draw_available_thread.join();
        }
    }

    pub fn setVisible(self: *Window, visible: bool) void {
        if (self.mapped == visible) return;
        self.mapped = visible;
        _ = if (visible) c.XMapWindow(globals.display, self.window) else c.XUnmapWindow(globals.display, self.window);
        internal.sendEvent(self.event_fn_data, if (visible) .visible else .hidden);
    }

    pub fn startMove(self: *Window) void {
        self.moveResize(8);
    }

    pub fn startResize(self: *Window, edge: wio.ResizeEdge) void {
        self.moveResize(@backingInt(edge));
    }

    fn moveResize(self: *Window, direction: c_long) void {
        var root: h.Window = undefined;
        var child: h.Window = undefined;
        var rx: c_int = undefined;
        var ry: c_int = undefined;
        var x: c_int = undefined;
        var y: c_int = undefined;
        var buttons: c_uint = undefined;
        if (c.XQueryPointer(globals.display, self.window, &root, &child, &rx, &ry, &x, &y, &buttons) == 0) return;
        var event = h.XEvent{ .xclient = std.mem.zeroInit(h.XClientMessageEvent, .{
            .type = h.ClientMessage,
            .window = self.window,
            .message_type = atoms._NET_WM_MOVERESIZE,
            .format = 32,
        }) };
        event.xclient.data.l = .{ rx, ry, direction, 1, 1 };
        _ = c.XUngrabPointer(globals.display, h.CurrentTime);
        _ = c.XSendEvent(globals.display, root, h.False, h.SubstructureRedirectMask | h.SubstructureNotifyMask, &event);
    }

    pub fn setTitle(self: *Window, title: []const u8) void {
        _ = c.XChangeProperty(globals.display, self.window, atoms._NET_WM_NAME, atoms.UTF8_STRING, 8, h.PropModeReplace, title.ptr, std.math.cast(c_int, title.len) orelse return);
    }

    pub fn setMode(self: *Window, mode: wio.WindowMode) void {
        var event = h.XEvent{
            .xclient = std.mem.zeroInit(h.XClientMessageEvent, .{
                .type = h.ClientMessage,
                .window = self.window,
                .message_type = atoms._NET_WM_STATE,
                .format = 32,
            }),
        };

        event.xclient.data.l = .{ if (mode == .fullscreen) 1 else 0, @bitCast(atoms._NET_WM_STATE_FULLSCREEN), 0, 1, 0 };
        _ = c.XSendEvent(globals.display, h.DefaultRootWindow(globals.display), h.False, h.SubstructureRedirectMask | h.SubstructureNotifyMask, &event);

        event.xclient.data.l = .{ if (mode == .maximized) 1 else 0, @bitCast(atoms._NET_WM_STATE_MAXIMIZED_VERT), @bitCast(atoms._NET_WM_STATE_MAXIMIZED_HORZ), 1, 0 };
        _ = c.XSendEvent(globals.display, h.DefaultRootWindow(globals.display), h.False, h.SubstructureRedirectMask | h.SubstructureNotifyMask, &event);
    }

    pub fn setPosition(self: *Window, position: wio.Position) void {
        var changes: h.XWindowChanges = undefined;
        changes.x = position.x;
        changes.y = position.y;
        _ = c.XConfigureWindow(globals.display, self.window, h.CWX | h.CWY, &changes);
    }

    pub fn setSize(self: *Window, size: wio.Size) void {
        var changes: h.XWindowChanges = undefined;
        changes.width = size.width;
        changes.height = size.height;
        _ = c.XConfigureWindow(globals.display, self.window, h.CWWidth | h.CWHeight, &changes);
    }

    pub fn setParent(self: *Window, parent: usize) void {
        _ = c.XReparentWindow(globals.display, self.window, parent, 0, 0);
    }

    pub fn setCursor(self: *Window, shape: wio.Cursor) void {
        const maybe_name = switch (shape) {
            .default => "default",
            .none => null,
            .context_menu => "context-menu",
            .help => "help",
            .pointer => "pointer",
            .progress => "progress",
            .wait => "wait",
            .cell => "cell",
            .crosshair => "crosshair",
            .text => "text",
            .vertical_text => "vertical-text",
            .alias => "alias",
            .copy => "copy",
            .move => "move",
            .no_drop => "no-drop",
            .not_allowed => "not-allowed",
            .grab => "grab",
            .grabbing => "grabbing",
            .e_resize => "e-resize",
            .n_resize => "n-resize",
            .ne_resize => "ne-resize",
            .nw_resize => "nw-resize",
            .s_resize => "s-resize",
            .se_resize => "se-resize",
            .sw_resize => "sw-resize",
            .w_resize => "w-resize",
            .ew_resize => "ew-resize",
            .ns_resize => "ns-resize",
            .nesw_resize => "nesw-resize",
            .nwse_resize => "nwse-resize",
            .col_resize => "col-resize",
            .row_resize => "row-resize",
            .all_scroll => "all-scroll",
            .zoom_in => "zoom-in",
            .zoom_out => "zoom-out",
        };

        const cursor = if (maybe_name) |name| c.XcursorLibraryLoadCursor(globals.display, name) else self.createBlankCursor();
        defer _ = c.XFreeCursor(globals.display, cursor);

        _ = c.XDefineCursor(globals.display, self.window, cursor);
    }

    pub fn minimize(self: *Window) void {
        _ = c.XIconifyWindow(globals.display, self.window, h.DefaultScreen(globals.display));
    }

    pub fn requestAttention(self: *Window) void {
        var event = h.XEvent{
            .xclient = .{
                .type = h.ClientMessage,
                .serial = undefined,
                .send_event = undefined,
                .display = undefined,
                .window = self.window,
                .message_type = atoms._NET_WM_STATE,
                .format = 32,
                .data = .{
                    .l = .{ 1, @as(c_long, @bitCast(atoms._NET_WM_STATE_DEMANDS_ATTENTION)), 0, 1, 0 },
                },
            },
        };
        _ = c.XSendEvent(globals.display, h.DefaultRootWindow(globals.display), h.False, h.SubstructureRedirectMask | h.SubstructureNotifyMask, &event);
    }

    pub fn setClipboardText(self: *Window, text: []const u8) void {
        self.setClipboardData(.system, &.{
            .{ .mime = "text/plain;charset=utf-8", .bytes = text },
            .{ .mime = "UTF8_STRING", .bytes = text },
            .{ .mime = "text/plain", .bytes = text },
        });
    }

    pub fn getClipboardText(self: *Window, callback: wio.Callback([]const u8)) void {
        self.requestTextSelection(.system, callback);
    }

    pub fn setPrimarySelectionText(self: *Window, text: []const u8) void {
        self.setClipboardData(.primary, &.{
            .{ .mime = "text/plain;charset=utf-8", .bytes = text },
            .{ .mime = "UTF8_STRING", .bytes = text },
            .{ .mime = "text/plain", .bytes = text },
        });
    }

    pub fn getPrimarySelectionText(self: *Window, callback: wio.Callback([]const u8)) void {
        self.requestTextSelection(.primary, callback);
    }

    pub fn hasPrimarySelectionText(self: *Window) bool {
        return self.hasClipboardData(.primary, "UTF8_STRING") or
            self.hasClipboardData(.primary, "text/plain;charset=utf-8") or
            self.hasClipboardData(.primary, "text/plain") or
            self.hasClipboardData(.primary, "STRING");
    }

    pub fn setClipboardData(self: *Window, target: wio.ClipboardTarget, items: []const wio.ClipboardItem) void {
        const slot = &globals.clipboard[@intFromEnum(target)];
        _ = slot.setItems(internal.allocator, items) catch return;
        const owner_win = if (globals.clipboard_window != 0) globals.clipboard_window else self.window;
        _ = c.XSetSelectionOwner(globals.display, selectionAtom(target), owner_win, h.CurrentTime);
        _ = c.XFlush(globals.display);
        broadcastEvent(.{ .clipboard_changed = .{ .target = target, .owner = true } });
    }

    pub fn setClipboardProvider(self: *Window, target: wio.ClipboardTarget, mimes: []const []const u8, provider: wio.ClipboardProvider) void {
        const slot = &globals.clipboard[@intFromEnum(target)];
        _ = slot.setProvider(internal.allocator, mimes, provider) catch return;
        const owner_win = if (globals.clipboard_window != 0) globals.clipboard_window else self.window;
        _ = c.XSetSelectionOwner(globals.display, selectionAtom(target), owner_win, h.CurrentTime);
        _ = c.XFlush(globals.display);
        broadcastEvent(.{ .clipboard_changed = .{ .target = target, .owner = true } });
    }

    pub fn clearClipboard(_: *Window, target: wio.ClipboardTarget) void {
        const slot = &globals.clipboard[@intFromEnum(target)];
        slot.clear(internal.allocator);
        if (c.XGetSelectionOwner(globals.display, selectionAtom(target)) == globals.clipboard_window) {
            _ = c.XSetSelectionOwner(globals.display, selectionAtom(target), h.None, h.CurrentTime);
            _ = c.XFlush(globals.display);
        }
    }

    pub fn getClipboardData(self: *Window, target: wio.ClipboardTarget, mime: []const u8, callback: wio.Callback(wio.ClipboardData)) void {
        const slot = &globals.clipboard[@intFromEnum(target)];
        const sel = selectionAtom(target);
        const owner = c.XGetSelectionOwner(globals.display, sel);
        if (owner == h.None) {
            callback.call(.{ .target = target, .mime = mime, .bytes = null });
            return;
        }
        if (slot.owned and (owner == globals.clipboard_window or owner == self.window)) {
            callback.call(.{ .target = target, .mime = mime, .bytes = slot.getData(mime) });
            return;
        }
        const target_atom = internMimeAtom(mime);
        if (target_atom == h.None) {
            callback.call(.{ .target = target, .mime = mime, .bytes = null });
            return;
        }
        globals.pending_clip.reset();
        globals.pending_clip.active = true;
        globals.pending_clip.target = target;
        globals.pending_clip.setMime(mime);
        globals.pending_clip.is_text_cb = false;
        globals.pending_clip.data_cb = callback;
        const req_win = if (globals.clipboard_window != 0) globals.clipboard_window else self.window;
        _ = c.XConvertSelection(globals.display, sel, target_atom, atoms.SELECTION, req_win, h.CurrentTime);
        _ = c.XFlush(globals.display);
    }

    fn requestTextSelection(self: *Window, target: wio.ClipboardTarget, callback: wio.Callback([]const u8)) void {
        const slot = &globals.clipboard[@intFromEnum(target)];
        const sel = selectionAtom(target);
        const owner = c.XGetSelectionOwner(globals.display, sel);
        if (owner == h.None) return;
        if (slot.owned and (owner == globals.clipboard_window or owner == self.window)) {
            if (slot.getText()) |txt| callback.call(txt);
            return;
        }
        globals.pending_clip.reset();
        globals.pending_clip.active = true;
        globals.pending_clip.target = target;
        globals.pending_clip.setMime("UTF8_STRING");
        globals.pending_clip.text_fallback_step = 0;
        globals.pending_clip.is_text_cb = true;
        globals.pending_clip.text_cb = callback;
        const req_win = if (globals.clipboard_window != 0) globals.clipboard_window else self.window;
        _ = c.XConvertSelection(globals.display, sel, atoms.UTF8_STRING, atoms.SELECTION, req_win, h.CurrentTime);
        _ = c.XFlush(globals.display);
    }

    pub fn getClipboardMimeTypes(_: *Window, target: wio.ClipboardTarget, allocator: std.mem.Allocator) ![][]u8 {
        const idx = @intFromEnum(target);
        const owner = c.XGetSelectionOwner(globals.display, selectionAtom(target));
        if (owner == h.None) return &.{};
        if (globals.clipboard[idx].owned and owner == globals.clipboard_window) {
            return globals.clipboard[idx].copyMimeTypes(allocator);
        }
        const ext = &globals.external_mimes[idx];
        if (ext.items.len == 0) return &.{};
        const out = try allocator.alloc([]u8, ext.items.len);
        var built: usize = 0;
        errdefer {
            for (out[0..built]) |s| allocator.free(s);
            allocator.free(out);
        }
        for (ext.items) |m| {
            out[built] = try allocator.dupe(u8, m);
            built += 1;
        }
        return out;
    }

    pub fn hasClipboardData(_: *Window, target: wio.ClipboardTarget, mime: []const u8) bool {
        const idx = @intFromEnum(target);
        const owner = c.XGetSelectionOwner(globals.display, selectionAtom(target));
        if (owner == h.None) return false;
        if (globals.clipboard[idx].owned and owner == globals.clipboard_window) {
            return globals.clipboard[idx].hasMime(mime);
        }
        for (globals.external_mimes[idx].items) |m| {
            if (std.mem.eql(u8, m, mime)) return true;
        }
        return false;
    }

    fn applySizeHints(self: *Window) void {
        const hints = c.XAllocSizeHints() orelse return;
        defer _ = c.XFree(hints);
        hints.*.flags = 0;
        if (!self.resizable) {
            hints.*.flags |= h.PMinSize | h.PMaxSize;
            hints.*.min_width = self.size.width;
            hints.*.min_height = self.size.height;
            hints.*.max_width = self.size.width;
            hints.*.max_height = self.size.height;
        } else {
            if (self.min_size) |mn| {
                hints.*.flags |= h.PMinSize;
                hints.*.min_width = mn.width;
                hints.*.min_height = mn.height;
            }
            if (self.max_size) |mx| {
                hints.*.flags |= h.PMaxSize;
                hints.*.max_width = mx.width;
                hints.*.max_height = mx.height;
            }
        }
        c.XSetWMNormalHints(globals.display, self.window, hints);
    }

    fn applyBordered(self: *Window) void {
        const hints = [_]c_ulong{ 2, 0, if (self.bordered) 1 else 0, 0, 0 };
        _ = c.XChangeProperty(globals.display, self.window, atoms._MOTIF_WM_HINTS, atoms._MOTIF_WM_HINTS, 32, h.PropModeReplace, @ptrCast(&hints), hints.len);
    }

    pub fn setMinSize(self: *Window, size: ?wio.Size) void {
        self.min_size = size;
        self.applySizeHints();
    }

    pub fn setMaxSize(self: *Window, size: ?wio.Size) void {
        self.max_size = size;
        self.applySizeHints();
    }

    pub fn setResizable(self: *Window, resizable: bool) void {
        self.resizable = resizable;
        self.applySizeHints();
    }

    pub fn setBordered(self: *Window, bordered: bool) void {
        self.bordered = bordered;
        self.applyBordered();
    }

    pub fn setAlwaysOnTop(self: *Window, on_top: bool) void {
        self.always_on_top = on_top;
        var event = h.XEvent{
            .xclient = std.mem.zeroInit(h.XClientMessageEvent, .{
                .type = h.ClientMessage,
                .window = self.window,
                .message_type = atoms._NET_WM_STATE,
                .format = 32,
            }),
        };
        event.xclient.data.l = .{ if (on_top) 1 else 0, @bitCast(atoms._NET_WM_STATE_ABOVE), 0, 1, 0 };
        _ = c.XSendEvent(globals.display, h.DefaultRootWindow(globals.display), h.False, h.SubstructureRedirectMask | h.SubstructureNotifyMask, &event);
    }

    pub fn setOpacity(self: *Window, opacity: f32) void {
        self.opacity = std.math.clamp(opacity, 0.0, 1.0);
        if (self.opacity >= 1.0) {
            _ = c.XDeleteProperty(globals.display, self.window, atoms._NET_WM_WINDOW_OPACITY);
        } else {
            const val: c_ulong = @intFromFloat(@round(@as(f64, self.opacity) * 0xFFFF_FFFF));
            _ = c.XChangeProperty(globals.display, self.window, atoms._NET_WM_WINDOW_OPACITY, h.XA_CARDINAL, 32, h.PropModeReplace, @ptrCast(&val), 1);
        }
    }

    pub fn raise(self: *Window) void {
        _ = c.XRaiseWindow(globals.display, self.window);
        var event = h.XEvent{
            .xclient = std.mem.zeroInit(h.XClientMessageEvent, .{
                .type = h.ClientMessage,
                .window = self.window,
                .message_type = atoms._NET_ACTIVE_WINDOW,
                .format = 32,
            }),
        };
        event.xclient.data.l = .{ 1, h.CurrentTime, 0, 0, 0 };
        _ = c.XSendEvent(globals.display, h.DefaultRootWindow(globals.display), h.False, h.SubstructureRedirectMask | h.SubstructureNotifyMask, &event);
    }

    pub fn restore(self: *Window) void {
        if (!self.mapped) self.setVisible(true);
        self.setMode(.normal);
    }

    pub fn captureMouse(self: *Window, capture: bool) bool {
        if (capture) {
            const mask: c_uint = h.ButtonPressMask | h.ButtonReleaseMask | h.PointerMotionMask;
            const res = c.XGrabPointer(globals.display, self.window, h.True, mask, h.GrabModeAsync, h.GrabModeAsync, h.None, h.None, h.CurrentTime);
            self.mouse_captured = (res == h.GrabSuccess);
            return self.mouse_captured;
        } else {
            if (self.mouse_captured) {
                _ = c.XUngrabPointer(globals.display, h.CurrentTime);
                self.mouse_captured = false;
            }
            return true;
        }
    }

    pub fn warpMouse(self: *Window, pos: wio.Position) void {
        _ = c.XWarpPointer(globals.display, h.None, self.window, 0, 0, 0, 0, pos.x, pos.y);
        _ = c.XFlush(globals.display);
    }

    pub fn getPosition(self: *const Window) wio.Position {
        return self.position;
    }

    pub fn getSize(self: *const Window) wio.Size {
        return self.size;
    }

    pub fn getPhysicalSize(self: *const Window) wio.Size {
        return self.size;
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

    pub fn getScale(_: *const Window) f32 {
        return globals.scale;
    }

    pub fn getDisplayId(self: *const Window) wio.DisplayId {
        return self.display_id;
    }

    pub fn createFramebuffer(self: *Window, size: wio.Size) !Framebuffer {
        const pixels = try internal.allocator.alloc(u32, @as(usize, size.width) * size.height);
        errdefer internal.allocator.free(pixels);

        const image = c.XCreateImage(
            globals.display,
            h.DefaultVisual(globals.display, h.DefaultScreen(globals.display)),
            24,
            h.ZPixmap,
            0,
            @ptrCast(pixels.ptr),
            size.width,
            size.height,
            32,
            0,
        ) orelse return internal.logUnexpected("XCreateImage");

        const gc = c.XCreateGC(globals.display, self.window, 0, null);

        return .{
            .image = image,
            .gc = gc,
            .pixels = pixels,
            .size = size,
        };
    }

    pub fn presentFramebuffer(self: *Window, framebuffer: *Framebuffer, options: wio.PresentFramebufferOptions) void {
        const x, const y, const width, const height = if (options.damage_rect) |rect|
            .{ rect.origin.x, rect.origin.y, rect.size.width, rect.size.height }
        else
            .{ 0, 0, framebuffer.size.width, framebuffer.size.height };

        _ = c.XPutImage(globals.display, self.window, framebuffer.gc, framebuffer.image, x, y, x, y, width, height);
        _ = c.XFlush(globals.display);
    }

    pub fn glCreateContext(self: *Window, options: wio.GlCreateContextOptions) !GlContext {
        return .{
            .context = if (glx.createContextAttribsARB) |createContextAttribsARB|
                createContextAttribsARB(
                    globals.display,
                    self.opengl.config,
                    if (options.share) |share| share.backend.x11.context else null,
                    h.True,
                    &[_]c_int{
                        h.GLX_CONTEXT_MAJOR_VERSION_ARB, options.options.major_version,
                        h.GLX_CONTEXT_MINOR_VERSION_ARB, options.options.minor_version,
                        h.GLX_CONTEXT_FLAGS_ARB,         (if (options.options.forward_compatible) h.GLX_CONTEXT_FORWARD_COMPATIBLE_BIT_ARB else 0) | (if (options.options.debug) h.GLX_CONTEXT_DEBUG_BIT_ARB else 0),
                        h.GLX_CONTEXT_PROFILE_MASK_ARB,  if (options.options.profile == .core) h.GLX_CONTEXT_CORE_PROFILE_BIT_ARB else h.GLX_CONTEXT_COMPATIBILITY_PROFILE_BIT_ARB,
                        h.None,
                    },
                ) orelse return internal.logUnexpected("glXCreateContextAttribsARB")
            else
                c.glXCreateNewContext(
                    globals.display,
                    self.opengl.config,
                    h.GLX_RGBA_TYPE,
                    if (options.share) |share| share.backend.x11.context else null,
                    h.True,
                ) orelse return internal.logUnexpected("glXCreateNewContext"),
        };
    }

    pub fn glMakeContextCurrent(self: *Window, context: GlContext) void {
        _ = c.glXMakeCurrent(globals.display, self.window, context.context);
    }

    pub fn glSwapBuffers(self: *Window) void {
        c.glXSwapBuffers(globals.display, self.window);
    }

    pub fn glSwapInterval(self: *Window, interval: i32) void {
        if (glx.swapIntervalEXT) |swapIntervalEXT| {
            swapIntervalEXT(globals.display, self.window, interval);
        }
    }

    pub fn vkCreateSurface(self: Window, instance: usize, allocation_callbacks: ?*const anyopaque, surface: *u64) i32 {
        const VkXlibSurfaceCreateInfoKHR = extern struct {
            sType: i32 = 1000004000,
            pNext: ?*const anyopaque = null,
            flags: u32 = 0,
            dpy: *h.Display,
            window: h.Window,
        };

        const vkCreateXlibSurfaceKHR: *const fn (usize, *const VkXlibSurfaceCreateInfoKHR, ?*const anyopaque, *u64) callconv(.c) i32 =
            @ptrCast(unix.vkGetInstanceProcAddr(instance, "vkCreateXlibSurfaceKHR"));

        return vkCreateXlibSurfaceKHR(
            instance,
            &.{
                .dpy = globals.display,
                .window = self.window,
            },
            allocation_callbacks,
            surface,
        );
    }

    fn updateRefreshRate(self: *Window) void {
        const rate = self.getRefreshRate() orelse 60;
        self.draw_available_ns = @round(std.time.ns_per_s / rate);
    }

    fn getRefreshRate(self: *Window) ?f32 {
        const resources: *h.XRRScreenResources = c.XRRGetScreenResources(globals.display, self.window) orelse return null;
        defer c.XRRFreeScreenResources(resources);
        var mode_id: ?c_ulong = null;
        var minimum_distance: c_uint = std.math.maxInt(c_uint);
        var i: usize = 0;
        while (i < resources.ncrtc) : (i += 1) {
            const crtc: *h.XRRCrtcInfo = c.XRRGetCrtcInfo(globals.display, resources, resources.crtcs[i]) orelse continue;
            defer c.XRRFreeCrtcInfo(crtc);

            const width = std.math.cast(c_int, crtc.width) orelse continue;
            const height = std.math.cast(c_int, crtc.height) orelse continue;

            const inside_x = (self.position.x >= crtc.x and self.position.x < crtc.x + width);
            const inside_y = (self.position.y >= crtc.y and self.position.y < crtc.y + height);

            if (inside_x and inside_y) {
                mode_id = crtc.mode;
                break;
            } else if (inside_x or inside_y) {
                mode_id = crtc.mode;
                minimum_distance = 0;
            }

            const dx = crtc.x - self.position.x;
            const dy = crtc.y - self.position.y;
            const distance: c_uint = @intCast(dx * dx + dy * dy);
            if (distance < minimum_distance) {
                mode_id = crtc.mode;
                minimum_distance = distance;
            }
        }
        if (mode_id) |id| {
            for (resources.modes[0..std.math.lossyCast(usize, resources.nmode)]) |mode| {
                if (mode.id == id) {
                    return @as(f32, @floatFromInt(mode.dotClock)) / @as(f32, @floatFromInt(mode.hTotal * mode.vTotal));
                }
            }
        }
        return null;
    }

    fn createBlankCursor(self: *Window) h.Cursor {
        const pixmap = c.XCreatePixmap(globals.display, self.window, 1, 1, 1);
        const gc = c.XCreateGC(globals.display, pixmap, 0, null);
        defer _ = c.XFreeGC(globals.display, gc);
        _ = c.XDrawPoint(globals.display, pixmap, gc, 0, 0);
        var color = std.mem.zeroes(h.XColor);
        return c.XCreatePixmapCursor(globals.display, pixmap, pixmap, &color, &color, 0, 0);
    }
};

pub const Framebuffer = struct {
    image: *h.XImage,
    gc: h.GC,
    pixels: []u32,
    size: wio.Size,

    pub fn destroy(self: *Framebuffer) void {
        self.image.data = null;
        _ = c.XFree(self.image);
        _ = c.XFreeGC(globals.display, self.gc);
        internal.allocator.free(self.pixels);
    }

    pub fn setPixel(self: *Framebuffer, x: usize, y: usize, rgb: u32) void {
        std.mem.writeInt(u32, std.mem.asBytes(&self.pixels[y * self.size.width + x]), rgb, .little);
    }
};

pub const GlContext = struct {
    context: h.GLXContext,

    pub fn destroy(self: GlContext) void {
        c.glXDestroyContext(globals.display, self.context);
    }
};

pub fn glGetProcAddress(name: [*:0]const u8) ?*const anyopaque {
    return c.glXGetProcAddress(name);
}

pub fn glReleaseCurrentContext() void {
    _ = c.glXMakeCurrent(globals.display, h.None, null);
}

pub fn getRequiredVulkanInstanceExtensions() []const [*:0]const u8 {
    return &.{ "VK_KHR_surface", "VK_KHR_xlib_surface" };
}

fn preeditStart(_: h.XIC, _: h.XPointer, _: h.XPointer) callconv(.c) c_int {
    return -1; // no size limit
}

fn preeditDone(_: h.XIC, window: *Window, _: h.XPointer) callconv(.c) void {
    window.preedit_string.clearRetainingCapacity();
    internal.sendEvent(window.event_fn_data, .preview_reset);
}

fn preeditDraw(_: h.XIC, window: *Window, data: *h.XIMPreeditDrawCallbackStruct) callconv(.c) void {
    const chg_first = std.math.cast(u16, data.chg_first) orelse return;
    const chg_length = std.math.cast(u16, data.chg_length) orelse return;
    const caret = std.math.cast(u16, data.caret) orelse return;

    var cursor: [2]u16 = .{ caret, caret };

    if (@as(?*h.XIMText, data.text)) |text| {
        if (text.encoding_is_wchar == h.False) {
            if (text.string.multi_byte) |string| {
                window.preedit_string.replaceRangeAssumeCapacity(chg_first, chg_length, &.{});
                const view = std.unicode.Utf8View.init(std.mem.sliceTo(string, 0)) catch return;
                var iter = view.iterator();
                var i = chg_first;
                while (iter.nextCodepoint()) |char| : (i += 1) {
                    window.preedit_string.insert(internal.allocator, i, char) catch return;
                }
            }
        }

        if (text.feedback) |feedback| {
            var start: u16 = 0;
            var end: u16 = 0;
            while (start < text.length) : (start += 1) {
                if (feedback[start] & h.XIMReverse != 0) {
                    end = start;
                    while (end < text.length and feedback[end] == feedback[start]) : (end += 1) {}
                    cursor = .{ chg_first + start, chg_first + end };
                    break;
                }
            }
        }
    } else {
        window.preedit_string.replaceRangeAssumeCapacity(chg_first, chg_length, &.{});
    }

    internal.sendEvent(window.event_fn_data, .preview_reset);
    for (window.preedit_string.items) |char| {
        internal.sendEvent(window.event_fn_data, .{ .preview_char = char });
    }
    if (window.preedit_string.items.len > 0) {
        internal.sendEvent(window.event_fn_data, .{ .preview_cursor = cursor });
    }
}

fn drawAvailableThread(window: *Window) void {
    const thread_display = c.XOpenDisplay(null);
    defer _ = c.XCloseDisplay(thread_display);
    while (window.draw_available_ns > 0) {
        var event: h.XEvent = .{
            .xexpose = .{
                .type = h.Expose,
                .window = window.window,
                .x = 0,
                .y = 0,
                .width = 1,
                .height = 1,
                .count = 0,
            },
        };
        _ = c.XSendEvent(thread_display, window.window, h.False, h.NoEventMask, &event);
        _ = c.XFlush(thread_display);
        std.Io.sleep(internal.io, .{ .nanoseconds = window.draw_available_ns }, .awake) catch {};
    }
}

fn handleClipboardSelectionNotify(event: *h.XEvent) void {
    const sel_ev = event.xselection;
    const target: wio.ClipboardTarget = if (sel_ev.selection == h.XA_PRIMARY) .primary else .system;

    // 1. TARGETS probe response (populates external_mimes for getClipboardMimeTypes / hasClipboardData).
    if (sel_ev.property == atoms.ZER0_FORMATS and sel_ev.target == atoms.TARGETS) {
        const list = &globals.external_mimes[@intFromEnum(target)];
        for (list.items) |m| internal.allocator.free(m);
        list.clearRetainingCapacity();

        var actual_type: h.Atom = undefined;
        var actual_format: c_int = undefined;
        var nitems: c_ulong = undefined;
        var bytes_after: c_ulong = undefined;
        var raw_data: [*c]u8 = null;
        if (c.XGetWindowProperty(globals.display, sel_ev.requestor, atoms.ZER0_FORMATS, 0, 256, h.True, h.XA_ATOM, &actual_type, &actual_format, &nitems, &bytes_after, &raw_data) == h.Success and raw_data != null) {
            defer _ = c.XFree(raw_data);
            if (actual_format == 32 and nitems > 0) {
                const atom_list: [*]const h.Atom = @ptrCast(@alignCast(raw_data));
                for (atom_list[0..@min(nitems, 200)]) |a| {
                    if (a == h.None or a == atoms.TARGETS) continue;
                    const name_ptr = c.XGetAtomName(globals.display, a);
                    if (name_ptr != null) {
                        defer _ = c.XFree(name_ptr);
                        const name = std.mem.sliceTo(name_ptr, 0);
                        if (name.len > 0) {
                            const dup = internal.allocator.dupe(u8, name) catch continue;
                            list.append(internal.allocator, dup) catch {
                                internal.allocator.free(dup);
                                continue;
                            };
                        }
                    }
                }
            }
        }
        return;
    }

    // 2. Active clipboard read request.
    if (!globals.pending_clip.active or globals.pending_clip.target != target) return;

    if (sel_ev.property == h.None) {
        // Fallback chain for text requests: UTF8_STRING -> text/plain;charset=utf-8 -> XA_STRING.
        if (globals.pending_clip.is_text_cb) {
            globals.pending_clip.text_fallback_step += 1;
            const next_atom: ?h.Atom = switch (globals.pending_clip.text_fallback_step) {
                1 => atoms.@"text/plain;charset=utf-8",
                2 => h.XA_STRING,
                else => null,
            };
            if (next_atom) |na| {
                _ = c.XConvertSelection(globals.display, selectionAtom(target), na, atoms.SELECTION, sel_ev.requestor, h.CurrentTime);
                _ = c.XFlush(globals.display);
                return;
            }
        }
        finishPendingClipboardRead(null);
        return;
    }

    var actual_type: h.Atom = undefined;
    var actual_format: c_int = undefined;
    var nitems: c_ulong = undefined;
    var bytes_after: c_ulong = undefined;
    var property: [*c]u8 = null;
    if (c.XGetWindowProperty(globals.display, sel_ev.requestor, atoms.SELECTION, 0, std.math.maxInt(c_long) / 4, h.True, h.AnyPropertyType, &actual_type, &actual_format, &nitems, &bytes_after, &property) != h.Success) {
        finishPendingClipboardRead(null);
        return;
    }
    defer if (property != null) {
        _ = c.XFree(property);
    };

    if (actual_type == atoms.INCR) {
        globals.pending_clip.incr = true;
        globals.pending_clip.incr_buf.clearRetainingCapacity();
        _ = c.XFlush(globals.display);
    } else {
        const bytes: []const u8 = if (property != null and nitems > 0) property[0..nitems] else &.{};
        finishPendingClipboardRead(bytes);
    }
}

fn handleClipboardIncrProperty(win: h.Window) void {
    if (!globals.pending_clip.active or !globals.pending_clip.incr) return;
    var actual_type: h.Atom = undefined;
    var actual_format: c_int = undefined;
    var nitems: c_ulong = undefined;
    var bytes_after: c_ulong = undefined;
    var property: [*c]u8 = null;
    if (c.XGetWindowProperty(globals.display, win, atoms.SELECTION, 0, std.math.maxInt(c_long) / 4, h.True, h.AnyPropertyType, &actual_type, &actual_format, &nitems, &bytes_after, &property) != h.Success) {
        finishPendingClipboardRead(null);
        return;
    }
    defer if (property != null) {
        _ = c.XFree(property);
    };

    if (nitems == 0) {
        finishPendingClipboardRead(globals.pending_clip.incr_buf.items);
    } else if (property != null) {
        globals.pending_clip.incr_buf.appendSlice(internal.allocator, property[0..nitems]) catch {
            finishPendingClipboardRead(null);
        };
        _ = c.XFlush(globals.display);
    }
}

fn finishPendingClipboardRead(bytes: ?[]const u8) void {
    const is_text = globals.pending_clip.is_text_cb;
    const text_cb = globals.pending_clip.text_cb;
    const data_cb = globals.pending_clip.data_cb;
    const target = globals.pending_clip.target;
    var mime_copy: [128]u8 = undefined;
    const mime_len = globals.pending_clip.mime_len;
    @memcpy(mime_copy[0..mime_len], globals.pending_clip.mime_buf[0..mime_len]);
    const mime_slice = mime_copy[0..mime_len];

    // Copy out bytes if backed by incr_buf before resetting.
    var temp_owned: ?[]u8 = null;
    const payload: ?[]const u8 = if (bytes) |b| blk: {
        if (globals.pending_clip.incr) {
            temp_owned = internal.allocator.dupe(u8, b) catch null;
            break :blk temp_owned;
        }
        break :blk b;
    } else null;
    defer if (temp_owned) |t| internal.allocator.free(t);

    globals.pending_clip.reset();

    if (is_text) {
        if (text_cb) |cb| {
            if (payload) |b| cb.call(b);
        }
    } else {
        if (data_cb) |cb| {
            cb.call(.{ .target = target, .mime = mime_slice, .bytes = payload });
        }
    }
}

fn handle(event: *h.XEvent) void {
    if (event.type == globals.xkb_event_code) {
        const xkb_event: *h.XkbEvent = @ptrCast(event);
        switch (xkb_event.any.xkb_type) {
            h.XkbStateNotify => {
                globals.xkb_mods = xkb_event.state.mods;
                globals.xkb_locked_mods = xkb_event.state.locked_mods;

                var focus: h.Window = undefined;
                var revert_to: c_int = undefined;
                _ = c.XGetInputFocus(globals.display, &focus, &revert_to);
                var message: h.XEvent = .{ .xclient = .{
                    .type = h.ClientMessage,
                    .window = focus,
                    .format = 8,
                } };
                _ = c.XSendEvent(globals.display, focus, h.True, h.NoEventMask, &message);
            },
            else => {},
        }
        return;
    }

    // XFixes selection change notification (live clipboard/primary monitoring).
    if (xfixes.available and event.type == xfixes.event_base + h.XFixesSelectionNotify) {
        const xfev: *h.XFixesSelectionNotifyEvent = @ptrCast(event);
        const target: ?wio.ClipboardTarget = if (xfev.selection == atoms.CLIPBOARD)
            .system
        else if (xfev.selection == h.XA_PRIMARY)
            .primary
        else
            null;
        if (target) |t| {
            if (xfev.owner != globals.clipboard_window) {
                const idx = @intFromEnum(t);
                globals.clipboard[idx].clear(internal.allocator);
                for (globals.external_mimes[idx].items) |m| internal.allocator.free(m);
                globals.external_mimes[idx].clearRetainingCapacity();
                broadcastEvent(.{ .clipboard_changed = .{ .target = t, .owner = false } });
                if (xfev.owner != h.None) requestTargetsProbe(t);
            }
        }
        return;
    }

    // Root XRandR hotplug / display topology events.
    if (event.type == globals.xrr_event_base + h.RRScreenChangeNotify or
        event.type == globals.xrr_event_base + h.RRNotify)
    {
        refreshDisplays(true);
        var iter = globals.windows.valueIterator();
        while (iter.next()) |wptr| {
            if (wptr.*.draw_available_ns != 0) wptr.*.updateRefreshRate();
        }
        return;
    }

    // Root PropertyNotify (_NET_WORKAREA usable bounds / RESOURCE_MANAGER DPI).
    if (event.type == h.PropertyNotify and event.xany.window == h.DefaultRootWindow(globals.display)) {
        if (event.xproperty.atom == atoms._NET_WORKAREA) {
            refreshDisplays(true);
        } else if (event.xproperty.atom == atoms.RESOURCE_MANAGER) {
            const next_scale = queryGlobalScale();
            if (@abs(next_scale - globals.scale) > 0.001) {
                globals.scale = next_scale;
                refreshDisplays(true);
                broadcastEvent(.{ .scale = globals.scale });
            }
        }
        return;
    }

    if (event.type == h.SelectionClear) {
        const target: ?wio.ClipboardTarget = if (event.xselectionclear.selection == atoms.CLIPBOARD)
            .system
        else if (event.xselectionclear.selection == h.XA_PRIMARY)
            .primary
        else
            null;
        if (target) |t| {
            globals.clipboard[@intFromEnum(t)].clear(internal.allocator);
            broadcastEvent(.{ .clipboard_changed = .{ .target = t, .owner = false } });
            requestTargetsProbe(t);
        }
        return;
    }

    if (event.type == h.SelectionRequest) {
        const prev_handler = c.XSetErrorHandler(selectionRequestErrorHandler);
        defer _ = c.XSetErrorHandler(prev_handler);

        const req = event.xselectionrequest;
        const requestor = req.requestor;
        const target_atom = req.target;
        var property = req.property;
        if (property == h.None) property = target_atom;

        const slot_idx: usize = if (req.selection == h.XA_PRIMARY)
            @intFromEnum(wio.ClipboardTarget.primary)
        else
            @intFromEnum(wio.ClipboardTarget.system);
        const store = &globals.clipboard[slot_idx];

        if (!store.owned) {
            property = h.None;
        } else if (target_atom == atoms.TARGETS) {
            var target_atoms: std.ArrayList(h.Atom) = .empty;
            defer target_atoms.deinit(internal.allocator);
            target_atoms.append(internal.allocator, atoms.TARGETS) catch {};
            const count = store.mimeCount();
            for (0..count) |i| {
                const a = internMimeAtom(store.mimeAt(i));
                if (a != h.None) target_atoms.append(internal.allocator, a) catch {};
            }
            _ = c.XChangeProperty(globals.display, requestor, property, h.XA_ATOM, 32, h.PropModeReplace, @ptrCast(target_atoms.items.ptr), std.math.lossyCast(c_int, target_atoms.items.len));
        } else {
            const name_ptr = c.XGetAtomName(globals.display, target_atom);
            if (name_ptr != null) {
                defer _ = c.XFree(name_ptr);
                const mime = std.mem.sliceTo(name_ptr, 0);
                if (store.getData(mime)) |bytes| {
                    _ = c.XChangeProperty(globals.display, requestor, property, target_atom, 8, h.PropModeReplace, bytes.ptr, std.math.lossyCast(c_int, bytes.len));
                } else {
                    property = h.None;
                }
            } else {
                property = h.None;
            }
        }

        var reply = h.XEvent{
            .xselection = .{
                .type = h.SelectionNotify,
                .requestor = requestor,
                .selection = req.selection,
                .target = target_atom,
                .property = property,
                .time = req.time,
            },
        };
        _ = c.XSendEvent(globals.display, requestor, h.True, h.NoEventMask, &reply);
        _ = c.XSync(globals.display, h.False);
        return;
    }

    // Events addressed to our dedicated clipboard owner window.
    if (globals.clipboard_window != 0 and event.xany.window == globals.clipboard_window) {
        switch (event.type) {
            h.SelectionNotify => handleClipboardSelectionNotify(event),
            h.PropertyNotify => {
                if (event.xproperty.atom == atoms.SELECTION and event.xproperty.state == h.PropertyNewValue) {
                    handleClipboardIncrProperty(globals.clipboard_window);
                }
            },
            else => {},
        }
        return;
    }

    const window = globals.windows.get(event.xany.window) orelse {
        _ = c.XFilterEvent(event, h.None);
        return;
    };

    const cur_mods = buildModifiers();
    if (!window.last_mods.eql(cur_mods)) {
        internal.sendEvent(window.event_fn_data, .{ .modifiers = cur_mods });
        window.last_mods = cur_mods;
        window.xkb_mods = globals.xkb_mods;
    }

    if (window.text and c.XFilterEvent(event, h.None) == h.True) {
        return;
    }

    if (event.type == globals.xrr_event_base + h.RRNotify) {
        if (window.draw_available_ns != 0) {
            window.updateRefreshRate();
        }
    }

    switch (event.type) {
        h.ClientMessage => {
            if (event.xclient.message_type == atoms.WM_PROTOCOLS) {
                if (event.xclient.data.l[0] == atoms.WM_DELETE_WINDOW) {
                    internal.sendEvent(window.event_fn_data, .close);
                }
            } else if (build_options.drop) {
                if (event.xclient.message_type == atoms.XdndEnter) {
                    window.drop.xdnd_source = @intCast(event.xclient.data.l[0]);
                    window.drop.xdnd_version = @intCast(event.xclient.data.l[1] >> 24);
                    const use_list = event.xclient.data.l[1] & 1 != 0;
                    window.drop.xdnd_req = h.None;
                    window.drop.xdnd_is_text = false;
                    if (use_list) {
                        var actual_type: h.Atom = undefined;
                        var actual_format: c_int = undefined;
                        var nitems: c_ulong = undefined;
                        var bytes_after: c_ulong = undefined;
                        var data: [*]u8 = undefined;
                        _ = c.XGetWindowProperty(globals.display, window.drop.xdnd_source, atoms.XdndTypeList, 0, std.math.maxInt(c_long), h.False, h.XA_ATOM, &actual_type, &actual_format, &nitems, &bytes_after, @ptrCast(&data));
                        defer _ = c.XFree(data);
                        for (@as([*]h.Atom, @ptrCast(@alignCast(data)))[0..nitems]) |atom| {
                            if (atom == atoms.@"text/uri-list") {
                                window.drop.xdnd_req = atom;
                                window.drop.xdnd_is_text = false;
                                break;
                            } else if ((atom == atoms.@"text/plain;charset=utf-8" or atom == atoms.UTF8_STRING) and window.drop.xdnd_req == h.None) {
                                window.drop.xdnd_req = atom;
                                window.drop.xdnd_is_text = true;
                            }
                        }
                    } else {
                        for (1..4) |i| {
                            const atom: h.Atom = @bitCast(event.xclient.data.l[i]);
                            if (atom == atoms.@"text/uri-list") {
                                window.drop.xdnd_req = atom;
                                window.drop.xdnd_is_text = false;
                                break;
                            } else if ((atom == atoms.@"text/plain;charset=utf-8" or atom == atoms.UTF8_STRING or atom == atoms.@"text/plain") and window.drop.xdnd_req == h.None) {
                                window.drop.xdnd_req = atom;
                                window.drop.xdnd_is_text = true;
                            }
                        }
                    }
                    if (window.drop.xdnd_req != h.None) {
                        internal.sendEvent(window.event_fn_data, .drop_begin);
                    }
                } else if (event.xclient.message_type == atoms.XdndPosition) {
                    const root_x: c_int = @intCast(event.xclient.data.l[2] >> 16);
                    const root_y: c_int = @intCast(event.xclient.data.l[2] & 0xffff);
                    var win_x: c_int = undefined;
                    var win_y: c_int = undefined;
                    var child: h.Window = undefined;
                    _ = c.XTranslateCoordinates(globals.display, h.DefaultRootWindow(globals.display), window.window, root_x, root_y, &win_x, &win_y, &child);
                    if (std.math.cast(i16, win_x)) |x| {
                        if (std.math.cast(i16, win_y)) |y| {
                            internal.sendEvent(window.event_fn_data, .{ .drop_position = .{ .x = x, .y = y } });
                        }
                    }

                    var reply = h.XEvent{ .xclient = std.mem.zeroInit(h.XClientMessageEvent, .{
                        .type = h.ClientMessage,
                        .display = globals.display,
                        .window = window.drop.xdnd_source,
                        .message_type = atoms.XdndStatus,
                        .format = 32,
                    }) };
                    reply.xclient.data.l[0] = @bitCast(@as(c_ulong, window.window));
                    reply.xclient.data.l[1] = if (window.drop.xdnd_req != h.None) 1 else 0;
                    reply.xclient.data.l[4] = @bitCast(atoms.XdndActionCopy);
                    _ = c.XSendEvent(globals.display, window.drop.xdnd_source, h.False, h.NoEventMask, &reply);
                    _ = c.XFlush(globals.display);
                } else if (event.xclient.message_type == atoms.XdndLeave) {
                    internal.sendEvent(window.event_fn_data, .drop_end);
                    window.drop.xdnd_source = 0;
                    window.drop.xdnd_req = h.None;
                } else if (event.xclient.message_type == atoms.XdndDrop) {
                    if (window.drop.xdnd_req == h.None) {
                        var reply = h.XEvent{ .xclient = std.mem.zeroInit(h.XClientMessageEvent, .{
                            .type = h.ClientMessage,
                            .display = globals.display,
                            .window = window.drop.xdnd_source,
                            .message_type = atoms.XdndFinished,
                            .format = 32,
                        }) };
                        reply.xclient.data.l[0] = @bitCast(@as(c_ulong, window.window));
                        _ = c.XSendEvent(globals.display, window.drop.xdnd_source, h.False, h.NoEventMask, &reply);
                    } else {
                        const time: h.Time = if (window.drop.xdnd_version >= 1) @intCast(event.xclient.data.l[2]) else h.CurrentTime;
                        _ = c.XConvertSelection(globals.display, atoms.XdndSelection, window.drop.xdnd_req, atoms.SELECTION, window.window, time);
                    }
                }
            }
        },
        h.FocusIn => {
            window.focused = true;
            internal.sendEvent(window.event_fn_data, .focused);
            window.warped = false;
        },
        h.FocusOut => {
            window.focused = false;
            globals.lr_mods = .{};
            internal.sendEvent(window.event_fn_data, .unfocused);
        },
        h.Expose => {
            if (event.xexpose.count == 0) {
                internal.sendEvent(window.event_fn_data, .draw);
            }
        },
        h.ConfigureNotify => {
            var states: [*]c_long = undefined;
            var actual_type: h.Atom = undefined;
            var actual_format: c_int = undefined;
            var count: c_ulong = undefined;
            var bytes_after: c_ulong = undefined;
            _ = c.XGetWindowProperty(globals.display, window.window, atoms._NET_WM_STATE, 0, std.math.maxInt(c_long), h.False, h.XA_ATOM, &actual_type, &actual_format, &count, &bytes_after, @ptrCast(&states));
            defer _ = c.XFree(states);

            var mode = wio.WindowMode.normal;
            var maximized_vert = false;
            var maximized_horz = false;
            if (actual_type == h.XA_ATOM and actual_format == 32) {
                for (states[0..count]) |state| {
                    if (state == atoms._NET_WM_STATE_MAXIMIZED_VERT) {
                        maximized_vert = true;
                    } else if (state == atoms._NET_WM_STATE_MAXIMIZED_HORZ) {
                        maximized_horz = true;
                    } else if (state == atoms._NET_WM_STATE_FULLSCREEN) {
                        mode = .fullscreen;
                    }
                }
            }
            if (mode == .normal and maximized_horz and maximized_vert) mode = .maximized;
            window.mode = mode;
            internal.sendEvent(window.event_fn_data, .{ .mode = mode });

            window.position = .{ .x = std.math.lossyCast(i16, event.xconfigure.x), .y = std.math.lossyCast(i16, event.xconfigure.y) };
            internal.sendEvent(window.event_fn_data, .{ .position = window.position });

            if (window.draw_available_ns != 0) {
                window.updateRefreshRate();
            }

            window.size = wio.Size{ .width = std.math.lossyCast(u16, event.xconfigure.width), .height = std.math.lossyCast(u16, event.xconfigure.height) };
            internal.sendEvent(window.event_fn_data, .{ .size_logical = window.size });
            internal.sendEvent(window.event_fn_data, .{ .size_physical = window.size });

            // SDL3 80% overlap hysteresis for window display switch.
            const win_rect: wio.DisplayRect = .{
                .x = window.position.x,
                .y = window.position.y,
                .width = window.size.width,
                .height = window.size.height,
            };
            const candidate_disp = findDisplayForWindowRect(win_rect);
            if (candidate_disp != wio.invalid_display_id and candidate_disp != window.display_id) {
                const should_switch = if (findDisplayBounds(window.display_id)) |old_b| blk: {
                    const new_b = findDisplayBounds(candidate_disp) orelse break :blk true;
                    break :blk wio.display.shouldSwitchDisplayWithHysteresis(old_b, new_b, win_rect);
                } else true;
                if (should_switch) {
                    window.display_id = candidate_disp;
                    internal.sendEvent(window.event_fn_data, .{ .window_display_changed = candidate_disp });
                }
            }

            internal.sendEvent(window.event_fn_data, .draw);
        },
        h.KeyPress => handleKeyPress(window, event, false),
        h.KeyRelease => {
            if (!globals.detectable_autorepeat and c.XPending(globals.display) > 0) {
                // key repeats are sent as a consecutive release and press
                var next: h.XEvent = undefined;
                _ = c.XPeekEvent(globals.display, &next);
                if (next.type == h.KeyPress and next.xkey.time == event.xkey.time) {
                    _ = c.XNextEvent(globals.display, &next);
                    handleKeyPress(window, &next, true);
                    return;
                }
            }
            const physical = globals.keycodes[event.xkey.keycode - 8];
            if (@backingInt(physical) != 0) {
                updateLrMod(physical, false);
                const sym = c.XLookupKeysym(&event.xkey, 0);
                internal.sendEvent(window.event_fn_data, .{ .key_release = .{ .physical = physical, .logical = convertSym(sym) orelse physical } });
            }
        },
        h.ButtonPress => {
            const button: wio.MouseButton = switch (event.xbutton.button) {
                1 => .left,
                2 => .middle,
                3 => .right,
                4 => return internal.sendEvent(window.event_fn_data, .{ .scroll_vertical = -1 }),
                5 => return internal.sendEvent(window.event_fn_data, .{ .scroll_vertical = 1 }),
                6 => return internal.sendEvent(window.event_fn_data, .{ .scroll_horizontal = -1 }),
                7 => return internal.sendEvent(window.event_fn_data, .{ .scroll_horizontal = 1 }),
                8 => .back,
                9 => .forward,
                else => return,
            };
            internal.sendEvent(window.event_fn_data, .{ .mouse_press = button });
        },
        h.ButtonRelease => {
            const button: wio.MouseButton = switch (event.xbutton.button) {
                1 => .left,
                2 => .middle,
                3 => .right,
                8 => .back,
                9 => .forward,
                else => return,
            };
            internal.sendEvent(window.event_fn_data, .{ .mouse_release = button });
        },
        h.MotionNotify => {
            if (window.relative_mouse) {
                const dx = event.xmotion.x - (window.size.width / 2);
                const dy = event.xmotion.y - (window.size.height / 2);
                if (dx != 0 or dy != 0) {
                    if (window.warped) {
                        const x = std.math.cast(i16, dx) orelse return;
                        const y = std.math.cast(i16, dy) orelse return;
                        internal.sendEvent(window.event_fn_data, .{ .mouse_relative = .{ .x = x, .y = y } });
                    }
                    _ = c.XWarpPointer(globals.display, h.None, window.window, 0, 0, 0, 0, window.size.width / 2, window.size.height / 2);
                    window.warped = true;
                }
            } else {
                const x = std.math.cast(i16, event.xmotion.x) orelse return;
                const y = std.math.cast(i16, event.xmotion.y) orelse return;
                internal.sendEvent(window.event_fn_data, .{ .mouse = .{ .x = x, .y = y } });
            }
        },
        h.LeaveNotify => {
            internal.sendEvent(window.event_fn_data, .mouse_leave);
        },
        h.SelectionNotify => {
            if (build_options.drop and window.drop.xdnd_req != h.None and event.xselection.property != h.None and event.xselection.selection == atoms.XdndSelection) {
                if (window.drop.callback) |callback| {
                    var actual_type: h.Atom = undefined;
                    var actual_format: c_int = undefined;
                    var nitems: c_ulong = undefined;
                    var bytes_after: c_ulong = undefined;
                    var data: [*]u8 = undefined;
                    _ = c.XGetWindowProperty(globals.display, window.window, atoms.SELECTION, 0, std.math.maxInt(c_long), h.True, h.AnyPropertyType, &actual_type, &actual_format, &nitems, &bytes_after, @ptrCast(&data));
                    defer _ = c.XFree(data);

                    if (actual_format == 8) {
                        if (window.drop.xdnd_is_text) {
                            callback.call(.{ .text = data[0..nitems] });
                        } else {
                            var iter = std.mem.splitAny(u8, data[0..nitems], "\r\n");
                            while (iter.next()) |line| {
                                if (line.len == 0 or line[0] == '#') continue;
                                const prefix = "file://";
                                if (!std.mem.startsWith(u8, line, prefix)) continue;
                                callback.call(.{ .file = std.Uri.percentDecodeInPlace(@constCast(line[prefix.len..])) });
                            }
                        }
                    }
                }
                internal.sendEvent(window.event_fn_data, .drop_end);

                var reply = h.XEvent{ .xclient = std.mem.zeroInit(h.XClientMessageEvent, .{
                    .type = h.ClientMessage,
                    .display = globals.display,
                    .window = window.drop.xdnd_source,
                    .message_type = atoms.XdndFinished,
                    .format = 32,
                }) };
                reply.xclient.data.l[0] = @bitCast(@as(c_ulong, window.window));
                reply.xclient.data.l[1] = 1;
                reply.xclient.data.l[2] = @bitCast(atoms.XdndActionCopy);
                _ = c.XSendEvent(globals.display, window.drop.xdnd_source, h.False, h.NoEventMask, &reply);
                _ = c.XFlush(globals.display);

                window.drop.xdnd_source = 0;
                window.drop.xdnd_req = h.None;
            } else {
                handleClipboardSelectionNotify(event);
            }
        },
        h.PropertyNotify => {
            if (event.xproperty.atom == atoms.SELECTION and event.xproperty.state == h.PropertyNewValue) {
                handleClipboardIncrProperty(window.window);
            }
        },
        else => {},
    }
}

fn updateLrMod(key: wio.Key, down: bool) void {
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

fn handleKeyPress(window: *Window, event: *h.XEvent, repeat_in: bool) void {
    var repeat = repeat_in;
    if (event.xkey.keycode != 0) {
        const physical = globals.keycodes[event.xkey.keycode - 8];
        if (@backingInt(physical) != 0) {
            if (!repeat and globals.detectable_autorepeat and internal.keyboard_state.isDown(@intFromEnum(physical))) {
                repeat = true;
            }
            if (!repeat) updateLrMod(physical, true);
            const sym = c.XLookupKeysym(&event.xkey, 0);
            const keys: wio.Event.Keys = .{ .physical = physical, .logical = convertSym(sym) orelse physical };
            internal.sendEvent(window.event_fn_data, if (repeat) .{ .key_repeat = keys } else .{ .key_press = keys });
        }
    }

    if (window.text) {
        var stack: [4]u8 = undefined;
        const len = c.Xutf8LookupString(window.ic, &event.xkey, &stack, stack.len, null, null);
        var slice: []u8 = undefined;
        if (len > stack.len) {
            slice = internal.allocator.alloc(u8, @intCast(len)) catch return;
            _ = c.Xutf8LookupString(window.ic, &event.xkey, slice.ptr, len, null, null);
        } else {
            slice = stack[0..@intCast(len)];
        }
        defer if (len > stack.len) internal.allocator.free(slice);

        const view = std.unicode.Utf8View.init(slice) catch return;
        var iter = view.iterator();
        while (iter.nextCodepoint()) |codepoint| {
            if (codepoint >= ' ' and codepoint != 0x7F) {
                internal.sendEvent(window.event_fn_data, .{ .char = codepoint });
            }
        }
    }
}

fn convertSym(sym: c_ulong) ?wio.Key {
    return switch (sym) {
        h.XK_BackSpace => .backspace,
        h.XK_Tab => .tab,
        h.XK_Return => .enter,
        h.XK_Pause => .pause,
        h.XK_Scroll_Lock => .scroll_lock,
        h.XK_Escape => .escape,
        h.XK_Delete => .delete,
        h.XK_Home => .home,
        h.XK_Left => .left,
        h.XK_Up => .up,
        h.XK_Right => .right,
        h.XK_Down => .down,
        h.XK_Prior => .page_up,
        h.XK_Next => .page_down,
        h.XK_End => .end,
        h.XK_Insert => .insert,
        h.XK_F1 => .f1,
        h.XK_F2 => .f2,
        h.XK_F3 => .f3,
        h.XK_F4 => .f4,
        h.XK_F5 => .f5,
        h.XK_F6 => .f6,
        h.XK_F7 => .f7,
        h.XK_F8 => .f8,
        h.XK_F9 => .f9,
        h.XK_F10 => .f10,
        h.XK_F11 => .f11,
        h.XK_F12 => .f12,
        h.XK_F13 => .f13,
        h.XK_F14 => .f14,
        h.XK_F15 => .f15,
        h.XK_F16 => .f16,
        h.XK_F17 => .f17,
        h.XK_F18 => .f18,
        h.XK_F19 => .f19,
        h.XK_F20 => .f20,
        h.XK_F21 => .f21,
        h.XK_F22 => .f22,
        h.XK_F23 => .f23,
        h.XK_F24 => .f24,
        h.XK_Shift_L => .left_shift,
        h.XK_Shift_R => .right_shift,
        h.XK_Control_L => .left_control,
        h.XK_Control_R => .right_control,
        h.XK_Caps_Lock => .caps_lock,
        h.XK_Alt_L => .left_alt,
        h.XK_Alt_R => .right_alt,
        h.XK_Super_L => .left_gui,
        h.XK_Super_R => .right_gui,
        h.XK_Num_Lock => .num_lock,
        h.XK_Menu => .application,
        h.XK_KP_Enter => .kp_enter,
        h.XK_KP_Add => .kp_plus,
        h.XK_KP_Subtract => .kp_minus,
        h.XK_KP_Multiply => .kp_star,
        h.XK_KP_Divide => .kp_slash,
        h.XK_KP_Decimal => .kp_dot,
        h.XK_KP_0 => .kp_0,
        h.XK_KP_1 => .kp_1,
        h.XK_KP_2 => .kp_2,
        h.XK_KP_3 => .kp_3,
        h.XK_KP_4 => .kp_4,
        h.XK_KP_5 => .kp_5,
        h.XK_KP_6 => .kp_6,
        h.XK_KP_7 => .kp_7,
        h.XK_KP_8 => .kp_8,
        h.XK_KP_9 => .kp_9,
        h.XK_space => .space,
        h.XK_apostrophe => .apostrophe,
        h.XK_comma => .comma,
        h.XK_minus => .minus,
        h.XK_period => .dot,
        h.XK_slash => .slash,
        h.XK_0 => .@"0",
        h.XK_1 => .@"1",
        h.XK_2 => .@"2",
        h.XK_3 => .@"3",
        h.XK_4 => .@"4",
        h.XK_5 => .@"5",
        h.XK_6 => .@"6",
        h.XK_7 => .@"7",
        h.XK_8 => .@"8",
        h.XK_9 => .@"9",
        h.XK_semicolon => .semicolon,
        h.XK_equal => .equals,
        h.XK_bracketleft => .left_bracket,
        h.XK_backslash => .backslash,
        h.XK_bracketright => .right_bracket,
        h.XK_grave => .grave,
        h.XK_a => .a,
        h.XK_b => .b,
        h.XK_c => .c,
        h.XK_d => .d,
        h.XK_e => .e,
        h.XK_f => .f,
        h.XK_g => .g,
        h.XK_h => .h,
        h.XK_i => .i,
        h.XK_j => .j,
        h.XK_k => .k,
        h.XK_l => .l,
        h.XK_m => .m,
        h.XK_n => .n,
        h.XK_o => .o,
        h.XK_p => .p,
        h.XK_q => .q,
        h.XK_r => .r,
        h.XK_s => .s,
        h.XK_t => .t,
        h.XK_u => .u,
        h.XK_v => .v,
        h.XK_w => .w,
        h.XK_x => .x,
        h.XK_y => .y,
        h.XK_z => .z,
        else => null,
    };
}

fn convertKey(name: [4]u8) ?wio.Key {
    const kvs = [_]struct { *const [4]u8, wio.Key }{
        .{ "ESC\x00", .escape },
        .{ "AE01", .@"1" },
        .{ "AE02", .@"2" },
        .{ "AE03", .@"3" },
        .{ "AE04", .@"4" },
        .{ "AE05", .@"5" },
        .{ "AE06", .@"6" },
        .{ "AE07", .@"7" },
        .{ "AE08", .@"8" },
        .{ "AE09", .@"9" },
        .{ "AE10", .@"0" },
        .{ "AE11", .minus },
        .{ "AE12", .equals },
        .{ "BKSP", .backspace },
        .{ "TAB\x00", .tab },
        .{ "AD01", .q },
        .{ "AD02", .w },
        .{ "AD03", .e },
        .{ "AD04", .r },
        .{ "AD05", .t },
        .{ "AD06", .y },
        .{ "AD07", .u },
        .{ "AD08", .i },
        .{ "AD09", .o },
        .{ "AD10", .p },
        .{ "AD11", .left_bracket },
        .{ "AD12", .right_bracket },
        .{ "RTRN", .enter },
        .{ "LCTL", .left_control },
        .{ "AC01", .a },
        .{ "AC02", .s },
        .{ "AC03", .d },
        .{ "AC04", .f },
        .{ "AC05", .g },
        .{ "AC06", .h },
        .{ "AC07", .j },
        .{ "AC08", .k },
        .{ "AC09", .l },
        .{ "AC10", .semicolon },
        .{ "AC11", .apostrophe },
        .{ "TLDE", .grave },
        .{ "LFSH", .left_shift },
        .{ "BKSL", .backslash },
        .{ "AB01", .z },
        .{ "AB02", .x },
        .{ "AB03", .c },
        .{ "AB04", .v },
        .{ "AB05", .b },
        .{ "AB06", .n },
        .{ "AB07", .m },
        .{ "AB08", .comma },
        .{ "AB09", .dot },
        .{ "AB10", .slash },
        .{ "RTSH", .right_shift },
        .{ "KPMU", .kp_star },
        .{ "LALT", .left_alt },
        .{ "SPCE", .space },
        .{ "CAPS", .caps_lock },
        .{ "FK01", .f1 },
        .{ "FK02", .f2 },
        .{ "FK03", .f3 },
        .{ "FK04", .f4 },
        .{ "FK05", .f5 },
        .{ "FK06", .f6 },
        .{ "FK07", .f7 },
        .{ "FK08", .f8 },
        .{ "FK09", .f9 },
        .{ "FK10", .f10 },
        .{ "NMLK", .num_lock },
        .{ "SCLK", .scroll_lock },
        .{ "KP7\x00", .kp_7 },
        .{ "KP8\x00", .kp_8 },
        .{ "KP9\x00", .kp_9 },
        .{ "KPSU", .kp_minus },
        .{ "KP4\x00", .kp_4 },
        .{ "KP5\x00", .kp_5 },
        .{ "KP6\x00", .kp_6 },
        .{ "KPAD", .kp_plus },
        .{ "KP1\x00", .kp_1 },
        .{ "KP2\x00", .kp_2 },
        .{ "KP3\x00", .kp_3 },
        .{ "KP0\x00", .kp_0 },
        .{ "KPDL", .kp_dot },
        .{ "LSGT", .iso_backslash },
        .{ "FK11", .f11 },
        .{ "FK12", .f12 },
        .{ "AB11", .international1 },
        .{ "HENK", .international4 },
        .{ "HKTG", .international2 },
        .{ "MUHE", .international5 },
        .{ "KPEN", .kp_enter },
        .{ "RCTL", .right_control },
        .{ "KPDV", .kp_slash },
        .{ "PRSC", .print_screen },
        .{ "RALT", .right_alt },
        .{ "HOME", .home },
        .{ "UP\x00\x00", .up },
        .{ "PGUP", .page_up },
        .{ "LEFT", .left },
        .{ "RGHT", .right },
        .{ "END\x00", .end },
        .{ "DOWN", .down },
        .{ "PGDN", .page_down },
        .{ "INS\x00", .insert },
        .{ "DELE", .delete },
        .{ "KPEQ", .kp_equals },
        .{ "PAUS", .pause },
        .{ "KPPT", .kp_comma },
        .{ "HNGL", .lang1 },
        .{ "HJCV", .lang2 },
        .{ "AE13", .international3 },
        .{ "LWIN", .left_gui },
        .{ "RWIN", .right_gui },
        .{ "COMP", .application },
    };
    comptime var keys: [kvs.len]u32 = undefined;
    comptime var values: [kvs.len]wio.Key = undefined;
    comptime for (&keys, &values, kvs) |*key, *value, kv| {
        key.* = @bitCast(kv[0].*);
        value.* = kv[1];
    };
    for (keys, values) |key, value| if (key == @as(u32, @bitCast(name))) return value;
    return null;
}
