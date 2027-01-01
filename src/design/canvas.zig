//! Drawing by hand. A canvas gets its data by value and a function that draws
//! it, so it never needs the app:
//!
//! ```zig
//! ui.canvas(.{ .alt = "A dot", .data = Dot{ .x = 40 }, .paint = paint })
//!
//! fn paint(canvas: *z.Canvas, dot: Dot) void {
//!     canvas.circle(.{ .center = .init(dot.x, 40), .radius = 8, .fill = .solid(.hex(0xe66951)) });
//! }
//! ```
const std = @import("std");
const core = @import("../core/root.zig");
const paint = @import("../ui/custom_paint.zig");
const Theme = @import("theme.zig").Theme;
const ThemeColor = @import("color.zig").ThemeColor;
const lower = @import("lower.zig");
const source = @import("source.zig");
const style = @import("style.zig");

const Source = source.Source;
const Font = source.Font;

pub const Color = core.color.Rgba;
pub const Point = core.geometry.Point;
pub const Size = core.geometry.Size;
pub const Rect = core.geometry.Rect;
pub const LineCap = paint.LineCap;
pub const LineJoin = paint.LineJoin;

/// A colour on the way from 0 to 1 through a gradient.
pub const Stop = struct { f32, Color };

/// What a shape is filled with.
pub const Fill = union(enum) {
    color: Color,
    /// From the top of the shape to its bottom.
    down: []const Stop,
    /// From its left to its right.
    across: []const Stop,
    /// From its middle out to its corners.
    out: []const Stop,
    /// Around its middle, clockwise from the right.
    around: []const Stop,

    pub fn solid(color: Color) Fill {
        return .{ .color = color };
    }

    pub fn vertical(stops: []const Stop) Fill {
        return .{ .down = stops };
    }

    pub fn horizontal(stops: []const Stop) Fill {
        return .{ .across = stops };
    }

    pub fn radial(stops: []const Stop) Fill {
        return .{ .out = stops };
    }

    pub fn conic(stops: []const Stop) Fill {
        return .{ .around = stops };
    }
};

pub const StrokeOptions = struct {
    /// The colour of the line.
    color: Color,
    /// How thick the line is.
    width: f32 = 1,
    /// How the ends look.
    cap: LineCap = .butt,
    /// How the corners look.
    join: LineJoin = .miter,
    /// Lengths on and off, in turn.
    dash: []const f32 = &.{},
};

/// Words, for finding out how much room they take. Use the same size, weight
/// and font as for drawing them.
pub const MeasureOptions = struct {
    /// The words.
    value: []const u8,
    /// How large the letters are.
    size: f32 = 14,
    /// How thick they are.
    weight: style.Weight = .regular,
    /// The window's own when it is left out.
    font: ?Font = null,
    /// Slanted letters.
    italic: bool = false,
    /// Go on in a new line before this width.
    max_width: ?f32 = null,

    /// As the engine takes it.
    pub fn lettering(self: *const MeasureOptions, around: Around) paint.TextOptions {
        return .{
            .size = self.size,
            .weight = @backingInt(self.weight),
            .italic = self.italic,
            .family = lower.familyIn(around.theme, around.services, self.font),
            .max_width = self.max_width,
        };
    }
};

/// What a canvas knows of where it is.
pub const Around = struct {
    theme: *const Theme,
    services: ?lower.Services = null,
};

