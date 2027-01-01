//! Live host platform probe (Wayland and X11): displays, theme, power,
//! locales, window controls and getters, IME hints and read-only clipboard
//! inspection, with a leak check on exit.
const std = @import("std");
const z = @import("zer0").engine;
const os = z.os;

pub fn main(_: std.process.Init) !void {
    var gpa_impl: std.heap.DebugAllocator(.{}) = .init;
    defer if (gpa_impl.deinit() == .leak) {
        std.debug.print("FAIL: memory leak detected in platform_probe!\n", .{});
        std.process.exit(1);
    };
    const alloc = gpa_impl.allocator();

    const plat = try os.Platform.init(.{ .allocator = alloc, .app_id = "dev.zer0.platform-probe" });
    defer plat.deinit();

    std.debug.print("=== zer0 Platform Probe ({s}) ===\n", .{@tagName(plat.backend())});
    const displays = plat.displays();
    if (displays.len == 0) return error.NoDisplaysFound;
    if (!displays[0].primary) return error.PrimaryNotFirst;
    for (displays, 0..) |d, i| {
        std.debug.print("  [{d}] id={d} primary={} name=\"{s}\" \"{s}\" bounds=({d},{d} {d}x{d}) work=({d},{d} {d}x{d}) phys={d}x{d}mm scale={d:.2} orient={s} {d}x{d}@{d:.2}Hz ({d} modes)\n", .{
            i,             @backingInt(d.id),       d.primary,          d.name,           d.description,
            d.bounds.x,    d.bounds.y,              d.bounds.width,     d.bounds.height,  d.work_area.x,
            d.work_area.y, d.work_area.width,       d.work_area.height, d.physical_mm[0], d.physical_mm[1],
            d.scale,       @tagName(d.orientation), d.pixels.width,     d.pixels.height,  d.refreshHz(),
            d.modes.len,
        });
    }

    const power = plat.power();
    const locales = try plat.locales(alloc);
    defer plat.freeLocales(alloc, locales);
    std.debug.print("System theme: {s}\nPower: state={s} percent={?d} seconds={?d}\nLocales ({d}):", .{ @tagName(plat.theme()), @tagName(power.state), power.percent, power.seconds_left, locales.len });
    for (locales) |loc| std.debug.print(" {s}", .{loc});
    std.debug.print("\n", .{});

    const win = try plat.createWindow(.{
        .title = "zer0 Platform Probe",
        .size = .{ .width = 480, .height = 320 },
        .min_size = .{ .width = 320, .height = 240 },
        .max_size = .{ .width = 1280, .height = 960 },
    });
    defer win.destroy();

    var events: usize = 0;
    for (0..4) |_| {
        plat.pump(15 * std.time.ns_per_ms);
        while (plat.next()) |_| events += 1;
    }

    win.setMinSize(.{ .width = 300, .height = 200 });
    win.setMaxSize(.{ .width = 1400, .height = 1000 });
    win.setResizable(true);
    win.setAlwaysOnTop(false);
    win.setOpacity(1.0);
    win.setTextInput(.{ .area = .{ .x = 16, .y = 24, .width = 240, .height = 32 }, .caret = .{ .x = 16, .y = 24, .width = 1, .height = 32 } });
    win.setTextInput(.{ .area = .{ .x = 20, .y = 28, .width = 240, .height = 32 }, .caret = .{ .x = 24, .y = 28, .width = 1, .height = 32 } });
    win.setTextInput(null);
    plat.pump(0);
    while (plat.next()) |_| events += 1;

    const sz = win.logicalSize();
    const px = win.pixelSize();
    std.debug.print("Window state: size={d}x{d} pixels={d}x{d} scale={d:.2} mode={s} visible={} focused={} display={d} client_decorated={} events={d}\n", .{
        sz.width, sz.height, px.width, px.height, win.scale(), @tagName(win.mode()), win.isVisible(), win.isFocused(), @backingInt(win.displayId()), win.clientDecorated(), events,
    });
    if (sz.width == 0 or sz.height == 0) return error.ZeroWindowSize;
    if (win.scale() <= 0.0) return error.InvalidWindowScale;

    std.debug.print("Clipboard (read-only): clipboard_mimes={d} primary_mimes={d}\n", .{ plat.clipboardMimes(.clipboard).len, plat.clipboardMimes(.primary).len });
    const mods = plat.modifiers();
    std.debug.print("Modifiers: shift={} ctrl={} alt={} super={}\n", .{ mods.shift, mods.ctrl, mods.alt, mods.super });
    std.debug.print("PASS: platform_probe completed cleanly on {s}\n", .{@tagName(plat.backend())});
}
