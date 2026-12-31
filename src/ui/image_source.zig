//! Where an image comes from, how it is identified in the window's image
//! cache, and how it is fitted into the box its node was given.
//!
//! URL sources are out of scope for now: an app that downloads an image hands
//! the bytes over as `.bytes`.
const std = @import("std");
const core = @import("../core/root.zig");
const props = @import("props.zig");

/// How a picture fills its box when their proportions differ.
pub const Fit = props.ImageFit;

/// Where a picture comes from.
pub const Source = union(enum) {
    /// A file on disk, read and decoded off the UI thread.
    path: []const u8,
    /// Encoded bytes (SVG, PNG, JPEG, WebP, GIF, BMP, QOI, ...). The view keeps a
    /// copy for the cache, so a temporary buffer is fine.
    bytes: []const u8,
    /// Encoded bytes that live as long as the window, such as `@embedFile`.
    /// Not copied and identified by address, so the same slice must not be
    /// overwritten with another image.
    static_bytes: []const u8,
    /// A texture the app registered itself with `Ui.setTexture`.
    texture: u32,
};

/// The cache identity of a picture reduced to its shape (`ImageOptions.mask`).
pub fn maskKey(key: u64) u64 {
    return (key ^ 0x9e37_79b9_7f4a_7c15) | 1;
}

/// The cache identity of `src`. Two nodes with the same source share one
/// decode and one texture. Never 0, which stands for "no cached image".
pub fn keyOf(src: Source) u64 {
    var h = std.hash.Wyhash.init(@backingInt(std.meta.activeTag(src)));
    switch (src) {
        .path => |p| h.update(p),
        .bytes => |b| {
            h.update(std.mem.asBytes(&b.len));
            h.update(b);
        },
        .static_bytes => |b| {
            const addr = @intFromPtr(b.ptr);
            h.update(std.mem.asBytes(&addr));
            h.update(std.mem.asBytes(&b.len));
        },
        .texture => |id| h.update(std.mem.asBytes(&id)),
    }
    return h.final() | 1;
}

pub const Placement = struct {
    /// Where the image is drawn, in the node's local coordinates.
    dest: core.geometry.Rect,
    /// The part of the texture shown there, in 0..1 texture coordinates.
    uv: core.geometry.Rect,
};

/// Fit an `image` (pixels, one pixel per logical unit at scale 1) into `box`.
/// `alignment` places it when it does not fill the box: 0 is the start, 0.5
/// the middle and 1 the end on each axis. `source_uv` limits the texture to a
/// part of it, as for a sprite sheet. Null when nothing would show.
pub fn place(fit: Fit, box: core.geometry.Rect, image: core.geometry.Size, alignment: [2]f32, source_uv: core.geometry.Rect) ?Placement {
    const iw = image.width * source_uv.size.width;
    const ih = image.height * source_uv.size.height;
    if (!(box.size.width > 0 and box.size.height > 0 and iw > 0 and ih > 0)) return null;
    if (fit == .fill) return .{ .dest = box, .uv = source_uv };
    const sx = box.size.width / iw;
    const sy = box.size.height / ih;
    const s: f32 = switch (fit) {
        .contain => @min(sx, sy),
        .cover => @max(sx, sy),
        .none => 1,
        .scale_down => @min(1, @min(sx, sy)),
        .fill => unreachable,
    };
    const dw = iw * s;
    const dh = ih * s;
    const ax = std.math.clamp(alignment[0], 0, 1);
    const ay = std.math.clamp(alignment[1], 0, 1);
    // The scaled image, which may stick out of the box on either axis.
    const x = box.origin.x + (box.size.width - dw) * ax;
    const y = box.origin.y + (box.size.height - dh) * ay;
    const x0 = @max(x, box.origin.x);
    const y0 = @max(y, box.origin.y);
    const x1 = @min(x + dw, box.right());
    const y1 = @min(y + dh, box.bottom());
    if (x1 <= x0 or y1 <= y0) return null;
    const su = source_uv.size.width;
    const sv = source_uv.size.height;
    return .{
        .dest = core.geometry.Rect.init(x0, y0, x1 - x0, y1 - y0),
        .uv = core.geometry.Rect.init(
            source_uv.origin.x + (x0 - x) / dw * su,
            source_uv.origin.y + (y0 - y) / dh * sv,
            (x1 - x0) / dw * su,
            (y1 - y0) / dh * sv,
        ),
    };
}

