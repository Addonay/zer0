//! Coherent immutable `SceneSnapshot` owning property trees, paint stream,
//! layer records (generation-checked), and version metadata (`spec/42-present.md`).
const std = @import("std");
const ids = @import("ids.zig");
const geometry = @import("geometry.zig");
const transform_tree = @import("transform_tree.zig");
const clip_tree = @import("clip_tree.zig");
const effect_tree = @import("effect_tree.zig");
const paint_record = @import("paint_record.zig");

pub const LayerState = struct {
    id: ids.SceneNodeId,
    mount: ids.MountId = ids.MountId.invalid(),
    transform_id: ids.TransformId = ids.TransformId.invalid(),
    clip_id: ids.ClipId = ids.ClipId.invalid(),
    effect_id: ids.EffectId = ids.EffectId.invalid(),
    x: f32 = 0,
    y: f32 = 0,
    width: f32 = 0,
    height: f32 = 0,
    opacity: f32 = 1.0,
    /// What picking goes by instead of `opacity`, for a layer fading in.
    pick_opacity: ?f32 = null,
    alive: bool = true,
    pointer_transparent: bool = false,
    destructive: bool = false,
    /// A shape inside the layer's box: false lets a point fall through to
    /// what is below. Given the point in the layer's local coordinates.
    hit_ctx: ?*const anyopaque = null,
    hit_fn: ?*const fn (ctx: ?*const anyopaque, x: f32, y: f32) bool = null,
};

pub const SceneSnapshot = struct {
    allocator: std.mem.Allocator,
    snapshot_id: ids.SnapshotId,
    version: ids.SceneVersion,
    viewport_logical: geometry.Rect,
    scale_factor: f64,
    transforms: transform_tree.TransformTree,
    clips: clip_tree.ClipTree,
    effects: effect_tree.EffectTree,
    paint: paint_record.PaintRecord,
    layers: std.ArrayList(LayerState) = .empty,

    pub fn init(
        allocator: std.mem.Allocator,
        snapshot_id: ids.SnapshotId,
        version: ids.SceneVersion,
        viewport_logical: geometry.Rect,
        scale_factor: f64,
    ) !SceneSnapshot {
        var transforms = try transform_tree.TransformTree.init(allocator);
        errdefer transforms.deinit();
        var clips = try clip_tree.ClipTree.init(allocator, transforms.root_id, viewport_logical);
        errdefer clips.deinit();
        var effects = try effect_tree.EffectTree.init(allocator);
        errdefer effects.deinit();
        return .{
            .allocator = allocator,
            .snapshot_id = snapshot_id,
            .version = version,
            .viewport_logical = viewport_logical,
            .scale_factor = @max(scale_factor, 0.25),
            .transforms = transforms,
            .clips = clips,
            .effects = effects,
            .paint = paint_record.PaintRecord.init(allocator),
        };
    }

    pub fn deinit(self: *SceneSnapshot) void {
        self.layers.deinit(self.allocator);
        self.paint.deinit();
        self.effects.deinit();
        self.clips.deinit();
        self.transforms.deinit();
        self.* = undefined;
    }

    /// Reuse this exclusively owned snapshot's backing buffers for a new frame.
    /// Precondition: this snapshot is NOT currently live in `displayed_snap` or
    /// `candidate_snap` (no aliasing between presented and preparing frames).
    pub fn reset(
        self: *SceneSnapshot,
        snapshot_id: ids.SnapshotId,
        version: ids.SceneVersion,
        viewport_logical: geometry.Rect,
        scale_factor: f64,
    ) void {
        self.snapshot_id = snapshot_id;
        self.version = version;
        self.viewport_logical = viewport_logical;
        self.scale_factor = @max(scale_factor, 0.25);
        self.transforms.reset();
        self.clips.reset(self.transforms.root_id, viewport_logical);
        self.effects.reset();
        self.paint.clear();
        self.layers.clearRetainingCapacity();
    }

    pub fn addLayer(self: *SceneSnapshot, layer: LayerState) !ids.SceneNodeId {
        const slot: u32 = @intCast(self.layers.items.len);
        const gen = if (layer.id.generation == 0) 1 else layer.id.generation;
        const id = ids.SceneNodeId.init(slot, gen);
        var copy = layer;
        copy.id = id;
        try self.layers.append(self.allocator, copy);
        return id;
    }

    pub fn findLayerMut(self: *SceneSnapshot, id: ids.SceneNodeId) ?*LayerState {
        if (id.slot >= self.layers.items.len) return null;
        const l = &self.layers.items[id.slot];
        if (!l.alive or l.id.generation != id.generation) return null;
        return l;
    }

    pub fn findLayerConst(self: *const SceneSnapshot, id: ids.SceneNodeId) ?*const LayerState {
        if (id.slot >= self.layers.items.len) return null;
        const l = &self.layers.items[id.slot];
        if (!l.alive or l.id.generation != id.generation) return null;
        return l;
    }

    pub fn physicalExtent(self: *const SceneSnapshot) struct { width: u32, height: u32 } {
        const w: u32 = @intFromFloat(@max(1.0, @ceil(self.viewport_logical.size.width * @as(f32, @floatCast(self.scale_factor)))));
        const h: u32 = @intFromFloat(@max(1.0, @ceil(self.viewport_logical.size.height * @as(f32, @floatCast(self.scale_factor)))));
        return .{ .width = w, .height = h };
    }
};

test "scene snapshot manages generational layers and physical extents" {
    var snap = try SceneSnapshot.init(
        std.testing.allocator,
        @fromBackingInt(@intCast(1)),
        .{ .scene = 10, .sequence = 1 },
        geometry.Rect.init(0, 0, 1440, 900),
        2.0,
    );
    defer snap.deinit();
    const ext = snap.physicalExtent();
    try std.testing.expectEqual(@as(u32, 2880), ext.width);
    try std.testing.expectEqual(@as(u32, 1800), ext.height);

    const lid = try snap.addLayer(.{ .id = ids.SceneNodeId.init(0, 2), .x = 12, .y = 24, .width = 100, .height = 40 });
    try std.testing.expect(snap.findLayerConst(lid) != null);
    try std.testing.expect(snap.findLayerConst(ids.SceneNodeId.init(lid.slot, 1)) == null); // stale generation rejected
}
