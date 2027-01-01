//! What an app looks like unless it says otherwise. A theme is plain data, so
//! it fits in a `.zon` file:
//!
//! ```zig
//! const base: zer0.Theme = @import("themes/base.zon");
//! const dark = base.with(@import("themes/dark.zon"));
//! ```
//!
//! `colors`, `fonts`, `spacing`, `radius`, `typography`, `shadows` and
//! `transitions` are the app's design tokens: they say what the names in
//! `s.p(4).rounded(.lg).fg(.primary)` stand for. `components` says how each
//! widget uses them, and `custom` how the app's own components do.
//!
//! Every field may be left out. What a theme does not say comes from zer0's
//! own, `light` or `dark`.
const std = @import("std");
const core = @import("../core/root.zig");
const ui = @import("../ui/root.zig");
const merge = @import("merge.zig").merge;
const color = @import("color.zig");
const style = @import("style.zig");
const source = @import("source.zig");
const event = @import("event.zig");

const Rgba = core.color.Rgba;
const ThemeColor = color.ThemeColor;
const Style = style.Style;

// ---- tokens ----

/// Each `0xrrggbb`. Styles name them: `s.bg(.surface).fg(.muted)`.
pub const Colors = struct {
    /// Behind everything.
    background: ?u24 = null,
    /// What stands out from it: a side bar, a card, a field.
    surface: ?u24 = null,
    border: ?u24 = null,

    primary: ?u24 = null,
    secondary: ?u24 = null,

    text: ?u24 = null,
    /// Text that matters less.
    muted: ?u24 = null,

    success: ?u24 = null,
    warning: ?u24 = null,
    danger: ?u24 = null,

    pub fn get(self: Colors, role: ThemeColor) u24 {
        return switch (role) {
            inline .background,
            .surface,
            .border,
            .primary,
            .secondary,
            .text,
            .muted,
            .success,
            .warning,
            .danger,
            => |tag| @field(self, @tagName(tag)) orelse @field(light.colors, @tagName(tag)).?,
            else => unreachable,
        };
    }
};

/// Installed fonts, or those of `Application.Options.fonts`, by name.
pub const Fonts = struct {
    sans: []const u8 = "",
    mono: []const u8 = "",
    serif: []const u8 = "",
};

/// Pixels for `s.rounded(.lg)`. `.none` and `.full` are always the same.
pub const Radii = struct {
    xs: ?f32 = null,
    sm: ?f32 = null,
    md: ?f32 = null,
    lg: ?f32 = null,
    xl: ?f32 = null,
    xl2: ?f32 = null,
    xl3: ?f32 = null,
};

/// Pixels for `s.text(.lg)`.
pub const Typography = struct {
    xs: ?f32 = null,
    sm: ?f32 = null,
    base: ?f32 = null,
    lg: ?f32 = null,
    xl: ?f32 = null,
    xl2: ?f32 = null,
    xl3: ?f32 = null,
    xl4: ?f32 = null,
    xl5: ?f32 = null,
    xl6: ?f32 = null,
};

pub const ShadowLook = struct {
    x: ?f32 = null,
    y: ?f32 = null,
    blur: ?f32 = null,
    spread: ?f32 = null,
    /// `0xrrggbbaa`: a shadow is always see-through.
    color: ?u32 = null,

    fn toDrop(self: ShadowLook) ?style.Drop {
        if (std.meta.eql(self, ShadowLook{})) return null;
        return .{
            .x = self.x orelse 0,
            .y = self.y orelse 0,
            .blur = self.blur orelse 0,
            .spread = self.spread orelse 0,
            .color = self.color orelse 0x00000030,
        };
    }
};

/// For `s.shadow(.md)`.
pub const Shadows = struct {
    sm: ShadowLook = .{},
    md: ShadowLook = .{},
    lg: ShadowLook = .{},
    xl: ShadowLook = .{},
};

pub const Transition = struct {
    /// Milliseconds.
    duration: ?f32 = null,
    easing: ?style.Easing = null,
};

/// For `s.transition(.snappy)` and the `.transition` of a component.
pub const Transitions = struct {
    fast: Transition = .{},
    snappy: Transition = .{},
    smooth: Transition = .{},
    slow: Transition = .{},
};

/// The text everything starts from.
pub const Defaults = struct {
    font: ?source.Family = null,
    font_size: ?style.TextSize = null,
    foreground: ?ThemeColor = null,
};

// ---- looks ----

/// Room inside, in pixels. An edge goes before `x` and `y`, and those before
/// `all`.
pub const Padding = struct {
    all: ?f32 = null,
    x: ?f32 = null,
    y: ?f32 = null,
    top: ?f32 = null,
    right: ?f32 = null,
    bottom: ?f32 = null,
    left: ?f32 = null,

    /// See `merge`.
    pub fn yield(self: *Padding, patch: Padding) void {
        if (patch.all != null) self.* = .{};
        if (patch.x != null) {
            self.left = null;
            self.right = null;
        }
        if (patch.y != null) {
            self.top = null;
            self.bottom = null;
        }
    }

    fn edges(self: Padding) style.Edges {
        const x = self.x orelse self.all;
        const y = self.y orelse self.all;
        return .{
            .top = pixels(self.top orelse y),
            .right = pixels(self.right orelse x),
            .bottom = pixels(self.bottom orelse y),
            .left = pixels(self.left orelse x),
        };
    }

    fn pixels(n: ?f32) ?style.Space {
        return .{ .px = n orelse return null };
    }
};

