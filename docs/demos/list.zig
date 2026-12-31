//! Choose with a click, Ctrl or Shift and a click, or the arrow keys.
const std = @import("std");
const zer0 = @import("zer0");

const files = [_]struct { []const u8, []const u8 }{ .{ "README.md", "14 KB" }, .{ "build.zig", "22 KB" }, .{ "logo.png", "310 KB" }, .{ "notes.txt", "3 KB" }, .{ "main.zig", "18 KB" } };

pub const App = struct {
    pub const Action = union(enum) { chose: zer0.ui.widgets.SelectEvent };

    allocator: std.mem.Allocator,
    chosen: zer0.ui.widgets.Selection = .{},
    /// Goes up with every change, so that the view is built again.
    changes: zer0.Cell(u32),

    pub fn initWith(allocator: std.mem.Allocator, graph: *zer0.Graph, _: void) !App {
        return .{ .allocator = allocator, .changes = try .create(graph, 0) };
    }

    pub fn deinit(self: *App) void {
        self.chosen.deinit(self.allocator);
    }

    pub fn view(self: *App, v: *zer0.View(Action)) !void {
        _ = try v.read(self.changes);
        var page = try v.column(.page, .{ .width = .fill, .height = .fill, .gap = 12, .align_items = .center, .justify_content = .center });
        var list = try page.list(.files, .{ .accessible_name = "Files", .multi_select = true, .container = .{ .width = .{ .px = 300 }, .gap = 2 } });
        for (files, 0..) |file, i| {
            try list.listItem(i, .{ .label = file[0], .detail = file[1], .index = i, .selected = self.chosen.contains(i), .select = .to(.chose) });
        }
    }

    pub fn onAction(self: *App, action: Action) !void {
        try self.chosen.apply(self.allocator, action.chose, files.len);
        try self.changes.set(try self.changes.get() + 1);
    }
};

pub const main = zer0.entry(App, .{ .title = "List", .width = 480, .height = 300 });
