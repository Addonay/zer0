//! Motion through the whole runtime, on the dummy GPU backend: values that
//! follow a curve, `Ui.animate`, exits drawn from remembered paint, layout
//! glides, timelines, shared elements, kinetic scrolling, drags, loops and
//! particles. Each test also checks that a window with nothing moving asks
//! for no more frames.
const std = @import("std");
const core = @import("../core/root.zig");
const reactive = @import("../reactive/root.zig");
const ui = @import("../ui/root.zig");
const scene = @import("../scene/root.zig");
const gpu = @import("gpu");
const renderer_mod = @import("../renderer/root.zig");
const app_mod = @import("../app.zig");

const dummy_sig: renderer_mod.gpu_renderer.TargetSignature = .{
    .color_format = .rgba8,
    .depth_format = .depth,
    .sample_count = 1,
};

fn Fixture(comptime App: type) type {
    return struct {
        dev: gpu.Device,
        rt: *app_mod.UiRuntime(App),
        t_ns: i64 = 0,

        const Self = @This();

        fn init(self: *Self) !void {
            self.dev = try gpu.Device.init(std.testing.allocator, .{ .backend = .dummy, .defaults = .{ .color_format = .rgba8, .depth_format = .depth } });
            errdefer self.dev.deinit();
            self.rt = try app_mod.UiRuntime(App).create(std.testing.allocator, std.testing.io, &self.dev, 1, core.geometry.Size.init(400, 300));
            self.t_ns = 0;
            try self.frame();
        }

        fn deinit(self: *Self) void {
            self.rt.destroy();
            self.dev.deinit();
        }

        fn frame(self: *Self) !void {
            _ = try self.rt.prepareFrame(.fromNs(self.t_ns), 0.016, 1.0, dummy_sig, 400, 300, .black_opaque);
            self.rt.promoteCandidate();
        }

        /// Present frames for `ms`, 16 ms apart.
        fn run(self: *Self, ms: i64) !void {
            var left = ms;
            while (left > 0) : (left -= 16) {
                self.t_ns += 16 * std.time.ns_per_ms;
                try self.frame();
            }
        }

        fn rebuild(self: *Self) !void {
            self.rt.needs_rebuild = true;
            self.t_ns += 16 * std.time.ns_per_ms;
            try self.frame();
        }

        fn mount(self: *Self, key: anytype) ui.ids.MountId {
            return (self.rt.resolveMountByKey(key) catch null).?;
        }

        fn layer(self: *Self, key: anytype) scene.snapshot.LayerState {
            const m = self.mount(key);
            for (self.rt.displayed_snap.?.layers.items) |l| if (l.mount.eql(m)) return l;
            unreachable;
        }

        /// Where a node is drawn, in window coordinates.
        fn world(self: *Self, key: anytype) core.geometry.Rect {
            const l = self.layer(key);
            const snap = &self.rt.displayed_snap.?;
            const w = (snap.transforms.ensureWorld(l.transform_id) catch unreachable).world;
            return w.mapRectBounds(.init(0, 0, l.width, l.height)).?;
        }

        /// Nothing moves, and no frame is asked for.
        fn idle(self: *Self) bool {
            return !self.rt.needs_paint and !self.rt.motion_host.isActive() and !self.rt.looks.moving;
        }

        fn handle(self: *Self) app_mod.Ui(App.Action) {
            return .{ .core = &self.rt.handle_core };
        }
    };
}

test "a changed opacity follows its spring, keeps its velocity when retargeted, then goes idle" {
    const App = struct {
        pub const Action = union(enum) { none };
        op: f32 = 1,
        x: f32 = 0,

        pub fn init(_: *reactive.Graph) !@This() {
            return .{};
        }

        pub fn onAction(_: *@This(), _: Action) !void {}

        pub fn view(self: *@This(), v: *ui.View(Action)) !void {
            _ = try v.panel(.card, .{
                .width = .{ .px = 100 },
                .height = .{ .px = 50 },
                .background = .val(core.color.Rgba.white),
                .opacity = .val(self.op),
                .translate_x = .val(self.x),
                .animate = .{ .curve = .{ .spring = .{ .response_ms = 300 } } },
            });
        }
    };
    var f: Fixture(App) = undefined;
    try f.init();
    defer f.deinit();
    try f.run(32);
    try std.testing.expectApproxEqAbs(@as(f32, 1), f.layer(.card).opacity, 1e-4);
    try std.testing.expect(f.idle());

    f.rt.app.op = 0;
    try f.rebuild();
    // The change frame still shows where it was.
    try std.testing.expectApproxEqAbs(@as(f32, 1), f.layer(.card).opacity, 1e-3);
    try f.run(80);
    const mid = f.layer(.card).opacity;
    try std.testing.expect(mid > 0.05 and mid < 0.95);
    try std.testing.expect(!f.idle());

    const tr = for (f.rt.motion_host.engine.tracks.items) |*t| {
        if (!t.finished and t.key.channel == .opacity) break t;
    } else unreachable;
    const v_before = tr.last_velocity;
    try std.testing.expect(v_before < 0);
    f.rt.app.op = 1;
    try f.rebuild();
    // Retargeted in place: same track, the velocity it had carries on.
    const tr2 = for (f.rt.motion_host.engine.tracks.items) |*t| {
        if (!t.finished and t.key.channel == .opacity) break t;
    } else unreachable;
    try std.testing.expect(tr2.last_velocity < 0);
    try f.run(1500);
    try std.testing.expectApproxEqAbs(@as(f32, 1), f.layer(.card).opacity, 1e-3);
    try std.testing.expect(f.idle());
    // Idle stays idle: frames without changes start nothing.
    try f.run(100);
    try std.testing.expect(f.idle());
    try std.testing.expectEqual(@as(usize, 0), f.rt.motion_host.engine.activeTrackCount());
}

