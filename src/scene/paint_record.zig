//! Immutable local paint command stream referencing transform, clip, and
//! effect property-tree nodes, local bounds, and conservative ink bounds
//! (spec/13-scene.md).
const std = @import("std");
const ids = @import("ids.zig");
const color_space = @import("color_space.zig");
const geometry = @import("geometry.zig");

pub const EdgeMode = enum(u8) { clamp, repeat, mirror };
pub const SampleMode = enum(u8) { nearest, linear };

pub const OpKind = enum(u8) {
    rect,
    rounded_rect,
    border,
    shadow,
    glyph_run,
    image,
    path_fill,
    path_stroke,
    material,
    backdrop_blur,
    group_push,
    group_pop,
    particle_batch,
    gradient,
};

/// Coordinates are normalized to the operation bounds. Mesh colors are TL, TR, BR, BL.
/// Stop storage must remain valid until frame preparation finishes.
pub const GradientFill = union(enum) {
    linear: struct { start: [2]f32, end: [2]f32, stops: []const @import("gradient.zig").Stop },
    radial: struct { center: [2]f32, radius: f32, stops: []const @import("gradient.zig").Stop },
    mesh: [4]color_space.LinearPremul,
    /// Sweeps once around `center`, clockwise from `start_angle` radians
    /// (0 points right), measured in the op's own pixel proportions.
    conic: struct { center: [2]f32, start_angle: f32 = 0, stops: []const @import("gradient.zig").Stop },
};

pub const Particle = struct {
    bounds: geometry.Rect,
    color: color_space.LinearPremul,
    radius: f32 = 0,
};

/// One glyph of a `glyph_run`, placed in the op's own coordinates.
pub const GlyphQuad = struct {
    local_bounds: geometry.Rect,
    source_uv: geometry.Rect,
    texture_id: u32,
    /// A color of its own, else the op's.
    color: ?color_space.LinearPremul = null,
};

pub const PaintOp = struct {
    /// A `glyph_run` of many glyphs, drawn as one op: `local_bounds` holds
    /// them all, and each is drawn in `color` unless it has its own, scaled by
    /// `group_opacity`. Borrowed through prepareSnapshot. When empty, the op
    /// is one glyph at `local_bounds`.
    glyphs: []const GlyphQuad = &.{},
    /// Borrowed through prepareSnapshot. Stroke width uses border_width.
    path: ?*const @import("path.zig").Path2D = null,
    fill_rule: @import("path.zig").FillRule = .nonzero,
    /// Caps, joins and dashes of a `path_stroke`.
    stroke: @import("path.zig").StrokeStyle = .{},
    particles: []const Particle = &.{},
    gradient: ?GradientFill = null,
    kind: OpKind,
    transform: ids.TransformId,
    clip: ids.ClipId,
    effect: ids.EffectId,
    local_bounds: geometry.Rect,
    ink_bounds: geometry.InkBounds,
    radii: geometry.CornerRadii = .zero,
    /// Squircle corners for rounded rectangles, borders, shadows, gradients
    /// and images.
    continuous: bool = false,
    /// A `shadow` falling inside `ink_bounds` (the box) from the edge of
    /// `local_bounds` (the box moved and shrunk), instead of outside it.
    shadow_inset: bool = false,
    /// A `shadow` whose edge is a blurred step, half dark at the shape's
    /// edge (CSS box shadows), rather than fully dark up to it.
    shadow_step: bool = false,
    border_width: f32 = 0,
    color: color_space.LinearPremul = color_space.LinearPremul.transparent,
    blend_mode: color_space.BlendMode = .source_over,
    texture_id: u32 = 0,
    pipeline_id: u16 = 0,
    sample_mode: SampleMode = .linear,
    edge_mode: EdgeMode = .clamp,
    source_uv: geometry.Rect = geometry.Rect.init(0, 0, 1, 1),
    group_opacity: f32 = 1.0,
    blur_sigma: f64 = 0.0,
    /// Stable monotonic z-tiebreak slot inside the emitting context.
    insertion_order: u32 = 0,
    /// Logical mount that produced this op (for debugging & picking).
    mount: ids.MountId = ids.MountId.invalid(),

    pub fn readsBackdrop(self: PaintOp) bool {
        return self.kind == .backdrop_blur or self.blend_mode.readsBackdrop();
    }
};

