//! Comprehensive tests covering the expanded public `View(Action)` & `UiRuntime`
//! API surface:
//! - Layout props (`flex_grow`, `flex_wrap`, `margin`, `align_self`, `position = .absolute` + `inset`, `aspect_ratio`, `spacer`).
//! - Dynamic parent-constrained wrapping typography & steady-state zero-reshape stability.
//! - Standard interactive control kit (`checkbox`, `toggleSwitch`, `radio`, `slider`, `progress`, `tabs`/`tab`, `divider`, `badge`).
//! - Visual APIs (`v.theme` dark/light cascade, `v.gradient` multi-gradient stop safety + radii, `backdrop_blur`/`glass_tint`/`content_blur`, `scale`/`rotation`, `z_index`, `createRgbaTexture` + `v.image`, `v.canvasWith`).
//! - 2D scrolling (`scrollWith(..., .horizontal)`), variable-height `FenwickHeights` virtual list + `FailingAllocator` OOM rollback safety.
//! - Right-click (`secondary_activate`), hover enter/leave, global `onKeyEvent` shortcuts, and `cursorShape()`.
const std = @import("std");
const core = @import("core/root.zig");
const reactive = @import("reactive/root.zig");
const ui = @import("ui/root.zig");
const scene = @import("scene/root.zig");
const gpu = @import("gpu/root.zig");
const renderer_mod = @import("renderer/root.zig");
const app_mod = @import("app.zig");

const dummy_sig: renderer_mod.gpu_renderer.TargetSignature = .{
    .color_format = .rgba8,
    .depth_format = .depth,
    .sample_count = 1,
};

fn renderFrame(rt: anytype, w: u32, h: u32, t_ns: i64) !renderer_mod.gpu_renderer.PreparedFrame {
    const prep = try rt.prepareFrame(
        core.time.Instant.fromNs(t_ns),
        0.0,
        1.0,
        dummy_sig,
        w,
        h,
        scene.color_space.LinearPremul.black_opaque,
    );
    rt.promoteCandidate();
    return prep;
}

