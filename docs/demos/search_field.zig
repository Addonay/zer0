//! A list that narrows as you type.
const std = @import("std");
const z = @import("zer0");
const s = z.style;

const cities = [_][]const u8{
    "Amsterdam", "Athens",  "Bangkok", "Berlin",
    "Bogotá",
    "Cairo",     "Lagos",   "Lima",    "Lisbon",
    "London",    "Nairobi", "Osaka",   "Oslo",
    "Paris",     "Quito",   "Seoul",
};

pub const App = struct {
    const UI = z.UI(App);

    query: z.TextBuffer(40) = .{},

    pub fn view(self: *const App, ui: *UI) UI.Node {
        const typed = self.query.text();
        var found = ui.beginScroll(.{ .style = s.wPx(280).grow() });
        for (cities) |city| {
            if (!std.ascii.startsWithIgnoreCase(city, typed)) continue;
            found.append(ui.text(.{ .value = city, .style = s.mx(2.5).my(1) }));
        }
        return ui.col(.{
            .style = s.fill().p(5).gap(2.5).items(.center),
            .children = &.{
                ui.search(.{
                    .placeholder = "Search cities",
                    .value = typed,
                    .onChange = search,
                    .onCancel = clear,
                    .style = s.wPx(280),
                }),
                found.end(),
            },
        });
    }

    fn search(self: *App, text: []const u8) void {
        self.query.set(text);
    }

    fn clear(self: *App) void {
        self.query.clear();
    }
};

pub fn main(init: std.process.Init) !void {
    var app = z.Application.init(init.gpa, .{});
    defer app.deinit();

    var demo: App = .{};
    _ = try app.open(&demo, .{ .title = "Search field", .width = 480, .height = 300 });
    try app.run();
}
