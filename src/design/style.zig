//! How things look, as a value. Start from `zer0.style` and add what differs:
//!
//! ```zig
//! const s = zer0.style;
//! const save = s.px(4).py(2).rounded(.lg).bg(.indigo_600).fg(.white)
//!     .hover(s.bg(.indigo_500))
//!     .active(s.scale(0.97))
//!     .transition(.snappy);
//! ```
//!
//! Sizes count steps of 4 logical pixels, as in Tailwind: `s.p(4)` is 16. A
//! theme can change the step, and what `.lg` and the like stand for. The names
//! that end in `Px` take pixels. The last call wins: `s.p(4).px(2)`
//! is 8 at the sides and 16 above and below.
const std = @import("std");
const ui = @import("../ui/root.zig");
const merge_mod = @import("merge.zig");
const merge = merge_mod.merge;
const Font = @import("source.zig").Font;
pub const ThemeColor = @import("color.zig").ThemeColor;

const theme_mod = @import("theme.zig");
const Theme = theme_mod.Theme;

/// A distance. Steps are as long as the theme's `spacing`.
pub const Space = union(enum) {
    steps: f32,
    px: f32,

    fn resolved(self: Space, theme: *const Theme) Space {
        return switch (self) {
            .steps => |n| .{ .px = n * theme.step() },
            .px => self,
        };
    }
};

/// A width or height.
pub const Length = union(enum) {
    steps: f32,
    px: f32,
    /// Of the parent, 0 to 1.
    share: f32,

    fn resolved(self: Length, theme: *const Theme) Length {
        return switch (self) {
            .steps => |n| .{ .px = n * theme.step() },
            .px, .share => self,
        };
    }
};

/// A name the theme has a number for, or the number.
fn Named(comptime Name: type, comptime scale: []const u8) type {
    return union(enum) {
        name: Name,
        px: f32,

        fn resolved(self: @This(), theme: *const Theme) @This() {
            return switch (self) {
                .name => |name| .{ .px = theme.measure(scale, name) },
                .px => self,
            };
        }
    };
}

/// Corners, by their name in the theme's `radius`.
pub const Radius = enum { none, xs, sm, md, lg, xl, xl2, xl3, full };

/// Sizes of text, by their name in the theme's `typography`.
pub const TextSize = enum { xs, sm, base, lg, xl, xl2, xl3, xl4, xl5, xl6 };

pub const Corner = Named(Radius, "radius");
pub const LetterSize = Named(TextSize, "typography");

pub const Weight = enum(u16) {
    light = 300,
    regular = 400,
    medium = 500,
    semibold = 600,
    bold = 700,
    black = 900,
};

/// How a change of state shows, by its name in the theme's `transitions`.
pub const Motion = enum { none, fast, snappy, smooth, slow };

pub const Easing = enum { linear, ease_in, ease_out, ease_in_out };

/// How a change moves from one state to the next.
pub const Timing = struct {
    /// Milliseconds.
    duration: f32,
    easing: Easing = .ease_out,
};

/// By its name in the theme's `shadows`.
pub const Shadow = enum { none, sm, md, lg, xl };

/// A soft shadow under something, in pixels.
pub const Drop = struct {
    /// How far it is moved, in pixels.
    x: f32 = 0,
    y: f32 = 0,
    /// How soft its edge is, in pixels.
    blur: f32 = 0,
    /// How much larger than the box it is, in pixels.
    spread: f32 = 0,
    /// `0xrrggbbaa`.
    color: u32,
};

/// A name the theme has a value for, or the value.
fn Looked(comptime Name: type, comptime Value: type) type {
    return union(enum) { name: Name, value: Value };
}

pub const Align = enum { start, center, end, stretch, baseline };
pub const Justify = enum { start, center, end, between, around, evenly };
pub const Cursor = ui.props.CursorShape;

/// Distances from the edges of the parent, in pixels. See `Style.absolute`.
pub const Inset = struct {
    top: ?f32 = null,
    right: ?f32 = null,
    bottom: ?f32 = null,
    left: ?f32 = null,
};

/// A line around something. `offset` is the gap between the two.
pub const Ring = struct { width: f32, color: ThemeColor, offset: f32 = 0 };

