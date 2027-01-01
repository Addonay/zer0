//! Only the rows in sight are built. Click a heading to sort, drag its edge to
//! resize.
const std = @import("std");
const z = @import("zer0");
const s = z.style;

pub const App = struct {
    const UI = z.UI(App);
    const count = 10_000;

    descending: bool = false,
    row: ?usize = null,

    pub fn view(self: *const App, ui: *UI) UI.Node {
        return ui.table(.{
            .label = "Orders",
            .columns = &.{
                .{ .title = "Order", .sortable = true },
                .{ .title = "Status", .width = .{ .px = 110 } },
                .{ .title = "Total", .width = .{ .px = 90 }, .alignment = .end },
            },
            .count = count,
            .cell = cell,
            .row = tableRow,
            .sort = .{ .column = 0, .descending = self.descending },
            .onSort = sort,
            .style = s.fill(),
        });
    }

    fn cell(self: *const App, ui: *UI, row: usize, column: usize) UI.Node {
        const n = if (self.descending) count - row else row + 1;
        return ui.text(.{ .value = switch (column) {
            0 => ui.fmt("#{d}", .{n}),
            1 => ([_][]const u8{ "Shipped", "Paid", "New" })[n % 3],
            else => ui.fmt("${d}.00", .{n * 37 % 400 + 5}),
        } });
    }

    fn tableRow(self: *const App, ui: *UI, row: usize) UI.Node {
        return ui.tableRow(.{
            .striped = true,
            .selected = self.row == row,
            .onClick = ui.bind(choose, row),
        });
    }

    fn sort(self: *App, _: usize) void {
        self.descending = !self.descending;
    }

    fn choose(self: *App, row: usize) void {
        self.row = row;
    }
};

pub fn main(init: std.process.Init) !void {
    var app = z.Application.init(init.gpa, .{});
    defer app.deinit();

    var demo: App = .{};
    _ = try app.open(&demo, .{ .title = "Table", .width = 480, .height = 300 });
    try app.run();
}
