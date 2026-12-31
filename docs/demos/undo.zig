//! A slider whose drag is one step back. Ctrl+Z and Ctrl+Shift+Z work too.
const zer0 = @import("zer0");

pub const App = struct {
    pub const Action = union(enum) { size: f32, undo, redo };

    history: zer0.History(f32),
    ui: ?zer0.Ui(Action) = null,

    pub fn init(graph: *zer0.Graph) !App {
        return .{ .history = try .init(graph, 60, .{}) };
    }

    pub fn deinit(self: *App) void {
        self.history.deinit();
    }

    pub fn onStart(self: *App, handle: zer0.Ui(Action)) !void {
        self.ui = handle;
    }

    pub fn view(self: *App, v: *zer0.View(Action)) !void {
        try self.history.commands(v, @as(Action, .undo), @as(Action, .redo));
        const size = try v.read(self.history.valueCell());
        var page = try v.column(.page, .{ .width = .fill, .height = .fill, .gap = 12, .align_items = .center, .justify_content = .center });
        var stage = try page.column(.stage, .{ .height = .{ .px = 130 }, .justify_content = .center });
        _ = try stage.panel(.dot, .{ .width = .{ .px = size }, .height = .{ .px = size }, .corner_radius = size / 2, .background = .val(.rgbHex(0xd6409f, 1)), .animate = .{ .size = true } });
        try page.slider(.size, .{ .accessible_name = "Size", .value = .val(size), .min = 20, .max = 120, .step = 1, .change = .to(.size) });
        var row = try page.row(.row, .{ .gap = 8 });
        try row.button(.undo, .{ .label = "Undo", .variant = .secondary, .enabled = .bind(self.history.can_undo_cell), .activate = .undo });
        try row.button(.redo, .{ .label = "Redo", .variant = .secondary, .enabled = .bind(self.history.can_redo_cell), .activate = .redo });
    }

    pub fn onAction(self: *App, action: Action) !void {
        const ui = self.ui orelse return;
        switch (action) {
            .size => |size| _ = try self.history.push(size, "Resize", ui.now(), 1),
            .undo => _ = try self.history.undo(),
            .redo => _ = try self.history.redo(),
        }
    }
};

pub const main = zer0.entry(App, .{ .title = "Undo", .width = 480, .height = 300 });
