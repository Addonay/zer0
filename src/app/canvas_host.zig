//! Canvases at paint time: each canvas keeps the `PaintList` it recorded last
//! (so presses can be tested against what it drew), its text runs are shaped
//! and cached here, and the pictures it draws go through the window's image
//! cache. `emitCanvas` maps a recorded list onto scene ops.
const std = @import("std");
const core = @import("../core/root.zig");
const ui = @import("../ui/root.zig");
const scene = @import("../scene/root.zig");
const renderer_mod = @import("../renderer/root.zig");
const scene_prep = @import("scene_prep.zig");
const image_cache_mod = @import("image_cache.zig");

const LinearPremul = scene.color_space.LinearPremul;
const cp = ui.custom_paint;

/// One live canvas. Heap-allocated so the scene layer can point at it.
pub const CanvasState = struct {
    list: cp.PaintList,
    /// Presses count only on what the canvas painted.
    hit_painted: bool = false,
    hit_ctx: ?*anyopaque = null,
    hit_fn: ?ui.descriptor.CanvasHitFn = null,
    /// What `list` holds, when it may be used again.
    painted: ?Painted = null,

    const Painted = struct {
        version: u64,
        paint_fn: ui.descriptor.CanvasPaintFn,
        box: core.geometry.Rect,
        scale: f64,
    };

    /// The scene layer's hit test, in canvas coordinates.
    pub fn hitTest(raw: ?*const anyopaque, x: f32, y: f32) bool {
        const self: *const CanvasState = @ptrCast(@alignCast(raw.?));
        const p = core.geometry.Point.init(x, y);
        if (self.hit_fn) |f| return f(self.hit_ctx, p);
        return !self.hit_painted or self.list.contains(p);
    }
};

const TextEntry = struct {
    label: renderer_mod.ShapedLabel,
    frame: u64,
};

const PendingImage = struct {
    key: u64,
    source: ui.image_source.Source,
};

