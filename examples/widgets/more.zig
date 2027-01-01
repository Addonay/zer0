//! More widgets: banners, steps, tabs, cards to drag, and a sheet.
const std = @import("std");
const z = @import("zer0");
const s = z.style;
const parts = @import("parts.zig");

const lanes = [_][]const u8{ "To do", "Done" };
const tasks = [_][]const u8{ "Write it down", "Draw it", "Build it", "Ship it" };
const people = [_][]const u8{
    "Ada Lovelace", "Grace Hopper", "Alan Turing", "Edsger Dijkstra",
};

pub const More = struct {
    const UI = z.UI(More);

    gpa: std.mem.Allocator = undefined,
    lists: [2]std.ArrayList(u8) = .{ .empty, .empty },
    chosen: z.Selection = .{},
    is_offline: bool = true,
    is_bold: bool = false,
    alignment: usize = 0,
    price: z.Range = .{ .low = 20, .high = 80 },
    step: usize = 1,
    page: usize = 3,
    tab: usize = 0,
    shows_details: bool = false,

    pub fn fill(self: *More, gpa: std.mem.Allocator) !void {
        self.gpa = gpa;
        for (0..tasks.len) |task| try self.lists[0].append(gpa, @intCast(task));
    }

    pub fn deinit(self: *More) void {
        for (&self.lists) |*list| list.deinit(self.gpa);
        self.chosen.deinit(self.gpa);
    }

    pub fn view(self: *const More, ui: *UI) UI.Node {
        return ui.col(.{ .style = parts.card, .children = &.{
            parts.title(ui, "More"),
            if (!self.is_offline) .empty else ui.banner(.{
                .tone = .warning,
                .title = "You are offline",
                .text = "Changes are kept here until you reconnect.",
                .action = "Reconnect",
                .onAction = connect,
                .onDismiss = connect,
                .style = s.wFull(),
            }),
            ui.breadcrumb(.{
                .items = &.{ "Home", "Projects", "zer0" },
                .onChange = setPage,
            }),
            ui.toggleButton(.{
                .label = "Bold",
                .on = self.is_bold,
                .onClick = toggleBold,
            }),
            parts.caption(ui, "One stop for Tab: the arrow keys choose"),
            ui.radioGroup(.{
                .label = "Alignment",
                .options = &.{ "Left", "Centre", "Right" },
                .selected = self.alignment,
                .direction = .horizontal,
                .onChange = setAlignment,
            }),
            ui.rangeSlider(.{
                .label = "Price",
                .low = self.price.low,
                .high = self.price.high,
                .min = 0,
                .max = 100,
                .step = 1,
                .min_gap = 5,
                .onChange = setPrice,
                .style = s.wFull(),
            }),
            self.faces(ui),
            ui.steps(.{
                .steps = &.{ "Cart", "Pay", "Done" },
                .current = self.step,
                .onChange = setStep,
            }),
            ui.pagination(.{ .page = self.page, .count = 9, .around = 0, .onChange = setPage }),
            ui.tabs(.{
                .label = "Lists",
                .tabs = &.{ "Lanes", "Pick several", "Empty" },
                .selected = self.tab,
                .onChange = setTab,
                .style = s.wFull(),
                .content = switch (self.tab) {
                    0 => self.board(ui),
                    1 => self.picks(ui),
                    else => ui.emptyState(.{
                        .title = "Nothing here yet",
                        .text = "Files you add show up here.",
                        .icon = .search,
                    }),
                },
            }),
            ui.card(.{
                .title = "A card",
                .subtitle = "Click to see its details",
                .onClick = toggleDetails,
                .children = &.{},
                .style = s.wFull().bg(.background),
            }),
            if (self.shows_details) details(ui) else .empty,
        } });
    }

    fn faces(self: *const More, ui: *UI) UI.Node {
        var row = ui.beginRow(.{ .style = s.gap(2).items(.center) });
        for (people) |name| row.append(ui.avatar(.{ .name = name }));
        row.append(ui.progressRing(.{
            .label = "Steps done",
            .value = @as(f32, @floatFromInt(self.step + 1)) / 3,
        }));
        return row.end();
    }

    fn board(self: *const More, ui: *UI) UI.Node {
        return ui.row(.{ .style = s.wFull().py(2.5).gap(3), .children = &.{
            self.lane(ui, 0),
            self.lane(ui, 1),
        } });
    }

    fn lane(self: *const More, ui: *UI, id: u32) UI.Node {
        var cards = ui.nodes();
        for (self.lists[id].items) |task| {
            cards.append(ui.listItem(.{ .key = .item(task), .label = tasks[task] }));
        }
        return ui.dropList(.{
            .label = lanes[id],
            .id = id,
            .group = 1,
            .onMove = UI.attempt(move),
            .children = cards.all(),
            .style = s.grow().minH(36).p(1.5).gap(1).rounded(.lg).bg(.background),
        });
    }

    fn picks(self: *const More, ui: *UI) UI.Node {
        var items = ui.nodes();
        for (people, 0..) |name, i| items.append(ui.listItem(.{
            .label = name,
            .index = i,
            .selected = self.chosen.contains(i),
            .onSelect = UI.attempt(choose),
        }));
        return ui.listBox(.{
            .label = "People",
            .multi_select = true,
            .children = items.all(),
            .style = s.wFull().py(2.5).gap(0.5),
        });
    }

    fn details(ui: *UI) UI.Node {
        return ui.sheet(.{
            .label = "Details",
            .onDismiss = toggleDetails,
            .children = &.{
                ui.text(.{
                    .value = "Details",
                    .heading = 2,
                    .style = s.text(.lg).font(.semibold),
                }),
                ui.text(.{
                    .value = "A sheet slides in from a side. Escape, or a press " ++
                        "beside it, closes this one.",
                    .style = s.wrap().fg(.muted),
                }),
                ui.button(.{ .label = "Done", .onClick = toggleDetails }),
            },
        });
    }

    fn connect(self: *More) void {
        self.is_offline = false;
    }

    fn toggleBold(self: *More) void {
        self.is_bold = !self.is_bold;
    }

    fn setAlignment(self: *More, index: usize) void {
        self.alignment = index;
    }

    fn setPrice(self: *More, price: z.Range) void {
        self.price = price;
    }

    fn setStep(self: *More, step: usize) void {
        self.step = step;
    }

    fn setPage(self: *More, page: usize) void {
        self.page = page;
    }

    fn setTab(self: *More, tab: usize) void {
        self.tab = tab;
    }

    fn toggleDetails(self: *More) void {
        self.shows_details = !self.shows_details;
    }

    fn move(self: *More, m: z.DropMove) !void {
        try m.apply(u8, self.gpa, &.{ &self.lists[0], &self.lists[1] });
    }

    fn choose(self: *More, event: z.SelectEvent) !void {
        try self.chosen.apply(self.gpa, event, people.len);
    }
};