/// The size a node with no width or height of its own takes for an image of
/// `image` pixels, keeping its aspect ratio when one side is known.
pub fn naturalSize(image: core.geometry.Size, known_w: ?f32, known_h: ?f32) core.geometry.Size {
    if (!(image.width > 0 and image.height > 0)) return .zero;
    if (known_w) |w| return .init(w, if (known_h) |h| h else w * image.height / image.width);
    if (known_h) |h| return .init(h * image.width / image.height, h);
    return image;
}

const Rect = core.geometry.Rect;
const full: Rect = Rect.init(0, 0, 1, 1);

fn expectRect(want: Rect, got: Rect) !void {
    try std.testing.expectApproxEqAbs(want.origin.x, got.origin.x, 1e-4);
    try std.testing.expectApproxEqAbs(want.origin.y, got.origin.y, 1e-4);
    try std.testing.expectApproxEqAbs(want.size.width, got.size.width, 1e-4);
    try std.testing.expectApproxEqAbs(want.size.height, got.size.height, 1e-4);
}

test "keys tell sources apart and are never zero" {
    const a = keyOf(.{ .path = "a.png" });
    try std.testing.expect(a != 0);
    try std.testing.expectEqual(a, keyOf(.{ .path = "a.png" }));
    try std.testing.expect(a != keyOf(.{ .path = "b.png" }));
    try std.testing.expect(a != keyOf(.{ .bytes = "a.png" }));
    var buf = "abc".*;
    const k1 = keyOf(.{ .bytes = &buf });
    buf[0] = 'x';
    try std.testing.expect(k1 != keyOf(.{ .bytes = &buf }));
    const s: []const u8 = "static";
    try std.testing.expectEqual(keyOf(.{ .static_bytes = s }), keyOf(.{ .static_bytes = s }));
    try std.testing.expect(keyOf(.{ .texture = 1 }) != keyOf(.{ .texture = 2 }));
}

test "fit modes place a wide image in a square box" {
    const box = Rect.init(0, 0, 100, 100);
    const img = core.geometry.Size.init(200, 100);
    const mid = [2]f32{ 0.5, 0.5 };
    // contain: letterboxed top and bottom.
    const c = place(.contain, box, img, mid, full).?;
    try expectRect(Rect.init(0, 25, 100, 50), c.dest);
    try expectRect(full, c.uv);
    // cover: the middle half of the texture fills the box.
    const cv = place(.cover, box, img, mid, full).?;
    try expectRect(box, cv.dest);
    try expectRect(Rect.init(0.25, 0, 0.5, 1), cv.uv);
    // cover aligned to the start shows the left half.
    try expectRect(Rect.init(0, 0, 0.5, 1), place(.cover, box, img, .{ 0, 0 }, full).?.uv);
    // fill: stretched.
    try expectRect(box, place(.fill, box, img, mid, full).?.dest);
    // none: real size, cropped to the box around the middle.
    const n = place(.none, box, img, mid, full).?;
    try expectRect(Rect.init(0, 0, 100, 100), n.dest);
    try expectRect(Rect.init(0.25, 0, 0.5, 1), n.uv);
    // scale-down: a small image is not enlarged, a big one is contained.
    const small = place(.scale_down, box, .init(20, 10), .{ 1, 1 }, full).?;
    try expectRect(Rect.init(80, 90, 20, 10), small.dest);
    try expectRect(c.dest, place(.scale_down, box, img, mid, full).?.dest);
}

test "fit respects a source rectangle and rejects empty input" {
    const box = Rect.init(10, 10, 50, 50);
    // The right half of a 200x100 sheet is a 100x100 square.
    const p = place(.contain, box, .init(200, 100), .{ 0.5, 0.5 }, Rect.init(0.5, 0, 0.5, 1)).?;
    try expectRect(box, p.dest);
    try expectRect(Rect.init(0.5, 0, 0.5, 1), p.uv);
    try std.testing.expect(place(.cover, Rect.init(0, 0, 0, 10), .init(10, 10), .{ 0, 0 }, full) == null);
    try std.testing.expect(place(.cover, box, .init(0, 10), .{ 0, 0 }, full) == null);
}

test "natural size keeps the aspect ratio" {
    const img = core.geometry.Size.init(300, 150);
    try std.testing.expectEqual(core.geometry.Size.init(300, 150), naturalSize(img, null, null));
    try std.testing.expectEqual(core.geometry.Size.init(100, 50), naturalSize(img, 100, null));
    try std.testing.expectEqual(core.geometry.Size.init(40, 20), naturalSize(img, null, 20));
    try std.testing.expectEqual(core.geometry.Size.zero, naturalSize(.zero, 10, null));
}
