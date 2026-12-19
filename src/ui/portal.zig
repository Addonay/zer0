//! Portal registry allowing popovers/menus anchored inside clipped containers
//! to paint in a higher layer while retaining their logical ancestry for Escape
//! handling, focus restoration, and theme inheritance (spec/50-behavior.md).
const std = @import("std");
const ids = @import("ids.zig");

pub const PortalEntry = struct {
    id: ids.PortalId,
    /// Logical owner inside the mount tree (for Escape & theme ancestry).
    logical_parent: ids.MountId,
    /// Painted content mount rendered above clipping ancestors.
    content_mount: ids.MountId,
    /// Explicit z-order slot (higher paints on top).
    layer_order: i32 = 0,
};

pub const PortalRegistry = struct {
    allocator: std.mem.Allocator,
    portals: std.ArrayList(PortalEntry) = .empty,
    next_gen: u32 = 1,

    pub fn init(allocator: std.mem.Allocator) PortalRegistry {
        return .{ .allocator = allocator };
    }

    pub fn deinit(self: *PortalRegistry) void {
        self.portals.deinit(self.allocator);
        self.* = undefined;
    }

    pub fn mount(
        self: *PortalRegistry,
        logical_parent: ids.MountId,
        content_mount: ids.MountId,
        layer_order: i32,
    ) !ids.PortalId {
        const gen = self.next_gen;
        self.next_gen +%= 1;
        if (self.next_gen == 0) self.next_gen = 1;
        const id = ids.PortalId.init(@intCast(self.portals.items.len), gen);
        // Keep sorted by layer_order for deterministic paint traversal.
        var insert_at = self.portals.items.len;
        for (self.portals.items, 0..) |entry, i| {
            if (layer_order < entry.layer_order) {
                insert_at = i;
                break;
            }
        }
        try self.portals.insert(self.allocator, insert_at, .{
            .id = id,
            .logical_parent = logical_parent,
            .content_mount = content_mount,
            .layer_order = layer_order,
        });
        return id;
    }

    pub fn unmount(self: *PortalRegistry, id: ids.PortalId) ?PortalEntry {
        for (self.portals.items, 0..) |entry, i| {
            if (entry.id.eql(id)) return self.portals.orderedRemove(i);
        }
        return null;
    }

    pub fn logicalParentOf(self: *const PortalRegistry, content: ids.MountId) ?ids.MountId {
        for (self.portals.items) |entry| {
            if (entry.content_mount.eql(content)) return entry.logical_parent;
        }
        return null;
    }

    pub fn paintOrder(self: *const PortalRegistry) []const PortalEntry {
        return self.portals.items;
    }
};

test "portal registry preserves z-order painting and logical parent lookup" {
    var reg = PortalRegistry.init(std.testing.allocator);
    defer reg.deinit();

    const p_high = try reg.mount(ids.MountId.init(1, 1), ids.MountId.init(10, 1), 20);
    _ = try reg.mount(ids.MountId.init(2, 1), ids.MountId.init(11, 1), 5);
    try std.testing.expectEqual(@as(i32, 5), reg.paintOrder()[0].layer_order);
    try std.testing.expectEqual(@as(i32, 20), reg.paintOrder()[1].layer_order);
    try std.testing.expect(reg.logicalParentOf(ids.MountId.init(10, 1)).?.eql(ids.MountId.init(1, 1)));
    try std.testing.expect(reg.unmount(p_high) != null);
    try std.testing.expectEqual(@as(usize, 1), reg.paintOrder().len);
}
