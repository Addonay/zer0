//! Drawing options through the whole runtime on the dummy GPU: picking on
//! tilted nodes, gradient and shadow limits, and the paint ops they make.
const std = @import("std");
const core = @import("../core/root.zig");
const reactive = @import("../reactive/root.zig");
const ui = @import("../ui/root.zig");
const scene = @import("../scene/root.zig");
const testing = @import("../testing.zig");

const TiltApp = struct {
    pub const Action = union(enum) { none };
    tilt: f32 = 0.9,

    pub fn init(_: *reactive.Graph) !TiltApp {
        return .{};
    }

    pub fn view(self: *TiltApp, v: *ui.View(Action)) !void {
        var root = try v.row(.root, .{ .padding = .all(50), .width = .{ .percent = 1 }, .height = .{ .percent = 1 } });
        _ = try root.column(.card, .{ .width = .{ .px = 100 }, .height = .{ .px = 100 }, .background = .val(.rgbHex(0x3366ff, 1)), .rotation_y = .val(self.tilt), .perspective = 200 });
    }

    pub fn onAction(_: *TiltApp, _: Action) !void {}
};

fn hitAt(h: anytype, x: f64, y: f64) ?ui.ids.MountId {
    return scene.picking.hitTestSnapshot(&h.rt.displayed_snap.?, x, y);
}

test "picking follows a node tilted in perspective" {
    var h = try testing.Harness(TiltApp).init(std.testing.allocator, std.testing.io, .init(300, 300));
    defer h.deinit();
    const card = try h.find(.card);
    // The card spans x 50..150 upright. Turned 0.9 rad seen from 200 px, it
    // spans about 61..126: a point near its old right edge misses it now...
    try std.testing.expect(hitAt(&h, 145, 100) == null or !hitAt(&h, 145, 100).?.eql(card));
    try std.testing.expect(hitAt(&h, 55, 100) == null or !hitAt(&h, 55, 100).?.eql(card));
    // ...while points inside the drawn shape hit.
    try std.testing.expect(hitAt(&h, 100, 100).?.eql(card));
    try std.testing.expect(hitAt(&h, 65, 100).?.eql(card));
    // The near edge grows: above the upright top edge, on the left, it hits;
    // on the far right the same height misses.
    try std.testing.expect(hitAt(&h, 64, 44).?.eql(card));
    try std.testing.expect(hitAt(&h, 122, 44) == null or !hitAt(&h, 122, 44).?.eql(card));
    // The local point is the unprojected one: the centre maps to (50, 50).
    const detail = scene.picking.hitTestSnapshotDetailed(&h.rt.displayed_snap.?, 100, 100).?;
    try std.testing.expect(@abs(detail.local_point.x - 50) < 8);
    try std.testing.expectApproxEqAbs(@as(f32, 50), detail.local_point.y, 0.5);

    // Untilted again, the old right edge hits.
    h.app().tilt = 0;
    h.rt.needs_rebuild = true;
    try h.frame();
    try std.testing.expect(hitAt(&h, 145, 100).?.eql(card));
}

const ShadowApp = struct {
    pub const Action = union(enum) { none };
    many: bool = false,

    pub fn init(_: *reactive.Graph) !ShadowApp {
        return .{};
    }

    pub fn view(self: *ShadowApp, v: *ui.View(Action)) !void {
        var root = try v.column(.root, .{});
        const sh = ui.view.Shadow{ .offset_x = 3, .offset_y = 4, .blur = 10, .spread = 2 };
        const five = [_]ui.view.Shadow{ sh, sh, sh, sh, sh };
        _ = try root.column(.box, .{
            .width = .{ .px = 40 },
            .height = .{ .px = 40 },
            .corner_radius = 6,
            .continuous_corners = true,
            .shadows = if (self.many) &five else &.{ sh, .{ .inset = true, .blur = 4, .offset_y = 2 } },
        });
    }

    pub fn onAction(_: *ShadowApp, _: Action) !void {}
};

test "shadows become shadow ops: outer ones moved and grown, inset ones clipped to the box" {
    var h = try testing.Harness(ShadowApp).init(std.testing.allocator, std.testing.io, .init(200, 200));
    defer h.deinit();
    const m = try h.find(.box);
    var outer: ?scene.paint_record.PaintOp = null;
    var inset: ?scene.paint_record.PaintOp = null;
    for (h.rt.displayed_snap.?.paint.ops.items) |op| {
        if (op.kind != .shadow or !op.mount.eql(m)) continue;
        if (op.shadow_inset) inset = op else outer = op;
    }
    const o = outer.?;
    try std.testing.expectEqual(core.geometry.Rect.init(1, 2, 44, 44), o.local_bounds);
    try std.testing.expectEqual(@as(f32, 8), o.radii.tl);
    try std.testing.expectEqual(@as(f64, 5), o.blur_sigma);
    try std.testing.expect(o.continuous and o.shadow_step);
    const i = inset.?;
    try std.testing.expectEqual(core.geometry.Rect.init(0, 2, 40, 40), i.local_bounds);
    try std.testing.expectEqual(core.geometry.Rect.init(0, 0, 40, 40), i.ink_bounds.rect);
    // Its clip is the box itself, not the parent's.
    try std.testing.expect(!i.clip.eql(o.clip));
}

