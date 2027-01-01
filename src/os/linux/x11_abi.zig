//! Hand-written Xlib, XRandR, XInput2, XFixes and Xcursor declarations for
//! the 64-bit Linux ABI. Only what the X11 backend uses. Layouts follow
//! Xlib.h, Xutil.h, XKBlib.h, XInput2.h and Xrandr.h; the tests at the end
//! pin the offsets that matter.
const std = @import("std");

pub const Display = opaque {};
pub const XID = c_ulong;
pub const Window = XID;
pub const Atom = c_ulong;
pub const Time = c_ulong;
pub const Cursor = XID;
pub const Pixmap = XID;
pub const Colormap = XID;
pub const KeySym = c_ulong;
pub const Bool = c_int;
pub const XIM = *opaque {};
pub const XIC = *opaque {};

pub const None: XID = 0;
pub const CurrentTime: Time = 0;
pub const AnyPropertyType: Atom = 0;

pub const XA = struct {
    pub const PRIMARY: Atom = 1;
    pub const ATOM: Atom = 4;
    pub const CARDINAL: Atom = 6;
    pub const INTEGER: Atom = 19;
    pub const STRING: Atom = 31;
    pub const WINDOW: Atom = 33;
    pub const WM_NAME: Atom = 39;
    pub const WM_NORMAL_HINTS: Atom = 40;
    pub const WM_SIZE_HINTS: Atom = 41;
    pub const WM_CLASS: Atom = 67;
    pub const WM_TRANSIENT_FOR: Atom = 68;
};

// Event types.
pub const KeyPress = 2;
pub const KeyRelease = 3;
pub const ButtonPress = 4;
pub const ButtonRelease = 5;
pub const MotionNotify = 6;
pub const EnterNotify = 7;
pub const LeaveNotify = 8;
pub const FocusIn = 9;
pub const FocusOut = 10;
pub const Expose = 12;
pub const UnmapNotify = 18;
pub const MapNotify = 19;
pub const ReparentNotify = 21;
pub const ConfigureNotify = 22;
pub const PropertyNotify = 28;
pub const SelectionClear = 29;
pub const SelectionRequest = 30;
pub const SelectionNotify = 31;
pub const ClientMessage = 33;
pub const MappingNotify = 34;
pub const GenericEvent = 35;

// Event masks.
pub const KeyPressMask: c_long = 1 << 0;
pub const KeyReleaseMask: c_long = 1 << 1;
pub const ButtonPressMask: c_long = 1 << 2;
pub const ButtonReleaseMask: c_long = 1 << 3;
pub const EnterWindowMask: c_long = 1 << 4;
pub const LeaveWindowMask: c_long = 1 << 5;
pub const PointerMotionMask: c_long = 1 << 6;
pub const ExposureMask: c_long = 1 << 15;
pub const StructureNotifyMask: c_long = 1 << 17;
pub const SubstructureNotifyMask: c_long = 1 << 19;
pub const SubstructureRedirectMask: c_long = 1 << 20;
pub const FocusChangeMask: c_long = 1 << 21;
pub const PropertyChangeMask: c_long = 1 << 22;

// Modifier state bits.
pub const ShiftMask: c_uint = 1 << 0;
pub const LockMask: c_uint = 1 << 1;
pub const ControlMask: c_uint = 1 << 2;
pub const Mod1Mask: c_uint = 1 << 3;
pub const Mod2Mask: c_uint = 1 << 4;
pub const Mod4Mask: c_uint = 1 << 6;
pub const Mod5Mask: c_uint = 1 << 7;

pub const NotifyGrab = 1;
pub const NotifyUngrab = 2;
pub const NotifyInferior = 2;
pub const NotifyPointer = 5;
pub const PropertyNewValue = 0;
pub const PropertyDelete = 1;
pub const PropModeReplace = 0;

pub const CWBackPixmap: c_ulong = 1 << 0;
pub const CWBorderPixel: c_ulong = 1 << 3;
pub const CWEventMask: c_ulong = 1 << 11;
pub const CWColormap: c_ulong = 1 << 13;

pub const Success = 0;
pub const GrabSuccess = 0;
pub const GrabModeAsync = 1;
pub const RevertToParent = 2;

const Header = extern struct {
    type: c_int,
    serial: c_ulong,
    send_event: Bool,
    display: ?*Display,
};