pub const BorderLook = struct { width: ?f32 = null, color: ?ThemeColor = null };

pub const FontLook = struct {
    family: ?source.Family = null,
    size: ?style.TextSize = null,
    weight: ?style.Weight = null,
};

/// A line around something, `offset` pixels away from it.
pub const RingLook = struct {
    width: ?f32 = null,
    color: ?ThemeColor = null,
    offset: ?f32 = null,
};

/// What a state changes: hover, focus, or one of the app's own.
pub const LookState = struct {
    background: ?ThemeColor = null,
    foreground: ?ThemeColor = null,
    border: BorderLook = .{},
    ring: RingLook = .{},
    opacity: ?f32 = null,
    scale: ?f32 = null,

    fn toPaint(self: LookState) style.Paint {
        return .{
            .background = self.background,
            .foreground = self.foreground,
            .border = self.border.color,
            .ring = if (self.ring.color) |c| .{
                .width = self.ring.width orelse 2,
                .color = c,
                .offset = self.ring.offset orelse 0,
            } else null,
            .opacity = self.opacity,
            .scale = self.scale,
        };
    }
};

/// How one kind of thing looks. Sizes are logical pixels.
pub const Look = struct {
    background: ?ThemeColor = null,
    foreground: ?ThemeColor = null,
    border: BorderLook = .{},
    padding: Padding = .{},
    gap: ?f32 = null,
    width: ?f32 = null,
    height: ?f32 = null,
    radius: ?style.Radius = null,
    shadow: ShadowLook = .{},
    font: FontLook = .{},
    opacity: ?f32 = null,
    hover: LookState = .{},
    selected: LookState = .{},
    active: LookState = .{},
    /// While the keyboard is on it.
    focus: LookState = .{},
    disabled: LookState = .{},
    transition: ?style.Motion = null,

    pub fn toStyle(self: Look) Style {
        return .{
            .layout = .{
                .padding = self.padding.edges(),
                .gap = if (self.gap) |n| .{ .px = n } else null,
                .width = if (self.width) |n| .{ .px = n } else null,
                .height = if (self.height) |n| .{ .px = n } else null,
                .radius = if (self.radius) |name| .{ .name = name } else null,
                .border_width = self.widestBorder(),
                .shadow = if (self.shadow.toDrop()) |drop| .{ .value = drop } else null,
            },
            .letters = .{
                .face = if (self.font.family) |family| .system(family) else null,
                .size = if (self.font.size) |name| .{ .name = name } else null,
                .weight = self.font.weight,
            },
            .paint = .{
                .background = self.background,
                .foreground = self.foreground,
                .border = self.border.color,
                .opacity = self.opacity,
            },
            .states = .{
                .hover = self.hover.toPaint(),
                .selected = self.selected.toPaint(),
                .active = self.active.toPaint(),
                .focus = self.focus.toPaint(),
                .disabled = self.disabled.toPaint(),
            },
            .motion = if (self.transition) |name| .{ .name = name } else null,
        };
    }

    /// A border is as wide in every state, so that nothing moves when one
    /// shows: as the widest of them.
    fn widestBorder(self: Look) ?f32 {
        var widest = self.border.width;
        inline for (.{ "hover", "selected", "active", "focus", "disabled" }) |name| {
            if (@field(self, name).border.width) |n| widest = @max(widest orelse 0, n);
        }
        return widest;
    }
};

/// A `Look` with more in it: the parts of a component, or states of its own.
///
/// ```zig
/// track_card: zer0.LookWith(struct { playing: zer0.LookState = .{} }) = .{},
/// ```
pub fn LookWith(comptime More: type) type {
    return Joined(Look, More);
}

/// A struct with the fields of both.
fn Joined(comptime A: type, comptime B: type) type {
    const a = @typeInfo(A).@"struct";
    const b = @typeInfo(B).@"struct";
    const n = a.field_names.len;
    const m = b.field_names.len;
    const Attributes = std.lang.Type.Struct.FieldAttributes;
    const types: [n + m]type = a.field_types[0..n].* ++ b.field_types[0..m].*;
    const attrs: [n + m]Attributes = a.field_attrs[0..n].* ++ b.field_attrs[0..m].*;
    return @Struct(.auto, null, a.field_names ++ b.field_names, &types, &attrs);
}

/// The fields `To` and `from` both have.
fn convert(comptime To: type, from: anytype) To {
    var out: To = .{};
    inline for (@typeInfo(To).@"struct".field_names) |name| {
        if (@hasField(@TypeOf(from), name)) @field(out, name) = @field(from, name);
    }
    return out;
}

