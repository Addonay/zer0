//! Press the panel, and press it again before the ball arrives: it turns
//! round and keeps its speed.
const zer0 = @import("zer0");

pub const App = struct {
    pub const Action = union(enum) { next, bounce: f32 };

    place: zer0.Cell(u8),
    bounce: zer0.Cell(f32),

    pub fn init(graph: *zer0.Graph) !App {
        return .{ .place = try .create(graph, 0), .bounce = try .create(graph, 0.35) };
    }

    pub fn view(self: *App, v: *zer0.View(Action)) !void {
        const place = try v.read(self.place);
        const bounce = try v.read(self.bounce);
        var page = try v.column(.page, .{ .width = .fill, .height = .fill, .gap = 12, .align_items = .center, .justify_content = .center });
        var track = try page.interactive(.track, .{ .width = .{ .px = 320 }, .padding = .all(16), .corner_radius = 40, .background = .theme(.surface) }, .{ .accessible_name = "Move", .activate = .next });
        _ = try track.panel(.ball, .{
            .width = .{ .px = 48 },
            .height = .{ .px = 48 },
            .corner_radius = 24,
            .background = .val(.rgbHex(([_]u24{ 0x3e63dd, 0xd6409f, 0xf76b15 })[place], 1)),
            .translate_x = .val(@as(f32, @floatFromInt(place)) * 120),
            .animate = .{ .curve = .{ .spring = .{ .response_ms = 500, .bounce = bounce } } },
            .pointer_transparent = true,
        });
        try page.label(.name, "Bounce", .{ .color = .theme(.muted) });
        try page.slider(.bounce, .{ .accessible_name = "Bounce", .value = .bind(self.bounce), .min = 0, .max = 0.9, .step = 0.05, .width = .{ .px = 220 }, .change = .to(.bounce) });
    }

    pub fn onAction(self: *App, action: Action) !void {
        switch (action) {
            .next => try self.place.set((try self.place.get() + 1) % 3),
            .bounce => |b| try self.bounce.set(b),
        }
    }
};

pub const main = zer0.entry(App, .{ .title = "Spring", .width = 480, .height = 300 });
