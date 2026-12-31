//! A number kept between 0 and 10. The arrow keys and the buttons step it.
const zer0 = @import("zer0");

pub const App = struct {
    pub const Action = union(enum) { amount: f64 };

    amount: zer0.Cell(f64),

    pub fn init(graph: *zer0.Graph) !App {
        return .{ .amount = try .create(graph, 3) };
    }

    pub fn view(self: *App, v: *zer0.View(Action)) !void {
        const amount = try v.read(self.amount);
        var page = try v.column(.page, .{ .width = .fill, .height = .fill, .gap = 12, .align_items = .center, .justify_content = .center });
        try page.numberField(.amount, .{ .value = amount, .min = 0, .max = 10, .step = 0.5, .accessible_name = "Amount", .change = .to(.amount) });
    }

    pub fn onAction(self: *App, action: Action) !void {
        try self.amount.set(action.amount);
    }
};

pub const main = zer0.entry(App, .{ .title = "Number field", .width = 480, .height = 300 });
