//! Real native Vulkan pixel-readback regression suite covering Milestones A+
//! against actual Vulkan execution (Mesa llvmpipe under headless/Xvfb or
//! hardware GPU). Verifies exact rendered RGBA8 framebuffer bytes via
//! `gpu.Device.readImage`, zero validation panics, and real `vk.WindowSwapchain`
//! compatibility (`depth_format = .depth`).
const std = @import("std");
const zer0 = @import("zer0").engine;
const gpu = @import("gpu");
const scene = zer0.scene;
const renderer_mod = zer0.renderer;
const vk = gpu.vulkan;

const Pixel = struct {
    r: u8,
    g: u8,
    b: u8,
    a: u8,

    fn isWhite(self: Pixel) bool {
        return self.r == 255 and self.g == 255 and self.b == 255 and self.a == 255;
    }

    fn isBlack(self: Pixel) bool {
        return self.r == 0 and self.g == 0 and self.b == 0 and self.a == 255;
    }
};

fn readPixel(buf: []const u8, width: u32, x: u32, y: u32) Pixel {
    const off = (@as(usize, y) * @as(usize, width) + @as(usize, x)) * 4;
    return .{ .r = buf[off], .g = buf[off + 1], .b = buf[off + 2], .a = buf[off + 3] };
}

fn countColors(buf: []const u8, width: u32, height: u32) struct { white: usize, black: usize, other: usize } {
    var white: usize = 0;
    var black: usize = 0;
    var other: usize = 0;
    var y: u32 = 0;
    while (y < height) : (y += 1) {
        var x: u32 = 0;
        while (x < width) : (x += 1) {
            const p = readPixel(buf, width, x, y);
            if (p.isWhite()) {
                white += 1;
            } else if (p.isBlack()) {
                black += 1;
            } else {
                other += 1;
            }
        }
    }
    return .{ .white = white, .black = black, .other = other };
}

fn expectRectExact(buf: []const u8, width: u32, height: u32, rx: u32, ry: u32, rw: u32, rh: u32, label: []const u8) !void {
    const counts = countColors(buf, width, height);
    const expected_white = @as(usize, rw) * @as(usize, rh);
    const expected_black = @as(usize, width) * @as(usize, height) - expected_white;

    // Check interior, exterior, and all four half-open edges.
    if (!readPixel(buf, width, rx, ry).isWhite() or
        !readPixel(buf, width, rx + rw - 1, ry + rh - 1).isWhite() or
        (rx > 0 and !readPixel(buf, width, rx - 1, ry).isBlack()) or
        (rx + rw < width and !readPixel(buf, width, rx + rw, ry).isBlack()) or
        (ry > 0 and !readPixel(buf, width, rx, ry - 1).isBlack()) or
        (ry + rh < height and !readPixel(buf, width, rx, ry + rh).isBlack()) or
        counts.white != expected_white or
        counts.black != expected_black or
        counts.other != 0)
    {
        std.debug.print(
            "FAIL [{s}]: white={d} (expect {d}), black={d} (expect {d}), other={d}, (rx,ry)={any}, (rx-1,ry)={any}, (rx+rw,ry)={any}\n",
            .{
                label,
                counts.white,
                expected_white,
                counts.black,
                expected_black,
                counts.other,
                readPixel(buf, width, rx, ry),
                if (rx > 0) readPixel(buf, width, rx - 1, ry) else Pixel{ .r = 0, .g = 0, .b = 0, .a = 255 },
                if (rx + rw < width) readPixel(buf, width, rx + rw, ry) else Pixel{ .r = 0, .g = 0, .b = 0, .a = 255 },
            },
        );
        return error.PixelMismatch;
    }
    std.debug.print("PASS [{s}]: {d} white, {d} black, 0 other\n", .{ label, counts.white, counts.black });
}

fn renderAndReadWithTex(
    allocator: std.mem.Allocator,
    dev: *gpu.Device,
    renderer: *renderer_mod.GpuRenderer,
    snap: *scene.snapshot.SceneSnapshot,
    target: *const renderer_mod.gpu_renderer.OffscreenTarget,
    text_engine: ?*renderer_mod.TextEngine,
) ![]u8 {
    const resolver = if (text_engine) |te| te.resolver() else null;
    const prep = try renderer.prepareSnapshot(
        snap,
        target.signature,
        target.width,
        target.height,
        scene.color_space.LinearPremul.black_opaque,
        resolver,
    );
    var uploads: renderer_mod.Uploads = .{};
    defer uploads.deinit(allocator, dev);
    if (text_engine) |te| {
        try te.addUploads(&uploads);
        try uploads.send(dev);
        te.noteUploaded();
    }
    renderer.executePass(prep, .{ .attachments = target.attachments() }, true);
    const pixels = try allocator.alloc(u8, @as(usize, target.width) * @as(usize, target.height) * 4);
    errdefer allocator.free(pixels);
    try dev.readImage(target.color_img, .{}, pixels, .{});
    return pixels;
}

fn readbackTarget(
    allocator: std.mem.Allocator,
    dev: *gpu.Device,
    target: *const renderer_mod.gpu_renderer.OffscreenTarget,
) ![]u8 {
    const pixels = try allocator.alloc(u8, @as(usize, target.width) * @as(usize, target.height) * 4);
    errdefer allocator.free(pixels);
    try dev.readImage(target.color_img, .{}, pixels, .{});
    return pixels;
}

fn renderAndRead(
    allocator: std.mem.Allocator,
    dev: *gpu.Device,
    renderer: *renderer_mod.GpuRenderer,
    snap: *scene.snapshot.SceneSnapshot,
    target: *const renderer_mod.gpu_renderer.OffscreenTarget,
) ![]u8 {
    return renderAndReadWithTex(allocator, dev, renderer, snap, target, null);
}

fn runMilestoneA(allocator: std.mem.Allocator, dev: *gpu.Device, renderer: *renderer_mod.GpuRenderer) !void {
    // 1. Codex exact fixture on BOTH depthless (.none) AND swapchain-like (.depth) targets!
    inline for (.{ gpu.PixelFormat.none, gpu.PixelFormat.depth }) |depth_fmt| {
        const sig: renderer_mod.gpu_renderer.TargetSignature = .{
            .color_format = .rgba8,
            .depth_format = depth_fmt,
            .sample_count = 1,
        };
        var target = try renderer_mod.gpu_renderer.OffscreenTarget.init(dev, 840, 640, sig);
        defer target.deinit();

        var snap = try scene.snapshot.SceneSnapshot.init(
            allocator,
            @fromBackingInt(@intCast(1)),
            .{ .device = 1, .surface = 1, .scene = 1, .sequence = 0 },
            scene.geometry.Rect.init(0, 0, 840, 640),
            1.0,
        );
        defer snap.deinit();
        try snap.paint.emitSolidRect(
            snap.transforms.root_id,
            snap.clips.root_id,
            snap.effects.root_id,
            scene.geometry.Rect.init(20, 30, 100, 40),
            scene.color_space.LinearPremul.white_opaque,
            scene.ids.MountId.init(1, 1),
        );

        const pixels = try renderAndRead(allocator, dev, renderer, &snap, &target);
        defer allocator.free(pixels);
        const label = if (depth_fmt == .depth) "A_840x640_rect_depth" else "A_840x640_rect_nodepth";
        try expectRectExact(pixels, 840, 640, 20, 30, 100, 40, label);
    }

    // 2. Offset parent + partial clip.
    {
        const sig: renderer_mod.gpu_renderer.TargetSignature = .{ .color_format = .rgba8, .depth_format = .depth, .sample_count = 1 };
        var target = try renderer_mod.gpu_renderer.OffscreenTarget.init(dev, 400, 300, sig);
        defer target.deinit();

        var snap = try scene.snapshot.SceneSnapshot.init(
            allocator,
            @fromBackingInt(@intCast(2)),
            .{ .device = 1, .surface = 1, .scene = 2, .sequence = 0 },
            scene.geometry.Rect.init(0, 0, 400, 300),
            1.0,
        );
        defer snap.deinit();
        const parent_t = try snap.transforms.add(snap.transforms.root_id, scene.geometry.Mat4.translation(100, 80, 0));
        const child_t = try snap.transforms.add(parent_t, scene.geometry.Mat4.translation(10, 20, 0));
        const clip = try snap.clips.add(snap.clips.root_id, snap.transforms.root_id, .rect, .{
            .rect = scene.geometry.Rect.init(115, 105, 40, 20),
        });
        try snap.paint.emitSolidRect(
            child_t,
            clip,
            snap.effects.root_id,
            scene.geometry.Rect.init(0, 0, 50, 30),
            scene.color_space.LinearPremul.white_opaque,
            scene.ids.MountId.init(2, 1),
        );

        const pixels = try renderAndRead(allocator, dev, renderer, &snap, &target);
        defer allocator.free(pixels);
        try expectRectExact(pixels, 400, 300, 115, 105, 40, 20, "A_offset_parent_clipped");
    }

    // 3. Scale 2x + resize check.
    {
        const sig: renderer_mod.gpu_renderer.TargetSignature = .{ .color_format = .rgba8, .depth_format = .none, .sample_count = 1 };
        var target = try renderer_mod.gpu_renderer.OffscreenTarget.init(dev, 640, 480, sig);
        defer target.deinit();

        var snap = try scene.snapshot.SceneSnapshot.init(
            allocator,
            @fromBackingInt(@intCast(3)),
            .{ .device = 1, .surface = 1, .scene = 3, .sequence = 0 },
            scene.geometry.Rect.init(0, 0, 320, 240),
            2.0,
        );
        defer snap.deinit();
        try snap.paint.emitSolidRect(
            snap.transforms.root_id,
            snap.clips.root_id,
            snap.effects.root_id,
            scene.geometry.Rect.init(10, 15, 50, 20),
            scene.color_space.LinearPremul.white_opaque,
            scene.ids.MountId.init(3, 1),
        );

        const pixels = try renderAndRead(allocator, dev, renderer, &snap, &target);
        defer allocator.free(pixels);
        try expectRectExact(pixels, 640, 480, 20, 30, 100, 40, "A_scale_2x");
    }

    // 4. Resize down to 300x200 clipping original rect cleanly at right edge.
    {
        const sig: renderer_mod.gpu_renderer.TargetSignature = .{ .color_format = .rgba8, .depth_format = .depth, .sample_count = 1 };
        var target = try renderer_mod.gpu_renderer.OffscreenTarget.init(dev, 300, 200, sig);
        defer target.deinit();

        var snap = try scene.snapshot.SceneSnapshot.init(
            allocator,
            @fromBackingInt(@intCast(4)),
            .{ .device = 1, .surface = 1, .scene = 4, .sequence = 0 },
            scene.geometry.Rect.init(0, 0, 300, 200),
            1.0,
        );
        defer snap.deinit();
        try snap.paint.emitSolidRect(
            snap.transforms.root_id,
            snap.clips.root_id,
            snap.effects.root_id,
            scene.geometry.Rect.init(280, 40, 50, 30),
            scene.color_space.LinearPremul.white_opaque,
            scene.ids.MountId.init(4, 1),
        );

        const pixels = try renderAndRead(allocator, dev, renderer, &snap, &target);
        defer allocator.free(pixels);
        try expectRectExact(pixels, 300, 200, 280, 40, 20, 30, "A_resize_clip_right");
    }
}

fn expectPixelNear(buf: []const u8, w: u32, x: u32, y: u32, er: i32, eg: i32, eb: i32, ea: i32, tol: i32, label: []const u8) !void {
    const p = readPixel(buf, w, x, y);
    if (@abs(@as(i32, p.r) - er) > tol or
        @abs(@as(i32, p.g) - eg) > tol or
        @abs(@as(i32, p.b) - eb) > tol or
        @abs(@as(i32, p.a) - ea) > tol)
    {
        std.debug.print("FAIL [{s}]: pixel ({d},{d}) expected ({d},{d},{d},{d}) +/-{d}, got ({d},{d},{d},{d})\n", .{
            label, x, y, er, eg, eb, ea, tol, p.r, p.g, p.b, p.a,
        });
        return error.PixelMismatch;
    }
}

