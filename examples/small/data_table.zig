//! Ten thousand made-up share prices in a table (`zig build run-data-table`).
//! Click a column's title to sort by it, drag its edge to resize it. Rises
//! are green and falls red.
const std = @import("std");
const zer0 = @import("zer0");

const widgets = zer0.ui.widgets;
const count = 10_000;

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

const columns = [_]widgets.Column{
    .{ .title = "Symbol", .width = .{ .px = 110 }, .sortable = true },
    .{ .title = "Price", .alignment = .end, .sortable = true },
    .{ .title = "Change", .alignment = .end, .sortable = true },
    .{ .title = "Percent", .alignment = .end, .sortable = true },
    .{ .title = "Open", .alignment = .end, .sortable = true },
    .{ .title = "Volume", .alignment = .end, .sortable = true },
};

const DataTable = struct {
    pub const Action = union(enum) { sort: usize };
    const View = zer0.View(Action);

    allocator: std.mem.Allocator,
    quotes: []Quote,
    sort: widgets.Sort = .{ .column = 0 },
    dirty: bool = false,

    pub fn initWith(allocator: std.mem.Allocator, _: *zer0.Graph, _: void) !DataTable {
        const quotes = try allocator.alloc(Quote, count);
        // The same numbers every run.
        var prng: std.Random.DefaultPrng = .init(1);
        const random = prng.random();
        for (quotes) |*q| {
            for (&q.symbol) |*c| c.* = random.intRangeAtMost(u8, 'A', 'Z');
            q.open = 5 + random.float(f32) * 500;
            q.change = (random.float(f32) - 0.5) * q.open * 0.12;
            q.price = q.open + q.change;
            q.volume = random.intRangeAtMost(u32, 1_000, 9_000_000);
        }
        var self: DataTable = .{ .allocator = allocator, .quotes = quotes };
        self.order();
        return self;
    }

    pub fn deinit(self: *DataTable) void {
        self.allocator.free(self.quotes);
    }

    fn order(self: *DataTable) void {
        std.mem.sort(Quote, self.quotes, self.sort, struct {
            fn less(by: widgets.Sort, x: Quote, y: Quote) bool {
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
        }.less);
    }

    pub fn view(self: *DataTable, v: *View) !void {
        var page = try v.column(.page, .{ .width = .fill, .height = .fill, .padding = .all(16), .gap = 10 });
        try page.heading(.title, "10,000 share prices", .{ .font_size = 18, .weight = 600 });
        try page.table(.quotes, .{ .columns = &columns, .count = self.quotes.len, .row_height = 30, .sort = self.sort, .sort_change = .to(.sort), .accessible_name = "Share prices" }, self, row);
    }

    fn row(self: *DataTable, v: *View, i: usize) anyerror!void {
        const q = self.quotes[i];
        const color: zer0.Input(zer0.Color) = if (q.change < 0) .theme(.danger) else .theme(.success);
        var r = try v.tableRow(i, .{ .columns = &columns, .index = i, .height = 30, .striped = true, .accessible_name = &q.symbol });
        try r.text(&q.symbol);
        try number(&r, "{d:.2}", q.price, .theme(.foreground));
        try number(&r, "{d:.2}", q.change, color);
        try number(&r, "{d:.2}%", q.percent(), color);
        try number(&r, "{d:.2}", q.open, .theme(.foreground));
        try number(&r, "{d}", q.volume, .theme(.muted));
    }

    fn number(r: anytype, comptime fmt: []const u8, value: anytype, color: zer0.Input(zer0.Color)) !void {
        var buf: [32]u8 = undefined;
        var cell = try r.cell();
        // Figures of one width, so the columns line up.
        try cell.label(.text, try std.fmt.bufPrint(&buf, fmt, .{value}), .{ .color = color, .features = &.{.{ .tag = "tnum".* }} });
    }

    pub fn onAction(self: *DataTable, act: Action) !void {
        const same = self.sort.column == act.sort;
        self.sort = .{ .column = act.sort, .descending = same and !self.sort.descending };
        self.order();
        self.dirty = true;
    }

    pub fn consumeNeedsRebuild(self: *DataTable) bool {
        defer self.dirty = false;
        return self.dirty;
    }
};

pub const main = zer0.entry(DataTable, .{ .title = "Data table", .app_id = "zer0-data-table", .width = 760, .height = 560 });
