//! Deterministic acceptance tests for displayed-geometry pointer routing
//! through `UiRuntime`: translated parent+child, inverse local coords,
//! overlapping painter order, clipping, pointer transparency, disabled controls,
//! pending vs displayed vs discarded candidates, extent mismatch guard,
//! mid-flight spring tracking, unmount/reuse between press and release,
//! capture loss, keyboard focus, and settled_poses cleanup on unmount.
const std = @import("std");
const core = @import("core/root.zig");
const reactive = @import("reactive/root.zig");
const ui = @import("ui/root.zig");
const motion = @import("motion/root.zig");
const scene = @import("scene/root.zig");
const gpu = @import("gpu/root.zig");
const renderer_mod = @import("renderer/root.zig");
const app_mod = @import("app.zig");

const dummy_sig: renderer_mod.gpu_renderer.TargetSignature = .{
    .color_format = .rgba8,
    .depth_format = .depth,
    .sample_count = 1,
};

fn presentDummy(rt: anytype, t_ns: i64, dt_s: f64) !void {
    _ = try rt.prepareFrame(
        core.time.Instant.fromNs(t_ns),
        dt_s,
        1.0,
        dummy_sig,
        480,
        360,
        scene.color_space.LinearPremul.black_opaque,
    );
    rt.promoteCandidate();
}