/// What an interaction state can change. None of it moves the layout.
pub const Paint = struct {
    background: ?ThemeColor = null,
    foreground: ?ThemeColor = null,
    border: ?ThemeColor = null,
    ring: ?Ring = null,
    opacity: ?f32 = null,
    scale: ?f32 = null,
};

pub const Edges = struct {
    top: ?Space = null,
    right: ?Space = null,
    bottom: ?Space = null,
    left: ?Space = null,
};

pub const Layout = struct {
    width: ?Length = null,
    height: ?Length = null,
    min_width: ?Length = null,
    max_width: ?Length = null,
    min_height: ?Length = null,
    max_height: ?Length = null,
    padding: Edges = .{},
    margin: Edges = .{},
    gap: ?Space = null,
    grow: ?f32 = null,
    shrink: ?f32 = null,
    basis: ?Length = null,
    items: ?Align = null,
    self: ?Align = null,
    justify: ?Justify = null,
    wrap: ?bool = null,
    aspect: ?f32 = null,
    inset: ?Inset = null,
    order: ?i32 = null,
    radius: ?Corner = null,
    border_width: ?f32 = null,
    clip: ?bool = null,
    shadow: ?Looked(Shadow, Drop) = null,
    cursor: ?Cursor = null,
    offset_x: ?Space = null,
    offset_y: ?Space = null,
    turn: ?f32 = null,
    cell: Cell = .{},
    sticky: ?bool = null,
    hidden: ?bool = null,
};

/// Where something sits in a `UI.grid`. Lines count from 1, or from the end
/// when negative.
pub const Cell = struct {
    column: ?i16 = null,
    row: ?i16 = null,
    columns: ?u16 = null,
    rows: ?u16 = null,
};

/// What is done to the pixels, rather than to the layout. Few things have any
/// of it.
pub const Effects = struct {
    gradient: ?Gradient = null,
    /// How much it is blurred itself, and how much of what is behind it.
    blur: ?f32 = null,
    glass: ?f32 = null,
    /// Degrees it leans back, and to the side.
    tilt_x: ?f32 = null,
    tilt_y: ?f32 = null,
    /// Corners that ease into the edge, as on a phone's icons.
    smooth: ?bool = null,
    /// Shades the inside, as if it were pressed in.
    inner: ?Drop = null,
    /// Corners of their own, in pixels: top left, top right, bottom right,
    /// bottom left.
    corners: ?[4]f32 = null,
};

/// Colours that run into each other across a box.
pub const Gradient = struct {
    /// The way the colours run.
    kind: Kind = .linear,
    /// The colour at the start.
    from: ThemeColor,
    /// A colour half way.
    via: ?ThemeColor = null,
    /// The colour at the end.
    to: ThemeColor,
    /// The fourth colour of a `.mesh`.
    last: ?ThemeColor = null,
    /// Where `from` ends and `to` begins, as shares of the way. Both in one
    /// place make a hard edge.
    from_at: f32 = 0,
    to_at: f32 = 1,
    /// Degrees. 0 runs to the right and 90 down.
    angle: f32 = 90,
    /// Shares of the width and height.
    center: [2]f32 = .{ 0.5, 0.5 },
    /// Of the larger side, for `.radial`.
    radius: f32 = 0.5,

    pub const Kind = enum {
        /// Along `angle`.
        linear,
        /// From `center` out.
        radial,
        /// Round `center`, starting at `angle`.
        conic,
        /// From all four corners: `from` top left, `via` top right, `to`
        /// bottom right and `last` bottom left.
        mesh,
    };
};

pub const Type = struct {
    face: ?Font = null,
    size: ?LetterSize = null,
    weight: ?Weight = null,
    italic: ?bool = null,
    tracking: ?f32 = null,
    leading: ?f32 = null,
    alignment: ?enum { left, center, right } = null,
    tabular: ?bool = null,
    truncate: ?bool = null,
    lines: ?u16 = null,
    anywhere: ?bool = null,
};

