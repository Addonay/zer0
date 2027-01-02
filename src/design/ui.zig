//! What a view is written with. `UI(App)` knows the app's type, so a handler
//! with the wrong parameters or a key that does not exist is a compile error
//! where it is written.
//!
//! ```zig
//! const Counter = struct {
//!     const UI = zer0.UI(Counter);
//!     count: i32 = 0,
//!
//!     pub fn view(self: *const Counter, ui: *UI) UI.Node {
//!         return ui.row(.{ .style = s.p(4).gap(2), .children = &.{
//!             ui.number(.{ .value = self.count }),
//!             ui.button(.{ .label = "Increment", .onClick = increment }),
//!         } });
//!     }
//!
//!     fn increment(self: *Counter) void {
//!         self.count += 1;
//!     }
//! };
//! ```
const std = @import("std");
const core_mod = @import("../core/root.zig");
const keys = @import("../core/keys.zig");
const props = @import("../ui/props.zig");
const node = @import("node.zig");
const key_mod = @import("key.zig");
const event_mod = @import("event.zig");
const canvas_mod = @import("canvas.zig");
const chart_mod = @import("chart.zig");
const graph_mod = @import("graph.zig");
const Source = @import("source.zig").Source;
const style_mod = @import("style.zig");
const theme_mod = @import("theme.zig");
const behaviour = @import("behaviour.zig");
const controls_mod = @import("controls.zig");
const surfaces_mod = @import("surfaces.zig");
const data_mod = @import("data.zig");
const types = @import("../app/types.zig");
const lower = @import("lower.zig");
const widgets = @import("widgets.zig");
const Theme = theme_mod.Theme;

const Style = style_mod.Style;
const ThemeColor = style_mod.ThemeColor;
const Core = node.Core;
const Event = event_mod.Event;

