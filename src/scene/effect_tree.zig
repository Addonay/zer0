//! Property tree for isolated effects, opacity groups, blend modes, Gaussian
//! content/backdrop blurs, and glass materials (spec/13, spec/17, spec/45).
const std = @import("std");
const ids = @import("ids.zig");
const errors = @import("errors.zig");
const color_space = @import("color_space.zig");
const geometry = @import("geometry.zig");

pub const GlassRecipe = struct {
    blur_sigma_logical: f64 = 8.0,
    max_displacement_px: f32 = 4.0,
    tint: color_space.LinearPremul = .{ .r = 0.08, .g = 0.09, .b = 0.11, .a = 0.65 },
    grain_amount: f32 = 0.02,
    inner_edge_opacity: f32 = 0.18,
    /// When reduced transparency is requested, substitute opaque high-contrast fill.
    reduced_transparency_fill: color_space.LinearPremul = color_space.LinearPremul.fromSrgbHex(0x181a1f, 1.0),
};

pub const EffectOp = union(enum) {
    none,
    opacity: f32,
    blend: color_space.BlendMode,
    mask,
    content_blur: f64, // sigma logical px
    backdrop_blur: f64, // sigma logical px
    glass: GlassRecipe,
    drop_shadow: struct {
        offset_x: f32 = 0,
        offset_y: f32 = 4,
        sigma_logical: f64 = 6,
        color: color_space.LinearPremul = .{ .r = 0, .g = 0, .b = 0, .a = 0.35 },
    },
};

pub const EffectNode = struct {
    generation: u32 = 1,
    parent: ?ids.EffectId = null,
    op: EffectOp = .none,
    force_isolate: bool = false,
    cache_candidate: bool = false,
    revision: u64 = 1,
    /// For an opacity: what picking goes by instead, while it fades in.
    pick_opacity: ?f32 = null,

    /// Whether overlapping children must render to an isolated offscreen group
    /// before compositing (e.g. group opacity < 1, content blur, mask).
    pub fn needsIsolation(self: EffectNode) bool {
        if (self.force_isolate) return true;
        return switch (self.op) {
            .opacity => |a| a < 0.9999,
            .content_blur, .mask => true,
            .blend => |m| m.readsBackdrop(),
            else => false,
        };
    }

    pub fn readsBackdrop(self: EffectNode, reduce_transparency: bool) bool {
        return switch (self.op) {
            .backdrop_blur => !reduce_transparency,
            .glass => !reduce_transparency,
            .blend => |m| m.readsBackdrop(),
            else => false,
        };
    }

    /// Physical pixel halo required around the effect footprint at `scale`.
    pub fn filterSupportPx(self: EffectNode, scale: f64, reduce_transparency: bool) f32 {
        return switch (self.op) {
            .content_blur => |sigma| geometry.InkBounds.blurHaloPx(sigma, scale),
            .backdrop_blur => |sigma| if (reduce_transparency) 0 else geometry.InkBounds.blurHaloPx(sigma, scale),
            .glass => |g| if (reduce_transparency)
                0
            else
                geometry.InkBounds.blurHaloPx(g.blur_sigma_logical, scale) + @ceil(g.max_displacement_px * @as(f32, @floatCast(scale))),
            .drop_shadow => |sh| geometry.InkBounds.blurHaloPx(sh.sigma_logical, scale) + @ceil(@max(@abs(sh.offset_x), @abs(sh.offset_y)) * @as(f32, @floatCast(scale))),
            else => 0,
        };
    }
};

