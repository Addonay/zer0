//! Headless data-table controller managing column specs, pinned left/right
//! columns, resize clamping, visibility toggling, column reordering, multi-key
//! sort priority cycling, and stable row-index permutation.
const std = @import("std");

pub const Pin = enum(u8) { none, left, right };
pub const SortDir = enum(u8) {
    none,
    asc,
    desc,

    pub fn cycle(self: SortDir) SortDir {
        return switch (self) {
            .none => .asc,
            .asc => .desc,
            .desc => .none,
        };
    }
};

pub const ColumnSpec = struct {
    id: u32,
    width: f32 = 120.0,
    min_width: f32 = 48.0,
    max_width: f32 = 640.0,
    resizable: bool = true,
    sortable: bool = true,
    visible: bool = true,
    pin: Pin = .none,
};

pub const SortKey = struct {
    column_id: u32,
    dir: SortDir,
};

pub const ColumnLayout = struct {
    id: u32,
    x: f32,
    width: f32,
    pin: Pin,
};

pub const TableModel = struct {
    allocator: std.mem.Allocator,
    columns: std.ArrayList(ColumnSpec) = .empty,
    sorts: std.ArrayList(SortKey) = .empty,
    row_order: std.ArrayList(usize) = .empty,
    selected_row: ?usize = null,

    pub fn init(allocator: std.mem.Allocator) TableModel {
        return .{ .allocator = allocator };
    }

    pub fn deinit(self: *TableModel) void {
        self.columns.deinit(self.allocator);
        self.sorts.deinit(self.allocator);
        self.row_order.deinit(self.allocator);
        self.* = undefined;
    }

    pub fn addColumn(self: *TableModel, spec: ColumnSpec) !void {
        var normalized = spec;
        normalized.width = std.math.clamp(spec.width, spec.min_width, spec.max_width);
        try self.columns.append(self.allocator, normalized);
    }

    fn findColumn(self: *TableModel, id: u32) ?*ColumnSpec {
        for (self.columns.items) |*c| {
            if (c.id == id) return c;
        }
        return null;
    }

    pub fn findColumnConst(self: *const TableModel, id: u32) ?*const ColumnSpec {
        for (self.columns.items) |*c| {
            if (c.id == id) return c;
        }
        return null;
    }

    pub fn resizeColumn(self: *TableModel, id: u32, new_width: f32) bool {
        const col = self.findColumn(id) orelse return false;
        if (!col.resizable or !std.math.isFinite(new_width)) return false;
        col.width = std.math.clamp(new_width, col.min_width, col.max_width);
        return true;
    }

    pub fn setColumnVisible(self: *TableModel, id: u32, visible: bool) bool {
        const col = self.findColumn(id) orelse return false;
        col.visible = visible;
        return true;
    }

    pub fn setColumnPin(self: *TableModel, id: u32, pin: Pin) bool {
        const col = self.findColumn(id) orelse return false;
        col.pin = pin;
        return true;
    }

    pub fn reorderColumn(self: *TableModel, id: u32, dest_index: usize) bool {
        var from_opt: ?usize = null;
        for (self.columns.items, 0..) |c, i| {
            if (c.id == id) {
                from_opt = i;
                break;
            }
        }
        const from = from_opt orelse return false;
        if (self.columns.items.len == 0) return false;
        const to = @min(dest_index, self.columns.items.len - 1);
        if (from == to) return true;
        const moved = self.columns.items[from];
        if (to > from) {
            std.mem.copyForwards(ColumnSpec, self.columns.items[from..to], self.columns.items[from + 1 .. to + 1]);
        } else {
            std.mem.copyBackwards(ColumnSpec, self.columns.items[to + 1 .. from + 1], self.columns.items[to..from]);
        }
        self.columns.items[to] = moved;
        return true;
    }

    /// Cycle sort direction for `column_id`. When `multi` is false, replaces
    /// existing sort keys; when true, appends/updates in priority order.
    pub fn toggleSort(self: *TableModel, column_id: u32, multi: bool) !SortDir {
        const col = self.findColumnConst(column_id) orelse return .none;
        if (!col.sortable) return .none;

        var existing_idx: ?usize = null;
        for (self.sorts.items, 0..) |s, i| {
            if (s.column_id == column_id) {
                existing_idx = i;
                break;
            }
        }

        const next_dir = if (existing_idx) |idx| self.sorts.items[idx].dir.cycle() else .asc;
        if (!multi) {
            self.sorts.clearRetainingCapacity();
            if (next_dir != .none) {
                try self.sorts.append(self.allocator, .{ .column_id = column_id, .dir = next_dir });
            }
            return next_dir;
        }

        if (existing_idx) |idx| {
            if (next_dir == .none) {
                _ = self.sorts.orderedRemove(idx);
            } else {
                self.sorts.items[idx].dir = next_dir;
            }
        } else if (next_dir != .none) {
            try self.sorts.append(self.allocator, .{ .column_id = column_id, .dir = next_dir });
        }
        return next_dir;
    }

    /// Compute horizontal positions for visible columns in left-pinned, scrollable,
    /// and right-pinned bands.
    pub fn computeColumns(self: *const TableModel, out: *std.ArrayList(ColumnLayout), scroll_x: f32, viewport_w: f32) !struct {
        total_width: f32,
        pinned_left_width: f32,
        pinned_right_width: f32,
    } {
        out.clearRetainingCapacity();
        var left_w: f32 = 0;
        var mid_w: f32 = 0;
        var right_w: f32 = 0;
        for (self.columns.items) |c| {
            if (!c.visible) continue;
            switch (c.pin) {
                .left => left_w += c.width,
                .none => mid_w += c.width,
                .right => right_w += c.width,
            }
        }

        var x_left: f32 = 0;
        for (self.columns.items) |c| {
            if (!c.visible or c.pin != .left) continue;
            try out.append(self.allocator, .{ .id = c.id, .x = x_left, .width = c.width, .pin = .left });
            x_left += c.width;
        }
        var x_mid: f32 = left_w - scroll_x;
        for (self.columns.items) |c| {
            if (!c.visible or c.pin != .none) continue;
            try out.append(self.allocator, .{ .id = c.id, .x = x_mid, .width = c.width, .pin = .none });
            x_mid += c.width;
        }
        var x_right: f32 = viewport_w - right_w;
        for (self.columns.items) |c| {
            if (!c.visible or c.pin != .right) continue;
            try out.append(self.allocator, .{ .id = c.id, .x = x_right, .width = c.width, .pin = .right });
            x_right += c.width;
        }
        return .{
            .total_width = left_w + mid_w + right_w,
            .pinned_left_width = left_w,
            .pinned_right_width = right_w,
        };
    }

    /// Build a stably sorted row index permutation using `compare_fn(ctx, col_id, a, b)`.
    pub fn rebuildRowOrder(
        self: *TableModel,
        row_count: usize,
        ctx: anytype,
        comptime compare_fn: fn (@TypeOf(ctx), u32, usize, usize) std.math.Order,
    ) !void {
        self.row_order.clearRetainingCapacity();
        try self.row_order.ensureTotalCapacity(self.allocator, row_count);
        for (0..row_count) |i| self.row_order.appendAssumeCapacity(i);
        if (self.sorts.items.len == 0 or row_count <= 1) return;

        const SortCtx = struct {
            user_ctx: @TypeOf(ctx),
            keys: []const SortKey,

            fn lessThan(sc: @This(), a: usize, b: usize) bool {
                for (sc.keys) |k| {
                    const ord = compare_fn(sc.user_ctx, k.column_id, a, b);
                    if (ord == .eq) continue;
                    return if (k.dir == .asc) ord == .lt else ord == .gt;
                }
                return a < b;
            }
        };
        std.mem.sort(usize, self.row_order.items, SortCtx{
            .user_ctx = ctx,
            .keys = self.sorts.items,
        }, SortCtx.lessThan);
    }
};

