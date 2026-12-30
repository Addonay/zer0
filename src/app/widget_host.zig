//! The runtime's side of the built-in widgets: placing floating surfaces,
//! closing them, moving focus with the arrow keys, menus that follow the
//! pointer, timers, tooltips, toasts, and the calls an app makes through
//! `zer0.Ui`. Every function takes the `UiRuntime` it works for.
const std = @import("std");
const core = @import("../core/root.zig");
const ui = @import("../ui/root.zig");
const scene = @import("../scene/root.zig");
const renderer_mod = @import("../renderer/root.zig");
const scene_prep = @import("scene_prep.zig");
const sticky = @import("sticky.zig");
const ui_handle = @import("ui_handle.zig");
const services = @import("services.zig");

const MountId = ui.ids.MountId;
const Rect = core.geometry.Rect;
const Overlay = ui.widget.Overlay;
const Intent = ui.widget.Intent;
const HotNode = ui.hot_node.HotNode;
const none_slot = ui.hot_node.none_slot;
const ms = std.time.ns_per_ms;

pub const PortalRecord = struct {
    mount: MountId,
    overlay_id: ui.ids.OverlayId,
    opener_focus: MountId,
    config: Overlay = .{},
    /// Widget state that keeps it open, cleared when it goes away.
    state: ?ui.widget.PathId = null,
};

pub fn Timer(comptime Action: type) type {
    return struct {
        id: u64,
        delay_ns: u64,
        /// Unset until the next `advance`: input handlers do not know the
        /// time, only that the wait starts now.
        deadline: ?i64 = null,
        repeat: bool = false,
        what: union(enum) { action: Action, tip, menu_hover, toast: u64, typeahead },
    };
}

pub const Toast = struct {
    id: u64,
    data: ui_handle.ToastData,
    /// While toasts are held, how long this one had left.
    left_ns: u64 = 0,
};

/// What the widgets of stream W9 keep in the runtime between events.
pub const Extra = struct {
    /// Where the pointer was before its latest move, to tell whether it is
    /// heading for an open submenu.
    last_pointer: core.geometry.Point = .zero,
    /// The pointer or keyboard focus is on a toast, so none times out.
    toasts_held: bool = false,
    /// Shift and Ctrl as the latest key or pointer event had them, for
    /// choosing rows.
    shift: bool = false,
    ctrl: bool = false,
    /// An item of a drop zone being pressed or dragged.
    drag: ui.drag_drop.DragController = .{},
    drag_zone: MountId = MountId.invalid(),
    /// Where it would land: a zone and the place before which it goes, as
    /// that zone is now.
    drop_zone: MountId = MountId.invalid(),
    drop_index: u32 = 0,
    /// What the built-in themes follow besides their palettes.
    theme: @import("theme_host.zig").ThemeHost = .{},
    /// The window the view is in, for title bars drawn by the view. Unset
    /// without one, as in tests.
    window: ?WindowOps = null,
    /// The last press on a drag region, to tell a double click.
    chrome_press: struct { at_ns: i64 = 0, pos: core.geometry.Point = .zero } = .{},

    pub fn deinit(self: *Extra, allocator: std.mem.Allocator) void {
        self.theme.deinit(allocator);
    }
};

/// What the view can ask of its window: the runtime knows no `os.Window`,
/// so the window host lends it these.
pub const WindowOps = struct {
    ctx: *anyopaque,
    vtable: *const VTable,

    pub const VTable = struct {
        startMove: *const fn (ctx: *anyopaque) void,
        startResize: *const fn (ctx: *anyopaque, edge: @import("../os/root.zig").ResizeEdge) void,
        showMenu: *const fn (ctx: *anyopaque, at: core.geometry.Point) void,
        mode: *const fn (ctx: *anyopaque) @import("../os/root.zig").WindowMode,
        setMode: *const fn (ctx: *anyopaque, mode: @import("../os/root.zig").WindowMode) void,
        /// The app draws the frame, so it also needs edges to resize by.
        drawsFrame: *const fn (ctx: *anyopaque) bool,
        /// As the system's close button would: the app may still say no.
        close: *const fn (ctx: *anyopaque) void,
        setTitle: *const fn (ctx: *anyopaque, title: []const u8) void,
    };
};

/// Rebuild the built-in themes from what the desktop and the app ask for,
/// and redo what depends on them: every text size, every layout, and the
/// view, whose widgets read the density while it is built.
pub fn applyTheme(rt: anytype) !void {
    try rt.w9.theme.rebuild(rt.allocator, &rt.themes, rt.dark_theme_id, rt.light_theme_id);
    const scale = rt.w9.theme.textScale();
    rt.labels.text_scale = scale;
    rt.fields.text_scale = scale;
    // Every label is shaped again on the next sync.
    rt.labels.last_sync_version = 0;
    var mask = core.flags.DirtySet.empty;
    inline for (.{ .text, .measure, .layout, .paint, .semantics }) |d| mask.insert(d);
    const tree = &rt.host.tree;
    for (tree.hot.items, 0..) |hn, slot| {
        if (!hn.isAlive()) continue;
        ui.invalidation.markDirty(tree, MountId.init(@intCast(slot), hn.generation), mask);
    }
    rt.needs_rebuild = true;
    rt.needs_paint = true;
}

/// Ids above every timer an app can start.
const tip_timer: u64 = std.math.maxInt(u64);
const hover_timer: u64 = tip_timer - 1;
const typeahead_timer: u64 = tip_timer - 2;
const toast_timers: u64 = 1 << 62;
/// Key of the floating surface that holds the toasts.
const toast_stack = "zer0:toasts";

pub const Tip = struct {
    mount: MountId = MountId.invalid(),
    visible: bool = false,
    /// Another tip was showing a moment ago, so the next needs no delay.
    warm_until: i64 = 0,
    label: ?renderer_mod.ShapedLabel = null,
};

// ---- timers ----

pub fn startTimer(rt: anytype, timer: @TypeOf(rt.timers.items[0])) !void {
    stopTimer(rt, timer.id);
    try rt.timers.append(rt.allocator, timer);
}

pub fn stopTimer(rt: anytype, id: u64) void {
    for (rt.timers.items, 0..) |t, i| if (t.id == id) {
        _ = rt.timers.orderedRemove(i);
        return;
    };
}

/// For a timer started while the app's calls run: `pump` has just moved the
/// clock, so the wait can start now rather than at the next turn.
fn deadlineAfter(rt: anytype, delay_ns: u64) i64 {
    return rt.now.ns +| @as(i64, @intCast(@min(delay_ns, std.math.maxInt(i63))));
}

/// Move the clock to `now` and fire what is due.
pub fn advance(rt: anytype, now: core.time.Instant) !void {
    rt.now = now;
    for (rt.timers.items) |*t| {
        if (t.deadline == null) t.deadline = now.ns +| @as(i64, @intCast(@min(t.delay_ns, std.math.maxInt(i63))));
    }
    try holdToasts(rt);
    // A callback may start or stop timers, so look again after each one. The
    // bound keeps a timer that restarts itself from holding the frame.
    var fired: usize = 0;
    while (fired < 256) : (fired += 1) {
        var due: ?usize = null;
        for (rt.timers.items, 0..) |t, i| {
            const d = t.deadline orelse continue;
            if (d > now.ns) continue;
            if (due == null or d < rt.timers.items[due.?].deadline.?) due = i;
        }
        const i = due orelse break;
        const t = rt.timers.items[i];
        if (t.repeat) {
            // Skip beats missed while asleep instead of firing them in a burst.
            const step: i64 = @intCast(t.delay_ns);
            const late = @divFloor(now.ns - t.deadline.?, step);
            rt.timers.items[i].deadline = t.deadline.? + (late + 1) * step;
        } else _ = rt.timers.orderedRemove(i);
        switch (t.what) {
            .action => |a| {
                try rt.deliverAction(a);
                _ = try rt.graph.flushBindings();
                if (rt.scheduler.hasDirty()) rt.needs_rebuild = false;
            },
            .tip => showTip(rt),
            .menu_hover => try settleMenuHover(rt),
            .toast => |id| closeToast(rt, id),
            .typeahead => rt.typeahead_len = 0,
        }
        rt.needs_paint = true;
    }
}

/// Nanoseconds until something is due, or null when nothing is waiting.
pub fn nextWake(rt: anytype, now_ns: i64) ?u64 {
    var best: ?u64 = null;
    for (rt.timers.items) |t| {
        const left: u64 = if (t.deadline) |d| @intCast(@max(0, d - now_ns)) else 0;
        best = @min(best orelse left, left);
    }
    return best;
}

// ---- geometry ----

/// Where a widget is in the window, scrolling and offsets included.
pub fn windowRect(rt: anytype, mount: MountId) ?Rect {
    const tree = &rt.host.tree;
    const leaf = tree.resolveConst(mount) orelse return null;
    var x: f32 = 0;
    var y: f32 = 0;
    var cur = mount;
    var guard: usize = 0;
    while (guard < 1024) : (guard += 1) {
        const hn = tree.resolveConst(cur) orelse return null;
        x += hn.rect.origin.x;
        y += rt.virtual_host.row_offsets.get(cur) orelse hn.rect.origin.y;
        if (tree.propOf(cur, .translate_x)) |v| x += v.f32_val;
        if (tree.propOf(cur, .translate_y)) |v| y += v.f32_val;
        const stuck = sticky.shift(tree, &rt.scroll, &rt.motions, cur);
        x += stuck.x;
        y += stuck.y;
        // A floating surface already stands in window coordinates.
        if ((hn.flags & HotNode.flag_portal) != 0 or hn.parent == none_slot) break;
        const pn = tree.hot.items[hn.parent];
        cur = MountId.init(hn.parent, pn.generation);
        if (pn.kindId() == .scroll) {
            x -= rt.scroll.getOffsetX(cur);
            y -= rt.scroll.getOffset(cur);
        }
    }
    return Rect.init(x, y, leaf.rect.size.width, leaf.rect.size.height);
}

pub fn overlayConfig(tree: *const ui.MountTree, mount: MountId) Overlay {
    return if (tree.propOf(mount, .overlay)) |v| v.overlay_val else .{};
}

fn anchorOf(tree: *const ui.MountTree, mount: MountId, kind: Overlay.Anchor) ?MountId {
    const hn = tree.resolveConst(mount) orelse return null;
    if (kind == .previous) {
        var slot = hn.prev_sibling;
        while (slot != none_slot) {
            const n = tree.hot.items[slot];
            if (n.isVisible() and (n.flags & HotNode.flag_portal) == 0) return MountId.init(slot, n.generation);
            slot = n.prev_sibling;
        }
    }
    if (hn.parent == none_slot) return null;
    return MountId.init(hn.parent, tree.hot.items[hn.parent].generation);
}

fn anchorRect(rt: anytype, mount: MountId, cfg: Overlay) ?Rect {
    return switch (cfg.anchor) {
        .center, .window => null,
        .point => Rect.init(cfg.x, cfg.y, 0, 0),
        .previous, .parent => windowRect(rt, anchorOf(&rt.host.tree, mount, cfg.anchor) orelse return null),
    };
}

const margin: f32 = 8;

/// Tell the layout how much room each anchored surface has. True when a limit
/// changed and the layout must run again.
pub fn limitOverlays(rt: anytype) !bool {
    var changed = false;
    const vh = rt.host.viewport.height;
    for (rt.portal_records.items) |rec| {
        const a = anchorRect(rt, rec.mount, rec.config) orelse {
            changed = try rt.host.layout.setFloatingLimits(&rt.host.tree, rec.mount, 0, @max(40, vh - margin * 2)) or changed;
            continue;
        };
        const gap: f32 = @floatFromInt(rec.config.gap);
        const room = switch (rec.config.side) {
            .left, .right => vh - margin * 2,
            .top, .bottom => @max(vh - margin - (a.bottom() + gap), a.origin.y - gap - margin),
        };
        changed = try rt.host.layout.setFloatingLimits(
            &rt.host.tree,
            rec.mount,
            if (rec.config.flags.match_width) a.size.width else 0,
            @max(40, @min(room, vh - margin * 2)),
        ) or changed;
    }
    return changed;
}

