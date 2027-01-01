//! Drag a colour onto the box and the box takes it (`zig build run-drag-drop`).
//! From the keyboard: focus a colour and press Alt, Shift and the right arrow.
const DragDrop = struct {
    const UI = z.UI(DragDrop);
    const Paint = struct { name: []const u8, color: u24 };
    const paints = [_]Paint{
        .{ .name = "Tomato", .color = 0xe5484d },
        .{ .name = "Grass", .color = 0x46a758 },
        .{ .name = "Indigo", .color = 0x3e63dd },
    };
    /// The two lists, by their `id`.
    const palette = 0;
    const target = 1;

    chosen: ?usize = null,

    pub fn view(self: *const DragDrop, ui: *UI) UI.Node {
        var colors = ui.nodes();
        for (paints, 0..) |paint, i| colors.append(ui.button(.{
            .key = .item(i),
            .label = paint.name,
            .variant = .bare,
            .style = s.h(14).rounded(.lg).bg(.hex(paint.color)).fg(.white)
                .font(.semibold).cursor(.grab),
        }));
        const fill: z.ThemeColor = if (self.chosen) |i| .hex(paints[i].color) else .surface;
        return ui.row(.{ .style = s.fill().p(7).gap(7), .children = &.{
            ui.dropList(.{
                .label = "Colours",
                .id = palette,
                .group = 1,
                .onMove = drop,
                .style = s.w(35).gap(3),
                .children = colors.all(),
            }),
            ui.dropList(.{
                .label = "Box",
                .id = target,
                .group = 1,
                .onMove = drop,
                .style = s.grow().center().rounded(.xl).border(.border).borderPx(2)
                    .bg(fill).transition(.smooth),
                .children = &.{ui.text(.{
                    .value = if (self.chosen) |i| paints[i].name else "Drop a colour here",
                    .style = s.text(.lg),
                })},
            }),
        } });
    }

    fn drop(self: *DragDrop, move: z.DropMove) void {
        // Taking the colour is all; the item itself stays in the palette.
        if (move.from_list == palette and move.to_list == target) self.chosen = move.from;
    }
};
const std = @import("std");
const z = @import("zer0");
const s = z.style;

pub fn main(init: std.process.Init) !void {
    var app = z.Application.init(init.gpa, .{ .app_id = "zer0-drag-drop" });
    defer app.deinit();

    var dragDrop: DragDrop = .{};
    _ = try app.open(&dragDrop, .{ .title = "Drag and drop", .width = 560, .height = 300 });
    try app.run();
}
