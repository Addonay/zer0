//! Two thumbs that keep ten apart.
const std = @import("std");
const zer0 = @import("zer0");

pub const App = struct {
    pub const Action = union(enum) { price: zer0.ui.widgets.Range };

    price: zer0.Cell(zer0.ui.widgets.Range),

    pub fn init(graph: *zer0.Graph) !App {
        return .{ .price = try .create(graph, .{ .low = 20, .high = 80 }) };
    }

    pub fn view(self: *App, v: *zer0.View(Action)) !void {
        const price = try v.read(self.price);
        var buf: [32]u8 = undefined;
        var page = try v.column(.page, .{ .width = .fill, .height = .fill, .gap = 12, .align_items = .center, .justify_content = .center });
        try page.label(.value, try std.fmt.bufPrint(&buf, "${d:.0} to ${d:.0}", .{ price.low, price.high }), .{ .font_size = 24 });
        try page.rangeSlider(.price, .{ .low = price.low, .high = price.high, .max = 100, .step = 1, .min_gap = 10, .accessible_name = "Price", .width = .{ .px = 280 }, .change = .to(.price) });
    }

    pub fn onAction(self: *App, action: Action) !void {
        try self.price.set(action.price);
    }
};

pub const main = zer0.entry(App, .{ .title = "Range slider", .width = 480, .height = 300 });