fn styleOf(look: anytype) Style {
    if (@TypeOf(look) == LookState) return .{ .paint = look.toPaint() };
    return convert(Look, look).toStyle();
}

// ---- components ----

/// How much a button stands out. `bare` has no look of its own.
pub const Variant = enum { primary, secondary, ghost, outline, destructive, bare };

/// How large a button or field is.
pub const ControlSize = enum { sm, md, lg };

const Sizes = struct { sm: Look = .{}, md: Look = .{}, lg: Look = .{} };

pub const Components = struct {
    button: LookWith(struct {
        /// On top of the rest, by what `.variant` says.
        variants: struct {
            primary: Look = .{},
            secondary: Look = .{},
            ghost: Look = .{},
            outline: Look = .{},
            destructive: Look = .{},
        } = .{},
        /// On top of that, by what `.size` says.
        sizes: Sizes = .{},
    }) = .{},
    /// Lines and areas to type in.
    input: LookWith(struct {
        sizes: Sizes = .{},
        /// The text of an empty one.
        placeholder: struct {
            foreground: ?ThemeColor = null,
            weight: ?style.Weight = null,
        } = .{},
        /// The line where typing goes.
        caret: struct { color: ?ThemeColor = null, width: ?f32 = null } = .{},
        /// Behind text that is selected.
        selection: struct { background: ?ThemeColor = null, opacity: ?f32 = null } = .{},
    }) = .{},
    text: Look = .{},
    number: Look = .{},
    divider: struct { color: ?ThemeColor = null, thickness: ?f32 = null } = .{},
    select: Look = .{},
    slider: struct {
        track: struct {
            height: ?f32 = null,
            background: ?ThemeColor = null,
            radius: ?style.Radius = null,
        } = .{},
        fill: struct { background: ?ThemeColor = null } = .{},
        thumb: struct {
            size: ?f32 = null,
            background: ?ThemeColor = null,
            border: BorderLook = .{},
            radius: ?style.Radius = null,
            hover: struct { scale: ?f32 = null } = .{},
            active: struct { scale: ?f32 = null } = .{},
        } = .{},
    } = .{},
    /// A switch.
    toggle: struct {
        /// While it is off.
        track: struct { background: ?ThemeColor = null } = .{},
        /// While it is on.
        fill: struct { background: ?ThemeColor = null } = .{},
        thumb: struct { background: ?ThemeColor = null } = .{},
    } = .{},
    /// Radio buttons too.
    checkbox: struct {
        border: struct { color: ?ThemeColor = null } = .{},
        fill: struct { background: ?ThemeColor = null } = .{},
        mark: struct { foreground: ?ThemeColor = null } = .{},
    } = .{},
    progress: struct {
        track: struct {
            height: ?f32 = null,
            background: ?ThemeColor = null,
            radius: ?style.Radius = null,
        } = .{},
        fill: struct { background: ?ThemeColor = null } = .{},
    } = .{},
    scrollbar: struct {
        track: struct { background: ?ThemeColor = null } = .{},
        thumb: struct { background: ?ThemeColor = null } = .{},
    } = .{},
    accordion: struct {
        header: Look = .{},
        content: Look = .{},
        indicator: struct {
            size: ?f32 = null,
            foreground: ?ThemeColor = null,
            /// Degrees it is turned while open.
            expanded: struct { rotation: ?f32 = null } = .{},
        } = .{},
    } = .{},
    dialog: Look = .{},
};

// ---- the theme ----

/// A theme over a theme over a theme: how often `with` can add to `custom`.
const max_layers = 8;

/// The looks of the app's own components, of a type only the app knows.
const Layer = extern struct {
    type: event.TypeId,
    looks: *const anyopaque,
    read: *const anyopaque,

    /// A theme holds its layers as bytes: `@import` takes no type with other
    /// pointers in it, even in a field the file does not have.
    const Packed = []const u8;

    fn pack(self: *const Layer) Packed {
        return @as([*]const u8, @ptrCast(self))[0..@sizeOf(Layer)];
    }

    fn unpack(from: Packed) *const Layer {
        return @ptrCast(@alignCast(from.ptr));
    }

    fn of(comptime Custom: type, looks: *const Custom) Layer {
        return .{
            .type = event.typeId(Custom),
            .looks = looks,
            .read = @ptrCast(Theme.reader(Custom)),
        };
    }
};

const Problems = std.zon.parse.Diagnostics;
const Reader = fn (std.mem.Allocator, [:0]const u8, *Problems) ReadError!Theme;
pub const ReadError = error{ OutOfMemory, ParseZon };