test "displayed-geometry routing: translated parent+child, mid-flight, pending vs displayed, extent mismatch, unmount cleanup" {
    const TestApp = struct {
        pub const Action = union(enum) { target_clicked, other_clicked };
        show_target: bool = true,
        replace_with_other: bool = false,
        clicks: usize = 0,
        other_clicks: usize = 0,

        pub fn init(_: *reactive.Graph) !@This() {
            return .{};
        }

        pub fn view(self: *@This(), v: *ui.View(Action)) !void {
            var root = try v.column(.root_col, .{ .width = .fill, .height = .fill, .padding = core.geometry.Insets.all(0) });
            var group = try root.panel(.parent_box, .{ .padding = core.geometry.Insets.all(20) });
            if (self.show_target) {
                try group.button(.target_btn, .{
                    .label = "Go",
                    .width = .{ .px = 100 },
                    .height = .{ .px = 40 },
                    .activate = .target_clicked,
                });
            } else if (self.replace_with_other) {
                try group.button(.other_btn, .{
                    .label = "Other",
                    .width = .{ .px = 100 },
                    .height = .{ .px = 40 },
                    .activate = .other_clicked,
                });
            }
        }

        pub fn onAction(self: *@This(), action: Action) !void {
            switch (action) {
                .target_clicked => self.clicks += 1,
                .other_clicked => self.other_clicks += 1,
            }
        }
    };

    var dev = try gpu.Device.init(std.testing.allocator, .{
        .backend = .dummy,
        .defaults = .{ .color_format = .rgba8, .depth_format = .depth },
    });
    defer dev.deinit();

    const rt = try app_mod.UiRuntime(TestApp).create(std.testing.allocator, std.testing.io, &dev, 1, core.geometry.Size.init(480, 360));
    defer rt.destroy();

    // Before first presented frame, clicks do nothing (never hit unpresented layout!).
    try rt.handlePointer(.{ .kind = .down, .position = core.geometry.Point.init(40, 35) });
    try rt.handlePointer(.{ .kind = .up, .position = core.geometry.Point.init(40, 35) });
    try std.testing.expectEqual(@as(usize, 0), rt.app.clicks);

    // Present frame 1: target_btn sits at (20,20)-(120,60).
    try presentDummy(rt, 0, 0.0);

    // Translate BOTH parent (+40 y) and child (+60 y) => displayed child at y=120..160!
    // Mid-flight first (not reduced motion) with deterministic dt_s!
    rt.setReduceMotion(false);
    try std.testing.expect(try rt.startSpringOn(.{
        .key = ui.ids.normalizeKey(.parent_box),
        .channel = .translate_y,
        .initial = 0,
        .target = 40,
    }));
    try std.testing.expect(try rt.startSpringOn(.{
        .key = ui.ids.normalizeKey(.target_btn),
        .channel = .translate_y,
        .initial = 0,
        .target = 60,
    }));

    // Step deterministic mid-flight candidate WITHOUT promoting -> old displayed (20,20)-(120,60) still wins!
    _ = try rt.prepareFrame(
        core.time.Instant.fromNs(16_000_000),
        0.04,
        1.0,
        dummy_sig,
        480,
        360,
        scene.color_space.LinearPremul.black_opaque,
    );
    try std.testing.expect(rt.candidate_snap != null);
    try std.testing.expect(!rt.candidateMatchesExtent(640, 480)); // mismatched extent rejected!
    // Click old displayed position BEFORE promotion -> STILL hits!
    try rt.handlePointer(.{ .kind = .down, .position = core.geometry.Point.init(50, 35) });
    try rt.handlePointer(.{ .kind = .up, .position = core.geometry.Point.init(50, 35) });
    try std.testing.expectEqual(@as(usize, 1), rt.app.clicks);

    // Discard candidate -> still keeps old displayed geometry!
    rt.discardCandidate();
    try std.testing.expectEqual(@as(u64, 1), rt.stats.candidates_discarded);
    try rt.handlePointer(.{ .kind = .down, .position = core.geometry.Point.init(50, 35) });
    try rt.handlePointer(.{ .kind = .up, .position = core.geometry.Point.init(50, 35) });
    try std.testing.expectEqual(@as(usize, 2), rt.app.clicks);

    // Prepare + promote mid-flight pose!
    try presentDummy(rt, 32_000_000, 0.05);
    const mid_parent_y = rt.motions.tracks.items[0].last_rendered;
    const mid_child_y = rt.motions.tracks.items[1].last_rendered;
    const mid_total_y: f32 = @floatCast(20.0 + mid_parent_y + mid_child_y);
    try std.testing.expect(mid_total_y > 35.0 and mid_total_y < 120.0);

    // Verify inverse local coordinates on mid-flight translated parent+child!
    const tgt_mount = (try rt.resolveMountByKey(.target_btn)).?;
    const inv_pt = scene.picking.screenToMountLocal(&rt.displayed_snap.?, tgt_mount, 45.0, mid_total_y + 12.0).?;
    try std.testing.expectApproxEqAbs(@as(f32, 25.0), inv_pt.x, 0.05);
    try std.testing.expectApproxEqAbs(@as(f32, 12.0), inv_pt.y, 0.05);

    // Clicking mid-flight displayed pose hits; clicking old vacated y=25 misses (once moved past y=60)!
    try rt.handlePointer(.{ .kind = .down, .position = core.geometry.Point.init(50, mid_total_y + 15.0) });
    try rt.handlePointer(.{ .kind = .up, .position = core.geometry.Point.init(50, mid_total_y + 15.0) });
    try std.testing.expectEqual(@as(usize, 3), rt.app.clicks);

    // Settle completely -> parent +40, child +60 => displayed y=120..160!
    for (0..60) |step| {
        _ = try rt.motions.tick(1.0 / 60.0);
        if (!rt.motions.needsFrame()) {
            try presentDummy(rt, @intCast(50_000_000 + step * 16_000_000), 0.0);
            break;
        }
    }
    try std.testing.expect(!rt.motions.needsFrame());
    // Vacated original y=35 misses!
    try rt.handlePointer(.{ .kind = .down, .position = core.geometry.Point.init(50, 35) });
    try rt.handlePointer(.{ .kind = .up, .position = core.geometry.Point.init(50, 35) });
    try std.testing.expectEqual(@as(usize, 3), rt.app.clicks);
    // Settled y=140 hits!
    try rt.handlePointer(.{ .kind = .down, .position = core.geometry.Point.init(50, 140) });
    try rt.handlePointer(.{ .kind = .up, .position = core.geometry.Point.init(50, 140) });
    try std.testing.expectEqual(@as(usize, 4), rt.app.clicks);

    // Capture loss on window unfocused cancels press.
    try rt.handlePointer(.{ .kind = .down, .position = core.geometry.Point.init(50, 140) });
    rt.handleWindowUnfocused();
    try rt.handlePointer(.{ .kind = .up, .position = core.geometry.Point.init(50, 140) });
    try std.testing.expectEqual(@as(usize, 4), rt.app.clicks);

    // Keyboard focus activation still works seamlessly!
    try rt.handleKey(.{ .code = .tab, .down = true });
    try rt.handleKey(.{ .code = .space, .down = true });
    try std.testing.expectEqual(@as(usize, 5), rt.app.clicks);

    // Press target_btn, then unmount and replace it with other_btn before release!
    try rt.handlePointer(.{ .kind = .down, .position = core.geometry.Point.init(50, 140) });
    rt.app.show_target = false;
    rt.app.replace_with_other = true;
    try rt.rebuildAndCommit();
    // Settled poses for the unmounted parent stay (parent alive), target_btn's settled pose pruned!
    try std.testing.expectEqual(@as(usize, 1), rt.motions.settled_poses.count());
    try std.testing.expect(rt.stats.motions_pruned >= 1);
    try presentDummy(rt, 900_000_000, 0.0);
    // Release over replacement button cannot activate replacement!
    try rt.handlePointer(.{ .kind = .up, .position = core.geometry.Point.init(50, 75) });
    try std.testing.expectEqual(@as(usize, 0), rt.app.other_clicks);
    try std.testing.expectEqual(@as(usize, 5), rt.app.clicks);
}

