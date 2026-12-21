//! Authoritative retained UI runtime (`UiRuntime(App)`) and native Linux window
//! host (`runWindow`). Owns the reactive graph, scope tree, `WindowHost`,
//! `MotionEngine`, Cozmic `TextEngine` + per-mount shaped label cache, pure-Zig
//! `GpuRenderer`, typed `Action` storage, Zafi layout, focus ring painting, and
//! strict prepare-before-acquire Vulkan swapchain presentation.
//!
//! Applications author strictly with typed `ui.View(App.Action)` declarations,
//! reactive `Cell`/`Memo`/`Read` state, and `onAction`. They never touch
//! `StagedTree.nodes`, raw props, `PaintOp`s, glyph emission, or mount rects.
const std = @import("std");
const wio = @import("wio");
const core = @import("core/root.zig");
const reactive = @import("reactive/root.zig");
const ui = @import("ui/root.zig");
const motion = @import("motion/root.zig");
const scene = @import("scene/root.zig");
const gpu = @import("gpu/root.zig");
const renderer_mod = @import("renderer/root.zig");
const vk = renderer_mod.vulkan;

pub const MotionRequest = struct {
    key: ui.ids.Key,
    channel: motion.ids.ChannelId,
    initial: f64,
    target: f64,
    params: motion.spring_params.SpringParams = motion.spring_presets.sheet,
    priority: motion.ids.SourcePriority = .transition,
    user_key: u64 = 0,
};

pub const WindowOptions = struct {
    transparent: bool = false,
    custom_chrome: bool = false,
    linear_blending: bool = true,
    system_fallback: bool = true,
    title: []const u8,
    app_id: [:0]const u8 = "zer0",
    width: u16 = 520,
    height: u16 = 400,
    frame_limit: ?usize = null,
    trace: bool = false,
    reduce_motion: bool = false,
    initial_motions: []const MotionRequest = &.{},
    clear_color: scene.color_space.LinearPremul = .{ .r = 0.014, .g = 0.017, .b = 0.026, .a = 1.0 },
};

pub const DragPhase = enum(u8) {
    begin,
    update,
    commit,
    cancel,
};

pub const DragEvent = struct {
    phase: DragPhase,
    gesture_id: u64,
    total_dx: f32,
    total_dy: f32,
    dx: f32,
    dy: f32,
};

const DragState = struct {
    mount: ui.ids.MountId = ui.ids.MountId.invalid(),
    item_key: ui.ids.Key = .none,
    gesture_id: u64 = 0,
    press_pos: core.geometry.Point = core.geometry.Point.zero,
    last_pos: core.geometry.Point = core.geometry.Point.zero,
    started: bool = false,
    pub const threshold_px: f32 = 6.0;
};

pub const RuntimeStats = struct {
    builder_runs: u64 = 0,
    commits: u64 = 0,
    failed_commits: u64 = 0,
    layout_runs: u64 = 0,
    text_reshapes: u64 = 0,
    draws_emitted: u64 = 0,
    atlas_uploads: u64 = 0,
    frames_presented: u64 = 0,
    actions_dispatched: u64 = 0,
    drags_started: u64 = 0,
    drags_committed: u64 = 0,
    drags_cancelled: u64 = 0,
    scroll_events: u64 = 0,
    idle_waits: u64 = 0,
    extent_mismatches: u64 = 0,
    candidates_discarded: u64 = 0,
    displayed_promotions: u64 = 0,
    motions_pruned: u64 = 0,
};

const PendingActionKey = struct {
    node_index: u32,
    event: ui.descriptor.HandlerEvent,
};

const ActionKey = struct {
    mount: ui.ids.MountId,
    event: ui.descriptor.HandlerEvent,
};

const CachedLabel = struct {
    label: renderer_mod.ShapedLabel,
    text_buf: [64]u8 = undefined,
};

const Palette = struct {
    const text_primary = scene.color_space.LinearPremul.fromSrgbHex(0xf1f5f9, 1.0);
    const text_muted = scene.color_space.LinearPremul.fromSrgbHex(0x94a3b8, 1.0);
    const text_disabled = scene.color_space.LinearPremul.fromSrgbHex(0x64748b, 1.0);
    const focus_ring = scene.color_space.LinearPremul.fromSrgbHex(0x38bdf8, 1.0);

    const primary_bg = scene.color_space.LinearPremul.fromSrgbHex(0x2563eb, 1.0);
    const primary_hover = scene.color_space.LinearPremul.fromSrgbHex(0x3b82f6, 1.0);
    const primary_press = scene.color_space.LinearPremul.fromSrgbHex(0x1d4ed8, 1.0);

    const secondary_bg = scene.color_space.LinearPremul.fromSrgbHex(0x334155, 1.0);
    const secondary_hover = scene.color_space.LinearPremul.fromSrgbHex(0x475569, 1.0);
    const secondary_press = scene.color_space.LinearPremul.fromSrgbHex(0x1e293b, 1.0);

    const quiet_bg = scene.color_space.LinearPremul.fromSrgbHex(0x1e293b, 1.0);
    const quiet_hover = scene.color_space.LinearPremul.fromSrgbHex(0x334155, 1.0);
    const quiet_press = scene.color_space.LinearPremul.fromSrgbHex(0x0f172a, 1.0);
    const quiet_border = scene.color_space.LinearPremul.fromSrgbHex(0x475569, 1.0);

    const destructive_bg = scene.color_space.LinearPremul.fromSrgbHex(0xdc2626, 1.0);
    const destructive_hover = scene.color_space.LinearPremul.fromSrgbHex(0xef4444, 1.0);
    const destructive_press = scene.color_space.LinearPremul.fromSrgbHex(0xb91c1c, 1.0);

    const disabled_bg = scene.color_space.LinearPremul.fromSrgbHex(0x1e293b, 0.55);
    const disabled_border = scene.color_space.LinearPremul.fromSrgbHex(0x334155, 0.7);
};

fn isSrgbFormat(fmt: gpu.PixelFormat) bool {
    return fmt == .srgb8a8 or fmt == .sbgr8a8;
}

/// Encode working linear-premultiplied color to sRGB-premultiplied bytes when
/// rendering into a UNORM swapchain/target that does not apply hardware sRGB
/// encoding on write.
fn encodeForTarget(c: scene.color_space.LinearPremul, target_is_srgb: bool) scene.color_space.LinearPremul {
    if (target_is_srgb) return c;
    const s = c.toSrgbStraight();
    return .{ .r = s[0] * s[3], .g = s[1] * s[3], .b = s[2] * s[3], .a = s[3] };
}

fn defaultFontSizeFor(role: ui.props.TextRole, explicit: ?f32) f32 {
    if (explicit) |fs| return fs;
    return switch (role) {
        .heading1 => 26.0,
        .heading2 => 22.0,
        .heading3 => 18.0,
        .number => 48.0,
        .title => 20.0,
        .caption => 13.0,
        .body, .mono => 16.0,
    };
}