pub const Theme = struct {
    name: []const u8 = "",
    author: []const u8 = "",
    /// Which of zer0's own themes it starts from. Told from the background
    /// when left out.
    appearance: ?enum { light, dark } = null,

    colors: Colors = .{},
    fonts: Fonts = .{},
    /// Pixels in one step: what the 4 in `s.p(4)` counts.
    spacing: ?f32 = null,
    radius: Radii = .{},
    typography: Typography = .{},
    shadows: Shadows = .{},
    transitions: Transitions = .{},
    defaults: Defaults = .{},
    components: Components = .{},

    /// What `of` made of `custom`, the lowest first.
    layers: [max_layers]Layer.Packed = @splat(&.{}),

    /// This theme with everything `patch` sets on top, however deep:
    /// `light.with(.{ .components = .{ .button = .{ .radius = .sm } } })`.
    pub fn with(self: Theme, patch: Theme) Theme {
        @setEvalBranchQuota(100_000);
        return merge(self, patch);
    }

    /// With zer0's own theme under it, so that nothing is left out.
    pub fn complete(self: Theme) Theme {
        return (if (self.isDark()) dark else light).with(self);
    }

    pub fn isDark(self: *const Theme) bool {
        if (self.appearance) |appearance| return appearance == .dark;
        const c = Rgba.hex(self.colors.background orelse return false);
        return 0.2126 * c.r + 0.7152 * c.g + 0.0722 * c.b < 0.5;
    }

    // ---- the app's own components ----

    /// A theme file with a `.custom` for the app's own components. `Custom`
    /// has a field for each:
    ///
    /// ```zig
    /// const Custom = struct {
    ///     track_card: zer0.LookWith(struct { playing: zer0.LookState = .{} }) = .{},
    ///     player_bar: zer0.LookWith(struct { progress: zer0.Look = .{} }) = .{},
    /// };
    /// const base = zer0.Theme.of(Custom, @import("themes/base.zon"));
    /// const dark = base.with(@import("themes/dark.zon"));
    /// ```
    ///
    /// See `UI.style` for how a component gets at its own.
    pub fn of(comptime Custom: type, comptime file: File(Custom)) Theme {
        const kept = struct {
            const looks: Custom = file.custom;
            const layer: Layer = .of(Custom, &looks);
        };
        return fromFile(file, &kept.layer);
    }

    /// What a `.zon` file can hold: a theme, and `Custom` as its `custom`.
    pub fn File(comptime Custom: type) type {
        return Joined(Plain, struct { custom: Custom = .{} });
    }

    fn fromFile(file: anytype, layer: *const Layer) Theme {
        var out = convert(Theme, file);
        out.layers[0] = layer.pack();
        return out;
    }

    /// Everything the themes under this one say about the app's components.
    pub fn custom(self: *const Theme, comptime Custom: type) Custom {
        var out: Custom = .{};
        for (self.layers) |packed_layer| {
            if (packed_layer.len == 0) break;
            const layer: *const Layer = .unpack(packed_layer);
            if (layer.type != event.typeId(Custom)) continue;
            const more: *const Custom = @ptrCast(@alignCast(layer.looks));
            out = merge(out, more.*);
        }
        return out;
    }

    /// Read a theme from the text of a `.zon` file. It lives as long as
    /// `arena`. `over` is the theme it will go on top of, whose `custom` it may
    /// then have too. `Application.loadTheme` does all of this.
    pub fn parse(
        arena: std.mem.Allocator,
        text: [:0]const u8,
        over: *const Theme,
        problems: *Problems,
    ) ReadError!Theme {
        const read: *const Reader = if (over.layers[0].len > 0)
            @ptrCast(Layer.unpack(over.layers[0]).read)
        else
            reader(struct {});
        return read(arena, text, problems);
    }

    fn reader(comptime Custom: type) *const Reader {
        return struct {
            fn read(
                arena: std.mem.Allocator,
                text: [:0]const u8,
                problems: *Problems,
            ) ReadError!Theme {
                @setEvalBranchQuota(1_000_000);
                const file = try std.zon.parse.fromSlice(File(Custom), .{
                    .gpa = arena,
                    .arena = arena,
                    .source = text,
                    .diagnostics = problems,
                });
                const kept = try arena.create(struct { custom: Custom, layer: Layer });
                kept.custom = file.custom;
                kept.layer = .of(Custom, &kept.custom);
                return fromFile(file, &kept.layer);
            }
        }.read;
    }

    // ---- looking things up, in a complete theme ----

    pub fn step(self: *const Theme) f32 {
        return self.spacing.?;
    }

    /// Pixels for a name of `radius` or `typography`.
    pub fn measure(self: *const Theme, comptime scale: []const u8, name: anytype) f32 {
        const all = &@field(self, scale);
        return switch (name) {
            inline else => |tag| {
                const own = @tagName(tag);
                if (@hasField(@TypeOf(all.*), own)) return @field(all, own).?;
                return if (tag == .full) 9999 else 0;
            },
        };
    }

    pub fn drop(self: *const Theme, depth: style.Shadow) ?style.Drop {
        return switch (depth) {
            .none => null,
            inline else => |tag| @field(self.shadows, @tagName(tag)).toDrop(),
        };
    }

    pub fn timing(self: *const Theme, motion: style.Motion) style.Timing {
        return switch (motion) {
            .none => .{ .duration = 0 },
            inline else => |tag| timing: {
                const own = @field(self.transitions, @tagName(tag));
                break :timing .{ .duration = own.duration.?, .easing = own.easing.? };
            },
        };
    }

    /// The style of a component without variants, or of a part of one.
    pub fn look(self: *const Theme, which: anytype) Style {
        return styleOf(which).resolved(self);
    }

    pub fn buttonLook(self: *const Theme, variant: Variant, size: ControlSize) Style {
        const button = &self.components.button;
        const own = switch (variant) {
            .bare => return .{},
            inline else => |tag| styleOf(@field(button.variants, @tagName(tag))),
        };
        var out = styleOf(button.*).with(own).with(sizeOf(button.sizes, size));
        if (out.paint.foreground == null) if (out.paint.background) |c| {
            out.paint.foreground = c.readable(self);
        };
        return out.resolved(self);
    }

    pub fn inputLook(self: *const Theme, size: ControlSize) Style {
        const input = self.components.input;
        return styleOf(input).with(sizeOf(input.sizes, size)).resolved(self);
    }

    fn sizeOf(sizes: Sizes, size: ControlSize) Style {
        return switch (size) {
            inline else => |tag| styleOf(@field(sizes, @tagName(tag))),
        };
    }

    /// The same for the widgets the engine draws by itself.
    pub fn tokens(self: *const Theme) [token_count]ui.style_tokens.TokenDef {
        const c = &self.components;
        const on = c.toggle.fill.background.?;
        const thumb = c.toggle.thumb.background orelse on.readable(self);
        const check = c.checkbox.fill.background.?;
        const mark = c.checkbox.mark.foreground orelse check.readable(self);
        const selection = c.input.selection;
        // A menu on a surface, and what the pointer is over in it.
        const raised = Rgba.lerp(self.rgba(.surface), self.rgba(.text), 0.06);
        const colors = [_]struct { ui.ids.StyleTokenId, Rgba }{
            .{ builtin.background, self.rgba(.background) },
            .{ builtin.surface, self.rgba(.surface) },
            .{ builtin.surface_raised, raised },
            .{ builtin.foreground, self.rgba(.text) },
            .{ builtin.muted_foreground, self.rgba(.muted) },
            .{ builtin.text_disabled, self.rgba(.muted).alpha(0.7) },
            .{ builtin.subtle_border, self.rgba(.border) },
            .{ builtin.focus_ring, self.rgba(.primary) },
            .{ builtin.accent, self.rgba(.primary) },
            .{ builtin.accent_hover, Rgba.lerp(self.rgba(.primary), self.rgba(.text), 0.1) },
            .{ builtin.accent_press, Rgba.lerp(self.rgba(.primary), self.rgba(.text), 0.2) },
            .{ builtin.on_accent, self.rgba(ThemeColor.readable(.primary, self)) },
            .{ builtin.danger, self.rgba(.danger) },
            .{ builtin.success, self.rgba(.success) },
            .{ builtin.warning, self.rgba(.warning) },
            .{ builtin.input_bg, self.rgba(c.input.background orelse .background) },
            .{ builtin.track_bg, self.rgba(.border) },
            .{ builtin.stripe, self.rgba(.surface).alpha(0.5) },
            .{ builtin.placeholder, self.rgba(c.input.placeholder.foreground.?) },
            .{ builtin.caret, self.rgba(c.input.caret.color.?) },
            .{
                builtin.selection,
                self.rgba(selection.background.?.alpha(selection.opacity.?)),
            },
            .{ builtin.slider_track, self.rgba(c.slider.track.background.?) },
            .{ builtin.slider_fill, self.rgba(c.slider.fill.background.?) },
            .{ builtin.slider_thumb, self.rgba(c.slider.thumb.background.?) },
            .{ builtin.slider_thumb_border, self.rgba(c.slider.thumb.border.color.?) },
            .{ builtin.switch_track, self.rgba(c.toggle.track.background.?) },
            .{ builtin.switch_on, self.rgba(on) },
            .{ builtin.switch_thumb, self.rgba(thumb) },
            .{ builtin.check_border, self.rgba(c.checkbox.border.color.?) },
            .{ builtin.check_on, self.rgba(check) },
            .{ builtin.check_mark, self.rgba(mark) },
            .{ builtin.progress_track, self.rgba(c.progress.track.background.?) },
            .{ builtin.progress_fill, self.rgba(c.progress.fill.background.?) },
            .{ builtin.scrollbar_track, self.rgba(c.scrollbar.track.background.?) },
            .{ builtin.scrollbar_thumb, self.rgba(c.scrollbar.thumb.background.?) },
        };
        comptime std.debug.assert(token_count == colors.len + 2);

        var out: [token_count]ui.style_tokens.TokenDef = undefined;
        for (out[0..colors.len], colors) |*def, pair| {
            def.* = .{ .id = pair[0], .value = .{ .color = pair[1] } };
        }
        out[colors.len] = .{
            .id = builtin.corner_radius,
            .value = .{ .length = self.radius.md.? },
            .impact = .metrics,
        };
        out[colors.len + 1] = .{
            .id = builtin.caret_width,
            .value = .{ .length = c.input.caret.width.? },
        };
        return out;
    }

    fn rgba(self: *const Theme, which: ThemeColor) Rgba {
        return which.resolve(self);
    }
};

