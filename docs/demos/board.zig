//! A small planning app: cards to drag between lists, a filter, a sheet with
//! the details, and toasts that can take things back.
const std = @import("std");
const z = @import("zer0");
const s = z.style;

const Kind = enum { bug, idea, chore };
const Card = struct { title: []const u8, kind: Kind, who: []const u8, points: u8 };

const cards = [_]Card{
    .{
        .title = "Tabs jump when the window is narrow",
        .kind = .bug,
        .who = "Ada Lovelace",
        .points = 2,
    },
    .{
        .title = "Try the new spring on sheets",
        .kind = .idea,
        .who = "Radia Perlman",
        .points = 3,
    },
    .{ .title = "Update the fonts", .kind = .chore, .who = "Alan Turing", .points = 1 },
    .{
        .title = "Undo for the colour picker",
        .kind = .idea,
        .who = "Grace Hopper",
        .points = 5,
    },
    .{
        .title = "Focus is lost after a dialog",
        .kind = .bug,
        .who = "Grace Hopper",
        .points = 3,
    },
    .{
        .title = "Tidy the settings page",
        .kind = .chore,
        .who = "Ada Lovelace",
        .points = 2,
    },
    .{
        .title = "Shortcuts for every menu",
        .kind = .idea,
        .who = "Alan Turing",
        .points = 3,
    },
};

