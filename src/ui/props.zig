//! Typed UI property tags, values, explicit equality (never comparing struct
//! padding bytes), and conservative dirty-mask classification per
//! spec/07-invalidation.md and spec/39-authoring.md.
const std = @import("std");
const core = @import("../core/root.zig");
const ids = @import("ids.zig");
const widget = @import("widget.zig");

pub const Dirty = core.flags.Dirty;
pub const DirtySet = core.flags.DirtySet;

/// Physical or logical dimension with distinct unit representation.
pub const Length = union(enum) {
    auto,
    px: f32,
    dp: f32,
    percent: f32,
    fill,

    pub fn isFixed(self: Length) bool {
        return self == .px or self == .dp;
    }

    pub fn eql(a: Length, b: Length) bool {
        if (@as(std.meta.Tag(Length), a) != @as(std.meta.Tag(Length), b)) return false;
        return switch (a) {
            .auto, .fill => true,
            .px => |v| v == b.px,
            .dp => |v| v == b.dp,
            .percent => |v| v == b.percent,
        };
    }
};

/// Where children sit across the direction they run in.
pub const Align = enum(u8) { start, center, end, stretch, baseline };
/// Where children sit along the direction they run in.
pub const Justify = enum(u8) { start, center, end, space_between, space_around, space_evenly };
/// Whether a full row starts another line.
pub const FlexWrap = enum(u8) { no_wrap, wrap, wrap_reverse };
pub const PositionMode = enum(u8) { relative, absolute };
pub const ClipMode = enum(u8) { none, bounds, rounded };
/// `bare` has no frame or fill until the pointer is over it.
pub const ButtonVariant = enum(u8) { primary, secondary, quiet, destructive, bare };
/// The colour of a badge.
pub const BadgeVariant = enum(u8) { neutral, accent, success, warning, destructive };
pub const ControlBehavior = enum(u8) { none, button, toggle, checkbox, radio, input, combobox, option, dialog, tab, slider, progress };
/// The kind of text, which sets its size and font.
pub const TextRole = enum(u8) { body, caption, title, heading1, heading2, heading3, mono, number };
/// Where long text breaks into lines.
pub const TextWrap = enum(u8) { none, word, glyph };
/// `start` and `end` follow the direction text runs in: `start` is the left
/// edge left to right and the right edge right to left.
pub const TextAlign = enum(u8) { left, center, right, start, end };
/// What the end of cut text looks like.
pub const TextOverflow = enum(u8) { clip, ellipsis };
pub const ScrollDirection = enum(u8) { vertical, horizontal, both };
/// Which way text and rows run. `inherit` takes the parent's, and at the top
/// the window's.
pub const Direction = enum(u8) { inherit, ltr, rtl };
pub const DividerAxis = enum(u8) { horizontal, vertical };
/// How a picture fills its box when their proportions differ.
pub const ImageFit = enum(u8) { contain, cover, fill, none, scale_down };
pub const GradientKind = enum(u8) { linear, radial, mesh, conic };
/// The pointer over a node. Same names as `os.Cursor`.
pub const CursorShape = enum(u8) {
    default,
    pointer,
    text,
    grab,
    grabbing,
    ew_resize,
    ns_resize,
    not_allowed,
    crosshair,
    vertical_text,
    move,
    wait,
    progress,
    help,
    context_menu,
    cell,
    copy,
    alias,
    no_drop,
    zoom_in,
    zoom_out,
    all_scroll,
    nesw_resize,
    nwse_resize,
    col_resize,
    row_resize,
    n_resize,
    s_resize,
    e_resize,
    w_resize,
    ne_resize,
    nw_resize,
    se_resize,
    sw_resize,
};

