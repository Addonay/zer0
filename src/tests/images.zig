//! `View.image` through the whole runtime on the dummy GPU: decoding off the
//! UI thread, the placeholder and error mark, fit modes, natural size,
//! sharing one decode between nodes, cancelling stale decodes, and icons
//! that show a texture.
const std = @import("std");
const ui = @import("../ui/root.zig");
const core = @import("../core/root.zig");
const reactive = @import("../reactive/root.zig");
const scene = @import("../scene/root.zig");
const testing = @import("../testing.zig");
const image_cache = @import("../app/image_cache.zig");
const svg_image = @import("../app/svg_image.zig");

const ImageApp = struct {
    pub const Action = union(enum) { none };

    bytes: []const u8 = "",
    second: ?[]const u8 = null,
    path: ?[]const u8 = null,
    /// Off until a test has set its source, so the first frame decodes nothing.
    show: bool = false,
    fit: ui.props.ImageFit = .fill,
    sized: bool = true,
    side: f32 = 100,
    mask: bool = false,

    pub fn init(_: *reactive.Graph) !ImageApp {
        return .{};
    }

    pub fn view(self: *ImageApp, v: *ui.View(Action)) !void {
        var root = try v.column(.root, .{ .width = .{ .percent = 1 }, .height = .{ .percent = 1 } });
        if (!self.show) return;
        const src: ui.view.ImageSource = if (self.path) |p| .{ .path = p } else .{ .bytes = self.bytes };
        try root.image(.pic, src, .{
            .width = if (self.sized) .{ .px = self.side } else null,
            .height = if (self.sized) .{ .px = self.side } else null,
            .fit = self.fit,
            .mask = self.mask,
            .corner_radius = 4,
            .accessible_name = "picture",
        });
        if (self.second) |b| try root.image(.twin, .{ .bytes = b }, .{ .width = .{ .px = 50 }, .height = .{ .px = 50 } });
    }

    pub fn onAction(_: *ImageApp, _: Action) !void {}
};

const H = testing.Harness(ImageApp);

fn rebuild(h: *H) !void {
    h.rt.needs_rebuild = true;
    try h.frame();
}

fn opsOf(h: *H, target: anytype, kind: scene.paint_record.OpKind) !usize {
    const m = try h.find(target);
    var n: usize = 0;
    for (h.rt.displayed_snap.?.paint.ops.items) |op| {
        if (op.kind == kind and op.mount.eql(m)) n += 1;
    }
    return n;
}

fn imageOp(h: *H, target: anytype) !scene.paint_record.PaintOp {
    const m = try h.find(target);
    for (h.rt.displayed_snap.?.paint.ops.items) |op| {
        if (op.kind == .image and op.mount.eql(m)) return op;
    }
    return error.NoImageDrawn;
}

fn expectRect(want: core.geometry.Rect, got: core.geometry.Rect) !void {
    try std.testing.expectApproxEqAbs(want.origin.x, got.origin.x, 1e-3);
    try std.testing.expectApproxEqAbs(want.origin.y, got.origin.y, 1e-3);
    try std.testing.expectApproxEqAbs(want.size.width, got.size.width, 1e-3);
    try std.testing.expectApproxEqAbs(want.size.height, got.size.height, 1e-3);
}

test "an image shows its placeholder, then the decoded picture fitted into its box" {
    const a = std.testing.allocator;
    const png = try image_cache.testPng(a, 200, 100);
    defer a.free(png);
    var h = try H.init(a, std.testing.io, .init(300, 300));
    defer h.deinit();
    h.app().bytes = png;
    h.app().show = true;
    h.app().fit = .cover;
    try rebuild(&h);
    // Still decoding: a placeholder and no picture.
    if (h.rt.imageEntry(try h.find(.pic)).?.state == .loading) {
        try std.testing.expectEqual(@as(usize, 0), try opsOf(&h, .pic, .image));
        try std.testing.expectEqual(@as(usize, 1), try opsOf(&h, .pic, .rounded_rect));
    }
    h.rt.awaitImages();
    try h.frame();
    const e = h.rt.imageEntry(try h.find(.pic)).?;
    try std.testing.expectEqual(image_cache.State.ready, e.state);
    const op = try imageOp(&h, .pic);
    try std.testing.expectEqual(e.texture_id, op.texture_id);
    // Cover: the middle half of the wide picture fills the square.
    try expectRect(.init(0, 0, 100, 100), op.local_bounds);
    try expectRect(.init(0.25, 0, 0.5, 1), op.source_uv);
    try std.testing.expectEqual(@as(f32, 4), op.radii.tl);
    try std.testing.expectEqual(@as(usize, 0), try opsOf(&h, .pic, .rounded_rect));

    h.app().fit = .contain;
    try rebuild(&h);
    try expectRect(.init(0, 25, 100, 50), (try imageOp(&h, .pic)).local_bounds);
    // Same source, no second decode.
    try std.testing.expectEqual(@as(u64, 1), h.rt.images.stats.decodes_started);
}

