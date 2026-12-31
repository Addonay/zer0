//! One of a list that opens.
const zer0 = @import("zer0");

pub const App = struct {
    pub const Action = union(enum) { size: usize };

    size: zer0.Cell(?usize),

    pub fn init(graph: *zer0.Graph) !App {
        return .{ .size = try .create(graph, null) };
    }

    pub fn view(self: *App, v: *zer0.View(Action)) !void {
        const size = try v.read(self.size);
        var page = try v.column(.page, .{ .width = .fill, .height = .fill, .align_items = .center, .padding = .all(28) });
        try page.select(.size, .{ .options = &.{ "Small", "Medium", "Large", "Extra large" }, .selected = size, .placeholder = "Pick a size", .accessible_name = "Size", .change = .to(.size) });
    }

    pub fn onAction(self: *App, action: Action) !void {
        try self.size.set(action.size);
    }
};

pub const main = zer0.entry(App, .{ .title = "Select", .width = 480, .height = 300 });
