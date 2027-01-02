//! The tree a view returns, before `lower.zig` hands it to the engine. An app
//! sees only `Node`; the rest is what `UI` fills in.
const std = @import("std");
const ids = @import("../ui/ids.zig");
const View = @import("../ui/view.zig").View;
const widget = @import("../ui/widget.zig");
const behaviour = @import("behaviour.zig");
const lower = @import("lower.zig");
const props = @import("../ui/props.zig");
const canvas = @import("../ui/descriptor.zig");
const event = @import("event.zig");
const tracks = @import("../ui/grid.zig");
const Keeper = @import("keep.zig").Keeper;
const Source = @import("source.zig").Source;
const style = @import("style.zig");
const theme_mod = @import("theme.zig");
const Theme = theme_mod.Theme;

const Event = event.Event;

/// A piece of the window: what every function of `UI` returns. It is good
/// until the view it was made for returns.
pub const Node = struct {
    element: ?*Element = null,

    /// Nothing at all, for the other half of an `if`.
    pub const empty: Node = .{};
};

/// The marks `UI.icon` knows.
pub const Icon = widget.Glyph;
pub const ImageFit = props.ImageFit;

pub const Variant = theme_mod.Variant;
pub const ControlSize = theme_mod.ControlSize;

pub const Shortcut = struct { combo: []const u8, event: Event, repeats: bool };

pub const MenuEntry = struct {
    kind: enum { item, divider, heading, submenu } = .item,
    label: []const u8 = "",
    icon: ?Icon = null,
    shortcut: []const u8 = "",
    checked: ?bool = null,
    enabled: bool = true,
    danger: bool = false,
    keep_open: bool = false,
    event: ?Event = null,
    items: []const MenuEntry = &.{},
};

/// What `Core.make` makes an element of.
pub const Spec = struct {
    key: ?ids.Key = null,
    style: style.Style = .{},
    tip: []const u8 = "",
    theme: ?*const Theme = null,
    kind: Kind,
};

pub const Element = struct {
    key: ?ids.Key = null,
    /// Shared by the elements of one build that look the same: a style is
    /// large, and most are alike.
    style: *const style.Style = &style.Style.none,
    tip: []const u8 = "",
    /// For it and all inside, in place of the window's.
    theme: ?*const Theme = null,
    kind: Kind,
};

pub const Kind = union(enum) {
    box: Box,
    text: struct {
        value: []const u8,
        heading: u8 = 0,
        selectable: bool = false,
        number: bool = false,
    },
    button: Button,
    icon: struct { which: Icon, alt: []const u8 },
    divider: enum { horizontal, vertical },
    spacer,
    picture: struct {
        src: Source,
        alt: []const u8,
        fit: ImageFit,
        tint: ?style.ThemeColor,
        part: [4]f32,
    },
    canvas: struct {
        alt: []const u8,
        ctx: *anyopaque,
        draw: canvas.CanvasPaintFn,
        measure: ?canvas.CanvasMeasureFn,
        /// What tells its picture from others, when the app says so.
        version: ?u64,
        around: *@import("canvas.zig").Around,
        extras: ?*const behaviour.Extras,
    },
    controls: struct { compact: bool },
    /// Much larger than the others, and there are few.
    field: *const Field,
    check: struct {
        how: enum { toggle, checkbox, radio },
        label: []const u8,
        on: bool,
        partly: bool = false,
        enabled: bool,
        click: ?Event,
    },
    slider: struct {
        label: []const u8,
        value: f32,
        min: f32,
        max: f32,
        step: f32,
        enabled: bool,
        change: ?Event,
    },
    stepper: struct {
        label: []const u8,
        value: f64,
        min: f64,
        max: f64,
        step: f64,
        enabled: bool,
        change: ?Event,
    },
    progress: struct { label: []const u8, value: f32 },
    choice: struct {
        label: []const u8,
        options: []const []const u8,
        selected: ?usize,
        hint: []const u8,
        enabled: bool,
        change: ?Event,
    },
    menu: struct {
        label: []const u8,
        icon: ?Icon,
        alt: []const u8,
        items: []const MenuEntry,
    },
    dialog: struct { title: []const u8, dismiss: ?Event, children: []const Node },
    list: struct {
        label: []const u8,
        count: usize,
        row_height: f32,
        measured: bool,
        follow_end: bool,
        heights: []const f32,
        selected: ?usize,
        visible: ?Event,
        rows: Rows,
    },
    widget: Widget,
};

/// A control that is put together from the engine's own. Each says itself how,
/// see `widgets.zig`.
pub const Widget = struct {
    /// Of its kind, to tell it from others beside it.
    name: []const u8,
    data: *const anyopaque,
    lower: *const fn (
        *const anyopaque,
        *View(Event),
        lower.Scene,
        style.Style,
        ids.Key,
    ) anyerror!void,
    /// Whether the data of two of the same kind lower the same.
    same: *const fn (*const anyopaque, *const anyopaque) bool,
};

