//! A question before something is destroyed.
const std = @import("std");
const zer0 = @import("zer0");

pub const App = struct {
    pub const Action = enum { ask, delete, keep };

    asking: zer0.Cell(bool),
    files: zer0.Cell(u32),

    pub fn init(graph: *zer0.Graph) !App {
        return .{ .asking = try .create(graph, false), .files = try .create(graph, 3) };
    }

    pub fn view(self: *App, v: *zer0.View(Action)) !void {
        const files = try v.read(self.files);
        var buf: [32]u8 = undefined;
        var page = try v.column(.page, .{ .width = .fill, .height = .fill, .gap = 12, .align_items = .center, .justify_content = .center });
        try page.label(.files, try std.fmt.bufPrint(&buf, "{d} files", .{files}), .{ .font_size = 22 });
        try page.button(.delete, .{ .label = "Delete one", .variant = .destructive, .enabled = .val(files > 0), .activate = .ask });
        if (try v.read(self.asking)) try page.confirm(.sure, .{
            .title = "Delete the file?",
            .message = "It goes to the bin for 30 days.",
            .confirm_label = "Delete",
            .danger = true,
            .width = 320,
            .confirm = .delete,
            .cancel = .keep,
        });
    }

    pub fn onAction(self: *App, action: Action) !void {
        if (action == .delete) try self.files.set(try self.files.get() - 1);
        try self.asking.set(action == .ask);
    }
};

pub const main = zer0.entry(App, .{ .title = "Confirm", .width = 480, .height = 300 });