const builtin = ui.style_tokens.builtin_tokens;
const token_count = 37;

/// A theme as a file has it: all but `layers`.
const Plain = plain: {
    const info = @typeInfo(Theme).@"struct";
    const n = info.field_names.len - 1;
    std.debug.assert(std.mem.eql(u8, info.field_names[n], "layers"));
    break :plain @Struct(
        .auto,
        null,
        info.field_names[0..n],
        info.field_types[0..n],
        info.field_attrs[0..n],
    );
};

/// The style `path` leads to: a field, or several, each inside the one before.
pub fn pathStyle(looks: anytype, comptime path: anytype) Style {
    const names = comptime namesOf(path);
    comptime var Here = @TypeOf(looks);
    inline for (names) |name| {
        if (!@hasField(Here, name)) {
            @compileError("the theme's .custom has no ." ++ name ++ " there");
        }
        Here = @FieldType(Here, name);
    }
    return styleOf(switch (names.len) {
        1 => @field(looks, names[0]),
        2 => @field(@field(looks, names[0]), names[1]),
        3 => @field(@field(@field(looks, names[0]), names[1]), names[2]),
        else => @compileError("a path has one to three names"),
    });
}

fn namesOf(comptime path: anytype) []const []const u8 {
    if (@typeInfo(@TypeOf(path)) == .enum_literal) return &.{@tagName(path)};
    var names: []const []const u8 = &.{};
    for (path) |one| names = names ++ [_][]const u8{@tagName(one)};
    return names;
}

