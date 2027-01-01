//! Typed parent-writer authoring API `View(Action)` matching spec/39-authoring.md.
//! A `View` holds an epoch stamp, a parent index, and a pointer to the active
//! `StagedTree` — no mutable ambient stack, no `end()` calls, no heap allocation
//! per description, and epoch guards catching escaped builders immediately.
const std = @import("std");
const core = @import("../core/root.zig");
const reactive = @import("../reactive/root.zig");
const ids = @import("ids.zig");
const errors = @import("errors.zig");
const source_loc = @import("source_loc.zig");
const props_mod = @import("props.zig");
const semantics_mod = @import("semantics.zig");
const descriptor = @import("descriptor.zig");
const payload = @import("payload.zig");
const style_tokens = @import("style_tokens.zig");
const widget = @import("widget.zig");
const owner_mod = @import("owner.zig");
const commands_mod = @import("commands.zig");
const widgets = @import("widgets.zig");
const rich_text = @import("rich_text.zig");
const node_input = @import("node_input.zig");
const image_source = @import("image_source.zig");
const text_field = @import("text_field.zig");

/// A property value: fixed, or bound to a cell or memo so that a change
/// updates just this property without rebuilding the view.
///
/// ```zig
/// .enabled = .val(false),
/// .enabled = .bind(self.can_reset),
/// .background = .theme(.surface),
/// ```
pub fn Input(comptime T: type) type {
    return union(enum) {
        fixed: T,
        cell: reactive.Read(T),
        themed: if (T == core.color.Rgba) ThemeColor else noreturn,

        /// A colour from the nearest enclosing `View.theme`, resolved when painting.
        pub fn theme(color: ThemeColor) @This() {
            if (T != core.color.Rgba) @compileError("only colours come from the theme");
            return .{ .themed = color };
        }

        /// A fixed value.
        pub fn val(v: T) @This() {
            return .{ .fixed = v };
        }

        /// Accepts a `Cell(T)`, `Memo(T)` or `Read(T)`.
        pub fn bind(source: anytype) @This() {
            return .{ .cell = if (@TypeOf(source) == reactive.Read(T)) source else source.readOnly() };
        }

        pub fn current(self: @This(), graph: *reactive.Graph) !T {
            return switch (self) {
                .fixed => |v| v,
                .cell => |src| src.peek(graph),
                .themed => error.ThemeColorNeedsPaint,
            };
        }
    };
}

/// `Handler(Action, T)`: which action gets a control's new value of type `T`,
/// written `.to(.name)`.
pub const Handler = payload.Handler;
pub const ThemeColor = style_tokens.ThemeColor;

/// What every container takes: size, spacing, how children are placed, and how
/// the box looks. Sizes are logical pixels; anything left out follows the
/// content.
pub const ContainerOptions = struct {
    /// Space between children.
    gap: f32 = 0,
    /// Space inside the edges. `.all(16)`, `.symmetric(16, 8)` for the sides
    /// and the ends, or each: `.{ .left = 8 }`.
    padding: ?core.geometry.Insets = null,
    /// Space outside the edges.
    margin: ?core.geometry.Insets = null,
    /// Where children sit across the direction they run in.
    align_items: ?props_mod.Align = null,
    /// As `align_items`, for this one in its parent.
    align_self: ?props_mod.Align = null,
    /// Where children sit along the direction they run in when there is room
    /// to spare.
    justify_content: ?props_mod.Justify = null,
    /// Its share of the room that is left over in its parent. 0 takes none.
    flex_grow: f32 = 0,
    /// Its share of what has to give when there is not enough room. 0 never
    /// shrinks.
    flex_shrink: ?f32 = null,
    /// The size growing and shrinking start from. With `.{ .px = 0 }`,
    /// siblings share out everything, not only what is left.
    flex_basis: ?props_mod.Length = null,
    /// Start another line when a row is full.
    flex_wrap: props_mod.FlexWrap = .no_wrap,
    /// Null takes what the content needs, or what the parent stretches it to.
    width: ?props_mod.Length = null,
    height: ?props_mod.Length = null,
    /// Limits that hold whatever else is asked for.
    min_width: ?props_mod.Length = null,
    max_width: ?props_mod.Length = null,
    min_height: ?props_mod.Length = null,
    max_height: ?props_mod.Length = null,
    /// Width divided by height, when only one of them is known.
    aspect_ratio: ?f32 = null,
    /// `.absolute` takes it out of the row or column, to be placed with
    /// `inset`.
    position: props_mod.PositionMode = .relative,
    /// Distance from the parent's edges, for `.absolute`.
    inset: ?props_mod.OptionalInsets = null,
    /// Higher is drawn later, over its siblings.
    z_index: i32 = 0,
    /// How round the corners are.
    corner_radius: f32 = 0,
    /// As `corner_radius`, each corner its own.
    corner_radii: ?core.geometry.CornerRadii = null,
    /// A line inside the edge.
    border_width: f32 = 0,
    /// The colour of that line.
    border_color: ?Input(core.color.Rgba) = null,
    /// A soft shadow of this blur, straight below. For others use `shadows`.
    shadow_radius: f32 = 0,
    /// Blurs what is behind it, for frosted glass. Needs a background that
    /// can be seen through.
    backdrop_blur: f32 = 0,
    /// Colours the blurred part.
    glass_tint: ?Input(core.color.Rgba) = null,
    /// Blurs the node and all in it.
    content_blur: f32 = 0,
    /// The fill.
    background: ?Input(core.color.Rgba) = null,
    /// 0 to 1, for the node and all in it.
    opacity: ?Input(f32) = null,
    /// Moves, scales and turns the drawing, not its place in the layout.
    /// Rotation is in radians.
    translate_x: ?Input(f32) = null,
    translate_y: ?Input(f32) = null,
    scale: ?Input(f32) = null,
    rotation: ?Input(f32) = null,
    /// Cut off children at the edges, straight or along the rounded corners.
    clip: props_mod.ClipMode = .none,
    /// Corners to clip to. 0 takes `corner_radius`.
    clip_radius: f32 = 0,
    /// Off, it takes up no room and cannot be reached, but keeps its state.
    visible: bool = true,
    /// Presses go to what is behind it.
    pointer_transparent: bool = false,
    /// The pointer over it.
    cursor: ?props_mod.CursorShape = null,
    /// Colours while the pointer is over it, it is pressed, and so on.
    states: StateStyles = .{},
    /// Milliseconds its colours take to follow a state change.
    transition_ms: f32 = 0,
    /// How it appears when it is first shown.
    enter: ?Enter = null,
    /// Opacity, offsets, scale, rotation and colours follow a new value with
    /// a curve instead of jumping.
    animate: ?motion_spec.Animate = null,
    /// How it leaves when it is removed or hidden.
    exit: ?motion_spec.Exit = null,
    /// Glide to a new place or size within its parent instead of jumping.
    animate_layout: ?motion_spec.Curve = null,
    /// A node in the next view with the same key flies from this one's place.
    transition_key: ?[]const u8 = null,
    /// Follow the pointer when dragged, and come to rest at a stop.
    drag: ?motion_spec.Drag = null,
    /// Keep a value moving while shown.
    loop: ?motion_spec.Loop = null,
    /// A value that follows the scroll area it is in: parallax, reveals.
    scroll_link: ?motion_spec.ScrollLink = null,
    /// Momentum, rubber band and resting points, for `scroll` and `scrollWith`.
    scroll_motion: ?motion_spec.ScrollMotion = null,
    /// A gradient over the background, with up to eight stops.
    gradient: ?Gradient = null,
    /// Up to four shadows, drawn in order; inset ones fall inside the box.
    shadows: []const Shadow = &.{},
    /// Squircle corners: the curve eases into the straight edge instead of
    /// meeting it at a circle's tangent.
    continuous_corners: bool = false,
    /// Tilt about the horizontal axis (top away for positive), in radians.
    rotation_x: ?Input(f32) = null,
    /// Tilt about the vertical axis (right side away for positive), in radians.
    rotation_y: ?Input(f32) = null,
    /// Distance of the viewer from the plane, in logical pixels, for
    /// `rotation_x` and `rotation_y`. Smaller is a stronger perspective.
    perspective: f32 = 800,
    /// In a window that draws its own frame: dragging this moves the window,
    /// a double click maximises it, a right click shows the window menu.
    /// Controls inside it still work.
    window_drag: bool = false,
    /// Where it sits in the `grid` it is a child of. Lines count from 1;
    /// negative ones from the end. Null lets the grid place it.
    column: ?i16 = null,
    row: ?i16 = null,
    /// How many columns and rows of the grid it covers.
    column_span: u16 = 1,
    row_span: u16 = 1,
    /// Which way its rows and text run. `inherit` takes the parent's.
    direction: props_mod.Direction = .inherit,
    /// Stay at the top edge of the scroll area it is in while its parent is in
    /// view, pushed away by the parent's end: a section header in a list.
    sticky: bool = false,
    /// For a scroll area: whether its bars always show, hide at rest, or never show.
    scrollbars: props_mod.ScrollbarMode = .always,
    /// For a scroll area: whether a notched wheel glides (true) or jumps
    /// (false). Null follows the app (`pub const smooth_wheel` on it), which
    /// jumps unless it says otherwise.
    smooth_wheel: ?bool = null,
};

pub const grid_mod = @import("grid.zig");
pub const Track = grid_mod.Track;
pub const Template = grid_mod.Template;
pub const GridPlace = grid_mod.Place;

/// A grid's tracks and spacing; the rest of its box is `container`.
pub const GridOptions = struct {
    /// The columns: `.{ .count = 3 }`, `.{ .tracks = &.{ .px(120), .fr(1) } }`,
    /// or `.autoFill(&.{ .minmax(.{ .px = 160 }, .{ .fr = 1 }) })`.
    columns: grid_mod.Template = .none,
    /// The rows, in the same way. Usually left to the content.
    rows: grid_mod.Template = .none,
    /// Size of the rows (columns) made for children past the template.
    auto_rows: []const grid_mod.Track = &.{},
    auto_columns: []const grid_mod.Track = &.{},
    /// The order children without a place fill the cells in.
    flow: grid_mod.Flow = .row,
    /// Space between columns and rows.
    gap: f32 = 0,
    /// Space between columns, and between rows. Null takes `gap`.
    column_gap: ?f32 = null,
    row_gap: ?f32 = null,
    /// Where children sit horizontally in their cells. Vertically is
    /// `container.align_items`.
    justify_items: grid_mod.ItemAlign = .stretch,
    /// The box around it: size, spacing, colours.
    container: ContainerOptions = .{},
};

/// A colour and where it is on the way, 0 to 1.
pub const GradientStop = struct {
    /// 0 at the start of the gradient, 1 at the end.
    position: f32,
    color: Input(core.color.Rgba),
};

/// A gradient fill for a container. Points are 0 to 1 across the box.
pub const Gradient = struct {
    /// Along a line, out from a point, or round it.
    kind: props_mod.GradientKind = .linear,
    /// The colours on the way, two to eight.
    stops: []const GradientStop,
    /// In 0..1 box units. Linear `(x0, y0, x1, y1)`; radial `(cx, cy, radius,
    /// 0)`; conic `(cx, cy, start_angle_radians, 0)`, clockwise from the right.
    axis: [4]f32 = .{ 0.0, 0.0, 1.0, 0.0 },
};

/// A shadow of a box. Several may be given; the first is on top.
pub const Shadow = struct {
    /// Usually see-through black.
    color: Input(core.color.Rgba) = .val(.{ .r = 0, .g = 0, .b = 0, .a = 0.35 }),
    /// How far it falls from the box.
    offset_x: f32 = 0,
    offset_y: f32 = 2,
    /// Blur radius in logical pixels, as in CSS: the Gaussian's sigma is half
    /// of it.
    blur: f32 = 8,
    /// Grows (or, negative, shrinks) the shadow's shape before blurring.
    spread: f32 = 0,
    /// Inside the box, as if it were pressed in.
    inset: bool = false,
};

/// A custom shader material, from `Application.registerMaterial` or
/// `UiRuntime.registerMaterial`.
pub const MaterialId = enum(u16) { _ };
pub const max_material_textures = 4;

pub const MaterialOptions = struct {
    /// Multiplies the material's output (premultiplied), white for none.
    tint: core.color.Rgba = core.color.Rgba.white,
    container: ContainerOptions = .{},
};

pub const max_gradient_stops = 8;
pub const max_shadows = 4;

pub const motion_spec = @import("motion_spec.zig");
pub const Animate = motion_spec.Animate;
pub const Exit = motion_spec.Exit;
pub const Pose = motion_spec.Pose;
pub const ScrollLink = motion_spec.ScrollLink;
pub const Curve = motion_spec.Curve;
pub const Ease = motion_spec.Ease;
pub const Stagger = motion_spec.Stagger;
pub const Drag = motion_spec.Drag;
pub const Loop = motion_spec.Loop;
pub const ScrollMotion = motion_spec.ScrollMotion;
pub const Particles = motion_spec.Particles;

/// Colours that replace the usual ones in one interaction state.
pub const StateStyle = struct {
    background: ?Input(core.color.Rgba) = null,
    /// Text and glyph colour, for controls that draw their own.
    foreground: ?Input(core.color.Rgba) = null,
    border: ?Input(core.color.Rgba) = null,
};

/// Colours for each state of a control or container.
pub const StateStyles = struct {
    hover: StateStyle = .{},
    pressed: StateStyle = .{},
    focused: StateStyle = .{},
    selected: StateStyle = .{},
    disabled: StateStyle = .{},
};

/// The look of one control. What is left out follows the theme.
pub const ControlStyle = struct {
    /// The fill.
    background: ?Input(core.color.Rgba) = null,
    /// Text and marks.
    foreground: ?Input(core.color.Rgba) = null,
    /// The line around it.
    border: ?Input(core.color.Rgba) = null,
    /// How wide that line is.
    border_width: ?f32 = null,
    /// Colours while the pointer is over it, it is pressed, and so on.
    states: StateStyles = .{},
    /// Milliseconds its colours take to follow a state change.
    transition_ms: f32 = 0,
};

/// Where a widget starts from when it first shows.
pub const Enter = struct {
    /// Where it starts: how much is seen, how far away, and its scale.
    opacity: f32 = 0,
    x: f32 = 0,
    y: f32 = 0,
    scale: f32 = 1,
    /// How long it takes.
    duration_ms: f32 = 140,
    /// Wait this long before moving. See `staggered`.
    delay_ms: f32 = 0,
    /// Between each pose and the next, when there are `frames`.
    ease: motion_spec.Ease = .out_cubic,
    /// Poses to pass through on the way in, at most four, in order of `at`.
    frames: []const motion_spec.Pose = &.{},

    /// The same entrance, delayed by its place in a group, so a list comes in
    /// as a wave.
    pub fn staggered(self: Enter, index: usize, count: usize, how: motion_spec.Stagger) Enter {
        var out = self;
        out.delay_ms += motion_spec.stagger(index, count, how);
        return out;
    }
};

/// Options of `View.label`.
pub const LabelOptions = struct {
    /// The kind of text, which sets its size and font.
    role: props_mod.TextRole = .body,
    /// The theme's text colour, unless set.
    color: ?Input(core.color.Rgba) = null,
    /// In logical pixels. Null takes the size of its role.
    font_size: ?f32 = null,
    /// 1 to 6 makes it a heading screen readers can jump to; `View.heading`
    /// sets it.
    heading_level: u8 = 0,
    /// What screen readers say in the place of the text.
    accessible_name: ?[]const u8 = null,
    /// Break long lines at words, or anywhere. Without it the text is one
    /// line.
    wrap: props_mod.TextWrap = .none,
    /// Where lines sit in the width of the box.
    text_align: props_mod.TextAlign = .left,
    /// Cut the text after this many lines.
    max_lines: ?usize = null,
    /// What the cut end looks like: just cut, or three dots.
    overflow: props_mod.TextOverflow = .clip,
    /// 400 is normal, 700 bold.
    weight: u16 = 400,
    /// Slanted.
    italic: bool = false,
    /// Extra space between letters, in ems: 0.05 is a twentieth of the font size. Negative tightens.
    letter_spacing: f32 = 0,
    /// From one line to the next, in font sizes.
    line_height: ?f32 = null,
    /// Also the width that wrapped text breaks at.
    max_width: ?props_mod.Length = null,
    /// A font by name. Null takes the app's first font.
    family: ?[]const u8 = null,
    /// Presses go to what is behind it, for text on something that can be
    /// pressed.
    pointer_transparent: bool = false,
    width: ?props_mod.Length = null,
    height: ?props_mod.Length = null,
    min_width: ?props_mod.Length = null,
    margin: ?core.geometry.Insets = null,
    align_self: ?props_mod.Align = null,
    flex_grow: f32 = 0,
    /// OpenType features, such as tabular figures (`tnum`) or ligatures off.
    features: []const rich_text.Feature = &.{},
    /// Variable-font axes; `wght`, `ital` and `slnt` reach the font.
    variations: []const rich_text.Variation = &.{},
    /// The text can be selected with the pointer (drag, double click for a
    /// word, triple click for the paragraph) and copied with Ctrl+C.
    selectable: bool = false,
    /// Its colour follows a new value with a curve.
    animate: ?motion_spec.Animate = null,
    /// How it appears when it is first shown.
    enter: ?Enter = null,
    /// How it leaves when it is removed.
    exit: ?motion_spec.Exit = null,
};

