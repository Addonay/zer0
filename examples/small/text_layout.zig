//! Lines of text (`zig build run-text-layout`): alignment, underline and
//! strike, text cut off at the edge, and runs of several styles in one
//! paragraph.
const TextLayout = struct {
    const UI = z.UI(TextLayout);
    /// Does not fit on one line: cut by a box that clips, or ended with dots.
    const long = "A long line that is not allowed to wrap and does not fit in its box";

    opened: bool = false,

    pub fn view(self: *const TextLayout, ui: *UI) UI.Node {
        const line = s.wFull().textPx(16);
        return ui.col(.{ .style = s.fill().p(6).gap(3.5), .children = &.{
            ui.text(.{ .value = "Text aligned left", .style = line.textLeft() }),
            ui.text(.{ .value = "Text aligned center", .style = line.textCenter() }),
            ui.text(.{ .value = "Text aligned right", .style = line.textRight() }),
            ui.divider(.horizontal),
            ui.richText(.{ .spans = &.{
                .{ .text = "Underlined", .underline = true },
                .{ .text = "    " },
                .{ .text = "Struck through", .strike = true },
                .{ .text = "    " },
                .{ .text = "Both", .underline = true, .strike = true },
            } }),
            ui.divider(.horizontal),
            ui.box(.{
                .style = s.wPx(260).clip(),
                .children = &.{ui.text(.{ .value = long, .style = s.rigid() })},
            }),
            ui.text(.{ .value = long, .style = s.wPx(260).truncate() }),
            ui.divider(.horizontal),
            ui.richText(.{
                .spans = &.{
                    .{ .text = "One paragraph can be " },
                    .{ .text = "bold", .weight = .bold },
                    .{ .text = ", " },
                    .{ .text = "italic", .italic = true },
                    .{ .text = ", " },
                    .{ .text = "coloured", .color = .danger },
                    .{ .text = ", " },
                    .{ .text = "bigger", .size = 22 },
                    .{ .text = ", or hold a " },
                    .{ .text = "link", .link = "zer0" },
                    .{ .text = ", and still wraps as one." },
                },
                .onLink = open,
                .style = s.textPx(15),
            }),
            ui.text(.{
                .value = if (self.opened)
                    "The link was pressed."
                else
                    "The link calls a function.",
                .style = s.text(.sm).fg(.muted),
            }),
        } });
    }

    fn open(self: *TextLayout, _: []const u8) void {
        self.opened = true;
    }
};
const std = @import("std");
const z = @import("zer0");
const s = z.style;

pub fn main(init: std.process.Init) !void {
    var app = z.Application.init(init.gpa, .{ .app_id = "zer0-text-layout" });
    defer app.deinit();

    var textLayout: TextLayout = .{};
    _ = try app.open(&textLayout, .{ .title = "Text layout", .width = 560, .height = 420 });
    try app.run();
}