pub const AnyEvent = extern struct { h: Header, window: Window };

/// XKeyEvent, XButtonEvent and XMotionEvent share this layout; `detail` is
/// the keycode, the button, or `is_hint`.
pub const InputEvent = extern struct {
    h: Header,
    window: Window,
    root: Window,
    subwindow: Window,
    time: Time,
    x: c_int,
    y: c_int,
    x_root: c_int,
    y_root: c_int,
    state: c_uint,
    detail: c_uint,
    same_screen: Bool,
};

pub const CrossingEvent = extern struct {
    h: Header,
    window: Window,
    root: Window,
    subwindow: Window,
    time: Time,
    x: c_int,
    y: c_int,
    x_root: c_int,
    y_root: c_int,
    mode: c_int,
    detail: c_int,
    same_screen: Bool,
    focus: Bool,
    state: c_uint,
};

pub const FocusEvent = extern struct { h: Header, window: Window, mode: c_int, detail: c_int };
pub const ExposeEvent = extern struct { h: Header, window: Window, x: c_int, y: c_int, width: c_int, height: c_int, count: c_int };

pub const ConfigureEvent = extern struct {
    h: Header,
    event: Window,
    window: Window,
    x: c_int,
    y: c_int,
    width: c_int,
    height: c_int,
    border_width: c_int,
    above: Window,
    override_redirect: Bool,
};

pub const ReparentEvent = extern struct { h: Header, event: Window, window: Window, parent: Window, x: c_int, y: c_int, override_redirect: Bool };
pub const PropertyEvent = extern struct { h: Header, window: Window, atom: Atom, time: Time, state: c_int };
pub const SelectionClearEvent = extern struct { h: Header, window: Window, selection: Atom, time: Time };

pub const SelectionRequestEvent = extern struct {
    h: Header,
    owner: Window,
    requestor: Window,
    selection: Atom,
    target: Atom,
    property: Atom,
    time: Time,
};

pub const SelectionEvent = extern struct {
    h: Header,
    requestor: Window,
    selection: Atom,
    target: Atom,
    property: Atom,
    time: Time,
};

pub const ClientMessageEvent = extern struct {
    h: Header,
    window: Window,
    message_type: Atom,
    format: c_int,
    l: [5]c_long,
};

pub const GenericEventCookie = extern struct {
    h: Header,
    extension: c_int,
    evtype: c_int,
    cookie: c_uint,
    data: ?*anyopaque,
};

pub const XkbStateNotifyEvent = extern struct {
    h: Header,
    time: Time,
    xkb_type: c_int,
    device: c_int,
    changed: c_uint,
    group: c_int,
    base_group: c_int,
    latched_group: c_int,
    locked_group: c_int,
    mods: c_uint,
    base_mods: c_uint,
    latched_mods: c_uint,
    locked_mods: c_uint,
};

/// XEvent: 24 longs, viewed through the member for its `type`.
pub const XEvent = extern union {
    type: c_int,
    any: AnyEvent,
    input: InputEvent,
    crossing: CrossingEvent,
    focus: FocusEvent,
    expose: ExposeEvent,
    configure: ConfigureEvent,
    reparent: ReparentEvent,
    property: PropertyEvent,
    selection_clear: SelectionClearEvent,
    selection_request: SelectionRequestEvent,
    selection: SelectionEvent,
    client: ClientMessageEvent,
    cookie: GenericEventCookie,
    xkb_state: XkbStateNotifyEvent,
    pad: [24]c_long,
};

pub const ErrorEvent = extern struct {
    type: c_int,
    display: ?*Display,
    resourceid: XID,
    serial: c_ulong,
    error_code: u8,
    request_code: u8,
    minor_code: u8,
};

pub const SetWindowAttributes = extern struct {
    background_pixmap: Pixmap = None,
    background_pixel: c_ulong = 0,
    border_pixmap: Pixmap = None,
    border_pixel: c_ulong = 0,
    bit_gravity: c_int = 0,
    win_gravity: c_int = 1,
    backing_store: c_int = 0,
    backing_planes: c_ulong = ~@as(c_ulong, 0),
    backing_pixel: c_ulong = 0,
    save_under: Bool = 0,
    event_mask: c_long = 0,
    do_not_propagate_mask: c_long = 0,
    override_redirect: Bool = 0,
    colormap: Colormap = None,
    cursor: Cursor = None,
};

