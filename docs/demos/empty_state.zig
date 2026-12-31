//! What to show when there is nothing to show.
const std = @import("std");
const zer0 = @import("zer0");

pub const App = struct {
    pub const Action = enum { add, clear };

    files: zer0.Cell(u32),

    pub fn init(graph: *zer0.Graph) !App {
        return .{ .files = try .create(graph, 0) };
    }

    pub fn view(self: *App, v: *zer0.View(Action)) !void {
        const files = try v.read(self.files);
        var buf: [32]u8 = undefined;
        var page = try v.column(.page, .{ .width = .fill, .height = .fill, .gap = 12, .align_items = .center, .justify_content = .center });
        if (files == 0) {
            try page.emptyState(.empty, .{ .title = "No files yet", .body = "Files you add show up here.", .glyph = .plus, .action_label = "Add a file", .action = .add });
        } else {
            try page.label(.count, try std.fmt.bufPrint(&buf, "{d} files", .{files}), .{ .font_size = 22 });
            try page.button(.clear, .{ .label = "Remove all", .variant = .quiet, .activate = .clear });
        }
    }

    pub fn onAction(self: *App, action: Action) !void {
        try self.files.set(if (action == .add) 3 else 0);
    }
};

pub const main = zer0.entry(App, .{ .title = "Empty state", .width = 480, .height = 300 });
