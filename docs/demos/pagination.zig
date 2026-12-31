//! Twelve pages, with gaps where they do not fit.
const zer0 = @import("zer0");

pub const App = struct {
    pub const Action = union(enum) { page: usize };

    page: zer0.Cell(usize),

    pub fn init(graph: *zer0.Graph) !App {
        return .{ .page = try .create(graph, 4) };
    }

    pub fn view(self: *App, v: *zer0.View(Action)) !void {
        const current = try v.read(self.page);
        var page = try v.column(.page, .{ .width = .fill, .height = .fill, .gap = 12, .align_items = .center, .justify_content = .center });
        try page.pagination(.pages, .{ .page = current, .count = 12, .change = .to(.page) });
    }

    pub fn onAction(self: *App, action: Action) !void {
        try self.page.set(action.page);
    }
};

pub const main = zer0.entry(App, .{ .title = "Pagination", .width = 480, .height = 300 });