pub const VisualInfo = extern struct {
    visual: ?*anyopaque,
    visualid: c_ulong,
    screen: c_int,
    depth: c_int,
    class: c_int,
    red_mask: c_ulong,
    green_mask: c_ulong,
    blue_mask: c_ulong,
    colormap_size: c_int,
    bits_per_rgb: c_int,
};

pub const Color = extern struct { pixel: c_ulong = 0, red: u16 = 0, green: u16 = 0, blue: u16 = 0, flags: u8 = 0, pad: u8 = 0 };
pub const Point = extern struct { x: c_short, y: c_short };

// ---- XIM -----------------------------------------------------------------

pub const XIMStyles = extern struct { count: c_ushort, styles: [*]c_ulong };
pub const XIMCallback = extern struct { client_data: ?*anyopaque, callback: ?*const anyopaque };
pub const XIMText = extern struct {
    length: c_ushort,
    feedback: ?[*]c_ulong,
    encoding_is_wchar: Bool,
    string: ?*anyopaque,
};
pub const XIMPreeditDraw = extern struct { caret: c_int, chg_first: c_int, chg_length: c_int, text: ?*XIMText };
pub const XIMPreeditCaret = extern struct { position: c_int, direction: c_int, style: c_int };

pub const XIMPreeditCallbacks: c_ulong = 0x0002;
pub const XIMPreeditPosition: c_ulong = 0x0004;
pub const XIMPreeditNothing: c_ulong = 0x0008;
pub const XIMPreeditNone: c_ulong = 0x0010;
pub const XIMStatusNothing: c_ulong = 0x0400;
pub const XIMStatusNone: c_ulong = 0x0800;
pub const XIMReverse: c_ulong = 1;
pub const XIMHighlight: c_ulong = 4;

pub const XBufferOverflow = -1;
pub const XLookupChars = 2;
pub const XLookupBoth = 4;

// ---- XInput2 ---------------------------------------------------------------

pub const XIEventMask = extern struct { deviceid: c_int, mask_len: c_int, mask: [*]u8 };
pub const XIAnyClassInfo = extern struct { type: c_int, sourceid: c_int };
pub const XIValuatorClassInfo = extern struct {
    type: c_int,
    sourceid: c_int,
    number: c_int,
    label: Atom,
    min: f64,
    max: f64,
    value: f64,
    resolution: c_int,
    mode: c_int,
};
pub const XIScrollClassInfo = extern struct { type: c_int, sourceid: c_int, number: c_int, scroll_type: c_int, increment: f64, flags: c_int };
pub const XIDeviceInfo = extern struct {
    deviceid: c_int,
    name: [*:0]const u8,
    use: c_int,
    attachment: c_int,
    enabled: Bool,
    num_classes: c_int,
    classes: [*]*XIAnyClassInfo,
};
pub const XIValuatorState = extern struct { mask_len: c_int, mask: [*]const u8, values: [*]const f64 };
const XIButtonState = extern struct { mask_len: c_int, mask: ?[*]const u8 };
const XIModifierState = extern struct { base: c_int, latched: c_int, locked: c_int, effective: c_int };

const XIHeader = extern struct {
    type: c_int,
    serial: c_ulong,
    send_event: Bool,
    display: ?*Display,
    extension: c_int,
    evtype: c_int,
    time: Time,
    deviceid: c_int,
    sourceid: c_int,
};

pub const XIDeviceEvent = extern struct {
    h: XIHeader,
    detail: c_int,
    root: Window,
    event: Window,
    child: Window,
    root_x: f64,
    root_y: f64,
    event_x: f64,
    event_y: f64,
    flags: c_int,
    buttons: XIButtonState,
    valuators: XIValuatorState,
    mods: XIModifierState,
    group: XIModifierState,
};

pub const XIEnterEvent = extern struct {
    h: XIHeader,
    detail: c_int,
    root: Window,
    event: Window,
    child: Window,
    root_x: f64,
    root_y: f64,
    event_x: f64,
    event_y: f64,
    mode: c_int,
};

