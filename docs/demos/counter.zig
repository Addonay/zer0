//! A counter: two buttons, and a third that works once there is something to
//! reset.
const zer0 = @import("zer0");

pub const App = struct {
    pub const Action = enum { minus, plus, reset };

    count: zer0.Cell(i64),
    can_reset: zer0.Memo(bool),

    pub fn init(graph: *zer0.Graph) !App {
        const count = try zer0.Cell(i64).create(graph, 0);
        return .{ .count = count, .can_reset = try zer0.Memo(bool).create(graph, count, notZero) };
    }

    fn notZero(reads: *zer0.Reads, count: zer0.Cell(i64)) anyerror!bool {
        return try reads.get(count) != 0;
    }

    pub fn view(self: *App, v: *zer0.View(Action)) !void {
        var page = try v.column(.page, .{ .width = .fill, .height = .fill, .gap = 16, .align_items = .center, .justify_content = .center });
        try page.number(.value, self.count, .{ .font_size = 48 });
        var row = try page.row(.buttons, .{ .gap = 8 });
        try row.button(.minus, .{ .label = "−", .variant = .secondary, .activate = .minus });
        try row.button(.plus, .{ .label = "+", .activate = .plus });
        try row.button(.reset, .{ .label = "Reset", .variant = .quiet, .enabled = .bind(self.can_reset), .activate = .reset });
    }

    pub fn onAction(self: *App, action: Action) !void {
        const n = try self.count.get();
        try self.count.set(switch (action) {
            .minus => n - 1,
            .plus => n + 1,
            .reset => 0,
        });
    }
};

pub const main = zer0.entry(App, .{ .title = "Counter", .width = 360, .height = 240 });
