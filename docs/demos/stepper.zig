//! The steps of something, and which are behind you.
const zer0 = @import("zer0");

pub const App = struct {
    pub const Action = union(enum) { step: usize, next };

    step: zer0.Cell(usize),

    pub fn init(graph: *zer0.Graph) !App {
        return .{ .step = try .create(graph, 1) };
    }

    pub fn view(self: *App, v: *zer0.View(Action)) !void {
        const step = try v.read(self.step);
        var page = try v.column(.page, .{ .width = .fill, .height = .fill, .gap = 24, .align_items = .center, .justify_content = .center });
        try page.stepper(.steps, .{ .steps = &.{ "Cart", "Address", "Payment" }, .current = step, .change = .to(.step) });
        try page.button(.next, .{ .label = if (step < 2) "Continue" else "Start again", .activate = .next });
    }

    pub fn onAction(self: *App, action: Action) !void {
        try self.step.set(switch (action) {
            .step => |i| i,
            .next => (try self.step.get() + 1) % 3,
        });
    }
};

pub const main = zer0.entry(App, .{ .title = "Stepper", .width = 480, .height = 300 });