/// The background as a window is cleared with it.
pub fn backdropOf(theme: *const Theme, transparent: bool) @import("../scene/root.zig").color_space.LinearPremul {
    if (transparent) return .{ .r = 0, .g = 0, .b = 0, .a = 0 };
    const c = core.color.toLinear(ThemeColor.background.resolve(theme));
    return .{ .r = c.r, .g = c.g, .b = c.b, .a = 1 };
}

// ---- zer0's own ----

/// What windows use unless told otherwise. It is complete: every token and
/// component has a value.
pub const light: Theme = .{
    .name = "zer0 light",
    .appearance = .light,
    .colors = .{
        .background = 0xffffff,
        .surface = 0xf4f4f5,
        .border = 0xe4e4e7,
        .primary = 0x6366f1,
        .secondary = 0x8b5cf6,
        .text = 0x18181b,
        .muted = 0x71717a,
        .success = 0x16a34a,
        .warning = 0xd97706,
        .danger = 0xdc2626,
    },
    .spacing = 4,
    .radius = .{ .xs = 2, .sm = 4, .md = 8, .lg = 12, .xl = 16, .xl2 = 20, .xl3 = 24 },
    .typography = .{
        .xs = 11,
        .sm = 13,
        .base = 15,
        .lg = 18,
        .xl = 22,
        .xl2 = 28,
        .xl3 = 36,
        .xl4 = 44,
        .xl5 = 56,
        .xl6 = 72,
    },
    .shadows = .{
        .sm = .{ .y = 1, .blur = 3, .color = 0x0000001f },
        .md = .{ .y = 3, .blur = 8, .color = 0x00000024 },
        .lg = .{ .y = 8, .blur = 20, .color = 0x00000029 },
        .xl = .{ .y = 16, .blur = 40, .color = 0x00000033 },
    },
    .transitions = .{
        .fast = .{ .duration = 80, .easing = .ease_out },
        .snappy = .{ .duration = 150, .easing = .ease_out },
        .smooth = .{ .duration = 240, .easing = .ease_in_out },
        .slow = .{ .duration = 400, .easing = .ease_in_out },
    },
    .defaults = .{ .font = .sans, .font_size = .sm, .foreground = .text },
    .components = .{
        .button = .{
            .gap = 8,
            .radius = .md,
            .font = .{ .weight = .medium },
            .hover = .{ .opacity = 0.9 },
            .active = .{ .scale = 0.97 },
            .focus = .{ .ring = .{ .width = 2, .color = .primary, .offset = 2 } },
            .disabled = .{ .opacity = 0.45 },
            .transition = .snappy,
            .variants = .{
                .primary = .{ .background = .primary },
                .secondary = .{
                    .background = .surface,
                    .foreground = .text,
                    .border = .{ .width = 1, .color = .border },
                },
                .ghost = .{
                    .background = .transparent,
                    .foreground = .text,
                    .hover = .{ .background = .surface, .opacity = 1 },
                },
                .outline = .{
                    .background = .transparent,
                    .foreground = .text,
                    .border = .{ .width = 1, .color = .border },
                    .hover = .{ .background = .surface, .opacity = 1 },
                },
                .destructive = .{ .background = .danger },
            },
            .sizes = .{
                .sm = .{ .height = 28, .padding = .{ .x = 10 }, .font = .{ .size = .xs } },
                .md = .{ .height = 36, .padding = .{ .x = 16 } },
                .lg = .{ .height = 44, .padding = .{ .x = 22 }, .font = .{ .size = .base } },
            },
        },
        .input = .{
            .background = .background,
            .foreground = .text,
            .border = .{ .width = 1, .color = .border },
            .padding = .{ .x = 12, .y = 8 },
            .radius = .md,
            .focus = .{ .border = .{ .color = .primary } },
            .disabled = .{ .background = .surface, .foreground = .muted },
            .transition = .fast,
            .sizes = .{
                .sm = .{ .height = 28, .padding = .{ .x = 8 }, .font = .{ .size = .xs } },
                .md = .{ .height = 36 },
                .lg = .{ .height = 44, .font = .{ .size = .base } },
            },
            .placeholder = .{ .foreground = .muted, .weight = .regular },
            .caret = .{ .color = .primary, .width = 1.5 },
            .selection = .{ .background = .primary, .opacity = 0.3 },
        },
        .divider = .{ .color = .border, .thickness = 1 },
        .select = .{
            .background = .background,
            .foreground = .text,
            .border = .{ .width = 1, .color = .border },
            .height = 36,
            .radius = .md,
        },
        .slider = .{
            .track = .{ .height = 6, .background = .border, .radius = .full },
            .fill = .{ .background = .primary },
            .thumb = .{
                .size = 16,
                .background = .white,
                .border = .{ .width = 2, .color = .primary },
                .radius = .full,
                .hover = .{ .scale = 1.15 },
                .active = .{ .scale = 0.95 },
            },
        },
        .toggle = .{
            .track = .{ .background = .border },
            .fill = .{ .background = .primary },
        },
        .checkbox = .{
            .border = .{ .color = .border },
            .fill = .{ .background = .primary },
        },
        .progress = .{
            .track = .{ .height = 8, .background = .border, .radius = .full },
            .fill = .{ .background = .primary },
        },
        .scrollbar = .{
            .track = .{ .background = .transparent },
            .thumb = .{ .background = .muted },
        },
        .accordion = .{
            .header = .{
                .padding = .{ .all = 12 },
                .radius = .md,
                .gap = 8,
                .font = .{ .weight = .medium },
                .hover = .{ .background = .surface },
                .focus = .{ .ring = .{ .width = 2, .color = .primary } },
                .transition = .snappy,
            },
            .content = .{ .padding = .{ .x = 12, .y = 12 }, .gap = 8 },
            .indicator = .{
                .size = 14,
                .foreground = .muted,
                .expanded = .{ .rotation = 90 },
            },
        },
        .dialog = .{
            .background = .background,
            .border = .{ .width = 1, .color = .border },
            .padding = .{ .all = 20 },
            .gap = 12,
            .radius = .lg,
        },
    },
};