pub fn UiRuntime(comptime App: type) type {
    return struct {
        const Self = @This();
        pub const Action = App.Action;

        allocator: std.mem.Allocator,
        io: std.Io,
        dev: *gpu.Device,
        graph: reactive.Graph,
        scopes: reactive.ScopeTree,
        host: ui.WindowHost,
        motions: motion.engine.MotionEngine,
        renderer: renderer_mod.GpuRenderer,
        text: renderer_mod.TextEngine,
        labels: std.AutoHashMapUnmanaged(ui.ids.MountId, CachedLabel) = .empty,
        actions: std.AutoHashMapUnmanaged(ActionKey, Action) = .empty,
        scroll_offsets: std.AutoHashMapUnmanaged(ui.ids.MountId, f32) = .empty,
        drag: DragState = .{},
        next_gesture_id: u64 = 1,
        pending_reveal_focus: bool = false,
        app: App,
        primary_family: ?[]const u8 = null,
        keyboard_focus_visible: bool = false,
        needs_paint: bool = true,
        needs_rebuild: bool = false,
        stats: RuntimeStats = .{},
        /// Most recently prepared (not yet presented) frame snapshot.
        candidate_snap: ?scene.snapshot.SceneSnapshot = null,
        candidate_w: u32 = 0,
        candidate_h: u32 = 0,
        /// Most recently successfully submitted/presented frame snapshot eligible
        /// for pointer hit-testing. Note: OS display-confirmation timing
        /// (`wp_presentation` / `VK_GOOGLE_display_timing`) is not yet wired, so
        /// successful `present()` (or offscreen `executePass()`) is the fallback
        /// promotion boundary. Deferred, discarded, or failed candidates never
        /// replace `displayed_snap`.
        displayed_snap: ?scene.snapshot.SceneSnapshot = null,
        displayed_frame_seq: u64 = 0,

        /// Heap-allocates `Self` so `host.tree`, `graph`, and `text.raster` keep
        /// stable addresses for the entire lifetime of the runtime (zero caller fixups).
        pub fn create(
            allocator: std.mem.Allocator,
            io: std.Io,
            dev: *gpu.Device,
            namespace: ui.ids.Namespace,
            viewport: core.geometry.Size,
        ) !*Self {
            const self = try allocator.create(Self);
            errdefer allocator.destroy(self);

            self.allocator = allocator;
            self.io = io;
            self.dev = dev;
            self.graph = reactive.Graph.init(allocator);
            errdefer self.graph.deinit();
            self.scopes = reactive.ScopeTree.init(&self.graph);
            errdefer self.scopes.deinit();
            self.host = try ui.WindowHost.init(allocator, namespace, &self.graph, &self.scopes);
            errdefer self.host.deinit();
            self.host.setViewport(viewport);
            self.motions = motion.engine.MotionEngine.init(allocator);
            errdefer self.motions.deinit();
            self.renderer = try renderer_mod.GpuRenderer.init(allocator, dev, 65536);
            errdefer self.renderer.deinit();
            self.text = try renderer_mod.TextEngine.init(allocator, dev, 512, 512);
            errdefer self.text.deinit();
            self.text.bindRaster();
            self.labels = .empty;
            self.actions = .empty;
            self.scroll_offsets = .empty;
            self.drag = .{};
            self.next_gesture_id = 1;
            self.pending_reveal_focus = false;
            self.primary_family = null;
            self.keyboard_focus_visible = false;
            self.needs_paint = true;
            self.needs_rebuild = false;
            self.stats = .{};
            self.candidate_snap = null;
            self.candidate_w = 0;
            self.candidate_h = 0;
            self.displayed_snap = null;
            self.displayed_frame_seq = 0;

            self.loadDefaultFonts();
            self.app = try App.init(&self.graph);
            try self.rebuildAndCommit();
            return self;
        }

        pub fn destroy(self: *Self) void {
            if (self.candidate_snap) |*s| s.deinit();
            if (self.displayed_snap) |*s| s.deinit();
            var it = self.labels.valueIterator();
            while (it.next()) |entry| entry.label.deinit();
            self.labels.deinit(self.allocator);
            self.actions.deinit(self.allocator);
            self.scroll_offsets.deinit(self.allocator);
            self.text.deinit();
            self.renderer.deinit();
            self.motions.deinit();
            self.host.deinit();
            self.scopes.deinit();
            self.graph.deinit();
            const alloc = self.allocator;
            alloc.destroy(self);
        }

        fn loadDefaultFonts(self: *Self) void {
            const candidates = [_]struct { path: []const u8, family: []const u8 }{
                .{ .path = "/usr/share/fonts/google-noto/NotoSans-Regular.ttf", .family = "Noto Sans" },
                .{ .path = "/usr/share/fonts/liberation-sans-fonts/LiberationSans-Regular.ttf", .family = "Liberation Sans" },
                .{ .path = "/usr/share/fonts/adwaita-sans-fonts/AdwaitaSans-Regular.ttf", .family = "Adwaita Sans" },
            };
            for (candidates) |c| {
                if (self.text.loadFontFile(self.io, c.path, c.family, false)) |_| {
                    if (self.primary_family == null) self.primary_family = c.family;
                    break;
                } else |_| {}
            }
            // Optional Arabic fallback if installed on host.
            _ = self.text.loadFontFile(self.io, "/usr/share/fonts/google-noto-vf/NotoSansArabic[wght].ttf", "Noto Sans Arabic", false) catch {};
        }

        /// Rebuild `App.view`, atomically commit into `host.tree`, and atomically
        /// swap typed action bindings ONLY after commit succeeds.
        pub fn rebuildAndCommit(self: *Self) !void {
            const RecorderCtx = struct {
                alloc: std.mem.Allocator,
                pending: std.AutoHashMapUnmanaged(PendingActionKey, Action) = .empty,

                fn record(raw: ?*anyopaque, node_index: u32, event: ui.descriptor.HandlerEvent, bytes: []const u8) anyerror!void {
                    const rc: *@This() = @ptrCast(@alignCast(raw.?));
                    var act: Action = undefined;
                    if (@sizeOf(Action) > 0) {
                        @memcpy(std.mem.asBytes(&act), bytes[0..@sizeOf(Action)]);
                    }
                    try rc.pending.put(rc.alloc, .{ .node_index = node_index, .event = event }, act);
                }
            };
            var rctx: RecorderCtx = .{ .alloc = self.allocator };
            defer rctx.pending.deinit(self.allocator);

            var diag: ui.errors.Diagnostic = .{};
            try self.host.staged.begin(self.host.reconciler.nextEpoch());
            errdefer self.host.staged.end();

            var v = ui.View(Action).root(&self.host.staged, &self.graph, &diag, .{
                .ctx = &rctx,
                .record_fn = RecorderCtx.record,
            });
            self.stats.builder_runs += 1;
            try self.app.view(&v);
            self.host.staged.end();

            // Pre-allocate the next action table BEFORE committing so a failed
            // allocation can never leave `host.tree` and `self.actions` out of sync.
            var next_actions: std.AutoHashMapUnmanaged(ActionKey, Action) = .empty;
            errdefer next_actions.deinit(self.allocator);
            try next_actions.ensureTotalCapacity(self.allocator, @intCast(rctx.pending.count()));

            self.host.commitStaged() catch |err| {
                self.stats.failed_commits += 1;
                return err;
            };

            // Atomically construct the live (MountId, event) -> Action table from
            // the reconciler's committed staged->mount mapping.
            var pit = rctx.pending.iterator();
            while (pit.next()) |entry| {
                const pk = entry.key_ptr.*;
                for (self.host.reconciler.mounted_pairs.items) |pair| {
                    if (pair.staged_index == pk.node_index) {
                        next_actions.putAssumeCapacity(.{
                            .mount = pair.mount,
                            .event = pk.event,
                        }, entry.value_ptr.*);
                        break;
                    }
                }
            }
            // Cancel any active drag whose owner mount disappeared or changed key
            // BEFORE replacing `self.actions` so `.cancel` runs once on the old owner
            // and never mutates a recycled control.
            if (self.drag.mount.isValid()) {
                const still_valid = self.host.tree.isAlive(self.drag.mount) and
                    self.host.tree.keyOf(self.drag.mount).eql(self.drag.item_key);
                if (!still_valid) {
                    try self.cancelActiveDrag();
                }
            }
            self.actions.deinit(self.allocator);
            self.actions = next_actions;
            while (true) {
                var dead_scroll: ?ui.ids.MountId = null;
                var sit = self.scroll_offsets.keyIterator();
                while (sit.next()) |kp| {
                    if (!self.host.tree.isAlive(kp.*)) {
                        dead_scroll = kp.*;
                        break;
                    }
                }
                if (dead_scroll) |dm| {
                    _ = self.scroll_offsets.remove(dm);
                } else break;
            }
            self.stats.motions_pruned += self.motions.pruneDeadMounts(&self.host.tree, struct {
                fn alive(tree: *const ui.tree.MountTree, m: ui.ids.MountId) bool {
                    return tree.isAlive(m);
                }
            }.alive);
            self.stats.commits += 1;
            self.needs_rebuild = false;
            self.needs_paint = true;
        }

        pub fn discardCandidate(self: *Self) void {
            if (self.candidate_snap) |*s| {
                s.deinit();
                self.candidate_snap = null;
                self.candidate_w = 0;
                self.candidate_h = 0;
                self.stats.candidates_discarded += 1;
            }
        }

        pub fn candidateMatchesExtent(self: *const Self, width: u32, height: u32) bool {
            return self.candidate_snap != null and self.candidate_w == width and self.candidate_h == height;
        }

        /// Promote the candidate snapshot into `displayed_snap` ONLY after the
        /// frame succeeded with matching target extent.
        pub fn promoteCandidate(self: *Self) void {
            const cand = self.candidate_snap orelse return;
            if (self.displayed_snap) |*old| old.deinit();
            self.displayed_snap = cand;
            self.candidate_snap = null;
            self.candidate_w = 0;
            self.candidate_h = 0;
            self.displayed_frame_seq += 1;
            self.stats.displayed_promotions += 1;
            self.needs_paint = false;
        }

        fn dispatchAction(self: *Self, mount: ui.ids.MountId, event: ui.descriptor.HandlerEvent) !bool {
            const act = self.actions.get(.{ .mount = mount, .event = event }) orelse return false;
            self.stats.actions_dispatched += 1;
            try self.app.onAction(act);
            _ = try self.graph.flushBindings();
            self.needs_paint = true;
            return true;
        }

        pub fn setViewport(self: *Self, size: core.geometry.Size) void {
            if (!size.eql(self.host.viewport)) {
                self.host.setViewport(size);
                if (self.keyboard_focus_visible and self.host.focus.current().isValid()) {
                    self.pending_reveal_focus = true;
                }
                self.needs_paint = true;
            }
        }

        fn resolveDisplayedHit(self: *Self, pos: core.geometry.Point) ?ui.hit_test.HitResult {
            const snap = if (self.displayed_snap) |*s| s else return null;
            const sh = scene.picking.hitTestSnapshotDetailed(snap, pos.x, pos.y) orelse return null;
            const hn = self.host.tree.resolveConst(sh.mount) orelse return null;
            if (!hn.isVisible() or hn.isExiting()) return null;
            const np = self.host.tree.getPropsConst(sh.mount);
            return .{
                .mount = ui.ids.RoutedMount.init(self.host.tree.namespace, sh.mount),
                .local_point = core.geometry.Point.init(sh.local_point.x, sh.local_point.y),
                .window_rect = hn.rect,
                .actionable = if (np) |p| p.actionable else false,
            };
        }

        fn isDraggableMount(self: *const Self, mount: ui.ids.MountId) bool {
            const np = self.host.tree.getPropsConst(mount) orelse return false;
            for (np.items.items) |prop| {
                if (prop.tag == .draggable and prop.value == .bool_val) return prop.value.bool_val;
            }
            return false;
        }

        fn nearestScrollAncestor(self: *const Self, start: ui.ids.MountId) ?ui.ids.MountId {
            var cur = start;
            var guard: usize = 0;
            while (cur.isValid() and guard < 128) : (guard += 1) {
                const hn = self.host.tree.resolveConst(cur) orelse return null;
                if (hn.kindId() == .scroll) return cur;
                if (hn.parent == ui.hot_node.none_slot) return null;
                const p = self.host.tree.hot.items[hn.parent];
                cur = ui.ids.MountId.init(hn.parent, p.generation);
            }
            return null;
        }

        fn localPropOffsetOf(self: *const Self, mount: ui.ids.MountId) core.geometry.Point {
            var ox: f32 = 0;
            var oy: f32 = 0;
            if (self.host.tree.getPropsConst(mount)) |np| {
                for (np.items.items) |prop| {
                    if (prop.tag == .translate_x and prop.value == .f32_val) ox += prop.value.f32_val;
                    if (prop.tag == .translate_y and prop.value == .f32_val) oy += prop.value.f32_val;
                }
            }
            ox += @floatCast(self.motions.channelOffsetOf(mount, .translate_x));
            oy += @floatCast(self.motions.channelOffsetOf(mount, .translate_y));
            return core.geometry.Point.init(ox, oy);
        }

        fn maxScrollFor(self: *const Self, mount: ui.ids.MountId) f32 {
            const hn = self.host.tree.resolveConst(mount) orelse return 0;
            if (hn.kindId() != .scroll) return 0;
            var pad_bottom: f32 = 0;
            if (self.host.tree.getPropsConst(mount)) |np| {
                for (np.items.items) |prop| {
                    if (prop.tag == .padding and prop.value == .insets) pad_bottom = prop.value.insets.bottom;
                }
            }
            var content_bottom: f32 = 0;
            var child = hn.first_child;
            while (child != ui.hot_node.none_slot) {
                const cn = self.host.tree.hot.items[child];
                if (cn.isVisible()) {
                    const cid = ui.ids.MountId.init(child, cn.generation);
                    const off = self.localPropOffsetOf(cid);
                    const bottom = cn.rect.origin.y + off.y + cn.rect.size.height;
                    if (bottom > content_bottom) content_bottom = bottom;
                }
                child = cn.next_sibling;
            }
            return @max(0.0, content_bottom + pad_bottom - hn.rect.size.height);
        }

        fn scrollBy(self: *Self, scroll_mount: ui.ids.MountId, delta_y: f32) !f32 {
            const max_s = self.maxScrollFor(scroll_mount);
            const cur = self.scroll_offsets.get(scroll_mount) orelse 0;
            const next = std.math.clamp(cur + delta_y, 0.0, max_s);
            const consumed = next - cur;
            if (@abs(consumed) < 0.001) return 0.0;
            try self.scroll_offsets.put(self.allocator, scroll_mount, next);
            self.stats.scroll_events += 1;
            self.needs_paint = true;
            return consumed;
        }

        /// Explicit scroll chaining policy: wheel delta keeps fractional precision
        /// (`wheel_dy * 40.0` logical px) and propagates any unconsumed residual at
        /// a scroll boundary upward to enclosing `.scroll` ancestors.
        fn scrollChainFrom(self: *Self, start: ui.ids.MountId, delta_y: f32) !f32 {
            var remaining = delta_y;
            var total_consumed: f32 = 0;
            var cur = start;
            var guard: usize = 0;
            while (cur.isValid() and @abs(remaining) > 0.001 and guard < 128) : (guard += 1) {
                const hn = self.host.tree.resolveConst(cur) orelse break;
                if (hn.kindId() == .scroll) {
                    const c = try self.scrollBy(cur, remaining);
                    remaining -= c;
                    total_consumed += c;
                }
                if (hn.parent == ui.hot_node.none_slot) break;
                const p = self.host.tree.hot.items[hn.parent];
                cur = ui.ids.MountId.init(hn.parent, p.generation);
            }
            return total_consumed;
        }

        /// Compute `[top, bottom]` of `target` inside `ancestor_scroll`'s unscrolled
        /// content coordinate space, accounting for intermediate scroll offsets and
        /// effective reactive/motion vertical translations.
        pub fn spanInScrollAncestor(
            self: *const Self,
            target: ui.ids.MountId,
            ancestor_scroll: ui.ids.MountId,
        ) ?struct { top: f32, bottom: f32, view_h: f32, scroll_y: f32, max_scroll: f32 } {
            const target_hn = self.host.tree.resolveConst(target) orelse return null;
            const target_off = self.localPropOffsetOf(target);
            var top: f32 = target_hn.rect.origin.y + target_off.y;
            var bottom: f32 = top + target_hn.rect.size.height;

            var slot = target_hn.parent;
            var guard: usize = 0;
            while (slot != ui.hot_node.none_slot and guard < 128) : (guard += 1) {
                const pn = self.host.tree.hot.items[slot];
                const pid = ui.ids.MountId.init(slot, pn.generation);
                if (pid.eql(ancestor_scroll)) {
                    const max_s = self.maxScrollFor(ancestor_scroll);
                    const cur_s = std.math.clamp(self.scroll_offsets.get(ancestor_scroll) orelse 0, 0.0, max_s);
                    return .{
                        .top = top,
                        .bottom = bottom,
                        .view_h = pn.rect.size.height,
                        .scroll_y = cur_s,
                        .max_scroll = max_s,
                    };
                }
                if (pn.kindId() == .scroll) {
                    const inner_max = self.maxScrollFor(pid);
                    const inner_s = std.math.clamp(self.scroll_offsets.get(pid) orelse 0, 0.0, inner_max);
                    top -= inner_s;
                    bottom -= inner_s;
                }
                const poff = self.localPropOffsetOf(pid);
                top += pn.rect.origin.y + poff.y;
                bottom += pn.rect.origin.y + poff.y;
                slot = pn.parent;
            }
            return null;
        }

        /// Check whether `target` is completely unclipped inside every enclosing
        /// `.scroll` ancestor (used to prevent blind Enter/Space activation of an
        /// intentionally scrolled-away item).
        pub fn isMountVisibleInScrollAncestors(self: *const Self, target: ui.ids.MountId) bool {
            const hn = self.host.tree.resolveConst(target) orelse return false;
            var slot = hn.parent;
            var guard: usize = 0;
            while (slot != ui.hot_node.none_slot and guard < 128) : (guard += 1) {
                const pn = self.host.tree.hot.items[slot];
                const pid = ui.ids.MountId.init(slot, pn.generation);
                if (pn.kindId() == .scroll) {
                    const span = self.spanInScrollAncestor(target, pid) orelse return false;
                    const vis_top = span.top - span.scroll_y;
                    const vis_bottom = span.bottom - span.scroll_y;
                    const item_h = span.bottom - span.top;
                    if (item_h >= span.view_h) {
                        if (vis_bottom <= 0.5 or vis_top >= span.view_h - 0.5) return false;
                    } else if (vis_top < -1.0 or vis_bottom > span.view_h + 1.0) {
                        return false;
                    }
                }
                slot = pn.parent;
            }
            return true;
        }

        /// Reveal `target` (including its focus ring margin) across all nested
        /// `.scroll` ancestors, updating innermost first so outer ancestors see the
        /// adjusted inner offset.
        pub fn revealMount(self: *Self, target: ui.ids.MountId) !bool {
            const hn = self.host.tree.resolveConst(target) orelse return false;
            const focus_margin: f32 = 6.0;
            var moved = false;
            var slot = hn.parent;
            var guard: usize = 0;
            while (slot != ui.hot_node.none_slot and guard < 128) : (guard += 1) {
                const pn = self.host.tree.hot.items[slot];
                const pid = ui.ids.MountId.init(slot, pn.generation);
                if (pn.kindId() == .scroll) {
                    if (self.spanInScrollAncestor(target, pid)) |span| {
                        const item_h = span.bottom - span.top;
                        var next_s = span.scroll_y;
                        if (item_h + 2.0 * focus_margin >= span.view_h) {
                            next_s = span.top;
                        } else if (span.top - focus_margin < span.scroll_y) {
                            next_s = span.top - focus_margin;
                        } else if (span.bottom + focus_margin > span.scroll_y + span.view_h) {
                            next_s = span.bottom + focus_margin - span.view_h;
                        }
                        next_s = std.math.clamp(next_s, 0.0, span.max_scroll);
                        if (@abs(next_s - span.scroll_y) >= 0.01) {
                            try self.scroll_offsets.put(self.allocator, pid, next_s);
                            self.stats.scroll_events += 1;
                            self.needs_paint = true;
                            moved = true;
                        }
                    }
                }
                slot = pn.parent;
            }
            return moved;
        }

        pub fn scrollOffsetOf(self: *const Self, key: anytype) !f32 {
            const mid = (try self.resolveMountByKey(key)) orelse return 0;
            return self.scroll_offsets.get(mid) orelse 0;
        }

        pub fn maxScrollOf(self: *const Self, key: anytype) !f32 {
            const mid = (try self.resolveMountByKey(key)) orelse return 0;
            return self.maxScrollFor(mid);
        }

        pub fn hasActiveDrag(self: *const Self) bool {
            return self.drag.mount.isValid() and self.drag.started;
        }

        fn mintGestureId(self: *Self) u64 {
            const id = self.next_gesture_id;
            self.next_gesture_id +%= 1;
            if (self.next_gesture_id == 0) self.next_gesture_id = 1;
            return id;
        }

        fn dispatchDragEvent(self: *Self, mount: ui.ids.MountId, ev: DragEvent) !void {
            if (!@hasDecl(App, "onDragEvent")) return;
            const act = self.actions.get(.{ .mount = mount, .event = .activate }) orelse return;
            try self.app.onDragEvent(act, ev);
            _ = try self.graph.flushBindings();
            self.needs_paint = true;
        }

        fn cancelActiveDrag(self: *Self) !void {
            const was_mount = self.drag.mount;
            const was_started = self.drag.started;
            const was_gid = self.drag.gesture_id;
            // Clear BEFORE invoking callback so re-entrant events cannot double-cancel.
            self.drag = .{};
            if (!was_mount.isValid()) return;
            self.host.input.releaseCapture();
            self.host.input.press.cancel();
            if (was_started) {
                self.stats.drags_cancelled += 1;
                try self.dispatchDragEvent(was_mount, .{
                    .phase = .cancel,
                    .gesture_id = was_gid,
                    .total_dx = 0,
                    .total_dy = 0,
                    .dx = 0,
                    .dy = 0,
                });
            }
            self.needs_paint = true;
        }

        /// Clear hover state when the native pointer leaves the client area without
        /// cancelling capture or emitting synthetic coordinates into active drags.
        pub fn handlePointerLeave(self: *Self) void {
            if (self.host.input.onPointerLeave()) {
                self.needs_paint = true;
            }
        }

        pub fn handlePointer(self: *Self, ev: ui.input_router.PointerEvent) !void {
            const prev_hover = self.host.input.hovered;
            const prev_cap = self.host.input.captured;
            const prev_focus = self.host.focus.current();
            if (ev.kind == .down) self.keyboard_focus_visible = false;

            // Route strictly against the most recently presented snapshot.
            // Before any frame is presented, nothing is displayed to hit.
            if (self.displayed_snap == null) return;

            if (ev.kind == .cancel) {
                try self.cancelActiveDrag();
            }

            // When releasing outside the native client area, never hit-test stale
            // interior `pointer_pos` (avoids accidental click activation on release).
            const resolved: ?ui.hit_test.HitResult = if (!ev.in_window and ev.kind == .up)
                null
            else
                self.resolveDisplayedHit(ev.position);
            const cap_local: ?core.geometry.Point = if (self.host.input.captured.isValid()) blk: {
                const pt = scene.picking.screenToMountLocal(&self.displayed_snap.?, self.host.input.captured, ev.position.x, ev.position.y) orelse break :blk null;
                break :blk core.geometry.Point.init(pt.x, pt.y);
            } else null;

            const out = self.host.input.handlePointerResolved(
                &self.host.tree,
                &self.host.overlays,
                &self.host.focus,
                ev,
                resolved,
                cap_local,
            );
            if (!prev_hover.eql(self.host.input.hovered) or
                !prev_cap.eql(self.host.input.captured) or
                !prev_focus.eql(self.host.focus.current()))
            {
                self.needs_paint = true;
            }

            switch (ev.kind) {
                .down => {
                    if (out.captured and self.isDraggableMount(out.captured_target)) {
                        self.drag = .{
                            .mount = out.captured_target,
                            .item_key = self.host.tree.keyOf(out.captured_target),
                            .gesture_id = 0,
                            .press_pos = ev.position,
                            .last_pos = ev.position,
                            .started = false,
                        };
                    } else {
                        self.drag = .{};
                    }
                },
                .move => {
                    if (self.drag.mount.isValid()) {
                        const valid = self.host.input.captured.eql(self.drag.mount) and
                            self.host.tree.isAlive(self.drag.mount) and
                            self.host.tree.keyOf(self.drag.mount).eql(self.drag.item_key);
                        if (!valid) {
                            try self.cancelActiveDrag();
                        } else {
                            if (!self.drag.started) {
                                const ddx = ev.position.x - self.drag.press_pos.x;
                                const ddy = ev.position.y - self.drag.press_pos.y;
                                if (@sqrt(ddx * ddx + ddy * ddy) >= DragState.threshold_px) {
                                    self.drag.gesture_id = self.mintGestureId();
                                    self.drag.started = true;
                                    self.stats.drags_started += 1;
                                    try self.dispatchDragEvent(self.drag.mount, .{
                                        .phase = .begin,
                                        .gesture_id = self.drag.gesture_id,
                                        .total_dx = 0,
                                        .total_dy = 0,
                                        .dx = 0,
                                        .dy = 0,
                                    });
                                }
                            }
                            if (self.drag.started) {
                                const dx = ev.position.x - self.drag.last_pos.x;
                                const dy = ev.position.y - self.drag.last_pos.y;
                                const total_dx = ev.position.x - self.drag.press_pos.x;
                                const total_dy = ev.position.y - self.drag.press_pos.y;
                                self.drag.last_pos = ev.position;
                                if (dx != 0 or dy != 0) {
                                    try self.dispatchDragEvent(self.drag.mount, .{
                                        .phase = .update,
                                        .gesture_id = self.drag.gesture_id,
                                        .total_dx = total_dx,
                                        .total_dy = total_dy,
                                        .dx = dx,
                                        .dy = dy,
                                    });
                                }
                            }
                        }
                    }
                },
                .up => {
                    var suppress_click = false;
                    if (self.drag.mount.isValid()) {
                        const was_started = self.drag.started;
                        const was_mount = self.drag.mount;
                        const was_key = self.drag.item_key;
                        const was_gid = self.drag.gesture_id;
                        const total_dx = self.drag.last_pos.x - self.drag.press_pos.x;
                        const total_dy = self.drag.last_pos.y - self.drag.press_pos.y;
                        self.drag = .{};
                        if (was_started) {
                            suppress_click = true;
                            if (self.host.tree.isAlive(was_mount) and self.host.tree.keyOf(was_mount).eql(was_key)) {
                                self.stats.drags_committed += 1;
                                try self.dispatchDragEvent(was_mount, .{
                                    .phase = .commit,
                                    .gesture_id = was_gid,
                                    .total_dx = total_dx,
                                    .total_dy = total_dy,
                                    .dx = 0,
                                    .dy = 0,
                                });
                            }
                        }
                    }
                    if (!suppress_click and out.activated.isValid()) {
                        _ = try self.dispatchAction(out.activated, .activate);
                    }
                },
                .wheel => {
                    const wheel_step_px: f32 = 40.0;
                    _ = try self.scrollChainFrom(out.hit, ev.wheel_dy * wheel_step_px);
                },
                .cancel => {},
            }
        }

        pub fn handleKey(self: *Self, ev: ui.input_router.KeyEvent) !void {
            if (ev.down and ev.code == .escape and self.drag.mount.isValid()) {
                try self.cancelActiveDrag();
                return;
            }
            // Explicit hidden-activation policy: if Enter/Space targets a focused
            // control that was scrolled out of view, reveal it first instead of
            // activating it invisibly. A subsequent press activates visibly.
            if (ev.down and (ev.code == .space or ev.code == .enter)) {
                const cur = self.host.focus.current();
                if (cur.isValid() and !self.isMountVisibleInScrollAncestors(cur)) {
                    self.keyboard_focus_visible = true;
                    self.pending_reveal_focus = false;
                    _ = try self.revealMount(cur);
                    self.needs_paint = true;
                    return;
                }
            }
            const out = try self.host.handleKey(ev);
            if (ev.down and ev.code == .tab) {
                const focused_now = self.host.focus.current();
                self.keyboard_focus_visible = focused_now.isValid();
                self.pending_reveal_focus = self.keyboard_focus_visible;
                if (focused_now.isValid() and !self.needs_rebuild and self.host.layout.stats.layout_runs > 0) {
                    _ = try self.revealMount(focused_now);
                    self.pending_reveal_focus = false;
                }
                self.needs_paint = true;
            }
            if (out.activated.isValid()) {
                _ = try self.dispatchAction(out.activated, .activate);
                return;
            }
            if (!ev.down) return;
            const focused = self.host.focus.current();
            if (!focused.isValid()) return;
            if (self.isDraggableMount(focused) and @hasDecl(App, "onDragEvent")) {
                const step: f32 = 12.0;
                const d: ?struct { x: f32, y: f32 } = switch (ev.code) {
                    .arrow_left => .{ .x = -step, .y = 0 },
                    .arrow_right => .{ .x = step, .y = 0 },
                    .arrow_up => .{ .x = 0, .y = -step },
                    .arrow_down => .{ .x = 0, .y = step },
                    else => null,
                };
                if (d) |delta| {
                    if (!self.drag.started) {
                        const gid = self.mintGestureId();
                        try self.dispatchDragEvent(focused, .{ .phase = .begin, .gesture_id = gid, .total_dx = 0, .total_dy = 0, .dx = 0, .dy = 0 });
                        try self.dispatchDragEvent(focused, .{ .phase = .update, .gesture_id = gid, .total_dx = delta.x, .total_dy = delta.y, .dx = delta.x, .dy = delta.y });
                        try self.dispatchDragEvent(focused, .{ .phase = .commit, .gesture_id = gid, .total_dx = delta.x, .total_dy = delta.y, .dx = 0, .dy = 0 });
                        return;
                    }
                }
            }
            if (self.nearestScrollAncestor(focused)) |sm| {
                const delta: ?f32 = switch (ev.code) {
                    .arrow_down => 40.0,
                    .arrow_up => -40.0,
                    .page_down => 120.0,
                    .page_up => -120.0,
                    .home => -(self.scroll_offsets.get(sm) orelse 0.0),
                    .end => self.maxScrollFor(sm) - (self.scroll_offsets.get(sm) orelse 0.0),
                    else => null,
                };
                if (delta) |d| _ = try self.scrollChainFrom(sm, d);
            }
        }

        pub fn handleWindowUnfocused(self: *Self) void {
            if (self.drag.mount.isValid()) {
                self.cancelActiveDrag() catch {};
            }
            self.host.handleWindowUnfocused();
            self.needs_paint = true;
        }

        pub fn setReduceMotion(self: *Self, enabled: bool) void {
            self.motions.setReduceMotion(enabled);
        }

        /// Resolve a unique live mount by its authored `Key` without exposing
        /// internal mount slots or action maps. Returns `error.AmbiguousKey` if
        /// multiple live mounts share the same key.
        pub fn resolveMountByKey(self: *const Self, key: anytype) !?ui.ids.MountId {
            const target_key = ui.ids.normalizeKey(key);
            var found: ?ui.ids.MountId = null;
            for (self.host.tree.hot.items, 0..) |hn, slot| {
                if (!hn.isAlive()) continue;
                const mid = ui.ids.MountId.init(@intCast(slot), hn.generation);
                if (self.host.tree.keyOf(mid).eql(target_key)) {
                    if (found != null) return error.AmbiguousKey;
                    found = mid;
                }
            }
            return found;
        }

        /// Start a spring motion targeting a control identified by its public
        /// authored `Key`. Returns `false` if no live mount matches `key`.
        pub fn startSpringOn(self: *Self, req: MotionRequest) !bool {
            const mid = (try self.resolveMountByKey(req.key)) orelse return false;
            _ = try self.motions.startSpring(
                motion.ids.TrackKey.init(mid, req.channel, req.user_key),
                req.initial,
                req.target,
                req.params,
                req.priority,
            );
            self.needs_paint = true;
            return true;
        }

        fn readMountText(self: *const Self, mount: ui.ids.MountId, buf: *[64]u8) ?[]const u8 {
            const hn = self.host.tree.resolveConst(mount) orelse return null;
            const np = self.host.tree.getPropsConst(mount) orelse return null;
            if (hn.kindId() == .number) {
                for (np.items.items) |prop| {
                    if (prop.tag == .number_value and prop.value == .int_val) {
                        return std.fmt.bufPrint(buf, "{d}", .{prop.value.int_val}) catch null;
                    }
                }
                return "0";
            }
            if (np.label_text.isValid()) {
                return self.host.tree.texts.get(np.label_text);
            }
            return null;
        }

        fn syncLabels(self: *Self) !void {
            // Prune dead mounts first.
            var dead: std.ArrayList(ui.ids.MountId) = .empty;
            defer dead.deinit(self.allocator);
            var lit = self.labels.iterator();
            while (lit.next()) |e| {
                if (!self.host.tree.isAlive(e.key_ptr.*)) {
                    try dead.append(self.allocator, e.key_ptr.*);
                }
            }
            for (dead.items) |mid| {
                if (self.labels.fetchRemove(mid)) |kv| {
                    var cl = kv.value;
                    cl.label.deinit();
                }
            }

            // Walk live visible mounts and shape any new/changed text or numbers.
            var stack: std.ArrayList(ui.ids.MountId) = .empty;
            defer stack.deinit(self.allocator);
            try stack.append(self.allocator, self.host.tree.root_id);
            while (stack.pop()) |mid| {
                const hn = self.host.tree.resolveConst(mid) orelse continue;
                if (!hn.isVisible()) continue;

                const kind = hn.kindId();
                if (kind == .label or kind == .heading or kind == .number or kind == .button) {
                    var tmp_buf: [64]u8 = undefined;
                    if (self.readMountText(mid, &tmp_buf)) |txt| {
                        var role: ui.props.TextRole = if (kind == .number) .number else .body;
                        var explicit_fs: ?f32 = null;
                        if (self.host.tree.getPropsConst(mid)) |np| {
                            for (np.items.items) |prop| {
                                if (prop.tag == .text_role) role = prop.value.text_role_val;
                                if (prop.tag == .font_size) explicit_fs = prop.value.f32_val;
                            }
                        }
                        const fs = defaultFontSizeFor(role, explicit_fs);
                        const lh = fs * 1.25;
                        const gop = try self.labels.getOrPut(self.allocator, mid);
                        if (!gop.found_existing) {
                            gop.value_ptr.* = .{
                                .label = try renderer_mod.ShapedLabel.init(self.allocator, fs, lh),
                            };
                        }
                        const reshaped = try gop.value_ptr.label.update(&self.text, .{
                            .text = txt,
                            .font_size = fs,
                            .line_height = lh,
                            .max_width = null,
                            .wrap = .none,
                            .family = self.primary_family,
                        });
                        if (reshaped) self.stats.text_reshapes += 1;
                    }
                }

                var child = hn.first_child;
                while (child != ui.hot_node.none_slot) {
                    const cn = self.host.tree.hot.items[child];
                    try stack.append(self.allocator, ui.ids.MountId.init(child, cn.generation));
                    child = cn.next_sibling;
                }
            }
        }

        fn measureCallback(raw: ?*anyopaque, mount: ui.ids.MountId, _: ?f32, _: ?f32) core.geometry.Size {
            const self: *Self = @ptrCast(@alignCast(raw.?));
            const hn = self.host.tree.resolveConst(mount) orelse return core.geometry.Size.zero;
            if (self.labels.get(mount)) |entry| {
                const w = @ceil(entry.label.measured_width);
                const h = @ceil(entry.label.measured_height);
                if (hn.kindId() == .button) {
                    return core.geometry.Size.init(@max(w + 28.0, 48.0), @max(h + 16.0, 40.0));
                }
                return core.geometry.Size.init(@max(w + 2.0, 4.0), @max(h, 16.0));
            }
            return core.geometry.Size.zero;
        }

        fn emitVisualTree(
            self: *Self,
            snap: *scene.snapshot.SceneSnapshot,
            mount: ui.ids.MountId,
            parent_t: scene.ids.TransformId,
            parent_c: scene.ids.ClipId,
            parent_e: scene.ids.EffectId,
            frame_num: u64,
            target_is_srgb: bool,
        ) !void {
            const hn = self.host.tree.resolveConst(mount) orelse return;
            if (!hn.isVisible()) return;

            const tx = try snap.transforms.add(parent_t, scene.geometry.Mat4.translation(hn.rect.origin.x, hn.rect.origin.y, 0));
            var clip_id = parent_c;
            var eff_id = parent_e;

            var bg_col = scene.color_space.LinearPremul.transparent;
            var fg_col = Palette.text_primary;
            var border_col = scene.color_space.LinearPremul.transparent;
            var border_w: f32 = 0;
            var radius: f32 = 0;
            var clip_mode: ui.props.ClipMode = .none;
            var clip_radius: f32 = 0;
            var opacity: f32 = 1.0;
            var shadow_sigma: f64 = 0;
            var variant: ui.props.ButtonVariant = .primary;
            var pointer_transparent = false;
            var prop_tx: f32 = 0;
            var prop_ty: f32 = 0;

            if (self.host.tree.getPropsConst(mount)) |np| {
                for (np.items.items) |prop| {
                    switch (prop.tag) {
                        .background_color => {
                            const c = prop.value.color;
                            bg_col = scene.color_space.LinearPremul.fromSrgb(c.r, c.g, c.b, c.a);
                        },
                        .foreground_color => {
                            const c = prop.value.color;
                            fg_col = scene.color_space.LinearPremul.fromSrgb(c.r, c.g, c.b, c.a);
                        },
                        .border_color => {
                            const c = prop.value.color;
                            border_col = scene.color_space.LinearPremul.fromSrgb(c.r, c.g, c.b, c.a);
                        },
                        .border_width => border_w = prop.value.f32_val,
                        .corner_radius => radius = prop.value.f32_val,
                        .opacity => opacity = prop.value.f32_val,
                        .translate_x => prop_tx = prop.value.f32_val,
                        .translate_y => prop_ty = prop.value.f32_val,
                        .clip_mode => clip_mode = prop.value.clip_val,
                        .clip_radius => clip_radius = prop.value.f32_val,
                        .shadow_radius => shadow_sigma = prop.value.f32_val,
                        .button_variant => variant = prop.value.variant_val,
                        .pointer_transparent => pointer_transparent = prop.value.bool_val,
                        else => {},
                    }
                }
            }
            if (prop_tx != 0 or prop_ty != 0) {
                try snap.transforms.setLocal(tx, scene.geometry.Mat4.translation(hn.rect.origin.x + prop_tx, hn.rect.origin.y + prop_ty, 0));
            }

            const kind = hn.kindId();
            const is_hovered = self.host.input.hovered.eql(mount);
            const is_pressed = self.host.input.captured.eql(mount) and is_hovered;
            const is_focused = self.host.focus.current().eql(mount);

            if (kind == .button) {
                if (!hn.isEnabled()) {
                    bg_col = Palette.disabled_bg;
                    border_col = Palette.disabled_border;
                    border_w = 1.0;
                    fg_col = Palette.text_disabled;
                } else {
                    switch (variant) {
                        .primary => bg_col = if (is_pressed) Palette.primary_press else if (is_hovered) Palette.primary_hover else Palette.primary_bg,
                        .secondary => bg_col = if (is_pressed) Palette.secondary_press else if (is_hovered) Palette.secondary_hover else Palette.secondary_bg,
                        .quiet => {
                            bg_col = if (is_pressed) Palette.quiet_press else if (is_hovered) Palette.quiet_hover else Palette.quiet_bg;
                            border_col = Palette.quiet_border;
                            border_w = 1.0;
                        },
                        .destructive => bg_col = if (is_pressed) Palette.destructive_press else if (is_hovered) Palette.destructive_hover else Palette.destructive_bg,
                    }
                    fg_col = Palette.text_primary;
                }
                if (radius == 0) radius = 8.0;
            }

            const local_rect = scene.geometry.Rect.init(0, 0, hn.rect.size.width, hn.rect.size.height);
            const is_scroll = kind == .scroll;
            if (clip_mode != .none or is_scroll) {
                const eff_r = if (clip_radius > 0) clip_radius else radius;
                const ckind: scene.clip_tree.ClipKind = if (clip_mode == .rounded or (clip_mode != .none and eff_r > 0)) .rounded_rect else .rect;
                clip_id = try snap.clips.add(parent_c, tx, ckind, .{
                    .rect = local_rect,
                    .radii = scene.geometry.CornerRadii.uniform(if (ckind == .rounded_rect) eff_r else 0),
                });
            }
            var child_tx = tx;
            var scroll_max: f32 = 0;
            var scroll_y: f32 = 0;
            if (is_scroll) {
                scroll_max = self.maxScrollFor(mount);
                scroll_y = std.math.clamp(self.scroll_offsets.get(mount) orelse 0, 0.0, scroll_max);
                if (self.scroll_offsets.contains(mount)) {
                    self.scroll_offsets.put(self.allocator, mount, scroll_y) catch {};
                }
                if (scroll_y != 0) {
                    child_tx = try snap.transforms.add(tx, scene.geometry.Mat4.translation(0, -scroll_y, 0));
                }
            }
            const has_group = opacity < 0.9999;
            if (has_group) {
                eff_id = try snap.effects.add(eff_id, .{ .opacity = opacity });
                try snap.paint.emit(.{
                    .kind = .group_push,
                    .transform = tx,
                    .clip = clip_id,
                    .effect = eff_id,
                    .local_bounds = scene.geometry.Rect.zero,
                    .ink_bounds = .{ .rect = scene.geometry.Rect.zero },
                    .group_opacity = opacity,
                    .mount = mount,
                });
            }

            _ = try snap.addLayer(.{
                .id = scene.ids.SceneNodeId.init(0, mount.generation),
                .mount = mount,
                .transform_id = tx,
                .clip_id = clip_id,
                .effect_id = eff_id,
                .x = hn.rect.origin.x,
                .y = hn.rect.origin.y,
                .width = hn.rect.size.width,
                .height = hn.rect.size.height,
                .opacity = opacity,
                .pointer_transparent = pointer_transparent,
            });

            if (shadow_sigma > 0) {
                try snap.paint.emit(.{
                    .kind = .shadow,
                    .transform = tx,
                    .clip = clip_id,
                    .effect = eff_id,
                    .local_bounds = local_rect,
                    .ink_bounds = scene.geometry.InkBounds.fromRect(local_rect).expand(scene.geometry.InkBounds.blurHaloPx(shadow_sigma, snap.scale_factor)),
                    .radii = scene.geometry.CornerRadii.uniform(radius),
                    .color = .{ .r = 0, .g = 0, .b = 0, .a = 0.4 },
                    .blur_sigma = shadow_sigma,
                    .mount = mount,
                });
            }
            if (bg_col.a > 0) {
                const out_bg = encodeForTarget(bg_col, target_is_srgb);
                if (radius > 0) {
                    try snap.paint.emitRoundedRect(tx, clip_id, eff_id, .{
                        .rect = local_rect,
                        .radii = scene.geometry.CornerRadii.uniform(radius),
                    }, out_bg, mount);
                } else {
                    try snap.paint.emitSolidRect(tx, clip_id, eff_id, local_rect, out_bg, mount);
                }
            }
            if (border_w > 0 and border_col.a > 0) {
                try snap.paint.emit(.{
                    .kind = .border,
                    .transform = tx,
                    .clip = clip_id,
                    .effect = eff_id,
                    .local_bounds = local_rect,
                    .ink_bounds = scene.geometry.InkBounds.fromRect(local_rect).expand(1.0),
                    .radii = scene.geometry.CornerRadii.uniform(radius),
                    .border_width = border_w,
                    .color = encodeForTarget(border_col, target_is_srgb),
                    .mount = mount,
                });
            }
            // Visible keyboard focus ring rendered outside/around the focused control.
            if (is_focused and hn.isEnabled() and self.keyboard_focus_visible) {
                const ring_rect = scene.geometry.Rect.init(-3.0, -3.0, hn.rect.size.width + 6.0, hn.rect.size.height + 6.0);
                try snap.paint.emit(.{
                    .kind = .border,
                    .transform = tx,
                    .clip = parent_c,
                    .effect = eff_id,
                    .local_bounds = ring_rect,
                    .ink_bounds = scene.geometry.InkBounds.fromRect(ring_rect).expand(1.0),
                    .radii = scene.geometry.CornerRadii.uniform(radius + 3.0),
                    .border_width = 2.5,
                    .color = encodeForTarget(Palette.focus_ring, target_is_srgb),
                    .mount = mount,
                });
            }

            // Automatic Cozmic glyph emission for labels, headings, numbers, and button titles.
            if (self.labels.get(mount)) |entry| {
                const ox: f32 = if (kind == .button)
                    @max(0.0, (hn.rect.size.width - entry.label.measured_width) * 0.5)
                else
                    0.0;
                const oy: f32 = if (kind == .button)
                    @max(0.0, (hn.rect.size.height - entry.label.measured_height) * 0.5)
                else
                    0.0;
                _ = try entry.label.emitToSnapshot(
                    &self.text,
                    snap,
                    tx,
                    clip_id,
                    eff_id,
                    ox,
                    oy,
                    encodeForTarget(fg_col, target_is_srgb),
                    mount,
                    frame_num,
                );
            }

            var child = hn.first_child;
            while (child != ui.hot_node.none_slot) {
                const cn = self.host.tree.hot.items[child];
                try self.emitVisualTree(snap, ui.ids.MountId.init(child, cn.generation), child_tx, clip_id, eff_id, frame_num, target_is_srgb);
                child = cn.next_sibling;
            }

            if (is_scroll and scroll_max > 0 and hn.rect.size.height > 8) {
                const vh = hn.rect.size.height;
                const total_h = vh + scroll_max;
                const thumb_h = @max(24.0, vh * (vh / total_h));
                const thumb_y = (scroll_y / scroll_max) * (vh - thumb_h);
                const track_x = @max(0.0, hn.rect.size.width - 7.0);
                const track_rect = scene.geometry.Rect.init(track_x, 2.0, 4.0, @max(0.0, vh - 4.0));
                const thumb_rect = scene.geometry.Rect.init(track_x, thumb_y, 4.0, thumb_h);
                try snap.paint.emitRoundedRect(tx, clip_id, eff_id, .{
                    .rect = track_rect,
                    .radii = scene.geometry.CornerRadii.uniform(2.0),
                }, encodeForTarget(scene.color_space.LinearPremul.fromSrgbHex(0x1e293b, 0.7), target_is_srgb), mount);
                try snap.paint.emitRoundedRect(tx, clip_id, eff_id, .{
                    .rect = thumb_rect,
                    .radii = scene.geometry.CornerRadii.uniform(2.0),
                }, encodeForTarget(scene.color_space.LinearPremul.fromSrgbHex(0x64748b, 0.9), target_is_srgb), mount);
            }

            if (has_group) {
                try snap.paint.emit(.{
                    .kind = .group_pop,
                    .transform = tx,
                    .clip = clip_id,
                    .effect = eff_id,
                    .local_bounds = scene.geometry.Rect.zero,
                    .ink_bounds = .{ .rect = scene.geometry.Rect.zero },
                    .group_opacity = opacity,
                    .mount = mount,
                });
            }
        }

        /// Authoritative prepare-before-acquire stage shared by both native
        /// swapchain presentation and offscreen regression tests.
        pub fn prepareFrame(
            self: *Self,
            now: core.time.Instant,
            dt_s: f64,
            scale_factor: f64,
            target_sig: renderer_mod.gpu_renderer.TargetSignature,
            viewport_w: u32,
            viewport_h: u32,
            clear_color: scene.color_space.LinearPremul,
        ) !renderer_mod.gpu_renderer.PreparedFrame {
            if (self.needs_rebuild) try self.rebuildAndCommit();
            _ = try self.motions.tick(dt_s);

            try self.syncLabels();
            self.host.layout.setMeasureCallback(self, measureCallback);
            const fr = try self.host.endFrame(now);
            self.allocator.free(fr.semantic_patches);
            self.stats.layout_runs = self.host.layout.stats.layout_runs;
            if (self.pending_reveal_focus) {
                self.pending_reveal_focus = false;
                if (self.host.focus.current().isValid()) {
                    _ = try self.revealMount(self.host.focus.current());
                }
            }

            var snap = try scene.snapshot.SceneSnapshot.init(
                self.allocator,
                @enumFromInt(self.host.frame_number),
                .{ .device = 1, .surface = 1, .scene = self.host.frame_number, .sequence = 0 },
                scene.geometry.Rect.init(0, 0, self.host.viewport.width, self.host.viewport.height),
                scale_factor,
            );
            errdefer snap.deinit();

            const target_is_srgb = isSrgbFormat(target_sig.color_format);
            try self.emitVisualTree(
                &snap,
                self.host.tree.root_id,
                snap.transforms.root_id,
                snap.clips.root_id,
                snap.effects.root_id,
                self.host.frame_number,
                target_is_srgb,
            );
            try renderer_mod.frame_driver.applyMotionToSnapshot(&self.motions, &snap);

            if (self.candidate_snap) |*old| {
                old.deinit();
                self.candidate_snap = null;
                self.stats.candidates_discarded += 1;
            }
            self.candidate_snap = snap;
            self.candidate_w = viewport_w;
            self.candidate_h = viewport_h;
            errdefer self.discardCandidate();

            return self.renderer.prepareSnapshot(
                &self.candidate_snap.?,
                target_sig,
                viewport_w,
                viewport_h,
                encodeForTarget(clear_color, target_is_srgb),
                self.text.resolver(),
            );
        }

        pub fn renderOffscreen(
            self: *Self,
            now: core.time.Instant,
            dt_s: f64,
            scale_factor: f64,
            target: *const renderer_mod.gpu_renderer.OffscreenTarget,
            clear_color: scene.color_space.LinearPremul,
        ) !void {
            const prep = try self.prepareFrame(now, dt_s, scale_factor, target.signature, target.width, target.height, clear_color);
            errdefer self.discardCandidate();
            if (!self.candidateMatchesExtent(target.width, target.height)) {
                self.stats.extent_mismatches += 1;
                self.discardCandidate();
                return error.ExtentMismatch;
            }
            self.text.syncAtlasToGpu();
            const draws_before = self.renderer.stats.draws_emitted;
            self.renderer.executePass(prep, .{ .attachments = target.attachments() }, true);
            self.stats.draws_emitted += (self.renderer.stats.draws_emitted - draws_before);
            self.stats.atlas_uploads = self.text.atlas_uploads;
            self.stats.frames_presented += 1;
            self.promoteCandidate();
        }
    };
}

