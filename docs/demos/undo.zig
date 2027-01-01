//! A slider whose drag is one step back. Ctrl+Z and Ctrl+Shift+Z work too.
const std = @import("std");
const z = @import("zer0");
const s = z.style;

pub const App = struct {
    const UI = z.UI(App);

    window: ?*z.Window = null,
    size: z.History(f32, 64) = .init(60),

    pub fn onOpen(self: *App, window: *z.Window) void {
        self.window = window;
    }

    pub fn view(self: *const App, ui: *UI) UI.Node {
        const size = self.size.value();
        return ui.col(.{
            .style = s.fill().center().gap(3),
            .shortcuts = &.{
                .{ .key = .key_z, .ctrl = true, .onPress = undo },
                .{ .key = .key_z, .ctrl = true, .shift = true, .onPress = redo },
            },
            .children = &.{
                ui.col(.{ .style = s.hPx(130).center(), .children = &.{
                    ui.box(.{
                        .style = s.sizePx(size).rounded(.full).bg(.hex(0xd6409f)),
                        .motion = .{ .animate = .{ .size = true } },
                    }),
                } }),
                ui.slider(.{
                    .label = "Size",
                    .value = size,
                    .min = 20,
                    .max = 120,
                    .step = 1,
                    .onChange = resize,
                }),
                ui.row(.{ .style = s.gap(2), .children = &.{
                    ui.button(.{
                        .label = "Undo",
                        .variant = .secondary,
                        .enabled = self.size.canUndo(),
                        .onClick = undo,
                    }),
                    ui.button(.{
                        .label = "Redo",
                        .variant = .secondary,
                        .enabled = self.size.canRedo(),
                        .onClick = redo,
                    }),
                } }),
            },
        });
    }

    fn resize(self: *App, size: f32) void {
        self.size.changeAs(.resize, size, self.window.?.now());
    }

    fn undo(self: *App) void {
        _ = self.size.undo();
    }

    fn redo(self: *App) void {
        _ = self.size.redo();
    }
};

pub fn main(init: std.process.Init) !void {
    var app = z.Application.init(init.gpa, .{});
    defer app.deinit();

    var demo: App = .{};
    _ = try app.open(&demo, .{ .title = "Undo", .width = 480, .height = 300 });
    try app.run();
}
