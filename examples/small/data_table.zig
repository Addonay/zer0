//! Ten thousand made-up share prices in a table (`zig build run-data-table`).
//! Click a column's title to sort by it, drag its edge to resize it. Rises
//! are green and falls red.
pub fn main(init: std.process.Init) !void {
    var app = z.Application.init(init.gpa, .{ .app_id = "zer0-data-table" });
    defer app.deinit();

    const quotes = try init.gpa.alloc(Quote, 10_000);
    defer init.gpa.free(quotes);
    invent(quotes);
    var table: DataTable = .{ .quotes = quotes };
    table.order();
    _ = try app.open(&table, .{ .title = "Data table", .width = 760, .height = 560 });
    try app.run();
}

const Quote = struct {
    symbol: [4]u8,
    price: f32,
    change: f32,
    open: f32,
    volume: u32,

    /// Change since the open, in percent.
    fn percent(q: Quote) f32 {
        return q.change / q.open * 100;
    }
};

/// The same numbers every run.
fn invent(quotes: []Quote) void {
    var prng: std.Random.DefaultPrng = .init(1);
    const random = prng.random();
    for (quotes) |*q| {
        for (&q.symbol) |*c| c.* = random.intRangeAtMost(u8, 'A', 'Z');
        q.open = 5 + random.float(f32) * 500;
        q.change = (random.float(f32) - 0.5) * q.open * 0.12;
        q.price = q.open + q.change;
        q.volume = random.intRangeAtMost(u32, 1_000, 9_000_000);
    }
}

const DataTable = struct {
    const UI = z.UI(DataTable);
    const columns = [_]z.Column{
        .{ .title = "Symbol", .width = .{ .px = 110 }, .sortable = true },
        .{ .title = "Price", .alignment = .end, .sortable = true },
        .{ .title = "Change", .alignment = .end, .sortable = true },
        .{ .title = "Percent", .alignment = .end, .sortable = true },
        .{ .title = "Open", .alignment = .end, .sortable = true },
        .{ .title = "Volume", .alignment = .end, .sortable = true },
    };

    quotes: []Quote,
    sort: z.Sort = .{ .column = 0 },

    pub fn view(self: *const DataTable, ui: *UI) UI.Node {
        return ui.col(.{ .style = s.fill().p(4).gap(2.5), .children = &.{
            ui.text(.{
                .value = "10,000 share prices",
                .heading = 1,
                .style = s.text(.lg).font(.semibold),
            }),
            ui.table(.{
                .label = "Share prices",
                .columns = &columns,
                .count = self.quotes.len,
                .row_height = 30,
                .cell = cell,
                .row = row,
                .sort = self.sort,
                .onSort = sortBy,
                .style = s.grow(),
            }),
        } });
    }

    fn row(_: *const DataTable, ui: *UI, _: usize) UI.Node {
        return ui.tableRow(.{ .striped = true });
    }

    fn cell(self: *const DataTable, ui: *UI, index: usize, column: usize) UI.Node {
        const q = &self.quotes[index];
        // Figures of one width, so the columns line up.
        const plain = s.tabular();
        const moved = plain.fg(if (q.change < 0) .danger else .success);
        return switch (column) {
            0 => ui.text(.{ .value = &q.symbol }),
            1 => ui.text(.{ .value = ui.fmt("{d:.2}", .{q.price}), .style = plain }),
            2 => ui.text(.{ .value = ui.fmt("{d:.2}", .{q.change}), .style = moved }),
            3 => ui.text(.{ .value = ui.fmt("{d:.2}%", .{q.percent()}), .style = moved }),
            4 => ui.text(.{ .value = ui.fmt("{d:.2}", .{q.open}), .style = plain }),
            else => ui.number(.{ .value = q.volume, .style = plain.fg(.muted) }),
        };
    }

    fn sortBy(self: *DataTable, column: usize) void {
        const again = self.sort.column == column;
        self.sort = .{ .column = column, .descending = again and !self.sort.descending };
        self.order();
    }

    fn order(self: *DataTable) void {
        std.mem.sort(Quote, self.quotes, self.sort, before);
    }

    fn before(by: z.Sort, x: Quote, y: Quote) bool {
        const a, const b = if (by.descending) .{ y, x } else .{ x, y };
        return switch (by.column) {
            0 => std.mem.lessThan(u8, &a.symbol, &b.symbol),
            1 => a.price < b.price,
            2 => a.change < b.change,
            3 => a.percent() < b.percent(),
            4 => a.open < b.open,
            else => a.volume < b.volume,
        };
    }
};
const std = @import("std");
const z = @import("zer0");
const s = z.style;