pub const XIRawEvent = extern struct {
    h: XIHeader,
    detail: c_int,
    flags: c_int,
    valuators: XIValuatorState,
    raw_values: [*]const f64,
};

pub const XI = struct {
    pub const AllDevices = 0;
    pub const AllMasterDevices = 1;
    pub const MasterPointer = 1;
    pub const SlavePointer = 3;
    pub const ValuatorClass = 2;
    pub const ScrollClass = 3;
    pub const ScrollTypeVertical = 1;
    pub const DeviceChanged = 1;
    pub const ButtonPress = 4;
    pub const ButtonRelease = 5;
    pub const Motion = 6;
    pub const Enter = 7;
    pub const Leave = 8;
    pub const HierarchyChanged = 11;
    pub const RawMotion = 17;
    pub const TouchBegin = 18;
    pub const TouchUpdate = 19;
    pub const TouchEnd = 20;
    pub const PointerEmulated: c_int = 1 << 16;
};

/// The value of valuator `number` in a packed XI2 valuator state.
pub fn valuator(state: XIValuatorState, number: usize) ?f64 {
    if (number >= @as(usize, @intCast(state.mask_len)) * 8) return null;
    if (state.mask[number / 8] & (@as(u8, 1) << @intCast(number % 8)) == 0) return null;
    var idx: usize = 0;
    for (0..number) |i| {
        if (state.mask[i / 8] & (@as(u8, 1) << @intCast(i % 8)) != 0) idx += 1;
    }
    return state.values[idx];
}

// ---- XRandR ----------------------------------------------------------------

pub const RRModeInfo = extern struct {
    id: XID,
    width: c_uint,
    height: c_uint,
    dot_clock: c_ulong,
    h_sync_start: c_uint,
    h_sync_end: c_uint,
    h_total: c_uint,
    h_skew: c_uint,
    v_sync_start: c_uint,
    v_sync_end: c_uint,
    v_total: c_uint,
    name: [*]const u8,
    name_length: c_uint,
    flags: c_ulong,
};

pub const RRScreenResources = extern struct {
    timestamp: Time,
    config_timestamp: Time,
    ncrtc: c_int,
    crtcs: [*]XID,
    noutput: c_int,
    outputs: [*]XID,
    nmode: c_int,
    modes: [*]RRModeInfo,
};

pub const RROutputInfo = extern struct {
    timestamp: Time,
    crtc: XID,
    name: [*]const u8,
    name_len: c_int,
    mm_width: c_ulong,
    mm_height: c_ulong,
    connection: c_ushort,
    subpixel_order: c_ushort,
    ncrtc: c_int,
    crtcs: [*]XID,
    nclone: c_int,
    clones: [*]XID,
    nmode: c_int,
    npreferred: c_int,
    modes: [*]XID,
};

pub const RRCrtcInfo = extern struct {
    timestamp: Time,
    x: c_int,
    y: c_int,
    width: c_uint,
    height: c_uint,
    mode: XID,
    rotation: c_ushort,
    noutput: c_int,
    outputs: [*]XID,
    rotations: c_ushort,
    npossible: c_int,
    possible: [*]XID,
};

pub const RRMonitorInfo = extern struct {
    name: Atom,
    primary: Bool,
    automatic: Bool,
    noutput: c_int,
    x: c_int,
    y: c_int,
    width: c_int,
    height: c_int,
    mwidth: c_int,
    mheight: c_int,
    outputs: [*]XID,
};

pub const RR = struct {
    pub const ScreenChangeNotify = 0;
    pub const Notify = 1;
    pub const ScreenChangeNotifyMask: c_int = 1;
    pub const CrtcChangeNotifyMask: c_int = 2;
    pub const OutputChangeNotifyMask: c_int = 4;
    pub const ResourceChangeNotifyMask: c_int = 64;
    pub const Rotate_90: c_ushort = 2;
    pub const Rotate_180: c_ushort = 4;
    pub const Rotate_270: c_ushort = 8;
    pub const Interlace: c_ulong = 0x10;
    pub const DoubleScan: c_ulong = 0x20;
};

// ---- function tables -------------------------------------------------------

const D = ?*Display;
pub const ErrorHandler = *const fn (D, *ErrorEvent) callconv(.c) c_int;
pub const IOErrorHandler = *const fn (D) callconv(.c) c_int;
pub const IOErrorExitHandler = *const fn (D, ?*anyopaque) callconv(.c) void;

