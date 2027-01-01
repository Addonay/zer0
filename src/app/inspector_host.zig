//! The inspector overlay (spec 29, PLAN I.31). Ctrl+Shift+I shows, over
//! the running app, what is under the pointer: its bounds, kind, key and
//! role, the theme tokens it paints with, why the view was last rebuilt,
//! and the animations running on it, with a line of tree statistics.
//! While it is open, Ctrl+Shift+P pauses the app's clock (animations,
//! timers, caret blink) and Ctrl+Shift+N steps it by one 16 ms frame;
//! Escape closes it. The overlay is painted into the frame after the app's
//! own content and never enters the mount tree, so it changes nothing it
//! inspects.
const std = @import("std");
const core = @import("../core/root.zig");
const ui = @import("../ui/root.zig");
const scene = @import("../scene/root.zig");
const renderer_mod = @import("../renderer/root.zig");
const scene_prep = @import("scene_prep.zig");
const widget_host = @import("widget_host.zig");

const MountId = ui.ids.MountId;
const Rect = core.geometry.Rect;
const step_ns: i64 = 16 * std.time.ns_per_ms;

/// Why the view was built again.
pub const RebuildReason = enum(u8) {
    /// The app asked (`needs_rebuild`, a hot reload, an overlay).
    app_request,
    /// Built-in widget state changed: a menu opened, a divider moved.
    widget_state,
    /// A cell the whole view reads changed.
    root_read,
    /// A cell read inside a `scope` changed; only that scope was rebuilt.
    scope_read,
};

pub const Rebuild = struct { reason: RebuildReason, anchor: MountId, frame: u64 };

pub const Inspector = struct {
    /// Off, its keys are the app's.
    enabled: bool = true,
    open: bool = false,
    paused: bool = false,
    /// The app's clock is real time minus `paused_total_ns`; while paused it
    /// stands at `pause_real_ns` plus the steps taken.
    pause_real_ns: i64 = 0,
    paused_total_ns: i64 = 0,
    stepped_ns: i64 = 0,
    pending_step_s: f64 = 0,
    /// The last real time the runtime was given, for key presses.
    last_real_ns: i64 = 0,
    target: MountId = MountId.invalid(),
    label: ?renderer_mod.ShapedLabel = null,
    text: std.ArrayList(u8) = .empty,
    rebuilds: [16]Rebuild = undefined,
    rebuild_total: u64 = 0,

    pub fn deinit(self: *Inspector, allocator: std.mem.Allocator) void {
        if (self.label) |*l| l.deinit();
        self.text.deinit(allocator);
    }

    /// The app's time for real time `now`.
    pub fn mapInstant(self: *Inspector, now: core.time.Instant) core.time.Instant {
        self.last_real_ns = now.ns;
        if (self.paused) return .fromNs(self.pause_real_ns - self.paused_total_ns + self.stepped_ns);
        return .fromNs(now.ns - self.paused_total_ns);
    }

    /// The app's time now, in nanoseconds of its own clock.
    pub fn appNs(self: *const Inspector) i64 {
        if (self.paused) return self.pause_real_ns - self.paused_total_ns + self.stepped_ns;
        return self.last_real_ns - self.paused_total_ns;
    }

    /// The frame's time step: as given while running, while paused only
    /// what steps added since the last frame.
    pub fn mapDt(self: *Inspector, dt_s: f64) f64 {
        if (!self.paused) return dt_s;
        defer self.pending_step_s = 0;
        return self.pending_step_s;
    }

    pub fn setPaused(self: *Inspector, on: bool) void {
        if (on == self.paused) return;
        if (on) {
            self.pause_real_ns = self.last_real_ns;
            self.stepped_ns = 0;
            self.pending_step_s = 0;
        } else {
            // The clock carries on from where the steps left it.
            self.paused_total_ns += self.last_real_ns - self.pause_real_ns - self.stepped_ns;
        }
        self.paused = on;
    }

    /// Advance a paused clock by one frame.
    pub fn step(self: *Inspector) void {
        if (!self.paused) return;
        self.stepped_ns += step_ns;
        self.pending_step_s += @as(f64, @floatFromInt(step_ns)) / std.time.ns_per_s;
    }

    pub fn noteRebuild(self: *Inspector, reason: RebuildReason, anchor: MountId, frame: u64) void {
        self.rebuilds[@intCast(self.rebuild_total % self.rebuilds.len)] = .{ .reason = reason, .anchor = anchor, .frame = frame };
        self.rebuild_total += 1;
    }

    /// The most recent rebuild, of `anchor` when given, of anything otherwise.
    pub fn lastRebuild(self: *const Inspector, anchor: ?MountId) ?Rebuild {
        const n = @min(self.rebuild_total, self.rebuilds.len);
        var k: u64 = 0;
        while (k < n) : (k += 1) {
            const r = self.rebuilds[@intCast((self.rebuild_total - 1 - k) % self.rebuilds.len)];
            if (anchor) |a| {
                if (r.anchor.eql(a)) return r;
            } else return r;
        }
        return null;
    }
};

