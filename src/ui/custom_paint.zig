//! Custom paint leaf contract (`CanvasSpec`, `PaintList`, `PaintCommand`,
//! `HitTestResult`) allowing imperative drawing without blocking IO or leaked
//! closures in the renderer (spec/51-composition.md).
//!
//! A canvas records into a `PaintList` every frame: rectangles, lines,
//! paths (filled with nonzero or even-odd winding, or stroked with width,
//! caps, joins and dashes), solid or gradient paint, images, text runs, and
//! nested transforms and clips. The runtime maps them onto scene ops. The
//! list can also answer whether a point lies on what it painted, which a
//! canvas uses as its hit shape.
const std = @import("std");
const core = @import("../core/root.zig");
const ids = @import("ids.zig");
const image_source = @import("image_source.zig");

const Rect = core.geometry.Rect;
const Point = core.geometry.Point;
const Size = core.geometry.Size;
const CornerRadii = core.geometry.CornerRadii;
const Rgba = core.color.Rgba;

/// What is inside a path that crosses itself.
pub const FillRule = enum(u8) { nonzero, even_odd };
/// How a stroke ends.
pub const LineCap = enum(u8) { butt, round, square };
/// How a stroke turns a corner.
pub const LineJoin = enum(u8) { miter, round, bevel };

/// A colour in a gradient.
pub const Stop = struct {
    /// 0 at the start of the gradient, 1 at the end.
    position: f32,
    color: Rgba,
};

/// What a fill or stroke is painted with. Gradient geometry is in the
/// canvas's (current transform's) own coordinates. Up to eight stops.
pub const Paint = union(enum) {
    solid: Rgba,
    linear: struct { start: Point, end: Point, stops: []const Stop },
    radial: struct { center: Point, radius: f32, stops: []const Stop },
    /// Clockwise from `start_angle` radians, 0 pointing right.
    conic: struct { center: Point, start_angle: f32 = 0, stops: []const Stop },

    pub fn color(c: Rgba) Paint {
        return .{ .solid = c };
    }
};

/// Width, ends, corners and dashes of a stroke.
pub const StrokeStyle = struct {
    width: f32 = 1,
    cap: LineCap = .butt,
    join: LineJoin = .miter,
    miter_limit: f32 = 4,
    /// Lengths alternating on and off, starting with on. Copied.
    dash: []const f32 = &.{},
    dash_offset: f32 = 0,
};

/// A 2D affine transform `x' = a x + c y + e, y' = b x + d y + f`.
pub const Affine = struct {
    a: f32 = 1,
    b: f32 = 0,
    c: f32 = 0,
    d: f32 = 1,
    e: f32 = 0,
    f: f32 = 0,

    pub const identity: Affine = .{};

    pub fn translate(x: f32, y: f32) Affine {
        return .{ .e = x, .f = y };
    }

    pub fn scale(sx: f32, sy: f32) Affine {
        return .{ .a = sx, .d = sy };
    }

    pub fn rotate(rad: f32) Affine {
        const c = @cos(rad);
        const s = @sin(rad);
        return .{ .a = c, .b = s, .c = -s, .d = c };
    }

    /// `self.then(other)` maps by `self` first, then by `other`.
    pub fn then(self: Affine, other: Affine) Affine {
        return .{
            .a = other.a * self.a + other.c * self.b,
            .b = other.b * self.a + other.d * self.b,
            .c = other.a * self.c + other.c * self.d,
            .d = other.b * self.c + other.d * self.d,
            .e = other.a * self.e + other.c * self.f + other.e,
            .f = other.b * self.e + other.d * self.f + other.f,
        };
    }

    pub fn apply(self: Affine, p: Point) Point {
        return .init(self.a * p.x + self.c * p.y + self.e, self.b * p.x + self.d * p.y + self.f);
    }

    pub fn invert(self: Affine) ?Affine {
        const det = self.a * self.d - self.b * self.c;
        if (!(@abs(det) > 1e-12)) return null;
        const inv = 1 / det;
        return .{
            .a = self.d * inv,
            .b = -self.b * inv,
            .c = -self.c * inv,
            .d = self.a * inv,
            .e = (self.c * self.f - self.d * self.e) * inv,
            .f = (self.b * self.e - self.a * self.f) * inv,
        };
    }
};

