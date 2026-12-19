//! Viewport-safe floating popup placement solver and submenu safe-triangle
//! grace helper matching spec/50-behavior.md.
const std = @import("std");
const core = @import("../core/root.zig");

pub const Side = enum(u8) {
    top,
    bottom,
    left,
    right,

    pub fn flip(self: Side) Side {
        return switch (self) {
            .top => .bottom,
            .bottom => .top,
            .left => .right,
            .right => .left,
        };
    }
};

pub const Alignment = enum(u8) { start, center, end };

pub const FloatingOptions = struct {
    side: Side = .bottom,
    alignment: Alignment = .start,
    gap: f32 = 4,
    viewport_margin: f32 = 8,
};

pub const FloatingResult = struct {
    rect: core.geometry.Rect,
    side: Side,
    flipped: bool = false,
    shifted: bool = false,
    max_height_constrained: bool = false,
};

fn placeRaw(anchor: core.geometry.Rect, popup: core.geometry.Size, side: Side, alignment: Alignment, gap: f32) core.geometry.Rect {
    const x: f32 = switch (side) {
        .left => anchor.origin.x - gap - popup.width,
        .right => anchor.right() + gap,
        .top, .bottom => switch (alignment) {
            .start => anchor.origin.x,
            .center => anchor.origin.x + (anchor.size.width - popup.width) * 0.5,
            .end => anchor.right() - popup.width,
        },
    };
    const y: f32 = switch (side) {
        .top => anchor.origin.y - gap - popup.height,
        .bottom => anchor.bottom() + gap,
        .left, .right => switch (alignment) {
            .start => anchor.origin.y,
            .center => anchor.origin.y + (anchor.size.height - popup.height) * 0.5,
            .end => anchor.bottom() - popup.height,
        },
    };
    return core.geometry.Rect.init(x, y, popup.width, popup.height);
}

fn fitsInside(r: core.geometry.Rect, safe: core.geometry.Rect) bool {
    return r.origin.x >= safe.origin.x and
        r.origin.y >= safe.origin.y and
        r.right() <= safe.right() and
        r.bottom() <= safe.bottom();
}

/// Solve popup placement: requested side -> flipped side -> shift inside safe
/// viewport -> constrain height with scroll if neither side fits.
pub fn solve(
    anchor: core.geometry.Rect,
    popup_size: core.geometry.Size,
    viewport: core.geometry.Rect,
    opts: FloatingOptions,
) FloatingResult {
    const m = opts.viewport_margin;
    const safe = core.geometry.Rect.init(
        viewport.origin.x + m,
        viewport.origin.y + m,
        @max(0, viewport.size.width - m * 2),
        @max(0, viewport.size.height - m * 2),
    );

    const primary = placeRaw(anchor, popup_size, opts.side, opts.alignment, opts.gap);
    if (fitsInside(primary, safe)) {
        return .{ .rect = primary, .side = opts.side };
    }

    const flipped_side = opts.side.flip();
    const flipped = placeRaw(anchor, popup_size, flipped_side, opts.alignment, opts.gap);
    if (fitsInside(flipped, safe)) {
        return .{ .rect = flipped, .side = flipped_side, .flipped = true };
    }

    // Choose whichever side offers more vertical/horizontal room, then shift & constrain.
    const avail_primary = availableHeight(anchor, opts.side, safe, opts.gap);
    const avail_flipped = availableHeight(anchor, flipped_side, safe, opts.gap);
    const use_flipped = (opts.side == .top or opts.side == .bottom) and avail_flipped > avail_primary;
    const chosen_side = if (use_flipped) flipped_side else opts.side;
    var rect = if (use_flipped) flipped else primary;
    var shifted = false;
    var constrained = false;

    if (rect.size.height > safe.size.height) {
        rect.size.height = safe.size.height;
        constrained = true;
    } else if (chosen_side == .bottom and rect.bottom() > safe.bottom()) {
        rect.size.height = @max(0, safe.bottom() - rect.origin.y);
        constrained = true;
    } else if (chosen_side == .top and rect.origin.y < safe.origin.y) {
        const diff = safe.origin.y - rect.origin.y;
        rect.origin.y = safe.origin.y;
        rect.size.height = @max(0, rect.size.height - diff);
        constrained = true;
    }

    if (rect.right() > safe.right()) {
        rect.origin.x = safe.right() - rect.size.width;
        shifted = true;
    }
    if (rect.origin.x < safe.origin.x) {
        rect.origin.x = safe.origin.x;
        shifted = true;
    }
    if (rect.bottom() > safe.bottom()) {
        rect.origin.y = safe.bottom() - rect.size.height;
        shifted = true;
    }
    if (rect.origin.y < safe.origin.y) {
        rect.origin.y = safe.origin.y;
        shifted = true;
    }

    return .{
        .rect = rect,
        .side = chosen_side,
        .flipped = use_flipped,
        .shifted = shifted,
        .max_height_constrained = constrained,
    };
}