pub const States = struct {
    hover: Paint = .{},
    selected: Paint = .{},
    active: Paint = .{},
    focus: Paint = .{},
    disabled: Paint = .{},

    pub fn isEmpty(self: *const States) bool {
        return nothingBut(States, self, "", &.{});
    }
};

pub const Style = struct {
    layout: Layout = .{},
    letters: Type = .{},
    paint: Paint = .{},
    states: States = .{},
    motion: ?Looked(Motion, Timing) = null,
    effects: Effects = .{},
    /// What a theme says, under everything else here. See `UI.style`.
    from: [4]?FromTheme = @splat(null),

    pub const FromTheme = *const fn (*const Theme) Style;

    /// Nothing set.
    pub const none: Style = .{};

    /// A style that is asked for where it is used, with the theme there.
    pub fn fromTheme(from: FromTheme) Style {
        return .{ .from = .{ from, null, null, null } };
    }

    /// This style with everything `patch` sets on top.
    pub fn with(self: Style, patch: Style) Style {
        return merge(self, patch);
    }

    /// The same with pixels for everything `theme` decides.
    pub fn resolved(self: Style, theme: *const Theme) Style {
        var out = self;
        out.resolve(theme);
        return out;
    }

    /// As `resolved`, in place.
    pub fn resolve(self: *Style, theme: *const Theme) void {
        if (self.from[0] != null) self.* = self.onTheme(theme);
        inline for (.{
            &self.layout,
            &self.layout.padding,
            &self.layout.margin,
            &self.letters,
        }) |part| {
            inline for (@typeInfo(@TypeOf(part.*)).@"struct".field_names) |name| {
                const Field = @typeInfo(@FieldType(@TypeOf(part.*), name));
                if (Field != .optional) continue;
                switch (Field.optional.child) {
                    Space, Length, Corner, LetterSize => if (@field(part, name)) |v| {
                        @field(part, name) = v.resolved(theme);
                    },
                    else => {},
                }
            }
        }
        if (self.motion) |v| if (v == .name) {
            self.motion = .{ .value = theme.timing(v.name) };
        };
        if (self.layout.shadow) |v| if (v == .name) {
            self.layout.shadow = if (theme.drop(v.name)) |drop| .{ .value = drop } else null;
        };
    }

    fn onTheme(self: Style, theme: *const Theme) Style {
        var out: Style = .{};
        for (self.from) |from| {
            const f = from orelse break;
            merge_mod.over(Style, &out, &f(theme));
        }
        merge_mod.over(Style, &out, &self);
        out.from = @splat(null);
        return out;
    }

    // ---- size ----

    /// Width, in steps of the spacing.
    pub inline fn w(self: Style, steps: f32) Style {
        return self.put("layout", "width", .{ .steps = steps });
    }

    /// Height, in steps of the spacing.
    pub inline fn h(self: Style, steps: f32) Style {
        return self.put("layout", "height", .{ .steps = steps });
    }

    /// Width and height.
    pub inline fn size(self: Style, steps: f32) Style {
        return self.w(steps).h(steps);
    }

    /// Width in pixels.
    pub inline fn wPx(self: Style, px_: f32) Style {
        return self.put("layout", "width", .{ .px = px_ });
    }

    /// Height in pixels.
    pub inline fn hPx(self: Style, px_: f32) Style {
        return self.put("layout", "height", .{ .px = px_ });
    }

    /// Width and height in pixels.
    pub inline fn sizePx(self: Style, px_: f32) Style {
        return self.wPx(px_).hPx(px_);
    }

    /// All the width of the parent.
    pub inline fn wFull(self: Style) Style {
        return self.put("layout", "width", .{ .share = 1 });
    }

    /// All the height of the parent.
    pub inline fn hFull(self: Style) Style {
        return self.put("layout", "height", .{ .share = 1 });
    }

    /// All the room of the parent, both ways.
    pub inline fn fill(self: Style) Style {
        return self.wFull().hFull();
    }

    /// A share of the parent's width, 0 to 1.
    pub inline fn wPart(self: Style, share: f32) Style {
        return self.put("layout", "width", .{ .share = share });
    }

    /// At least this wide, in steps of the spacing.
    pub inline fn minW(self: Style, steps: f32) Style {
        return self.put("layout", "min_width", .{ .steps = steps });
    }

    /// At most this wide.
    pub inline fn maxW(self: Style, steps: f32) Style {
        return self.put("layout", "max_width", .{ .steps = steps });
    }

    /// At least this high.
    pub inline fn minH(self: Style, steps: f32) Style {
        return self.put("layout", "min_height", .{ .steps = steps });
    }

    /// At most this high.
    pub inline fn maxH(self: Style, steps: f32) Style {
        return self.put("layout", "max_height", .{ .steps = steps });
    }

    /// Width divided by height.
    pub inline fn aspect(self: Style, ratio: f32) Style {
        return self.put("layout", "aspect", ratio);
    }

    // ---- space ----

    /// Room inside, on all sides, in steps of the spacing.
    pub inline fn p(self: Style, steps: f32) Style {
        return self.px(steps).py(steps);
    }

    /// Room inside, left and right.
    pub inline fn px(self: Style, steps: f32) Style {
        return self.pl(steps).pr(steps);
    }

    /// Room inside, above and below.
    pub inline fn py(self: Style, steps: f32) Style {
        return self.pt(steps).pb(steps);
    }

    /// Room inside, at the top.
    pub inline fn pt(self: Style, steps: f32) Style {
        return self.putIn("layout", "padding", "top", .{ .steps = steps });
    }

    /// Room inside, on the right.
    pub inline fn pr(self: Style, steps: f32) Style {
        return self.putIn("layout", "padding", "right", .{ .steps = steps });
    }

    /// Room inside, at the bottom.
    pub inline fn pb(self: Style, steps: f32) Style {
        return self.putIn("layout", "padding", "bottom", .{ .steps = steps });
    }

    /// Room inside, on the left.
    pub inline fn pl(self: Style, steps: f32) Style {
        return self.putIn("layout", "padding", "left", .{ .steps = steps });
    }

    /// Room inside, in pixels.
    pub inline fn pPx(self: Style, all: f32) Style {
        const edge: Space = .{ .px = all };
        return self.put("layout", "padding", .{
            .top = edge,
            .right = edge,
            .bottom = edge,
            .left = edge,
        });
    }

    /// Room outside, on all sides, in steps of the spacing.
    pub inline fn m(self: Style, steps: f32) Style {
        return self.mx(steps).my(steps);
    }

    /// Room outside, left and right.
    pub inline fn mx(self: Style, steps: f32) Style {
        return self.ml(steps).mr(steps);
    }

    /// Room outside, above and below.
    pub inline fn my(self: Style, steps: f32) Style {
        return self.mt(steps).mb(steps);
    }

    /// Room outside, at the top.
    pub inline fn mt(self: Style, steps: f32) Style {
        return self.putIn("layout", "margin", "top", .{ .steps = steps });
    }

    /// Room outside, on the right.
    pub inline fn mr(self: Style, steps: f32) Style {
        return self.putIn("layout", "margin", "right", .{ .steps = steps });
    }

    /// Room outside, at the bottom.
    pub inline fn mb(self: Style, steps: f32) Style {
        return self.putIn("layout", "margin", "bottom", .{ .steps = steps });
    }

    /// Room outside, on the left.
    pub inline fn ml(self: Style, steps: f32) Style {
        return self.putIn("layout", "margin", "left", .{ .steps = steps });
    }

    /// Space between children.
    pub inline fn gap(self: Style, steps: f32) Style {
        return self.put("layout", "gap", .{ .steps = steps });
    }

    /// Space between children, in pixels.
    pub inline fn gapPx(self: Style, px_: f32) Style {
        return self.put("layout", "gap", .{ .px = px_ });
    }

    // ---- placing ----

    /// Take a share of the room that is left over in the parent.
    pub inline fn grow(self: Style) Style {
        return self
            .put("layout", "grow", 1)
            .put("layout", "shrink", 1)
            .put("layout", "basis", .{ .px = 0 });
    }

    /// Cover this many columns of a `UI.grid`.
    pub inline fn colSpan(self: Style, columns: u16) Style {
        return self.putIn("layout", "cell", "columns", columns);
    }

    /// Cover this many rows of a `UI.grid`.
    pub inline fn rowSpan(self: Style, rows: u16) Style {
        return self.putIn("layout", "cell", "rows", rows);
    }

    /// Sit at this column and row of a `UI.grid`, counted from 1, or from the
    /// end when negative. Null leaves it to the grid.
    pub inline fn at(self: Style, column: ?i16, row: ?i16) Style {
        const with_column = if (column) |n| self.putIn("layout", "cell", "column", n) else self;
        return if (row) |n| with_column.putIn("layout", "cell", "row", n) else with_column;
    }

    /// Stay at the top of the scroll area while its parent is in view, as a
    /// heading in a long list.
    pub inline fn sticky(self: Style) Style {
        return self.put("layout", "sticky", true);
    }

    /// Take up no room and show nothing, but keep what is inside as it is.
    pub inline fn hidden(self: Style, yes: bool) Style {
        return self.put("layout", "hidden", yes);
    }

    /// Keep its size when the parent runs out of room.
    pub inline fn rigid(self: Style) Style {
        return self.put("layout", "shrink", 0);
    }

    /// Where children sit across the direction they run in.
    pub inline fn items(self: Style, where: Align) Style {
        return self.put("layout", "items", where);
    }

    /// Where children sit along the direction they run in.
    pub inline fn justify(self: Style, where: Justify) Style {
        return self.put("layout", "justify", where);
    }

    /// Children in the middle, both ways.
    pub inline fn center(self: Style) Style {
        return self.items(.center).justify(.center);
    }

    /// As `items` of the parent, for this one alone.
    pub inline fn place(self: Style, where: Align) Style {
        return self.put("layout", "self", where);
    }

    /// Carry on in another line when one is full: children of a row, or the
    /// words of a text.
    pub inline fn wrap(self: Style) Style {
        return self.put("layout", "wrap", true);
    }

    /// As `wrap`, but between any two letters, for addresses and hashes.
    pub inline fn wrapAnywhere(self: Style) Style {
        return self.put("letters", "anywhere", true);
    }

    /// Out of the row or column, at these distances from the parent's edges.
    pub inline fn absolute(self: Style, edges: Inset) Style {
        return self.put("layout", "inset", edges);
    }

    /// Higher is drawn over its siblings.
    pub inline fn z(self: Style, order: i32) Style {
        return self.put("layout", "order", order);
    }

    // ---- shape ----

    /// Round corners, from the scale of the theme.
    pub inline fn rounded(self: Style, radius: Radius) Style {
        return self.put("layout", "radius", .{ .name = radius });
    }

    /// Round corners, in pixels.
    pub inline fn roundedPx(self: Style, px_: f32) Style {
        return self.put("layout", "radius", .{ .px = px_ });
    }

    /// Cut children off at the edges, along rounded corners too.
    pub inline fn clip(self: Style) Style {
        return self.put("layout", "clip", true);
    }

    /// A shadow, from the scale of the theme.
    pub inline fn shadow(self: Style, depth: Shadow) Style {
        return self.put("layout", "shadow", .{ .name = depth });
    }

    /// What the pointer looks like over it.
    pub inline fn cursor(self: Style, shape: Cursor) Style {
        return self.put("layout", "cursor", shape);
    }

    /// Move the drawing, not its place in the layout.
    pub inline fn offset(self: Style, x: f32, y: f32) Style {
        return self
            .put("layout", "offset_x", .{ .steps = x })
            .put("layout", "offset_y", .{ .steps = y });
    }

    /// The same in pixels, for what a drag or a spring moves.
    pub inline fn offsetPx(self: Style, x: f32, y: f32) Style {
        return self
            .put("layout", "offset_x", .{ .px = x })
            .put("layout", "offset_y", .{ .px = y });
    }

    /// Turn the drawing, in degrees.
    pub inline fn rotate(self: Style, degrees: f32) Style {
        return self.put("layout", "turn", degrees);
    }

    // ---- text ----

    /// The size of text here and inside.
    pub inline fn text(self: Style, which: TextSize) Style {
        return self.put("letters", "size", .{ .name = which });
    }

    /// The size of text here and inside, in pixels.
    pub inline fn textPx(self: Style, px_: f32) Style {
        return self.put("letters", "size", .{ .px = px_ });
    }

    /// The weight of text here and inside.
    pub inline fn font(self: Style, weight: Weight) Style {
        return self.put("letters", "weight", weight);
    }

    /// The font of text here and inside.
    pub inline fn face(self: Style, which: Font) Style {
        return self.put("letters", "face", which);
    }

    /// Slanted letters, here and inside.
    pub inline fn italic(self: Style) Style {
        return self.put("letters", "italic", true);
    }

    /// Extra space between letters, as a share of the text size.
    pub inline fn tracking(self: Style, share: f32) Style {
        return self.put("letters", "tracking", share);
    }

    /// From one line to the next, in text sizes. 1.25 is usual.
    pub inline fn leading(self: Style, sizes: f32) Style {
        return self.put("letters", "leading", sizes);
    }

    /// Text against the left side.
    pub inline fn textLeft(self: Style) Style {
        return self.put("letters", "alignment", .left);
    }

    /// Text in the middle.
    pub inline fn textCenter(self: Style) Style {
        return self.put("letters", "alignment", .center);
    }

    /// Text against the right side.
    pub inline fn textRight(self: Style) Style {
        return self.put("letters", "alignment", .right);
    }

    /// Digits of equal width, so that numbers that change stay in place.
    pub inline fn tabular(self: Style) Style {
        return self.put("letters", "tabular", true);
    }

    /// One line, ending in dots when there is no room for all of it.
    pub inline fn truncate(self: Style) Style {
        return self.put("letters", "truncate", true);
    }

    /// At most this many lines, ending in dots.
    pub inline fn lines(self: Style, most: u16) Style {
        return self.put("letters", "lines", most).put("letters", "truncate", true).wrap();
    }

    // ---- paint ----

    /// The background.
    pub inline fn bg(self: Style, color: ThemeColor) Style {
        return self.put("paint", "background", color);
    }

    /// The colour of text and icons here and inside.
    pub inline fn fg(self: Style, color: ThemeColor) Style {
        return self.put("paint", "foreground", color);
    }

    /// A line around it, one pixel wide unless `borderPx` says otherwise.
    pub inline fn border(self: Style, color: ThemeColor) Style {
        return self.put("paint", "border", color);
    }

    /// How thick the border is, in pixels.
    pub inline fn borderPx(self: Style, width: f32) Style {
        return self.put("layout", "border_width", width);
    }

    /// A line around it, which takes no room.
    pub inline fn ring(self: Style, width: f32, color: ThemeColor) Style {
        return self.put("paint", "ring", .{ .width = width, .color = color });
    }

    /// 0 is clear and 1 is solid, for it and all inside.
    pub inline fn opacity(self: Style, amount: f32) Style {
        return self.put("paint", "opacity", amount);
    }

    /// Draw it larger or smaller without moving what is around it.
    pub inline fn scale(self: Style, factor: f32) Style {
        return self.put("paint", "scale", factor);
    }

    // ---- effects ----

    /// Colours running into each other, over the background.
    pub inline fn gradient(self: Style, colors: Gradient) Style {
        return self.put("effects", "gradient", colors);
    }

    /// Blur it and all inside, by this many pixels.
    pub inline fn blur(self: Style, px_: f32) Style {
        return self.put("effects", "blur", px_);
    }

    /// Blur what is behind it, for frosted glass. It needs a background that
    /// can be seen through: `s.bg(z.ThemeColor.surface.alpha(0.6)).glass(20)`.
    pub inline fn glass(self: Style, px_: f32) Style {
        return self.put("effects", "glass", px_);
    }

    /// Lean it back and to the side, in degrees, as a card in the hand.
    pub inline fn tilt(self: Style, back: f32, side: f32) Style {
        return self.put("effects", "tilt_x", back).put("effects", "tilt_y", side);
    }

    /// Corners that ease into the edge instead of meeting it.
    pub inline fn smoothCorners(self: Style) Style {
        return self.put("effects", "smooth", true);
    }

    /// Each corner its own, in pixels, clockwise from the top left.
    pub inline fn cornersPx(self: Style, a: f32, b: f32, c: f32, d: f32) Style {
        return self.put("effects", "corners", .{ a, b, c, d });
    }

    /// A shadow of your own instead of one of the theme's.
    pub inline fn shadowWith(self: Style, drop: Drop) Style {
        return self.put("layout", "shadow", .{ .value = drop });
    }

    /// A shadow on the inside, as if it were pressed in.
    pub inline fn shadowInside(self: Style, drop: Drop) Style {
        return self.put("effects", "inner", drop);
    }

    // ---- states ----
    // They apply in this order, each on top of the ones before.

    /// While the pointer is over it.
    pub inline fn hover(self: Style, change: Style) Style {
        return self.state("hover", change);
    }

    /// While it is the chosen one.
    pub inline fn selected(self: Style, change: Style) Style {
        return self.state("selected", change);
    }

    /// While it is pressed.
    pub inline fn active(self: Style, change: Style) Style {
        return self.state("active", change);
    }

    /// While the keyboard is on it. Without a ring here it gets the theme's.
    pub inline fn focus(self: Style, change: Style) Style {
        return self.state("focus", change);
    }

    /// While it cannot be used. `hover` and `active` do not apply then.
    pub inline fn disabled(self: Style, change: Style) Style {
        return self.state("disabled", change);
    }

    /// How long colours, opacity and scale take to follow a change of state.
    pub inline fn transition(self: Style, motion: Motion) Style {
        return self.putMotion(.{ .name = motion });
    }

    /// As `transition`, in milliseconds.
    pub inline fn transitionMs(self: Style, ms: f32) Style {
        return self.putMotion(.{ .value = .{ .duration = ms } });
    }

    // ---- setting one thing ----
    // These are inline, so that a chain of nothing but constants is worked out
    // while compiling: a view then only points at the finished style.

    inline fn put(
        self: Style,
        comptime group: []const u8,
        comptime name: []const u8,
        value: Bare(@FieldType(@FieldType(Style, group), name)),
    ) Style {
        const given = .{ self, value };
        if (comptime allKnown(@TypeOf(given))) {
            return comptime putNow(given[0], group, name, given[1]);
        }
        return putNow(self, group, name, value);
    }

    fn putNow(
        self: Style,
        comptime group: []const u8,
        comptime name: []const u8,
        value: Bare(@FieldType(@FieldType(Style, group), name)),
    ) Style {
        var out = self;
        @field(@field(out, group), name) = value;
        return out;
    }

    /// One edge, or one line of a grid.
    inline fn putIn(
        self: Style,
        comptime group: []const u8,
        comptime part: []const u8,
        comptime name: []const u8,
        value: Bare(@FieldType(@FieldType(@FieldType(Style, group), part), name)),
    ) Style {
        const given = .{ @field(@field(self, group), part), value };
        if (comptime allKnown(@TypeOf(given))) {
            return self.put(group, part, comptime partNow(given[0], name, given[1]));
        }
        return self.put(group, part, partNow(given[0], name, value));
    }

    fn partNow(
        part: anytype,
        comptime name: []const u8,
        value: Bare(@FieldType(@TypeOf(part), name)),
    ) @TypeOf(part) {
        var out = part;
        @field(out, name) = value;
        return out;
    }

    inline fn putMotion(self: Style, value: Bare(@FieldType(Style, "motion"))) Style {
        const given = .{ self, value };
        if (comptime allKnown(@TypeOf(given))) return comptime motionNow(given[0], given[1]);
        return motionNow(self, value);
    }

    fn motionNow(self: Style, value: Bare(@FieldType(Style, "motion"))) Style {
        var out = self;
        out.motion = value;
        return out;
    }

    inline fn state(self: Style, comptime name: []const u8, change: Style) Style {
        const given = .{ self, change };
        if (comptime allKnown(@TypeOf(given))) {
            return comptime stateNow(given[0], name, given[1]);
        }
        return stateNow(self, name, change);
    }

    fn stateNow(self: Style, comptime name: []const u8, change: Style) Style {
        @setEvalBranchQuota(20_000);
        if (!change.onlyPaints()) @panic("a state takes only bg, fg, border, ring, " ++
            "opacity and scale: anything else would move the layout under the pointer");
        var out = self;
        merge_mod.over(Paint, &@field(out.states, name), &change.paint);
        return out;
    }

    fn onlyPaints(self: *const Style) bool {
        return self.hasOnly(&.{"paint"});
    }

    /// Whether everything that is set is in one of these, such as
    /// `layout.margin` or `letters`.
    pub fn hasOnly(self: *const Style, comptime allowed: []const []const u8) bool {
        @setEvalBranchQuota(20_000);
        return nothingBut(Style, self, "", allowed);
    }
};