pub const App = struct {
    const UI = z.UI(App);
    const names = [_][]const u8{ "Next", "Now", "Done" };
    const done = 2;

    window: ?*z.Window = null,
    gpa: std.mem.Allocator = undefined,
    lists: [3]std.ArrayList(u8) = .{ .empty, .empty, .empty },
    /// 0 shows all, and the others one `Kind`.
    filter: usize = 0,
    /// The card whose details are shown.
    open: ?u8 = null,
    /// The move to take back.
    last: ?z.DropMove = null,

    pub fn onOpen(self: *App, window: *z.Window) void {
        self.window = window;
        self.gpa = window.app.gpa;
        self.fill() catch |err| std.log.err("{t}", .{err});
    }

    pub fn onClose(self: *App) void {
        for (&self.lists) |*list| list.deinit(self.gpa);
    }

    fn fill(self: *App) !void {
        try self.lists[0].appendSlice(self.gpa, &.{ 0, 1, 2 });
        try self.lists[1].appendSlice(self.gpa, &.{ 3, 4 });
        try self.lists[2].appendSlice(self.gpa, &.{ 5, 6 });
    }

    pub fn view(self: *const App, ui: *UI) UI.Node {
        var lanes = ui.beginRow(.{ .style = s.grow().gap(3).px(4.5).pb(4.5) });
        for (names, 0..) |_, id| lanes.append(self.lane(ui, id));
        return ui.col(.{
            .style = s.fill(),
            .children = &.{
                self.header(ui),
                lanes.end(),
                if (self.open) |card| details(ui, card) else .empty,
            },
        });
    }

    fn header(self: *const App, ui: *UI) UI.Node {
        return ui.row(.{
            .style = s.px(4.5).py(3).gap(3.5).items(.center).wrap(),
            .children = &.{
                ui.progressRing(.{
                    .label = "Points done",
                    .value = self.shareDone(),
                    .size = 30,
                }),
                ui.text(.{
                    .value = "Spring release",
                    .heading = 1,
                    .style = s.text(.lg).font(.semibold),
                }),
                ui.spacer(),
                ui.segmented(.{
                    .label = "Show",
                    .options = &.{ "All", "Bugs", "Ideas", "Chores" },
                    .selected = self.filter,
                    .onChange = setFilter,
                }),
            },
        });
    }

    fn lane(self: *const App, ui: *UI, id: usize) UI.Node {
        const list = self.lists[id].items;
        var items = ui.nodes();
        for (list) |card| items.append(self.tile(ui, card));
        return ui.col(.{
            .style = s.grow().minW(0).gap(2.5),
            .children = &.{
                ui.row(.{ .style = s.gap(2).items(.center), .children = &.{
                    ui.text(.{ .value = names[id], .style = s.font(.semibold) }),
                    ui.badge(.{ .label = ui.fmt("{d}", .{list.len}) }),
                } }),
                ui.dropList(.{
                    .label = names[id],
                    .id = @intCast(id),
                    .group = 1,
                    .onMove = move,
                    .style = s.grow().gap(2).p(2).rounded(.xl).bg(.surface),
                    .children = items.all(),
                }),
            },
        });
    }

    fn tile(self: *const App, ui: *UI, index: u8) UI.Node {
        const card = cards[index];
        const hidden = self.filter > 0 and @backingInt(card.kind) != self.filter - 1;
        return ui.button(.{
            .key = .item(index),
            .label = card.title,
            .variant = .bare,
            .onClick = ui.bind(show, index),
            .motion = .{ .animate = .{ .curve = .quick }, .layout = .snappy },
            .style = s.p(3).rounded(.lg).bg(.background).border(.border)
                .opacity(if (hidden) 0.25 else 1)
                .hover(s.border(.primary)),
            .content = ui.col(.{ .style = s.wFull().gap(2.5), .children = &.{
                ui.text(.{ .value = card.title, .style = s.wrap().textLeft() }),
                ui.row(.{ .style = s.items(.center), .children = &.{
                    ui.badge(.{ .label = @tagName(card.kind), .tone = toneOf(card.kind) }),
                    ui.spacer(),
                    ui.avatar(.{ .name = card.who, .size = 24 }),
                } }),
            } }),
        });
    }

    fn toneOf(kind: Kind) z.BadgeTone {
        return switch (kind) {
            .bug => .danger,
            .idea => .primary,
            .chore => .neutral,
        };
    }

    fn details(ui: *UI, index: u8) UI.Node {
        const card = cards[index];
        return ui.sheet(.{
            .label = card.title,
            .size = 300,
            .onDismiss = close,
            .children = &.{
                ui.text(.{
                    .value = card.title,
                    .heading = 2,
                    .style = s.text(.xl).font(.semibold).wrap(),
                }),
                ui.row(.{ .style = s.gap(2.5).items(.center), .children = &.{
                    ui.avatar(.{ .name = card.who }),
                    ui.text(.{ .value = card.who }),
                } }),
                ui.text(.{
                    .value = ui.fmt("{d} points", .{card.points}),
                    .style = s.fg(.muted),
                }),
                ui.spacer(),
                ui.button(.{
                    .label = "Mark as done",
                    .onClick = ui.bind(finish, index),
                    .style = s.wFull(),
                }),
            },
        });
    }

    /// The share of all points that is done, 0 to 1.
    fn shareDone(self: *const App) f32 {
        var all: f32 = 0;
        var finished: f32 = 0;
        for (self.lists, 0..) |list, id| for (list.items) |card| {
            const points: f32 = @floatFromInt(cards[card].points);
            all += points;
            if (id == done) finished += points;
        };
        return if (all > 0) finished / all else 0;
    }

    fn setFilter(self: *App, index: usize) void {
        self.filter = index;
    }

    fn show(self: *App, card: u8) void {
        self.open = card;
    }

    fn close(self: *App) void {
        self.open = null;
    }

    fn move(self: *App, m: z.DropMove) void {
        const lists = .{ &self.lists[0], &self.lists[1], &self.lists[2] };
        m.apply(u8, self.gpa, &lists) catch return;
        self.last = m;
    }

    fn finish(self: *App, card: u8) void {
        self.open = null;
        for (self.lists[0..done], 0..) |list, id| {
            const at = std.mem.findScalar(u8, list.items, card) orelse continue;
            self.move(.{
                .from_list = @intCast(id),
                .from = @intCast(at),
                .to_list = done,
                .to = 0,
            });
            break;
        } else return;
        self.window.?.toastWith(self, .{
            .title = "Done",
            .text = cards[card].title,
            .tone = .success,
            .action = "Undo",
            .onAction = undo,
        });
    }

    fn undo(self: *App) void {
        const m = self.last orelse return;
        self.move(.{
            .from_list = m.to_list,
            .from = m.to,
            .to_list = m.from_list,
            .to = m.from,
        });
        self.last = null;
    }
};

pub fn main(init: std.process.Init) !void {
    var app = z.Application.init(init.gpa, .{});
    defer app.deinit();

    var demo: App = .{};
    _ = try app.open(&demo, .{ .title = "Board", .width = 960, .height = 600 });
    try app.run();
}