/// What a paint function draws into. Drawing never fails: when memory runs out
/// the picture is left unfinished and the frame reports it.
pub const Canvas = struct {
    list: *paint.PaintList,
    theme: *const Theme,
    /// Where the fonts an app brought are loaded.
    services: ?lower.Services = null,
    /// The room there is, in the units drawn in.
    size: Size,
    failed: ?anyerror = null,
    /// What `push` and `viewBox` opened, to take back in turn.
    opened: [max_pushes]Opened = undefined,
    depth: u8 = 0,

    const max_pushes = 32;
    const Opened = struct { clip: bool, size: Size };

    /// A colour of the theme, for a canvas that should follow it.
    pub fn themed(self: *const Canvas, color: ThemeColor) Color {
        return color.resolve(self.theme);
    }

    /// Draw in units of your own: `size` is stretched over the whole canvas.
    pub fn viewBox(self: *Canvas, size: Size) void {
        if (size.width <= 0 or size.height <= 0) return;
        const x = self.size.width / size.width;
        const y = self.size.height / size.height;
        self.open(.scale(x, y), null, 0);
        self.size = size;
    }

    /// Draw what follows somewhere else, turned, larger or cut off, until
    /// `pop`.
    pub fn push(self: *Canvas, options: struct {
        /// Where 0, 0 is from now on.
        at: Point = .init(0, 0),
        /// Clockwise, in radians.
        turn: f32 = 0,
        scale: f32 = 1,
        /// Nothing is drawn outside of this.
        clip: ?Rect = null,
        /// Round corners of `clip`.
        radius: f32 = 0,
    }) void {
        const moved = paint.Affine.scale(options.scale, options.scale)
            .then(.rotate(options.turn))
            .then(.translate(options.at.x, options.at.y));
        self.open(moved, options.clip, options.radius);
    }

    fn surroundings(self: *const Canvas) Around {
        return .{ .theme = self.theme, .services = self.services };
    }

    /// Back to how it was before the last `push`.
    pub fn pop(self: *Canvas) void {
        if (self.depth == 0) return;
        self.depth -= 1;
        const was = self.opened[self.depth];
        if (was.clip) self.note(self.list.popClip());
        self.note(self.list.popTransform());
        self.size = was.size;
    }

    fn open(self: *Canvas, moved: paint.Affine, clip: ?Rect, radius: f32) void {
        if (self.depth == max_pushes) return self.note(error.TooManyPushes);
        self.list.pushTransform(moved) catch |err| return self.note(err);
        self.opened[self.depth] = .{ .clip = false, .size = self.size };
        self.depth += 1;
        const room = clip orelse return;
        self.list.pushRoundedClip(room, radius) catch |err| return self.note(err);
        self.opened[self.depth - 1].clip = true;
    }

    /// A filled rectangle, with round corners if you like.
    pub fn rect(self: *Canvas, options: struct {
        bounds: Rect,
        fill: Fill,
        radius: f32 = 0,
        /// Each corner its own, clockwise from the top left.
        corners: ?[4]f32 = null,
    }) void {
        const radii = radiiOf(options.radius, options.corners);
        if (options.fill == .color) {
            return self.note(self.list.fillRounded(options.bounds, options.fill.color, radii));
        }
        var shape = self.path();
        shape.note(shape.builder.roundedCorners(options.bounds, radii));
        shape.fill(options.fill);
    }

    /// The soft shadow of a rectangle. Draw it before the rectangle itself,
    /// moved down a little.
    pub fn shadow(self: *Canvas, options: struct {
        bounds: Rect,
        color: Color,
        /// How far the edge fades out.
        blur: f32,
        radius: f32 = 0,
        /// Each corner its own, clockwise from the top left.
        corners: ?[4]f32 = null,
    }) void {
        const radii = radiiOf(options.radius, options.corners);
        self.note(self.list.shadow(options.bounds, options.color, radii, options.blur));
    }

    /// A filled circle.
    pub fn circle(self: *Canvas, options: struct { center: Point, radius: f32, fill: Fill }) void {
        const c = options.center;
        const r = options.radius;
        if (options.fill == .color) return self.rect(.{
            .bounds = .init(c.x - r, c.y - r, 2 * r, 2 * r),
            .fill = options.fill,
            .radius = r,
        });
        var shape = self.path();
        shape.note(shape.builder.circle(c.x, c.y, r));
        shape.fill(options.fill);
    }

    /// A filled shape with straight sides.
    pub fn polygon(self: *Canvas, options: struct { points: []const Point, fill: Fill }) void {
        if (options.points.len < 3) return;
        var shape = self.path();
        shape.moveTo(options.points[0].x, options.points[0].y);
        for (options.points[1..]) |p| shape.lineTo(p.x, p.y);
        shape.close();
        shape.fill(options.fill);
    }

    /// A straight line from one point to another.
    pub fn line(self: *Canvas, options: struct {
        from: Point,
        to: Point,
        color: Color,
        width: f32 = 1,
        cap: LineCap = .butt,
    }) void {
        // Lines with square ends are drawn without making a shape of them.
        if (options.cap == .butt) return self.note(self.list.line(
            options.from,
            options.to,
            options.color,
            options.width,
        ));
        var shape = self.path();
        shape.moveTo(options.from.x, options.from.y);
        shape.lineTo(options.to.x, options.to.y);
        shape.stroke(.{ .color = options.color, .width = options.width, .cap = options.cap });
    }

    /// Words with their top left corner at `at`.
    pub fn text(self: *Canvas, options: struct {
        at: Point,
        value: []const u8,
        color: Color,
        size: f32 = 14,
        weight: style.Weight = .regular,
        /// The window's own when it is left out.
        font: ?Font = null,
        italic: bool = false,
        /// Go on in a new line before this width.
        max_width: ?f32 = null,
    }) void {
        const words: MeasureOptions = .{
            .value = options.value,
            .size = options.size,
            .weight = options.weight,
            .font = options.font,
            .italic = options.italic,
            .max_width = options.max_width,
        };
        var how = words.lettering(self.surroundings());
        how.color = options.color;
        self.note(self.list.text(options.at, options.value, how));
    }

    /// How much room words take. `Window.measureText` says the same outside
    /// of a paint function.
    pub fn measure(self: *const Canvas, options: MeasureOptions) Size {
        return self.list.measure(options.value, options.lettering(self.surroundings()));
    }

    /// A picture, stretched over `bounds`.
    pub fn image(self: *Canvas, options: struct {
        src: Source,
        bounds: Rect,
        /// Only this part of it: `x`, `y`, width and height as shares of the
        /// whole.
        part: [4]f32 = .{ 0, 0, 1, 1 },
        opacity: f32 = 1,
        radius: f32 = 0,
    }) void {
        const part = options.part;
        self.note(self.list.image(options.src.toImage(), options.bounds, .{
            .uv = .init(part[0], part[1], part[2], part[3]),
            .opacity = options.opacity,
            .corner_radius = options.radius,
        }));
    }

    /// Start a shape of your own, and end it with `fill` or `stroke`.
    pub fn path(self: *Canvas) Path {
        return .{ .canvas = self, .builder = self.list.path() };
    }

    fn note(self: *Canvas, result: anyerror!void) void {
        result catch |err| {
            if (self.failed == null) self.failed = err;
        };
    }
};