test "displayed-geometry routing: overlap order, clip bounds, pointer_transparent, and disabled blocking" {
    const TestApp = struct {
        pub const Action = union(enum) { under_btn, top_btn, clipped_btn };
        under_clicks: usize = 0,
        top_clicks: usize = 0,
        clipped_clicks: usize = 0,

        pub fn init(_: *reactive.Graph) !@This() {
            return .{};
        }

        pub fn view(_: *@This(), v: *ui.View(Action)) !void {
            var root = try v.column(.ov, .{ .width = .fill, .height = .fill });
            // Clipped region (height=40) containing a button pushed down by motion past y=40.
            var clipper = try root.panel(.clip_box, .{
                .width = .{ .px = 120 },
                .height = .{ .px = 40 },
                .clip = .bounds,
            });
            try clipper.button(.clipped_btn, .{
                .label = "Clip",
                .width = .{ .px = 100 },
                .height = .{ .px = 40 },
                .activate = .clipped_btn,
            });
            // Overlapping buttons at y=80..120 (shifted via initial motion onto same spot).
            var stack = try root.panel(.stack_box, .{});
            try stack.button(.under_btn, .{
                .label = "Under",
                .width = .{ .px = 120 },
                .height = .{ .px = 40 },
                .activate = .under_btn,
            });
            try stack.button(.top_btn, .{
                .label = "Top",
                .width = .{ .px = 120 },
                .height = .{ .px = 40 },
                .activate = .top_btn,
            });
            // Disabled blocker placed over left half via motion.
            try stack.button(.dis_btn, .{
                .label = "Dis",
                .width = .{ .px = 60 },
                .height = .{ .px = 40 },
                .enabled = false,
                .activate = .top_btn,
            });
            // Transparent glass layer above stack passes hits straight through!
            _ = try root.layer(.glass, .{
                .width = .{ .px = 480 },
                .height = .{ .px = 360 },
                .pointer_transparent = true,
            });
        }

        pub fn onAction(self: *@This(), action: Action) !void {
            switch (action) {
                .under_btn => self.under_clicks += 1,
                .top_btn => self.top_clicks += 1,
                .clipped_btn => self.clipped_clicks += 1,
            }
        }
    };

    var dev = try gpu.Device.init(std.testing.allocator, .{
        .backend = .dummy,
        .defaults = .{ .color_format = .rgba8, .depth_format = .depth },
    });
    defer dev.deinit();

    const rt = try app_mod.UiRuntime(TestApp).create(std.testing.allocator, std.testing.io, &dev, 1, core.geometry.Size.init(480, 360));
    defer rt.destroy();
    rt.setReduceMotion(true);

    // Move clipped_btn down by 20px so y=0..19 is empty, y=20..39 is visible, y=40..59 is clipped!
    _ = try rt.startSpringOn(.{ .key = ui.ids.normalizeKey(.clipped_btn), .channel = .translate_y, .initial = 0, .target = 20 });
    // Put stack_box (layout y=40) at y=100; overlap top_btn onto under_btn; put dis_btn on left half of top_btn!
    _ = try rt.startSpringOn(.{ .key = ui.ids.normalizeKey(.stack_box), .channel = .translate_y, .initial = 0, .target = 60 });
    _ = try rt.startSpringOn(.{ .key = ui.ids.normalizeKey(.top_btn), .channel = .translate_y, .initial = 0, .target = -40 });
    _ = try rt.startSpringOn(.{ .key = ui.ids.normalizeKey(.dis_btn), .channel = .translate_y, .initial = 0, .target = -80 });
    // Lift pointer-transparent glass layer (layout y=160) straight over stack_box (y=60..420)!
    _ = try rt.startSpringOn(.{ .key = ui.ids.normalizeKey(.glass), .channel = .translate_y, .initial = 0, .target = -100 });
    try presentDummy(rt, 0, 0.0);

    // Visible clipped portion (y=30) hits; clipped-out portion (y=50) misses!
    try rt.handlePointer(.{ .kind = .down, .position = core.geometry.Point.init(40, 30) });
    try rt.handlePointer(.{ .kind = .up, .position = core.geometry.Point.init(40, 30) });
    try std.testing.expectEqual(@as(usize, 1), rt.app.clipped_clicks);
    try rt.handlePointer(.{ .kind = .down, .position = core.geometry.Point.init(40, 50) });
    try rt.handlePointer(.{ .kind = .up, .position = core.geometry.Point.init(40, 50) });
    try std.testing.expectEqual(@as(usize, 1), rt.app.clipped_clicks);

    // Transparent glass passes hit to frontmost top_btn on right half (x=90, y=120)!
    try rt.handlePointer(.{ .kind = .down, .position = core.geometry.Point.init(90, 120) });
    try rt.handlePointer(.{ .kind = .up, .position = core.geometry.Point.init(90, 120) });
    try std.testing.expectEqual(@as(usize, 1), rt.app.top_clicks);
    try std.testing.expectEqual(@as(usize, 0), rt.app.under_clicks);

    // Disabled blocker on left half (x=30, y=120) blocks clicks without falling through to top_btn or under_btn!
    try rt.handlePointer(.{ .kind = .down, .position = core.geometry.Point.init(30, 120) });
    try rt.handlePointer(.{ .kind = .up, .position = core.geometry.Point.init(30, 120) });
    try std.testing.expectEqual(@as(usize, 1), rt.app.top_clicks);
    try std.testing.expectEqual(@as(usize, 0), rt.app.under_clicks);
}

