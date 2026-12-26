//! Comprehensive unit and runtime integration tests for SDL3-grade platform,
//! display/monitor, input (keyboard, 5-button mouse, multi-click, touch, pen,
//! gestures), IME caret area, OS drag-and-drop, clipboard/primary selection,
//! and system theme plumbing.
const std = @import("std");
const core = @import("../core/root.zig");
const reactive = @import("../reactive/root.zig");
const ui = @import("../ui/root.zig");
const scene = @import("../scene/root.zig");
const gpu = @import("gpu");
const wio = @import("wio");
const renderer_mod = @import("../renderer/root.zig");
const app_mod = @import("../app.zig");
const platform = @import("../root.zig").platform;

const dummy_sig: renderer_mod.gpu_renderer.TargetSignature = .{
    .color_format = .rgba8,
    .depth_format = .depth,
    .sample_count = 1,
};

fn presentDummy(rt: anytype, t_ns: i64, w: u32, h: u32) !void {
    _ = try rt.prepareFrame(
        core.time.Instant.fromNs(t_ns),
        0.016,
        1.0,
        dummy_sig,
        w,
        h,
        scene.color_space.LinearPremul.black_opaque,
    );
    rt.promoteCandidate();
}

test "platform displays: primary ordering, negative-origin lookup, orientation transforms, and HDR clamping" {
    const alloc = std.testing.allocator;
    const raw = [_]platform.DisplayInfo{
        .{
            .id = 10,
            .name = "Left Vertical",
            .connector = "DP-1",
            .bounds = .{ .x = -1080, .y = 0, .width = 1080, .height = 1920 },
            .usable_bounds = .{ .x = -1080, .y = 0, .width = 1080, .height = 1920 },
            .physical_width_mm = 300,
            .physical_height_mm = 530,
            .content_scale = 1.5,
            .natural_orientation = .landscape,
            .orientation = wio.display.orientationFromWaylandTransform(true, 1),
            .current_mode = .{ .width = 1080, .height = 1920, .refresh_rate_mhz = 144_000, .refresh_num = 144, .refresh_den = 1 },
            .hdr = .{ .enabled = false, .sdr_white_level = 0.5, .hdr_headroom = 2.5 },
            .is_primary = false,
        },
        .{
            .id = 20,
            .name = "Center Primary",
            .connector = "HDMI-A-1",
            .bounds = .{ .x = 0, .y = 0, .width = 2560, .height = 1440 },
            .usable_bounds = .{ .x = 0, .y = 32, .width = 2560, .height = 1408 },
            .physical_width_mm = 600,
            .physical_height_mm = 340,
            .content_scale = 1.0,
            .natural_orientation = .landscape,
            .orientation = wio.display.orientationFromXrandrRotation(true, 1),
            .current_mode = .{ .width = 2560, .height = 1440, .refresh_rate_mhz = 59_940, .refresh_num = 60_000, .refresh_den = 1001 },
            .is_primary = true,
        },
    };

    var list = try wio.display.cloneDisplayList(alloc, &raw);
    defer list.deinit();

    // Primary display is hoisted to index 0.
    try std.testing.expectEqual(@as(usize, 2), list.items.len);
    try std.testing.expectEqual(@as(platform.DisplayId, 20), list.items[0].id);
    try std.testing.expectEqual(@as(platform.DisplayId, 20), list.primary().?.id);

    // HDR values normalized >= 1.0 and enabled when headroom > 1.0.
    const left = list.findById(10).?;
    try std.testing.expect(left.hdr.enabled);
    try std.testing.expectApproxEqAbs(@as(f32, 1.0), left.hdr.sdr_white_level, 1e-5);
    try std.testing.expectApproxEqAbs(@as(f32, 2.5), left.hdr.hdr_headroom, 1e-5);
    try std.testing.expectEqual(platform.DisplayOrientation.portrait, left.orientation);
    try std.testing.expectApproxEqAbs(@as(f32, 144.0), left.dpi(), 1e-4);

    // Negative-X monitor point & rect lookups.
    try std.testing.expectEqual(@as(platform.DisplayId, 10), list.findForPoint(-500, 900).?.id);
    try std.testing.expectEqual(@as(platform.DisplayId, 20), list.findForRect(.{ .x = 100, .y = 100, .width = 400, .height = 300 }).?.id);

    // Desktop union bounds spans [-1080..2560) x [0..1920).
    const u = list.desktopBounds();
    try std.testing.expect(u.eql(.{ .x = -1080, .y = 0, .width = 3640, .height = 1920 }));

    // NTSC 59.94 Hz calculation.
    try std.testing.expectApproxEqAbs(@as(f32, 59.94), list.items[0].current_mode.refreshRateHz(), 0.01);
}

