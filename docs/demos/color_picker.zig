//! The swatch takes the colour as it is picked.
const zer0 = @import("zer0");

pub const App = struct {
    pub const Action = union(enum) { color: zer0.Color };

    color: zer0.Cell(zer0.Color),

    pub fn init(graph: *zer0.Graph) !App {
        return .{ .color = try .create(graph, .rgbHex(0xf76b15, 1)) };
    }

    pub fn view(self: *App, v: *zer0.View(Action)) !void {
        const color = try v.read(self.color);
        var page = try v.row(.page, .{ .width = .fill, .height = .fill, .gap = 24, .align_items = .center, .justify_content = .center });
        _ = try page.panel(.swatch, .{ .width = .{ .px = 96 }, .height = .{ .px = 96 }, .corner_radius = 24, .continuous_corners = true, .background = .val(color) });
        try page.colorPicker(.color, .{
            .value = color,
            .alpha = true,
            .swatches = &.{ .rgbHex(0xe5484d, 1), .rgbHex(0xf76b15, 1), .rgbHex(0x46a758, 1), .rgbHex(0x0090ff, 1), .rgbHex(0x8e4ec6, 1) },
            .change = .to(.color),
        });
    }

    pub fn onAction(self: *App, action: Action) !void {
        try self.color.set(action.color);
    }
};

pub const main = zer0.entry(App, .{ .title = "Color picker", .width = 480, .height = 300 });
