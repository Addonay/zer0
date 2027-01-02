//! Property tree for hierarchical 2D/3D transforms (spec/13-scene.md):
//! stores parent, local matrix, lazy world matrix, inverse homography validity,
//! singular flag (invisible to picking), and revision stamps.
const std = @import("std");
const ids = @import("ids.zig");
const errors = @import("errors.zig");
const geometry = @import("geometry.zig");

pub const TransformNode = struct {
    generation: u32 = 1,
    parent: ?ids.TransformId = null,
    local: geometry.Mat4 = geometry.Mat4.identity,
    world: geometry.Mat4 = geometry.Mat4.identity,
    /// Good only while `inv_stale` is false; `screenToLocal` makes it.
    inv_homography: ?[9]f64 = null,
    revision: u64 = 1,
    parent_revision_seen: u64 = 0,
    /// `world` and `singular` are good while this is the tree's `epoch`.
    valid_epoch: u64 = 0,
    dirty: bool = true,
    singular: bool = false,
    /// `local` only moves: the world is the parent's moved, and as singular.
    translation_only: bool = false,
    inv_stale: bool = true,
};

pub const TransformTree = struct {
    allocator: std.mem.Allocator,
    nodes: std.ArrayList(TransformNode) = .empty,
    root_id: ids.TransformId = ids.TransformId.invalid(),
    next_rev: u64 = 1,
    /// Goes up with every change to a node already there, so that a world
    /// worked out since needs no walk up to the root.
    epoch: u64 = 1,

    pub fn init(allocator: std.mem.Allocator) !TransformTree {
        var tree: TransformTree = .{ .allocator = allocator };
        errdefer tree.deinit();
        tree.root_id = try tree.add(null, geometry.Mat4.identity);
        return tree;
    }

    pub fn deinit(self: *TransformTree) void {
        self.nodes.deinit(self.allocator);
        self.* = undefined;
    }

    /// Reset to a fresh root node while retaining allocated backing capacity.
    /// Caller must ensure this tree is no longer referenced by displayed/candidate frames.
    pub fn reset(self: *TransformTree) void {
        self.nodes.clearRetainingCapacity();
        self.next_rev = 2;
        self.epoch += 1;
        self.nodes.appendAssumeCapacity(.{
            .generation = 1,
            .parent = null,
            .local = geometry.Mat4.identity,
            .revision = 1,
            .dirty = true,
        });
        self.root_id = ids.TransformId.init(0, 1);
    }

    pub fn add(self: *TransformTree, parent: ?ids.TransformId, local: geometry.Mat4) errors.Error!ids.TransformId {
        if (parent) |pid| {
            if (pid.slot >= self.nodes.items.len or self.nodes.items[pid.slot].generation != pid.generation) {
                return error.StaleGeneration;
            }
        }
        const slot: u32 = @intCast(self.nodes.items.len);
        const rev = self.bumpRev();
        try self.nodes.append(self.allocator, .{
            .generation = 1,
            .parent = parent,
            .local = local,
            .revision = rev,
            .dirty = true,
            .translation_only = parent != null and local.isTranslation() and local.m[14] == 0,
        });
        return ids.TransformId.init(slot, 1);
    }

    fn bumpRev(self: *TransformTree) u64 {
        const r = self.next_rev;
        self.next_rev += 1;
        return r;
    }

    pub fn setLocal(self: *TransformTree, id: ids.TransformId, local: geometry.Mat4) errors.Error!void {
        const n = self.resolveMut(id) orelse return error.StaleGeneration;
        n.local = local;
        n.revision = self.bumpRev();
        n.dirty = true;
        n.translation_only = n.parent != null and local.isTranslation() and local.m[14] == 0;
        self.epoch += 1;
    }

    fn resolveMut(self: *TransformTree, id: ids.TransformId) ?*TransformNode {
        if (id.slot >= self.nodes.items.len) return null;
        const n = &self.nodes.items[id.slot];
        return if (n.generation == id.generation) n else null;
    }

    pub fn resolveConst(self: *const TransformTree, id: ids.TransformId) ?*const TransformNode {
        if (id.slot >= self.nodes.items.len) return null;
        const n = &self.nodes.items[id.slot];
        return if (n.generation == id.generation) n else null;
    }

    /// Lazily evaluate and cache the world transform and inverse homography for `id`.
    /// Propagates moving-parent revisions automatically without eager tree walks.
    pub fn ensureWorld(self: *TransformTree, id: ids.TransformId) errors.Error!*const TransformNode {
        if (id.slot >= self.nodes.items.len or self.nodes.items[id.slot].generation != id.generation) {
            return error.StaleGeneration;
        }
        // Nothing changed since its world was worked out.
        if (self.nodes.items[id.slot].valid_epoch == self.epoch) return &self.nodes.items[id.slot];
        // Build ancestor chain iteratively on the stack (spilling to heap only
        // for trees deeper than 64 levels) so steady-state picking allocates 0 B.
        var stack_buf: [64]ids.TransformId = undefined;
        var stack_len: usize = 0;
        var heap_chain: std.ArrayList(ids.TransformId) = .empty;
        defer heap_chain.deinit(self.allocator);

        var curr: ?ids.TransformId = id;
        var guard: usize = 0;
        while (curr) |cid| : (guard += 1) {
            if (guard > self.nodes.items.len) return error.CycleDetected;
            if (heap_chain.items.len == 0 and stack_len < stack_buf.len) {
                stack_buf[stack_len] = cid;
                stack_len += 1;
            } else {
                if (heap_chain.items.len == 0) {
                    try heap_chain.appendSlice(self.allocator, stack_buf[0..stack_len]);
                }
                try heap_chain.append(self.allocator, cid);
            }
            // Its world and those above it are good: the walk ends there.
            if (self.nodes.items[cid.slot].valid_epoch == self.epoch) break;
            curr = self.nodes.items[cid.slot].parent;
        }

        const chain_slice = if (heap_chain.items.len > 0) heap_chain.items else stack_buf[0..stack_len];
        var i = chain_slice.len;
        while (i > 0) {
            i -= 1;
            const cid = chain_slice[i];
            const node = &self.nodes.items[cid.slot];
            if (node.parent) |pid| {
                const pnode = &self.nodes.items[pid.slot];
                if (node.dirty or node.parent_revision_seen != pnode.revision) {
                    node.parent_revision_seen = pnode.revision;
                    node.revision = @max(node.revision, pnode.revision);
                    if (node.translation_only) {
                        node.world = pnode.world.translated(node.local.m[12], node.local.m[13], node.local.m[14]);
                        node.singular = pnode.singular;
                        node.inv_stale = true;
                    } else {
                        node.world = geometry.Mat4.mul(pnode.world, node.local);
                        node.inv_homography = node.world.inverseHomography2D();
                        node.singular = node.inv_homography == null;
                        node.inv_stale = false;
                    }
                    node.dirty = false;
                }
            } else if (node.dirty) {
                node.world = node.local;
                node.inv_homography = node.world.inverseHomography2D();
                node.singular = node.inv_homography == null;
                node.inv_stale = false;
                node.dirty = false;
            }
            node.valid_epoch = self.epoch;
        }
        return &self.nodes.items[id.slot];
    }

    /// Map a screen-space point into local coordinates of `id`; returns `null` if
    /// transform is singular or behind the homogeneous near plane.
    pub fn screenToLocal(self: *TransformTree, id: ids.TransformId, sx: f64, sy: f64) ?geometry.LocalPoint2D {
        const node = self.ensureWorld(id) catch return null;
        if (node.singular) return null;
        const n = &self.nodes.items[id.slot];
        if (n.inv_stale) {
            n.inv_homography = n.world.inverseHomography2D();
            n.inv_stale = false;
        }
        const inv = n.inv_homography orelse return null;
        return geometry.unprojectWithHomography(inv, sx, sy);
    }
};