pub const EffectTree = struct {
    allocator: std.mem.Allocator,
    nodes: std.ArrayList(EffectNode) = .empty,
    root_id: ids.EffectId = ids.EffectId.invalid(),

    pub fn init(allocator: std.mem.Allocator) !EffectTree {
        var et: EffectTree = .{ .allocator = allocator };
        errdefer et.deinit();
        et.root_id = try et.add(null, .none);
        return et;
    }

    pub fn deinit(self: *EffectTree) void {
        self.nodes.deinit(self.allocator);
        self.* = undefined;
    }

    /// Reset to a fresh root effect node while retaining allocated backing capacity.
    pub fn reset(self: *EffectTree) void {
        self.nodes.clearRetainingCapacity();
        self.nodes.appendAssumeCapacity(.{
            .generation = 1,
            .parent = null,
            .op = .none,
        });
        self.root_id = ids.EffectId.init(0, 1);
    }

    pub fn resolveMut(self: *EffectTree, id: ids.EffectId) ?*EffectNode {
        if (id.slot >= self.nodes.items.len) return null;
        const n = &self.nodes.items[id.slot];
        return if (n.generation == id.generation) n else null;
    }

    pub fn effectiveOpacity(self: *const EffectTree, id: ids.EffectId) f32 {
        var acc: f32 = 1.0;
        var curr: ?ids.EffectId = id;
        var guard: usize = 0;
        while (curr) |eid| : (guard += 1) {
            if (guard > self.nodes.items.len) return 0.0;
            const node = self.resolveConst(eid) orelse return 0.0;
            if (node.op == .opacity) acc *= node.op.opacity;
            curr = node.parent;
        }
        return acc;
    }

    /// As `effectiveOpacity`, with groups that are fading in counted as
    /// already there, so they take input from their first frame.
    pub fn effectivePickOpacity(self: *const EffectTree, id: ids.EffectId) f32 {
        var acc: f32 = 1.0;
        var curr: ?ids.EffectId = id;
        var guard: usize = 0;
        while (curr) |eid| : (guard += 1) {
            if (guard > self.nodes.items.len) return 0.0;
            const node = self.resolveConst(eid) orelse return 0.0;
            if (node.op == .opacity) acc *= node.pick_opacity orelse node.op.opacity;
            curr = node.parent;
        }
        return acc;
    }

    pub fn add(self: *EffectTree, parent: ?ids.EffectId, op: EffectOp) errors.Error!ids.EffectId {
        if (parent) |pid| {
            if (pid.slot >= self.nodes.items.len or self.nodes.items[pid.slot].generation != pid.generation) {
                return error.StaleGeneration;
            }
        }
        const slot: u32 = @intCast(self.nodes.items.len);
        try self.nodes.append(self.allocator, .{
            .generation = 1,
            .parent = parent,
            .op = op,
        });
        return ids.EffectId.init(slot, 1);
    }

    pub fn resolveConst(self: *const EffectTree, id: ids.EffectId) ?*const EffectNode {
        if (id.slot >= self.nodes.items.len) return null;
        const n = &self.nodes.items[id.slot];
        return if (n.generation == id.generation) n else null;
    }
};

test "effect tree classifies isolation, backdrop reads, filter halos, and reduced transparency" {
    var et = try EffectTree.init(std.testing.allocator);
    defer et.deinit();
    const grp = try et.add(et.root_id, .{ .opacity = 0.5 });
    const glass = try et.add(et.root_id, .{ .glass = .{ .blur_sigma_logical = 8.0, .max_displacement_px = 4.0 } });

    try std.testing.expect(et.resolveConst(grp).?.needsIsolation());
    try std.testing.expect(!et.resolveConst(grp).?.readsBackdrop(false));
    try std.testing.expect(et.resolveConst(glass).?.readsBackdrop(false));
    try std.testing.expect(!et.resolveConst(glass).?.readsBackdrop(true));
    // 3*8*2 + 4*2 = 56 physical pixels.
    try std.testing.expectApproxEqAbs(@as(f32, 56), et.resolveConst(glass).?.filterSupportPx(2.0, false), 1e-4);
    try std.testing.expectEqual(@as(f32, 0), et.resolveConst(glass).?.filterSupportPx(2.0, true));
}