test "API breadth: layout props, spacer, absolute inset, aspect_ratio, and wrapped typography" {
    const LayoutApp = struct {
        pub const Action = enum { none };
        graph: *reactive.Graph,
        narrow: reactive.Cell(bool),

        pub fn init(graph: *reactive.Graph) !@This() {
            return .{
                .graph = graph,
                .narrow = try reactive.Cell(bool).create(graph, false),
            };
        }

        pub fn view(self: *@This(), v: *ui.View(Action)) !void {
            const is_narrow = try v.read(self.narrow);
            var root = try v.column(.root_col, .{ .width = .fill, .height = .fill, .padding = core.geometry.Insets.all(10), .gap = 10 });

            // Row with spacer pushing right child to the far edge.
            var top = try root.row(.top_row, .{ .width = .fill, .height = .{ .px = 40 } });
            _ = try top.panel(.left_box, .{ .width = .{ .px = 80 }, .height = .{ .px = 40 } });
            try top.spacer(.flex_sp, .fill);
            _ = try top.panel(.right_box, .{ .width = .{ .px = 60 }, .height = .{ .px = 40 } });

            // Flex-grow 1 vs 2 split + margin + aspect_ratio + absolute badge.
            var mid = try root.row(.mid_row, .{ .width = .fill, .height = .{ .px = 100 } });
            _ = try mid.panel(.grow_a, .{ .flex_grow = 1.0, .height = .{ .px = 50 }, .margin = core.geometry.Insets.symmetric(4, 0) });
            _ = try mid.panel(.grow_b, .{ .flex_grow = 2.0, .height = .{ .px = 50 } });
            _ = try mid.panel(.sq_box, .{ .width = .{ .px = 40 }, .aspect_ratio = 2.0, .align_self = .start });
            _ = try mid.panel(.abs_badge, .{
                .position = .absolute,
                .inset = .{ .top = 6, .right = 8 },
                .width = .{ .px = 30 },
                .height = .{ .px = 20 },
            });

            // Wrapping text inside constrained box.
            var wrap_box = try root.panel(.wrap_box, .{
                .width = .{ .px = if (is_narrow) 120.0 else 440.0 },
            });
            try wrap_box.label(.wrap_lbl, "The quick brown fox jumps over the lazy dog across several words so narrow layout must wrap cleanly.", .{
                .wrap = .word,
                .font_size = 16.0,
            });
        }

        pub fn onAction(_: *@This(), _: Action) !void {}
    };

    var dev = try gpu.Device.init(std.testing.allocator, .{ .backend = .dummy });
    defer dev.deinit();
    const rt = try app_mod.UiRuntime(LayoutApp).create(std.testing.allocator, std.testing.io, &dev, 1, core.geometry.Size.init(500, 400));
    defer rt.destroy();

    _ = try renderFrame(rt, 500, 400, 0);

    // Spacer pushes right_box flush to right inner edge (500 - 10 - 10 = 480 -> x = 420).
    const rb = (try rt.resolveMountByKey(.right_box)).?;
    try std.testing.expectApproxEqAbs(@as(f32, 420.0), rt.host.tree.resolveConst(rb).?.rect.origin.x, 1.0);

    // grow_b gets ~2x the width of grow_a.
    const ga = (try rt.resolveMountByKey(.grow_a)).?;
    const gb = (try rt.resolveMountByKey(.grow_b)).?;
    try std.testing.expect(rt.host.tree.resolveConst(gb).?.rect.size.width > rt.host.tree.resolveConst(ga).?.rect.size.width * 1.8);

    // aspect_ratio = 2.0 with width 40 -> height 20.
    const sq = (try rt.resolveMountByKey(.sq_box)).?;
    try std.testing.expectApproxEqAbs(@as(f32, 20.0), rt.host.tree.resolveConst(sq).?.rect.size.height, 1.0);

    // Absolute inset top=6, right=8 inside 480px wide mid_row -> x = 480 - 8 - 30 = 442, y = 6.
    const ab = (try rt.resolveMountByKey(.abs_badge)).?;
    try std.testing.expectApproxEqAbs(@as(f32, 442.0), rt.host.tree.resolveConst(ab).?.rect.origin.x, 1.0);
    try std.testing.expectApproxEqAbs(@as(f32, 6.0), rt.host.tree.resolveConst(ab).?.rect.origin.y, 1.0);

    // Wrapping label grows taller when parent shrinks to 120px and does NOT re-shape on steady frame!
    const wl = (try rt.resolveMountByKey(.wrap_lbl)).?;
    const wide_h = rt.host.tree.resolveConst(wl).?.rect.size.height;
    const shapes_after_f1 = rt.labels.text_reshapes;
    _ = try renderFrame(rt, 500, 400, 16_000_000);
    try std.testing.expectEqual(shapes_after_f1, rt.labels.text_reshapes);

    _ = try reactive.batch.setAndFlush(&rt.graph, rt.app.narrow, true);
    _ = try renderFrame(rt, 500, 400, 32_000_000);
    const wl2 = (try rt.resolveMountByKey(.wrap_lbl)).?;
    const narrow_h = rt.host.tree.resolveConst(wl2).?.rect.size.height;
    try std.testing.expect(narrow_h > wide_h * 1.5);
}