/// Optional per-edge inset (`NaN` = auto/unset so partial top/right positioning works cleanly).
pub const OptionalInsets = struct {
    top: ?f32 = null,
    right: ?f32 = null,
    bottom: ?f32 = null,
    left: ?f32 = null,

    pub fn toRaw(self: OptionalInsets) [4]f32 {
        const nan = std.math.nan(f32);
        return .{
            self.top orelse nan,
            self.right orelse nan,
            self.bottom orelse nan,
            self.left orelse nan,
        };
    }

    pub fn fromRaw(raw: [4]f32) OptionalInsets {
        return .{
            .top = if (std.math.isNan(raw[0])) null else raw[0],
            .right = if (std.math.isNan(raw[1])) null else raw[1],
            .bottom = if (std.math.isNan(raw[2])) null else raw[2],
            .left = if (std.math.isNan(raw[3])) null else raw[3],
        };
    }
};

/// How a scroll area shows its bars.
pub const ScrollbarMode = enum(u8) {
    always,
    /// Shown while scrolling or pointed at, faded out after a rest.
    auto_hide,
    /// Never shown; the area still scrolls by wheel, keys and touch.
    hidden,

    pub fn fromBits(b: u32) ScrollbarMode {
        if (b & scrollbar_hidden != 0) return .hidden;
        if (b & scrollbar_auto_hide != 0) return .auto_hide;
        return .always;
    }

    pub fn toBits(self: ScrollbarMode) u32 {
        return switch (self) {
            .always => 0,
            .auto_hide => scrollbar_auto_hide,
            .hidden => scrollbar_hidden,
        };
    }
};

/// Bits of the `scrollbars` property.
/// The bars fade out while the area is not scrolled or pointed at.
pub const scrollbar_auto_hide: u32 = 1;
/// No bars at all; the area still scrolls by wheel, keys and touch.
pub const scrollbar_hidden: u32 = 2;

/// Bits of the `input_flags` property.
/// Pointer events handled here do not go on to the handlers of enclosing nodes.
pub const input_stop_pointer: u32 = 1;
/// Pointer events handled here skip the library's own reaction (click, focus, drag, scroll).
pub const input_prevent_pointer: u32 = 2;
/// Key events handled here do not go on to enclosing nodes' key handlers.
pub const input_stop_key: u32 = 4;
/// Key events handled here skip the library's own reaction and `onKeyEvent`.
pub const input_prevent_key: u32 = 8;

/// Bits of the `multiline` property.
pub const multiline_no_wrap: u32 = 1;
pub const multiline_tab_inserts: u32 = 2;
pub const multiline_enter_submits: u32 = 4;

/// The shape of a slider, in logical pixels. The track ends half a thumb
/// before the edges.
pub const SliderLook = struct {
    track: f32 = 6,
    track_radius: f32 = 9999,
    thumb: f32 = 16,
    thumb_radius: f32 = 9999,
    thumb_border: f32 = 2,
    /// How much larger the thumb is under the pointer, and while it is held.
    hover_scale: f32 = 1,
    active_scale: f32 = 1,

    pub fn shape(self: SliderLook) PropValue {
        return .{ .f32x4 = .{ self.track, self.thumb, self.track_radius, self.thumb_radius } };
    }

    pub fn thumbOf(self: SliderLook) PropValue {
        return .{ .f32x4 = .{ self.hover_scale, self.active_scale, self.thumb_border, 0 } };
    }

    pub fn setShape(self: *SliderLook, value: PropValue) void {
        self.track = value.f32x4[0];
        self.thumb = value.f32x4[1];
        self.track_radius = value.f32x4[2];
        self.thumb_radius = value.f32x4[3];
    }

    pub fn setThumb(self: *SliderLook, value: PropValue) void {
        self.hover_scale = value.f32x4[0];
        self.active_scale = value.f32x4[1];
        self.thumb_border = value.f32x4[2];
    }
};

