//! Shared vocabulary of `zer0.os`: windows, events, displays, clipboard and
//! system state. Every backend speaks these types and nothing else, and the
//! units are the library's own: logical points as `f32`, device pixels as
//! `u32`, monotonic nanoseconds for time.
const std = @import("std");
const image = @import("image.zig");
const keys = @import("../core/keys.zig");

pub const Image = image.Image;
pub const CursorImage = image.CursorImage;

pub const Key = keys.Key;
pub const Modifiers = keys.Modifiers;

/// Stable per-process window identity. `none` marks events that belong to no
/// window (display changes, theme changes, wakes).
pub const WindowId = enum(u32) {
    none = 0,
    _,
};

pub const DisplayId = enum(u32) {
    none = 0,
    _,
};

pub const Backend = enum { wayland, x11, headless };

pub const LogicalSize = struct {
    width: f32,
    height: f32,

    pub fn eql(a: LogicalSize, b: LogicalSize) bool {
        return a.width == b.width and a.height == b.height;
    }
};

pub const PixelSize = struct {
    width: u32,
    height: u32,

    pub fn eql(a: PixelSize, b: PixelSize) bool {
        return a.width == b.width and a.height == b.height;
    }
};

pub const LogicalPoint = struct { x: f32 = 0, y: f32 = 0 };

/// Logical rectangle. Display bounds use the desktop's global logical space.
pub const LogicalRect = struct {
    x: f32 = 0,
    y: f32 = 0,
    width: f32 = 0,
    height: f32 = 0,

    pub fn contains(r: LogicalRect, x: f32, y: f32) bool {
        return x >= r.x and y >= r.y and x < r.x + r.width and y < r.y + r.height;
    }
};

pub const WindowMode = enum(u8) { normal, maximized, fullscreen, minimized };

/// Who draws the window frame.
/// - `system`: not the application. The window manager or compositor draws
///   the frame when it will; on Wayland compositors that decline server-side
///   decorations (GNOME's mutter, weston) zer0.os draws its own instead: a
///   title bar with the title and close, maximize/restore and minimize
///   buttons, a 1-point border, and invisible resize margins. Either way the
///   window's logical size is the content inside the frame and
///   `Window.clientDecorated()` is false.
/// - `none`: no frame; the application draws its chrome and calls
///   `startMove`, `startResize` and `showWindowMenu`.
///   `Window.clientDecorated()` is true.
pub const Decorations = enum(u8) { system, none };

pub const ResizeEdge = enum(u8) { top, bottom, left, right, top_left, top_right, bottom_left, bottom_right };

pub const Cursor = enum(u8) {
    default,
    pointer,
    text,
    vertical_text,
    crosshair,
    move,
    grab,
    grabbing,
    not_allowed,
    wait,
    progress,
    help,
    context_menu,
    cell,
    copy,
    alias,
    no_drop,
    zoom_in,
    zoom_out,
    all_scroll,
    ew_resize,
    ns_resize,
    nesw_resize,
    nwse_resize,
    col_resize,
    row_resize,
    n_resize,
    s_resize,
    e_resize,
    w_resize,
    ne_resize,
    nw_resize,
    se_resize,
    sw_resize,

    /// The freedesktop cursor-theme name, which X11 cursor themes and the
    /// Wayland cursor-shape protocol both use.
    pub fn themeName(c: Cursor) [:0]const u8 {
        return switch (c) {
            .default => "default",
            .pointer => "pointer",
            .text => "text",
            .vertical_text => "vertical-text",
            .crosshair => "crosshair",
            .move => "move",
            .grab => "grab",
            .grabbing => "grabbing",
            .not_allowed => "not-allowed",
            .wait => "wait",
            .progress => "progress",
            .help => "help",
            .context_menu => "context-menu",
            .cell => "cell",
            .copy => "copy",
            .alias => "alias",
            .no_drop => "no-drop",
            .zoom_in => "zoom-in",
            .zoom_out => "zoom-out",
            .all_scroll => "all-scroll",
            .ew_resize => "ew-resize",
            .ns_resize => "ns-resize",
            .nesw_resize => "nesw-resize",
            .nwse_resize => "nwse-resize",
            .col_resize => "col-resize",
            .row_resize => "row-resize",
            .n_resize => "n-resize",
            .s_resize => "s-resize",
            .e_resize => "e-resize",
            .w_resize => "w-resize",
            .ne_resize => "ne-resize",
            .nw_resize => "nw-resize",
            .se_resize => "se-resize",
            .sw_resize => "sw-resize",
        };
    }

    /// Older X cursor-font names, tried when a theme lacks the CSS name.
    pub fn legacyName(c: Cursor) ?[:0]const u8 {
        return switch (c) {
            .default => "left_ptr",
            .pointer => "hand2",
            .text => "xterm",
            .crosshair => "crosshair",
            .move, .all_scroll => "fleur",
            .grab => "hand1",
            .grabbing => "fleur",
            .not_allowed, .no_drop => "crossed_circle",
            .wait => "watch",
            .progress => "left_ptr_watch",
            .help => "question_arrow",
            .ew_resize, .col_resize => "sb_h_double_arrow",
            .ns_resize, .row_resize => "sb_v_double_arrow",
            .n_resize => "top_side",
            .s_resize => "bottom_side",
            .e_resize => "right_side",
            .w_resize => "left_side",
            .ne_resize => "top_right_corner",
            .nw_resize => "top_left_corner",
            .se_resize => "bottom_right_corner",
            .sw_resize => "bottom_left_corner",
            else => null,
        };
    }
};