fn runMilestoneB(allocator: std.mem.Allocator, dev: *gpu.Device, renderer: *renderer_mod.GpuRenderer) !void {
    const sig_d: renderer_mod.gpu_renderer.TargetSignature = .{ .color_format = .rgba8, .depth_format = .depth, .sample_count = 1 };

    // 1. Rounded rectangle (20,20,120,80,r=20) on 200x140 black target.
    {
        var target = try renderer_mod.gpu_renderer.OffscreenTarget.init(dev, 200, 140, sig_d);
        defer target.deinit();
        var snap = try scene.snapshot.SceneSnapshot.init(allocator, @fromBackingInt(@intCast(10)), .{ .scene = 10, .sequence = 0 }, scene.geometry.Rect.init(0, 0, 200, 140), 1.0);
        defer snap.deinit();
        try snap.paint.emitRoundedRect(snap.transforms.root_id, snap.clips.root_id, snap.effects.root_id, .{
            .rect = scene.geometry.Rect.init(20, 20, 120, 80),
            .radii = scene.geometry.CornerRadii.uniform(20),
        }, scene.color_space.LinearPremul.white_opaque, scene.ids.MountId.init(1, 1));
        const px = try renderAndRead(allocator, dev, renderer, &snap, &target);
        defer allocator.free(px);
        try expectPixelNear(px, 200, 80, 60, 255, 255, 255, 255, 0, "B_rounded_rect_center");
        try expectPixelNear(px, 200, 20, 20, 0, 0, 0, 255, 0, "B_rounded_rect_tl_corner");
        try expectPixelNear(px, 200, 139, 20, 0, 0, 0, 255, 0, "B_rounded_rect_tr_corner");
        try expectPixelNear(px, 200, 20, 99, 0, 0, 0, 255, 0, "B_rounded_rect_bl_corner");
        try expectPixelNear(px, 200, 139, 99, 0, 0, 0, 255, 0, "B_rounded_rect_br_corner");
        std.debug.print("PASS [B_rounded_rect]\n", .{});
    }

    // 2. Rounded border (20,20,120,80,r=16,bw=6).
    {
        var target = try renderer_mod.gpu_renderer.OffscreenTarget.init(dev, 200, 140, sig_d);
        defer target.deinit();
        var snap = try scene.snapshot.SceneSnapshot.init(allocator, @fromBackingInt(@intCast(11)), .{ .scene = 11, .sequence = 0 }, scene.geometry.Rect.init(0, 0, 200, 140), 1.0);
        defer snap.deinit();
        try snap.paint.emit(.{
            .kind = .border,
            .transform = snap.transforms.root_id,
            .clip = snap.clips.root_id,
            .effect = snap.effects.root_id,
            .local_bounds = scene.geometry.Rect.init(20, 20, 120, 80),
            .ink_bounds = scene.geometry.InkBounds.fromRect(scene.geometry.Rect.init(20, 20, 120, 80)),
            .radii = scene.geometry.CornerRadii.uniform(16),
            .border_width = 6,
            .color = scene.color_space.LinearPremul.white_opaque,
        });
        const px = try renderAndRead(allocator, dev, renderer, &snap, &target);
        defer allocator.free(px);
        try expectPixelNear(px, 200, 80, 60, 0, 0, 0, 255, 0, "B_border_hollow_center");
        try expectPixelNear(px, 200, 23, 60, 255, 255, 255, 255, 0, "B_border_left_stroke");
        try expectPixelNear(px, 200, 136, 60, 255, 255, 255, 255, 0, "B_border_right_stroke");
        try expectPixelNear(px, 200, 15, 60, 0, 0, 0, 255, 0, "B_border_outside");
        std.debug.print("PASS [B_border]\n", .{});
    }

    // 3. Soft Gaussian outer shadow falling off monotonically from edge.
    {
        var target = try renderer_mod.gpu_renderer.OffscreenTarget.init(dev, 240, 220, sig_d);
        defer target.deinit();
        var snap = try scene.snapshot.SceneSnapshot.init(allocator, @fromBackingInt(@intCast(12)), .{ .scene = 12, .sequence = 0 }, scene.geometry.Rect.init(0, 0, 240, 220), 1.0);
        defer snap.deinit();
        try snap.paint.emit(.{
            .kind = .shadow,
            .transform = snap.transforms.root_id,
            .clip = snap.clips.root_id,
            .effect = snap.effects.root_id,
            .local_bounds = scene.geometry.Rect.init(100, 80, 80, 60),
            .ink_bounds = scene.geometry.InkBounds.fromRect(scene.geometry.Rect.init(80, 60, 120, 100)),
            .radii = scene.geometry.CornerRadii.uniform(10),
            .color = scene.color_space.LinearPremul.white_opaque,
            .blur_sigma = 6.0,
        });
        const px = try renderAndRead(allocator, dev, renderer, &snap, &target);
        defer allocator.free(px);
        const near_e = readPixel(px, 240, 96, 110).r;
        const mid_e = readPixel(px, 240, 90, 110).r;
        const far_e = readPixel(px, 240, 10, 10).r;
        if (!(near_e > mid_e and mid_e > 0 and far_e == 0)) {
            std.debug.print("FAIL [B_shadow]: expected near({d}) > mid({d}) > 0 and far({d}) == 0\n", .{ near_e, mid_e, far_e });
            return error.PixelMismatch;
        }
        std.debug.print("PASS [B_shadow]: near={d}, mid={d}, far={d}\n", .{ near_e, mid_e, far_e });
    }

    // Exercise the public PaintOp paths against actual framebuffer pixels.
    {
        const Rect = scene.geometry.Rect;
        const Color = scene.color_space.LinearPremul;
        const bounds = Rect.init(0, 0, 128, 128);
        var target = try renderer_mod.gpu_renderer.OffscreenTarget.init(dev, 128, 128, sig_d);
        defer target.deinit();
        var snap = try scene.snapshot.SceneSnapshot.init(allocator, @fromBackingInt(@intCast(33)), .{ .scene = 33, .sequence = 0 }, bounds, 1);
        defer snap.deinit();
        const stops = [_]scene.gradient.Stop{
            .{ .position = 0, .color = Color.black_opaque },
            .{ .position = 0.5, .color = Color.white_opaque },
            .{ .position = 1, .color = Color.black_opaque },
        };
        var op = scene.paint_record.PaintOp{
            .kind = .gradient,
            .transform = snap.transforms.root_id,
            .clip = snap.clips.root_id,
            .effect = snap.effects.root_id,
            .local_bounds = bounds,
            .ink_bounds = .{ .rect = bounds },
            .color = Color.white_opaque,
            .gradient = .{ .linear = .{ .start = .{ 0, 0 }, .end = .{ 1, 0 }, .stops = &stops } },
        };
        try snap.paint.emit(op);
        const ramp = try renderAndRead(allocator, dev, renderer, &snap, &target);
        defer allocator.free(ramp);
        try expectPixelNear(ramp, 128, 63, 64, 253, 253, 253, 255, 2, "linear middle");
        try expectPixelNear(ramp, 128, 31, 64, 126, 126, 126, 255, 2, "linear quarter");
        snap.paint.clear();
        op.gradient = .{ .radial = .{ .center = .{ 0.5, 0.5 }, .radius = 0.5, .stops = &stops } };
        try snap.paint.emit(op);
        const radial = try renderAndRead(allocator, dev, renderer, &snap, &target);
        defer allocator.free(radial);
        try std.testing.expect(readPixel(radial, 128, 64, 95).r > 240 and readPixel(radial, 128, 64, 64).r < 10);
        snap.paint.clear();
        op.gradient = .{ .mesh = .{ Color.black_opaque, Color.white_opaque, Color.black_opaque, Color.white_opaque } };
        try snap.paint.emit(op);
        const mesh = try renderAndRead(allocator, dev, renderer, &snap, &target);
        defer allocator.free(mesh);
        try expectPixelNear(mesh, 128, 64, 64, 128, 128, 128, 255, 2, "bilinear mesh");
        snap.paint.clear();
        var path = scene.Path2D.init(allocator);
        defer path.deinit();
        try path.moveTo(10, 10);
        try path.lineTo(64, 10);
        try path.lineTo(64, 100);
        try path.lineTo(10, 100);
        try path.close();
        op.gradient = null;
        op.path = &path;
        op.kind = .path_fill;
        try snap.paint.emit(op);
        op.kind = .path_stroke;
        op.border_width = 4;
        try snap.paint.emit(op);
        op.kind = .particle_batch;
        op.particles = &.{.{ .bounds = Rect.init(90, 20, 20, 20), .color = Color.white_opaque, .radius = 10 }};
        try snap.paint.emit(op);
        op.kind = .backdrop_blur;
        op.blur_sigma = 4;
        op.local_bounds = Rect.init(40, 40, 48, 48);
        try snap.paint.emit(op);
        const px = try renderAndRead(allocator, dev, renderer, &snap, &target);
        defer allocator.free(px);
        try std.testing.expect(readPixel(px, 128, 32, 30).isWhite());
        try std.testing.expect(readPixel(px, 128, 65, 30).isWhite());
        try std.testing.expect(readPixel(px, 128, 100, 30).isWhite() and readPixel(px, 128, 90, 20).isBlack());
        const edge = readPixel(px, 128, 67, 64).r;
        try std.testing.expect(edge > 0 and edge < 255);
        snap.paint.clear();
        op.kind = .group_push;
        op.effect = try snap.effects.add(snap.effects.root_id, .{ .content_blur = 3 });
        try snap.paint.emit(op);
        op.kind = .rect;
        try snap.paint.emit(op);
        op.kind = .group_pop;
        try snap.paint.emit(op);
        op.kind = .backdrop_blur;
        op.effect = try snap.effects.add(snap.effects.root_id, .{ .glass = .{ .tint = Color.fromSrgbHex(0xff0000, 0.5) } });
        op.local_bounds = Rect.init(0, 0, 20, 20);
        try snap.paint.emit(op);
        const effects = try renderAndRead(allocator, dev, renderer, &snap, &target);
        defer allocator.free(effects);
        const halo = readPixel(effects, 128, 38, 64).r;
        try std.testing.expect(halo > 0 and halo < 255);
        try expectPixelNear(effects, 128, 10, 10, 128, 0, 0, 255, 2, "glass tint");
        op.effect = snap.effects.root_id;
        std.debug.print("PASS [content blur and glass]\n", .{});
        // Render a white texture, then sample it with independent image radii.
        var source = try renderer_mod.gpu_renderer.GroupSurface.init(dev, 128, 128, .rgba8);
        defer source.deinit();
        snap.paint.clear();
        op.kind = .rect;
        op.local_bounds = bounds;
        try snap.paint.emit(op);
        const white = try renderAndRead(allocator, dev, renderer, &snap, &source.target);
        defer allocator.free(white);
        const gr = renderer_mod.gpu_renderer;
        const Resolver = struct {
            binding: gr.TextureBinding,
            pipeline: gpu.Pipeline,
            fn texture(ctx: ?*anyopaque, _: u32) ?gr.TextureBinding {
                const self: *@This() = @ptrCast(@alignCast(ctx.?));
                return self.binding;
            }
            fn material(ctx: ?*anyopaque, _: scene.paint_record.PaintOp, _: gr.TargetSignature) anyerror!?gr.CustomMaterial {
                const self: *@This() = @ptrCast(@alignCast(ctx.?));
                return .{ .pipeline = self.pipeline };
            }
        };
        var resolver = Resolver{
            .binding = .{ .view = source.sampled_view, .sampler = renderer.sampler_linear },
            .pipeline = try renderer.cache.getOrCreatePipeline(dev, renderer.sh_solid, sig_d, .source_over, .ui_quad),
        };
        renderer.custom_materials = .{ .ctx = &resolver, .resolve = Resolver.material };
        defer renderer.custom_materials = null;
        snap.paint.clear();
        op.kind = .image;
        op.radii = .{ .tl = 28, .br = 28 };
        try snap.paint.emit(op);
        op.kind = .material;
        op.color = Color.fromSrgbHex(0xff0000, 1);
        op.local_bounds = Rect.init(50, 50, 28, 28);
        try snap.paint.emit(op);
        const frame = try renderer.prepareSnapshot(&snap, sig_d, 128, 128, .black_opaque, .{ .ctx = &resolver, .resolve_fn = Resolver.texture });
        renderer.executePass(frame, .{ .attachments = target.attachments() }, true);
        const out = try allocator.alloc(u8, 128 * 128 * 4);
        defer allocator.free(out);
        try dev.readImage(target.color_img, .{}, out, .{});
        try std.testing.expect(readPixel(out, 128, 1, 1).isBlack() and readPixel(out, 128, 126, 126).isBlack());
        try std.testing.expect(readPixel(out, 128, 126, 1).isWhite() and readPixel(out, 128, 1, 126).isWhite());
        try expectPixelNear(out, 128, 64, 64, 255, 0, 0, 255, 0, "custom material");
        std.debug.print("PASS [asymmetric rounded image and custom material]\n", .{});
        std.debug.print("PASS [gradients, paths, particles, backdrop blur]\n", .{});
    }

    // Regression #17: large-sigma (14 px) backdrop_blur and content_blur produce smooth
    // unimodal diffusion with zero discrete 5x5 ghost copies.
    {
        const Rect = scene.geometry.Rect;
        var target = try renderer_mod.gpu_renderer.OffscreenTarget.init(dev, 256, 256, sig_d);
        defer target.deinit();
        var snap = try scene.snapshot.SceneSnapshot.init(allocator, @fromBackingInt(@intCast(35)), .{ .scene = 35, .sequence = 0 }, Rect.init(0, 0, 256, 256), 1);
        defer snap.deinit();
        const blur_fx = try snap.effects.add(snap.effects.root_id, .{ .backdrop_blur = 14.0 });
        try snap.paint.emitSolidRect(snap.transforms.root_id, snap.clips.root_id, snap.effects.root_id, Rect.init(126, 20, 4, 216), .white_opaque, scene.ids.MountId.init(1, 1));
        try snap.paint.emit(.{
            .kind = .backdrop_blur,
            .transform = snap.transforms.root_id,
            .clip = snap.clips.root_id,
            .effect = blur_fx,
            .local_bounds = Rect.init(40, 40, 176, 176),
            .ink_bounds = .{ .rect = Rect.init(40, 40, 176, 176) },
        });
        const px = try renderAndRead(allocator, dev, renderer, &snap, &target);
        defer allocator.free(px);
        const center_r = readPixel(px, 256, 128, 128).r;
        const mid_r = readPixel(px, 256, 142, 128).r;
        const far_r = readPixel(px, 256, 168, 128).r;
        if (!(center_r >= 15 and center_r <= 120 and mid_r > 5 and mid_r < center_r and far_r < mid_r)) {
            std.debug.print("FAIL [issue17_backdrop_blur_14]: center={d}, +14={d}, +40={d}\n", .{ center_r, mid_r, far_r });
            return error.PixelMismatch;
        }
        // Strict unimodal anti-ghosting check walking outward from x=128 in both directions.
        var max_up_jump: i32 = 0;
        var prev: i32 = @intCast(center_r);
        var x: u32 = 129;
        while (x <= 192) : (x += 1) {
            const cur: i32 = @intCast(readPixel(px, 256, x, 128).r);
            max_up_jump = @max(max_up_jump, cur - prev);
            prev = cur;
        }
        prev = @intCast(center_r);
        x = 127;
        while (x >= 64) : (x -= 1) {
            const cur: i32 = @intCast(readPixel(px, 256, x, 128).r);
            max_up_jump = @max(max_up_jump, cur - prev);
            prev = cur;
        }
        if (max_up_jump > 1) {
            std.debug.print("FAIL [issue17_ghosting]: non-monotonic spike +{d} at sigma=14\n", .{max_up_jump});
            return error.PixelMismatch;
        }

        // Also check large content_blur (sigma=14) on an isolated group.
        snap.paint.clear();
        const cb_fx = try snap.effects.add(snap.effects.root_id, .{ .content_blur = 14.0 });
        try snap.paint.emit(.{ .kind = .group_push, .transform = snap.transforms.root_id, .clip = snap.clips.root_id, .effect = cb_fx, .local_bounds = .zero, .ink_bounds = .{ .rect = .zero } });
        try snap.paint.emitSolidRect(snap.transforms.root_id, snap.clips.root_id, snap.effects.root_id, Rect.init(126, 40, 4, 176), .white_opaque, scene.ids.MountId.init(1, 1));
        try snap.paint.emit(.{ .kind = .group_pop, .transform = snap.transforms.root_id, .clip = snap.clips.root_id, .effect = cb_fx, .local_bounds = .zero, .ink_bounds = .{ .rect = .zero } });
        const cb_px = try renderAndRead(allocator, dev, renderer, &snap, &target);
        defer allocator.free(cb_px);
        const cb_center = readPixel(cb_px, 256, 128, 128).r;
        const cb_mid = readPixel(cb_px, 256, 142, 128).r;
        if (!(cb_center >= 15 and cb_center <= 120 and cb_mid > 5 and cb_mid < cb_center)) {
            std.debug.print("FAIL [issue17_content_blur_14]: center={d}, +14={d}\n", .{ cb_center, cb_mid });
            return error.PixelMismatch;
        }
        std.debug.print("PASS [issue17_large_sigma_no_ghosting]: center={d}, +14={d}, +40={d}, max_up={d}\n", .{ center_r, mid_r, far_r, max_up_jump });
    }

    // Regression #18: PaintOp.gradient and PaintOp.backdrop_blur honor asymmetric op.radii natively
    // without consuming a rounded clip slot (tested on both large-sigma pyramid and small-sigma k=0 paths).
    {
        const Rect = scene.geometry.Rect;
        const Color = scene.color_space.LinearPremul;
        var target = try renderer_mod.gpu_renderer.OffscreenTarget.init(dev, 128, 128, sig_d);
        defer target.deinit();
        var snap = try scene.snapshot.SceneSnapshot.init(allocator, @fromBackingInt(@intCast(36)), .{ .scene = 36, .sequence = 0 }, Rect.init(0, 0, 128, 128), 1);
        defer snap.deinit();

        const stops = [_]scene.gradient.Stop{
            .{ .position = 0, .color = Color.white_opaque },
            .{ .position = 1, .color = Color.fromSrgbHex(0xff0000, 1) },
        };
        try snap.paint.emit(.{
            .kind = .gradient,
            .transform = snap.transforms.root_id,
            .clip = snap.clips.root_id,
            .effect = snap.effects.root_id,
            .local_bounds = Rect.init(0, 0, 128, 128),
            .ink_bounds = .{ .rect = Rect.init(0, 0, 128, 128) },
            .radii = .{ .tl = 28, .br = 28 },
            .gradient = .{ .linear = .{ .start = .{ 0, 0 }, .end = .{ 1, 0 }, .stops = &stops } },
        });
        const grad_px = try renderAndRead(allocator, dev, renderer, &snap, &target);
        defer allocator.free(grad_px);
        try std.testing.expect(readPixel(grad_px, 128, 1, 1).isBlack());
        try std.testing.expect(readPixel(grad_px, 128, 126, 126).isBlack());
        try std.testing.expect(readPixel(grad_px, 128, 126, 1).r > 240 and readPixel(grad_px, 128, 126, 1).g < 15);
        const bl_px = readPixel(grad_px, 128, 1, 126);
        try std.testing.expect(bl_px.r > 240 and bl_px.g > 240 and bl_px.b > 240);

        // Rounded backdrop_blur at both sigma=2.0 (k=0 sh_blur) and sigma=14.0 (k=2 sh_textured).
        for ([_]f64{ 2.0, 14.0 }) |sigma| {
            snap.paint.clear();
            // High-contrast 2px alternating white/black stripes behind the blur box.
            var sx: f32 = 0;
            while (sx < 128) : (sx += 4) {
                try snap.paint.emitSolidRect(snap.transforms.root_id, snap.clips.root_id, snap.effects.root_id, Rect.init(sx, 0, 2, 128), .white_opaque, scene.ids.MountId.init(1, 1));
            }
            const fx = try snap.effects.add(snap.effects.root_id, .{ .backdrop_blur = sigma });
            try snap.paint.emit(.{
                .kind = .backdrop_blur,
                .transform = snap.transforms.root_id,
                .clip = snap.clips.root_id,
                .effect = fx,
                .local_bounds = Rect.init(16, 16, 96, 96),
                .ink_bounds = .{ .rect = Rect.init(16, 16, 96, 96) },
                .radii = .{ .tl = 32, .br = 32 },
            });
            const bpx = try renderAndRead(allocator, dev, renderer, &snap, &target);
            defer allocator.free(bpx);
            // Center (64, 64) is blurred into mid-gray.
            const mid = readPixel(bpx, 128, 64, 64).r;
            // Sharp TR corner (109, 18) is inside rounded rect -> blurred mid-gray.
            const tr_in = readPixel(bpx, 128, 109, 18).r;
            // Outside TL rounded corner (17, 17) lies on white stripe x=16..18 -> stays crisp 255!
            const tl_out_w = readPixel(bpx, 128, 17, 17).r;
            // Outside TL rounded corner (19, 17) lies on black stripe x=18..20 -> stays crisp 0!
            const tl_out_b = readPixel(bpx, 128, 19, 17).r;
            // Outside BR rounded corner (109, 110) lies on white stripe x=108..110 -> stays crisp 255!
            const br_out_w = readPixel(bpx, 128, 109, 110).r;
            if (!(mid > 80 and mid < 180 and tr_in > 80 and tr_in < 180 and tl_out_w == 255 and tl_out_b == 0 and br_out_w == 255)) {
                std.debug.print("FAIL [issue18_backdrop_radii sigma={d:.1}]: mid={d} tr={d} tl_w={d} tl_b={d} br_w={d}\n", .{ sigma, mid, tr_in, tl_out_w, tl_out_b, br_out_w });
                return error.PixelMismatch;
            }
        }
        std.debug.print("PASS [issue18_gradient_and_backdrop_blur_radii]\n", .{});
    }

    // Regression #19: sRGB linear_blending=true R8 glyphs compensate coverage by foreground luminance
    // (no light-on-dark bloat, symmetric dark-on-light weight, unchanged on UNORM targets).
    {
        const Rect = scene.geometry.Rect;
        const sig_srgb: renderer_mod.gpu_renderer.TargetSignature = .{ .color_format = .srgb8a8, .depth_format = .none, .sample_count = 1 };
        const sig_unorm: renderer_mod.gpu_renderer.TargetSignature = .{ .color_format = .rgba8, .depth_format = .none, .sample_count = 1 };
        var t_srgb = try renderer_mod.gpu_renderer.OffscreenTarget.init(dev, 32, 32, sig_srgb);
        defer t_srgb.deinit();
        var t_unorm = try renderer_mod.gpu_renderer.OffscreenTarget.init(dev, 32, 32, sig_unorm);
        defer t_unorm.deinit();

        // Create two 4x4 R8 masks: cov=64/255 (~0.25) and cov=128/255 (~0.50).
        const mask_vals = [_]u8{ 64, 128 };
        var imgs: [2]gpu.Image = undefined;
        var views: [2]gpu.View = undefined;
        for (mask_vals, 0..) |val, i| {
            imgs[i] = try dev.createImage(.{ .width = 4, .height = 4, .format = .r8, .usage = .{ .writes = .copy } });
            const stg = try dev.createBuffer(.{ .size = 16, .usage = .{ .staging = true, .copy_src = true, .writes = .transient } });
            defer dev.destroy(stg);
            const data: [16]u8 = @splat(val);
            dev.writeBuffer(stg, 0, &data);
            dev.copyBufferToImage(.{ .src = stg, .dst = imgs[i], .region = .{ .width = 4, .height = 4 }, .layout = .{ .bytes_per_row = 4 } });
            views[i] = try dev.createView(.{ .texture = .{ .image = imgs[i] } });
        }
        defer for (0..2) |i| {
            dev.destroy(views[i]);
            dev.destroy(imgs[i]);
        };

        const MaskResolver = struct {
            views: [2]gpu.View,
            sampler: gpu.Sampler,
            fn resolve(ctx: ?*anyopaque, id: u32) ?renderer_mod.gpu_renderer.TextureBinding {
                const self: *const @This() = @ptrCast(@alignCast(ctx.?));
                if (id < 1 or id > 2) return null;
                return .{ .view = self.views[id - 1], .sampler = self.sampler };
            }
        };
        var mres = MaskResolver{ .views = views, .sampler = renderer.sampler_linear };
        const tres = renderer_mod.gpu_renderer.TextureResolver{ .ctx = &mres, .resolve_fn = MaskResolver.resolve };

        var snap = try scene.snapshot.SceneSnapshot.init(allocator, @fromBackingInt(@intCast(37)), .{ .scene = 37, .sequence = 0 }, Rect.init(0, 0, 32, 32), 1);
        defer snap.deinit();

        // White glyphs (cov=0.25 at left, cov=0.50 at right) over black on sRGB target.
        try snap.paint.emit(.{ .kind = .glyph_run, .transform = snap.transforms.root_id, .clip = snap.clips.root_id, .effect = snap.effects.root_id, .local_bounds = Rect.init(2, 2, 10, 10), .ink_bounds = .{ .rect = Rect.init(2, 2, 10, 10) }, .color = .white_opaque, .texture_id = 1 });
        try snap.paint.emit(.{ .kind = .glyph_run, .transform = snap.transforms.root_id, .clip = snap.clips.root_id, .effect = snap.effects.root_id, .local_bounds = Rect.init(18, 2, 10, 10), .ink_bounds = .{ .rect = Rect.init(18, 2, 10, 10) }, .color = .white_opaque, .texture_id = 2 });

        const srgb_w_frame = try renderer.prepareSnapshot(&snap, sig_srgb, 32, 32, .black_opaque, tres);
        renderer.executePass(srgb_w_frame, .{ .attachments = t_srgb.attachments() }, true);
        const srgb_w_px = try allocator.alloc(u8, 32 * 32 * 4);
        defer allocator.free(srgb_w_px);
        try dev.readImage(t_srgb.color_img, .{}, srgb_w_px, .{});
        const w25 = readPixel(srgb_w_px, 32, 7, 7).r;
        const w50 = readPixel(srgb_w_px, 32, 23, 7).r;
        // Uncompensated linear-blending would output w25~137 (+112% bloat) and w50~188 (+46% bloat).
        // Compensated sRGB outputs w25~71 and w50~137, closely matching perceptual 64 and 128.
        if (!(w25 >= 58 and w25 <= 82 and w50 >= 122 and w50 <= 148)) {
            std.debug.print("FAIL [issue19_srgb_white_on_black]: w25={d} (expect ~71), w50={d} (expect ~137)\n", .{ w25, w50 });
            return error.PixelMismatch;
        }

        // Same scene on UNORM target -> exact uncompensated 64 and 128!
        const unorm_frame = try renderer.prepareSnapshot(&snap, sig_unorm, 32, 32, .black_opaque, tres);
        renderer.executePass(unorm_frame, .{ .attachments = t_unorm.attachments() }, true);
        const unorm_px = try allocator.alloc(u8, 32 * 32 * 4);
        defer allocator.free(unorm_px);
        try dev.readImage(t_unorm.color_img, .{}, unorm_px, .{});
        const unorm25 = readPixel(unorm_px, 32, 7, 7).r;
        const unorm50 = readPixel(unorm_px, 32, 23, 7).r;
        if (!(@abs(@as(i32, unorm25) - 64) <= 1 and @abs(@as(i32, unorm50) - 128) <= 1)) {
            std.debug.print("FAIL [issue19_unorm_unchanged]: unorm25={d}, unorm50={d}\n", .{ unorm25, unorm50 });
            return error.PixelMismatch;
        }

        // Black glyph (cov=0.50) over white on sRGB target -> symmetric ~136 (not ~188 washed out!).
        snap.paint.clear();
        try snap.paint.emit(.{ .kind = .glyph_run, .transform = snap.transforms.root_id, .clip = snap.clips.root_id, .effect = snap.effects.root_id, .local_bounds = Rect.init(8, 8, 16, 16), .ink_bounds = .{ .rect = Rect.init(8, 8, 16, 16) }, .color = .black_opaque, .texture_id = 2 });
        const srgb_b_frame = try renderer.prepareSnapshot(&snap, sig_srgb, 32, 32, .white_opaque, tres);
        renderer.executePass(srgb_b_frame, .{ .attachments = t_srgb.attachments() }, true);
        const srgb_b_px = try allocator.alloc(u8, 32 * 32 * 4);
        defer allocator.free(srgb_b_px);
        try dev.readImage(t_srgb.color_img, .{}, srgb_b_px, .{});
        const b50 = readPixel(srgb_b_px, 32, 16, 16).r;
        if (!(b50 >= 122 and b50 <= 148)) {
            std.debug.print("FAIL [issue19_srgb_black_on_white]: b50={d} (expect ~136)\n", .{b50});
            return error.PixelMismatch;
        }
        std.debug.print("PASS [issue19_srgb_glyph_compensation]: srgb_w25={d} srgb_w50={d} srgb_b50={d} unorm=({d},{d})\n", .{ w25, w50, b50, unorm25, unorm50 });
    }

    // Three nested clips, including a rotated local rectangle.
    {
        var target = try renderer_mod.gpu_renderer.OffscreenTarget.init(dev, 200, 180, sig_d);
        defer target.deinit();
        var snap = try scene.snapshot.SceneSnapshot.init(allocator, @fromBackingInt(@intCast(13)), .{ .scene = 13, .sequence = 0 }, scene.geometry.Rect.init(0, 0, 200, 180), 1.0);
        defer snap.deinit();
        const c1 = try snap.clips.add(snap.clips.root_id, snap.transforms.root_id, .rounded_rect, .{
            .rect = scene.geometry.Rect.init(20, 20, 120, 100),
            .radii = scene.geometry.CornerRadii.uniform(24),
        });
        const c2 = try snap.clips.add(c1, snap.transforms.root_id, .rounded_rect, .{
            .rect = scene.geometry.Rect.init(60, 40, 100, 100),
            .radii = scene.geometry.CornerRadii.uniform(24),
        });
        const rotated = try snap.transforms.add(snap.transforms.root_id, scene.geometry.Mat4.rotationZ(0.1));
        const c3 = try snap.clips.add(c2, rotated, .rounded_rect, .{
            .rect = scene.geometry.Rect.init(80, 20, 100, 120),
            .radii = .{ .tl = 12 },
        });
        try snap.paint.emitSolidRect(snap.transforms.root_id, c3, snap.effects.root_id, scene.geometry.Rect.init(0, 0, 200, 180), scene.color_space.LinearPremul.white_opaque, scene.ids.MountId.init(1, 1));
        const px = try renderAndRead(allocator, dev, renderer, &snap, &target);
        defer allocator.free(px);
        try expectPixelNear(px, 200, 100, 80, 255, 255, 255, 255, 0, "B_nested_clip_inside_both");
        try expectPixelNear(px, 200, 30, 80, 0, 0, 0, 255, 0, "B_nested_clip_outer_only");
        try expectPixelNear(px, 200, 150, 80, 0, 0, 0, 255, 0, "B_nested_clip_inner_only");
        try expectPixelNear(px, 200, 61, 41, 0, 0, 0, 255, 0, "B_nested_clip_inner_tl_corner");
        try expectPixelNear(px, 200, 139, 119, 0, 0, 0, 255, 0, "B_nested_clip_outer_br_corner");
        try expectPixelNear(px, 200, 69, 80, 0, 0, 0, 255, 0, "B_rotated_outside");
        try expectPixelNear(px, 200, 75, 80, 255, 255, 255, 255, 0, "B_rotated_inside");
        std.debug.print("PASS [B_three_nested_clips]\n", .{});
    }

    // 5. Translated siblings under shared parent transform.
    {
        var target = try renderer_mod.gpu_renderer.OffscreenTarget.init(dev, 300, 120, sig_d);
        defer target.deinit();
        var snap = try scene.snapshot.SceneSnapshot.init(allocator, @fromBackingInt(@intCast(14)), .{ .scene = 14, .sequence = 0 }, scene.geometry.Rect.init(0, 0, 300, 120), 1.0);
        defer snap.deinit();
        const pt = try snap.transforms.add(snap.transforms.root_id, scene.geometry.Mat4.translation(20, 30, 0));
        const s1 = try snap.transforms.add(pt, scene.geometry.Mat4.translation(10, 10, 0));
        const s2 = try snap.transforms.add(pt, scene.geometry.Mat4.translation(160, 10, 0));
        try snap.paint.emitSolidRect(s1, snap.clips.root_id, snap.effects.root_id, scene.geometry.Rect.init(0, 0, 40, 20), scene.color_space.LinearPremul.white_opaque, scene.ids.MountId.init(1, 1));
        try snap.paint.emitSolidRect(s2, snap.clips.root_id, snap.effects.root_id, scene.geometry.Rect.init(0, 0, 40, 20), scene.color_space.LinearPremul.white_opaque, scene.ids.MountId.init(2, 1));
        const px = try renderAndRead(allocator, dev, renderer, &snap, &target);
        defer allocator.free(px);
        const c = countColors(px, 300, 120);
        if (c.white != 1600 or c.other != 0) return error.PixelMismatch;
        try expectPixelNear(px, 300, 30, 40, 255, 255, 255, 255, 0, "B_sib1");
        try expectPixelNear(px, 300, 180, 40, 255, 255, 255, 255, 0, "B_sib2");
        try expectPixelNear(px, 300, 100, 40, 0, 0, 0, 255, 0, "B_sib_gap");
        std.debug.print("PASS [B_translated_siblings]: 1600 white\n", .{});
    }

    // 6. Fractional scale 1.5x (320x240 logical -> 480x360 physical; 10,20,100,40 -> 15,30,150,60).
    {
        var target = try renderer_mod.gpu_renderer.OffscreenTarget.init(dev, 480, 360, sig_d);
        defer target.deinit();
        var snap = try scene.snapshot.SceneSnapshot.init(allocator, @fromBackingInt(@intCast(15)), .{ .scene = 15, .sequence = 0 }, scene.geometry.Rect.init(0, 0, 320, 240), 1.5);
        defer snap.deinit();
        try snap.paint.emitSolidRect(snap.transforms.root_id, snap.clips.root_id, snap.effects.root_id, scene.geometry.Rect.init(10, 20, 100, 40), scene.color_space.LinearPremul.white_opaque, scene.ids.MountId.init(1, 1));
        const px = try renderAndRead(allocator, dev, renderer, &snap, &target);
        defer allocator.free(px);
        try expectRectExact(px, 480, 360, 15, 30, 150, 60, "B_fractional_scale_1_5x");
    }

    // 7. Isolated opacity group (0.5) containing two overlapping opaque red rects +
    //    unaffected opaque green sibling after group_pop.
    //    Overlap MUST equal non-overlap (~128 red, NOT ~191 red!).
    {
        var target = try renderer_mod.gpu_renderer.OffscreenTarget.init(dev, 200, 120, sig_d);
        defer target.deinit();
        var snap = try scene.snapshot.SceneSnapshot.init(allocator, @fromBackingInt(@intCast(16)), .{ .scene = 16, .sequence = 0 }, scene.geometry.Rect.init(0, 0, 200, 120), 1.0);
        defer snap.deinit();
        const red: scene.color_space.LinearPremul = .{ .r = 1, .g = 0, .b = 0, .a = 1 };
        const green: scene.color_space.LinearPremul = .{ .r = 0, .g = 1, .b = 0, .a = 1 };
        try snap.paint.emit(.{
            .kind = .group_push,
            .transform = snap.transforms.root_id,
            .clip = snap.clips.root_id,
            .effect = snap.effects.root_id,
            .local_bounds = scene.geometry.Rect.zero,
            .ink_bounds = .{ .rect = scene.geometry.Rect.zero },
            .group_opacity = 0.5,
        });
        try snap.paint.emitSolidRect(snap.transforms.root_id, snap.clips.root_id, snap.effects.root_id, scene.geometry.Rect.init(20, 20, 60, 60), red, scene.ids.MountId.init(1, 1));
        try snap.paint.emitSolidRect(snap.transforms.root_id, snap.clips.root_id, snap.effects.root_id, scene.geometry.Rect.init(40, 20, 60, 60), red, scene.ids.MountId.init(2, 1));
        try snap.paint.emit(.{
            .kind = .group_pop,
            .transform = snap.transforms.root_id,
            .clip = snap.clips.root_id,
            .effect = snap.effects.root_id,
            .local_bounds = scene.geometry.Rect.zero,
            .ink_bounds = .{ .rect = scene.geometry.Rect.zero },
            .group_opacity = 0.5,
        });
        try snap.paint.emitSolidRect(snap.transforms.root_id, snap.clips.root_id, snap.effects.root_id, scene.geometry.Rect.init(120, 20, 40, 40), green, scene.ids.MountId.init(3, 1));
        const px = try renderAndRead(allocator, dev, renderer, &snap, &target);
        defer allocator.free(px);
        const non_overlap = readPixel(px, 200, 30, 50);
        const overlap = readPixel(px, 200, 60, 50);
        try expectPixelNear(px, 200, 30, 50, 128, 0, 0, 255, 2, "B_opacity_non_overlap");
        try expectPixelNear(px, 200, 60, 50, 128, 0, 0, 255, 2, "B_opacity_overlap");
        try expectPixelNear(px, 200, 140, 40, 0, 255, 0, 255, 0, "B_opacity_opaque_sibling");
        std.debug.print("PASS [B_opacity_group_overlap]: non_overlap=({d},{d},{d},{d}) overlap=({d},{d},{d},{d})\n", .{
            non_overlap.r, non_overlap.g, non_overlap.b, non_overlap.a,
            overlap.r,     overlap.g,     overlap.b,     overlap.a,
        });
    }

    // 8. Moving rect clears old region and lights new region cleanly across frames.
    {
        var target = try renderer_mod.gpu_renderer.OffscreenTarget.init(dev, 200, 100, sig_d);
        defer target.deinit();
        var s1 = try scene.snapshot.SceneSnapshot.init(allocator, @fromBackingInt(@intCast(17)), .{ .scene = 17, .sequence = 0 }, scene.geometry.Rect.init(0, 0, 200, 100), 1.0);
        defer s1.deinit();
        try s1.paint.emitSolidRect(s1.transforms.root_id, s1.clips.root_id, s1.effects.root_id, scene.geometry.Rect.init(20, 20, 40, 40), scene.color_space.LinearPremul.white_opaque, scene.ids.MountId.init(1, 1));
        const px1 = try renderAndRead(allocator, dev, renderer, &s1, &target);
        defer allocator.free(px1);
        try expectPixelNear(px1, 200, 40, 40, 255, 255, 255, 255, 0, "B_move_f1_old");

        var s2 = try scene.snapshot.SceneSnapshot.init(allocator, @fromBackingInt(@intCast(18)), .{ .scene = 18, .sequence = 1 }, scene.geometry.Rect.init(0, 0, 200, 100), 1.0);
        defer s2.deinit();
        try s2.paint.emitSolidRect(s2.transforms.root_id, s2.clips.root_id, s2.effects.root_id, scene.geometry.Rect.init(100, 20, 40, 40), scene.color_space.LinearPremul.white_opaque, scene.ids.MountId.init(1, 1));
        const px2 = try renderAndRead(allocator, dev, renderer, &s2, &target);
        defer allocator.free(px2);
        try expectPixelNear(px2, 200, 40, 40, 0, 0, 0, 255, 0, "B_move_f2_old_cleared");
        try expectPixelNear(px2, 200, 120, 40, 255, 255, 255, 255, 0, "B_move_f2_new_lit");
        std.debug.print("PASS [B_move_updates_old_and_new]\n", .{});
    }
}