pub const X11 = struct {
    XOpenDisplay: *const fn (?[*:0]const u8) callconv(.c) D,
    XCloseDisplay: *const fn (D) callconv(.c) c_int,
    XConnectionNumber: *const fn (D) callconv(.c) c_int,
    XDefaultScreen: *const fn (D) callconv(.c) c_int,
    XRootWindow: *const fn (D, c_int) callconv(.c) Window,
    XDisplayWidth: *const fn (D, c_int) callconv(.c) c_int,
    XDisplayHeight: *const fn (D, c_int) callconv(.c) c_int,
    XDisplayWidthMM: *const fn (D, c_int) callconv(.c) c_int,
    XDisplayHeightMM: *const fn (D, c_int) callconv(.c) c_int,
    XMaxRequestSize: *const fn (D) callconv(.c) c_long,
    XInternAtom: *const fn (D, [*:0]const u8, Bool) callconv(.c) Atom,
    XInternAtoms: *const fn (D, [*]const [*:0]const u8, c_int, Bool, [*]Atom) callconv(.c) c_int,
    XGetAtomName: *const fn (D, Atom) callconv(.c) ?[*:0]u8,
    XGetAtomNames: *const fn (D, [*]const Atom, c_int, [*]?[*:0]u8) callconv(.c) c_int,
    XRefreshKeyboardMapping: *const fn (*XEvent) callconv(.c) c_int,
    XFree: *const fn (?*anyopaque) callconv(.c) c_int,
    XFlush: *const fn (D) callconv(.c) c_int,
    XSync: *const fn (D, Bool) callconv(.c) c_int,
    XPending: *const fn (D) callconv(.c) c_int,
    XNextEvent: *const fn (D, *XEvent) callconv(.c) c_int,
    XFilterEvent: *const fn (*XEvent, Window) callconv(.c) Bool,
    XSendEvent: *const fn (D, Window, Bool, c_long, *XEvent) callconv(.c) c_int,
    XSetErrorHandler: *const fn (?ErrorHandler) callconv(.c) ?ErrorHandler,
    XSetIOErrorHandler: *const fn (?IOErrorHandler) callconv(.c) ?IOErrorHandler,
    /// From libX11 1.7 on. Without it Xlib ends the program.
    XSetIOErrorExitHandler: ?*const fn (D, IOErrorExitHandler, ?*anyopaque) callconv(.c) void,
    XQueryExtension: *const fn (D, [*:0]const u8, *c_int, *c_int, *c_int) callconv(.c) Bool,
    XGetEventData: *const fn (D, *GenericEventCookie) callconv(.c) Bool,
    XFreeEventData: *const fn (D, *GenericEventCookie) callconv(.c) void,
    XCreateWindow: *const fn (D, Window, c_int, c_int, c_uint, c_uint, c_uint, c_int, c_uint, ?*anyopaque, c_ulong, *SetWindowAttributes) callconv(.c) Window,
    XDestroyWindow: *const fn (D, Window) callconv(.c) c_int,
    XMapWindow: *const fn (D, Window) callconv(.c) c_int,
    XMapRaised: *const fn (D, Window) callconv(.c) c_int,
    XUnmapWindow: *const fn (D, Window) callconv(.c) c_int,
    XWithdrawWindow: *const fn (D, Window, c_int) callconv(.c) c_int,
    XIconifyWindow: *const fn (D, Window, c_int) callconv(.c) c_int,
    XMoveWindow: *const fn (D, Window, c_int, c_int) callconv(.c) c_int,
    XResizeWindow: *const fn (D, Window, c_uint, c_uint) callconv(.c) c_int,
    XMoveResizeWindow: *const fn (D, Window, c_int, c_int, c_uint, c_uint) callconv(.c) c_int,
    XRaiseWindow: *const fn (D, Window) callconv(.c) c_int,
    XSetInputFocus: *const fn (D, Window, c_int, Time) callconv(.c) c_int,
    XSelectInput: *const fn (D, Window, c_long) callconv(.c) c_int,
    XChangeProperty: *const fn (D, Window, Atom, Atom, c_int, c_int, ?[*]const u8, c_int) callconv(.c) c_int,
    XDeleteProperty: *const fn (D, Window, Atom) callconv(.c) c_int,
    XGetWindowProperty: *const fn (D, Window, Atom, c_long, c_long, Bool, Atom, *Atom, *c_int, *c_ulong, *c_ulong, *?[*]u8) callconv(.c) c_int,
    XTranslateCoordinates: *const fn (D, Window, Window, c_int, c_int, *c_int, *c_int, *Window) callconv(.c) Bool,
    XQueryPointer: *const fn (D, Window, *Window, *Window, *c_int, *c_int, *c_int, *c_int, *c_uint) callconv(.c) Bool,
    XWarpPointer: *const fn (D, Window, Window, c_int, c_int, c_uint, c_uint, c_int, c_int) callconv(.c) c_int,
    XGrabPointer: *const fn (D, Window, Bool, c_uint, c_int, c_int, Window, Cursor, Time) callconv(.c) c_int,
    XChangeActivePointerGrab: *const fn (D, c_uint, Cursor, Time) callconv(.c) c_int,
    XUngrabPointer: *const fn (D, Time) callconv(.c) c_int,
    XDefineCursor: *const fn (D, Window, Cursor) callconv(.c) c_int,
    XFreeCursor: *const fn (D, Cursor) callconv(.c) c_int,
    XCreateFontCursor: *const fn (D, c_uint) callconv(.c) Cursor,
    XCreatePixmap: *const fn (D, Window, c_uint, c_uint, c_uint) callconv(.c) Pixmap,
    XFreePixmap: *const fn (D, Pixmap) callconv(.c) c_int,
    XCreatePixmapCursor: *const fn (D, Pixmap, Pixmap, *Color, *Color, c_uint, c_uint) callconv(.c) Cursor,
    XMatchVisualInfo: *const fn (D, c_int, c_int, c_int, *VisualInfo) callconv(.c) c_int,
    XCreateColormap: *const fn (D, Window, ?*anyopaque, c_int) callconv(.c) Colormap,
    XFreeColormap: *const fn (D, Colormap) callconv(.c) c_int,
    XSetSelectionOwner: *const fn (D, Atom, Window, Time) callconv(.c) c_int,
    XGetSelectionOwner: *const fn (D, Atom) callconv(.c) Window,
    XConvertSelection: *const fn (D, Atom, Atom, Atom, Window, Time) callconv(.c) c_int,
    XkbQueryExtension: *const fn (D, ?*c_int, *c_int, ?*c_int, *c_int, *c_int) callconv(.c) Bool,
    XkbSelectEvents: *const fn (D, c_uint, c_ulong, c_ulong) callconv(.c) Bool,
    XkbSetDetectableAutoRepeat: *const fn (D, Bool, ?*Bool) callconv(.c) Bool,
    XkbKeycodeToKeysym: *const fn (D, u8, c_int, c_int) callconv(.c) KeySym,
    XLookupString: *const fn (*InputEvent, ?[*]u8, c_int, ?*KeySym, ?*anyopaque) callconv(.c) c_int,
    Xutf8LookupString: *const fn (XIC, *InputEvent, [*]u8, c_int, ?*KeySym, *c_int) callconv(.c) c_int,
    XSetLocaleModifiers: *const fn ([*:0]const u8) callconv(.c) ?[*:0]u8,
    XOpenIM: *const fn (D, ?*anyopaque, ?[*:0]u8, ?[*:0]u8) callconv(.c) ?XIM,
    XCloseIM: *const fn (XIM) callconv(.c) c_int,
    XGetIMValues: *const fn (XIM, ...) callconv(.c) ?[*:0]u8,
    XCreateIC: *const fn (XIM, ...) callconv(.c) ?XIC,
    XDestroyIC: *const fn (XIC) callconv(.c) void,
    XSetICValues: *const fn (XIC, ...) callconv(.c) ?[*:0]u8,
    XGetICValues: *const fn (XIC, ...) callconv(.c) ?[*:0]u8,
    XSetICFocus: *const fn (XIC) callconv(.c) void,
    XUnsetICFocus: *const fn (XIC) callconv(.c) void,
    XVaCreateNestedList: *const fn (c_int, ...) callconv(.c) ?*anyopaque,
};

