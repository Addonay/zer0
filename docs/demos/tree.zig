//! Items under items. Right opens one and Left closes it.
const std = @import("std");
const z = @import("zer0");
const s = z.style;

pub const App = struct {
    const UI = z.UI(App);
    const File = enum { view, text, root, build };

    file: File = .view,

    pub fn view(self: *const App, ui: *UI) UI.Node {
        return ui.col(.{ .style = s.fill().p(4), .children = &.{
            ui.tree(.{
                .label = "Files",
                .style = s.wPx(280).gapPx(1),
                .children = &.{
                    folder(ui, "src", &.{
                        folder(ui, "ui", &.{
                            self.item(ui, .view),
                            self.item(ui, .text),
                        }),
                        self.item(ui, .root),
                    }),
                    self.item(ui, .build),
                },
            }),
        } });
    }

    fn folder(ui: *UI, name: []const u8, children: []const UI.Node) UI.Node {
        return ui.treeItem(.{
            .label = name,
            .initially_open = true,
            .children = children,
        });
    }

    fn item(self: *const App, ui: *UI, file: File) UI.Node {
        return ui.treeItem(.{
            .label = ui.fmt("{t}.zig", .{file}),
            .selected = self.file == file,
            .onClick = ui.bind(open, file),
        });
    }

    fn open(self: *App, file: File) void {
        self.file = file;
    }
};

pub fn main(init: std.process.Init) !void {
    var app = z.Application.init(init.gpa, .{});
    defer app.deinit();

    var demo: App = .{};
    _ = try app.open(&demo, .{ .title = "Tree", .width = 480, .height = 300 });
    try app.run();
}
