//! Where you are, and the way back up.
const zer0 = @import("zer0");

pub const App = struct {
    pub const Action = union(enum) { up: usize, reset };

    depth: zer0.Cell(usize),

    pub fn init(graph: *zer0.Graph) !App {
        return .{ .depth = try .create(graph, 4) };
    }

    pub fn view(self: *App, v: *zer0.View(Action)) !void {
        const depth = try v.read(self.depth);
        const path = [_][]const u8{ "Home", "Projects", "zer0", "Docs" };
        var page = try v.column(.page, .{ .width = .fill, .height = .fill, .gap = 12, .align_items = .center, .justify_content = .center });
        try page.breadcrumb(.path, .{ .items = path[0..depth], .navigate = .to(.up) });
        try page.button(.reset, .{ .label = "Back to Docs", .variant = .quiet, .enabled = .val(depth < path.len), .activate = .reset });
    }

    pub fn onAction(self: *App, action: Action) !void {
        try self.depth.set(switch (action) {
            .up => |i| i + 1,
            .reset => 4,
        });
    }
};

pub const main = zer0.entry(App, .{ .title = "Breadcrumb", .width = 480, .height = 300 });