pub const Xrandr = struct {
    XRRQueryExtension: *const fn (D, *c_int, *c_int) callconv(.c) Bool,
    XRRQueryVersion: *const fn (D, *c_int, *c_int) callconv(.c) c_int,
    XRRSelectInput: *const fn (D, Window, c_int) callconv(.c) void,
    XRRUpdateConfiguration: *const fn (*XEvent) callconv(.c) c_int,
    XRRGetScreenResources: *const fn (D, Window) callconv(.c) ?*RRScreenResources,
    XRRGetScreenResourcesCurrent: *const fn (D, Window) callconv(.c) ?*RRScreenResources,
    XRRFreeScreenResources: *const fn (*RRScreenResources) callconv(.c) void,
    XRRGetOutputInfo: *const fn (D, *RRScreenResources, XID) callconv(.c) ?*RROutputInfo,
    XRRFreeOutputInfo: *const fn (*RROutputInfo) callconv(.c) void,
    XRRGetCrtcInfo: *const fn (D, *RRScreenResources, XID) callconv(.c) ?*RRCrtcInfo,
    XRRFreeCrtcInfo: *const fn (*RRCrtcInfo) callconv(.c) void,
    XRRGetOutputPrimary: *const fn (D, Window) callconv(.c) XID,
    XRRGetMonitors: ?*const fn (D, Window, Bool, *c_int) callconv(.c) ?[*]RRMonitorInfo,
    XRRFreeMonitors: ?*const fn ([*]RRMonitorInfo) callconv(.c) void,
};

