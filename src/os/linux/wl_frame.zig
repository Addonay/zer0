//! zer0's own window frame for Wayland compositors that will not decorate a
//! window (GNOME's mutter, weston), standing in for libdecor.
//!
//! The application's surface stays the window's content; the frame lives in
//! four synchronized subsurfaces around it (top, left, right, bottom), each
//! backed by a double-buffered wl_shm buffer rasterized here on the CPU at
//! the window's scale. The top part carries the title bar: the title in a
//! built-in vector font (wl_frame_font.zig), and close, maximize/restore and
//! minimize buttons drawn from zer0's window-control glyphs
//! (src/ui/window_icons.zig). Around the visible 1-point border sits an
//! invisible margin with a soft shadow that resizes the window.
//!
//! Everything here is in the content surface's coordinates: the content's
//! top-left is (0, 0) and the title bar spans y in [-title, 0). The pure
//! parts (layout, hit testing, painting) have no Wayland dependency and are
//! unit-tested; `Frame` owns the subsurfaces and buffers.
const std = @import("std");
const types = @import("../types.zig");
const sys = @import("sys.zig");
const wl = @import("wl_proto.zig");
const font = @import("wl_frame_font.zig");
const icons = @import("../../ui/window_icons.zig");
const geometry = @import("../../core/geometry.zig");

pub const wl_subcompositor = wl.ProtocolIn(@This(), "wl_subcompositor", 1, "destroy: get_subsurface:n[wl_subsurface]oo", "");
pub const wl_subsurface = wl.ProtocolIn(@This(), "wl_subsurface", 1, "destroy: set_position:ii place_above:o place_below:o set_sync: set_desync:", "");

extern "c" fn memfd_create(name: [*:0]const u8, flags: c_uint) c_int;

// ---- metrics, in logical points ---------------------------------------------

pub const title_height = 36;
pub const border = 1;
/// Invisible resize area (and shadow) outside the border of a floating window.
pub const margin = 8;
/// How far from a corner, along an edge, a resize goes diagonal.
pub const corner = 20;
/// Rounding of the title bar's top corners while floating.
pub const radius = 10;
const button_size = 24;
const button_gap = 8;
const button_inset = 7;
const icon_size = 10;
const icon_stroke = 1.25;
const title_pad = 12;
/// Logical points per font unit: a cap height of 10 points.
const title_unit = 1.0;
const title_stroke = 1.4;

// ---- layout and hit testing ---------------------------------------------------

pub const Mode = enum(u8) {
    /// Floating: border, rounded corners, shadow and resize margins.
    normal,
    /// Tiled against screen edges: border only.
    tiled,
    /// Title bar only.
    maximized,
    /// No frame at all.
    fullscreen,
};

pub const Part = enum(u2) { top, left, right, bottom };

pub const Box = struct {
    x: i32 = 0,
    y: i32 = 0,
    w: i32 = 0,
    h: i32 = 0,

    pub fn empty(b: Box) bool {
        return b.w <= 0 or b.h <= 0;
    }
};

pub const Insets = struct {
    left: i32 = 0,
    top: i32 = 0,
    right: i32 = 0,
    bottom: i32 = 0,

    pub fn eql(a: Insets, b: Insets) bool {
        return a.left == b.left and a.top == b.top and a.right == b.right and a.bottom == b.bottom;
    }
};

pub const Hit = enum(u8) {
    none,
    caption,
    close,
    maximize,
    minimize,
    top,
    bottom,
    left,
    right,
    top_left,
    top_right,
    bottom_left,
    bottom_right,

    pub fn edge(h: Hit) ?types.ResizeEdge {
        return switch (h) {
            .top => .top,
            .bottom => .bottom,
            .left => .left,
            .right => .right,
            .top_left => .top_left,
            .top_right => .top_right,
            .bottom_left => .bottom_left,
            .bottom_right => .bottom_right,
            else => null,
        };
    }

    pub fn isButton(h: Hit) bool {
        return h == .close or h == .maximize or h == .minimize;
    }

    pub fn cursor(h: Hit) types.Cursor {
        return switch (h) {
            .top => .n_resize,
            .bottom => .s_resize,
            .left => .w_resize,
            .right => .e_resize,
            .top_left => .nw_resize,
            .top_right => .ne_resize,
            .bottom_left => .sw_resize,
            .bottom_right => .se_resize,
            else => .default,
        };
    }
};

