//! A panel that hangs from the button before it.
const zer0 = @import("zer0");

pub const App = struct {
    pub const Action = enum { unread, starred };

    unread: zer0.Cell(bool),
    starred: zer0.Cell(bool),

    pub fn init(graph: *zer0.Graph) !App {
        return .{ .unread = try .create(graph, true), .starred = try .create(graph, false) };
    }

    pub fn view(self: *App, v: *zer0.View(Action)) !void {
        var page = try v.column(.page, .{ .width = .fill, .height = .fill, .align_items = .center, .padding = .all(28) });
        try page.button(.filters, .{ .label = "Filters", .variant = .secondary });
        if (try page.popover(.panel, .{ .accessible_name = "Filters", .alignment = .center })) |p| {
            var panel = p;
            try panel.label(.title, "Show only", .{ .weight = 600 });
            try panel.checkbox(.unread, .{ .label = "Unread", .checked = .bind(self.unread), .activate = .unread });
            try panel.checkbox(.starred, .{ .label = "Starred", .checked = .bind(self.starred), .activate = .starred });
        }
    }

    pub fn onAction(self: *App, action: Action) !void {
        const cell = switch (action) {
            .unread => self.unread,
            .starred => self.starred,
        };
        try cell.set(!try cell.get());
    }
};

pub const main = zer0.entry(App, .{ .title = "Popover", .width = 480, .height = 300 });
