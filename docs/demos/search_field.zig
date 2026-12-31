//! A list that narrows as you type.
const std = @import("std");
const zer0 = @import("zer0");

const cities = [_][]const u8{ "Amsterdam", "Athens", "Bangkok", "Berlin", "Bogotá", "Cairo", "Lagos", "Lima", "Lisbon", "London", "Nairobi", "Osaka", "Oslo", "Paris", "Quito", "Seoul" };

/// The text a field sends is borrowed, so this keeps a copy.
const Text = struct {
    bytes: [40]u8 = @splat(0),
    len: usize = 0,

    fn of(text: []const u8) Text {
        var t: Text = .{ .len = @min(text.len, 40) };
        @memcpy(t.bytes[0..t.len], text[0..t.len]);
        return t;
    }
};

pub const App = struct {
    pub const Action = union(enum) { query: []const u8, clear };

    query: zer0.Cell(Text),

    pub fn init(graph: *zer0.Graph) !App {
        return .{ .query = try .create(graph, .{}) };
    }

    pub fn view(self: *App, v: *zer0.View(Action)) !void {
        const query = try v.read(self.query);
        const typed = query.bytes[0..query.len];
        var page = try v.column(.page, .{ .width = .fill, .height = .fill, .gap = 10, .align_items = .center, .padding = .all(20) });
        try page.searchField(.search, .{ .placeholder = "Search cities", .value = typed, .width = .{ .px = 280 }, .change = .to(.query), .cancel = .clear });

        var found = try page.scroll(.found, .{ .width = .{ .px = 280 }, .flex_grow = 1, .flex_basis = .{ .px = 0 } });
        for (cities, 0..) |city, i| {
            if (!std.ascii.startsWithIgnoreCase(city, typed)) continue;
            try found.label(i, city, .{ .margin = .symmetric(10, 5) });
        }
    }

    pub fn onAction(self: *App, action: Action) !void {
        try self.query.set(switch (action) {
            .query => |text| .of(text),
            .clear => .{},
        });
    }
};

pub const main = zer0.entry(App, .{ .title = "Search field", .width = 480, .height = 300 });
