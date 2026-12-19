//! Normalized input router tying together `HitTest`, `OverlayStack`,
//! `FocusManager`, `PressGuard`, hover enter/leave diffing, pointer capture,
//! and generational `HandlerTable` dispatch (spec/50-behavior.md).
const std = @import("std");
const core = @import("../core/root.zig");
const ids = @import("ids.zig");
const tree_mod = @import("tree.zig");
const portal_mod = @import("portal.zig");
const overlay_mod = @import("overlay.zig");
const focus_mod = @import("focus.zig");
const press_guard = @import("press_guard.zig");
const hit_test = @import("hit_test.zig");

pub const PointerEventKind = enum(u8) {
    down,
    move,
    up,
    cancel,
    wheel,
};

pub const PointerEvent = struct {
    kind: PointerEventKind,
    position: core.geometry.Point,
    button: u8 = 0,
    wheel_dx: f32 = 0,
    wheel_dy: f32 = 0,
    timestamp_ns: i64 = 0,
};

pub const RouteOutcome = struct {
    hit: ids.MountId = ids.MountId.invalid(),
    hover_entered: ids.MountId = ids.MountId.invalid(),
    hover_left: ids.MountId = ids.MountId.invalid(),
    overlay_dismissed: ids.OverlayId = ids.OverlayId.invalid(),
    release_swallowed: bool = false,
    press_outcome: ?press_guard.PressOutcome = null,
    captured: bool = false,
};

pub const InputRouter = struct {
    hovered: ids.MountId = ids.MountId.invalid(),
    captured: ids.MountId = ids.MountId.invalid(),
    press: press_guard.PressGuard = .{},
    pointer_events: u64 = 0,
    swallowed_releases: u64 = 0,

    pub fn releaseCapture(self: *InputRouter) void {
        self.captured = ids.MountId.invalid();
    }

    pub fn handlePointer(
        self: *InputRouter,
        tree: *const tree_mod.MountTree,
        portals: ?*const portal_mod.PortalRegistry,
        overlays: *overlay_mod.OverlayStack,
        focus: *focus_mod.FocusManager,
        ev: PointerEvent,
    ) RouteOutcome {
        self.pointer_events += 1;
        var out: RouteOutcome = .{};

        const resolved_hit: ?hit_test.HitResult = if (self.captured.isValid() and tree.isAlive(self.captured))
            .{
                .mount = ids.RoutedMount.init(tree.namespace, self.captured),
                .local_point = ev.position,
                .window_rect = tree.resolveConst(self.captured).?.rect,
                .actionable = if (tree.getPropsConst(self.captured)) |p| p.actionable else false,
            }
        else
            hit_test.hitTest(tree, portals, ev.position);

        const target_id = if (resolved_hit) |h| h.mount.id else ids.MountId.invalid();
        out.hit = target_id;
        out.captured = self.captured.isValid();

        switch (ev.kind) {
            .move => {
                if (!target_id.eql(self.hovered)) {
                    out.hover_left = self.hovered;
                    out.hover_entered = target_id;
                    self.hovered = target_id;
                }
            },
            .down => {
                // Outside click closes deepest eligible overlay before hit dispatch.
                if (overlays.handlePointerPress(ev.position)) |dismissed| {
                    out.overlay_dismissed = dismissed.id;
                    if (dismissed.focus_scope.isValid()) {
                        focus.popScope(tree, dismissed.focus_scope);
                    }
                    self.press.cancel();
                    return out;
                }
                if (target_id.isValid()) {
                    const hn = tree.resolveConst(target_id).?;
                    self.captured = target_id;
                    out.captured = true;
                    if (hn.isFocusable()) {
                        _ = focus.setFocus(tree, target_id);
                    }
                    self.press.beginPress(.{
                        .mount = target_id,
                        .item_key = tree.keyOf(target_id),
                        .enabled = hn.isEnabled(),
                    });
                }
            },
            .up => {
                self.captured = ids.MountId.invalid();
                if (overlays.consumeRelease()) {
                    self.swallowed_releases += 1;
                    out.release_swallowed = true;
                    self.press.cancel();
                    return out;
                }
                if (target_id.isValid()) {
                    const hn = tree.resolveConst(target_id).?;
                    out.press_outcome = self.press.completeRelease(.{
                        .mount = target_id,
                        .item_key = tree.keyOf(target_id),
                        .enabled = hn.isEnabled(),
                    }, false);
                } else {
                    self.press.cancel();
                }
            },
            .cancel => {
                self.captured = ids.MountId.invalid();
                self.press.cancel();
            },
            .wheel => {},
        }
        return out;
    }

    /// Clear hover/capture/press references if a referenced mount disappeared.
    pub fn sanitize(self: *InputRouter, tree: *const tree_mod.MountTree) void {
        if (self.hovered.isValid() and !tree.isAlive(self.hovered)) self.hovered = ids.MountId.invalid();
        if (self.captured.isValid() and !tree.isAlive(self.captured)) {
            self.captured = ids.MountId.invalid();
            self.press.cancel();
        }
    }
};