test "scroll region and draggable handle: baseline cancel, lifecycle once, mouse leave, nested chain, keyboard" {
    const InteractTestApp = struct {
        pub const Action = union(enum) { pick: i64, handle, replaced_handle };
        graph: *reactive.Graph,
        picked: i64 = 0,
        clicks: usize = 0,
        replaced_drags: usize = 0,
        drag_x: reactive.Cell(f32),
        drag_y: reactive.Cell(f32),
        baseline_x: f32 = 0,
        owner_gid: u64 = 0,
        begins: usize = 0,
        commits: usize = 0,
        cancels: usize = 0,
        swap_handle: bool = false,

        pub fn init(graph: *reactive.Graph) !@This() {
            return .{
                .graph = graph,
                .drag_x = try reactive.Cell(f32).create(graph, 0),
                .drag_y = try reactive.Cell(f32).create(graph, 0),
            };
        }

        pub fn view(self: *@This(), v: *ui.View(Action)) !void {
            var col = try v.column(.root_col, .{ .width = .fill, .height = .fill, .gap = 48 });
            var list = try col.scroll(.list, .{
                .width = .{ .px = 200 },
                .height = .{ .px = 90 },
                .clip = .bounds,
            });
            for (1..7) |i| {
                var buf: [16]u8 = undefined;
                const lbl = try std.fmt.bufPrint(&buf, "Row {d}", .{i});
                try list.button(ui.ids.Key.item(@intCast(i)), .{
                    .label = lbl,
                    .width = .{ .px = 180 },
                    .height = .{ .px = 40 },
                    .activate = .{ .pick = @intCast(i) },
                });
            }
            if (!self.swap_handle) {
                try col.button(.handle, .{
                    .label = "Drag",
                    .draggable = true,
                    .offset_x = .{ .cell = self.drag_x.readOnly() },
                    .offset_y = .{ .cell = self.drag_y.readOnly() },
                    .width = .{ .px = 100 },
                    .height = .{ .px = 40 },
                    .activate = .handle,
                });
            } else {
                try col.button(.handle_new, .{
                    .label = "New",
                    .draggable = true,
                    .width = .{ .px = 100 },
                    .height = .{ .px = 40 },
                    .activate = .replaced_handle,
                });
            }
        }

        pub fn onAction(self: *@This(), action: Action) !void {
            switch (action) {
                .pick => |id| self.picked = id,
                .handle => self.clicks += 1,
                .replaced_handle => {},
            }
        }

        pub fn onDragEvent(self: *@This(), action: Action, ev: app_mod.DragEvent) !void {
            if (action == .replaced_handle) {
                self.replaced_drags += 1;
                return;
            }
            if (action != .handle) return;
            switch (ev.phase) {
                .begin => {
                    self.begins += 1;
                    self.owner_gid = ev.gesture_id;
                    self.baseline_x = try self.drag_x.peek(self.graph);
                },
                .update => {
                    if (self.owner_gid != ev.gesture_id) return;
                    _ = try reactive.batch.setAndFlush(self.graph, self.drag_x, self.baseline_x + ev.total_dx);
                },
                .commit => {
                    if (self.owner_gid != ev.gesture_id) return;
                    self.owner_gid = 0;
                    self.commits += 1;
                },
                .cancel => {
                    if (self.owner_gid != ev.gesture_id) return;
                    self.owner_gid = 0;
                    self.cancels += 1;
                    _ = try reactive.batch.setAndFlush(self.graph, self.drag_x, self.baseline_x);
                },
            }
        }
    };

    var dev = try gpu.Device.init(std.testing.allocator, .{
        .backend = .dummy,
        .defaults = .{ .color_format = .rgba8, .depth_format = .depth },
    });
    defer dev.deinit();

    const rt = try app_mod.UiRuntime(InteractTestApp).create(std.testing.allocator, std.testing.io, &dev, 1, core.geometry.Size.init(480, 360));
    defer rt.destroy();
    try presentDummy(rt, 0, 0.0);

    // 1. Clipped Row 4 misses.
    try rt.handlePointer(.{ .kind = .down, .position = core.geometry.Point.init(40, 20) });
    try rt.handlePointer(.{ .kind = .up, .position = core.geometry.Point.init(40, 20) });
    try std.testing.expectEqual(@as(i64, 1), rt.app.picked);
    try rt.handlePointer(.{ .kind = .down, .position = core.geometry.Point.init(40, 115) });
    try rt.handlePointer(.{ .kind = .up, .position = core.geometry.Point.init(40, 115) });
    try std.testing.expectEqual(@as(i64, 1), rt.app.picked);
    try std.testing.expectEqual(@as(usize, 0), rt.app.clicks);

    // 2. High-resolution fractional wheel deltas accumulate cleanly without truncation!
    try rt.handlePointer(.{ .kind = .wheel, .position = core.geometry.Point.init(40, 40), .wheel_dy = 0.25 });
    try std.testing.expectApproxEqAbs(@as(f32, 10.0), try rt.scrollOffsetOf(.list), 0.05);
    try rt.handlePointer(.{ .kind = .wheel, .position = core.geometry.Point.init(40, 40), .wheel_dy = 2.75 });
    try std.testing.expectApproxEqAbs(@as(f32, 120.0), try rt.scrollOffsetOf(.list), 0.05);
    try presentDummy(rt, 16_000_000, 0.0);
    // Intentional wheel scroll away does NOT get fought; Row 1 is now scrolled offscreen!
    try std.testing.expect(!rt.isMountVisibleInScrollAncestors((try rt.resolveMountByKey(ui.ids.Key.item(1))).?));
    // Pressing Space on scrolled-away Row 1 reveals it FIRST without firing a blind hidden pick!
    try rt.handleKey(.{ .code = .space, .down = true });
    try std.testing.expectEqual(@as(i64, 1), rt.app.picked);
    try std.testing.expectApproxEqAbs(@as(f32, 0.0), try rt.scrollOffsetOf(.list), 0.1);
    try presentDummy(rt, 20_000_000, 0.0);

    // Re-scroll to 120 and click Row 5 where it appears.
    try rt.handlePointer(.{ .kind = .wheel, .position = core.geometry.Point.init(40, 40), .wheel_dy = 3.0 });
    try presentDummy(rt, 24_000_000, 0.0);
    try rt.handlePointer(.{ .kind = .down, .position = core.geometry.Point.init(40, 60) });
    try rt.handlePointer(.{ .kind = .up, .position = core.geometry.Point.init(40, 60) });
    try std.testing.expectEqual(@as(i64, 5), rt.app.picked);

    // 3. Click below drag threshold activates once; no drag lifecycle emitted.
    try rt.handlePointer(.{ .kind = .down, .position = core.geometry.Point.init(50, 155) });
    try rt.handlePointer(.{ .kind = .move, .position = core.geometry.Point.init(53, 155) });
    try rt.handlePointer(.{ .kind = .up, .position = core.geometry.Point.init(53, 155) });
    try std.testing.expectEqual(@as(usize, 1), rt.app.clicks);
    try std.testing.expectEqual(@as(usize, 0), rt.app.begins);

    // 4. Drag 0 -> 40 commits once; NO click!
    try rt.handlePointer(.{ .kind = .down, .position = core.geometry.Point.init(50, 155) });
    try rt.handlePointer(.{ .kind = .move, .position = core.geometry.Point.init(90, 155) });
    try std.testing.expect(rt.hasActiveDrag());
    try std.testing.expectApproxEqAbs(@as(f32, 40.0), try rt.app.drag_x.peek(&rt.graph), 0.1);
    try rt.handlePointer(.{ .kind = .up, .position = core.geometry.Point.init(90, 155) });
    try std.testing.expectEqual(@as(usize, 1), rt.app.begins);
    try std.testing.expectEqual(@as(usize, 1), rt.app.commits);
    try std.testing.expectEqual(@as(usize, 1), rt.app.clicks);

    // 5. Keyboard ArrowRight preserves prior 40 -> 52!
    try presentDummy(rt, 32_000_000, 0.0);
    try rt.handleKey(.{ .code = .arrow_right, .down = true });
    try std.testing.expectApproxEqAbs(@as(f32, 52.0), try rt.app.drag_x.peek(&rt.graph), 0.1);
    try std.testing.expectEqual(@as(usize, 2), rt.app.commits);

    // 6. Drag 52 -> 92 then Escape cancels EXACTLY ONCE and restores 52 (NOT 0!)!
    try presentDummy(rt, 40_000_000, 0.0);
    try rt.handlePointer(.{ .kind = .down, .position = core.geometry.Point.init(100, 155) });
    try rt.handlePointer(.{ .kind = .move, .position = core.geometry.Point.init(140, 155) });
    try std.testing.expectApproxEqAbs(@as(f32, 92.0), try rt.app.drag_x.peek(&rt.graph), 0.1);
    try rt.handleKey(.{ .code = .escape, .down = true });
    try rt.handlePointer(.{ .kind = .up, .position = core.geometry.Point.init(140, 155) });
    try std.testing.expectEqual(@as(usize, 1), rt.app.cancels);
    try std.testing.expectEqual(@as(usize, 2), rt.app.commits);
    try std.testing.expectEqual(@as(usize, 1), rt.app.clicks);
    try std.testing.expectApproxEqAbs(@as(f32, 52.0), try rt.app.drag_x.peek(&rt.graph), 0.1);

    // 7. Pointer leave during drag MUST clear hover WITHOUT synthetic (-10000,-10000) delta,
    // and releasing with `in_window=false` MUST NOT activate a click at stale `pointer_pos`!
    try presentDummy(rt, 48_000_000, 0.0);
    try rt.handlePointer(.{ .kind = .down, .position = core.geometry.Point.init(100, 155) });
    try rt.handlePointer(.{ .kind = .move, .position = core.geometry.Point.init(120, 155) });
    rt.handlePointerLeave();
    try std.testing.expect(!rt.host.input.hovered.isValid());
    try std.testing.expectApproxEqAbs(@as(f32, 72.0), try rt.app.drag_x.peek(&rt.graph), 0.1);
    try rt.handlePointer(.{ .kind = .up, .position = core.geometry.Point.init(120, 155), .in_window = false });
    try std.testing.expect(!rt.host.input.captured.isValid());
    try std.testing.expectEqual(@as(usize, 1), rt.app.clicks);

    // Press without moving, leave window, release with `in_window=false` -> NO false click!
    try presentDummy(rt, 52_000_000, 0.0);
    try rt.handlePointer(.{ .kind = .down, .position = core.geometry.Point.init(110, 155) });
    rt.handlePointerLeave();
    try rt.handlePointer(.{ .kind = .up, .position = core.geometry.Point.init(110, 155), .in_window = false });
    try std.testing.expectEqual(@as(usize, 1), rt.app.clicks);

    // 8. Focus loss mid-drag restores baseline (72, NOT 0)!
    try rt.handlePointer(.{ .kind = .down, .position = core.geometry.Point.init(110, 155) });
    try rt.handlePointer(.{ .kind = .move, .position = core.geometry.Point.init(150, 155) });
    rt.handleWindowUnfocused();
    try std.testing.expectEqual(@as(usize, 2), rt.app.cancels);
    try std.testing.expectApproxEqAbs(@as(f32, 72.0), try rt.app.drag_x.peek(&rt.graph), 0.1);

    // 9. Unmount/replace owner mid-drag cancels old owner once and never mutates replacement!
    try rt.handlePointer(.{ .kind = .down, .position = core.geometry.Point.init(110, 155) });
    try rt.handlePointer(.{ .kind = .move, .position = core.geometry.Point.init(140, 155) });
    rt.app.swap_handle = true;
    try rt.rebuildAndCommit();
    try std.testing.expectEqual(@as(usize, 3), rt.app.cancels);
    try std.testing.expectApproxEqAbs(@as(f32, 72.0), try rt.app.drag_x.peek(&rt.graph), 0.1);
    try presentDummy(rt, 64_000_000, 0.0);
    try rt.handlePointer(.{ .kind = .move, .position = core.geometry.Point.init(200, 155) });
    try rt.handlePointer(.{ .kind = .up, .position = core.geometry.Point.init(200, 155) });
    try std.testing.expectEqual(@as(usize, 0), rt.app.replaced_drags);
    try std.testing.expectEqual(@as(u64, 2), rt.stats.builder_runs);
}