/// Append-only paint record builder producing an immutable slice per context.
pub const PaintRecord = struct {
    allocator: std.mem.Allocator,
    ops: std.ArrayList(PaintOp) = .empty,
    /// Glyphs of runs that nothing else keeps, until the record is cleared.
    glyphs: std.heap.ArenaAllocator,
    total_ink: geometry.InkBounds = .{ .rect = geometry.Rect.zero },
    has_unknown_ink: bool = false,

    pub fn init(allocator: std.mem.Allocator) PaintRecord {
        return .{ .allocator = allocator, .glyphs = .init(allocator) };
    }

    pub fn deinit(self: *PaintRecord) void {
        self.ops.deinit(self.allocator);
        self.glyphs.deinit();
        self.* = undefined;
    }

    /// A copy of `glyphs` that lasts as long as the ops of this record.
    pub fn keepGlyphs(self: *PaintRecord, glyphs: []const GlyphQuad) ![]const GlyphQuad {
        return self.glyphs.allocator().dupe(GlyphQuad, glyphs);
    }

    pub fn clear(self: *PaintRecord) void {
        self.ops.clearRetainingCapacity();
        _ = self.glyphs.reset(.retain_capacity);
        self.total_ink = .{ .rect = geometry.Rect.zero };
        self.has_unknown_ink = false;
    }

    pub fn emit(self: *PaintRecord, raw_op: PaintOp) !void {
        const order: u32 = @intCast(self.ops.items.len);
        const op = try self.ops.addOne(self.allocator);
        op.* = raw_op;
        op.insertion_order = order;
        if (op.ink_bounds.unknown) {
            self.has_unknown_ink = true;
            self.total_ink = geometry.InkBounds.unknown_bounds;
        } else if (!self.has_unknown_ink) {
            self.total_ink = self.total_ink.unionWith(op.ink_bounds);
        }
    }

    pub fn emitSolidRect(
        self: *PaintRecord,
        transform: ids.TransformId,
        clip: ids.ClipId,
        effect: ids.EffectId,
        rect: geometry.Rect,
        color: color_space.LinearPremul,
        mount: ids.MountId,
    ) !void {
        try self.emit(.{
            .kind = .rect,
            .transform = transform,
            .clip = clip,
            .effect = effect,
            .local_bounds = rect,
            .ink_bounds = geometry.InkBounds.fromRect(rect).expand(1.0), // AA outset
            .color = color,
            .pipeline_id = 1,
            .mount = mount,
        });
    }

    pub fn emitRoundedRect(
        self: *PaintRecord,
        transform: ids.TransformId,
        clip: ids.ClipId,
        effect: ids.EffectId,
        rrect: geometry.RoundedRect,
        color: color_space.LinearPremul,
        mount: ids.MountId,
    ) !void {
        const n = rrect.normalized();
        try self.emit(.{
            .kind = .rounded_rect,
            .transform = transform,
            .clip = clip,
            .effect = effect,
            .local_bounds = n.rect,
            .ink_bounds = geometry.InkBounds.fromRect(n.rect).expand(1.0),
            .radii = n.radii,
            .continuous = n.continuous_corners,
            .color = color,
            .pipeline_id = 2,
            .mount = mount,
        });
    }
};

test "paint record accumulates conservative ink bounds and flags unknown ink" {
    var rec = PaintRecord.init(std.testing.allocator);
    defer rec.deinit();
    const tid = ids.TransformId.init(0, 1);
    const cid = ids.ClipId.init(0, 1);
    const eid = ids.EffectId.init(0, 1);

    try rec.emitSolidRect(tid, cid, eid, geometry.Rect.init(10, 20, 100, 50), color_space.LinearPremul.white_opaque, ids.MountId.invalid());
    try std.testing.expect(!rec.has_unknown_ink);
    try std.testing.expectApproxEqAbs(@as(f32, 9), rec.total_ink.rect.origin.x, 1e-4);

    try rec.emit(.{
        .kind = .material,
        .transform = tid,
        .clip = cid,
        .effect = eid,
        .local_bounds = geometry.Rect.init(0, 0, 10, 10),
        .ink_bounds = geometry.InkBounds.unknown_bounds,
    });
    try std.testing.expect(rec.has_unknown_ink);
}