/// Put every floating surface where it belongs. Anchors move with scrolling,
/// so this runs every frame, not only after a layout.
pub fn placeOverlays(rt: anytype) void {
    const vp = Rect.init(0, 0, rt.host.viewport.width, rt.host.viewport.height);
    // Records are in opening order, so the menu a submenu hangs from is first.
    for (rt.portal_records.items) |rec| {
        const a = anchorRect(rt, rec.mount, rec.config);
        const hn = rt.host.tree.resolve(rec.mount) orelse continue;
        const size = hn.rect.size;
        const at: core.geometry.Point = if (a) |anchor|
            ui.floating.solve(anchor, size, vp, .{
                .side = rec.config.side,
                .alignment = rec.config.alignment,
                .gap = @floatFromInt(rec.config.gap),
                .viewport_margin = margin,
            }).rect.origin
        else if (rec.config.anchor == .window)
            windowEdge(rec.config, size, vp)
        else
            .init(@max(12, (vp.size.width - size.width) * 0.5), @max(12, (vp.size.height - size.height) * 0.5));
        if (at.x != hn.rect.origin.x or at.y != hn.rect.origin.y) {
            hn.rect.origin = at;
            rt.host.tree.dirty_summary.insert(.semantics);
        }
    }
}

fn windowEdge(cfg: Overlay, size: core.geometry.Size, vp: Rect) core.geometry.Point {
    const g: f32 = @floatFromInt(cfg.gap);
    const along = struct {
        fn f(alignment: ui.floating.Alignment, room: f32, len: f32, gap: f32) f32 {
            return switch (alignment) {
                .start => gap,
                .center => (room - len) * 0.5,
                .end => room - len - gap,
            };
        }
    }.f;
    return switch (cfg.side) {
        .top => .init(along(cfg.alignment, vp.size.width, size.width, g), g),
        .bottom => .init(along(cfg.alignment, vp.size.width, size.width, g), vp.size.height - size.height - g),
        .left => .init(g, along(cfg.alignment, vp.size.height, size.height, g)),
        .right => .init(vp.size.width - size.width - g, along(cfg.alignment, vp.size.height, size.height, g)),
    };
}

// ---- opening and closing ----

fn isShown(tree: *const ui.MountTree, mount: MountId) bool {
    var slot = mount.slot;
    if (!tree.isAlive(mount)) return false;
    while (slot != none_slot) {
        const n = tree.hot.items[slot];
        if (!n.isVisible()) return false;
        slot = n.parent;
    }
    return true;
}

fn policyOf(cfg: Overlay) ui.overlay.DismissPolicy {
    const f = cfg.flags;
    return .{
        .escape = f.escape and !f.passive,
        .outside_click = f.outside_click and !f.passive,
        .modal = f.modal and !f.passive,
        .chain = f.menu,
        .passive = f.passive,
    };
}

/// The floating surface a widget is in.
pub fn overlayOf(tree: *const ui.MountTree, mount: MountId) ?MountId {
    var slot = mount.slot;
    if (!tree.isAlive(mount)) return null;
    while (slot != none_slot) {
        const n = tree.hot.items[slot];
        if ((n.flags & HotNode.flag_portal) != 0) return MountId.init(slot, n.generation);
        slot = n.parent;
    }
    return null;
}

fn recordOf(rt: anytype, mount: MountId) ?*PortalRecord {
    for (rt.portal_records.items) |*r| if (r.mount.eql(mount)) return r;
    return null;
}

/// After a build: forget surfaces that went away, giving focus back to what
/// opened them, and take in new ones, moving focus into them.
pub fn syncPortalRecords(rt: anytype) void {
    const tree = &rt.host.tree;
    var give_back = MountId.invalid();
    var i = rt.portal_records.items.len;
    while (i > 0) {
        i -= 1;
        const rec = rt.portal_records.items[i];
        if (isShown(tree, rec.mount)) continue;
        _ = rt.host.overlays.close(rec.overlay_id);
        // Only focus that was inside what closed goes back: focus the user
        // has since put elsewhere, such as on a sibling menu item, stays.
        const now = rt.host.focus.current();
        const was_inside = !now.isValid() or !ui.focus.canFocus(tree, now) or rt.isDescendantOf(now, rec.mount);
        if (rec.config.flags.restore_focus and was_inside and rec.opener_focus.isValid() and tree.isAlive(rec.opener_focus)) give_back = rec.opener_focus;
        if (rec.state) |path| if (rt.widgets.map.getPtr(path)) |s| {
            s.open = false;
        };
        _ = rt.portal_records.orderedRemove(i);
    }
    if (give_back.isValid()) _ = rt.host.focus.setFocus(tree, give_back);

    // Parents before the surfaces that hang from them.
    var added = true;
    while (added) {
        added = false;
        for (tree.hot.items, 0..) |hn, slot| {
            if (!hn.isAlive() or (hn.flags & HotNode.flag_portal) == 0) continue;
            const mount = MountId.init(@intCast(slot), hn.generation);
            if (recordOf(rt, mount)) |rec| {
                rec.config = overlayConfig(tree, mount);
                rec.state = closingState(tree, mount);
                continue;
            }
            if (!isShown(tree, mount)) continue;
            if (hn.parent != none_slot) {
                if (overlayOf(tree, MountId.init(hn.parent, tree.hot.items[hn.parent].generation))) |outer| {
                    if (recordOf(rt, outer) == null) continue;
                }
            }
            const cfg = overlayConfig(tree, mount);
            const before = rt.host.focus.current();
            const oid = rt.host.overlays.push(mount, hn.rect, policyOf(cfg), ui.ids.FocusId.invalid(), ui.ids.OverlayId.invalid()) catch continue;
            rt.portal_records.append(rt.allocator, .{
                .mount = mount,
                .overlay_id = oid,
                .opener_focus = if (cfg.flags.takes_focus and !rt.isDescendantOf(before, mount)) before else MountId.invalid(),
                .config = cfg,
                .state = closingState(tree, mount),
            }) catch {
                _ = rt.host.overlays.close(oid);
                continue;
            };
            added = true;
            // A submenu that opened under the pointer leaves focus on its item.
            if (cfg.flags.takes_focus and !(cfg.flags.menu and rt.opened_by_hover)) {
                if (initialFocus(rt, mount) orelse firstFocus(rt, mount)) |f| {
                    _ = rt.host.focus.setFocus(tree, f);
                    if (!cfg.flags.menu or rt.last_input_key) rt.keyboard_focus_visible = true;
                    rt.pending_reveal_focus = true;
                }
            }
        }
    }
    rt.opened_by_hover = false;
    confineFocus(rt);
    syncActiveDescendant(rt);
}

fn closingState(tree: *const ui.MountTree, mount: MountId) ?ui.widget.PathId {
    const v = tree.propOf(mount, .on_dismiss) orelse return null;
    return if (v.intent.op == .close) v.intent.target else null;
}

fn confineFocus(rt: anytype) void {
    rt.host.focus.confine_to = MountId.invalid();
    var i = rt.portal_records.items.len;
    while (i > 0) {
        i -= 1;
        const rec = rt.portal_records.items[i];
        if (!rec.config.flags.takes_focus) continue;
        rt.host.focus.confine_to = rec.mount;
        return;
    }
}

/// The control a surface asked to give focus to when it opens (`focusFirst`),
/// or one inside it when it is a group.
fn initialFocus(rt: anytype, surface: MountId) ?MountId {
    const tree = &rt.host.tree;
    const want: u64 = @bitCast((tree.propOf(surface, .initial_focus) orelse return null).int_val);
    const found = findKeyed(tree, surface, want) orelse return null;
    return rt.findFirstFocusable(found);
}

fn findKeyed(tree: *const ui.MountTree, mount: MountId, hash: u64) ?MountId {
    const hn = tree.resolveConst(mount) orelse return null;
    if (tree.keyOf(mount).hashOf() == hash) return mount;
    var slot = hn.first_child;
    while (slot != none_slot) {
        const n = tree.hot.items[slot];
        // Surfaces hanging from this one keep their own controls.
        if ((n.flags & HotNode.flag_portal) == 0) {
            if (findKeyed(tree, MountId.init(slot, n.generation), hash)) |m| return m;
        }
        slot = n.next_sibling;
    }
    return null;
}

/// The selected control if there is one, else the first.
fn firstFocus(rt: anytype, root: MountId) ?MountId {
    const items = focusables(rt, root) catch return rt.findFirstFocusable(root);
    for (items) |m| {
        if ((rt.host.tree.resolveConst(m).?.flags & HotNode.flag_selected) != 0) return m;
    }
    return if (items.len > 0) items[0] else null;
}

/// A surface the app was asked to close but kept is still open: take presses
/// and Escape for it again.
pub fn restoreKept(rt: anytype) void {
    for (rt.portal_records.items) |*rec| {
        for (rt.host.overlays.entries.items) |e| {
            if (e.id.eql(rec.overlay_id)) break;
        } else {
            const hn = rt.host.tree.resolveConst(rec.mount) orelse continue;
            rec.overlay_id = rt.host.overlays.push(rec.mount, hn.rect, policyOf(rec.config), ui.ids.FocusId.invalid(), ui.ids.OverlayId.invalid()) catch continue;
        }
    }
}

/// Whether an open modal surface covers what the pointer is over.
pub fn blockedByModal(rt: anytype, target: MountId) bool {
    var i = rt.host.overlays.entries.items.len;
    while (i > 0) {
        i -= 1;
        const e = rt.host.overlays.entries.items[i];
        if (rt.isDescendantOf(target, e.mount)) return false;
        if (e.policy.modal) return true;
    }
    return false;
}

/// Close every open menu, the deepest first.
pub fn closeMenus(rt: anytype) !void {
    var guard: usize = 0;
    while (guard < 32) : (guard += 1) {
        const top = rt.host.overlays.top() orelse return;
        if (!top.policy.chain) return;
        _ = rt.host.overlays.close(top.id);
        _ = try rt.dispatchAction(top.mount, .dismiss);
    }
}

pub fn intentTag(event: ui.descriptor.HandlerEvent) ?ui.props.PropTag {
    return switch (event) {
        .activate => .on_activate,
        .secondary_activate => .on_secondary,
        .dismiss => .on_dismiss,
        .nav_up => .on_nav_up,
        .nav_down => .on_nav_down,
        .submit => .on_submit,
        .text_change => .on_text_change,
        else => null,
    };
}

/// Carry out what a node reacts to `event` with. False when it does not.
pub fn react(rt: anytype, mount: MountId, event: ui.descriptor.HandlerEvent) !bool {
    const v = rt.host.tree.propOf(mount, intentTag(event) orelse return false) orelse return false;
    try perform(rt, mount, v.intent);
    return true;
}

