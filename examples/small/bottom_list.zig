//! A list that starts at its end and stays there as rows arrive, like a chat
//! (`zig build run-bottom-list`). Rows have different heights, measured when
//! they first come into sight. Scroll up and new rows no longer move it.
const std = @import("std");
const zer0 = @import("zer0");

const words = "The quick brown fox jumps over the lazy dog, then stops for a rest by the river and watches the boats go past until the sun is down.";

const BottomList = struct {
    pub const Action = union(enum) { started, add, visible: zer0.ui.virtual_list.ListRange };
    const View = zer0.View(Action);

    count: zer0.Cell(usize),
    range: zer0.Cell(zer0.ui.virtual_list.ListRange),
    ui: ?zer0.Ui(Action) = null,

    pub fn init(graph: *zer0.Graph) !BottomList {
        return .{ .count = try .create(graph, 40), .range = try .create(graph, .{}) };
    }

    pub fn onStart(self: *BottomList, ui: zer0.Ui(Action)) !void {
        self.ui = ui;
        ui.send(.started);
    }

    pub fn view(self: *BottomList, v: *View) !void {
        const count = try v.read(self.count);
        var page = try v.column(.page, .{ .width = .fill, .height = .fill });
        try page.virtualList(.rows, .{
            .rows = .{ .estimated = .{ .count = count, .height = 60 } },
            .follow_end = true,
            .visible = .to(.visible),
            .container = .{ .flex_grow = 1, .flex_basis = .{ .px = 0 }, .width = .fill },
        }, self, row);
        // Its own scope, so scrolling does not build the page again.
        try page.scope(.status, .{ .padding = .all(12), .background = .theme(.surface) }, self, status);
    }

    fn status(self: *BottomList, v: *View) anyerror!void {
        const range = try v.read(self.range);
        var line = try v.row(.line, .{ .gap = 12, .align_items = .center });
        try line.button(.add, .{ .label = "Add a row", .activate = .add });
        var buf: [64]u8 = undefined;
        try line.label(.range, try std.fmt.bufPrint(&buf, "Rows {d} to {d} are in sight", .{ range.start + 1, range.end }), .{ .color = .theme(.muted) });
    }

    fn row(_: *BottomList, v: *View, i: usize) anyerror!void {
        var line = try v.row(i, .{ .width = .fill, .gap = 12, .padding = .symmetric(14, 10) });
        var buf: [16]u8 = undefined;
        try line.label(.number, try std.fmt.bufPrint(&buf, "{d}", .{i + 1}), .{ .width = .{ .px = 32 }, .color = .theme(.muted) });
        const shown = words[0 .. 20 + (i * 37) % (words.len - 20)];
        try line.label(.text, shown, .{ .wrap = .word, .flex_grow = 1, .min_width = .{ .px = 0 }, .max_width = .{ .px = 340 } });
    }

    pub fn onAction(self: *BottomList, act: Action) !void {
        switch (act) {
            .started => self.ui.?.scrollToIndex(.rows, try self.count.get() - 1, .end),
            .add => try self.count.set(try self.count.get() + 1),
            .visible => |r| try self.range.set(r),
        }
    }
};

pub const main = zer0.entry(BottomList, .{ .title = "Bottom list", .app_id = "zer0-bottom-list", .width = 440, .height = 520 });