test "an image with no size of its own takes the picture's size once decoded" {
    const a = std.testing.allocator;
    const png = try image_cache.testPng(a, 40, 30);
    defer a.free(png);
    var h = try H.init(a, std.testing.io, .init(300, 300));
    defer h.deinit();
    h.app().bytes = png;
    h.app().show = true;
    h.app().sized = false;
    try rebuild(&h);
    h.rt.awaitImages();
    try h.frame();
    const r = try h.rectOf(.pic);
    try std.testing.expectEqual(@as(f32, 40), r.size.width);
    try std.testing.expectEqual(@as(f32, 30), r.size.height);
}

test "two nodes showing the same bytes share one decode and one texture" {
    const a = std.testing.allocator;
    const png = try image_cache.testPng(a, 8, 8);
    defer a.free(png);
    var h = try H.init(a, std.testing.io, .init(300, 300));
    defer h.deinit();
    h.app().bytes = png;
    h.app().show = true;
    h.app().second = png;
    try rebuild(&h);
    h.rt.awaitImages();
    try h.frame();
    try std.testing.expectEqual(@as(u64, 1), h.rt.images.stats.decodes_started);
    try std.testing.expectEqual((try imageOp(&h, .pic)).texture_id, (try imageOp(&h, .twin)).texture_id);
}

test "changing the source or removing the node cancels the stale decode" {
    const a = std.testing.allocator;
    const first = try image_cache.testPng(a, 64, 64);
    defer a.free(first);
    const second = try image_cache.testPng(a, 32, 16);
    defer a.free(second);
    var h = try H.init(a, std.testing.io, .init(300, 300));
    defer h.deinit();
    h.app().bytes = first;
    h.app().show = true;
    try rebuild(&h);
    const first_key = h.rt.image_bindings.get(try h.find(.pic)).?;
    // A new source before the first finished.
    h.app().bytes = second;
    try rebuild(&h);
    h.rt.awaitImages();
    try h.frame();
    const e = h.rt.imageEntry(try h.find(.pic)).?;
    try std.testing.expectEqual(@as(u32, 32), e.width);
    // The first one was cancelled, or finished first and waits, unshown, for
    // the budget to release it.
    if (h.rt.images.get(first_key)) |left| {
        try std.testing.expectEqual(image_cache.State.ready, left.state);
        try std.testing.expect(!left.referenced);
    } else try std.testing.expectEqual(@as(u64, 1), h.rt.images.stats.cancelled);

    // Removing the node: a running decode is cancelled, nothing leaks.
    const third = try image_cache.testPng(a, 16, 16);
    defer a.free(third);
    h.app().bytes = third;
    h.app().show = true;
    try rebuild(&h);
    h.app().show = false;
    try rebuild(&h);
    try std.testing.expectEqual(@as(usize, 0), h.rt.image_bindings.count());
    h.rt.awaitImages();
    try h.frame();
    // Either cancelled, or it finished first and waits, unshown, to be
    // released when the budget needs room.
    if (h.rt.images.get(ui.image_source.keyOf(.{ .bytes = third }))) |left| {
        try std.testing.expectEqual(image_cache.State.ready, left.state);
        try std.testing.expect(!left.referenced);
    }
}

test "a picture that cannot be decoded shows the placeholder and a warning mark" {
    const a = std.testing.allocator;
    var h = try H.init(a, std.testing.io, .init(300, 300));
    defer h.deinit();
    h.app().bytes = "definitely not a picture";
    h.app().show = true;
    try rebuild(&h);
    h.rt.awaitImages();
    try h.frame();
    const e = h.rt.imageEntry(try h.find(.pic)).?;
    try std.testing.expectEqual(image_cache.State.failed, e.state);
    try std.testing.expectEqual(@as(usize, 0), try opsOf(&h, .pic, .image));
    // The placeholder plus the strokes of the warning glyph.
    try std.testing.expect(try opsOf(&h, .pic, .rounded_rect) >= 3);
}

