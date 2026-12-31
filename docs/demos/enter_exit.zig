//! Nodes say how they come and go. The wave is each one's delay.
const zer0 = @import("zer0");

pub const App = struct {
    pub const Action = enum { toggle };

    shown: zer0.Cell(bool),

    pub fn init(graph: *zer0.Graph) !App {
        return .{ .shown = try .create(graph, true) };
    }

    pub fn view(self: *App, v: *zer0.View(Action)) !void {
        const shown = try v.read(self.shown);
        var page = try v.column(.page, .{ .width = .fill, .height = .fill, .gap = 12, .align_items = .center, .justify_content = .center });
        var row = try page.row(.row, .{ .gap = 10, .height = .{ .px = 90 }, .align_items = .center });
        if (shown) for (0..6) |i| {
            const hue = 0.55 + @as(f32, @floatFromInt(i)) * 0.07;
            const enter: zer0.ui.view.Enter = .{ .y = 40, .scale = 0.6, .duration_ms = 420 };
            _ = try row.panel(i, .{
                .width = .{ .px = 48 },
                .height = .{ .px = 48 },
                .corner_radius = 14,
                .background = .val(zer0.core.color.fromHsv(.{ .h = hue, .s = 0.6, .v = 0.95 }, 1)),
                .enter = enter.staggered(i, 6, .{ .step_ms = 60 }),
                .exit = .{ .opacity = 0, .y = -30, .duration_ms = 200 },
            });
        };
        try page.button(.toggle, .{ .label = if (shown) "Leave" else "Enter", .activate = .toggle });
    }

    pub fn onAction(self: *App, _: Action) !void {
        try self.shown.set(!try self.shown.get());
    }
};

pub const main = zer0.entry(App, .{ .title = "Enter exit", .width = 480, .height = 300 });