test "reduced motion snaps travel and shortens fades" {
    const App = struct {
        pub const Action = union(enum) { none };
        op: f32 = 1,
        x: f32 = 0,

        pub fn init(_: *reactive.Graph) !@This() {
            return .{};
        }

        pub fn onAction(_: *@This(), _: Action) !void {}

        pub fn view(self: *@This(), v: *ui.View(Action)) !void {
            _ = try v.panel(.card, .{
                .width = .{ .px = 100 },
                .height = .{ .px = 50 },
                .background = .val(core.color.Rgba.white),
                .opacity = .val(self.op),
                .translate_x = .val(self.x),
                .animate = .{ .curve = .{ .spring = .{ .response_ms = 600 } } },
            });
        }
    };
    var f: Fixture(App) = undefined;
    try f.init();
    defer f.deinit();
    f.rt.setReduceMotion(true);
    try f.run(32);
    const x0 = f.world(.card).origin.x;
    f.rt.app.x = 80;
    f.rt.app.op = 0.2;
    try f.rebuild();
    try std.testing.expectApproxEqAbs(x0 + 80, f.world(.card).origin.x, 0.01);
    try std.testing.expect(f.layer(.card).opacity > 0.5);
    try f.run(160);
    try std.testing.expectApproxEqAbs(@as(f32, 0.2), f.layer(.card).opacity, 1e-3);
    try f.run(32);
    try std.testing.expect(f.idle());
}

test "Ui.animate moves a node from where it is, holds it, and release gives it back" {
    const App = struct {
        pub const Action = union(enum) { none };

        pub fn init(_: *reactive.Graph) !@This() {
            return .{};
        }

        pub fn onAction(_: *@This(), _: Action) !void {}

        pub fn view(_: *@This(), v: *ui.View(Action)) !void {
            _ = try v.panel(.card, .{ .width = .{ .px = 60 }, .height = .{ .px = 40 }, .background = .val(core.color.Rgba.white) });
        }
    };
    var f: Fixture(App) = undefined;
    try f.init();
    defer f.deinit();
    try f.run(16);
    const x0 = f.world(.card).origin.x;
    const h = f.handle();
    h.animate(.card, .translate_x, 120, .{ .tween = .{ .duration_ms = 200, .ease = .linear } });
    try f.run(16);
    try f.run(96);
    const mid = f.world(.card).origin.x - x0;
    try std.testing.expect(mid > 20 and mid < 100);
    try f.run(200);
    try std.testing.expectApproxEqAbs(x0 + 120, f.world(.card).origin.x, 0.01);
    try std.testing.expect(f.idle());
    // It stays where it was sent through a rebuild.
    try f.rebuild();
    try std.testing.expectApproxEqAbs(x0 + 120, f.world(.card).origin.x, 0.01);

    h.animateColor(.card, .background, core.color.Rgba.init(1, 0, 0, 1), .quick);
    h.release(.card, .translate_x, .quick);
    try f.run(400);
    try std.testing.expectApproxEqAbs(x0, f.world(.card).origin.x, 0.01);
    try std.testing.expect(f.idle());
    // The colour override drew red.
    var red = false;
    for (f.rt.displayed_snap.?.paint.ops.items) |op| red = red or (op.mount.eql(f.mount(.card)) and op.color.r > 0.9 and op.color.g < 0.05);
    try std.testing.expect(red);
}

fn opWorld(snap: *scene.snapshot.SceneSnapshot, op: scene.paint_record.PaintOp) core.geometry.Rect {
    const w = (snap.transforms.ensureWorld(op.transform) catch unreachable).world;
    return w.mapRectBounds(op.local_bounds).?;
}

