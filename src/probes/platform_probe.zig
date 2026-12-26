//! Live host platform probe (Wayland and X11).
//!
//! Verifies real monitor enumeration, primary display ordering, usable bounds,
//! DPI/scale, system theme (XDG Desktop Portal via D-Bus), power status,
//! preferred locales, window controls/getters, IME area hints, and non-destructive
//! read-only clipboard MIME inspection. Also asserts zero memory leaks via
//! `DebugAllocator`.
const std = @import("std");
const z = @import("zer0");
const wio = @import("wio");
const platform = z.platform;

pub fn main(init: std.process.Init) !void {
    var gpa_impl: std.heap.DebugAllocator(.{}) = .init;
    defer {
        const leak = gpa_impl.deinit();
        if (leak == .leak) {
            std.debug.print("FAIL: memory leak detected in platform_probe!\n", .{});
            std.process.exit(1);
        }
    }
    const alloc = gpa_impl.allocator();

    try wio.init(.{
        .allocator = alloc,
        .io = init.io,
        .eventFn = wio.EventQueue.eventFn,
    });
    defer wio.deinit();

    var queue: wio.EventQueue = .empty;
    defer queue.deinit();

    // 1. Displays / monitors
    var displays = try platform.getDisplays(alloc);
    defer displays.deinit();

    const primary_id = platform.getPrimaryDisplayId();
    std.debug.print("=== zer0 Platform Probe ===\n", .{});
    std.debug.print("Displays ({d}), primary_id={d}:\n", .{ displays.items.len, primary_id });

    if (displays.items.len == 0) return error.NoDisplaysFound;
    if (primary_id == platform.invalid_display_id) return error.MissingPrimaryDisplay;
    if (displays.items[0].id != primary_id) return error.PrimaryNotFirst;

    for (displays.items, 0..) |d, idx| {
        std.debug.print(
            "  [{d}] id={d} primary={} name=\"{s}\" connector=\"{s}\" bounds=({d},{d} {d}x{d}) usable=({d},{d} {d}x{d}) phys={d}x{d}mm scale={d:.2} orient={s} mode={d}x{d}@{d:.2}Hz ({d} modes)\n",
            .{
                idx,
                d.id,
                d.is_primary,
                d.name,
                d.connector,
                d.bounds.x,
                d.bounds.y,
                d.bounds.width,
                d.bounds.height,
                d.usable_bounds.x,
                d.usable_bounds.y,
                d.usable_bounds.width,
                d.usable_bounds.height,
                d.physical_width_mm,
                d.physical_height_mm,
                d.content_scale,
                @tagName(d.orientation),
                d.current_mode.width,
                d.current_mode.height,
                d.current_mode.refreshRateHz(),
                d.modes.len,
            },
        );
    }

    const desktop = displays.desktopBounds();
    std.debug.print("Desktop union bounds: ({d},{d} {d}x{d})\n", .{
        desktop.x,
        desktop.y,
        desktop.width,
        desktop.height,
    });

    // 2. System theme, power, locales
    const theme = platform.getSystemTheme();
    const power = platform.getPowerInfo();
    const locales = try platform.getPreferredLocales(alloc);
    defer platform.freeStringList(alloc, locales);

    std.debug.print("System theme: {s}\n", .{@tagName(theme)});
    std.debug.print("Power: state={s} percent={?d} seconds={?d}\n", .{
        @tagName(power.state),
        power.percent,
        power.seconds_remaining,
    });
    std.debug.print("Locales ({d}):", .{locales.len});
    for (locales) |loc| {
        std.debug.print(" {s}", .{loc});
    }
    std.debug.print("\n", .{});

    // 3. Window creation, sizing constraints, controls, and getters
    var win = try wio.Window.create(.{
        .event_fn_data = &queue,
        .title = "zer0 Platform Probe",
        .size = .{ .width = 480, .height = 320 },
        .min_size = .{ .width = 320, .height = 240 },
        .max_size = .{ .width = 1280, .height = 960 },
        .resizable = true,
        .bordered = true,
    });
    defer win.destroy();

    const native = wio.backend.nativeSurface(win.backend);
    std.debug.print("Active window backend: {s}\n", .{@tagName(native)});

    // Pump initial configure / surface-enter / map events.
    for (0..4) |_| {
        wio.update();
        wio.wait(.{ .timeout_ns = 15_000_000 });
    }
    wio.update();

    var event_count: usize = 0;
    while (queue.pop()) |_| {
        event_count += 1;
    }

    // Exercise window controls safely.
    win.setMinSize(.{ .width = 300, .height = 200 });
    win.setMaxSize(.{ .width = 1400, .height = 1000 });
    win.setResizable(true);
    win.setBordered(true);
    win.setAlwaysOnTop(false);
    win.setOpacity(1.0);
    win.enableTextInput(.{
        .area = .{
            .origin = .{ .x = 16, .y = 24 },
            .size = .{ .width = 240, .height = 32 },
        },
        .cursor_offset = 0,
        .purpose = .normal,
        .multiline = false,
    });
    win.setTextInputArea(.{
        .area = .{
            .origin = .{ .x = 20, .y = 28 },
            .size = .{ .width = 240, .height = 32 },
        },
        .cursor_offset = 4,
    });
    win.disableTextInput();
    wio.update();
    while (queue.pop()) |_| {
        event_count += 1;
    }

    const sz = win.getSize();
    const phys = win.getPhysicalSize();
    const pos = win.getPosition();
    const scale = win.getScale();
    const mode = win.getMode();
    const win_display = win.getDisplayId();
    std.debug.print(
        "Window state: pos=({d},{d}) size={d}x{d} phys={d}x{d} scale={d:.2} mode={s} visible={} focused={} display_id={d} events={d}\n",
        .{
            pos.x,
            pos.y,
            sz.width,
            sz.height,
            phys.width,
            phys.height,
            scale,
            @tagName(mode),
            win.isVisible(),
            win.isFocused(),
            win_display,
            event_count,
        },
    );
    if (sz.width == 0 or sz.height == 0) return error.ZeroWindowSize;
    if (scale <= 0.0) return error.InvalidWindowScale;

    // 4. Non-destructive read-only clipboard & primary selection inspection
    const sys_mimes = try win.getClipboardMimeTypes(.system, alloc);
    defer platform.freeStringList(alloc, sys_mimes);
    const prim_mimes = try win.getClipboardMimeTypes(.primary, alloc);
    defer platform.freeStringList(alloc, prim_mimes);
    std.debug.print("Clipboard (read-only): system_mimes={d} primary_mimes={d} has_text={} has_primary_text={}\n", .{
        sys_mimes.len,
        prim_mimes.len,
        win.hasClipboardText(),
        win.hasPrimarySelectionText(),
    });

    // 5. Global input state snapshot
    const mods = platform.getModifiers();
    const btns = platform.getMouseButtons();
    const mpos = platform.getMousePosition();
    std.debug.print("Input state: shift={} ctrl={} alt={} gui={} mouse=({d:.1},{d:.1}) buttons={d}\n", .{
        mods.shift,
        mods.control,
        mods.alt,
        mods.gui,
        mpos.x,
        mpos.y,
        @as(u8, @bitCast(btns)),
    });

    std.debug.print("PASS: platform_probe completed cleanly on {s}\n", .{@tagName(native)});
}
