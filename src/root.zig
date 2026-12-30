//! zer0: a native, retained desktop UI library.
//!
//! Applications need only the names in the first three groups. zer0's own
//! dependencies (cozmic, zafi, wuffz, zvg, gpu) are implementation details and are
//! deliberately not re-exported. A custom host drives windows through
//! `zer0.os` and imports the `gpu` module from the zer0 package directly.
const types = @import("app/types.zig");
const utils = @import("utils/root.zig");

// Running an app
pub const entry = @import("app/entry.zig").entry;
pub const run = app.runWindow;
pub const runWith = app.runWindowWith;
pub const Application = app.Application;
pub const AppWindow = app.AppWindow;
pub const Ui = app.Ui;
pub const TimerId = app.ui_handle.TimerId;
/// Sends one component's actions to its app, from `Ui.sender`.
pub const Sender = app.ui_handle.Sender;
/// Background work started with `Ui.spawn`: `cancel`, `isRunning`.
pub const TaskHandle = app.ui_handle.TaskHandle;
pub const FileDialogResult = app.services.FileDialogResult;
pub const OpenResult = app.services.OpenResult;
pub const NotificationId = app.services.NotificationId;
pub const NotificationResult = app.services.NotificationResult;
pub const WindowOptions = types.WindowOptions;
/// A font the app ships: `pub const ui_fonts: []const zer0.FontFace`.
pub const FontFace = types.FontFace;
pub const DragEvent = types.DragEvent;
pub const MotionRequest = types.MotionRequest;
pub const dark_theme = types.dark_theme;
pub const light_theme = types.light_theme;

// Describing a view
pub const View = ui.View;
pub const Input = ui.Input;
pub const Key = ui.Key;
pub const KeyEvent = ui.KeyEvent;
/// Where a text field's caret is, from its `caret` option.
pub const TextCaret = ui.text_field.TextCaret;
pub const PaintList = ui.PaintList;
pub const Color = core.color.Rgba;
pub const Point = core.geometry.Point;
pub const Size = core.geometry.Size;
pub const Rect = core.geometry.Rect;
pub const Insets = core.geometry.Insets;
pub const CornerRadii = core.geometry.CornerRadii;
// Drawing
pub const ImageSource = ui.view.ImageSource;
pub const Gradient = ui.view.Gradient;
pub const GradientStop = ui.view.GradientStop;
pub const Shadow = ui.view.Shadow;
pub const MaterialId = ui.view.MaterialId;
pub const MaterialDesc = app.materials.MaterialDesc;

// Holding state
pub const Graph = reactive.Graph;
pub const Cell = reactive.Cell;
pub const Memo = reactive.Memo;
pub const Read = reactive.Read;
pub const Reads = reactive.Reads;
pub const Tx = reactive.Tx;
/// A scope's owner: `v.owner()` or `v.component(...)`.
pub const Owner = ui.Owner;
/// What background work sees of itself: `checkpoint`, `isCancelled`.
pub const Task = reactive.Task;
/// Form fields with rules, touched and dirty flags, and gated submit.
pub const Form = reactive.Form;
/// Preferences saved in the XDG config directory: `Settings(Prefs).load`.
pub const Settings = app.settings.Settings;
/// Undo and redo for app state, with Ctrl+Z and Ctrl+Shift+Z commands.
pub const History = reactive.History;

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
/// Reading and writing picture files. `View.image` does this by itself; this is
/// for apps that want the pixels, or an animation's frames.
pub const images = @import("wuffz");
/// Reading and drawing SVG files. `View.image` does this by itself; this is for
/// apps that want the pixels, or the shapes to draw themselves.
pub const svg = @import("zvg");
pub const renderer = @import("renderer/root.zig");
pub const surface = @import("surface/root.zig");

/// Allocation counters for tests and benchmarks.
pub const metrics = utils.metrics;
/// Switches for watching the runtime: `zer0.debug.rebuilds = true`.
pub const debug = @import("app/debug.zig");
/// Drive an app in a test without a window: `zer0.testing.Harness(App)`.
pub const testing = @import("testing.zig");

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
    _ = @import("tests/widgets_behaviour.zig");
    _ = @import("tests/text_editing.zig");
    _ = @import("tests/motion.zig");
    _ = @import("tests/authoring.zig");
    _ = @import("tests/layout.zig");
    _ = @import("tests/w9_widgets.zig");
    _ = @import("tests/images.zig");
    _ = @import("tests/drawing.zig");
    _ = @import("tests/accessibility.zig");
    _ = @import("tests/tooling.zig");
    _ = @import("tests/faults.zig");
    _ = @import("tests/presentation.zig");
    _ = os;
    _ = testing;
}