test "API breadth: controls kit (checkbox, switch, radio, slider, progress, tabs), right-click, hover, shortcuts, cursor" {
    const KitApp = struct {
        pub const Action = union(enum) {
            toggle_cb,
            toggle_sw,
            pick_radio: u8,
            slide,
            pick_tab: u8,
            card_left,
            card_right,
            card_enter,
            card_leave,
        };
        graph: *reactive.Graph,
        checked: reactive.Cell(bool),
        switched: reactive.Cell(bool),
        radio_sel: reactive.Cell(u8),
        slider_val: reactive.Cell(f32),
        tab_sel: reactive.Cell(u8),
        left_count: u32 = 0,
        right_count: u32 = 0,
        enter_count: u32 = 0,
        leave_count: u32 = 0,
        shortcut_hits: u32 = 0,

        pub fn init(graph: *reactive.Graph) !@This() {
            return .{
                .graph = graph,
                .checked = try reactive.Cell(bool).create(graph, false),
                .switched = try reactive.Cell(bool).create(graph, false),
                .radio_sel = try reactive.Cell(u8).create(graph, 0),
                .slider_val = try reactive.Cell(f32).create(graph, 20.0),
                .tab_sel = try reactive.Cell(u8).create(graph, 0),
            };
        }

        pub fn view(self: *@This(), v: *ui.View(Action)) !void {
            const rad = try v.read(self.radio_sel);
            const tsel = try v.read(self.tab_sel);
            var col = try v.column(.kit_root, .{ .padding = core.geometry.Insets.all(10), .gap = 8 });
            try col.checkbox(.cb, .{ .label = "Check me", .checked_from = self.checked.readOnly(), .indeterminate = true, .activate = .toggle_cb });
            try col.toggleSwitch(.sw, .{ .label = "Switch me", .checked_from = self.switched.readOnly(), .activate = .toggle_sw });
            var rrow = try col.row(.radios, .{ .gap = 10 });
            try rrow.radio(.r0, .{ .label = "A", .selected = rad == 0, .activate = .{ .pick_radio = 0 } });
            try rrow.radio(.r1, .{ .label = "B", .selected = rad == 1, .activate = .{ .pick_radio = 1 } });
            try col.slider(.sl, .{
                .accessible_name = "Gain",
                .value_from = self.slider_val.readOnly(),
                .min = 0.0,
                .max = 100.0,
                .step = 10.0,
                .width = .{ .px = 200 },
                .height = .{ .px = 28 },
                .change = .slide,
            });
            try col.progress(.pr, .{ .accessible_name = "Load", .value = .{ .fixed = 0.75 }, .width = .{ .px = 200 }, .height = .{ .px = 8 } });
            var tb = try col.tabs(.tbar, .{ .gap = 6 });
            try tb.tab(.t0, .{ .label = "One", .selected = tsel == 0, .activate = .{ .pick_tab = 0 } });
            try tb.tab(.t1, .{ .label = "Two", .selected = tsel == 1, .activate = .{ .pick_tab = 1 } });
            try tb.tab(.t2, .{ .label = "Three", .selected = tsel == 2, .activate = .{ .pick_tab = 2 } });
            try col.divider(.sep, .{});
            try col.badge(.bdg, "OK", .{ .variant = .success });
            _ = try col.interactive(.card, .{ .width = .{ .px = 160 }, .height = .{ .px = 40 }, .cursor = .crosshair }, .{
                .activate = .card_left,
                .secondary_activate = .card_right,
                .hover_enter = .card_enter,
                .hover_leave = .card_leave,
            });
            try col.button(.dis_btn, .{ .label = "Locked", .enabled = false, .width = .{ .px = 100 }, .height = .{ .px = 32 } });
            try col.textField(.tf, .{ .placeholder = "Type...", .width = .{ .px = 160 }, .height = .{ .px = 32 } });
        }

        pub fn onKeyEvent(self: *@This(), ev: ui.input_router.KeyEvent) !bool {
            if (ev.ctrl and ev.code == .key_k) {
                self.shortcut_hits += 1;
                return true;
            }
            return false;
        }

        pub fn onValueChange(self: *@This(), action: Action, val: f32) !void {
            if (action == .slide) {
                _ = try reactive.batch.setAndFlush(self.graph, self.slider_val, val);
            }
        }

        pub fn onAction(self: *@This(), action: Action) !void {
            switch (action) {
                .toggle_cb => _ = try reactive.batch.setAndFlush(self.graph, self.checked, !(try self.checked.peek(self.graph))),
                .toggle_sw => _ = try reactive.batch.setAndFlush(self.graph, self.switched, !(try self.switched.peek(self.graph))),
                .pick_radio => |r| _ = try reactive.batch.setAndFlush(self.graph, self.radio_sel, r),
                .pick_tab => |t| _ = try reactive.batch.setAndFlush(self.graph, self.tab_sel, t),
                .card_left => self.left_count += 1,
                .card_right => self.right_count += 1,
                .card_enter => self.enter_count += 1,
                .card_leave => self.leave_count += 1,
                .slide => {},
            }
        }
    };

    var dev = try gpu.Device.init(std.testing.allocator, .{ .backend = .dummy });
    defer dev.deinit();
    const rt = try app_mod.UiRuntime(KitApp).create(std.testing.allocator, std.testing.io, &dev, 1, core.geometry.Size.init(500, 600));
    defer rt.destroy();
    _ = try renderFrame(rt, 500, 600, 0);

    // Verify a11y semantics for checkbox indeterminate, slider numeric_f32, progressbar numeric_f32.
    var saw_indet = false;
    var saw_slider_val = false;
    var saw_prog_val = false;
    for (rt.host.a11y.currentNodes()) |sn| {
        if (sn.role == .checkbox and sn.flags.indeterminate) saw_indet = true;
        if (sn.role == .slider and sn.numeric_f32 != null and @abs(sn.numeric_f32.? - 20.0) < 0.01 and sn.numeric_max == 100.0) saw_slider_val = true;
        if (sn.role == .progressbar and sn.numeric_f32 != null and @abs(sn.numeric_f32.? - 0.75) < 0.01) saw_prog_val = true;
    }
    try std.testing.expect(saw_indet);
    try std.testing.expect(saw_slider_val);
    try std.testing.expect(saw_prog_val);

    // Click slider midpoint -> updates to 50.0, then keyboard ArrowRight -> 60.0, End -> 100.0!
    const sl = (try rt.resolveMountByKey(.sl)).?;
    const sl_wr = rt.host.layout.worldRectOf(&rt.host.tree, sl).?;
    const mid_pt = core.geometry.Point.init(sl_wr.origin.x + sl_wr.size.width * 0.5, sl_wr.origin.y + sl_wr.size.height * 0.5);
    try rt.handlePointer(.{ .kind = .move, .position = mid_pt });
    try std.testing.expectEqual(ui.props.CursorShape.pointer, rt.cursorShape());
    try rt.handlePointer(.{ .kind = .down, .position = mid_pt, .button = 0 });
    try std.testing.expectEqual(ui.props.CursorShape.grabbing, rt.cursorShape());
    try std.testing.expectApproxEqAbs(@as(f32, 50.0), try rt.app.slider_val.peek(&rt.graph), 0.01);
    try rt.handlePointer(.{ .kind = .up, .position = mid_pt, .button = 0 });
    try rt.handleKey(.{ .code = .arrow_right, .down = true });
    try std.testing.expectApproxEqAbs(@as(f32, 60.0), try rt.app.slider_val.peek(&rt.graph), 0.01);
    try rt.handleKey(.{ .code = .end, .down = true });
    try std.testing.expectApproxEqAbs(@as(f32, 100.0), try rt.app.slider_val.peek(&rt.graph), 0.01);

    // Tabs roving keyboard focus: focus t0, ArrowRight -> t1, Space -> activates tab 1, End -> t2.
    const t0 = (try rt.resolveMountByKey(.t0)).?;
    const t1 = (try rt.resolveMountByKey(.t1)).?;
    const t2 = (try rt.resolveMountByKey(.t2)).?;
    _ = rt.host.focus.setFocus(&rt.host.tree, t0);
    try rt.handleKey(.{ .code = .arrow_right, .down = true });
    try std.testing.expect(rt.host.focus.current().eql(t1));
    try rt.handleKey(.{ .code = .space, .down = true });
    try std.testing.expectEqual(@as(u8, 1), try rt.app.tab_sel.peek(&rt.graph));
    try rt.handleKey(.{ .code = .end, .down = true });
    try std.testing.expect(rt.host.focus.current().eql(t2));

    // Interactive card: hover enter/leave, cursor override (.crosshair), left & right click!
    const card = (try rt.resolveMountByKey(.card)).?;
    const card_wr = rt.host.layout.worldRectOf(&rt.host.tree, card).?;
    const card_pt = core.geometry.Point.init(card_wr.origin.x + 20, card_wr.origin.y + 20);
    try rt.handlePointer(.{ .kind = .move, .position = card_pt });
    try std.testing.expectEqual(@as(u32, 1), rt.app.enter_count);
    try std.testing.expectEqual(ui.props.CursorShape.crosshair, rt.cursorShape());
    try rt.handlePointer(.{ .kind = .down, .position = card_pt, .button = 1 });
    try rt.handlePointer(.{ .kind = .up, .position = card_pt, .button = 1 });
    try std.testing.expectEqual(@as(u32, 1), rt.app.right_count);
    try std.testing.expectEqual(@as(u32, 0), rt.app.left_count);
    try rt.handlePointer(.{ .kind = .down, .position = card_pt, .button = 0 });
    try rt.handlePointer(.{ .kind = .up, .position = card_pt, .button = 0 });
    try std.testing.expectEqual(@as(u32, 1), rt.app.left_count);
    rt.handlePointerLeave();
    try std.testing.expectEqual(@as(u32, 1), rt.app.leave_count);

    // Cursor shapes on disabled button (.not_allowed) and text field (.text).
    const dis = (try rt.resolveMountByKey(.dis_btn)).?;
    const dis_wr = rt.host.layout.worldRectOf(&rt.host.tree, dis).?;
    try rt.handlePointer(.{ .kind = .move, .position = core.geometry.Point.init(dis_wr.origin.x + 10, dis_wr.origin.y + 10) });
    try std.testing.expectEqual(ui.props.CursorShape.not_allowed, rt.cursorShape());

    const tf = (try rt.resolveMountByKey(.tf)).?;
    const tf_wr = rt.host.layout.worldRectOf(&rt.host.tree, tf).?;
    try rt.handlePointer(.{ .kind = .move, .position = core.geometry.Point.init(tf_wr.origin.x + 10, tf_wr.origin.y + 10) });
    try std.testing.expectEqual(ui.props.CursorShape.text, rt.cursorShape());

    // Global shortcut Ctrl+K fires even without focusing any control.
    try rt.handleKey(.{ .code = .key_k, .ctrl = true, .down = true });
    try std.testing.expectEqual(@as(u32, 1), rt.app.shortcut_hits);
}