test "a removed node keeps drawing its last paint while it leaves, takes no input, then is gone" {
    const App = struct {
        pub const Action = union(enum) { none };
        show: bool = true,

        pub fn init(_: *reactive.Graph) !@This() {
            return .{};
        }

        pub fn onAction(_: *@This(), _: Action) !void {}

        pub fn view(self: *@This(), v: *ui.View(Action)) !void {
            var col = try v.column(.col, .{ .width = .fill, .height = .fill });
            if (self.show) {
                var card = try col.panel(.card, .{
                    .width = .{ .px = 100 },
                    .height = .{ .px = 60 },
                    .background = .val(core.color.Rgba.white),
                    .exit = .{ .opacity = 0, .y = 20, .duration_ms = 160, .ease = .linear },
                });
                _ = try card.panel(.inner, .{ .width = .{ .px = 20 }, .height = .{ .px = 20 }, .background = .val(core.color.Rgba.init(0, 0, 1, 1)), .exit = .{} });
            }
        }
    };
    var f: Fixture(App) = undefined;
    try f.init();
    defer f.deinit();
    try f.run(32);
    const old = f.mount(.card);
    const at = f.world(.card);
    f.rt.app.show = false;
    try f.rebuild();
    try std.testing.expect(!f.rt.host.tree.isAlive(old));
    // One exit: the inner node leaves inside its parent's picture.
    try std.testing.expectEqual(@as(usize, 1), f.rt.motion_host.leaving.items.len);
    try f.run(80);
    const snap = &f.rt.displayed_snap.?;
    var drawn: ?core.geometry.Rect = null;
    var group_opacity: f32 = 1;
    var blue = false;
    for (snap.paint.ops.items) |op| {
        if (op.kind == .group_push) group_opacity = @min(group_opacity, op.group_opacity);
        if (op.mount.eql(old) and op.kind == .rect) drawn = opWorld(snap, op);
        blue = blue or (op.color.b > 0.9 and op.color.r < 0.1);
    }
    try std.testing.expect(blue);
    try std.testing.expect(group_opacity > 0.3 and group_opacity < 0.7);
    try std.testing.expect(drawn.?.origin.y > at.origin.y + 5 and drawn.?.origin.y < at.origin.y + 15);
    try std.testing.expect(scene.picking.hitTestSnapshotDetailed(snap, at.origin.x + 50, at.origin.y + 40) == null or
        !scene.picking.hitTestSnapshotDetailed(snap, at.origin.x + 50, at.origin.y + 40).?.mount.eql(old));
    try std.testing.expect(!f.idle());
    try f.run(120);
    try std.testing.expectEqual(@as(usize, 0), f.rt.motion_host.leaving.items.len);
    try f.run(16);
    try std.testing.expect(f.idle());
    try std.testing.expectEqual(@as(u64, 1), f.rt.motion_host.stats.exits_finished);
}

test "a closed popup leaves with an exit" {
    const App = struct {
        pub const Action = union(enum) { ok, cancel };
        asking: bool = true,

        pub fn init(_: *reactive.Graph) !@This() {
            return .{};
        }

        pub fn onAction(self: *@This(), _: Action) !void {
            self.asking = false;
        }

        pub fn view(self: *@This(), v: *ui.View(Action)) !void {
            try v.label(.under, "Under", .{});
            if (self.asking) try v.confirm(.ask, .{ .title = "Sure?", .confirm = .ok, .cancel = .cancel });
        }
    };
    var f: Fixture(App) = undefined;
    try f.init();
    defer f.deinit();
    try f.run(200);
    try std.testing.expect(f.idle());
    f.rt.app.asking = false;
    try f.rebuild();
    try std.testing.expectEqual(@as(usize, 1), f.rt.motion_host.leaving.items.len);
    try std.testing.expect(f.rt.motion_host.leaving.items[0].cap.portal);
    try f.run(150);
    try std.testing.expectEqual(@as(usize, 0), f.rt.motion_host.leaving.items.len);
    try f.run(16);
    try std.testing.expect(f.idle());
}

test "a node that moves within its parent glides there" {
    const App = struct {
        pub const Action = union(enum) { none };
        h: f32 = 40,

        pub fn init(_: *reactive.Graph) !@This() {
            return .{};
        }

        pub fn onAction(_: *@This(), _: Action) !void {}

        pub fn view(self: *@This(), v: *ui.View(Action)) !void {
            var col = try v.column(.col, .{ .width = .fill, .height = .fill });
            _ = try col.panel(.top, .{ .width = .{ .px = 80 }, .height = .{ .px = self.h }, .background = .val(core.color.Rgba.white) });
            _ = try col.panel(.below, .{ .width = .{ .px = 80 }, .height = .{ .px = 30 }, .background = .val(core.color.Rgba.white), .animate_layout = .{ .spring = .{ .response_ms = 300 } } });
        }
    };
    var f: Fixture(App) = undefined;
    try f.init();
    defer f.deinit();
    try f.run(32);
    const y0 = f.world(.below).origin.y;
    f.rt.app.h = 140;
    try f.rebuild();
    try std.testing.expectApproxEqAbs(y0, f.world(.below).origin.y, 0.5);
    try f.run(96);
    const mid = f.world(.below).origin.y;
    try std.testing.expect(mid > y0 + 10 and mid < y0 + 95);
    try f.run(1500);
    try std.testing.expectApproxEqAbs(y0 + 100, f.world(.below).origin.y, 0.1);
    try std.testing.expect(f.idle());
}

