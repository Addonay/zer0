//! A dialog with a field. Escape closes it, and the button has the focus again.
const std = @import("std");
const z = @import("zer0");
const s = z.style;

pub const App = struct {
    const UI = z.UI(App);

    name: z.TextBuffer(40) = .init("notes.txt"),
    /// What is being typed while the dialog is open.
    draft: ?z.TextBuffer(40) = null,

    pub fn view(self: *const App, ui: *UI) UI.Node {
        return ui.col(.{
            .style = s.fill().center().gap(3),
            .children = &.{
                ui.text(.{ .value = self.name.text() }),
                ui.button(.{ .label = "Rename", .onClick = open }),
                if (self.draft) |*draft| dialog(ui, draft.text()) else .empty,
            },
        });
    }

    fn dialog(ui: *UI, draft: []const u8) UI.Node {
        return ui.dialog(.{
            .title = "Rename file",
            .onDismiss = close,
            .style = s.wPx(320),
            .children = &.{
                ui.input(.{
                    .label = "File name",
                    .value = draft,
                    .onChange = write,
                    .onSubmit = rename,
                    .style = s.wFull(),
                }),
                ui.row(.{ .style = s.gap(2).justify(.end), .children = &.{
                    ui.button(.{ .label = "Cancel", .variant = .ghost, .onClick = close }),
                    ui.button(.{ .label = "Rename", .onClick = rename }),
                } }),
            },
        });
    }

    fn open(self: *App) void {
        self.draft = self.name;
    }

    fn close(self: *App) void {
        self.draft = null;
    }

    fn write(self: *App, text: []const u8) void {
        if (self.draft) |*draft| draft.set(text);
    }

    fn rename(self: *App) void {
        if (self.draft) |draft| self.name = draft;
        self.draft = null;
    }
};

pub fn main(init: std.process.Init) !void {
    var app = z.Application.init(init.gpa, .{});
    defer app.deinit();

    var demo: App = .{};
    _ = try app.open(&demo, .{ .title = "Dialog", .width = 480, .height = 300 });
    try app.run();
}
