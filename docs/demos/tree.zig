//! Items under items. Right opens one and Left closes it.
const zer0 = @import("zer0");

pub const App = struct {
    pub const Action = union(enum) { open: usize };

    file: zer0.Cell(usize),

    pub fn init(graph: *zer0.Graph) !App {
        return .{ .file = try .create(graph, 1) };
    }

    pub fn view(self: *App, v: *zer0.View(Action)) !void {
        const file = try v.read(self.file);
        var page = try v.column(.page, .{ .width = .fill, .height = .fill, .padding = .all(16) });
        var tree = try page.tree(.files, .{ .accessible_name = "Files", .container = .{ .gap = 1, .width = .{ .px = 280 } } });
        if (try tree.treeItem(.src, .{ .label = "src", .expandable = true, .initially_open = true })) |s| {
            var src = s;
            if (try src.treeItem(.ui, .{ .label = "ui", .expandable = true, .initially_open = true })) |u| {
                var ui = u;
                _ = try ui.treeItem(.view, .{ .label = "view.zig", .selected = file == 1, .activate = .{ .open = 1 } });
                _ = try ui.treeItem(.text, .{ .label = "text.zig", .selected = file == 2, .activate = .{ .open = 2 } });
            }
            _ = try src.treeItem(.root, .{ .label = "root.zig", .selected = file == 3, .activate = .{ .open = 3 } });
        }
        _ = try tree.treeItem(.build, .{ .label = "build.zig", .selected = file == 4, .activate = .{ .open = 4 } });
    }

    pub fn onAction(self: *App, action: Action) !void {
        try self.file.set(action.open);
    }
};

pub const main = zer0.entry(App, .{ .title = "Tree", .width = 480, .height = 300 });