/// Options of `View.richText`.
pub fn RichTextOptions(comptime Action: type) type {
    return struct {
        /// The kind of text, which sets its size and font.
        role: props_mod.TextRole = .body,
        /// The theme's text colour, unless set.
        color: ?Input(core.color.Rgba) = null,
        /// In logical pixels. Null takes the size of its role.
        font_size: ?f32 = null,
        /// 400 is normal, 700 bold.
        weight: u16 = 400,
        /// Slanted.
        italic: bool = false,
        /// A font by name. Null takes the app's first font.
        family: ?[]const u8 = null,
        /// What screen readers say in the place of the text.
        accessible_name: ?[]const u8 = null,
        /// Break long lines at words, or anywhere. Without it the text is one
        /// line.
        wrap: props_mod.TextWrap = .word,
        /// Where lines sit in the width of the box.
        text_align: props_mod.TextAlign = .left,
        /// Cut the text after this many lines.
        max_lines: ?usize = null,
        /// What the cut end looks like: just cut, or three dots.
        overflow: props_mod.TextOverflow = .clip,
        max_width: ?props_mod.Length = null,
        width: ?props_mod.Length = null,
        height: ?props_mod.Length = null,
        min_width: ?props_mod.Length = null,
        margin: ?core.geometry.Insets = null,
        align_self: ?props_mod.Align = null,
        flex_grow: f32 = 0,
        /// OpenType features, such as tabular figures (`tnum`).
        features: []const rich_text.Feature = &.{},
        /// Variable-font axes.
        variations: []const rich_text.Variation = &.{},
        /// The text can be selected and copied.
        selectable: bool = false,
        /// Sent with a run's `link` text when that run is clicked.
        /// `.link = .to(.open_url)` sends `.{ .open_url = "https://…" }`.
        link: ?Handler(Action, []const u8) = null,
    };
}

/// Options of `View.number`.
pub const NumberOptions = struct {
    role: props_mod.TextRole = .number,
    font_size: ?f32 = null,
    color: ?Input(core.color.Rgba) = null,
    width: ?props_mod.Length = null,
    height: ?props_mod.Length = null,
    min_width: ?props_mod.Length = null,
    max_width: ?props_mod.Length = null,
    margin: ?core.geometry.Insets = null,
    align_self: ?props_mod.Align = null,
    flex_grow: f32 = 0,
};

/// Options of `View.button`.
pub fn ButtonOptions(comptime Action: type) type {
    return struct {
        /// The words on it.
        label: []const u8,
        /// What screen readers say in the place of the label.
        accessible_name: ?[]const u8 = null,
        /// How much it stands out.
        variant: props_mod.ButtonVariant = .primary,
        /// Off, it is greyed out and cannot be used.
        enabled: Input(bool) = .val(true),
        width: ?props_mod.Length = null,
        height: ?props_mod.Length = null,
        flex_grow: f32 = 0,
        /// How round its corners are.
        corner_radius: f32 = 8,
        /// In logical pixels.
        font_size: ?f32 = null,
        /// What it started is still going on: it cannot be pressed, and is
        /// announced as busy.
        busy: bool = false,
        /// Drawn as chosen, for one of a group.
        selected: Input(bool) = .val(false),
        /// Moves over it reach `onDragEvent` while it is held.
        draggable: bool = false,
        /// The pointer over it. Null takes the usual one.
        cursor: ?props_mod.CursorShape = null,
        /// Moves the drawing, not its place in the layout.
        offset_x: ?Input(f32) = null,
        offset_y: ?Input(f32) = null,
        /// Colours other than the theme's.
        style: ControlStyle = .{},
        /// Sent when it is pressed: a click, Space or Enter.
        activate: ?Action = null,
        /// Sent for a right click.
        secondary_activate: ?Action = null,
        /// Sent when the pointer comes over it.
        hover_enter: ?Action = null,
        /// Sent when the pointer leaves it.
        hover_leave: ?Action = null,
        min_width: ?props_mod.Length = null,
        max_width: ?props_mod.Length = null,
        margin: ?core.geometry.Insets = null,
        align_self: ?props_mod.Align = null,
        /// Let its place and colours follow new values with a curve.
        animate: ?motion_spec.Animate = null,
        /// How it appears when it is first shown.
        enter: ?Enter = null,
        /// How it leaves when it is removed.
        exit: ?motion_spec.Exit = null,
    };
}

/// What `View.interactive` sends.
pub fn InteractiveActions(comptime Action: type) type {
    return struct {
        accessible_name: ?[]const u8 = null,
        enabled: Input(bool) = .val(true),
        focusable: bool = true,
        selected: Input(bool) = .val(false),
        activate: ?Action = null,
        secondary_activate: ?Action = null,
        hover_enter: ?Action = null,
        hover_leave: ?Action = null,
        /// Sent with the stop index when a `drag` comes to rest at a stop.
        drag_settled: ?payload.Handler(Action, u32) = null,
        /// Its own pointer and key handlers, with the point in its coordinates.
        on: node_input.NodeHandlers(Action) = .{},
    };
}

pub const PointerInfo = node_input.PointerInfo;
pub const KeyInfo = node_input.KeyInfo;
pub const NodeHandlers = node_input.NodeHandlers;

/// Options of `View.checkbox`.
pub fn CheckboxOptions(comptime Action: type) type {
    return struct {
        /// The words beside it.
        label: []const u8 = "",
        /// What screen readers say in the place of the label.
        accessible_name: ?[]const u8 = null,
        /// Whether it is ticked.
        checked: Input(bool) = .val(false),
        /// Neither: a dash, for some of what it stands for.
        indeterminate: bool = false,
        /// Off, it is greyed out and cannot be used.
        enabled: Input(bool) = .val(true),
        /// Of the label, in logical pixels.
        font_size: ?f32 = null,
        /// Sent when it is pressed. The app flips its own state.
        activate: ?Action = null,
        width: ?props_mod.Length = null,
        height: ?props_mod.Length = null,
        min_width: ?props_mod.Length = null,
        max_width: ?props_mod.Length = null,
        margin: ?core.geometry.Insets = null,
        align_self: ?props_mod.Align = null,
        flex_grow: f32 = 0,
    };
}

/// Options of `View.toggleSwitch`.
pub fn SwitchOptions(comptime Action: type) type {
    return struct {
        /// The words beside it.
        label: []const u8 = "",
        /// What screen readers say in the place of the label.
        accessible_name: ?[]const u8 = null,
        /// Whether it is on.
        checked: Input(bool) = .val(false),
        /// Off, it is greyed out and cannot be used.
        enabled: Input(bool) = .val(true),
        /// Of the label, in logical pixels.
        font_size: ?f32 = null,
        /// Sent when it is pressed. The app flips its own state.
        activate: ?Action = null,
        width: ?props_mod.Length = null,
        height: ?props_mod.Length = null,
        min_width: ?props_mod.Length = null,
        max_width: ?props_mod.Length = null,
        margin: ?core.geometry.Insets = null,
        align_self: ?props_mod.Align = null,
        flex_grow: f32 = 0,
    };
}

/// Options of `View.radio`.
pub fn RadioOptions(comptime Action: type) type {
    return struct {
        /// The words beside it.
        label: []const u8 = "",
        /// What screen readers say in the place of the label.
        accessible_name: ?[]const u8 = null,
        /// Whether it is the chosen one.
        selected: Input(bool) = .val(false),
        /// Off, it is greyed out and cannot be used.
        enabled: Input(bool) = .val(true),
        /// Of the label, in logical pixels.
        font_size: ?f32 = null,
        /// Sent when it is chosen.
        activate: ?Action = null,
        width: ?props_mod.Length = null,
        height: ?props_mod.Length = null,
        min_width: ?props_mod.Length = null,
        max_width: ?props_mod.Length = null,
        margin: ?core.geometry.Insets = null,
        align_self: ?props_mod.Align = null,
        flex_grow: f32 = 0,
    };
}

/// Options of `View.slider`.
pub fn SliderOptions(comptime Action: type) type {
    return struct {
        /// What screen readers call it.
        accessible_name: ?[]const u8 = null,
        /// Where the thumb is. Bind a cell to follow it without running the
        /// view.
        value: Input(f32) = .val(0.0),
        /// The two ends.
        min: f32 = 0.0,
        max: f32 = 1.0,
        /// The values between that it can take, and how far an arrow key
        /// moves.
        step: f32 = 0.05,
        width: ?props_mod.Length = .{ .px = 180 },
        height: ?props_mod.Length = .{ .px = 28 },
        flex_grow: f32 = 0,
        /// Off, it is greyed out and cannot be used.
        enabled: Input(bool) = .val(true),
        /// `.change = .to(.volume_changed)` sends `.{ .volume_changed = value }`.
        change: ?Handler(Action, f32) = null,
        min_width: ?props_mod.Length = null,
        max_width: ?props_mod.Length = null,
        margin: ?core.geometry.Insets = null,
        align_self: ?props_mod.Align = null,
    };
}

/// Options of `View.progress`.
pub const ProgressOptions = struct {
    /// What screen readers call it.
    accessible_name: ?[]const u8 = null,
    /// 0 to 1.
    value: Input(f32) = .{ .fixed = 0.0 },
    width: ?props_mod.Length = .{ .px = 180 },
    height: ?props_mod.Length = .{ .px = 8 },
    flex_grow: f32 = 0,
    /// How round the ends are.
    corner_radius: f32 = 4,
    /// The part that is done.
    color: ?Input(core.color.Rgba) = null,
    /// The part that is not.
    track_color: ?Input(core.color.Rgba) = null,
    min_width: ?props_mod.Length = null,
    max_width: ?props_mod.Length = null,
    margin: ?core.geometry.Insets = null,
    align_self: ?props_mod.Align = null,
};

/// Options of `View.tab`.
pub fn TabOptions(comptime Action: type) type {
    return struct {
        /// The words on it.
        label: []const u8,
        /// What screen readers say in the place of the label.
        accessible_name: ?[]const u8 = null,
        /// Whether its panel is the one shown.
        selected: Input(bool) = .val(false),
        /// Off, it is greyed out and cannot be used.
        enabled: Input(bool) = .val(true),
        /// In logical pixels.
        font_size: ?f32 = null,
        /// Sent when it is chosen.
        activate: ?Action = null,
        width: ?props_mod.Length = null,
        height: ?props_mod.Length = null,
        min_width: ?props_mod.Length = null,
        max_width: ?props_mod.Length = null,
        margin: ?core.geometry.Insets = null,
        align_self: ?props_mod.Align = null,
        flex_grow: f32 = 0,
    };
}

/// Options of `View.divider`.
pub const DividerOptions = struct {
    axis: props_mod.DividerAxis = .horizontal,
    thickness: f32 = 1.0,
    color: ?Input(core.color.Rgba) = null,
    margin: ?core.geometry.Insets = null,
};

/// Options of `View.badge`.
pub const BadgeOptions = struct {
    /// What it says by its colour.
    variant: props_mod.BadgeVariant = .neutral,
    /// In logical pixels.
    font_size: f32 = 12.0,
    /// How round its corners are.
    corner_radius: f32 = 10.0,
    width: ?props_mod.Length = null,
    height: ?props_mod.Length = null,
    min_width: ?props_mod.Length = null,
    max_width: ?props_mod.Length = null,
    margin: ?core.geometry.Insets = null,
    align_self: ?props_mod.Align = null,
    flex_grow: f32 = 0,
};

/// Where an image comes from: a file, bytes in memory or a texture of the
/// app's own. See `image_source.Source`.
pub const ImageSource = image_source.Source;

/// Options of `View.image`.
pub const ImageOptions = struct {
    /// The box it is drawn in. With one of the two, or none, the picture's
    /// own proportions fill in the rest.
    width: ?props_mod.Length = null,
    height: ?props_mod.Length = null,
    flex_grow: f32 = 0,
    /// Rounds the picture's corners.
    corner_radius: f32 = 0,
    /// As `corner_radius`, each corner its own.
    corner_radii: ?core.geometry.CornerRadii = null,
    /// How the image fills the box: stretched (`fill`), whole and
    /// letterboxed (`contain`), cropped to fill (`cover`), at its own size
    /// (`none`), or contained but never enlarged (`scale_down`). The corners
    /// round the drawn picture.
    fit: props_mod.ImageFit = .fill,
    /// Where a picture that does not fill the box sits: 0 start, 0.5 middle,
    /// 1 end, on each axis.
    alignment: [2]f32 = .{ 0.5, 0.5 },
    /// How it is enlarged: smoothly, or with hard pixels for pixel art.
    sampling: enum { linear, nearest } = .linear,
    /// Multiplies the picture's colours. White, which changes nothing, unless set.
    tint: ?Input(core.color.Rgba) = null,
    /// Use only the picture's shape, filled with `tint` or else the theme's
    /// text colour: for icons of one colour. Not for `.texture` sources.
    mask: bool = false,
    /// The part of the texture to show, as for a sprite sheet.
    source_uv: core.geometry.Rect = core.geometry.Rect.init(0, 0, 1, 1),
    /// Shown while the image loads and when it cannot be shown. Defaults to
    /// the theme's raised surface.
    placeholder: ?Input(core.color.Rgba) = null,
    /// Draw a warning mark over the placeholder when the image failed.
    show_error: bool = true,
    /// Squircle corners for `corner_radius`.
    continuous_corners: bool = false,
    /// What it shows. Without one, screen readers skip it.
    accessible_name: ?[]const u8 = null,
    /// Presses go to what is behind it.
    pointer_transparent: bool = false,
    min_width: ?props_mod.Length = null,
    max_width: ?props_mod.Length = null,
    margin: ?core.geometry.Insets = null,
    align_self: ?props_mod.Align = null,
};

/// Options of `View.gradient`.
pub const GradientOptions = struct {
    kind: props_mod.GradientKind = .linear,
    start_color: Input(core.color.Rgba) = .val(core.color.Rgba.transparent),
    end_color: Input(core.color.Rgba) = .val(core.color.Rgba.transparent),
    /// More than two colours; replaces `start_color` and `end_color`.
    stops: []const GradientStop = &.{},
    /// Optional 3rd & 4th corner colors when `kind == .mesh` (clockwise: start=TL, end=TR, extra_a=BR, extra_b=BL).
    extra_a: ?Input(core.color.Rgba) = null,
    extra_b: ?Input(core.color.Rgba) = null,
    /// Normalized gradient geometry: linear `(x0, y0, x1, y1)`, radial `(cx, cy, radius, 0)`,
    /// conic `(cx, cy, start_angle_radians, 0)`.
    axis: [4]f32 = .{ 0.0, 0.0, 1.0, 0.0 },
    container: ContainerOptions = .{},
};

/// Options of `View.canvasWith`.
pub const CanvasOptions = struct {
    width: ?props_mod.Length = null,
    height: ?props_mod.Length = null,
    flex_grow: f32 = 0,
    /// Rounds the background.
    corner_radius: f32 = 0,
    /// Painted behind what the app paints.
    background: ?Input(core.color.Rgba) = null,
    /// What it shows, for screen readers. Needed unless it is decoration.
    accessible_name: []const u8 = "",
    /// Handed to the functions below, usually the app.
    ctx: ?*anyopaque = null,
    /// Fills the `PaintList`, each time a frame is drawn. It must not change
    /// state.
    paint_fn: ?descriptor.CanvasPaintFn = null,
    /// The size it takes where `width` or `height` is not set, given the
    /// width there is when that is known, and `ctx`. Asked again when
    /// `revision` changes.
    measure_fn: ?descriptor.CanvasMeasureFn = null,
    /// Change it when the size from `measure_fn` would be another.
    revision: u32 = 0,
    /// As long as it is the same, what was painted is kept. Null paints with
    /// every frame.
    version: ?u64 = null,
    /// What it is to a screen reader, such as `.image` for a chart.
    role: semantics_mod.Role = .canvas,
    /// What answers the pointer: the whole box, or only what was painted
    /// (fills, strokes, images and rectangles, inside their clips).
    hit: enum { bounds, painted } = .bounds,
    /// Decides instead, given the point in canvas coordinates and `ctx`.
    hit_fn: ?descriptor.CanvasHitFn = null,
    /// Presses go to what is behind it.
    pointer_transparent: bool = false,
    min_width: ?props_mod.Length = null,
    max_width: ?props_mod.Length = null,
    margin: ?core.geometry.Insets = null,
    align_self: ?props_mod.Align = null,
};

