//! Visual tree emission, OOM-safe shaped label caching, editable `TextField`
//! rendering (selection, caret, horizontal reveal, distinct IME preedit
//! underline), virtualized list row positioning, and frontmost unclipped portal
//! pass for `UiRuntime`.
const std = @import("std");
const core = @import("../core/root.zig");
const ui = @import("../ui/root.zig");
const scene = @import("../scene/root.zig");
const gpu = @import("../gpu/root.zig");
const renderer_mod = @import("../renderer/root.zig");
const editing_mod = @import("editing.zig");
const input_mod = @import("input.zig");

pub const Palette = struct {
    pub const text_primary = scene.color_space.LinearPremul.fromSrgbHex(0xf1f5f9, 1.0);
    pub const text_muted = scene.color_space.LinearPremul.fromSrgbHex(0x94a3b8, 1.0);
    pub const text_disabled = scene.color_space.LinearPremul.fromSrgbHex(0x64748b, 1.0);
    pub const focus_ring = scene.color_space.LinearPremul.fromSrgbHex(0x38bdf8, 1.0);
    pub const caret_col = scene.color_space.LinearPremul.fromSrgbHex(0x38bdf8, 1.0);
    pub const selection_bg = scene.color_space.LinearPremul.fromSrgbHex(0x2563eb, 0.45);
    pub const preedit_underline = scene.color_space.LinearPremul.fromSrgbHex(0xfbbf24, 1.0);

    pub const primary_bg = scene.color_space.LinearPremul.fromSrgbHex(0x2563eb, 1.0);
    pub const primary_hover = scene.color_space.LinearPremul.fromSrgbHex(0x3b82f6, 1.0);
    pub const primary_press = scene.color_space.LinearPremul.fromSrgbHex(0x1d4ed8, 1.0);

    pub const secondary_bg = scene.color_space.LinearPremul.fromSrgbHex(0x334155, 1.0);
    pub const secondary_hover = scene.color_space.LinearPremul.fromSrgbHex(0x475569, 1.0);
    pub const secondary_press = scene.color_space.LinearPremul.fromSrgbHex(0x1e293b, 1.0);

    pub const selected_bg = scene.color_space.LinearPremul.fromSrgbHex(0x1d4ed8, 0.65);
    pub const selected_border = scene.color_space.LinearPremul.fromSrgbHex(0x60a5fa, 1.0);

    pub const quiet_bg = scene.color_space.LinearPremul.fromSrgbHex(0x1e293b, 1.0);
    pub const quiet_hover = scene.color_space.LinearPremul.fromSrgbHex(0x334155, 1.0);
    pub const quiet_press = scene.color_space.LinearPremul.fromSrgbHex(0x0f172a, 1.0);
    pub const quiet_border = scene.color_space.LinearPremul.fromSrgbHex(0x475569, 1.0);

    pub const input_bg = scene.color_space.LinearPremul.fromSrgbHex(0x0f172a, 1.0);
    pub const input_border = scene.color_space.LinearPremul.fromSrgbHex(0x334155, 1.0);
    pub const input_focus_border = scene.color_space.LinearPremul.fromSrgbHex(0x38bdf8, 1.0);

    pub const destructive_bg = scene.color_space.LinearPremul.fromSrgbHex(0xdc2626, 1.0);
    pub const destructive_hover = scene.color_space.LinearPremul.fromSrgbHex(0xef4444, 1.0);
    pub const destructive_press = scene.color_space.LinearPremul.fromSrgbHex(0xb91c1c, 1.0);

    pub const disabled_bg = scene.color_space.LinearPremul.fromSrgbHex(0x1e293b, 0.55);
    pub const disabled_border = scene.color_space.LinearPremul.fromSrgbHex(0x334155, 0.7);
};

pub fn isSrgbFormat(fmt: gpu.PixelFormat) bool {
    return fmt == .srgb8a8 or fmt == .sbgr8a8;
}

/// Encode working linear-premultiplied color to sRGB-premultiplied bytes when
/// rendering into a UNORM swapchain/target that does not apply hardware sRGB
/// encoding on write.
pub fn encodeForTarget(c: scene.color_space.LinearPremul, target_is_srgb: bool) scene.color_space.LinearPremul {
    if (target_is_srgb) return c;
    const s = c.toSrgbStraight();
    return .{ .r = s[0] * s[3], .g = s[1] * s[3], .b = s[2] * s[3], .a = s[3] };
}