pub const PropTag = enum(ids.PropId) {
    background_color = 1,
    foreground_color = 2,
    border_color = 3,
    opacity = 4,
    translate_x = 5,
    translate_y = 6,
    scale = 7,
    rotation = 8,
    corner_radius = 9,
    border_width = 10,
    gap = 11,
    padding = 12,
    width = 13,
    height = 14,
    min_width = 15,
    max_width = 16,
    min_height = 17,
    max_height = 18,
    align_items = 19,
    justify_content = 20,
    clip_mode = 21,
    clip_radius = 22,
    blur_radius = 23,
    shadow_radius = 24,
    text = 25,
    accessible_name = 26,
    text_role = 27,
    font_size = 28,
    visible = 29,
    enabled = 30,
    busy = 31,
    checked = 32,
    selected = 33,
    active = 34,
    focusable = 35,
    button_variant = 36,
    control_behavior = 37,
    image_id = 38,
    image_fit = 39,
    number_value = 40,
    z_index = 41,
    theme_id = 42,
    pointer_transparent = 43,
    placeholder = 44,
    token_bg = 45,
    token_fg = 46,
    token_border = 47,
    draggable = 48,
    read_only = 49,
    password = 50,
    max_bytes = 51,
    flex_grow = 52,
    flex_shrink = 53,
    flex_basis = 54,
    flex_wrap = 55,
    align_self = 56,
    margin = 57,
    position_mode = 58,
    inset = 59,
    aspect_ratio = 60,
    scroll_direction = 61,
    divider_axis = 62,
    corner_radii = 63,
    backdrop_blur = 64,
    glass_tint = 65,
    content_blur = 66,
    gradient_kind = 67,
    gradient_start_color = 68,
    gradient_end_color = 69,
    gradient_extra_a = 70,
    gradient_extra_b = 71,
    gradient_axis = 72,
    source_uv = 73,
    badge_variant = 74,
    cursor_shape = 75,
    text_wrap = 76,
    text_align = 77,
    max_lines = 78,
    text_overflow = 79,
    font_weight = 80,
    font_italic = 81,
    letter_spacing = 82,
    /// As many times the font size.
    line_height = 662,
    slider_value = 83,
    slider_min = 84,
    slider_max = 85,
    slider_step = 86,
    progress_value = 87,
    indeterminate = 88,
    track_color = 89,
    /// Built-in reactions: click, secondary click, hover, dismissal.
    on_activate = 90,
    on_secondary = 91,
    on_hover = 92,
    on_dismiss = 93,
    on_nav_up = 98,
    on_nav_down = 99,
    on_submit = 100,
    on_text_change = 101,
    overlay = 94,
    nav = 95,
    glyph = 96,
    /// Whether what this control opens is open. Absent when it opens nothing.
    expanded = 97,
    /// Reaction to dragging, for dividers.
    on_drag = 102,
    /// What Left and Right do, when a click does something else.
    on_expand = 109,
    /// How long colours take to follow a state change, in milliseconds.
    transition = 103,
    /// Fade and movement when the node first shows: opacity, x, y, scale.
    enter_from = 104,
    enter_ms = 105,
    /// The field shows the app's value, not only its first one.
    controlled = 106,
    /// What a slider or hex field changes about `channel_base`.
    color_channel = 107,
    channel_base = 108,
    /// Colours per interaction state. The order is what `StateColors` relies on.
    hover_background = 110,
    hover_foreground = 111,
    hover_border = 112,
    pressed_background = 113,
    pressed_foreground = 114,
    pressed_border = 115,
    focused_background = 116,
    focused_foreground = 117,
    focused_border = 118,
    selected_background = 119,
    selected_foreground = 120,
    selected_border = 121,
    disabled_background = 122,
    disabled_foreground = 123,
    disabled_border = 124,
    /// A field that holds several lines (`View.textArea`). The value is a
    /// set of the `multiline_*` bits below.
    multiline = 160,
    /// How many lines a text area shows before it scrolls, for its height.
    visible_lines = 161,
    /// The text can be selected with the pointer and copied (labels).
    selectable = 162,
    /// Motion (see `motion_spec.zig`). Numbered apart so other additions do not collide.
    animate = 300,
    animate_channels = 301,
    exit_to = 302,
    exit_timing = 303,
    enter_delay = 304,
    animate_layout = 305,
    transition_key = 306,
    drag_axis = 307,
    drag_bounds = 308,
    drag_stops_a = 309,
    drag_stops_b = 310,
    drag_curve = 311,
    loop_a = 312,
    loop_b = 313,
    scroll_motion = 314,
    particles_a = 315,
    particles_b = 316,
    particles_c = 317,
    particles_d = 318,
    particles_color_a = 319,
    particles_color_b = 320,
    /// Poses on the way in and out (`motion_spec.Pose.encode`), 650 to 657.
    enter_frame_0 = 650,
    enter_frame_1 = 651,
    enter_frame_2 = 652,
    enter_frame_3 = 653,
    exit_frame_0 = 654,
    exit_frame_1 = 655,
    exit_frame_2 = 656,
    exit_frame_3 = 657,
    enter_ease = 658,
    /// A value that follows how far the node is through its scroll area.
    scroll_link_a = 659,
    scroll_link_b = 660,
    /// The canvas sizes itself; the value is `CanvasOptions.revision`.
    canvas_measure = 661,
    /// Layout, input and lists. Numbered apart so other additions do not collide.
    /// Where a child sits in its grid (`grid.Place.toRaw`).
    grid_place = 400,
    /// Left-to-right or right-to-left (`Direction`), inherited by children.
    direction = 401,
    /// Stays at the top (bit 1) or left (bit 2) edge of the scroll area it is
    /// in while its parent is in view.
    sticky = 402,
    /// How a scroll area's bars look and behave (`scrollbar_*` bits).
    scrollbars = 403,
    /// Notched wheel scrolling glides (1) or jumps (2); 0 follows the window.
    smooth_wheel = 404,
    /// How the node's own pointer and key handlers pass events on (`input_*` bits).
    input_flags = 405,
    /// The keys a node's key handler takes (`node_input.KeyFilter`); absent takes all.
    key_filter = 406,
    /// On a node that takes typed text itself: its caret, in its own pixels.
    /// What is written around it is the node's placeholder text.
    typing_caret = 410,
    /// Purpose (`os.TextPurpose`), then caret and anchor in that text.
    typing_how = 411,
    /// Position in its set and the set's size, for assistive technology:
    /// `(position << 32) | size`, position from 1. Rows of a virtual list.
    set_position = 407,
    /// The widths (or heights) at which a `View.adaptive` changes layout,
    /// up to four, unused ones NaN.
    adaptive_breaks = 408,
    /// Of a `View.adaptive`: hysteresis in pixels, and 1 to go by height.
    adaptive_how = 409,

    // W9 widgets, theme and window chrome: 600 to 649.
    /// On a container: what its arrow keys do beyond moving focus, see
    /// `widget.Roving`.
    roving = 600,
    /// On a floating surface: the path of the control that gets focus when
    /// it opens.
    initial_focus = 601,
    /// The row an open list marks for Enter, as opposed to the chosen one.
    highlighted = 602,
    /// How full a progress ring is, 0 to 1, or below 0 while unknown.
    ring_value = 603,
    /// On a list of items that can be dragged: its group and options, see
    /// `widget.DropZone`.
    drop_zone = 604,
    /// What part of the window this node stands for, see `widget.Chrome`.
    window_chrome = 605,
    /// On a list, tree or table: rows are chosen with Ctrl and Shift too.
    multi_select = 606,
    /// Interaction states resolve as `zer0.Style` describes them: hover,
    /// selected, pressed, then focus, which counts only from the keyboard.
    /// A selected control stays selected while it is disabled.
    state_rules = 610,
    /// Per state: opacity, scale and ring width, each below 0 when the state
    /// leaves it alone. In the order of `hover_background` and its siblings.
    hover_effect = 611,
    pressed_effect = 612,
    focused_effect = 613,
    selected_effect = 614,
    disabled_effect = 615,
    /// The colour of a state's ring.
    hover_ring = 616,
    pressed_ring = 617,
    focused_ring = 618,
    selected_ring = 619,
    disabled_ring = 620,
    /// See `SliderLook`.
    slider_shape = 621,
    slider_thumb = 622,
    /// A `motion_spec.Ease`, for `transition`.
    transition_ease = 623,
    /// The weight of a field's text while it shows its placeholder.
    placeholder_weight = 624,
    /// Drawing (images, gradients, shadows, tilt, materials). Numbered apart
    /// so other additions do not collide.
    /// Colour shown while an image loads or after it failed.
    image_placeholder = 450,
    /// `(align_x, align_y, show_error, 0)` for an image that does not fill its box.
    image_align = 451,
    /// Low bits of the image's cache key, so a new source repaints and re-measures.
    image_key = 452,
    /// Up to eight gradient stops: colours, then positions in two groups of four.
    gradient_stop_0 = 460,
    gradient_stop_1 = 461,
    gradient_stop_2 = 462,
    gradient_stop_3 = 463,
    gradient_stop_4 = 464,
    gradient_stop_5 = 465,
    gradient_stop_6 = 466,
    gradient_stop_7 = 467,
    gradient_stop_pos_a = 468,
    gradient_stop_pos_b = 469,
    gradient_stop_count = 470,
    /// Up to four shadows: colours, `(dx, dy, blur, spread)`, and
    /// `count | inset bits << 4`.
    shadow_color_0 = 472,
    shadow_color_1 = 473,
    shadow_color_2 = 474,
    shadow_color_3 = 475,
    shadow_geom_0 = 476,
    shadow_geom_1 = 477,
    shadow_geom_2 = 478,
    shadow_geom_3 = 479,
    shadow_flags = 480,
    /// Squircle corners instead of circular arcs.
    continuous_corners = 481,
    /// Tilt about the horizontal and vertical axes, and the viewing distance.
    rotation_x = 482,
    rotation_y = 483,
    perspective = 484,
    /// A custom shader material registered with the application.
    material_id = 485,
    /// Accessibility (550-599). 1-based position among a set and the set's
    /// size, for rows that are not all built (a virtual list).
    a11y_pos = 550,
    a11y_set_size = 551,
    /// `semantics.Part` of a group that relates its parts (`a11y_relate`).
    a11y_part = 552,
    a11y_relate = 553,
    /// `semantics.Live`: read out when it appears or changes.
    a11y_live = 554,

    /// Narrowest conservative dirty set required when this property changes
    /// (spec/07-invalidation.md).
    pub fn dirtyMask(self: PropTag) DirtySet {
        var mask = DirtySet.empty;
        switch (self) {
            .background_color,
            .foreground_color,
            .border_color,
            .button_variant,
            .badge_variant,
            .image_id,
            .image_fit,
            .source_uv,
            .token_bg,
            .token_fg,
            .token_border,
            .gradient_kind,
            .gradient_start_color,
            .gradient_end_color,
            .gradient_extra_a,
            .gradient_extra_b,
            .gradient_axis,
            .track_color,
            .glyph,
            .transition,
            .enter_from,
            .enter_ms,
            .controlled,
            .hover_background,
            .hover_foreground,
            .hover_border,
            .pressed_background,
            .pressed_foreground,
            .pressed_border,
            .focused_background,
            .focused_foreground,
            .focused_border,
            .selected_background,
            .selected_foreground,
            .selected_border,
            .disabled_background,
            .disabled_foreground,
            .disabled_border,
            .animate,
            .animate_channels,
            .exit_to,
            .exit_timing,
            .enter_delay,
            .enter_frame_0,
            .enter_frame_1,
            .enter_frame_2,
            .enter_frame_3,
            .exit_frame_0,
            .exit_frame_1,
            .exit_frame_2,
            .exit_frame_3,
            .enter_ease,
            .scroll_link_a,
            .scroll_link_b,
            .animate_layout,
            .transition_key,
            .drag_axis,
            .drag_bounds,
            .drag_stops_a,
            .drag_stops_b,
            .drag_curve,
            .loop_a,
            .loop_b,
            .scroll_motion,
            .particles_a,
            .particles_b,
            .particles_c,
            .particles_d,
            .particles_color_a,
            .particles_color_b,
            .scrollbars,
            .highlighted,
            .ring_value,
            .state_rules,
            .hover_effect,
            .pressed_effect,
            .focused_effect,
            .selected_effect,
            .disabled_effect,
            .hover_ring,
            .pressed_ring,
            .focused_ring,
            .selected_ring,
            .disabled_ring,
            .slider_shape,
            .slider_thumb,
            .transition_ease,
            .placeholder_weight,
            .image_placeholder,
            .image_align,
            .gradient_stop_0,
            .gradient_stop_1,
            .gradient_stop_2,
            .gradient_stop_3,
            .gradient_stop_4,
            .gradient_stop_5,
            .gradient_stop_6,
            .gradient_stop_7,
            .gradient_stop_pos_a,
            .gradient_stop_pos_b,
            .gradient_stop_count,
            .continuous_corners,
            .material_id,
            => {
                mask.insert(.paint);
            },
            .sticky => {
                mask.insert(.paint);
                mask.insert(.composite);
                mask.insert(.hit);
            },
            .grid_place, .direction => {
                mask.insert(.measure);
                mask.insert(.layout);
                mask.insert(.paint);
                mask.insert(.hit);
                mask.insert(.semantics);
            },
            .smooth_wheel, .input_flags, .key_filter, .typing_caret, .typing_how => {},
            .set_position => mask.insert(.semantics),
            .adaptive_breaks, .adaptive_how => {},
            .shadow_color_0,
            .shadow_color_1,
            .shadow_color_2,
            .shadow_color_3,
            .shadow_geom_0,
            .shadow_geom_1,
            .shadow_geom_2,
            .shadow_geom_3,
            .shadow_flags,
            => {
                mask.insert(.composite);
                mask.insert(.paint);
            },
            .rotation_x, .rotation_y, .perspective => {
                mask.insert(.composite);
                mask.insert(.hit);
                mask.insert(.semantics);
            },
            .image_key, .canvas_measure => {
                mask.insert(.measure);
                mask.insert(.layout);
                mask.insert(.paint);
            },
            .opacity, .translate_x, .translate_y, .scale, .rotation, .z_index => {
                mask.insert(.composite);
                mask.insert(.hit);
                mask.insert(.semantics);
            },
            .clip_mode, .clip_radius, .blur_radius, .shadow_radius, .backdrop_blur, .glass_tint, .content_blur => {
                mask.insert(.composite);
                mask.insert(.paint);
            },
            .border_width,
            .gap,
            .padding,
            .margin,
            .width,
            .height,
            .min_width,
            .max_width,
            .min_height,
            .max_height,
            .align_items,
            .align_self,
            .justify_content,
            .flex_grow,
            .flex_shrink,
            .flex_basis,
            .flex_wrap,
            .position_mode,
            .inset,
            .aspect_ratio,
            .scroll_direction,
            .divider_axis,
            .corner_radius,
            .corner_radii,
            => {
                mask.insert(.measure);
                mask.insert(.layout);
                mask.insert(.paint);
                mask.insert(.hit);
                mask.insert(.semantics);
            },
            .text, .placeholder, .number_value => {
                mask.insert(.text);
                mask.insert(.measure);
                mask.insert(.paint);
                mask.insert(.semantics);
            },
            .text_role, .font_size, .text_wrap, .text_align, .max_lines, .text_overflow, .font_weight, .font_italic, .letter_spacing, .line_height => {
                mask.insert(.text);
                mask.insert(.measure);
                mask.insert(.layout);
                mask.insert(.paint);
                mask.insert(.semantics);
            },
            .visible => {
                mask.insert(.visibility);
                mask.insert(.composite);
                mask.insert(.layout);
                mask.insert(.hit);
                mask.insert(.semantics);
            },
            .accessible_name, .expanded, .checked, .indeterminate, .selected, .active, .busy, .control_behavior, .slider_value, .slider_min, .slider_max, .slider_step, .progress_value => {
                mask.insert(.semantics);
                mask.insert(.paint);
            },
            .on_activate, .on_secondary, .on_hover, .on_dismiss, .on_nav_up, .on_nav_down, .on_submit, .on_text_change, .on_drag, .on_expand, .color_channel, .channel_base, .nav, .roving, .initial_focus, .drop_zone, .window_chrome, .multi_select => {},
            .overlay => {
                mask.insert(.measure);
                mask.insert(.layout);
                mask.insert(.paint);
                mask.insert(.semantics);
            },
            .enabled, .focusable, .pointer_transparent, .draggable, .cursor_shape => {
                mask.insert(.hit);
                mask.insert(.semantics);
                mask.insert(.paint);
            },
            .read_only, .password, .max_bytes => {
                mask.insert(.semantics);
                mask.insert(.paint);
            },
            .multiline, .visible_lines => {
                mask.insert(.text);
                mask.insert(.measure);
                mask.insert(.layout);
                mask.insert(.paint);
                mask.insert(.semantics);
            },
            .selectable => {
                mask.insert(.hit);
                mask.insert(.paint);
            },
            .a11y_pos, .a11y_set_size, .a11y_part, .a11y_relate, .a11y_live => {
                mask.insert(.semantics);
            },
            .theme_id => {
                mask.insert(.style);
                mask.insert(.paint);
                mask.insert(.semantics);
            },
        }
        return mask;
    }

    pub fn affectsLayout(self: PropTag) bool {
        const m = self.dirtyMask();
        return m.contains(.measure) or m.contains(.layout);
    }
};

