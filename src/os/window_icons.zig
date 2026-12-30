//! The window-control glyphs: minimize, maximize, restore and close.
//!
//! They live in `os` because zer0.os draws them itself in its Wayland frame
//! (linux/wl_frame.zig), and the window layer must not depend on the UI
//! layer. `ui/window_icons.zig` re-exports them for application chrome.
//!
//! The glyphs share one 13x13 grid with a 1.2 stroke and round caps/joins so a
//! window chrome can mix and match them at any size. They are plain geometry
//! rather than images, so a CPU rasterizer, the imperative paint list and a
//! custom canvas can all draw them.
const std = @import("std");
const geometry = @import("../core/geometry.zig");

pub const Pt = geometry.Point;

pub const Primitive = union(enum) {
    line: struct { from: Pt, to: Pt },
    /// Rounded-rectangle outline. `radius` describes the path; the stroke
    /// extends half its width outside and inside of it.
    round_rect: struct { rect: geometry.Rect, radius: f32 },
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
    .{ .round_rect = .{ .rect = geometry.Rect.init(1.5, 1.5, 10, 10), .radius = 1.6 } },
} };

/// Two overlapping windows, shown on the maximize button of a maximized window.
pub const restore: Icon = .{ .primitives = &.{
    .{ .round_rect = .{ .rect = geometry.Rect.init(1.5, 4, 7.5, 7.5), .radius = 1.4 } },
    .{ .line = .{ .from = .{ .x = 4, .y = 1.5 }, .to = .{ .x = 11.5, .y = 1.5 } } },
    .{ .line = .{ .from = .{ .x = 11.5, .y = 1.5 }, .to = .{ .x = 11.5, .y = 9 } } },
} };

pub const close: Icon = .{ .primitives = &.{
    .{ .line = .{ .from = .{ .x = 2, .y = 2 }, .to = .{ .x = 11, .y = 11 } } },
    .{ .line = .{ .from = .{ .x = 11, .y = 2 }, .to = .{ .x = 2, .y = 11 } } },
} };

test "glyphs stay inside their grid" {
    for ([_]Icon{ minimize, maximize, restore, close }) |icon| {
        for (icon.primitives) |p| switch (p) {
            .line => |l| for ([_]Pt{ l.from, l.to }) |q| {
                try std.testing.expect(q.x >= 0 and q.x <= icon.extent and q.y >= 0 and q.y <= icon.extent);
            },
            .round_rect => |r| {
                try std.testing.expect(r.rect.origin.x >= 0 and r.rect.origin.x + r.rect.size.width <= icon.extent);
                try std.testing.expect(r.rect.origin.y >= 0 and r.rect.origin.y + r.rect.size.height <= icon.extent);
            },
        };
    }
}
