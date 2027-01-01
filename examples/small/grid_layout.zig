//! A page with a header, two sidebars and a footer, laid out as a grid
//! (`zig build run-grid-layout`). Make the window narrow and the parts stack.
const GridLayout = struct {
    const UI = z.UI(GridLayout);

    pub fn view(_: *const GridLayout, ui: *UI) UI.Node {
        // Asks for the width this part gets, not the window's.
        return ui.adaptive(.{
            .breakpoints = &.{480},
            .content = page,
            .style = s.fill().p(3),
        });
    }

    fn page(_: *const GridLayout, ui: *UI, layout: usize) UI.Node {
        const wide = layout == 1;
        const all: u16 = if (wide) 3 else 1;
        return ui.grid(.{
            .columns = if (wide)
                .{ .tracks = &.{ .px(130), .fr(1), .px(130) } }
            else
                .{ .count = 1 },
            .rows = if (wide)
                .{ .tracks = &.{ .px(64), .fr(1), .px(48) } }
            else
                .{ .tracks = &.{ .px(64), .px(64), .fr(1), .px(64), .px(48) } },
            .style = s.fill().gap(2.5),
            .children = &.{
                part(ui, "Header", 0x3e63dd, all),
                part(ui, "Contents", 0x8e4ec6, 1),
                part(ui, "Main", 0x46a758, 1),
                part(ui, "Notes", 0xf5a524, 1),
                part(ui, "Footer", 0xe5484d, all),
            },
        });
    }

    fn part(ui: *UI, name: []const u8, color: u24, across: u16) UI.Node {
        return ui.col(.{
            .style = s.colSpan(across).center().rounded(.md).bg(.hex(color)),
            .children = &.{
                ui.text(.{ .value = name, .style = s.fg(.white).font(.semibold) }),
            },
        });
    }
};
const std = @import("std");
const z = @import("zer0");
const s = z.style;

pub fn main(init: std.process.Init) !void {
    var app = z.Application.init(init.gpa, .{ .app_id = "zer0-grid-layout" });
    defer app.deinit();

    var gridLayout: GridLayout = .{};
    _ = try app.open(&gridLayout, .{ .title = "Grid layout", .width = 640, .height = 460 });
    try app.run();
}