/// Options of `View.control`.
pub fn ControlOptions(comptime Action: type) type {
    return struct {
        behavior: props_mod.ControlBehavior = .button,
        name: ?[]const u8 = null,
        enabled: Input(bool) = .val(true),
        busy: bool = false,
        checked: Input(bool) = .val(false),
        selected: Input(bool) = .val(false),
        focusable: bool = true,
        activate: ?Action = null,
        width: ?props_mod.Length = null,
        height: ?props_mod.Length = null,
        min_width: ?props_mod.Length = null,
        max_width: ?props_mod.Length = null,
        margin: ?core.geometry.Insets = null,
        align_self: ?props_mod.Align = null,
        flex_grow: f32 = 0,
    };
}

/// Options of `View.textField`.
pub fn TextFieldOptions(comptime Action: type) type {
    return struct {
        /// Shown while it is empty.
        placeholder: []const u8 = "",
        /// What it is for, when no `formField` around it says so.
        accessible_name: ?[]const u8 = null,
        /// Off, it is greyed out and cannot be used.
        enabled: Input(bool) = .val(true),
        /// The text can be selected and copied, not changed.
        read_only: bool = false,
        /// Shows dots, and keeps the text off the clipboard.
        password: bool = false,
        /// The most it holds, in bytes of UTF-8.
        max_bytes: ?usize = null,
        width: ?props_mod.Length = null,
        height: ?props_mod.Length = null,
        /// In logical pixels.
        font_size: ?f32 = null,
        /// A font by name. Null takes the app's first font.
        family: ?[]const u8 = null,
        /// What it holds the first time it is shown. After that the field
        /// keeps its own text.
        initial_text: []const u8 = "",
        /// Keep the field showing this text. Pass what `change` last sent to
        /// let the user type, or something else to correct them.
        value: ?[]const u8 = null,
        /// Colours other than the theme's.
        style: ControlStyle = .{},
        /// `.change = .to(.query_changed)` sends `.{ .query_changed = text }`.
        /// The text is borrowed: copy it if it must outlive `onAction`.
        change: ?Handler(Action, []const u8) = null,
        /// Sends where the caret is when it or the selection moves, once per
        /// frame, and when the field first shows. For line and column numbers.
        caret: ?Handler(Action, text_field.TextCaret) = null,
        /// Optional typed action fired on `Enter` when IME is NOT composing.
        submit: ?Action = null,
        /// Optional typed action fired on `Escape` when IME is NOT composing.
        cancel: ?Action = null,
        /// Optional typed actions for `Up`/`Down` list navigation while editing.
        arrow_up: ?Action = null,
        arrow_down: ?Action = null,
        min_width: ?props_mod.Length = null,
        max_width: ?props_mod.Length = null,
        margin: ?core.geometry.Insets = null,
        align_self: ?props_mod.Align = null,
        flex_grow: f32 = 0,
    };
}

/// Options of `View.textArea`.
pub fn TextAreaOptions(comptime Action: type) type {
    return struct {
        /// Shown while it is empty.
        placeholder: []const u8 = "",
        /// What it is for, when no `formField` around it says so.
        accessible_name: ?[]const u8 = null,
        /// Off, it is greyed out and cannot be used.
        enabled: Input(bool) = .val(true),
        /// The text can be selected and copied, not changed.
        read_only: bool = false,
        /// The most it holds, in bytes of UTF-8.
        max_bytes: ?usize = null,
        /// Lines shown before the text scrolls; sets the height unless
        /// `height` is given.
        rows: u32 = 4,
        /// From one line to the next, in font sizes.
        line_height: ?f32 = null,
        /// Wrap long lines at the width. Off, they scroll sideways.
        wrap: bool = true,
        /// Tab types a tab character instead of moving focus (Ctrl+Tab and
        /// Shift+Tab still move focus).
        tab_inserts: bool = false,
        /// Enter sends `submit` and Shift+Enter breaks the line, as in a chat
        /// box. Off, Enter breaks the line and Ctrl+Enter sends `submit`.
        submit_on_enter: bool = false,
        width: ?props_mod.Length = null,
        height: ?props_mod.Length = null,
        /// In logical pixels.
        font_size: ?f32 = null,
        /// A font by name. Null takes the app's first font.
        family: ?[]const u8 = null,
        /// What it holds the first time it is shown. After that the field
        /// keeps its own text.
        initial_text: []const u8 = "",
        /// Keep the area showing this text, as `TextFieldOptions.value`.
        value: ?[]const u8 = null,
        /// Colours other than the theme's.
        style: ControlStyle = .{},
        /// Sends the whole text after each edit, borrowed for `onAction`.
        change: ?Handler(Action, []const u8) = null,
        /// Sends where the caret is when it or the selection moves, once per
        /// frame, and when the field first shows. For line and column numbers.
        caret: ?Handler(Action, text_field.TextCaret) = null,
        /// Sent by Ctrl+Enter, or Enter with `submit_on_enter`.
        submit: ?Action = null,
        /// Sent by Escape.
        cancel: ?Action = null,
        min_width: ?props_mod.Length = null,
        max_width: ?props_mod.Length = null,
        margin: ?core.geometry.Insets = null,
        align_self: ?props_mod.Align = null,
        flex_grow: f32 = 0,
    };
}

/// Options of `View.icon`.
pub const IconOptions = struct {
    name: ?[]const u8 = null,
    tint: ?Input(core.color.Rgba) = null,
    decorative: bool = true,
    width: ?props_mod.Length = null,
    height: ?props_mod.Length = null,
    min_width: ?props_mod.Length = null,
    max_width: ?props_mod.Length = null,
    margin: ?core.geometry.Insets = null,
    align_self: ?props_mod.Align = null,
    flex_grow: f32 = 0,
};

/// Options of `View.glyph`.
pub const GlyphOptions = struct {
    size: f32 = 16,
    color: ?Input(core.color.Rgba) = null,
    accessible_name: ?[]const u8 = null,
    margin: ?core.geometry.Insets = null,
    align_self: ?props_mod.Align = null,
};

/// Options of `View.iconButton`.
pub fn IconButtonOptions(comptime Action: type) type {
    return struct {
        /// The mark on it.
        glyph: widget.Glyph,
        /// What it does, for screen readers. It has no words of its own.
        accessible_name: []const u8,
        /// How much it stands out.
        variant: props_mod.ButtonVariant = .bare,
        /// Off, it is greyed out and cannot be used.
        enabled: Input(bool) = .val(true),
        /// Drawn as chosen, for one of a group.
        selected: Input(bool) = .val(false),
        /// Width and height.
        size: f32 = 32,
        /// How round its corners are.
        corner_radius: f32 = 6,
        /// Sent when it is pressed.
        activate: ?Action = null,
        margin: ?core.geometry.Insets = null,
        align_self: ?props_mod.Align = null,
    };
}

/// Options of `View.dialog`.
pub fn DialogOptions(comptime Action: type) type {
    return struct {
        /// What it is about.
        title: []const u8,
        /// Off, nothing is built. An `if` around the call does the same.
        open: bool = true,
        /// Escape asks for it to close. Without one only the app closes it.
        dismiss: ?Action = null,
        /// Show `title` as a heading at the top. Screen readers say it either way.
        show_title: bool = true,
        /// The control that gets focus when it opens, by the name of its key
        /// anywhere inside: "save" for `.save`. The first one, else.
        initial_focus: ?[]const u8 = null,
        /// Give focus back to what had it when the dialog closes.
        restore_focus: bool = true,
        width: f32 = 420,
    };
}

/// Optional callback invoked when a `View` captures an action binding so the
/// caller/reconciler can route typed actions cleanly without retaining stack pointers.
pub const ActionRecorder = struct {
    ctx: ?*anyopaque = null,
    record_fn: ?*const fn (ctx: ?*anyopaque, node_index: u32, event: descriptor.HandlerEvent, bytes: []const u8) anyerror!void = null,
};

pub fn ChildActionAdapter(comptime ChildAction: type, comptime ParentAction: type) type {
    return struct {
        parent: ActionRecorder,
        wrap_fn: *const fn (ChildAction) ParentAction,

        pub fn forward(raw_ctx: ?*anyopaque, node_index: u32, event: descriptor.HandlerEvent, child_bytes: []const u8) anyerror!void {
            const self: *const @This() = @ptrCast(@alignCast(raw_ctx.?));
            const rec_fn = self.parent.record_fn orelse return;
            var child_action: ChildAction = undefined;
            if (@sizeOf(ChildAction) > 0) {
                @memcpy(std.mem.asBytes(&child_action), child_bytes[0..@sizeOf(ChildAction)]);
            }
            const wrapped = self.wrap_fn(child_action);
            const out_bytes = if (@sizeOf(ParentAction) > 0) std.mem.asBytes(&wrapped) else &.{};
            try rec_fn(self.parent.ctx, node_index, event, out_bytes);
        }
    };
}