/// Tagged inline property value (compact, allocation-free, explicit equality).
pub const PropValue = union(enum) {
    none,
    bool_val: bool,
    int_val: i64,
    u32_val: u32,
    f32_val: f32,
    f32x4: [4]f32,
    color: core.color.Rgba,
    length: Length,
    insets: core.geometry.Insets,
    rect: core.geometry.Rect,
    radii: core.geometry.CornerRadii,
    text: ids.TextId,
    token: ids.StyleTokenId,
    theme: ids.ThemeId,
    align_val: Align,
    justify_val: Justify,
    flex_wrap_val: FlexWrap,
    position_val: PositionMode,
    clip_val: ClipMode,
    variant_val: ButtonVariant,
    badge_variant_val: BadgeVariant,
    behavior_val: ControlBehavior,
    text_role_val: TextRole,
    text_wrap_val: TextWrap,
    text_align_val: TextAlign,
    text_overflow_val: TextOverflow,
    scroll_dir_val: ScrollDirection,
    divider_axis_val: DividerAxis,
    image_fit_val: ImageFit,
    gradient_kind_val: GradientKind,
    cursor_val: CursorShape,
    intent: widget.Intent,
    overlay_val: widget.Overlay,
    nav_val: widget.Nav,
    glyph_val: widget.Glyph,

    fn f32Eql(a: f32, b: f32) bool {
        if (std.math.isNan(a) and std.math.isNan(b)) return true;
        return (if (a == 0) @as(f32, 0) else a) == (if (b == 0) @as(f32, 0) else b);
    }

    pub fn eql(a: PropValue, b: PropValue) bool {
        if (@as(std.meta.Tag(PropValue), a) != @as(std.meta.Tag(PropValue), b)) return false;
        return switch (a) {
            .none => true,
            .bool_val => |v| v == b.bool_val,
            .int_val => |v| v == b.int_val,
            .u32_val => |v| v == b.u32_val,
            .f32_val => |v| f32Eql(v, b.f32_val),
            .f32x4 => |v| f32Eql(v[0], b.f32x4[0]) and f32Eql(v[1], b.f32x4[1]) and f32Eql(v[2], b.f32x4[2]) and f32Eql(v[3], b.f32x4[3]),
            .color => |c| c.eql(b.color),
            .length => |l| l.eql(b.length),
            .insets => |in| in.top == b.insets.top and in.right == b.insets.right and in.bottom == b.insets.bottom and in.left == b.insets.left,
            .rect => |r| r.origin.x == b.rect.origin.x and r.origin.y == b.rect.origin.y and r.size.width == b.rect.size.width and r.size.height == b.rect.size.height,
            .radii => |r| r.tl == b.radii.tl and r.tr == b.radii.tr and r.br == b.radii.br and r.bl == b.radii.bl,
            .text => |t| t.eql(b.text),
            .token => |tk| tk == b.token,
            .theme => |th| th.eql(b.theme),
            .align_val => |v| v == b.align_val,
            .justify_val => |v| v == b.justify_val,
            .flex_wrap_val => |v| v == b.flex_wrap_val,
            .position_val => |v| v == b.position_val,
            .clip_val => |v| v == b.clip_val,
            .variant_val => |v| v == b.variant_val,
            .badge_variant_val => |v| v == b.badge_variant_val,
            .behavior_val => |v| v == b.behavior_val,
            .text_role_val => |v| v == b.text_role_val,
            .text_wrap_val => |v| v == b.text_wrap_val,
            .text_align_val => |v| v == b.text_align_val,
            .text_overflow_val => |v| v == b.text_overflow_val,
            .scroll_dir_val => |v| v == b.scroll_dir_val,
            .divider_axis_val => |v| v == b.divider_axis_val,
            .image_fit_val => |v| v == b.image_fit_val,
            .gradient_kind_val => |v| v == b.gradient_kind_val,
            .cursor_val => |v| v == b.cursor_val,
            .intent => |v| v.eql(b.intent),
            .overlay_val => |v| v.eql(b.overlay_val),
            .nav_val => |v| v == b.nav_val,
            .glyph_val => |v| v == b.glyph_val,
        };
    }
};