pub const PointerLock = enum(u8) {
    /// Normal pointer.
    none,
    /// Pointer stays inside the window.
    confined,
    /// Pointer is hidden and fixed; motion arrives as `relative_motion`.
    locked,
};

pub const MouseButton = enum(u8) { left, right, middle, back, forward, other };

pub const ScrollSource = enum(u8) {
    /// Notched wheel: `steps` carries notches (1.0 = one notch).
    wheel,
    /// Touchpad or touchscreen: smooth pixel deltas, followed by a `stop`.
    finger,
    /// Continuous devices such as a trackpoint.
    continuous,
    /// Tilted wheel.
    wheel_tilt,
    unknown,
};

pub const ScrollPhase = enum(u8) { update, stop };

pub const TouchPhase = enum(u8) { down, move, up, cancel };

pub const GesturePhase = enum(u8) { begin, update, end, cancel };

pub const TextPurpose = enum(u8) { normal, password, email, url, number, phone, terminal, multiline };

/// What the focused text field tells the input method. Rectangles are in the
/// window's logical coordinates.
pub const TextInputState = struct {
    /// The whole field.
    area: LogicalRect = .{},
    /// The caret; candidate windows open just below it.
    caret: LogicalRect = .{},
    purpose: TextPurpose = .normal,
    /// Up to 4 KiB of text around the caret, and the caret and anchor as byte
    /// offsets into it, for input methods that edit surrounding text.
    surrounding: []const u8 = "",
    cursor: u32 = 0,
    anchor: u32 = 0,
};

pub const PenTool = enum(u8) { pen, eraser, brush, pencil, airbrush, mouse, lens, finger };

pub const PenPhase = enum(u8) { proximity_in, proximity_out, down, up, motion, button_down, button_up };

pub const PenEvent = struct {
    pen: u32,
    phase: PenPhase,
    tool: PenTool = .pen,
    x: f32 = 0,
    y: f32 = 0,
    /// 0..1.
    pressure: f32 = 0,
    /// 0..1, where 0 is touching.
    distance: f32 = 0,
    /// Degrees from vertical.
    tilt_x: f32 = 0,
    tilt_y: f32 = 0,
    /// Degrees.
    rotation: f32 = 0,
    /// -1..1.
    slider: f32 = 0,
    button: u8 = 0,
};

pub const ClipboardTarget = enum(u8) {
    /// Ctrl+C / Ctrl+V.
    clipboard,
    /// Select-to-copy, middle-click to paste.
    primary,
};

pub const ClipboardItem = struct {
    mime: []const u8,
    /// Null leaves the bytes to the `DataProvider` given with the items.
    bytes: ?[]const u8 = null,
};