pub const PathElem = union(enum) {
    move_to: Point,
    line_to: Point,
    quad_to: struct { c: Point, p: Point },
    cubic_to: struct { c1: Point, c2: Point, p: Point },
    close,
};

/// A path recorded in a `PaintList`, valid until the list is cleared.
pub const Path = struct {
    start: u32,
    len: u32,
};

pub const ImageOptions = struct {
    /// The part of the picture to draw, in 0..1 texture coordinates.
    uv: Rect = Rect.init(0, 0, 1, 1),
    opacity: f32 = 1,
    corner_radius: f32 = 0,
};

/// Tells a paint function how much room words take.
pub const Measurer = struct {
    ctx: *anyopaque,
    call: *const fn (*anyopaque, []const u8, *const TextOptions) Size,
};

pub const TextOptions = struct {
    size: f32 = 14,
    color: Rgba = Rgba.white,
    /// Font family; the window's default when null. Copied.
    family: ?[]const u8 = null,
    weight: u16 = 400,
    italic: bool = false,
    /// Wraps at this width when set.
    max_width: ?f32 = null,
};

pub const PaintCommand = union(enum) {
    fill_rect: struct { rect: Rect, color: Rgba, radii: CornerRadii = .zero },
    shadow: struct { rect: Rect, radii: CornerRadii, color: Rgba, blur: f32 },
    stroke_rect: struct { rect: Rect, color: Rgba, width: f32 = 1 },
    line: struct { from: Point, to: Point, color: Rgba, width: f32 = 1 },
    push_clip: Rect,
    pop_clip,
    fill_path: struct { path: Path, paint: Paint, rule: FillRule = .nonzero },
    stroke_path: struct { path: Path, paint: Paint, style: StrokeStyle },
    image: struct { source: image_source.Source, dest: Rect, opts: ImageOptions },
    text: struct { origin: Point, text: []const u8, opts: TextOptions },
    /// Later commands are drawn through this transform, inside the ones
    /// already pushed, until the matching `pop_transform`.
    push_transform: Affine,
    pop_transform,
    push_rounded_clip: struct { rect: Rect, radius: f32 },
};

/// Deepest nesting of transforms and of clips a list may use.
pub const max_depth = 16;

