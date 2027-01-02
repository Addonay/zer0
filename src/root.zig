//! zer0: native desktop apps in plain Zig.
//!
//! ```zig
//! const std = @import("std");
//! const z = @import("zer0");
//! const s = z.style;
//!
//! pub fn main(init: std.process.Init) !void {
//!     var app = z.Application.init(init.gpa, .{});
//!     defer app.deinit();
//!     var counter: Counter = .{};
//!     _ = try app.open(&counter, .{ .title = "Counter" });
//!     try app.run();
//! }
//!
//! const Counter = struct {
//!     const UI = z.UI(Counter);
//!     count: i32 = 0,
//!
//!     pub fn view(self: *const Counter, ui: *UI) UI.Node {
//!         return ui.col(.{ .style = s.fill().center().gap(3), .children = &.{
//!             ui.number(.{ .value = self.count, .style = s.text(.xl5) }),
//!             ui.button(.{ .label = "Increment", .onClick = increment }),
//!         } });
//!     }
//!
//!     fn increment(self: *Counter) void {
//!         self.count += 1;
//!     }
//! };
//! ```
//!
//! State is fields, handlers are functions, looks are values.
//!
//! zer0's own dependencies (cozmic, zafi, wuffz, zvg, gpu) are not re-exported.
//! An app that needs one of them depends on that package itself.
const application = @import("design/application.zig");
const behaviour = @import("design/behaviour.zig");
const canvas = @import("design/canvas.zig");
const chart = @import("design/chart.zig");
const color = @import("design/color.zig");
const controls = @import("design/controls.zig");
const data = @import("design/data.zig");
const event = @import("design/event.zig");
const graph = @import("design/graph.zig");
const node = @import("design/node.zig");
const services = @import("design/services.zig");
const source = @import("design/source.zig");
const style_mod = @import("design/style.zig");
const surfaces = @import("design/surfaces.zig");
const theme = @import("design/theme.zig");

// The program
/// The windows, the theme, the clipboard and timers.
pub const Application = application.Application;
/// One window, from `Application.open`.
pub const Window = application.Window;
pub const WindowOptions = application.WindowOptions;
pub const Blending = application.Blending;
/// What `Window.stats` tells.
pub const RenderStats = application.RenderStats;
/// For `Window.updateTexture`.
pub const TexturePart = services.TexturePart;

/// A dialog for files, for `Window.askForFile`, and what came of it.
pub const FileDialog = services.FileDialog;
pub const FileFilter = services.FileFilter;
pub const FileResult = services.FileResult;
pub const Notification = services.Notification;
pub const NotificationId = services.NotificationId;
pub const NotificationResult = services.NotificationResult;
pub const TimelineId = services.TimelineId;
/// What a root struct's `onKey`, `onDrop`, `onAppearance` and `onEvent` get.
pub const KeyEvent = @import("ui/root.zig").KeyEvent;
pub const DropEvent = @import("app/types.zig").OsDropEvent;
pub const Appearance = @import("os/root.zig").Appearance;
pub const WindowEvent = @import("os/root.zig").Event;
/// A screen of the computer, from `Application.displays`.
pub const Display = @import("os/root.zig").Display;
/// The side or corner `Window.startResize` pulls at.
pub const ResizeEdge = @import("os/root.zig").ResizeEdge;
/// Work in the background that wants to know whether it was cancelled takes
/// one of these first.
pub const Task = @import("reactive/task.zig").Task;
/// A shader for `UI.material`.
pub const Material = application.Material;
pub const MaterialId = application.MaterialId;
/// The numbers a shader gets: `.of(&Foil{ .band = 0.3 })`.
pub const Uniforms = data.Uniforms;
/// Steps back and forward through what a value was.
pub const History = @import("design/history.zig").History;
/// The values of a form, and which of its problems to show yet.
pub const Form = @import("design/form.zig").Form;
/// Preferences in a file of the user's config folder.
pub const Settings = @import("design/settings.zig").Settings;
pub const SettingsOptions = @import("design/settings.zig").SettingsOptions;

// Describing what it shows
/// What a view of `App` is written with: `const UI = zer0.UI(App);`.
pub const UI = @import("design/ui.zig").UI;
/// A piece of a window, as every function of `UI` returns. `App.UI.Node` is the
/// same.
pub const Node = node.Node;
/// Keys for an app that declares no `Key` of its own.
pub const AnyKey = @import("design/key.zig").AnyKey;
/// The marks `UI.icon` draws.
pub const Icon = node.Icon;
/// How much a button stands out.
pub const Variant = node.Variant;
/// How large a button or field is.
pub const ControlSize = node.ControlSize;
/// Text an app keeps for a field: `name: zer0.TextBuffer(64) = .{}`.
pub const TextBuffer = @import("design/text_buffer.zig").TextBuffer;