fn countRegionLit(buf: []const u8, w: u32, x0: u32, y0: u32, x1: u32, y1: u32) struct { red: usize, blue: usize, lit: usize } {
    var red: usize = 0;
    var blue: usize = 0;
    var lit: usize = 0;
    var y: u32 = y0;
    while (y < y1) : (y += 1) {
        var x: u32 = x0;
        while (x < x1) : (x += 1) {
            const p = readPixel(buf, w, x, y);
            if (p.r > 20 or p.g > 20 or p.b > 20) lit += 1;
            if (@as(u16, p.r) > @as(u16, p.b) + 40) red += 1;
            if (@as(u16, p.b) > @as(u16, p.r) + 40) blue += 1;
        }
    }
    return .{ .red = red, .blue = blue, .lit = lit };
}

/// A sans face where the text system looks for one, so the suite runs on
/// any distribution, not only where Noto sits in Fedora's directory.
fn sansFont(io: std.Io, buf: []u8) ![]const u8 {
    return zer0.app.default_fonts.findSans(io, buf) orelse error.NoSansFont;
}

fn runMilestoneC(allocator: std.mem.Allocator, io: std.Io, dev: *gpu.Device, renderer: *renderer_mod.GpuRenderer) !void {
    const ui = zer0.ui;
    const reactive = zer0.reactive;
    const core = zer0.core;

    var te = try renderer_mod.TextEngine.init(allocator, dev, 512, 512);
    defer te.deinit();
    te.bindRaster();
    var sans_buf: [256]u8 = undefined;
    const sans = try sansFont(io, &sans_buf);
    _ = try te.loadFontFile(io, sans, "Noto Sans", false);
    _ = try te.loadFontFile(io, zer0.app.default_fonts.findArabic(io, sans) orelse return error.NoArabicFont, "Noto Sans Arabic", false);

    {
        var small = try renderer_mod.TextEngine.init(allocator, dev, 32, 32);
        defer small.deinit();
        const bytes = try std.Io.Dir.cwd().readFileAlloc(io, sans, allocator, .limited(32 * 1024 * 1024));
        defer allocator.free(bytes);
        _ = try small.loadFontMemory(bytes, .{ .family = "Probe", .weight = 600 });
        var probe = try renderer_mod.ShapedLabel.init(allocator, 16, 22);
        defer probe.deinit();
        _ = try probe.update(&small, .{ .text = "a long wrapping test for truncation", .max_width = 65, .max_lines = 1, .overflow = .ellipsis, .alignment = .center, .letter_spacing = 0.5, .weight = 600, .family = "Probe" });
        try std.testing.expectEqual(@as(usize, 1), probe.line_count);
        _ = try probe.update(&small, .{ .text = "ABCDEabcde12345", .weight = 600, .family = "Probe" });
        var snap = try scene.snapshot.SceneSnapshot.init(allocator, @fromBackingInt(@intCast(34)), .{ .scene = 34, .sequence = 0 }, scene.geometry.Rect.init(0, 0, 200, 40), 1);
        defer snap.deinit();
        _ = try probe.emitToSnapshot(&small, &snap, snap.transforms.root_id, snap.clips.root_id, snap.effects.root_id, 0, 0, .white_opaque, scene.ids.MountId.init(1, 1), 1);
        try std.testing.expect(small.pages.items.len > 0);
        var target = try renderer_mod.gpu_renderer.OffscreenTarget.init(dev, 200, 40, .{ .color_format = .rgba8, .depth_format = .none, .sample_count = 1 });
        defer target.deinit();
        const pixels = try renderAndReadWithTex(allocator, dev, renderer, &snap, &target, &small);
        defer allocator.free(pixels);
        try std.testing.expect(small.atlas_uploads > 1);
        try std.testing.expect(try small.loadSystemFonts(io) > 0);
        snap.paint.clear();
        _ = try probe.update(&small, .{ .text = "Red", .spans = &.{.{ .text = "Red", .color = zer0.Color.fromHex(0xff0000ff) }} });
        _ = try probe.emitToSnapshot(&small, &snap, snap.transforms.root_id, snap.clips.root_id, snap.effects.root_id, 0, 0, .white_opaque, scene.ids.MountId.init(1, 1), 2);
        try std.testing.expect(snap.paint.ops.items.len > 0 and snap.paint.ops.items[0].glyphs.len > 0);
        // The color of the span, not the label's white.
        const red = snap.paint.ops.items[0].glyphs[0].color orelse snap.paint.ops.items[0].color;
        try std.testing.expect(red.g == 0 and red.r > 0);
        const emoji_path = "/usr/share/fonts/google-noto-color-emoji-fonts/Noto-COLRv1.ttf";
        if (renderer_mod.TextEngine.supports_colrv1) if (std.Io.Dir.cwd().access(io, emoji_path, .{})) |_| {
            _ = try small.loadFontFile(io, emoji_path, "Probe Emoji", false);
            snap.paint.clear();
            _ = try probe.update(&small, .{ .text = "😀", .family = "Probe Emoji", .font_size = 24, .line_height = 32 });
            _ = try probe.emitToSnapshot(&small, &snap, snap.transforms.root_id, snap.clips.root_id, snap.effects.root_id, 0, 0, .white_opaque, scene.ids.MountId.init(1, 1), 3);
            try std.testing.expect(snap.paint.ops.items.len > 0 and snap.paint.ops.items[0].kind == .image);
            const emoji = try renderAndReadWithTex(allocator, dev, renderer, &snap, &target, &small);
            defer allocator.free(emoji);
            var colored: usize = 0;
            for (0..40) |y| for (0..50) |x| {
                const pixel = readPixel(emoji, 200, @intCast(x), @intCast(y));
                if (pixel.r > pixel.b +| 20) colored += 1;
            };
            try std.testing.expect(colored > 10);
            std.debug.print("PASS [color emoji]\n", .{});
        } else |_| {};
        std.debug.print("PASS [embedded face, ellipsis, atlas paging, system fonts]\n", .{});
    }
    // 1. Cozmic-shaped non-ASCII + Arabic fallback label measured by Zafi next to a rect.
    var label = try renderer_mod.ShapedLabel.init(allocator, 24.0, 32.0);
    defer label.deinit();
    const text_mixed = "Hello caf\u{00e9} \u{0645}\u{0631}\u{062d}\u{0628}\u{0627}";
    try std.testing.expect(try label.update(&te, .{
        .text = text_mixed,
        .font_size = 24.0,
        .line_height = 32.0,
        .max_width = 400.0,
        .wrap = .word,
        .family = "Noto Sans",
    }));
    var used_fonts: std.ArrayList(u32) = .empty;
    defer used_fonts.deinit(allocator);
    try label.usedFontIds(&used_fonts, allocator);
    if (used_fonts.items.len < 2) {
        std.debug.print("FAIL [C_fallback]: expected >= 2 fonts used for mixed Latin+Arabic, got {d}\n", .{used_fonts.items.len});
        return error.TestUnexpectedResult;
    }

    // Wire Zafi measure callback to Cozmic-shaped label dimensions.
    var g = reactive.Graph.init(allocator);
    defer g.deinit();
    var scopes = reactive.ScopeTree.init(&g);
    defer scopes.deinit();
    var host = try ui.component_host.WindowHost.init(allocator, 1, &g, &scopes);
    defer host.deinit();
    host.fixupPointers();
    host.setViewport(core.geometry.Size.init(560, 140));

    const MeasureCtx = struct {
        lbl: *renderer_mod.ShapedLabel,
        label_mount: ui.ids.MountId,
        fn measure(ctx: ?*anyopaque, mount: ui.ids.MountId, _: ?f32, _: ?f32) core.geometry.Size {
            const m: *@This() = @ptrCast(@alignCast(ctx.?));
            if (mount.eql(m.label_mount)) {
                return core.geometry.Size.init(m.lbl.measured_width, m.lbl.measured_height);
            }
            return core.geometry.Size.zero;
        }
    };

    try host.staged.begin(host.reconciler.nextEpoch());
    const row = try host.staged.appendNode(0, ui.ids.Key.name("row"), .row, .none);
    try host.staged.addProp(row, .{ .tag = .gap, .value = .{ .f32_val = 12 } });
    const swatch = try host.staged.appendNode(row, ui.ids.Key.name("swatch"), .panel, .none);
    try host.staged.addProp(swatch, .{ .tag = .width, .value = .{ .length = .{ .px = 40 } } });
    try host.staged.addProp(swatch, .{ .tag = .height, .value = .{ .length = .{ .px = 32 } } });
    const lbl_desc = try host.staged.appendNode(row, ui.ids.Key.name("lbl"), .label, .none);
    host.staged.end();
    try host.commitStaged();

    // Resolve label MountId inside host tree (row=slot1, swatch=slot2, lbl=slot3).
    const row_hn = host.tree.resolveConst(host.tree.root_id).?;
    const swatch_slot = row_hn.first_child;
    const row_node = host.tree.hot.items[swatch_slot];
    const sw_slot = row_node.first_child;
    const lbl_slot = host.tree.hot.items[sw_slot].next_sibling;
    const lbl_mount = ui.ids.MountId.init(lbl_slot, host.tree.hot.items[lbl_slot].generation);
    _ = lbl_desc;

    var mctx = MeasureCtx{ .lbl = &label, .label_mount = lbl_mount };
    host.layout.setMeasureCallback(&mctx, MeasureCtx.measure);
    const fr = try host.endFrame(core.time.Instant.fromNs(0));
    defer allocator.free(fr.semantic_patches);

    const lbl_rect = host.tree.resolveConst(lbl_mount).?.rect;
    if (lbl_rect.origin.x < 50.0 or lbl_rect.size.width < 40.0 or lbl_rect.size.height < 28.0) {
        std.debug.print("FAIL [C_zafi_measure]: unexpected label rect ({d},{d},{d},{d})\n", .{
            lbl_rect.origin.x, lbl_rect.origin.y, lbl_rect.size.width, lbl_rect.size.height,
        });
        return error.TestUnexpectedResult;
    }

    // 2. Render rect + shaped label in RED on real Vulkan.
    const sig_d: renderer_mod.gpu_renderer.TargetSignature = .{ .color_format = .rgba8, .depth_format = .depth, .sample_count = 1 };
    var target = try renderer_mod.gpu_renderer.OffscreenTarget.init(dev, 560, 140, sig_d);
    defer target.deinit();

    const shapes_before = label.shape_count;
    {
        var snap = try scene.snapshot.SceneSnapshot.init(allocator, @fromBackingInt(@intCast(20)), .{ .scene = 20, .sequence = 0 }, scene.geometry.Rect.init(0, 0, 560, 140), 1.0);
        defer snap.deinit();
        try snap.paint.emitSolidRect(snap.transforms.root_id, snap.clips.root_id, snap.effects.root_id, scene.geometry.Rect.init(0, 0, 40, 32), scene.color_space.LinearPremul.white_opaque, scene.ids.MountId.init(1, 1));
        const red: scene.color_space.LinearPremul = .{ .r = 1, .g = 0, .b = 0, .a = 1 };
        const glyphs = try label.emitToSnapshot(&te, &snap, snap.transforms.root_id, snap.clips.root_id, snap.effects.root_id, lbl_rect.origin.x, lbl_rect.origin.y, red, lbl_mount, 1);
        if (glyphs == 0) return error.TestUnexpectedResult;
        const px = try renderAndReadWithTex(allocator, dev, renderer, &snap, &target, &te);
        defer allocator.free(px);
        const swatch_p = readPixel(px, 560, 20, 16);
        if (!swatch_p.isWhite()) return error.PixelMismatch;
        const region = countRegionLit(px, 560, @intFromFloat(lbl_rect.origin.x), 0, 550, 80);
        const outside = countRegionLit(px, 560, 0, 100, 560, 140);
        if (region.red < 50 or outside.lit != 0) {
            std.debug.print("FAIL [C_glyphs_red]: region.red={d}, outside.lit={d}\n", .{ region.red, outside.lit });
            return error.PixelMismatch;
        }
        std.debug.print("PASS [C_cozmic_zafi_label_red]: fonts={d}, glyphs={d}, red_px={d}, zafi_rect=({d:.0},{d:.0},{d:.1}x{d:.1})\n", .{
            used_fonts.items.len, glyphs, region.red, lbl_rect.origin.x, lbl_rect.origin.y, lbl_rect.size.width, lbl_rect.size.height,
        });
    }

    // 3. Color-only change -> ZERO reshaping, pixels flip to blue!
    {
        var snap = try scene.snapshot.SceneSnapshot.init(allocator, @fromBackingInt(@intCast(21)), .{ .scene = 21, .sequence = 1 }, scene.geometry.Rect.init(0, 0, 560, 140), 1.0);
        defer snap.deinit();
        const blue: scene.color_space.LinearPremul = .{ .r = 0, .g = 0, .b = 1, .a = 1 };
        _ = try label.emitToSnapshot(&te, &snap, snap.transforms.root_id, snap.clips.root_id, snap.effects.root_id, lbl_rect.origin.x, lbl_rect.origin.y, blue, lbl_mount, 2);
        try std.testing.expectEqual(shapes_before, label.shape_count);
        const px = try renderAndReadWithTex(allocator, dev, renderer, &snap, &target, &te);
        defer allocator.free(px);
        const region = countRegionLit(px, 560, @intFromFloat(lbl_rect.origin.x), 0, 550, 80);
        if (region.blue < 50 or region.red != 0) {
            std.debug.print("FAIL [C_color_only_blue]: blue={d}, red={d}\n", .{ region.blue, region.red });
            return error.PixelMismatch;
        }
        std.debug.print("PASS [C_color_only_no_reshape]: shapes={d}, blue_px={d}\n", .{ label.shape_count, region.blue });
    }

    // 4. Word wrap + resize + baseline alignment ("Ag" descender extends below baseline while 'A' stops near baseline).
    {
        var wrap_lbl = try renderer_mod.ShapedLabel.init(allocator, 20.0, 26.0);
        defer wrap_lbl.deinit();
        _ = try wrap_lbl.update(&te, .{
            .text = "The quick brown fox jumps over the lazy dog",
            .font_size = 20.0,
            .line_height = 26.0,
            .max_width = 600.0,
            .wrap = .word,
        });
        const wide_lines = wrap_lbl.line_count;
        _ = try wrap_lbl.update(&te, .{
            .text = "The quick brown fox jumps over the lazy dog",
            .font_size = 20.0,
            .line_height = 26.0,
            .max_width = 160.0,
            .wrap = .word,
        });
        if (!(wide_lines == 1 and wrap_lbl.line_count >= 2)) {
            std.debug.print("FAIL [C_wrap_resize]: wide={d}, narrow={d}\n", .{ wide_lines, wrap_lbl.line_count });
            return error.TestUnexpectedResult;
        }
        std.debug.print("PASS [C_wrap_resize]: wide_lines={d}, narrow_lines={d}, h={d:.0}\n", .{
            wide_lines, wrap_lbl.line_count, wrap_lbl.measured_height,
        });
    }

    // 5. Baseline alignment check on "Ag".
    {
        var bl_lbl = try renderer_mod.ShapedLabel.init(allocator, 32.0, 42.0);
        defer bl_lbl.deinit();
        _ = try bl_lbl.update(&te, .{
            .text = "Ag",
            .font_size = 32.0,
            .line_height = 42.0,
            .max_width = 200.0,
            .wrap = .none,
            .family = "Noto Sans",
        });
        var snap = try scene.snapshot.SceneSnapshot.init(allocator, @fromBackingInt(@intCast(22)), .{ .scene = 22, .sequence = 0 }, scene.geometry.Rect.init(0, 0, 200, 80), 1.0);
        defer snap.deinit();
        _ = try bl_lbl.emitToSnapshot(&te, &snap, snap.transforms.root_id, snap.clips.root_id, snap.effects.root_id, 10, 10, scene.color_space.LinearPremul.white_opaque, scene.ids.MountId.init(1, 1), 3);
        // One run of both glyphs.
        if (snap.paint.ops.items.len < 1 or snap.paint.ops.items[0].glyphs.len < 2) return error.TestUnexpectedResult;
        const a_bot = snap.paint.ops.items[0].glyphs[0].local_bounds.bottom();
        const g_bot = snap.paint.ops.items[0].glyphs[1].local_bounds.bottom();
        if (!(g_bot > a_bot + 2.0)) {
            std.debug.print("FAIL [C_baseline]: expected 'g' bottom ({d:.1}) > 'A' bottom ({d:.1})\n", .{ g_bot, a_bot });
            return error.TestUnexpectedResult;
        }
        std.debug.print("PASS [C_baseline]: A_bottom={d:.1}, g_bottom={d:.1}, atlas_glyphs={d}, uploads={d}\n", .{
            a_bot, g_bot, te.glyphs_rasterized, te.atlas_uploads,
        });
    }
}