pub fn UI(comptime Root: type) type {
    return struct {
        const Self = @This();

        core: *Core,
        target: *Root,

        pub const ThemeOptions = struct {
            theme: *const Theme,
            content: Node,
        };

        /// The app or component this is the UI of.
        pub const App = Root;
        pub const Node = node.Node;
        pub const Variant = node.Variant;
        pub const ControlSize = node.ControlSize;
        /// `App.Key`, or a name or number for an app without one.
        pub const Key = key_mod.KeyOf(Root);
        /// A function of the app to call when something is pressed.
        pub const Click = *const fn (*Root) void;

        /// A function of the app that takes what a control sends.
        pub fn Handler(comptime Value: type) type {
            return *const event_mod.Function(Root, Value);
        }

        // ---- boxes ----

        pub const BoxOptions = struct {
            key: ?Key = null,
            style: Style = .{},
            /// What is inside, in order.
            children: []const Node = &.{},
            /// Keys that work wherever the focus is while this is shown.
            shortcuts: []const Shortcut = &.{},
            /// What screen readers call it. Most boxes need no name.
            label: []const u8 = "",
            /// Shown when the pointer rests on it.
            tip: []const u8 = "",
            /// How it comes, goes and moves.
            motion: ?Motion = null,
            /// For a box that scrolls.
            scrolling: ?behaviour.ScrollOptions = null,
            /// The pointer over it, and the keys while it has the focus.
            pointer: ?Pointer = null,
            /// The keys, while it has the focus.
            keyboard: ?Keyboard = null,
            /// It takes typed text itself, while it has the focus.
            typing: ?Typing = null,
            /// It can be dragged. Gets each step of it. With `.motion.drag`
            /// the box itself follows the pointer.
            onDrag: ?*const fn (*Root, DragEvent) void = null,
            /// The stop a `.motion.drag` came to rest at.
            onSettle: ?*const fn (*Root, u8) void = null,
            /// What a right click offers.
            menu: []const MenuItem = &.{},
            /// Dragging it moves the window, as with a `titleBar`.
            moves_window: bool = false,
        };

        pub const Motion = behaviour.Motion;
        pub const PointerInfo = behaviour.PointerInfo;
        pub const KeyInfo = behaviour.KeyInfo;
        pub const WheelInfo = behaviour.WheelInfo;
        pub const DragEvent = types.DragEvent;

        /// What a box does with the pointer. Places are in its own pixels.
        /// While a button is held it gets every move, also outside of it.
        pub const Pointer = struct {
            /// A button went down on it.
            onDown: ?*const fn (*Root, PointerInfo) void = null,
            /// The pointer moved over it.
            onMove: ?*const fn (*Root, PointerInfo) void = null,
            /// The button was let go.
            onUp: ?*const fn (*Root, PointerInfo) void = null,
            /// The pointer came over it.
            onEnter: ?*const fn (*Root, PointerInfo) void = null,
            /// The pointer left it.
            onLeave: ?*const fn (*Root, PointerInfo) void = null,
            /// The wheel turned over it, or two fingers moved on a touchpad.
            /// What is around it does not scroll then, unless `pass_on` is
            /// set, and what scrolls inside of it comes first.
            onWheel: ?*const fn (*Root, WheelInfo) void = null,
            /// Boxes around it get the same.
            pass_on: bool = false,
            /// Nothing else comes of it: no focus, click or scrolling.
            instead: bool = false,
        };

        /// What a box does with keys. It can have the focus then.
        pub const Keyboard = struct {
            /// A key went down, or repeats.
            onDown: ?*const fn (*Root, KeyInfo) void = null,
            /// A key was let go.
            onUp: ?*const fn (*Root, KeyInfo) void = null,
            /// Only these. Empty is all of them.
            only: []const behaviour.KeyCode = &.{},
            /// Nothing else comes of it: no typing or moving of the focus.
            instead: bool = false,
        };

        /// Text for something that draws its own letters, such as an editor
        /// or a terminal. It can have the focus then. Accents, other layouts
        /// and input methods for Chinese or Japanese all work.
        ///
        /// Enter, Tab, Backspace and the arrows are keys and not text: they
        /// go to `keyboard`.
        pub const Typing = struct {
            /// Text to put in place of the selection, or at the caret. Good
            /// until the handler returns.
            onText: *const fn (*Root, []const u8) void,
            /// An input method is still making text. Draw it at the caret
            /// until `onText` brings what came of it.
            onCompose: ?*const fn (*Root, behaviour.Composition) void = null,
            /// An input method takes away text around the caret, to put
            /// something better there.
            onDelete: ?*const fn (*Root, behaviour.TextDelete) void = null,
            /// Where the caret is, in the box's own pixels. Input methods
            /// open their list of words below it.
            caret: core_mod.geometry.Rect = .init(0, 0, 1, 16),
            /// What kind of text it is.
            purpose: behaviour.TextPurpose = .multiline,
            /// What is written there already.
            around: behaviour.TextAround = .{},
        };

        /// A key, with what has to be held, and what it does.
        pub const Shortcut = struct {
            key: keys.Key,
            /// What has to be held with it.
            ctrl: bool = false,
            shift: bool = false,
            alt: bool = false,
            super: bool = false,
            /// Again and again while it is held.
            repeats: bool = true,
            /// Called when it is pressed.
            onPress: Click,
        };

        /// Children under each other.
        pub fn col(ui: *Self, options: BoxOptions) Node {
            return ui.boxOf(options, .{ .flow = .col });
        }

        /// Children side by side.
        pub fn row(ui: *Self, options: BoxOptions) Node {
            return ui.boxOf(options, .{ .flow = .row });
        }

        /// Children on top of each other, the last in front.
        pub fn stack(ui: *Self, options: BoxOptions) Node {
            return ui.boxOf(options, .{ .flow = .stack });
        }

        /// A box to look at: a swatch, a bar.
        pub fn box(ui: *Self, options: BoxOptions) Node {
            return ui.boxOf(options, .{ .flow = .col });
        }

        /// A column that scrolls when its children need more room.
        pub fn scroll(ui: *Self, options: BoxOptions) Node {
            return ui.boxOf(options, .{ .flow = .col, .scrolls = .vertical });
        }

        /// A bar to move the window by, for `.titlebar = .custom`. Controls in
        /// it work as anywhere. Finish it with `windowControls`.
        pub fn titleBar(ui: *Self, options: BoxOptions) Node {
            return ui.boxOf(options, .{ .flow = .row, .title_bar = true });
        }

        fn boxOf(ui: *Self, options: BoxOptions, how: node.Box) Node {
            var out = how;
            out.children = ui.core.slice(Node, options.children);
            out.shortcuts = ui.shortcutsOf(options.shortcuts);
            out.label = ui.core.copy(options.label);
            out.moves_window = options.moves_window or how.title_bar;
            out.extras = ui.extrasOf(&.{
                .motion = options.motion,
                .scroll = options.scrolling,
                .pointer = options.pointer,
                .keyboard = options.keyboard,
                .typing = options.typing,
                .drag = options.onDrag,
                .settle = options.onSettle,
                .menu = options.menu,
            });
            return ui.core.make(.{
                .key = ui.keyOf(options.key),
                .style = options.style,
                .tip = ui.core.copy(options.tip),
                .kind = .{ .box = out },
            });
        }

        const Does = struct {
            motion: ?Motion = null,
            scroll: ?behaviour.ScrollOptions = null,
            pointer: ?Pointer = null,
            keyboard: ?Keyboard = null,
            typing: ?Typing = null,
            drag: ?*const fn (*Root, DragEvent) void = null,
            settle: ?*const fn (*Root, u8) void = null,
            secondary: ?Click = null,
            menu: []const MenuItem = &.{},

            fn isNothing(does: *const Does) bool {
                return does.motion == null and does.scroll == null and
                    does.pointer == null and does.keyboard == null and
                    does.drag == null and does.settle == null and
                    does.secondary == null and does.menu.len == 0 and
                    does.typing == null;
            }
        };

        /// Null for the many that do nothing of it.
        fn extrasOf(ui: *Self, does: *const Does) ?*const behaviour.Extras {
            const core = ui.core;
            if (does.isNothing()) return null;
            var out: behaviour.Extras = .{
                .motion = does.motion,
                .scroll = does.scroll,
                .drag = ui.eventOf(DragEvent, does.drag),
                .settled = ui.eventOf(u8, does.settle),
                .secondary = ui.eventOf(void, does.secondary),
                .menu = if (does.menu.len > 0) ui.entriesOf(does.menu) else &.{},
            };
            if (does.pointer) |pointer| {
                out.handlers.pointer_down = ui.sends(PointerInfo, pointer.onDown);
                out.handlers.pointer_move = ui.sends(PointerInfo, pointer.onMove);
                out.handlers.pointer_up = ui.sends(PointerInfo, pointer.onUp);
                out.handlers.pointer_enter = ui.sends(PointerInfo, pointer.onEnter);
                out.handlers.pointer_leave = ui.sends(PointerInfo, pointer.onLeave);
                out.handlers.wheel = ui.sends(WheelInfo, pointer.onWheel);
                out.handlers.stop_pointer = !pointer.pass_on;
                out.handlers.prevent_pointer = pointer.instead;
            }
            if (does.keyboard) |keyboard| {
                out.focusable = true;
                out.handlers.key_down = ui.sends(KeyInfo, keyboard.onDown);
                out.handlers.key_up = ui.sends(KeyInfo, keyboard.onUp);
                out.handlers.keys = core.slice(behaviour.KeyCode, keyboard.only);
                out.handlers.prevent_keys = keyboard.instead;
            }
            if (does.typing) |typing| {
                out.focusable = true;
                out.handlers.text = ui.sends([]const u8, typing.onText);
                out.handlers.compose = ui.sends(behaviour.Composition, typing.onCompose);
                out.handlers.text_delete = ui.sends(behaviour.TextDelete, typing.onDelete);
                out.typing = .{
                    .caret = typing.caret,
                    .purpose = typing.purpose,
                    .around = typing.around,
                };
                out.typing.?.around.text = core.copy(typing.around.text);
            }
            if (out.isPlain()) return null;
            if (out.motion) |*motion| {
                motion.shared = core.copy(motion.shared);
                if (motion.enter) |*enter| {
                    enter.frames = core.slice(behaviour.Pose, enter.frames);
                }
                if (motion.exit) |*exit| {
                    exit.frames = core.slice(behaviour.Pose, exit.frames);
                }
                if (motion.drag) |*drag| drag.stops = core.slice(f32, drag.stops);
            }
            const kept = core.arena.create(behaviour.Extras) catch |err| {
                core.fail(err);
                return null;
            };
            kept.* = out;
            return kept;
        }

        fn sends(
            ui: *Self,
            comptime Value: type,
            handler: ?Handler(Value),
        ) ?@import("../ui/payload.zig").Handler(Event, Value) {
            return lower.handler(Value, ui.eventOf(Value, handler));
        }

        /// A column whose children come one by one: `append` them, then `end`.
        pub fn beginCol(ui: *Self, options: BoxOptions) Builder {
            return .begin(ui, options, .{ .flow = .col });
        }

        /// As `beginCol`, side by side.
        pub fn beginRow(ui: *Self, options: BoxOptions) Builder {
            return .begin(ui, options, .{ .flow = .row });
        }

        /// As `beginCol`, one over the other.
        pub fn beginStack(ui: *Self, options: BoxOptions) Builder {
            return .begin(ui, options, .{ .flow = .stack });
        }

        /// As `beginCol`, for `scroll`.
        pub fn beginScroll(ui: *Self, options: BoxOptions) Builder {
            return .begin(ui, options, .{ .flow = .col, .scrolls = .vertical });
        }

        pub const Builder = struct {
            ui: *Self,
            options: BoxOptions,
            how: node.Box,
            children: std.ArrayList(Node) = .empty,

            fn begin(ui: *Self, options: BoxOptions, how: node.Box) Builder {
                var self: Builder = .{ .ui = ui, .options = options, .how = how };
                for (options.children) |child| self.append(child);
                return self;
            }

            pub fn append(self: *Builder, child: Node) void {
                const core = self.ui.core;
                self.children.append(core.arena, child) catch |err| core.fail(err);
            }

            pub fn end(self: *Builder) Node {
                var options = self.options;
                options.children = self.children.items;
                return self.ui.boxOf(options, self.how);
            }
        };

        /// Children made one by one, for a part that has no `begin` of its own:
        ///
        /// ```zig
        /// var items = ui.nodes();
        /// for (files) |file| items.append(ui.listItem(.{ .label = file.name }));
        /// return ui.listBox(.{ .children = items.all() });
        /// ```
        pub fn nodes(ui: *Self) Nodes {
            return .{ .core = ui.core };
        }

        pub const Nodes = struct {
            core: *Core,
            list: std.ArrayList(Node) = .empty,

            pub fn append(self: *Nodes, child: Node) void {
                self.list.append(self.core.arena, child) catch |err| self.core.fail(err);
            }

            pub fn all(self: *const Nodes) []const Node {
                return self.list.items;
            }
        };

        /// Room that grows, to push what comes after it to the far end.
        pub fn spacer(ui: *Self) Node {
            return ui.make(null, .{}, .spacer);
        }

        /// A thin line across a column (`.horizontal`) or a row (`.vertical`).
        pub fn divider(ui: *Self, way: enum { horizontal, vertical }) Node {
            return ui.make(null, .{}, .{ .divider = switch (way) {
                .horizontal => .horizontal,
                .vertical => .vertical,
            } });
        }

        // ---- words and pictures ----

        pub const TextOptions = struct {
            key: ?Key = null,
            /// The words.
            value: []const u8,
            style: Style = .{},
            /// 1 to 6 make it a heading for screen readers.
            heading: u8 = 0,
            /// It can be selected with the pointer and copied.
            selectable: bool = false,
        };

        /// One line of text, unless its style says `wrap`.
        pub fn text(ui: *Self, options: TextOptions) Node {
            return ui.make(options.key, options.style, .{ .text = .{
                .value = ui.core.copy(options.value),
                .heading = options.heading,
                .selectable = options.selectable,
            } });
        }

        pub const NumberOptions = struct {
            key: ?Key = null,
            value: i128,
            style: Style = .{},
        };

        /// A whole number. Use `text` with `fmt` for any other.
        pub fn number(ui: *Self, options: NumberOptions) Node {
            return ui.make(options.key, options.style, .{ .text = .{
                .value = ui.fmt("{d}", .{options.value}),
                .number = true,
            } });
        }

        /// Text put together for this view: `ui.fmt("{d} files", .{n})`.
        pub fn fmt(ui: *Self, comptime format: []const u8, args: anytype) []const u8 {
            return std.fmt.allocPrint(ui.core.arena, format, args) catch |err| {
                ui.core.fail(err);
                return "";
            };
        }

        /// One of zer0's own marks. `iconWith` takes a style and a name.
        pub fn icon(ui: *Self, which: node.Icon) Node {
            return ui.iconWith(.{ .icon = which });
        }

        pub const IconWithOptions = struct {
            key: ?Key = null,
            icon: node.Icon,
            style: Style = .{},
            /// What it means, unless words beside it say so.
            alt: []const u8 = "",
        };

        pub fn iconWith(ui: *Self, options: IconWithOptions) Node {
            return ui.make(options.key, options.style, .{ .icon = .{
                .which = options.icon,
                .alt = ui.core.copy(options.alt),
            } });
        }

        pub const PictureOptions = struct {
            key: ?Key = null,
            /// Where the picture comes from.
            src: Source,
            /// What it shows, for those who cannot see it. Say `decorative`
            /// when there is nothing to miss.
            alt: []const u8 = "",
            /// It says nothing, and screen readers skip it. `alt` is not needed then.
            decorative: bool = false,
            /// What happens when its shape is not that of the box.
            fit: node.ImageFit = .contain,
            /// Draw only its shape, in this colour.
            tint: ?ThemeColor = null,
            /// Only this part of it: `x`, `y`, width and height as shares of
            /// the whole.
            part: [4]f32 = .{ 0, 0, 1, 1 },
            style: Style = .{},
        };

        /// A photo or drawing: PNG, JPEG, WebP, GIF, SVG and others.
        pub fn image(ui: *Self, options: PictureOptions) Node {
            if (options.alt.len == 0 and !options.decorative) {
                std.log.scoped(.zer0).warn("a picture needs .alt or .decorative", .{});
            }
            const src = options.src.copy(ui.core.arena) catch |err| {
                ui.core.fail(err);
                return .empty;
            };
            return ui.make(options.key, options.style, .{ .picture = .{
                .src = src,
                .alt = ui.core.copy(options.alt),
                .fit = options.fit,
                .tint = options.tint,
                .part = options.part,
            } });
        }

        /// An SVG drawing, sharp at any size.
        pub fn svg(ui: *Self, options: PictureOptions) Node {
            return ui.image(options);
        }

        /// A drawing made by `.paint`, a `fn (*zer0.Canvas, Data) void`, from
        /// `.data` alone. Also takes `.key`, `.style`, `.alt`, and the
        /// `.pointer`, `.keyboard`, `.typing`, `.onDrag` and `.motion` of a box. When
        /// `Data` has a `pub fn measure(Data, width: ?f32) zer0.Size`, the
        /// canvas is as big as that says.
        ///
        /// `.version` is a number that the app changes whenever the picture
        /// would be another. While it stays the same, and so do the size and
        /// the theme, `.paint` and `measure` are not called again.
        pub fn canvas(ui: *Self, options: anytype) Node {
            const Options = @TypeOf(options);
            const Data = @TypeOf(options.data);
            comptime only(Options, &.{
                "key",     "style",    "alt",    "data",   "paint",
                "pointer", "keyboard", "typing", "onDrag", "motion",
                "version",
            });
            const version: ?u64 = if (@hasField(Options, "version")) options.version else null;
            const Drawing = canvas_mod.Drawing(Data);
            const look: Style = if (@hasField(Options, "style")) options.style else .{};
            const kept = ui.core.keeper.keep(Drawing{
                .data = options.data,
                .paint = options.paint,
                .around = .{ .theme = ui.core.theme },
            }) catch |err| {
                ui.core.fail(err);
                return .empty;
            };
            const key: ?Key = if (@hasField(Options, "key")) options.key else null;
            return ui.make(key, look, .{ .canvas = .{
                .alt = ui.core.copy(if (@hasField(Options, "alt")) options.alt else ""),
                .ctx = kept,
                .draw = Drawing.draw,
                .measure = if (Drawing.measures) Drawing.measure else null,
                .version = version,
                .around = &kept.around,
                .extras = ui.extrasOf(&.{
                    .motion = if (@hasField(Options, "motion")) options.motion else null,
                    .pointer = if (@hasField(Options, "pointer")) options.pointer else null,
                    .keyboard = if (@hasField(Options, "keyboard"))
                        options.keyboard
                    else
                        null,
                    .typing = if (@hasField(Options, "typing")) options.typing else null,
                    .drag = if (@hasField(Options, "onDrag")) options.onDrag else null,
                }),
            } });
        }

        pub const ChartOptions = struct {
            key: ?Key = null,
            /// What it is about. Shown above it.
            title: []const u8,
            /// Lines or bars.
            kind: chart_mod.Kind = .line,
            /// What stands along the bottom.
            x: chart_mod.Axis = .{},
            /// The scale up the side.
            y: chart_mod.Range = .{},
            /// The numbers. Each series has as many as there are labels.
            series: []const chart_mod.Series,
            style: Style = .{},
        };

        /// Numbers as lines or bars, one value of each series to a label.
        pub fn chart(ui: *Self, options: ChartOptions) Node {
            return chart_mod.build(Self, ui, options);
        }

        pub const GraphOptions = struct {
            key: ?Key = null,
            /// The title, which screen readers say too.
            title: []const u8,
            /// The boxes.
            nodes: []const graph_mod.Point,
            /// The lines between them.
            edges: []const graph_mod.Edge,
            style: Style = .{},
        };

        /// Boxes joined by lines. Each node says where it is, 0 to 1 both ways.
        pub fn graph(ui: *Self, options: GraphOptions) Node {
            return graph_mod.build(Self, ui, options);
        }

        // ---- controls ----

        pub const ButtonOptions = struct {
            key: ?Key = null,
            /// The words on it, and what screen readers say.
            label: []const u8,
            /// Called when it is pressed, or chosen with Enter.
            onClick: ?Click = null,
            /// How much it stands out.
            variant: Variant = .primary,
            /// How big it is.
            size: ControlSize = .md,
            /// Off: it is greyed out and cannot be used.
            enabled: bool = true,
            /// It is the chosen one of several, and looks it.
            selected: bool = false,
            /// Off: Tab passes it by, and the keyboard cannot press it.
            tab_stop: bool = true,
            /// Something it started is still going on: it turns a spinner, and
            /// pressing it again does nothing.
            busy: bool = false,
            /// For one that opens and closes something: whether it is open.
            expanded: ?bool = null,
            /// A mark before the label.
            icon: ?node.Icon = null,
            /// Shown in the place of the label.
            content: ?Node = null,
            /// Shown when the pointer rests on it.
            tip: []const u8 = "",
            /// Called on a right click.
            onRightClick: ?Click = null,
            /// Gets each step of a drag. A press without one is a click.
            onDrag: ?*const fn (*Root, DragEvent) void = null,
            /// How it comes, goes and moves.
            motion: ?Motion = null,
            /// The pointer over it, besides pressing.
            pointer: ?Pointer = null,
            /// What a right click offers.
            menu: []const MenuItem = &.{},
            style: Style = .{},
        };

        pub fn button(ui: *Self, options: ButtonOptions) Node {
            return ui.core.make(.{
                .key = ui.keyOf(options.key),
                .style = options.style,
                .tip = ui.core.copy(options.tip),
                .kind = .{ .button = .{
                    .label = ui.core.copy(options.label),
                    .variant = options.variant,
                    .size = options.size,
                    .enabled = options.enabled,
                    .selected = options.selected,
                    .expanded = options.expanded,
                    .busy = options.busy,
                    .tab_stop = options.tab_stop,
                    .icon = if (options.busy) .spinner else options.icon,
                    .content = options.content,
                    .click = if (options.busy) null else ui.eventOf(void, options.onClick),
                    .extras = ui.extrasOf(&.{
                        .motion = options.motion,
                        .pointer = options.pointer,
                        .drag = options.onDrag,
                        .secondary = options.onRightClick,
                        .menu = options.menu,
                    }),
                } },
            });
        }

        pub const CheckOptions = struct {
            key: ?Key = null,
            /// What it is called, for people and for screen readers.
            label: []const u8,
            /// Whether it is on.
            on: bool,
            /// Off: it is greyed out and cannot be used.
            enabled: bool = true,
            /// The app turns its own value over.
            onClick: ?Click = null,
            style: Style = .{},
        };

        /// A switch.
        pub fn toggle(ui: *Self, options: CheckOptions) Node {
            return ui.make(options.key, options.style, .{ .check = .{
                .how = .toggle,
                .label = ui.core.copy(options.label),
                .on = options.on,
                .enabled = options.enabled,
                .click = ui.eventOf(void, options.onClick),
            } });
        }

        pub const CheckboxOptions = struct {
            key: ?Key = null,
            /// What it is called, for people and for screen readers.
            label: []const u8,
            /// Whether it is ticked.
            on: bool,
            /// It stands for several things, and only some of them are on.
            partly: bool = false,
            /// Off: it is greyed out and cannot be used.
            enabled: bool = true,
            /// The app turns its own value over.
            onClick: ?Click = null,
            style: Style = .{},
        };

        /// A box to tick.
        pub fn checkbox(ui: *Self, options: CheckboxOptions) Node {
            return ui.make(options.key, options.style, .{ .check = .{
                .how = .checkbox,
                .label = ui.core.copy(options.label),
                .on = options.on,
                .partly = options.partly,
                .enabled = options.enabled,
                .click = ui.eventOf(void, options.onClick),
            } });
        }

        /// One of several, of which one is on.
        pub fn radio(ui: *Self, options: CheckOptions) Node {
            return ui.make(options.key, options.style, .{ .check = .{
                .how = .radio,
                .label = ui.core.copy(options.label),
                .on = options.on,
                .enabled = options.enabled,
                .click = ui.eventOf(void, options.onClick),
            } });
        }

        pub const SliderOptions = struct {
            key: ?Key = null,
            /// What it is called, for people and for screen readers.
            label: []const u8,
            /// Where the thumb is.
            value: f32,
            /// The value at the left end.
            min: f32 = 0,
            /// The value at the right end.
            max: f32 = 1,
            /// How far an arrow key goes. Null is a twentieth of the way.
            step: ?f32 = null,
            /// Off: it is greyed out and cannot be used.
            enabled: bool = true,
            /// Called with the new value, while it is dragged too.
            onChange: ?*const fn (*Root, f32) void = null,
            style: Style = .{},
        };

        pub fn slider(ui: *Self, options: SliderOptions) Node {
            return ui.make(options.key, options.style, .{ .slider = .{
                .label = ui.core.copy(options.label),
                .value = options.value,
                .min = options.min,
                .max = options.max,
                .step = options.step orelse (options.max - options.min) / 20,
                .enabled = options.enabled,
                .change = ui.eventOf(f32, options.onChange),
            } });
        }

        pub const NumberFieldOptions = struct {
            key: ?Key = null,
            /// What it is called, for people and for screen readers.
            label: []const u8,
            /// The number in it.
            value: f64,
            /// The smallest it can be.
            min: f64 = -1e9,
            /// The largest it can be.
            max: f64 = 1e9,
            /// The distance from one value to the next.
            step: f64 = 1,
            /// Off: it is greyed out and cannot be used.
            enabled: bool = true,
            /// Called with the new number.
            onChange: ?*const fn (*Root, f64) void = null,
            style: Style = .{},
        };

        /// A number to type, or to step up and down.
        pub fn numberField(ui: *Self, options: NumberFieldOptions) Node {
            return ui.make(options.key, options.style, .{ .stepper = .{
                .label = ui.core.copy(options.label),
                .value = options.value,
                .min = options.min,
                .max = options.max,
                .step = options.step,
                .enabled = options.enabled,
                .change = ui.eventOf(f64, options.onChange),
            } });
        }

        pub const ProgressOptions = struct {
            key: ?Key = null,
            /// What screen readers call it.
            label: []const u8,
            /// How far it is, from 0 to 1.
            value: f32,
            style: Style = .{},
        };

        /// How much is done, 0 to 1.
        pub fn progress(ui: *Self, options: ProgressOptions) Node {
            return ui.make(options.key, options.style, .{ .progress = .{
                .label = ui.core.copy(options.label),
                .value = options.value,
            } });
        }

        pub const SelectOptions = struct {
            key: ?Key = null,
            /// What it is called, for people and for screen readers.
            label: []const u8,
            /// What there is to choose from.
            options: []const []const u8,
            /// The index of the chosen one.
            selected: ?usize = null,
            /// Shown while nothing is chosen.
            placeholder: []const u8 = "Select",
            /// Off: it is greyed out and cannot be used.
            enabled: bool = true,
            /// Called with the index of the one that was chosen.
            onChange: ?*const fn (*Root, usize) void = null,
            style: Style = .{},
        };

        /// One of several options, from a list that opens.
        pub fn select(ui: *Self, options: SelectOptions) Node {
            return ui.make(options.key, options.style, .{ .choice = .{
                .label = ui.core.copy(options.label),
                .options = ui.core.copyAll(options.options),
                .selected = options.selected,
                .hint = ui.core.copy(options.placeholder),
                .enabled = options.enabled,
                .change = ui.eventOf(usize, options.onChange),
            } });
        }

        pub const InputOptions = struct {
            key: ?Key = null,
            /// What it is for, to screen readers.
            label: []const u8,
            /// The text in it. Keep what `onChange` sends and pass it back,
            /// see `zer0.TextBuffer`.
            value: []const u8,
            /// Shown while it is empty.
            placeholder: []const u8 = "",
            /// How big it is.
            size: ControlSize = .md,
            /// Show dots, and keep the text from the clipboard.
            password: bool = false,
            /// Off: it is greyed out and cannot be used.
            enabled: bool = true,
            /// The text can be selected and copied, not changed.
            read_only: bool = false,
            /// Gets the whole text after each edit. Copy it: it is gone when
            /// the function returns.
            onChange: ?*const fn (*Root, []const u8) void = null,
            /// Enter.
            onSubmit: ?Click = null,
            /// Escape.
            onCancel: ?Click = null,
            /// The caret or the selection moved.
            onCaret: ?*const fn (*Root, data_mod.Caret) void = null,
            /// The arrow keys up and down, for a list under it.
            onUp: ?Click = null,
            onDown: ?Click = null,
            /// What is longer cannot be typed or pasted.
            max_bytes: ?usize = null,
            style: Style = .{},
        };

        /// A line of text to type.
        pub fn input(ui: *Self, options: InputOptions) Node {
            return ui.makeField(options.key, options.style, .{
                .label = ui.core.copy(options.label),
                .hint = ui.core.copy(options.placeholder),
                .value = ui.core.copy(options.value),
                .rows = 1,
                .size = options.size,
                .password = options.password,
                .enabled = options.enabled,
                .read_only = options.read_only,
                .max_bytes = options.max_bytes,
                .wraps = true,
                .tab_inserts = false,
                .submit_on_enter = false,
                .change = ui.eventOf([]const u8, options.onChange),
                .submit = ui.eventOf(void, options.onSubmit),
                .cancel = ui.eventOf(void, options.onCancel),
                .caret = ui.eventOf(data_mod.Caret, options.onCaret),
                .up = ui.eventOf(void, options.onUp),
                .down = ui.eventOf(void, options.onDown),
            });
        }

        pub const TextAreaOptions = struct {
            key: ?Key = null,
            /// What it is for, to screen readers.
            label: []const u8,
            /// The text in it. Keep what `onChange` sends and pass it back.
            value: []const u8,
            /// Shown while it is empty.
            placeholder: []const u8 = "",
            /// Lines in sight.
            rows: u32 = 4,
            /// Long lines go on below. Off, they scroll sideways.
            wrap: bool = true,
            /// Tab types a tab instead of moving on.
            tabs: bool = false,
            /// Enter sends `onSubmit`, and Shift+Enter makes a new line.
            submit_on_enter: bool = false,
            enabled: bool = true,
            read_only: bool = false,
            /// What is longer cannot be typed or pasted.
            max_bytes: ?usize = null,
            /// Gets the whole text after each edit. Copy it: it is gone when
            /// the function returns.
            onChange: ?*const fn (*Root, []const u8) void = null,
            /// Ctrl+Enter, or Enter with `submit_on_enter`.
            onSubmit: ?Click = null,
            /// Escape.
            onCancel: ?Click = null,
            /// The caret or the selection moved.
            onCaret: ?*const fn (*Root, data_mod.Caret) void = null,
            style: Style = .{},
        };

        /// Several lines of text to type.
        pub fn textArea(ui: *Self, options: TextAreaOptions) Node {
            return ui.makeField(options.key, options.style, .{
                .label = ui.core.copy(options.label),
                .hint = ui.core.copy(options.placeholder),
                .value = ui.core.copy(options.value),
                .rows = @max(options.rows, 2),
                .size = .md,
                .password = false,
                .enabled = options.enabled,
                .read_only = options.read_only,
                .max_bytes = options.max_bytes,
                .wraps = options.wrap,
                .tab_inserts = options.tabs,
                .submit_on_enter = options.submit_on_enter,
                .change = ui.eventOf([]const u8, options.onChange),
                .submit = ui.eventOf(void, options.onSubmit),
                .cancel = ui.eventOf(void, options.onCancel),
                .caret = ui.eventOf(data_mod.Caret, options.onCaret),
                .up = null,
                .down = null,
            });
        }

        pub const AccordionOptions = struct {
            key: ?Key = null,
            /// What is pressed to open it.
            title: []const u8,
            /// Whether the content is shown.
            open: bool,
            /// Called when the title is pressed.
            onToggle: ?Click = null,
            /// What it opens to.
            content: Node = .empty,
            style: Style = .{},
        };

        /// A heading that opens and closes what is under it. Build `content`
        /// only while it is open:
        /// `.content = if (self.open) self.account(ui) else .empty`.
        pub fn accordion(ui: *Self, options: AccordionOptions) Node {
            const plain: Style = .{};
            const heading = ui.row(.{ .style = plain.items(.center), .children = &.{
                ui.text(.{ .value = options.title, .style = plain.grow() }),
                ui.box(.{
                    .style = .fromTheme(if (options.open) Accordion.opened else Accordion.mark),
                    .children = &.{ui.iconWith(.{
                        .icon = .chevron_right,
                        .style = .fromTheme(Accordion.mark),
                    })},
                }),
            } });
            const header = ui.button(.{
                .key = options.key,
                .label = options.title,
                .expanded = options.open,
                .onClick = options.onToggle,
                .variant = .bare,
                .content = heading,
                .style = .fromTheme(Accordion.header),
            });
            if (!options.open or options.content.element == null) return header;
            return ui.col(.{ .style = options.style, .children = &.{
                header,
                ui.box(.{
                    .style = .fromTheme(Accordion.content),
                    .children = &.{options.content},
                }),
            } });
        }

        pub const MenuItem = struct {
            /// The words on it.
            label: []const u8 = "",
            /// Called when it is chosen.
            onClick: ?Click = null,
            /// A mark before the words.
            icon: ?node.Icon = null,
            /// Shown at its end, "Ctrl+S". It does not make the key work.
            shortcut: []const u8 = "",
            /// A tick before the words. Null is an item that has none.
            checked: ?bool = null,
            /// Off: it is greyed out and cannot be used.
            enabled: bool = true,
            /// In the colour for what cannot be taken back.
            danger: bool = false,
            /// The menu stays open, to turn several things on and off.
            keep_open: bool = false,
            /// Opens beside it.
            items: []const MenuItem = &.{},
            /// An item, a line, or a title between items.
            kind: enum { item, divider, heading } = .item,

            /// A line between groups of items.
            pub const divider: MenuItem = .{ .kind = .divider };

            /// The name of the group that follows.
            pub fn heading(label: []const u8) MenuItem {
                return .{ .kind = .heading, .label = label };
            }
        };

        fn entriesOf(ui: *Self, items: []const MenuItem) []const node.MenuEntry {
            const core = ui.core;
            const out = core.arena.alloc(node.MenuEntry, items.len) catch |err| {
                core.fail(err);
                return &.{};
            };
            for (out, items) |*to, item| to.* = .{
                .kind = switch (item.kind) {
                    .item => if (item.items.len > 0) .submenu else .item,
                    .divider => .divider,
                    .heading => .heading,
                },
                .label = core.copy(item.label),
                .icon = item.icon,
                .shortcut = core.copy(item.shortcut),
                .checked = item.checked,
                .enabled = item.enabled,
                .danger = item.danger,
                .keep_open = item.keep_open,
                .event = ui.eventOf(void, item.onClick),
                .items = ui.entriesOf(item.items),
            };
            return out;
        }

        pub const MenuOptions = struct {
            key: ?Key = null,
            /// The words on the button.
            label: []const u8,
            /// Show this mark and keep the label for screen readers.
            icon: ?node.Icon = null,
            /// What the menu lists.
            items: []const MenuItem,
            style: Style = .{},
        };

        /// A button that opens a list of things to do.
        pub fn menu(ui: *Self, options: MenuOptions) Node {
            const core = ui.core;
            return ui.make(options.key, options.style, .{ .menu = .{
                .label = core.copy(options.label),
                .icon = options.icon,
                .alt = core.copy(options.label),
                .items = ui.entriesOf(options.items),
            } });
        }

        /// One of the menus of a `menuBar`.
        pub const Menu = struct { label: []const u8, items: []const MenuItem };

        pub const MenuBarOptions = struct {
            key: ?Key = null,
            /// What screen readers call it.
            label: []const u8 = "Menu",
            /// The menus, from the left.
            menus: []const Menu,
            style: Style = .{},
        };

        /// Menus side by side: File, Edit, View.
        pub fn menuBar(ui: *Self, options: MenuBarOptions) Node {
            const core = ui.core;
            const menus = core.arena.alloc(widgets.MenuBar.Menu, options.menus.len) catch |err| {
                core.fail(err);
                return .empty;
            };
            for (menus, options.menus) |*to, from| to.* = .{
                .label = core.copy(from.label),
                .items = ui.entriesOf(from.items),
            };
            return core.widget(ui.keyOf(options.key), options.style, widgets.MenuBar{
                .label = core.copy(options.label),
                .menus = menus,
            });
        }

        /// Something the app can do, by its name in a `commandPalette` and by
        /// its keys anywhere.
        pub const Command = struct {
            /// What the palette lists.
            name: []const u8,
            /// "Ctrl+S", or one after the other: "Ctrl+K Ctrl+S".
            shortcut: []const u8 = "",
            /// Off: it is listed in grey, and its shortcut does nothing.
            enabled: bool = true,
            /// Leave it out of the list. Its keys work.
            hidden: bool = false,
            /// Its keys work while typing, though Ctrl or Alt are not in them.
            in_text_fields: bool = false,
            /// Called when it is chosen, or its shortcut pressed.
            onRun: Click,
        };

        pub const CommandPaletteOptions = struct {
            key: ?Key = null,
            /// What screen readers call it.
            title: []const u8 = "Command Palette",
            /// Shown while there is nothing in it.
            placeholder: []const u8 = "Type a command",
            /// What opens it.
            shortcut: []const u8 = "Ctrl+Shift+P",
            /// Pixels.
            width: f32 = 480,
            /// What can be done.
            commands: []const Command,
        };

        /// Every command of the app, in a list that Ctrl+Shift+P opens and
        /// typing narrows down.
        pub fn commandPalette(ui: *Self, options: CommandPaletteOptions) Node {
            const core = ui.core;
            const Options = @import("../ui/commands.zig").CommandOptions(Event);
            const commands = core.arena.alloc(Options, options.commands.len) catch |err| {
                core.fail(err);
                return .empty;
            };
            for (commands, options.commands) |*to, from| to.* = .{
                .name = core.copy(from.name),
                .shortcut = if (from.shortcut.len > 0) core.copy(from.shortcut) else null,
                .enabled = from.enabled,
                .in_palette = !from.hidden,
                .in_text_fields = from.in_text_fields,
                .action = ui.eventOf(void, from.onRun).?,
            };
            return core.widget(ui.keyOf(options.key), .{}, widgets.Palette{
                .options = .{
                    .shortcut = core.copy(options.shortcut),
                    .placeholder = core.copy(options.placeholder),
                    .title = core.copy(options.title),
                    .width = options.width,
                },
                .commands = commands,
            });
        }

        pub const DialogOptions = struct {
            key: ?Key = null,
            /// The words at the top.
            title: []const u8,
            /// What is inside, in order.
            children: []const Node,
            /// Escape. Without it only the app closes the dialog.
            onDismiss: ?Click = null,
            style: Style = .{},
        };

        /// A box over the window that has to be dealt with first. Show it by
        /// putting it in the tree, and leave it out to close it.
        pub fn dialog(ui: *Self, options: DialogOptions) Node {
            return ui.make(options.key, options.style, .{ .dialog = .{
                .title = ui.core.copy(options.title),
                .dismiss = ui.eventOf(void, options.onDismiss),
                .children = ui.core.slice(Node, options.children),
            } });
        }

        pub const ListOptions = struct {
            key: ?Key = null,
            /// What screen readers call it.
            label: []const u8 = "",
            /// How many rows there are.
            count: usize,
            /// Pixels. With `measured` it is a first guess.
            row_height: f32,
            /// Each row is as high as what is in it.
            measured: bool = false,
            /// Stay at the end as rows are added, while scrolled there.
            follow_end: bool = false,
            /// One for each row, when they differ and are known.
            heights: []const f32 = &.{},
            /// Kept in sight when it changes.
            selected: ?usize = null,
            /// Gets the rows in sight when those change, to load more.
            onVisible: ?*const fn (*Root, data_mod.ListRange) void = null,
            /// Makes the row at a position. Give it a key when rows can move.
            row: *const fn (*const Root, *Self, usize) Node,
            style: Style = .{},
        };

        /// Any number of rows, of which only those in sight are made. Give it
        /// a height, or `grow`.
        pub fn list(ui: *Self, options: ListOptions) Node {
            const Call = struct {
                fn make(rows: node.Rows, core: *Core, index: usize) Node {
                    const f: *const fn (*const Root, *Self, usize) Node =
                        @ptrFromInt(rows.function);
                    const target: *Root = @ptrCast(@alignCast(rows.target));
                    var inner: Self = .{ .core = core, .target = target };
                    return f(target, &inner, index);
                }
            };
            return ui.make(options.key, options.style, .{ .list = .{
                .label = ui.core.copy(options.label),
                .count = options.count,
                .row_height = options.row_height,
                .measured = options.measured,
                .follow_end = options.follow_end,
                .heights = ui.core.slice(f32, options.heights),
                .selected = options.selected,
                .visible = ui.eventOf(data_mod.ListRange, options.onVisible),
                .rows = .{
                    .target = ui.target,
                    .function = @intFromPtr(options.row),
                    .make = Call.make,
                },
            } });
        }

        pub const WindowControlsOptions = struct {
            /// How big the buttons are.
            size: enum { regular, compact } = .regular,
        };

        /// Minimise, maximise and close, for `titleBar`. Empty when the
        /// desktop draws them itself.
        pub fn windowControls(ui: *Self, options: WindowControlsOptions) Node {
            if (!ui.core.draws_frame) return .empty;
            return ui.make(null, .{}, .{ .controls = .{ .compact = options.size == .compact } });
        }

        // ---- from the other files, each with its options there ----
        //
        // Methods, not `pub const card = Surfaces.card`: for those, editors (ZLS)
        // complete the first parameter, `ui`, in place of the options.

        const Controls = controls_mod.Controls(Self, Root);
        /// A row of tabs with the content of the chosen one under it.
        pub fn tabs(ui: *Self, options: TabsOptions) Node {
            return Controls.tabs(ui, options);
        }

        /// A few options side by side, one of them chosen.
        pub fn segmented(ui: *Self, options: SegmentedOptions) Node {
            return Controls.segmented(ui, options);
        }

        /// Radio buttons that belong together.
        pub fn radioGroup(ui: *Self, options: RadioGroupOptions) Node {
            return Controls.radioGroup(ui, options);
        }

        /// A button that stays pressed until it is pressed again, such as Bold.
        pub fn toggleButton(ui: *Self, options: ToggleButtonOptions) Node {
            return Controls.toggleButton(ui, options);
        }

        /// A field to search with, and a button that empties it.
        pub fn search(ui: *Self, options: SearchOptions) Node {
            return Controls.search(ui, options);
        }

        /// A text field that offers ways to finish what is being typed.
        pub fn autocomplete(ui: *Self, options: AutocompleteOptions) Node {
            return Controls.autocomplete(ui, options);
        }

        /// A slider with two thumbs: a price from and to.
        pub fn rangeSlider(ui: *Self, options: RangeSliderOptions) Node {
            return Controls.rangeSlider(ui, options);
        }

        /// A month of days to choose from, with buttons for other months.
        pub fn calendar(ui: *Self, options: CalendarOptions) Node {
            return Controls.calendar(ui, options);
        }

        /// A button with the chosen day on it that opens a `calendar`.
        pub fn datePicker(ui: *Self, options: DatePickerOptions) Node {
            return Controls.datePicker(ui, options);
        }

        /// Sliders and a field for a colour.
        pub fn colorPicker(ui: *Self, options: ColorPickerOptions) Node {
            return Controls.colorPicker(ui, options);
        }

        /// Where the user is, from the top down, to go back up with.
        pub fn breadcrumb(ui: *Self, options: BreadcrumbOptions) Node {
            return Controls.breadcrumb(ui, options);
        }

        /// Buttons for the pages of something long.
        pub fn pagination(ui: *Self, options: PaginationOptions) Node {
            return Controls.pagination(ui, options);
        }

        /// How far along something with several steps is.
        pub fn steps(ui: *Self, options: StepsOptions) Node {
            return Controls.steps(ui, options);
        }

        /// Words that lead somewhere.
        pub fn link(ui: *Self, options: LinkOptions) Node {
            return Controls.link(ui, options);
        }

        /// A caption above a control, with help or what is wrong below it.
        pub fn field(ui: *Self, options: FieldOptions) Node {
            return Controls.field(ui, options);
        }

        pub const TabsOptions = Controls.TabsOptions;
        pub const SegmentedOptions = Controls.SegmentedOptions;
        pub const RadioGroupOptions = Controls.RadioGroupOptions;
        pub const ToggleButtonOptions = Controls.ToggleButtonOptions;
        pub const SearchOptions = Controls.SearchOptions;
        pub const AutocompleteOptions = Controls.AutocompleteOptions;
        pub const RangeSliderOptions = Controls.RangeSliderOptions;
        pub const CalendarOptions = Controls.CalendarOptions;
        pub const DatePickerOptions = Controls.DatePickerOptions;
        pub const ColorPickerOptions = Controls.ColorPickerOptions;
        pub const BreadcrumbOptions = Controls.BreadcrumbOptions;
        pub const PaginationOptions = Controls.PaginationOptions;
        pub const StepsOptions = Controls.StepsOptions;
        pub const LinkOptions = Controls.LinkOptions;
        pub const FieldOptions = Controls.FieldOptions;

        const Surfaces = surfaces_mod.Surfaces(Self, Root);
        /// A raised box for things that belong together.
        pub fn card(ui: *Self, options: CardOptions) Node {
            return Surfaces.card(ui, options);
        }

        /// A word or number on a small coloured pill.
        pub fn badge(ui: *Self, options: BadgeOptions) Node {
            return Surfaces.badge(ui, options);
        }

        /// A round picture of someone, or their initials.
        pub fn avatar(ui: *Self, options: AvatarOptions) Node {
            return Surfaces.avatar(ui, options);
        }

        /// A message across the top of what it is about.
        pub fn banner(ui: *Self, options: BannerOptions) Node {
            return Surfaces.banner(ui, options);
        }

        /// What to show where there is nothing to show yet.
        pub fn emptyState(ui: *Self, options: EmptyStateOptions) Node {
            return Surfaces.emptyState(ui, options);
        }

        /// A box that opens beside a button. It opens and closes by itself.
        pub fn popover(ui: *Self, options: PopoverOptions) Node {
            return Surfaces.popover(ui, options);
        }

        /// A question over the window. Show it by putting it in the tree.
        pub fn confirm(ui: *Self, options: ConfirmOptions) Node {
            return Surfaces.confirm(ui, options);
        }

        /// A panel from the edge of the window. Show it by putting it in the
        /// tree, and leave it out to close it.
        pub fn sheet(ui: *Self, options: SheetOptions) Node {
            return Surfaces.sheet(ui, options);
        }

        /// Two parts with a line between them to drag.
        pub fn split(ui: *Self, options: SplitOptions) Node {
            return Surfaces.split(ui, options);
        }

        /// How much is done, as a ring.
        pub fn progressRing(ui: *Self, options: ProgressRingOptions) Node {
            return Surfaces.progressRing(ui, options);
        }

        /// Something is being done.
        pub fn spinner(ui: *Self, options: SpinnerOptions) Node {
            return Surfaces.spinner(ui, options);
        }

        /// A square button with a mark and no words.
        pub fn iconButton(ui: *Self, options: IconButtonOptions) Node {
            return Surfaces.iconButton(ui, options);
        }

        /// As `accordion`, but it opens and closes by itself, for when the app
        /// has no use for whether it is open.
        pub fn disclosure(ui: *Self, options: DisclosureOptions) Node {
            return Surfaces.disclosure(ui, options);
        }

        /// A key as it looks on a keyboard. `ui.keyHint("Ctrl")`.
        pub fn keyHint(ui: *Self, name: []const u8) Node {
            return Surfaces.keyHint(ui, name);
        }

        pub const CardOptions = Surfaces.CardOptions;
        pub const BadgeOptions = Surfaces.BadgeOptions;
        pub const AvatarOptions = Surfaces.AvatarOptions;
        pub const BannerOptions = Surfaces.BannerOptions;
        pub const EmptyStateOptions = Surfaces.EmptyStateOptions;
        pub const PopoverOptions = Surfaces.PopoverOptions;
        pub const ConfirmOptions = Surfaces.ConfirmOptions;
        pub const SheetOptions = Surfaces.SheetOptions;
        pub const SplitOptions = Surfaces.SplitOptions;
        pub const ProgressRingOptions = Surfaces.ProgressRingOptions;
        pub const SpinnerOptions = Surfaces.SpinnerOptions;
        pub const IconButtonOptions = Surfaces.IconButtonOptions;
        pub const DisclosureOptions = Surfaces.DisclosureOptions;

        const Many = data_mod.Data(Self, Root);
        /// Children in columns and rows. A child says with its style how many
        /// it covers (`colSpan`, `rowSpan`) or where it sits (`at`).
        pub fn grid(ui: *Self, options: GridOptions) Node {
            return Many.grid(ui, options);
        }

        /// Rows and columns with titles, for any number of rows. Give it a
        /// height, or `grow`.
        pub fn table(ui: *Self, options: TableOptions) Node {
            return Many.table(ui, options);
        }

        /// What `TableOptions.row` returns.
        pub fn tableRow(ui: *Self, options: TableRowOptions) Node {
            return Many.tableRow(ui, options);
        }

        /// Cells that scroll both ways, of which only those in sight are made:
        /// a spreadsheet.
        pub fn cells(ui: *Self, options: CellsOptions) Node {
            return Many.cells(ui, options);
        }

        /// A short list the arrow keys and typed letters move in. Its children
        /// are `listItem`s. For a long one see `list`.
        pub fn listBox(ui: *Self, options: ListBoxOptions) Node {
            return Many.listBox(ui, options);
        }

        /// Things in things. Its children are `treeItem`s.
        pub fn tree(ui: *Self, options: ListBoxOptions) Node {
            return Many.tree(ui, options);
        }

        /// A row of buttons the arrow keys move in, as one stop for Tab.
        pub fn toolbar(ui: *Self, options: ListBoxOptions) Node {
            return Many.toolbar(ui, options);
        }

        pub fn listItem(ui: *Self, options: ListItemOptions) Node {
            return Many.listItem(ui, options);
        }

        pub fn treeItem(ui: *Self, options: TreeItemOptions) Node {
            return Many.treeItem(ui, options);
        }

        /// Makes its content something to choose, as a `listItem` is, for
        /// cards in a grid. The key is that of the content.
        pub fn selectable(ui: *Self, options: SelectableOptions) Node {
            return Many.selectable(ui, options);
        }

        /// A list whose children can be dragged to another place in it, or to
        /// another list of the same group. Alt and the arrow keys do the same.
        /// Give the children keys.
        pub fn dropList(ui: *Self, options: DropListOptions) Node {
            return Many.dropList(ui, options);
        }

        /// A paragraph of words that do not all look the same.
        pub fn richText(ui: *Self, options: RichTextOptions) Node {
            return Many.richText(ui, options);
        }

        /// A part that looks different in little room than in much. It goes by
        /// the room it gets and not by the size of the window.
        pub fn adaptive(ui: *Self, options: AdaptiveOptions) Node {
            return Many.adaptive(ui, options);
        }

        /// Dots that fly: sparks, snow, confetti.
        pub fn particles(ui: *Self, options: ParticlesOptions) Node {
            return Many.particles(ui, options);
        }

        /// A box whose background is drawn by a shader.
        pub fn material(ui: *Self, options: MaterialOptions) Node {
            return Many.material(ui, options);
        }

        pub const MaterialOptions = Many.MaterialOptions;
        pub const GridOptions = Many.GridOptions;
        pub const TableOptions = Many.TableOptions;
        pub const TableRowOptions = Many.TableRowOptions;
        pub const CellsOptions = Many.CellsOptions;
        pub const ListBoxOptions = Many.ListBoxOptions;
        pub const ListItemOptions = Many.ListItemOptions;
        pub const TreeItemOptions = Many.TreeItemOptions;
        pub const SelectableOptions = Many.SelectableOptions;
        pub const DropListOptions = Many.DropListOptions;
        pub const Span = Many.Span;
        pub const RichTextOptions = Many.RichTextOptions;
        pub const AdaptiveOptions = Many.AdaptiveOptions;
        pub const ParticlesOptions = Many.ParticlesOptions;

        // ---- putting parts together ----

        /// A component with state of its own, held by the app: its `view` is
        /// called with a `UI` of its own type, and its handlers get it.
        pub fn component(ui: *Self, part: anytype) Node {
            const Part = @typeInfo(@TypeOf(part)).pointer.child;
            // The app owns the part and hands out a const view of it here.
            const target: *Part = @constCast(part);
            const core = ui.core;
            core.owners.append(core.arena, .of(target)) catch |err| core.fail(err);
            var inner: UI(Part) = .{ .core = core, .target = target };
            return part.view(&inner);
        }

        /// What the theme says about one of the app's own components, from the
        /// `.custom` of its file, as a style to build on:
        /// `.style = ui.style(.track_card).p(2)`. A state or part of it is a
        /// longer path: `ui.style(.{ .track_card, .playing })`.
        ///
        /// The names are those of the `Custom` struct the app declares, see
        /// `Theme.of`.
        pub fn style(_: *Self, comptime path: anytype) Style {
            if (!@hasDecl(Root, "Custom")) {
                @compileError(@typeName(Root) ++ " needs a `pub const Custom`, see Theme.of");
            }
            const from = struct {
                fn from(current: *const Theme) Style {
                    return theme_mod.pathStyle(current.custom(Root.Custom), path);
                }
            }.from;
            return .fromTheme(from);
        }

        /// Another theme for a part of the window: a dark side bar, a preview.
        ///
        /// ```zig
        /// ui.theme(.{ .theme = &dark, .content = sidebar.view(ui) })
        /// ```
        pub fn theme(ui: *Self, options: ThemeOptions) Node {
            var element = (options.content.element orelse return .empty).*;
            // One inside another: the inner one was there first and stays.
            if (element.theme != null) return options.content;
            const kept = ui.core.arena.create(Theme) catch |err| {
                ui.core.fail(err);
                return .empty;
            };
            kept.* = options.theme.*;
            element.theme = kept;
            ui.core.themed = true;
            return ui.core.again(element);
        }

        /// The same node under another key, for a row of a list.
        pub fn keyed(ui: *Self, key: Key, child: Node) Node {
            var element = (child.element orelse return child).*;
            element.key = ui.keyOf(key);
            return ui.core.again(element);
        }

        /// Words shown when the pointer rests on `child`.
        pub fn tip(ui: *Self, words: []const u8, child: Node) Node {
            var element = (child.element orelse return child).*;
            element.tip = ui.core.copy(words);
            return ui.core.again(element);
        }

        /// A handler with its first values filled in, for when several controls
        /// share one: `.onClick = ui.bind(open, project.id)`. Give several as
        /// `.{ a, b }`. What the control sends comes last. Values are copied
        /// and may take 32 bytes, so bind an id or a pointer, not the thing.
        /// The function may return an error, see `attempt`.
        pub fn bind(
            ui: *Self,
            comptime f: anytype,
            args: anytype,
        ) event_mod.Binding(Root, f, @TypeOf(args)).Pointer {
            const Binding = event_mod.Binding(Root, f, @TypeOf(args));
            return @ptrCast(@alignCast(ui.register(Binding.event(ui.target, args))));
        }

        fn register(ui: *Self, event_: Event) *const event_mod.Bound {
            const core = ui.core;
            const bound = core.arena.create(event_mod.Bound) catch |err| {
                core.fail(err);
                return &event_mod.Bound.nothing;
            };
            bound.* = .{ .event = event_ };
            core.bound.put(core.gpa, @intFromPtr(bound), &bound.event) catch |err| core.fail(err);
            return bound;
        }

        /// A handler that can fail, as one that cannot:
        /// `.onClick = UI.attempt(save)`. The error goes to the app's
        /// `pub fn onError(self, err: anyerror) void`, or else to the log.
        pub fn attempt(comptime f: anytype) Attempt(f) {
            const params = @typeInfo(@TypeOf(f)).@"fn".param_types;
            return if (params.len == 1) struct {
                fn call(target: *Root) void {
                    f(target) catch |err| event_mod.report(target, err);
                }
            }.call else struct {
                fn call(target: *Root, value: params[1].?) void {
                    f(target, value) catch |err| event_mod.report(target, err);
                }
            }.call;
        }

        fn Attempt(comptime f: anytype) type {
            const params = @typeInfo(@TypeOf(f)).@"fn".param_types;
            return Handler(if (params.len == 1) void else params[1].?);
        }

        // ---- inside ----

        /// Used by the files the rest of `UI` is in.
        pub inline fn make(ui: *Self, key: ?Key, look: Style, kind: node.Kind) Node {
            return ui.core.make(.{ .key = ui.keyOf(key), .style = look, .kind = kind });
        }

        fn makeField(ui: *Self, key: ?Key, look: Style, options: node.Field) Node {
            const kept = ui.core.room(node.Field) orelse return .empty;
            kept.* = options;
            return ui.make(key, look, .{ .field = kept });
        }

        pub fn keyOf(ui: *Self, key: ?Key) ?@import("../ui/ids.zig").Key {
            return key_mod.encode(ui.core.arena, key orelse return null) catch |err| {
                ui.core.fail(err);
                return null;
            };
        }

        fn eventOf(ui: *Self, comptime Value: type, handler: ?Handler(Value)) ?Event {
            return ui.core.eventOf(Root, Value, ui.target, handler);
        }

        fn shortcutsOf(ui: *Self, list_: []const Shortcut) []const node.Shortcut {
            const out = ui.core.arena.alloc(node.Shortcut, list_.len) catch |err| {
                ui.core.fail(err);
                return &.{};
            };
            for (out, list_) |*to, from| to.* = .{
                .combo = ui.fmt("{s}{s}{s}{s}{s}", .{
                    if (from.ctrl) "Ctrl+" else "",
                    if (from.shift) "Shift+" else "",
                    if (from.alt) "Alt+" else "",
                    if (from.super) "Super+" else "",
                    keyName(from.key),
                }),
                .event = ui.eventOf(void, from.onPress).?,
                .repeats = from.repeats,
            };
            return out;
        }
    };
}