test "platform keyboard translation covers punctuation, numpad, F13-F24, modifiers, repeat, and release" {
    const mods: wio.Modifiers = .{
        .control = true,
        .left_control = true,
        .shift = true,
        .right_shift = true,
        .caps_lock = true,
        .num_lock = true,
        .alt_gr = true,
    };

    // Logical vs physical separation + release + repeat flags.
    const ev = app_mod.platform.translateKeys(.{ .physical = .q, .logical = .a }, mods, false, false, 12345).?;
    try std.testing.expectEqual(ui.input_router.KeyCode.key_a, ev.code);
    try std.testing.expectEqual(ui.input_router.KeyCode.key_q, ev.physical.?);
    try std.testing.expect(!ev.down);
    try std.testing.expect(!ev.repeat);
    try std.testing.expect(ev.ctrl and ev.shift and ev.caps_lock and ev.num_lock and ev.alt_gr);
    try std.testing.expectEqual(@as(i64, 12345), ev.timestamp_ns);

    const rep = app_mod.platform.translateKeys(.{ .physical = .minus, .logical = .minus }, .{}, true, true, 99).?;
    try std.testing.expectEqual(ui.input_router.KeyCode.minus, rep.code);
    try std.testing.expect(rep.repeat and rep.down);

    // Punctuation, numpad ops, F24, modifiers all translate.
    try std.testing.expectEqual(ui.input_router.KeyCode.left_bracket, app_mod.platform.mapKeyCode(.left_bracket).?);
    try std.testing.expectEqual(ui.input_router.KeyCode.kp_add, app_mod.platform.mapKeyCode(.kp_plus).?);
    try std.testing.expectEqual(ui.input_router.KeyCode.f24, app_mod.platform.mapKeyCode(.f24).?);
    try std.testing.expectEqual(ui.input_router.KeyCode.right_super, app_mod.platform.mapKeyCode(.right_gui).?);
    try std.testing.expectEqual(ui.input_router.KeyCode.insert, app_mod.platform.mapKeyCode(.insert).?);

    // All 5 mouse buttons map cleanly.
    try std.testing.expectEqual(ui.input_router.PointerButton.left, app_mod.platform.mapMouseButton(.left));
    try std.testing.expectEqual(ui.input_router.PointerButton.right, app_mod.platform.mapMouseButton(.right));
    try std.testing.expectEqual(ui.input_router.PointerButton.middle, app_mod.platform.mapMouseButton(.middle));
    try std.testing.expectEqual(ui.input_router.PointerButton.back, app_mod.platform.mapMouseButton(.back));
    try std.testing.expectEqual(ui.input_router.PointerButton.forward, app_mod.platform.mapMouseButton(.forward));

    // Live KeyboardState bitset tracks press/release/clear.
    var ks: wio.KeyboardState = .{};
    ks.onKeyDown(@backingInt(wio.Key.a));
    ks.onKeyDown(@backingInt(wio.Key.left_shift));
    try std.testing.expect(ks.isDown(@backingInt(wio.Key.a)));
    try std.testing.expectEqual(@as(usize, 2), ks.count());
    ks.onKeyUp(@backingInt(wio.Key.a));
    try std.testing.expect(!ks.isDown(@backingInt(wio.Key.a)));
    ks.clear();
    try std.testing.expectEqual(@as(usize, 0), ks.count());
}

test "TextField supports word selection, word navigation, and word deletion with undo" {
    var tf = ui.TextField.init(std.testing.allocator);
    defer tf.deinit();

    try tf.setText("hello world_42, zig!");
    // Double-click inside "world_42".
    tf.selectWordAt(8);
    try std.testing.expectEqualStrings("world_42", tf.selectedText());

    // Move to end, Ctrl+Left skips punctuation and lands on "zig".
    tf.moveEnd(false);
    tf.moveWordLeft(false); // before "!"
    tf.moveWordLeft(false); // before "zig"
    try std.testing.expectEqual(@as(usize, 16), tf.caret);

    // Ctrl+Shift+Right selects "zig".
    tf.moveWordRight(true);
    try std.testing.expectEqualStrings("zig", tf.selectedText());

    // Ctrl+Backspace deletes word backward cleanly and undoes atomically.
    tf.moveEnd(false);
    try std.testing.expect(try tf.deleteWordBackward()); // deletes "!"
    try std.testing.expectEqualStrings("hello world_42, zig", tf.text());
    try std.testing.expect(try tf.deleteWordBackward()); // deletes "zig"
    try std.testing.expectEqualStrings("hello world_42, ", tf.text());
    try std.testing.expect(try tf.undo());
    try std.testing.expectEqualStrings("hello world_42, zig", tf.text());
}