/// Flat recording surface passed to custom canvas `record` callbacks.
pub const PaintList = struct {
    allocator: std.mem.Allocator,
    clip_bounds: Rect,
    scale: f32,
    commands: std.ArrayList(PaintCommand) = .empty,
    clip_depth: usize = 0,
    transform_depth: usize = 0,
    elems: std.ArrayList(PathElem) = .empty,
    /// Copies of stops, dashes, text and image bytes the commands refer to.
    arena: std.heap.ArenaAllocator,

    /// Set while a canvas paints.
    measurer: ?Measurer = null,

    /// The runtime makes the list a canvas paints into. Make one yourself
    /// only to test a paint function.
    pub fn init(allocator: std.mem.Allocator, clip_bounds: Rect, scale: f32) PaintList {
        return .{ .allocator = allocator, .clip_bounds = clip_bounds, .scale = scale, .arena = .init(allocator) };
    }

    /// Frees everything recorded.
    pub fn deinit(self: *PaintList) void {
        self.commands.deinit(self.allocator);
        self.elems.deinit(self.allocator);
        self.arena.deinit();
        self.* = undefined;
    }

    /// Forget everything recorded, keeping the memory for the next frame.
    pub fn clear(self: *PaintList) void {
        self.commands.clearRetainingCapacity();
        self.elems.clearRetainingCapacity();
        _ = self.arena.reset(.retain_capacity);
        self.clip_depth = 0;
        self.transform_depth = 0;
    }

    /// A filled rectangle, with corners rounded by `radius`.
    pub fn fillRect(self: *PaintList, rect: Rect, color: Rgba, radius: f32) !void {
        try self.commands.append(self.allocator, .{ .fill_rect = .{ .rect = rect, .color = color, .radii = .uniform(radius) } });
    }

    /// As `fillRect`, each corner with a radius of its own.
    pub fn fillRounded(self: *PaintList, rect: Rect, color: Rgba, radii: CornerRadii) !void {
        try self.commands.append(self.allocator, .{ .fill_rect = .{ .rect = rect, .color = color, .radii = radii } });
    }

    /// A rectangle with soft edges. `blur` is how far they reach, as in CSS.
    pub fn shadow(self: *PaintList, rect: Rect, color: Rgba, radii: CornerRadii, blur: f32) !void {
        try self.commands.append(self.allocator, .{ .shadow = .{ .rect = rect, .color = color, .radii = radii, .blur = blur } });
    }

    /// How much room `str` takes. Nothing when no canvas is being painted.
    pub fn measure(self: *const PaintList, str: []const u8, opts: TextOptions) Size {
        const m = self.measurer orelse return .init(0, 0);
        return m.call(m.ctx, str, &opts);
    }

    /// The outline of a rectangle.
    pub fn strokeRect(self: *PaintList, rect: Rect, color: Rgba, width: f32) !void {
        try self.commands.append(self.allocator, .{ .stroke_rect = .{ .rect = rect, .color = color, .width = width } });
    }

    /// A straight line.
    pub fn line(self: *PaintList, from: Point, to: Point, color: Rgba, width: f32) !void {
        try self.commands.append(self.allocator, .{ .line = .{ .from = from, .to = to, .color = color, .width = width } });
    }

    /// Draw only inside `rect` until `popClip`.
    pub fn pushClip(self: *PaintList, rect: Rect) !void {
        if (self.clip_depth >= max_depth) return error.ClipTooDeep;
        try self.commands.append(self.allocator, .{ .push_clip = rect });
        self.clip_depth += 1;
    }

    /// As `pushClip`, with rounded corners.
    pub fn pushRoundedClip(self: *PaintList, rect: Rect, radius: f32) !void {
        if (self.clip_depth >= max_depth) return error.ClipTooDeep;
        try self.commands.append(self.allocator, .{ .push_rounded_clip = .{ .rect = rect, .radius = radius } });
        self.clip_depth += 1;
    }

    /// End the last clip.
    pub fn popClip(self: *PaintList) !void {
        if (self.clip_depth == 0) return error.UnbalancedClip;
        try self.commands.append(self.allocator, .pop_clip);
        self.clip_depth -= 1;
    }

    /// Move, turn or scale what is drawn until `popTransform`.
    pub fn pushTransform(self: *PaintList, t: Affine) !void {
        if (self.transform_depth >= max_depth) return error.TransformTooDeep;
        try self.commands.append(self.allocator, .{ .push_transform = t });
        self.transform_depth += 1;
    }

    /// End the last transform.
    pub fn popTransform(self: *PaintList) !void {
        if (self.transform_depth == 0) return error.UnbalancedTransform;
        try self.commands.append(self.allocator, .pop_transform);
        self.transform_depth -= 1;
    }

    /// Start a path; finish it with `PathBuilder.end`.
    pub fn path(self: *PaintList) PathBuilder {
        return .{ .list = self, .start = @intCast(self.elems.items.len) };
    }

    /// Fill a path. `rule` says what is inside where it crosses itself.
    pub fn fill(self: *PaintList, p: Path, paint: Paint, rule: FillRule) !void {
        try self.commands.append(self.allocator, .{ .fill_path = .{ .path = p, .paint = try self.ownPaint(paint), .rule = rule } });
    }

    /// Draw along a path: width, caps, joins and dashes are in `style`.
    pub fn stroke(self: *PaintList, p: Path, paint: Paint, style: StrokeStyle) !void {
        var st = style;
        st.dash = try self.arena.allocator().dupe(f32, style.dash);
        try self.commands.append(self.allocator, .{ .stroke_path = .{ .path = p, .paint = try self.ownPaint(paint), .style = st } });
    }

    /// Draw a picture into `dest`. Files and bytes go through the window's
    /// image cache like `View.image`; until decoded nothing is drawn.
    pub fn image(self: *PaintList, source: image_source.Source, dest: Rect, opts: ImageOptions) !void {
        const a = self.arena.allocator();
        const kept: image_source.Source = switch (source) {
            .path => |p| .{ .path = try a.dupe(u8, p) },
            .bytes => |b| .{ .bytes = try a.dupe(u8, b) },
            else => source,
        };
        try self.commands.append(self.allocator, .{ .image = .{ .source = kept, .dest = dest, .opts = opts } });
    }

    /// A run of text with its top-left at `origin`.
    pub fn text(self: *PaintList, origin: Point, str: []const u8, opts: TextOptions) !void {
        const a = self.arena.allocator();
        var o = opts;
        if (opts.family) |f| o.family = try a.dupe(u8, f);
        try self.commands.append(self.allocator, .{ .text = .{ .origin = origin, .text = try a.dupe(u8, str), .opts = o } });
    }

    fn ownPaint(self: *PaintList, paint: Paint) !Paint {
        const a = self.arena.allocator();
        switch (paint) {
            .solid => return paint,
            inline .linear, .radial, .conic => |g, tag| {
                if (g.stops.len == 0 or g.stops.len > 8) return error.InvalidGradient;
                var copy = g;
                copy.stops = try a.dupe(Stop, g.stops);
                return @unionInit(Paint, @tagName(tag), copy);
            },
        }
    }

    /// The moves and lines of a path, as recorded.
    pub fn elemsOf(self: *const PaintList, p: Path) []const PathElem {
        return self.elems.items[p.start..][0..p.len];
    }

    /// Whether `pt` (canvas coordinates) lies on something this list paints:
    /// a fill, a stroke, an image or a rectangle, inside every clip around
    /// it. Text counts by its rough box. Used as a canvas's hit shape.
    pub fn contains(self: *const PaintList, pt: Point) bool {
        var xf: [max_depth + 1]Affine = undefined;
        xf[0] = .identity;
        var xd: usize = 0;
        // Whether the point is outside some clip at each depth.
        var clip_out: [max_depth + 1]bool = @splat(false);
        var cd: usize = 0;
        var poly: std.ArrayList(Point) = .empty;
        defer poly.deinit(self.allocator);
        var starts: std.ArrayList(usize) = .empty;
        defer starts.deinit(self.allocator);
        for (self.commands.items) |cmd| {
            const inv = xf[xd].invert() orelse continue;
            const lp = inv.apply(pt);
            const clipped = clip_out[cd];
            switch (cmd) {
                .push_transform => |t| if (xd < max_depth) {
                    xd += 1;
                    xf[xd] = t.then(xf[xd - 1]);
                },
                .pop_transform => xd -|= 1,
                .push_clip => |r| if (cd < max_depth) {
                    cd += 1;
                    clip_out[cd] = clipped or !r.contains(lp);
                },
                .push_rounded_clip => |rc| if (cd < max_depth) {
                    cd += 1;
                    clip_out[cd] = clipped or !inRoundedRect(rc.rect, rc.radius, lp);
                },
                .pop_clip => cd -|= 1,
                else => if (!clipped and self.commandHits(cmd, lp, &poly, &starts)) return true,
            }
        }
        return false;
    }

    fn commandHits(self: *const PaintList, cmd: PaintCommand, lp: Point, poly: *std.ArrayList(Point), starts: *std.ArrayList(usize)) bool {
        switch (cmd) {
            .fill_rect => |fr| return inRoundedRect(fr.rect, radiusAt(fr.rect, fr.radii, lp), lp),
            .stroke_rect => |sr| {
                const hw = sr.width * 0.5;
                const outer = Rect.init(sr.rect.origin.x - hw, sr.rect.origin.y - hw, sr.rect.size.width + sr.width, sr.rect.size.height + sr.width);
                const inner = Rect.init(sr.rect.origin.x + hw, sr.rect.origin.y + hw, sr.rect.size.width - sr.width, sr.rect.size.height - sr.width);
                return outer.contains(lp) and !(inner.size.width > 0 and inner.size.height > 0 and inner.contains(lp));
            },
            .line => |ln| return segDistSq(lp, ln.from, ln.to) <= (ln.width * 0.5) * (ln.width * 0.5),
            .image => |im| return im.dest.contains(lp),
            .text => |t| {
                // No shaping here: a box of the text's rough size.
                const w = if (t.opts.max_width) |mw| mw else @as(f32, @floatFromInt(t.text.len)) * t.opts.size * 0.55;
                return Rect.init(t.origin.x, t.origin.y, w, t.opts.size * 1.3).contains(lp);
            },
            .fill_path => |fp| {
                self.flattenFor(fp.path, poly, starts) catch return false;
                return windingAt(poly.items, starts.items, lp, fp.rule);
            },
            .stroke_path => |sp| {
                self.flattenFor(sp.path, poly, starts) catch return false;
                const hw = sp.style.width * 0.5;
                for (starts.items, 0..) |begin, i| {
                    const end = if (i + 1 < starts.items.len) starts.items[i + 1] else poly.items.len;
                    var k = begin + 1;
                    while (k < end) : (k += 1) {
                        if (segDistSq(lp, poly.items[k - 1], poly.items[k]) <= hw * hw) return true;
                    }
                }
                return false;
            },
            else => return false,
        }
    }

    /// Flatten a recorded path coarsely (16 pieces a curve), for hit tests.
    fn flattenFor(self: *const PaintList, p: Path, out: *std.ArrayList(Point), starts: *std.ArrayList(usize)) !void {
        out.clearRetainingCapacity();
        starts.clearRetainingCapacity();
        var cur = Point.init(0, 0);
        var first = cur;
        for (self.elemsOf(p)) |e| {
            if (e != .move_to and e != .close and starts.items.len == 0) {
                try starts.append(self.allocator, 0);
                try out.append(self.allocator, cur);
            }
            switch (e) {
                .move_to => |m| {
                    try starts.append(self.allocator, out.items.len);
                    try out.append(self.allocator, m);
                    cur = m;
                    first = m;
                },
                .line_to => |q| {
                    try out.append(self.allocator, q);
                    cur = q;
                },
                .quad_to => |q| {
                    for (1..17) |i| {
                        const t = @as(f32, @floatFromInt(i)) / 16;
                        const u = 1 - t;
                        try out.append(self.allocator, .init(u * u * cur.x + 2 * u * t * q.c.x + t * t * q.p.x, u * u * cur.y + 2 * u * t * q.c.y + t * t * q.p.y));
                    }
                    cur = q.p;
                },
                .cubic_to => |q| {
                    for (1..17) |i| {
                        const t = @as(f32, @floatFromInt(i)) / 16;
                        const u = 1 - t;
                        const x = u * u * u * cur.x + 3 * u * u * t * q.c1.x + 3 * u * t * t * q.c2.x + t * t * t * q.p.x;
                        const y = u * u * u * cur.y + 3 * u * u * t * q.c1.y + 3 * u * t * t * q.c2.y + t * t * t * q.p.y;
                        try out.append(self.allocator, .init(x, y));
                    }
                    cur = q.p;
                },
                .close => {
                    try out.append(self.allocator, first);
                    cur = first;
                },
            }
        }
    }
};