test "an image from a file on disk" {
    const a = std.testing.allocator;
    const png = try image_cache.testPng(a, 12, 6);
    defer a.free(png);
    const path = "/tmp/zer0-w6-image-test.png";
    const cwd = std.Io.Dir.cwd();
    try cwd.writeFile(std.testing.io, .{ .sub_path = path, .data = png });
    defer cwd.deleteFile(std.testing.io, path) catch {};
    var h = try H.init(a, std.testing.io, .init(300, 300));
    defer h.deinit();
    h.app().path = path;
    h.app().show = true;
    h.app().fit = .none;
    try rebuild(&h);
    h.rt.awaitImages();
    try h.frame();
    const op = try imageOp(&h, .pic);
    // At its own size, centred in the 100x100 box.
    try expectRect(.init(44, 47, 12, 6), op.local_bounds);
}

const IconApp = struct {
    pub const Action = union(enum) { none };
    pub fn init(_: *reactive.Graph) !IconApp {
        return .{};
    }
    pub fn view(_: *IconApp, v: *ui.View(Action)) !void {
        var root = try v.row(.root, .{});
        try root.icon(.ico, 77, .{ .width = .{ .px = 24 }, .height = .{ .px = 24 } });
    }
    pub fn onAction(_: *IconApp, _: Action) !void {}
};

test "an icon with a texture id paints that texture" {
    var h = try testing.Harness(IconApp).init(std.testing.allocator, std.testing.io, .init(100, 100));
    defer h.deinit();
    const m = try h.find(.ico);
    var found = false;
    for (h.rt.displayed_snap.?.paint.ops.items) |op| {
        if (op.kind == .image and op.mount.eql(m)) {
            try std.testing.expectEqual(@as(u32, 77), op.texture_id);
            found = true;
        }
    }
    try std.testing.expect(found);
}

test "a window closes while its picture is still decoding" {
    // Large enough that the worker is still at it when the window goes, and
    // reports to the window's image cache while that is being taken down.
    const png = try image_cache.testPng(std.testing.allocator, 1400, 1400);
    defer std.testing.allocator.free(png);
    for (0..3) |_| {
        var h = try H.init(std.testing.allocator, std.testing.io, .init(200, 200));
        defer h.deinit();
        h.app().bytes = png;
        h.app().show = true;
        try rebuild(&h);
    }
}

test "a photo is shown the right way up, as its EXIF note says" {
    var h = try H.init(std.testing.allocator, std.testing.io, .init(300, 300));
    defer h.deinit();
    h.app().bytes = @embedFile("assets/turned.jpg");
    h.app().show = true;
    h.app().sized = false;
    try rebuild(&h);
    h.rt.awaitImages();
    try h.frame();
    try h.frame();
    // Stored 32 wide and 16 high; it takes 16 by 32.
    const r = try h.rectOf(.pic);
    try expectRect(.init(r.origin.x, r.origin.y, 16, 32), r);
    const e = h.rt.imageEntry(try h.find(.pic)).?;
    const px = h.rt.owned_textures.get(e.texture_id).?.pixels;
    // Red at the top, blue at the bottom.
    try std.testing.expect(px[0] > 200 and px[2] < 60);
    try std.testing.expect(px[px.len - 4] < 60 and px[px.len - 2] > 200);
}

const drop_svg =
    \\<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 12"><rect width="12" height="12" fill="#f00"/></svg>
;

fn settle(h: *H) !void {
    h.rt.awaitImages();
    try h.frame();
}

/// The size in pixels of the texture the picture is drawn with.
fn textureOf(h: *H, target: anytype) !struct { u32, u32, []const u8 } {
    const t = h.rt.owned_textures.get((try imageOp(h, target)).texture_id).?;
    return .{ t.width, t.height, t.pixels };
}