pub fn defaultFontSizeFor(role: ui.props.TextRole, explicit: ?f32) f32 {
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

pub const CachedLabel = struct {
    label: renderer_mod.ShapedLabel,
};

pub const LabelCache = struct {
    allocator: std.mem.Allocator,
    entries: std.AutoHashMapUnmanaged(ui.ids.MountId, CachedLabel) = .empty,
    stack: std.ArrayList(ui.ids.MountId) = .empty,
    dead: std.ArrayList(ui.ids.MountId) = .empty,
    last_prune_version: u64 = 0,
    text_reshapes: u64 = 0,

    pub fn init(allocator: std.mem.Allocator) LabelCache {
        return .{ .allocator = allocator };
    }

    pub fn deinit(self: *LabelCache) void {
        var it = self.entries.valueIterator();
        while (it.next()) |e| e.label.deinit();
        self.entries.deinit(self.allocator);
        self.stack.deinit(self.allocator);
        self.dead.deinit(self.allocator);
        self.* = undefined;
    }

    pub fn get(self: *const LabelCache, mount: ui.ids.MountId) ?CachedLabel {
        return self.entries.get(mount);
    }

    pub fn pruneDead(self: *LabelCache, tree: *const ui.tree.MountTree) void {
        if (self.last_prune_version == tree.version) return;
        self.dead.clearRetainingCapacity();
        var lit = self.entries.iterator();
        while (lit.next()) |e| {
            if (!tree.isAlive(e.key_ptr.*)) {
                self.dead.append(self.allocator, e.key_ptr.*) catch break;
            }
        }
        for (self.dead.items) |mid| {
            if (self.entries.fetchRemove(mid)) |kv| {
                var cl = kv.value;
                cl.label.deinit();
            }
        }
        self.last_prune_version = tree.version;
    }

    fn readMountText(tree: *const ui.tree.MountTree, mount: ui.ids.MountId, buf: *[64]u8) ?[]const u8 {
        const hn = tree.resolveConst(mount) orelse return null;
        const np = tree.getPropsConst(mount) orelse return null;
        if (hn.kindId() == .number) {
            for (np.items.items) |prop| {
                if (prop.tag == .number_value and prop.value == .int_val) {
                    return std.fmt.bufPrint(buf, "{d}", .{prop.value.int_val}) catch null;
                }
            }
            return "0";
        }
        if (np.label_text.isValid()) {
            return tree.texts.get(np.label_text);
        }
        return null;
    }

    /// Walk live visible mounts and shape any new/changed text, numbers, or
    /// editable inputs using persistent scratch buffers (zero steady-state
    /// allocations when unchanged).
    pub fn sync(
        self: *LabelCache,
        text_engine: *renderer_mod.TextEngine,
        tree: *ui.tree.MountTree,
        fields: *editing_mod.FieldRegistry,
        family: ?[]const u8,
    ) !void {
        self.pruneDead(tree);
        fields.pruneDead(tree);

        self.stack.clearRetainingCapacity();
        try self.stack.append(self.allocator, tree.root_id);
        while (self.stack.pop()) |mid| {
            const hn = tree.resolveConst(mid) orelse continue;
            if (!hn.isVisible()) continue;

            const kind = hn.kindId();
            if (kind == .input) {
                var explicit_fs: ?f32 = null;
                if (tree.getPropsConst(mid)) |np| {
                    for (np.items.items) |prop| {
                        if (prop.tag == .font_size) explicit_fs = prop.value.f32_val;
                    }
                }
                const fs = defaultFontSizeFor(.body, explicit_fs);
                const inner_w = @max(hn.rect.size.width - 20.0, 16.0);
                if (try fields.shapeField(text_engine, tree, mid, family, fs, inner_w)) {
                    self.text_reshapes += 1;
                }
            } else if (kind == .label or kind == .heading or kind == .number or kind == .button or kind == .option_row) {
                var tmp_buf: [64]u8 = undefined;
                if (readMountText(tree, mid, &tmp_buf)) |txt| {
                    var role: ui.props.TextRole = if (kind == .number) .number else .body;
                    var explicit_fs: ?f32 = null;
                    if (tree.getPropsConst(mid)) |np| {
                        for (np.items.items) |prop| {
                            if (prop.tag == .text_role) role = prop.value.text_role_val;
                            if (prop.tag == .font_size) explicit_fs = prop.value.f32_val;
                        }
                    }
                    const fs = defaultFontSizeFor(role, explicit_fs);
                    const lh = fs * 1.25;
                    const gop = try self.entries.getOrPut(self.allocator, mid);
                    if (!gop.found_existing) {
                        // OOM-safe: remove map entry immediately if ShapedLabel.init fails
                        // so no undefined CachedLabel is ever retained.
                        gop.value_ptr.* = .{
                            .label = renderer_mod.ShapedLabel.init(self.allocator, fs, lh) catch |err| {
                                _ = self.entries.remove(mid);
                                return err;
                            },
                        };
                    }
                    const reshaped = try gop.value_ptr.label.update(text_engine, .{
                        .text = txt,
                        .font_size = fs,
                        .line_height = lh,
                        .max_width = null,
                        .wrap = .none,
                        .family = family,
                    });
                    if (reshaped) self.text_reshapes += 1;
                }
            }

            var child = hn.first_child;
            while (child != ui.hot_node.none_slot) {
                const cn = tree.hot.items[child];
                try self.stack.append(self.allocator, ui.ids.MountId.init(child, cn.generation));
                child = cn.next_sibling;
            }
        }
    }
};

pub const EmitContext = struct {
    tree: *const ui.tree.MountTree,
    input: *const ui.input_router.InputRouter,
    focus: *const ui.focus.FocusManager,
    scroll: *input_mod.ScrollController,
    motions: *const @import("../motion/root.zig").engine.MotionEngine,
    labels: *const LabelCache,
    fields: *const editing_mod.FieldRegistry,
    text: *renderer_mod.TextEngine,
    portal_mounts: *std.ArrayList(ui.ids.MountId),
    keyboard_focus_visible: bool,
    frame_num: u64,
    target_is_srgb: bool,
    virtual_row_offsets: ?*const std.AutoHashMapUnmanaged(ui.ids.MountId, f32) = null,
};

pub fn emitTree(
    ec: *const EmitContext,
    snap: *scene.snapshot.SceneSnapshot,
    mount: ui.ids.MountId,
    parent_t: scene.ids.TransformId,
    parent_c: scene.ids.ClipId,
    parent_e: scene.ids.EffectId,
    in_portal_pass: bool,
) !void {
    const hn = ec.tree.resolveConst(mount) orelse return;
    if (!hn.isVisible()) return;

    // Defer portals to the frontmost unclipped root pass so popovers/dialogs
    // always escape `.scroll` and rounded `.panel` clips and hit-test first!
    if (!in_portal_pass and (hn.flags & ui.hot_node.HotNode.flag_portal) != 0) {
        try ec.portal_mounts.append(snap.allocator, mount);
        return;
    }

    var local_x = hn.rect.origin.x;
    var local_y = hn.rect.origin.y;
    if (ec.virtual_row_offsets) |vro| {
        if (vro.get(mount)) |vy| local_y = vy;
    }
    const tx = try snap.transforms.add(parent_t, scene.geometry.Mat4.translation(local_x, local_y, 0));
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

    if (ec.tree.getPropsConst(mount)) |np| {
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
        local_x += prop_tx;
        local_y += prop_ty;
        try snap.transforms.setLocal(tx, scene.geometry.Mat4.translation(local_x, local_y, 0));
    }

    const kind = hn.kindId();
    const is_hovered = ec.input.hovered.eql(mount);
    const is_pressed = ec.input.captured.eql(mount) and is_hovered;
    const is_focused = ec.focus.current().eql(mount);
    const is_selected = (hn.flags & ui.hot_node.HotNode.flag_selected) != 0;

    if (kind == .button or kind == .option_row) {
        if (!hn.isEnabled()) {
            bg_col = Palette.disabled_bg;
            border_col = Palette.disabled_border;
            border_w = 1.0;
            fg_col = Palette.text_disabled;
        } else if (is_selected) {
            bg_col = Palette.selected_bg;
            border_col = Palette.selected_border;
            border_w = 1.0;
            fg_col = Palette.text_primary;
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
    } else if (kind == .input) {
        bg_col = if (hn.isEnabled()) Palette.input_bg else Palette.disabled_bg;
        border_col = if (!hn.isEnabled()) Palette.disabled_border else if (is_focused) Palette.input_focus_border else Palette.input_border;
        border_w = if (is_focused) 1.5 else 1.0;
        fg_col = if (hn.isEnabled()) Palette.text_primary else Palette.text_disabled;
        if (radius == 0) radius = 8.0;
    }

    const local_rect = scene.geometry.Rect.init(0, 0, hn.rect.size.width, hn.rect.size.height);
    const is_scroll = kind == .scroll or kind == .virtual_list;
    const is_virtual = kind == .virtual_list;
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
        scroll_max = ec.scroll.maxScrollFor(ec.tree, ec.motions, mount);
        scroll_y = std.math.clamp(ec.scroll.getOffset(mount), 0.0, scroll_max);
        // Virtual rows already carry viewport-relative Y coordinates from `virtual_row_offsets`,
        // so only plain `.scroll` containers shift `child_tx` by `-scroll_y`.
        if (!is_virtual and scroll_y != 0) {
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
        .x = local_x,
        .y = local_y,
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
        const out_bg = encodeForTarget(bg_col, ec.target_is_srgb);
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
            .color = encodeForTarget(border_col, ec.target_is_srgb),
            .mount = mount,
        });
    }
    if (is_focused and hn.isEnabled() and ec.keyboard_focus_visible and kind != .input) {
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
            .color = encodeForTarget(Palette.focus_ring, ec.target_is_srgb),
            .mount = mount,
        });
    }

    if (kind == .input) {
        if (ec.fields.getConst(mount)) |entry| {
            const inner_rect = scene.geometry.Rect.init(
                entry.pad_x,
                0,
                @max(0.0, hn.rect.size.width - entry.pad_x * 2.0),
                hn.rect.size.height,
            );
            const text_clip = try snap.clips.add(clip_id, tx, .rect, .{ .rect = inner_rect });
            if (entry.shaped) |sh| {
                const oy = @max(0.0, (hn.rect.size.height - sh.measured_height) * 0.5);
                const ox = entry.pad_x - entry.scroll_x;
                const has_content = entry.display_buf.items.len > 0;

                if (has_content and entry.field.hasSelection()) {
                    const sel = entry.field.selectionRange();
                    const sx0 = sh.caretXForByteOffset(entry.displayOffsetFor(sel.start));
                    const sx1 = sh.caretXForByteOffset(entry.displayOffsetFor(sel.end));
                    const sel_rect = scene.geometry.Rect.init(ox + sx0, oy + 2.0, @max(0.0, sx1 - sx0), @max(1.0, sh.measured_height - 4.0));
                    try snap.paint.emitSolidRect(tx, text_clip, eff_id, sel_rect, encodeForTarget(Palette.selection_bg, ec.target_is_srgb), mount);
                }

                const txt_col = if (!hn.isEnabled())
                    Palette.text_disabled
                else if (has_content)
                    Palette.text_primary
                else
                    Palette.text_muted;
                _ = try sh.emitToSnapshot(ec.text, snap, tx, text_clip, eff_id, ox, oy, encodeForTarget(txt_col, ec.target_is_srgb), mount, ec.frame_num);

                // Distinct underline under active IME preedit span.
                if (entry.field.composing and entry.display_preedit_end > entry.display_preedit_start) {
                    const px0 = sh.caretXForByteOffset(entry.display_preedit_start);
                    const px1 = sh.caretXForByteOffset(entry.display_preedit_end);
                    const urect = scene.geometry.Rect.init(ox + px0, oy + sh.measured_height - 2.0, @max(4.0, px1 - px0), 2.0);
                    try snap.paint.emitSolidRect(tx, text_clip, eff_id, urect, encodeForTarget(Palette.preedit_underline, ec.target_is_srgb), mount);
                }
            }
            if (is_focused and hn.isEnabled() and entry.caret_visible) {
                const caret_h = if (entry.shaped) |sh| @max(14.0, sh.measured_height - 2.0) else @max(14.0, hn.rect.size.height - 14.0);
                const caret_y = (hn.rect.size.height - caret_h) * 0.5;
                const crect = scene.geometry.Rect.init(entry.pad_x + entry.caret_x - entry.scroll_x, caret_y, 1.5, caret_h);
                try snap.paint.emitSolidRect(tx, text_clip, eff_id, crect, encodeForTarget(Palette.caret_col, ec.target_is_srgb), mount);
            }
        }
    } else if (ec.labels.get(mount)) |entry| {
        const ox: f32 = if (kind == .button)
            @max(0.0, (hn.rect.size.width - entry.label.measured_width) * 0.5)
        else if (kind == .option_row)
            10.0
        else
            0.0;
        const oy: f32 = if (kind == .button or kind == .option_row)
            @max(0.0, (hn.rect.size.height - entry.label.measured_height) * 0.5)
        else
            0.0;
        _ = try entry.label.emitToSnapshot(
            ec.text,
            snap,
            tx,
            clip_id,
            eff_id,
            ox,
            oy,
            encodeForTarget(fg_col, ec.target_is_srgb),
            mount,
            ec.frame_num,
        );
    }

    var child = hn.first_child;
    while (child != ui.hot_node.none_slot) {
        const cn = ec.tree.hot.items[child];
        try emitTree(ec, snap, ui.ids.MountId.init(child, cn.generation), child_tx, clip_id, eff_id, in_portal_pass);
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
        }, encodeForTarget(scene.color_space.LinearPremul.fromSrgbHex(0x1e293b, 0.7), ec.target_is_srgb), mount);
        try snap.paint.emitRoundedRect(tx, clip_id, eff_id, .{
            .rect = thumb_rect,
            .radii = scene.geometry.CornerRadii.uniform(2.0),
        }, encodeForTarget(scene.color_space.LinearPremul.fromSrgbHex(0x64748b, 0.9), ec.target_is_srgb), mount);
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
