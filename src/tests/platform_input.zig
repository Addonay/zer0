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
const os = @import("../os/root.zig");
const renderer_mod = @import("../renderer/root.zig");
const app_mod = @import("../app.zig");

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

test "display lookup: point and rect resolve across negative origins, union bounds" {
    const list = [_]os.Display{
        .{ .id = @fromBackingInt(@intCast(20)), .primary = true, .bounds = .{ .x = 0, .y = 0, .width = 2560, .height = 1440 }, .refresh_mhz = 59_940 },
        .{ .id = @fromBackingInt(@intCast(10)), .bounds = .{ .x = -1080, .y = 0, .width = 1080, .height = 1920 }, .scale = 1.5, .orientation = .portrait },
    };
    try std.testing.expectEqual(@as(u32, 10), @backingInt(os.displayAt(&list, -500, 900).?.id));
    try std.testing.expectEqual(@as(u32, 20), @backingInt(os.displayAt(&list, 100, 100).?.id));
    try std.testing.expect(os.displayAt(&list, 5000, 5000) == null);
    try std.testing.expectEqual(@as(u32, 20), @backingInt(os.displayForRect(&list, .{ .x = 100, .y = 100, .width = 400, .height = 300 }).?.id));
    // A rect straddling two displays goes to the one holding most of it.
    try std.testing.expectEqual(@as(u32, 10), @backingInt(os.displayForRect(&list, .{ .x = -900, .y = 10, .width = 1000, .height = 100 }).?.id));
    const u = os.desktopBounds(&list);
    try std.testing.expectEqual(@as(f32, -1080), u.x);
    try std.testing.expectEqual(@as(f32, 3640), u.width);
    try std.testing.expectEqual(@as(f32, 1920), u.height);
    try std.testing.expectApproxEqAbs(@as(f32, 59.94), list[0].refreshHz(), 0.01);
}