/// Makes clipboard or drag data when another client asks for it, for data
/// that is large or comes in many formats.
pub const DataProvider = struct {
    context: ?*anyopaque = null,
    /// Called at most once per item, from `Platform.pump`. Returns bytes
    /// allocated with `gpa`, which zer0.os frees, or null when there are none.
    provide: *const fn (context: ?*anyopaque, gpa: std.mem.Allocator, mime: []const u8) ?[]const u8,
    /// Called exactly once, when nothing will be asked for any more: another
    /// client took the selection, the drag is over, or the call failed.
    release: ?*const fn (context: ?*anyopaque) void = null,
};

pub const DragAction = enum(u8) { none, copy, move, link };

/// What the receiver of a drag may do with the data.
pub const DragActions = packed struct(u8) {
    copy: bool = true,
    move: bool = false,
    link: bool = false,
    _: u5 = 0,

    pub fn first(self: DragActions) DragAction {
        return if (self.copy) .copy else if (self.move) .move else if (self.link) .link else .none;
    }
};

/// A drag from a window to any other, see `Window.startDrag`.
pub const DragOptions = struct {
    /// The data, one item per MIME type. `os.uriList` makes the
    /// `uri_list_mime` bytes for files.
    items: []const ClipboardItem,
    provider: ?DataProvider = null,
    actions: DragActions = .{},
    /// Shown at the pointer; the hot spot is the pointer's place in it.
    image: ?CursorImage = null,
};

pub const text_mime = "text/plain;charset=utf-8";
pub const uri_list_mime = "text/uri-list";

/// Result of `Platform.readClipboard`. Bytes live until the next `pump`.
pub const ClipboardData = struct {
    request: u32,
    target: ClipboardTarget,
    mime: []const u8,
    /// Null when the owner refused, vanished or timed out.
    bytes: ?[]const u8,
};

pub const DropPhase = enum(u8) { enter, motion, leave, drop };

/// One OS drag-and-drop step. On `drop`, `paths` holds local files and `text`
/// any plain text offered. Slices live until the next `pump`.
pub const DropEvent = struct {
    phase: DropPhase,
    x: f32 = 0,
    y: f32 = 0,
    /// On `enter`: every type the drag offers.
    mimes: []const []const u8 = &.{},
    paths: []const []const u8 = &.{},
    text: ?[]const u8 = null,
    /// On `drop`: the type that was read and its bytes as they came, null
    /// when the source failed to deliver.
    mime: []const u8 = "",
    bytes: ?[]const u8 = null,
    /// On `drop`: what the source was told happened to the data.
    action: DragAction = .none,
};

pub const Theme = enum(u8) { unknown, light, dark };

/// How the user asked the desktop to look and move.
pub const Appearance = struct {
    theme: Theme = .unknown,
    /// Accent colour as sRGB components in 0..1, when the desktop has one.
    accent: ?[3]f32 = null,
    high_contrast: bool = false,
    /// Fewer animations.
    reduce_motion: bool = false,
    /// Solid surfaces instead of see-through ones. No portal setting says
    /// this yet, so it follows `high_contrast`; an app can ask for it too.
    reduce_transparency: bool = false,
    /// How much larger to draw text, apart from icons: GNOME's text scaling
    /// factor, 1 when the desktop does not say.
    text_scale: f32 = 1,

    pub fn eql(a: Appearance, b: Appearance) bool {
        return std.meta.eql(a, b);
    }
};

pub const PowerState = enum(u8) { unknown, on_ac, on_battery, charging, charged, no_battery };

pub const PowerInfo = struct {
    state: PowerState = .unknown,
    /// 0..100, or null when unknown.
    percent: ?u8 = null,
    /// Seconds left on battery, or null when unknown.
    seconds_left: ?u32 = null,
};

pub const DisplayOrientation = enum(u8) { landscape, portrait, landscape_flipped, portrait_flipped, unknown };

pub const DisplayMode = struct {
    width: u32,
    height: u32,
    /// Refresh rate in millihertz (59940 = 59.94 Hz).
    refresh_mhz: u32,
    current: bool = false,
    preferred: bool = false,
};