/// Lightweight parent writer parameterized only on its local `Action` union.
pub fn View(comptime Action: type) type {
    return struct {
        staged: *descriptor.StagedTree,
        graph: *reactive.Graph,
        diagnostic: *errors.Diagnostic,
        parent_index: u32,
        epoch: u64,
        recorder: ActionRecorder = .{},

        const Self = @This();

        /// The view of a whole window. The runtime calls it.
        pub fn root(
            staged: *descriptor.StagedTree,
            graph: *reactive.Graph,
            diagnostic: *errors.Diagnostic,
            recorder: ActionRecorder,
        ) Self {
            return .{
                .staged = staged,
                .graph = graph,
                .diagnostic = diagnostic,
                .parent_index = 0,
                .epoch = staged.epoch,
                .recorder = recorder,
            };
        }

        const W = widgets.Widgets(Self, Action);
        const Cmd = commands_mod.Methods(Self, Action);
        pub const command = Cmd.command;
        pub const commandItem = Cmd.commandItem;
        pub const commandPalette = Cmd.commandPalette;
        pub const popover = W.popover;
        pub const menu = W.menu;
        pub const contextMenu = W.contextMenu;
        pub const menuBar = W.menuBar;
        pub const menuItem = W.menuItem;
        pub const menuDivider = W.menuDivider;
        pub const menuHeading = W.menuHeading;
        pub const submenu = W.submenu;
        pub const select = W.select;
        pub const autocomplete = W.autocomplete;
        pub const disclosure = W.disclosure;
        pub const split = W.split;
        pub const segmented = W.segmented;
        pub const spinner = W.spinner;
        pub const searchField = W.searchField;
        pub const numberField = W.numberField;
        pub const link = W.link;
        pub const confirm = W.confirm;
        pub const tree = W.tree;
        pub const treeItem = W.treeItem;
        pub const tableHeader = W.tableHeader;
        pub const tableRow = W.tableRow;
        pub const table = W.table;
        pub const calendar = W.calendar;
        pub const datePicker = W.datePicker;
        pub const colorPicker = W.colorPicker;
        pub const toolbar = W.toolbar;
        pub const list = W.list;
        pub const formField = W.formField;
        pub const keyHint = W.keyHint;
        pub const toggleButton = W.toggleButton;
        pub const radioGroup = W.radioGroup;
        pub const banner = W.banner;
        pub const avatar = W.avatar;
        pub const card = W.card;
        pub const emptyState = W.emptyState;
        pub const breadcrumb = W.breadcrumb;
        pub const pagination = W.pagination;
        pub const stepper = W.stepper;
        pub const progressRing = W.progressRing;
        pub const rangeSlider = W.rangeSlider;
        pub const tabBar = W.tabBar;
        pub const listItem = W.listItem;
        pub const dropZone = W.dropZone;
        pub const windowControls = W.windowControls;
        pub const titleBar = W.titleBar;
        pub const selects = W.selects;
        pub const sheet = W.sheet;
        pub const focusFirst = W.focusFirst;

        pub fn ensureEpoch(self: *const Self) errors.Error!void {
            if (!self.staged.active or self.staged.epoch != self.epoch) {
                self.diagnostic.recordEscapedBuilder(self.staged.epoch, self.epoch);
                return error.EscapedBuilder;
            }
        }

        fn childWriter(self: *const Self, node_index: u32) Self {
            return .{
                .staged = self.staged,
                .graph = self.graph,
                .diagnostic = self.diagnostic,
                .parent_index = node_index,
                .epoch = self.epoch,
                .recorder = self.recorder,
            };
        }

        /// Structural read subscribing this build epoch to `source`.
        pub fn read(self: *Self, source: anytype) anyerror!@TypeOf(source).ValueType {
            try self.ensureEpoch();
            const S = @TypeOf(source);
            if (@hasDecl(S, "readOnly")) {
                const ro = source.readOnly();
                const value = try ro.peek(self.graph);
                if (self.graph.resolveNodeConst(ro.node)) |rec| {
                    try self.staged.recordRead(ro.node, rec.value_rev);
                }
                return value;
            }
            const value = try source.peek(self.graph);
            if (self.graph.resolveNodeConst(source.node)) |rec| {
                try self.staged.recordRead(source.node, rec.value_rev);
            }
            return value;
        }

        /// Untracked snapshot read (skips subscription intentionally).
        pub fn peek(self: *const Self, source: anytype) anyerror!@TypeOf(source).ValueType {
            try self.ensureEpoch();
            return source.peek(self.graph);
        }

        fn bindInput(self: *Self, idx: u32, tag: props_mod.PropTag, value: anytype) !void {
            switch (value) {
                .fixed, .themed => {},
                .cell => |src| try self.staged.addBinding(idx, .{
                    .node_index = idx,
                    .prop = tag,
                    .source_node = src.node,
                    .is_memo = src.kind == .memo,
                }),
            }
        }

        /// Stage the current value of an `Input` and, if it is bound, its binding.
        pub fn setProp(self: *Self, idx: u32, tag: props_mod.PropTag, value: anytype) !void {
            if (value == .themed) return self.staged.addProp(idx, .{ .tag = tag, .value = .{ .token = @backingInt(value.themed) } });
            const now = try value.current(self.graph);
            const T = @TypeOf(now);
            try self.staged.addProp(idx, .{ .tag = tag, .value = if (T == core.color.Rgba) .{ .color = now } else props_mod.numberValue(T, now) });
            try self.bindInput(idx, tag, value);
        }

        /// Sizing and placement shared by every control, under the same names.
        fn applyLayout(self: *Self, idx: u32, opts: anytype) !void {
            inline for (.{ "width", "height", "min_width", "max_width" }) |name| {
                if (@field(opts, name)) |v| try self.staged.addProp(idx, .{ .tag = @field(props_mod.PropTag, name), .value = .{ .length = v } });
            }
            if (opts.margin) |v| try self.staged.addProp(idx, .{ .tag = .margin, .value = .{ .insets = v } });
            if (opts.align_self) |v| try self.staged.addProp(idx, .{ .tag = .align_self, .value = .{ .align_val = v } });
            if (opts.flex_grow != 0) try self.staged.addProp(idx, .{ .tag = .flex_grow, .value = .{ .f32_val = opts.flex_grow } });
        }

        /// Fixed flags live on the staged node; only bound ones need a property.
        fn bindFlag(self: *Self, idx: u32, tag: props_mod.PropTag, value: Input(bool)) !void {
            if (value == .fixed) return;
            try self.staged.addProp(idx, .{ .tag = tag, .value = .{ .bool_val = try value.current(self.graph) } });
            try self.bindInput(idx, tag, value);
        }

        fn applyContainerOpts(self: *Self, node_idx: u32, opts: ContainerOptions) !void {
            if (opts.gap != 0) try self.staged.addProp(node_idx, .{ .tag = .gap, .value = .{ .f32_val = opts.gap } });
            if (opts.padding) |p| try self.staged.addProp(node_idx, .{ .tag = .padding, .value = .{ .insets = p } });
            if (opts.margin) |m| try self.staged.addProp(node_idx, .{ .tag = .margin, .value = .{ .insets = m } });
            if (opts.align_items) |a| try self.staged.addProp(node_idx, .{ .tag = .align_items, .value = .{ .align_val = a } });
            if (opts.align_self) |a| try self.staged.addProp(node_idx, .{ .tag = .align_self, .value = .{ .align_val = a } });
            if (opts.justify_content) |j| try self.staged.addProp(node_idx, .{ .tag = .justify_content, .value = .{ .justify_val = j } });
            if (opts.flex_grow != 0) try self.staged.addProp(node_idx, .{ .tag = .flex_grow, .value = .{ .f32_val = opts.flex_grow } });
            if (opts.flex_shrink) |fs| try self.staged.addProp(node_idx, .{ .tag = .flex_shrink, .value = .{ .f32_val = fs } });
            if (opts.flex_basis) |fb| try self.staged.addProp(node_idx, .{ .tag = .flex_basis, .value = .{ .length = fb } });
            if (opts.flex_wrap != .no_wrap) try self.staged.addProp(node_idx, .{ .tag = .flex_wrap, .value = .{ .flex_wrap_val = opts.flex_wrap } });
            if (opts.width) |w| try self.staged.addProp(node_idx, .{ .tag = .width, .value = .{ .length = w } });
            if (opts.height) |h| try self.staged.addProp(node_idx, .{ .tag = .height, .value = .{ .length = h } });
            if (opts.min_width) |mw| try self.staged.addProp(node_idx, .{ .tag = .min_width, .value = .{ .length = mw } });
            if (opts.max_width) |mw| try self.staged.addProp(node_idx, .{ .tag = .max_width, .value = .{ .length = mw } });
            if (opts.min_height) |mh| try self.staged.addProp(node_idx, .{ .tag = .min_height, .value = .{ .length = mh } });
            if (opts.max_height) |mh| try self.staged.addProp(node_idx, .{ .tag = .max_height, .value = .{ .length = mh } });
            if (opts.aspect_ratio) |ar| try self.staged.addProp(node_idx, .{ .tag = .aspect_ratio, .value = .{ .f32_val = ar } });
            if (opts.position != .relative) try self.staged.addProp(node_idx, .{ .tag = .position_mode, .value = .{ .position_val = opts.position } });
            if (opts.inset) |ins| try self.staged.addProp(node_idx, .{ .tag = .inset, .value = .{ .f32x4 = ins.toRaw() } });
            if (opts.z_index != 0) try self.staged.addProp(node_idx, .{ .tag = .z_index, .value = .{ .int_val = opts.z_index } });
            if (opts.corner_radius > 0) try self.staged.addProp(node_idx, .{ .tag = .corner_radius, .value = .{ .f32_val = opts.corner_radius } });
            if (opts.corner_radii) |cr| try self.staged.addProp(node_idx, .{ .tag = .corner_radii, .value = .{ .radii = cr } });
            if (opts.border_width > 0) try self.staged.addProp(node_idx, .{ .tag = .border_width, .value = .{ .f32_val = opts.border_width } });
            if (opts.border_color) |value| try self.setProp(node_idx, .border_color, value);
            if (opts.shadow_radius > 0) try self.staged.addProp(node_idx, .{ .tag = .shadow_radius, .value = .{ .f32_val = opts.shadow_radius } });
            if (opts.backdrop_blur > 0) try self.staged.addProp(node_idx, .{ .tag = .backdrop_blur, .value = .{ .f32_val = opts.backdrop_blur } });
            if (opts.glass_tint) |gt| try self.setProp(node_idx, .glass_tint, gt);
            if (opts.content_blur > 0) try self.staged.addProp(node_idx, .{ .tag = .content_blur, .value = .{ .f32_val = opts.content_blur } });
            if (opts.clip != .none) try self.staged.addProp(node_idx, .{ .tag = .clip_mode, .value = .{ .clip_val = opts.clip } });
            if (opts.clip_radius != 0) try self.staged.addProp(node_idx, .{ .tag = .clip_radius, .value = .{ .f32_val = opts.clip_radius } });
            if (opts.background) |value| try self.setProp(node_idx, .background_color, value);
            if (opts.opacity) |value| try self.setProp(node_idx, .opacity, value);
            if (opts.translate_x) |value| try self.setProp(node_idx, .translate_x, value);
            if (opts.translate_y) |value| try self.setProp(node_idx, .translate_y, value);
            if (opts.scale) |value| try self.setProp(node_idx, .scale, value);
            if (opts.rotation) |value| try self.setProp(node_idx, .rotation, value);
            try self.applyDrawing(node_idx, opts);
            if (opts.cursor) |cur| try self.staged.addProp(node_idx, .{ .tag = .cursor_shape, .value = .{ .cursor_val = cur } });
            if (opts.pointer_transparent) try self.staged.addProp(node_idx, .{ .tag = .pointer_transparent, .value = .{ .bool_val = true } });
            if (opts.window_drag) try self.staged.addProp(node_idx, .{ .tag = .window_chrome, .value = .{ .u32_val = @backingInt(widget.Chrome.drag) } });
            try self.applyStates(node_idx, opts.states, opts.transition_ms);
            try self.applyMotion(node_idx, opts);
            const at: grid_mod.Place = .{ .column = opts.column, .row = opts.row, .column_span = opts.column_span, .row_span = opts.row_span };
            if (!at.isDefault()) try self.staged.addProp(node_idx, .{ .tag = .grid_place, .value = .{ .f32x4 = at.toRaw() } });
            if (opts.direction != .inherit) try self.staged.addProp(node_idx, .{ .tag = .direction, .value = .{ .u32_val = @backingInt(opts.direction) } });
            if (opts.sticky) try self.staged.addProp(node_idx, .{ .tag = .sticky, .value = .{ .u32_val = 1 } });
            if (opts.scrollbars != .always) try self.staged.addProp(node_idx, .{ .tag = .scrollbars, .value = .{ .u32_val = opts.scrollbars.toBits() } });
            if (opts.smooth_wheel) |glide| try self.staged.addProp(node_idx, .{ .tag = .smooth_wheel, .value = .{ .u32_val = if (glide) 1 else 2 } });
            self.staged.nodes.items[node_idx].visible = opts.visible;
        }

        /// Gradient, shadows, squircle corners and tilt from `ContainerOptions`.
        fn applyDrawing(self: *Self, idx: u32, opts: ContainerOptions) !void {
            if (opts.gradient) |g| {
                try self.staged.addProp(idx, .{ .tag = .gradient_kind, .value = .{ .gradient_kind_val = g.kind } });
                try self.staged.addProp(idx, .{ .tag = .gradient_axis, .value = .{ .f32x4 = g.axis } });
                try self.stageGradientStops(idx, g.stops);
            }
            if (opts.shadows.len > max_shadows) return error.TooManyShadows;
            if (opts.shadows.len > 0) {
                var flags: u32 = @intCast(opts.shadows.len);
                for (opts.shadows, 0..) |sh, i| {
                    try self.setProp(idx, @fromBackingInt(@backingInt(props_mod.PropTag.shadow_color_0) + @as(u16, @intCast(i))), sh.color);
                    try self.staged.addProp(idx, .{ .tag = @fromBackingInt(@backingInt(props_mod.PropTag.shadow_geom_0) + @as(u16, @intCast(i))), .value = .{ .f32x4 = .{ sh.offset_x, sh.offset_y, @max(sh.blur, 0), sh.spread } } });
                    if (sh.inset) flags |= @as(u32, 1) << @intCast(4 + i);
                }
                try self.staged.addProp(idx, .{ .tag = .shadow_flags, .value = .{ .u32_val = flags } });
            }
            if (opts.continuous_corners) try self.staged.addProp(idx, .{ .tag = .continuous_corners, .value = .{ .bool_val = true } });
            if (opts.rotation_x) |value| try self.setProp(idx, .rotation_x, value);
            if (opts.rotation_y) |value| try self.setProp(idx, .rotation_y, value);
            if (opts.rotation_x != null or opts.rotation_y != null) {
                try self.staged.addProp(idx, .{ .tag = .perspective, .value = .{ .f32_val = @max(opts.perspective, 1) } });
            }
        }

        fn stageGradientStops(self: *Self, idx: u32, stops: []const GradientStop) !void {
            if (stops.len == 0) return error.EmptyGradient;
            if (stops.len > max_gradient_stops) return error.TooManyGradientStops;
            var pos: [8]f32 = @splat(1);
            for (stops, 0..) |st, i| {
                try self.setProp(idx, @fromBackingInt(@backingInt(props_mod.PropTag.gradient_stop_0) + @as(u16, @intCast(i))), st.color);
                pos[i] = st.position;
            }
            try self.staged.addProp(idx, .{ .tag = .gradient_stop_pos_a, .value = .{ .f32x4 = pos[0..4].* } });
            try self.staged.addProp(idx, .{ .tag = .gradient_stop_pos_b, .value = .{ .f32x4 = pos[4..8].* } });
            try self.staged.addProp(idx, .{ .tag = .gradient_stop_count, .value = .{ .u32_val = @intCast(stops.len) } });
        }

        /// Enter, exit and the other motion options, for any options struct
        /// that has some of them.
        fn applyMotion(self: *Self, idx: u32, opts: anytype) !void {
            if (opts.enter) |e| {
                try self.staged.addProp(idx, .{ .tag = .enter_from, .value = .{ .f32x4 = .{ e.opacity, e.x, e.y, e.scale } } });
                try self.staged.addProp(idx, .{ .tag = .enter_ms, .value = .{ .f32_val = e.duration_ms } });
                try motion_spec.stageEnterDelay(self.staged, idx, e.delay_ms);
                if (e.ease != .out_cubic) try self.staged.addProp(idx, .{ .tag = .enter_ease, .value = .{ .u32_val = @backingInt(e.ease) } });
                try motion_spec.stageFrames(self.staged, idx, .enter_frame_0, e.frames);
            }
            try motion_spec.stageCommon(self.staged, idx, opts);
        }

        fn applyStates(self: *Self, idx: u32, states: StateStyles, transition_ms: f32) !void {
            inline for (.{ "hover", "pressed", "focused", "selected", "disabled" }) |state| {
                inline for (.{ "background", "foreground", "border" }) |slot| {
                    if (@field(@field(states, state), slot)) |c| try self.setProp(idx, @field(props_mod.PropTag, state ++ "_" ++ slot), c);
                }
            }
            if (transition_ms > 0) try self.staged.addProp(idx, .{ .tag = .transition, .value = .{ .f32_val = transition_ms } });
        }

        fn applyStyle(self: *Self, idx: u32, style: ControlStyle) !void {
            if (style.background) |c| try self.setProp(idx, .background_color, c);
            if (style.foreground) |c| try self.setProp(idx, .foreground_color, c);
            if (style.border) |c| try self.setProp(idx, .border_color, c);
            if (style.border_width) |w| try self.staged.addProp(idx, .{ .tag = .border_width, .value = .{ .f32_val = w } });
            try self.applyStates(idx, style.states, style.transition_ms);
        }

        fn emitContainer(self: *Self, kind: ids.ComponentKindId, key: anytype, opts: ContainerOptions, loc: source_loc.SourceLoc) !Self {
            try self.ensureEpoch();
            const idx = try self.staged.appendNode(self.parent_index, ids.normalizeKey(key), kind, loc);
            self.staged.nodes.items[idx].role = .group;
            try self.applyContainerOpts(idx, opts);
            return self.childWriter(idx);
        }

        /// Children side by side.
        pub fn row(self: *Self, key: anytype, opts: ContainerOptions) !Self {
            return self.emitContainer(.row, key, opts, .none);
        }

        /// As `row`, naming the source line for the inspector: pass `@src()`.
        pub fn rowAt(self: *Self, key: anytype, opts: ContainerOptions, loc: std.builtin.SourceLocation) !Self {
            return self.emitContainer(.row, key, opts, source_loc.SourceLoc.fromBuiltin(loc));
        }

        /// Children under each other.
        pub fn column(self: *Self, key: anytype, opts: ContainerOptions) !Self {
            return self.emitContainer(.column, key, opts, .none);
        }

        /// As `column`, naming the source line for the inspector: pass
        /// `@src()`.
        pub fn columnAt(self: *Self, key: anytype, opts: ContainerOptions, loc: std.builtin.SourceLocation) !Self {
            return self.emitContainer(.column, key, opts, source_loc.SourceLoc.fromBuiltin(loc));
        }

        /// Children on top of each other, the last one in front.
        pub fn overlay(self: *Self, key: anytype, opts: ContainerOptions) !Self {
            return self.emitContainer(.overlay, key, opts, .none);
        }

        /// A column meant to be seen: a box with a fill, corners, a border.
        pub fn panel(self: *Self, key: anytype, opts: ContainerOptions) !Self {
            return self.emitContainer(.panel, key, opts, .none);
        }

        /// A container drawn as a layer of its own, for content that moves as
        /// one.
        pub fn layer(self: *Self, key: anytype, opts: ContainerOptions) !Self {
            return self.emitContainer(.layer, key, opts, .none);
        }

        /// A container drawn above the whole window, outside the clips of
        /// what is around it. `floating` and `popover` build on it.
        pub fn portal(self: *Self, key: anytype, opts: ContainerOptions) !Self {
            const portal_view = try self.emitContainer(.portal, key, opts, .none);
            self.staged.nodes.items[portal_view.parent_index].portal = true;
            return portal_view;
        }

        /// A button showing a small drawing instead of text. `accessible_name`
        /// is what screen readers say, and required.
        pub fn iconButton(self: *Self, key: anytype, opts: IconButtonOptions(Action)) !void {
            try self.button(key, .{
                .label = "",
                .accessible_name = opts.accessible_name,
                .variant = opts.variant,
                .enabled = opts.enabled,
                .selected = opts.selected,
                .width = .{ .px = opts.size },
                .height = .{ .px = opts.size },
                .corner_radius = opts.corner_radius,
                .activate = opts.activate,
                .margin = opts.margin,
                .align_self = opts.align_self,
            });
            try self.addLateProp(self.lastIndex().?, .{ .tag = .glyph, .value = .{ .glyph_val = opts.glyph } });
        }

        /// One of the drawings the library has built in, such as `.check`.
        pub fn glyph(self: *Self, key: anytype, which: widget.Glyph, opts: GlyphOptions) !void {
            try self.icon(key, 0, .{
                .name = opts.accessible_name,
                .decorative = opts.accessible_name == null,
                .tint = opts.color,
                .width = .{ .px = opts.size },
                .height = .{ .px = opts.size },
                .margin = opts.margin,
                .align_self = opts.align_self,
            });
            const idx = self.lastIndex().?;
            try self.addLateProp(idx, .{ .tag = .glyph, .value = .{ .glyph_val = which } });
            try self.addLateProp(idx, .{ .tag = .flex_shrink, .value = .{ .f32_val = 0 } });
            try self.addLateProp(idx, .{ .tag = .pointer_transparent, .value = .{ .bool_val = true } });
        }

        /// A floating surface above everything else, placed by `how`. `dismiss`
        /// fires when Escape or a press outside asks for it to close.
        pub fn floating(self: *Self, key: anytype, opts: ContainerOptions, how: widget.Overlay, dismiss: ?Action) !Self {
            const w = try self.portal(key, opts);
            const idx = w.parent_index;
            self.staged.nodes.items[idx].role = .dialog;
            try self.staged.addProp(idx, .{ .tag = .overlay, .value = .{ .overlay_val = how } });
            if (dismiss) |act| try self.recordAction(idx, .dismiss, act);
            return w;
        }

        /// The widget added last to this container. Null when it is empty.
        pub fn lastIndex(self: *const Self) ?u32 {
            const i = self.staged.nodes.items[self.parent_index].last_child;
            return if (i == descriptor.none_index) null else i;
        }

        /// Density, spacing, corner radius and text scale of the theme in
        /// effect here: the nearest `theme` above, else the default.
        pub fn metrics(self: *const Self) style_tokens.Metrics {
            const themes = self.staged.themes orelse return .{};
            const id = self.themeHere();
            const t = themes.get(id) orelse themes.get(style_tokens.default_theme) orelse return .{};
            return style_tokens.Metrics.of(t);
        }

        /// A token of the theme in effect here, such as one of the app's own:
        /// `v.token(style_tokens.tokenId("gutter"))`.
        pub fn token(self: *const Self, id: ids.StyleTokenId) ?style_tokens.TokenValue {
            const themes = self.staged.themes orelse return null;
            const t = themes.get(self.themeHere()) orelse themes.get(style_tokens.default_theme) orelse return null;
            return t.get(id);
        }

        fn themeHere(self: *const Self) ids.ThemeId {
            var i = self.parent_index;
            var guard: usize = 0;
            while (i != descriptor.none_index and guard < 256) : (guard += 1) {
                const n = self.staged.nodes.items[i];
                if (n.theme_id.isValid()) return n.theme_id;
                i = n.parent_index;
            }
            return style_tokens.default_theme;
        }

        /// What assistive technology calls this container.
        pub fn setRole(self: *Self, role: semantics_mod.Role) void {
            self.staged.nodes.items[self.parent_index].role = role;
        }

        /// What screen readers call this container.
        pub fn setName(self: *Self, name: []const u8) !void {
            try self.ensureEpoch();
            self.staged.nodes.items[self.parent_index].accessible_name_slice = try self.staged.copyString(name);
        }

        /// Move focus between the controls in this container with the arrow keys.
        pub fn arrowKeys(self: *Self, nav: widget.Nav) !void {
            try self.ensureEpoch();
            try self.addLateProp(self.parent_index, .{ .tag = .nav, .value = .{ .nav_val = nav } });
        }

        /// Give the widget added last a tooltip, shown when the pointer rests on
        /// it or the keyboard reaches it. Screen readers read it as a description.
        ///
        /// ```zig
        /// try bar.iconButton(.save, .{ .glyph = .check, .accessible_name = "Save" });
        /// try bar.tip("Save the file (Ctrl+S)");
        /// ```
        pub fn tip(self: *Self, text: []const u8) !void {
            try self.ensureEpoch();
            const idx = self.lastIndex() orelse return;
            self.staged.nodes.items[idx].tip_slice = if (text.len > 0) try self.staged.copyString(text) else null;
        }

        /// Where the widget added last stands in its set, for rows of a list
        /// that builds only those in sight: `pos` is 1-based. Rows, options,
        /// tabs and radios that are all built are numbered by themselves.
        pub fn positionInSet(self: *Self, pos: u32, size: u32) !void {
            try self.ensureEpoch();
            const idx = self.lastIndex() orelse return;
            try self.addLateProp(idx, .{ .tag = .a11y_pos, .value = .{ .u32_val = pos } });
            if (size > 0) try self.addLateProp(idx, .{ .tag = .a11y_set_size, .value = .{ .u32_val = size } });
        }

        /// Have screen readers read the widget added last when it appears or
        /// its text changes, without it being focused. `alert` and `status`
        /// widgets are live already.
        pub fn liveRegion(self: *Self, live: semantics_mod.Live) !void {
            try self.ensureEpoch();
            const idx = self.lastIndex() orelse return;
            try self.addLateProp(idx, .{ .tag = .a11y_live, .value = .{ .u32_val = @backingInt(live) } });
        }

        /// Make this container tie its parts together for screen readers:
        /// the part marked `label` names the `control`, and the `description`
        /// describes it, as `formField` does with its caption and error.
        pub fn relatesParts(self: *Self) !void {
            try self.ensureEpoch();
            try self.addLateProp(self.parent_index, .{ .tag = .a11y_relate, .value = .{ .bool_val = true } });
        }

        /// Mark the widget added last as one part of the nearest container
        /// above it that `relatesParts`.
        pub fn accessiblePart(self: *Self, part: semantics_mod.Part) !void {
            try self.ensureEpoch();
            const idx = self.lastIndex() orelse return;
            try self.addLateProp(idx, .{ .tag = .a11y_part, .value = .{ .u32_val = @backingInt(part) } });
        }

        /// Give the widget added last a built-in reaction.
        pub fn reaction(self: *Self, when: props_mod.PropTag, intent: widget.Intent) !void {
            const idx = self.lastIndex() orelse return;
            try self.addLateProp(idx, .{ .tag = when, .value = .{ .intent = intent } });
        }

        /// Add a property to a node that already has children or later siblings.
        /// Properties of one node are stored together, so they move to the end.
        pub fn addLateProp(self: *Self, idx: u32, prop: props_mod.PropEntry) !void {
            const st = self.staged;
            const node = st.nodes.items[idx];
            const end: usize = node.props_start + node.props_count;
            if (node.props_count > 0 and end != st.props.items.len) {
                const start = st.props.items.len;
                try st.props.ensureUnusedCapacity(st.allocator, @as(usize, node.props_count) + 1);
                st.props.appendSliceAssumeCapacity(st.props.items[node.props_start..end]);
                st.nodes.items[idx].props_start = @intCast(start);
            }
            try st.addProp(idx, prop);
        }

        /// Unclipped frontmost portal overlay with optional typed `dismiss` action
        /// fired on `Escape` or outside click (with release consumption and focus
        /// restoration managed by `UiRuntime`).
        pub fn portalOverlay(self: *Self, key: anytype, opts: ContainerOptions, dismiss: ?Action) !Self {
            const portal_view = try self.emitContainer(.portal, key, opts, .none);
            const idx = portal_view.parent_index;
            self.staged.nodes.items[idx].portal = true;
            self.staged.nodes.items[idx].role = .dialog;
            if (dismiss) |act| try self.recordAction(idx, .dismiss, act);
            return portal_view;
        }

        /// A container whose content uses another theme, such as
        /// `zer0.light_theme`.
        pub fn theme(self: *Self, key: anytype, theme_id: ids.ThemeId) !Self {
            try self.ensureEpoch();
            const idx = try self.staged.appendNode(self.parent_index, ids.normalizeKey(key), .theme, .none);
            self.staged.nodes.items[idx].theme_id = theme_id;
            self.staged.nodes.items[idx].role = .region;
            try self.staged.addProp(idx, .{ .tag = .theme_id, .value = .{ .theme = theme_id } });
            return self.childWriter(idx);
        }

        /// A modal surface in the middle of the window: nothing behind it can
        /// be used, Tab stays inside, and focus goes back when it closes.
        /// Add its content to the writer it returns.
        pub fn dialog(self: *Self, key: anytype, opts: DialogOptions(Action)) !Self {
            // Closed, its content goes into a hidden box: building it costs
            // little, and the surface itself comes and goes as a whole.
            if (!opts.open) return self.emitContainer(.column, key, .{ .visible = false }, .none);
            var w = try self.floating(key, .{
                .width = .{ .px = opts.width },
                .padding = .all(20),
                .gap = 12,
                .background = .theme(.surface),
                .border_color = .theme(.border),
                .border_width = 1,
                .corner_radius = 12,
                .shadow_radius = 24,
                .enter = .{ .scale = 0.97, .duration_ms = 130 },
                .exit = .{ .scale = 0.97, .duration_ms = 100 },
            }, .{ .flags = .{ .outside_click = false, .escape = opts.dismiss != null, .restore_focus = opts.restore_focus } }, opts.dismiss);
            try w.setName(opts.title);
            if (opts.show_title) try w.heading(.title, opts.title, .{ .font_size = 18, .weight = 600, .wrap = .word });
            if (opts.initial_focus) |f| try w.focusFirst(f);
            return w;
        }

        /// Text in one style. See `LabelOptions` for wrapping and cutting it.
        pub fn label(self: *Self, key: anytype, text: []const u8, opts: LabelOptions) !void {
            try self.ensureEpoch();
            const idx = try self.staged.appendNode(self.parent_index, ids.normalizeKey(key), .label, .none);
            const copied = try self.staged.copyString(text);
            var node = &self.staged.nodes.items[idx];
            node.label_slice = copied;
            node.role = if (opts.heading_level > 0) .heading else .label;
            node.heading_level = opts.heading_level;
            if (opts.accessible_name) |an| node.accessible_name_slice = try self.staged.copyString(an);
            if (opts.family) |fam| node.font_family_slice = try self.staged.copyString(fam);
            try self.staged.addProp(idx, .{ .tag = .text_role, .value = .{ .text_role_val = opts.role } });
            if (opts.font_size) |fs| try self.staged.addProp(idx, .{ .tag = .font_size, .value = .{ .f32_val = fs } });
            if (opts.wrap != .none) try self.staged.addProp(idx, .{ .tag = .text_wrap, .value = .{ .text_wrap_val = opts.wrap } });
            if (opts.text_align != .left) try self.staged.addProp(idx, .{ .tag = .text_align, .value = .{ .text_align_val = opts.text_align } });
            if (opts.max_lines) |ml| try self.staged.addProp(idx, .{ .tag = .max_lines, .value = .{ .u32_val = @intCast(ml) } });
            if (opts.overflow != .clip) try self.staged.addProp(idx, .{ .tag = .text_overflow, .value = .{ .text_overflow_val = opts.overflow } });
            if (opts.weight != 400) try self.staged.addProp(idx, .{ .tag = .font_weight, .value = .{ .u32_val = opts.weight } });
            if (opts.italic) try self.staged.addProp(idx, .{ .tag = .font_italic, .value = .{ .bool_val = true } });
            if (opts.letter_spacing != 0) try self.staged.addProp(idx, .{ .tag = .letter_spacing, .value = .{ .f32_val = opts.letter_spacing } });
            if (opts.line_height) |h| try self.staged.addProp(idx, .{ .tag = .line_height, .value = .{ .f32_val = h } });
            try self.applyLayout(idx, opts);
            if (opts.pointer_transparent) try self.staged.addProp(idx, .{ .tag = .pointer_transparent, .value = .{ .bool_val = true } });
            if (opts.color) |value| try self.setProp(idx, .foreground_color, value);
            if (opts.features.len > 0 or opts.variations.len > 0) try self.stageRich(idx, &.{}, opts.features, opts.variations);
            if (opts.selectable) try self.makeSelectable(idx);
            try self.applyMotion(idx, opts);
        }

        fn stageRich(self: *Self, idx: u32, spans: []const rich_text.Span, features: []const rich_text.Feature, variations: []const rich_text.Variation) !void {
            var blob: std.ArrayList(u8) = .empty;
            try rich_text.encode(self.staged.text_arena.allocator(), &blob, spans, features, variations);
            self.staged.nodes.items[idx].rich_slice = blob.items;
        }

        /// Selectable text takes presses (so drags reach it) and shows the
        /// text cursor, but stays out of the Tab order.
        fn makeSelectable(self: *Self, idx: u32) !void {
            self.staged.nodes.items[idx].actionable = true;
            try self.staged.addProp(idx, .{ .tag = .selectable, .value = .{ .bool_val = true } });
            try self.staged.addProp(idx, .{ .tag = .cursor_shape, .value = .{ .cursor_val = .text } });
        }

        /// A paragraph of styled runs: weight, italic, colour, size, family,
        /// underline, strike and links. Wraps at its width by default.
        pub fn richText(self: *Self, key: anytype, spans: []const rich_text.Span, opts: RichTextOptions(Action)) !void {
            var text: std.ArrayList(u8) = .empty;
            const arena = self.staged.text_arena.allocator();
            for (spans) |sp| try text.appendSlice(arena, sp.text);
            try self.label(key, text.items, .{
                .role = opts.role,
                .color = opts.color,
                .font_size = opts.font_size,
                .accessible_name = opts.accessible_name,
                .wrap = opts.wrap,
                .text_align = opts.text_align,
                .max_lines = opts.max_lines,
                .overflow = opts.overflow,
                .weight = opts.weight,
                .italic = opts.italic,
                .max_width = opts.max_width,
                .family = opts.family,
                .width = opts.width,
                .height = opts.height,
                .min_width = opts.min_width,
                .margin = opts.margin,
                .align_self = opts.align_self,
                .flex_grow = opts.flex_grow,
                .selectable = opts.selectable,
            });
            const idx: u32 = @intCast(self.staged.nodes.items.len - 1);
            try self.stageRich(idx, spans, opts.features, opts.variations);
            var has_link = false;
            for (spans) |sp| has_link = has_link or sp.link != null;
            if (opts.link) |h| {
                if (has_link) {
                    self.staged.nodes.items[idx].actionable = true;
                    try self.recordAction(idx, .activate, h.action);
                }
            }
        }

        /// A title. Screen readers can jump between them; `heading_level` says
        /// how deep it is.
        pub fn heading(self: *Self, key: anytype, text: []const u8, opts: LabelOptions) !void {
            var hopts = opts;
            if (hopts.heading_level == 0) hopts.heading_level = 1;
            try self.label(key, text, hopts);
            self.staged.nodes.items[self.staged.nodes.items.len - 1].kind = .heading;
        }

        /// A number. Pass a cell, memo or `Read` to keep it live without
        /// rebuilding its siblings, or a plain integer or float.
        pub fn number(self: *Self, key: anytype, value: anytype, opts: NumberOptions) !void {
            try self.ensureEpoch();
            const idx = try self.staged.appendNode(self.parent_index, ids.normalizeKey(key), .number, .none);
            self.staged.nodes.items[idx].role = .label;
            try self.staged.addProp(idx, .{ .tag = .text_role, .value = .{ .text_role_val = opts.role } });
            if (opts.font_size) |fs| try self.staged.addProp(idx, .{ .tag = .font_size, .value = .{ .f32_val = fs } });
            if (opts.color) |color| try self.setProp(idx, .foreground_color, color);
            try self.applyLayout(idx, opts);
            const V = @TypeOf(value);
            switch (@typeInfo(V)) {
                .comptime_int => try self.setProp(idx, .number_value, Input(i64).val(value)),
                .comptime_float => try self.setProp(idx, .number_value, Input(f64).val(value)),
                .int, .float => try self.setProp(idx, .number_value, Input(V).val(value)),
                else => {
                    comptime if (std.mem.findScalar(type, &props_mod.number_types, V.ValueType) == null) {
                        @compileError("number cannot bind " ++ @typeName(V.ValueType) ++ "; use a standard integer or float width");
                    };
                    try self.setProp(idx, .number_value, Input(V.ValueType).bind(value));
                },
            }
        }

        /// A button with words on it. It sends `activate` for a click, Space
        /// or Enter.
        pub fn button(self: *Self, key: anytype, opts: ButtonOptions(Action)) !void {
            try self.ensureEpoch();
            const idx = try self.staged.appendNode(self.parent_index, ids.normalizeKey(key), .button, .none);
            const copied = try self.staged.copyString(opts.label);
            const is_enabled = try opts.enabled.current(self.graph);
            const is_selected = try opts.selected.current(self.graph);
            var node = &self.staged.nodes.items[idx];
            node.label_slice = copied;
            node.accessible_name_slice = if (opts.accessible_name) |an| try self.staged.copyString(an) else copied;
            node.role = .button;
            node.actionable = true;
            node.enabled = is_enabled;
            node.busy = opts.busy;
            node.selected = is_selected;
            node.focusable = is_enabled;
            try self.staged.addProp(idx, .{ .tag = .button_variant, .value = .{ .variant_val = opts.variant } });
            try self.applyLayout(idx, opts);
            if (opts.corner_radius > 0) try self.staged.addProp(idx, .{ .tag = .corner_radius, .value = .{ .f32_val = opts.corner_radius } });
            if (opts.font_size) |fs| try self.staged.addProp(idx, .{ .tag = .font_size, .value = .{ .f32_val = fs } });
            if (opts.cursor) |cur| try self.staged.addProp(idx, .{ .tag = .cursor_shape, .value = .{ .cursor_val = cur } });
            try self.bindFlag(idx, .enabled, opts.enabled);
            try self.bindFlag(idx, .selected, opts.selected);
            try self.applyStyle(idx, opts.style);
            if (opts.draggable) try self.staged.addProp(idx, .{ .tag = .draggable, .value = .{ .bool_val = true } });
            if (opts.offset_x) |value| try self.setProp(idx, .translate_x, value);
            if (opts.offset_y) |value| try self.setProp(idx, .translate_y, value);
            try self.applyMotion(idx, opts);
            if (opts.activate) |act| try self.recordAction(idx, .activate, act);
            if (opts.secondary_activate) |act| try self.recordAction(idx, .secondary_activate, act);
            if (opts.hover_enter) |act| try self.recordAction(idx, .pointer_enter, act);
            if (opts.hover_leave) |act| try self.recordAction(idx, .pointer_leave, act);
        }

        /// Interactive container card/surface supporting click, right-click, and hover actions.
        pub fn interactive(self: *Self, key: anytype, opts: ContainerOptions, actions: InteractiveActions(Action)) !Self {
            const child_w = try self.emitContainer(.panel, key, opts, .none);
            const idx = child_w.parent_index;
            var node = &self.staged.nodes.items[idx];
            node.role = .button;
            node.actionable = true;
            node.enabled = try actions.enabled.current(self.graph);
            node.selected = try actions.selected.current(self.graph);
            node.focusable = actions.focusable and node.enabled;
            try self.bindFlag(idx, .enabled, actions.enabled);
            try self.bindFlag(idx, .selected, actions.selected);
            if (actions.accessible_name) |an| node.accessible_name_slice = try self.staged.copyString(an);
            if (actions.activate) |act| try self.recordAction(idx, .activate, act);
            if (actions.secondary_activate) |act| try self.recordAction(idx, .secondary_activate, act);
            if (actions.hover_enter) |act| try self.recordAction(idx, .pointer_enter, act);
            if (actions.hover_leave) |act| try self.recordAction(idx, .pointer_leave, act);
            if (actions.drag_settled) |h| try self.recordAction(idx, .value_change, h.action);
            try self.stageHandlers(idx, actions.on);
            return child_w;
        }

        /// Give the widget added last its own pointer and key handlers. See
        /// `NodeHandlers` for how events pass between nested handlers.
        pub fn on(self: *Self, handlers: node_input.NodeHandlers(Action)) !void {
            try self.ensureEpoch();
            const idx = self.lastIndex() orelse return;
            try self.stageHandlers(idx, handlers);
        }

        /// As `on`, for a node that is known by its index.
        pub fn handlersOf(self: *Self, idx: u32, handlers: node_input.NodeHandlers(Action)) !void {
            try self.stageHandlers(idx, handlers);
        }

        fn stageHandlers(self: *Self, idx: u32, h: node_input.NodeHandlers(Action)) !void {
            if (!h.hasPointer() and !h.hasKey() and !h.hasText()) return;
            inline for (.{
                .{ "pointer_down", descriptor.HandlerEvent.pointer_down },
                .{ "pointer_move", descriptor.HandlerEvent.pointer_move },
                .{ "pointer_up", descriptor.HandlerEvent.pointer_up },
                .{ "pointer_enter", descriptor.HandlerEvent.pointer_enter_at },
                .{ "pointer_leave", descriptor.HandlerEvent.pointer_leave_at },
                .{ "key_down", descriptor.HandlerEvent.key_down },
                .{ "key_up", descriptor.HandlerEvent.key_up },
                .{ "wheel", descriptor.HandlerEvent.wheel },
                .{ "text", descriptor.HandlerEvent.text },
                .{ "compose", descriptor.HandlerEvent.compose },
                .{ "text_delete", descriptor.HandlerEvent.text_delete },
            }) |pair| {
                if (@field(h, pair[0])) |handler| try self.recordAction(idx, pair[1], handler.action);
            }
            try self.addLateProp(idx, .{ .tag = .input_flags, .value = .{ .u32_val = h.flags() } });
            if (h.keys.len > 0) {
                const raw = node_input.KeyFilter.encode(h.keys) catch {
                    self.diagnostic.clear();
                    self.diagnostic.setMessage("a key handler takes at most {d} keys", .{node_input.max_filter_keys});
                    return error.CapacityExceeded;
                };
                try self.addLateProp(idx, .{ .tag = .key_filter, .value = .{ .f32x4 = raw } });
            }
        }

        /// A box to tick. It sends `activate`; the app flips its own state
        /// and passes it back as `checked`.
        pub fn checkbox(self: *Self, key: anytype, opts: CheckboxOptions(Action)) !void {
            try self.ensureEpoch();
            const idx = try self.staged.appendNode(self.parent_index, ids.normalizeKey(key), .checkbox, .none);
            const is_enabled = try opts.enabled.current(self.graph);
            const is_checked = try opts.checked.current(self.graph);
            const copied = if (opts.label.len > 0) try self.staged.copyString(opts.label) else null;
            var node = &self.staged.nodes.items[idx];
            node.label_slice = copied;
            node.accessible_name_slice = if (opts.accessible_name) |an| try self.staged.copyString(an) else copied;
            node.role = .checkbox;
            node.actionable = true;
            node.enabled = is_enabled;
            node.checked = is_checked;
            node.focusable = is_enabled;
            try self.applyLayout(idx, opts);
            if (opts.font_size) |fs| try self.staged.addProp(idx, .{ .tag = .font_size, .value = .{ .f32_val = fs } });
            if (opts.indeterminate) try self.staged.addProp(idx, .{ .tag = .indeterminate, .value = .{ .bool_val = true } });
            try self.bindFlag(idx, .checked, opts.checked);
            try self.bindFlag(idx, .enabled, opts.enabled);
            if (opts.activate) |act| try self.recordAction(idx, .activate, act);
        }

        /// A switch for a setting that applies at once. It works as
        /// `checkbox` does.
        pub fn toggleSwitch(self: *Self, key: anytype, opts: SwitchOptions(Action)) !void {
            try self.ensureEpoch();
            const idx = try self.staged.appendNode(self.parent_index, ids.normalizeKey(key), .toggle_switch, .none);
            const is_enabled = try opts.enabled.current(self.graph);
            const is_checked = try opts.checked.current(self.graph);
            const copied = if (opts.label.len > 0) try self.staged.copyString(opts.label) else null;
            var node = &self.staged.nodes.items[idx];
            node.label_slice = copied;
            node.accessible_name_slice = if (opts.accessible_name) |an| try self.staged.copyString(an) else copied;
            node.role = .toggle_button;
            node.actionable = true;
            node.enabled = is_enabled;
            node.checked = is_checked;
            node.focusable = is_enabled;
            try self.applyLayout(idx, opts);
            if (opts.font_size) |fs| try self.staged.addProp(idx, .{ .tag = .font_size, .value = .{ .f32_val = fs } });
            try self.bindFlag(idx, .checked, opts.checked);
            try self.bindFlag(idx, .enabled, opts.enabled);
            if (opts.activate) |act| try self.recordAction(idx, .activate, act);
        }

        /// One option of several. For a whole group with one tab stop, use
        /// `radioGroup`.
        pub fn radio(self: *Self, key: anytype, opts: RadioOptions(Action)) !void {
            try self.ensureEpoch();
            const idx = try self.staged.appendNode(self.parent_index, ids.normalizeKey(key), .radio, .none);
            const is_enabled = try opts.enabled.current(self.graph);
            const is_selected = try opts.selected.current(self.graph);
            const copied = if (opts.label.len > 0) try self.staged.copyString(opts.label) else null;
            var node = &self.staged.nodes.items[idx];
            node.label_slice = copied;
            node.accessible_name_slice = if (opts.accessible_name) |an| try self.staged.copyString(an) else copied;
            node.role = .radio;
            node.actionable = true;
            node.enabled = is_enabled;
            node.selected = is_selected;
            node.checked = is_selected;
            node.focusable = is_enabled;
            try self.applyLayout(idx, opts);
            if (opts.font_size) |fs| try self.staged.addProp(idx, .{ .tag = .font_size, .value = .{ .f32_val = fs } });
            try self.bindFlag(idx, .selected, opts.selected);
            try self.bindFlag(idx, .enabled, opts.enabled);
            if (opts.activate) |act| try self.recordAction(idx, .activate, act);
        }

        /// A thumb on a line. `change` sends the value while it moves.
        pub fn slider(self: *Self, key: anytype, opts: SliderOptions(Action)) !void {
            try self.ensureEpoch();
            const idx = try self.staged.appendNode(self.parent_index, ids.normalizeKey(key), .slider, .none);
            const is_enabled = try opts.enabled.current(self.graph);
            var node = &self.staged.nodes.items[idx];
            node.role = .slider;
            node.actionable = true;
            node.enabled = is_enabled;
            node.focusable = is_enabled;
            if (opts.accessible_name) |an| node.accessible_name_slice = try self.staged.copyString(an);
            try self.applyLayout(idx, opts);
            try self.setProp(idx, .slider_value, opts.value);
            try self.staged.addProp(idx, .{ .tag = .slider_min, .value = .{ .f32_val = opts.min } });
            try self.staged.addProp(idx, .{ .tag = .slider_max, .value = .{ .f32_val = opts.max } });
            try self.staged.addProp(idx, .{ .tag = .slider_step, .value = .{ .f32_val = opts.step } });
            try self.bindFlag(idx, .enabled, opts.enabled);
            if (opts.change) |h| try self.recordAction(idx, .value_change, h.action);
        }

        /// A bar that shows how far something is. `progressRing` is the round
        /// one.
        pub fn progress(self: *Self, key: anytype, opts: ProgressOptions) !void {
            try self.ensureEpoch();
            const idx = try self.staged.appendNode(self.parent_index, ids.normalizeKey(key), .progress, .none);
            var node = &self.staged.nodes.items[idx];
            node.role = .progressbar;
            if (opts.accessible_name) |an| node.accessible_name_slice = try self.staged.copyString(an);
            try self.applyLayout(idx, opts);
            if (opts.corner_radius > 0) try self.staged.addProp(idx, .{ .tag = .corner_radius, .value = .{ .f32_val = opts.corner_radius } });
            if (opts.color) |c| try self.setProp(idx, .foreground_color, c);
            if (opts.track_color) |tc| try self.setProp(idx, .track_color, tc);
            try self.setProp(idx, .progress_value, opts.value);
        }

        /// Holds `tab`s, side by side, as one tab stop. `tabBar` does all of it
        /// for you.
        pub fn tabs(self: *Self, key: anytype, opts: ContainerOptions) !Self {
            return self.tabsWith(key, opts, .{});
        }

        /// A tab list whose arrow keys also show the tab they reach when
        /// `roving.choose` is set. Tab reaches it once, on the chosen tab.
        pub fn tabsWith(self: *Self, key: anytype, opts: ContainerOptions, roving: widget.Roving) !Self {
            const child_w = try self.emitContainer(.tabs, key, opts, .none);
            self.staged.nodes.items[child_w.parent_index].role = .tab_list;
            try self.staged.addProp(child_w.parent_index, .{ .tag = .roving, .value = .{ .u32_val = roving.toInt() } });
            return child_w;
        }

        /// One tab. Show its panel yourself, by the state it changes.
        pub fn tab(self: *Self, key: anytype, opts: TabOptions(Action)) !void {
            try self.ensureEpoch();
            const idx = try self.staged.appendNode(self.parent_index, ids.normalizeKey(key), .tab, .none);
            const is_selected = try opts.selected.current(self.graph);
            const is_enabled = try opts.enabled.current(self.graph);
            const copied = try self.staged.copyString(opts.label);
            var node = &self.staged.nodes.items[idx];
            node.label_slice = copied;
            node.accessible_name_slice = if (opts.accessible_name) |an| try self.staged.copyString(an) else copied;
            node.role = .tab;
            node.actionable = true;
            node.enabled = is_enabled;
            node.selected = is_selected;
            node.focusable = is_enabled;
            try self.applyLayout(idx, opts);
            if (opts.font_size) |fs| try self.staged.addProp(idx, .{ .tag = .font_size, .value = .{ .f32_val = fs } });
            try self.bindFlag(idx, .enabled, opts.enabled);
            try self.bindFlag(idx, .selected, opts.selected);
            if (opts.activate) |act| try self.recordAction(idx, .activate, act);
        }

        /// A thin line between things.
        pub fn divider(self: *Self, key: anytype, opts: DividerOptions) !void {
            try self.ensureEpoch();
            const idx = try self.staged.appendNode(self.parent_index, ids.normalizeKey(key), .divider, .none);
            self.staged.nodes.items[idx].role = .separator;
            try self.staged.addProp(idx, .{ .tag = .divider_axis, .value = .{ .divider_axis_val = opts.axis } });
            const thick = @max(opts.thickness, 1.0);
            if (opts.axis == .horizontal) {
                try self.staged.addProp(idx, .{ .tag = .width, .value = .{ .length = .fill } });
                try self.staged.addProp(idx, .{ .tag = .height, .value = .{ .length = .{ .px = thick } } });
            } else {
                try self.staged.addProp(idx, .{ .tag = .width, .value = .{ .length = .{ .px = thick } } });
                try self.staged.addProp(idx, .{ .tag = .height, .value = .{ .length = .fill } });
            }
            if (opts.color) |c| try self.setProp(idx, .background_color, c);
            if (opts.margin) |m| try self.staged.addProp(idx, .{ .tag = .margin, .value = .{ .insets = m } });
        }

        /// A word or number on a coloured pill.
        pub fn badge(self: *Self, key: anytype, text: []const u8, opts: BadgeOptions) !void {
            try self.ensureEpoch();
            const idx = try self.staged.appendNode(self.parent_index, ids.normalizeKey(key), .badge, .none);
            const copied = try self.staged.copyString(text);
            var node = &self.staged.nodes.items[idx];
            node.label_slice = copied;
            node.accessible_name_slice = copied;
            node.role = .badge;
            try self.staged.addProp(idx, .{ .tag = .badge_variant, .value = .{ .badge_variant_val = opts.variant } });
            try self.staged.addProp(idx, .{ .tag = .font_size, .value = .{ .f32_val = opts.font_size } });
            try self.applyLayout(idx, opts);
            if (opts.corner_radius > 0) try self.staged.addProp(idx, .{ .tag = .corner_radius, .value = .{ .f32_val = opts.corner_radius } });
        }

        /// A picture from a file, encoded bytes or a texture. Files and bytes
        /// are decoded on another thread and cached for the window: nodes
        /// showing the same source share one decode and one texture. Until it
        /// is ready the node shows `placeholder`; a node without a width or
        /// height of its own takes the picture's size once it is known. An SVG
        /// is drawn for the size it is shown at, so it is always sharp.
        pub fn image(self: *Self, key: anytype, source: ImageSource, opts: ImageOptions) !void {
            try self.ensureEpoch();
            const idx = try self.staged.appendNode(self.parent_index, ids.normalizeKey(key), .image, .none);
            var node = &self.staged.nodes.items[idx];
            node.role = if (opts.accessible_name != null) .image else .none;
            if (opts.accessible_name) |an| node.accessible_name_slice = try self.staged.copyString(an);
            switch (source) {
                .texture => |id| try self.staged.addProp(idx, .{ .tag = .image_id, .value = .{ .u32_val = id } }),
                else => {
                    const plain = image_source.keyOf(source);
                    const k = if (opts.mask) image_source.maskKey(plain) else plain;
                    const kept: ImageSource = switch (source) {
                        .path => |p| .{ .path = try self.staged.copyString(p) },
                        .bytes => |b| .{ .bytes = try self.staged.copyString(b) },
                        else => source,
                    };
                    try self.staged.images.append(self.staged.allocator, .{ .node_index = idx, .source = kept, .key = k, .mask = opts.mask });
                    try self.staged.addProp(idx, .{ .tag = .image_key, .value = .{ .u32_val = @truncate(k) } });
                },
            }
            try self.staged.addProp(idx, .{ .tag = .image_fit, .value = .{ .image_fit_val = opts.fit } });
            try self.staged.addProp(idx, .{ .tag = .image_align, .value = .{ .f32x4 = .{ opts.alignment[0], opts.alignment[1], if (opts.show_error) 1 else 0, if (opts.sampling == .nearest) 1 else 0 } } });
            try self.staged.addProp(idx, .{ .tag = .source_uv, .value = .{ .rect = opts.source_uv } });
            const tint: Input(core.color.Rgba) = opts.tint orelse if (opts.mask) .{ .themed = .foreground } else .val(core.color.Rgba.white);
            try self.setProp(idx, .foreground_color, tint);
            if (opts.placeholder) |c| try self.setProp(idx, .image_placeholder, c);
            if (opts.continuous_corners) try self.staged.addProp(idx, .{ .tag = .continuous_corners, .value = .{ .bool_val = true } });
            try self.applyLayout(idx, opts);
            if (opts.corner_radius > 0) try self.staged.addProp(idx, .{ .tag = .corner_radius, .value = .{ .f32_val = opts.corner_radius } });
            if (opts.corner_radii) |cr| try self.staged.addProp(idx, .{ .tag = .corner_radii, .value = .{ .radii = cr } });
            if (opts.pointer_transparent) try self.staged.addProp(idx, .{ .tag = .pointer_transparent, .value = .{ .bool_val = true } });
        }

        /// A container whose background is drawn by custom shader material
        /// `id`, with `uniforms` (exactly the material's uniform size) and
        /// up to four `textures` (registered textures or images, which load
        /// through the window's cache; until they do the material is not
        /// drawn). Children are drawn on top.
        pub fn material(self: *Self, key: anytype, id: MaterialId, uniforms: []const u8, textures: []const ImageSource, opts: MaterialOptions) !Self {
            if (textures.len > max_material_textures) return error.TooManyMaterialTextures;
            const child_w = try self.emitContainer(.column, key, opts.container, .none);
            const idx = child_w.parent_index;
            const a = self.staged.text_arena.allocator();
            const kept = try a.alloc(ImageSource, textures.len);
            for (textures, kept) |t, *k| k.* = switch (t) {
                .path => |p| .{ .path = try a.dupe(u8, p) },
                .bytes => |b| .{ .bytes = try a.dupe(u8, b) },
                else => t,
            };
            try self.staged.materials.append(self.staged.allocator, .{
                .node_index = idx,
                .id = @backingInt(id),
                .uniforms = try a.dupe(u8, uniforms),
                .textures = kept,
            });
            try self.staged.addProp(idx, .{ .tag = .material_id, .value = .{ .u32_val = @backingInt(id) } });
            try self.staged.addProp(idx, .{ .tag = .foreground_color, .value = .{ .color = opts.tint } });
            return child_w;
        }

        /// Container surface painted with a GPU linear, radial, or 4-corner mesh gradient
        /// honoring native corner radii without consuming clip slots.
        pub fn gradient(self: *Self, key: anytype, opts: GradientOptions) !Self {
            const child_w = try self.emitContainer(.gradient, key, opts.container, .none);
            const idx = child_w.parent_index;
            try self.staged.addProp(idx, .{ .tag = .gradient_kind, .value = .{ .gradient_kind_val = opts.kind } });
            try self.setProp(idx, .gradient_start_color, opts.start_color);
            try self.setProp(idx, .gradient_end_color, opts.end_color);
            if (opts.extra_a) |c| try self.setProp(idx, .gradient_extra_a, c);
            if (opts.extra_b) |c| try self.setProp(idx, .gradient_extra_b, c);
            try self.staged.addProp(idx, .{ .tag = .gradient_axis, .value = .{ .f32x4 = opts.axis } });
            if (opts.stops.len > 0) try self.stageGradientStops(idx, opts.stops);
            return child_w;
        }

        /// An interactive box to build a control of your own in: it takes
        /// focus, sends `activate`, and has the states of a button.
        pub fn control(self: *Self, key: anytype, opts: ControlOptions(Action)) !Self {
            try self.ensureEpoch();
            const idx = try self.staged.appendNode(self.parent_index, ids.normalizeKey(key), .control, .none);
            var node = &self.staged.nodes.items[idx];
            node.role = switch (opts.behavior) {
                .toggle => .toggle_button,
                .checkbox => .checkbox,
                .radio => .radio,
                .input => .text_input,
                .combobox => .combobox,
                .option => .option,
                .dialog => .dialog,
                .tab => .tab,
                else => .button,
            };
            node.actionable = true;
            node.enabled = try opts.enabled.current(self.graph);
            node.busy = opts.busy;
            node.selected = try opts.selected.current(self.graph);
            node.checked = try opts.checked.current(self.graph);
            node.focusable = opts.focusable and node.enabled;
            if (opts.name) |n| node.accessible_name_slice = try self.staged.copyString(n);
            try self.applyLayout(idx, opts);
            try self.bindFlag(idx, .enabled, opts.enabled);
            try self.bindFlag(idx, .selected, opts.selected);
            try self.bindFlag(idx, .checked, opts.checked);
            try self.staged.addProp(idx, .{ .tag = .control_behavior, .value = .{ .behavior_val = opts.behavior } });
            if (opts.activate) |act| try self.recordAction(idx, .activate, act);
            return self.childWriter(idx);
        }

        /// A glyph of an icon font the app ships. For the built-in marks use
        /// `glyph`.
        pub fn icon(self: *Self, key: anytype, icon_id: u32, opts: IconOptions) !void {
            try self.ensureEpoch();
            const idx = try self.staged.appendNode(self.parent_index, ids.normalizeKey(key), .icon, .none);
            var node = &self.staged.nodes.items[idx];
            node.role = if (opts.decorative) .none else .image;
            if (opts.name) |n| node.accessible_name_slice = try self.staged.copyString(n);
            try self.staged.addProp(idx, .{ .tag = .image_id, .value = .{ .u32_val = icon_id } });
            try self.applyLayout(idx, opts);
            if (opts.tint) |value| try self.setProp(idx, .foreground_color, value);
        }

        /// The ring that shows where the keyboard focus is, for a control of
        /// your own.
        pub fn focusRing(self: *Self, key: anytype, offset: f32) !void {
            try self.ensureEpoch();
            const idx = try self.staged.appendNode(self.parent_index, ids.normalizeKey(key), .focus_ring, .none);
            self.staged.nodes.items[idx].role = .none;
            try self.staged.addProp(idx, .{ .tag = .border_width, .value = .{ .f32_val = offset } });
        }

        /// Empty room. With `.fill`, it pushes what follows to the end.
        pub fn spacer(self: *Self, key: anytype, size: props_mod.Length) !void {
            try self.ensureEpoch();
            const idx = try self.staged.appendNode(self.parent_index, ids.normalizeKey(key), .spacer, .none);
            switch (size) {
                .fill, .auto => try self.staged.addProp(idx, .{ .tag = .flex_grow, .value = .{ .f32_val = 1.0 } }),
                .px, .dp, .percent => {
                    try self.staged.addProp(idx, .{ .tag = .flex_basis, .value = .{ .length = size } });
                    try self.staged.addProp(idx, .{ .tag = .flex_shrink, .value = .{ .f32_val = 0.0 } });
                    try self.staged.addProp(idx, .{ .tag = .height, .value = .{ .length = size } });
                },
            }
        }

        /// A plain field. `textField` can do more.
        pub fn input(self: *Self, key: anytype, placeholder: []const u8, enabled: bool) !void {
            try self.ensureEpoch();
            const idx = try self.staged.appendNode(self.parent_index, ids.normalizeKey(key), .input, .none);
            var node = &self.staged.nodes.items[idx];
            node.role = .text_input;
            node.actionable = true;
            node.enabled = enabled;
            node.focusable = enabled;
            if (placeholder.len > 0) {
                node.accessible_name_slice = try self.staged.copyString(placeholder);
            }
        }

        /// A line of text to edit. The field keeps its own text: `change` tells
        /// the app, `Ui.setText` replaces it.
        pub fn textField(self: *Self, key: anytype, opts: TextFieldOptions(Action)) !void {
            try self.ensureEpoch();
            const idx = try self.staged.appendNode(self.parent_index, ids.normalizeKey(key), .input, .none);
            const is_enabled = try opts.enabled.current(self.graph);
            var node = &self.staged.nodes.items[idx];
            node.role = .text_input;
            node.actionable = true;
            node.enabled = is_enabled;
            node.focusable = is_enabled;
            if (opts.placeholder.len > 0) {
                const ph = try self.staged.copyString(opts.placeholder);
                node.placeholder_slice = ph;
                node.accessible_name_slice = if (opts.accessible_name) |an| try self.staged.copyString(an) else ph;
                try self.staged.addProp(idx, .{ .tag = .placeholder, .value = .{ .u32_val = 0 } });
                // Store placeholder text in `label_slice` only as initial value when provided;
                // placeholder itself is read from accessible_name when empty.
                if (opts.initial_text.len > 0) {
                    node.label_slice = try self.staged.copyString(opts.initial_text);
                }
            } else {
                if (opts.accessible_name) |an| node.accessible_name_slice = try self.staged.copyString(an);
                if (opts.initial_text.len > 0) node.label_slice = try self.staged.copyString(opts.initial_text);
            }
            if (opts.value) |text| {
                node.label_slice = try self.staged.copyString(text);
                try self.staged.addProp(idx, .{ .tag = .controlled, .value = .{ .bool_val = true } });
            }
            try self.applyStyle(idx, opts.style);
            try self.applyLayout(idx, opts);
            if (opts.font_size) |fs| try self.staged.addProp(idx, .{ .tag = .font_size, .value = .{ .f32_val = fs } });
            if (opts.family) |name| self.staged.nodes.items[idx].font_family_slice = try self.staged.copyString(name);
            if (opts.read_only) try self.staged.addProp(idx, .{ .tag = .read_only, .value = .{ .bool_val = true } });
            if (opts.password) try self.staged.addProp(idx, .{ .tag = .password, .value = .{ .bool_val = true } });
            if (opts.max_bytes) |mb| try self.staged.addProp(idx, .{ .tag = .max_bytes, .value = .{ .u32_val = @intCast(mb) } });
            try self.bindFlag(idx, .enabled, opts.enabled);
            if (opts.change) |h| try self.recordAction(idx, .text_change, h.action);
            if (opts.caret) |h| try self.recordAction(idx, .caret_change, h.action);
            if (opts.submit) |act| try self.recordAction(idx, .submit, act);
            if (opts.cancel) |act| try self.recordAction(idx, .dismiss, act);
            if (opts.arrow_up) |act| try self.recordAction(idx, .nav_up, act);
            if (opts.arrow_down) |act| try self.recordAction(idx, .nav_down, act);
        }

        /// A multi-line text editor: line breaks, soft wrap, vertical caret
        /// movement, scrolling that follows the caret, undo, and input
        /// methods across lines.
        pub fn textArea(self: *Self, key: anytype, opts: TextAreaOptions(Action)) !void {
            try self.ensureEpoch();
            const idx = try self.staged.appendNode(self.parent_index, ids.normalizeKey(key), .input, .none);
            const is_enabled = try opts.enabled.current(self.graph);
            var node = &self.staged.nodes.items[idx];
            node.role = .text_input;
            node.actionable = true;
            node.enabled = is_enabled;
            node.focusable = is_enabled;
            if (opts.placeholder.len > 0) {
                node.placeholder_slice = try self.staged.copyString(opts.placeholder);
                try self.staged.addProp(idx, .{ .tag = .placeholder, .value = .{ .u32_val = 0 } });
            }
            if (opts.accessible_name orelse if (opts.placeholder.len > 0) opts.placeholder else null) |an| node.accessible_name_slice = try self.staged.copyString(an);
            if (opts.value) |text| {
                node.label_slice = try self.staged.copyString(text);
                try self.staged.addProp(idx, .{ .tag = .controlled, .value = .{ .bool_val = true } });
            } else if (opts.initial_text.len > 0) node.label_slice = try self.staged.copyString(opts.initial_text);
            var bits: u32 = 0;
            if (!opts.wrap) bits |= props_mod.multiline_no_wrap;
            if (opts.tab_inserts) bits |= props_mod.multiline_tab_inserts;
            if (opts.submit_on_enter) bits |= props_mod.multiline_enter_submits;
            try self.staged.addProp(idx, .{ .tag = .multiline, .value = .{ .u32_val = bits } });
            if (opts.line_height) |h| try self.staged.addProp(idx, .{ .tag = .line_height, .value = .{ .f32_val = h } });
            try self.staged.addProp(idx, .{ .tag = .visible_lines, .value = .{ .u32_val = @max(1, opts.rows) } });
            try self.applyStyle(idx, opts.style);
            try self.applyLayout(idx, opts);
            if (opts.font_size) |fs| try self.staged.addProp(idx, .{ .tag = .font_size, .value = .{ .f32_val = fs } });
            if (opts.family) |name| self.staged.nodes.items[idx].font_family_slice = try self.staged.copyString(name);
            if (opts.read_only) try self.staged.addProp(idx, .{ .tag = .read_only, .value = .{ .bool_val = true } });
            if (opts.max_bytes) |mb| try self.staged.addProp(idx, .{ .tag = .max_bytes, .value = .{ .u32_val = @intCast(mb) } });
            try self.bindFlag(idx, .enabled, opts.enabled);
            if (opts.change) |h| try self.recordAction(idx, .text_change, h.action);
            if (opts.caret) |h| try self.recordAction(idx, .caret_change, h.action);
            if (opts.submit) |act| try self.recordAction(idx, .submit, act);
            if (opts.cancel) |act| try self.recordAction(idx, .dismiss, act);
        }

        /// `ctx` is kept and passed back on every rebuild, so it must be a pointer
        /// that outlives the view (normally the app itself), never a stack value.
        ///
        /// Scoped reactive subtree boundary: reads performed inside `build_fn`
        /// subscribe ONLY this container mount so mutating a source read here
        /// rebuilds only this subtree without rerunning sibling scopes or root.
        pub fn scope(
            self: *Self,
            key: anytype,
            opts: ContainerOptions,
            ctx: anytype,
            comptime build_fn: fn (@TypeOf(ctx), *Self) anyerror!void,
        ) !void {
            try self.ensureEpoch();
            const idx = try self.staged.appendNode(self.parent_index, ids.normalizeKey(key), .column, .none);
            self.staged.nodes.items[idx].role = .group;
            self.staged.nodes.items[idx].is_scope = true;
            try self.applyContainerOpts(idx, opts);

            const Trampoline = struct {
                fn call(
                    raw_ctx: ?*anyopaque,
                    st: *descriptor.StagedTree,
                    g: *reactive.Graph,
                    diag_raw: *anyopaque,
                    parent_idx: u32,
                    rec_ctx: ?*anyopaque,
                    rec_fn: ?*const fn (?*anyopaque, u32, descriptor.HandlerEvent, []const u8) anyerror!void,
                ) anyerror!void {
                    const typed_ctx: @TypeOf(ctx) = @ptrCast(@alignCast(raw_ctx.?));
                    const typed_diag: *errors.Diagnostic = @ptrCast(@alignCast(diag_raw));
                    var writer: Self = .{
                        .staged = st,
                        .graph = g,
                        .diagnostic = typed_diag,
                        .parent_index = parent_idx,
                        .epoch = st.epoch,
                        .recorder = .{ .ctx = rec_ctx, .record_fn = rec_fn },
                    };
                    try build_fn(typed_ctx, &writer);
                }
            };

            const sidx = self.staged.scopes.items.len;
            try self.staged.scopes.append(self.staged.allocator, .{
                .node_index = idx,
                .ctx = ctx,
                .build_fn = Trampoline.call,
            });
            const prev_target = self.staged.active_scope_target;
            self.staged.active_scope_target = sidx + 1;
            defer self.staged.active_scope_target = prev_target;

            var child_w = self.childWriter(idx);
            try build_fn(ctx, &child_w);
        }

        /// The owner of the nearest enclosing `scope` (or the window's root):
        /// keyed local state with `remember`, and `effect`, `onMount`,
        /// `onUnmount` hooks that start after a commit. See `zer0.ui.owner`.
        /// Not available while a virtual list builds its rows: give the row
        /// a `scope` of its own instead.
        pub fn owner(self: *Self) !owner_mod.Owner {
            try self.ensureEpoch();
            const store = self.staged.owners orelse return error.NoOwnerHere;
            var idx = self.parent_index;
            while (idx != 0 and !self.staged.nodes.items[idx].is_scope) idx = self.staged.nodes.items[idx].parent_index;
            return store.ownerAt(self.staged.nodes.items[idx].path, idx);
        }

        /// Declare a background-loaded value owned by the nearest scope
        /// (`Owner.resource`) and read it, so the scope rebuilds as it goes
        /// from pending to ready or failed:
        ///
        /// ```zig
        /// fn search(task: zer0.Task, q: []const u8) !Hits { ... }
        /// switch (try v.resource(.hits, search, .{ .input = query, .debounce_ms = 90 })) {
        ///     .ready => |hits| ..., .pending, .idle => ..., .refreshing => |r| ..., .failed => |f| ...,
        /// }
        /// ```
        pub fn resource(
            self: *Self,
            key: anytype,
            comptime start: anytype,
            opts: owner_mod.ResourceOptions(owner_mod.InputOf(start), owner_mod.ValueOf(start)),
        ) !reactive.Load(owner_mod.ValueOf(start)) {
            const o = try self.owner();
            return self.read(try o.resource(key, start, opts));
        }

        /// A `scope` whose builder also gets its owner:
        ///
        /// ```zig
        /// try v.component(.details, .{}, app, struct {
        ///     fn build(a: *App, w: *zer0.View(Action), o: zer0.Owner) !void {
        ///         const open = try o.remember(.open, bool, false);
        ///         ...
        ///     }
        /// }.build);
        /// ```
        pub fn component(
            self: *Self,
            key: anytype,
            opts: ContainerOptions,
            ctx: anytype,
            comptime build_fn: fn (@TypeOf(ctx), *Self, owner_mod.Owner) anyerror!void,
        ) !void {
            const WithOwner = struct {
                fn build(c: @TypeOf(ctx), w: *Self) anyerror!void {
                    return build_fn(c, w, try w.owner());
                }
            };
            return self.scope(key, opts, ctx, WithOwner.build);
        }

        /// A container that lays its children out in columns and rows.
        ///
        /// ```zig
        /// var g = try v.grid(.cards, .{ .columns = .autoFill(&.{ .minmax(.{ .px = 160 }, .{ .fr = 1 }) }), .gap = 12 });
        /// try g.label(.title, "Wide", .{});
        /// try g.place(.{ .column_span = 2 });
        /// ```
        pub fn grid(self: *Self, key: anytype, opts: GridOptions) !Self {
            const w = try self.emitContainer(.column, key, opts.container, .none);
            var buf: [1024]u8 = undefined;
            const bytes = grid_mod.encode(.{
                .columns = opts.columns,
                .rows = opts.rows,
                .auto_columns = opts.auto_columns,
                .auto_rows = opts.auto_rows,
                .flow = opts.flow,
                .gap = opts.gap,
                .column_gap = opts.column_gap,
                .row_gap = opts.row_gap,
                .justify_items = opts.justify_items,
            }, &buf) catch {
                self.diagnostic.clear();
                self.diagnostic.setMessage("grid {any} has more tracks than fit in 1 KiB", .{ids.normalizeKey(key)});
                return error.CapacityExceeded;
            };
            self.staged.nodes.items[w.parent_index].grid_slice = try self.staged.copyString(bytes);
            return w;
        }

        /// Put the widget added last at a place in the grid it is in, for
        /// widgets whose options have no `column` and `row`.
        pub fn place(self: *Self, at: grid_mod.Place) !void {
            try self.ensureEpoch();
            const idx = self.lastIndex() orelse return;
            if (at.isDefault()) return;
            try self.addLateProp(idx, .{ .tag = .grid_place, .value = .{ .f32x4 = at.toRaw() } });
        }

        /// Options of `View.adaptive`.
        pub const AdaptiveOptions = struct {
            container: ContainerOptions = .{},
            /// Widths at which the layout changes, smallest first, up to four.
            /// The build gets how many of them the width reaches: 0 below the
            /// first, 1 from the first to the second, and so on.
            breakpoints: []const f32,
            /// How far past a breakpoint the size has to go before the layout
            /// changes, so a size resting near one does not flip back and forth.
            hysteresis: f32 = 8,
            /// Go by the height the container gets instead of the width.
            by_height: bool = false,
        };

        /// A container that picks its layout by the room it gets rather than
        /// the window's size: a container query. `build_fn` gets the index of
        /// the layout to build (see `AdaptiveOptions.breakpoints`). It builds
        /// again only when that index changes, in the same frame, before
        /// anything is drawn. `ctx` must outlive the view, as for `scope`.
        ///
        /// ```zig
        /// try v.adaptive(.card, .{ .breakpoints = &.{ 360, 720 }, .container = .{ .flex_grow = 1 } }, self, struct {
        ///     fn build(app: *App, w: *View(Action), layout: usize) !void {
        ///         var box = if (layout == 0) try w.column(.box, .{}) else try w.row(.box, .{});
        ///         ...
        ///     }
        /// }.build);
        /// ```
        pub fn adaptive(
            self: *Self,
            key: anytype,
            opts: AdaptiveOptions,
            ctx: anytype,
            comptime build_fn: fn (@TypeOf(ctx), *Self, usize) anyerror!void,
        ) !void {
            if (opts.breakpoints.len == 0 or opts.breakpoints.len > 4) {
                self.diagnostic.clear();
                self.diagnostic.setMessage("adaptive takes one to four breakpoints, {any} has {d}", .{ ids.normalizeKey(key), opts.breakpoints.len });
                return error.InvalidRange;
            }
            var breaks: [4]f32 = @splat(std.math.nan(f32));
            for (opts.breakpoints, 0..) |b, i| breaks[i] = b;
            const Adapt = struct {
                fn build(c: @TypeOf(ctx), w: *Self) anyerror!void {
                    const path = w.staged.nodes.items[w.parent_index].path;
                    const st = if (w.staged.widgets) |store| store.get(path) else widget.State{};
                    try build_fn(c, w, if (st.has_value) @intCast(@max(st.value, 0)) else 0);
                }
            };
            try self.scope(key, opts.container, ctx, Adapt.build);
            const idx = self.lastIndex().?;
            try self.addLateProp(idx, .{ .tag = .adaptive_breaks, .value = .{ .f32x4 = breaks } });
            try self.addLateProp(idx, .{ .tag = .adaptive_how, .value = .{ .f32x4 = .{ @max(opts.hysteresis, 0), if (opts.by_height) 1 else 0, 0, 0 } } });
        }

        /// A column that scrolls when its content is higher than it is.
        pub fn scroll(self: *Self, key: anytype, opts: ContainerOptions) !Self {
            return self.scrollWith(key, opts, .vertical);
        }

        /// As `scroll`, sideways or both ways.
        pub fn scrollWith(self: *Self, key: anytype, opts: ContainerOptions, direction: props_mod.ScrollDirection) !Self {
            const child_w = try self.emitContainer(.scroll, key, opts, .none);
            const idx = child_w.parent_index;
            self.staged.nodes.items[idx].role = .scroll_area;
            if (direction != .vertical) {
                try self.staged.addProp(idx, .{ .tag = .scroll_direction, .value = .{ .scroll_dir_val = direction } });
            }
            return child_w;
        }

        /// Options of `View.virtualList`.
        pub const VirtualListOptions = struct {
            /// The scroll area. Give it a height, or let it grow into one.
            container: ContainerOptions = .{},
            /// How many rows there are, and how high.
            rows: union(enum) {
                /// `count` rows of equal height.
                uniform: struct { count: usize, height: f32 },
                /// One height per row, copied during the call.
                heights: []const f32,
                /// `count` rows built at their natural height. `height` is the
                /// guess for rows not yet built; each row is measured once built
                /// and the guess corrected, keeping what is in sight still.
                estimated: struct { count: usize, height: f32 },
            },
            /// While scrolled to the end, stay at the end as rows are added or
            /// grow, as a chat log does.
            follow_end: bool = false,
            /// Sent with the rows in sight whenever they change, to fetch
            /// data around them.
            visible: ?payload.Handler(Action, @import("virtual_list.zig").ListRange) = null,
            /// Extra rows built beyond each edge of the viewport.
            overscan: usize = 2,
            /// Id passed to `Key.item` for the selected row. Bind it so that moving
            /// the selection does not rebuild the list. 0 means no selection.
            active_item: ?Input(u64) = null,
            /// Position of the selected row, used to scroll it into view.
            /// `maxInt(u64)` means none.
            active_index: ?Input(u64) = null,
            /// Changing this value reveals the active row.
            reveal_seq: Input(u64) = .val(0),
            /// Keep the active row in view when the list changes its height.
            reveal_on_resize: bool = true,
        };

        /// A scrolling list that builds only the rows near the viewport.
        /// `ctx` must outlive the view, as for `scope`.
        pub fn virtualList(
            self: *Self,
            key: anytype,
            opts: VirtualListOptions,
            ctx: anytype,
            comptime build_row_fn: fn (@TypeOf(ctx), *Self, usize) anyerror!void,
        ) !void {
            try self.ensureEpoch();
            const idx = try self.staged.appendNode(self.parent_index, ids.normalizeKey(key), .virtual_list, .none);
            self.staged.nodes.items[idx].role = .listbox;
            try self.applyContainerOpts(idx, opts.container);
            try self.staged.addProp(idx, .{ .tag = .clip_mode, .value = .{ .clip_val = .bounds } });

            const Trampoline = struct {
                fn call(
                    raw_ctx: ?*anyopaque,
                    st: *descriptor.StagedTree,
                    g: *reactive.Graph,
                    diag_raw: *anyopaque,
                    parent_idx: u32,
                    row_idx: usize,
                    rec_ctx: ?*anyopaque,
                    rec_fn: ?*const fn (?*anyopaque, u32, descriptor.HandlerEvent, []const u8) anyerror!void,
                ) anyerror!void {
                    const typed_ctx: @TypeOf(ctx) = @ptrCast(@alignCast(raw_ctx.?));
                    const typed_diag: *errors.Diagnostic = @ptrCast(@alignCast(diag_raw));
                    var writer: Self = .{
                        .staged = st,
                        .graph = g,
                        .diagnostic = typed_diag,
                        .parent_index = parent_idx,
                        .epoch = st.epoch,
                        .recorder = .{ .ctx = rec_ctx, .record_fn = rec_fn },
                    };
                    try build_row_fn(typed_ctx, &writer, row_idx);
                }
            };

            var entry: descriptor.StagedVirtualList = .{
                .node_index = idx,
                .item_count = 0,
                .row_height = 1.0,
                .overscan = opts.overscan,
                .ctx = ctx,
                .build_row_fn = Trampoline.call,
                .reveal_on_resize = opts.reveal_on_resize,
                .follow_end = opts.follow_end,
                .row_key_fn = rowKeyFn(@TypeOf(ctx)),
            };
            if (opts.visible) |h| try self.recordAction(idx, .scroll, h.action);
            switch (opts.rows) {
                .uniform => |rows| {
                    entry.item_count = rows.count;
                    entry.row_height = @max(rows.height, 1.0);
                },
                .heights => |heights| {
                    entry.item_count = heights.len;
                    entry.row_height = if (heights.len > 0) @max(heights[0], 1.0) else 32.0;
                    entry.row_heights = try self.staged.copyF32Slice(heights);
                },
                .estimated => |rows| {
                    entry.item_count = rows.count;
                    entry.row_height = @max(rows.height, 1.0);
                    entry.estimated = true;
                },
            }
            if (opts.active_item) |item| switch (item) {
                .fixed => |id| entry.active_key = if (id == 0) null else ids.Key.item(id),
                .cell => |src| entry.active_item_id_source = src.node,
                .themed => {},
            };
            if (opts.active_index) |index| switch (index) {
                .fixed => |i| entry.active_index = if (i == std.math.maxInt(u64)) null else @intCast(i),
                .cell => |src| entry.active_index_source = src.node,
                .themed => {},
            };
            switch (opts.reveal_seq) {
                .fixed => |seq| entry.reveal_seq = seq,
                .cell => |src| entry.reveal_seq_source = src.node,
                .themed => {},
            }
            try self.staged.virtual_lists.append(self.staged.allocator, entry);
        }

        /// When `ctx` points to a type with `pub fn rowKey(self, index: usize) u64`,
        /// returning a stable id for the item at `index`, a list keeps the row
        /// in sight where it is when rows are inserted or removed above it.
        fn rowKeyFn(comptime Ctx: type) ?descriptor.RowKeyFn {
            const info = @typeInfo(Ctx);
            if (info != .pointer) return null;
            const T = info.pointer.child;
            if (@typeInfo(T) != .@"struct" or !@hasDecl(T, "rowKey")) return null;
            return struct {
                fn call(raw: ?*anyopaque, index: usize) u64 {
                    const typed: Ctx = @ptrCast(@alignCast(raw.?));
                    return T.rowKey(typed, index);
                }
            }.call;
        }

        /// Options of `View.virtualGrid`.
        pub const VirtualGridOptions = struct {
            /// The scroll area. Give it a size, or let it grow into one.
            container: ContainerOptions = .{},
            /// How many rows and columns there are.
            rows: usize,
            columns: usize,
            /// The size of every cell, unless the options below say otherwise.
            row_height: f32 = 28,
            column_width: f32 = 100,
            /// One height per row, or one width per column, copied during the call.
            row_heights: ?[]const f32 = null,
            column_widths: ?[]const f32 = null,
            /// Leading rows and columns that stay in view while the rest
            /// scrolls under them: table headers.
            sticky_rows: usize = 0,
            sticky_columns: usize = 0,
            /// Extra rows and columns built beyond each edge of the view.
            overscan_rows: usize = 2,
            overscan_columns: usize = 1,
            /// What screen readers call it.
            accessible_name: ?[]const u8 = null,
        };

        /// A grid that scrolls both ways and builds only the cells near the
        /// view: a spreadsheet, a large table. `build_cell_fn` fills the cell
        /// at a row and column; the cell is sized and placed for it. `ctx`
        /// must outlive the view, as for `virtualList`.
        pub fn virtualGrid(
            self: *Self,
            key: anytype,
            opts: VirtualGridOptions,
            ctx: anytype,
            comptime build_cell_fn: fn (@TypeOf(ctx), *Self, usize, usize) anyerror!void,
        ) !void {
            try self.ensureEpoch();
            const idx = try self.staged.appendNode(self.parent_index, ids.normalizeKey(key), .scroll, .none);
            self.staged.nodes.items[idx].role = .table;
            if (opts.accessible_name) |n| self.staged.nodes.items[idx].accessible_name_slice = try self.staged.copyString(n);
            try self.applyContainerOpts(idx, opts.container);
            try self.staged.addProp(idx, .{ .tag = .scroll_direction, .value = .{ .scroll_dir_val = .both } });

            const Trampoline = struct {
                fn call(
                    raw_ctx: ?*anyopaque,
                    st: *descriptor.StagedTree,
                    g: *reactive.Graph,
                    diag_raw: *anyopaque,
                    parent_idx: u32,
                    row_idx: usize,
                    col_idx: usize,
                    rec_ctx: ?*anyopaque,
                    rec_fn: ?*const fn (?*anyopaque, u32, descriptor.HandlerEvent, []const u8) anyerror!void,
                ) anyerror!void {
                    const typed_ctx: @TypeOf(ctx) = @ptrCast(@alignCast(raw_ctx.?));
                    const typed_diag: *errors.Diagnostic = @ptrCast(@alignCast(diag_raw));
                    var writer: Self = .{
                        .staged = st,
                        .graph = g,
                        .diagnostic = typed_diag,
                        .parent_index = parent_idx,
                        .epoch = st.epoch,
                        .recorder = .{ .ctx = rec_ctx, .record_fn = rec_fn },
                    };
                    try build_cell_fn(typed_ctx, &writer, row_idx, col_idx);
                }
            };
            try self.staged.virtual_grids.append(self.staged.allocator, .{
                .node_index = idx,
                .rows = opts.rows,
                .cols = opts.columns,
                .row_height = @max(opts.row_height, 1),
                .col_width = @max(opts.column_width, 1),
                .row_heights = if (opts.row_heights) |h| try self.staged.copyF32Slice(h) else null,
                .col_widths = if (opts.column_widths) |w| try self.staged.copyF32Slice(w) else null,
                .sticky_rows = opts.sticky_rows,
                .sticky_cols = opts.sticky_columns,
                .overscan_rows = opts.overscan_rows,
                .overscan_cols = opts.overscan_columns,
                .ctx = ctx,
                .build_cell_fn = Trampoline.call,
            });
        }

        pub fn combobox(self: *Self, key: anytype, name: []const u8) !Self {
            try self.ensureEpoch();
            const idx = try self.staged.appendNode(self.parent_index, ids.normalizeKey(key), .combobox, .none);
            var node = &self.staged.nodes.items[idx];
            node.role = .combobox;
            node.actionable = true;
            node.focusable = true;
            node.accessible_name_slice = try self.staged.copyString(name);
            return self.childWriter(idx);
        }

        pub fn optionRow(self: *Self, key: anytype, text: []const u8, selected: bool, enabled: bool, activate: ?Action) !void {
            try self.ensureEpoch();
            const idx = try self.staged.appendNode(self.parent_index, ids.normalizeKey(key), .option_row, .none);
            const copied = try self.staged.copyString(text);
            var node = &self.staged.nodes.items[idx];
            node.label_slice = copied;
            node.accessible_name_slice = copied;
            node.role = .option;
            node.actionable = true;
            node.selected = selected;
            node.enabled = enabled;
            if (activate) |act| try self.recordAction(idx, .activate, act);
        }

        /// Dots that burst or stream from a point of this box. Decorative:
        /// screen readers skip it, and reduced motion stops new dots.
        pub fn particles(self: *Self, key: anytype, opts: motion_spec.Particles) !void {
            try self.ensureEpoch();
            const idx = try self.staged.appendNode(self.parent_index, ids.normalizeKey(key), .layer, .none);
            self.staged.nodes.items[idx].role = .none;
            try self.staged.addProp(idx, .{ .tag = .width, .value = .{ .length = opts.width } });
            try self.staged.addProp(idx, .{ .tag = .height, .value = .{ .length = opts.height } });
            try self.staged.addProp(idx, .{ .tag = .pointer_transparent, .value = .{ .bool_val = true } });
            try motion_spec.stageParticles(self.staged, idx, opts);
        }

        /// An empty canvas. `canvasWith` paints.
        pub fn canvas(self: *Self, key: anytype, accessible_name: []const u8) !void {
            return self.canvasWith(key, .{ .accessible_name = accessible_name });
        }

        /// A box the app paints itself, through `paint_fn`. It draws with every
        /// frame, and nothing is built for what it paints.
        pub fn canvasWith(self: *Self, key: anytype, opts: CanvasOptions) !void {
            try self.ensureEpoch();
            const idx = try self.staged.appendNode(self.parent_index, ids.normalizeKey(key), .canvas, .none);
            var node = &self.staged.nodes.items[idx];
            node.role = opts.role;
            if (opts.accessible_name.len > 0) {
                node.accessible_name_slice = try self.staged.copyString(opts.accessible_name);
            }
            try self.applyLayout(idx, opts);
            if (opts.corner_radius > 0) try self.staged.addProp(idx, .{ .tag = .corner_radius, .value = .{ .f32_val = opts.corner_radius } });
            if (opts.background) |bg| try self.setProp(idx, .background_color, bg);
            if (opts.pointer_transparent) try self.staged.addProp(idx, .{ .tag = .pointer_transparent, .value = .{ .bool_val = true } });
            if (opts.paint_fn) |pfn| {
                try self.staged.canvases.append(self.staged.allocator, .{
                    .node_index = idx,
                    .ctx = opts.ctx,
                    .paint_fn = pfn,
                    .hit_painted = opts.hit == .painted,
                    .hit_fn = opts.hit_fn,
                    .measure_fn = opts.measure_fn,
                    .version = opts.version,
                });
                if (opts.measure_fn != null) try self.staged.addProp(idx, .{ .tag = .canvas_measure, .value = .{ .u32_val = opts.revision } });
            }
        }

        /// Map a child component writer whose actions wrap into `Action`
        /// (`PickerAction -> ShellAction`, spec/39-authoring.md).
        pub fn child(
            self: *Self,
            key: anytype,
            comptime ChildAction: type,
            comptime wrap_fn: fn (ChildAction) Action,
        ) !View(ChildAction) {
            try self.ensureEpoch();
            const idx = try self.staged.appendNode(self.parent_index, ids.normalizeKey(key), .stack, .none);
            self.staged.nodes.items[idx].role = .group;
            const adapter = try self.staged.text_arena.allocator().create(ChildActionAdapter(ChildAction, Action));
            adapter.* = .{
                .parent = self.recorder,
                .wrap_fn = wrap_fn,
            };
            return .{
                .staged = self.staged,
                .graph = self.graph,
                .diagnostic = self.diagnostic,
                .parent_index = idx,
                .epoch = self.epoch,
                .recorder = .{
                    .ctx = adapter,
                    .record_fn = ChildActionAdapter(ChildAction, Action).forward,
                },
            };
        }

        /// Attach an action to a staged node. For writing new widgets.
        pub fn recordAction(self: *Self, node_idx: u32, event: descriptor.HandlerEvent, action: Action) !void {
            if (self.recorder.record_fn) |rec_fn| {
                const bytes = if (@sizeOf(Action) > 0) std.mem.asBytes(&action) else &.{};
                try rec_fn(self.recorder.ctx, node_idx, event, bytes);
            }
        }
    };
}

test "view writer detects escaped builder after epoch ends" {
    var g = reactive.Graph.init(std.testing.allocator);
    defer g.deinit();
    var staged = descriptor.StagedTree.init(std.testing.allocator);
    defer staged.deinit();
    var diag: errors.Diagnostic = .{};

    try staged.begin(1);
    const Action = union(enum) { ping };
    var v = View(Action).root(&staged, &g, &diag, .{});
    try v.button(.ok, .{ .label = "OK", .activate = .ping });
    staged.end();

    try std.testing.expectError(error.EscapedBuilder, v.label(.late, "Oops", .{}));
    try std.testing.expectEqual(errors.DiagnosticKind.escaped_builder, diag.kind);
}
