//! Linux host experiment. Wio owns event delivery, zer0 owns the Vulkan instance,
//! swapchain and command submission. Keep every owner stable until teardown.
const std = @import("std");
const wio = @import("wio");
const vk = @import("renderer/vulkan.zig");
const gpu = @import("gpu/root.zig");
const z = @import("root.zig");

/// Retained GPU application host. The legacy run function draws a fullscreen shader.
pub const runWindow = @import("app/platform.zig").runWindow;
pub const runWindowWith = @import("app/platform.zig").runWindowWith;
pub const WindowOptions = @import("app/runtime.zig").WindowOptions;

pub const Event = union(enum) {
    resize: z.Size,
    pointer: ?z.Point,
    press,
    space,
};

pub const Options = struct {
    title: []const u8,
    width: u16 = 840,
    height: u16 = 640,
    frame_limit: ?usize = null,
};

fn logicalSize(size: wio.Size) z.Size {
    return .{ .width = @floatFromInt(size.width), .height = @floatFromInt(size.height) };
}

/// Experimental Linux single-pass surface. A scene provides a SPIR-V fragment
/// stage, a uniform block and event, advance and uniforms methods. All fallible
/// application work precedes acquisition of an image.
pub fn run(allocator: std.mem.Allocator, io: std.Io, options: Options, scene: anytype) !void {
    const Scene = @TypeOf(scene.*);
    if (options.width == 0 or options.height == 0) return error.InvalidSize;
    if (options.frame_limit == 0) return;
    try wio.init(.{ .allocator = allocator, .io = io, .eventFn = wio.EventQueue.eventFn });
    defer wio.deinit();
    var events: wio.EventQueue = .empty;
    defer events.deinit();
    var logical: wio.Size = .{ .width = options.width, .height = options.height };
    var physical = logical;
    var window = try wio.Window.create(.{ .title = options.title, .app_id = "zer0", .size = logical, .scale = 1, .event_fn_data = &events });
    defer window.destroy();
    const native: vk.NativeSurface = switch (wio.backend.nativeSurface(window.backend)) {
        .wayland => |w| .{ .wayland = .{ .display = w.display, .surface = w.surface } },
        .x11 => |x| .{ .x11 = .{ .display = x.display, .window = x.window } },
    };
    var ctx = try vk.Context.init(switch (native) {
        .x11 => .x11,
        .wayland => .wayland,
    }, .any);
    defer ctx.deinit();
    var surface = try vk.WindowSwapchain.init(&ctx, native, physical.width, physical.height, .{ .linear_blending = false });
    defer surface.deinit();
    var device = try gpu.Device.init(allocator, .{ .backend = ctx.device_options(), .defaults = .{ .color_format = surface.color_format, .depth_format = .depth } });
    defer device.deinit();
    const vs align(4) = @embedFile("renderer/fullscreen.vert.spv").*;

    const shader = try device.createShader(.{
        .stages = .{ .render = .{ .vertex = .{ .code = .{ .bytecode = &vs } }, .fragment = .{ .code = .{ .bytecode = &Scene.fragment } } } },
        .uniform_blocks = &.{.{ .slot = 0, .stage = .fragment, .size = @sizeOf(Scene.Uniforms) }},
    });
    defer device.destroy(shader);
    const pipe = try device.createPipeline(.{ .shader = shader });
    defer device.destroy(pipe);
    defer ctx.wait_idle();
    try scene.event(.{ .resize = logicalSize(logical) });
    var animating = false;
    var dirty = true;
    var visible = false;
    var last = std.Io.Clock.awake.now(io);
    var frames: usize = 0;
    std.debug.print("zer0 {s} / Vulkan / {s}\n", .{ @tagName(native), ctx.device_label() });
    while (true) {
        wio.update();
        const now = std.Io.Clock.awake.now(io);
        const dt = @as(f64, @floatFromInt(last.durationTo(now).toNanoseconds())) / 1e9;
        last = now;
        // Sample the previous destination before consuming fresh input, even
        // after a long wait. The new destination must not inherit idle time.
        if (animating) {
            animating = scene.advance(dt);
            dirty = true;
        }
        while (events.pop()) |event| {
            const input: Event = switch (event) {
                .close => return,
                .key_press => |key| switch (key.physical) {
                    .escape => return,
                    .space => .space,
                    else => continue,
                },
                .visible => {
                    visible = true;
                    dirty = true;
                    continue;
                },
                .hidden => {
                    visible = false;
                    continue;
                },
                .draw => {
                    dirty = true;
                    continue;
                },
                .size_physical => |size| {
                    physical = size;
                    dirty = true;
                    continue;
                },
                .size_logical => |size| blk: {
                    logical = size;
                    break :blk .{ .resize = logicalSize(size) };
                },
                .mouse => |pos| .{ .pointer = .{ .x = @floatFromInt(pos.x), .y = @floatFromInt(pos.y) } },
                .mouse_leave, .unfocused => .{ .pointer = null },
                .mouse_press => |button| if (button == .left) .press else continue,
                else => continue,
            };
            try scene.event(input);
            dirty = true;
            animating = true;
        }
        const drawable = visible and logical.width > 0 and logical.height > 0 and physical.width > 0 and physical.height > 0;
        if (drawable and (dirty or options.frame_limit != null)) {
            if (try surface.acquire(physical.width, physical.height)) |sc| {
                const frame: Scene.Uniforms = scene.uniforms(.{
                    .x = @as(f32, @floatFromInt(sc.width)) / @as(f32, @floatFromInt(logical.width)),
                    .y = @as(f32, @floatFromInt(sc.height)) / @as(f32, @floatFromInt(logical.height)),
                });
                var pass = device.beginPass(.{ .target = .{ .swapchain = sc } });
                pass.setPipeline(pipe);
                pass.setUniforms(0, &frame);
                pass.draw(.{ .count = 3 });
                pass.end();
                device.commit();
                try surface.present();
                frames += 1;
                dirty = false;
                if (options.frame_limit == frames) {
                    std.debug.print("presented {d} frames at {d}x{d}\n", .{ frames, sc.width, sc.height });
                    return;
                }
            } else dirty = true;
        }
        wio.wait(.{ .timeout_ns = if (drawable and (animating or dirty or options.frame_limit != null)) 8 * std.time.ns_per_ms else null });
    }
}