pub fn perform(rt: anytype, mount: MountId, in: Intent) anyerror!void {
    const w = &rt.widgets;
    switch (in.op) {
        .open => try w.setOpen(in.target, true),
        .close => try w.setOpen(in.target, false),
        .toggle => try w.setOpen(in.target, !w.get(in.target).open),
        .open_here => {
            const s = try w.ptr(in.target);
            s.x = rt.pointer.x;
            s.y = rt.pointer.y;
            s.open = true;
            w.changed = true;
        },
        .close_menus => try closeMenus(rt),
        .set_value => try w.setValue(in.target, in.arg),
        .add_value => try w.setValue(in.target, w.get(in.target).value +| in.arg),
        .close_toast => closeToast(rt, @intCast(in.arg)),
        .restart => {
            try w.setValue(in.target, 0);
            try w.setOpen(in.target, true);
        },
        .choose => {
            const field = rt.host.tree.findPath(in.target) orelse return;
            const from = if (mount.eql(field)) highlighted(rt) orelse mount else mount;
            if (!from.eql(field)) try rt.replaceFieldText(field, accessibleText(&rt.host.tree, from));
            _ = rt.host.focus.setFocus(&rt.host.tree, field);
            rt.updateImeFocusFlag();
            try w.setOpen(in.target, false);
        },
        // Only by dragging and keys, see `dragTo` and `navKey`.
        .resize_x, .resize_y, .thumb, .range_track, .resize_column => {},
        .select => try sendSelect(rt, mount, @intCast(@max(in.arg, 0)), if (rt.w9.shift) .extend else if (rt.w9.ctrl) .toggle else .replace),
        .window => windowDo(rt, @enumFromInt(@as(u8, @intCast(std.math.clamp(in.arg, 0, 255))))),
        // A link's address is its tooltip, as in GTK.
        .open_url => if (rt.host.tree.tipOf(mount)) |url| services.openLink(rt, url),
        .step_field => if (rt.host.tree.findPath(in.target)) |m| try rt.stepField(m, in.arg),
        .run_command => if (rt.host.tree.findPath(in.target)) |m| {
            if (rt.commands.palette_path != 0) try w.setOpen(rt.commands.palette_path, false);
            _ = try rt.runCommand(m);
        },
        .palette_query => if (rt.fields.getConst(mount)) |entry| {
            try rt.commands.setQuery(entry.field.text());
            try w.setValue(in.target, 0);
            w.changed = true;
        },
        .clear_field => if (rt.host.tree.findPath(in.target)) |m| {
            try rt.replaceFieldText(m, "");
            try rt.dispatchTextChange(m);
            _ = rt.host.focus.setFocus(&rt.host.tree, m);
            rt.updateImeFocusFlag();
        },
    }
    if (w.changed) rt.needs_paint = true;
}

/// The marked row of the surface in front.
fn highlighted(rt: anytype) ?MountId {
    const top = rt.host.overlays.top() orelse return null;
    return findHighlighted(&rt.host.tree, top.mount);
}

fn findHighlighted(tree: *const ui.MountTree, mount: MountId) ?MountId {
    const hn = tree.resolveConst(mount) orelse return null;
    if (tree.propOf(mount, .highlighted)) |v| if (v.bool_val) return mount;
    var slot = hn.first_child;
    while (slot != none_slot) {
        const n = tree.hot.items[slot];
        if (findHighlighted(tree, MountId.init(slot, n.generation))) |m| return m;
        slot = n.next_sibling;
    }
    return null;
}

/// A combobox keeps focus while its list is open; tell assistive technology
/// which option is marked, as the active descendant of the field.
pub fn syncActiveDescendant(rt: anytype) void {
    const tree = &rt.host.tree;
    const field = rt.host.focus.current();
    const np = tree.getPropsConst(field) orelse return;
    if (np.role != .combobox) return;
    const open = if (tree.propOf(field, .expanded)) |v| v.bool_val else false;
    const marked: MountId = if (open) highlighted(rt) orelse MountId.invalid() else MountId.invalid();
    if (!marked.eql(rt.host.focus.activeDescendant())) {
        rt.host.focus.setActiveDescendant(marked);
        rt.needs_paint = true;
    }
}

fn findSelected(tree: *const ui.MountTree, mount: MountId) ?MountId {
    const hn = tree.resolveConst(mount) orelse return null;
    if ((hn.flags & HotNode.flag_selected) != 0) return mount;
    var slot = hn.first_child;
    while (slot != none_slot) {
        const n = tree.hot.items[slot];
        if (findSelected(tree, MountId.init(slot, n.generation))) |m| return m;
        slot = n.next_sibling;
    }
    return null;
}

// ---- dividers ----

pub const Drag = struct {
    mount: MountId = MountId.invalid(),
    start: core.geometry.Point = .zero,
    size: f32 = 0,
};

/// A press on a divider starts resizing, one on a range slider moves a
/// thumb. True when it did.
pub fn dragStart(rt: anytype, mount: MountId, at: core.geometry.Point) !bool {
    const v = rt.host.tree.propOf(mount, .on_drag) orelse return false;
    switch (v.intent.op) {
        .thumb, .range_track => {
            const thumb = if (v.intent.op == .thumb) mount else nearestThumb(rt, mount, at) orelse return false;
            rt.divider = .{ .mount = thumb, .start = at };
            try moveThumb(rt, thumb, at);
            return true;
        },
        .resize_column => {
            const cell = rt.host.tree.resolveConst(parentOf(&rt.host.tree, mount) orelse return false) orelse return false;
            rt.divider = .{ .mount = mount, .start = at, .size = cell.rect.size.width };
            return true;
        },
        else => {},
    }
    rt.divider = .{ .mount = mount, .start = at, .size = sizeBefore(rt, mount, v.intent.op) orelse return false };
    return true;
}

pub fn dragTo(rt: anytype, at: core.geometry.Point) !void {
    const v = rt.host.tree.propOf(rt.divider.mount, .on_drag) orelse return;
    if (v.intent.op == .thumb) return moveThumb(rt, rt.divider.mount, at);
    if (v.intent.op == .resize_column) return resizeColumn(rt, rt.divider.mount, v.intent, rt.divider.size + at.x - rt.divider.start.x);
    const moved = if (v.intent.op == .resize_x) at.x - rt.divider.start.x else at.y - rt.divider.start.y;
    try resizeTo(rt, rt.divider.mount, v.intent, rt.divider.size + moved);
}

// ---- tables ----

/// Give the column whose edge `grip` is a new width, kept within its limits,
/// and tell the app.
fn resizeColumn(rt: anytype, grip: MountId, in: Intent, want: f32) !void {
    const tree = &rt.host.tree;
    const limits = ui.widget.unpackLimits(in.arg);
    const width = @round(std.math.clamp(want, limits.before, @max(limits.before, limits.after)));
    const had = rt.widgets.get(in.target);
    if (had.has_value and had.value == @as(i64, @intFromFloat(width))) return;
    try rt.widgets.setValue(in.target, @intFromFloat(width));
    rt.needs_paint = true;
    const act = rt.actions.get(.{ .mount = grip, .event = .value_change }) orelse return;
    // The grip's cell is the header's child at the column's place.
    const cell = parentOf(tree, grip) orelse return;
    const header = parentOf(tree, cell) orelse return;
    const column = childIndex(tree, header, cell) orelse return;
    rt.stats.actions_dispatched += 1;
    try rt.dispatchPayload(act, ui.widgets.ColumnWidth{ .column = @intCast(column), .width = width });
    _ = try rt.graph.flushBindings();
    if (rt.scheduler.hasDirty()) rt.needs_rebuild = false;
}

/// Send a row's `select` with how it was chosen.
fn sendSelect(rt: anytype, row: MountId, index: u32, mode: ui.widgets.SelectMode) !void {
    const act = rt.actions.get(.{ .mount = row, .event = .value_change }) orelse return;
    rt.stats.actions_dispatched += 1;
    try rt.dispatchPayload(act, ui.widgets.SelectEvent{ .index = index, .mode = mode });
    _ = try rt.graph.flushBindings();
    if (rt.scheduler.hasDirty()) rt.needs_rebuild = false;
    rt.needs_paint = true;
}

/// The row that sends `select`, at or around `m`.
fn selectRow(tree: *const ui.MountTree, m: MountId) ?struct { row: MountId, index: u32 } {
    var cur = m;
    var guard: usize = 0;
    while (guard < 8) : (guard += 1) {
        if (tree.propOf(cur, .on_activate)) |v| if (v.intent.op == .select) return .{ .row = cur, .index = @intCast(@max(v.intent.arg, 0)) };
        cur = parentOf(tree, cur) orelse return null;
    }
    return null;
}

fn multiSelect(tree: *const ui.MountTree, m: MountId) bool {
    var cur = m;
    while (parentOf(tree, cur)) |p| {
        if (tree.propOf(p, .multi_select)) |v| return v.bool_val;
        if ((tree.resolveConst(p).?.flags & HotNode.flag_portal) != 0) return false;
        cur = p;
    }
    return false;
}

/// The arrow keys and the rest of `navKey`, plus choosing rows as focus
/// moves: plain arrows choose the row reached, Shift stretches the choice to
/// it, Ctrl only moves. Ctrl+A chooses every row of a list that allows more
/// than one.
pub fn navKeyWith(rt: anytype, focused: MountId, ev: ui.input_router.KeyEvent) !bool {
    const tree = &rt.host.tree;
    if (ev.alt and !ev.ctrl and try moveKey(rt, focused, ev.code)) return true;
    if (ev.ctrl and ev.code == .key_a and multiSelect(tree, focused)) {
        const r = selectRow(tree, focused) orelse return false;
        try sendSelect(rt, r.row, r.index, .all);
        return true;
    }
    if (!try navKey(rt, focused, ev.code)) return false;
    const now = rt.host.focus.current();
    if (now.eql(focused) or ev.ctrl) return true;
    const r = selectRow(tree, now) orelse return true;
    try sendSelect(rt, r.row, r.index, if (ev.shift and multiSelect(tree, now)) .extend else .replace);
    return true;
}

// ---- dragging items between places ----

const drag_drop = ui.drag_drop;
const ZoneSpec = ui.widgets.ZoneSpec;

fn zoneSpec(tree: *const ui.MountTree, zone: MountId) ?ZoneSpec {
    return ZoneSpec.unpack((tree.propOf(zone, .drop_zone) orelse return null).int_val);
}

/// The drop zone `m` is an item of, and its place there: `m` or the
/// nearest node above it that is a child of a zone.
fn zoneItem(tree: *const ui.MountTree, m: MountId) ?struct { zone: MountId, item: MountId, index: u32 } {
    var cur = m;
    var guard: usize = 0;
    while (guard < 8) : (guard += 1) {
        const parent = parentOf(tree, cur) orelse return null;
        if (zoneSpec(tree, parent) != null) {
            return .{ .zone = parent, .item = cur, .index = @intCast(itemIndex(tree, parent, cur) orelse return null) };
        }
        if ((tree.resolveConst(cur).?.flags & HotNode.flag_portal) != 0) return null;
        cur = parent;
    }
    return null;
}

/// Place of `item` among the shown children of `zone`.
fn itemIndex(tree: *const ui.MountTree, zone: MountId, item: MountId) ?usize {
    var slot = (tree.resolveConst(zone) orelse return null).first_child;
    var i: usize = 0;
    while (slot != none_slot) {
        const n = tree.hot.items[slot];
        if (slot == item.slot) return i;
        if (n.isVisible() and !n.isExiting()) i += 1;
        slot = n.next_sibling;
    }
    return null;
}

fn itemCount(tree: *const ui.MountTree, zone: MountId) usize {
    var slot = (tree.resolveConst(zone) orelse return 0).first_child;
    var i: usize = 0;
    while (slot != none_slot) : (slot = tree.hot.items[slot].next_sibling) {
        const n = tree.hot.items[slot];
        if (n.isVisible() and !n.isExiting()) i += 1;
    }
    return i;
}

fn nthItem(tree: *const ui.MountTree, zone: MountId, index: usize) ?MountId {
    var slot = (tree.resolveConst(zone) orelse return null).first_child;
    var i: usize = 0;
    while (slot != none_slot) : (slot = tree.hot.items[slot].next_sibling) {
        const n = tree.hot.items[slot];
        if (!n.isVisible() or n.isExiting()) continue;
        if (i == index) return MountId.init(slot, n.generation);
        i += 1;
    }
    return null;
}

/// A press on an item of a drop zone may become a drag once it moves far
/// enough. Until then it is an ordinary press.
pub fn dragPress(rt: anytype, target: MountId, at: core.geometry.Point) void {
    const tree = &rt.host.tree;
    rt.w9.drag.reset();
    const zi = zoneItem(tree, target) orelse return;
    // Only a press on the item itself, not on a control inside it.
    if (!zi.item.eql(target)) return;
    const spec = zoneSpec(tree, zi.zone).?;
    const r = windowRect(rt, zi.item) orelse return;
    rt.w9.drag.beginPress(0, at, r.origin, .{ .type_id = @as(u32, spec.group) + 1, .source_mount = zi.item, .source_index = zi.index });
    rt.w9.drag_zone = zi.zone;
}

