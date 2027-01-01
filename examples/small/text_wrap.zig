//! How text wraps and where it stops (`zig build run-text-wrap`): word wrap,
//! line limits, dots at the end, scripts without spaces, and words longer
//! than the line. Drag the slider to change the width.
const english =
    "The longest word in any of the major English language dictionaries is " ++
    "pneumonoultramicroscopicsilicovolcanoconiosis, a word that refers to a " ++
    "lung disease contracted from the inhalation of very fine silica " ++
    "particles, specifically from a volcano; medically, it is the same as " ++
    "silicosis.";
const chinese =
    "你好，世界。这段文字没有空格，仍然可以在任意两个字之间换行，" ++
    "但标点符号不会出现在行首。";
const url =
    "https://example.com/a/very/long/address/without/any/spaces/that/has/to/" ++
    "be/broken/somewhere?query=1";

const TextWrap = struct {
    const UI = z.UI(TextWrap);
    const Sample = struct { title: []const u8, text: []const u8, style: z.Style };
    const samples = [_]Sample{
        .{ .title = "Wraps", .text = english, .style = s.wrap() },
        .{
            .title = "At most two lines, then dots",
            .text = english,
            .style = s.wrap().lines(2).truncate(),
        },
        .{ .title = "One line, then dots", .text = english, .style = s.truncate() },
        .{ .title = "No spaces to break at", .text = chinese, .style = s.wrap() },
        .{ .title = "Wraps between any two letters", .text = url, .style = s.wrapAnywhere() },
    };

    width: f32 = 420,

    pub fn view(self: *const TextWrap, ui: *UI) UI.Node {
        var page = ui.beginScroll(.{ .style = s.fill().p(6).gap(4) });
        page.append(ui.row(.{ .style = s.gap(3).items(.center), .children = &.{
            ui.slider(.{
                .label = "Width",
                .value = self.width,
                .min = 160,
                .max = 700,
                .step = 10,
                .onChange = setWidth,
                .style = s.wPx(260),
            }),
            ui.text(.{
                .value = ui.fmt("{d:.0} wide", .{self.width}),
                .style = s.fg(.muted),
            }),
        } }));
        for (samples) |sample| page.append(ui.col(.{
            .style = s.wPx(self.width).p(2.5).gap(1).rounded(.lg).bg(.surface).rigid(),
            .children = &.{
                ui.text(.{ .value = sample.title, .style = s.text(.xs).fg(.muted) }),
                ui.text(.{ .value = sample.text, .style = sample.style.wFull() }),
            },
        }));
        return page.end();
    }

    fn setWidth(self: *TextWrap, width: f32) void {
        self.width = width;
    }
};
const std = @import("std");
const z = @import("zer0");
const s = z.style;

pub fn main(init: std.process.Init) !void {
    var app = z.Application.init(init.gpa, .{ .app_id = "zer0-text-wrap" });
    defer app.deinit();

    var textWrap: TextWrap = .{};
    _ = try app.open(&textWrap, .{ .title = "Text wrap", .width = 780, .height = 720 });
    try app.run();
}
