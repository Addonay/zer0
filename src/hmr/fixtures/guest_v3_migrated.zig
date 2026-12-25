//! HMR test fixture v3: CHANGED App schema!
//! - Removes `unused_flag`
//! - Reorders fields
//! - Adds a brand-new `bonus: Cell(i64)` defaulting to 100
//! - Adds a brand-new `Action.add_bonus` variant
//! - Changes `Memo` formula to `count * 10 + bonus`
const std = @import("std");
const zer0 = @import("zer0");

const FixtureAppV3 = struct {
    pub const Action = union(enum) {
        add_bonus: i64,
        inc,
        dec,
        note_changed,
    };

    step_size: i64 = 1,
    custom_note: []u8,
    bonus: zer0.reactive.Cell(i64),
    count: zer0.reactive.Cell(i64),
    derived: zer0.reactive.Memo(i64),
    graph: *zer0.reactive.Graph,
    allocator: std.mem.Allocator,

    const MemoCtx = struct {
        count: zer0.reactive.Cell(i64),
        bonus: zer0.reactive.Cell(i64),
    };

    fn computeDerived(r: *zer0.reactive.reads.Reads, ctx: MemoCtx) anyerror!i64 {
        return (try r.get(ctx.count)) * 10 + (try r.get(ctx.bonus));
    }

    pub fn initWith(allocator: std.mem.Allocator, graph: *zer0.reactive.Graph, _: void) !FixtureAppV3 {
        const count = try zer0.reactive.Cell(i64).create(graph, 0);
        const bonus = try zer0.reactive.Cell(i64).create(graph, 100);
        const derived = try zer0.reactive.Memo(i64).create(graph, MemoCtx{ .count = count, .bonus = bonus }, computeDerived);
        const note = try allocator.dupe(u8, "init-v3");
        return .{
            .allocator = allocator,
            .graph = graph,
            .count = count,
            .bonus = bonus,
            .derived = derived,
            .custom_note = note,
        };
    }

    pub fn deinit(self: *FixtureAppV3) void {
        self.allocator.free(self.custom_note);
    }

    pub fn saveHmrState(self: *const FixtureAppV3, w: *zer0.hmr.StateWriter) !void {
        try w.putBytes("custom_note", self.custom_note);
    }

    pub fn loadHmrState(self: *FixtureAppV3, r: *const zer0.hmr.StateReader) !void {
        if (r.getBytes("custom_note")) |bytes| {
            const dup = try self.allocator.dupe(u8, bytes);
            self.allocator.free(self.custom_note);
            self.custom_note = dup;
        }
    }

    pub fn view(self: *FixtureAppV3, v: *zer0.ui.View(Action)) !void {
        var root = try v.column(.root, .{
            .width = .fill,
            .height = .fill,
            .padding = zer0.core.geometry.Insets.all(12),
            .gap = 8,
        });
        try root.label(.banner, "v3-schema-migrated", .{});
        try root.number(i64, .count_readout, .{ .cell = self.count });
        try root.number(i64, .derived_readout, .{ .read = self.derived.readOnly() });
        try root.number(i64, .bonus_readout, .{ .cell = self.bonus });
        try root.label(.note_label, self.custom_note, .{});
        try root.button(.inc_btn, .{
            .label = "Inc +10",
            .width = .{ .px = 120 },
            .height = .{ .px = 36 },
            .activate = .inc,
        });
        try root.button(.bonus_btn, .{
            .label = "Bonus +25",
            .width = .{ .px = 120 },
            .height = .{ .px = 36 },
            .activate = .{ .add_bonus = 25 },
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

    pub fn onAction(self: *FixtureAppV3, action: Action) !void {
        switch (action) {
            .inc => {
                const cur = try self.count.peek(self.graph);
                _ = try zer0.reactive.batch.setAndFlush(self.graph, self.count, cur + 10);
            },
            .dec => {
                const cur = try self.count.peek(self.graph);
                _ = try zer0.reactive.batch.setAndFlush(self.graph, self.count, cur - 1);
            },
            .add_bonus => |delta| {
                const cur = try self.bonus.peek(self.graph);
                _ = try zer0.reactive.batch.setAndFlush(self.graph, self.bonus, cur + delta);
            },
            .note_changed => {},
        }
    }

    pub fn onTextChange(self: *FixtureAppV3, action: Action, text: []const u8) !void {
        if (action == .note_changed) {
            const dup = try self.allocator.dupe(u8, text);
            self.allocator.free(self.custom_note);
            self.custom_note = dup;
        }
    }
};

comptime {
    zer0.hmr.exportApp(FixtureAppV3, .{
        .title = "HMR Fixture V3",
        .width = 480,
        .height = 360,
    });
}