pub const CanvasHost = struct {
    allocator: std.mem.Allocator,
    states: std.AutoHashMapUnmanaged(ui.ids.MountId, *CanvasState) = .empty,
    /// States of canvases that went away, kept until the scene that may still
    /// point at them is no longer the one shown.
    graveyard: std.ArrayList(*CanvasState) = .empty,
    texts: std.AutoHashMapUnmanaged(u64, TextEntry) = .empty,
    /// Pictures canvases asked for this frame, with owned copies of their
    /// paths and bytes, for the runtime to request after painting.
    pending: std.ArrayList(PendingImage) = .empty,
    /// The last frame each cached picture was drawn by a canvas.
    shown: std.AutoHashMapUnmanaged(u64, u64) = .empty,
    /// How often an app's paint function ran.
    paints: u64 = 0,

    pub fn init(allocator: std.mem.Allocator) CanvasHost {
        return .{ .allocator = allocator };
    }

    pub fn deinit(self: *CanvasHost) void {
        var it = self.states.valueIterator();
        while (it.next()) |s| self.destroyState(s.*);
        self.states.deinit(self.allocator);
        self.releaseGraveyard();
        self.graveyard.deinit(self.allocator);
        var tit = self.texts.valueIterator();
        while (tit.next()) |t| t.label.deinit();
        self.texts.deinit(self.allocator);
        self.clearPending();
        self.pending.deinit(self.allocator);
        self.shown.deinit(self.allocator);
    }

    fn destroyState(self: *CanvasHost, s: *CanvasState) void {
        s.list.deinit();
        self.allocator.destroy(s);
    }

    pub fn stateFor(self: *CanvasHost, mount: ui.ids.MountId) !*CanvasState {
        if (self.states.get(mount)) |s| return s;
        try self.states.ensureUnusedCapacity(self.allocator, 1);
        const s = try self.allocator.create(CanvasState);
        s.* = .{ .list = cp.PaintList.init(self.allocator, .zero, 1) };
        self.states.putAssumeCapacity(mount, s);
        return s;
    }

    /// Retire the states of canvases no longer in the tree.
    pub fn pruneDead(self: *CanvasHost, tree: *const ui.tree.MountTree) void {
        while (true) {
            var dead: ?ui.ids.MountId = null;
            var it = self.states.keyIterator();
            while (it.next()) |m| if (!tree.isAlive(m.*)) {
                dead = m.*;
                break;
            };
            const m = dead orelse break;
            const s = self.states.fetchRemove(m).?.value;
            self.graveyard.append(self.allocator, s) catch {
                // Without room to wait, drop it now; the next frame replaces
                // the scene that could point at it before any lookup.
                self.destroyState(s);
            };
        }
    }

    /// Before a hot reload unloads the guest: its hit callbacks go with it,
    /// and the shown scene may still test points against these states.
    pub fn forgetGuest(self: *CanvasHost) void {
        var it = self.states.valueIterator();
        while (it.next()) |s| {
            s.*.hit_fn = null;
            s.*.hit_ctx = null;
            s.*.painted = null;
        }
    }

    /// Called once the scene shown no longer holds retired states.
    pub fn releaseGraveyard(self: *CanvasHost) void {
        for (self.graveyard.items) |s| self.destroyState(s);
        self.graveyard.clearRetainingCapacity();
    }

    /// A shaped run for `cfg`, shaped again only when its text or style changed.
    fn shaped(self: *CanvasHost, engine: *renderer_mod.TextEngine, cfg: renderer_mod.text_system.LabelConfig, frame: u64) !*renderer_mod.ShapedLabel {
        var h = std.hash.Wyhash.init(0);
        h.update(cfg.text);
        h.update(std.mem.asBytes(&.{ cfg.font_size, cfg.line_height, cfg.max_width orelse -1 }));
        h.update(std.mem.asBytes(&cfg.weight));
        h.update(&.{@intFromBool(cfg.style == .italic)});
        if (cfg.family) |f| h.update(f);
        const key = h.final();
        const gop = try self.texts.getOrPut(self.allocator, key);
        if (!gop.found_existing) {
            gop.value_ptr.* = .{ .label = renderer_mod.ShapedLabel.init(self.allocator, cfg.font_size, cfg.line_height) catch |e| {
                self.texts.removeByPtr(gop.key_ptr);
                return e;
            }, .frame = frame };
            _ = gop.value_ptr.label.update(engine, cfg) catch |e| {
                gop.value_ptr.label.deinit();
                self.texts.removeByPtr(gop.key_ptr);
                return e;
            };
        }
        gop.value_ptr.frame = frame;
        return &gop.value_ptr.label;
    }

    /// How much room `str` takes, from the same shaped runs that are drawn.
    /// Nothing when this machine has no font for it.
    pub fn measure(self: *CanvasHost, engine: *renderer_mod.TextEngine, str: []const u8, opts: *const cp.TextOptions, frame: u64) core.geometry.Size {
        const label = self.shaped(engine, labelOf(str, opts), frame) catch return .init(0, 0);
        return .init(label.measured_width, label.measured_height);
    }

    fn wantImage(self: *CanvasHost, key: u64, src: ui.image_source.Source, frame: u64) !void {
        try self.shown.put(self.allocator, key, frame);
        for (self.pending.items) |p| if (p.key == key) return;
        const kept: ui.image_source.Source = switch (src) {
            .path => |p| .{ .path = try self.allocator.dupe(u8, p) },
            .bytes => |b| .{ .bytes = try self.allocator.dupe(u8, b) },
            else => src,
        };
        self.pending.append(self.allocator, .{ .key = key, .source = kept }) catch |e| {
            freeSource(self.allocator, kept);
            return e;
        };
    }

    fn clearPending(self: *CanvasHost) void {
        for (self.pending.items) |p| freeSource(self.allocator, p.source);
        self.pending.clearRetainingCapacity();
    }

    /// Request the pictures canvases asked for this frame.
    pub fn flushImages(self: *CanvasHost, images: *image_cache_mod.ImageCache) !void {
        defer self.clearPending();
        for (self.pending.items) |p| try images.request(p.key, p.source);
    }

    /// A canvas drew this picture in the last two frames.
    pub fn isShown(self: *const CanvasHost, key: u64, frame: u64) bool {
        const last = self.shown.get(key) orelse return false;
        return last + 2 >= frame;
    }

    /// Forget text runs and pictures canvases have not drawn for a while.
    pub fn endFrame(self: *CanvasHost, frame: u64) void {
        const keep_frames = 120;
        while (true) {
            var stale: ?u64 = null;
            var it = self.texts.iterator();
            while (it.next()) |kv| if (kv.value_ptr.frame + keep_frames < frame) {
                stale = kv.key_ptr.*;
                break;
            };
            const k = stale orelse break;
            var e = self.texts.fetchRemove(k).?.value;
            e.label.deinit();
        }
        while (true) {
            var stale: ?u64 = null;
            var it = self.shown.iterator();
            while (it.next()) |kv| if (kv.value_ptr.* + 2 < frame) {
                stale = kv.key_ptr.*;
                break;
            };
            _ = self.shown.remove(stale orelse break);
        }
        core.table.tidy(&self.states);
        core.table.tidy(&self.texts);
        core.table.tidy(&self.shown);
    }
};

