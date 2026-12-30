//! Pictures that take a while (`zig build run-image-loading`): one arrives at
//! once, one after two seconds, one fails after one. The fetching runs on
//! another thread and is only pretended here; a program would download the
//! bytes. Click a picture to fetch it again.
const std = @import("std");
const zer0 = @import("zer0");

const Fetch = struct { name: []const u8, delay_ms: i64, ok: bool = true };
const fetches = [_]Fetch{
    .{ .name = "Quick", .delay_ms = 30 },
    .{ .name = "Slow", .delay_ms = 2000 },
    .{ .name = "Fails", .delay_ms = 1000, .ok = false },
};

const State = enum { loading, ready, failed };
/// What a fetch sends back: which one it was, and whether it worked.
const Done = struct { index: usize, ok: bool };

/// Runs on another thread. Cancelling the task ends the sleep.
fn fetch(io: std.Io, index: usize) Done {
    io.sleep(.fromMilliseconds(fetches[index].delay_ms), .awake) catch return .{ .index = index, .ok = false };
    return .{ .index = index, .ok = fetches[index].ok };
}

const ImageLoading = struct {
    pub const Action = union(enum) { load: usize, done: Done };

    io: std.Io,
    ui: ?zer0.Ui(Action) = null,
    states: [fetches.len]zer0.Cell(State),

    pub fn initWith(_: std.mem.Allocator, graph: *zer0.Graph, io: std.Io) !ImageLoading {
        var states: [fetches.len]zer0.Cell(State) = undefined;
        for (&states) |*s| s.* = try .create(graph, .loading);
        return .{ .io = io, .states = states };
    }

    pub fn onStart(self: *ImageLoading, ui: zer0.Ui(Action)) !void {
        self.ui = ui;
        for (0..fetches.len) |i| ui.send(.{ .load = i });
    }

    pub fn view(self: *ImageLoading, v: *zer0.View(Action)) !void {
        var page = try v.row(.page, .{ .width = .fill, .height = .fill, .gap = 20, .align_items = .center, .justify_content = .center });
        for (fetches, self.states, 0..) |f, cell, i| {
            const state = try v.read(cell);
            var box = try page.interactive(i, .{
                .width = .{ .px = 180 },
                .height = .{ .px = 160 },
                .gap = 8,
                .padding = .all(10),
                .corner_radius = 10,
                .background = .theme(.surface),
                .align_items = .center,
                .states = .{ .hover = .{ .background = .theme(.surface_raised) } },
            }, .{ .accessible_name = f.name, .activate = .{ .load = i } });
            switch (state) {
                // A grey box that breathes until the picture is there.
                .loading => _ = try box.panel(.waiting, .{ .width = .{ .px = 160 }, .height = .{ .px = 107 }, .corner_radius = 6, .background = .theme(.border), .loop = .{ .channel = .opacity, .from = 0.35, .to = 1, .period_ms = 1200, .wave = .sine } }),
                .ready => try box.image(.picture, .{ .static_bytes = @embedFile("assets/hills.png") }, .{ .width = .{ .px = 160 }, .height = .{ .px = 107 }, .corner_radius = 6, .pointer_transparent = true }),
                .failed => {
                    var failed = try box.panel(.failed, .{ .width = .{ .px = 160 }, .height = .{ .px = 107 }, .corner_radius = 6, .background = .theme(.surface_raised), .align_items = .center, .justify_content = .center, .pointer_transparent = true });
                    try failed.glyph(.mark, .warning, .{ .size = 32, .color = .theme(.danger) });
                },
            }
            try box.label(.name, f.name, .{ .font_size = 13, .pointer_transparent = true });
        }
    }

    pub fn onAction(self: *ImageLoading, act: Action) !void {
        switch (act) {
            .load => |i| {
                try self.states[i].set(.loading);
                // The same key, so clicking again replaces the fetch that is
                // still running.
                _ = try self.ui.?.spawn(fetch, .{ self.io, i }, .to(.done), .{ .key = .item(i) });
            },
            .done => |d| try self.states[d.index].set(if (d.ok) .ready else .failed),
        }
    }
};

pub fn main(init: std.process.Init) !void {
    try zer0.runWith(ImageLoading, init.gpa, init.io, init.io, .{ .title = "Image loading", .app_id = "zer0-image-loading", .width = 680, .height = 260 });
}

test "a fetch that works shows the picture and one that fails says so" {
    var h = try zer0.testing.Harness(ImageLoading).initWith(std.testing.allocator, std.testing.io, .init(680, 260), std.testing.io);
    defer h.deinit();
    try h.expectShown(.{ 0, .waiting });
    h.handle().send(.{ .done = .{ .index = 0, .ok = true } });
    h.handle().send(.{ .done = .{ .index = 2, .ok = false } });
    try h.frame();
    try std.testing.expectEqual(State.ready, try h.app().states[0].get());
    try std.testing.expectEqual(State.failed, try h.app().states[2].get());
}
