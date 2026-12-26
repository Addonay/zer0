//! Retained flex layout. The public boundary uses zer0 logical coordinates.
const std = @import("std");
const z = @import("zafi");
const geo = @import("../core/geometry.zig");

pub const Center = struct {
    tree: z.Tree,
    root: z.NodeId,
    child: z.NodeId,

    pub fn init(allocator: std.mem.Allocator) !Center {
        var tree = z.Tree.init(allocator);
        errdefer tree.deinit();
        const child = try tree.new_leaf(.{});
        const root = try tree.new_with_children(.{
            .size = .{ .width = z.prelude.percent(1), .height = z.prelude.percent(1) },
            .align_items = .center,
            .justify_content = .center,
        }, &.{child});
        return .{ .tree = tree, .root = root, .child = child };
    }
    pub fn deinit(self: *Center) void {
        self.tree.deinit();
    }

    pub fn compute(self: *Center, viewport: geo.Size, content: geo.Size) !geo.Rect {
        if (!viewport.valid() or !content.valid()) return error.InvalidSize;
        try self.tree.set_style(self.child, .{ .size = .{
            .width = z.prelude.length(content.width),
            .height = z.prelude.length(content.height),
        } });
        try self.tree.compute_layout(self.root, .{ .width = .{ .definite = viewport.width }, .height = .{ .definite = viewport.height } });
        const box = try self.tree.layout_of(self.child);
        return .{ .origin = .{ .x = box.location.x, .y = box.location.y }, .size = .{ .width = box.size.width, .height = box.size.height } };
    }
};

test "layout survives a viewport resize" {
    var center = try Center.init(std.testing.allocator);
    defer center.deinit();
    const size: geo.Size = .{ .width = 100, .height = 80 };
    for ([_]f32{ 320, 640, 320 }) |w| {
        const box = try center.compute(.{ .width = w, .height = 200 }, size);
        try std.testing.expectEqual((w - 100) / 2, box.origin.x);
        try std.testing.expectEqual(60, box.origin.y);
    }
}
