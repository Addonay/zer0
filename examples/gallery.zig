//! A gallery of 7,300 pictures (`zig build examples`, then
//! `zig-out/bin/zer0-gallery`): search, a filter by shape, choosing several
//! with Ctrl and Shift, and a sheet with the details of one. Only the rows in
//! sight are built, so it stays quick however many there are. It is also the
//! workload the benchmarks run.
//!
//! The pictures are drawn as coloured frames of their shape, so the example
//! needs no files. Flags: `--smoke` draws three frames and exits, `--size=WxH`,
//! `--query=text` starts with a search, `--open=N` opens picture N,
//! `--density=compact|comfortable|spacious`, `--trace` prints runtime stats.
const std = @import("std");
const zer0 = @import("zer0");

const widgets = zer0.ui.widgets;

pub const item_count = 7300;
const columns = 5;

pub const Shape = enum(u8) { landscape, portrait, square, panorama };
const shape_names = [_][]const u8{ "All", "Landscape", "Portrait", "Square", "Panorama" };
const places = [_][]const u8{ "Harbour", "Dunes", "Orchard", "Glacier", "Market", "Canyon", "Lagoon", "Meadow", "Station", "Summit", "Archive", "Garden" };

pub const Item = struct {
    name: [24]u8,
    name_len: u8,
    shape: Shape,
    hue: f32,
    kb: u32,
    /// Days since 2020-01-01.
    day: u16,

    pub fn title(self: *const Item) []const u8 {
        return self.name[0..self.name_len];
    }

    /// Width over height.
    pub fn aspect(self: *const Item) f32 {
        return switch (self.shape) {
            .landscape => 1.5,
            .portrait => 0.75,
            .square => 1,
            .panorama => 2.6,
        };
    }
};

/// The same pictures every run: a small linear congruential generator.
pub fn makeItems(out: []Item) void {
    var seed: u64 = 0x2545F4914F6CDD1D;
    for (out, 0..) |*it, i| {
        seed = seed *% 6364136223846793005 +% 1442695040888963407;
        const r = seed >> 33;
        const place = places[r % places.len];
        var name: [24]u8 = undefined;
        const text = std.fmt.bufPrint(&name, "{s} {d:0>4}", .{ place, i + 1 }) catch unreachable;
        it.* = .{
            .name = name,
            .name_len = @intCast(text.len),
            .shape = @fromBackingInt(@intCast(@as(u8, @intCast((r >> 8) % 4)))),
            .hue = @as(f32, @floatFromInt((r >> 12) % 360)) / 360.0,
            .kb = @intCast(200 + (r >> 20) % 9000),
            .day = @intCast((r >> 7) % 2000),
        };
    }
}

pub const Options = struct {
    query: []const u8 = "",
    open: ?usize = null,
    density: zer0.ui.style_tokens.Density = .comfortable,
};

