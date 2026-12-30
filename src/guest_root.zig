//! Ultra-lightweight `zer0` guest SDK root module (`zer0_guest`) for blazing-fast
//! HMR `.so` rebuilds.
//!
//! Lives at `src/guest_root.zig` alongside `src/root.zig` so all pure-Zig core
//! modules (`core`, `utils`, `reactive`, `ui`, `motion`, `scene`, `hmr`) live
//! inside the module path WITHOUT pulling in `gpu`, Vulkan, the window system,
//! FreeType/HarfBuzz, Wuffs, Zafi, or the 16 SPIR-V shader targets.
const types = @import("app/types.zig");

// Same top-level names as `src/root.zig`; keep the two lists in step.
pub const run = app.runWindow;
pub const runWith = app.runWindowWith;
pub const Application = app.Application;
pub const AppWindow = app.AppWindow;
/// The real handle: a guest's calls go onto the host runtime's queue, which
/// the host hands to `onStart` (see `hmr.abi.GuestVTable.on_start`).
pub const Ui = app.Ui;
pub const TimerId = app.ui_handle.TimerId;
pub const Sender = app.ui_handle.Sender;
pub const TaskHandle = app.ui_handle.TaskHandle;
pub const FileDialogResult = app.services.FileDialogResult;
pub const OpenResult = app.services.OpenResult;
pub const NotificationId = app.services.NotificationId;
pub const NotificationResult = app.services.NotificationResult;
pub const WindowOptions = types.WindowOptions;
pub const FontFace = types.FontFace;
pub const DragEvent = types.DragEvent;
pub const MotionRequest = types.MotionRequest;
pub const dark_theme = types.dark_theme;
pub const light_theme = types.light_theme;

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
pub const ImageSource = ui.view.ImageSource;
pub const Gradient = ui.view.Gradient;
pub const GradientStop = ui.view.GradientStop;
pub const Shadow = ui.view.Shadow;
pub const MaterialId = ui.view.MaterialId;

pub const Graph = reactive.Graph;
pub const Cell = reactive.Cell;
pub const Memo = reactive.Memo;
pub const Read = reactive.Read;
pub const Reads = reactive.Reads;
pub const Tx = reactive.Tx;
pub const Owner = ui.Owner;
pub const Task = reactive.Task;
pub const Form = reactive.Form;
pub const History = reactive.History;

pub const core = @import("core/root.zig");
pub const reactive = @import("reactive/root.zig");
pub const motion = @import("motion/root.zig");
pub const scene = @import("scene/root.zig");

pub const ui = struct {
    pub const ids = @import("ui/ids.zig");
    pub const errors = @import("ui/errors.zig");
    pub const source_loc = @import("ui/source_loc.zig");
    pub const props = @import("ui/props.zig");
    pub const semantics = @import("ui/semantics.zig");
    pub const descriptor = @import("ui/descriptor.zig");
    pub const custom_paint = @import("ui/custom_paint.zig");
    pub const input_router = @import("ui/input_router.zig");
    pub const style_tokens = @import("ui/style_tokens.zig");
    pub const view = @import("ui/view.zig");
    pub const View = view.View;
    pub const Key = ids.Key;
    pub const KeyEvent = input_router.KeyEvent;
    pub const PaintList = custom_paint.PaintList;
    pub const Input = view.Input;
    pub const owner = @import("ui/owner.zig");
    pub const Owner = owner.Owner;
};

/// Mirrors the parts of `zer0.platform` that app event hooks receive.
pub const platform = struct {
    pub const SystemTheme = enum(u8) { unknown = 0, light = 1, dark = 2 };
    pub const PenTool = enum(u8) { unknown = 0, pen = 1, eraser = 2, brush = 3, pencil = 4, airbrush = 5, finger = 6, mouse = 7, lens = 8 };
    pub const PenEventKind = enum(u8) { proximity_in = 0, proximity_out = 1, down = 2, up = 3, motion = 4, button_down = 5, button_up = 6 };
    pub const PenEvent = struct {
        pen_id: u32 = 0,
        tool: PenTool = .pen,
        kind: PenEventKind = .motion,
        x: f32 = 0,
        y: f32 = 0,
        pressure: f32 = 0,
        tilt_x: f32 = 0,
        tilt_y: f32 = 0,
        rotation: f32 = 0,
        distance: f32 = 0,
        button: u8 = 0,
        in_proximity: bool = false,
        tip_down: bool = false,
        eraser: bool = false,
    };
};

/// The window system's plain types (events, keys, displays) for `onOsEvent`
/// and service options; windows themselves belong to the host.
pub const os = @import("os/types.zig");

pub const app = struct {
    pub const ui_handle = @import("app/ui_handle.zig");
    pub const services = @import("app/services.zig");
    pub const Ui = ui_handle.Ui;
    /// A hot-reloaded guest runs in the single-window development host,
    /// which opens no windows of its own accord and calls no hook that
    /// hands these out; they are named so a guest's declarations compile.
    pub const Application = opaque {};
    pub const AppWindow = opaque {};
    pub const dark_theme = types.dark_theme;
    pub const light_theme = types.light_theme;
    pub const DragPhase = types.DragPhase;
    pub const DragEvent = types.DragEvent;
    pub const OsDropEvent = types.OsDropEvent;
    pub const TouchEventKind = types.TouchEventKind;
    pub const TouchEvent = types.TouchEvent;
    pub const GestureEvent = types.GestureEvent;
    pub const MotionRequest = types.MotionRequest;
    pub const WindowOptions = types.WindowOptions;

    /// Stubbed no-op in guest `.so` builds (only `main()` calls these when compiled as `.Exe`).
    pub fn runWindow(comptime _: type, _: anytype, _: anytype, _: types.WindowOptions) !void {}
    pub fn runWindowWith(comptime _: type, _: anytype, _: anytype, _: anytype, _: types.WindowOptions) !void {}
};

pub const hmr = struct {
    pub const abi = @import("hmr/abi.zig");
    pub const state = @import("hmr/state.zig");
    pub const guest = @import("hmr/guest.zig");
    pub const exportApp = guest.exportApp;
    pub const StateWriter = state.StateWriter;
    pub const StateReader = state.StateReader;
};

/// Zero-boilerplate unified app entrypoint (mirrors `zer0.entry` in `src/root.zig`
/// without pulling in Vulkan/Wio/Cozmic in lightweight guest `.so` builds).
pub fn entry(comptime App: type, comptime options: WindowOptions) fn (@import("std").process.Init) anyerror!void {
    const std = @import("std");
    const builtin = @import("builtin");
    const Holder = struct {
        comptime {
            if (builtin.output_mode == .Lib) {
                hmr.exportApp(App, options);
            }
        }
        fn main(_: std.process.Init) anyerror!void {}
    };
    return Holder.main;
}