test "API breadth: themes, multi-gradient stops, glass, content_blur, z_index, image texture, canvas, 2D scroll, variable Fenwick virtual list + OOM" {
    const VisualsApp = struct {
        pub const Action = enum { pick };
        graph: *reactive.Graph,
        use_light: reactive.Cell(bool),
        reveal_idx: reactive.Cell(u64),
        reveal_seq: reactive.Cell(u64),
        heights: [200]f32,
        canvas_calls: u32 = 0,

        pub fn init(graph: *reactive.Graph) !@This() {
            var h: [200]f32 = undefined;
            for (&h, 0..) |*slot, i| {
                slot.* = switch (i % 3) {
                    0 => 30.0,
                    1 => 45.0,
                    else => 60.0,
                };
            }
            return .{
                .graph = graph,
                .use_light = try reactive.Cell(bool).create(graph, false),
                .reveal_idx = try reactive.Cell(u64).create(graph, 0),
                .reveal_seq = try reactive.Cell(u64).create(graph, 0),
                .heights = h,
            };
        }

        fn paintBox(raw: ?*anyopaque, paint: *ui.custom_paint.PaintList) anyerror!void {
            const self: *@This() = @ptrCast(@alignCast(raw.?));
            self.canvas_calls += 1;
            try paint.pushClip(core.geometry.Rect.init(0, 0, 80, 40));
            try paint.fillRect(core.geometry.Rect.init(4, 4, 30, 20), core.color.Rgba.fromHex(0x22c55eff), 4);
            try paint.strokeRect(core.geometry.Rect.init(2, 2, 76, 36), core.color.Rgba.white, 1.5);
            try paint.line(core.geometry.Point.init(4, 30), core.geometry.Point.init(74, 8), core.color.Rgba.fromHex(0x38bdf8ff), 2.0);
            try paint.popClip();
        }

        fn buildVarRow(_: *@This(), v: *ui.View(Action), idx: usize) anyerror!void {
            const h: f32 = switch (idx % 3) {
                0 => 30.0,
                1 => 45.0,
                else => 60.0,
            };
            try v.button(ui.ids.Key.item(@intCast(idx + 1)), .{
                .label = "Row",
                .width = .fill,
                .height = .{ .px = h },
                .activate = .pick,
            });
        }

        pub fn view(self: *@This(), v: *ui.View(Action)) !void {
            const light = try v.read(self.use_light);
            var th = try v.theme(.th, if (light) app_mod.light_theme else app_mod.dark_theme);
            var col = try th.column(.col, .{ .width = .fill, .height = .fill, .gap = 8 });

            // Two gradients in the same frame verify stop slices do not dangle across growth.
            _ = try col.gradient(.g1, .{
                .kind = .linear,
                .start_color = core.color.Rgba.fromHex(0xff0000ff),
                .end_color = core.color.Rgba.fromHex(0x0000ffff),
                .container = .{ .width = .{ .px = 100 }, .height = .{ .px = 40 }, .corner_radii = .{ .tl = 12, .br = 12 } },
            });
            _ = try col.gradient(.g2, .{
                .kind = .radial,
                .start_color = core.color.Rgba.fromHex(0x00ff00ff),
                .end_color = core.color.Rgba.fromHex(0xffff00ff),
                .axis = .{ 0.5, 0.5, 0.5, 0.0 },
                .container = .{ .width = .{ .px = 100 }, .height = .{ .px = 40 } },
            });
            // Frosted glass + content blur + transform + z_index child order.
            var zrow = try col.row(.zrow, .{ .width = .{ .px = 200 }, .height = .{ .px = 40 } });
            _ = try zrow.panel(.z_front, .{
                .width = .{ .px = 40 },
                .height = .{ .px = 40 },
                .z_index = 10,
                .background = .{ .fixed = core.color.Rgba.fromHex(0xff0000ff) },
                .backdrop_blur = 6.0,
                .glass_tint = core.color.Rgba.rgbHex(0xffffff, 0.2),
            });
            _ = try zrow.panel(.z_back, .{
                .width = .{ .px = 40 },
                .height = .{ .px = 40 },
                .z_index = 1,
                .background = .{ .fixed = core.color.Rgba.fromHex(0x00ff00ff) },
                .content_blur = 2.0,
                .scale = .{ .fixed = 1.1 },
                .rotation = .{ .fixed = 0.2 },
            });

            try col.image(.img, .{ .texture_id = 42, .width = .{ .px = 32 }, .height = .{ .px = 32 }, .corner_radius = 6 });
            try col.canvasWith(.cv, .{ .width = .{ .px = 80 }, .height = .{ .px = 40 }, .ctx = self, .paint_fn = paintBox });
            try col.button(.themed_btn, .{ .label = "Themed", .variant = .quiet, .width = .{ .px = 100 }, .height = .{ .px = 32 } });

            // Horizontal scroll container with wide content.
            var hs = try col.scrollWith(.hscroll, .{ .width = .{ .px = 150 }, .height = .{ .px = 40 }, .gap = 8 }, .horizontal);
            for (0..6) |i| {
                _ = try hs.panel(ui.ids.Key.item(@intCast(i + 1)), .{ .width = .{ .px = 60 }, .height = .{ .px = 30 } });
            }

            // Variable-height Fenwick virtual list (200 rows).
            try col.virtualListVariable(
                .vlist,
                .{ .width = .{ .px = 200 }, .height = .{ .px = 150 } },
                &self.heights,
                .{ .overscan = 2, .active_index_from = self.reveal_idx.readOnly(), .reveal_seq_from = self.reveal_seq.readOnly() },
                @This(),
                self,
                buildVarRow,
            );
        }

        pub fn onAction(_: *@This(), _: Action) !void {}
    };

    var dev = try gpu.Device.init(std.testing.allocator, .{ .backend = .dummy });
    defer dev.deinit();
    const rt = try app_mod.UiRuntime(VisualsApp).create(std.testing.allocator, std.testing.io, &dev, 1, core.geometry.Size.init(500, 600));
    defer rt.destroy();

    // Register 2x2 RGBA8 user texture for id=42.
    const rgba = [_]u8{ 255, 0, 0, 255, 0, 255, 0, 255, 0, 0, 255, 255, 255, 255, 255, 255 };
    try rt.createRgbaTexture(42, 2, 2, &rgba);

    const prep_dark = try renderFrame(rt, 500, 600, 0);
    try std.testing.expectEqual(@as(u64, 0), prep_dark.ops_unsupported);
    try std.testing.expectEqual(@as(u32, 1), rt.app.canvas_calls);

    // Check z_index ordering: z_back (z=1) must be emitted BEFORE z_front (z=10)!
    const zb = (try rt.resolveMountByKey(.z_back)).?;
    const zf = (try rt.resolveMountByKey(.z_front)).?;
    var zb_idx: ?usize = null;
    var zf_idx: ?usize = null;
    for (rt.displayed_snap.?.paint.ops.items, 0..) |op, i| {
        if (op.mount.eql(zb) and zb_idx == null) zb_idx = i;
        if (op.mount.eql(zf) and zf_idx == null) zf_idx = i;
    }
    try std.testing.expect(zb_idx != null and zf_idx != null and zb_idx.? < zf_idx.?);

    // Check dark quiet button background color vs light quiet button background color.
    const tbtn = (try rt.resolveMountByKey(.themed_btn)).?;
    var dark_btn_r: f32 = -1;
    for (rt.displayed_snap.?.paint.ops.items) |op| {
        if (op.mount.eql(tbtn) and op.kind == .rounded_rect) {
            dark_btn_r = op.color.r;
            break;
        }
    }
    _ = try reactive.batch.setAndFlush(&rt.graph, rt.app.use_light, true);
    _ = try renderFrame(rt, 500, 600, 16_000_000);
    var light_btn_r: f32 = -1;
    for (rt.displayed_snap.?.paint.ops.items) |op| {
        if (op.mount.eql(tbtn) and op.kind == .rounded_rect) {
            light_btn_r = op.color.r;
            break;
        }
    }
    try std.testing.expect(light_btn_r > dark_btn_r + 0.4);

    // Check horizontal scroll: wheel_dx scrolls X and updates scrollOffsetXOf.
    try std.testing.expect((try rt.maxScrollXOf(.hscroll)) > 200.0);
    const hs = (try rt.resolveMountByKey(.hscroll)).?;
    const hs_wr = rt.host.layout.worldRectOf(&rt.host.tree, hs).?;
    try rt.handlePointer(.{
        .kind = .wheel,
        .position = core.geometry.Point.init(hs_wr.origin.x + 10, hs_wr.origin.y + 10),
        .wheel_dx = 2.0,
    });
    try std.testing.expectApproxEqAbs(@as(f32, 80.0), try rt.scrollOffsetXOf(.hscroll), 0.1);

    // Check variable-height virtual list: only visible + overscan rows built (<< 200),
    // and reveal jumps cleanly to deep row 150 (cumulative offset = 50*(30+45+60) = 6750)!
    try std.testing.expect(rt.stats.virtual_row_builds < 30);
    _ = try reactive.batch.setAndFlush(&rt.graph, rt.app.reveal_idx, 150);
    _ = try reactive.batch.setAndFlush(&rt.graph, rt.app.reveal_seq, 1);
    _ = try renderFrame(rt, 500, 600, 32_000_000);
    const vy = try rt.scrollOffsetOf(.vlist);
    // Row 150 top = 6750, bottom = 6780, viewport 150 -> scroll_y should reveal [6750..6780] near 6630.
    try std.testing.expect(vy >= 6600.0 and vy <= 6760.0);

    rt.unregisterTexture(42);
}