test "a timeline plays in sequence, reports completion, and is cancelled when its node goes" {
    const App = struct {
        pub const Action = union(enum) { finished, cancelled };
        show: bool = true,
        finished: usize = 0,
        cancelled: usize = 0,

        pub fn init(_: *reactive.Graph) !@This() {
            return .{};
        }

        pub fn onAction(self: *@This(), a: Action) !void {
            switch (a) {
                .finished => self.finished += 1,
                .cancelled => self.cancelled += 1,
            }
        }

        pub fn view(self: *@This(), v: *ui.View(Action)) !void {
            if (self.show) _ = try v.panel(.card, .{ .width = .{ .px = 60 }, .height = .{ .px = 40 }, .background = .val(core.color.Rgba.white) });
        }
    };
    var f: Fixture(App) = undefined;
    try f.init();
    defer f.deinit();
    try f.run(16);
    const y0 = f.world(.card).origin.y;
    const h = f.handle();
    _ = h.play(&.{
        .{ .target = .name("card"), .channel = .opacity, .from = 0, .to = 1, .curve = .{ .tween = .{ .duration_ms = 100, .ease = .linear } } },
        .{ .target = .name("card"), .channel = .translate_y, .to = 30, .after_previous = true, .curve = .{ .tween = .{ .duration_ms = 100 } } },
    }, .{ .done = .finished, .cancelled = .cancelled });
    try f.run(16);
    try std.testing.expect(f.layer(.card).opacity < 0.2);
    try std.testing.expectApproxEqAbs(y0, f.world(.card).origin.y, 0.01);
    try f.run(112);
    try std.testing.expectApproxEqAbs(@as(f32, 1), f.layer(.card).opacity, 1e-3);
    try f.run(200);
    try std.testing.expectApproxEqAbs(y0 + 30, f.world(.card).origin.y, 0.01);
    try std.testing.expectEqual(@as(usize, 1), f.rt.app.finished);
    try std.testing.expect(f.idle());

    // Keyframes, then the node goes away before the end.
    _ = h.play(&.{.{ .target = .name("card"), .channel = .scale, .keyframes = &.{ .{ .at_ms = 0, .value = 1 }, .{ .at_ms = 400, .value = 2 }, .{ .at_ms = 800, .value = 1 } } }}, .{ .done = .finished, .cancelled = .cancelled });
    try f.run(64);
    f.rt.app.show = false;
    try f.rebuild();
    try f.run(32);
    try std.testing.expectEqual(@as(usize, 1), f.rt.app.cancelled);
    try std.testing.expectEqual(@as(usize, 1), f.rt.app.finished);
    try std.testing.expectEqual(@as(usize, 0), f.rt.motion_host.timelines.items.len);
    try std.testing.expectEqual(@as(usize, 0), f.rt.motion_host.overrides.count());
    try f.run(16);
    try std.testing.expect(f.idle());
}

test "a node that takes another's transition key flies from where the other was" {
    const App = struct {
        pub const Action = union(enum) { none };
        detail: bool = false,

        pub fn init(_: *reactive.Graph) !@This() {
            return .{};
        }

        pub fn onAction(_: *@This(), _: Action) !void {}

        pub fn view(self: *@This(), v: *ui.View(Action)) !void {
            var col = try v.column(.col, .{ .width = .fill, .height = .fill });
            if (!self.detail) {
                _ = try col.panel(.thumb, .{ .width = .{ .px = 40 }, .height = .{ .px = 40 }, .background = .val(core.color.Rgba.white), .transition_key = "hero" });
            } else {
                _ = try col.panel(.hero, .{ .width = .{ .px = 200 }, .height = .{ .px = 120 }, .margin = .{ .top = 100, .left = 150 }, .background = .val(core.color.Rgba.white), .transition_key = "hero" });
            }
        }
    };
    var f: Fixture(App) = undefined;
    try f.init();
    defer f.deinit();
    try f.run(32);
    const from = f.world(.thumb);
    f.rt.app.detail = true;
    try f.rebuild();
    const start = f.world(.hero);
    try std.testing.expectApproxEqAbs(from.origin.x, start.origin.x, 0.5);
    try std.testing.expectApproxEqAbs(from.size.width, start.size.width, 0.5);
    try std.testing.expectEqual(@as(usize, 1), f.rt.motion_host.ghosts.items.len);
    try f.run(100);
    const mid = f.world(.hero);
    try std.testing.expect(mid.origin.x > from.origin.x + 5 and mid.origin.x < 145);
    // Lifted: the flying node draws after everything else but the old picture.
    const ops = f.rt.displayed_snap.?.paint.ops.items;
    var last_hero: usize = 0;
    for (ops, 0..) |op, i| if (op.mount.eql(f.mount(.hero))) {
        last_hero = i;
    };
    try std.testing.expect(last_hero > 0);
    try f.run(2000);
    const end = f.world(.hero);
    try std.testing.expectApproxEqAbs(@as(f32, 150), end.origin.x, 0.5);
    try std.testing.expectApproxEqAbs(@as(f32, 200), end.size.width, 0.5);
    try std.testing.expectEqual(@as(usize, 0), f.rt.motion_host.ghosts.items.len);
    try std.testing.expect(f.idle());
}