fn labelOf(str: []const u8, opts: *const cp.TextOptions) renderer_mod.text_system.LabelConfig {
    return .{
        .text = str,
        .font_size = opts.size,
        .line_height = opts.size * 1.3,
        .weight = opts.weight,
        .style = if (opts.italic) .italic else .normal,
        .family = opts.family,
        .max_width = opts.max_width,
        .wrap = if (opts.max_width != null) .word else .none,
    };
}

/// Measures for the canvas that is being painted.
const Measuring = struct {
    host: *CanvasHost,
    text: *renderer_mod.TextEngine,
    frame: u64,

    fn call(raw: *anyopaque, str: []const u8, opts: *const cp.TextOptions) core.geometry.Size {
        const self: *Measuring = @ptrCast(@alignCast(raw));
        return self.host.measure(self.text, str, opts, self.frame);
    }
};

fn sceneRadii(r: core.geometry.CornerRadii) scene.geometry.CornerRadii {
    return .{ .tl = r.tl, .tr = r.tr, .br = r.br, .bl = r.bl };
}

fn freeSource(a: std.mem.Allocator, s: ui.image_source.Source) void {
    switch (s) {
        .path => |p| a.free(p),
        .bytes => |b| a.free(b),
        else => {},
    }
}

fn lin(c: core.color.Rgba, srgb_target: bool) LinearPremul {
    return scene_prep.encodeForTarget(LinearPremul.fromSrgb(c.r, c.g, c.b, c.a), srgb_target);
}

fn affineMat(t: cp.Affine) scene.geometry.Mat4 {
    var m = scene.geometry.Mat4.identity;
    m.m[0] = t.a;
    m.m[1] = t.b;
    m.m[4] = t.c;
    m.m[5] = t.d;
    m.m[12] = t.e;
    m.m[13] = t.f;
    return m;
}