pub const Display = struct {
    id: DisplayId,
    /// Connector name such as "DP-1".
    name: []const u8 = "",
    /// Human description such as "Dell U2720Q".
    description: []const u8 = "",
    /// Position and size in the desktop's logical space.
    bounds: LogicalRect = .{},
    /// Bounds minus panels and docks, when the system reports them.
    work_area: LogicalRect = .{},
    /// Native resolution of the current mode.
    pixels: PixelSize = .{ .width = 0, .height = 0 },
    /// Device pixels per logical point.
    scale: f32 = 1,
    refresh_mhz: u32 = 0,
    physical_mm: [2]u32 = .{ 0, 0 },
    orientation: DisplayOrientation = .landscape,
    primary: bool = false,
    modes: []const DisplayMode = &.{},

    pub fn refreshHz(d: Display) f32 {
        return @as(f32, @floatFromInt(d.refresh_mhz)) / 1000.0;
    }
};

// ---- desktop services ------------------------------------------------------

/// What a backend's own idle inhibitor achieves, see BACKENDS.md.
pub const IdleInhibit = enum(u8) {
    /// None: idle has to go to the session bus.
    unavailable,
    /// Something, but the session may still go idle on its own (X11's
    /// screen saver suspension): the bus is asked as well.
    partial,
    /// The compositor keeps the session awake while the window shows.
    full,
};

/// How a request to the desktop (a file dialog, opening a file) ended.
pub const ServiceStatus = enum(u8) {
    /// The user confirmed, or the desktop did what was asked.
    accepted,
    /// The user dismissed the dialog, or the application cancelled it.
    cancelled,
    /// No service could do it: no session bus, no portal, an error reply, or
    /// the bus went away while the request was open.
    failed,
};

pub const FileDialogKind = enum(u8) { open, save, folder };

/// One entry of a file dialog's type list. A file matches when it matches
/// any glob or MIME type.
pub const FileFilter = struct {
    /// What the user sees, such as "Images".
    name: []const u8,
    /// Shell globs such as `*.png`; matched case-sensitively by most dialogs.
    globs: []const []const u8 = &.{},
    /// MIME types such as `image/png`, or `image/*`.
    mimes: []const []const u8 = &.{},
};

pub const FileChoiceOption = struct { id: []const u8, label: []const u8 };

/// An extra control in a file dialog: a drop-down list when `options` is
/// not empty, otherwise a check box whose values are "true" and "false".
pub const FileChoice = struct {
    id: []const u8,
    label: []const u8,
    options: []const FileChoiceOption = &.{},
    /// The option id selected at first, or "true"/"false" for a check box.
    initial: []const u8 = "",
};

/// See `Platform.showFileDialog`.
pub const FileDialogOptions = struct {
    /// Open files, choose a folder, or ask where to save.
    kind: FileDialogKind = .open,
    /// The window the dialog belongs to; it stays above it and, when
    /// `modal`, blocks it.
    parent: WindowId = .none,
    /// What the dialog is called.
    title: []const u8 = "",
    /// Text of the confirm button; null leaves the dialog's own ("Open").
    accept_label: ?[]const u8 = null,
    /// Let the user pick more than one file (open and folder).
    multiple: bool = false,
    /// Nothing else in the parent window can be used meanwhile.
    modal: bool = true,
    /// Kinds of files the user can choose between.
    filters: []const FileFilter = &.{},
    /// Index into `filters` selected at first.
    current_filter: ?usize = null,
    /// The folder the dialog starts in, an absolute path.
    folder: ?[]const u8 = null,
    /// Save: the suggested file name.
    file_name: ?[]const u8 = null,
    /// Save: an existing file to save over, an absolute path. Dialogs start
    /// in its folder with its name.
    file: ?[]const u8 = null,
    /// More questions in the dialog, such as the encoding.
    choices: []const FileChoice = &.{},
};

/// The answer to one choice of a file dialog.
pub const FileChoiceValue = struct { id: []const u8, value: []const u8 };

/// Delivered as `Event.Data.file_dialog`. Slices live until the next `pump`.
pub const FileDialogResult = struct {
    request: u32,
    status: ServiceStatus,
    /// The chosen local files, decoded from `uris`.
    paths: []const []const u8 = &.{},
    /// The chosen files as the dialog gave them, `file:` URIs as a rule.
    uris: []const []const u8 = &.{},
    /// Index of the filter selected when the dialog closed, if known.
    filter: ?usize = null,
    choices: []const FileChoiceValue = &.{},
};