/// Places items of every zone of `group` can be dropped at: each item
/// stands for the stretch of its zone from halfway to the item before to
/// halfway to the item after, so gaps between items count too, and the room
/// after the last item stands for the end.
fn dropZones(rt: anytype, group: u16, out: *std.ArrayList(drag_drop.DropZone)) !void {
    const tree = &rt.host.tree;
    for (tree.hot.items, 0..) |hn, slot| {
        if (!hn.isAlive()) continue;
        const zone = MountId.init(@intCast(slot), hn.generation);
        const spec = zoneSpec(tree, zone) orelse continue;
        if (spec.group != group or !isShown(tree, zone)) continue;
        const box = windowRect(rt, zone) orelse continue;
        const across = spec.axis == .horizontal;
        const count = itemCount(tree, zone);
        var start = if (across) box.origin.x else box.origin.y;
        for (0..count) |i| {
            const r = windowRect(rt, nthItem(tree, zone, i).?) orelse continue;
            const end = if (i + 1 == count) (if (across) r.right() else r.bottom()) else blk: {
                const next = windowRect(rt, nthItem(tree, zone, i + 1).?) orelse r;
                break :blk if (across) (r.right() + next.origin.x) * 0.5 else (r.bottom() + next.origin.y) * 0.5;
            };
            const bounds = if (across) Rect.init(start, box.origin.y, @max(1, end - start), box.size.height) else Rect.init(box.origin.x, start, box.size.width, @max(1, end - start));
            try out.append(rt.allocator, .{ .mount = zone, .bounds = bounds, .accepts_type = @as(u32, group) + 1, .index = i, .axis = spec.axis });
            start = end;
        }
        // Past the last item, or anywhere in an empty zone: the end.
        const far = if (across) box.right() else box.bottom();
        if (far > start) {
            const tail = if (across) Rect.init(start, box.origin.y, far - start, box.size.height) else Rect.init(box.origin.x, start, box.size.width, far - start);
            try out.append(rt.allocator, .{ .mount = zone, .bounds = tail, .accepts_type = @as(u32, group) + 1, .index = count, .axis = spec.axis });
        }
    }
}

/// A pointer move while an item is pressed or dragged. True when the drag
/// owns the move.
pub fn dragMove(rt: anytype, at: core.geometry.Point) !bool {
    const d = &rt.w9.drag;
    if (!d.isActive()) return false;
    const tree = &rt.host.tree;
    const p = d.payload.?;
    if (!tree.isAlive(p.source_mount)) {
        d.reset();
        return false;
    }
    var zones: std.ArrayList(drag_drop.DropZone) = .empty;
    defer zones.deinit(rt.allocator);
    try dropZones(rt, @intCast(p.type_id - 1), &zones);
    const was_dragging = d.isDragging();
    const out = d.updateMove(0, at, Rect.init(0, 0, rt.host.viewport.width, rt.host.viewport.height), zones.items);
    if (out == .none) return was_dragging;
    if (out == .started) {
        // A drag, not a click: the press no longer counts.
        rt.host.input.releaseCapture();
        rt.host.input.press.cancel();
        hideTip(rt);
        try announceItem(rt, "Dragging", p.source_mount);
    }
    if (d.active_target) |t| {
        rt.w9.drop_zone = t.mount;
        rt.w9.drop_index = @intCast(@min(t.index, itemCount(tree, t.mount)));
    } else rt.w9.drop_zone = MountId.invalid();
    rt.needs_paint = true;
    return true;
}

/// The pointer was released. True when it ended a drag, which then owns
/// the release: no click follows.
pub fn dragRelease(rt: anytype) !bool {
    const d = &rt.w9.drag;
    if (!d.isActive()) return false;
    const dragging = d.isDragging();
    const source = d.payload.?.source_mount;
    const from = d.payload.?.source_index;
    _ = d.release(0);
    if (!dragging) return false;
    rt.needs_paint = true;
    defer rt.w9.drop_zone = MountId.invalid();
    if (!rt.w9.drop_zone.isValid() or !rt.host.tree.isAlive(rt.w9.drag_zone)) return true;
    try moveItem(rt, source, rt.w9.drag_zone, @intCast(from), rt.w9.drop_zone, rt.w9.drop_index);
    return true;
}

/// Escape while dragging puts the item back. True when there was a drag.
pub fn dragCancel(rt: anytype) !bool {
    const d = &rt.w9.drag;
    if (!d.isDragging()) return false;
    const source = d.payload.?.source_mount;
    _ = d.cancel();
    rt.w9.drop_zone = MountId.invalid();
    rt.needs_paint = true;
    try announceItem(rt, "Put back", source);
    return true;
}

/// Send the move of the item at `from` in `src` to before place `raw_to`
/// of `dst`, counted with the item still where it was.
fn moveItem(rt: anytype, item: MountId, src: MountId, from: u32, dst: MountId, raw_to: u32) !void {
    const tree = &rt.host.tree;
    const a = zoneSpec(tree, src) orelse return;
    const b = zoneSpec(tree, dst) orelse return;
    const same = src.eql(dst);
    const to: u32 = if (same) @intCast(drag_drop.settledIndex(from, raw_to)) else raw_to;
    if (same and to == from) return;
    // The zone it lands in says what to do; else the one it left.
    const act = rt.actions.get(.{ .mount = dst, .event = .value_change }) orelse rt.actions.get(.{ .mount = src, .event = .value_change }) orelse return;
    const key = tree.keyOf(item);
    rt.stats.actions_dispatched += 1;
    try rt.dispatchPayload(act, ui.widgets.DropMove{ .from_list = a.id, .from = from, .to_list = b.id, .to = to });
    _ = try rt.graph.flushBindings();
    if (rt.scheduler.hasDirty()) rt.needs_rebuild = false;
    rt.needs_paint = true;
    // Keep focus on the item in its new place, found again by its key.
    if (tree.isAlive(rt.host.focus.current()) and rt.host.focus.current().eql(item)) rt.handle().focus(key);
    var buf: [64]u8 = undefined;
    const said = std.fmt.bufPrint(&buf, "Moved to place {d} of {d}", .{ to + 1, itemCount(tree, dst) + @intFromBool(!same) }) catch "Moved";
    try rt.queueAnnouncement(said, false);
}

fn announceItem(rt: anytype, what: []const u8, item: MountId) !void {
    var buf: [160]u8 = undefined;
    const name = accessibleText(&rt.host.tree, item);
    try rt.queueAnnouncement(std.fmt.bufPrint(&buf, "{s} {s}", .{ what, name }) catch what, false);
}

/// Alt and an arrow key along a drop zone move the focused item one place;
/// Alt and an arrow across it, to the zone beside, in the same group.
fn moveKey(rt: anytype, focused: MountId, code: ui.input_router.KeyCode) !bool {
    const tree = &rt.host.tree;
    const zi = zoneItem(tree, focused) orelse return false;
    const spec = zoneSpec(tree, zi.zone).?;
    const across = spec.axis == .horizontal;
    const dir: i32 = switch (code) {
        .arrow_up => if (across) return otherZone(rt, zi.zone, zi.item, zi.index, spec, -1) else -1,
        .arrow_down => if (across) return otherZone(rt, zi.zone, zi.item, zi.index, spec, 1) else 1,
        .arrow_left => if (across) -1 else return otherZone(rt, zi.zone, zi.item, zi.index, spec, -1),
        .arrow_right => if (across) 1 else return otherZone(rt, zi.zone, zi.item, zi.index, spec, 1),
        else => return false,
    };
    const count = itemCount(tree, zi.zone);
    const want = @as(i64, zi.index) + dir;
    if (want < 0 or want >= count) return true;
    // Before the place it moves to, counted with the item still there.
    const raw: u32 = @intCast(if (dir > 0) want + 1 else want);
    try moveItem(rt, zi.item, zi.zone, zi.index, zi.zone, raw);
    return true;
}

fn otherZone(rt: anytype, zone: MountId, item: MountId, index: u32, spec: ZoneSpec, dir: i32) !bool {
    const tree = &rt.host.tree;
    // Zones of the group in the order they are in the tree.
    var prev: ?MountId = null;
    var found = false;
    var next: ?MountId = null;
    for (tree.hot.items, 0..) |hn, slot| {
        if (!hn.isAlive()) continue;
        const m = MountId.init(@intCast(slot), hn.generation);
        const s = zoneSpec(tree, m) orelse continue;
        if (s.group != spec.group or !isShown(tree, m)) continue;
        if (m.eql(zone)) {
            found = true;
            continue;
        }
        if (!found) prev = m else if (next == null) next = m;
    }
    const to = (if (dir < 0) prev else next) orelse return true;
    try moveItem(rt, item, zone, index, to, @intCast(@min(index, itemCount(tree, to))));
    return true;
}

/// The line where a dragged item would land, and a faint copy of the item
/// under the pointer.
pub fn paintDrop(rt: anytype, ec: *const scene_prep.EmitContext, snap: *scene.snapshot.SceneSnapshot) !void {
    const d = &rt.w9.drag;
    if (!d.isDragging()) return;
    const tree = &rt.host.tree;
    const source = d.payload.?.source_mount;
    const palette = scene_prep.paletteFor(ec, source);
    const t = snap.transforms.root_id;
    if (windowRect(rt, source)) |r| {
        const at = d.previewOrigin();
        const ghost = scene.geometry.Rect.init(at.x, at.y, r.size.width, r.size.height);
        try snap.paint.emitRoundedRect(t, snap.clips.root_id, snap.effects.root_id, .{ .rect = ghost, .radii = scene.geometry.CornerRadii.uniform(6) }, scene_prep.encodeForTarget(palette.surface_raised.scaleAlpha(0.7), ec.target_is_srgb), MountId.invalid());
    }
    const zone = rt.w9.drop_zone;
    if (!zone.isValid()) return;
    const spec = zoneSpec(tree, zone) orelse return;
    const box = windowRect(rt, zone) orelse return;
    const count = itemCount(tree, zone);
    const across = spec.axis == .horizontal;
    // Halfway between the items it falls between, or at an end.
    const pos: f32 = if (count == 0)
        (if (across) box.origin.x + 2 else box.origin.y + 2)
    else if (rt.w9.drop_index >= count) blk: {
        const r = windowRect(rt, nthItem(tree, zone, count - 1).?) orelse return;
        break :blk if (across) r.right() else r.bottom();
    } else blk: {
        const r = windowRect(rt, nthItem(tree, zone, rt.w9.drop_index).?) orelse return;
        if (rt.w9.drop_index == 0) break :blk if (across) r.origin.x else r.origin.y;
        const before = windowRect(rt, nthItem(tree, zone, rt.w9.drop_index - 1).?) orelse r;
        break :blk if (across) (before.right() + r.origin.x) * 0.5 else (before.bottom() + r.origin.y) * 0.5;
    };
    const line = if (across) scene.geometry.Rect.init(pos - 1, box.origin.y, 2, box.size.height) else scene.geometry.Rect.init(box.origin.x, pos - 1, box.size.width, 2);
    try snap.paint.emitRoundedRect(t, snap.clips.root_id, snap.effects.root_id, .{ .rect = line, .radii = scene.geometry.CornerRadii.uniform(1) }, scene_prep.encodeForTarget(palette.primary_bg, ec.target_is_srgb), MountId.invalid());
}

// ---- window chrome ----

const Chrome = ui.widget.Chrome;

/// Do to the window what a title bar control stands for.
pub fn windowDo(rt: anytype, what: Chrome) void {
    const w = rt.w9.window orelse return;
    switch (what) {
        .none, .drag => {},
        .minimize => w.vtable.setMode(w.ctx, .minimized),
        .maximize => w.vtable.setMode(w.ctx, if (w.vtable.mode(w.ctx) == .maximized) .normal else .maximized),
        .close => w.vtable.close(w.ctx),
    }
}