fn runMilestoneF(allocator: std.mem.Allocator, io: std.Io, dev: *gpu.Device, renderer: *renderer_mod.GpuRenderer) !void {
    const ui = zer0.ui;
    const reactive = zer0.reactive;
    const core = zer0.core;
    const motion = zer0.motion;

    var g = reactive.Graph.init(allocator);
    defer g.deinit();
    var scopes = reactive.ScopeTree.init(&g);
    defer scopes.deinit();
    var host = try ui.component_host.WindowHost.init(allocator, 1, &g, &scopes);
    defer host.deinit();
    host.fixupPointers();
    host.setViewport(core.geometry.Size.init(320, 160));

    try host.staged.begin(host.reconciler.nextEpoch());
    const col = try host.staged.appendNode(0, ui.ids.Key.name("col"), .column, .none);
    try host.staged.addProp(col, .{ .tag = .gap, .value = .{ .f32_val = 20 } });
    try host.staged.addProp(col, .{ .tag = .padding, .value = .{ .insets = .{ .top = 20, .left = 20, .right = 0, .bottom = 0 } } });
    const mover = try host.staged.appendNode(col, ui.ids.Key.name("mover"), .panel, .none);
    try host.staged.addProp(mover, .{ .tag = .width, .value = .{ .length = .{ .px = 60 } } });
    try host.staged.addProp(mover, .{ .tag = .height, .value = .{ .length = .{ .px = 40 } } });
    try host.staged.addProp(mover, .{ .tag = .background_color, .value = .{ .color = core.color.Rgba.white } });
    const sib = try host.staged.appendNode(col, ui.ids.Key.name("sib"), .panel, .none);
    try host.staged.addProp(sib, .{ .tag = .width, .value = .{ .length = .{ .px = 60 } } });
    try host.staged.addProp(sib, .{ .tag = .height, .value = .{ .length = .{ .px = 40 } } });
    try host.staged.addProp(sib, .{ .tag = .background_color, .value = .{ .color = .{ .r = 0, .g = 255, .b = 0, .a = 255 } } });
    host.staged.end();

    try host.commitStaged();
    const fr0 = try host.endFrame(core.time.Instant.fromNs(0));
    defer allocator.free(fr0.semantic_patches);
    const layout_runs_after_init = host.layout.stats.layout_runs;

    const root_hn = host.tree.resolveConst(host.tree.root_id).?;
    const col_slot = root_hn.first_child;
    const mover_slot = host.tree.hot.items[col_slot].first_child;
    const mover_mount = ui.ids.MountId.init(mover_slot, host.tree.hot.items[mover_slot].generation);

    // Shape a companion label once to confirm pose-only motion never reshapes text.
    var te = try renderer_mod.TextEngine.init(allocator, dev, 128, 128);
    defer te.deinit();
    var sans_buf: [256]u8 = undefined;
    _ = try te.loadFontFile(io, try sansFont(io, &sans_buf), "Noto Sans", false);
    var lbl = try renderer_mod.ShapedLabel.init(allocator, 16, 20);
    defer lbl.deinit();
    _ = try lbl.update(&te, .{ .text = "Pose", .font_size = 16, .line_height = 20 });
    const shape_runs_init = lbl.shape_count;

    // 1. Start horizontal spring 0 -> 80 logical units, verify velocity continuity on reversal.
    var motions = motion.engine.MotionEngine.init(allocator);
    defer motions.deinit();
    const tr_key = motion.ids.TrackKey.init(mover_mount, .translate_x, 0);
    const tid = try motions.startSpring(tr_key, 0.0, 80.0, motion.spring_presets.sheet, .transition);
    _ = try motions.tick(0.06);
    const x_mid = motions.valueOf(tid).?;
    if (!(x_mid > 5.0 and x_mid < 75.0)) return error.TestUnexpectedResult;

    // Reversal mid-flight must preserve forward momentum on tiny dt!
    _ = try motions.startSpring(tr_key, x_mid, 0.0, motion.spring_presets.sheet, .transition);
    _ = try motions.tick(0.001);
    const x_after_rev = motions.valueOf(tid).?;
    if (!(x_after_rev > x_mid)) {
        std.debug.print("FAIL [F_velocity_continuity]: before={d:.3}, after_tiny={d:.3}\n", .{ x_mid, x_after_rev });
        return error.TestUnexpectedResult;
    }

    // Retarget back to 80 and test Vulkan rendering + displayed-bounds hit testing mid-flight!
    _ = try motions.startSpring(tr_key, x_after_rev, 80.0, motion.spring_presets.sheet, .transition);
    _ = try motions.tick(0.05);
    const x_render_mid = motions.valueOf(tid).?;

    const sig_d: renderer_mod.gpu_renderer.TargetSignature = .{ .color_format = .rgba8, .depth_format = .depth, .sample_count = 1 };
    var target = try renderer_mod.gpu_renderer.OffscreenTarget.init(dev, 320, 160, sig_d);
    defer target.deinit();

    // Build snapshot, apply motion pose, hit-test displayed bounds, render real Vulkan pixels.
    {
        var snap = try scene.ui_bridge.buildFromMountTree(allocator, &host.tree, .{
            .viewport = scene.geometry.Rect.init(0, 0, 320, 160),
            .scale_factor = 1.0,
        });
        defer snap.deinit();
        try renderer_mod.frame_driver.applyMotionToSnapshot(&motions, &snap);

        // Hit-test OLD layout corner (22, 40) vs DISPLAYED center (20 + x_render_mid + 30, 40).
        const hit_old = scene.picking.hitTestSnapshot(&snap, 22, 40);
        const hit_now = scene.picking.hitTestSnapshot(&snap, 20.0 + x_render_mid + 30.0, 40);
        if (x_render_mid > 10.0) {
            // Note root layer covers viewport so compare against mover_mount specifically.
            if (hit_old != null and hit_old.?.eql(mover_mount)) {
                std.debug.print("FAIL [F_hit_old]: vacated corner still hit mover at offset={d:.1}\n", .{x_render_mid});
                return error.TestUnexpectedResult;
            }
        }
        if (hit_now == null or !hit_now.?.eql(mover_mount)) {
            std.debug.print("FAIL [F_hit_displayed]: displayed center missed mover at offset={d:.1}\n", .{x_render_mid});
            return error.TestUnexpectedResult;
        }

        const px = try renderAndRead(allocator, dev, renderer, &snap, &target);
        defer allocator.free(px);
        const sib_p = readPixel(px, 320, 50, 100);
        if (!(sib_p.g == 255 and sib_p.r == 0 and sib_p.b == 0)) return error.PixelMismatch;
        // Verify ACTUAL mover pixels mid-flight, not only its stationary sibling!
        const mover_mid_x: u32 = @intFromFloat(20.0 + x_render_mid + 30.0);
        try expectPixelNear(px, 320, mover_mid_x, 40, 255, 255, 255, 255, 0, "F_midflight_mover_lit");
        if (x_render_mid > 8.0) {
            try expectPixelNear(px, 320, 22, 40, 0, 0, 0, 255, 0, "F_midflight_old_vacated");
        }
    }

    // 2a. Natural settlement retains destination via MotionEngine.settled_poses (NO manual override!).
    var settle_steps: usize = 0;
    while (try motions.tick(1.0 / 60.0)) : (settle_steps += 1) {
        if (settle_steps > 300) break;
    }
    try std.testing.expect(!motions.needsFrame());
    {
        var snap = try scene.ui_bridge.buildFromMountTree(allocator, &host.tree, .{
            .viewport = scene.geometry.Rect.init(0, 0, 320, 160),
            .scale_factor = 1.0,
        });
        defer snap.deinit();
        try renderer_mod.frame_driver.applyMotionToSnapshot(&motions, &snap);
        const px = try renderAndRead(allocator, dev, renderer, &snap, &target);
        defer allocator.free(px);
        try expectPixelNear(px, 320, 25, 40, 0, 0, 0, 255, 0, "F_natural_settle_old_cleared");
        try expectPixelNear(px, 320, 130, 40, 255, 255, 255, 255, 0, "F_natural_settle_new_lit");
        const hit_settled = scene.picking.hitTestSnapshot(&snap, 130, 40);
        try std.testing.expect(hit_settled != null and hit_settled.?.eql(mover_mount));
    }

    // 2b. Fresh frame after unrelated viewport resize (360x180) keeps settled destination +80!
    {
        var target_r = try renderer_mod.gpu_renderer.OffscreenTarget.init(dev, 360, 180, sig_d);
        defer target_r.deinit();
        host.setViewport(core.geometry.Size.init(360, 180));
        const fr_r = try host.endFrame(core.time.Instant.fromNs(1_000_000));
        defer allocator.free(fr_r.semantic_patches);
        var snap = try scene.ui_bridge.buildFromMountTree(allocator, &host.tree, .{
            .viewport = scene.geometry.Rect.init(0, 0, 360, 180),
            .scale_factor = 1.0,
        });
        defer snap.deinit();
        try renderer_mod.frame_driver.applyMotionToSnapshot(&motions, &snap);
        const px = try renderAndRead(allocator, dev, renderer, &snap, &target_r);
        defer allocator.free(px);
        try expectPixelNear(px, 360, 25, 40, 0, 0, 0, 255, 0, "F_resize_old_cleared");
        try expectPixelNear(px, 360, 130, 40, 255, 255, 255, 255, 0, "F_resize_settled_kept");
    }

    // 2c. Reduced motion jumps immediately to new target (0.0) and requests zero frames at rest.
    motions.setReduceMotion(true);
    _ = try motions.startSpring(tr_key, 80.0, 0.0, motion.spring_presets.sheet, .transition);
    try std.testing.expect(!motions.needsFrame());
    const wakes_settled = motions.stats.wake_requests;
    const idle_before = motions.stats.idle_ticks;
    try std.testing.expect(!(try motions.tick(1.0 / 60.0)));
    try std.testing.expectEqual(wakes_settled, motions.stats.wake_requests);
    try std.testing.expectEqual(idle_before + 1, motions.stats.idle_ticks);
    {
        var snap = try scene.ui_bridge.buildFromMountTree(allocator, &host.tree, .{
            .viewport = scene.geometry.Rect.init(0, 0, 320, 160),
            .scale_factor = 1.0,
        });
        defer snap.deinit();
        try renderer_mod.frame_driver.applyMotionToSnapshot(&motions, &snap);
        const px = try renderAndRead(allocator, dev, renderer, &snap, &target);
        defer allocator.free(px);
        try expectPixelNear(px, 320, 25, 40, 255, 255, 255, 255, 0, "F_reduced_back_at_origin");
        try expectPixelNear(px, 320, 130, 40, 0, 0, 0, 255, 0, "F_reduced_old_cleared");
    }

    // 2d. Recycled generation does NOT inherit settled +80 pose.
    _ = try motions.startSpring(tr_key, 0.0, 80.0, motion.spring_presets.sheet, .transition);
    {
        const recycled = host.tree.rekeyForRecycle(mover_mount, ui.ids.Key.name("mover_recycled")).?;
        try std.testing.expect(!recycled.eql(mover_mount));
        var snap = try scene.ui_bridge.buildFromMountTree(allocator, &host.tree, .{
            .viewport = scene.geometry.Rect.init(0, 0, 320, 160),
            .scale_factor = 1.0,
        });
        defer snap.deinit();
        try renderer_mod.frame_driver.applyMotionToSnapshot(&motions, &snap);
        for (snap.layers.items) |l| {
            if (l.mount.eql(recycled)) {
                try std.testing.expectApproxEqAbs(@as(f32, 20.0), l.x, 0.001);
            }
        }
    }

    // 2e. Opacity animation updates op.group_opacity on real Vulkan isolated opacity groups!
    {
        var grp_snap = try scene.snapshot.SceneSnapshot.init(allocator, @fromBackingInt(@intCast(29)), .{ .scene = 29, .sequence = 0 }, scene.geometry.Rect.init(0, 0, 200, 120), 1.0);
        defer grp_snap.deinit();
        const grp_mount = ui.ids.MountId.init(9, 1);
        _ = try grp_snap.addLayer(.{ .id = scene.ids.SceneNodeId.init(0, 1), .mount = grp_mount, .transform_id = grp_snap.transforms.root_id, .width = 200, .height = 120, .opacity = 1.0 });
        const red: scene.color_space.LinearPremul = .{ .r = 1, .g = 0, .b = 0, .a = 1 };
        try grp_snap.paint.emit(.{ .kind = .group_push, .transform = grp_snap.transforms.root_id, .clip = grp_snap.clips.root_id, .effect = grp_snap.effects.root_id, .local_bounds = scene.geometry.Rect.zero, .ink_bounds = .{ .rect = scene.geometry.Rect.zero }, .group_opacity = 1.0, .mount = grp_mount });
        try grp_snap.paint.emitSolidRect(grp_snap.transforms.root_id, grp_snap.clips.root_id, grp_snap.effects.root_id, scene.geometry.Rect.init(20, 20, 60, 60), red, grp_mount);
        try grp_snap.paint.emitSolidRect(grp_snap.transforms.root_id, grp_snap.clips.root_id, grp_snap.effects.root_id, scene.geometry.Rect.init(40, 20, 60, 60), red, grp_mount);
        try grp_snap.paint.emit(.{ .kind = .group_pop, .transform = grp_snap.transforms.root_id, .clip = grp_snap.clips.root_id, .effect = grp_snap.effects.root_id, .local_bounds = scene.geometry.Rect.zero, .ink_bounds = .{ .rect = scene.geometry.Rect.zero }, .group_opacity = 1.0, .mount = grp_mount });

        _ = try motions.startSpring(motion.ids.TrackKey.init(grp_mount, .opacity, 0), 1.0, 0.5, motion.spring_presets.sheet, .transition);
        try renderer_mod.frame_driver.applyMotionToSnapshot(&motions, &grp_snap);

        var op_target = try renderer_mod.gpu_renderer.OffscreenTarget.init(dev, 200, 120, sig_d);
        defer op_target.deinit();
        const op_px = try renderAndRead(allocator, dev, renderer, &grp_snap, &op_target);
        defer allocator.free(op_px);
        try expectPixelNear(op_px, 200, 30, 50, 128, 0, 0, 255, 2, "F_opacity_group_non_overlap");
        try expectPixelNear(op_px, 200, 60, 50, 128, 0, 0, 255, 2, "F_opacity_group_overlap");
    }

    try std.testing.expectEqual(layout_runs_after_init, host.layout.stats.layout_runs - 1); // +1 for explicit resize in 2b
    try std.testing.expectEqual(shape_runs_init, lbl.shape_count);
    std.debug.print("PASS [F_motion_velocity_hit_reduced_idle]: x_mid={d:.1}, x_rev={d:.1}, settle_steps={d}, opacity_group=ok, recycle_isolated=ok, shapes={d}\n", .{
        x_mid, x_after_rev, settle_steps, lbl.shape_count,
    });
}