/// Records one path into a `PaintList`.
pub const PathBuilder = struct {
    list: *PaintList,
    start: u32,
    /// The pen, for arcs that continue from it.
    pen: ?Point = null,

    fn push(self: *PathBuilder, e: PathElem) !void {
        try self.list.elems.append(self.list.allocator, e);
    }

    pub fn moveTo(self: *PathBuilder, x: f32, y: f32) !void {
        try self.push(.{ .move_to = .init(x, y) });
        self.pen = .init(x, y);
    }

    pub fn lineTo(self: *PathBuilder, x: f32, y: f32) !void {
        try self.push(.{ .line_to = .init(x, y) });
        self.pen = .init(x, y);
    }

    pub fn quadTo(self: *PathBuilder, cx: f32, cy: f32, x: f32, y: f32) !void {
        try self.push(.{ .quad_to = .{ .c = .init(cx, cy), .p = .init(x, y) } });
        self.pen = .init(x, y);
    }

    pub fn cubicTo(self: *PathBuilder, c1x: f32, c1y: f32, c2x: f32, c2y: f32, x: f32, y: f32) !void {
        try self.push(.{ .cubic_to = .{ .c1 = .init(c1x, c1y), .c2 = .init(c2x, c2y), .p = .init(x, y) } });
        self.pen = .init(x, y);
    }

    /// A circular arc around `(cx, cy)` from angle `a0` to `a1` (radians, 0
    /// pointing right, increasing clockwise on screen), drawn the other way
    /// when `ccw`. Joins the pen with a line, or starts there with none.
    pub fn arc(self: *PathBuilder, cx: f32, cy: f32, r: f32, a0: f32, a1: f32, ccw: bool) !void {
        var sweep = a1 - a0;
        const tau = std.math.tau;
        if (!ccw and sweep < 0) sweep = @mod(sweep, tau);
        if (ccw and sweep > 0) sweep = @mod(sweep, tau) - tau;
        sweep = std.math.clamp(sweep, -tau, tau);
        const p0 = Point.init(cx + r * @cos(a0), cy + r * @sin(a0));
        if (self.pen == null) try self.moveTo(p0.x, p0.y) else try self.lineTo(p0.x, p0.y);
        // At most a quarter turn per cubic keeps the error under 0.03%.
        const pieces: usize = @intFromFloat(@max(1, @ceil(@abs(sweep) / (std.math.pi / 2.0) - 1e-4)));
        const step = sweep / @as(f32, @floatFromInt(pieces));
        const k = 4.0 / 3.0 * @tan(step / 4);
        var a = a0;
        for (0..pieces) |_| {
            const b = a + step;
            const ca = @cos(a);
            const sa = @sin(a);
            const cb = @cos(b);
            const sb = @sin(b);
            try self.cubicTo(cx + r * (ca - k * sa), cy + r * (sa + k * ca), cx + r * (cb + k * sb), cy + r * (sb - k * cb), cx + r * cb, cy + r * sb);
            a = b;
        }
    }

    pub fn close(self: *PathBuilder) !void {
        try self.push(.close);
    }

    pub fn rect(self: *PathBuilder, r: Rect) !void {
        try self.moveTo(r.origin.x, r.origin.y);
        try self.lineTo(r.right(), r.origin.y);
        try self.lineTo(r.right(), r.bottom());
        try self.lineTo(r.origin.x, r.bottom());
        try self.close();
    }

    pub fn roundedRect(self: *PathBuilder, r: Rect, radius: f32) !void {
        return self.roundedCorners(r, .uniform(radius));
    }

    /// As `roundedRect`, each corner with a radius of its own.
    pub fn roundedCorners(self: *PathBuilder, r: Rect, radii: CornerRadii) !void {
        if (radii.isZero()) return self.rect(r);
        const most = @max(0, @min(r.size.width, r.size.height) * 0.5);
        const tl = std.math.clamp(radii.tl, 0, most);
        const tr = std.math.clamp(radii.tr, 0, most);
        const br = std.math.clamp(radii.br, 0, most);
        const bl = std.math.clamp(radii.bl, 0, most);
        const hp = std.math.pi / 2.0;
        self.pen = null;
        try self.arc(r.origin.x + tl, r.origin.y + tl, tl, std.math.pi, 3 * hp, false);
        try self.arc(r.right() - tr, r.origin.y + tr, tr, 3 * hp, 2 * std.math.pi, false);
        try self.arc(r.right() - br, r.bottom() - br, br, 0, hp, false);
        try self.arc(r.origin.x + bl, r.bottom() - bl, bl, hp, std.math.pi, false);
        try self.close();
    }

    pub fn circle(self: *PathBuilder, cx: f32, cy: f32, r: f32) !void {
        self.pen = null;
        try self.arc(cx, cy, r, 0, std.math.tau, false);
        try self.close();
    }

    pub fn end(self: *PathBuilder) Path {
        return .{ .start = self.start, .len = @intCast(self.list.elems.items.len - self.start) };
    }
};

