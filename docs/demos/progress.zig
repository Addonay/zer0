//! How far, as a bar and as a ring, and a ring for when nobody knows.
const zer0 = @import("zer0");

pub const App = struct {
    pub const Action = union(enum) { done: f32 };

    done: zer0.Cell(f32),

    pub fn init(graph: *zer0.Graph) !App {
        return .{ .done = try .create(graph, 0.6) };
    }

    pub fn view(self: *App, v: *zer0.View(Action)) !void {
        const done = try v.read(self.done);
        var page = try v.column(.page, .{ .width = .fill, .height = .fill, .gap = 24, .align_items = .center, .justify_content = .center });
        var rings = try page.row(.rings, .{ .gap = 20, .align_items = .center });
        try rings.progressRing(.ring, .{ .value = done, .size = 56 });
        try rings.progressRing(.busy, .{ .size = 32 });
        try rings.spinner(.spinner, .{});
        try page.progress(.bar, .{ .value = .bind(self.done), .width = .{ .px = 260 } });
        try page.slider(.drag, .{ .accessible_name = "Done", .value = .bind(self.done), .step = 0.01, .width = .{ .px = 260 }, .change = .to(.done) });
    }

    pub fn onAction(self: *App, action: Action) !void {
        try self.done.set(action.done);
    }
};

pub const main = zer0.entry(App, .{ .title = "Progress", .width = 480, .height = 300 });
