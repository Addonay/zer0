//! The same piece twice, each with a state of its own.
const zer0 = @import("zer0");

pub const App = struct {
    pub const Action = union(enum) { flip: zer0.Cell(bool) };

    pub fn init(_: *zer0.Graph) !App {
        return .{};
    }

    pub fn view(self: *App, v: *zer0.View(Action)) !void {
        var page = try v.column(.page, .{ .width = .fill, .height = .fill, .gap = 12, .align_items = .center, .justify_content = .center });
        try page.component(.password, .{}, self, secret);
        try page.component(.pin, .{}, self, secret);
    }

    pub fn onAction(_: *App, action: Action) !void {
        try action.flip.set(!try action.flip.get());
    }

    /// Whether the text is hidden is remembered here, not in the app.
    fn secret(_: *App, v: *zer0.View(Action), owner: zer0.Owner) anyerror!void {
        const hidden = try owner.remember(.hidden, bool, true);
        const hide = try v.read(hidden);
        var row = try v.row(.row, .{ .gap = 8 });
        try row.textField(.field, .{ .password = hide, .placeholder = "Secret", .accessible_name = "Secret", .width = .{ .px = 220 } });
        try row.button(.flip, .{ .label = if (hide) "Show" else "Hide", .variant = .quiet, .activate = .{ .flip = hidden } });
    }
};

pub const main = zer0.entry(App, .{ .title = "Component", .width = 480, .height = 300 });