pub const OpenHow = enum(u8) {
    /// Open with the user's default application.
    open,
    /// Show the containing folder with the item selected.
    show_in_folder,
};

/// Delivered as `Event.Data.open_result` for `openUri` and `openPath`.
pub const OpenResult = struct {
    request: u32,
    status: ServiceStatus,
};

pub const NotificationUrgency = enum(u8) { low, normal, critical };

pub const NotificationButton = struct {
    /// Sent back in `NotificationEvent.action`.
    id: []const u8,
    label: []const u8,
};

/// See `Platform.notify`.
pub const Notification = struct {
    title: []const u8,
    /// Plain text; it is escaped for servers that read markup.
    body: []const u8 = "",
    /// An icon name from the icon theme, or an absolute path to an image.
    icon: ?[]const u8 = null,
    urgency: NotificationUrgency = .normal,
    buttons: []const NotificationButton = &.{},
    /// Clicking the notification itself is reported as action "default".
    default_action: bool = true,
    /// A freedesktop category such as "im.received" or "transfer.complete".
    category: ?[]const u8 = null,
    /// Milliseconds on screen; null leaves it to the server.
    timeout_ms: ?u32 = null,
};

pub const NotificationEventKind = enum(u8) {
    /// The user clicked the notification or one of its buttons.
    activated,
    /// It went away: expired, dismissed, or closed by `closeNotification`.
    closed,
    /// No notification service took it.
    failed,
};

pub const NotificationCloseReason = enum(u8) { unknown, expired, dismissed, closed_by_app };

/// Delivered as `Event.Data.notification`. Slices live until the next `pump`.
pub const NotificationEvent = struct {
    /// What `Platform.notify` returned.
    id: u32,
    kind: NotificationEventKind,
    /// On `activated`: the button id, or "default" for the notification.
    action: []const u8 = "",
    /// On `activated`, when the server sent one: pass it to
    /// `Window.activateWith` to raise the window the user meant.
    activation_token: ?[]const u8 = null,
    /// On `closed`.
    reason: NotificationCloseReason = .unknown,
};

/// What `Window.setInhibit` keeps the session from doing while the window
/// lives. `sleep` is the portal's "suspend" (a Zig keyword).
pub const Inhibit = packed struct(u8) {
    /// Blanking the screen, locking or going idle.
    idle: bool = false,
    /// Suspending the machine.
    sleep: bool = false,
    /// Ending the session (logging out, shutting down).
    logout: bool = false,
    _pad: u5 = 0,

    pub fn any(self: Inhibit) bool {
        return self.idle or self.sleep or self.logout;
    }

    pub fn eql(a: Inhibit, b: Inhibit) bool {
        return @as(u8, @bitCast(a)) == @as(u8, @bitCast(b));
    }

    /// The portal's `Inhibit` flags: 1 logout, 2 user switch, 4 suspend, 8 idle.
    pub fn portalFlags(self: Inhibit) u32 {
        return @as(u32, @intFromBool(self.logout)) | @as(u32, @intFromBool(self.sleep)) << 2 | @as(u32, @intFromBool(self.idle)) << 3;
    }
};

/// Native handles a GPU swapchain needs. The pointers stay valid until the
/// window is destroyed.
pub const NativeSurface = union(enum) {
    wayland: struct { display: *anyopaque, surface: *anyopaque },
    x11: struct { display: *anyopaque, window: c_ulong },
    none,
};

pub const WindowOptions = struct {
    title: []const u8 = "zer0",
    /// Desktop-file id used for icons, grouping and settings.
    app_id: ?[]const u8 = null,
    size: LogicalSize = .{ .width = 800, .height = 600 },
    min_size: ?LogicalSize = null,
    max_size: ?LogicalSize = null,
    resizable: bool = true,
    decorations: Decorations = .system,
    /// Request an alpha-capable surface.
    transparent: bool = false,
    always_on_top: bool = false,
    /// 0..1 whole-window opacity (X11 compositors only).
    opacity: f32 = 1,
    mode: WindowMode = .normal,
    visible: bool = true,
    accept_drops: bool = true,
    /// Owner window for dialogs and tool windows.
    parent: WindowId = .none,
    /// See `Window.setIcon`.
    icon: []const Image = &.{},
    /// Blur what is behind a transparent window, where the system can.
    blur_behind: bool = false,
    /// Round corners the application draws, which the blur keeps within.
    corner_radius: f32 = 0,
};