/// Build the scene path for a recorded one, in the frame arena (the
/// renderer borrows it until the frame is prepared), and its bounds.
fn scenePath(arena: std.mem.Allocator, list: *const cp.PaintList, p: cp.Path) !struct { path: *scene.path.Path2D, bounds: core.geometry.Rect } {
    const path = try arena.create(scene.path.Path2D);
    path.* = scene.path.Path2D.init(arena);
    var lo = core.geometry.Point.init(std.math.inf(f32), std.math.inf(f32));
    var hi = core.geometry.Point.init(-std.math.inf(f32), -std.math.inf(f32));
    const grow = struct {
        fn f(l: *core.geometry.Point, h: *core.geometry.Point, q: core.geometry.Point) void {
            l.* = .init(@min(l.x, q.x), @min(l.y, q.y));
            h.* = .init(@max(h.x, q.x), @max(h.y, q.y));
        }
    }.f;
    for (list.elemsOf(p)) |e| switch (e) {
        .move_to => |q| {
            try path.moveTo(q.x, q.y);
            grow(&lo, &hi, q);
        },
        .line_to => |q| {
            try path.lineTo(q.x, q.y);
            grow(&lo, &hi, q);
        },
        // Control points bound a Bezier curve, so this stays conservative.
        .quad_to => |q| {
            try path.quadTo(q.c.x, q.c.y, q.p.x, q.p.y);
            grow(&lo, &hi, q.c);
            grow(&lo, &hi, q.p);
        },
        .cubic_to => |q| {
            try path.cubicTo(q.c1.x, q.c1.y, q.c2.x, q.c2.y, q.p.x, q.p.y);
            grow(&lo, &hi, q.c1);
            grow(&lo, &hi, q.c2);
            grow(&lo, &hi, q.p);
        },
        .close => try path.close(),
    };
    if (!(hi.x >= lo.x)) return .{ .path = path, .bounds = .zero };
    return .{ .path = path, .bounds = core.geometry.Rect.init(lo.x, lo.y, hi.x - lo.x, hi.y - lo.y) };
}

/// Turn a canvas paint into the op's colour or gradient. Gradient geometry
/// is relative to `bounds`; a radial one gets a square box so it stays round.
fn applyPaint(arena: std.mem.Allocator, op: *scene.paint_record.PaintOp, paint: cp.Paint, srgb_target: bool) !void {
    const stopsFor = struct {
        fn f(a: std.mem.Allocator, stops: []const cp.Stop, srgb: bool) ![]scene.gradient.Stop {
            const out = try a.alloc(scene.gradient.Stop, stops.len);
            var last: f32 = 0;
            for (stops, out) |s, *o| {
                last = std.math.clamp(@max(s.position, last), 0, 1);
                o.* = .{ .position = last, .color = lin(s.color, srgb) };
            }
            return out;
        }
    }.f;
    const b = op.local_bounds;
    const w = @max(b.size.width, 1e-3);
    const h = @max(b.size.height, 1e-3);
    switch (paint) {
        .solid => |c| op.color = lin(c, srgb_target),
        .linear => |g| {
            const stops = try stopsFor(arena, g.stops, srgb_target);
            if (@abs(g.end.x - g.start.x) + @abs(g.end.y - g.start.y) < 1e-4) {
                // No direction to run along: the last colour, as CSS does.
                op.color = stops[stops.len - 1].color;
                return;
            }
            op.color = LinearPremul.white_opaque;
            op.gradient = .{ .linear = .{ .start = .{ (g.start.x - b.origin.x) / w, (g.start.y - b.origin.y) / h }, .end = .{ (g.end.x - b.origin.x) / w, (g.end.y - b.origin.y) / h }, .stops = stops } };
        },
        .radial => |g| {
            const stops = try stopsFor(arena, g.stops, srgb_target);
            if (!(g.radius > 0)) {
                op.color = stops[stops.len - 1].color;
                return;
            }
            const side = @max(w, h);
            op.local_bounds = core.geometry.Rect.init(b.origin.x + (w - side) * 0.5, b.origin.y + (h - side) * 0.5, side, side);
            const sq = op.local_bounds;
            op.color = LinearPremul.white_opaque;
            op.gradient = .{ .radial = .{ .center = .{ (g.center.x - sq.origin.x) / side, (g.center.y - sq.origin.y) / side }, .radius = g.radius / side, .stops = stops } };
        },
        .conic => |g| {
            op.color = LinearPremul.white_opaque;
            op.gradient = .{ .conic = .{ .center = .{ (g.center.x - b.origin.x) / w, (g.center.y - b.origin.y) / h }, .start_angle = g.start_angle, .stops = try stopsFor(arena, g.stops, srgb_target) } };
        },
    }
}

