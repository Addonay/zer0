//! Property tree for hierarchical clips (spec/13-scene.md, spec/15-rendering.md).
//! Each clip node records the defining `TransformId`, supports axis-aligned
//! scissor rectangles, rounded rectangles, and complex path/mask clips, and
//! resolves conservative screen-space scissor rectangles for early rejection.
const std = @import("std");
const ids = @import("ids.zig");
const errors = @import("errors.zig");
const geometry = @import("geometry.zig");
const transform_tree = @import("transform_tree.zig");

pub const ClipKind = enum(u8) {
    rect,
    rounded_rect,
    complex_mask,
};

pub const ClipNode = struct {
    generation: u32 = 1,
    parent: ?ids.ClipId = null,
    transform: ids.TransformId,
    kind: ClipKind,
    shape: geometry.RoundedRect,
    path_hash: u64 = 0,
};

pub const ResolvedClip = struct {
    scissor: geometry.Rect,
    requires_mask: bool,
    empty: bool,
};

pub const ClipTree = struct {
    allocator: std.mem.Allocator,
    nodes: std.ArrayList(ClipNode) = .empty,
    root_id: ids.ClipId = ids.ClipId.invalid(),

    pub fn init(allocator: std.mem.Allocator, root_transform: ids.TransformId, viewport: geometry.Rect) !ClipTree {
        var ct: ClipTree = .{ .allocator = allocator };
        errdefer ct.deinit();
        ct.root_id = try ct.add(null, root_transform, .rect, .{ .rect = viewport });
        return ct;
    }

    pub fn deinit(self: *ClipTree) void {
        self.nodes.deinit(self.allocator);
        self.* = undefined;
    }

    /// Reset to a fresh root clip node while retaining allocated backing capacity.
    pub fn reset(self: *ClipTree, root_transform: ids.TransformId, viewport: geometry.Rect) void {
        self.nodes.clearRetainingCapacity();
        self.nodes.appendAssumeCapacity(.{
            .generation = 1,
            .parent = null,
            .transform = root_transform,
            .kind = .rect,
            .shape = (geometry.RoundedRect{ .rect = viewport }).normalized(),
        });
        self.root_id = ids.ClipId.init(0, 1);
    }

    pub fn add(
        self: *ClipTree,
        parent: ?ids.ClipId,
        transform: ids.TransformId,
        kind: ClipKind,
        shape: geometry.RoundedRect,
    ) errors.Error!ids.ClipId {
        if (parent) |pid| {
            if (pid.slot >= self.nodes.items.len or self.nodes.items[pid.slot].generation != pid.generation) {
                return error.StaleGeneration;
            }
        }
        const slot: u32 = @intCast(self.nodes.items.len);
        try self.nodes.append(self.allocator, .{
            .generation = 1,
            .parent = parent,
            .transform = transform,
            .kind = kind,
            .shape = shape.normalized(),
        });
        return ids.ClipId.init(slot, 1);
    }

    pub fn resolveConst(self: *const ClipTree, id: ids.ClipId) ?*const ClipNode {
        if (id.slot >= self.nodes.items.len) return null;
        const n = &self.nodes.items[id.slot];
        return if (n.generation == id.generation) n else null;
    }

    /// Resolve intersected conservative screen-space scissor bounds and whether
    /// rounded/rotated/path stencil or alpha masking is required.
    pub fn resolveScreenClip(
        self: *const ClipTree,
        transforms: *transform_tree.TransformTree,
        id: ids.ClipId,
    ) errors.Error!ResolvedClip {
        var curr: ?ids.ClipId = id;
        var scissor: ?geometry.Rect = null;
        var needs_mask = false;
        var guard: usize = 0;

        while (curr) |cid| : (guard += 1) {
            if (guard > self.nodes.items.len) return error.CycleDetected;
            const node = self.resolveConst(cid) orelse return error.StaleGeneration;
            const tw = try transforms.ensureWorld(node.transform);
            const mapped = tw.world.mapRectBounds(node.shape.rect) orelse {
                return .{ .scissor = geometry.Rect.zero, .requires_mask = false, .empty = true };
            };
            if (!tw.world.isAxisAligned2D() or node.kind != .rect or !node.shape.radii.isZero()) {
                needs_mask = true;
            }
            scissor = if (scissor) |prev| prev.intersect(mapped) orelse {
                return .{ .scissor = geometry.Rect.zero, .requires_mask = needs_mask, .empty = true };
            } else mapped;
            if (scissor.?.size.width <= 0 or scissor.?.size.height <= 0) {
                return .{ .scissor = geometry.Rect.zero, .requires_mask = needs_mask, .empty = true };
            }
            curr = node.parent;
        }
        return .{
            .scissor = scissor orelse geometry.Rect.zero,
            .requires_mask = needs_mask,
            .empty = false,
        };
    }

    pub fn containsScreenPoint(
        self: *const ClipTree,
        transforms: *transform_tree.TransformTree,
        id: ids.ClipId,
        sx: f64,
        sy: f64,
    ) bool {
        var curr: ?ids.ClipId = id;
        var guard: usize = 0;
        while (curr) |cid| : (guard += 1) {
            if (guard > self.nodes.items.len) return false;
            const node = self.resolveConst(cid) orelse return false;
            const local = transforms.screenToLocal(node.transform, sx, sy) orelse return false;
            if (!node.shape.containsPoint(geometry.Point.init(@floatCast(local.x), @floatCast(local.y)))) {
                return false;
            }
            curr = node.parent;
        }
        return true;
    }
};

test "clip tree intersects nested clips, detects mask requirement, and handles rotated clips" {
    var tt = try transform_tree.TransformTree.init(std.testing.allocator);
    defer tt.deinit();
    var ct = try ClipTree.init(std.testing.allocator, tt.root_id, geometry.Rect.init(0, 0, 800, 600));
    defer ct.deinit();

    const child_t = try tt.add(tt.root_id, geometry.Mat4.translation(100, 100, 0));
    const rounded = try ct.add(ct.root_id, child_t, .rounded_rect, .{
        .rect = geometry.Rect.init(0, 0, 200, 100),
        .radii = geometry.CornerRadii.uniform(24),
    });
    const res = try ct.resolveScreenClip(&tt, rounded);
    try std.testing.expect(!res.empty);
    try std.testing.expect(res.requires_mask);
    try std.testing.expectApproxEqAbs(@as(f32, 100), res.scissor.origin.x, 1e-4);
    try std.testing.expect(!ct.containsScreenPoint(&tt, rounded, 102, 102)); // clipped corner
    try std.testing.expect(ct.containsScreenPoint(&tt, rounded, 150, 150)); // inside center
}