/// Where everything goes for a content size and window state.
pub const Layout = struct {
    width: i32,
    height: i32,
    mode: Mode = .normal,
    resizable: bool = true,

    pub fn borderWidth(l: Layout) i32 {
        return if (l.mode == .normal or l.mode == .tiled) border else 0;
    }

    pub fn marginWidth(l: Layout) i32 {
        return if (l.mode == .normal) margin else 0;
    }

    pub fn titleHeight(l: Layout) i32 {
        return if (l.mode == .fullscreen) 0 else title_height;
    }

    pub fn cornerRadius(l: Layout) f32 {
        return if (l.mode == .normal) radius else 0;
    }

    /// The visible frame around the content: window geometry minus content.
    pub fn insets(l: Layout) Insets {
        const b = l.borderWidth();
        return .{ .left = b, .top = b + l.titleHeight(), .right = b, .bottom = b };
    }

    /// The window geometry, in content coordinates.
    pub fn geometry(l: Layout) Box {
        const i = l.insets();
        return .{ .x = -i.left, .y = -i.top, .w = l.width + i.left + i.right, .h = l.height + i.top + i.bottom };
    }

    pub fn part(l: Layout, p: Part) Box {
        if (l.mode == .fullscreen) return .{};
        const e = l.borderWidth() + l.marginWidth();
        const t = l.titleHeight();
        return switch (p) {
            .top => .{ .x = -e, .y = -t - e, .w = l.width + 2 * e, .h = t + e },
            .left => .{ .x = -e, .y = 0, .w = e, .h = l.height },
            .right => .{ .x = l.width, .y = 0, .w = e, .h = l.height },
            .bottom => .{ .x = -e, .y = l.height, .w = l.width + 2 * e, .h = e },
        };
    }

    /// Buttons from the trailing edge inwards.
    pub fn buttons(l: Layout) []const Hit {
        if (l.mode == .fullscreen) return &.{};
        return if (l.resizable) &.{ .close, .maximize, .minimize } else &.{ .close, .minimize };
    }

    pub fn buttonCenter(l: Layout, i: usize) f32 {
        const step: f32 = button_size + button_gap;
        return @as(f32, @floatFromInt(l.width)) - button_inset - button_size / 2.0 - step * @as(f32, @floatFromInt(i));
    }

    /// Left edge of the leftmost button's target.
    pub fn buttonsLeft(l: Layout) f32 {
        const n = l.buttons().len;
        if (n == 0) return @floatFromInt(l.width);
        return l.buttonCenter(n - 1) - (button_size + button_gap) / 2.0;
    }

    pub fn hit(l: Layout, x: f32, y: f32) Hit {
        if (l.mode == .fullscreen) return .none;
        const w: f32 = @floatFromInt(l.width);
        const h: f32 = @floatFromInt(l.height);
        const t: f32 = @floatFromInt(l.titleHeight());
        if (y >= -t and y < 0 and x >= 0 and x < w) {
            const step: f32 = button_size + button_gap;
            for (l.buttons(), 0..) |b, i| {
                const c = l.buttonCenter(i);
                const hi = if (i == 0) w else c + step / 2;
                if (x >= c - step / 2 and x < hi) return b;
            }
            return .caption;
        }
        if (!l.resizable or l.mode == .maximized) return .none;
        var left = x < 0;
        var right = x >= w;
        var top = y < -t;
        var bottom = y >= h;
        if (top or bottom) {
            if (x < corner) left = true else if (x >= w - corner) right = true;
        }
        if (left or right) {
            if (y < -t + corner) top = true else if (y >= h - corner) bottom = true;
        }
        if (top) return if (left) .top_left else if (right) .top_right else .top;
        if (bottom) return if (left) .bottom_left else if (right) .bottom_right else .bottom;
        if (left) return .left;
        if (right) return .right;
        return .none;
    }
};

// ---- colours -----------------------------------------------------------------

/// Premultiplied colour, channels 0..255.
pub const Color = struct {
    r: f32,
    g: f32,
    b: f32,
    a: f32,

    pub fn rgba(hex: u32, f: f32) Color {
        return .{
            .r = @as(f32, @floatFromInt(hex >> 16 & 0xff)) * f,
            .g = @as(f32, @floatFromInt(hex >> 8 & 0xff)) * f,
            .b = @as(f32, @floatFromInt(hex & 0xff)) * f,
            .a = 255 * f,
        };
    }

    fn withAlpha(c: Color, k: f32) Color {
        return .{ .r = c.r * k, .g = c.g * k, .b = c.b * k, .a = c.a * k };
    }
};

pub const Palette = struct {
    bar: Color,
    text: Color,
    border: Color,
    /// Peak shadow alpha next to the border, 0..1.
    shadow: f32,
    /// Button disc alpha (of the text colour) at rest, hovered and pressed.
    button: [3]f32,
};

/// Adwaita-like header-bar colours.
pub fn palette(dark: bool, focused: bool) Palette {
    if (dark) return .{
        .bar = .rgba(if (focused) 0x303030 else 0x242424, 1),
        .text = if (focused) .rgba(0xffffff, 0.92) else .rgba(0x919191, 1),
        .border = .rgba(0x000000, 0.6),
        .shadow = if (focused) 0.32 else 0.18,
        .button = .{ 0.1, 0.17, 0.3 },
    };
    return .{
        .bar = .rgba(if (focused) 0xebebeb else 0xfafafa, 1),
        .text = if (focused) .rgba(0x2e2e2e, 1) else .rgba(0x8f8f8f, 1),
        .border = .rgba(0x000000, 0.22),
        .shadow = if (focused) 0.2 else 0.1,
        .button = .{ 0.08, 0.15, 0.28 },
    };
}

// ---- rasterizer --------------------------------------------------------------
//
// Shapes are signed distance functions in device pixels; coverage is
// clamp(0.5 - distance), which anti-aliases every edge by one pixel. Eight
// pixels of a row go through each step at once.

const lanes = 8;
const V = @Vector(lanes, f32);
const U = @Vector(lanes, u32);
const iota: V = std.simd.iota(f32, lanes);

fn sp(v: f32) V {
    return @splat(v);
}

fn clamp01(v: V) V {
    return @min(@max(v, sp(0)), sp(1));
}

/// Pixel buffer in ARGB8888, premultiplied, rows packed.
pub const Canvas = struct {
    px: []u32,
    width: u32,
    height: u32,

    const Span = struct { x0: u32, x1: u32, y0: u32, y1: u32 };

    /// Pixels a device-space box touches, or null when it misses the canvas.
    fn span(c: Canvas, x0: f32, y0: f32, x1: f32, y1: f32) ?Span {
        const w: f32 = @floatFromInt(c.width);
        const h: f32 = @floatFromInt(c.height);
        const a = @max(0, @floor(x0));
        const b = @min(w, @ceil(x1));
        const top = @max(0, @floor(y0));
        const bot = @min(h, @ceil(y1));
        if (a >= b or top >= bot) return null;
        return .{ .x0 = @intFromFloat(a), .x1 = @intFromFloat(b), .y0 = @intFromFloat(top), .y1 = @intFromFloat(bot) };
    }

    /// Composite `color` over the box with coverage clamp(0.5 - d), where
    /// `shape.dist(px, py)` gives the distance for eight pixel centres.
    fn shade(c: Canvas, s: Span, color: Color, shape: anytype) void {
        var y = s.y0;
        while (y < s.y1) : (y += 1) {
            const py = @as(f32, @floatFromInt(y)) + 0.5;
            const row = c.px[y * c.width ..][0..c.width];
            var x = s.x0;
            while (x < s.x1) : (x += lanes) {
                const n = @min(lanes, s.x1 - x);
                const px = sp(@as(f32, @floatFromInt(x)) + 0.5) + iota;
                const cov = clamp01(sp(0.5) - shape.dist(px, py));
                if (!@reduce(.Or, cov > sp(0))) continue;
                blend(row[x..][0..n], cov, color);
            }
        }
    }
};

