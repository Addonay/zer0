//! `tip` after a control explains it, on hover and on keyboard focus.
const zer0 = @import("zer0");

pub const App = struct {
    pub const Action = enum { none };

    pub fn init(_: *zer0.Graph) !App {
        return .{};
    }

    pub fn view(_: *App, v: *zer0.View(Action)) !void {
        var page = try v.row(.page, .{ .width = .fill, .height = .fill, .gap = 12, .align_items = .center, .justify_content = .center });
        try page.button(.publish, .{ .label = "Publish", .activate = .none });
        try page.tip("Everyone with the link will see it");
        try page.iconButton(.info, .{ .glyph = .info, .accessible_name = "About drafts" });
        try page.tip("Drafts are kept for 30 days");
    }

    pub fn onAction(_: *App, _: Action) !void {}
};

pub const main = zer0.entry(App, .{ .title = "Tooltip", .width = 480, .height = 300 });
