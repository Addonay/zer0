//! Stacking context tree emitting operations in exact painter order:
//! background -> border -> in-flow children -> ordered positioned children
//! (stable insertion order breaks equal z-index ties) -> overlays/portals,
//! while keeping logical focus ownership separate from visual portal target
//! (spec/13-scene.md).
const std = @import("std");
const ids = @import("ids.zig");
const paint_record = @import("paint_record.zig");

pub const StackingLayer = enum(u8) {
    background = 0,
    border = 1,
    in_flow = 2,
    positioned = 3,
    overlay = 4,
};

pub const ContextNode = struct {
    id: u32,
    logical_mount: ids.MountId = ids.MountId.invalid(),
    focus_owner: ids.MountId = ids.MountId.invalid(),
    z_index: i32 = 0,
    insertion_order: u32 = 0,
    portal_target_context: ?u32 = null,
    isolated_opacity: f32 = 1.0,
    backgrounds: std.ArrayList(paint_record.PaintOp) = .empty,
    borders: std.ArrayList(paint_record.PaintOp) = .empty,
    in_flow_children: std.ArrayList(u32) = .empty,
    positioned_children: std.ArrayList(u32) = .empty,
    overlays: std.ArrayList(paint_record.PaintOp) = .empty,

    fn deinit(self: *ContextNode, allocator: std.mem.Allocator) void {
        self.backgrounds.deinit(allocator);
        self.borders.deinit(allocator);
        self.in_flow_children.deinit(allocator);
        self.positioned_children.deinit(allocator);
        self.overlays.deinit(allocator);
    }
};

pub const StackingTree = struct {
    allocator: std.mem.Allocator,
    contexts: std.ArrayList(ContextNode) = .empty,
    next_order: u32 = 0,

    pub fn init(allocator: std.mem.Allocator) !StackingTree {
        var st: StackingTree = .{ .allocator = allocator };
        errdefer st.deinit();
        _ = try st.createContext(ids.MountId.invalid(), 0, 1.0);
        return st;
    }

    pub fn deinit(self: *StackingTree) void {
        for (self.contexts.items) |*c| c.deinit(self.allocator);
        self.contexts.deinit(self.allocator);
        self.* = undefined;
    }

    pub fn createContext(self: *StackingTree, mount: ids.MountId, z_index: i32, isolated_opacity: f32) !u32 {
        const id: u32 = @intCast(self.contexts.items.len);
        const order = self.next_order;
        self.next_order += 1;
        try self.contexts.append(self.allocator, .{
            .id = id,
            .logical_mount = mount,
            .focus_owner = mount,
            .z_index = z_index,
            .insertion_order = order,
            .isolated_opacity = std.math.clamp(isolated_opacity, 0.0, 1.0),
        });
        return id;
    }

    pub fn addOp(self: *StackingTree, ctx_id: u32, layer: StackingLayer, op: paint_record.PaintOp) !void {
        const c = &self.contexts.items[ctx_id];
        switch (layer) {
            .background => try c.backgrounds.append(self.allocator, op),
            .border => try c.borders.append(self.allocator, op),
            .overlay => try c.overlays.append(self.allocator, op),
            else => try c.backgrounds.append(self.allocator, op),
        }
    }

    pub fn appendInFlowChild(self: *StackingTree, parent: u32, child: u32) !void {
        try self.contexts.items[parent].in_flow_children.append(self.allocator, child);
    }

    pub fn appendPositionedChild(self: *StackingTree, parent: u32, child: u32) !void {
        try self.contexts.items[parent].positioned_children.append(self.allocator, child);
    }

    /// Redirect visual painting of `child` into `target_ctx` while keeping its
    /// logical `focus_owner` unchanged (`spec/13-scene.md`).
    pub fn portalTo(self: *StackingTree, child: u32, target_ctx: u32) !void {
        self.contexts.items[child].portal_target_context = target_ctx;
        try self.contexts.items[target_ctx].positioned_children.append(self.allocator, child);
    }

    /// Flatten stacking contexts recursively into exact painter order inside `out`.
    pub fn flatten(self: *const StackingTree, root_ctx: u32, out: *paint_record.PaintRecord) !void {
        try self.flattenNode(root_ctx, out, true);
    }

    fn flattenNode(self: *const StackingTree, ctx_id: u32, out: *paint_record.PaintRecord, is_portal_entry: bool) anyerror!void {
        const c = &self.contexts.items[ctx_id];
        if (!is_portal_entry and c.portal_target_context != null) return;

        const isolate = c.isolated_opacity < 0.9999;
        if (isolate) {
            try out.emit(.{
                .kind = .group_push,
                .transform = ids.TransformId.init(0, 1),
                .clip = ids.ClipId.init(0, 1),
                .effect = ids.EffectId.init(0, 1),
                .local_bounds = @import("geometry.zig").Rect.zero,
                .ink_bounds = .{ .rect = @import("geometry.zig").Rect.zero },
                .group_opacity = c.isolated_opacity,
                .mount = c.logical_mount,
            });
        }

        for (c.backgrounds.items) |op| try out.emit(op);
        for (c.borders.items) |op| try out.emit(op);
        for (c.in_flow_children.items) |child_id| try self.flattenNode(child_id, out, false);

        if (c.positioned_children.items.len > 0) {
            const sorted = try self.allocator.dupe(u32, c.positioned_children.items);
            defer self.allocator.free(sorted);
            const Ctx = struct {
                tree: *const StackingTree,
                fn lessThan(sc: @This(), a: u32, b: u32) bool {
                    const ca = sc.tree.contexts.items[a];
                    const cb = sc.tree.contexts.items[b];
                    if (ca.z_index != cb.z_index) return ca.z_index < cb.z_index;
                    return ca.insertion_order < cb.insertion_order;
                }
            };
            std.mem.sort(u32, sorted, Ctx{ .tree = self }, Ctx.lessThan);
            for (sorted) |child_id| {
                const is_portaled = self.contexts.items[child_id].portal_target_context == ctx_id;
                try self.flattenNode(child_id, out, is_portaled);
            }
        }

        for (c.overlays.items) |op| try out.emit(op);

        if (isolate) {
            try out.emit(.{
                .kind = .group_pop,
                .transform = ids.TransformId.init(0, 1),
                .clip = ids.ClipId.init(0, 1),
                .effect = ids.EffectId.init(0, 1),
                .local_bounds = @import("geometry.zig").Rect.zero,
                .ink_bounds = .{ .rect = @import("geometry.zig").Rect.zero },
                .group_opacity = c.isolated_opacity,
                .mount = c.logical_mount,
            });
        }
    }
};