fn channel(p: U, comptime shift: u5) V {
    return @floatFromInt((p >> @splat(shift)) & @as(U, @splat(0xff)));
}

fn pack(a: V, r: V, g: V, b: V) U {
    const lim = sp(255);
    const ai: U = @intFromFloat(@min(a + sp(0.5), lim));
    const ri: U = @intFromFloat(@min(r + sp(0.5), lim));
    const gi: U = @intFromFloat(@min(g + sp(0.5), lim));
    const bi: U = @intFromFloat(@min(b + sp(0.5), lim));
    return ai << @splat(24) | ri << @splat(16) | gi << @splat(8) | bi;
}

fn store(dst: []u32, v: U) void {
    const arr: [lanes]u32 = v;
    @memcpy(dst, arr[0..dst.len]);
}

/// Source-over of a premultiplied colour scaled by `cov` onto up to eight pixels.
fn blend(dst: []u32, cov: V, col: Color) void {
    var buf: [lanes]u32 = @splat(0);
    @memcpy(buf[0..dst.len], dst);
    const p: U = buf;
    const k = sp(1) - cov * sp(col.a / 255.0);
    store(dst, pack(
        channel(p, 24) * k + cov * sp(col.a),
        channel(p, 16) * k + cov * sp(col.r),
        channel(p, 8) * k + cov * sp(col.g),
        channel(p, 0) * k + cov * sp(col.b),
    ));
}

/// A rectangle with rounded top and bottom corners, by centre and half size.
const RRect = struct {
    cx: f32,
    cy: f32,
    hw: f32,
    hh: f32,
    top: f32,
    bottom: f32,

    fn dist(r: RRect, px: V, py: f32) V {
        const rad = @min(if (py < r.cy) r.top else r.bottom, @min(r.hw, r.hh));
        const qx = @abs(px - sp(r.cx)) - sp(r.hw - rad);
        const qy = @abs(py - r.cy) - (r.hh - rad);
        const mx = @max(qx, sp(0));
        const my = @max(qy, 0);
        return @sqrt(mx * mx + sp(my * my)) + @min(@max(qx, sp(qy)), sp(0)) - sp(rad);
    }

    /// True when the row at `py` crosses only the straight vertical sides,
    /// at least half a pixel clear of corners and horizontal edges. The
    /// distance there no longer depends on `py` wherever coverage is below
    /// 1, so all such rows paint alike.
    fn straightRow(r: RRect, py: f32) bool {
        const rad = @min(if (py < r.cy) r.top else r.bottom, @min(r.hw, r.hh));
        const qy = @abs(py - r.cy) - (r.hh - rad);
        return qy <= 0 and qy - rad <= -0.5;
    }
};

fn segDist(px: V, py: f32, s: [4]f32) V {
    const bx = s[2] - s[0];
    const by = s[3] - s[1];
    const len2 = bx * bx + by * by;
    const ax = px - sp(s[0]);
    const ay = py - s[1];
    const h = if (len2 > 1e-9) clamp01((ax * sp(bx) + sp(ay * by)) / sp(len2)) else sp(0);
    const dx = ax - sp(bx) * h;
    const dy = sp(ay) - sp(by) * h;
    return @sqrt(dx * dx + dy * dy);
}

const Circle = struct {
    cx: f32,
    cy: f32,
    r: f32,

    fn dist(c: Circle, px: V, py: f32) V {
        const dx = px - sp(c.cx);
        const dy = py - c.cy;
        return @sqrt(dx * dx + sp(dy * dy)) - sp(c.r);
    }
};

/// Strokes of width 2 * hw along segments and rounded-rectangle outlines;
/// overlaps take the nearest, so joints never double up.
const Strokes = struct {
    segs: []const [4]f32,
    rects: []const RRect = &.{},
    hw: f32,

    fn dist(s: Strokes, px: V, py: f32) V {
        var d = sp(std.math.floatMax(f32));
        for (s.segs) |seg| d = @min(d, segDist(px, py, seg));
        for (s.rects) |r| d = @min(d, @abs(r.dist(px, py)));
        return d - sp(s.hw);
    }

    fn bounds(s: Strokes) [4]f32 {
        var b: [4]f32 = .{ std.math.floatMax(f32), std.math.floatMax(f32), -std.math.floatMax(f32), -std.math.floatMax(f32) };
        for (s.segs) |seg| b = .{ @min(b[0], seg[0], seg[2]), @min(b[1], seg[1], seg[3]), @max(b[2], seg[0], seg[2]), @max(b[3], seg[1], seg[3]) };
        for (s.rects) |r| b = .{ @min(b[0], r.cx - r.hw), @min(b[1], r.cy - r.hh), @max(b[2], r.cx + r.hw), @max(b[3], r.cy + r.hh) };
        const pad = s.hw + 1;
        return .{ b[0] - pad, b[1] - pad, b[2] + pad, b[3] + pad };
    }

    fn draw(s: Strokes, c: Canvas, color: Color) void {
        const b = s.bounds();
        if (c.span(b[0], b[1], b[2], b[3])) |area| c.shade(area, color, s);
    }
};

/// Logical content coordinates to a part buffer's device pixels.
const Map = struct {
    ox: f32,
    oy: f32,
    sx: f32,
    sy: f32,

    fn x(m: Map, v: f32) f32 {
        return (v - m.ox) * m.sx;
    }

    fn y(m: Map, v: f32) f32 {
        return (v - m.oy) * m.sy;
    }

    fn s(m: Map) f32 {
        return (m.sx + m.sy) / 2;
    }

    fn rrect(m: Map, x0: f32, y0: f32, w: f32, h: f32, top: f32) RRect {
        return .{ .cx = m.x(x0 + w / 2), .cy = m.y(y0 + h / 2), .hw = w / 2 * m.sx, .hh = h / 2 * m.sy, .top = top * m.s(), .bottom = 0 };
    }

    /// Half a pixel when a stroke this wide covers an odd number of
    /// pixels, so horizontal and vertical strokes land on whole pixels.
    fn snap(m: Map, stroke: f32) f32 {
        return if (@mod(@round(stroke * m.s()), 2) == 1) 0.5 else 0;
    }
};

