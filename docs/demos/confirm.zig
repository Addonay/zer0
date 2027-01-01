//! A question before something is destroyed.
const std = @import("std");
const z = @import("zer0");
const s = z.style;

pub const App = struct {
    const UI = z.UI(App);

    files: u32 = 3,
    asking: bool = false,

    pub fn view(self: *const App, ui: *UI) UI.Node {
        return ui.col(.{
            .style = s.fill().center().gap(3),
            .children = &.{
                ui.text(.{
                    .value = ui.fmt("{d} files", .{self.files}),
                    .style = s.text(.xl),
                }),
                ui.button(.{
                    .label = "Delete one",
                    .variant = .destructive,
                    .enabled = self.files > 0,
                    .onClick = ask,
                }),
                if (self.asking) question(ui) else .empty,
            },
        });
    }

    fn question(ui: *UI) UI.Node {
        return ui.confirm(.{
            .title = "Delete the file?",
            .text = "It goes to the bin for 30 days.",
            .action = "Delete",
            .danger = true,
            .width = 320,
            .onConfirm = delete,
            .onCancel = keep,
        });
    }

    fn ask(self: *App) void {
        self.asking = true;
    }

    fn delete(self: *App) void {
        self.files -= 1;
        self.asking = false;
    }

    fn keep(self: *App) void {
        self.asking = false;
    }
};

pub fn main(init: std.process.Init) !void {
    var app = z.Application.init(init.gpa, .{});
    defer app.deinit();

    var demo: App = .{};
    _ = try app.open(&demo, .{ .title = "Confirm", .width = 480, .height = 300 });
    try app.run();
}
