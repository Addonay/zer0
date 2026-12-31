//! Titles that open. Several under each other make an accordion.
const zer0 = @import("zer0");

pub const App = struct {
    pub const Action = enum { none };

    pub fn init(_: *zer0.Graph) !App {
        return .{};
    }

    pub fn view(_: *App, v: *zer0.View(Action)) !void {
        var page = try v.column(.page, .{ .width = .fill, .height = .fill, .padding = .all(20) });
        if (try page.disclosure(.what, .{ .title = "What is kept?", .initially_open = true })) |b| {
            var body = b;
            try body.label(.text, "Whether each one is open. The library remembers it, so this app has no state at all.", .{ .wrap = .word, .color = .theme(.muted) });
        }
        if (try page.disclosure(.built, .{ .title = "Is what is closed built?" })) |b| {
            var body = b;
            try body.label(.text, "No. A closed one returns null, and its content costs nothing.", .{ .wrap = .word, .color = .theme(.muted) });
        }
    }

    pub fn onAction(_: *App, _: Action) !void {}
};

pub const main = zer0.entry(App, .{ .title = "Disclosure", .width = 480, .height = 300 });
