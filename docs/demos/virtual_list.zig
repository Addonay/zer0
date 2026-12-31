//! A hundred thousand rows. Only those in sight exist.
const std = @import("std");
const zer0 = @import("zer0");

pub const App = struct {
    pub const Action = union(enum) { jump: usize };

    const count = 100_000;
    ui: ?zer0.Ui(Action) = null,

    pub fn init(_: *zer0.Graph) !App {
        return .{};
    }

    pub fn onStart(self: *App, handle: zer0.Ui(Action)) !void {
        self.ui = handle;
    }

    pub fn view(self: *App, v: *zer0.View(Action)) !void {
        var page = try v.column(.page, .{ .width = .fill, .height = .fill });
        var bar = try page.row(.bar, .{ .gap = 8, .padding = .all(10), .background = .theme(.surface) });
        try bar.button(.top, .{ .label = "First", .variant = .secondary, .activate = .{ .jump = 0 } });
        try bar.button(.middle, .{ .label = "Row 50,000", .variant = .secondary, .activate = .{ .jump = 49_999 } });
        try bar.button(.end, .{ .label = "Last", .variant = .secondary, .activate = .{ .jump = count - 1 } });
        try page.virtualList(.rows, .{
            .container = .{ .width = .fill, .flex_grow = 1, .flex_basis = .{ .px = 0 } },
            .rows = .{ .uniform = .{ .count = count, .height = 34 } },
        }, self, buildRow);
    }

    fn buildRow(_: *App, v: *zer0.View(Action), i: usize) anyerror!void {
        var buf: [32]u8 = undefined;
        var row = try v.row(zer0.Key.item(@intCast(i)), .{ .height = .{ .px = 34 }, .gap = 12, .padding = .symmetric(14, 0), .align_items = .center });
        const hue = @as(f32, @floatFromInt(i % 360)) / 360;
        _ = try row.panel(.dot, .{ .width = .{ .px = 10 }, .height = .{ .px = 10 }, .corner_radius = 5, .background = .val(zer0.core.color.fromHsv(.{ .h = hue, .s = 0.6, .v = 0.9 }, 1)) });
        try row.label(.text, try std.fmt.bufPrint(&buf, "Row {d}", .{i + 1}), .{});
    }

    pub fn onAction(self: *App, action: Action) !void {
        if (self.ui) |ui| ui.scrollToIndex(.rows, action.jump, .center);
    }
};

pub const main = zer0.entry(App, .{ .title = "Virtual list", .width = 480, .height = 300 });