/// Room at the window's border where a press resizes a window that draws
/// its own frame.
const edge_px: f32 = 6;

/// The edge or corner of the window `at` is on, when the app draws the frame
/// and the window is neither maximised nor full screen.
fn resizeEdge(rt: anytype, at: core.geometry.Point) ?@import("../os/root.zig").ResizeEdge {
    const w = rt.w9.window orelse return null;
    if (!w.vtable.drawsFrame(w.ctx) or w.vtable.mode(w.ctx) != .normal) return null;
    const vw = rt.host.viewport.width;
    const vh = rt.host.viewport.height;
    const left = at.x < edge_px;
    const right = at.x >= vw - edge_px;
    const top = at.y < edge_px;
    const bottom = at.y >= vh - edge_px;
    if (top and left) return .top_left;
    if (top and right) return .top_right;
    if (bottom and left) return .bottom_left;
    if (bottom and right) return .bottom_right;
    if (top) return .top;
    if (bottom) return .bottom;
    if (left) return .left;
    if (right) return .right;
    return null;
}

/// The cursor over a resize edge of a window that draws its own frame.
pub fn edgeCursor(rt: anytype) ?ui.props.CursorShape {
    return switch (resizeEdge(rt, rt.pointer) orelse return null) {
        .top, .bottom => .ns_resize,
        .left, .right => .ew_resize,
        .top_left, .bottom_right => .nwse_resize,
        .top_right, .bottom_left => .nesw_resize,
    };
}

/// The drag region `hit` is in: the nearest node above with `window_drag`,
/// unless a control comes first, which keeps its press.
fn dragRegion(tree: *const ui.MountTree, hit: MountId) bool {
    var cur = hit;
    var guard: usize = 0;
    while (guard < 64) : (guard += 1) {
        if (tree.propOf(cur, .window_chrome)) |v| return v.u32_val == @backingInt(Chrome.drag);
        if (tree.getPropsConst(cur)) |np| if (np.actionable) return false;
        cur = parentOf(tree, cur) orelse return false;
    }
    return false;
}

/// A press on the window's frame drawn by the view: an edge resizes, a drag
/// region moves, a double click there maximises or restores, a right click
/// shows the window menu. True when it took the press.
pub fn chromePress(rt: anytype, hit: MountId, ev: ui.input_router.PointerEvent) !bool {
    const w = rt.w9.window orelse return false;
    const at = ev.position;
    const button = ev.button;
    const left = button == ui.input_router.PointerButton.left;
    if (left) if (resizeEdge(rt, at)) |edge| {
        releasePress(rt);
        w.vtable.startResize(w.ctx, edge);
        return true;
    };
    if (!hit.isValid() or !dragRegion(&rt.host.tree, hit)) return false;
    releasePress(rt);
    if (button == ui.input_router.PointerButton.right) {
        w.vtable.showMenu(w.ctx, at);
    } else if (left) {
        // The window manager takes the first press for the move, so no
        // click is counted: tell a double click by time and place.
        const last = rt.w9.chrome_press;
        const twice = last.at_ns != 0 and ev.timestamp_ns - last.at_ns <= 400 * ms and
            @abs(at.x - last.pos.x) <= 4 and @abs(at.y - last.pos.y) <= 4;
        rt.w9.chrome_press = if (twice) .{} else .{ .at_ns = @max(ev.timestamp_ns, 1), .pos = at };
        if (twice) windowDo(rt, .maximize) else w.vtable.startMove(w.ctx);
    }
    return true;
}

fn releasePress(rt: anytype) void {
    rt.host.input.releaseCapture();
    rt.host.input.press.cancel();
}

// ---- range sliders ----

const Limits = struct { value: f32 = 0, min: f32 = 0, max: f32 = 1, step: f32 = 0 };

fn limitsOf(tree: *const ui.MountTree, m: MountId) Limits {
    var l: Limits = .{};
    if (tree.propOf(m, .slider_value)) |v| l.value = v.f32_val;
    if (tree.propOf(m, .slider_min)) |v| l.min = v.f32_val;
    if (tree.propOf(m, .slider_max)) |v| l.max = v.f32_val;
    if (tree.propOf(m, .slider_step)) |v| l.step = v.f32_val;
    return l;
}

fn parentOf(tree: *const ui.MountTree, m: MountId) ?MountId {
    const hn = tree.resolveConst(m) orelse return null;
    if (hn.parent == none_slot) return null;
    return MountId.init(hn.parent, tree.hot.items[hn.parent].generation);
}

/// The other thumb of the range slider `thumb` is on.
fn otherThumb(tree: *const ui.MountTree, thumb: MountId) ?MountId {
    const box = parentOf(tree, thumb) orelse return null;
    var slot = tree.resolveConst(box).?.first_child;
    while (slot != none_slot) {
        const n = tree.hot.items[slot];
        const m = MountId.init(slot, n.generation);
        if (!m.eql(thumb)) if (tree.propOf(m, .on_drag)) |v| if (v.intent.op == .thumb) return m;
        slot = n.next_sibling;
    }
    return null;
}

/// The thumb whose middle is nearer to where the track was pressed.
fn nearestThumb(rt: anytype, box: MountId, at: core.geometry.Point) ?MountId {
    const tree = &rt.host.tree;
    var best: ?MountId = null;
    var best_d: f32 = std.math.inf(f32);
    // The thumbs are in the row inside the slider.
    const line = (tree.resolveConst(box) orelse return null).first_child;
    if (line == none_slot) return null;
    var slot = tree.hot.items[line].first_child;
    while (slot != none_slot) {
        const n = tree.hot.items[slot];
        const m = MountId.init(slot, n.generation);
        if (tree.propOf(m, .on_drag)) |v| if (v.intent.op == .thumb) {
            const r = windowRect(rt, m) orelse continue;
            const d = @abs(r.origin.x + r.size.width * 0.5 - at.x);
            // Thumbs at the same place: the pointer's side of them decides.
            if (d < best_d or (d == best_d and at.x > r.origin.x + r.size.width * 0.5)) {
                best_d = d;
                best = m;
            }
        };
        slot = n.next_sibling;
    }
    return best;
}

/// Put a range slider's thumb where the pointer is along its track.
fn moveThumb(rt: anytype, thumb: MountId, at: core.geometry.Point) !void {
    const tree = &rt.host.tree;
    if (!(tree.resolveConst(thumb) orelse return).isEnabled()) return;
    const box = parentOf(tree, thumb) orelse return;
    const r = windowRect(rt, box) orelse return;
    const which: f32 = @floatFromInt((tree.propOf(thumb, .on_drag) orelse return).intent.arg);
    const size = ui.widgets.thumb_size;
    const whole = limitsOf(tree, box);
    // Each thumb moves along the width the two of them leave.
    const room = @max(r.size.width - size * 2, 1);
    const t = std.math.clamp((at.x - r.origin.x - size * 0.5 - size * which) / room, 0, 1);
    try setThumb(rt, thumb, whole.min + t * (whole.max - whole.min));
}

/// Move a thumb to `want`, kept on its step and inside what the other thumb
/// leaves it, and send both ends to the app.
fn setThumb(rt: anytype, thumb: MountId, want: f32) !void {
    const tree = &rt.host.tree;
    const box = parentOf(tree, thumb) orelse return;
    const whole = limitsOf(tree, box);
    const own = limitsOf(tree, thumb);
    var v = want;
    if (whole.step > 0 and std.math.isFinite(whole.step)) v = whole.min + @round((v - whole.min) / whole.step) * whole.step;
    v = std.math.clamp(v, own.min, own.max);
    if (@abs(v - own.value) < 1e-6) return;
    // Keep the new value until the app's next build, so moves before it
    // compare against where the thumb now is.
    if (tree.getProps(thumb)) |np| for (np.items.items) |*p| if (p.tag == .slider_value) {
        p.value = .{ .f32_val = v };
    };
    ui.invalidation.markDirty(tree, thumb, ui.props.PropTag.slider_value.dirtyMask());
    rt.needs_paint = true;
    const act = rt.actions.get(.{ .mount = thumb, .event = .value_change }) orelse return;
    const other = if (otherThumb(tree, thumb)) |o| limitsOf(tree, o).value else v;
    const low = tree.propOf(thumb, .on_drag).?.intent.arg == 0;
    rt.stats.actions_dispatched += 1;
    try rt.dispatchPayload(act, ui.widgets.Range{ .low = if (low) v else other, .high = if (low) other else v });
    _ = try rt.graph.flushBindings();
    if (rt.scheduler.hasDirty()) rt.needs_rebuild = false;
}

/// Arrow, page, Home and End keys on a range slider's thumb.
fn thumbKey(rt: anytype, thumb: MountId, code: ui.input_router.KeyCode) !bool {
    const tree = &rt.host.tree;
    const box = parentOf(tree, thumb) orelse return false;
    const whole = limitsOf(tree, box);
    const own = limitsOf(tree, thumb);
    const step = if (whole.step > 0) whole.step else (whole.max - whole.min) * 0.05;
    const want = switch (code) {
        .arrow_left, .arrow_down => own.value - step,
        .arrow_right, .arrow_up => own.value + step,
        .page_down => own.value - step * 10,
        .page_up => own.value + step * 10,
        .home => own.min,
        .end => own.max,
        else => return false,
    };
    rt.keyboard_focus_visible = true;
    try setThumb(rt, thumb, want);
    return true;
}

fn sizeBefore(rt: anytype, divider: MountId, op: Intent.Op) ?f32 {
    const m = anchorOf(&rt.host.tree, divider, .previous) orelse return null;
    const s = (rt.host.tree.resolveConst(m) orelse return null).rect.size;
    return if (op == .resize_x) s.width else s.height;
}

fn resizeTo(rt: anytype, divider: MountId, in: Intent, want: f32) !void {
    const tree = &rt.host.tree;
    const hn = tree.resolveConst(divider) orelse return;
    if (hn.parent == none_slot) return;
    const box = tree.hot.items[hn.parent].rect.size;
    const total = if (in.op == .resize_x) box.width - hn.rect.size.width else box.height - hn.rect.size.height;
    const least = ui.widget.unpackLimits(in.arg);
    const size = @max(least.before, @min(want, total - least.after));
    try rt.widgets.setValue(in.target, @intFromFloat(@round(size)));
    rt.needs_paint = true;
}

// ---- keys ----

fn navContainer(tree: *const ui.MountTree, from: MountId) ?struct { mount: MountId, nav: ui.widget.Nav } {
    var slot = from.slot;
    if (!tree.isAlive(from)) return null;
    while (slot != none_slot) {
        const n = tree.hot.items[slot];
        const m = MountId.init(slot, n.generation);
        if (!m.eql(from)) {
            if (tree.propOf(m, .nav)) |v| if (v.nav_val != .none) return .{ .mount = m, .nav = v.nav_val };
        }
        if ((n.flags & HotNode.flag_portal) != 0) return null;
        slot = n.parent;
    }
    return null;
}

/// Focusable controls under `root` in order, without those inside floating
/// surfaces hanging from it. Valid until the next call.
fn focusables(rt: anytype, root: MountId) ![]const MountId {
    rt.focus_scratch.clearRetainingCapacity();
    try collect(rt, root, true);
    return rt.focus_scratch.items;
}

fn collect(rt: anytype, mount: MountId, is_root: bool) !void {
    const tree = &rt.host.tree;
    const hn = tree.resolveConst(mount) orelse return;
    if (!hn.isVisible() or (!is_root and (hn.flags & HotNode.flag_portal) != 0)) return;
    if (ui.focus.canFocus(tree, mount)) try rt.focus_scratch.append(rt.allocator, mount);
    var slot = hn.first_child;
    while (slot != none_slot) {
        const n = tree.hot.items[slot];
        try collect(rt, MountId.init(slot, n.generation), false);
        slot = n.next_sibling;
    }
}

fn focusByKey(rt: anytype, m: MountId) void {
    if (!rt.host.focus.setFocus(&rt.host.tree, m)) return;
    rt.keyboard_focus_visible = true;
    rt.pending_reveal_focus = true;
    rt.updateImeFocusFlag();
    rt.needs_paint = true;
}

