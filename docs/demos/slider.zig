//! A slider bound to a cell, and a number that follows it.
const std = @import("std");
const zer0 = @import("zer0");

pub const App = struct {
    pub const Action = union(enum) { volume: f32 };

    volume: zer0.Cell(f32),

    pub fn init(graph: *zer0.Graph) !App {
        return .{ .volume = try .create(graph, 40) };
    }

    pub fn view(self: *App, v: *zer0.View(Action)) !void {
        const volume = try v.read(self.volume);
        var buf: [16]u8 = undefined;
        var page = try v.column(.page, .{ .width = .fill, .height = .fill, .gap = 12, .align_items = .center, .justify_content = .center });
        try page.label(.value, try std.fmt.bufPrint(&buf, "{d:.0}%", .{volume}), .{ .font_size = 32 });
        try page.slider(.volume, .{ .accessible_name = "Volume", .value = .bind(self.volume), .max = 100, .step = 1, .width = .{ .px = 260 }, .change = .to(.volume) });
    }

    pub fn onAction(self: *App, action: Action) !void {
        try self.volume.set(action.volume);
    }
};

pub const main = zer0.entry(App, .{ .title = "Slider", .width = 480, .height = 300 });