pub const CanvasPaint = struct {
    mount: ui.ids.MountId,
    tx: scene.ids.TransformId,
    clip: scene.ids.ClipId,
    eff: scene.ids.EffectId,
    box: core.geometry.Rect,
    radii: scene.geometry.CornerRadii,
    layer: scene.ids.SceneNodeId,
    staged: ui.descriptor.StagedCanvas,
};

/// Have the app paint into the canvas's list, unless what is there will do.
fn record(
    ec: *const scene_prep.EmitContext,
    host: *CanvasHost,
    st: *CanvasState,
    c: CanvasPaint,
    scale: f64,
) !void {
    const wanted: ?CanvasState.Painted = if (c.staged.version) |version| .{
        .version = version,
        .paint_fn = c.staged.paint_fn,
        .box = c.box,
        .scale = scale,
    } else null;
    if (wanted != null and std.meta.eql(st.painted, wanted)) return;

    st.painted = null;
    st.list.clear();
    st.list.clip_bounds = c.box;
    st.list.scale = @floatCast(scale);
    var measuring: Measuring = .{ .host = host, .text = ec.text, .frame = ec.frame_num };
    st.list.measurer = .{ .ctx = &measuring, .call = Measuring.call };
    defer st.list.measurer = null;
    host.paints += 1;
    try c.staged.paint_fn(c.staged.ctx, &st.list);
    st.painted = wanted;
}