pub const Gallery = struct {
    pub const Action = union(enum) {
        query: []const u8,
        clear,
        shape: usize,
        pick: widgets.SelectEvent,
        open: u32,
        close,
        step: i32,
        density: usize,
        select_none,
    };

    allocator: std.mem.Allocator,
    handle: ?zer0.Ui(Action) = null,
    items: []Item,
    /// Positions in `items` of the pictures that match, in order.
    shown: std.ArrayList(u32) = .empty,
    chosen: widgets.Selection = .{},
    query: [64]u8 = undefined,
    query_len: usize = 0,
    shape: usize = 0,
    open: ?u32 = null,
    density: zer0.ui.style_tokens.Density,
    dirty: bool = true,

    pub fn initWith(allocator: std.mem.Allocator, _: *zer0.Graph, options: Options) !Gallery {
        const items = try allocator.alloc(Item, item_count);
        errdefer allocator.free(items);
        makeItems(items);
        var g: Gallery = .{ .allocator = allocator, .items = items, .density = options.density };
        const n = @min(options.query.len, g.query.len);
        @memcpy(g.query[0..n], options.query[0..n]);
        g.query_len = n;
        try g.filter();
        if (options.open) |o| if (o < item_count) {
            g.open = @intCast(o);
        };
        return g;
    }

    pub fn deinit(self: *Gallery) void {
        self.shown.deinit(self.allocator);
        self.chosen.deinit(self.allocator);
        self.allocator.free(self.items);
    }

    pub fn onStart(self: *Gallery, handle: zer0.Ui(Action)) !void {
        self.handle = handle;
        if (self.density != .comfortable) handle.setDensity(self.density);
    }

    pub fn consumeNeedsRebuild(self: *Gallery) bool {
        defer self.dirty = false;
        return self.dirty;
    }

    /// Work out which pictures match the search and the shape. The choice
    /// counts places among those shown, so it starts again.
    fn filter(self: *Gallery) !void {
        self.shown.clearRetainingCapacity();
        const q = self.query[0..self.query_len];
        for (self.items, 0..) |*it, i| {
            if (self.shape > 0 and @backingInt(it.shape) != self.shape - 1) continue;
            if (q.len > 0 and std.ascii.findIgnoreCase(it.title(), q) == null) continue;
            try self.shown.append(self.allocator, @intCast(i));
        }
        self.chosen.clear();
    }

    fn rowCount(self: *const Gallery) usize {
        return (self.shown.items.len + columns - 1) / columns;
    }

    fn color(it: *const Item, v: f32) zer0.Color {
        return zer0.core.color.fromHsv(.{ .h = it.hue, .s = 0.45, .v = v }, 1);
    }

    /// One row of pictures, built only while it is in sight.
    fn row(self: *Gallery, v: *zer0.View(Action), r: usize) anyerror!void {
        var line = try v.row(r, .{ .gap = 12, .padding = .{ .left = 16, .right = 16, .top = 6, .bottom = 6 }, .height = .{ .percent = 1 } });
        try line.arrowKeys(.horizontal);
        const start = r * columns;
        const end = @min(start + columns, self.shown.items.len);
        for (start..end) |pos| {
            const id = self.shown.items[pos];
            const it = &self.items[id];
            var card = try line.card(@as(u64, id), .{
                .activate = .{ .open = id },
                .selected = self.chosen.contains(pos),
                .accessible_name = it.title(),
                .container = .{ .padding = .all(8), .gap = 6, .flex_grow = 1, .flex_basis = .{ .px = 0 }, .min_width = .{ .px = 0 } },
            });
            try line.selects(pos, .to(.pick));
            // The picture's shape inside a frame of the same height for all.
            var frame = try card.panel(.frame, .{ .height = .{ .px = 112 }, .corner_radius = 6, .background = .val(color(it, 0.28)), .align_items = .center, .justify_content = .center, .pointer_transparent = true });
            const h: f32 = if (it.aspect() >= 1.5) 112 / it.aspect() * 1.3 else 96;
            _ = try frame.panel(.picture, .{ .height = .{ .px = @min(h, 104) }, .aspect_ratio = it.aspect(), .max_width = .{ .percent = 0.92 }, .corner_radius = 4, .background = .val(color(it, 0.78)), .pointer_transparent = true });
            try card.label(.name, it.title(), .{ .font_size = 13, .weight = 600, .overflow = .ellipsis, .pointer_transparent = true });
            var detail: [48]u8 = undefined;
            try card.label(.detail, std.fmt.bufPrint(&detail, "{s} · {d}.{d} MB", .{ shape_names[@backingInt(it.shape) + 1], it.kb / 1000, it.kb % 1000 / 100 }) catch "", .{ .font_size = 12, .color = .theme(.muted), .overflow = .ellipsis, .pointer_transparent = true });
        }
    }

    pub fn view(self: *Gallery, root_view: *zer0.View(Action)) !void {
        var page = try root_view.column(.page, .{ .width = .{ .percent = 1 }, .height = .{ .percent = 1 }, .background = .theme(.background) });
        var top = try page.row(.top, .{ .gap = 12, .align_items = .center, .padding = .symmetric(16, 10), .background = .theme(.surface), .flex_shrink = 0 });
        try top.heading(.title, "Gallery", .{ .font_size = 18, .weight = 600 });
        var count: [64]u8 = undefined;
        const chosen = self.chosen.count();
        const summary = if (chosen > 0)
            std.fmt.bufPrint(&count, "{d} of {d} chosen", .{ chosen, self.shown.items.len }) catch ""
        else
            std.fmt.bufPrint(&count, "{d} pictures", .{self.shown.items.len}) catch "";
        try top.label(.count, summary, .{ .color = .theme(.muted), .font_size = 13, .flex_grow = 1 });
        if (chosen > 0) try top.button(.none, .{ .label = "Clear choice", .variant = .quiet, .height = .{ .px = 32 }, .font_size = 13, .activate = .select_none });
        try top.searchField(.search, .{ .placeholder = "Search pictures", .value = self.query[0..self.query_len], .change = .to(.query), .cancel = .clear });
        try top.segmented(.shape, .{ .options = &shape_names, .selected = self.shape, .accessible_name = "Shape", .change = .to(.shape) });
        try top.segmented(.density, .{ .options = &.{ "Compact", "Cosy", "Roomy" }, .selected = @backingInt(self.density), .accessible_name = "Density", .change = .to(.density) });

        if (self.shown.items.len == 0) {
            try page.emptyState(.nothing, .{ .title = "No pictures match", .body = "Try another word, or show every shape.", .glyph = .search, .action_label = "Show all", .action = .clear });
        } else try page.virtualList(.grid, .{
            .container = .{ .flex_grow = 1, .flex_shrink = 1, .flex_basis = .{ .px = 0 }, .min_height = .{ .px = 0 }, .padding = .{ .top = 8, .bottom = 8 } },
            .rows = .{ .uniform = .{ .count = self.rowCount(), .height = page.metrics().dense(196) } },
        }, self, row);

        if (self.open) |id| try self.details(&page, id);
    }

    fn details(self: *Gallery, page: *zer0.View(Action), id: u32) !void {
        const it = &self.items[id];
        var sheet = try page.sheet(.details, .{ .side = .right, .size = 380, .accessible_name = it.title(), .dismiss = .close, .initial_focus = "close" });
        var head = try sheet.row(.head, .{ .align_items = .center, .gap = 8 });
        try head.heading(.title, it.title(), .{ .font_size = 18, .weight = 600, .flex_grow = 1, .overflow = .ellipsis });
        try head.iconButton(.close, .{ .glyph = .close, .accessible_name = "Close", .activate = .close });
        var frame = try sheet.panel(.frame, .{ .height = .{ .px = 240 }, .corner_radius = 8, .background = .val(color(it, 0.28)), .align_items = .center, .justify_content = .center });
        _ = try frame.panel(.picture, .{ .height = .{ .px = if (it.aspect() > 1.4) 300 / it.aspect() else 220 }, .aspect_ratio = it.aspect(), .max_width = .{ .percent = 0.94 }, .corner_radius = 6, .background = .val(color(it, 0.78)) });
        const date = widgets.Date.fromDays((widgets.Date{ .year = 2020, .month = 1, .day = 1 }).toDays() + it.day);
        var buf: [3][48]u8 = undefined;
        const facts = [_][2][]const u8{
            .{ "Shape", shape_names[@backingInt(it.shape) + 1] },
            .{ "Size", std.fmt.bufPrint(&buf[0], "{d}.{d} MB", .{ it.kb / 1000, it.kb % 1000 / 100 }) catch "" },
            .{ "Taken", std.fmt.bufPrint(&buf[1], "{f}", .{date}) catch "" },
            .{ "Number", std.fmt.bufPrint(&buf[2], "{d} of {d}", .{ id + 1, item_count }) catch "" },
        };
        for (facts, 0..) |f, i| {
            var line = try sheet.row(i, .{ .gap = 8 });
            try line.label(.name, f[0], .{ .width = .{ .px = 80 }, .color = .theme(.muted), .font_size = 13 });
            try line.label(.value, f[1], .{ .font_size = 13 });
        }
        var nav = try sheet.row(.nav, .{ .gap = 8, .margin = .{ .top = 8 } });
        try nav.button(.previous, .{ .label = "Previous", .variant = .quiet, .activate = .{ .step = -1 } });
        try nav.button(.next, .{ .label = "Next", .variant = .quiet, .activate = .{ .step = 1 } });
    }

    pub fn onAction(self: *Gallery, action: Action) !void {
        self.dirty = true;
        switch (action) {
            .query => |t| {
                self.query_len = @min(t.len, self.query.len);
                @memcpy(self.query[0..self.query_len], t[0..self.query_len]);
                try self.filter();
            },
            .clear => {
                self.query_len = 0;
                self.shape = 0;
                try self.filter();
            },
            .shape => |i| {
                self.shape = i;
                try self.filter();
            },
            .pick => |e| try self.chosen.apply(self.allocator, e, self.shown.items.len),
            .open => |id| self.open = id,
            .close => self.open = null,
            .step => |by| if (self.open) |id| {
                // Through the pictures shown, from where this one is.
                const at = std.mem.indexOfScalar(u32, self.shown.items, id) orelse return;
                const next = @as(i64, @intCast(at)) + by;
                if (next >= 0 and next < self.shown.items.len) self.open = self.shown.items[@intCast(next)];
            },
            .density => |d| {
                self.density = @fromBackingInt(@intCast(d));
                if (self.handle) |h| h.setDensity(self.density);
            },
            .select_none => self.chosen.clear(),
        }
    }
};