/// Value types `View.number` can bind live.
pub const number_types = [_]type{ i64, u64, i32, u32, i16, u16, i8, u8, isize, usize, f32, f64 };

/// Encode a number as a property value. Integers outside `i64` saturate.
pub fn numberValue(comptime T: type, value: T) PropValue {
    return switch (@typeInfo(T)) {
        .int => .{ .int_val = std.math.lossyCast(i64, value) },
        .float => .{ .f32_val = @floatCast(value) },
        else => @compileError("number expects an integer or float, found " ++ @typeName(T)),
    };
}

pub const PropEntry = struct {
    tag: PropTag,
    value: PropValue,

    pub fn eql(a: PropEntry, b: PropEntry) bool {
        return a.tag == b.tag and a.value.eql(b.value);
    }
};

comptime {
    // Every mounted node holds a list of these.
    if (@sizeOf(PropEntry) > 32) @compileError("PropEntry grew past 32 bytes");
}

/// Compute the union dirty mask for differences between two sorted/unsorted prop slices.
pub fn diffPropsDirty(old_props: []const PropEntry, new_props: []const PropEntry) DirtySet {
    var mask = DirtySet.empty;
    for (new_props) |np| {
        var found = false;
        for (old_props) |op| {
            if (op.tag == np.tag) {
                found = true;
                if (!op.value.eql(np.value)) {
                    mask = mask.unionWith(np.tag.dirtyMask());
                }
                break;
            }
        }
        if (!found) mask = mask.unionWith(np.tag.dirtyMask());
    }
    for (old_props) |op| {
        var found = false;
        for (new_props) |np| {
            if (op.tag == np.tag) {
                found = true;
                break;
            }
        }
        if (!found) mask = mask.unionWith(op.tag.dirtyMask());
    }
    return mask;
}

test "property tags classify minimal dirty masks and detect value diffs" {
    const color_mask = PropTag.foreground_color.dirtyMask();
    try std.testing.expect(color_mask.contains(.paint));
    try std.testing.expect(!color_mask.contains(.layout));
    try std.testing.expect(!PropTag.foreground_color.affectsLayout());
    try std.testing.expect(PropTag.gap.affectsLayout());
    try std.testing.expect(PropTag.text.dirtyMask().contains(.text));

    const old = [_]PropEntry{
        .{ .tag = .foreground_color, .value = .{ .color = core.color.Rgba.white } },
        .{ .tag = .gap, .value = .{ .f32_val = 8 } },
    };
    const same = old;
    try std.testing.expectEqual(@as(usize, 0), diffPropsDirty(&old, &same).count());

    const recolored = [_]PropEntry{
        .{ .tag = .foreground_color, .value = .{ .color = core.color.Rgba.black } },
        .{ .tag = .gap, .value = .{ .f32_val = 8 } },
    };
    const diff = diffPropsDirty(&old, &recolored);
    try std.testing.expect(diff.contains(.paint));
    try std.testing.expect(!diff.contains(.layout));
}