/// Record the canvas into its own list and map the list onto scene ops.
pub fn emitCanvas(ec: *const scene_prep.EmitContext, snap: *scene.snapshot.SceneSnapshot, c: CanvasPaint) !void {
    const host = ec.canvas_host orelse return;
    const st = try host.stateFor(c.mount);
    st.hit_painted = c.staged.hit_painted;
    st.hit_ctx = c.staged.ctx;
    st.hit_fn = c.staged.hit_fn;
    try record(ec, host, st, c, snap.scale_factor);
    if (snap.layers.items.len > c.layer.slot) {
        const layer = &snap.layers.items[c.layer.slot];
        layer.hit_ctx = st;
        layer.hit_fn = CanvasState.hitTest;
    }

    const srgb = ec.target_is_srgb;
    const arena = ec.frame_arena;
    var txs: [cp.max_depth + 1]scene.ids.TransformId = undefined;
    txs[0] = c.tx;
    var xd: usize = 0;
    var clips: [cp.max_depth + 2]scene.ids.ClipId = undefined;
    clips[0] = try snap.clips.add(c.clip, c.tx, if (c.radii.isZero()) .rect else .rounded_rect, .{ .rect = c.box, .radii = c.radii });
    var cd: usize = 0;
    for (st.list.commands.items) |cmd| {
        const tx = txs[xd];
        const clip = clips[cd];
        switch (cmd) {
            .fill_rect => |fr| {
                const col = lin(fr.color, srgb);
                if (!fr.radii.isZero()) {
                    try snap.paint.emitRoundedRect(tx, clip, c.eff, .{ .rect = fr.rect, .radii = sceneRadii(fr.radii) }, col, c.mount);
                } else {
                    try snap.paint.emitSolidRect(tx, clip, c.eff, fr.rect, col, c.mount);
                }
            },
            .shadow => |sh| {
                // A sharp one still needs a little blur to have smooth edges.
                const sigma: f64 = @max(sh.blur * 0.5, 0.5);
                try snap.paint.emit(.{
                    .kind = .shadow,
                    .transform = tx,
                    .clip = clip,
                    .effect = c.eff,
                    .local_bounds = sh.rect,
                    .ink_bounds = scene.geometry.InkBounds.fromRect(sh.rect).expand(scene.geometry.InkBounds.blurHaloPx(sigma, snap.scale_factor)),
                    .radii = sceneRadii(sh.radii),
                    .shadow_step = true,
                    .color = lin(sh.color, srgb),
                    .blur_sigma = sigma,
                    .mount = c.mount,
                });
            },
            .stroke_rect => |sr| try snap.paint.emit(.{
                .kind = .border,
                .transform = tx,
                .clip = clip,
                .effect = c.eff,
                .local_bounds = sr.rect,
                .ink_bounds = scene.geometry.InkBounds.fromRect(sr.rect).expand(1.0),
                .border_width = sr.width,
                .color = lin(sr.color, srgb),
                .mount = c.mount,
            }),
            .line => |ln| {
                const dx = ln.to.x - ln.from.x;
                const dy = ln.to.y - ln.from.y;
                const len = @sqrt(dx * dx + dy * dy);
                if (len > 0.001) {
                    const w = @max(ln.width, 1.0);
                    const ang = std.math.atan2(@as(f64, dy), @as(f64, dx));
                    const ltx = try snap.transforms.add(tx, scene.geometry.Mat4.translation(ln.from.x, ln.from.y, 0).mul(scene.geometry.Mat4.rotationZ(ang)));
                    const r = core.geometry.Rect.init(0, -w * 0.5, len, w);
                    // A slanting line needs smooth edges, which only the
                    // rounded box has. Level and upright ones stay crisp.
                    if (dx != 0 and dy != 0) {
                        try snap.paint.emitRoundedRect(ltx, clip, c.eff, .{ .rect = r, .radii = .uniform(0) }, lin(ln.color, srgb), c.mount);
                    } else try snap.paint.emitSolidRect(ltx, clip, c.eff, r, lin(ln.color, srgb), c.mount);
                }
            },
            .push_clip => |r| if (cd + 1 < clips.len) {
                cd += 1;
                clips[cd] = try snap.clips.add(clip, tx, .rect, .{ .rect = r });
            },
            .push_rounded_clip => |rc| if (cd + 1 < clips.len) {
                cd += 1;
                clips[cd] = try snap.clips.add(clip, tx, .rounded_rect, .{ .rect = rc.rect, .radii = .uniform(rc.radius) });
            },
            .pop_clip => cd -|= 1,
            .push_transform => |t| if (xd < cp.max_depth) {
                xd += 1;
                txs[xd] = try snap.transforms.add(tx, affineMat(t));
            },
            .pop_transform => xd -|= 1,
            .fill_path => |fp| {
                const sp = try scenePath(arena, &st.list, fp.path);
                if (sp.bounds.size.width <= 0 and sp.bounds.size.height <= 0) continue;
                var op: scene.paint_record.PaintOp = .{
                    .kind = .path_fill,
                    .path = sp.path,
                    .fill_rule = if (fp.rule == .even_odd) .even_odd else .nonzero,
                    .transform = tx,
                    .clip = clip,
                    .effect = c.eff,
                    .local_bounds = sp.bounds,
                    .ink_bounds = scene.geometry.InkBounds.fromRect(sp.bounds).expand(1.0),
                    .mount = c.mount,
                };
                try applyPaint(arena, &op, fp.paint, srgb);
                try snap.paint.emit(op);
            },
            .stroke_path => |spc| {
                if (!(spc.style.width > 0)) continue;
                const sp = try scenePath(arena, &st.list, spc.path);
                // Room for the widest a join or cap can reach past the line.
                const reach = spc.style.width * 0.5 * @max(spc.style.miter_limit, 1.5);
                const b = sp.bounds;
                const bounds = core.geometry.Rect.init(b.origin.x - reach, b.origin.y - reach, b.size.width + reach * 2, b.size.height + reach * 2);
                var op: scene.paint_record.PaintOp = .{
                    .kind = .path_stroke,
                    .path = sp.path,
                    .border_width = spc.style.width,
                    .stroke = .{
                        .cap = @fromBackingInt(@intCast(@backingInt(spc.style.cap))),
                        .join = @fromBackingInt(@intCast(@backingInt(spc.style.join))),
                        .miter_limit = spc.style.miter_limit,
                        .dash = try arena.dupe(f32, spc.style.dash),
                        .dash_offset = spc.style.dash_offset,
                    },
                    .transform = tx,
                    .clip = clip,
                    .effect = c.eff,
                    .local_bounds = bounds,
                    .ink_bounds = scene.geometry.InkBounds.fromRect(bounds).expand(1.0),
                    .mount = c.mount,
                };
                try applyPaint(arena, &op, spc.paint, srgb);
                try snap.paint.emit(op);
            },
            .image => |im| {
                const texture: u32 = switch (im.source) {
                    .texture => |id| id,
                    else => blk: {
                        const key = ui.image_source.keyOf(im.source);
                        try host.wantImage(key, im.source, ec.frame_num);
                        const images = ec.images orelse continue;
                        const e = images.get(key) orelse continue;
                        if (e.state != .ready) continue;
                        break :blk scene_prep.pictureTexture(ec, snap, key, im.dest, im.opts.uv);
                    },
                };
                try snap.paint.emit(.{
                    .kind = .image,
                    .transform = tx,
                    .clip = clip,
                    .effect = c.eff,
                    .local_bounds = im.dest,
                    .ink_bounds = scene.geometry.InkBounds.fromRect(im.dest),
                    .radii = .uniform(im.opts.corner_radius),
                    .color = LinearPremul.white_opaque.scaleAlpha(im.opts.opacity),
                    .texture_id = texture,
                    .source_uv = im.opts.uv,
                    .mount = c.mount,
                });
            },
            .text => |t| {
                const label = host.shaped(ec.text, labelOf(t.text, &t.opts), ec.frame_num) catch |e| switch (e) {
                    // No font on this machine: the run is skipped, as a label would be.
                    error.OutOfMemory => return e,
                    else => continue,
                };
                _ = try label.emitToSnapshot(ec.text, snap, tx, clip, c.eff, t.origin.x, t.origin.y, lin(t.opts.color, srgb), c.mount, ec.frame_num);
            },
        }
    }
}