test "platform keyboard translation: layout vs position, keypad folding, modifiers, repeat, release" {
    const mods: os.Modifiers = .{ .ctrl = true, .shift = true, .caps_lock = true, .num_lock = true, .alt_gr = true };

    // AZERTY: the key at QWERTY "q" types "a".
    const ev = app_mod.platform.translateKey(.{ .key = .key_a, .physical = .key_q, .down = false, .mods = mods }, 12345).?;
    try std.testing.expectEqual(ui.input_router.KeyCode.key_a, ev.code);
    try std.testing.expectEqual(ui.input_router.KeyCode.key_q, ev.physical.?);
    try std.testing.expect(!ev.down);
    try std.testing.expect(!ev.repeat);
    try std.testing.expect(ev.ctrl and ev.shift and ev.caps_lock and ev.num_lock and ev.alt_gr);
    try std.testing.expectEqual(@as(i64, 12345), ev.timestamp_ns);

    const rep = app_mod.platform.translateKey(.{ .key = .minus, .physical = .minus, .down = true, .repeat = true }, 99).?;
    try std.testing.expectEqual(ui.input_router.KeyCode.minus, rep.code);
    try std.testing.expect(rep.repeat and rep.down);

    // Keypad digits and Enter fold onto the main block; operators stay distinct.
    try std.testing.expectEqual(ui.input_router.KeyCode.digit_7, app_mod.platform.translateKey(.{ .key = .kp_7, .physical = .kp_7, .down = true }, 0).?.code);
    try std.testing.expectEqual(ui.input_router.KeyCode.enter, app_mod.platform.translateKey(.{ .key = .kp_enter, .physical = .kp_enter, .down = true }, 0).?.code);
    try std.testing.expectEqual(ui.input_router.KeyCode.kp_add, app_mod.platform.translateKey(.{ .key = .kp_add, .physical = .kp_add, .down = true }, 0).?.code);
    try std.testing.expect(app_mod.platform.translateKey(.{ .key = .unknown, .physical = .unknown, .down = true }, 0) == null);
    // A non-Latin layout still yields the shortcut key from its position.
    try std.testing.expectEqual(ui.input_router.KeyCode.key_c, app_mod.platform.translateKey(.{ .key = os.keymap.logical(0x6d3, .key_c), .physical = .key_c, .down = true }, 0).?.code);

    try std.testing.expectEqual(ui.input_router.PointerButton.left, app_mod.platform.mapMouseButton(.left));
    try std.testing.expectEqual(ui.input_router.PointerButton.right, app_mod.platform.mapMouseButton(.right));
    try std.testing.expectEqual(ui.input_router.PointerButton.middle, app_mod.platform.mapMouseButton(.middle));
    try std.testing.expectEqual(ui.input_router.PointerButton.back, app_mod.platform.mapMouseButton(.back));
    try std.testing.expectEqual(ui.input_router.PointerButton.forward, app_mod.platform.mapMouseButton(.forward));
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
        last_theme: os.Theme = .unknown,
        last_appearance: os.Appearance = .{},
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

        pub fn onPenEvent(self: *@This(), ev: os.PenEvent) !void {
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

        pub fn onSystemThemeChanged(self: *@This(), theme: os.Theme) !void {
            self.last_theme = theme;
        }

        pub fn onAppearanceChanged(self: *@This(), a: os.Appearance) !void {
            self.last_appearance = a;
        }

        pub fn onClipboardChanged(self: *@This(), _: os.ClipboardTarget) !void {
            self.clipboard_notifies += 1;
        }

        pub fn onDisplayEvent(self: *@This(), _: os.Event) !void {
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
    try std.testing.expect(ime.area.width >= 200);
    try std.testing.expect(ime.area.height >= 30);
    try std.testing.expect(ime.caret.x >= ime.area.x and ime.caret.x <= ime.area.x + ime.area.width);
    try std.testing.expectEqual(os.TextPurpose.normal, ime.purpose);

    // 3. Middle-click on focused TextField requests Primary Selection paste (replaces selection!).
    try rt.handlePointer(.{ .kind = .down, .position = field_pt, .button = ui.input_router.PointerButton.middle });
    try rt.handlePointer(.{ .kind = .up, .position = field_pt, .button = ui.input_router.PointerButton.middle });
    try std.testing.expect(pmock.pasted);
    try std.testing.expectEqualStrings("PASTED", (try rt.fieldTextOf(.editor)).?);

    // The input method sees the text around the caret and may rewrite it.
    const around = rt.focusedInputImeOptions().?;
    try std.testing.expectEqualStrings("PASTED", around.surrounding);
    try std.testing.expectEqual(@as(u32, 6), around.cursor);
    try rt.handleDeleteSurrounding(.{ .before = 2, .after = 0 });
    try std.testing.expectEqualStrings("PAST", (try rt.fieldTextOf(.editor)).?);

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
    try rt.handlePen(.{ .pen = 1, .tool = .pen, .phase = .motion, .x = 50, .y = 50, .pressure = 0.75, .tilt_x = 15 });
    try rt.handleGesture(.{ .zoom = 1.25 });
    try rt.handleOsDrop(.begin);
    try rt.handleOsDrop(.{ .file = "/tmp/demo.png" });
    try rt.handleOsDrop(.{ .text = "dropped" });
    try rt.handleOsDrop(.end);
    try rt.handleSystemThemeChanged(.dark);
    try rt.handleAppearanceChanged(.{ .theme = .dark, .high_contrast = true, .reduce_motion = true }, false);
    try rt.handleClipboardChanged(.clipboard);
    try rt.handleDisplayEvent(.{ .data = .{ .display_added = @fromBackingInt(@intCast(1)) } });

    try std.testing.expectEqual(@as(usize, 1), rt.app.touch_events);
    try std.testing.expectEqual(@as(usize, 1), rt.app.pen_events);
    try std.testing.expectApproxEqAbs(@as(f32, 0.75), rt.app.last_pen_pressure, 1e-5);
    try std.testing.expectApproxEqAbs(@as(f32, 1.25), rt.app.gesture_zoom_sum, 1e-5);
    try std.testing.expectEqual(@as(usize, 1), rt.app.drops_files);
    try std.testing.expectEqual(@as(usize, 1), rt.app.drops_texts);
    try std.testing.expectEqual(os.Theme.dark, rt.app.last_theme);
    try std.testing.expect(rt.app.last_appearance.high_contrast);
    try std.testing.expect(rt.motions.prefs.reduce_motion);
    try std.testing.expectEqual(@as(usize, 1), rt.app.clipboard_notifies);
    try std.testing.expectEqual(@as(usize, 1), rt.app.display_notifies);
}
