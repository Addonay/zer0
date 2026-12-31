//! A panel that slides in from an edge of the window.
const zer0 = @import("zer0");

pub const App = struct {
    pub const Action = enum { open, close, sound };

    open: zer0.Cell(bool),
    sound: zer0.Cell(bool),

    pub fn init(graph: *zer0.Graph) !App {
        return .{ .open = try .create(graph, false), .sound = try .create(graph, true) };
    }

    pub fn view(self: *App, v: *zer0.View(Action)) !void {
        var page = try v.column(.page, .{ .width = .fill, .height = .fill, .gap = 12, .align_items = .center, .justify_content = .center });
        try page.button(.settings, .{ .label = "Settings", .variant = .secondary, .activate = .open });
        if (try v.read(self.open)) {
            var sheet = try page.sheet(.sheet, .{ .accessible_name = "Settings", .size = 240, .dismiss = .close });
            try sheet.heading(.title, "Settings", .{ .font_size = 18, .weight = 600 });
            try sheet.toggleSwitch(.sound, .{ .label = "Sounds", .checked = .bind(self.sound), .activate = .sound });
            try sheet.button(.done, .{ .label = "Done", .activate = .close });
        }
    }

    pub fn onAction(self: *App, action: Action) !void {
        switch (action) {
            .open => try self.open.set(true),
            .close => try self.open.set(false),
            .sound => try self.sound.set(!try self.sound.get()),
        }
    }
};

pub const main = zer0.entry(App, .{ .title = "Sheet", .width = 480, .height = 300 });