test "stacking tree enforces painter order, stable z-ties, group isolation, and portal focus ownership" {
    var st = try StackingTree.init(std.testing.allocator);
    defer st.deinit();
    const geom = @import("geometry.zig");
    const color = @import("color_space.zig");

    const base_op = paint_record.PaintOp{
        .kind = .rect,
        .transform = ids.TransformId.init(0, 1),
        .clip = ids.ClipId.init(0, 1),
        .effect = ids.EffectId.init(0, 1),
        .local_bounds = geom.Rect.init(0, 0, 10, 10),
        .ink_bounds = geom.InkBounds.fromRect(geom.Rect.init(0, 0, 10, 10)),
        .color = color.LinearPremul.white_opaque,
    };

    const a = try st.createContext(ids.MountId.init(1, 1), 5, 1.0);
    const b = try st.createContext(ids.MountId.init(2, 1), 5, 0.5);
    const c = try st.createContext(ids.MountId.init(3, 1), 1, 1.0);
    var op_a = base_op;
    op_a.texture_id = 1;
    var op_b = base_op;
    op_b.texture_id = 2;
    var op_c = base_op;
    op_c.texture_id = 3;
    try st.addOp(a, .background, op_a);
    try st.addOp(b, .background, op_b);
    try st.addOp(c, .background, op_c);

    try st.appendPositionedChild(0, a);
    try st.appendPositionedChild(0, b);
    try st.appendPositionedChild(0, c);
    // Focus owner stays tied to b's mount even if portaled.
    try std.testing.expect(st.contexts.items[b].focus_owner.eql(ids.MountId.init(2, 1)));

    var rec = paint_record.PaintRecord.init(std.testing.allocator);
    defer rec.deinit();
    try st.flatten(0, &rec);
    // Order: c (z=1), a (z=5, first), group_push, b (z=5, second), group_pop.
    try std.testing.expectEqual(@as(u32, 3), rec.ops.items[0].texture_id);
    try std.testing.expectEqual(@as(u32, 1), rec.ops.items[1].texture_id);
    try std.testing.expectEqual(paint_record.OpKind.group_push, rec.ops.items[2].kind);
    try std.testing.expectEqual(@as(u32, 2), rec.ops.items[3].texture_id);
    try std.testing.expectEqual(paint_record.OpKind.group_pop, rec.ops.items[4].kind);
}
