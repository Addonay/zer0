//! Settings that apply at once. `.bind` follows the cell without building
//! the view again.
const zer0 = @import("zer0");

pub const App = struct {
    pub const Action = enum { wifi, airplane };

    wifi: zer0.Cell(bool),
    airplane: zer0.Cell(bool),

    pub fn init(graph: *zer0.Graph) !App {
        return .{ .wifi = try .create(graph, true), .airplane = try .create(graph, false) };
    }

    pub fn view(self: *App, v: *zer0.View(Action)) !void {
        var page = try v.column(.page, .{ .width = .fill, .height = .fill, .gap = 12, .align_items = .center, .justify_content = .center });
        var list = try page.column(.list, .{ .gap = 14 });
        try list.toggleSwitch(.wifi, .{ .label = "Wi-Fi", .checked = .bind(self.wifi), .activate = .wifi });
        try list.toggleSwitch(.airplane, .{ .label = "Airplane mode", .checked = .bind(self.airplane), .activate = .airplane });
    }

    pub fn onAction(self: *App, action: Action) !void {
        switch (action) {
            .wifi => try self.wifi.set(!try self.wifi.get()),
            .airplane => {
                const on = !try self.airplane.get();
                try self.airplane.set(on);
                if (on) try self.wifi.set(false);
            },
        }
    }
};

pub const main = zer0.entry(App, .{ .title = "Switch", .width = 480, .height = 300 });
