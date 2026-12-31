//! A card that is a control: all of it can be pressed.
const zer0 = @import("zer0");

pub const App = struct {
    pub const Action = union(enum) { plan: u8 };

    plan: zer0.Cell(u8),

    pub fn init(graph: *zer0.Graph) !App {
        return .{ .plan = try .create(graph, 0) };
    }

    pub fn view(self: *App, v: *zer0.View(Action)) !void {
        const plan = try v.read(self.plan);
        var page = try v.row(.page, .{ .width = .fill, .height = .fill, .gap = 12, .align_items = .center, .justify_content = .center });
        for ([_][3][]const u8{ .{ "Solo", "For one person", "$0" }, .{ "Team", "Up to ten people", "$12" } }, 0..) |p, i| {
            var card = try page.card(i, .{ .title = p[0], .subtitle = p[1], .selected = plan == i, .activate = .{ .plan = @intCast(i) }, .container = .{ .width = .{ .px = 180 }, .padding = .all(16), .gap = 8 } });
            try card.label(.price, p[2], .{ .font_size = 28, .pointer_transparent = true });
        }
    }

    pub fn onAction(self: *App, action: Action) !void {
        try self.plan.set(action.plan);
    }
};

pub const main = zer0.entry(App, .{ .title = "Card", .width = 480, .height = 300 });
