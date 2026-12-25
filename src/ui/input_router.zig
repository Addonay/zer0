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

pub const PointerButton = struct {
    pub const left: u8 = 0;
    pub const right: u8 = 1;
    pub const middle: u8 = 2;
    pub const back: u8 = 3;
    pub const forward: u8 = 4;
};

pub const PointerSource = enum(u8) {
    mouse,
    touch,
    pen,
};

pub const PointerEvent = struct {
    kind: PointerEventKind,
    position: core.geometry.Point,
    button: u8 = 0,
    clicks: u8 = 1,
    wheel_dx: f32 = 0,
    wheel_dy: f32 = 0,
    scroll_inverted: bool = false,
    in_window: bool = true,
    source: PointerSource = .mouse,
    pointer_id: u32 = 0,
    pressure: f32 = 0,
    tilt_x: f32 = 0,
    tilt_y: f32 = 0,
    eraser: bool = false,
    shift: bool = false,
    ctrl: bool = false,
    alt: bool = false,
    super: bool = false,
    timestamp_ns: i64 = 0,
};

pub const KeyCode = enum(u8) {
    tab,
    space,
    enter,
    escape,
    backspace,
    delete,
    insert,
    print_screen,
    pause,
    caps_lock,
    num_lock,
    scroll_lock,
    menu,
    arrow_up,
    arrow_down,
    arrow_left,
    arrow_right,
    home,
    end,
    page_up,
    page_down,
    key_a,
    key_b,
    key_c,
    key_d,
    key_e,
    key_f,
    key_g,
    key_h,
    key_i,
    key_j,
    key_k,
    key_l,
    key_m,
    key_n,
    key_o,
    key_p,
    key_q,
    key_r,
    key_s,
    key_t,
    key_u,
    key_v,
    key_w,
    key_x,
    key_y,
    key_z,
    digit_0,
    digit_1,
    digit_2,
    digit_3,
    digit_4,
    digit_5,
    digit_6,
    digit_7,
    digit_8,
    digit_9,
    minus,
    equals,
    left_bracket,
    right_bracket,
    backslash,
    semicolon,
    apostrophe,
    grave,
    comma,
    period,
    slash,
    kp_add,
    kp_subtract,
    kp_multiply,
    kp_divide,
    kp_decimal,
    f1,
    f2,
    f3,
    f4,
    f5,
    f6,
    f7,
    f8,
    f9,
    f10,
    f11,
    f12,
    f13,
    f14,
    f15,
    f16,
    f17,
    f18,
    f19,
    f20,
    f21,
    f22,
    f23,
    f24,
    left_shift,
    right_shift,
    left_ctrl,
    right_ctrl,
    left_alt,
    right_alt,
    left_super,
    right_super,
};

pub const KeyEvent = struct {
    code: KeyCode,
    physical: ?KeyCode = null,
    shift: bool = false,
    ctrl: bool = false,
    alt: bool = false,
    super: bool = false,
    caps_lock: bool = false,
    num_lock: bool = false,
    alt_gr: bool = false,
    repeat: bool = false,
    down: bool = true,
    timestamp_ns: i64 = 0,
};

pub const KeyOutcome = struct {
    focus_moved_to: ids.MountId = ids.MountId.invalid(),
    activated: ids.MountId = ids.MountId.invalid(),
    handled: bool = false,
};

fn isDestructiveMount(tree: *const tree_mod.MountTree, id: ids.MountId) bool {
    const np = tree.getPropsConst(id) orelse return false;
    for (np.items.items) |prop| {
        if (prop.tag == .button_variant and prop.value == .variant_val) {
            return prop.value.variant_val == .destructive;
        }
    }
    return false;
}

pub const RouteOutcome = struct {
    hit: ids.MountId = ids.MountId.invalid(),
    local_point: core.geometry.Point = core.geometry.Point.zero,
    hover_entered: ids.MountId = ids.MountId.invalid(),
    hover_left: ids.MountId = ids.MountId.invalid(),
    overlay_dismissed: ids.OverlayId = ids.OverlayId.invalid(),
    release_swallowed: bool = false,
    press_outcome: ?press_guard.PressOutcome = null,
    activated: ids.MountId = ids.MountId.invalid(),
    secondary_activated: ids.MountId = ids.MountId.invalid(),
    middle_activated: ids.MountId = ids.MountId.invalid(),
    aux_button: u8 = 0,
    clicks: u8 = 1,
    captured_target: ids.MountId = ids.MountId.invalid(),
    captured: bool = false,
};

