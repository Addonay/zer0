//! Drag a card to another place or list, or move it with Alt and the arrow
//! keys.
const std = @import("std");
const z = @import("zer0");
const s = z.style;

pub const App = struct {
    const UI = z.UI(App);
    const names = [_][]const u8{ "To do", "Done" };
    const cards = [_][]const u8{ "Write it down", "Draw it", "Build it", "Ship it" };

    gpa: std.mem.Allocator = undefined,
    lists: [2]std.ArrayList(u8) = .{ .empty, .empty },

    pub fn onOpen(self: *App, window: *z.Window) void {
        self.gpa = window.app.gpa;
        self.lists[0].appendSlice(self.gpa, &.{ 0, 1, 2, 3 }) catch {};
    }

    pub fn onClose(self: *App) void {
        for (&self.lists) |*list| list.deinit(self.gpa);
    }

    pub fn view(self: *const App, ui: *UI) UI.Node {
        return ui.row(.{
            .style = s.fill().p(5).gap(4).justify(.center),
            .children = &.{ self.column(ui, 0), self.column(ui, 1) },
        });
    }

    fn column(self: *const App, ui: *UI, id: u32) UI.Node {
        const list = self.lists[id].items;
        var items = ui.nodes();
        for (list) |card| {
            items.append(ui.listItem(.{ .key = .item(card), .label = cards[card] }));
        }
        return ui.col(.{ .style = s.wPx(190).gap(2), .children = &.{
            ui.text(.{ .value = names[id], .style = s.font(.semibold) }),
            ui.dropList(.{
                .label = names[id],
                .id = id,
                .group = 1,
                .onMove = UI.attempt(move),
                .style = s.gap(1).p(1.5).minH(45).rounded(.xl).bg(.surface),
                .children = items.all(),
            }),
        } });
    }

    fn move(self: *App, m: z.DropMove) !void {
        try m.apply(u8, self.gpa, &.{ &self.lists[0], &self.lists[1] });
    }
};

pub fn main(init: std.process.Init) !void {
    var app = z.Application.init(init.gpa, .{});
    defer app.deinit();

    var demo: App = .{};
    _ = try app.open(&demo, .{ .title = "Drag and drop", .width = 480, .height = 300 });
    try app.run();
}