/// Arrow keys, Home and End inside a menu, list, toolbar or radio group.
pub fn navKey(rt: anytype, focused: MountId, code: ui.input_router.KeyCode) !bool {
    const tree = &rt.host.tree;
    if (tree.propOf(focused, .on_drag)) |v| {
        if (v.intent.op == .thumb) return thumbKey(rt, focused, code);
        if (v.intent.op == .range_track) return false;
        if (v.intent.op == .resize_column) {
            const by: f32 = switch (code) {
                .arrow_left => -16,
                .arrow_right => 16,
                else => return false,
            };
            const cell = tree.resolveConst(parentOf(tree, focused) orelse return false) orelse return false;
            try resizeColumn(rt, focused, v.intent, cell.rect.size.width + by);
            return true;
        }
        const across = v.intent.op == .resize_x;
        const by: f32 = switch (code) {
            .arrow_left => if (across) -16 else return false,
            .arrow_right => if (across) 16 else return false,
            .arrow_up => if (across) return false else -16,
            .arrow_down => if (across) return false else 16,
            else => return false,
        };
        try resizeTo(rt, focused, v.intent, (sizeBefore(rt, focused, v.intent.op) orelse return false) + by);
        return true;
    }
    if (tree.propOf(focused, .expanded)) |exp| if (tree.propOf(focused, .on_expand) orelse tree.propOf(focused, .on_activate)) |v| {
        const open = exp.bool_val;
        if (tree.propOf(focused, .on_hover) != null) {
            // A menu button or select opens downwards.
            if (code == .arrow_down and !open and overlayOf(tree, focused) == null) {
                try perform(rt, focused, .{ .op = .open, .target = v.intent.target });
                return true;
            }
        } else if (code == .arrow_right and !open or code == .arrow_left and open) {
            try perform(rt, focused, v.intent);
            return true;
        }
    };
    const box = navContainer(tree, focused) orelse return false;
    if (code == .arrow_left and tree.getPropsConst(focused).?.role == .tree_item) {
        // From a leaf or closed item to the item it is under.
        var slot = tree.resolveConst(focused).?.parent;
        while (slot != none_slot and slot != box.mount.slot) {
            const n = tree.hot.items[slot];
            const before = n.prev_sibling;
            if (before != none_slot) {
                const m = MountId.init(before, tree.hot.items[before].generation);
                if (tree.getPropsConst(m)) |np| if (np.role == .tree_item) {
                    focusByKey(rt, m);
                    return true;
                };
            }
            slot = n.parent;
        }
        return true;
    }
    const surface = overlayOf(tree, focused);
    const in_menu = if (surface) |s| if (recordOf(rt, s)) |r| r.config.flags.menu else false else false;

    if (in_menu) switch (code) {
        .arrow_right => {
            if (tree.propOf(focused, .on_hover)) |v| {
                if (rt.widgets.get(v.intent.target).open) {
                    // Already open under the pointer: step into it.
                    const top = rt.host.overlays.top() orelse return true;
                    if (firstFocus(rt, top.mount)) |f| focusByKey(rt, f);
                } else try perform(rt, focused, v.intent);
                return true;
            }
            return moveMenuBar(rt, 1);
        },
        .arrow_left => {
            const rec = recordOf(rt, surface.?).?;
            for (rt.portal_records.items) |r| {
                if (r.mount.eql(rec.mount)) break;
                // There is a menu under this one, so this is a submenu.
                if (r.config.flags.menu) {
                    _ = rt.host.overlays.close(rec.overlay_id);
                    _ = try rt.dispatchAction(rec.mount, .dismiss);
                    return true;
                }
            }
            return moveMenuBar(rt, -1);
        },
        else => {},
    };

    if (tree.resolveConst(box.mount).?.kindId() == .virtual_list) {
        if (try listKey(rt, box.mount, focused, code)) return true;
    }

    const step: isize = switch (code) {
        .arrow_up => if (box.nav == .horizontal) return false else -1,
        .arrow_down => if (box.nav == .horizontal) return false else 1,
        .arrow_left => if (box.nav == .vertical) return false else -1,
        .arrow_right => if (box.nav == .vertical) return false else 1,
        .home, .end => 0,
        else => return false,
    };
    const items = try focusables(rt, box.mount);
    if (items.len == 0) return false;
    const at: isize = for (items, 0..) |m, i| {
        if (m.eql(focused)) break @intCast(i);
    } else 0;
    // Up and down in a grid move by a row: to the nearest control that is
    // level with the one a line away.
    const target = if (code == .home)
        items[0]
    else if (code == .end)
        items[items.len - 1]
    else if (box.nav == .both and (code == .arrow_up or code == .arrow_down))
        nearestInRow(rt, items, focused, step) orelse return true
    else
        items[
            @intCast(if (tree.resolveConst(box.mount).?.kindId() == .virtual_list)
                // Rows past the edge are not built yet, so the ends do not meet.
                std.math.clamp(at + step, 0, @as(isize, @intCast(items.len - 1)))
            else
                @mod(at + step, @as(isize, @intCast(items.len))))
        ];
    focusByKey(rt, target);
    // In a radio group the arrow keys choose as they go.
    if (tree.propOf(box.mount, .roving)) |r| if (ui.widget.Roving.fromInt(r.u32_val).choose and !target.eql(focused)) {
        _ = try rt.dispatchAction(target, .activate);
    };
    return true;
}

/// Up, Down, Home, End and the page keys in a list that builds only the rows
/// in sight: the row wanted may not exist yet, so scroll to it, build it, then
/// focus it. False for keys it does not handle.
fn listKey(rt: anytype, list: MountId, focused: MountId, code: ui.input_router.KeyCode) !bool {
    const tree = &rt.host.tree;
    const vl = for (rt.virtual_host.lists.items) |*e| {
        if (e.mount.eql(list)) break e;
    } else return false;
    if (vl.item_count == 0) return false;
    // The row holding focus is the list's child at that place among the built ones.
    var row = focused;
    while (tree.resolveConst(row)) |hn| {
        if (hn.parent == list.slot) break;
        if (hn.parent == none_slot) return false;
        row = MountId.init(hn.parent, tree.hot.items[hn.parent].generation);
    } else return false;
    const at = vl.last_start + (childIndex(tree, list, row) orelse return false);
    const view_h = tree.resolveConst(list).?.rect.size.height;
    const page: usize = @max(1, @as(usize, @intFromFloat(@floor(view_h / @max(vl.row_height, 1)))) -| 1);
    const last = vl.item_count - 1;
    const want: usize = switch (code) {
        .arrow_up => at -| 1,
        .arrow_down => @min(at + 1, last),
        .page_up => at -| page,
        .page_down => @min(at + page, last),
        .home => 0,
        .end => last,
        else => return false,
    };
    if (want < vl.last_start or want >= vl.last_end) {
        // Put the row at the edge it is coming in from, then build that range now.
        const top = rowOffset(rt, vl, want);
        const bottom = rowOffset(rt, vl, want + 1);
        const y = if (want > at) bottom - view_h else top;
        _ = try rt.scroll.setOffsetClamped(tree, &rt.motions, list, y);
        try rt.syncVirtualLists();
    }
    if (want < vl.last_start or want >= vl.last_end) return true;
    const target = childAt(tree, list, want - vl.last_start) orelse return true;
    focusByKey(rt, rt.findFirstFocusable(target) orelse return true);
    return true;
}

/// The row of a list that builds only what is in sight holding `target`, with
/// its index and where its edges are in the list's content.
fn listRow(rt: anytype, target: MountId) ?struct { list: MountId, top: f32, bottom: f32 } {
    const tree = &rt.host.tree;
    var row = target;
    while (tree.resolveConst(row)) |hn| {
        if (hn.parent == none_slot or (hn.flags & HotNode.flag_portal) != 0) return null;
        const pn = tree.hot.items[hn.parent];
        const parent = MountId.init(hn.parent, pn.generation);
        if (pn.kindId() == .virtual_list) {
            const vl = for (rt.virtual_host.lists.items) |*e| {
                if (e.mount.eql(parent)) break e;
            } else return null;
            const at = vl.last_start + (childIndex(tree, parent, row) orelse return null);
            const pad = @import("virtual_host.zig").readPaddingInsets(tree, parent).top;
            return .{ .list = parent, .top = rowOffset(rt, vl, at) + pad, .bottom = rowOffset(rt, vl, at + 1) + pad };
        }
        row = parent;
    }
    return null;
}

/// Whether the row holding `target` is within its list's view; null when
/// `target` is in no list that builds only what is in sight.
pub fn rowInView(rt: anytype, target: MountId) ?struct { list: MountId, visible: bool } {
    const r = listRow(rt, target) orelse return null;
    const view_h = rt.host.tree.resolveConst(r.list).?.rect.size.height;
    const now = rt.scroll.getOffset(r.list);
    return .{ .list = r.list, .visible = r.bottom > now + 0.5 and r.top < now + view_h - 0.5 };
}

/// Scroll a list that builds only the rows in sight so that the row holding
/// `target` shows. Its rows are laid out from the first one built, so the
/// general reveal, which goes by layout, would aim at the wrong place.
/// Returns the list, for revealing it in turn, and whether it scrolled; null
/// when `target` is in no such list.
pub fn revealInList(rt: anytype, target: MountId) !?struct { list: MountId, moved: bool } {
    const r = listRow(rt, target) orelse return null;
    const view_h = rt.host.tree.resolveConst(r.list).?.rect.size.height;
    const now = rt.scroll.getOffset(r.list);
    const want = if (r.top < now) r.top else if (r.bottom > now + view_h) r.bottom - view_h else now;
    const moved = @abs(want - now) >= 0.01;
    if (moved) {
        _ = try rt.scroll.setOffsetClamped(&rt.host.tree, &rt.motions, r.list, want);
        rt.needs_paint = true;
    }
    return .{ .list = r.list, .moved = moved };
}

fn rowOffset(rt: anytype, vl: anytype, index: usize) f32 {
    if (vl.has_variable_heights) if (rt.virtual_host.fenwicks.getPtr(vl.mount)) |fh| return @floatCast(fh.prefixSum(index));
    return @as(f32, @floatFromInt(index)) * vl.row_height;
}

fn childIndex(tree: *const ui.MountTree, parent: MountId, child: MountId) ?usize {
    var slot = (tree.resolveConst(parent) orelse return null).first_child;
    var i: usize = 0;
    while (slot != none_slot) : (i += 1) {
        if (slot == child.slot) return i;
        slot = tree.hot.items[slot].next_sibling;
    }
    return null;
}

fn childAt(tree: *const ui.MountTree, parent: MountId, index: usize) ?MountId {
    var slot = (tree.resolveConst(parent) orelse return null).first_child;
    var i: usize = 0;
    while (slot != none_slot) : (i += 1) {
        if (i == index) return MountId.init(slot, tree.hot.items[slot].generation);
        slot = tree.hot.items[slot].next_sibling;
    }
    return null;
}

fn nearestInRow(rt: anytype, items: []const MountId, from: MountId, dir: isize) ?MountId {
    const a = windowRect(rt, from) orelse return null;
    const cx = a.origin.x + a.size.width * 0.5;
    const cy = a.origin.y + a.size.height * 0.5;
    var best: ?MountId = null;
    var best_cost: f32 = std.math.inf(f32);
    for (items) |m| {
        const r = windowRect(rt, m) orelse continue;
        const dy = (r.origin.y + r.size.height * 0.5 - cy) * @as(f32, @floatFromInt(dir));
        if (dy < a.size.height * 0.5) continue;
        const dx = @abs(r.origin.x + r.size.width * 0.5 - cx);
        const cost = dy * 4 + dx;
        if (cost < best_cost) {
            best_cost = cost;
            best = m;
        }
    }
    return best;
}