test "input router tracks hover, capture, press activation, and overlay release swallowing" {
    const reactive = @import("../reactive/root.zig");
    var g = reactive.Graph.init(std.testing.allocator);
    defer g.deinit();
    var scopes = reactive.ScopeTree.init(&g);
    defer scopes.deinit();
    var tree = try tree_mod.MountTree.init(std.testing.allocator, 1, &g, &scopes);
    defer tree.deinit();

    tree.resolve(tree.root_id).?.rect = core.geometry.Rect.init(0, 0, 500, 400);
    const btn = try tree.allocMount(.button, ids.Key.name("go"), .none);
    tree.resolve(btn).?.rect = core.geometry.Rect.init(20, 20, 100, 40);
    tree.resolve(btn).?.flags |= @import("hot_node.zig").HotNode.flag_focusable;
    try tree.appendChild(tree.root_id, btn);

    var overlays = overlay_mod.OverlayStack.init(std.testing.allocator);
    defer overlays.deinit();
    var focus = focus_mod.FocusManager.init(std.testing.allocator);
    defer focus.deinit();
    var router: InputRouter = .{};

    // Hover enters button.
    const mv = router.handlePointer(&tree, null, &overlays, &focus, .{
        .kind = .move,
        .position = core.geometry.Point.init(40, 30),
    });
    try std.testing.expect(mv.hover_entered.eql(btn));

    // Press & release activates button and focuses it.
    _ = router.handlePointer(&tree, null, &overlays, &focus, .{
        .kind = .down,
        .position = core.geometry.Point.init(40, 30),
    });
    try std.testing.expect(focus.current().eql(btn));
    const up = router.handlePointer(&tree, null, &overlays, &focus, .{
        .kind = .up,
        .position = core.geometry.Point.init(40, 30),
    });
    try std.testing.expectEqual(press_guard.PressOutcome.activate, up.press_outcome.?);

    // Open overlay away from button; clicking button dismisses overlay & swallows release.
    _ = try overlays.push(
        ids.MountId.init(99, 1),
        core.geometry.Rect.init(300, 200, 150, 120),
        .{ .outside_click = true, .consume_outside_release = true },
        ids.FocusId.invalid(),
        ids.OverlayId.invalid(),
    );
    const dismiss_down = router.handlePointer(&tree, null, &overlays, &focus, .{
        .kind = .down,
        .position = core.geometry.Point.init(40, 30),
    });
    try std.testing.expect(dismiss_down.overlay_dismissed.isValid());
    const swallowed_up = router.handlePointer(&tree, null, &overlays, &focus, .{
        .kind = .up,
        .position = core.geometry.Point.init(40, 30),
    });
    try std.testing.expect(swallowed_up.release_swallowed);
    try std.testing.expectEqual(@as(u64, 1), router.swallowed_releases);
}
