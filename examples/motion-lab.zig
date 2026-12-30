//! Every motion option of `View` and every animation call of `Ui` in one
//! window (`zig build run-motion-lab`, `--smoke` draws three frames).
//!
//! - The card's opacity, scale and colour follow a spring when toggled, and
//!   its width animates through layout.
//! - Shuffle reorders the list; each row glides to its new place.
//! - Rows come in as a staggered wave and leave with an exit.
//! - Open flies the thumbnail into the hero card (a shared element).
//! - Play runs a timeline with keyframes and reports when it is done.
//! - The sheet on the right can be dragged; it flies to the stop its release
//!   velocity points at. Arrow keys step between stops when it is focused.
//! - The long list scrolls with momentum on a touchpad, stretches past its
//!   ends, and rests on a row.
//! - The dot keeps pulsing on a clock that stops when the window is hidden;
//!   Burst throws particles.
const std = @import("std");
const zer0 = @import("zer0");

const Lab = struct {
    pub const Action = union(enum) {
        toggle,
        shuffle,
        add,
        remove,
        open,
        play,
        played,
        burst,
        settled: u32,
    };

    graph: *zer0.Graph,
    ui: ?zer0.Ui(Action) = null,
    big: zer0.Cell(bool),
    order: zer0.Cell(u32),
    rows: zer0.Cell(u32),
    detail: zer0.Cell(bool),
    stop: zer0.Cell(u32),
    plays: zer0.Cell(u32),

    const accent = zer0.Color.fromBytes(0x5b, 0x8d, 0xef, 0xff);
    const warm = zer0.Color.fromBytes(0xef, 0x8a, 0x5b, 0xff);
    const surface = zer0.Color.fromBytes(0x1c, 0x22, 0x30, 0xff);

    pub fn init(graph: *zer0.Graph) !Lab {
        return .{
            .graph = graph,
            .big = try .create(graph, false),
            .order = try .create(graph, 0),
            .rows = try .create(graph, 4),
            .detail = try .create(graph, false),
            .stop = try .create(graph, 0),
            .plays = try .create(graph, 0),
        };
    }

    pub fn onStart(self: *Lab, handle: zer0.Ui(Action)) !void {
        self.ui = handle;
    }

    pub fn view(self: *Lab, v: *zer0.View(Action)) !void {
        const big = try v.read(self.big);
        const order = try v.read(self.order);
        const rows = try v.read(self.rows);
        const detail = try v.read(self.detail);
        const stop = try v.read(self.stop);

        var root = try v.row(.root, .{ .width = .fill, .height = .fill, .padding = .all(20), .gap = 20 });
        var left = try root.column(.left, .{ .flex_grow = 1, .gap = 14 });

        var bar = try left.row(.bar, .{ .gap = 8 });
        try bar.button(.toggle, .{ .label = "Toggle", .activate = .toggle });
        try bar.button(.shuffle, .{ .label = "Shuffle", .variant = .secondary, .activate = .shuffle });
        try bar.button(.add, .{ .label = "Add", .variant = .secondary, .activate = .add });
        try bar.button(.remove, .{ .label = "Remove", .variant = .secondary, .activate = .remove });
        try bar.button(.open, .{ .label = if (detail) "Close" else "Open", .variant = .secondary, .activate = .open });
        try bar.button(.play, .{ .label = "Play", .variant = .secondary, .activate = .play });
        try bar.button(.burst, .{ .label = "Burst", .variant = .quiet, .activate = .burst });

        // Values that follow a spring.
        var card = try left.panel(.card, .{
            .width = .{ .px = if (big) 360 else 220 },
            .height = .{ .px = 70 },
            .padding = .all(14),
            .corner_radius = 12,
            .background = .val(if (big) warm else accent),
            .opacity = .val(if (big) 1 else 0.75),
            .scale = .val(if (big) 1.04 else 1),
            .animate = .{ .curve = .bouncy, .size = true },
        });
        try card.label(.text, if (big) "Big and warm" else "Small and cool", .{ .font_size = 16, .animate = .{} });

        // A list that glides when reordered, and rows that come and go.
        var list = try left.column(.list, .{ .gap = 6 });
        for (0..rows) |n| {
            const i = (n + order) % rows;
            var row = try list.panel(i, .{
                .height = .{ .px = 30 },
                .padding = .{ .left = 10, .top = 6 },
                .corner_radius = 6,
                .background = .val(surface),
                .animate_layout = .snappy,
                .enter = (zer0.ui.view.Enter{ .opacity = 0, .x = -20, .duration_ms = 220 }).staggered(i, rows, .{ .step_ms = 40 }),
                .exit = .{ .opacity = 0, .x = 30, .duration_ms = 240, .ease = .out_cubic },
            });
            var buf: [32]u8 = undefined;
            try row.label(.name, try std.fmt.bufPrint(&buf, "Row {d}", .{i + 1}), .{});
        }

        // A shared element: the thumbnail becomes the hero.
        var stage = try left.row(.stage, .{ .height = .{ .px = 140 }, .gap = 12 });
        if (detail) {
            var hero = try stage.panel(.hero, .{ .width = .{ .px = 260 }, .height = .{ .px = 130 }, .corner_radius = 16, .background = .val(warm), .transition_key = "art", .padding = .all(14) });
            try hero.label(.caption, "Hero", .{ .font_size = 18 });
        } else {
            _ = try stage.panel(.thumb, .{ .width = .{ .px = 48 }, .height = .{ .px = 48 }, .corner_radius = 8, .background = .val(warm), .transition_key = "art" });
        }
        _ = try stage.panel(.dot, .{
            .width = .{ .px = 18 },
            .height = .{ .px = 18 },
            .corner_radius = 9,
            .background = .val(accent),
            .loop = .{ .channel = .scale, .from = 0.7, .to = 1.2, .period_ms = 1200, .wave = .sine },
        });
        try stage.particles(.sparks, .{ .width = .{ .px = 120 }, .height = .{ .px = 120 }, .rate = 0, .burst = 0, .color_start = warm });

        // A long list with momentum, a rubber band and resting rows.
        var long = try left.scroll(.long, .{ .height = .{ .px = 160 }, .gap = 4, .scroll_motion = .{ .snap = .children } });
        for (0..40) |i| {
            var buf: [32]u8 = undefined;
            try long.label(i, try std.fmt.bufPrint(&buf, "Item {d}", .{i + 1}), .{ .height = .{ .px = 28 } });
        }

        // A sheet to drag between three stops.
        var track = try root.panel(.track, .{ .width = .{ .px = 140 }, .height = .fill, .corner_radius = 12, .background = .val(surface), .clip = .rounded });
        var sheet = try track.interactive(.sheet, .{
            .width = .fill,
            .height = .{ .px = 120 },
            .corner_radius = 12,
            .background = .val(accent),
            .padding = .all(12),
            .drag = .{ .axis = .y, .min = 0, .max = 260, .stops = &.{ 0, 130, 260 }, .stop = @intCast(stop) },
        }, .{ .accessible_name = "Sheet", .drag_settled = .to(.settled) });
        try sheet.label(.grip, "Drag me", .{});
    }

    pub fn onAction(self: *Lab, action: Action) !void {
        switch (action) {
            .toggle => try self.big.set(!try self.big.get()),
            .shuffle => try self.order.set(try self.order.get() + 1),
            .add => try self.rows.set(@min(try self.rows.get() + 1, 8)),
            .remove => try self.rows.set(try self.rows.get() -| 1),
            .open => try self.detail.set(!try self.detail.get()),
            .play => if (self.ui) |u| {
                _ = u.play(&.{
                    .{ .target = .name("card"), .channel = .rotation, .keyframes = &.{
                        .{ .at_ms = 0, .value = 0, .ease = .out_cubic },
                        .{ .at_ms = 120, .value = 0.08, .ease = .in_out_sine },
                        .{ .at_ms = 260, .value = -0.08, .ease = .in_out_sine },
                        .{ .at_ms = 400, .value = 0 },
                    } },
                    .{ .target = .name("card"), .channel = .translate_x, .to = 40, .curve = .snappy, .after_previous = true },
                    .{ .target = .name("card"), .channel = .translate_x, .to = 0, .curve = .gentle, .after_previous = true },
                }, .{ .done = .played });
            },
            .played => try self.plays.set(try self.plays.get() + 1),
            .burst => if (self.ui) |u| u.burst(.sparks, 40),
            .settled => |s| try self.stop.set(s),
        }
    }
};

pub const main = zer0.entry(Lab, .{ .title = "zer0 motion lab", .app_id = "zer0-motion-lab", .width = 760, .height = 640 });