/// Everything the frame's look depends on.
pub const Look = struct {
    layout: Layout,
    scale: f32 = 1,
    dark: bool = false,
    focused: bool = true,
    hover: Hit = .none,
    pressed: Hit = .none,
    title: []const u8 = "",
};

/// Paint the part of the frame that covers `box` (content coordinates) into
/// a canvas of the box's size at the canvas's resolution.
pub fn paint(c: Canvas, look: Look, box: Box) void {
    const l = look.layout;
    const m: Map = .{
        .ox = @floatFromInt(box.x),
        .oy = @floatFromInt(box.y),
        .sx = @as(f32, @floatFromInt(c.width)) / @as(f32, @floatFromInt(box.w)),
        .sy = @as(f32, @floatFromInt(c.height)) / @as(f32, @floatFromInt(box.h)),
    };
    const pal = palette(look.dark, look.focused);
    const w: f32 = @floatFromInt(l.width);
    const h: f32 = @floatFromInt(l.height);
    const b: f32 = @floatFromInt(l.borderWidth());
    const t: f32 = @floatFromInt(l.titleHeight());
    const r = l.cornerRadius();
    paintBackground(c, m.rrect(-b, -t - b, w + 2 * b, h + t + 2 * b, r), m.rrect(0, -t, w, h + t, @max(0, r - b)), @as(f32, @floatFromInt(l.marginWidth())) * m.s(), pal);
    paintButtons(c, m, look, pal);
    paintTitle(c, m, look, pal);
}

/// Every pixel of the canvas: title bar inside, border band, shadow outside.
/// Rows that cross only straight sides are computed once and copied.
fn paintBackground(c: Canvas, outer: RRect, inner: RRect, reach: f32, pal: Palette) void {
    const shadow = sp(pal.shadow * 255);
    var straight: ?[]const u32 = null;
    var y: u32 = 0;
    while (y < c.height) : (y += 1) {
        const py = @as(f32, @floatFromInt(y)) + 0.5;
        const row = c.px[y * c.width ..][0..c.width];
        const plain = outer.straightRow(py) and inner.straightRow(py);
        if (plain) if (straight) |src| {
            @memcpy(row, src);
            continue;
        };
        if (plain) straight = row;
        var x: u32 = 0;
        while (x < c.width) : (x += lanes) {
            const n = @min(lanes, c.width - x);
            const px = sp(@as(f32, @floatFromInt(x)) + 0.5) + iota;
            const d = outer.dist(px, py);
            const co = clamp01(sp(0.5) - d);
            const ci = clamp01(sp(0.5) - inner.dist(px, py));
            const band = co - ci;
            var a = sp(pal.bar.a) * ci + sp(pal.border.a) * band;
            if (reach > 0) {
                const f = sp(1) - clamp01(d / sp(reach));
                a += shadow * f * f * (sp(1) - co);
            }
            store(row[x..][0..n], pack(
                a,
                sp(pal.bar.r) * ci + sp(pal.border.r) * band,
                sp(pal.bar.g) * ci + sp(pal.border.g) * band,
                sp(pal.bar.b) * ci + sp(pal.border.b) * band,
            ));
        }
    }
}

const restore_icon: icons.Icon = .{ .primitives = &.{
    .{ .round_rect = .{ .rect = geometry.Rect.init(1.5, 4, 7.5, 7.5), .radius = 1.4 } },
    .{ .line = .{ .from = .{ .x = 4, .y = 1.5 }, .to = .{ .x = 11.5, .y = 1.5 } } },
    .{ .line = .{ .from = .{ .x = 11.5, .y = 1.5 }, .to = .{ .x = 11.5, .y = 9 } } },
} };

fn paintButtons(c: Canvas, m: Map, look: Look, pal: Palette) void {
    const l = look.layout;
    const cy = -@as(f32, @floatFromInt(l.titleHeight())) / 2;
    const snap = m.snap(icon_stroke);
    for (l.buttons(), 0..) |kind, i| {
        const cx = l.buttonCenter(i);
        const state: usize = if (look.pressed == kind) 2 else if (look.hover == kind) 1 else 0;
        const disc: Circle = .{ .cx = m.x(cx), .cy = m.y(cy), .r = button_size / 2.0 * m.s() };
        if (c.span(disc.cx - disc.r - 1, disc.cy - disc.r - 1, disc.cx + disc.r + 1, disc.cy + disc.r + 1)) |area| {
            c.shade(area, pal.text.withAlpha(pal.button[state]), disc);
        }
        const icon = switch (kind) {
            .close => icons.close,
            .maximize => if (l.mode == .maximized) restore_icon else icons.maximize,
            else => icons.minimize,
        };
        var segs: [8][4]f32 = undefined;
        var rects: [4]RRect = undefined;
        var ns: usize = 0;
        var nr: usize = 0;
        const k = icon_size / icon.extent;
        const ox = m.x(cx - icon_size / 2.0) + snap;
        const oy = m.y(cy - icon_size / 2.0) + snap;
        for (icon.primitives) |p| switch (p) {
            .line => |ln| if (ns < segs.len) {
                segs[ns] = .{ ox + ln.from.x * k * m.sx, oy + ln.from.y * k * m.sy, ox + ln.to.x * k * m.sx, oy + ln.to.y * k * m.sy };
                ns += 1;
            },
            .round_rect => |rr| if (nr < rects.len) {
                const rw = rr.rect.size.width * k * m.sx;
                const rh = rr.rect.size.height * k * m.sy;
                rects[nr] = .{ .cx = ox + rr.rect.origin.x * k * m.sx + rw / 2, .cy = oy + rr.rect.origin.y * k * m.sy + rh / 2, .hw = rw / 2, .hh = rh / 2, .top = rr.radius * k * m.s(), .bottom = rr.radius * k * m.s() };
                nr += 1;
            },
        };
        const strokes: Strokes = .{ .segs = segs[0..ns], .rects = rects[0..nr], .hw = icon_stroke / 2.0 * m.s() };
        strokes.draw(c, pal.text);
    }
}

