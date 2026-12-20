//! Composed public-API Scroll & Drag example (`zig build run-interact`).
//! Demonstrates:
//! - Outer clipped `.scroll` containing `Item 1..8`, an inner draggable control
//!   (`Scroll Drag`), and a nested `.scroll` (`Sub 1..4`) with residual scroll
//!   chaining at bounds and high-resolution fractional wheel deltas.
//! - Focus-follow scrolling on `Tab`/`Shift+Tab` (never fighting intentional
//!   wheel scrolling) and explicit reveal-before-activate when `Enter`/`Space`
//!   targets a scrolled-away item.
//! - Application-owned drag baseline + exact `begin`/`update`/`commit`/`cancel`
//!   lifecycle with `gesture_id` validation so `Escape`/focus-loss rolls back
//!   only the current gesture and preserves prior drags and keyboard nudges.
const std = @import("std");
const zer0 = @import("zer0");

const InteractApp = struct {
    pub const Action = union(enum) {
        pick_item: i64,
        handle_click,
        inner_drag_click,
    };

    graph: *zer0.reactive.Graph,
    selected_item: zer0.reactive.Cell(i64),
    handle_clicks: zer0.reactive.Cell(i64),
    drag_x: zer0.reactive.Cell(f32),
    drag_x_int: zer0.reactive.Memo(i64),
    inner_drag_x: zer0.reactive.Cell(f32),
    drag_y: zer0.reactive.Cell(f32),

    // Application-owned pre-gesture baselines and owner gesture IDs.
    handle_baseline_x: f32 = 0,
    handle_gesture_id: u64 = 0,
    inner_baseline_x: f32 = 0,
    inner_gesture_id: u64 = 0,

    const card_bg = zer0.core.color.Rgba.fromBytes(0x16, 0x1b, 0x26, 0xff);
    const card_border = zer0.core.color.Rgba.fromBytes(0x2a, 0x33, 0x45, 0xff);
    const well_bg = zer0.core.color.Rgba.fromBytes(0x0f, 0x14, 0x1d, 0xff);
    const nested_bg = zer0.core.color.Rgba.fromBytes(0x0b, 0x10, 0x18, 0xff);
    const text_primary = zer0.core.color.Rgba.fromBytes(0xf1, 0xf5, 0xf9, 0xff);
    const text_muted = zer0.core.color.Rgba.fromBytes(0x94, 0xa3, 0xb8, 0xff);

    fn computeDragInt(reads: *zer0.reactive.reads.Reads, cell: zer0.reactive.Cell(f32)) anyerror!i64 {
        return @intFromFloat(@round(try reads.get(cell)));
    }

    pub fn init(graph: *zer0.reactive.Graph) !InteractApp {
        const selected_item = try zer0.reactive.Cell(i64).create(graph, 0);
        const handle_clicks = try zer0.reactive.Cell(i64).create(graph, 0);
        const drag_x = try zer0.reactive.Cell(f32).create(graph, 0);
        const drag_y = try zer0.reactive.Cell(f32).create(graph, 0);
        const inner_drag_x = try zer0.reactive.Cell(f32).create(graph, 0);
        const drag_x_int = try zer0.reactive.Memo(i64).create(graph, drag_x, computeDragInt);
        return .{
            .graph = graph,
            .selected_item = selected_item,
            .handle_clicks = handle_clicks,
            .drag_x = drag_x,
            .drag_x_int = drag_x_int,
            .inner_drag_x = inner_drag_x,
            .drag_y = drag_y,
        };
    }

    pub fn view(self: *InteractApp, v: *zer0.ui.View(Action)) !void {
        var root = try v.column(.app, .{
            .width = .fill,
            .height = .fill,
            .padding = zer0.core.geometry.Insets.all(20),
            .gap = 12,
            .align_items = .center,
            .justify_content = .center,
        });
        var card = try root.panel(.card, .{
            .width = .{ .px = 460 },
            .padding = zer0.core.geometry.Insets.all(20),
            .gap = 14,
            .corner_radius = 16,
            .border_width = 1,
            .border_color = .{ .fixed = card_border },
            .background = .{ .fixed = card_bg },
            .shadow_radius = 10,
            .align_items = .center,
        });
        try card.label(.title, "Scroll & Drag", .{
            .role = .heading1,
            .heading_level = 1,
            .color = .{ .fixed = text_primary },
            .font_size = 22,
        });

        var stats_row = try card.row(.stats_row, .{
            .gap = 24,
            .align_items = .center,
            .justify_content = .center,
        });
        var picked_col = try stats_row.column(.picked_col, .{ .align_items = .center, .gap = 2 });
        try picked_col.label(.picked_lbl, "Picked Item", .{ .role = .caption, .color = .{ .fixed = text_muted }, .font_size = 12 });
        try picked_col.number(i64, .picked_val, .{ .cell = self.selected_item, .role = .number, .font_size = 28, .color = .{ .fixed = text_primary } });

        var clicks_col = try stats_row.column(.clicks_col, .{ .align_items = .center, .gap = 2 });
        try clicks_col.label(.clicks_lbl, "Handle Clicks", .{ .role = .caption, .color = .{ .fixed = text_muted }, .font_size = 12 });
        try clicks_col.number(i64, .clicks_val, .{ .cell = self.handle_clicks, .role = .number, .font_size = 28, .color = .{ .fixed = text_primary } });

        var drag_col = try stats_row.column(.drag_col, .{ .align_items = .center, .gap = 2 });
        try drag_col.label(.drag_lbl, "Drag X", .{ .role = .caption, .color = .{ .fixed = text_muted }, .font_size = 12 });
        try drag_col.number(i64, .drag_val, .{ .read = self.drag_x_int.readOnly(), .role = .number, .font_size = 28, .color = .{ .fixed = text_primary } });

        var list = try card.scroll(.item_scroll, .{
            .width = .{ .px = 412 },
            .height = .{ .px = 148 },
            .padding = zer0.core.geometry.Insets.all(8),
            .gap = 8,
            .corner_radius = 10,
            .border_width = 1,
            .border_color = .{ .fixed = card_border },
            .background = .{ .fixed = well_bg },
            .clip = .bounds,
        });

        const labels = [_][]const u8{
            "Item 1", "Item 2", "Item 3", "Item 4",
            "Item 5", "Item 6", "Item 7", "Item 8",
        };
        for (labels, 1..) |lbl, idx| {
            try list.button(zer0.ui.ids.Key.item(@intCast(idx)), .{
                .label = lbl,
                .accessible_name = lbl,
                .variant = .secondary,
                .width = .{ .px = 384 },
                .height = .{ .px = 40 },
                .font_size = 15,
                .activate = .{ .pick_item = @intCast(idx) },
            });
        }

        // Draggable control nested inside scrollable content.
        var inner_track = try list.row(.inner_drag_track, .{
            .width = .{ .px = 384 },
            .height = .{ .px = 48 },
            .corner_radius = 8,
            .border_width = 1,
            .border_color = .{ .fixed = card_border },
            .background = .{ .fixed = nested_bg },
            .align_items = .center,
            .justify_content = .center,
        });
        try inner_track.button(.inner_drag, .{
            .label = "Scroll Drag",
            .accessible_name = "Draggable inside scroll",
            .variant = .primary,
            .draggable = true,
            .offset_x = .{ .cell = self.inner_drag_x.readOnly() },
            .width = .{ .px = 128 },
            .height = .{ .px = 36 },
            .font_size = 14,
            .activate = .inner_drag_click,
        });

        // Nested scrollable region demonstrating residual scroll chaining & nested focus reveal.
        var nested = try list.scroll(.inner_scroll, .{
            .width = .{ .px = 384 },
            .height = .{ .px = 96 },
            .padding = zer0.core.geometry.Insets.all(6),
            .gap = 6,
            .corner_radius = 8,
            .border_width = 1,
            .border_color = .{ .fixed = card_border },
            .background = .{ .fixed = nested_bg },
            .clip = .bounds,
        });
        const sub_labels = [_][]const u8{ "Sub 1", "Sub 2", "Sub 3", "Sub 4" };
        for (sub_labels, 101..) |lbl, id| {
            try nested.button(zer0.ui.ids.Key.item(@intCast(id)), .{
                .label = lbl,
                .accessible_name = lbl,
                .variant = .quiet,
                .width = .{ .px = 360 },
                .height = .{ .px = 34 },
                .font_size = 14,
                .activate = .{ .pick_item = @intCast(id) },
            });
        }

        try card.label(.hint, "Tab reveals · Drag >=6px moves · Esc restores pre-drag baseline", .{
            .role = .caption,
            .color = .{ .fixed = text_muted },
            .font_size = 11,
        });

        var track = try card.row(.drag_track, .{
            .width = .{ .px = 412 },
            .height = .{ .px = 60 },
            .corner_radius = 10,
            .border_width = 1,
            .border_color = .{ .fixed = card_border },
            .background = .{ .fixed = well_bg },
            .align_items = .center,
            .justify_content = .center,
        });
        try track.button(.drag_handle, .{
            .label = "Drag / Click",
            .accessible_name = "Draggable handle",
            .variant = .primary,
            .draggable = true,
            .offset_x = .{ .cell = self.drag_x.readOnly() },
            .offset_y = .{ .cell = self.drag_y.readOnly() },
            .width = .{ .px = 140 },
            .height = .{ .px = 40 },
            .font_size = 15,
            .activate = .handle_click,
        });
    }

    pub fn onAction(self: *InteractApp, action: Action) !void {
        switch (action) {
            .pick_item => |id| _ = try zer0.reactive.batch.setAndFlush(self.graph, self.selected_item, id),
            .handle_click, .inner_drag_click => {
                const cur = try self.handle_clicks.peek(self.graph);
                _ = try zer0.reactive.batch.setAndFlush(self.graph, self.handle_clicks, cur + 1);
            },
        }
    }

    pub fn onDragEvent(self: *InteractApp, action: Action, ev: zer0.app.DragEvent) !void {
        const is_main = action == .handle_click;
        const is_inner = action == .inner_drag_click;
        if (!is_main and !is_inner) return;

        const cell = if (is_main) self.drag_x else self.inner_drag_x;
        const baseline = if (is_main) &self.handle_baseline_x else &self.inner_baseline_x;
        const owner = if (is_main) &self.handle_gesture_id else &self.inner_gesture_id;
        const limit: f32 = if (is_main) 120.0 else 100.0;

        switch (ev.phase) {
            .begin => {
                owner.* = ev.gesture_id;
                baseline.* = try cell.peek(self.graph);
            },
            .update => {
                if (owner.* != ev.gesture_id) return;
                const next = std.math.clamp(baseline.* + ev.total_dx, -limit, limit);
                _ = try zer0.reactive.batch.setAndFlush(self.graph, cell, next);
            },
            .commit => {
                if (owner.* != ev.gesture_id) return;
                owner.* = 0;
            },
            .cancel => {
                if (owner.* != ev.gesture_id) return;
                owner.* = 0;
                _ = try zer0.reactive.batch.setAndFlush(self.graph, cell, baseline.*);
            },
        }
    }
};

pub fn main(init: std.process.Init) !void {
    var args = init.minimal.args.iterate();
    _ = args.next();
    var smoke = false;
    var trace = false;
    while (args.next()) |arg| {
        if (std.mem.eql(u8, arg, "--smoke")) {
            smoke = true;
        } else if (std.mem.eql(u8, arg, "--trace")) {
            trace = true;
        } else {
            return error.UnknownOption;
        }
    }
    try zer0.app.runWindow(InteractApp, init.gpa, init.io, .{
        .title = "zer0  /  Scroll & Drag",
        .app_id = "zer0-interact",
        .width = 520,
        .height = 420,
        .frame_limit = if (smoke) 3 else null,
        .trace = trace,
    });
}