/// A key as a shortcut's text has it. Keys no shortcut can have give a name
/// the engine reports.
fn keyName(key: keys.Key) []const u8 {
    return switch (key) {
        .arrow_up => "Up",
        .arrow_down => "Down",
        .arrow_left => "Left",
        .arrow_right => "Right",
        .page_up => "PageUp",
        .page_down => "PageDown",
        .minus => "-",
        .equals => "=",
        .left_bracket => "[",
        .right_bracket => "]",
        .comma => ",",
        .period => ".",
        .slash => "/",
        else => {
            const name = @tagName(key);
            for ([_][]const u8{ "key_", "digit_" }) |prefix| {
                if (std.mem.startsWith(u8, name, prefix)) return name[prefix.len..];
            }
            return name;
        },
    };
}

/// Options that depend on the type of one of them come as `anytype`. This
/// still reports a misspelt one.
fn only(comptime Options: type, comptime known: []const []const u8) void {
    for (@typeInfo(Options).@"struct".field_names) |name| {
        for (known) |k| {
            if (std.mem.eql(u8, k, name)) break;
        } else @compileError("no option is called ." ++ name);
    }
}

/// What a theme says about the parts of `UI.accordion`.
const Accordion = struct {
    fn header(theme: *const Theme) Style {
        return theme.look(theme.components.accordion.header);
    }

    fn content(theme: *const Theme) Style {
        return theme.look(theme.components.accordion.content);
    }

    fn mark(theme: *const Theme) Style {
        const wanted = theme.components.accordion.indicator;
        const plain: Style = .{};
        return plain.sizePx(wanted.size.?).fg(wanted.foreground.?);
    }

    fn opened(theme: *const Theme) Style {
        const wanted = theme.components.accordion.indicator;
        return mark(theme).rotate(wanted.expanded.rotation.?);
    }
};