fn ListApp(comptime sm: ui.view.ScrollMotion) type {
    return struct {
        pub const Action = union(enum) { none };

        pub fn init(_: *reactive.Graph) !@This() {
            return .{};
        }

        pub fn onAction(_: *@This(), _: Action) !void {}

        pub fn view(_: *@This(), v: *ui.View(Action)) !void {
            var list = try v.scroll(.list, .{ .width = .{ .px = 200 }, .height = .{ .px = 200 }, .scroll_motion = sm });
            for (0..20) |i| _ = try list.panel(i, .{ .width = .fill, .height = .{ .px = 50 }, .flex_shrink = 0, .background = .val(core.color.Rgba.white) });
        }
    };
}

/// A touchpad swipe: `n` moves of `step` points, 10 ms apart, then a stop.
fn swipe(f: anytype, n: usize, step: f32) !void {
    for (0..n) |_| {
        f.t_ns += 10 * std.time.ns_per_ms;
        try f.rt.handlePointer(.{ .kind = .wheel, .position = .init(50, 50), .wheel_dy = step / 40, .wheel_source = .finger, .timestamp_ns = f.t_ns });
    }
    f.t_ns += 10 * std.time.ns_per_ms;
    try f.rt.handlePointer(.{ .kind = .wheel, .position = .init(50, 50), .wheel_source = .finger, .wheel_stop = true, .timestamp_ns = f.t_ns });
}

test "a touchpad fling keeps scrolling after the fingers lift, and stops at the end" {
    var f: Fixture(ListApp(.{})) = undefined;
    try f.init();
    defer f.deinit();
    try f.run(16);
    const list = f.mount(.list);
    try swipe(&f, 5, 20);
    const at_lift = f.rt.scroll.getOffset(list);
    try std.testing.expectApproxEqAbs(@as(f32, 100), at_lift, 0.01);
    try f.run(100);
    try std.testing.expect(f.rt.scroll.getOffset(list) > at_lift + 20);
    try f.run(3000);
    const max = f.rt.scroll.maxScrollFor(&f.rt.host.tree, &f.rt.motions, list);
    try std.testing.expect(f.rt.scroll.getOffset(list) <= max + 0.01);
    try std.testing.expectEqual(@as(f32, 0), f.rt.motion_host.overscroll(list)[1]);
    try std.testing.expect(f.idle());
    // A notched wheel is left to the plain path.
    try f.rt.handlePointer(.{ .kind = .wheel, .position = .init(50, 50), .wheel_dy = -1 });
    try std.testing.expect(f.rt.scroll.getOffset(list) < max);
}

test "pulling past the top stretches, then springs back" {
    var f: Fixture(ListApp(.{ .momentum = false })) = undefined;
    try f.init();
    defer f.deinit();
    try f.run(16);
    const list = f.mount(.list);
    const top = f.world(@as(u64, 0)).origin.y;
    // Slow pull so it is not a fling.
    for (0..6) |_| {
        f.t_ns += 30 * std.time.ns_per_ms;
        try f.rt.handlePointer(.{ .kind = .wheel, .position = .init(50, 50), .wheel_dy = -20.0 / 40.0, .wheel_source = .finger, .timestamp_ns = f.t_ns });
    }
    const over = f.rt.motion_host.overscroll(list)[1];
    // 120 points of pull show as less: a rubber band.
    try std.testing.expect(over < -20 and over > -120);
    try f.frame();
    try std.testing.expectApproxEqAbs(top - over, f.world(@as(u64, 0)).origin.y, 0.5);
    try std.testing.expectEqual(@as(f32, 0), f.rt.scroll.getOffset(list));
    f.t_ns += 10 * std.time.ns_per_ms;
    try f.rt.handlePointer(.{ .kind = .wheel, .position = .init(50, 50), .wheel_source = .finger, .wheel_stop = true, .timestamp_ns = f.t_ns });
    try f.run(1500);
    try std.testing.expectEqual(@as(f32, 0), f.rt.motion_host.overscroll(list)[1]);
    try std.testing.expectApproxEqAbs(top, f.world(@as(u64, 0)).origin.y, 0.01);
    try std.testing.expect(f.idle());
}

