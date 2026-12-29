//! Single-pass fullscreen-shader host. `zer0.os` owns event delivery, zer0 owns
//! the Vulkan instance, swapchain and command submission. Keep every owner
//! stable until teardown.
const std = @import("std");
const os = @import("../os/root.zig");
const gpu = @import("gpu");
const vk = gpu.vulkan;
const geometry = @import("../core/geometry.zig");
const shaders = @import("../renderer/shaders.zig");

pub const Event = union(enum) {
    resize: geometry.Size,
    pointer: ?geometry.Point,
    press,
    space,
};

pub const Options = struct {
    title: []const u8,
    width: u16 = 840,
    height: u16 = 640,
    frame_limit: ?usize = null,
};

fn logicalSize(size: os.LogicalSize) geometry.Size {
    return .{ .width = size.width, .height = size.height };
}

/// Experimental Linux single-pass surface. A scene provides a SPIR-V fragment
/// stage, a uniform block and event, advance and uniforms methods. All fallible
/// application work precedes acquisition of an image.
pub fn run(allocator: std.mem.Allocator, io: std.Io, options: Options, scene: anytype) !void {
    const Scene = @TypeOf(scene.*);
    if (options.width == 0 or options.height == 0) return error.InvalidSize;
    if (options.frame_limit == 0) return;
    _ = io;
    const plat = try os.Platform.init(.{ .allocator = allocator, .app_id = "zer0" });
    defer plat.deinit();
    const window = try plat.createWindow(.{ .title = options.title, .app_id = "zer0", .size = .{ .width = @floatFromInt(options.width), .height = @floatFromInt(options.height) } });
    defer window.destroy();
    const native: vk.NativeSurface = switch (window.nativeSurface()) {
        .wayland => |w| .{ .wayland = .{ .display = w.display, .surface = w.surface } },
        .x11 => |x| .{ .x11 = .{ .display = x.display, .window = x.window } },
        .none => return error.NoNativeSurface,
    };
    var ctx = try vk.Context.init(switch (native) {
        .x11 => .x11,
        .wayland => .wayland,
    }, .any);
    defer ctx.deinit();
    const paced = plat.backend() == .wayland;
    var physical = window.pixelSize();
    var surface = try vk.WindowSwapchain.init(&ctx, native, physical.width, physical.height, .{ .linear_blending = false, .externally_paced = paced });
    defer surface.deinit();
    var device = try gpu.Device.init(allocator, .{ .backend = ctx.device_options(), .defaults = .{ .color_format = surface.color_format, .depth_format = .depth } });
    defer device.deinit();
    const vs = shaders.fullscreen_vert;

    const shader = try device.createShader(.{
        .stages = .{ .render = .{ .vertex = .{ .code = .{ .bytecode = &vs } }, .fragment = .{ .code = .{ .bytecode = &Scene.fragment } } } },
        .uniform_blocks = &.{.{ .slot = 0, .stage = .fragment, .size = @sizeOf(Scene.Uniforms) }},
    });
    defer device.destroy(shader);
    const pipe = try device.createPipeline(.{ .shader = shader });
    defer device.destroy(pipe);
    defer ctx.wait_idle();
    try scene.event(.{ .resize = logicalSize(window.logicalSize()) });
    var animating = false;
    var dirty = true;
    var frame_ready = true;
    var last = plat.now();
    var frames: usize = 0;
    var wait: ?u64 = 0;
    std.debug.print("zer0 {s} / Vulkan / {s}\n", .{ @tagName(native), ctx.device_label() });
    while (true) {
        plat.pump(wait);
        const now = plat.now();
        const dt = @as(f64, @floatFromInt(now -| last)) / 1e9;
        last = now;
        // Sample the previous destination before consuming fresh input, even
        // after a long wait. The new destination must not inherit idle time.
        if (animating) {
            animating = scene.advance(dt);
            dirty = true;
        }
        while (plat.next()) |event| {
            const input: Event = switch (event.data) {
                .close_requested => return,
                .key => |key| if (!key.down or key.repeat) continue else switch (key.physical) {
                    .escape => return,
                    .space => .space,
                    else => continue,
                },
                .visible, .frame => {
                    if (event.data == .frame) frame_ready = true;
                    dirty = true;
                    continue;
                },
                .resized => |r| blk: {
                    physical = r.pixels;
                    dirty = true;
                    break :blk .{ .resize = logicalSize(r.logical) };
                },
                .pointer_enter, .pointer_motion => |p| .{ .pointer = .{ .x = p.x, .y = p.y } },
                .pointer_leave => .{ .pointer = null },
                .focus => |f| if (f) continue else .{ .pointer = null },
                .pointer_button => |b| if (b.down and b.button == .left) .press else continue,
                else => continue,
            };
            try scene.event(input);
            dirty = true;
            animating = true;
        }
        const logical = window.logicalSize();
        const drawable = window.isVisible() and logical.width > 0 and logical.height > 0 and physical.width > 0 and physical.height > 0;
        var presented = false;
        if (drawable and (dirty or options.frame_limit != null) and (!paced or frame_ready)) {
            if (paced) window.requestFrame();
            if (try surface.acquire(physical.width, physical.height)) |sc| {
                const frame: Scene.Uniforms = scene.uniforms(.{
                    .x = @as(f32, @floatFromInt(sc.width)) / logical.width,
                    .y = @as(f32, @floatFromInt(sc.height)) / logical.height,
                });
                var pass = device.beginPass(.{ .target = .{ .swapchain = sc } });
                pass.setPipeline(pipe);
                pass.setUniforms(0, &frame);
                pass.draw(.{ .count = 3 });
                pass.end();
                device.commit();
                try surface.present();
                presented = true;
                frames += 1;
                dirty = false;
                if (options.frame_limit == frames) {
                    std.debug.print("presented {d} frames at {d}x{d}\n", .{ frames, sc.width, sc.height });
                    return;
                }
            } else dirty = true;
            frame_ready = !paced or !presented;
        }
        const busy = drawable and (animating or dirty or options.frame_limit != null);
        wait = if (!busy) null else if (paced and !frame_ready) 100 * std.time.ns_per_ms else 0;
    }
}
