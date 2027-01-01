//! Ways to lay things out, and a box that follows the pointer.
const z = @import("zer0");
const s = z.style;
const parts = @import("parts.zig");

pub const Places = struct {
    const UI = z.UI(Places);

    pressed: z.Point = .zero,

    pub fn view(self: *const Places, ui: *UI) UI.Node {
        return ui.col(.{ .style = parts.card, .children = &.{
            parts.title(ui, "Layout"),
            parts.caption(ui, "A grid with as many 90 px columns as fit"),
            tiles(ui),
            parts.caption(ui, "Headings that stay in sight"),
            sections(ui),
            parts.caption(ui, "10,000 rows and 200 columns"),
            ui.cells(.{
                .label = "Sheet",
                .rows = 10_000,
                .columns = 200,
                .row_height = 24,
                .column_width = 72,
                .sticky_rows = 1,
                .sticky_columns = 1,
                .cell = cell,
                .style = s.wFull().hPx(150).rounded(.md),
            }),
            parts.caption(ui, "Laid out by the width it gets"),
            ui.adaptive(.{
                .breakpoints = &.{280},
                .content = person,
                .style = s.wFull(),
            }),
            parts.caption(ui, "A box with a pointer handler of its own"),
            ui.box(.{
                .style = s.wFull().hPx(60).p(2).rounded(.md).bg(.background),
                .pointer = .{ .onDown = press },
                .children = &.{ui.text(.{
                    .value = ui.fmt("Pressed at {d:.0}, {d:.0}", .{
                        self.pressed.x, self.pressed.y,
                    }),
                    .style = s.fg(.muted),
                })},
            }),
        } });
    }

    fn tiles(ui: *UI) UI.Node {
        var all = ui.nodes();
        for (0..7) |i| all.append(ui.text(.{
            .value = if (i == 0) "Two wide" else "Tile",
            .style = s.p(2).rounded(.md).bg(.background).text(.xs)
                .colSpan(if (i == 0) 2 else 1),
        }));
        return ui.grid(.{
            .columns = .autoFill(&.{.minmax(.{ .px = 90 }, .{ .fr = 1 })}),
            .style = s.wFull().gap(1.5),
            .children = all.all(),
        });
    }

    fn sections(ui: *UI) UI.Node {
        const names = [_][]const u8{ "Fruit", "Vegetables", "Grains" };
        var list = ui.beginScroll(.{
            .scrolling = .{ .bars = .auto_hide, .smooth_wheel = true },
            .style = s.wFull().hPx(140),
        });
        for (names) |name| {
            var section = ui.beginCol(.{ .style = s.wFull().rigid() });
            section.append(ui.text(.{
                .value = name,
                .style = s.sticky().px(2).py(1).bg(.background).text(.xs)
                    .font(.semibold),
            }));
            for (1..7) |i| section.append(ui.text(.{
                .value = ui.fmt("{s} {d}", .{ name, i }),
                .style = s.px(2).py(0.75),
            }));
            list.append(section.end());
        }
        return list.end();
    }

    fn cell(_: *const Places, ui: *UI, row: usize, column: usize) UI.Node {
        const is_title = row == 0 or column == 0;
        const words = if (row == 0 and column == 0)
            ""
        else if (row == 0)
            ui.fmt("Col {d}", .{column})
        else if (column == 0)
            ui.fmt("{d}", .{row})
        else
            ui.fmt("{d}", .{row * column % 997});
        return ui.text(.{
            .value = words,
            .style = s.fill().px(1.5).py(1).text(.xs)
                .bg(if (is_title) .background else .surface)
                .fg(if (is_title) .text else .muted),
        });
    }

    fn person(_: *const Places, ui: *UI, fits: usize) UI.Node {
        const inside = [_]UI.Node{
            ui.avatar(.{ .name = "Grace Hopper", .size = 48 }),
            ui.text(.{
                .value = if (fits == 0) "Narrow: one below the other" else "Wide: side by side",
                .style = s.fg(.muted),
            }),
        };
        if (fits == 0) return ui.col(.{ .style = s.gap(1.5), .children = &inside });
        return ui.row(.{ .style = s.gap(3).items(.center), .children = &inside });
    }

    fn press(self: *Places, pointer: z.PointerInfo) void {
        self.pressed = .init(pointer.x, pointer.y);
    }
};
