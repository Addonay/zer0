//! Right-click the panel, or press the menu key while it has the focus.
const zer0 = @import("zer0");

pub const App = struct {
    pub const Action = union(enum) { color: u24 };

    color: zer0.Cell(u24),

    pub fn init(graph: *zer0.Graph) !App {
        return .{ .color = try .create(graph, 0x3e63dd) };
    }

    pub fn view(self: *App, v: *zer0.View(Action)) !void {
        const color = try v.read(self.color);
        var page = try v.column(.page, .{ .width = .fill, .height = .fill, .gap = 12, .align_items = .center, .justify_content = .center });
        var area = try page.interactive(.area, .{
            .width = .{ .px = 300 },
            .height = .{ .px = 150 },
            .corner_radius = 16,
            .background = .val(.rgbHex(color, 1)),
            .animate = .{},
            .align_items = .center,
            .justify_content = .center,
        }, .{ .accessible_name = "Panel" });
        try area.label(.hint, "Right-click here", .{ .color = .val(.white), .weight = 600 });
        if (try area.contextMenu(.colors, .{ .min_width = 160 })) |m| {
            var menu = m;
            for ([_]struct { []const u8, u24 }{ .{ "Blue", 0x3e63dd }, .{ "Green", 0x2b9a66 }, .{ "Orange", 0xcc4e00 } }, 0..) |c, i| {
                try menu.menuItem(i, .{ .label = c[0], .checked = color == c[1], .activate = .{ .color = c[1] } });
            }
        }
    }

    pub fn onAction(self: *App, action: Action) !void {
        try self.color.set(action.color);
    }
};

pub const main = zer0.entry(App, .{ .title = "Context menu", .width = 480, .height = 300 });
