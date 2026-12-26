//! Smoke test for the downstream window API. Run on a private Xvfb display.
const std = @import("std");
const z = @import("zer0");
const gpu = @import("gpu");
const wio = @import("wio");
const vk = gpu.vulkan;

pub fn main(init: std.process.Init) !void {
    try wio.init(.{ .allocator = init.gpa, .io = init.io, .eventFn = wio.EventQueue.eventFn });
    defer wio.deinit();
    var queue: wio.EventQueue = .empty;
    defer queue.deinit();
    var win = try wio.Window.create(.{
        .event_fn_data = &queue,
        .custom_chrome = true,
        .transparent = true,
    });
    defer win.destroy();
    const native: vk.NativeSurface = switch (wio.backend.nativeSurface(win.backend)) {
        .wayland => |w| .{ .wayland = .{ .display = w.display, .surface = w.surface } },
        .x11 => |x| .{ .x11 = .{ .display = x.display, .window = x.window } },
    };
    var ctx = try vk.Context.init(switch (native) {
        .x11 => .x11,
        .wayland => .wayland,
    }, .any);
    defer ctx.deinit();
    var surface = try vk.WindowSwapchain.init(&ctx, native, 640, 480, .{ .transparent = true });
    defer surface.deinit();
    wio.update();
    while (queue.pop()) |event| switch (event) {
        .mouse_press => |button| if (button == .left) win.startMove() else win.startResize(.bottom_right),
        else => {},
    };
    win.setVisible(false);
    wio.update();
    var hidden = false;
    while (queue.pop()) |event| {
        if (event == .hidden) hidden = true;
    }
    if (!hidden) return error.MissingHiddenEvent;
    win.setVisible(true);
    wio.update();
    std.debug.print("Transparent window on {s}, alpha mode {d}, format {s}\n", .{ @tagName(native), surface.composite_alpha, @tagName(surface.color_format) });
}