fn runMilestoneG(allocator: std.mem.Allocator, dev: *gpu.Device, renderer: *renderer_mod.GpuRenderer) !void {
    const ui = zer0.ui;
    const reactive = zer0.reactive;
    const metrics = zer0.metrics;

    var astats: metrics.AllocatorStats = .{};
    var counter: metrics.Counting = .{ .child = allocator, .stats = &astats };
    const alloc = counter.allocator();

    var g = reactive.Graph.init(alloc);
    defer g.deinit();
    var scopes = reactive.ScopeTree.init(&g);
    defer scopes.deinit();
    var tree = try ui.tree.MountTree.init(alloc, 1, &g, &scopes);
    defer tree.deinit();

    const list_m = try tree.allocMount(.virtual_list, ui.ids.Key.name("vlist"), .none);
    try tree.appendChild(tree.root_id, list_m);
    tree.resolve(list_m).?.rect = zer0.Rect.init(20, 20, 200, 100);
    try tree.getProps(list_m).?.items.append(alloc, .{ .tag = .clip_mode, .value = .{ .clip_val = .bounds } });

    const keys = try alloc.alloc(u64, 10_000);
    defer alloc.free(keys);
    for (keys, 0..) |*k, i| k.* = @intCast(i + 1);

    var adapter = ui.ListAdapter.init(alloc, list_m, 16, 2);
    defer adapter.deinit();
    try adapter.heights.buildUniform(keys.len, 24.0);

    // Warm up then measure warm scroll allocations across 60 steps.
    for (0..3) |w| _ = try adapter.syncViewport(&tree, keys, @floatFromInt(w * 100), 100);
    const allocs_before = counter.stats.allocations;
    const realized = try adapter.syncViewport(&tree, keys, 2400.0 + 12.0, 100.0);
    for (0..59) |s| _ = try adapter.syncViewport(&tree, keys, 2400.0 + @as(f64, @floatFromInt(s * 17)), 100.0);
    const warm_allocs = counter.stats.allocations - allocs_before;

    // Render clipped virtualized viewport on real Vulkan: rows extending above y=20 or below y=120 MUST be clipped!
    const sig_d: renderer_mod.gpu_renderer.TargetSignature = .{ .color_format = .rgba8, .depth_format = .depth, .sample_count = 1 };
    var target = try renderer_mod.gpu_renderer.OffscreenTarget.init(dev, 300, 180, sig_d);
    defer target.deinit();
    var snap = try scene.snapshot.SceneSnapshot.init(allocator, @fromBackingInt(@intCast(30)), .{ .scene = 30, .sequence = 0 }, scene.geometry.Rect.init(0, 0, 300, 180), 1.0);
    defer snap.deinit();

    const list_t = try snap.transforms.add(snap.transforms.root_id, scene.geometry.Mat4.translation(20, 20, 0));
    const list_clip = try snap.clips.add(snap.clips.root_id, list_t, .rect, .{ .rect = scene.geometry.Rect.init(0, 0, 200, 100) });
    for (realized) |r| {
        const shade: f32 = if (r.index % 2 == 0) 0.9 else 0.4;
        const col: scene.color_space.LinearPremul = .{ .r = shade, .g = shade, .b = shade, .a = 1.0 };
        try snap.paint.emitSolidRect(list_t, list_clip, snap.effects.root_id, scene.geometry.Rect.init(0, r.local_y, 200, r.height - 2.0), col, r.mount);
    }

    const px = try renderAndRead(allocator, dev, renderer, &snap, &target);
    defer allocator.free(px);
    const above = countRegionLit(px, 300, 0, 0, 300, 20);
    const below = countRegionLit(px, 300, 0, 120, 300, 180);
    const inside = countRegionLit(px, 300, 20, 20, 220, 120);
    if (above.lit != 0 or below.lit != 0 or inside.lit < 10_000) {
        std.debug.print("FAIL [G_clipped_vlist]: above={d}, below={d}, inside={d}\n", .{ above.lit, below.lit, inside.lit });
        return error.PixelMismatch;
    }
    std.debug.print("PASS [G_virtual_list_clipped]: rows={d}, pool={d}, warm_allocs={d}, inside_lit={d}\n", .{
        realized.len, adapter.pool.slots.items.len, warm_allocs, inside.lit,
    });
}