/// The radius of the corner `p` is closest to.
fn radiusAt(r: Rect, radii: CornerRadii, p: Point) f32 {
    const left = p.x < r.origin.x + r.size.width * 0.5;
    const top = p.y < r.origin.y + r.size.height * 0.5;
    if (top) return if (left) radii.tl else radii.tr;
    return if (left) radii.bl else radii.br;
}

fn inRoundedRect(r: Rect, radius: f32, p: Point) bool {
    if (!r.contains(p)) return false;
    const rr = std.math.clamp(radius, 0, @min(r.size.width, r.size.height) * 0.5);
    const cx = std.math.clamp(p.x, r.origin.x + rr, r.right() - rr);
    const cy = std.math.clamp(p.y, r.origin.y + rr, r.bottom() - rr);
    const dx = p.x - cx;
    const dy = p.y - cy;
    return dx * dx + dy * dy <= rr * rr;
}

fn segDistSq(p: Point, a: Point, b: Point) f32 {
    const dx = b.x - a.x;
    const dy = b.y - a.y;
    const t = std.math.clamp(((p.x - a.x) * dx + (p.y - a.y) * dy) / @max(dx * dx + dy * dy, 1e-12), 0, 1);
    const ex = p.x - a.x - t * dx;
    const ey = p.y - a.y - t * dy;
    return ex * ex + ey * ey;
}