/// The title, centred over the whole bar when it fits clear of the
/// buttons, else left-aligned and cut with an ellipsis.
fn paintTitle(c: Canvas, m: Map, look: Look, pal: Palette) void {
    const l = look.layout;
    if (look.title.len == 0 or l.mode == .fullscreen) return;
    const lo: f32 = title_pad;
    const hi = l.buttonsLeft() - title_pad;
    if (hi - lo < 2 * title_unit * font.cap_height) return;
    const full = font.measure(look.title) * title_unit;
    var text = look.title;
    var ellipsis = false;
    var x: f32 = lo;
    if (full <= hi - lo) {
        x = std.math.clamp((@as(f32, @floatFromInt(l.width)) - full) / 2, lo, hi - full);
    } else {
        const room = hi - lo - (font.ellipsis.advance + font.tracking) * title_unit;
        var used: f32 = 0;
        var it: font.Iterator = .{ .bytes = text };
        var end: usize = 0;
        while (it.next()) |cp| {
            used += (font.lookup(cp).advance + font.tracking) * title_unit;
            if (used > room) break;
            end = it.i;
        }
        text = std.mem.trimEnd(u8, text[0..end], " ");
        ellipsis = true;
    }
    const baseline = -@as(f32, @floatFromInt(l.titleHeight())) / 2 + font.cap_height * title_unit / 2;
    const snap = m.snap(title_stroke);
    const by = @round(m.y(baseline)) + snap;
    const hw = title_stroke / 2.0 * m.s();
    var it: font.Iterator = .{ .bytes = text };
    while (it.next()) |cp| {
        x = drawGlyph(c, m, font.lookup(cp), x, by, snap, hw, pal.text);
    }
    if (ellipsis) _ = drawGlyph(c, m, &font.ellipsis, x, by, snap, hw, pal.text);
}

fn drawGlyph(c: Canvas, m: Map, gl: *const font.Glyph, x: f32, baseline_px: f32, snap: f32, hw: f32, color: Color) f32 {
    var segs: [64][4]f32 = undefined;
    const n = @min(segs.len, gl.segs.len);
    const ox = @round(m.x(x)) + snap;
    const u = title_unit * m.s();
    for (gl.segs[0..n], segs[0..n]) |s, *d| d.* = .{ ox + s[0] * u, baseline_px - s[1] * u, ox + s[2] * u, baseline_px - s[3] * u };
    if (n > 0) (Strokes{ .segs = segs[0..n], .hw = hw }).draw(c, color);
    return x + (gl.advance + font.tracking) * title_unit;
}

// ---- subsurfaces ---------------------------------------------------------------

const argb8888 = 0;

/// One shm buffer and the memory behind it. The pool is kept so a buffer of
/// another size that still fits needs no new mapping.
const Slot = struct {
    part: *PartState = undefined,
    mem: []align(std.heap.page_size_min) u8 = &.{},
    pool: ?*wl.wl_shm_pool.Object = null,
    buffer: ?*wl.wl_buffer.Object = null,
    w: u32 = 0,
    h: u32 = 0,
    /// Attached and not yet released by the compositor.
    busy: bool = false,

    fn ensure(self: *Slot, shm: *wl.wl_shm.Object, w: u32, h: u32) !void {
        if (self.buffer != null and self.w == w and self.h == h) return;
        const bytes = @as(usize, w) * h * 4;
        if (bytes > self.mem.len) {
            self.unmap();
            // Room to grow, so an interactive resize rarely maps again.
            const cap = std.mem.alignForward(usize, bytes + bytes / 4, std.heap.page_size_min);
            const fd = memfd_create("zer0-frame", 1);
            if (fd < 0) return error.ShmFailed;
            defer sys.closeFd(fd);
            if (std.c.ftruncate(fd, @intCast(cap)) != 0) return error.ShmFailed;
            const ptr = std.c.mmap(null, cap, .{ .READ = true, .WRITE = true }, .{ .TYPE = .SHARED }, fd, 0);
            if (ptr == std.c.MAP_FAILED) return error.ShmFailed;
            self.mem = @as([*]align(std.heap.page_size_min) u8, @ptrCast(@alignCast(ptr)))[0..cap];
            self.pool = wl.create(shm, .create_pool, .{ fd, cap }) orelse return error.ShmFailed;
        }
        if (self.buffer) |b| wl.destroy(b, .destroy);
        self.buffer = wl.create(self.pool.?, .create_buffer, .{ 0, w, h, w * 4, argb8888 }) orelse return error.ShmFailed;
        wl.listen(self.buffer.?, self, onRelease);
        self.w = w;
        self.h = h;
    }

    fn pixels(self: *Slot) []u32 {
        return std.mem.bytesAsSlice(u32, self.mem[0 .. @as(usize, self.w) * self.h * 4]);
    }

    fn unmap(self: *Slot) void {
        if (self.buffer) |b| wl.destroy(b, .destroy);
        if (self.pool) |p| wl.destroy(p, .destroy);
        if (self.mem.len > 0) _ = std.c.munmap(self.mem.ptr, self.mem.len);
        self.* = .{ .part = self.part };
    }

    fn onRelease(self: *Slot, _: *wl.wl_buffer.Object, _: wl.wl_buffer.Ev, _: [*]wl.Arg) void {
        self.busy = false;
        const part = self.part;
        if (part.waiting and part.frame.sync(part)) wl.call(part.frame.parent, .commit, .{});
    }
};

const PartState = struct {
    frame: *Frame,
    id: Part,
    surface: *wl.wl_surface.Object,
    sub: *wl_subsurface.Object,
    viewport: ?*wl.wp_viewport.Object = null,
    slots: [2]Slot = .{ .{}, .{} },
    box: Box = .{},
    placed: bool = false,
    shown: bool = false,
    key: u64 = 0,
    /// A render is due but both buffers are still with the compositor.
    waiting: bool = false,
};

