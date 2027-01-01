//! Choose with a click, Ctrl or Shift and a click, or the arrow keys.
const std = @import("std");
const z = @import("zer0");
const s = z.style;

const File = struct { name: []const u8, size: []const u8 };
const files = [_]File{
    .{ .name = "README.md", .size = "14 KB" },
    .{ .name = "build.zig", .size = "22 KB" },
    .{ .name = "logo.png", .size = "310 KB" },
    .{ .name = "notes.txt", .size = "3 KB" },
    .{ .name = "main.zig", .size = "18 KB" },
};

pub const App = struct {
    const UI = z.UI(App);

    gpa: std.mem.Allocator = undefined,
    chosen: z.Selection = .{},

    pub fn onOpen(self: *App, window: *z.Window) void {
        self.gpa = window.app.gpa;
    }

    pub fn onClose(self: *App) void {
        self.chosen.deinit(self.gpa);
    }

    pub fn view(self: *const App, ui: *UI) UI.Node {
        var items = ui.nodes();
        for (files, 0..) |file, i| items.append(ui.listItem(.{
            .label = file.name,
            .detail = file.size,
            .index = i,
            .selected = self.chosen.contains(i),
            .onSelect = UI.attempt(choose),
        }));
        return ui.col(.{ .style = s.fill().center(), .children = &.{
            ui.listBox(.{
                .label = "Files",
                .multi_select = true,
                .children = items.all(),
                .style = s.wPx(300).gap(0.5),
            }),
        } });
    }

    fn choose(self: *App, event: z.SelectEvent) !void {
        try self.chosen.apply(self.gpa, event, files.len);
    }
};

pub fn main(init: std.process.Init) !void {
    var app = z.Application.init(init.gpa, .{});
    defer app.deinit();

    var demo: App = .{};
    _ = try app.open(&demo, .{ .title = "List", .width = 480, .height = 300 });
    try app.run();
}
