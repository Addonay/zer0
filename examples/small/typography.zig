//! A type specimen (`zig build run-typography`): the sizes of one family,
//! every printable ASCII character, figures of one width, and scripts the
//! font does not have itself. The button switches between the system's font
//! and Lilex, which the app ships.
const pangram = "Sphinx of black quartz, judge my vow";
/// Loaded the first time it is used.
const lilex: z.Font = .{ .source = .embed(@embedFile("assets/Lilex-Regular.ttf")) };

const Typography = struct {
    const UI = z.UI(Typography);
    const fonts = [_]z.Font{ .sans, lilex };

    font: usize = 1,

    pub fn view(self: *const Typography, ui: *UI) UI.Node {
        const face = s.face(fonts[self.font]);
        var page = ui.beginScroll(.{ .style = s.fill().p(7).gap(4.5) });
        page.append(ui.segmented(.{
            .label = "Font",
            .options = &.{ "System", "Lilex" },
            .selected = self.font,
            .onChange = setFont,
        }));
        for ([_]f32{ 30, 24, 18, 14, 11 }) |size| page.append(ui.row(.{
            .style = s.gap(4).items(.baseline).rigid(),
            .children = &.{
                ui.text(.{
                    .value = ui.fmt("{d:.0}", .{size}),
                    .style = s.w(7).text(.xs).fg(.muted),
                }),
                ui.text(.{ .value = pangram, .style = face.textPx(size) }),
            },
        }));
        page.append(ui.divider(.horizontal));
        page.append(characters(ui, face));
        page.append(ui.divider(.horizontal));
        page.append(ui.row(.{ .style = s.gap(7), .children = &.{
            ui.text(.{ .value = "1111 0000 != >=", .style = face }),
            ui.text(.{ .value = "1111 0000 != >=", .style = face.tabular() }),
        } }));
        for ([_][]const u8{
            "你好，世界",
            "こんにちは、カタカナ",
            "안녕하세요",
            "Привет, мир",
        }) |text| page.append(ui.text(.{ .value = text, .style = face.textPx(18) }));
        return page.end();
    }

    fn characters(ui: *UI, face: z.Style) UI.Node {
        var cells = ui.nodes();
        for (0x21..0x7f) |c| cells.append(ui.col(.{
            .style = s.hPx(34).center().rounded(.sm).bg(.surface),
            .children = &.{
                ui.text(.{ .value = ui.fmt("{c}", .{@as(u8, @intCast(c))}), .style = face
                    .textPx(17) }),
            },
        }));
        return ui.grid(.{
            .columns = .autoFill(&.{.px(34)}),
            .style = s.gap(1),
            .children = cells.all(),
        });
    }

    fn setFont(self: *Typography, font: usize) void {
        self.font = font;
    }
};
const std = @import("std");
const z = @import("zer0");
const s = z.style;

pub fn main(init: std.process.Init) !void {
    var app = z.Application.init(init.gpa, .{ .app_id = "zer0-typography" });
    defer app.deinit();

    var typography: Typography = .{};
    _ = try app.open(&typography, .{ .title = "Typography", .width = 760, .height = 820 });
    try app.run();
}
