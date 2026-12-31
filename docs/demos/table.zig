//! Only the rows in sight are built. Click a heading to sort, drag its edge to
//! resize.
const std = @import("std");
const zer0 = @import("zer0");

const Column = zer0.ui.widgets.Column;

pub const App = struct {
    pub const Action = union(enum) { sort: usize, row: usize };

    const columns = [_]Column{
        .{ .title = "Order", .sortable = true },
        .{ .title = "Status", .width = .{ .px = 110 } },
        .{ .title = "Total", .width = .{ .px = 90 }, .alignment = .end },
    };
    const count = 10_000;

    descending: zer0.Cell(bool),
    row: zer0.Cell(?usize),

    pub fn init(graph: *zer0.Graph) !App {
        return .{ .descending = try .create(graph, false), .row = try .create(graph, null) };
    }

    pub fn view(self: *App, v: *zer0.View(Action)) !void {
        const descending = try v.read(self.descending);
        _ = try v.read(self.row);
        var page = try v.column(.page, .{ .width = .fill, .height = .fill });
        try page.table(.orders, .{
            .columns = &columns,
            .count = count,
            .sort = .{ .column = 0, .descending = descending },
            .sort_change = .to(.sort),
            .accessible_name = "Orders",
        }, self, buildRow);
    }

    fn buildRow(self: *App, v: *zer0.View(Action), i: usize) anyerror!void {
        const n = if (try self.descending.get()) count - i else i + 1;
        var row = try v.tableRow(i, .{ .columns = &columns, .striped = true, .index = i, .selected = try self.row.get() == i, .activate = .{ .row = i } });
        var buf: [24]u8 = undefined;
        try row.text(try std.fmt.bufPrint(&buf, "#{d}", .{n}));
        try row.text(if (n % 3 == 0) "Shipped" else if (n % 3 == 1) "Paid" else "New");
        try row.text(try std.fmt.bufPrint(&buf, "${d}.00", .{n * 37 % 400 + 5}));
    }

    pub fn onAction(self: *App, action: Action) !void {
        switch (action) {
            .sort => try self.descending.set(!try self.descending.get()),
            .row => |i| try self.row.set(i),
        }
    }
};

pub const main = zer0.entry(App, .{ .title = "Table", .width = 480, .height = 300 });
