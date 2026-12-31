//! Three choices, and one on top that speaks for all of them.
const zer0 = @import("zer0");

pub const App = struct {
    pub const Action = union(enum) { all, one: u8 };

    on: zer0.Cell([3]bool),

    pub fn init(graph: *zer0.Graph) !App {
        return .{ .on = try .create(graph, .{ true, false, true }) };
    }

    pub fn view(self: *App, v: *zer0.View(Action)) !void {
        const on = try v.read(self.on);
        const count = @as(u8, @intFromBool(on[0])) + @intFromBool(on[1]) + @intFromBool(on[2]);
        var page = try v.column(.page, .{ .width = .fill, .height = .fill, .gap = 12, .align_items = .center, .justify_content = .center });
        var list = try page.column(.list, .{ .gap = 10 });
        try list.checkbox(.all, .{ .label = "Notify me about", .checked = .val(count == 3), .indeterminate = count > 0 and count < 3, .activate = .all });
        var under = try list.column(.under, .{ .gap = 10, .padding = .{ .left = 26 } });
        for ([_][]const u8{ "Replies", "Mentions", "New releases" }, on, 0..) |label, checked, i| {
            try under.checkbox(i, .{ .label = label, .checked = .val(checked), .activate = .{ .one = @intCast(i) } });
        }
    }

    pub fn onAction(self: *App, action: Action) !void {
        var on = try self.on.get();
        switch (action) {
            .all => on = @splat(!(on[0] and on[1] and on[2])),
            .one => |i| on[i] = !on[i],
        }
        try self.on.set(on);
    }
};

pub const main = zer0.entry(App, .{ .title = "Checkbox", .width = 480, .height = 300 });
