//! The app decides what to offer for the text so far.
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

    city: z.TextBuffer(40) = .{},

    pub fn view(self: *const App, ui: *UI) UI.Node {
        var buffer: [cities.len][]const u8 = undefined;
        return ui.col(.{ .style = s.fill().items(.center).p(7), .children = &.{
            ui.autocomplete(.{
                .label = "City",
                .placeholder = "City",
                .value = self.city.text(),
                .options = self.offers(&buffer),
                .onChange = write,
                .onChoose = choose,
            }),
        } });
    }

    /// The cities that start with what was typed, unless it is one already.
    fn offers(self: *const App, buffer: [][]const u8) []const []const u8 {
        const typed = self.city.text();
        var found: std.ArrayList([]const u8) = .initBuffer(buffer);
        for (cities) |city| {
            if (!std.ascii.startsWithIgnoreCase(city, typed)) continue;
            if (city.len > typed.len) found.appendAssumeCapacity(city);
        }
        return found.items;
    }

    fn write(self: *App, text: []const u8) void {
        self.city.set(text);
    }

    fn choose(self: *App, index: usize) void {
        var buffer: [cities.len][]const u8 = undefined;
        const found = self.offers(&buffer);
        if (index < found.len) self.city.set(found[index]);
    }
};

pub fn main(init: std.process.Init) !void {
    var app = z.Application.init(init.gpa, .{});
    defer app.deinit();

    var demo: App = .{};
    _ = try app.open(&demo, .{ .title = "Autocomplete", .width = 480, .height = 300 });
    try app.run();
}