test "more than four shadows is an error in the view" {
    var h = try testing.Harness(ShadowApp).init(std.testing.allocator, std.testing.io, .init(200, 200));
    defer h.deinit();
    h.app().many = true;
    h.rt.needs_rebuild = true;
    try std.testing.expectError(error.TooManyShadows, h.frame());
}

const GradApp = struct {
    pub const Action = union(enum) { none };

    pub fn init(_: *reactive.Graph) !GradApp {
        return .{};
    }

    pub fn view(_: *GradApp, v: *ui.View(Action)) !void {
        var root = try v.column(.root, .{});
        _ = try root.column(.conic, .{ .width = .{ .px = 50 }, .height = .{ .px = 50 }, .background = .val(.rgbHex(0x000000, 1)), .gradient = .{
            .kind = .conic,
            .axis = .{ 0.5, 0.5, 1.0, 0 },
            .stops = &.{ .{ .position = 0, .color = .val(.rgbHex(0xff0000, 1)) }, .{ .position = 0.7, .color = .val(.rgbHex(0x00ff00, 1)) }, .{ .position = 0.3, .color = .val(.rgbHex(0x0000ff, 1)) } },
        } });
    }

    pub fn onAction(_: *GradApp, _: Action) !void {}
};

test "a container gradient is drawn over its background with ordered stops" {
    var h = try testing.Harness(GradApp).init(std.testing.allocator, std.testing.io, .init(200, 200));
    defer h.deinit();
    const m = try h.find(.conic);
    var saw_bg = false;
    var grad: ?scene.paint_record.PaintOp = null;
    for (h.rt.displayed_snap.?.paint.ops.items) |op| {
        if (!op.mount.eql(m)) continue;
        if (op.kind == .rect) {
            try std.testing.expect(grad == null);
            saw_bg = true;
        }
        if (op.kind == .gradient) grad = op;
    }
    try std.testing.expect(saw_bg);
    const g = grad.?.gradient.?.conic;
    try std.testing.expectEqual(@as(f32, 1.0), g.start_angle);
    try std.testing.expectEqual(@as(usize, 3), g.stops.len);
    // A stop placed before the one ahead of it is moved up to it.
    try std.testing.expectEqual(@as(f32, 0.7), g.stops[2].position);
}

const CanvasApp = struct {
    pub const Action = union(enum) { none };
    painted: bool = true,

    pub fn init(_: *reactive.Graph) !CanvasApp {
        return .{};
    }

    fn paint(_: ?*anyopaque, list: *ui.custom_paint.PaintList) anyerror!void {
        var pb = list.path();
        try pb.circle(50, 50, 20);
        try list.fill(pb.end(), .color(core.color.Rgba.white), .nonzero);
        var line = list.path();
        try line.moveTo(0, 95);
        try line.lineTo(100, 95);
        try list.stroke(line.end(), .{ .linear = .{ .start = .init(0, 0), .end = .init(100, 0), .stops = &.{ .{ .position = 0, .color = core.color.Rgba.white }, .{ .position = 1, .color = core.color.Rgba.black } } } }, .{ .width = 4, .cap = .round, .dash = &.{ 6, 3 } });
        try list.pushTransform(.translate(10, 10));
        try list.text(.init(0, 0), "hi", .{ .size = 12 });
        try list.popTransform();
    }

    fn leftHalf(_: ?*anyopaque, p: core.geometry.Point) bool {
        return p.x < 50;
    }

    pub fn view(self: *CanvasApp, v: *ui.View(Action)) !void {
        var root = try v.column(.root, .{ .width = .{ .percent = 1 }, .height = .{ .percent = 1 } });
        try root.canvasWith(.cv, .{
            .width = .{ .px = 100 },
            .height = .{ .px = 100 },
            .paint_fn = paint,
            .hit = if (self.painted) .painted else .bounds,
            .hit_fn = if (self.painted) null else leftHalf,
            .accessible_name = "shapes",
        });
    }

    pub fn onAction(_: *CanvasApp, _: Action) !void {}
};

test "a canvas maps paths, gradient strokes and text onto scene ops" {
    var h = try testing.Harness(CanvasApp).init(std.testing.allocator, std.testing.io, .init(200, 200));
    defer h.deinit();
    const m = try h.find(.cv);
    var fills: usize = 0;
    var strokes: ?scene.paint_record.PaintOp = null;
    for (h.rt.displayed_snap.?.paint.ops.items) |op| {
        if (!op.mount.eql(m)) continue;
        if (op.kind == .path_fill) fills += 1;
        if (op.kind == .path_stroke) strokes = op;
    }
    try std.testing.expectEqual(@as(usize, 1), fills);
    const st = strokes.?;
    try std.testing.expectEqual(@as(f32, 4), st.border_width);
    try std.testing.expectEqual(scene.path.LineCap.round, st.stroke.cap);
    try std.testing.expectEqualSlices(f32, &.{ 6, 3 }, st.stroke.dash);
    try std.testing.expect(st.gradient.? == .linear);
}

