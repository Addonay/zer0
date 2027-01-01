//! A list whose rows are all the same height (`zig build run-uniform-list`).
//! Only the rows in sight are built, so a hundred thousand cost no more than
//! fifty.
const UniformList = struct {
    const UI = z.UI(UniformList);

    picked: ?usize = null,

    pub fn view(self: *const UniformList, ui: *UI) UI.Node {
        return ui.col(.{ .style = s.fill(), .children = &.{
            ui.text(.{
                .value = if (self.picked) |i|
                    ui.fmt("Item {d}", .{i + 1})
                else
                    "Pick an item",
                .style = s.m(3.5).font(.semibold),
            }),
            ui.list(.{
                .label = "Items",
                .count = 100_000,
                .row_height = 30,
                .row = row,
                .style = s.grow(),
            }),
        } });
    }

    fn row(self: *const UniformList, ui: *UI, index: usize) UI.Node {
        return ui.button(.{
            .label = ui.fmt("Item {d}", .{index + 1}),
            .variant = .bare,
            .selected = self.picked == index,
            .onClick = ui.bind(pick, index),
            .style = s.fill().px(3.5).textLeft().hover(s.bg(.surface)).selected(s.bg(.border)),
        });
    }

    fn pick(self: *UniformList, index: usize) void {
        self.picked = index;
    }
};
const std = @import("std");
const z = @import("zer0");
const s = z.style;

pub fn main(init: std.process.Init) !void {
    var app = z.Application.init(init.gpa, .{ .app_id = "zer0-uniform-list" });
    defer app.deinit();

    var uniformList: UniformList = .{};
    _ = try app.open(&uniformList, .{ .title = "Uniform list", .width = 360, .height = 480 });
    try app.run();
}