test "transform tree updates moving parents lazily and marks singular nodes unpickable" {
    var tt = try TransformTree.init(std.testing.allocator);
    defer tt.deinit();
    const parent = try tt.add(tt.root_id, geometry.Mat4.translation(100, 50, 0));
    const child = try tt.add(parent, geometry.Mat4.translation(20, 10, 0));

    const w1 = try tt.ensureWorld(child);
    try std.testing.expectApproxEqAbs(@as(f64, 120), w1.world.m[12], 1e-9);
    try std.testing.expectApproxEqAbs(@as(f64, 60), w1.world.m[13], 1e-9);

    // Move parent; child updates lazily on next `ensureWorld`.
    try tt.setLocal(parent, geometry.Mat4.translation(200, 50, 0));
    const local_pt = tt.screenToLocal(child, 235, 75).?;
    try std.testing.expectApproxEqAbs(@as(f64, 15), local_pt.x, 1e-9);
    try std.testing.expectApproxEqAbs(@as(f64, 15), local_pt.y, 1e-9);

    // Singular child cannot be picked.
    const flat = try tt.add(parent, geometry.Mat4.scaling(0, 1, 1));
    try std.testing.expect(tt.screenToLocal(flat, 200, 50) == null);
    try std.testing.expect((try tt.ensureWorld(flat)).singular);
}
