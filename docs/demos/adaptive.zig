//! A layout chosen by the room it gets, not by the size of the window.
const zer0 = @import("zer0");

pub const App = struct {
    pub const Action = union(enum) { width: f32 };

    width: zer0.Cell(f32),

    pub fn init(graph: *zer0.Graph) !App {
        return .{ .width = try .create(graph, 400) };
    }

    pub fn view(self: *App, v: *zer0.View(Action)) !void {
        const width = try v.read(self.width);
        var page = try v.column(.page, .{ .width = .fill, .height = .fill, .padding = .all(20), .gap = 16, .align_items = .start });
        try page.slider(.width, .{ .accessible_name = "Width", .value = .bind(self.width), .min = 160, .max = 440, .step = 1, .width = .{ .px = 220 }, .change = .to(.width) });
        var holder = try page.column(.holder, .{ .width = .{ .px = width }, .max_width = .{ .percent = 1 } });
        try holder.adaptive(.card, .{ .breakpoints = &.{300} }, self, person);
    }

    pub fn onAction(self: *App, action: Action) !void {
        try self.width.set(action.width);
    }

    /// `layout` is 0 below the first breakpoint, 1 from there on.
    fn person(_: *App, v: *zer0.View(Action), layout: usize) anyerror!void {
        const look: zer0.ui.view.ContainerOptions = .{ .padding = .all(16), .gap = 12, .align_items = .center, .corner_radius = 14, .background = .theme(.surface) };
        var card = if (layout == 0) try v.column(.box, look) else try v.row(.box, look);
        try card.avatar(.picture, .{ .name = "Grace Hopper", .size = 44 });
        try card.label(.name, "Grace Hopper", .{ .weight = 600, .flex_grow = if (layout == 0) 0 else 1 });
        try card.button(.follow, .{ .label = "Follow", .activate = .{ .width = 440 } });
    }
};

pub const main = zer0.entry(App, .{ .title = "Adaptive", .width = 480, .height = 300 });