/// Everything a backend can report. Text and byte slices live until the next
/// `Platform.pump`.
pub const Event = struct {
    window: WindowId = .none,
    /// Monotonic nanoseconds when the event was read.
    time_ns: u64 = 0,
    data: Data,

    pub const Data = union(enum) {
        /// The user asked to close the window (title-bar button, Alt+F4).
        close_requested,
        /// The connection to the display server is lost: the compositor or X
        /// server ended. Nothing can be shown or asked any more, and no other
        /// event of a window follows. Save what matters and leave.
        desktop_gone,
        focus: bool,
        /// Mapped and possibly visible, or hidden/minimized/occluded.
        visible: bool,
        /// Logical size, pixel size or scale changed. Fields carry all three.
        resized: Resize,
        moved: LogicalPoint,
        mode: WindowMode,
        /// The compositor is ready for a new frame (after `requestFrame`).
        frame,
        /// Whether the application must draw the window frame changed; the
        /// value is `Window.clientDecorated()`.
        decorations: bool,

        pointer_enter: LogicalPoint,
        pointer_leave,
        pointer_motion: LogicalPoint,
        pointer_button: PointerButton,
        relative_motion: RelativeMotion,
        scroll: Scroll,

        key: KeyEvent,
        modifiers: Modifiers,
        /// Committed text, UTF-8.
        text: []const u8,
        /// Input-method composition. An empty string ends composition.
        preedit: Preedit,

        /// The input method replaces text around the caret: remove these
        /// bytes, then apply the `.text` that may follow.
        delete_surrounding: DeleteSurrounding,

        touch: Touch,
        pen: PenEvent,
        pinch: Pinch,
        drop: DropEvent,
        /// A drag from `Window.startDrag` ended: what the receiver did with
        /// the data, `none` when it was refused or cancelled. After `move`
        /// the application removes its original.
        drag_finished: DragAction,

        clipboard_data: ClipboardData,
        /// Another client took ownership of the selection.
        clipboard_changed: ClipboardTarget,

        display_added: DisplayId,
        display_removed: DisplayId,
        display_changed: DisplayId,
        /// The window moved to another display.
        window_display: DisplayId,
        theme_changed: Theme,
        /// Any part of `Platform.appearance` changed. A theme change is
        /// reported as `theme_changed` first, then here.
        appearance_changed: Appearance,
        /// `Platform.wake` was called from another thread.
        wake,
        /// A descriptor added with `Platform.watchFd` became readable.
        fd_ready: std.posix.fd_t,
        /// An assistive technology (a screen reader) asked to act on a node
        /// published with `Accessibility.update`.
        accessibility: AccessRequest,
        /// A file dialog from `Platform.showFileDialog` closed.
        file_dialog: FileDialogResult,
        /// `Platform.openUri` or `openPath` finished.
        open_result: OpenResult,
        /// Something happened to a notification from `Platform.notify`.
        notification: NotificationEvent,
    };

    pub const Resize = struct {
        logical: LogicalSize,
        pixels: PixelSize,
        scale: f32,
    };

    pub const PointerButton = struct {
        button: MouseButton,
        down: bool,
        x: f32,
        y: f32,
        /// 1 for a single click, 2 for a double click, and so on.
        clicks: u8 = 1,
        /// Raw button code for `.other`.
        code: u32 = 0,
    };

    pub const RelativeMotion = struct {
        dx: f32,
        dy: f32,
        dx_unaccel: f32,
        dy_unaccel: f32,
    };

    pub const Scroll = struct {
        /// Logical pixels; positive is down and right.
        dx: f32 = 0,
        dy: f32 = 0,
        /// Wheel notches when known (1.0 = one notch), else 0.
        steps_x: f32 = 0,
        steps_y: f32 = 0,
        source: ScrollSource = .wheel,
        phase: ScrollPhase = .update,
        /// The user enabled natural scrolling.
        inverted: bool = false,
        x: f32 = 0,
        y: f32 = 0,
    };

    pub const KeyEvent = struct {
        /// Layout-aware key: what the key means in the active layout.
        key: Key,
        /// Position on the keyboard, independent of layout.
        physical: Key,
        /// Platform keysym, for shortcuts the `Key` enum does not cover.
        keysym: u32 = 0,
        /// Hardware scancode (evdev code on Linux).
        scancode: u32 = 0,
        down: bool,
        repeat: bool = false,
        mods: Modifiers = .{},
    };

    pub const Preedit = struct {
        text: []const u8,
        /// Byte range of the highlighted part of `text`, or null.
        cursor_begin: ?u32 = null,
        cursor_end: ?u32 = null,
    };

    /// Byte counts relative to `TextInputState.surrounding`, before and after
    /// the selection (or the caret).
    pub const DeleteSurrounding = struct {
        before: u32,
        after: u32,
    };

    pub const Touch = struct {
        id: u32,
        phase: TouchPhase,
        x: f32,
        y: f32,
    };

    pub const Pinch = struct {
        phase: GesturePhase,
        /// Cumulative scale since `begin` (1.0 = unchanged).
        scale: f32 = 1,
        /// Degrees since the previous update.
        rotation: f32 = 0,
        dx: f32 = 0,
        dy: f32 = 0,
        fingers: u8 = 2,
    };

    pub const Tag = std.meta.Tag(Data);

    pub fn tag(e: Event) Tag {
        return std.meta.activeTag(e.data);
    }
};