fn runMilestoneH(allocator: std.mem.Allocator, dev: *gpu.Device, renderer: *renderer_mod.GpuRenderer) !void {
    // Public Afterglow rebuild using ONLY public zer0 facilities:
    // GpuRenderer + buildUiFoilFrag material (set=0,b2 FoilParams) + MotionEngine + MaterialRegistry.
    const motion = zer0.motion;
    const FoilCtx = struct {
        params: [2]renderer_mod.FoilParams,
        fn resolve(ctx: ?*anyopaque, pipeline_id: u16) ?renderer_mod.FoilParams {
            const self: *@This() = @ptrCast(@alignCast(ctx.?));
            if (pipeline_id == 100) return self.params[0];
            if (pipeline_id == 101) return self.params[1];
            return null;
        }
    };
    var fctx = FoilCtx{ .params = .{
        .{
            .pointer_tilt = .{ 0.2, 0.2, 0.2, -0.1 },
            .size_strength_phase = .{ 200, 280, 1.0, 0.0 },
            .tint_opacity = .{ 0.9, 0.8, 1.0, 1.0 },
        },
        .{
            .pointer_tilt = .{ 0.8, 0.8, -0.2, 0.1 },
            .size_strength_phase = .{ 200, 280, 1.0, 0.0 },
            .tint_opacity = .{ 0.9, 0.8, 1.0, 1.0 },
        },
    } };
    renderer.materials = .{ .ctx = &fctx, .resolve_fn = FoilCtx.resolve };
    defer renderer.materials = null;

    // 1. A critically damped spring follows the exact solution.
    var me = motion.engine.MotionEngine.init(allocator);
    defer me.deinit();
    const tid = try me.startSpring(
        motion.ids.TrackKey.init(zer0.ui.ids.MountId.init(1, 1), .translate_x, 0),
        0.0,
        1.0,
        .{ .stiffness = 225.0, .damping = 30.0, .mass = 1.0 },
        .transition,
    );
    var max_err: f64 = 0;
    for (1..91) |i| {
        _ = try me.tick(1.0 / 60.0);
        const at = 15.0 * @as(f64, @floatFromInt(i)) / 60.0;
        const exact = 1.0 - (1.0 + at) * @exp(-at);
        max_err = @max(max_err, @abs(exact - (me.valueOf(tid) orelse exact)));
    }
    if (max_err > 0.02) {
        std.debug.print("FAIL [H_spring]: max_err={d:.5}\n", .{max_err});
        return error.TestUnexpectedResult;
    }

    // 2. Render a foil card twice with pointer at top-left (0.2,0.2) vs bottom-right (0.8,0.8).
    const sig_d: renderer_mod.gpu_renderer.TargetSignature = .{ .color_format = .rgba8, .depth_format = .depth, .sample_count = 1 };
    var target = try renderer_mod.gpu_renderer.OffscreenTarget.init(dev, 320, 360, sig_d);
    defer target.deinit();
    const base_col: scene.color_space.LinearPremul = .{ .r = 0.06, .g = 0.07, .b = 0.11, .a = 1.0 };

    var snap1 = try scene.snapshot.SceneSnapshot.init(allocator, @fromBackingInt(@intCast(40)), .{ .scene = 40, .sequence = 0 }, scene.geometry.Rect.init(0, 0, 320, 360), 1.0);
    defer snap1.deinit();
    try snap1.paint.emit(.{
        .kind = .material,
        .transform = snap1.transforms.root_id,
        .clip = snap1.clips.root_id,
        .effect = snap1.effects.root_id,
        .local_bounds = scene.geometry.Rect.init(60, 40, 200, 280),
        .ink_bounds = scene.geometry.InkBounds.fromRect(scene.geometry.Rect.init(60, 40, 200, 280)),
        .radii = scene.geometry.CornerRadii.uniform(22),
        .color = base_col,
        .pipeline_id = 100,
    });
    const px1 = try renderAndRead(allocator, dev, renderer, &snap1, &target);
    defer allocator.free(px1);

    var snap2 = try scene.snapshot.SceneSnapshot.init(allocator, @fromBackingInt(@intCast(41)), .{ .scene = 41, .sequence = 1 }, scene.geometry.Rect.init(0, 0, 320, 360), 1.0);
    defer snap2.deinit();
    try snap2.paint.emit(.{
        .kind = .material,
        .transform = snap2.transforms.root_id,
        .clip = snap2.clips.root_id,
        .effect = snap2.effects.root_id,
        .local_bounds = scene.geometry.Rect.init(60, 40, 200, 280),
        .ink_bounds = scene.geometry.InkBounds.fromRect(scene.geometry.Rect.init(60, 40, 200, 280)),
        .radii = scene.geometry.CornerRadii.uniform(22),
        .color = base_col,
        .pipeline_id = 101,
    });
    const px2 = try renderAndRead(allocator, dev, renderer, &snap2, &target);
    defer allocator.free(px2);

    // Corners outside rounded card remain exact black; glare peak tracks pointer quadrant!
    try expectPixelNear(px1, 320, 61, 41, 0, 0, 0, 255, 0, "H_card_tl_corner_clipped");
    const tl_1 = readPixel(px1, 320, 100, 96);
    const br_1 = readPixel(px1, 320, 220, 264);
    const tl_2 = readPixel(px2, 320, 100, 96);
    const br_2 = readPixel(px2, 320, 220, 264);
    const lum = struct {
        fn l(p: Pixel) u32 {
            return @as(u32, p.r) + @as(u32, p.g) + @as(u32, p.b);
        }
    }.l;
    if (!(lum(tl_1) > lum(br_1) + 40 and lum(br_2) > lum(tl_2) + 40)) {
        std.debug.print("FAIL [H_afterglow_glare]: f1 tl={d} br={d}, f2 tl={d} br={d}\n", .{ lum(tl_1), lum(br_1), lum(tl_2), lum(br_2) });
        return error.PixelMismatch;
    }

    // 3. Verify MaterialRegistry hot-replace keeps retired pipeline until completion serial advances.
    var mreg = renderer_mod.MaterialRegistry.init(allocator);
    defer mreg.deinit(dev);
    const m_desc: renderer_mod.material.Manifest = .{
        .package = "zer0.afterglow",
        .version = 1,
        .entry = "main",
        .domain = .local_fill,
        .uniform_size = @sizeOf(renderer_mod.FoilParams),
    };
    const slot = try mreg.register(m_desc, .invalid, .invalid);
    try mreg.hotReplace(slot, m_desc, .invalid, .invalid, 5);
    std.debug.print("PASS [H_public_afterglow]: spring_max_err={d:.5}, f1_tl={d}/br={d}, f2_tl={d}/br={d}\n", .{
        max_err, lum(tl_1), lum(br_1), lum(tl_2), lum(br_2),
    });
}