fn windingAt(pts: []const Point, starts: []const usize, p: Point, rule: FillRule) bool {
    var winding: i32 = 0;
    for (starts, 0..) |begin, i| {
        const end = if (i + 1 < starts.len) starts[i + 1] else pts.len;
        if (end <= begin + 1) continue;
        var a = pts[end - 1];
        for (pts[begin..end]) |b| {
            defer a = b;
            if ((a.y > p.y) == (b.y > p.y)) continue;
            const x = a.x + (p.y - a.y) * (b.x - a.x) / (b.y - a.y);
            if (x > p.x) winding += if (b.y > a.y) 1 else -1;
        }
    }
    return if (rule == .even_odd) @mod(winding, 2) != 0 else winding != 0;
}

pub const HitTestResult = struct {
    hit: bool = false,
    logical_range_start: u64 = 0,
    logical_range_end: u64 = 0,
    mount: ids.MountId = ids.MountId.invalid(),
};

/// Pure callback bundle describing a custom-painted leaf node.
pub const CanvasSpec = struct {
    measure_fn: ?*const fn (ctx: ?*anyopaque, available: core.geometry.Size) core.geometry.Size = null,
    record_fn: ?*const fn (ctx: ?*anyopaque, paint: *PaintList) anyerror!void = null,
    hit_fn: ?*const fn (ctx: ?*anyopaque, local_pt: core.geometry.Point) HitTestResult = null,
    accessible_name: []const u8 = "",
    ctx: ?*anyopaque = null,
};