pub const Frame = struct {
    gpa: std.mem.Allocator,
    shm: *wl.wl_shm.Object,
    parent: *wl.wl_surface.Object,
    parts: [4]PartState = undefined,
    n_parts: usize = 0,
    look: Look = .{ .layout = .{ .width = 1, .height = 1 } },
    title: [256]u8 = undefined,

    pub const Globals = struct {
        compositor: *wl.wl_compositor.Object,
        subcompositor: *wl_subcompositor.Object,
        shm: *wl.wl_shm.Object,
        viewporter: ?*wl.wp_viewporter.Object,
    };

    pub fn create(gpa: std.mem.Allocator, g: Globals, parent: *wl.wl_surface.Object) !*Frame {
        const self = try gpa.create(Frame);
        self.* = .{ .gpa = gpa, .shm = g.shm, .parent = parent };
        errdefer self.destroy();
        for (std.enums.values(Part)) |id| {
            const surface = wl.create(g.compositor, .create_surface, .{}) orelse return error.BackendFailed;
            const sub = wl.create(g.subcompositor, .get_subsurface, .{ surface, parent }) orelse {
                wl.destroy(surface, .destroy);
                return error.BackendFailed;
            };
            const p = &self.parts[self.n_parts];
            p.* = .{ .frame = self, .id = id, .surface = surface, .sub = sub };
            for (&p.slots) |*s| s.part = p;
            if (g.viewporter) |vp| p.viewport = wl.create(vp, .get_viewport, .{surface});
            self.n_parts += 1;
        }
        return self;
    }

    pub fn destroy(self: *Frame) void {
        for (self.parts[0..self.n_parts]) |*p| {
            wl.destroy(p.sub, .destroy);
            if (p.viewport) |v| wl.destroy(v, .destroy);
            wl.destroy(p.surface, .destroy);
            for (&p.slots) |*s| s.unmap();
        }
        self.gpa.destroy(self);
    }

    /// The part a surface belongs to, if it is one of ours.
    pub fn partOf(self: *const Frame, surface: *wl.Proxy) ?Part {
        for (self.parts[0..self.n_parts]) |*p| if (wl.proxy(p.surface) == surface) return p.id;
        return null;
    }

    pub fn origin(self: *const Frame, part: Part) types.LogicalPoint {
        const b = self.look.layout.part(part);
        return .{ .x = @floatFromInt(b.x), .y = @floatFromInt(b.y) };
    }

    /// Bring every part up to date with `look`, re-rendering only parts
    /// whose pixels change. Returns true when anything was sent that waits
    /// for the parent surface's next commit.
    pub fn update(self: *Frame, look: Look) bool {
        const n = @min(look.title.len, self.title.len);
        @memcpy(self.title[0..n], look.title[0..n]);
        self.look = look;
        self.look.title = self.title[0..n];
        var changed = false;
        for (self.parts[0..self.n_parts]) |*p| changed = self.sync(p) or changed;
        return changed;
    }

    fn sync(self: *Frame, p: *PartState) bool {
        const box = self.look.layout.part(p.id);
        if (box.empty()) {
            if (!p.shown) return false;
            wl.call(p.surface, .attach, .{ null, 0, 0 });
            wl.call(p.surface, .commit, .{});
            p.shown = false;
            return true;
        }
        var changed = false;
        if (!p.placed or box.x != p.box.x or box.y != p.box.y) {
            wl.call(p.sub, .set_position, .{ box.x, box.y });
            p.placed = true;
            changed = true;
        }
        p.box = box;
        const s = @max(self.look.scale, 0.1);
        const int_scale: u32 = @intFromFloat(@max(1, @ceil(s)));
        const bw: u32 = if (p.viewport != null) @intFromFloat(@max(1, @round(@as(f32, @floatFromInt(box.w)) * s))) else @as(u32, @intCast(box.w)) * int_scale;
        const bh: u32 = if (p.viewport != null) @intFromFloat(@max(1, @round(@as(f32, @floatFromInt(box.h)) * s))) else @as(u32, @intCast(box.h)) * int_scale;
        const key = self.keyFor(p.id, box, bw, bh);
        if (p.shown and key == p.key) return changed;
        const slot = for (&p.slots) |*sl| {
            if (!sl.busy) break sl;
        } else {
            p.waiting = true;
            return changed;
        };
        slot.ensure(self.shm, bw, bh) catch return changed;
        paint(.{ .px = slot.pixels(), .width = bw, .height = bh }, self.look, box);
        wl.call(p.surface, .attach, .{ slot.buffer, 0, 0 });
        if (wl.version(p.surface) >= 4) {
            wl.call(p.surface, .damage_buffer, .{ 0, 0, bw, bh });
        } else wl.call(p.surface, .damage, .{ 0, 0, box.w, box.h });
        if (p.viewport) |v| {
            wl.call(v, .set_destination, .{ box.w, box.h });
        } else wl.call(p.surface, .set_buffer_scale, .{int_scale});
        wl.call(p.surface, .commit, .{});
        slot.busy = true;
        p.key = key;
        p.shown = true;
        p.waiting = false;
        return true;
    }

    /// Hash of what a part's pixels depend on; the side parts ignore the
    /// title bar's state.
    fn keyFor(self: *const Frame, id: Part, box: Box, bw: u32, bh: u32) u64 {
        const lk = self.look;
        const top = id == .top;
        const fixed = .{
            box.w,                                   box.h,                                 bw,                                      bh,
            @backingInt(lk.layout.mode),             lk.dark,                               lk.focused,                              if (top) lk.layout.width else 0,
            if (top) lk.layout.resizable else false, if (top) @backingInt(lk.hover) else 0, if (top) @backingInt(lk.pressed) else 0,
        };
        var h: std.hash.Wyhash = .init(0);
        std.hash.autoHash(&h, fixed);
        if (top) h.update(lk.title);
        return h.final();
    }
};

// ---- tests ---------------------------------------------------------------------

