//! A field that greets whoever is named in it.
const std = @import("std");
const z = @import("zer0");
const s = z.style;

pub const App = struct {
    const UI = z.UI(App);

    name: z.TextBuffer(40) = .{},

    pub fn view(self: *const App, ui: *UI) UI.Node {
        return ui.col(.{
            .style = s.fill().center().gap(3),
            .children = &.{
                ui.text(.{
                    .value = if (self.name.len == 0)
                        "Who is there?"
                    else
                        ui.fmt("Hello, {s}.", .{self.name.text()}),
                    .style = s.text(.xl),
                }),
                ui.input(.{
                    .label = "Your name",
                    .placeholder = "Your name",
                    .value = self.name.text(),
                    .onChange = rename,
                    .onCancel = clear,
                    .style = s.wPx(260),
                }),
            },
        });
    }

    fn rename(self: *App, text: []const u8) void {
        self.name.set(text);
    }

    fn clear(self: *App) void {
        self.name.clear();
    }
};

pub fn main(init: std.process.Init) !void {
    var app = z.Application.init(init.gpa, .{});
    defer app.deinit();

    var demo: App = .{};
    _ = try app.open(&demo, .{ .title = "Text field", .width = 480, .height = 300 });
    try app.run();
}
