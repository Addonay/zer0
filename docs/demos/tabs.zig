//! `tabBar` returns the panel of the chosen tab, to fill.
const zer0 = @import("zer0");

pub const App = struct {
    pub const Action = union(enum) { tab: usize };

    tab: zer0.Cell(usize),

    pub fn init(graph: *zer0.Graph) !App {
        return .{ .tab = try .create(graph, 0) };
    }

    pub fn view(self: *App, v: *zer0.View(Action)) !void {
        const tab = try v.read(self.tab);
        var page = try v.column(.page, .{ .width = .fill, .height = .fill, .padding = .all(20) });
        var panel = try page.tabBar(.tabs, .{ .tabs = &.{ "Account", "Billing", "Members" }, .selected = tab, .accessible_name = "Settings", .change = .to(.tab) });
        try panel.label(.text, switch (tab) {
            0 => "Your name, picture and password.",
            1 => "The plan you are on, and past invoices.",
            else => "Who can see and change this project.",
        }, .{ .color = .theme(.muted), .margin = .{ .top = 16 } });
    }

    pub fn onAction(self: *App, action: Action) !void {
        try self.tab.set(action.tab);
    }
};

pub const main = zer0.entry(App, .{ .title = "Tabs", .width = 480, .height = 300 });