test "a fling comes to rest on a snap point" {
    var f: Fixture(ListApp(.{ .snap = .{ .interval = 50 } })) = undefined;
    try f.init();
    defer f.deinit();
    try f.run(16);
    const list = f.mount(.list);
    try swipe(&f, 4, 17);
    try f.run(2500);
    const off = f.rt.scroll.getOffset(list);
    try std.testing.expect(off > 68);
    try std.testing.expectApproxEqAbs(@as(f32, 0), @mod(off, 50), 0.05);
    try std.testing.expect(f.idle());
}

test "a dragged container follows the pointer, flies to the stop its velocity picks, and steps with the keyboard" {
    const App = struct {
        pub const Action = union(enum) { tapped, settled: u32 };
        stop: ?u8 = 0,
        last: ?app_mod.DragEvent = null,
        settled: ?u32 = null,
        taps: usize = 0,

        pub fn init(_: *reactive.Graph) !@This() {
            return .{};
        }

        pub fn onAction(self: *@This(), a: Action) !void {
            switch (a) {
                .tapped => self.taps += 1,
                .settled => |s| {
                    self.settled = s;
                    self.stop = @intCast(s);
                },
            }
        }

        pub fn onDragEvent(self: *@This(), _: Action, ev: app_mod.DragEvent) !void {
            self.last = ev;
        }

        pub fn view(self: *@This(), v: *ui.View(Action)) !void {
            _ = try v.interactive(.sheet, .{
                .width = .{ .px = 100 },
                .height = .{ .px = 60 },
                .background = .val(core.color.Rgba.white),
                .drag = .{ .axis = .y, .min = 0, .max = 200, .stops = &.{ 0, 100, 200 }, .stop = self.stop },
            }, .{ .accessible_name = "Sheet", .activate = .tapped, .drag_settled = .to(.settled) });
        }
    };
    var f: Fixture(App) = undefined;
    try f.init();
    defer f.deinit();
    try f.run(16);
    const y0 = f.world(.sheet).origin.y;
    const x = f.world(.sheet).origin.x + 50;
    f.t_ns += 16 * std.time.ns_per_ms;
    try f.rt.handlePointer(.{ .kind = .down, .position = .init(x, y0 + 30), .timestamp_ns = f.t_ns });
    for (1..6) |i| {
        f.t_ns += 10 * std.time.ns_per_ms;
        try f.rt.handlePointer(.{ .kind = .move, .position = .init(x, y0 + 30 + @as(f32, @floatFromInt(i)) * 14), .timestamp_ns = f.t_ns });
    }
    try f.frame();
    // It follows the pointer directly.
    try std.testing.expectApproxEqAbs(y0 + 70, f.world(.sheet).origin.y, 0.5);
    try f.rt.handlePointer(.{ .kind = .up, .position = .init(x, y0 + 100), .timestamp_ns = f.t_ns });
    const ev = f.rt.app.last.?;
    try std.testing.expectEqual(@TypeOf(ev.phase).commit, ev.phase);
    try std.testing.expect(ev.velocity_y > 800);
    try std.testing.expectEqual(@as(?u8, 2), ev.stop);
    try std.testing.expectEqual(@as(?u32, 2), f.rt.app.settled);
    try std.testing.expectEqual(@as(usize, 0), f.rt.app.taps);
    try f.run(1500);
    try std.testing.expectApproxEqAbs(y0 + 200, f.world(.sheet).origin.y, 0.1);
    try std.testing.expect(f.idle());

    // Arrow keys step back one stop.
    _ = f.rt.host.focus.setFocus(&f.rt.host.tree, f.mount(.sheet));
    try f.rt.handleKey(.{ .code = .arrow_up, .down = true });
    try std.testing.expectEqual(@as(?u32, 1), f.rt.app.settled);
    try f.run(1500);
    try std.testing.expectApproxEqAbs(y0 + 100, f.world(.sheet).origin.y, 0.1);

    // The app moves it by changing `stop`. A build that says where it
    // already is moves nothing.
    try f.rebuild();
    try std.testing.expectApproxEqAbs(y0 + 100, f.world(.sheet).origin.y, 0.1);
    try std.testing.expect(f.idle());
    f.rt.app.stop = 0;
    try f.rebuild();
    try f.run(1500);
    try std.testing.expectApproxEqAbs(y0, f.world(.sheet).origin.y, 0.1);

    // A short press is still a tap.
    try f.rt.handlePointer(.{ .kind = .down, .position = .init(x, y0 + 30), .timestamp_ns = f.t_ns });
    try f.rt.handlePointer(.{ .kind = .up, .position = .init(x, y0 + 31), .timestamp_ns = f.t_ns + 1000 });
    try std.testing.expectEqual(@as(usize, 1), f.rt.app.taps);
    try f.run(16);
    try std.testing.expect(f.idle());
}

