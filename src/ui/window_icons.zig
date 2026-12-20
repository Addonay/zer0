//! Default window-control icons: minimize, maximize and close.
//!
//! The glyphs share one 13x13 grid with a 1.2 stroke and round caps/joins so a
//! window chrome can mix and match them at any size. They are plain geometry
//! rather than images, so both the imperative paint list and a custom canvas
//! can draw them. Applications override any icon by supplying their own `Icon`
//! in a `Set`; omitted fields keep the built-in defaults.

const std = @import("std");
const core = @import("../core/root.zig");
const custom_paint = @import("custom_paint.zig");

pub const Pt = core.geometry.Point;

pub const Primitive = union(enum) {
    line: struct { from: Pt, to: Pt },
    /// Rounded-rectangle outline. `radius` describes the path; the stroke
    /// extends half its width outside and inside of it.
    round_rect: struct { rect: core.geometry.Rect, radius: f32 },
};

pub const Icon = struct {
    primitives: []const Primitive,
    /// Logical grid the primitives are authored in (13x13 for the defaults).
    extent: f32 = 13,
    stroke: f32 = 1.2,
};

pub const minimize: Icon = .{ .primitives = &.{
    .{ .line = .{ .from = .{ .x = 1.5, .y = 6.5 }, .to = .{ .x = 11.5, .y = 6.5 } } },
} };

pub const maximize: Icon = .{ .primitives = &.{
    .{ .round_rect = .{ .rect = core.geometry.Rect.init(1.5, 1.5, 10, 10), .radius = 1.6 } },
} };

pub const close: Icon = .{ .primitives = &.{
    .{ .line = .{ .from = .{ .x = 2, .y = 2 }, .to = .{ .x = 11, .y = 11 } } },
    .{ .line = .{ .from = .{ .x = 11, .y = 2 }, .to = .{ .x = 2, .y = 11 } } },
} };

/// Caption-button geometry shared by window chrome implementations. The
/// defaults follow the Windows 11 style: 28px targets with 8px corners, 2px
/// gaps, 8px from the trailing edge and 11px from the top edge.
pub const ButtonMetrics = struct {
    button: f32 = 28,
    radius: f32 = 8,
    gap: f32 = 2,
    inset_right: f32 = 8,
    inset_top: f32 = 11,

    /// Left edge of button `index`, ordered minimize, maximize, close from
    /// the leading side, in a chrome `width` wide.
    pub fn left(m: ButtonMetrics, width: f32, index: usize) f32 {
        const slot: f32 = @floatFromInt(2 - index);
        return width - m.inset_right - m.button - slot * (m.button + m.gap);
    }
};

pub const button_metrics: ButtonMetrics = .{};

/// The chrome's icon slots. Every field defaults to the built-in glyph, so an
/// application only names the ones it replaces.
pub const Set = struct {
    minimize: Icon = minimize,
    maximize: Icon = maximize,
    close: Icon = close,
};

pub const default: Set = .{};

/// Records `icon` with its top-left at `origin` into a custom paint list.
pub fn record(icon: Icon, list: *custom_paint.PaintList, origin: Pt, color: core.color.Rgba) !void {
    for (icon.primitives) |primitive| switch (primitive) {
        .line => |l| try list.line(
            Pt.init(origin.x + l.from.x, origin.y + l.from.y),
            Pt.init(origin.x + l.to.x, origin.y + l.to.y),
            color,
            icon.stroke,
        ),
        .round_rect => |r| try list.strokeRect(
            core.geometry.Rect.init(origin.x + r.rect.origin.x, origin.y + r.rect.origin.y, r.rect.size.width, r.rect.size.height),
            color,
            icon.stroke,
        ),
    };
}

test "default set keeps built-ins for fields an application leaves out" {
    const custom = Set{ .close = .{ .primitives = &.{} } };
    try std.testing.expect(custom.minimize.primitives.len == 1);
    try std.testing.expect(custom.maximize.primitives.len == 1);
    try std.testing.expect(custom.close.primitives.len == 0);
    try std.testing.expectEqual(@as(f32, 13), default.close.extent);
    try std.testing.expectEqual(@as(f32, 1.2), default.minimize.stroke);
}

test "caption buttons sit 8px from the right with 2px gaps" {
    try std.testing.expectEqual(@as(f32, 704), button_metrics.left(740, 2));
    try std.testing.expectEqual(@as(f32, 674), button_metrics.left(740, 1));
    try std.testing.expectEqual(@as(f32, 644), button_metrics.left(740, 0));
    try std.testing.expectEqual(@as(f32, 11), button_metrics.inset_top);
}

test "record emits one paint command per primitive" {
    var list = custom_paint.PaintList.init(std.testing.allocator, core.geometry.Rect.init(0, 0, 100, 100), 1);
    defer list.deinit();
    try record(close, &list, Pt.init(10, 20), core.color.Rgba.white);
    try std.testing.expectEqual(@as(usize, 2), list.commands.items.len);
    try record(maximize, &list, Pt.init(0, 0), core.color.Rgba.white);
    try std.testing.expectEqual(@as(usize, 3), list.commands.items.len);
}