/// The inspector's keys. True when the key was the inspector's.
pub fn handleKey(rt: anytype, ev: ui.input_router.KeyEvent) bool {
    if (!ev.down) return false;
    const ins = &rt.inspector;
    if (!ins.enabled) return false;
    const chord = ev.ctrl and ev.shift and !ev.alt;
    if (chord and ev.code == .key_i) {
        ins.open = !ins.open;
        if (!ins.open) ins.setPaused(false);
        rt.needs_paint = true;
        return true;
    }
    if (!ins.open) return false;
    if (chord and ev.code == .key_p) {
        ins.setPaused(!ins.paused);
    } else if (chord and ev.code == .key_n) {
        ins.setPaused(true);
        ins.step();
    } else if (ev.code == .escape and !ev.ctrl and !ev.shift) {
        ins.open = false;
        ins.setPaused(false);
    } else return false;
    rt.needs_paint = true;
    return true;
}

/// The deepest painted node under the pointer, in the frame on screen.
fn pick(rt: anytype) MountId {
    const snap = if (rt.displayed_snap) |*s| s else return MountId.invalid();
    const hit = scene.picking.hitTestSnapshotDetailed(snap, rt.pointer.x, rt.pointer.y) orelse return MountId.invalid();
    return if (rt.host.tree.isAlive(hit.mount)) hit.mount else MountId.invalid();
}

/// Write what the overlay says about `target` into `out`.
pub fn describe(rt: anytype, target: MountId, out: *std.ArrayList(u8)) !void {
    const a = rt.allocator;
    const tree = &rt.host.tree;
    const ins = &rt.inspector;
    out.clearRetainingCapacity();
    if (tree.resolveConst(target)) |hn| {
        var kbuf: [64]u8 = undefined;
        const key = ui.source_loc.formatKey(tree.keyOf(target), &kbuf);
        const role: ui.semantics.Role = if (tree.getPropsConst(target)) |p| p.role else .none;
        try out.print(a, "{s} {s}  role {s}  mount {d}:{d}\n", .{ @tagName(hn.kindId()), key, @tagName(role), target.slot, target.generation });
        if (widget_host.windowRect(rt, target)) |r| try out.print(a, "bounds {d:.0},{d:.0}  {d:.0} x {d:.0}\n", .{ r.origin.x, r.origin.y, r.size.width, r.size.height });
        try out.appendSlice(a, "tokens");
        var any = false;
        for ([_]struct { []const u8, ui.props.PropTag }{ .{ "bg", .token_bg }, .{ "fg", .token_fg }, .{ "border", .token_border } }) |t| {
            const v = tree.propOf(target, t[1]) orelse continue;
            if (v != .token) continue;
            try out.print(a, "  {s}={s}", .{ t[0], tokenName(v.token) });
            any = true;
        }
        if (tree.propOf(target, .theme_id)) |v| if (v == .theme) {
            try out.print(a, "  theme {d}", .{v.theme.slot});
            any = true;
        };
        if (!any) try out.appendSlice(a, "  none");
        try out.append(a, '\n');
        // The nearest rebuilt scope above the node says why it was built.
        var cur = target;
        const own: ?Rebuild = while (cur.isValid()) {
            if (rt.scheduler.findByAnchor(cur) != null) if (ins.lastRebuild(cur)) |r| break r;
            const n = tree.resolveConst(cur) orelse break null;
            if (n.parent == ui.hot_node.none_slot) break null;
            cur = MountId.init(n.parent, tree.hot.items[n.parent].generation);
        } else null;
        if (own orelse ins.lastRebuild(null)) |r| {
            try out.print(a, "rebuilt: {s} (frame {d})\n", .{ @tagName(r.reason), r.frame });
        } else try out.appendSlice(a, "rebuilt: only the first build\n");
        try out.appendSlice(a, "animating:");
        const before = out.items.len;
        for ([_]*const std.ArrayList(@import("../motion/root.zig").track.Track){ &rt.motions.tracks, &rt.motion_host.engine.tracks }) |tracks| {
            for (tracks.items) |*t| {
                if (t.finished or !t.key.mount.eql(target)) continue;
                try out.print(a, "  {s} {d:.2}->{d:.2}", .{ @tagName(t.key.channel), t.last_rendered, t.target });
            }
        }
        if (out.items.len == before) try out.appendSlice(a, "  none");
        try out.append(a, '\n');
    } else try out.appendSlice(a, "nothing under the pointer\n");
    const rep = ui.inspector.inspect(tree);
    try out.print(a, "tree {d} nodes  depth {d}  dirty {d}  rebuilds {d}", .{ rep.live_nodes, rep.max_depth, rep.dirty_nodes, ins.rebuild_total });
    if (ins.paused) try out.print(a, "\npaused at {d} ms  (Ctrl+Shift+N steps, Ctrl+Shift+P resumes)", .{@divTrunc(ins.appNs(), std.time.ns_per_ms)}) else try out.appendSlice(a, "\nCtrl+Shift+P pauses  Esc closes");
}