/// From an open menu of a menu bar, open the one beside it.
fn moveMenuBar(rt: anytype, dir: isize) !bool {
    const tree = &rt.host.tree;
    const first = for (rt.portal_records.items) |r| {
        if (r.config.flags.menu) break r;
    } else return true;
    const title = anchorOf(tree, first.mount, first.config.anchor) orelse return true;
    const bar = navContainer(tree, title) orelse return true;
    if (bar.nav != .horizontal) return true;
    const items = try focusables(rt, bar.mount);
    const at: isize = for (items, 0..) |m, i| {
        if (m.eql(title)) break @intCast(i);
    } else return true;
    const next = items[@intCast(@mod(at + dir, @as(isize, @intCast(items.len))))];
    try closeMenus(rt);
    focusByKey(rt, next);
    if (tree.propOf(next, .on_hover)) |v| try perform(rt, next, v.intent);
    return true;
}

/// Letters typed in a menu or list go to the next item that starts with them.
pub fn typeahead(rt: anytype, focused: MountId, codepoint: u21) !bool {
    const box = navContainer(&rt.host.tree, focused) orelse return false;
    if (box.nav != .vertical or codepoint < 0x20) return false;
    var buf: [4]u8 = undefined;
    const n = std.unicode.utf8Encode(codepoint, &buf) catch return false;
    if (rt.typeahead_len + n > rt.typeahead_buf.len) return true;
    @memcpy(rt.typeahead_buf[rt.typeahead_len..][0..n], buf[0..n]);
    rt.typeahead_len += n;
    try startTimer(rt, .{ .id = typeahead_timer, .delay_ns = 800 * ms, .what = .typeahead });
    const typed = rt.typeahead_buf[0..rt.typeahead_len];
    const items = try focusables(rt, box.mount);
    const at: usize = for (items, 0..) |m, i| {
        if (m.eql(focused)) break i;
    } else 0;
    // The first letter moves on; more letters narrow down where it stands.
    const skip: usize = if (typed.len == n) 1 else 0;
    for (0..items.len) |i| {
        const m = items[(at + skip + i) % items.len];
        const text = accessibleText(&rt.host.tree, m);
        if (std.ascii.startsWithIgnoreCase(text, typed)) {
            focusByKey(rt, m);
            return true;
        }
    }
    return true;
}

fn accessibleText(tree: *const ui.MountTree, m: MountId) []const u8 {
    const np = tree.getPropsConst(m) orelse return "";
    const id = if (np.label_text.isValid()) np.label_text else np.accessible_name_text;
    return if (id.isValid()) tree.texts.get(id) orelse "" else "";
}

// ---- pointer ----

/// The pointer moved onto another widget.
pub fn hoverChanged(rt: anytype, target: MountId) !void {
    try hoverTip(rt, target);
    const tree = &rt.host.tree;
    var item = target;
    while (item.isValid()) {
        const hn = tree.resolveConst(item) orelse return;
        if (ui.focus.canFocus(tree, item)) break;
        if ((hn.flags & HotNode.flag_portal) != 0 or hn.parent == none_slot) {
            // Between items of a menu nothing changes.
            return;
        }
        item = MountId.init(hn.parent, tree.hot.items[hn.parent].generation);
    }
    if (!item.isValid()) return;
    if (overlayOf(tree, item)) |surface| {
        const rec = recordOf(rt, surface) orelse return;
        if (navContainer(tree, item) == null or tree.resolveConst(item).?.kindId() == .input) return;
        if (rec.config.flags.menu and aimingAtSubmenu(rt, rec.*)) {
            // On the way to the submenu that is open: leave it and its item
            // alone unless the pointer stops here.
            try startTimer(rt, .{ .id = hover_timer, .delay_ns = 300 * ms, .what = .menu_hover });
            return;
        }
        if (rt.host.focus.setFocus(tree, item)) rt.keyboard_focus_visible = false;
        if (rec.config.flags.menu) try startTimer(rt, .{ .id = hover_timer, .delay_ns = 180 * ms, .what = .menu_hover });
        return;
    }
    // Another title of the menu bar whose menu is open.
    const v = tree.propOf(item, .on_hover) orelse return;
    const first = for (rt.portal_records.items) |r| {
        if (r.config.flags.menu) break r;
    } else return;
    const title = anchorOf(tree, first.mount, first.config.anchor) orelse return;
    if (title.eql(item)) return;
    const a = navContainer(tree, title) orelse return;
    const b = navContainer(tree, item) orelse return;
    if (!a.mount.eql(b.mount)) return;
    try closeMenus(rt);
    try perform(rt, item, v.intent);
}

/// Note every pointer event: where it came from, for `aimingAtSubmenu`, and
/// the modifiers, for choosing rows.
pub fn pointerEvent(rt: anytype, ev: ui.input_router.PointerEvent) void {
    if (ev.position.x != rt.pointer.x or ev.position.y != rt.pointer.y) rt.w9.last_pointer = rt.pointer;
    if (ev.kind == .down or ev.kind == .up) {
        rt.w9.shift = ev.shift;
        rt.w9.ctrl = ev.ctrl;
    }
}

/// Note the modifiers of a key, for choosing rows with Space.
pub fn keyEvent(rt: anytype, ev: ui.input_router.KeyEvent) void {
    rt.w9.shift = ev.shift;
    rt.w9.ctrl = ev.ctrl;
}

/// Whether the pointer, moving across the menu `rec`, is heading for the
/// submenu open beside it: inside the triangle from where it was to that
/// submenu's near edge.
fn aimingAtSubmenu(rt: anytype, rec: PortalRecord) bool {
    const tree = &rt.host.tree;
    const sub = for (rt.portal_records.items) |r| {
        if (!r.config.flags.menu or r.mount.eql(rec.mount)) continue;
        const from = anchorOf(tree, r.mount, r.config.anchor) orelse continue;
        if (overlayOf(tree, from)) |o| if (o.eql(rec.mount)) break r;
    } else return false;
    const box = windowRect(rt, sub.mount) orelse return false;
    const from = rt.w9.last_pointer;
    const edge = if (box.origin.x >= from.x) box.origin.x else box.right();
    return ui.floating.pointInTriangle(rt.pointer, from, .init(edge, box.origin.y), .init(edge, box.bottom()));
}

/// The pointer rested on a menu item: open its submenu, close others.
fn settleMenuHover(rt: anytype) !void {
    const tree = &rt.host.tree;
    var item = rt.host.input.hovered;
    while (tree.resolveConst(item)) |hn| {
        if (ui.focus.canFocus(tree, item) or hn.parent == none_slot) break;
        item = MountId.init(hn.parent, tree.hot.items[hn.parent].generation);
    }
    const surface = overlayOf(tree, item) orelse return;
    // Focus waited while the pointer was on its way to a submenu.
    if (ui.focus.canFocus(tree, item) and rt.host.focus.setFocus(tree, item)) rt.keyboard_focus_visible = false;
    const opens: ?Intent = if (tree.propOf(item, .on_hover)) |v| v.intent else null;
    if (opens) |o| if (rt.widgets.get(o.target).open) return;
    var guard: usize = 0;
    while (guard < 32) : (guard += 1) {
        const top = rt.host.overlays.top() orelse break;
        if (!top.policy.chain or top.mount.eql(surface)) break;
        _ = rt.host.overlays.close(top.id);
        _ = try rt.dispatchAction(top.mount, .dismiss);
    }
    if (opens) |o| {
        rt.opened_by_hover = true;
        try perform(rt, item, o);
    }
}

// ---- tooltips ----

fn tipTarget(tree: *const ui.MountTree, from: MountId) MountId {
    var m = from;
    while (tree.resolveConst(m)) |hn| {
        if (tree.tipOf(m) != null) return m;
        if (hn.parent == none_slot) break;
        m = MountId.init(hn.parent, tree.hot.items[hn.parent].generation);
    }
    return MountId.invalid();
}

fn hoverTip(rt: anytype, target: MountId) !void {
    const m = tipTarget(&rt.host.tree, target);
    if (m.eql(rt.tip.mount)) return;
    hideTip(rt);
    if (!m.isValid()) return;
    rt.tip.mount = m;
    const warm = rt.now.ns < rt.tip.warm_until;
    try startTimer(rt, .{ .id = tip_timer, .delay_ns = if (warm) 0 else 500 * ms, .what = .tip });
}

/// Keyboard users get the tip of what they land on, and lists hanging from a
/// field they left close.
pub fn focusTip(rt: anytype) !void {
    const m = rt.host.focus.current();
    if (rt.host.overlays.top()) |top| if (recordOf(rt, top.mount)) |rec| {
        const f = rec.config.flags;
        if (!f.takes_focus and f.escape and !f.passive and !rt.isDescendantOf(m, top.mount)) {
            const at = anchorOf(&rt.host.tree, top.mount, rec.config.anchor);
            if (at == null or !rt.isDescendantOf(m, at.?)) {
                _ = rt.host.overlays.close(top.id);
                _ = try rt.dispatchAction(top.mount, .dismiss);
            }
        }
    };
    if (rt.host.tree.tipOf(m) == null) return hideTip(rt);
    if (m.eql(rt.tip.mount)) return;
    hideTip(rt);
    rt.tip.mount = m;
    try startTimer(rt, .{ .id = tip_timer, .delay_ns = 500 * ms, .what = .tip });
}

fn showTip(rt: anytype) void {
    if (rt.host.tree.tipOf(rt.tip.mount) != null) rt.tip.visible = true;
}

pub fn hideTip(rt: anytype) void {
    stopTimer(rt, tip_timer);
    if (rt.tip.visible) {
        rt.tip.warm_until = rt.now.ns + 400 * ms;
        rt.needs_paint = true;
    }
    rt.tip.visible = false;
    rt.tip.mount = MountId.invalid();
}

pub fn paintTip(rt: anytype, ec: *const scene_prep.EmitContext, snap: *scene.snapshot.SceneSnapshot) !void {
    if (!rt.tip.visible) return;
    const text = rt.host.tree.tipOf(rt.tip.mount) orelse return hideTip(rt);
    const anchor = windowRect(rt, rt.tip.mount) orelse return;
    if (rt.tip.label == null) rt.tip.label = try renderer_mod.ShapedLabel.init(rt.allocator, 13, 17);
    const label = &rt.tip.label.?;
    _ = try label.update(&rt.text, .{ .text = text, .font_size = 13, .line_height = 17, .max_width = 320, .wrap = .word, .family = rt.primary_family });
    const pad_x: f32 = 9;
    const pad_y: f32 = 6;
    const vp = Rect.init(0, 0, rt.host.viewport.width, rt.host.viewport.height);
    const at = ui.floating.solve(anchor, .init(@ceil(label.measured_width) + pad_x * 2, @ceil(label.measured_height) + pad_y * 2), vp, .{
        .side = .top,
        .alignment = .center,
        .gap = 6,
        .viewport_margin = 4,
    }).rect;
    const palette = scene_prep.paletteFor(ec, rt.tip.mount);
    const t = try snap.transforms.add(snap.transforms.root_id, scene.geometry.Mat4.translation(at.origin.x, at.origin.y, 0));
    const box = scene.geometry.Rect.init(0, 0, at.size.width, at.size.height);
    const radii = scene.geometry.CornerRadii.uniform(6);
    try snap.paint.emit(.{
        .kind = .shadow,
        .transform = t,
        .clip = snap.clips.root_id,
        .effect = snap.effects.root_id,
        .local_bounds = box,
        .ink_bounds = scene.geometry.InkBounds.fromRect(box).expand(scene.geometry.InkBounds.blurHaloPx(6, snap.scale_factor)),
        .radii = radii,
        .color = .{ .r = 0, .g = 0, .b = 0, .a = 0.35 },
        .blur_sigma = 6,
        .mount = MountId.invalid(),
    });
    try snap.paint.emitRoundedRect(t, snap.clips.root_id, snap.effects.root_id, .{ .rect = box, .radii = radii }, scene_prep.encodeForTarget(palette.surface_raised, ec.target_is_srgb), MountId.invalid());
    _ = try label.emitToSnapshot(ec.text, snap, t, snap.clips.root_id, snap.effects.root_id, pad_x, pad_y, scene_prep.encodeForTarget(palette.text_primary, ec.target_is_srgb), MountId.invalid(), ec.frame_num);
}