test "an SVG is drawn for the size it is shown at" {
    var h = try H.init(std.testing.allocator, std.testing.io, .init(400, 400));
    defer h.deinit();
    h.app().bytes = drop_svg;
    h.app().show = true;
    h.app().fit = .contain;
    try rebuild(&h);
    // Its own size first, then the size of the box.
    try settle(&h);
    try std.testing.expectEqual(@as(u32, 24), h.rt.imageEntry(try h.find(.pic)).?.width);
    try expectRect(.init(0, 25, 100, 50), (try imageOp(&h, .pic)).local_bounds);
    try settle(&h);
    var w, var ht, var px = try textureOf(&h, .pic);
    try std.testing.expectEqual([2]u32{ 100, 50 }, .{ w, ht });
    try std.testing.expectEqualSlices(u8, &.{ 255, 0, 0, 255 }, px[(10 * 100 + 49) * 4 ..][0..4]);
    try std.testing.expectEqualSlices(u8, &.{ 0, 0, 0, 0 }, px[(10 * 100 + 50) * 4 ..][0..4]);

    // Larger: the size it has shows until the new one is there.
    h.app().side = 300;
    try rebuild(&h);
    try std.testing.expect((try imageOp(&h, .pic)).texture_id != 0);
    try settle(&h);
    w, ht, px = try textureOf(&h, .pic);
    try std.testing.expectEqual([2]u32{ 300, 150 }, .{ w, ht });
    try std.testing.expectEqual(@as(u64, 1), h.rt.images.stats.decodes_started);

    // Many sizes, as in a resized window: only a few are kept.
    for (0..12) |i| {
        h.app().side = 100 + @as(f32, @floatFromInt(i)) * 10;
        try rebuild(&h);
        try settle(&h);
    }
    const e = h.rt.imageEntry(try h.find(.pic)).?;
    try std.testing.expect(e.sizes.items.len <= 4);
    try std.testing.expectEqual(e.bytes, h.rt.images.resident_bytes);
    try std.testing.expectEqual(1 + e.sizes.items.len, h.rt.owned_textures.count());
}

test "an SVG without a size takes its own, and two sizes of one SVG share it" {
    var h = try H.init(std.testing.allocator, std.testing.io, .init(400, 400));
    defer h.deinit();
    h.app().bytes = drop_svg;
    h.app().second = drop_svg;
    h.app().sized = false;
    h.app().show = true;
    try rebuild(&h);
    try settle(&h);
    try settle(&h);
    const r = try h.rectOf(.pic);
    try std.testing.expectEqual([2]f32{ 24, 12 }, .{ r.size.width, r.size.height });
    try std.testing.expectEqual(@as(u32, 24), (try textureOf(&h, .pic))[0]);
    // The other node stretches it to a square.
    const w, const ht, _ = try textureOf(&h, .twin);
    try std.testing.expectEqual([2]u32{ 50, 50 }, .{ w, ht });
    try std.testing.expectEqual(@as(u64, 1), h.rt.images.stats.decodes_started);
}

test "a mask keeps the shape and takes the tint" {
    var h = try H.init(std.testing.allocator, std.testing.io, .init(400, 400));
    defer h.deinit();
    h.app().bytes = drop_svg;
    h.app().second = drop_svg;
    h.app().mask = true;
    h.app().show = true;
    try rebuild(&h);
    try settle(&h);
    try settle(&h);
    const w, _, const px = try textureOf(&h, .pic);
    try std.testing.expectEqual(@as(u32, 100), w);
    try std.testing.expectEqualSlices(u8, &.{ 255, 255, 255, 255 }, px[0..4]);
    try std.testing.expectEqualSlices(u8, &.{ 0, 0, 0, 0 }, px[99 * 4 ..][0..4]);
    // The same file without a mask is a picture of its own, in its colours.
    try std.testing.expectEqualSlices(u8, &.{ 255, 0, 0, 255 }, (try textureOf(&h, .twin))[2][0..4]);
    // No tint given: the theme's text colour, not white.
    const c = (try imageOp(&h, .pic)).color;
    const plain = (try imageOp(&h, .twin)).color;
    try std.testing.expectApproxEqAbs(@as(f32, 1), plain.r, 1e-4);
    try std.testing.expect(@abs(c.r - plain.r) + @abs(c.g - plain.g) + @abs(c.b - plain.b) > 0.01);
}

test "a broken SVG fails, and one with text finds a font" {
    var h = try H.init(std.testing.allocator, std.testing.io, .init(400, 400));
    defer h.deinit();
    svg_image.fonts.add(std.testing.io, @embedFile("fonts/Roboto-Regular.ttf"));
    h.app().bytes = "<svg xmlns='http://www.w3.org/2000/svg'><rect";
    h.app().second = "<svg xmlns='http://www.w3.org/2000/svg' width='50' height='50'><text y='40' font-size='40' font-family='Roboto'>M</text></svg>";
    h.app().show = true;
    try rebuild(&h);
    try settle(&h);
    try std.testing.expectEqual(image_cache.State.failed, h.rt.imageEntry(try h.find(.pic)).?.state);
    _, _, const px = try textureOf(&h, .twin);
    var ink: usize = 0;
    var i: usize = 3;
    while (i < px.len) : (i += 4) ink += @intFromBool(px[i] > 128);
    try std.testing.expect(ink > 200);
}