fn tokenName(id: ui.ids.StyleTokenId) []const u8 {
    inline for (comptime @typeInfo(ui.style_tokens.builtin_tokens).@"struct".decl_names) |name| {
        if (@field(ui.style_tokens.builtin_tokens, name) == id) return name;
    }
    return "custom";
}

/// Paint the overlay into `snap`, after everything else.
pub fn paint(rt: anytype, ec: *const scene_prep.EmitContext, snap: *scene.snapshot.SceneSnapshot) !void {
    const ins = &rt.inspector;
    if (!ins.open) return;
    ins.target = pick(rt);
    const root_t = snap.transforms.root_id;
    const clip = snap.clips.root_id;
    const fx = snap.effects.root_id;
    const accent = scene_prep.encodeForTarget(scene.color_space.LinearPremul.fromSrgbHex(0xff3d8b, 1), ec.target_is_srgb);
    if (widget_host.windowRect(rt, ins.target)) |r| {
        const tint = scene_prep.encodeForTarget(scene.color_space.LinearPremul.fromSrgbHex(0xff3d8b, 0.12), ec.target_is_srgb);
        try snap.paint.emitSolidRect(root_t, clip, fx, r, tint, MountId.invalid());
        const w: f32 = 1.5;
        for ([_]Rect{
            .init(r.origin.x, r.origin.y, r.size.width, w),
            .init(r.origin.x, r.origin.y + r.size.height - w, r.size.width, w),
            .init(r.origin.x, r.origin.y, w, r.size.height),
            .init(r.origin.x + r.size.width - w, r.origin.y, w, r.size.height),
        }) |edge| try snap.paint.emitSolidRect(root_t, clip, fx, edge, accent, MountId.invalid());
    }
    try describe(rt, ins.target, &ins.text);
    if (ins.label == null) ins.label = try renderer_mod.ShapedLabel.init(rt.allocator, 12, 16);
    const label = &ins.label.?;
    _ = try label.update(&rt.text, .{ .text = ins.text.items, .font_size = 12, .line_height = 16, .max_width = @max(120, rt.host.viewport.width - 40), .wrap = .word, .family = rt.primary_family });
    const pad: f32 = 8;
    const w = @ceil(label.measured_width) + pad * 2;
    const h = @ceil(label.measured_height) + pad * 2;
    // Bottom left, or the top when the pointer is down there.
    const y = if (rt.pointer.y > rt.host.viewport.height - h - 24) 8 else rt.host.viewport.height - h - 8;
    const t = try snap.transforms.add(root_t, scene.geometry.Mat4.translation(8, y, 0));
    const box = Rect.init(0, 0, w, h);
    const bg = scene_prep.encodeForTarget(scene.color_space.LinearPremul.fromSrgbHex(0x101218, 0.92), ec.target_is_srgb);
    try snap.paint.emitRoundedRect(t, clip, fx, .{ .rect = box, .radii = scene.geometry.CornerRadii.uniform(6) }, bg, MountId.invalid());
    const fg = scene_prep.encodeForTarget(scene.color_space.LinearPremul.fromSrgbHex(0xe8eaf0, 1), ec.target_is_srgb);
    _ = try label.emitToSnapshot(ec.text, snap, t, clip, fx, pad, pad, fg, MountId.invalid(), ec.frame_num);
}