test "a loop moves while shown, holds under reduced motion, and a settled window asks for nothing" {
    const App = struct {
        pub const Action = union(enum) { none };

        pub fn init(_: *reactive.Graph) !@This() {
            return .{};
        }

        pub fn onAction(_: *@This(), _: Action) !void {}

        pub fn view(_: *@This(), v: *ui.View(Action)) !void {
            _ = try v.panel(.spin, .{ .width = .{ .px = 40 }, .height = .{ .px = 40 }, .background = .val(core.color.Rgba.white), .loop = .{ .channel = .translate_x, .from = 0, .to = 100, .period_ms = 1000 } });
        }
    };
    var f: Fixture(App) = undefined;
    try f.init();
    defer f.deinit();
    try f.run(32);
    const a = f.world(.spin).origin.x;
    try f.run(240);
    const b = f.world(.spin).origin.x;
    try std.testing.expect(b > a + 15);
    try std.testing.expect(!f.idle());
    // The window drew nothing for ten seconds (hidden): the loop resumes
    // about where it was instead of jumping ahead.
    const clock_before = f.rt.motion_host.clock.active_time_s;
    f.t_ns += 10 * std.time.ns_per_s;
    try f.frame();
    try std.testing.expect(f.rt.motion_host.clock.active_time_s - clock_before <= 0.1 + 1e-9);
    f.rt.setReduceMotion(true);
    try f.run(32);
    const c = f.world(.spin).origin.x;
    try f.run(200);
    try std.testing.expectEqual(c, f.world(.spin).origin.x);
    try std.testing.expect(f.idle());
}

test "particles burst from their node and are gone after their lifetime" {
    const App = struct {
        pub const Action = union(enum) { none };

        pub fn init(_: *reactive.Graph) !@This() {
            return .{};
        }

        pub fn onAction(_: *@This(), _: Action) !void {}

        pub fn view(_: *@This(), v: *ui.View(Action)) !void {
            try v.particles(.sparks, .{ .width = .{ .px = 100 }, .height = .{ .px = 100 }, .rate = 0, .burst = 10, .lifetime_ms = .{ 150, 200 } });
        }
    };
    var f: Fixture(App) = undefined;
    try f.init();
    defer f.deinit();
    const count = struct {
        fn of(rt: anytype) usize {
            var n: usize = 0;
            for (rt.displayed_snap.?.paint.ops.items) |op| if (op.kind == .particle_batch) {
                n += op.particles.len;
            };
            return n;
        }
    }.of;
    try std.testing.expectEqual(@as(usize, 10), count(f.rt));
    try f.run(64);
    try std.testing.expectEqual(@as(usize, 10), count(f.rt));
    try f.run(250);
    try std.testing.expectEqual(@as(usize, 0), count(f.rt));
    try std.testing.expect(f.idle());
    f.handle().burst(.sparks, 4);
    try f.run(16);
    try std.testing.expectEqual(@as(usize, 4), count(f.rt));
}

test "a pixel width animates through layout, and siblings follow it" {
    const App = struct {
        pub const Action = union(enum) { none };
        w: f32 = 100,

        pub fn init(_: *reactive.Graph) !@This() {
            return .{};
        }

        pub fn onAction(_: *@This(), _: Action) !void {}

        pub fn view(self: *@This(), v: *ui.View(Action)) !void {
            var row = try v.row(.row, .{});
            _ = try row.panel(.box, .{ .width = .{ .px = self.w }, .height = .{ .px = 40 }, .background = .val(core.color.Rgba.white), .animate = .{ .size = true, .curve = .{ .tween = .{ .duration_ms = 200, .ease = .linear } } } });
            _ = try row.panel(.next, .{ .width = .{ .px = 30 }, .height = .{ .px = 40 }, .background = .val(core.color.Rgba.white) });
        }
    };
    var f: Fixture(App) = undefined;
    try f.init();
    defer f.deinit();
    try f.run(32);
    const x0 = f.world(.next).origin.x;
    f.rt.app.w = 200;
    try f.rebuild();
    try f.run(96);
    const w = f.layer(.box).width;
    try std.testing.expect(w > 120 and w < 180);
    try std.testing.expectApproxEqAbs(x0 + (w - 100), f.world(.next).origin.x, 0.5);
    try f.run(200);
    try std.testing.expectApproxEqAbs(@as(f32, 200), f.layer(.box).width, 0.01);
    try std.testing.expectApproxEqAbs(x0 + 100, f.world(.next).origin.x, 0.01);
    try f.run(16);
    try std.testing.expect(f.idle());
    // A rebuild with the same width keeps it, and starts nothing.
    try f.rebuild();
    try std.testing.expectApproxEqAbs(@as(f32, 200), f.layer(.box).width, 0.01);
    try std.testing.expect(f.idle());
}