test "nested scroll focus reveal, residual chaining, resize reveal, motion mid-interaction, and >10k Home/End" {
    const NestedApp = struct {
        pub const Action = union(enum) { pick: i64, drag };
        graph: *reactive.Graph,
        picked: i64 = 0,
        inner_dx: reactive.Cell(f32),
        inner_base: f32 = 0,
        inner_gid: u64 = 0,

        pub fn init(graph: *reactive.Graph) !@This() {
            return .{ .graph = graph, .inner_dx = try reactive.Cell(f32).create(graph, 0) };
        }

        pub fn view(self: *@This(), v: *ui.View(Action)) !void {
            var outer = try v.scroll(.outer, .{ .width = .{ .px = 300 }, .height = .{ .px = 140 }, .clip = .bounds, .gap = 8 });
            try outer.button(.top_a, .{ .label = "A", .width = .{ .px = 240 }, .height = .{ .px = 40 }, .activate = .{ .pick = 1 } });
            try outer.button(.top_b, .{ .label = "B", .width = .{ .px = 240 }, .height = .{ .px = 40 }, .activate = .{ .pick = 2 } });
            try outer.button(.drag_in_scroll, .{
                .label = "InnerDrag",
                .draggable = true,
                .offset_x = .{ .cell = self.inner_dx.readOnly() },
                .width = .{ .px = 120 },
                .height = .{ .px = 40 },
                .activate = .drag,
            });
            var inner = try outer.scroll(.inner, .{ .width = .{ .px = 260 }, .height = .{ .px = 80 }, .clip = .bounds, .gap = 4 });
            for (1..5) |i| {
                var buf: [16]u8 = undefined;
                const lbl = try std.fmt.bufPrint(&buf, "Sub {d}", .{i});
                try inner.button(ui.ids.Key.item(@intCast(100 + i)), .{
                    .label = lbl,
                    .width = .{ .px = 220 },
                    .height = .{ .px = 36 },
                    .activate = .{ .pick = @intCast(100 + i) },
                });
            }
        }

        pub fn onAction(self: *@This(), action: Action) !void {
            if (action == .pick) self.picked = action.pick;
        }

        pub fn onDragEvent(self: *@This(), action: Action, ev: app_mod.DragEvent) !void {
            if (action != .drag) return;
            switch (ev.phase) {
                .begin => {
                    self.inner_gid = ev.gesture_id;
                    self.inner_base = try self.inner_dx.peek(self.graph);
                },
                .update => if (self.inner_gid == ev.gesture_id) {
                    _ = try reactive.batch.setAndFlush(self.graph, self.inner_dx, self.inner_base + ev.total_dx);
                },
                .commit => if (self.inner_gid == ev.gesture_id) {
                    self.inner_gid = 0;
                },
                .cancel => if (self.inner_gid == ev.gesture_id) {
                    self.inner_gid = 0;
                    _ = try reactive.batch.setAndFlush(self.graph, self.inner_dx, self.inner_base);
                },
            }
        }
    };

    var dev = try gpu.Device.init(std.testing.allocator, .{
        .backend = .dummy,
        .defaults = .{ .color_format = .rgba8, .depth_format = .depth },
    });
    defer dev.deinit();

    const rt = try app_mod.UiRuntime(NestedApp).create(std.testing.allocator, std.testing.io, &dev, 1, core.geometry.Size.init(360, 220));
    defer rt.destroy();
    try presentDummy(rt, 0, 0.0);

    // Tab forward through A, B, InnerDrag, Sub 1..Sub 4 -> BOTH inner and outer scrolls reveal Sub 4!
    for (0..7) |_| {
        try rt.handleKey(.{ .code = .tab, .down = true });
    }
    const sub4 = (try rt.resolveMountByKey(ui.ids.Key.item(104))).?;
    try std.testing.expect(rt.host.focus.current().eql(sub4));
    try std.testing.expect(rt.isMountVisibleInScrollAncestors(sub4));
    try std.testing.expect((try rt.scrollOffsetOf(.inner)) > 0);
    try std.testing.expect((try rt.scrollOffsetOf(.outer)) > 0);
    try rt.handleKey(.{ .code = .enter, .down = true });
    try std.testing.expectEqual(@as(i64, 104), rt.app.picked);

    // Shift+Tab back to A reveals top of outer scroll!
    for (0..6) |_| {
        try rt.handleKey(.{ .code = .tab, .shift = true, .down = true });
    }
    const top_a = (try rt.resolveMountByKey(.top_a)).?;
    try std.testing.expect(rt.host.focus.current().eql(top_a));
    try std.testing.expectApproxEqAbs(@as(f32, 0.0), try rt.scrollOffsetOf(.outer), 0.1);

    // Nested scroll residual chaining: scroll down over `inner` past its max -> residual chains to `outer`!
    try presentDummy(rt, 16_000_000, 0.0);
    try rt.handleKey(.{ .code = .tab, .down = true }); // B
    try rt.handleKey(.{ .code = .tab, .down = true }); // InnerDrag
    try rt.handleKey(.{ .code = .tab, .down = true }); // Sub 1 (reveals inner)
    try presentDummy(rt, 24_000_000, 0.0);
    const outer_before = try rt.scrollOffsetOf(.outer);
    const inner_max = try rt.maxScrollOf(.inner);
    try rt.handlePointer(.{ .kind = .wheel, .position = core.geometry.Point.init(50, 100), .wheel_dy = 5.0 }); // 200px!
    try std.testing.expectApproxEqAbs(inner_max, try rt.scrollOffsetOf(.inner), 0.1);
    try std.testing.expect((try rt.scrollOffsetOf(.outer)) > outer_before);

    // Resize smaller while focused control is visible -> re-reveals after layout!
    rt.setViewport(core.geometry.Size.init(360, 110));
    try presentDummy(rt, 32_000_000, 0.0);
    try std.testing.expect(rt.isMountVisibleInScrollAncestors(rt.host.focus.current()));

    // Geometry change during drag interaction: motion shifts dragged child while held -> drag stays alive!
    rt.setViewport(core.geometry.Size.init(360, 220));
    try presentDummy(rt, 40_000_000, 0.0);
    try rt.handleKey(.{ .code = .tab, .shift = true, .down = true }); // back to InnerDrag
    try presentDummy(rt, 48_000_000, 0.0);
    try rt.handlePointer(.{ .kind = .wheel, .position = core.geometry.Point.init(50, 50), .wheel_dy = -10.0 });
    try presentDummy(rt, 56_000_000, 0.0);
    const d_mid = (try rt.resolveMountByKey(.drag_in_scroll)).?;
    const span = rt.spanInScrollAncestor(d_mid, (try rt.resolveMountByKey(.outer)).?).?;
    const drag_y = span.top - span.scroll_y + 20.0;
    try rt.handlePointer(.{ .kind = .down, .position = core.geometry.Point.init(50, drag_y) });
    try rt.handlePointer(.{ .kind = .move, .position = core.geometry.Point.init(80, drag_y) });
    // Shift visible geometry with a motion track mid-drag!
    rt.setReduceMotion(true);
    _ = try rt.startSpringOn(.{ .key = ui.ids.normalizeKey(.drag_in_scroll), .channel = .translate_y, .initial = 0, .target = -20 });
    try presentDummy(rt, 64_000_000, 0.0);
    try rt.handlePointer(.{ .kind = .move, .position = core.geometry.Point.init(100, drag_y) });
    try rt.handlePointer(.{ .kind = .up, .position = core.geometry.Point.init(100, drag_y) });
    try std.testing.expectApproxEqAbs(@as(f32, 50.0), try rt.app.inner_dx.peek(&rt.graph), 0.1);
}