test "paint list records commands and tracks clip depth" {
    var list = PaintList.init(std.testing.allocator, core.geometry.Rect.init(0, 0, 200, 100), 2.0);
    defer list.deinit();

    try list.pushClip(core.geometry.Rect.init(10, 10, 80, 40));
    try list.fillRect(core.geometry.Rect.init(10, 10, 80, 40), core.color.Rgba.white, 4);
    try list.line(core.geometry.Point.init(0, 50), core.geometry.Point.init(200, 50), core.color.Rgba.black, 1);
    try list.popClip();

    try std.testing.expectEqual(@as(usize, 0), list.clip_depth);
    try std.testing.expectEqual(@as(usize, 4), list.commands.items.len);
    try std.testing.expectError(error.UnbalancedClip, list.popClip());
    try std.testing.expectError(error.UnbalancedTransform, list.popTransform());
}

test "paths, paints and styles are recorded with their own copies" {
    const a = std.testing.allocator;
    var list = PaintList.init(a, Rect.init(0, 0, 100, 100), 1);
    defer list.deinit();
    var stops = [_]Stop{ .{ .position = 0, .color = Rgba.white }, .{ .position = 1, .color = Rgba.black } };
    var dash = [_]f32{ 4, 2 };
    var pb = list.path();
    try pb.moveTo(0, 0);
    try pb.quadTo(50, 0, 50, 50);
    try pb.cubicTo(50, 80, 20, 100, 0, 100);
    try pb.close();
    const p = pb.end();
    try std.testing.expectEqual(@as(u32, 4), p.len);
    try list.fill(p, .{ .linear = .{ .start = .init(0, 0), .end = .init(0, 100), .stops = &stops } }, .even_odd);
    try list.stroke(p, .color(Rgba.black), .{ .width = 3, .cap = .round, .join = .bevel, .dash = &dash });
    stops[0].color = Rgba.black;
    dash[0] = 99;
    try std.testing.expectEqual(Rgba.white, list.commands.items[0].fill_path.paint.linear.stops[0].color);
    try std.testing.expectEqual(@as(f32, 4), list.commands.items[1].stroke_path.style.dash[0]);
    const nine: [9]Stop = @splat(.{ .position = 0, .color = Rgba.white });
    try std.testing.expectError(error.InvalidGradient, list.fill(p, .{ .radial = .{ .center = .init(0, 0), .radius = 1, .stops = &nine } }, .nonzero));
    list.clear();
    try std.testing.expectEqual(@as(usize, 0), list.commands.items.len);
    try std.testing.expectEqual(@as(usize, 0), list.elems.items.len);
}

