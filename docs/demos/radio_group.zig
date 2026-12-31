//! One tab stop for the group; the arrow keys choose.
const zer0 = @import("zer0");

pub const App = struct {
    pub const Action = union(enum) { plan: usize };

    plan: zer0.Cell(?usize),

    pub fn init(graph: *zer0.Graph) !App {
        return .{ .plan = try .create(graph, 0) };
    }

    pub fn view(self: *App, v: *zer0.View(Action)) !void {
        const plan = try v.read(self.plan);
        var page = try v.column(.page, .{ .width = .fill, .height = .fill, .gap = 12, .align_items = .center, .justify_content = .center });
        try page.radioGroup(.plan, .{ .options = &.{ "Every day", "Every week", "Never" }, .selected = plan, .accessible_name = "Back up", .gap = 10, .change = .to(.plan) });
    }

    pub fn onAction(self: *App, action: Action) !void {
        try self.plan.set(action.plan);
    }
};

pub const main = zer0.entry(App, .{ .title = "Radio group", .width = 480, .height = 300 });
