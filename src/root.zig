//! zer0: a native, retained desktop UI library.
//!
//! Applications need only the names in the first three groups. zer0's own
//! dependencies (cozmic, zafi, wuffs, gpu) are implementation details and are
//! deliberately not re-exported. A custom host drives windows through
//! `zer0.os` and imports the `gpu` module from the zer0 package directly.
const types = @import("app/types.zig");
const utils = @import("utils/root.zig");

// Running an app
pub const entry = @import("app/entry.zig").entry;
/// Open a window with the app in it and stay until it closes. Most apps use
/// `entry`, which also reads the usual flags.
pub const run = app.runWindow;
/// As `run`, for apps built with `App.initWith(allocator, graph, ctx)`.
pub const runWith = app.runWindowWith;
/// The process: its event loop and all of its windows. For apps that open more
/// than one.
pub const Application = app.Application;
/// One window of an `Application`, with an app running in it.
pub const AppWindow = app.AppWindow;
/// The handle `onStart` gets: focus, timers, toasts, dialogs, background work.
/// Copy it freely; every call may come from any thread and is carried out on
/// the UI thread.
pub const Ui = app.Ui;
/// A timer from `Ui.after` or `Ui.every`, for `Ui.cancel`.
pub const TimerId = app.ui_handle.TimerId;
/// Sends one component's actions to its app, from `Ui.sender`.
pub const Sender = app.ui_handle.Sender;
/// Background work started with `Ui.spawn`: `cancel`, `isRunning`.
pub const TaskHandle = app.ui_handle.TaskHandle;
/// What `Ui.openFile` and `Ui.saveFile` send back.
pub const FileDialogResult = app.services.FileDialogResult;
/// Whether the desktop took what `Ui.open` was given.
pub const OpenResult = app.services.OpenResult;
/// A desktop notification, for `Ui.closeNotification`.
pub const NotificationId = app.services.NotificationId;
/// What became of a desktop notification.
pub const NotificationResult = app.services.NotificationResult;
/// Title, size and behaviour of a window.
pub const WindowOptions = types.WindowOptions;
/// A font the app ships: `pub const ui_fonts: []const zer0.FontFace`.
pub const FontFace = types.FontFace;
/// What `onDragEvent` gets while something `draggable` is moved.
pub const DragEvent = types.DragEvent;
/// An animation to start with the window, see `WindowOptions.initial_motions`.
pub const MotionRequest = types.MotionRequest;
/// The built-in dark theme, which windows start with. For `View.theme`.
pub const dark_theme = types.dark_theme;
/// The built-in light theme. For `View.theme`.
pub const light_theme = types.light_theme;

// Describing a view
/// What `App.view` writes the window into. Each call adds a widget with a key,
/// and containers return a `View` for their children. Good only until `view`
/// returns: never keep one.
pub const View = ui.View;
/// A value for a property: `.val(x)`, `.bind(cell)` to follow a cell without
/// running the view, or `.theme(name)` for colours.
pub const Input = ui.Input;
/// Tells siblings apart: an enum literal, a number or a string. The same key is
/// the same widget from one build to the next, with its focus, text and scroll
/// place.
pub const Key = ui.Key;
/// What `onKeyEvent` gets: the key, whether it went down, and what is held.
pub const KeyEvent = ui.KeyEvent;
/// Where a text field's caret is, from its `caret` option.
pub const TextCaret = ui.text_field.TextCaret;
/// What a `View.canvasWith` paint function draws into.
pub const PaintList = ui.PaintList;
/// Red, green, blue and alpha, each 0 to 1, in sRGB. `.fromHex(0xrrggbbaa)` or
/// `.rgbHex(0xrrggbb, alpha)`.
pub const Color = core.color.Rgba;
/// A place, in logical pixels from the top left.
pub const Point = core.geometry.Point;
/// Width and height, in logical pixels.
pub const Size = core.geometry.Size;
/// A place and a size, in logical pixels.
pub const Rect = core.geometry.Rect;
/// Space at the four sides: `.all(16)`, `.symmetric(16, 8)`.
pub const Insets = core.geometry.Insets;
/// A radius for each corner.
pub const CornerRadii = core.geometry.CornerRadii;
// Drawing
/// Where a picture comes from: a path, bytes, or a texture set with
/// `Ui.setTexture`.
pub const ImageSource = ui.view.ImageSource;
/// Colours along a line, out from a point or round it, for
/// `ContainerOptions.gradient`.
pub const Gradient = ui.view.Gradient;
/// A colour and where it is on the way, 0 to 1.
pub const GradientStop = ui.view.GradientStop;
/// A shadow of a box, for `ContainerOptions.shadows`.
pub const Shadow = ui.view.Shadow;
/// A fragment shader of the app's own, for `View.material`.
pub const MaterialId = ui.view.MaterialId;
/// How to make one: its SPIR-V, blending and textures.
pub const MaterialDesc = app.materials.MaterialDesc;

// Holding state
/// Holds every cell, memo and effect of an app, and works out what a change
/// touches. The runtime makes it and hands it to `App.init`. UI thread only.
pub const Graph = reactive.Graph;
/// `Cell(T)`: a value that knows who reads it. A small handle to copy around;
/// the value lives in the graph.
pub const Cell = reactive.Cell;
/// `Memo(T)`: a value computed from cells and other memos, again only when one
/// of them changed.
pub const Memo = reactive.Memo;
/// `Read(T)`: a cell or a memo that can be read and not set.
pub const Read = reactive.Read;
/// What a memo function reads through. Whatever it reads, it follows.
pub const Reads = reactive.Reads;
/// Several cells changed as one update: all of it or nothing is seen.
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
pub const images = @import("wuffs");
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
