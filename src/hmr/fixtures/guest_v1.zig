//! HMR test fixture v1: initial app with Cell, Memo, TextField, scrollable
//! container, POD field, and custom saveHmrState/loadHmrState hooks.
const std = @import("std");
const zer0 = @import("zer0");

const FixtureAppV1 = struct {
    pub const Action = union(enum) {
        inc,
        dec,
        note_changed,
    };

    allocator: std.mem.Allocator,
    graph: *zer0.reactive.Graph,
    count: zer0.reactive.Cell(i64),
    doubled: zer0.reactive.Memo(i64),
    unused_flag: bool = true,
    step_size: i64 = 1,
    custom_note: []u8,

    fn computeDerived(r: *zer0.reactive.reads.Reads, c: zer0.reactive.Cell(i64)) anyerror!i64 {
        return (try r.get(c)) * 2;
    }

    pub fn initWith(allocator: std.mem.Allocator, graph: *zer0.reactive.Graph, _: void) !FixtureAppV1 {
        const count = try zer0.reactive.Cell(i64).create(graph, 5);
        const doubled = try zer0.reactive.Memo(i64).create(graph, count, computeDerived);
        const note = try allocator.dupe(u8, "init-v1");
        return .{
            .allocator = allocator,
            .graph = graph,
            .count = count,
            .doubled = doubled,
            .custom_note = note,
        };
    }

    pub fn deinit(self: *FixtureAppV1) void {
        self.allocator.free(self.custom_note);
    }

    pub fn saveHmrState(self: *const FixtureAppV1, w: *zer0.hmr.StateWriter) !void {
        try w.putBytes("custom_note", self.custom_note);
    }

    pub fn loadHmrState(self: *FixtureAppV1, r: *const zer0.hmr.StateReader) !void {
        if (r.getBytes("custom_note")) |bytes| {
            const dup = try self.allocator.dupe(u8, bytes);
            self.allocator.free(self.custom_note);
            self.custom_note = dup;
        }
    }

    pub fn view(self: *FixtureAppV1, v: *zer0.ui.View(Action)) !void {
        var root = try v.column(.root, .{
            .width = .fill,
            .height = .fill,
            .padding = zer0.core.geometry.Insets.all(12),
            .gap = 8,
        });
        try root.label(.banner, "v1-banner", .{});
        try root.number(i64, .count_readout, .{ .cell = self.count });
        try root.number(i64, .derived_readout, .{ .read = self.doubled.readOnly() });
        try root.label(.note_label, self.custom_note, .{});
        try root.button(.inc_btn, .{
            .label = "Inc +1",
            .width = .{ .px = 120 },
            .height = .{ .px = 36 },
            .activate = .inc,
        });
        try root.textField(.editor, .{
            .initial_text = "seed",
            .width = .{ .px = 240 },
            .height = .{ .px = 34 },
            .change = .note_changed,
        });
        var sc = try root.scroll(.scroller, .{
            .width = .{ .px = 240 },
            .height = .{ .px = 80 },
            .gap = 4,
        });
        for (0..12) |i| {
            var buf: [24]u8 = undefined;
            const txt = std.fmt.bufPrint(&buf, "Row {d}", .{i}) catch "Row";
            try sc.label(zer0.ui.ids.Key.item(@intCast(i + 1)), txt, .{});
        }
    }

    pub fn onAction(self: *FixtureAppV1, action: Action) !void {
        const cur = try self.count.peek(self.graph);
        switch (action) {
            .inc => _ = try zer0.reactive.batch.setAndFlush(self.graph, self.count, cur + self.step_size),
            .dec => _ = try zer0.reactive.batch.setAndFlush(self.graph, self.count, cur - 1),
            .note_changed => {},
        }
    }

    pub fn onTextChange(self: *FixtureAppV1, action: Action, text: []const u8) !void {
        if (action == .note_changed) {
            const dup = try self.allocator.dupe(u8, text);
            self.allocator.free(self.custom_note);
            self.custom_note = dup;
        }
    }
};

comptime {
    zer0.hmr.exportApp(FixtureAppV1, .{
        .title = "HMR Fixture V1",
        .width = 480,
        .height = 360,
    });
}