test "a canvas answers the pointer by its painted shape, or by its own callback" {
    var h = try testing.Harness(CanvasApp).init(std.testing.allocator, std.testing.io, .init(200, 200));
    defer h.deinit();
    const m = try h.find(.cv);
    const snap = &h.rt.displayed_snap.?;
    // Inside the circle, on the dashed line, and on an empty corner.
    try std.testing.expect(scene.picking.hitTestSnapshot(snap, 50, 50).?.eql(m));
    try std.testing.expect(scene.picking.hitTestSnapshot(snap, 1, 95).?.eql(m));
    try std.testing.expect(!scene.picking.hitTestSnapshot(snap, 95, 5).?.eql(m));

    h.app().painted = false;
    h.rt.needs_rebuild = true;
    try h.frame();
    const snap2 = &h.rt.displayed_snap.?;
    try std.testing.expect(scene.picking.hitTestSnapshot(snap2, 10, 80).?.eql(m));
    try std.testing.expect(!scene.picking.hitTestSnapshot(snap2, 60, 50).?.eql(m));
}

const MaterialApp = struct {
    pub const Action = union(enum) { none };
    material: ?ui.view.MaterialId = null,
    uniforms: []const u8 = &.{},
    art: []const u8 = "",

    pub fn init(_: *reactive.Graph) !MaterialApp {
        return .{};
    }

    pub fn view(self: *MaterialApp, v: *ui.View(Action)) !void {
        var root = try v.column(.root, .{});
        const id = self.material orelse return;
        _ = try root.material(.mat, id, self.uniforms, &.{ .{ .bytes = self.art }, .{ .texture = 4242 } }, .{ .container = .{ .width = .{ .px = 40 }, .height = .{ .px = 40 } } });
    }

    pub fn onAction(_: *MaterialApp, _: Action) !void {}
};

test "a material node is drawn once its textures are ready and its uniforms fit" {
    const a = std.testing.allocator;
    const renderer_mod = @import("../renderer/root.zig");
    const image_cache = @import("../app/image_cache.zig");
    var h = try testing.Harness(MaterialApp).init(a, std.testing.io, .init(100, 100));
    defer h.deinit();
    const art = try image_cache.testPng(a, 4, 4);
    defer a.free(art);
    const params = std.mem.zeroes(renderer_mod.abi.FoilParams);
    const id = try h.rt.registerMaterial(.{ .fragment = &renderer_mod.shaders.ui_material_foil_frag, .uniform_size = @sizeOf(renderer_mod.abi.FoilParams), .texture_count = 2 });
    h.app().material = id;
    h.app().uniforms = std.mem.asBytes(&params);
    h.app().art = art;
    h.rt.needs_rebuild = true;
    try h.frame();
    const m = try h.find(.mat);
    var op: ?scene.paint_record.PaintOp = null;
    for (h.rt.displayed_snap.?.paint.ops.items) |o| if (o.kind == .material and o.mount.eql(m)) {
        op = o;
    };
    const sig: renderer_mod.gpu_renderer.TargetSignature = .{ .color_format = .rgba8, .depth_format = .depth, .sample_count = 1 };
    const resolver = h.rt.renderer.custom_materials.?;
    // Texture 4242 is not registered yet: nothing to draw.
    h.rt.awaitImages();
    try std.testing.expect((try resolver.resolve(resolver.ctx, op.?, sig)) == null);
    const px: [4]u8 = .{ 255, 255, 255, 255 };
    try h.rt.createRgbaTexture(4242, 1, 1, &px);
    const cm = (try resolver.resolve(resolver.ctx, op.?, sig)).?;
    try std.testing.expectEqual(@as(usize, 2), cm.views.len);
    try std.testing.expectEqual(@as(usize, 1), cm.uniforms.len);
    try std.testing.expectEqual(@as(usize, 48), cm.uniforms[0].len);
    // Uniforms of the wrong size are refused rather than read past.
    h.app().uniforms = std.mem.asBytes(&params)[0..16];
    h.rt.needs_rebuild = true;
    try h.frame();
    try std.testing.expect((try resolver.resolve(resolver.ctx, op.?, sig)) == null);
    // Gone with its node: the binding is dropped.
    h.app().material = null;
    h.rt.needs_rebuild = true;
    try h.frame();
    try std.testing.expectEqual(@as(usize, 0), h.rt.material_bindings.count());
    h.rt.unregisterMaterial(id);
    try std.testing.expect(h.rt.materials.get(@backingInt(id)) == null);
}