/// The type of a field without the optional around it.
fn Bare(comptime Field: type) type {
    return switch (@typeInfo(Field)) {
        .optional => |optional| optional.child,
        else => Field,
    };
}

/// Every field of this tuple has a value while compiling.
fn allKnown(comptime Tuple: type) bool {
    for (@typeInfo(Tuple).@"struct".field_attrs) |attrs| {
        if (!attrs.@"comptime") return false;
    }
    return true;
}

/// Nothing is set in `value` except below the `allowed` paths.
fn nothingBut(
    comptime T: type,
    value: *const T,
    comptime at: []const u8,
    comptime allowed: []const []const u8,
) bool {
    inline for (@typeInfo(T).@"struct".field_names) |name| {
        const path = at ++ name;
        const skip = comptime for (allowed) |one| {
            if (std.mem.eql(u8, one, path)) break true;
        } else false;
        if (skip) continue;
        const field = &@field(value, name);
        switch (@typeInfo(@TypeOf(field.*))) {
            .optional => if (field.* != null) return false,
            .@"struct" => {
                if (!nothingBut(@TypeOf(field.*), field, path ++ ".", allowed)) return false;
            },
            .array => for (field) |one| if (one != null) return false,
            else => comptime unreachable,
        }
    }
    return true;
}

test "the last call wins, one property at a time" {
    const s: Style = .{};
    const theme = theme_mod.light;
    const a = s.p(4).px(2).resolved(&theme).layout.padding;
    try std.testing.expectEqual(16, a.top.?.px);
    try std.testing.expectEqual(8, a.left.?.px);
    const b = s.px(2).p(4).resolved(&theme).layout.padding;
    try std.testing.expectEqual(16, b.left.?.px);
    const both = s.bg(.text).rounded(.lg).with(s.bg(.background)).resolved(&theme);
    try std.testing.expectEqual(ThemeColor.background, both.paint.background.?);
    try std.testing.expectEqual(12, both.layout.radius.?.px);
}