fn translateKey(key: wio.Key, mods: wio.Modifiers) ?ui.input_router.KeyEvent {
    return switch (key) {
        .tab => .{ .code = .tab, .shift = mods.shift, .ctrl = mods.control, .down = true },
        .space => .{ .code = .space, .shift = mods.shift, .ctrl = mods.control, .down = true },
        .enter, .kp_enter => .{ .code = .enter, .shift = mods.shift, .ctrl = mods.control, .down = true },
        .escape => .{ .code = .escape, .shift = mods.shift, .ctrl = mods.control, .down = true },
        .up => .{ .code = .arrow_up, .shift = mods.shift, .ctrl = mods.control, .down = true },
        .down => .{ .code = .arrow_down, .shift = mods.shift, .ctrl = mods.control, .down = true },
        .left => .{ .code = .arrow_left, .shift = mods.shift, .ctrl = mods.control, .down = true },
        .right => .{ .code = .arrow_right, .shift = mods.shift, .ctrl = mods.control, .down = true },
        .home => .{ .code = .home, .shift = mods.shift, .ctrl = mods.control, .down = true },
        .end => .{ .code = .end, .shift = mods.shift, .ctrl = mods.control, .down = true },
        .page_up => .{ .code = .page_up, .shift = mods.shift, .ctrl = mods.control, .down = true },
        .page_down => .{ .code = .page_down, .shift = mods.shift, .ctrl = mods.control, .down = true },
        else => null,
    };
}

