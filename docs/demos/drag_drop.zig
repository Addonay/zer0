//! Drag a card to another place or list, or move it with Alt and the arrow
//! keys.
const std = @import("std");
const zer0 = @import("zer0");

pub const App = struct {
    pub const Action = union(enum) { moved: zer0.ui.widgets.DropMove };
    const names = [_][]const u8{ "To do", "Done" };
    const cards = [_][]const u8{ "Write it down", "Draw it", "Build it", "Ship it" };

    allocator: std.mem.Allocator,
    lists: [2]std.ArrayList(u8) = .{ .empty, .empty },
    changes: zer0.Cell(u32),

    pub fn initWith(allocator: std.mem.Allocator, graph: *zer0.Graph, _: void) !App {
        var app: App = .{ .allocator = allocator, .changes = try .create(graph, 0) };
        try app.lists[0].appendSlice(allocator, &.{ 0, 1, 2, 3 });
        return app;
    }

    pub fn deinit(self: *App) void {
        for (&self.lists) |*list| list.deinit(self.allocator);
    }

    pub fn view(self: *App, v: *zer0.View(Action)) !void {
        _ = try v.read(self.changes);
        var page = try v.row(.page, .{ .width = .fill, .height = .fill, .gap = 16, .padding = .all(20), .justify_content = .center });
        for (names, self.lists, 0..) |name, list, id| {
            var column = try page.column(id, .{ .width = .{ .px = 190 }, .gap = 8 });
            try column.label(.name, name, .{ .weight = 600 });
            var zone = try column.dropZone(.zone, .{ .id = @intCast(id), .group = 1, .accessible_name = name, .move = .to(.moved), .container = .{ .gap = 4, .padding = .all(6), .min_height = .{ .px = 180 }, .corner_radius = 12, .background = .theme(.surface) } });
            for (list.items) |card| try zone.listItem(@as(u64, card), .{ .label = cards[card] });
        }
    }

    pub fn onAction(self: *App, action: Action) !void {
        try action.moved.apply(u8, self.allocator, &.{ &self.lists[0], &self.lists[1] });
        try self.changes.set(try self.changes.get() + 1);
    }
};

pub const main = zer0.entry(App, .{ .title = "Drag drop", .width = 480, .height = 300 });