test "a canvas state answers hits by its painted shape or the app's callback" {
    const a = std.testing.allocator;
    var host = CanvasHost.init(a);
    defer host.deinit();
    const st = try host.stateFor(ui.ids.MountId.init(3, 1));
    try std.testing.expectEqual(st, try host.stateFor(ui.ids.MountId.init(3, 1)));
    var pb = st.list.path();
    try pb.circle(50, 50, 10);
    try st.list.fill(pb.end(), .color(core.color.Rgba.white), .nonzero);
    // The whole box counts until painted hits are asked for.
    try std.testing.expect(CanvasState.hitTest(st, 0, 0));
    st.hit_painted = true;
    try std.testing.expect(!CanvasState.hitTest(st, 0, 0));
    try std.testing.expect(CanvasState.hitTest(st, 50, 50));
    const Custom = struct {
        fn left(_: ?*anyopaque, p: core.geometry.Point) bool {
            return p.x < 20;
        }
    };
    st.hit_fn = Custom.left;
    try std.testing.expect(CanvasState.hitTest(st, 0, 0));
    try std.testing.expect(!CanvasState.hitTest(st, 50, 50));
}

test "canvas pictures count as shown for two frames, text runs for longer" {
    const a = std.testing.allocator;
    var host = CanvasHost.init(a);
    defer host.deinit();
    try host.wantImage(7, .{ .bytes = "abc" }, 10);
    try host.wantImage(7, .{ .bytes = "abc" }, 10);
    try std.testing.expectEqual(@as(usize, 1), host.pending.items.len);
    try std.testing.expect(host.isShown(7, 12));
    try std.testing.expect(!host.isShown(7, 13));
    host.endFrame(13);
    try std.testing.expect(host.shown.get(7) == null);
    host.clearPending();
}
