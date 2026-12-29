//! zer0: a native, retained desktop UI library.
//!
//! Applications need only the names in the first three groups. zer0's own
//! dependencies (cozmic, zafi, wuffs, gpu, wio) are implementation details and
//! are deliberately not re-exported. A custom host that drives the renderer
//! itself imports the `gpu` and `wio` modules from the zer0 package directly.
const wio = @import("wio");
const types = @import("app/types.zig");
const utils = @import("utils/root.zig");

// Running an app
pub const entry = @import("app/entry.zig").entry;
pub const run = app.runWindow;
pub const runWith = app.runWindowWith;
pub const WindowOptions = types.WindowOptions;
pub const DragEvent = types.DragEvent;
pub const MotionRequest = types.MotionRequest;
pub const dark_theme = types.dark_theme;
pub const light_theme = types.light_theme;

// Describing a view
pub const View = ui.View;
pub const Input = ui.Input;
pub const Key = ui.Key;
pub const KeyEvent = ui.KeyEvent;
pub const PaintList = ui.PaintList;
pub const Color = core.color.Rgba;
pub const Point = core.geometry.Point;
pub const Size = core.geometry.Size;
pub const Rect = core.geometry.Rect;
pub const Insets = core.geometry.Insets;
pub const CornerRadii = core.geometry.CornerRadii;

// Holding state
pub const Graph = reactive.Graph;
pub const Cell = reactive.Cell;
pub const Memo = reactive.Memo;
pub const Read = reactive.Read;
pub const Reads = reactive.Reads;
pub const Tx = reactive.Tx;

// Subsystems
pub const app = @import("app.zig");
pub const ui = @import("ui/root.zig");
pub const reactive = @import("reactive/root.zig");
pub const motion = @import("motion/root.zig");
pub const hmr = @import("hmr/root.zig");
pub const core = @import("core/root.zig");
/// zer0's own window-system layer: windows, input, clipboard, displays.
pub const os = @import("os/root.zig");

// Custom hosts and fullscreen shaders
pub const scene = @import("scene/root.zig");
pub const renderer = @import("renderer/root.zig");
pub const surface = @import("surface/root.zig");

/// Allocation counters for tests and benchmarks.
pub const metrics = utils.metrics;

/// High-level platform capabilities facade (displays/monitors, system theme,
/// power, locale, multi-MIME clipboard, multi-click, keyboard/mouse/pen state).
pub const platform = struct {
    pub const Window = wio.Window;
    pub const Event = wio.Event;
    pub const Key = wio.Key;
    pub const DisplayId = wio.DisplayId;
    pub const invalid_display_id = wio.invalid_display_id;
    pub const DisplayRect = wio.DisplayRect;
    pub const DisplayOrientation = wio.DisplayOrientation;
    pub const DisplayMode = wio.DisplayMode;
    pub const DisplayHdr = wio.DisplayHdr;
    pub const DisplayChangeKind = wio.DisplayChangeKind;
    pub const DisplayChange = wio.DisplayChange;
    pub const DisplayInfo = wio.DisplayInfo;
    pub const DisplayList = wio.DisplayList;
    pub const SystemTheme = wio.SystemTheme;
    pub const PowerState = wio.PowerState;
    pub const PowerInfo = wio.PowerInfo;
    pub const TextInputPurpose = wio.TextInputPurpose;
    pub const ScrollSource = wio.ScrollSource;
    pub const ScrollMeta = wio.ScrollMeta;
    pub const MousePosition = wio.MousePosition;
    pub const MouseButtons = wio.MouseButtons;
    pub const Modifiers = wio.Modifiers;
    pub const KeyboardState = wio.KeyboardState;
    pub const MultiClickTracker = wio.MultiClickTracker;
    pub const PenId = wio.PenId;
    pub const PenTool = wio.PenTool;
    pub const PenEventKind = wio.PenEventKind;
    pub const PenEvent = wio.PenEvent;
    pub const ClipboardTarget = wio.ClipboardTarget;
    pub const ClipboardItem = wio.ClipboardItem;
    pub const ClipboardData = wio.ClipboardData;
    pub const ClipboardUpdate = wio.ClipboardUpdate;
    pub const ClipboardProvider = wio.ClipboardProvider;
    pub const ClipboardStore = wio.ClipboardStore;
    pub const getDisplays = wio.getDisplays;
    pub const getPrimaryDisplayId = wio.getPrimaryDisplayId;
    pub const getSystemTheme = wio.getSystemTheme;
    pub const getPowerInfo = wio.getPowerInfo;
    pub const getPreferredLocales = wio.getPreferredLocales;
    pub const freeStringList = wio.freeStringList;
    pub const isKeyDown = wio.isKeyDown;
    pub const getModifiers = wio.getModifiers;
    pub const getKeyboardState = wio.getKeyboardState;
    pub const getMouseButtons = wio.getMouseButtons;
    pub const getMousePosition = wio.getMousePosition;
    pub const getLastClickCount = wio.getLastClickCount;
    pub const getLastScrollMeta = wio.getLastScrollMeta;
    pub const setDoubleClickConfig = wio.setDoubleClickConfig;
};

test {
    _ = app;
    _ = ui;
    _ = reactive;
    _ = motion;
    _ = hmr;
    _ = core;
    _ = scene;
    _ = renderer;
    _ = surface;
    _ = utils;
    _ = @import("experimental/root.zig");
    _ = @import("tests/routing.zig");
    _ = @import("tests/structural.zig");
    _ = @import("tests/audit.zig");
    _ = @import("tests/api_breadth.zig");
    _ = @import("tests/bindings.zig");
    _ = @import("tests/platform_input.zig");
    _ = @import("tests/hmr.zig");
    _ = os;
}
