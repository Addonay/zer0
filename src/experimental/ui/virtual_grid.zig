//! 2D virtualized grid viewport calculator combining Fenwick prefix sums for
//! dynamic row heights and column widths, sticky header offsets, overscan
//! clamping, and minimal-scroll cell reveal.
const std = @import("std");
const core = @import("../../core/root.zig");
const virtual_list = @import("../../ui/virtual_list.zig");

pub const GridRange = struct {
    row_start: usize,
    row_end: usize, // exclusive
    col_start: usize,
    col_end: usize, // exclusive

    pub fn visibleCount(self: GridRange) usize {
        return (self.row_end - self.row_start) * (self.col_end - self.col_start);
    }
};

pub const VirtualGrid = struct {
    allocator: std.mem.Allocator,
    rows: virtual_list.FenwickHeights,
    cols: virtual_list.FenwickHeights,
    scroll_x: f32 = 0,
    scroll_y: f32 = 0,
    viewport: core.geometry.Size = core.geometry.Size.zero,
    overscan_rows: usize = 2,
    overscan_cols: usize = 1,
    sticky_rows: usize = 0,
    sticky_cols: usize = 0,

    pub fn init(
        allocator: std.mem.Allocator,
        row_count: usize,
        col_count: usize,
        default_row_h: f32,
        default_col_w: f32,
    ) !VirtualGrid {
        var rows = virtual_list.FenwickHeights.init(allocator);
        errdefer rows.deinit();
        try rows.buildUniform(row_count, default_row_h);
        var cols = virtual_list.FenwickHeights.init(allocator);
        errdefer cols.deinit();
        try cols.buildUniform(col_count, default_col_w);
        return .{
            .allocator = allocator,
            .rows = rows,
            .cols = cols,
        };
    }

    pub fn deinit(self: *VirtualGrid) void {
        self.rows.deinit();
        self.cols.deinit();
        self.* = undefined;
    }

    pub fn contentSize(self: *const VirtualGrid) core.geometry.Size {
        return core.geometry.Size.init(@floatCast(self.cols.totalHeight()), @floatCast(self.rows.totalHeight()));
    }

    pub fn maxScrollX(self: *const VirtualGrid) f32 {
        return @max(0.0, @as(f32, @floatCast(self.cols.totalHeight())) - self.viewport.width);
    }

    pub fn maxScrollY(self: *const VirtualGrid) f32 {
        return @max(0.0, @as(f32, @floatCast(self.rows.totalHeight())) - self.viewport.height);
    }

    pub fn setScroll(self: *VirtualGrid, x: f32, y: f32) void {
        self.scroll_x = std.math.clamp(x, 0.0, self.maxScrollX());
        self.scroll_y = std.math.clamp(y, 0.0, self.maxScrollY());
    }

    pub fn visibleRange(self: *const VirtualGrid) GridRange {
        const rc = self.rows.count();
        const cc = self.cols.count();
        if (rc == 0 or cc == 0) return .{ .row_start = 0, .row_end = 0, .col_start = 0, .col_end = 0 };

        const first_row = self.rows.indexAtOffset(self.scroll_y);
        const last_row_inc = self.rows.indexAtOffset(self.scroll_y + @max(self.viewport.height - 0.001, 0.0));
        const r0 = if (first_row > self.overscan_rows) first_row - self.overscan_rows else 0;
        const r1 = @min(rc, last_row_inc + 1 + self.overscan_rows);

        const first_col = self.cols.indexAtOffset(self.scroll_x);
        const last_col_inc = self.cols.indexAtOffset(self.scroll_x + @max(self.viewport.width - 0.001, 0.0));
        const c0 = if (first_col > self.overscan_cols) first_col - self.overscan_cols else 0;
        const c1 = @min(cc, last_col_inc + 1 + self.overscan_cols);

        return .{ .row_start = r0, .row_end = r1, .col_start = c0, .col_end = c1 };
    }

    /// Return the viewport-space rectangle of cell `(row, col)`, pinning sticky
    /// header rows/columns against the viewport origin.
    pub fn cellRect(self: *const VirtualGrid, row: usize, col: usize) core.geometry.Rect {
        const doc_y = self.rows.prefixSum(row);
        const doc_x = self.cols.prefixSum(col);
        const h: f32 = @floatCast(self.rows.heights.items[row]);
        const w: f32 = @floatCast(self.cols.heights.items[col]);
        const x: f32 = @floatCast(if (col < self.sticky_cols) doc_x else doc_x - self.scroll_x);
        const y: f32 = @floatCast(if (row < self.sticky_rows) doc_y else doc_y - self.scroll_y);
        return core.geometry.Rect.init(x, y, w, h);
    }

    /// Minimal scroll ensuring cell `(row, col)` clears sticky headers and fits
    /// within the viewport.
    pub fn revealCell(self: *VirtualGrid, row: usize, col: usize) void {
        if (row >= self.rows.count() or col >= self.cols.count()) return;
        const sticky_h = if (self.sticky_rows > 0) self.rows.prefixSum(@min(self.sticky_rows, self.rows.count())) else 0;
        const sticky_w = if (self.sticky_cols > 0) self.cols.prefixSum(@min(self.sticky_cols, self.cols.count())) else 0;

        if (row >= self.sticky_rows) {
            const top = self.rows.prefixSum(row);
            const bot = top + self.rows.heights.items[row];
            if (top < self.scroll_y + sticky_h) {
                self.scroll_y = @floatCast(top - sticky_h);
            } else if (bot > self.scroll_y + self.viewport.height) {
                self.scroll_y = @floatCast(bot - self.viewport.height);
            }
        }
        if (col >= self.sticky_cols) {
            const left = self.cols.prefixSum(col);
            const right = left + self.cols.heights.items[col];
            if (left < self.scroll_x + sticky_w) {
                self.scroll_x = @floatCast(left - sticky_w);
            } else if (right > self.scroll_x + self.viewport.width) {
                self.scroll_x = @floatCast(right - self.viewport.width);
            }
        }
        self.setScroll(self.scroll_x, self.scroll_y);
    }
};

test "virtual grid tracks 2d fenwick windows, sticky headers, and minimal reveal" {
    var grid = try VirtualGrid.init(std.testing.allocator, 10_000, 500, 28, 100);
    defer grid.deinit();
    grid.viewport = core.geometry.Size.init(500, 280);
    grid.sticky_rows = 1;
    grid.sticky_cols = 1;

    try grid.rows.setHeight(5, 56);
    grid.setScroll(250, 140);
    const vis = grid.visibleRange();
    try std.testing.expect(vis.visibleCount() < 160); // Tiny fraction of 5M cells.

    // Sticky cell stays anchored at origin even when scrolled.
    const hdr = grid.cellRect(0, 0);
    try std.testing.expectEqual(@as(f32, 0), hdr.origin.x);
    try std.testing.expectEqual(@as(f32, 0), hdr.origin.y);

    // Revealing a distant cell brings it completely into view past sticky headers.
    grid.revealCell(50, 20);
    const target = grid.cellRect(50, 20);
    try std.testing.expect(target.origin.y >= 28 - 0.1);
    try std.testing.expect(target.bottom() <= 280 + 0.1);
    try std.testing.expect(target.origin.x >= 100 - 0.1);
    try std.testing.expect(target.right() <= 500 + 0.1);
}