test "layout: insets and parts follow the mode" {
    const t = std.testing;
    var l: Layout = .{ .width = 400, .height = 300 };
    try t.expectEqual(Insets{ .left = 1, .top = 37, .right = 1, .bottom = 1 }, l.insets());
    try t.expectEqual(Box{ .x = -1, .y = -37, .w = 402, .h = 338 }, l.geometry());
    try t.expectEqual(Box{ .x = -9, .y = -45, .w = 418, .h = 45 }, l.part(.top));
    try t.expectEqual(Box{ .x = -9, .y = 0, .w = 9, .h = 300 }, l.part(.left));
    try t.expectEqual(Box{ .x = 400, .y = 0, .w = 9, .h = 300 }, l.part(.right));
    try t.expectEqual(Box{ .x = -9, .y = 300, .w = 418, .h = 9 }, l.part(.bottom));
    l.mode = .tiled;
    try t.expectEqual(Box{ .x = -1, .y = -37, .w = 402, .h = 37 }, l.part(.top));
    try t.expectEqual(@as(f32, 0), l.cornerRadius());
    l.mode = .maximized;
    try t.expectEqual(Insets{ .top = 36 }, l.insets());
    try t.expectEqual(Box{ .x = 0, .y = -36, .w = 400, .h = 36 }, l.part(.top));
    try t.expect(l.part(.left).empty() and l.part(.right).empty() and l.part(.bottom).empty());
    l.mode = .fullscreen;
    try t.expectEqual(Insets{}, l.insets());
    try t.expectEqual(Box{ .x = 0, .y = 0, .w = 400, .h = 300 }, l.geometry());
    for (std.enums.values(Part)) |p| try t.expect(l.part(p).empty());
}

test "hit testing: buttons, caption, all edges and enlarged corners" {
    const t = std.testing;
    const l: Layout = .{ .width = 400, .height = 300 };
    // Buttons from the right: close, maximize, minimize, each 32 points wide.
    try t.expectEqual(Hit.close, l.hit(399, -18));
    try t.expectEqual(Hit.close, l.hit(381, -35));
    try t.expectEqual(Hit.close, l.hit(365, -1));
    try t.expectEqual(Hit.maximize, l.hit(349, -18));
    try t.expectEqual(Hit.minimize, l.hit(317, -18));
    try t.expectEqual(Hit.caption, l.hit(300, -18));
    try t.expectEqual(Hit.caption, l.hit(0, -36));
    try t.expectEqual(Hit.none, l.hit(200, 150));
    // Straight edges, in the border and the margin.
    try t.expectEqual(Hit.top, l.hit(200, -37));
    try t.expectEqual(Hit.top, l.hit(200, -44.5));
    try t.expectEqual(Hit.bottom, l.hit(200, 300));
    try t.expectEqual(Hit.bottom, l.hit(200, 308));
    try t.expectEqual(Hit.left, l.hit(-1, 150));
    try t.expectEqual(Hit.left, l.hit(-9, 150));
    try t.expectEqual(Hit.right, l.hit(400, 150));
    try t.expectEqual(Hit.right, l.hit(408.9, 150));
    // Corners, including the stretch along each edge.
    try t.expectEqual(Hit.top_left, l.hit(-5, -40));
    try t.expectEqual(Hit.top_left, l.hit(19, -40));
    try t.expectEqual(Hit.top, l.hit(20, -40));
    try t.expectEqual(Hit.top_left, l.hit(-5, -17));
    try t.expectEqual(Hit.left, l.hit(-5, -16));
    try t.expectEqual(Hit.top_right, l.hit(405, -40));
    try t.expectEqual(Hit.top_right, l.hit(381, -37));
    try t.expectEqual(Hit.bottom_left, l.hit(-5, 305));
    try t.expectEqual(Hit.bottom_left, l.hit(-5, 281));
    try t.expectEqual(Hit.bottom_left, l.hit(10, 305));
    try t.expectEqual(Hit.bottom_right, l.hit(405, 305));
    try t.expectEqual(Hit.bottom_right, l.hit(390, 300));
    try t.expectEqual(Hit.bottom_right, l.hit(400, 290));
    // Edge cursors and resize edges.
    try t.expectEqual(types.ResizeEdge.top_left, Hit.top_left.edge().?);
    try t.expectEqual(types.Cursor.se_resize, Hit.bottom_right.cursor());
    try t.expect(Hit.caption.edge() == null);
    // Fixed-size and maximized windows do not resize; maximized has no maximize glyph change in hits.
    const fixed: Layout = .{ .width = 400, .height = 300, .resizable = false };
    try t.expectEqual(Hit.none, fixed.hit(-5, 150));
    try t.expectEqual(Hit.minimize, fixed.hit(349, -18));
    const maxed: Layout = .{ .width = 400, .height = 300, .mode = .maximized };
    try t.expectEqual(Hit.maximize, maxed.hit(349, -18));
    try t.expectEqual(Hit.none, maxed.hit(200, -37));
    const full: Layout = .{ .width = 400, .height = 300, .mode = .fullscreen };
    try t.expectEqual(Hit.none, full.hit(200, -18));
}

fn testCanvas(look: Look, part: Part, scale: f32) !struct { px: []u32, c: Canvas, box: Box } {
    const box = look.layout.part(part);
    const w: u32 = @intFromFloat(@round(@as(f32, @floatFromInt(box.w)) * scale));
    const h: u32 = @intFromFloat(@round(@as(f32, @floatFromInt(box.h)) * scale));
    const px = try std.testing.allocator.alloc(u32, w * h);
    const c: Canvas = .{ .px = px, .width = w, .height = h };
    paint(c, look, box);
    return .{ .px = px, .c = c, .box = box };
}

fn at(c: Canvas, x: u32, y: u32) u32 {
    return c.px[y * c.width + x];
}

fn alpha(p: u32) u32 {
    return p >> 24;
}