test "a cancelled drag goes back to where it rested and tells no stop" {
    const App = struct {
        pub const Action = union(enum) { tapped, settled: u32 };
        last: ?app_mod.DragEvent = null,
        settled: usize = 0,

        pub fn init(_: *reactive.Graph) !@This() {
            return .{};
        }

        pub fn onAction(self: *@This(), a: Action) !void {
            if (a == .settled) self.settled += 1;
        }

        pub fn onDragEvent(self: *@This(), _: Action, ev: app_mod.DragEvent) !void {
            self.last = ev;
        }

        pub fn view(_: *@This(), v: *ui.View(Action)) !void {
            var card = try v.interactive(.card, .{
                .width = .{ .px = 100 },
                .height = .{ .px = 60 },
                .background = .val(core.color.Rgba.white),
                .drag = .{ .axis = .x, .min = 0, .max = 150, .stops = &.{ 0, 150 } },
            }, .{ .accessible_name = "Card", .activate = .tapped, .drag_settled = .to(.settled) });
            try card.label(.title, "Card", .{});
        }
    };
    var f: Fixture(App) = undefined;
    try f.init();
    defer f.deinit();
    try f.run(16);
    const r = f.world(.card);
    // Pressed on the label inside: the card is what drags.
    try f.rt.handlePointer(.{ .kind = .down, .position = .init(r.origin.x + 10, r.origin.y + 10), .timestamp_ns = f.t_ns });
    try f.rt.handlePointer(.{ .kind = .move, .position = .init(r.origin.x + 60, r.origin.y + 10), .timestamp_ns = f.t_ns + 20 * std.time.ns_per_ms });
    try f.frame();
    try std.testing.expectApproxEqAbs(r.origin.x + 50, f.world(.card).origin.x, 0.5);
    try f.rt.handlePointer(.{ .kind = .cancel, .position = .init(r.origin.x + 60, r.origin.y + 10), .timestamp_ns = f.t_ns + 30 * std.time.ns_per_ms });
    try std.testing.expectEqual(@TypeOf(f.rt.app.last.?.phase).cancel, f.rt.app.last.?.phase);
    try std.testing.expectEqual(@as(usize, 0), f.rt.app.settled);
    try f.run(1500);
    try std.testing.expectApproxEqAbs(r.origin.x, f.world(.card).origin.x, 0.1);
    try std.testing.expect(f.idle());
}

test "an exit under reduced motion only fades, and a node that comes back replaces its leaving self" {
    const App = struct {
        pub const Action = union(enum) { none };
        show: bool = true,

        pub fn init(_: *reactive.Graph) !@This() {
            return .{};
        }

        pub fn onAction(_: *@This(), _: Action) !void {}

        pub fn view(self: *@This(), v: *ui.View(Action)) !void {
            if (self.show) _ = try v.panel(.card, .{ .width = .{ .px = 80 }, .height = .{ .px = 40 }, .background = .val(core.color.Rgba.white), .exit = .{ .y = 40, .scale = 0.5, .duration_ms = 400 } });
        }
    };
    var f: Fixture(App) = undefined;
    try f.init();
    defer f.deinit();
    try f.run(16);
    f.rt.app.show = false;
    try f.rebuild();
    try std.testing.expectEqual(@as(usize, 1), f.rt.motion_host.leaving.items.len);
    // It comes back before it is gone.
    f.rt.app.show = true;
    try f.rebuild();
    try std.testing.expectEqual(@as(usize, 0), f.rt.motion_host.leaving.items.len);

    f.rt.setReduceMotion(true);
    try f.run(16);
    const at = f.world(.card);
    f.rt.app.show = false;
    try f.rebuild();
    const l = f.rt.motion_host.leaving.items[0];
    try std.testing.expectEqual(@as(f32, 0), l.exit.to[2]);
    try std.testing.expectEqual(@as(f32, 1), l.exit.to[3]);
    try std.testing.expect(l.exit.duration_ms <= 120);
    try f.run(48);
    const snap = &f.rt.displayed_snap.?;
    for (snap.paint.ops.items) |op| if (op.kind == .rect) {
        try std.testing.expectApproxEqAbs(at.origin.y, opWorld(snap, op).origin.y, 0.01);
    };
    try f.run(120);
    try std.testing.expectEqual(@as(usize, 0), f.rt.motion_host.leaving.items.len);
    try f.run(16);
    try std.testing.expect(f.idle());
}
