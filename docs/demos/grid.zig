//! As many columns as fit. Drag the slider to make less room.
const zer0 = @import("zer0");

pub const App = struct {
    pub const Action = union(enum) { width: f32 };

    width: zer0.Cell(f32),

    pub fn init(graph: *zer0.Graph) !App {
        return .{ .width = try .create(graph, 420) };
    }

    pub fn view(self: *App, v: *zer0.View(Action)) !void {
        const width = try v.read(self.width);
        var page = try v.column(.page, .{ .width = .fill, .height = .fill, .padding = .all(20), .gap = 16, .align_items = .start });
        try page.slider(.width, .{ .accessible_name = "Width", .value = .bind(self.width), .min = 120, .max = 440, .step = 1, .width = .{ .px = 220 }, .change = .to(.width) });
        var cards = try page.grid(.cards, .{
            .columns = .autoFill(&.{.minmax(.{ .px = 90 }, .{ .fr = 1 })}),
            .gap = 10,
            .container = .{ .width = .{ .px = width }, .max_width = .{ .percent = 1 } },
        });
        for (0..7) |i| {
            const hue = 0.6 + @as(f32, @floatFromInt(i)) * 0.05;
            _ = try cards.panel(i, .{ .height = .{ .px = 56 }, .corner_radius = 10, .animate_layout = .snappy, .column_span = if (i == 0) 2 else 1, .background = .val(zer0.core.color.fromHsv(.{ .h = hue, .s = 0.6, .v = 0.85 }, 1)) });
        }
    }

    pub fn onAction(self: *App, action: Action) !void {
        try self.width.set(action.width);
    }
};

pub const main = zer0.entry(App, .{ .title = "Grid", .width = 480, .height = 300 });