test "painting: bar, border, margin and glyph coverage at 1x and 2x" {
    const t = std.testing;
    for ([_]f32{ 1, 2 }) |s| {
        const look: Look = .{ .layout = .{ .width = 300, .height = 200 }, .scale = s, .title = "Hello" };
        const r = try testCanvas(look, .top, s);
        defer t.allocator.free(r.px);
        const c = r.c;
        const k: u32 = @intFromFloat(s);
        const bar = palette(false, true).bar;
        // Title bar middle (content x = 100, y = -10) is the opaque bar colour.
        const mid = at(c, (9 + 100) * k, (45 - 10) * k);
        try t.expectEqual(@as(u32, 0xff), alpha(mid));
        try t.expectEqual(@as(u32, @intFromFloat(bar.r)), mid >> 16 & 0xff);
        // The margin far from the window is fully transparent; near it, shadow.
        try t.expectEqual(@as(u32, 0), at(c, 0, 0));
        try t.expect(alpha(at(c, (9 + 100) * k, 7 * k)) > 0);
        // The border row above the bar is darker than the bar.
        const edge = at(c, (9 + 100) * k + k / 2, 8 * k + k / 2);
        try t.expect(alpha(edge) > 0 and (edge >> 16 & 0xff) < @as(u32, @intFromFloat(bar.r)));
        // The rounded corner leaves the very corner of the border box clear.
        try t.expect(alpha(at(c, 8 * k, 8 * k)) < 0x80);
        // Glyph coverage: the close button's cross darkens the disc centre.
        const close_x: u32 = @intFromFloat(@round((9 + look.layout.buttonCenter(0)) * s));
        const close_y: u32 = @intFromFloat(@round((45 - 18) * s));
        try t.expect((at(c, close_x, close_y) >> 16 & 0xff) < 0x80);
        // Title text: some pixels inside the title box are much darker than the bar.
        var dark_px: usize = 0;
        var yy: u32 = 25 * k;
        while (yy < 35 * k) : (yy += 1) {
            var xx: u32 = (9 + 120) * k;
            while (xx < (9 + 190) * k) : (xx += 1) {
                if ((at(c, xx, yy) >> 16 & 0xff) < 0x90) dark_px += 1;
            }
        }
        try t.expect(dark_px > 30 * k * k);
    }
}

test "painting: side parts are border plus transparent margin; dark theme" {
    const t = std.testing;
    const look: Look = .{ .layout = .{ .width = 300, .height = 200 }, .dark = true, .focused = false };
    const r = try testCanvas(look, .left, 1);
    defer t.allocator.free(r.px);
    try t.expectEqual(@as(u32, 9), r.c.width);
    try t.expectEqual(@as(u32, 0), alpha(at(r.c, 0, 100)));
    try t.expectEqual(@as(u32, 153), alpha(at(r.c, 8, 100)));
    const top = try testCanvas(look, .top, 1);
    defer t.allocator.free(top.px);
    try t.expectEqual(@as(u32, 0xff242424), at(top.c, 9 + 100, 45 - 10));
}

test "painting: maximized frame is a flat bar with a restore glyph" {
    const t = std.testing;
    const look: Look = .{ .layout = .{ .width = 300, .height = 200, .mode = .maximized }, .title = "x" };
    const r = try testCanvas(look, .top, 1);
    defer t.allocator.free(r.px);
    try t.expectEqual(@as(u32, 36), r.c.height);
    for ([_][2]u32{ .{ 0, 0 }, .{ 299, 0 }, .{ 0, 35 } }) |p| try t.expectEqual(@as(u32, 0xff), alpha(at(r.c, p[0], p[1])));
}

test "copied straight rows match rows computed on their own" {
    const t = std.testing;
    const pal = palette(false, true);
    for ([_]f32{ 1, 1.5, 2 }) |s| {
        const w: u32 = @intFromFloat(@round(318 * s));
        const h: u32 = @intFromFloat(@round(245 * s));
        const px = try t.allocator.alloc(u32, w * h);
        defer t.allocator.free(px);
        // A whole window's frame in one canvas: corners, straight rows above and below the middle.
        const m: Map = .{ .ox = -9, .oy = -45, .sx = s, .sy = s };
        const outer = m.rrect(-1, -37, 302, 238, radius);
        const inner = m.rrect(0, -36, 300, 236, radius - 1);
        paintBackground(.{ .px = px, .width = w, .height = h }, outer, inner, margin * s, pal);
        var one: [1024]u32 = undefined;
        for (0..h) |y| {
            const fy: f32 = @floatFromInt(y);
            var o = outer;
            var n = inner;
            o.cy -= fy;
            n.cy -= fy;
            paintBackground(.{ .px = one[0..w], .width = w, .height = 1 }, o, n, margin * s, pal);
            try t.expectEqualSlices(u32, one[0..w], px[y * w ..][0..w]);
        }
    }
}

test "painting stays inside tiny and fractional canvases" {
    for ([_]f32{ 1, 1.25, 1.5, 3 }) |s| for ([_]i32{ 1, 7, 90 }) |w| {
        for (std.enums.values(Part)) |p| {
            const look: Look = .{ .layout = .{ .width = w, .height = 3 }, .scale = s, .title = "A long window title that never fits — ünïcödé" };
            const r = try testCanvas(look, p, s);
            std.testing.allocator.free(r.px);
        }
    };
}

/// Write a part's pixels as a binary PPM over a checkerboard, for eyeballing
/// the frame: `ZER0_FRAME_PPM=/tmp/frame.ppm [ZER0_FRAME_SCALE=1.5] zig build test-lib`.
fn dumpPpm(c: Canvas, path: []const u8) !void {
    var buf: std.ArrayList(u8) = .empty;
    defer buf.deinit(std.testing.allocator);
    var hdr: [64]u8 = undefined;
    try buf.appendSlice(std.testing.allocator, try std.fmt.bufPrint(&hdr, "P6\n{d} {d}\n255\n", .{ c.width, c.height }));
    for (c.px, 0..) |p, i| {
        const x = i % c.width;
        const y = i / c.width;
        const bg: u32 = if ((x / 8 + y / 8) % 2 == 0) 0x9a else 0x6a;
        const k = 255 - (p >> 24);
        for ([_]u5{ 16, 8, 0 }) |sh| try buf.append(std.testing.allocator, @intCast((p >> sh & 0xff) + bg * k / 255));
    }
    const file = try std.Io.Dir.cwd().createFile(std.testing.io, path, .{});
    defer file.close(std.testing.io);
    try file.writeStreamingAll(std.testing.io, buf.items);
}

test "frame raster dump (opt-in)" {
    const path = std.c.getenv("ZER0_FRAME_PPM") orelse return;
    const scale = if (std.c.getenv("ZER0_FRAME_SCALE")) |v| try std.fmt.parseFloat(f32, std.mem.span(v)) else 2;
    const look: Look = .{ .layout = .{ .width = 420, .height = 40 }, .scale = scale, .title = "zer0 — Café Größe (fallback frame)", .hover = .maximize };
    const r = try testCanvas(look, .top, scale);
    defer std.testing.allocator.free(r.px);
    try dumpPpm(r.c, std.mem.span(path));
}

test {
    _ = font;
}