// ---- accessibility ---------------------------------------------------------

/// What a node is, for assistive technologies.
pub const AccessRole = enum(u8) {
    unknown,
    group,
    region,
    heading,
    label,
    button,
    toggle_button,
    checkbox,
    radio,
    text_input,
    combobox,
    listbox,
    option,
    dialog,
    tab,
    tab_list,
    image,
    canvas,
    scroll_area,
    slider,
    progressbar,
    separator,
    badge,
    menu,
    menu_bar,
    menu_item,
    menu_item_check,
    alert,
    status,
    link,
    table,
    table_row,
    table_cell,
    column_header,
    tree,
    tree_item,
    spin_button,
    toolbar,
    list,
    list_item,
};

pub const AccessStates = packed struct(u16) {
    disabled: bool = false,
    focusable: bool = false,
    focused: bool = false,
    selected: bool = false,
    checked: bool = false,
    /// Neither checked nor unchecked (a mixed checkbox).
    indeterminate: bool = false,
    expanded: bool = false,
    /// Can expand at all; `expanded` says whether it is.
    expandable: bool = false,
    modal: bool = false,
    editable: bool = false,
    busy: bool = false,
    /// Masked text, like a password field.
    protected: bool = false,
    /// Default activation runs an action (a button, a checkbox).
    actionable: bool = false,
    /// Text that may hold several lines (a text area). Single-line
    /// otherwise.
    multi_line: bool = false,
    _pad: u2 = 0,
};

pub const AccessValue = struct {
    current: f64,
    min: f64 = 0,
    max: f64 = 1,
    /// Smallest change; 0 when continuous.
    step: f64 = 0,
};

/// The text of a label or a text field. Offsets are UTF-8 byte offsets
/// into `content`.
pub const AccessText = struct {
    content: []const u8,
    caret: u32 = 0,
    selection_start: u32 = 0,
    selection_end: u32 = 0,
};

/// One node of a window's accessibility tree. A window's nodes are
/// published as one list in pre-order: every node after its parent, and
/// siblings in reading order.
pub const AccessNode = struct {
    /// Stable for the node's lifetime and never 0.
    id: u64,
    /// The nearest ancestor in the same list, or 0 for a top-level node.
    parent: u64 = 0,
    role: AccessRole = .unknown,
    name: []const u8 = "",
    description: []const u8 = "",
    states: AccessStates = .{},
    /// Window-relative, in logical points.
    bounds: LogicalRect = .{},
    value: ?AccessValue = null,
    text: ?AccessText = null,
    /// Heading level, 1-based; 0 when not a heading.
    level: u8 = 0,
    /// 1-based position among its set (list rows, radio group), 0 if none.
    pos_in_set: u32 = 0,
    set_size: u32 = 0,
    /// The highlighted descendant (a combobox's active row), 0 if none.
    active_descendant: u64 = 0,
    /// The node whose text names this one (a form field's caption), 0 if
    /// none. The reverse relation (label-for) is derived from it.
    labelled_by: u64 = 0,
    /// The node whose text describes this one (a field's help or error).
    described_by: u64 = 0,
    /// Spoken without being focused when it appears or changes: `polite`
    /// waits for the reader to finish, `assertive` interrupts.
    live: Live = .off,

    pub const Live = enum(u2) { off, polite, assertive };
};