pub const Xi = struct {
    XIQueryVersion: *const fn (D, *c_int, *c_int) callconv(.c) c_int,
    XISelectEvents: *const fn (D, Window, [*]XIEventMask, c_int) callconv(.c) c_int,
    XIQueryDevice: *const fn (D, c_int, *c_int) callconv(.c) ?[*]XIDeviceInfo,
    XIFreeDeviceInfo: *const fn ([*]XIDeviceInfo) callconv(.c) void,
    XIUngrabDevice: *const fn (D, c_int, Time) callconv(.c) c_int,
};

pub const Xfixes = struct {
    XFixesQueryExtension: *const fn (D, *c_int, *c_int) callconv(.c) Bool,
    XFixesSelectSelectionInput: *const fn (D, Window, Atom, c_ulong) callconv(.c) void,
};
pub const XRectangle = extern struct { x: c_short, y: c_short, width: c_ushort, height: c_ushort };
/// libXext, for windows that are not rectangles.
pub const Xshape = struct {
    XShapeQueryExtension: *const fn (D, *c_int, *c_int) callconv(.c) Bool,
    XShapeCombineRectangles: *const fn (D, Window, kind: c_int, x: c_int, y: c_int, [*]XRectangle, c_int, op: c_int, ordering: c_int) callconv(.c) void,
    XShapeCombineMask: *const fn (D, Window, kind: c_int, x: c_int, y: c_int, Pixmap, op: c_int) callconv(.c) void,

    pub const Bounding = 0;
    pub const Set = 0;
    pub const YXBanded = 3;
};
/// libXss, the MIT-SCREEN-SAVER extension.
pub const Xss = struct {
    XScreenSaverQueryExtension: *const fn (D, *c_int, *c_int) callconv(.c) Bool,
    XScreenSaverSuspend: *const fn (D, Bool) callconv(.c) void,
};
pub const XFixesSetSelectionOwnerNotifyMask: c_ulong = 1;
pub const XFixesSelectionWindowDestroyNotifyMask: c_ulong = 2;
pub const XFixesSelectionClientCloseNotifyMask: c_ulong = 4;
pub const XFixesSelectionNotify = 0;
/// XFixesSelectionNotifyEvent: header, window, subtype, owner, selection.
pub const XFixesSelectionEvent = extern struct { h: Header, window: Window, subtype: c_int, owner: Window, selection: Atom };

pub const Xcursor = struct {
    XcursorLibraryLoadCursor: *const fn (D, [*:0]const u8) callconv(.c) Cursor,
    XcursorImageCreate: *const fn (c_int, c_int) callconv(.c) ?*XcursorImage,
    XcursorImageDestroy: *const fn (*XcursorImage) callconv(.c) void,
    XcursorImageLoadCursor: *const fn (D, *const XcursorImage) callconv(.c) Cursor,
};

