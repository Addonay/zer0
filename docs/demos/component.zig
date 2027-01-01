//! The same piece twice, each with a state of its own.
const std = @import("std");
const z = @import("zer0");
const s = z.style;

pub const App = struct {
    const UI = z.UI(App);

    password: Secret = .{ .name = "Password" },
    pin: Secret = .{ .name = "PIN" },

    pub fn view(self: *const App, ui: *UI) UI.Node {
        return ui.col(.{
            .style = s.fill().center().gap(3),
            .children = &.{
                ui.component(&self.password),
                ui.component(&self.pin),
            },
        });
    }
};

/// A field that can show what is in it. Its handlers get the `Secret`, and
/// know nothing of the app around it.
const Secret = struct {
    const UI = z.UI(Secret);

    name: []const u8,
    text: z.TextBuffer(40) = .{},
    shown: bool = false,

    pub fn view(self: *const Secret, ui: *UI) UI.Node {
        return ui.row(.{ .style = s.gap(2).items(.center), .children = &.{
            ui.input(.{
                .label = self.name,
                .placeholder = self.name,
                .value = self.text.text(),
                .password = !self.shown,
                .onChange = write,
                .style = s.wPx(220),
            }),
            ui.button(.{
                .label = if (self.shown) "Hide" else "Show",
                .variant = .ghost,
                .onClick = flip,
            }),
        } });
    }

    fn write(self: *Secret, text: []const u8) void {
        self.text.set(text);
    }

    fn flip(self: *Secret) void {
        self.shown = !self.shown;
    }
};

pub fn main(init: std.process.Init) !void {
    var app = z.Application.init(init.gpa, .{});
    defer app.deinit();

    var demo: App = .{};
    _ = try app.open(&demo, .{ .title = "Component", .width = 480, .height = 300 });
    try app.run();
}