/// How urgent a spoken announcement is, as AT-SPI orders them.
pub const Politeness = enum(u8) { polite = 1, assertive = 2 };

/// Delivered as `Event.Data.accessibility`. `snapshot` is the version passed
/// to `Accessibility.update` when the request arrived, so the application
/// can refuse requests made against a tree it no longer shows.
pub const AccessRequest = struct {
    node: u64,
    snapshot: u64,
    action: Action,

    pub const Action = union(enum) {
        /// Default action: press the button, toggle the checkbox.
        activate,
        /// Move keyboard focus to the node.
        focus,
        set_value: f64,
        /// Scroll the node into view.
        scroll_to,
        /// Select (or deselect) a selectable node, like a list row.
        select: bool,
        /// Text edits. Offsets are UTF-8 byte offsets into the text the
        /// node had in the snapshot; `text` lives until the next `pump`.
        set_caret: u32,
        set_selection: Range,
        set_text: []const u8,
        insert_text: Insert,
        delete_text: Range,
        copy_text: Range,
        cut_text: Range,
        paste_text: u32,
    };

    pub const Range = struct { start: u32, end: u32 };
    pub const Insert = struct { offset: u32, text: []const u8 };
};

/// Multi-click detection shared by backends: a press within `interval_ns`
/// and `radius` logical points of the previous press of the same button
/// counts one higher.
pub const ClickTracker = struct {
    interval_ns: u64 = 500 * std.time.ns_per_ms,
    radius: f32 = 4,
    last_button: MouseButton = .other,
    last_time: u64 = 0,
    last_x: f32 = 0,
    last_y: f32 = 0,
    count: u8 = 0,

    pub fn press(self: *ClickTracker, button: MouseButton, time_ns: u64, x: f32, y: f32) u8 {
        const close = button == self.last_button and
            time_ns -% self.last_time <= self.interval_ns and
            @abs(x - self.last_x) <= self.radius and
            @abs(y - self.last_y) <= self.radius;
        self.count = if (close) self.count +| 1 else 1;
        self.last_button = button;
        self.last_time = time_ns;
        self.last_x = x;
        self.last_y = y;
        return self.count;
    }

    pub fn reset(self: *ClickTracker) void {
        self.count = 0;
        self.last_button = .other;
    }
};

test "click tracker counts double and triple clicks" {
    var t: ClickTracker = .{};
    try std.testing.expectEqual(@as(u8, 1), t.press(.left, 0, 10, 10));
    try std.testing.expectEqual(@as(u8, 2), t.press(.left, 200 * std.time.ns_per_ms, 11, 10));
    try std.testing.expectEqual(@as(u8, 3), t.press(.left, 400 * std.time.ns_per_ms, 11, 11));
    try std.testing.expectEqual(@as(u8, 1), t.press(.left, 2000 * std.time.ns_per_ms, 11, 11));
    try std.testing.expectEqual(@as(u8, 1), t.press(.right, 2100 * std.time.ns_per_ms, 11, 11));
    try std.testing.expectEqual(@as(u8, 1), t.press(.right, 2200 * std.time.ns_per_ms, 40, 11));
}

test "inhibit flags map to the portal's" {
    try std.testing.expectEqual(@as(u32, 8), (Inhibit{ .idle = true }).portalFlags());
    try std.testing.expectEqual(@as(u32, 13), (Inhibit{ .idle = true, .sleep = true, .logout = true }).portalFlags());
    try std.testing.expect(!(Inhibit{}).any());
}

test "cursor names" {
    try std.testing.expectEqualStrings("nwse-resize", Cursor.nwse_resize.themeName());
    try std.testing.expectEqualStrings("left_ptr", Cursor.default.legacyName().?);
}