/// As `light`, for a dark room.
pub const dark: Theme = light.with(.{
    .name = "zer0 dark",
    .appearance = .dark,
    .colors = .{
        .background = 0x18181b,
        .surface = 0x27272a,
        .border = 0x3f3f46,
        .text = 0xfafafa,
        .muted = 0xa1a1aa,
        .success = 0x22c55e,
        .warning = 0xeab308,
        .danger = 0xef4444,
    },
});

const t = std.testing;

test "a theme fills in what it leaves out, from light or from dark" {
    const plain: Theme = .{ .colors = .{ .background = 0x101010, .primary = 0x336699 } };
    const whole = plain.complete();
    try t.expect(plain.isDark() and whole.isDark() and !light.isDark());
    try t.expectEqual(0x336699, whole.colors.primary.?);
    try t.expectEqual(dark.colors.text.?, whole.colors.text.?);
    try t.expectEqual(0xf4f4f5, (Theme{}).complete().colors.surface.?);
    _ = whole.tokens();
}

test "a patch changes only what it names, however deep" {
    const sharp = comptime light.with(.{ .components = .{ .button = .{
        .radius = .sm,
        .focus = .{ .ring = .{ .offset = 0 } },
    } } });
    const look = sharp.buttonLook(.primary, .md);
    try t.expectEqual(4, look.layout.radius.?.px);
    try t.expectEqual(0.97, look.states.active.scale.?);
    try t.expectEqual(2, look.states.focus.ring.?.width);
    try t.expectEqual(0, look.states.focus.ring.?.offset);
}