test "an arc is made of quarter-turn cubics that stay on the circle" {
    var list = PaintList.init(std.testing.allocator, Rect.init(0, 0, 100, 100), 1);
    defer list.deinit();
    var pb = list.path();
    try pb.circle(50, 50, 20);
    const elems = list.elemsOf(pb.end());
    // move, four cubics, close.
    try std.testing.expectEqual(@as(usize, 6), elems.len);
    for (elems[1..5]) |e| {
        const q = e.cubic_to.p;
        try std.testing.expectApproxEqAbs(@as(f32, 20), @sqrt((q.x - 50) * (q.x - 50) + (q.y - 50) * (q.y - 50)), 1e-3);
    }
    // Half a turn, counter-clockwise from the right: through the top.
    var half = list.path();
    try half.arc(0, 0, 10, 0, std.math.pi, true);
    const h = list.elemsOf(half.end());
    try std.testing.expectEqual(@as(usize, 3), h.len);
    try std.testing.expect(h[1].cubic_to.p.y < 0);
}

test "contains follows fills, strokes, transforms and clips" {
    var list = PaintList.init(std.testing.allocator, Rect.init(0, 0, 200, 200), 1);
    defer list.deinit();
    // A ring: outer and inner circles, even-odd.
    var ring = list.path();
    try ring.circle(50, 50, 40);
    try ring.circle(50, 50, 20);
    try list.fill(ring.end(), .color(Rgba.white), .even_odd);
    try std.testing.expect(list.contains(.init(50, 15)));
    try std.testing.expect(!list.contains(.init(50, 50)));
    try std.testing.expect(!list.contains(.init(5, 5)));
    // A stroked line, inside a turned frame.
    try list.pushTransform(Affine.rotate(std.math.pi / 2.0).then(.translate(150, 0)));
    var stroke_path = list.path();
    try stroke_path.moveTo(0, 0);
    try stroke_path.lineTo(100, 0);
    try list.stroke(stroke_path.end(), .color(Rgba.black), .{ .width = 6 });
    try list.popTransform();
    // The line now runs down x = 150.
    try std.testing.expect(list.contains(.init(152, 50)));
    try std.testing.expect(!list.contains(.init(160, 50)));
    // Clipped away: nothing outside the clip counts.
    try list.pushRoundedClip(Rect.init(0, 150, 20, 20), 10);
    try list.fillRect(Rect.init(0, 150, 50, 50), Rgba.white, 0);
    try list.popClip();
    try std.testing.expect(list.contains(.init(10, 160)));
    try std.testing.expect(!list.contains(.init(30, 160)));
    try std.testing.expect(!list.contains(.init(1, 151)));
}

test "affine transforms compose and invert" {
    const t = Affine.scale(2, 3).then(.rotate(0.5)).then(.translate(10, -4));
    const p = Point.init(3, 7);
    const back = t.invert().?.apply(t.apply(p));
    try std.testing.expectApproxEqAbs(p.x, back.x, 1e-4);
    try std.testing.expectApproxEqAbs(p.y, back.y, 1e-4);
    try std.testing.expect(Affine.scale(0, 1).invert() == null);
}
