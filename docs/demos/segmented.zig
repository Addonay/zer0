//! One of a few, side by side.
const zer0 = @import("zer0");

pub const App = struct {
    pub const Action = union(enum) { range: usize };

    range: zer0.Cell(usize),

    pub fn init(graph: *zer0.Graph) !App {
        return .{ .range = try .create(graph, 1) };
    }

    pub fn view(self: *App, v: *zer0.View(Action)) !void {
        const range = try v.read(self.range);
        var page = try v.column(.page, .{ .width = .fill, .height = .fill, .gap = 12, .align_items = .center, .justify_content = .center });
        var line = try page.row(.line, .{});
        try line.segmented(.range, .{ .options = &.{ "Day", "Week", "Month", "Year" }, .selected = range, .accessible_name = "Range", .change = .to(.range) });
    }

    pub fn onAction(self: *App, action: Action) !void {
        try self.range.set(action.range);
    }
};

pub const main = zer0.entry(App, .{ .title = "Segmented", .width = 480, .height = 300 });
