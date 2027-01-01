//! Smoke test for a transparent, undecorated window. Run on a private Xvfb
//! display or a headless Wayland compositor.
const std = @import("std");
const z = @import("zer0").engine;
const gpu = @import("gpu");
const os = z.os;
const vk = gpu.vulkan;

pub fn main(init: std.process.Init) !void {
    const plat = try os.Platform.init(.{ .allocator = init.gpa, .app_id = "dev.zer0.chrome" });
    defer plat.deinit();
    const win = try plat.createWindow(.{ .title = "zer0 chrome probe", .decorations = .none, .transparent = true, .size = .{ .width = 640, .height = 480 } });
    defer win.destroy();
    const native = try z.app.platform.nativeSurface(win);
    var ctx = try vk.Context.init(switch (native) {
        .x11 => .x11,
        .wayland => .wayland,
    }, .any);
    defer ctx.deinit();
    const px = win.pixelSize();
    var surface = try vk.WindowSwapchain.init(&ctx, native, px.width, px.height, .{ .transparent = true });
    defer surface.deinit();
    plat.pump(0);
    while (plat.next()) |event| switch (event.data) {
        .pointer_button => |b| if (b.down) {
            if (b.button == .left) win.startMove() else win.startResize(.bottom_right);
        },
        else => {},
    };
    std.debug.print("Transparent window on {s}, alpha mode {d}, format {s}, client decorated {}\n", .{ @tagName(native), surface.composite_alpha, @tagName(surface.color_format), win.clientDecorated() });
}