pub fn main(init: std.process.Init) !void {
    var args = init.minimal.args.iterate();
    _ = args.next();
    var smoke = false;
    var trace = false;
    var options: Options = .{};
    var width: u16 = 1280;
    var height: u16 = 860;
    while (args.next()) |arg| {
        if (std.mem.eql(u8, arg, "--smoke")) {
            smoke = true;
        } else if (std.mem.eql(u8, arg, "--trace")) {
            trace = true;
        } else if (std.mem.startsWith(u8, arg, "--query=")) {
            options.query = arg["--query=".len..];
        } else if (std.mem.startsWith(u8, arg, "--open=")) {
            options.open = try std.fmt.parseInt(usize, arg["--open=".len..], 10);
        } else if (std.mem.startsWith(u8, arg, "--density=")) {
            options.density = std.meta.stringToEnum(zer0.ui.style_tokens.Density, arg["--density=".len..]) orelse return error.UnknownOption;
        } else if (std.mem.startsWith(u8, arg, "--size=")) {
            var it = std.mem.splitScalar(u8, arg["--size=".len..], 'x');
            width = try std.fmt.parseInt(u16, it.next() orelse "", 10);
            height = try std.fmt.parseInt(u16, it.next() orelse return error.UnknownOption, 10);
        } else return error.UnknownOption;
    }
    try zer0.runWith(Gallery, init.gpa, init.io, options, .{
        .title = "zer0  /  Gallery",
        .app_id = "zer0-gallery",
        .width = width,
        .height = height,
        .frame_limit = if (smoke) 3 else null,
        .trace = trace,
    });
}
