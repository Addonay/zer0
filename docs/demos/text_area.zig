//! Several lines, with the caret's place underneath.
const std = @import("std");
const z = @import("zer0");
const s = z.style;

pub const App = struct {
    const UI = z.UI(App);

    notes: z.TextBuffer(2000) = .init(
        "Type here.\nEnter breaks the line, Ctrl+Z takes it back.",
    ),
    line: u32 = 1,
    column: u32 = 1,

    pub fn view(self: *const App, ui: *UI) UI.Node {
        return ui.col(.{ .style = s.fill().center(), .children = &.{
            ui.col(.{ .style = s.wPx(340).gap(2), .children = &.{
                ui.textArea(.{
                    .label = "Notes",
                    .value = self.notes.text(),
                    .rows = 5,
                    .onChange = write,
                    .onCaret = follow,
                    .style = s.wFull(),
                }),
                ui.text(.{
                    .value = ui.fmt("Line {d}, column {d}", .{ self.line, self.column }),
                    .style = s.text(.sm).fg(.muted),
                }),
            } }),
        } });
    }

    fn write(self: *App, text: []const u8) void {
        self.notes.set(text);
    }

    fn follow(self: *App, caret: z.Caret) void {
        self.line = caret.line;
        self.column = caret.column;
    }
};

pub fn main(init: std.process.Init) !void {
    var app = z.Application.init(init.gpa, .{});
    defer app.deinit();

    var demo: App = .{};
    _ = try app.open(&demo, .{ .title = "Text area", .width = 480, .height = 300 });
    try app.run();
}
