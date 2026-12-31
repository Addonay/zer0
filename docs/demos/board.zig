//! A small planning app: cards to drag between lists, a filter, a sheet with
//! the details, and toasts that can take things back.
const std = @import("std");
const zer0 = @import("zer0");
const widgets = zer0.ui.widgets;

const Kind = enum { bug, idea, chore };
const Card = struct { title: []const u8, kind: Kind, who: []const u8, points: u8 };

const cards = [_]Card{
    .{ .title = "Tabs jump when the window is narrow", .kind = .bug, .who = "Ada Lovelace", .points = 2 },
    .{ .title = "Try the new spring on sheets", .kind = .idea, .who = "Radia Perlman", .points = 3 },
    .{ .title = "Update the fonts", .kind = .chore, .who = "Alan Turing", .points = 1 },
    .{ .title = "Undo for the colour picker", .kind = .idea, .who = "Grace Hopper", .points = 5 },
    .{ .title = "Focus is lost after a dialog", .kind = .bug, .who = "Grace Hopper", .points = 3 },
    .{ .title = "Tidy the settings page", .kind = .chore, .who = "Ada Lovelace", .points = 2 },
    .{ .title = "Shortcuts for every menu", .kind = .idea, .who = "Alan Turing", .points = 3 },
};

pub const App = struct {
    pub const Action = union(enum) { filter: usize, moved: widgets.DropMove, open: u8, close, finish: u8, undo };
    const View = zer0.View(Action);
    const names = [_][]const u8{ "Next", "Now", "Done" };
    const Lists = [3]std.ArrayList(u8);

    allocator: std.mem.Allocator,
    ui: ?zer0.Ui(Action) = null,
    lists: Lists = .{ .empty, .empty, .empty },
    /// The move to take back.
    last: ?widgets.DropMove = null,
    changes: zer0.Cell(u32),
    filter: zer0.Cell(usize),
    open: zer0.Cell(?u8),

    pub fn initWith(allocator: std.mem.Allocator, graph: *zer0.Graph, _: void) !App {
        var app: App = .{ .allocator = allocator, .changes = try .create(graph, 0), .filter = try .create(graph, 0), .open = try .create(graph, null) };
        try app.lists[0].appendSlice(allocator, &.{ 0, 1, 2 });
        try app.lists[1].appendSlice(allocator, &.{ 3, 4 });
        try app.lists[2].appendSlice(allocator, &.{ 5, 6 });
        return app;
    }

    pub fn deinit(self: *App) void {
        for (&self.lists) |*list| list.deinit(self.allocator);
    }

    pub fn onStart(self: *App, handle: zer0.Ui(Action)) !void {
        self.ui = handle;
    }

    pub fn view(self: *App, v: *View) !void {
        _ = try v.read(self.changes);
        const filter = try v.read(self.filter);
        var page = try v.column(.page, .{ .width = .fill, .height = .fill, .background = .theme(.background) });

        var bar = try page.row(.bar, .{ .padding = .symmetric(18, 12), .gap = 14, .align_items = .center, .flex_wrap = .wrap });
        try bar.progressRing(.ring, .{ .value = self.done(), .size = 30, .accessible_name = "Points done" });
        try bar.heading(.title, "Spring release", .{ .font_size = 18, .weight = 650, .flex_grow = 1 });
        try bar.segmented(.filter, .{ .options = &.{ "All", "Bugs", "Ideas", "Chores" }, .selected = filter, .accessible_name = "Show", .change = .to(.filter) });

        var lanes = try page.row(.lanes, .{ .flex_grow = 1, .flex_basis = .{ .px = 0 }, .gap = 12, .padding = .{ .left = 18, .right = 18, .bottom = 18 } });
        for (names, 0..) |name, id| try self.lane(&lanes, name, id, filter);
        if (try v.read(self.open)) |card| try self.details(&page, card);
    }

    fn lane(self: *App, lanes: *View, name: []const u8, id: usize, filter: usize) !void {
        var buf: [8]u8 = undefined;
        var column = try lanes.column(id, .{ .flex_grow = 1, .flex_basis = .{ .px = 0 }, .min_width = .{ .px = 0 }, .gap = 10 });
        var head = try column.row(.head, .{ .gap = 8, .align_items = .center });
        try head.label(.name, name, .{ .weight = 600 });
        try head.badge(.count, try std.fmt.bufPrint(&buf, "{d}", .{self.lists[id].items.len}), .{});
        var zone = try column.dropZone(.zone, .{ .id = @intCast(id), .group = 1, .accessible_name = name, .move = .to(.moved), .container = .{ .flex_grow = 1, .gap = 8, .padding = .all(8), .corner_radius = 14, .background = .theme(.surface) } });
        for (self.lists[id].items) |i| {
            const hidden = filter > 0 and @backingInt(cards[i].kind) != filter - 1;
            try tile(&zone, i, hidden);
        }
    }

    fn tile(zone: *View, i: u8, faded: bool) !void {
        const card = cards[i];
        var box = try zone.interactive(@as(u64, i), .{
            .padding = .all(12),
            .gap = 10,
            .corner_radius = 10,
            .background = .theme(.background),
            .border_width = 1,
            .border_color = .theme(.border),
            .states = .{ .hover = .{ .border = .theme(.accent) } },
            .transition_ms = 120,
            .opacity = .val(if (faded) 0.25 else 1),
            .animate = .{ .curve = .quick },
            .animate_layout = .snappy,
        }, .{ .accessible_name = card.title, .activate = .{ .open = i } });
        try box.label(.title, card.title, .{ .wrap = .word, .width = .fill, .pointer_transparent = true });
        var foot = try box.row(.foot, .{ .gap = 8, .align_items = .center, .justify_content = .space_between, .pointer_transparent = true });
        try foot.badge(.kind, @tagName(card.kind), .{ .variant = switch (card.kind) {
            .bug => .destructive,
            .idea => .accent,
            .chore => .neutral,
        } });
        try foot.avatar(.who, .{ .name = card.who, .size = 24 });
    }

    fn details(_: *App, page: *View, i: u8) !void {
        const card = cards[i];
        var buf: [32]u8 = undefined;
        var sheet = try page.sheet(.sheet, .{ .accessible_name = card.title, .size = 300, .dismiss = .close });
        try sheet.heading(.title, card.title, .{ .font_size = 20, .weight = 650, .wrap = .word, .width = .fill });
        var who = try sheet.row(.who, .{ .gap = 10, .align_items = .center });
        try who.avatar(.picture, .{ .name = card.who });
        try who.label(.name, card.who, .{});
        try sheet.label(.points, try std.fmt.bufPrint(&buf, "{d} points", .{card.points}), .{ .color = .theme(.muted) });
        _ = try sheet.panel(.gap, .{ .flex_grow = 1 });
        try sheet.button(.finish, .{ .label = "Mark as done", .width = .fill, .activate = .{ .finish = i } });
    }

    /// The share of all points that is done, 0 to 1.
    fn done(self: *const App) f32 {
        var all: f32 = 0;
        var finished: f32 = 0;
        for (self.lists, 0..) |list, id| for (list.items) |i| {
            all += @floatFromInt(cards[i].points);
            if (id == 2) finished += @floatFromInt(cards[i].points);
        };
        return finished / all;
    }

    fn move(self: *App, m: widgets.DropMove) !void {
        try m.apply(u8, self.allocator, &.{ &self.lists[0], &self.lists[1], &self.lists[2] });
        self.last = m;
        try self.changes.set(try self.changes.get() + 1);
    }

    pub fn onAction(self: *App, action: Action) !void {
        switch (action) {
            .filter => |i| try self.filter.set(i),
            .open => |i| try self.open.set(i),
            .close => try self.open.set(null),
            .moved => |m| try self.move(m),
            .finish => |card| {
                try self.open.set(null);
                for (self.lists[0..2], 0..) |list, id| {
                    const at = std.mem.findScalar(u8, list.items, card) orelse continue;
                    try self.move(.{ .from_list = @intCast(id), .from = @intCast(at), .to_list = 2, .to = 0 });
                    if (self.ui) |ui| ui.toast(.{ .title = "Done", .body = cards[card].title, .kind = .success, .button = .{ .label = "Undo", .action = .undo } });
                    break;
                }
            },
            .undo => if (self.last) |m| {
                try self.move(.{ .from_list = m.to_list, .from = m.to, .to_list = m.from_list, .to = m.from });
                self.last = null;
            },
        }
    }
};

pub const main = zer0.entry(App, .{ .title = "Board", .width = 960, .height = 600 });