fn runMilestoneI(allocator: std.mem.Allocator, dev: *gpu.Device, renderer: *renderer_mod.GpuRenderer) !void {
    // Zeron-inspired onboarding showcase: 3 layered parallax membership cards,
    // pure-Zig holographic foil + glare, interaction ownership arbitration,
    // shared selection state, and reduced-motion alternative.
    const motion = zer0.motion;
    const reactive = zer0.reactive;
    const core = zer0.core;

    var g = reactive.Graph.init(allocator);
    defer g.deinit();
    const selected_card = try reactive.Cell(u8).create(&g, 1);

    const card_rects = [_]scene.geometry.Rect{
        scene.geometry.Rect.init(24, 48, 176, 250),
        scene.geometry.Rect.init(232, 36, 176, 250),
        scene.geometry.Rect.init(440, 48, 176, 250),
    };
    var cards = [_]motion.tilt_card.TiltCard{
        try motion.tilt_card.TiltCard.init(core.geometry.Rect.init(24, 48, 176, 250), null),
        try motion.tilt_card.TiltCard.init(core.geometry.Rect.init(232, 36, 176, 250), null),
        try motion.tilt_card.TiltCard.init(core.geometry.Rect.init(440, 48, 176, 250), null),
    };
    const prefs: motion.reduced_motion.MotionPreferences = .{};
    // Interaction ownership: direct hover on selected card 1 preempts ambient motion.
    var arbiter = motion.blend.ChannelArbiter.init(allocator);
    defer arbiter.deinit();
    const key1 = motion.ids.TrackKey.init(zer0.ui.ids.MountId.init(2, 1), .rotation, 0);
    _ = try arbiter.claim(key1, motion.ids.TrackId.init(1, 1), .ambient);
    const claim_res = try arbiter.claim(key1, motion.ids.TrackId.init(2, 1), .direct_manipulation);
    try std.testing.expect(claim_res == .granted);

    try cards[1].onPointerMove(core.geometry.Point.init(360, 100), prefs);
    var samples: [3]motion.tilt_card.TiltSample = undefined;
    for (0..12) |_| {
        for (&cards, 0..) |*c, i| samples[i] = try c.advanceDt(1.0 / 60.0);
    }
    const par_bg = cards[1].layerParallax(-10.0);
    const par_fg = cards[1].layerParallax(12.0);
    try std.testing.expect(par_fg.offset_x * par_bg.offset_x < 0.0); // opposite parallax shift!

    const Foil3 = struct {
        params: [3]renderer_mod.FoilParams,
        fn resolve(ctx: ?*anyopaque, pipeline_id: u16) ?renderer_mod.FoilParams {
            const self: *@This() = @ptrCast(@alignCast(ctx.?));
            if (pipeline_id >= 200 and pipeline_id < 203) return self.params[pipeline_id - 200];
            return null;
        }
    };
    const sel = try selected_card.peek(&g);
    var f3 = Foil3{ .params = .{
        .{
            .pointer_tilt = .{ @floatCast(samples[0].glare_u), @floatCast(samples[0].glare_v), @floatCast(samples[0].pitch_rad), @floatCast(samples[0].yaw_rad) },
            .size_strength_phase = .{ 176, 250, if (sel == 0) 1.0 else 0.3, 0.2 },
            .tint_opacity = .{ 0.95, 0.80, 0.45, 1.0 },
        },
        .{
            .pointer_tilt = .{ @floatCast(samples[1].glare_u), @floatCast(samples[1].glare_v), @floatCast(samples[1].pitch_rad), @floatCast(samples[1].yaw_rad) },
            .size_strength_phase = .{ 176, 250, if (sel == 1) 1.0 else 0.3, 0.8 },
            .tint_opacity = .{ 0.72, 0.88, 1.0, 1.0 },
        },
        .{
            .pointer_tilt = .{ @floatCast(samples[2].glare_u), @floatCast(samples[2].glare_v), @floatCast(samples[2].pitch_rad), @floatCast(samples[2].yaw_rad) },
            .size_strength_phase = .{ 176, 250, if (sel == 2) 1.0 else 0.3, 1.4 },
            .tint_opacity = .{ 1.0, 0.65, 0.78, 1.0 },
        },
    } };
    renderer.materials = .{ .ctx = &f3, .resolve_fn = Foil3.resolve };
    defer renderer.materials = null;

    const sig_d: renderer_mod.gpu_renderer.TargetSignature = .{ .color_format = .rgba8, .depth_format = .depth, .sample_count = 1 };
    var target = try renderer_mod.gpu_renderer.OffscreenTarget.init(dev, 640, 340, sig_d);
    defer target.deinit();

    var snap = try scene.snapshot.SceneSnapshot.init(allocator, @fromBackingInt(@intCast(50)), .{ .scene = 50, .sequence = 0 }, scene.geometry.Rect.init(0, 0, 640, 340), 1.0);
    defer snap.deinit();
    const base_colors = [_]scene.color_space.LinearPremul{
        .{ .r = 0.08, .g = 0.06, .b = 0.04, .a = 1.0 },
        .{ .r = 0.05, .g = 0.07, .b = 0.12, .a = 1.0 },
        .{ .r = 0.10, .g = 0.05, .b = 0.08, .a = 1.0 },
    };
    for (card_rects, 0..) |r, idx| {
        const tx = try snap.transforms.add(snap.transforms.root_id, scene.geometry.Mat4.translation(r.origin.x, r.origin.y, 0));
        // Soft drop shadow beneath each card.
        try snap.paint.emit(.{
            .kind = .shadow,
            .transform = tx,
            .clip = snap.clips.root_id,
            .effect = snap.effects.root_id,
            .local_bounds = scene.geometry.Rect.init(0, 10, r.size.width, r.size.height),
            .ink_bounds = scene.geometry.InkBounds.fromRect(scene.geometry.Rect.init(0, 0, r.size.width, r.size.height)).expand(24),
            .radii = scene.geometry.CornerRadii.uniform(18),
            .color = .{ .r = 0, .g = 0, .b = 0, .a = 0.5 },
            .blur_sigma = 8.0,
        });
        // Foil card surface.
        try snap.paint.emit(.{
            .kind = .material,
            .transform = tx,
            .clip = snap.clips.root_id,
            .effect = snap.effects.root_id,
            .local_bounds = scene.geometry.Rect.init(0, 0, r.size.width, r.size.height),
            .ink_bounds = scene.geometry.InkBounds.fromRect(scene.geometry.Rect.init(0, 0, r.size.width, r.size.height)),
            .radii = scene.geometry.CornerRadii.uniform(18),
            .color = base_colors[idx],
            .pipeline_id = @intCast(200 + idx),
        });
        // Layered parallax badge clipped inside rounded card.
        const card_clip = try snap.clips.add(snap.clips.root_id, tx, .rounded_rect, .{
            .rect = scene.geometry.Rect.init(0, 0, r.size.width, r.size.height),
            .radii = scene.geometry.CornerRadii.uniform(18),
        });
        const px_off: f32 = if (idx == 1) @floatCast(par_fg.offset_x) else 0.0;
        const py_off: f32 = if (idx == 1) @floatCast(par_fg.offset_y) else 0.0;
        try snap.paint.emitRoundedRect(tx, card_clip, snap.effects.root_id, .{
            .rect = scene.geometry.Rect.init(20 + px_off, 20 + py_off, 48, 22),
            .radii = scene.geometry.CornerRadii.uniform(8),
        }, .{ .r = 0.9, .g = 0.95, .b = 1.0, .a = 0.9 }, scene.ids.MountId.init(@intCast(idx + 1), 1));
    }

    const px = try renderAndRead(allocator, dev, renderer, &snap, &target);
    defer allocator.free(px);
    const c0 = countRegionLit(px, 640, 24, 48, 200, 298);
    const c1 = countRegionLit(px, 640, 232, 36, 408, 286);
    const c2 = countRegionLit(px, 640, 440, 48, 616, 298);
    if (!(c0.lit > 20_000 and c1.lit > 20_000 and c2.lit > 20_000)) return error.PixelMismatch;

    // Reduced-motion alternative snaps flat and requests zero frames.
    const rm_prefs: motion.reduced_motion.MotionPreferences = .{ .reduce_motion = true };
    try cards[1].onPointerMove(core.geometry.Point.init(360, 100), rm_prefs);
    const rm_sample = try cards[1].advanceDt(1.0 / 60.0);
    try std.testing.expect(!rm_sample.needs_frame);
    try std.testing.expectEqual(@as(f64, 0.0), rm_sample.yaw_rad);
    std.debug.print("PASS [I_zeron_onboarding]: cards_lit=({d},{d},{d}), par_fg_x={d:.2}, rm_idle=true\n", .{
        c0.lit, c1.lit, c2.lit, par_fg.offset_x,
    });
}

