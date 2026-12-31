//! A message that stays until it is dealt with.
const zer0 = @import("zer0");

pub const App = struct {
    pub const Action = enum { retry, close };

    shown: zer0.Cell(bool),

    pub fn init(graph: *zer0.Graph) !App {
        return .{ .shown = try .create(graph, true) };
    }

    pub fn view(self: *App, v: *zer0.View(Action)) !void {
        var page = try v.column(.page, .{ .width = .fill, .height = .fill, .padding = .all(20), .gap = 12, .align_items = .stretch });
        if (try v.read(self.shown)) try page.banner(.offline, .{
            .tone = .warning,
            .title = "You are offline",
            .body = "Changes are kept here until you reconnect.",
            .action_label = "Retry",
            .action = .retry,
            .dismiss = .close,
        }) else try page.button(.again, .{ .label = "Go offline", .variant = .secondary, .align_self = .start, .activate = .retry });
    }

    pub fn onAction(self: *App, action: Action) !void {
        try self.shown.set(action == .retry);
    }
};

pub const main = zer0.entry(App, .{ .title = "Banner", .width = 480, .height = 300 });