fn availableHeight(anchor: core.geometry.Rect, side: Side, safe: core.geometry.Rect, gap: f32) f32 {
    return switch (side) {
        .bottom => @max(0, safe.bottom() - (anchor.bottom() + gap)),
        .top => @max(0, (anchor.origin.y - gap) - safe.origin.y),
        .left, .right => safe.size.height,
    };
}

/// Safe-triangle hover grace helper for nested submenus (spec/50-behavior.md).
pub fn pointInTriangle(p: core.geometry.Point, a: core.geometry.Point, b: core.geometry.Point, c: core.geometry.Point) bool {
    const sign = struct {
        fn s(p1: core.geometry.Point, p2: core.geometry.Point, p3: core.geometry.Point) f32 {
            return (p1.x - p3.x) * (p2.y - p3.y) - (p2.x - p3.x) * (p1.y - p3.y);
        }
    }.s;
    const d1 = sign(p, a, b);
    const d2 = sign(p, b, c);
    const d3 = sign(p, c, a);
    const has_neg = (d1 < 0) or (d2 < 0) or (d3 < 0);
    const has_pos = (d1 > 0) or (d2 > 0) or (d3 > 0);
    return !(has_neg and has_pos);
}

test "floating solver flips, shifts, constrains height, and checks safe triangle" {
    const vp = core.geometry.Rect.init(0, 0, 400, 300);

    // Near bottom -> flips to top cleanly.
    const low_anchor = core.geometry.Rect.init(40, 260, 80, 24);
    const r_flip = solve(low_anchor, core.geometry.Size.init(120, 80), vp, .{ .side = .bottom });
    try std.testing.expect(r_flip.flipped);
    try std.testing.expectEqual(Side.top, r_flip.side);

    // Near right edge -> shifts left inside safe viewport.
    const right_anchor = core.geometry.Rect.init(350, 20, 40, 24);
    const r_shift = solve(right_anchor, core.geometry.Size.init(140, 60), vp, .{ .side = .bottom });
    try std.testing.expect(r_shift.shifted);
    try std.testing.expect(r_shift.rect.right() <= 392);

    // Taller than available space on either side -> height constrained.
    const mid = core.geometry.Rect.init(100, 140, 60, 24);
    const r_tall = solve(mid, core.geometry.Size.init(100, 500), vp, .{ .side = .bottom });
    try std.testing.expect(r_tall.max_height_constrained);
    try std.testing.expect(r_tall.rect.size.height <= 284);

    // Safe triangle.
    const a = core.geometry.Point.init(0, 50);
    const b = core.geometry.Point.init(100, 0);
    const c = core.geometry.Point.init(100, 100);
    try std.testing.expect(pointInTriangle(core.geometry.Point.init(60, 50), a, b, c));
    try std.testing.expect(!pointInTriangle(core.geometry.Point.init(60, 5), a, b, c));
}
