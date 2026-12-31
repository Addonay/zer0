//! The calendar on its own.
const zer0 = @import("zer0");

pub const App = struct {
    pub const Action = union(enum) { day: zer0.ui.widgets.Date };

    day: zer0.Cell(?zer0.ui.widgets.Date),

    pub fn init(graph: *zer0.Graph) !App {
        return .{ .day = try .create(graph, .{ .year = 2027, .month = 1, .day = 20 }) };
    }

    pub fn view(self: *App, v: *zer0.View(Action)) !void {
        const day = try v.read(self.day);
        var page = try v.column(.page, .{ .width = .fill, .height = .fill, .gap = 12, .align_items = .center, .justify_content = .center });
        try page.calendar(.day, .{ .value = day, .today = .{ .year = 2027, .month = 1, .day = 14 }, .change = .to(.day) });
    }

    pub fn onAction(self: *App, action: Action) !void {
        try self.day.set(action.day);
    }
};

pub const main = zer0.entry(App, .{ .title = "Calendar", .width = 480, .height = 300 });
