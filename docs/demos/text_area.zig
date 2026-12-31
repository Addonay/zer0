//! Several lines, with the caret's place underneath.
const std = @import("std");
const zer0 = @import("zer0");

pub const App = struct {
    pub const Action = union(enum) { caret: zer0.TextCaret };

    caret: zer0.Cell(zer0.TextCaret),

    pub fn init(graph: *zer0.Graph) !App {
        return .{ .caret = try .create(graph, .{ .caret = 0, .anchor = 0, .line = 1, .column = 1 }) };
    }

    pub fn view(self: *App, v: *zer0.View(Action)) !void {
        const caret = try v.read(self.caret);
        var buf: [40]u8 = undefined;
        var page = try v.column(.page, .{ .width = .fill, .height = .fill, .gap = 12, .align_items = .center, .justify_content = .center });
        var box = try page.column(.box, .{ .gap = 8 });
        try box.textArea(.notes, .{
            .initial_text = "Type here.\nEnter breaks the line, Ctrl+Z takes it back.",
            .accessible_name = "Notes",
            .rows = 5,
            .width = .{ .px = 340 },
            .caret = .to(.caret),
        });
        try box.label(.at, try std.fmt.bufPrint(&buf, "Line {d}, column {d}", .{ caret.line, caret.column }), .{ .font_size = 13, .color = .theme(.muted) });
    }

    pub fn onAction(self: *App, action: Action) !void {
        try self.caret.set(action.caret);
    }
};

pub const main = zer0.entry(App, .{ .title = "Text area", .width = 480, .height = 300 });