pub const Box = struct {
    flow: enum { col, row, stack } = .col,
    scrolls: ?props.ScrollDirection = null,
    title_bar: bool = false,
    moves_window: bool = false,
    label: []const u8 = "",
    children: []const Node = &.{},
    shortcuts: []const Shortcut = &.{},
    grid: ?*const Grid = null,
    extras: ?*const behaviour.Extras = null,
};

/// The columns and rows of a grid. The space between them is in its style.
pub const Grid = struct {
    columns: tracks.Template,
    rows: tracks.Template,
    auto_rows: []const tracks.Track,
    flow: tracks.Flow,
};

pub const Button = struct {
    label: []const u8,
    variant: Variant,
    size: ControlSize,
    enabled: bool,
    selected: bool,
    expanded: ?bool,
    busy: bool,
    tab_stop: bool,
    icon: ?Icon,
    content: ?Node,
    click: ?Event,
    extras: ?*const behaviour.Extras,
};

pub const Field = struct {
    label: []const u8,
    hint: []const u8,
    value: []const u8,
    rows: u32,
    size: ControlSize,
    password: bool,
    enabled: bool,
    read_only: bool,
    max_bytes: ?usize,
    wraps: bool,
    tab_inserts: bool,
    submit_on_enter: bool,
    change: ?Event,
    submit: ?Event,
    cancel: ?Event,
    caret: ?Event,
    up: ?Event,
    down: ?Event,
};

/// Makes the rows of a list when they come into sight, long after the view
/// returned.
pub const Rows = struct {
    target: *anyopaque,
    function: usize,
    make: *const fn (Rows, *Core, usize) Node,
};

/// Who a timer or a control belongs to. Two owners can share an address, a
/// component that is the first field of another, but not a type as well.
pub const Owner = struct {
    address: usize,
    type: event.TypeId,

    pub fn of(pointer: anytype) Owner {
        const T = @typeInfo(@TypeOf(pointer)).pointer.child;
        return .{ .address = @intFromPtr(pointer), .type = event.typeId(T) };
    }
};

/// The looks of buttons and fields worked out so far in this build. Most of
/// them are alike, and working one out takes longer than all else.
pub const Looks = struct {
    themes: [max_themes]Themed = undefined,
    len: usize = 0,
    /// Given when there are more themes than `themes` can hold.
    spare: style.Style = .{},
    spare_text: Text = undefined,

    const max_themes = 4;
    const sizes = @typeInfo(ControlSize).@"enum".field_names.len;
    const variants = @typeInfo(Variant).@"enum".field_names.len;

    const Themed = struct {
        theme: *const Theme,
        buttons: [variants][sizes]?style.Style = @splat(@splat(null)),
        inputs: [sizes]?style.Style = @splat(null),
        texts: [2]?Text = @splat(null),
    };

    pub const Text = struct {
        look: style.Style,
        /// It says nothing that takes a box around the words.
        is_bare: bool,
    };

    pub fn clear(self: *Looks) void {
        self.len = 0;
    }

    pub fn button(
        self: *Looks,
        theme: *const Theme,
        variant: Variant,
        size: ControlSize,
    ) *const style.Style {
        const themed = self.of(theme) orelse {
            self.spare = theme.buttonLook(variant, size);
            return &self.spare;
        };
        const look = &themed.buttons[@backingInt(variant)][@backingInt(size)];
        if (look.* == null) look.* = theme.buttonLook(variant, size);
        return &look.*.?;
    }

    pub fn input(self: *Looks, theme: *const Theme, size: ControlSize) *const style.Style {
        const themed = self.of(theme) orelse {
            self.spare = theme.inputLook(size);
            return &self.spare;
        };
        const look = &themed.inputs[@backingInt(size)];
        if (look.* == null) look.* = theme.inputLook(size);
        return &look.*.?;
    }

    pub fn text(self: *Looks, theme: *const Theme, number: bool) *const Text {
        const themed = self.of(theme) orelse {
            self.spare_text = textLook(theme, number);
            return &self.spare_text;
        };
        const kept = &themed.texts[@intFromBool(number)];
        if (kept.* == null) kept.* = textLook(theme, number);
        return &kept.*.?;
    }

    fn textLook(theme: *const Theme, number: bool) Text {
        const components = &theme.components;
        const look = theme.look(if (number) components.number else components.text);
        return .{
            .look = look,
            .is_bare = look.hasOnly(&.{ "letters", "paint.foreground" }),
        };
    }

    fn of(self: *Looks, theme: *const Theme) ?*Themed {
        for (self.themes[0..self.len]) |*themed| if (themed.theme == theme) return themed;
        if (self.len == max_themes) return null;
        self.themes[self.len] = .{ .theme = theme };
        self.len += 1;
        return &self.themes[self.len - 1];
    }
};

