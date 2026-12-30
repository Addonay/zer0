//! Option and event types shared by the window host and the lightweight HMR
//! guest root. Pure Zig: importing this never pulls in Vulkan, the window system or cozmic.
const core = @import("../core/root.zig");
const motion = @import("../motion/root.zig");
const scene = @import("../scene/root.zig");
const ids = @import("../ui/ids.zig");
const os = @import("../os/types.zig");

pub const DragPhase = enum(u8) {
    begin,
    update,
    commit,
    cancel,
};

pub const DragEvent = struct {
    phase: DragPhase,
    gesture_id: u64,
    total_dx: f32,
    total_dy: f32,
    dx: f32,
    dy: f32,
    /// Pointer speed in points per second, from the last moments of the drag.
    velocity_x: f32 = 0,
    velocity_y: f32 = 0,
    /// For a `drag` container let go: the stop it is heading for.
    stop: ?u8 = null,
};

pub const MotionRequest = struct {
    key: ids.Key,
    channel: motion.ids.ChannelId,
    initial: f64,
    target: f64,
    params: motion.spring_params.SpringParams = motion.spring_presets.sheet,
    priority: motion.ids.SourcePriority = .transition,
    user_key: u64 = 0,
};

pub const OsDropEvent = union(enum) {
    begin,
    position: core.geometry.Point,
    file: []const u8,
    text: []const u8,
    end,
};

pub const TouchEventKind = enum(u8) {
    down,
    move,
    up,
    cancel,
};

pub const TouchEvent = struct {
    id: u8,
    kind: TouchEventKind,
    position: core.geometry.Point,
};

pub const GestureEvent = union(enum) {
    zoom: f32,
    rotate: f32,
    commit,
    cancel,
};

pub const WindowOptions = struct {
    transparent: bool = false,
    custom_chrome: bool = false,
    linear_blending: bool = true,
    system_fallback: bool = true,
    title: []const u8 = "zer0",
    app_id: [:0]const u8 = "zer0",
    width: u16 = 520,
    height: u16 = 400,
    min_width: ?u16 = null,
    min_height: ?u16 = null,
    max_width: ?u16 = null,
    max_height: ?u16 = null,
    resizable: bool = true,
    bordered: bool = true,
    always_on_top: bool = false,
    opacity: f32 = 1.0,
    accept_drops: bool = true,
    mode: os.WindowMode = .normal,
    /// False opens the window hidden; `window.setVisible(true)` shows it.
    visible: bool = true,
    /// The window this one belongs to, for dialogs and tool windows.
    parent: os.WindowId = .none,
    /// See `os.Window.setIcon`.
    icon: []const os.Image = &.{},
    frame_limit: ?usize = null,
    trace: bool = false,
    /// Testing aid: report the GPU device lost once this many frames have
    /// been presented, to exercise recovery (`--lose-device` in examples).
    lose_device_after: ?usize = null,
    /// Print where each presented frame's time went (`--profile`).
    profile: bool = false,
    /// Reduce motion even when the desktop does not ask for it. When it does,
    /// zer0 follows.
    reduce_motion: bool = false,
    escape_quits: bool = true,
    initial_motions: []const MotionRequest = &.{},
    clear_color: scene.color_space.LinearPremul = .{ .r = 0.014, .g = 0.017, .b = 0.026, .a = 1.0 },
};

/// Built-in themes, registered by every runtime at these fixed ids.
pub const dark_theme = ids.ThemeId.init(0, 1);
pub const light_theme = ids.ThemeId.init(1, 1);

/// A font an app ships, for `pub const ui_fonts: []const zer0.FontFace` on
/// the app: the first one is the family text uses unless it names another.
/// Without that declaration the system's UI font is used.
pub const FontFace = struct {
    family: []const u8,
    /// A TrueType or OpenType file, usually `@embedFile`.
    bytes: []const u8,
    weight: u16 = 400,
    italic: bool = false,
};