test "Home and End use real scroll extents for lists longer than 10000 logical units" {
    const LongListApp = struct {
        pub const Action = union(enum) { pick: i64 };
        picked: i64 = 0,
        pub fn init(_: *reactive.Graph) !@This() {
            return .{};
        }
        pub fn view(_: *@This(), v: *ui.View(Action)) !void {
            var s = try v.scroll(.long_list, .{ .width = .{ .px = 240 }, .height = .{ .px = 200 }, .clip = .bounds });
            for (0..300) |i| {
                try s.button(ui.ids.Key.item(@intCast(i + 1)), .{
                    .label = "Row",
                    .width = .{ .px = 200 },
                    .height = .{ .px = 44 },
                    .activate = .{ .pick = @intCast(i + 1) },
                });
            }
        }
        pub fn onAction(self: *@This(), a: Action) !void {
            self.picked = a.pick;
        }
    };

    var dev = try gpu.Device.init(std.testing.allocator, .{
        .backend = .dummy,
        .defaults = .{ .color_format = .rgba8, .depth_format = .depth },
    });
    defer dev.deinit();

    const rt = try app_mod.UiRuntime(LongListApp).create(std.testing.allocator, std.testing.io, &dev, 1, core.geometry.Size.init(300, 240));
    defer rt.destroy();
    try presentDummy(rt, 0, 0.0);

    const max_s = try rt.maxScrollOf(.long_list);
    try std.testing.expectApproxEqAbs(@as(f32, 300.0 * 44.0 - 200.0), max_s, 1.0);
    try std.testing.expect(max_s > 10_000.0);

    try rt.handleKey(.{ .code = .tab, .down = true });
    try rt.handleKey(.{ .code = .end, .down = true });
    try std.testing.expectApproxEqAbs(max_s, try rt.scrollOffsetOf(.long_list), 0.1);
    try rt.handleKey(.{ .code = .home, .down = true });
    try std.testing.expectApproxEqAbs(@as(f32, 0.0), try rt.scrollOffsetOf(.long_list), 0.1);
}