// ---- toasts ----

fn addToast(rt: anytype, data: ui_handle.ToastData) !void {
    // More than a few at once cover the window.
    while (rt.toasts.items.len >= 4) closeToast(rt, rt.toasts.items[0].id);
    const id = rt.next_toast;
    rt.next_toast = if (id == std.math.maxInt(i32)) 1 else id + 1;
    {
        errdefer data.deinit(rt.allocator);
        try rt.toasts.append(rt.allocator, .{ .id = id, .data = data });
    }
    rt.widgets.changed = true;
    if (rt.w9.toasts_held) {
        rt.toasts.items[rt.toasts.items.len - 1].left_ns = data.duration_ns;
    } else if (data.duration_ns > 0) try startTimer(rt, .{ .id = toast_timers + id, .delay_ns = data.duration_ns, .deadline = deadlineAfter(rt, data.duration_ns), .what = .{ .toast = id } });
}

/// Whether `m` is inside the stack of toasts.
fn inToasts(tree: *const ui.MountTree, m: MountId) bool {
    const surface = overlayOf(tree, m) orelse return false;
    return tree.keyOf(surface).eql(ui.Key.name(toast_stack));
}

/// Stop the toasts' clocks while someone reads or uses one, and start them
/// again, with what each had left, once the pointer and focus move away.
fn holdToasts(rt: anytype) !void {
    const tree = &rt.host.tree;
    const hold = rt.toasts.items.len > 0 and (inToasts(tree, rt.host.input.hovered) or inToasts(tree, rt.host.focus.current()));
    if (hold == rt.w9.toasts_held) return;
    rt.w9.toasts_held = hold;
    for (rt.toasts.items) |*t| {
        if (t.data.duration_ns == 0) continue;
        const id = toast_timers + t.id;
        if (hold) {
            for (rt.timers.items) |timer| if (timer.id == id) {
                t.left_ns = if (timer.deadline) |d| @intCast(@max(0, d - rt.now.ns)) else timer.delay_ns;
            };
            stopTimer(rt, id);
        } else {
            // Long enough to read the toast again after looking away.
            const left = @max(t.left_ns, 1500 * ms);
            try startTimer(rt, .{ .id = id, .delay_ns = left, .deadline = deadlineAfter(rt, left), .what = .{ .toast = t.id } });
        }
    }
}

pub fn closeToast(rt: anytype, id: u64) void {
    for (rt.toasts.items, 0..) |t, i| if (t.id == id) {
        stopTimer(rt, toast_timers + id);
        t.data.deinit(rt.allocator);
        _ = rt.toasts.orderedRemove(i);
        rt.widgets.changed = true;
        rt.needs_paint = true;
        return;
    };
}

/// Add the open toasts to the end of the app's view.
pub fn buildToasts(rt: anytype, v: anytype) !void {
    if (rt.toasts.items.len == 0) return;
    var stack = try v.floating(toast_stack, .{ .gap = 8 }, .{
        .anchor = .window,
        .side = .bottom,
        .alignment = .end,
        .gap = 16,
        .flags = .{ .modal = false, .scrim = false, .escape = false, .outside_click = false, .takes_focus = false, .passive = true },
    }, null);
    stack.setRole(.group);
    for (rt.toasts.items) |t| {
        const d = t.data;
        const accent: ui.ThemeColor = switch (d.kind) {
            .info => .accent,
            .success => .success,
            .warning => .warning,
            .failure => .danger,
        };
        var card = try stack.row(t.id, .{
            .gap = 12,
            .padding = .{ .top = 12, .bottom = 12, .left = 14, .right = 10 },
            .align_items = .center,
            .width = .{ .px = 340 },
            .corner_radius = 10,
            .border_width = 1,
            .border_color = .theme(.border),
            .background = .theme(.surface),
            .shadow_radius = 14,
        });
        card.setRole(if (d.kind == .failure or d.kind == .warning) .alert else .status);
        _ = try card.panel(.mark, .{ .width = .{ .px = 4 }, .align_self = .stretch, .corner_radius = 2, .background = .theme(accent) });
        var texts = try card.column(.texts, .{ .gap = 2, .flex_grow = 1, .flex_shrink = 1, .flex_basis = .{ .px = 0 } });
        try texts.label(.title, d.title, .{ .font_size = 14, .weight = 600, .wrap = .word, .color = .theme(.foreground) });
        if (d.body.len > 0) try texts.label(.body, d.body, .{ .font_size = 13, .wrap = .word, .color = .theme(.muted) });
        if (d.action) |bytes| {
            try card.button(.act, .{ .label = d.label, .variant = .quiet, .height = .{ .px = 30 }, .font_size = 13, .activate = @TypeOf(rt.*).decodeAction(bytes) });
            try card.reaction(.on_activate, .{ .op = .close_toast, .arg = @intCast(t.id) });
        }
        if (d.action2) |bytes| {
            try card.button(.act2, .{ .label = d.label2, .variant = .bare, .height = .{ .px = 30 }, .font_size = 13, .activate = @TypeOf(rt.*).decodeAction(bytes) });
            try card.reaction(.on_activate, .{ .op = .close_toast, .arg = @intCast(t.id) });
        }
        try card.iconButton(.close, .{ .glyph = .close, .accessible_name = "Close", .size = 28 });
        try card.reaction(.on_activate, .{ .op = .close_toast, .arg = @intCast(t.id) });
    }
}

/// A closed context menu has no node to find by its key. The container it
/// belongs to holds the reaction that opens it, aimed at the menu's path.
fn openContextMenu(rt: anytype, key: ui.Key) !void {
    const tree = &rt.host.tree;
    for (tree.hot.items, 0..) |hn, slot| {
        if (!hn.isAlive()) continue;
        const m = MountId.init(@intCast(slot), hn.generation);
        const v = tree.propOf(m, .on_secondary) orelse continue;
        if (v.intent.op != .open_here) continue;
        const np = tree.getPropsConst(m) orelse continue;
        if (v.intent.target != ui.widget.childPath(np.path, key)) continue;
        // Opened from the keyboard or by the app: in the middle of what it is for.
        const r = windowRect(rt, m) orelse return;
        const s = try rt.widgets.ptr(v.intent.target);
        s.x = r.origin.x + r.size.width * 0.5;
        s.y = r.origin.y + r.size.height * 0.5;
        s.open = true;
        rt.widgets.changed = true;
        return;
    }
}

/// A list that hangs from a field and leaves focus in it counts the field as
/// part of itself: a press there moves the caret instead of closing the list.
pub fn widenForAnchor(rt: anytype, rec: PortalRecord, bounds: *Rect) void {
    if (rec.config.flags.takes_focus or rec.config.anchor != .previous) return;
    const at = anchorOf(&rt.host.tree, rec.mount, .previous) orelse return;
    const r = windowRect(rt, at) orelse return;
    const x0 = @min(bounds.origin.x, r.origin.x);
    const y0 = @min(bounds.origin.y, r.origin.y);
    const x1 = @max(bounds.right(), r.right());
    const y1 = @max(bounds.bottom(), r.bottom());
    bounds.* = Rect.init(x0, y0, x1 - x0, y1 - y0);
}

// ---- calls from the app ----

/// Carry out what the app asked for through its `zer0.Ui`.
pub fn runCommands(rt: anytype) !void {
    rt.command_scratch.clearRetainingCapacity();
    try rt.handle_core.take(&rt.command_scratch);
    if (rt.command_scratch.items.len == 0) return;
    var i: usize = 0;
    defer {
        for (rt.command_scratch.items[i..]) |c| c.deinit(rt.allocator);
        rt.command_scratch.clearRetainingCapacity();
    }
    while (i < rt.command_scratch.items.len) {
        const c = rt.command_scratch.items[i];
        i += 1;
        // A toast keeps its strings; finished work frees itself.
        defer if (c != .toast and c != .task_done) c.deinit(rt.allocator);
        try runCommand(rt, c);
    }
}

fn find(rt: anytype, key: ui.Key) ?MountId {
    return rt.resolveMountByKey(key) catch null;
}

fn runCommand(rt: anytype, c: ui_handle.Command) !void {
    const Rt = @TypeOf(rt.*);
    const tree = &rt.host.tree;
    rt.needs_paint = true;
    switch (c) {
        .action => |bytes| {
            try rt.deliverAction(Rt.decodeAction(bytes));
            _ = try rt.graph.flushBindings();
            if (rt.scheduler.hasDirty()) rt.needs_rebuild = false;
        },
        .task_done => |st| {
            const Sink = struct {
                fn dispatch(raw: *anyopaque, bytes: []const u8) anyerror!void {
                    const r: @TypeOf(rt) = @ptrCast(@alignCast(raw));
                    try r.deliverAction(Rt.decodeAction(bytes));
                }
            };
            try st.registry.finish(st, &.{ .ctx = rt, .dispatch = Sink.dispatch });
            if (rt.scheduler.hasDirty()) rt.needs_rebuild = false;
        },
        .focus => |k| if (find(rt, k)) |m| {
            if (rt.findFirstFocusable(m)) |f| {
                _ = rt.host.focus.setFocus(tree, f);
                rt.pending_reveal_focus = true;
                rt.updateImeFocusFlag();
            }
        },
        .focus_next => |back| {
            _ = try rt.host.focus.moveTab(tree, back);
            rt.keyboard_focus_visible = true;
            rt.pending_reveal_focus = true;
            rt.updateImeFocusFlag();
        },
        .blur => {
            rt.host.focus.clearFocus();
            rt.updateImeFocusFlag();
        },
        .reveal => |k| if (find(rt, k)) |m| {
            rt.pending_reveal = m;
        },
        .scroll => |s| if (find(rt, s.key)) |m| try rt.scrollMountTo(m, s.x, s.y),
        .scroll_to_index => |s| if (find(rt, s.key)) |m| try rt.scrollToIndex(m, s.index, s.alignment),
        .direction => |d| rt.setDefaultDirection(d),
        .set_text => |s| if (find(rt, s.key)) |m| try rt.replaceFieldText(m, s.text),
        .select => |s| if (find(rt, s.key)) |m| rt.selectFieldText(m, s.start, s.end),
        .timer => |t| try startTimer(rt, .{
            .id = @backingInt(t.id),
            .delay_ns = t.delay_ns,
            .deadline = deadlineAfter(rt, t.delay_ns),
            .repeat = t.repeat,
            .what = .{ .action = Rt.decodeAction(t.action) },
        }),
        .cancel_timer => |id| stopTimer(rt, @backingInt(id)),
        .toast => |t| try addToast(rt, t),
        .close_toasts => while (rt.toasts.items.len > 0) closeToast(rt, rt.toasts.items[0].id),
        .announce => |a| try rt.queueAnnouncement(a.text, a.urgent),
        .open => |o| if (find(rt, o.key)) |m| {
            if (tree.getPropsConst(m)) |np| try rt.widgets.setOpen(np.path, o.open);
        } else if (o.open) try openContextMenu(rt, o.key),
        .close_menus => try closeMenus(rt),
        .repaint => {},
        .service => |call| try services.run(rt, call),
        .animate, .play, .stop_timeline, .burst => try rt.motion_host.runCommand(rt, c),
        .window => |wc| switch (wc) {
            .chrome => |what| windowDo(rt, what),
            .title => |t| if (rt.w9.window) |w| w.vtable.setTitle(w.ctx, t),
        },
        .theme => |t| {
            switch (t) {
                .density => |d| rt.w9.theme.density = d,
                .text_scale => |v| rt.w9.theme.app_text_scale = v,
                .solid => |v| rt.w9.theme.app_solid = v,
                .tokens => |tk| try rt.w9.theme.setAppTokens(rt.allocator, tk.dark, tk.light),
            }
            try applyTheme(rt);
        },
    }
}
