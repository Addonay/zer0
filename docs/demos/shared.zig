//! The tile flies from its place in one view to its place in the next.
const zer0 = @import("zer0");

pub const App = struct {
    pub const Action = union(enum) { open: u8, close };

    open: zer0.Cell(?u8),

    pub fn init(graph: *zer0.Graph) !App {
        return .{ .open = try .create(graph, null) };
    }

    pub fn view(self: *App, v: *zer0.View(Action)) !void {
        const colors = [_]u24{ 0x3e63dd, 0xd6409f, 0xf76b15, 0x2b9a66 };
        var page = try v.column(.page, .{ .width = .fill, .height = .fill, .gap = 12, .align_items = .center, .justify_content = .center });
        if (try v.read(self.open)) |i| {
            var big = try page.interactive(.big, .{ .width = .{ .px = 300 }, .height = .{ .px = 180 }, .corner_radius = 24, .background = .val(.rgbHex(colors[i], 1)), .transition_key = ([_][]const u8{ "a", "b", "c", "d" })[i] }, .{ .accessible_name = "Close", .activate = .close });
            try big.label(.hint, "Press to go back", .{ .color = .val(.white), .margin = .all(18), .pointer_transparent = true, .enter = .{ .duration_ms = 300, .delay_ms = 150 } });
        } else {
            var row = try page.row(.row, .{ .gap = 12 });
            for (colors, 0..) |color, i| {
                _ = try row.interactive(i, .{ .width = .{ .px = 64 }, .height = .{ .px = 64 }, .corner_radius = 16, .background = .val(.rgbHex(color, 1)), .transition_key = ([_][]const u8{ "a", "b", "c", "d" })[i] }, .{ .accessible_name = "Open", .activate = .{ .open = @intCast(i) } });
            }
        }
    }

    pub fn onAction(self: *App, action: Action) !void {
        try self.open.set(switch (action) {
            .open => |i| i,
            .close => null,
        });
    }
};

pub const main = zer0.entry(App, .{ .title = "Shared", .width = 480, .height = 300 });