/// Lines and curves one after the other.
pub const Path = struct {
    canvas: *Canvas,
    builder: paint.PathBuilder,

    /// Start here, without drawing.
    pub fn moveTo(self: *Path, x: f32, y: f32) void {
        self.note(self.builder.moveTo(x, y));
    }

    /// A straight line to here.
    pub fn lineTo(self: *Path, x: f32, y: f32) void {
        self.note(self.builder.lineTo(x, y));
    }

    /// A curve that leans towards one point.
    pub fn quadTo(self: *Path, cx: f32, cy: f32, x: f32, y: f32) void {
        self.note(self.builder.quadTo(cx, cy, x, y));
    }

    /// A curve that leans towards two points.
    pub fn cubicTo(self: *Path, ax: f32, ay: f32, bx: f32, by: f32, x: f32, y: f32) void {
        self.note(self.builder.cubicTo(ax, ay, bx, by, x, y));
    }

    /// Part of a circle, from one angle to another, in radians.
    pub fn arc(self: *Path, center: Point, radius: f32, from: f32, to: f32) void {
        self.note(self.builder.arc(center.x, center.y, radius, from, to, to < from));
    }

    /// A rectangle, with round corners if you like.
    pub fn rect(self: *Path, box: Rect, radius: f32) void {
        self.note(self.builder.roundedRect(box, radius));
    }

    /// Back to where it started.
    pub fn close(self: *Path) void {
        self.note(self.builder.close());
    }

    /// Fill what the path encloses.
    pub fn fill(self: *Path, with: Fill) void {
        self.fillBy(.nonzero, with);
    }

    /// As `fill`, and what the path encloses twice is a hole.
    pub fn fillWithHoles(self: *Path, with: Fill) void {
        self.fillBy(.even_odd, with);
    }

    fn fillBy(self: *Path, rule: paint.FillRule, with: Fill) void {
        const shape = self.builder.end();
        const box = bounds(self.canvas.list.elemsOf(shape));
        var stops: [8]paint.Stop = undefined;
        const colors: paint.Paint = switch (with) {
            .color => |c| .{ .solid = c },
            .down => |list| .{ .linear = .{
                .start = .init(box.origin.x, box.origin.y),
                .end = .init(box.origin.x, box.bottom()),
                .stops = copyStops(&stops, list),
            } },
            .across => |list| .{ .linear = .{
                .start = .init(box.origin.x, box.origin.y),
                .end = .init(box.right(), box.origin.y),
                .stops = copyStops(&stops, list),
            } },
            .out => |list| .{ .radial = .{
                .center = .init(
                    box.origin.x + box.size.width / 2,
                    box.origin.y + box.size.height / 2,
                ),
                .radius = @max(box.size.width, box.size.height) / 2,
                .stops = copyStops(&stops, list),
            } },
            .around => |list| .{ .conic = .{
                .center = .init(
                    box.origin.x + box.size.width / 2,
                    box.origin.y + box.size.height / 2,
                ),
                .stops = copyStops(&stops, list),
            } },
        };
        self.note(self.canvas.list.fill(shape, colors, rule));
    }

    /// Draw along the path.
    pub fn stroke(self: *Path, options: StrokeOptions) void {
        const shape = self.builder.end();
        self.note(self.canvas.list.stroke(shape, .{ .solid = options.color }, .{
            .width = options.width,
            .cap = options.cap,
            .join = options.join,
            .dash = options.dash,
        }));
    }

    fn note(self: *Path, result: anyerror!void) void {
        self.canvas.note(result);
    }
};