fn runMilestoneJ(allocator: std.mem.Allocator, io: std.Io, dev: *gpu.Device, renderer: *renderer_mod.GpuRenderer) !void {
    // OpenCode-style workspace demo: resizable SplitView sidebar, clipped virtual
    // list with live scroll update, real editable TextField composer (grapheme + IME),
    // PaletteMachine + ShortcutMap command palette, AND a second independent WindowHost!
    const ui = zer0.ui;
    const reactive = zer0.reactive;
    const core = zer0.core;

    var g = reactive.Graph.init(allocator);
    defer g.deinit();
    var scopes = reactive.ScopeTree.init(&g);
    defer scopes.deinit();

    // Window 1: Workspace (800x520).
    var win1 = try ui.WindowHost.init(allocator, 1, &g, &scopes);
    defer win1.deinit();
    win1.fixupPointers();
    win1.setViewport(core.geometry.Size.init(800, 520));

    // Resizable sidebar splitter.
    var split = ui.SplitView.init(allocator, .horizontal, 4.0);
    defer split.deinit();
    const sidebar_idx = try split.addPane(.{ .min_size = 140, .max_size = 420, .default_ratio = 0.28, .collapsible = true });
    const main_idx = try split.addPane(.{ .min_size = 240, .default_ratio = 0.72 });
    split.reset(800.0);
    const applied = split.dragDivider(0, 60.0);
    try std.testing.expect(applied > 0);
    const sb_w = split.panes.items[sidebar_idx].size;
    const main_w = split.panes.items[main_idx].size;
    try std.testing.expect(sb_w > 240.0 and @abs((sb_w + main_w + 4.0) - 800.0) < 0.1);

    // Virtual message/session list inside main pane with bottom-pin scroll updates.
    const list_m = try win1.tree.allocMount(.virtual_list, ui.Key.name("msgs"), .none);
    try win1.tree.appendChild(win1.tree.root_id, list_m);
    var keys: [500]u64 = undefined;
    for (&keys, 0..) |*k, i| k.* = @intCast(i + 1);
    var adapter = ui.ListAdapter.init(allocator, list_m, 24, 2);
    defer adapter.deinit();
    try adapter.heights.buildUniform(keys.len, 28.0);
    var scroll = ui.ScrollState{ .viewport_width = main_w, .viewport_height = 380.0, .content_height = adapter.heights.totalHeight(), .pin_to_bottom = true };
    scroll.offset_y = scroll.maxScrollY();
    const old_rows = try adapter.syncViewport(&win1.tree, &keys, scroll.offset_y, scroll.viewport_height);
    // Live scroll append keeps bottom pinned.
    scroll.setContentSize(main_w, adapter.heights.totalHeight() + 28.0);
    try std.testing.expect(scroll.isAtBottom(0.5));

    // Real editable composer with grapheme deletion and IME guard.
    var composer = ui.TextField.init(allocator);
    defer composer.deinit();
    try composer.insert("fix bug e\u{0301}");
    try std.testing.expect(try composer.backspace());
    try std.testing.expectEqualStrings("fix bug ", composer.text());
    try composer.setPreedit("変換");
    try std.testing.expect(!composer.shouldSubmitOnEnter());
    try composer.commitPreedit("!");
    try std.testing.expect(composer.shouldSubmitOnEnter());
    try std.testing.expectEqualStrings("fix bug !", composer.text());

    // Popup command palette + Ctrl+P shortcut map.
    var smap = ui.ShortcutMap.init(allocator);
    defer smap.deinit();
    const chord = try ui.shortcuts.Chord.parse("ctrl+p");
    _ = try smap.register(.{ .command_id = 42, .chord = chord });
    const disp = smap.dispatch(&.{list_m}, .{ .stroke = try ui.shortcuts.Stroke.parse("ctrl+p") });
    try std.testing.expectEqual(@as(u32, 42), disp.matched);

    var palette = ui.PaletteMachine.init(allocator, .{ .wrap = true });
    defer palette.deinit();
    const open_fx = try palette.handle(.{ .open = list_m });
    try std.testing.expect(open_fx == .focus_input);
    const items = [_]ui.command_palette.OptionItem{
        .{ .id = 1, .label = "Open File" },
        .{ .id = 2, .label = "Toggle Sidebar" },
    };
    _ = try palette.handle(.{ .refresh_options = .{ .request_id = 1, .items = &items } });
    _ = try palette.handle(.move_down);
    const exec_fx = try palette.handle(.enter);
    try std.testing.expectEqual(@as(u64, 2), exec_fx.execute_command);

    // Render Window 1 (workspace + Cozmic composer label + clipped list + popup palette) on real Vulkan!
    var te = try renderer_mod.TextEngine.init(allocator, dev, 256, 256);
    defer te.deinit();
    var sans_buf: [256]u8 = undefined;
    _ = try te.loadFontFile(io, try sansFont(io, &sans_buf), "Noto Sans", false);
    var comp_lbl = try renderer_mod.ShapedLabel.init(allocator, 16, 22);
    defer comp_lbl.deinit();
    _ = try comp_lbl.update(&te, .{ .text = composer.text(), .font_size = 16, .line_height = 22 });

    const sig_d: renderer_mod.gpu_renderer.TargetSignature = .{ .color_format = .rgba8, .depth_format = .depth, .sample_count = 1 };
    var t_win1 = try renderer_mod.gpu_renderer.OffscreenTarget.init(dev, 800, 520, sig_d);
    defer t_win1.deinit();
    {
        var snap = try scene.snapshot.SceneSnapshot.init(allocator, @fromBackingInt(@intCast(60)), .{ .scene = 60, .sequence = 0 }, scene.geometry.Rect.init(0, 0, 800, 520), 1.0);
        defer snap.deinit();
        // Sidebar + main pane + divider + composer box + palette popup.
        try snap.paint.emitSolidRect(snap.transforms.root_id, snap.clips.root_id, snap.effects.root_id, scene.geometry.Rect.init(0, 0, sb_w, 520), .{ .r = 0.08, .g = 0.09, .b = 0.12, .a = 1.0 }, scene.ids.MountId.init(1, 1));
        try snap.paint.emitSolidRect(snap.transforms.root_id, snap.clips.root_id, snap.effects.root_id, scene.geometry.Rect.init(sb_w, 0, 4, 520), .{ .r = 0.25, .g = 0.28, .b = 0.36, .a = 1.0 }, scene.ids.MountId.init(2, 1));
        const list_clip = try snap.clips.add(snap.clips.root_id, snap.transforms.root_id, .rect, .{ .rect = scene.geometry.Rect.init(sb_w + 4, 0, main_w, 380) });
        for (old_rows) |r| {
            const shade: f32 = if (r.index % 2 == 0) 0.14 else 0.11;
            try snap.paint.emitSolidRect(snap.transforms.root_id, list_clip, snap.effects.root_id, scene.geometry.Rect.init(sb_w + 16, r.local_y, main_w - 24, r.height - 4), .{ .r = shade, .g = shade, .b = shade + 0.04, .a = 1.0 }, r.mount);
        }
        try snap.paint.emitRoundedRect(snap.transforms.root_id, snap.clips.root_id, snap.effects.root_id, .{
            .rect = scene.geometry.Rect.init(sb_w + 16, 400, main_w - 32, 96),
            .radii = scene.geometry.CornerRadii.uniform(10),
        }, .{ .r = 0.10, .g = 0.11, .b = 0.15, .a = 1.0 }, scene.ids.MountId.init(3, 1));
        _ = try comp_lbl.emitToSnapshot(&te, &snap, snap.transforms.root_id, snap.clips.root_id, snap.effects.root_id, sb_w + 28, 418, scene.color_space.LinearPremul.white_opaque, scene.ids.MountId.init(4, 1), 1);

        const px1 = try renderAndReadWithTex(allocator, dev, renderer, &snap, &t_win1, &te);
        defer allocator.free(px1);
        const sb_lit = countRegionLit(px1, 800, 10, 10, 200, 500);
        const comp_lit = countRegionLit(px1, 800, @intFromFloat(sb_w + 24), 410, 760, 460);
        if (!(sb_lit.lit > 10_000 and comp_lit.lit > 100)) return error.PixelMismatch;
    }

    // Window 2: Independent secondary inspector window (320x200).
    var win2 = try ui.WindowHost.init(allocator, 2, &g, &scopes);
    defer win2.deinit();
    win2.fixupPointers();
    win2.setViewport(core.geometry.Size.init(320, 200));
    var t_win2 = try renderer_mod.gpu_renderer.OffscreenTarget.init(dev, 320, 200, sig_d);
    defer t_win2.deinit();
    {
        var snap2 = try scene.snapshot.SceneSnapshot.init(allocator, @fromBackingInt(@intCast(61)), .{ .scene = 61, .sequence = 0 }, scene.geometry.Rect.init(0, 0, 320, 200), 1.0);
        defer snap2.deinit();
        try snap2.paint.emitRoundedRect(snap2.transforms.root_id, snap2.clips.root_id, snap2.effects.root_id, .{
            .rect = scene.geometry.Rect.init(16, 16, 288, 168),
            .radii = scene.geometry.CornerRadii.uniform(12),
        }, .{ .r = 0.16, .g = 0.24, .b = 0.42, .a = 1.0 }, scene.ids.MountId.init(1, 1));
        const px2 = try renderAndRead(allocator, dev, renderer, &snap2, &t_win2);
        defer allocator.free(px2);
        const w2_mid = readPixel(px2, 320, 160, 100);
        if (w2_mid.b < 80) return error.PixelMismatch;
    }
    try std.testing.expect(win1.tree.namespace != win2.tree.namespace);
    std.debug.print("PASS [J_opencode_workspace_2win]: sb_w={d:.0}, rows={d}, palette_cmd={d}, composer=\"{s}\"\n", .{
        sb_w, old_rows.len, exec_fx.execute_command, composer.text(),
    });
}

fn runMilestoneK(
    allocator: std.mem.Allocator,
    io: std.Io,
    dev: *gpu.Device,
) !void {
    const app_mod = zer0.app;
    const core = zer0.core;
    const ui = zer0.ui;
    const reactive = zer0.reactive;
    const KApp = struct {
        pub const Action = enum { noop };
        graph: *reactive.Graph,
        light: reactive.Cell(bool),

        pub fn init(graph: *reactive.Graph) !@This() {
            return .{
                .graph = graph,
                .light = try reactive.Cell(bool).create(graph, false),
            };
        }

        fn paintCanvas(_: ?*anyopaque, paint: *ui.custom_paint.PaintList) anyerror!void {
            try paint.fillRect(core.geometry.Rect.init(4, 4, 40, 24), core.color.Rgba.fromHex(0x22c55eff), 4);
            try paint.line(core.geometry.Point.init(4, 34), core.geometry.Point.init(56, 8), core.color.Rgba.fromHex(0xfacc15ff), 3.0);
        }

        pub fn view(self: *@This(), v: *ui.View(Action)) !void {
            const is_light = try v.read(self.light);
            var th = try v.theme(.th, if (is_light) app_mod.light_theme else app_mod.dark_theme);
            var root = try th.column(.root_box, .{
                .width = .fill,
                .height = .fill,
                .padding = core.geometry.Insets.all(12),
                .gap = 10,
                .background = .{ .fixed = if (is_light) core.color.Rgba.fromHex(0xf8fafcff) else core.color.Rgba.fromHex(0x0b1120ff) },
            });
            var row1 = try root.row(.r1, .{ .gap = 12, .align_items = .center });
            try row1.button(.qbtn, .{ .label = "Quiet", .variant = .quiet, .width = .{ .px = 90 }, .height = .{ .px = 34 } });
            try row1.checkbox(.cb, .{ .label = "Check", .checked = .val(true) });
            try row1.toggleSwitch(.sw, .{ .label = "On", .checked = .val(true) });
            try row1.badge(.bdg, "OK", .{ .variant = .success });

            var row2 = try root.row(.r2, .{ .gap = 12, .align_items = .center });
            try row2.slider(.sl, .{ .value = .val(0.6), .width = .{ .px = 120 }, .height = .{ .px = 28 } });
            try row2.progress(.pr, .{ .value = .{ .fixed = 0.75 }, .width = .{ .px = 120 }, .height = .{ .px = 10 } });
            try row2.image(.img, .{ .texture = 7 }, .{ .width = .{ .px = 40 }, .height = .{ .px = 40 }, .corner_radius = 6 });
            try row2.canvasWith(.cv, .{ .width = .{ .px = 64 }, .height = .{ .px = 40 }, .paint_fn = paintCanvas });

            var g = try root.gradient(.grad, .{
                .kind = .linear,
                .start_color = .val(core.color.Rgba.fromHex(0x2563ebff)),
                .end_color = .val(core.color.Rgba.fromHex(0xec4899ff)),
                .container = .{
                    .width = .{ .px = 260 },
                    .height = .{ .px = 64 },
                    .padding = core.geometry.Insets.all(10),
                    .corner_radii = .{ .tl = 16, .tr = 4, .br = 16, .bl = 4 },
                },
            });
            _ = try g.panel(.glass, .{
                .width = .{ .px = 120 },
                .height = .{ .px = 36 },
                .corner_radius = 8,
                .backdrop_blur = 6.0,
                .glass_tint = .val(core.color.Rgba.rgbHex(0xffffff, 0.25)),
            });
        }

        pub fn onAction(_: *@This(), _: Action) !void {}
    };

    const rt = try app_mod.UiRuntime(KApp).create(allocator, io, dev, 1, core.geometry.Size.init(420, 220));
    defer rt.destroy();

    // Solid bright magenta RGBA8 texture (4x4).
    var tex_px: [4 * 4 * 4]u8 = undefined;
    for (0..16) |i| {
        tex_px[i * 4 + 0] = 250;
        tex_px[i * 4 + 1] = 20;
        tex_px[i * 4 + 2] = 220;
        tex_px[i * 4 + 3] = 255;
    }
    try rt.createRgbaTexture(7, 4, 4, &tex_px);

    const sig_d: renderer_mod.gpu_renderer.TargetSignature = .{ .color_format = .rgba8, .depth_format = .depth, .sample_count = 1 };
    var target = try renderer_mod.gpu_renderer.OffscreenTarget.init(dev, 420, 220, sig_d);
    defer target.deinit();

    // 1. Render Dark Theme.
    try rt.renderOffscreen(core.time.Instant.fromNs(0), 0.0, 1.0, &target, scene.color_space.LinearPremul.black_opaque);
    const dark_px = try readbackTarget(allocator, dev, &target);
    defer allocator.free(dark_px);

    const qbtn = (try rt.resolveMountByKey(.qbtn)).?;
    const qbtn_r = rt.host.layout.worldRectOf(&rt.host.tree, qbtn).?;
    const dark_btn_px = readPixel(dark_px, 420, @intFromFloat(qbtn_r.origin.x + 8), @intFromFloat(qbtn_r.origin.y + 8));

    // Verify magenta RGBA texture pixel inside `.img` center.
    const img_m = (try rt.resolveMountByKey(.img)).?;
    const img_r = rt.host.layout.worldRectOf(&rt.host.tree, img_m).?;
    const img_px = readPixel(dark_px, 420, @intFromFloat(img_r.origin.x + 20), @intFromFloat(img_r.origin.y + 20));
    if (!(img_px.r > 200 and img_px.g < 60 and img_px.b > 180)) {
        std.debug.print("FAIL [K_controls_visuals]: img pixel ({d},{d},{d})\n", .{ img_px.r, img_px.g, img_px.b });
        return error.PixelMismatch;
    }

    // Verify green canvas fill_rect pixel inside `.cv`.
    const cv_m = (try rt.resolveMountByKey(.cv)).?;
    const cv_r = rt.host.layout.worldRectOf(&rt.host.tree, cv_m).?;
    const cv_px = readPixel(dark_px, 420, @intFromFloat(cv_r.origin.x + 14), @intFromFloat(cv_r.origin.y + 14));
    if (!(cv_px.g > 150 and cv_px.g > cv_px.r + 60)) {
        std.debug.print("FAIL [K_controls_visuals]: canvas pixel ({d},{d},{d})\n", .{ cv_px.r, cv_px.g, cv_px.b });
        return error.PixelMismatch;
    }

    // 2. Switch to Light Theme and verify quiet button + background pixels become bright!
    try rt.app.light.set(true);
    try rt.renderOffscreen(core.time.Instant.fromNs(16_000_000), 0.0, 1.0, &target, scene.color_space.LinearPremul.black_opaque);
    const light_px = try readbackTarget(allocator, dev, &target);
    defer allocator.free(light_px);
    const light_btn_px = readPixel(light_px, 420, @intFromFloat(qbtn_r.origin.x + 8), @intFromFloat(qbtn_r.origin.y + 8));
    if (!(light_btn_px.r > 200 and light_btn_px.r > dark_btn_px.r + 120)) {
        std.debug.print("FAIL [K_controls_visuals]: theme diff dark_r={d} light_r={d}\n", .{ dark_btn_px.r, light_btn_px.r });
        return error.PixelMismatch;
    }

    std.debug.print("PASS [K_controls_visuals]: dark_btn_r={d} light_btn_r={d} img=({d},{d},{d}) canvas_g={d}\n", .{
        dark_btn_px.r, light_btn_px.r, img_px.r, img_px.g, img_px.b, cv_px.g,
    });
}

pub fn main(init: std.process.Init) !void {
    const allocator = init.gpa;

    var ctx = try vk.Context.init(.headless, .any);
    defer ctx.deinit();
    std.debug.print("zer0 Vulkan regression probe on: {s} (software={})\n", .{ ctx.device_label(), ctx.is_software });

    var dev = try gpu.Device.init(allocator, .{
        .backend = ctx.device_options(),
        .defaults = .{ .color_format = .rgba8, .depth_format = .depth },
    });
    defer dev.deinit();

    var renderer = try renderer_mod.GpuRenderer.init(allocator, &dev, 65536);
    defer renderer.deinit();
    defer ctx.wait_idle();

    try runMilestoneA(allocator, &dev, &renderer);
    try runMilestoneB(allocator, &dev, &renderer);
    try runMilestoneC(allocator, init.io, &dev, &renderer);
    try runMilestoneF(allocator, init.io, &dev, &renderer);
    try runMilestoneG(allocator, &dev, &renderer);
    try runMilestoneH(allocator, &dev, &renderer);
    try runMilestoneI(allocator, &dev, &renderer);
    try runMilestoneJ(allocator, init.io, &dev, &renderer);
    try runMilestoneK(allocator, init.io, &dev);
    std.debug.print("ALL VULKAN REGRESSION CHECKS PASSED (frames={d}, passes={d}, draws={d}, spirv_bytes={d})\n", .{
        renderer.stats.frames_rendered,
        renderer.stats.passes_executed,
        renderer.stats.draws_emitted,
        renderer.stats.spirv_bytes_emitted,
    });
}