/// Launch a native Linux (Wayland or X11 via `wio` + Vulkan) window hosting `App`.
pub fn runWindow(comptime App: type, allocator: std.mem.Allocator, io: std.Io, options: WindowOptions) !void {
    if (options.width == 0 or options.height == 0) return error.InvalidSize;
    if (options.frame_limit == 0) return;

    try wio.init(.{ .allocator = allocator, .io = io, .eventFn = wio.EventQueue.eventFn });
    defer wio.deinit();

    var events: wio.EventQueue = .empty;
    defer events.deinit();

    var logical: wio.Size = .{ .width = options.width, .height = options.height };
    var physical = logical;
    var scale_hint: f32 = 1.0;

    var window = try wio.Window.create(.{
        .title = options.title,
        .transparent = options.transparent,
        .custom_chrome = options.custom_chrome,
        .app_id = options.app_id,
        .size = logical,
        .scale = 1,
        .event_fn_data = &events,
    });
    defer window.destroy();

    const native: vk.NativeSurface = switch (wio.backend.nativeSurface(window.backend)) {
        .wayland => |w| .{ .wayland = .{ .display = w.display, .surface = w.surface } },
        .x11 => |x| .{ .x11 = .{ .display = x.display, .window = x.window } },
    };
    var ctx = try vk.Context.init(switch (native) {
        .x11 => .x11,
        .wayland => .wayland,
    }, .any);
    defer ctx.deinit();

    var surface = try vk.WindowSwapchain.init(&ctx, native, physical.width, physical.height, .{ .transparent = options.transparent, .linear_blending = options.linear_blending });
    defer surface.deinit();

    var dev = try gpu.Device.init(allocator, .{
        .backend = ctx.device_options(),
        .defaults = .{ .color_format = surface.color_format, .depth_format = .depth },
    });
    defer dev.deinit();
    defer ctx.wait_idle();

    const runtime = try UiRuntime(App).create(
        allocator,
        io,
        &dev,
        1,
        core.geometry.Size.init(@floatFromInt(logical.width), @floatFromInt(logical.height)),
    );
    defer runtime.destroy();
    if (options.system_fallback) _ = try runtime.text.loadSystemFonts(io);
    if (options.reduce_motion) runtime.setReduceMotion(true);
    for (options.initial_motions) |req| {
        if (!try runtime.startSpringOn(req)) return error.MotionTargetNotFound;
    }

    var mods: wio.Modifiers = .{};
    var pointer_pos: core.geometry.Point = core.geometry.Point.zero;
    var pointer_inside = false;
    var visible = false;
    var last = std.Io.Clock.awake.now(io);
    const start_ns = last.nanoseconds;

    std.debug.print("zer0 {s} / Vulkan / {s}\n", .{ @tagName(native), ctx.device_label() });

    while (true) {
        wio.update();
        const now = std.Io.Clock.awake.now(io);
        const dt = @as(f64, @floatFromInt(@max(0, last.durationTo(now).toNanoseconds()))) / 1e9;
        last = now;

        while (events.pop()) |event| {
            if (@hasDecl(App, "onNativeEvent")) try runtime.app.onNativeEvent(&window, event);
            switch (event) {
                .close => {
                    if (options.trace) printTrace(runtime);
                    return;
                },
                .modifiers => |m| mods = m,
                .visible => {
                    visible = true;
                    runtime.needs_paint = true;
                },
                .hidden => visible = false,
                .draw => runtime.needs_paint = true,
                .size_physical => |size| {
                    physical = size;
                    runtime.needs_paint = true;
                },
                .size_logical => |size| {
                    logical = size;
                    runtime.setViewport(core.geometry.Size.init(@floatFromInt(size.width), @floatFromInt(size.height)));
                },
                .scale => |s| {
                    if (s > 0) scale_hint = s;
                    runtime.needs_paint = true;
                },
                .mouse => |pos| {
                    pointer_inside = pos.x >= 0 and pos.y >= 0 and pos.x < logical.width and pos.y < logical.height;
                    pointer_pos = core.geometry.Point.init(@floatFromInt(pos.x), @floatFromInt(pos.y));
                    try runtime.handlePointer(.{ .kind = .move, .position = pointer_pos, .in_window = pointer_inside });
                },
                .mouse_leave => {
                    pointer_inside = false;
                    runtime.handlePointerLeave();
                },
                .unfocused => {
                    runtime.handleWindowUnfocused();
                },
                .mouse_press => |btn| {
                    if (btn == .left) {
                        pointer_inside = true;
                        try runtime.handlePointer(.{ .kind = .down, .position = pointer_pos, .button = 0, .in_window = true });
                    }
                },
                .mouse_release => |btn| {
                    if (btn == .left) {
                        try runtime.handlePointer(.{ .kind = .up, .position = pointer_pos, .button = 0, .in_window = pointer_inside });
                    }
                },
                .scroll_vertical => |dy| {
                    try runtime.handlePointer(.{ .kind = .wheel, .position = pointer_pos, .wheel_dy = dy });
                },
                .scroll_horizontal => |dx| {
                    try runtime.handlePointer(.{ .kind = .wheel, .position = pointer_pos, .wheel_dx = dx });
                },
                .key_press => |k| {
                    if (k.physical == .escape) {
                        if (runtime.drag.mount.isValid()) {
                            try runtime.handleKey(.{ .code = .escape, .shift = mods.shift, .ctrl = mods.control, .down = true });
                            continue;
                        }
                        if (options.trace) printTrace(runtime);
                        return;
                    }
                    if (translateKey(k.physical, mods)) |kev| {
                        try runtime.handleKey(kev);
                    }
                },
                else => {},
            }
            if (options.trace and (runtime.stats.actions_dispatched > 0 or runtime.stats.drags_started > 0 or runtime.stats.drags_cancelled > 0 or runtime.stats.scroll_events > 0)) {
                printTrace(runtime);
            }
        }

        const drawable = visible and logical.width > 0 and logical.height > 0 and physical.width > 0 and physical.height > 0;
        const active = runtime.needs_paint or runtime.motions.needsFrame();
        if (drawable and (active or options.frame_limit != null)) {
            const eff_scale: f64 = if (logical.width > 0)
                @as(f64, @floatFromInt(physical.width)) / @as(f64, @floatFromInt(logical.width))
            else
                @floatCast(scale_hint);
            const sig: renderer_mod.gpu_renderer.TargetSignature = .{
                .color_format = surface.color_format,
                .depth_format = .depth,
                .sample_count = 1,
            };
            // STRICT prepare-before-acquire: if prepare fails, NO swapchain image is acquired!
            const rel_ns: i64 = @intCast(@max(0, now.nanoseconds - start_ns));
            var prep = try runtime.prepareFrame(
                core.time.Instant.fromNs(rel_ns),
                dt,
                eff_scale,
                sig,
                physical.width,
                physical.height,
                options.clear_color,
            );
            if (try surface.acquire(physical.width, physical.height)) |sc| {
                // Verify acquired dimensions actually match prepared candidate viewport!
                if (!runtime.candidateMatchesExtent(sc.width, sc.height)) {
                    runtime.stats.extent_mismatches += 1;
                    runtime.discardCandidate();
                    physical = .{ .width = @intCast(sc.width), .height = @intCast(sc.height) };
                    const retry_scale: f64 = if (logical.width > 0)
                        @as(f64, @floatFromInt(sc.width)) / @as(f64, @floatFromInt(logical.width))
                    else
                        @floatCast(scale_hint);
                    prep = runtime.prepareFrame(
                        core.time.Instant.fromNs(rel_ns),
                        0.0,
                        retry_scale,
                        sig,
                        sc.width,
                        sc.height,
                        options.clear_color,
                    ) catch |err| {
                        // Do not leave an acquired image dangling without presentation.
                        ctx.wait_idle();
                        surface.needs_recreate = true;
                        runtime.needs_paint = true;
                        return err;
                    };
                    if (!runtime.candidateMatchesExtent(sc.width, sc.height)) {
                        runtime.discardCandidate();
                        ctx.wait_idle();
                        surface.needs_recreate = true;
                        runtime.needs_paint = true;
                        continue;
                    }
                }
                runtime.text.syncAtlasToGpu();
                const draws_before = runtime.renderer.stats.draws_emitted;
                runtime.renderer.executePass(prep, .{ .swapchain = sc }, true);
                surface.present() catch |err| {
                    runtime.discardCandidate();
                    return err;
                };
                runtime.stats.draws_emitted += (runtime.renderer.stats.draws_emitted - draws_before);
                runtime.stats.atlas_uploads = runtime.text.atlas_uploads;
                runtime.stats.frames_presented += 1;
                // Promote candidate -> displayed_snap ONLY after successful present().
                runtime.promoteCandidate();
                if (options.trace) printTrace(runtime);
                if (options.frame_limit == runtime.stats.frames_presented) {
                    std.debug.print("presented {d} frames at {d}x{d}\n", .{ runtime.stats.frames_presented, sc.width, sc.height });
                    if (options.trace) printTrace(runtime);
                    return;
                }
            } else {
                // Deferred or out-of-date acquire: never expose the unpresented candidate to input!
                runtime.discardCandidate();
                runtime.needs_paint = true;
            }
        } else {
            runtime.stats.idle_waits += 1;
        }

        const wait_ns: ?u64 = if (drawable and (runtime.needs_paint or runtime.motions.needsFrame() or options.frame_limit != null))
            8 * std.time.ns_per_ms
        else
            null;
        wio.wait(.{ .timeout_ns = wait_ns });
    }
}