test "the theme decides what steps and names stand for" {
    const s: Style = .{};
    const theme = theme_mod.light.with(.{
        .spacing = 5,
        .radius = .{ .lg = 14 },
        .typography = .{ .sm = 13 },
        .transitions = .{ .snappy = .{ .duration = 90 } },
    });
    const a = s.p(2).w(10).rounded(.lg).text(.sm).transition(.snappy).resolved(&theme);
    try std.testing.expectEqual(10, a.layout.padding.top.?.px);
    try std.testing.expectEqual(50, a.layout.width.?.px);
    try std.testing.expectEqual(14, a.layout.radius.?.px);
    try std.testing.expectEqual(13, a.letters.size.?.px);
    try std.testing.expectEqual(90, a.motion.?.value.duration);
    // Pixels are pixels, and a name the theme leaves out keeps its size.
    try std.testing.expectEqual(3, s.pPx(3).resolved(&theme).layout.padding.top.?.px);
    try std.testing.expectEqual(16, s.rounded(.xl).resolved(&theme).layout.radius.?.px);
}

test "states gather what they change and nothing else" {
    const s: Style = .{};
    const a = s.bg(.primary).hover(s.bg(.surface)).hover(s.opacity(0.5));
    try std.testing.expectEqual(ThemeColor.surface, a.states.hover.background.?);
    try std.testing.expectEqual(0.5, a.states.hover.opacity.?);
    try std.testing.expectEqual(null, a.states.hover.foreground);
    try std.testing.expect(!s.p(2).onlyPaints());
}