test "UiRuntime integrates multi-click selection, primary clipboard, IME caret rect, 5-button mouse, touch, pen, gestures, OS drops, and theme/display hooks" {
    const FullApp = struct {
        pub const Action = union(enum) { field_changed: []const u8, btn_clicked };
        key_downs: usize = 0,
        key_ups: usize = 0,
        key_repeats: usize = 0,
        aux_presses: usize = 0,
        touch_events: usize = 0,
        pen_events: usize = 0,
        last_pen_pressure: f32 = 0,
        gesture_zoom_sum: f32 = 0,
        drops_files: usize = 0,
        drops_texts: usize = 0,
        last_theme: wio.SystemTheme = .unknown,
        clipboard_notifies: usize = 0,
        display_notifies: usize = 0,

        pub fn init(_: *reactive.Graph) !@This() {
            return .{};
        }

        pub fn view(_: *@This(), v: *ui.View(Action)) !void {
            var root = try v.column(.root, .{ .width = .fill, .height = .fill, .padding = core.geometry.Insets.all(16), .gap = 10 });
            try root.textField(.editor, .{
                .initial_text = "alpha beta gamma",
                .width = .{ .px = 260 },
                .height = .{ .px = 38 },
                .change = .to(.field_changed),
            });
            try root.button(.go, .{
                .label = "Go",
                .width = .{ .px = 100 },
                .height = .{ .px = 36 },
                .activate = .btn_clicked,
            });
        }

        pub fn onAction(_: *@This(), _: Action) !void {}

        pub fn onKeyEvent(self: *@This(), ev: ui.input_router.KeyEvent) !bool {
            if (ev.down) {
                if (ev.repeat) self.key_repeats += 1 else self.key_downs += 1;
            } else {
                self.key_ups += 1;
            }
            return false;
        }

        pub fn onAuxButton(self: *@This(), button: u8, down: bool) !void {
            if (down and button == ui.input_router.PointerButton.back) self.aux_presses += 1;
        }

        pub fn onTouchEvent(self: *@This(), _: app_mod.TouchEvent) !void {
            self.touch_events += 1;
        }

        pub fn onPenEvent(self: *@This(), ev: wio.PenEvent) !void {
            self.pen_events += 1;
            self.last_pen_pressure = ev.pressure;
        }

        pub fn onGestureEvent(self: *@This(), ev: app_mod.GestureEvent) !void {
            if (ev == .zoom) self.gesture_zoom_sum += ev.zoom;
        }

        pub fn onDropEvent(self: *@This(), ev: app_mod.OsDropEvent) !void {
            switch (ev) {
                .file => self.drops_files += 1,
                .text => self.drops_texts += 1,
                else => {},
            }
        }

        pub fn onSystemThemeChanged(self: *@This(), theme: wio.SystemTheme) !void {
            self.last_theme = theme;
        }

        pub fn onClipboardChanged(self: *@This(), _: wio.ClipboardUpdate) !void {
            self.clipboard_notifies += 1;
        }

        pub fn onDisplayEvent(self: *@This(), _: wio.Event) !void {
            self.display_notifies += 1;
        }
    };

    var dev = try gpu.Device.init(std.testing.allocator, .{
        .backend = .dummy,
        .defaults = .{ .color_format = .rgba8, .depth_format = .depth },
    });
    defer dev.deinit();

    const rt = try app_mod.UiRuntime(FullApp).create(std.testing.allocator, std.testing.io, &dev, 1, core.geometry.Size.init(480, 360));
    defer rt.destroy();

    const PrimaryMock = struct {
        rt: *app_mod.UiRuntime(FullApp),
        last_primary: [64]u8 = undefined,
        last_primary_len: usize = 0,
        pasted: bool = false,

        fn setPrimary(raw: ?*anyopaque, txt: []const u8) void {
            const m: *@This() = @ptrCast(@alignCast(raw.?));
            const n = @min(txt.len, m.last_primary.len);
            @memcpy(m.last_primary[0..n], txt[0..n]);
            m.last_primary_len = n;
        }
        fn reqPrimary(raw: ?*anyopaque) void {
            const m: *@This() = @ptrCast(@alignCast(raw.?));
            m.pasted = true;
            m.rt.handlePasteText("PASTED") catch {};
        }
    };
    var pmock: PrimaryMock = .{ .rt = rt };
    rt.fields.set_clip_ctx = &pmock;
    rt.fields.set_primary_fn = PrimaryMock.setPrimary;
    rt.fields.request_primary_fn = PrimaryMock.reqPrimary;

    try presentDummy(rt, 0, 480, 360);

    // 1. Triple-click inside the TextField focuses it, selects all text, and publishes to Primary Selection!
    const field_pt = core.geometry.Point.init(40, 30);
    try rt.handlePointer(.{ .kind = .down, .position = field_pt, .button = ui.input_router.PointerButton.left, .clicks = 3 });
    try rt.handlePointer(.{ .kind = .up, .position = field_pt, .button = ui.input_router.PointerButton.left, .clicks = 3 });
    try std.testing.expect(rt.isInputFocused());
    try std.testing.expectEqualStrings("alpha beta gamma", pmock.last_primary[0..pmock.last_primary_len]);

    // 2. IME options return real non-zero bounding area & cursor for the focused field!
    const ime = rt.focusedInputImeOptions().?;
    try std.testing.expect(ime.area != null);
    try std.testing.expect(ime.area.?.size.width >= 200);
    try std.testing.expect(ime.area.?.size.height >= 30);
    try std.testing.expectEqual(wio.TextInputPurpose.normal, ime.purpose);

    // 3. Middle-click on focused TextField requests Primary Selection paste (replaces selection!).
    try rt.handlePointer(.{ .kind = .down, .position = field_pt, .button = ui.input_router.PointerButton.middle });
    try rt.handlePointer(.{ .kind = .up, .position = field_pt, .button = ui.input_router.PointerButton.middle });
    try std.testing.expect(pmock.pasted);
    try std.testing.expectEqualStrings("PASTED", (try rt.fieldTextOf(.editor)).?);

    // 4. Key down, repeat, and key release all reach App.onKeyEvent.
    try rt.handleKey(.{ .code = .f5, .down = true, .repeat = false });
    try rt.handleKey(.{ .code = .f5, .down = true, .repeat = true });
    try rt.handleKey(.{ .code = .f5, .down = false, .repeat = false });
    try std.testing.expectEqual(@as(usize, 1), rt.app.key_downs);
    try std.testing.expectEqual(@as(usize, 1), rt.app.key_repeats);
    try std.testing.expectEqual(@as(usize, 1), rt.app.key_ups);

    // 5. Aux mouse button (Back / X1).
    try rt.handlePointer(.{ .kind = .down, .position = field_pt, .button = ui.input_router.PointerButton.back });
    try rt.handlePointer(.{ .kind = .up, .position = field_pt, .button = ui.input_router.PointerButton.back });
    try std.testing.expectEqual(@as(usize, 1), rt.app.aux_presses);

    // 6. Touch, Pen, Gesture, OS Drop, System Theme, Clipboard Update, Display events.
    try rt.handleTouch(.{ .id = 0, .kind = .down, .position = field_pt });
    try rt.handlePen(.{ .pen_id = 1, .tool = .pen, .kind = .motion, .x = 50, .y = 50, .pressure = 0.75, .tilt_x = 15, .in_proximity = true, .tip_down = true });
    try rt.handleGesture(.{ .zoom = 1.25 });
    try rt.handleOsDrop(.begin);
    try rt.handleOsDrop(.{ .file = "/tmp/demo.png" });
    try rt.handleOsDrop(.{ .text = "dropped" });
    try rt.handleOsDrop(.end);
    try rt.handleSystemThemeChanged(.dark);
    try rt.handleClipboardChanged(.{ .target = .system, .owner = false });
    try rt.handleDisplayEvent(.{ .display_added = 1 });

    try std.testing.expectEqual(@as(usize, 1), rt.app.touch_events);
    try std.testing.expectEqual(@as(usize, 1), rt.app.pen_events);
    try std.testing.expectApproxEqAbs(@as(f32, 0.75), rt.app.last_pen_pressure, 1e-5);
    try std.testing.expectApproxEqAbs(@as(f32, 1.25), rt.app.gesture_zoom_sum, 1e-5);
    try std.testing.expectEqual(@as(usize, 1), rt.app.drops_files);
    try std.testing.expectEqual(@as(usize, 1), rt.app.drops_texts);
    try std.testing.expectEqual(wio.SystemTheme.dark, rt.app.last_theme);
    try std.testing.expectEqual(@as(usize, 1), rt.app.clipboard_notifies);
    try std.testing.expectEqual(@as(usize, 1), rt.app.display_notifies);
}