/// What one build of a view shares between all of its components.
pub const Core = struct {
    /// Lives until the next build.
    arena: std.mem.Allocator,
    keeper: *Keeper,
    theme: *const Theme,
    looks: *Looks,
    /// What `UI.bind` made, by the address that passes for its function.
    /// Goes up when colours or fonts are others, which a canvas may use.
    looks_version: u64 = 0,
    bound: std.AutoHashMapUnmanaged(usize, *const Event) = .empty,
    /// Keeps the table, which is large, from one build to the next.
    gpa: std.mem.Allocator,
    owners: std.ArrayList(Owner) = .empty,
    maximized: bool = false,
    draws_frame: bool = true,
    /// Some part of this build has a theme of its own.
    themed: bool = false,
    /// The first thing that went wrong. The build is dropped then.
    failed: ?anyerror = null,
    /// The styles kept last, newest first, for `styleOf`.
    recent: [4]?*style.Style = @splat(null),

    /// The same for a part that is made later, with memory of its own.
    pub fn within(self: *const Core, arena: std.mem.Allocator, theme: *const Theme) Core {
        return .{
            .arena = arena,
            .gpa = arena,
            .keeper = self.keeper,
            .theme = theme,
            .looks = self.looks,
            .looks_version = self.looks_version,
            .themed = self.themed,
            .maximized = self.maximized,
            .draws_frame = self.draws_frame,
        };
    }

    /// Describing a view never fails where it is written: what went wrong is
    /// kept for the end of the build.
    pub fn fail(self: *Core, err: anyerror) void {
        if (self.failed == null) self.failed = err;
    }

    pub inline fn make(self: *Core, spec: Spec) Node {
        const kept = self.room(Element) orelse return .empty;
        kept.* = .{
            .key = spec.key,
            .style = self.styleOf(&spec.style) orelse return .empty,
            .tip = spec.tip,
            .theme = spec.theme,
            .kind = spec.kind,
        };
        return .{ .element = kept };
    }

    /// A copy of an element of this build, changed.
    pub fn again(self: *Core, element: Element) Node {
        const kept = self.room(Element) orelse return .empty;
        kept.* = element;
        return .{ .element = kept };
    }

    /// `look` in this build's memory, the same copy as the elements made
    /// just before got when it is the same as theirs, as siblings tend to be.
    fn styleOf(self: *Core, look: *const style.Style) ?*const style.Style {
        const bytes = std.mem.asBytes(look);
        for (self.recent) |maybe| {
            const seen = maybe orelse break;
            if (std.mem.eql(u8, std.mem.asBytes(seen), bytes)) return seen;
        }
        const kept = self.room(style.Style) orelse return null;
        kept.* = look.*;
        std.mem.copyBackwards(?*style.Style, self.recent[1..], self.recent[0 .. self.recent.len - 1]);
        self.recent[0] = kept;
        return kept;
    }

    pub fn room(self: *Core, comptime T: type) ?*T {
        return self.arena.create(T) catch |err| {
            self.fail(err);
            return null;
        };
    }

    /// A control of `widgets.zig`, which knows how to lower itself.
    pub fn widget(
        self: *Core,
        key: ?ids.Key,
        look: style.Style,
        data: anytype,
    ) Node {
        const Data = @TypeOf(data);
        const kept = self.arena.create(Data) catch |err| {
            self.fail(err);
            return .empty;
        };
        kept.* = data;
        const Call = struct {
            fn lower(
                raw: *const anyopaque,
                v: *View(Event),
                scene: @import("lower.zig").Scene,
                resolved: style.Style,
                at: ids.Key,
            ) anyerror!void {
                const own: *const Data = @ptrCast(@alignCast(raw));
                return own.lower(v, scene, resolved, at);
            }
        };
        return self.make(.{ .key = key, .style = look, .kind = .{ .widget = .{
            .name = @typeName(Data),
            .data = kept,
            .lower = Call.lower,
            .same = @import("same.zig").widgetData(Data),
        } } });
    }

    pub fn copyAll(self: *Core, texts: []const []const u8) []const []const u8 {
        const out = self.arena.alloc([]const u8, texts.len) catch |err| {
            self.fail(err);
            return &.{};
        };
        for (out, texts) |*to, from| to.* = self.copy(from);
        return out;
    }

    /// `bind` hands out addresses that only pass for functions: those are
    /// looked up, and any other is called.
    pub fn eventOf(
        self: *Core,
        comptime Target: type,
        comptime Value: type,
        target: *Target,
        handler: ?*const event.Function(Target, Value),
    ) ?Event {
        const f = handler orelse return null;
        if (self.bound.count() > 0) {
            if (self.bound.get(@intFromPtr(f))) |bound| return bound.*;
        }
        return .of(Target, Value, target, f);
    }

    pub fn copy(self: *Core, text: []const u8) []const u8 {
        return self.slice(u8, text);
    }

    pub fn slice(self: *Core, comptime T: type, items: []const T) []const T {
        return self.arena.dupe(T, items) catch |err| {
            self.fail(err);
            return &.{};
        };
    }
};
