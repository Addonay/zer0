//! Option and event types shared by the window host and the lightweight HMR
//! guest root. Pure Zig: importing this never pulls in Vulkan, the window system or cozmic.
const std = @import("std");
const core = @import("../core/root.zig");
const motion = @import("../motion/root.zig");
const scene = @import("../scene/root.zig");
const ids = @import("../ui/ids.zig");
const os = @import("../os/types.zig");

/// Where a drag is: it began, moved, ended, or was given up.
pub const DragPhase = enum(u8) {
    begin,
    update,
    commit,
    cancel,
};

/// A `draggable` widget being moved, for `onDragEvent`. Distances are in
/// logical pixels, speeds in pixels per second.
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

/// Files or text dragged in from another app, for `onDropEvent`. Paths and text
/// are borrowed: copy what you keep.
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

/// One finger, for `onTouchEvent`.
pub const TouchEvent = struct {
    id: u8,
    kind: TouchEventKind,
    position: core.geometry.Point,
};

/// A touchpad pinch or turn, for `onGestureEvent`.
pub const GestureEvent = union(enum) {
    zoom: f32,
    rotate: f32,
    commit,
    cancel,
};

/// Title, size and behaviour of a window.
pub const WindowOptions = struct {
    /// The window can be seen through where the app draws nothing.
    transparent: bool = false,
    /// The app draws its own title bar and frame, with `View.titleBar` and
    /// `window_drag`. The desktop adds none.
    custom_chrome: bool = false,
    /// Blend colours in linear light, which keeps thin text and soft edges
    /// even.
    linear_blending: bool = true,
    /// Take glyphs the app's fonts lack, such as other scripts and emoji,
    /// from the system's fonts.
    system_fallback: bool = true,
    /// Shown by the desktop. `Ui.setWindowTitle` changes it.
    title: []const u8 = "zer0",
    /// The name of the app's `.desktop` file without the ending: it is how
    /// the desktop finds the icon and groups windows.
    app_id: [:0]const u8 = "zer0",
    /// Size of the content when it opens, in logical pixels.
    width: u16 = 520,
    height: u16 = 400,
    /// How small and how large the user can make it. Null sets no limit.
    min_width: ?u16 = null,
    min_height: ?u16 = null,
    max_width: ?u16 = null,
    max_height: ?u16 = null,
    /// Whether the user can change its size.
    resizable: bool = true,
    /// Off, the desktop draws no title bar or frame around it.
    bordered: bool = true,
    /// Stay above other windows, where the desktop allows it.
    always_on_top: bool = false,
    /// The whole window, 0 to 1.
    opacity: f32 = 1.0,
    /// Take files and text dropped from other apps, see `onDropEvent`.
    accept_drops: bool = true,
    /// Normal, maximised or fullscreen when it opens.
    mode: os.WindowMode = .normal,
    /// False opens the window hidden; `window.setVisible(true)` shows it.
    visible: bool = true,
    /// The window this one belongs to, for dialogs and tool windows.
    parent: os.WindowId = .none,
    /// See `os.Window.setIcon`.
    icon: []const os.Image = &.{},
    /// Blur what is behind a transparent window, where the desktop can.
    blur_behind: bool = false,
    /// Round corners the app draws, which the blur keeps within.
    corner_radius: f32 = 0,
    /// Ctrl+Shift+I opens the inspector.
    inspector: bool = true,
    /// Close after this many frames, for tests.
    frame_limit: ?usize = null,
    /// Print what each frame did (`ZER0_TRACE`).
    trace: bool = false,
    /// Testing aid: report the GPU device lost once this many frames have
    /// been presented, to exercise recovery (`ZER0_LOSE_DEVICE`).
    lose_device_after: ?usize = null,
    /// Print where each presented frame's time went (`ZER0_PROFILE`).
    profile: bool = false,
    /// Reduce motion even when the desktop does not ask for it. When it does,
    /// zer0 follows.
    reduce_motion: bool = false,
    /// Escape closes the window when no menu, dialog or drag takes it first.
    /// Turn it off for apps where a stray Escape must not end the work.
    escape_quits: bool = true,
    /// Animations to start with, by the key of the node they move.
    initial_motions: []const MotionRequest = &.{},
    /// Behind everything the app draws, in linear light.
    clear_color: scene.color_space.LinearPremul = .{ .r = 0.014, .g = 0.017, .b = 0.026, .a = 1.0 },
};

/// Built-in themes, registered by every runtime at these fixed ids.
pub const dark_theme = ids.ThemeId.init(0, 1);
/// See `dark_theme`.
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

/// A shader of the app. See `materials.zig`.
pub const MaterialDesc = struct {
    /// SPIR-V of the fragment stage, entry point `main`. Uniform block 2
    /// (set 0, binding 2) is the material's own; texture `i` is at set 1,
    /// image binding `2i`, sampler binding `2i + 1`. Must stay valid while
    /// windows may still compile it, so `@embedFile` it.
    fragment: []align(4) const u8,
    /// Size of uniform block 2, 0 for none. Nodes pass exactly this many bytes.
    uniform_size: u32 = 0,
    /// Textures it samples, at most `max_textures`.
    texture_count: u8 = 0,
    label: [:0]const u8 = "zer0_material",
};

/// Which mount every staged node became. Staged nodes are numbered from 0, so
/// this is a list.
pub const MountOfStaged = struct {
    mounts: std.ArrayList(ids.MountId) = .empty,

    pub const empty: MountOfStaged = .{};

    pub fn deinit(self: *MountOfStaged, allocator: std.mem.Allocator) void {
        self.mounts.deinit(allocator);
    }

    pub fn clearRetainingCapacity(self: *MountOfStaged) void {
        self.mounts.clearRetainingCapacity();
    }

    pub fn ensureTotalCapacity(
        self: *MountOfStaged,
        allocator: std.mem.Allocator,
        nodes: u32,
    ) !void {
        try self.mounts.ensureTotalCapacity(allocator, nodes);
    }

    pub fn putAssumeCapacity(self: *MountOfStaged, node: u32, mount: ids.MountId) void {
        while (self.mounts.items.len <= node) self.mounts.appendAssumeCapacity(.invalid());
        self.mounts.items[node] = mount;
    }

    pub fn get(self: *const MountOfStaged, node: u32) ?ids.MountId {
        if (node >= self.mounts.items.len) return null;
        const mount = self.mounts.items[node];
        return if (mount.isValid()) mount else null;
    }
};