// How it looks
/// Where every style starts: `zer0.style.px(4).rounded(.lg)`.
pub const style: Style = .{};
pub const Style = style_mod.Style;
pub const Gradient = style_mod.Gradient;
/// Colours, text and the looks of widgets, usually in a `.zon` file.
pub const Theme = theme.Theme;
/// What a theme says about one kind of thing. `Theme.of` takes a struct of
/// these for an app's own components.
pub const Look = theme.Look;
/// A `Look` with states or parts of its own.
pub const LookWith = theme.LookWith;
/// What a state changes.
pub const LookState = theme.LookState;
/// What windows use unless told otherwise.
pub const light = theme.light;
pub const dark = theme.dark;
/// A colour of a style: a role of the theme, a shade, or `.hex(0xe66951)`.
pub const ThemeColor = color.ThemeColor;
pub const Font = source.Font;
/// How a picture fills its box.
pub const ImageFit = node.ImageFit;
/// A picture or font: `.file(path)`, `.bytes(data)`, `.embed(@embedFile(…))`.
pub const Source = source.Source;

// Drawing
/// What the paint function of `UI.canvas` draws into.
pub const Canvas = canvas.Canvas;
pub const Fill = canvas.Fill;
/// Lines and curves one after the other, from `Canvas.path`.
pub const Path = canvas.Path;
/// A colour on the way through a `Fill`: `.{ 0.5, .hex(0xffca3a) }`.
pub const Stop = canvas.Stop;
pub const StrokeOptions = canvas.StrokeOptions;
pub const MeasureOptions = canvas.MeasureOptions;
pub const LineCap = canvas.LineCap;
pub const LineJoin = canvas.LineJoin;
/// A concrete colour, for canvases: `.hex(0xe66951)`, `lerp`, `alpha`.
pub const Color = canvas.Color;
pub const Point = canvas.Point;
pub const Size = canvas.Size;
pub const Rect = canvas.Rect;
/// What the parts of `UI` take and send.
pub const Date = controls.Date;
pub const Range = controls.Range;
pub const Tone = surfaces.Tone;
pub const BadgeTone = surfaces.BadgeTone;
pub const Track = data.Track;
pub const Tracks = data.Tracks;
pub const Column = data.Column;
pub const ColumnWidth = data.ColumnWidth;
pub const Sort = data.Sort;
/// Which of the rows of a list, tree or table are chosen.
pub const Selection = data.Selection;
pub const SelectEvent = data.SelectEvent;
pub const DropMove = data.DropMove;
pub const ListRange = data.ListRange;
pub const Caret = data.Caret;
pub const PointerInfo = behaviour.PointerInfo;
pub const KeyInfo = behaviour.KeyInfo;
pub const KeyCode = behaviour.KeyCode;
/// The wheel or two fingers, for `onWheel`.
pub const WheelInfo = behaviour.WheelInfo;
/// Text an input method is still making, for `onCompose`.
pub const Composition = behaviour.Composition;
/// Text an input method takes away, for `onDelete`.
pub const TextDelete = behaviour.TextDelete;
pub const TextAround = behaviour.TextAround;
pub const TextPurpose = behaviour.TextPurpose;
/// A step of a drag.
pub const DragEvent = @import("app/types.zig").DragEvent;

// Motion
pub const Motion = behaviour.Motion;
/// How a value travels: `.default`, `.bouncy`, a spring or a timed curve.
pub const Enter = behaviour.Enter;
pub const Exit = behaviour.Exit;
pub const Curve = behaviour.Curve;
pub const Ease = behaviour.Ease;
pub const Stagger = behaviour.Stagger;

/// The parts of `UI.chart` and `UI.graph`.
pub const ChartSeries = chart.Series;
pub const GraphNode = graph.Point;
pub const GraphEdge = graph.Edge;

// Hot reload
/// What `pub fn saveState(self: *App, to: *StateWriter) !void` puts aside when
/// the app is reloaded. Fields without pointers are kept without it.
pub const StateWriter = @import("hmr/state.zig").StateWriter;
/// What `pub fn loadState(self: *App, from: *const StateReader) !void` gets.
pub const StateReader = @import("hmr/state.zig").StateReader;

/// Use an app in a test, without a window.
pub const testing = @import("design/testing.zig");

/// Only for the programs zer0 comes with, which are built with `hosted`.
pub const engine = if (@import("build_options").hosted) @import("engine.zig") else {};

test {
    // The parts zer0 is made of, which are not for apps.
    _ = @import("engine.zig");
    _ = application;
    _ = canvas;
    _ = chart;
    _ = color;
    _ = event;
    _ = graph;
    _ = source;
    _ = style_mod;
    _ = theme;
    _ = @import("design/form.zig");
    _ = @import("design/history.zig");
    _ = @import("design/settings.zig");
    _ = @import("design/key.zig");
    _ = @import("design/text_buffer.zig");
    _ = @import("tests/design.zig");
    _ = @import("tests/widgets.zig");
}