test "table model handles pinned column layout, resize clamps, and multi-key stable sort" {
    var tm = TableModel.init(std.testing.allocator);
    defer tm.deinit();

    try tm.addColumn(.{ .id = 1, .width = 100, .min_width = 60, .pin = .left });
    try tm.addColumn(.{ .id = 2, .width = 200 });
    try tm.addColumn(.{ .id = 3, .width = 80, .pin = .right });

    try std.testing.expect(tm.resizeColumn(1, 20)); // Clamps to min_width = 60.
    try std.testing.expectEqual(@as(f32, 60), tm.findColumnConst(1).?.width);

    var layouts: std.ArrayList(ColumnLayout) = .empty;
    defer layouts.deinit(std.testing.allocator);
    const metrics = try tm.computeColumns(&layouts, 30, 400);
    try std.testing.expectEqual(@as(f32, 340), metrics.total_width);
    try std.testing.expectEqual(@as(f32, 0), layouts.items[0].x); // pinned left
    try std.testing.expectEqual(@as(f32, 30), layouts.items[1].x); // scrolled by 30
    try std.testing.expectEqual(@as(f32, 320), layouts.items[2].x); // pinned right at 400 - 80

    const Row = struct { group: u8, score: i32 };
    const rows = [_]Row{
        .{ .group = 2, .score = 10 },
        .{ .group = 1, .score = 50 },
        .{ .group = 1, .score = 20 },
        .{ .group = 2, .score = 10 },
    };
    _ = try tm.toggleSort(1, false); // group asc
    _ = try tm.toggleSort(2, true); // score asc
    _ = try tm.toggleSort(2, true); // score desc
    try tm.rebuildRowOrder(rows.len, @as([]const Row, rows[0..]), struct {
        fn cmp(data: []const Row, col: u32, a: usize, b: usize) std.math.Order {
            return switch (col) {
                1 => std.math.order(data[a].group, data[b].group),
                else => std.math.order(data[a].score, data[b].score),
            };
        }
    }.cmp);
    // Expect group 1 desc score (1, 2), then group 2 preserving original tie order (0, 3).
    try std.testing.expectEqualSlices(usize, &.{ 1, 2, 0, 3 }, tm.row_order.items);
}