fn radiiOf(radius: f32, corners: ?[4]f32) core.geometry.CornerRadii {
    const each = corners orelse return .uniform(radius);
    return .{ .tl = each[0], .tr = each[1], .br = each[2], .bl = each[3] };
}

fn copyStops(out: *[8]paint.Stop, stops: []const Stop) []const paint.Stop {
    const n = @min(out.len, stops.len);
    for (out[0..n], stops[0..n]) |*to, from| to.* = .{ .position = from[0], .color = from[1] };
    return out[0..n];
}

fn bounds(elems: []const paint.PathElem) Rect {
    const inf = std.math.inf(f32);
    var low = Point.init(inf, inf);
    var high = Point.init(-inf, -inf);
    for (elems) |elem| {
        const points: []const Point = switch (elem) {
            .move_to, .line_to => |*p| @as(*const [1]Point, p),
            .quad_to => |*c| &.{ c.c, c.p },
            .cubic_to => |*c| &.{ c.c1, c.c2, c.p },
            .close => &.{},
        };
        for (points) |p| {
            low = .init(@min(low.x, p.x), @min(low.y, p.y));
            high = .init(@max(high.x, p.x), @max(high.y, p.y));
        }
    }
    if (high.x < low.x) return .init(0, 0, 0, 0);
    return .init(low.x, low.y, high.x - low.x, high.y - low.y);
}

/// The data of one canvas and the function that draws it.
pub fn Drawing(comptime Data: type) type {
    return struct {
        data: Data,
        paint: *const fn (*Canvas, Data) void,
        around: Around,

        /// The data knows how big a picture of it is.
        pub const measures = switch (@typeInfo(Data)) {
            .@"struct", .@"enum", .@"union" => @hasDecl(Data, "measure"),
            else => false,
        };

        pub fn measure(ctx: ?*anyopaque, width: ?f32) Size {
            const self: *const @This() = @ptrCast(@alignCast(ctx.?));
            return self.data.measure(width);
        }

        pub fn draw(ctx: ?*anyopaque, list: *paint.PaintList) anyerror!void {
            const self: *const @This() = @ptrCast(@alignCast(ctx.?));
            var canvas: Canvas = .{
                .list = list,
                .theme = self.around.theme,
                .services = self.around.services,
                .size = list.clip_bounds.size,
            };
            self.paint(&canvas, self.data);
            while (canvas.depth > 0) canvas.pop();
            if (canvas.failed) |err| return err;
        }
    };
}
