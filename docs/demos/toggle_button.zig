//! Buttons that stay down. The app keeps which ones are.
const zer0 = @import("zer0");

pub const App = struct {
    pub const Action = union(enum) { flip: u8 };

    styles: zer0.Cell([3]bool),

    pub fn init(graph: *zer0.Graph) !App {
        return .{ .styles = try .create(graph, .{ true, false, false }) };
    }

    pub fn view(self: *App, v: *zer0.View(Action)) !void {
        const styles = try v.read(self.styles);
        var page = try v.column(.page, .{ .width = .fill, .height = .fill, .gap = 12, .align_items = .center, .justify_content = .center });
        var row = try page.row(.row, .{ .gap = 6 });
        for ([_][]const u8{ "Bold", "Italic", "Underline" }, styles, 0..) |label, on, i| {
            try row.toggleButton(i, .{ .label = label, .pressed = on, .activate = .{ .flip = @intCast(i) } });
        }
        try page.richText(.sample, &.{.{ .text = "The quick brown fox", .weight = if (styles[0]) 700 else 400, .italic = styles[1], .underline = styles[2] }}, .{ .font_size = 20 });
    }

    pub fn onAction(self: *App, action: Action) !void {
        var styles = try self.styles.get();
        styles[action.flip] = !styles[action.flip];
        try self.styles.set(styles);
    }
};

pub const main = zer0.entry(App, .{ .title = "Toggle button", .width = 480, .height = 300 });