test "the later of two ways to give padding wins" {
    const all = light.with(.{ .components = .{
        .dialog = .{ .padding = .{ .all = 7, .left = 1 } },
    } });
    const padding = all.look(all.components.dialog).layout.padding;
    try t.expectEqual(7, padding.right.?.px);
    try t.expectEqual(1, padding.left.?.px);
    const sides = all.with(.{ .components = .{ .dialog = .{ .padding = .{ .x = 9 } } } });
    const wide = sides.look(sides.components.dialog).layout.padding;
    try t.expectEqual(9, wide.left.?.px);
    try t.expectEqual(7, wide.top.?.px);
}

test "variants and sizes go on top of the button, and a size over a variant" {
    const theme = light.with(.{ .components = .{ .button = .{
        .font = .{ .weight = .bold },
        .variants = .{ .destructive = .{ .background = .warning, .gap = 50 } },
        .sizes = .{ .sm = .{ .height = 20 } },
    } } });
    const large = theme.buttonLook(.destructive, .lg);
    try t.expectEqual(50, large.layout.gap.?.px);
    try t.expectEqual(44, large.layout.height.?.px);
    try t.expectEqual(ThemeColor.warning, large.paint.background.?);
    const small = theme.buttonLook(.destructive, .sm);
    try t.expectEqual(20, small.layout.height.?.px);
    try t.expectEqual(10, small.layout.padding.left.?.px);
    try t.expectEqual(style.Weight.bold, small.letters.weight.?);
    try t.expectEqual(Style{}, theme.buttonLook(.bare, .lg));
}

test "text on a filled button can be read, unless the theme picks its colour" {
    const pale = light.with(.{ .colors = .{ .primary = 0xfde047 } });
    try t.expectEqual(ThemeColor.white, light.buttonLook(.primary, .md).paint.foreground.?);
    try t.expectEqual(ThemeColor.hex(0x18181b), pale.buttonLook(.primary, .md).paint.foreground.?);
    const picked = pale.with(.{ .components = .{ .button = .{
        .variants = .{ .primary = .{ .foreground = .danger } },
    } } });
    try t.expectEqual(ThemeColor.danger, picked.buttonLook(.primary, .md).paint.foreground.?);
}

const TestCustom = struct {
    track_card: LookWith(struct { playing: LookState = .{} }) = .{},
    player_bar: LookWith(struct { progress: Look = .{} }) = .{},
};

test "the looks of an app's own components, their states and parts" {
    const base = comptime light.with(.of(TestCustom, .{
        .custom = .{
            .track_card = .{
                .background = .surface,
                .radius = .lg,
                .playing = .{ .background = .primary },
            },
            .player_bar = .{ .height = 72, .progress = .{ .height = 4 } },
        },
    }));
    const night = comptime base.with(.of(TestCustom, .{
        .colors = .{ .surface = 0x111111 },
        .custom = .{ .track_card = .{ .radius = .none } },
    }));
    const day_looks = base.custom(TestCustom);
    const looks = night.custom(TestCustom);
    try t.expectEqual(.lg, day_looks.track_card.radius.?);
    try t.expectEqual(.none, looks.track_card.radius.?);
    try t.expectEqual(ThemeColor.surface, pathStyle(looks, .track_card).paint.background.?);
    const playing = pathStyle(looks, .{ .track_card, .playing });
    try t.expectEqual(ThemeColor.primary, playing.paint.background.?);
    const progress = pathStyle(looks, .{ .player_bar, .progress });
    try t.expectEqual(4, progress.layout.height.?.px);
    // A theme that knows nothing of them leaves them plain.
    try t.expectEqual(null, light.custom(TestCustom).track_card.background);
}

test "a theme is read while the app runs, with the custom of the one below" {
    var arena: std.heap.ArenaAllocator = .init(t.allocator);
    defer arena.deinit();
    const base = comptime Theme.of(TestCustom, .{
        .custom = .{ .track_card = .{ .radius = .xl } },
    });
    var problems: Problems = undefined;
    const read = try Theme.parse(arena.allocator(),
        \\.{
        \\    .name = "Mine",
        \\    .colors = .{ .background = 0x102030 },
        \\    .components = .{ .button = .{
        \\        .shadow = .{ .y = 2, .blur = 6, .color = 0x00000030 },
        \\        .variants = .{ .ghost = .{ .foreground = .indigo_600 } },
        \\    } },
        \\    .custom = .{ .track_card = .{ .foreground = .muted } },
        \\}
    , &base, &problems);
    const mine = base.with(read).complete();
    try t.expectEqualStrings("Mine", mine.name);
    const ghost = mine.buttonLook(.ghost, .md);
    try t.expectEqual(ThemeColor.indigo_600, ghost.paint.foreground.?);
    try t.expectEqual(0x00000030, ghost.layout.shadow.?.value.color);
    const card = mine.custom(TestCustom).track_card;
    try t.expectEqual(.xl, card.radius.?);
    try t.expectEqual(ThemeColor.muted, card.foreground.?);

    try t.expectError(error.ParseZon, Theme.parse(
        arena.allocator(),
        ".{ .buton = .{} }",
        &base,
        &problems,
    ));
}