pub const InputRouter = struct {
    hovered: ids.MountId = ids.MountId.invalid(),
    captured: ids.MountId = ids.MountId.invalid(),
    secondary_pressed: ids.MountId = ids.MountId.invalid(),
    middle_pressed: ids.MountId = ids.MountId.invalid(),
    press: press_guard.PressGuard = .{},
    pointer_events: u64 = 0,
    key_events: u64 = 0,
    swallowed_releases: u64 = 0,

    pub fn releaseCapture(self: *InputRouter) void {
        self.captured = ids.MountId.invalid();
    }

    pub fn handleKey(
        self: *InputRouter,
        tree: *const tree_mod.MountTree,
        focus: *focus_mod.FocusManager,
        ev: KeyEvent,
    ) !KeyOutcome {
        self.key_events += 1;
        if (!ev.down) return .{};
        switch (ev.code) {
            .tab => {
                const next = try focus.moveTab(tree, ev.shift);
                return .{ .focus_moved_to = next, .handled = true };
            },
            .space, .enter => {
                const cur = focus.current();
                if (!cur.isValid()) return .{};
                const hn = tree.resolveConst(cur) orelse return .{};
                if (!hn.isVisible() or !hn.isEnabled() or hn.isExiting()) return .{};
                const np = tree.getPropsConst(cur) orelse return .{};
                if (!np.actionable) return .{};
                return .{ .activated = cur, .handled = true };
            },
            else => return .{},
        }
    }

    /// Route a pointer event using a caller-resolved hit result (for example,
    /// from the displayed `SceneSnapshot` with transforms, clips, painter order,
    /// and inverse local coordinates).
    pub fn handlePointerResolved(
        self: *InputRouter,
        tree: *const tree_mod.MountTree,
        overlays: *overlay_mod.OverlayStack,
        focus: *focus_mod.FocusManager,
        ev: PointerEvent,
        resolved_hit: ?hit_test.HitResult,
        captured_local: ?core.geometry.Point,
    ) RouteOutcome {
        self.pointer_events += 1;
        var out: RouteOutcome = .{};

        // Drop stale capture if the captured mount was unmounted or recycled.
        if (self.captured.isValid() and !tree.isAlive(self.captured)) {
            self.captured = ids.MountId.invalid();
            self.press.cancel();
        }
        if (self.hovered.isValid() and !tree.isAlive(self.hovered)) {
            self.hovered = ids.MountId.invalid();
        }
        if (self.secondary_pressed.isValid() and !tree.isAlive(self.secondary_pressed)) {
            self.secondary_pressed = ids.MountId.invalid();
        }
        if (self.middle_pressed.isValid() and !tree.isAlive(self.middle_pressed)) {
            self.middle_pressed = ids.MountId.invalid();
        }

        const actual_target_id = if (resolved_hit) |h| h.mount.id else ids.MountId.invalid();
        const actual_local = if (resolved_hit) |h| h.local_point else ev.position;

        // Always hit-test actual pointer position on `.up` and `.wheel` so
        // drag-out cancels press and wheel targets what is visibly beneath the cursor.
        const use_capture = ev.kind != .up and ev.kind != .wheel and self.captured.isValid() and tree.isAlive(self.captured);
        const target_id = if (use_capture) self.captured else actual_target_id;
        out.hit = actual_target_id;
        out.local_point = if (use_capture) (captured_local orelse ev.position) else actual_local;
        out.captured_target = self.captured;
        out.captured = self.captured.isValid();
        out.clicks = if (ev.clicks == 0) 1 else ev.clicks;

        switch (ev.kind) {
            .move => {
                // Track true hover under the pointer even during capture so button
                // pressed visuals clear on drag-out and restore on drag-back-in.
                if (!actual_target_id.eql(self.hovered)) {
                    out.hover_left = self.hovered;
                    out.hover_entered = actual_target_id;
                    self.hovered = actual_target_id;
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
                    self.secondary_pressed = ids.MountId.invalid();
                    return out;
                }
                if (ev.button == PointerButton.right) {
                    self.secondary_pressed = ids.MountId.invalid();
                    if (actual_target_id.isValid()) {
                        if (tree.resolveConst(actual_target_id)) |hn| {
                            if (hn.isEnabled() and hn.isVisible() and !hn.isExiting()) {
                                self.secondary_pressed = actual_target_id;
                            }
                        }
                    }
                    return out;
                }
                if (ev.button == PointerButton.middle) {
                    self.middle_pressed = ids.MountId.invalid();
                    if (actual_target_id.isValid()) {
                        if (tree.resolveConst(actual_target_id)) |hn| {
                            if (hn.isEnabled() and hn.isVisible() and !hn.isExiting()) {
                                self.middle_pressed = actual_target_id;
                                if (hn.isFocusable()) _ = focus.setFocus(tree, actual_target_id);
                            }
                        }
                    }
                    return out;
                }
                if (ev.button >= PointerButton.back) {
                    out.aux_button = ev.button;
                    return out;
                }
                if (target_id.isValid()) {
                    const hn = tree.resolveConst(target_id) orelse {
                        self.press.cancel();
                        return out;
                    };
                    if (!hn.isEnabled() or !hn.isVisible() or hn.isExiting()) {
                        self.press.cancel();
                        return out;
                    }
                    self.captured = target_id;
                    self.hovered = actual_target_id;
                    out.captured = true;
                    out.captured_target = target_id;
                    if (hn.isFocusable()) {
                        _ = focus.setFocus(tree, target_id);
                    }
                    self.press.beginPress(.{
                        .mount = target_id,
                        .item_key = tree.keyOf(target_id),
                        .enabled = hn.isEnabled(),
                        .destructive = isDestructiveMount(tree, target_id),
                    });
                }
            },
            .up => {
                if (ev.button == PointerButton.right) {
                    const prev_sec = self.secondary_pressed;
                    self.secondary_pressed = ids.MountId.invalid();
                    if (overlays.consumeRelease()) {
                        self.swallowed_releases += 1;
                        out.release_swallowed = true;
                        return out;
                    }
                    if (prev_sec.isValid() and prev_sec.eql(actual_target_id)) {
                        if (tree.resolveConst(actual_target_id)) |hn| {
                            if (hn.isEnabled() and hn.isVisible() and !hn.isExiting()) {
                                out.secondary_activated = actual_target_id;
                            }
                        }
                    }
                    return out;
                }
                if (ev.button == PointerButton.middle) {
                    const prev_mid = self.middle_pressed;
                    self.middle_pressed = ids.MountId.invalid();
                    if (overlays.consumeRelease()) {
                        self.swallowed_releases += 1;
                        out.release_swallowed = true;
                        return out;
                    }
                    if (prev_mid.isValid() and prev_mid.eql(actual_target_id)) {
                        if (tree.resolveConst(actual_target_id)) |hn| {
                            if (hn.isEnabled() and hn.isVisible() and !hn.isExiting()) {
                                out.middle_activated = actual_target_id;
                            }
                        }
                    }
                    return out;
                }
                if (ev.button >= PointerButton.back) {
                    out.aux_button = ev.button;
                    return out;
                }
                const had_capture = self.captured;
                self.captured = ids.MountId.invalid();
                out.captured = false;
                out.captured_target = had_capture;
                if (overlays.consumeRelease()) {
                    self.swallowed_releases += 1;
                    out.release_swallowed = true;
                    self.press.cancel();
                    return out;
                }
                if (actual_target_id.isValid()) {
                    const hn = tree.resolveConst(actual_target_id) orelse {
                        self.press.cancel();
                        return out;
                    };
                    const outcome = self.press.completeRelease(.{
                        .mount = actual_target_id,
                        .item_key = tree.keyOf(actual_target_id),
                        .enabled = hn.isEnabled(),
                        .destructive = isDestructiveMount(tree, actual_target_id),
                    }, false);
                    out.press_outcome = outcome;
                    if (outcome == .activate) out.activated = actual_target_id;
                } else {
                    self.press.cancel();
                }
            },
            .cancel => {
                self.captured = ids.MountId.invalid();
                self.secondary_pressed = ids.MountId.invalid();
                self.middle_pressed = ids.MountId.invalid();
                out.captured = false;
                out.captured_target = ids.MountId.invalid();
                self.press.cancel();
            },
            .wheel => {},
        }
        return out;
    }

    pub fn handlePointer(
        self: *InputRouter,
        tree: *const tree_mod.MountTree,
        portals: ?*const portal_mod.PortalRegistry,
        overlays: *overlay_mod.OverlayStack,
        focus: *focus_mod.FocusManager,
        ev: PointerEvent,
    ) RouteOutcome {
        const hit = hit_test.hitTest(tree, portals, ev.position);
        const cap_local: ?core.geometry.Point = if (self.captured.isValid()) blk: {
            if (tree.resolveConst(self.captured)) |hn| {
                break :blk core.geometry.Point.init(ev.position.x - hn.rect.origin.x, ev.position.y - hn.rect.origin.y);
            }
            break :blk null;
        } else null;
        return self.handlePointerResolved(tree, overlays, focus, ev, hit, cap_local);
    }

    /// Clear hover when pointer leaves the native client area without cancelling
    /// an active pointer capture or fabricating synthetic coordinates.
    pub fn onPointerLeave(self: *InputRouter) bool {
        if (!self.hovered.isValid()) return false;
        self.hovered = ids.MountId.invalid();
        return true;
    }

    /// Clear transient pointer state when the native window loses focus.
    pub fn onWindowUnfocused(self: *InputRouter) void {
        self.hovered = ids.MountId.invalid();
        self.captured = ids.MountId.invalid();
        self.secondary_pressed = ids.MountId.invalid();
        self.middle_pressed = ids.MountId.invalid();
        self.press.cancel();
    }

    /// Clear hover/capture/press references if a referenced mount disappeared.
    pub fn sanitize(self: *InputRouter, tree: *const tree_mod.MountTree) void {
        if (self.hovered.isValid() and !tree.isAlive(self.hovered)) self.hovered = ids.MountId.invalid();
        if (self.secondary_pressed.isValid() and !tree.isAlive(self.secondary_pressed)) self.secondary_pressed = ids.MountId.invalid();
        if (self.middle_pressed.isValid() and !tree.isAlive(self.middle_pressed)) self.middle_pressed = ids.MountId.invalid();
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