/// Premultiplied ARGB pixels, owned by the image.
pub const XcursorImage = extern struct {
    version: u32,
    size: u32,
    width: u32,
    height: u32,
    xhot: u32,
    yhot: u32,
    delay: u32,
    pixels: [*]u32,
};

test "Xlib layouts match the 64-bit ABI" {
    const t = std.testing;
    try t.expectEqual(192, @sizeOf(XEvent));
    try t.expectEqual(96, @sizeOf(InputEvent));
    try t.expectEqual(80, @offsetOf(InputEvent, "state"));
    try t.expectEqual(84, @offsetOf(InputEvent, "detail"));
    try t.expectEqual(96, @offsetOf(CrossingEvent, "state"));
    try t.expectEqual(40, @offsetOf(FocusEvent, "mode"));
    try t.expectEqual(56, @offsetOf(ExposeEvent, "count"));
    try t.expectEqual(72, @offsetOf(ConfigureEvent, "above"));
    try t.expectEqual(56, @offsetOf(ReparentEvent, "x"));
    try t.expectEqual(56, @offsetOf(PropertyEvent, "state"));
    try t.expectEqual(72, @offsetOf(SelectionRequestEvent, "time"));
    try t.expectEqual(64, @offsetOf(SelectionEvent, "time"));
    try t.expectEqual(56, @offsetOf(ClientMessageEvent, "l"));
    try t.expectEqual(48, @offsetOf(GenericEventCookie, "data"));
    try t.expectEqual(33, @offsetOf(ErrorEvent, "request_code"));
    try t.expectEqual(112, @sizeOf(SetWindowAttributes));
    try t.expectEqual(96, @offsetOf(SetWindowAttributes, "colormap"));
    try t.expectEqual(64, @sizeOf(VisualInfo));
    try t.expectEqual(16, @sizeOf(Color));
    try t.expectEqual(24, @offsetOf(XIMText, "string"));
    try t.expectEqual(16, @offsetOf(XIMPreeditDraw, "text"));
    try t.expectEqual(68, @offsetOf(XkbStateNotifyEvent, "mods"));
    try t.expectEqual(80, @offsetOf(XkbStateNotifyEvent, "locked_mods"));
}

test "XInput2 and XRandR layouts match the 64-bit ABI" {
    const t = std.testing;
    try t.expectEqual(200, @sizeOf(XIDeviceEvent));
    try t.expectEqual(88, @offsetOf(XIDeviceEvent, "root_x"));
    try t.expectEqual(120, @offsetOf(XIDeviceEvent, "flags"));
    try t.expectEqual(144, @offsetOf(XIDeviceEvent, "valuators"));
    try t.expectEqual(120, @offsetOf(XIEnterEvent, "mode"));
    try t.expectEqual(64, @offsetOf(XIRawEvent, "valuators"));
    try t.expectEqual(88, @offsetOf(XIRawEvent, "raw_values"));
    try t.expectEqual(40, @sizeOf(XIDeviceInfo));
    try t.expectEqual(16, @offsetOf(XIValuatorClassInfo, "label"));
    try t.expectEqual(16, @offsetOf(XIScrollClassInfo, "increment"));
    try t.expectEqual(80, @sizeOf(RRModeInfo));
    try t.expectEqual(64, @sizeOf(RRScreenResources));
    try t.expectEqual(96, @sizeOf(RROutputInfo));
    try t.expectEqual(48, @offsetOf(RROutputInfo, "connection"));
    try t.expectEqual(64, @sizeOf(RRCrtcInfo));
    try t.expectEqual(56, @sizeOf(RRMonitorInfo));
    try t.expectEqual(48, @offsetOf(XFixesSelectionEvent, "owner"));
}

test "packed valuator lookup" {
    const mask = [_]u8{0b0000_1010};
    const values = [_]f64{ 1.5, 7 };
    const s: XIValuatorState = .{ .mask_len = 1, .mask = &mask, .values = &values };
    try std.testing.expectEqual(@as(?f64, 1.5), valuator(s, 1));
    try std.testing.expectEqual(@as(?f64, 7), valuator(s, 3));
    try std.testing.expectEqual(@as(?f64, null), valuator(s, 0));
    try std.testing.expectEqual(@as(?f64, null), valuator(s, 9));
}