test "API breadth: FailingAllocator OOM sweep on variable-height virtual list and canvas rebuild" {
    const OomVarApp = struct {
        pub const Action = enum { pick };
        heights: [40]f32 = @splat(36.0),

        pub fn init(_: *reactive.Graph) !@This() {
            return .{};
        }

        fn paintFn(_: ?*anyopaque, paint: *ui.custom_paint.PaintList) anyerror!void {
            try paint.fillRect(core.geometry.Rect.init(0, 0, 20, 20), core.color.Rgba.white, 0);
        }

        fn buildRow(_: *@This(), v: *ui.View(Action), idx: usize) anyerror!void {
            try v.button(ui.ids.Key.item(@intCast(idx + 1)), .{ .label = "Item", .height = .{ .px = 36 }, .activate = .pick });
        }

        pub fn view(self: *@This(), v: *ui.View(Action)) !void {
            var c = try v.column(.c, .{ .width = .fill, .height = .fill });
            try c.canvasWith(.cv, .{ .width = .{ .px = 40 }, .height = .{ .px = 40 }, .ctx = self, .paint_fn = paintFn });
            try c.virtualListVariable(.vl, .{ .width = .{ .px = 200 }, .height = .{ .px = 120 } }, &self.heights, .{}, @This(), self, buildRow);
        }

        pub fn onAction(_: *@This(), _: Action) !void {}
    };

    var dev = try gpu.Device.init(std.testing.allocator, .{ .backend = .dummy });
    defer dev.deinit();
    var fail_state = std.testing.FailingAllocator.init(std.testing.allocator, .{ .fail_index = std.math.maxInt(usize) });
    const rt = try app_mod.UiRuntime(OomVarApp).create(fail_state.allocator(), std.testing.io, &dev, 1, core.geometry.Size.init(300, 300));
    defer rt.destroy();

    // Sweep fail_index across `rebuildAndCommit` to ensure FenwickHeights + canvas registration never leaks on OOM!
    for (0..40) |fi| {
        const base = fail_state.alloc_index;
        fail_state.fail_index = base + fi;
        const res = rt.rebuildAndCommit();
        fail_state.fail_index = std.math.maxInt(usize);
        if (res) |_| {
            break;
        } else |err| {
            try std.testing.expectEqual(error.OutOfMemory, err);
        }
    }
    try rt.rebuildAndCommit();
    _ = try renderFrame(rt, 300, 300, 0);
}