fn printTrace(runtime: anytype) void {
    std.debug.print(
        "TRACE builders={d} commits={d} layouts={d} reshapes={d} draws={d} uploads={d} frames={d} actions={d} idle_waits={d} drags={d} cancels={d} scrolls={d}\n",
        .{
            runtime.stats.builder_runs,
            runtime.stats.commits,
            runtime.stats.layout_runs,
            runtime.stats.text_reshapes,
            runtime.stats.draws_emitted,
            runtime.stats.atlas_uploads,
            runtime.stats.frames_presented,
            runtime.stats.actions_dispatched,
            runtime.stats.idle_waits,
            runtime.stats.drags_started,
            runtime.stats.drags_cancelled,
            runtime.stats.scroll_events,
        },
    );
}

test "UiRuntime reactive controls, semantic values, and failed rebuild rollback preserve actions" {
    const TestApp = struct {
        pub const Action = union(enum) { inc, dec, reset };
        graph: *reactive.Graph,
        count: reactive.Cell(i64),
        can_reset: reactive.Memo(bool),
        emit_dup_key: bool = false,

        fn computeCanReset(reads: *reactive.reads.Reads, cell: reactive.Cell(i64)) anyerror!bool {
            return (try reads.get(cell)) != 0;
        }

        pub fn init(graph: *reactive.Graph) !@This() {
            const count = try reactive.Cell(i64).create(graph, 0);
            const can_reset = try reactive.Memo(bool).create(graph, count, computeCanReset);
            return .{ .graph = graph, .count = count, .can_reset = can_reset };
        }

        pub fn view(self: *@This(), v: *ui.View(Action)) !void {
            var card = try v.panel(.card, .{ .gap = 12 });
            if (self.emit_dup_key) {
                try card.label(.dup, "A", .{});
                try card.label(.dup, "B", .{});
                return;
            }
            try card.number(i64, .value, .{ .cell = self.count });
            var row = try card.row(.controls, .{ .gap = 8 });
            try row.button(.dec_btn, .{ .label = "-", .width = .{ .px = 60 }, .height = .{ .px = 40 }, .activate = .dec });
            try row.button(.inc_btn, .{ .label = "+", .width = .{ .px = 60 }, .height = .{ .px = 40 }, .activate = .inc });
            try row.button(.reset_btn, .{ .label = "Reset", .enabled_from = self.can_reset.readOnly(), .width = .{ .px = 80 }, .height = .{ .px = 40 }, .activate = .reset });
        }

        pub fn onAction(self: *@This(), action: Action) !void {
            const cur = try self.count.peek(self.graph);
            const next: i64 = switch (action) {
                .inc => cur + 1,
                .dec => cur - 1,
                .reset => 0,
            };
            _ = try reactive.batch.setAndFlush(self.graph, self.count, next);
        }
    };

    var dev = try gpu.Device.init(std.testing.allocator, .{
        .backend = .dummy,
        .defaults = .{ .color_format = .rgba8, .depth_format = .depth },
    });
    defer dev.deinit();

    const rt = try UiRuntime(TestApp).create(
        std.testing.allocator,
        std.testing.io,
        &dev,
        1,
        core.geometry.Size.init(480, 360),
    );
    defer rt.destroy();

    const fr0 = try rt.host.endFrame(core.time.Instant.fromNs(0));
    std.testing.allocator.free(fr0.semantic_patches);
    try std.testing.expectEqual(@as(u64, 1), rt.stats.builder_runs);
    try std.testing.expectEqual(@as(u64, 1), rt.stats.commits);

    // Initially Reset is disabled and numeric_value is 0.
    var saw_zero = false;
    var saw_disabled_reset = false;
    for (rt.host.a11y.currentNodes()) |sn| {
        if (sn.numeric_value == 0) saw_zero = true;
        if (sn.role == .button) {
            if (rt.host.tree.labelOf(sn.mount)) |lbl| {
                if (std.mem.eql(u8, lbl, "Reset")) {
                    saw_disabled_reset = sn.flags.disabled and !sn.flags.focusable;
                }
            }
        }
    }
    try std.testing.expect(saw_zero);
    try std.testing.expect(saw_disabled_reset);

    // Tab to '-', Tab to '+', Space -> increments 0 -> 1 without rerunning builder!
    try rt.handleKey(.{ .code = .tab, .down = true });
    try rt.handleKey(.{ .code = .tab, .down = true });
    try std.testing.expect(rt.keyboard_focus_visible);
    try rt.handleKey(.{ .code = .space, .down = true });
    try std.testing.expectEqual(@as(i64, 1), try rt.app.count.peek(&rt.graph));
    try std.testing.expectEqual(@as(u64, 1), rt.stats.builder_runs);

    const fr1 = try rt.host.endFrame(core.time.Instant.fromNs(16_000_000));
    defer std.testing.allocator.free(fr1.semantic_patches);
    var saw_value_changed = false;
    for (fr1.semantic_patches) |p| {
        if (p.group == .value_changed) saw_value_changed = true;
    }
    try std.testing.expect(saw_value_changed);

    var saw_enabled_reset = false;
    for (rt.host.a11y.currentNodes()) |sn| {
        if (sn.role == .button) {
            if (rt.host.tree.labelOf(sn.mount)) |lbl| {
                if (std.mem.eql(u8, lbl, "Reset")) {
                    saw_enabled_reset = !sn.flags.disabled and sn.flags.focusable;
                }
            }
        }
    }
    try std.testing.expect(saw_enabled_reset);

    // Failed rebuild (DuplicateKey) preserves previous tree AND previous typed actions map!
    rt.app.emit_dup_key = true;
    try std.testing.expectError(error.DuplicateKey, rt.rebuildAndCommit());
    try std.testing.expectEqual(@as(u64, 1), rt.stats.failed_commits);
    rt.app.emit_dup_key = false;

    try rt.handleKey(.{ .code = .enter, .down = true });
    try std.testing.expectEqual(@as(i64, 2), try rt.app.count.peek(&rt.graph));

    // Target color encoding restores #2563eb for UNORM while keeping sRGB linear.
    const lin = scene.color_space.LinearPremul.fromSrgbHex(0x2563eb, 1.0);
    const enc = encodeForTarget(lin, false);
    try std.testing.expectApproxEqAbs(@as(f32, 0x25) / 255.0, enc.r, 0.01);
    try std.testing.expectApproxEqAbs(@as(f32, 0x63) / 255.0, enc.g, 0.01);
    try std.testing.expectApproxEqAbs(@as(f32, 0xeb) / 255.0, enc.b, 0.01);
    const pass = encodeForTarget(lin, true);
    try std.testing.expectEqual(lin.r, pass.r);
}
