//! A list whose rows are all the same height (`zig build run-uniform-list`).
//! Only the rows in sight are built, so a hundred thousand cost no more than
//! fifty.
const std = @import("std");
const zer0 = @import("zer0");

const count = 100_000;

const UniformList = struct {
    pub const Action = union(enum) { pick: u32 };
    const View = zer0.View(Action);

    picked: ?u32 = null,
    dirty: bool = false,

    pub fn init(_: *zer0.Graph) !UniformList {
        return .{};
    }

    pub fn view(self: *UniformList, v: *View) !void {
        var page = try v.column(.page, .{ .width = .fill, .height = .fill });
        var buf: [40]u8 = undefined;
        const text = if (self.picked) |p| try std.fmt.bufPrint(&buf, "Item {d}", .{p + 1}) else "Pick an item";
        try page.label(.picked, text, .{ .margin = .all(14), .weight = 600 });
        try page.virtualList(.items, .{
            .rows = .{ .uniform = .{ .count = count, .height = 30 } },
            .container = .{ .flex_grow = 1, .flex_basis = .{ .px = 0 }, .width = .fill },
        }, self, row);
    }

    fn row(self: *UniformList, v: *View, i: usize) anyerror!void {
        var line = try v.interactive(i, .{
            .height = .{ .percent = 1 },
            .width = .fill,
            .padding = .symmetric(14, 6),
            .background = if (self.picked == @as(u32, @intCast(i))) .theme(.surface_raised) else null,
            .states = .{ .hover = .{ .background = .theme(.surface) } },
        }, .{ .activate = .{ .pick = @intCast(i) } });
        var buf: [24]u8 = undefined;
        try line.label(.name, try std.fmt.bufPrint(&buf, "Item {d}", .{i + 1}), .{ .pointer_transparent = true });
    }

    pub fn onAction(self: *UniformList, act: Action) !void {
        self.picked = act.pick;
        self.dirty = true;
    }

    pub fn consumeNeedsRebuild(self: *UniformList) bool {
        defer self.dirty = false;
        return self.dirty;
    }
};

pub const main = zer0.entry(UniformList, .{ .title = "Uniform list", .app_id = "zer0-uniform-list", .width = 360, .height = 480 });
